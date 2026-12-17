'use strict';

const { createHmac, randomBytes } = require('node:crypto');
const { firebaseQuota } = require('./provider-pressure');

function cloneJson(v) {
  return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
}

function normalizePath(raw) {
  return String(raw || '').replace(/^\/+|\/+$/g, '');
}

function autoDocId() {
  return randomBytes(15).toString('base64url').replace(/[-_]/g, 'A').slice(0, 20);
}

function firestoreError(code, grpcCode, message) {
  const err = new Error(message);
  err.code = grpcCode;
  err.firestoreCode = code;
  return err;
}

function isQuotaOrUnavailable(err) {
  if (firebaseQuota(err)) return true;
  const c = err?.code;
  return c === 14 || c === '14' || c === 'unavailable' || c === 'UNAVAILABLE' || /quota|resource.?exhausted/i.test(String(err?.message || ''));
}

/**
 * Creates a Firestore Admin SDK-compatible persistence adapter backed by
 * Cloudflare Worker `/d1-internal` (Cloudflare D1 / dedicated permanent SQLite).
 * Temporary Sync Engine 4 R2/Spool state remains isolated in SyncLane `/internal`.
 */
function createCloudflareD1Firestore({
  url,
  key,
  fetchImpl = fetch,
  now = Date.now,
  legacyDb = null,
  hydrateFromLegacy = false,
  cacheTtlMs = 60000,
  maxCacheEntries = 5000,
  snapshotPollMs = 30000,
} = {}) {
  const endpoint = new URL(url);
  if (endpoint.protocol !== 'https:' || endpoint.username || endpoint.password || !key || key.length < 32) {
    throw new Error('Invalid Cloudflare D1 adapter configuration');
  }
  const d1Url = new URL('/d1-internal', endpoint);

  // Bounded TTL read cache + singleflight dedup to minimize Cloudflare Worker requests.
  const docCache = new Map();
  const queryCache = new Map();
  const inFlightDocs = new Map();
  const inFlightQueries = new Map();
  const quotaBlockedPaths = new Set();
  let legacyBackoffUntil = 0;

  function cacheSet(map, k, value) {
    if (cacheTtlMs <= 0) return;
    if (map.has(k)) map.delete(k);
    else if (map.size >= maxCacheEntries) map.delete(map.keys().next().value);
    map.set(k, { at: now(), value });
  }

  function cacheGet(map, k) {
    if (cacheTtlMs <= 0) return null;
    const hit = map.get(k);
    if (!hit) return null;
    if (now() - hit.at > cacheTtlMs) {
      map.delete(k);
      return null;
    }
    return hit.value;
  }

  function invalidatePaths(paths) {
    const collections = new Set();
    for (const raw of paths) {
      const p = normalizePath(raw);
      docCache.delete(p);
      const lastSlash = p.lastIndexOf('/');
      if (lastSlash > 0) collections.add(p.slice(0, lastSlash));
    }
    if (collections.size > 0) {
      for (const qKey of [...queryCache.keys()]) {
        for (const col of collections) {
          if (qKey.startsWith(col + '|')) {
            queryCache.delete(qKey);
            break;
          }
        }
      }
    }
  }

  function invalidateCollection(colPath) {
    const col = normalizePath(colPath);
    const prefix = col + '/';
    for (const p of [...docCache.keys()]) {
      if (p.startsWith(prefix)) docCache.delete(p);
    }
    for (const qKey of [...queryCache.keys()]) {
      if (qKey.startsWith(col + '|')) queryCache.delete(qKey);
    }
  }

  function signHeaders(raw) {
    const timestamp = String(now());
    const sig = createHmac('sha256', key).update(timestamp + '\n' + raw).digest('hex');
    return {
      'Content-Type': 'application/json',
      'User-Agent': 'Vidya-Saarthi-D1-Adapter/1',
      'X-Vidya-Time': timestamp,
      'X-Vidya-Signature': sig,
    };
  }

  async function rpc(payload) {
    const raw = JSON.stringify(payload);
    const r = await fetchImpl(d1Url, {
      method: 'POST',
      headers: signHeaders(raw),
      body: raw,
      signal: AbortSignal.timeout(20000),
    });
    const text = await r.text();
    let parsed = {};
    try {
      parsed = text ? JSON.parse(text) : {};
    } catch {
      throw Object.assign(new Error('Invalid Cloudflare D1 response'), { status: 502, code: 13 });
    }
    if (!r.ok || parsed.success !== true) {
      if (parsed.code === 'ALREADY_EXISTS' || parsed.grpcCode === 6) {
        throw firestoreError('already-exists', 6, parsed.message || 'Document already exists');
      }
      if (parsed.code === 'NOT_FOUND' || parsed.grpcCode === 5) {
        throw firestoreError('not-found', 5, parsed.message || 'Document not found');
      }
      if (r.status === 409 || parsed.code === 'ABORTED') {
        throw firestoreError('aborted', 10, parsed.message || 'Transaction aborted');
      }
      const err = new Error(parsed.message || `Cloudflare D1 error (${r.status})`);
      err.status = r.status >= 400 ? r.status : 503;
      err.code = r.status === 429 ? 8 : 14;
      throw err;
    }
    return parsed;
  }

  async function tryHydrateDoc(path) {
    if (!hydrateFromLegacy || !legacyDb || path.startsWith('_')) return { doc: null, quotaBlocked: false };
    if (now() < legacyBackoffUntil) {
      quotaBlockedPaths.add(path);
      return { doc: null, quotaBlocked: true };
    }
    try {
      const snap = await legacyDb.doc(path).get();
      quotaBlockedPaths.delete(path);
      if (!snap || !snap.exists) return { doc: null, quotaBlocked: false };
      const data = cloneJson(snap.data() || {});
      await rpc({ command: 'seedIfAbsent', docs: [{ path, data }] });
      const refreshed = await rpc({ command: 'get', path });
      return { doc: refreshed, quotaBlocked: false };
    } catch (err) {
      if (isQuotaOrUnavailable(err)) {
        legacyBackoffUntil = now() + 60000;
        quotaBlockedPaths.add(path);
        return { doc: null, quotaBlocked: true };
      }
      return { doc: null, quotaBlocked: false };
    }
  }

  async function readDocRaw(path, { bypassCache = false } = {}) {
    const cleanPath = normalizePath(path);
    if (!bypassCache) {
      const cached = cacheGet(docCache, cleanPath);
      if (cached) return cloneJson(cached);
      const pending = inFlightDocs.get(cleanPath);
      if (pending) return cloneJson(await pending);
    }
    const work = (async () => {
      let res = await rpc({ command: 'get', path: cleanPath });
      if (!res.exists && hydrateFromLegacy && legacyDb) {
        const hydrated = await tryHydrateDoc(cleanPath);
        if (hydrated.doc && hydrated.doc.exists) {
          res = hydrated.doc;
        } else if (hydrated.quotaBlocked) {
          return res;
        }
      }
      cacheSet(docCache, cleanPath, res);
      return res;
    })();
    if (!bypassCache) inFlightDocs.set(cleanPath, work);
    try {
      return cloneJson(await work);
    } finally {
      if (inFlightDocs.get(cleanPath) === work) inFlightDocs.delete(cleanPath);
    }
  }

  function makeDocSnapshot(docRef, row) {
    const exists = Boolean(row && row.exists);
    const data = exists && row.data ? cloneJson(row.data) : undefined;
    return {
      id: docRef.id,
      ref: docRef,
      exists,
      _d1Version: row ? Number(row.version || 0) : 0,
      data() {
        return data === undefined ? undefined : cloneJson(data);
      },
      get(field) {
        if (data === undefined) return undefined;
        return String(field || '').split('.').reduce((acc, part) => (acc && typeof acc === 'object' ? acc[part] : undefined), data);
      },
    };
  }

  function makeQuerySnapshot(rows) {
    const docs = rows.map((row) => makeDocSnapshot(makeDocRef(row.path), row));
    return {
      docs,
      empty: docs.length === 0,
      size: docs.length,
      forEach(fn) {
        docs.forEach(fn);
      },
    };
  }

  async function runQueryRaw(colPath, state, { bypassCache = false } = {}) {
    const cacheKey = `${colPath}|${JSON.stringify({ w: state.wheres, o: state.orderBys, s: state.startAfter, l: state.limit })}`;
    if (!bypassCache) {
      const cached = cacheGet(queryCache, cacheKey);
      if (cached) return cloneJson(cached);
      const pending = inFlightQueries.get(cacheKey);
      if (pending) return cloneJson(await pending);
    }
    const work = (async () => {
      const res = await rpc({
        command: 'query',
        collection: colPath,
        wheres: state.wheres,
        orderBys: state.orderBys,
        startAfter: state.startAfter,
        limit: state.limit,
      });
      if (Array.isArray(res.docs)) {
        for (const d of res.docs) {
          cacheSet(docCache, d.path, d);
        }
        cacheSet(queryCache, cacheKey, res.docs);
      }
      return res.docs || [];
    })();
    if (!bypassCache) inFlightQueries.set(cacheKey, work);
    try {
      return cloneJson(await work);
    } finally {
      if (inFlightQueries.get(cacheKey) === work) inFlightQueries.delete(cacheKey);
    }
  }

  function makeQuery(colPath, state = { wheres: [], orderBys: [], startAfter: null, limit: 0 }) {
    const cleanCol = normalizePath(colPath);
    const cloneState = (patch) => ({
      wheres: [...state.wheres],
      orderBys: [...state.orderBys],
      startAfter: state.startAfter,
      limit: state.limit,
      ...patch,
    });
    return {
      _isQuery: true,
      _queryState: state,
      path: cleanCol,
      id: cleanCol.split('/').pop(),
      doc(id) {
        return makeDocRef(cleanCol + '/' + (id ? normalizePath(id) : autoDocId()));
      },
      async add(data) {
        const ref = makeDocRef(cleanCol + '/' + autoDocId());
        await ref.create(data);
        return ref;
      },
      where(field, op, value) {
        return makeQuery(cleanCol, cloneState({ wheres: [...state.wheres, { field: String(field), op: String(op), value }] }));
      },
      orderBy(field, dir = 'asc') {
        return makeQuery(cleanCol, cloneState({ orderBys: [...state.orderBys, { field: String(field), dir: String(dir) }] }));
      },
      limit(n) {
        return makeQuery(cleanCol, cloneState({ limit: Number(n) || 0 }));
      },
      startAfter(cursor) {
        let serialized = null;
        if (cursor && typeof cursor === 'object' && cursor.ref && typeof cursor.ref.path === 'string') {
          serialized = { path: cursor.ref.path, id: cursor.id };
        } else if (cursor && typeof cursor === 'object' && typeof cursor.path === 'string') {
          serialized = { path: cursor.path, id: cursor.id };
        } else {
          serialized = { values: Array.isArray(cursor) ? cursor : [cursor] };
        }
        return makeQuery(cleanCol, cloneState({ startAfter: serialized }));
      },
      async get() {
        const rows = await runQueryRaw(cleanCol, state);
        return makeQuerySnapshot(rows);
      },
      onSnapshot(onNext, onError) {
        let stopped = false;
        let lastHash = '';
        const poll = async () => {
          if (stopped) return;
          try {
            const rows = await runQueryRaw(cleanCol, state, { bypassCache: true });
            if (stopped) return;
            const sig = JSON.stringify(rows);
            if (sig !== lastHash) {
              lastHash = sig;
              onNext(makeQuerySnapshot(rows));
            }
          } catch (err) {
            if (!stopped && onError) onError(err);
          }
        };
        void poll();
        const timer = snapshotPollMs > 0 ? setInterval(() => void poll(), snapshotPollMs) : null;
        if (timer && timer.unref) timer.unref();
        return () => {
          stopped = true;
          if (timer) clearInterval(timer);
        };
      },
    };
  }

  function makeDocRef(docPath) {
    const cleanPath = normalizePath(docPath);
    const id = cleanPath.split('/').pop();
    const lastSlash = cleanPath.lastIndexOf('/');
    const parentColPath = lastSlash > 0 ? cleanPath.slice(0, lastSlash) : '';
    const ref = {
      _isDocRef: true,
      path: cleanPath,
      id,
      get parent() {
        return makeQuery(parentColPath);
      },
      collection(sub) {
        return makeQuery(cleanPath + '/' + normalizePath(sub));
      },
      async get() {
        const row = await readDocRaw(cleanPath);
        return makeDocSnapshot(ref, row);
      },
      async create(data) {
        await rpc({ command: 'commit', writes: [{ op: 'create', path: cleanPath, data }] });
        invalidatePaths([cleanPath]);
      },
      async set(data, options = {}) {
        await rpc({ command: 'commit', writes: [{ op: 'set', path: cleanPath, data, merge: Boolean(options?.merge) }] });
        invalidatePaths([cleanPath]);
      },
      async update(data) {
        await rpc({ command: 'commit', writes: [{ op: 'update', path: cleanPath, data }] });
        invalidatePaths([cleanPath]);
      },
      async delete() {
        await rpc({ command: 'commit', writes: [{ op: 'delete', path: cleanPath }] });
        invalidatePaths([cleanPath]);
      },
      onSnapshot(onNext, onError) {
        let stopped = false;
        let lastSig = '';
        const poll = async () => {
          if (stopped) return;
          try {
            const row = await readDocRaw(cleanPath, { bypassCache: true });
            if (stopped) return;
            const sig = JSON.stringify(row);
            if (sig !== lastSig) {
              lastSig = sig;
              onNext(makeDocSnapshot(ref, row));
            }
          } catch (err) {
            if (!stopped && onError) onError(err);
          }
        };
        void poll();
        const timer = snapshotPollMs > 0 ? setInterval(() => void poll(), snapshotPollMs) : null;
        if (timer && timer.unref) timer.unref();
        return () => {
          stopped = true;
          if (timer) clearInterval(timer);
        };
      },
    };
    return ref;
  }

  function batch() {
    const writes = [];
    return {
      create(ref, data) {
        writes.push({ op: 'create', path: ref.path, data });
        return this;
      },
      set(ref, data, options = {}) {
        writes.push({ op: 'set', path: ref.path, data, merge: Boolean(options?.merge) });
        return this;
      },
      update(ref, data) {
        writes.push({ op: 'update', path: ref.path, data });
        return this;
      },
      delete(ref) {
        writes.push({ op: 'delete', path: ref.path });
        return this;
      },
      async commit() {
        if (!writes.length) return [];
        await rpc({ command: 'commit', writes });
        invalidatePaths(writes.map((w) => w.path));
        return writes.map(() => ({}));
      },
    };
  }

  async function runTransaction(fn) {
    let attempt = 0;
    for (;;) {
      const checks = new Map();
      const writes = [];
      const tx = {
        async get(target) {
          if (target && target._isDocRef) {
            const row = await readDocRaw(target.path, { bypassCache: true });
            if (!checks.has(target.path)) {
              checks.set(target.path, { path: target.path, exists: Boolean(row.exists), version: Number(row.version || 0) });
            }
            return makeDocSnapshot(target, row);
          }
          if (target && target._isQuery) {
            const rows = await runQueryRaw(target.path, target._queryState || { wheres: [], orderBys: [], startAfter: null, limit: 0 }, { bypassCache: true });
            for (const row of rows) {
              if (!checks.has(row.path)) {
                checks.set(row.path, { path: row.path, exists: true, version: Number(row.version || 0) });
              }
            }
            return makeQuerySnapshot(rows);
          }
          throw new Error('Unsupported target passed to tx.get');
        },
        create(ref, data) {
          writes.push({ op: 'create', path: ref.path, data });
          return this;
        },
        set(ref, data, options = {}) {
          writes.push({ op: 'set', path: ref.path, data, merge: Boolean(options?.merge) });
          return this;
        },
        update(ref, data) {
          writes.push({ op: 'update', path: ref.path, data });
          return this;
        },
        delete(ref) {
          writes.push({ op: 'delete', path: ref.path });
          return this;
        },
      };
      const result = await fn(tx);
      if (!writes.length) return result;
      try {
        await rpc({ command: 'commit', checks: [...checks.values()], writes });
        invalidatePaths([...checks.keys(), ...writes.map((w) => w.path)]);
        return result;
      } catch (err) {
        if ((err.firestoreCode === 'aborted' || err.code === 10) && attempt < 4) {
          attempt++;
          continue;
        }
        throw err;
      }
    }
  }

  async function recursiveDelete(colRef) {
    const colPath = normalizePath(colRef.path || colRef);
    const res = await rpc({ command: 'recursiveDelete', collection: colPath });
    invalidateCollection(colPath);
    return res;
  }

  async function health() {
    return rpc({ command: 'health' });
  }

  async function seedDocs(docs) {
    if (!Array.isArray(docs) || !docs.length) return { seeded: 0, skipped: 0 };
    let seeded = 0;
    let skipped = 0;
    for (let i = 0; i < docs.length; i += 200) {
      const chunk = docs.slice(i, i + 200);
      const res = await rpc({ command: 'seedIfAbsent', docs: chunk });
      seeded += Number(res.seeded || 0);
      skipped += Number(res.skipped || 0);
      invalidatePaths(chunk.map((d) => d.path));
    }
    return { seeded, skipped };
  }

  return {
    isCloudflareD1: true,
    doc: makeDocRef,
    collection: (path) => makeQuery(path),
    batch,
    runTransaction,
    recursiveDelete,
    health,
    seedDocs,
    settings() {},
    clearCache() {
      docCache.clear();
      queryCache.clear();
      quotaBlockedPaths.clear();
    },
    wasLegacyQuotaBlocked(path) {
      return quotaBlockedPaths.has(normalizePath(path));
    },
  };
}

module.exports = { createCloudflareD1Firestore };
