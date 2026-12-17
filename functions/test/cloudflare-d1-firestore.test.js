'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createHmac, randomBytes } = require('node:crypto');
const { createCloudflareD1Firestore } = require('../cloudflare-d1-firestore');
const { createManagedSchools } = require('../managed-schools');

const workerKey = 'development-only-not-a-production-secret-0000';
const encKey = randomBytes(32).toString('hex');

function createInMemoryD1WorkerFetch() {
  const rows = new Map(); // path -> { path, collection, doc_id, data_json, version, updated_at }
  let callCount = 0;

  const isObj = (v) => v && typeof v === 'object' && !Array.isArray(v);
  const mergeObj = (t, s) => {
    const out = { ...t };
    for (const [k, v] of Object.entries(s)) {
      if (isObj(v) && isObj(out[k])) out[k] = mergeObj(out[k], v);
      else out[k] = v;
    }
    return out;
  };
  const readField = (doc, field) => {
    if (field === '__name__') return doc.doc_id;
    return String(field || '')
      .split('.')
      .reduce((acc, p) => (isObj(acc) && Object.prototype.hasOwnProperty.call(acc, p) ? acc[p] : undefined), doc.data);
  };

  return {
    get calls() {
      return callCount;
    },
    rows,
    async fetchImpl(url, options) {
      callCount++;
      assert.equal(new URL(url).pathname, '/d1-internal');
      const sig = options.headers['X-Vidya-Signature'];
      const ts = options.headers['X-Vidya-Time'];
      const expected = createHmac('sha256', workerKey).update(ts + '\n' + options.body).digest('hex');
      assert.equal(sig, expected);

      const b = JSON.parse(options.body);
      const reply = (status, obj) => ({
        ok: status >= 200 && status < 300,
        status,
        async text() {
          return JSON.stringify(obj);
        },
      });

      if (b.command === 'health') return reply(200, { success: true, ready: true, engine: 'd1' });
      if (b.command === 'get') {
        const r = rows.get(b.path);
        return reply(
          200,
          r
            ? { success: true, exists: true, path: r.path, id: r.doc_id, data: JSON.parse(r.data_json), version: r.version }
            : { success: true, exists: false, path: b.path, id: b.path.split('/').pop(), data: null, version: 0 },
        );
      }
      if (b.command === 'query') {
        let list = [...rows.values()]
          .filter((r) => r.collection === b.collection)
          .map((r) => ({ ...r, data: JSON.parse(r.data_json) }));
        for (const w of b.wheres || []) {
          list = list.filter((d) => {
            const val = readField(d, w.field);
            if (w.op === '==') return val === w.value;
            if (w.op === '<=') return val <= w.value;
            if (w.op === '>=') return val >= w.value;
            return true;
          });
        }
        for (const o of [...(b.orderBys || [])].reverse()) {
          list.sort((x, y) => {
            const av = readField(x, o.field);
            const bv = readField(y, o.field);
            const cmp = av < bv ? -1 : av > bv ? 1 : 0;
            return String(o.dir || 'asc').toLowerCase() === 'desc' ? -cmp : cmp;
          });
        }
        if (b.limit > 0) list = list.slice(0, b.limit);
        return reply(200, {
          success: true,
          docs: list.map((d) => ({ exists: true, path: d.path, id: d.doc_id, data: d.data, version: d.version })),
        });
      }
      if (b.command === 'commit') {
        for (const c of b.checks || []) {
          const cur = rows.get(c.path);
          if (Boolean(cur) !== Boolean(c.exists) || (cur && cur.version !== c.version)) {
            return reply(409, { success: false, code: 'ABORTED', message: 'Conflict' });
          }
        }
        for (const w of b.writes || []) {
          const parts = w.path.split('/');
          const docId = parts[parts.length - 1];
          const collection = parts.slice(0, -1).join('/');
          const cur = rows.get(w.path);
          if (w.op === 'create') {
            if (cur) return reply(409, { success: false, code: 'ALREADY_EXISTS', grpcCode: 6, message: 'Exists' });
            rows.set(w.path, { path: w.path, collection, doc_id: docId, data_json: JSON.stringify(w.data), version: 1, updated_at: Date.now() });
          } else if (w.op === 'set') {
            const next = w.merge && cur ? mergeObj(JSON.parse(cur.data_json), w.data) : w.data;
            rows.set(w.path, { path: w.path, collection, doc_id: docId, data_json: JSON.stringify(next), version: (cur?.version || 0) + 1, updated_at: Date.now() });
          } else if (w.op === 'update') {
            if (!cur) return reply(404, { success: false, code: 'NOT_FOUND', grpcCode: 5, message: 'Missing' });
            rows.set(w.path, { path: w.path, collection, doc_id: docId, data_json: JSON.stringify(mergeObj(JSON.parse(cur.data_json), w.data)), version: cur.version + 1, updated_at: Date.now() });
          } else if (w.op === 'delete') {
            rows.delete(w.path);
          }
        }
        return reply(200, { success: true });
      }
      if (b.command === 'seedIfAbsent') {
        let seeded = 0;
        for (const d of b.docs || []) {
          if (rows.has(d.path)) continue;
          const parts = d.path.split('/');
          rows.set(d.path, {
            path: d.path,
            collection: parts.slice(0, -1).join('/'),
            doc_id: parts[parts.length - 1],
            data_json: JSON.stringify(d.data),
            version: 1,
            updated_at: Date.now(),
          });
          seeded++;
        }
        return reply(200, { success: true, seeded, skipped: (b.docs || []).length - seeded });
      }
      if (b.command === 'recursiveDelete') {
        for (const [k, r] of rows) {
          if (r.collection === b.collection || k.startsWith(b.collection + '/')) rows.delete(k);
        }
        return reply(200, { success: true });
      }
      return reply(400, { success: false, message: 'Unknown' });
    },
  };
}

test('Cloudflare D1 adapter serves managed schools, caches reads cleanly, and survives Firestore quota outage', async () => {
  const mockWorker = createInMemoryD1WorkerFetch();
  // Simulated quota-exhausted legacy Firestore DB
  const exhaustedFirestore = {
    doc() {
      return {
        async get() {
          const e = new Error('8 RESOURCE_EXHAUSTED: Quota exceeded');
          e.code = 8;
          throw e;
        },
      };
    },
  };

  const d1Db = createCloudflareD1Firestore({
    url: 'https://worker.example/',
    key: workerKey,
    fetchImpl: mockWorker.fetchImpl,
    legacyDb: exhaustedFirestore,
    hydrateFromLegacy: true,
    cacheTtlMs: 30000,
    snapshotPollMs: 0,
  });

  // 1. Exhausted legacy Firestore must NOT fail D1 health or missing reads
  const h = await d1Db.health();
  assert.equal(h.engine, 'd1');
  const miss = await d1Db.doc('_central_staging_health/runtime').get();
  assert.equal(miss.exists, false);

  // 2. Full createManagedSchools flow running completely on Cloudflare D1
  const users = new Map([['dev-uid', { uid: 'dev-uid', developer: true }]]);
  const auth = {
    async verifyIdToken(tok) {
      if (!users.has(tok)) throw new Error('bad token');
      return users.get(tok);
    },
    async createUser({ email }) {
      const uid = 'uid-' + email.split('@')[0];
      users.set(uid, { uid, auth_time: Math.floor(Date.now() / 1000) });
      return { uid };
    },
    async getUser(uid) {
      return users.get(uid) || { uid };
    },
  };

  const managed = createManagedSchools({
    auth,
    db: d1Db,
    projectId: 'saarthi-ai-df12b',
    encryptionKey: encKey,
    googleOAuth: { clientId: 'cid.apps.googleusercontent.com', clientSecret: 'sec' },
    fetchImpl: async () => ({
      ok: true,
      status: 200,
      async json() {
        return { access_token: 'acc', email: 's@gmail.com', id: 'drv-1', files: [] };
      },
      async text() {
        return JSON.stringify({ access_token: 'acc', email: 's@gmail.com', id: 'drv-1', files: [] });
      },
    }),
  });

  const created = await managed({
    method: 'POST',
    headers: { authorization: 'Bearer dev-uid' },
    body: { action: 'developer/managed/create', schoolName: 'Sunrise Academy', email: 'sunrise@gmail.com', password: 'Password123456' },
  });
  assert.equal(created.success, true);
  const schoolId = created.schoolId;

  const session = await managed({
    method: 'POST',
    headers: { authorization: 'Bearer uid-sunrise' },
    body: { action: 'managed/session', schoolId },
  });
  assert.equal(session.allowed, true);
  assert.equal(session.schoolId, schoolId);

  // Send & list developer notifications through Cloudflare D1
  await managed({
    method: 'POST',
    headers: { authorization: 'Bearer dev-uid' },
    body: { action: 'developer/managed/notifications/send', audience: 'all', title: 'Update', message: 'Welcome to Cloudflare' },
  });
  const schoolNotices = await managed({
    method: 'POST',
    headers: { authorization: 'Bearer uid-sunrise' },
    body: { action: 'managed/notifications/list', schoolId },
  });
  assert.equal(schoolNotices.messages.length, 1);
  assert.equal(schoolNotices.messages[0].title, 'Update');

  // Public status check via D1 (no Firestore calls)
  const blk = await managed({
    method: 'POST',
    headers: {},
    body: { action: 'managed/platform/status', kind: 'block', id: schoolId },
  });
  assert.equal(blk.blocked, false);

  // Cache hit verification: consecutive read of platform_schools hits RAM cache without incrementing Worker calls
  const beforeCalls = mockWorker.calls;
  await d1Db.doc('platform_schools/' + schoolId).get();
  await d1Db.doc('platform_schools/' + schoolId).get();
  assert.equal(mockWorker.calls - beforeCalls, 1);
});

test('migrate-firestore-to-d1 seeds existing Firestore docs safely without overwriting newer D1 records', async () => {
  const mockWorker = createInMemoryD1WorkerFetch();
  const legacyFirestore = {
    collection(name) {
      return {
        async get() {
          if (name === 'platform_schools') {
            return {
              docs: [
                { id: 'vs-' + '1'.repeat(32), data: () => ({ schoolId: 'vs-' + '1'.repeat(32), name: 'Old School', managed: true }) },
                { id: 'vs-' + '2'.repeat(32), data: () => ({ schoolId: 'vs-' + '2'.repeat(32), name: 'Legacy Two', managed: true }) },
              ],
            };
          }
          return { docs: [] };
        },
      };
    },
  };

  const d1Db = createCloudflareD1Firestore({
    url: 'https://worker.example/',
    key: workerKey,
    fetchImpl: mockWorker.fetchImpl,
    legacyDb: legacyFirestore,
    hydrateFromLegacy: false,
    snapshotPollMs: 0,
  });

  // Pre-seed newer version of school 1 in D1
  await d1Db.doc('platform_schools/vs-' + '1'.repeat(32)).set({ schoolId: 'vs-' + '1'.repeat(32), name: 'Newer In D1', managed: true });

  const auth = {
    async verifyIdToken() {
      return { uid: 'dev-uid', developer: true };
    },
  };
  const managed = createManagedSchools({ auth, db: d1Db, legacyDb: legacyFirestore, projectId: 'saarthi-ai-df12b', encryptionKey: encKey });
  const mig = await managed({
    method: 'POST',
    headers: { authorization: 'Bearer dev' },
    body: { action: 'developer/managed/migrate-firestore-to-d1', collections: ['platform_schools'] },
  });
  assert.equal(mig.migrated.platform_schools.seeded, 1);
  assert.equal(mig.migrated.platform_schools.skipped, 1);
  const s1 = await d1Db.doc('platform_schools/vs-' + '1'.repeat(32)).get();
  assert.equal(s1.data().name, 'Newer In D1');
  const s2 = await d1Db.doc('platform_schools/vs-' + '2'.repeat(32)).get();
  assert.equal(s2.data().name, 'Legacy Two');
});
