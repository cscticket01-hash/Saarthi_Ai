import { demand } from './protocol';

export interface PermanentDocRecord {
  path: string;
  collection: string;
  docId: string;
  data: Record<string, unknown>;
  version: number;
  updatedAt: number;
}

export interface SqlFilter {
  fieldPath: string;
  value: string | number;
}

export interface ListCollectionOptions {
  filters?: SqlFilter[];
  limit?: number;
}

export interface SqlAdapter {
  readonly engine: 'd1' | 'do_sqlite';
  ensureSchema(): Promise<void>;
  getRow(path: string): Promise<{ data_json: string; version: number; updated_at: number } | null>;
  getManyRows(paths: string[]): Promise<Array<{ path: string; data_json: string; version: number; updated_at: number }>>;
  listCollection(collection: string, options?: ListCollectionOptions): Promise<Array<{ path: string; doc_id: string; data_json: string; version: number; updated_at: number }>>;
  deleteByCollection(collection: string): Promise<number>;
  commitAtomic(ops: AtomicSqlOp[]): Promise<{ ok: true } | { ok: false; status: number; code: string; grpcCode?: number; message: string }>;
}

export type AtomicSqlOp =
  | { kind: 'check'; path: string; exists: boolean; version: number }
  | { kind: 'create'; path: string; collection: string; docId: string; dataJson: string; updatedAt: number }
  | { kind: 'upsert'; path: string; collection: string; docId: string; dataJson: string; expectedExists: boolean; expectedVersion: number; updatedAt: number }
  | { kind: 'delete'; path: string; expectedVersion: number };

const SCHEMA_STATEMENTS = [
  `CREATE TABLE IF NOT EXISTS permanent_docs (
    path TEXT PRIMARY KEY,
    collection TEXT NOT NULL,
    doc_id TEXT NOT NULL,
    data_json TEXT NOT NULL,
    version INTEGER NOT NULL DEFAULT 1,
    updated_at INTEGER NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS idx_perm_docs_collection ON permanent_docs(collection, doc_id)`,
];

function splitDocPath(raw: unknown): { path: string; collection: string; docId: string } {
  demand(typeof raw === 'string', 'Invalid document path', 400);
  const path = raw.replace(/^\/+|\/+$/g, '');
  demand(path.length > 0 && path.length <= 512, 'Invalid document path length', 400);
  const parts = path.split('/');
  demand(parts.length >= 2 && parts.length % 2 === 0, 'Document path must have collection/doc pairs', 400);
  demand(parts.every((p) => p.length > 0 && p !== '.' && p !== '..' && !['__proto__', 'constructor', 'prototype'].includes(p)), 'Unsafe path segment', 400);
  const docId = parts[parts.length - 1];
  const collection = parts.slice(0, -1).join('/');
  return { path, collection, docId };
}

function normalizeCollectionPath(raw: unknown): string {
  demand(typeof raw === 'string', 'Invalid collection path', 400);
  const path = raw.replace(/^\/+|\/+$/g, '');
  demand(path.length > 0 && path.length <= 400, 'Invalid collection path length', 400);
  const parts = path.split('/');
  demand(parts.length >= 1 && parts.length % 2 === 1, 'Collection path must have odd segments', 400);
  demand(parts.every((p) => p.length > 0 && p !== '.' && p !== '..' && !['__proto__', 'constructor', 'prototype'].includes(p)), 'Unsafe collection segment', 400);
  return path;
}

function isPlainObject(v: unknown): v is Record<string, unknown> {
  return !!v && typeof v === 'object' && !Array.isArray(v) && !(v instanceof Date);
}

function cloneJson<T>(v: T): T {
  return JSON.parse(JSON.stringify(v));
}

function mergeObjects(target: Record<string, unknown>, source: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = { ...target };
  for (const [k, v] of Object.entries(source)) {
    if (k === '__proto__' || k === 'constructor' || k === 'prototype') continue;
    if (isPlainObject(v) && isPlainObject(out[k])) {
      out[k] = mergeObjects(out[k] as Record<string, unknown>, v);
    } else {
      out[k] = v;
    }
  }
  return out;
}

function applyDotUpdates(target: Record<string, unknown>, updates: Record<string, unknown>): Record<string, unknown> {
  const out = cloneJson(target);
  for (const [fieldPath, val] of Object.entries(updates)) {
    const parts = fieldPath.split('.');
    if (parts.some((p) => !p || p === '__proto__' || p === 'constructor' || p === 'prototype')) {
      demand(false, 'Unsafe field path in update', 400);
    }
    let cursor: Record<string, unknown> = out;
    for (let i = 0; i < parts.length - 1; i++) {
      if (!isPlainObject(cursor[parts[i]])) {
        cursor[parts[i]] = {};
      }
      cursor = cursor[parts[i]] as Record<string, unknown>;
    }
    cursor[parts[parts.length - 1]] = val;
  }
  return out;
}

function readField(doc: { docId: string; data: Record<string, unknown> }, field: string): unknown {
  if (field === '__name__') return doc.docId;
  if (!field) return undefined;
  const parts = field.split('.');
  let cur: unknown = doc.data;
  for (const part of parts) {
    if (!isPlainObject(cur) || !Object.prototype.hasOwnProperty.call(cur, part)) {
      return undefined;
    }
    cur = cur[part];
  }
  return cur;
}

function compareValues(a: unknown, b: unknown): number {
  if (a === b) return 0;
  if (a === undefined || a === null) return -1;
  if (b === undefined || b === null) return 1;
  if (typeof a === 'boolean' && typeof b === 'boolean') return Number(a) - Number(b);
  if (typeof a === 'number' && typeof b === 'number') return a - b;
  if (typeof a === 'string' && typeof b === 'string') return a < b ? -1 : a > b ? 1 : 0;
  return String(a).localeCompare(String(b));
}

function matchesWhere(doc: { docId: string; data: Record<string, unknown> }, w: { field: string; op: string; value: unknown }): boolean {
  const actual = readField(doc, w.field);
  switch (w.op) {
    case '==':
      return actual === w.value;
    case '!=':
      return actual !== undefined && actual !== w.value;
    case '<':
      return actual !== undefined && actual !== null && compareValues(actual, w.value) < 0;
    case '<=':
      return actual !== undefined && actual !== null && compareValues(actual, w.value) <= 0;
    case '>':
      return actual !== undefined && actual !== null && compareValues(actual, w.value) > 0;
    case '>=':
      return actual !== undefined && actual !== null && compareValues(actual, w.value) >= 0;
    case 'in':
      return Array.isArray(w.value) && w.value.includes(actual);
    case 'not-in':
      return Array.isArray(w.value) && actual !== undefined && !w.value.includes(actual);
    case 'array-contains':
      return Array.isArray(actual) && actual.includes(w.value);
    case 'array-contains-any':
      return Array.isArray(actual) && Array.isArray(w.value) && w.value.some((x) => actual.includes(x));
    default:
      demand(false, `Unsupported where operator: ${w.op}`, 400);
  }
}

export function createD1SqlAdapter(db: D1Database): SqlAdapter {
  let schemaReady = false;
  return {
    engine: 'd1',
    async ensureSchema() {
      if (schemaReady) return;
      for (const stmt of SCHEMA_STATEMENTS) {
        await db.prepare(stmt).run();
      }
      schemaReady = true;
    },
    async getRow(path: string) {
      await this.ensureSchema();
      const row = await db
        .prepare('SELECT data_json, version, updated_at FROM permanent_docs WHERE path = ?')
        .bind(path)
        .first<{ data_json: string; version: number; updated_at: number }>();
      return row ?? null;
    },
    async getManyRows(paths: string[]) {
      await this.ensureSchema();
      if (!paths.length) return [];
      const out: Array<{ path: string; data_json: string; version: number; updated_at: number }> = [];
      for (let i = 0; i < paths.length; i += 80) {
        const chunk = paths.slice(i, i + 80);
        const placeholders = chunk.map(() => '?').join(',');
        const res = await db
          .prepare(`SELECT path, data_json, version, updated_at FROM permanent_docs WHERE path IN (${placeholders})`)
          .bind(...chunk)
          .all<{ path: string; data_json: string; version: number; updated_at: number }>();
        if (res.results) out.push(...res.results);
      }
      return out;
    },
    async listCollection(collection: string, options?: ListCollectionOptions) {
      await this.ensureSchema();
      const clauses = ['collection = ?'];
      const binds: unknown[] = [collection];
      for (const f of options?.filters ?? []) {
        clauses.push('json_extract(data_json, ?) = ?');
        binds.push(f.fieldPath, f.value);
      }
      let sql = `SELECT path, doc_id, data_json, version, updated_at FROM permanent_docs WHERE ${clauses.join(' AND ')}`;
      if (options?.limit && options.limit > 0) {
        sql += ' ORDER BY doc_id ASC LIMIT ?';
        binds.push(options.limit);
      }
      const res = await db
        .prepare(sql)
        .bind(...binds)
        .all<{ path: string; doc_id: string; data_json: string; version: number; updated_at: number }>();
      return res.results ?? [];
    },
    async deleteByCollection(collection: string) {
      await this.ensureSchema();
      const r1 = await db.prepare('DELETE FROM permanent_docs WHERE collection = ? OR path LIKE ?').bind(collection, `${collection}/%`).run();
      return Number(r1.meta?.changes ?? 0);
    },
    async commitAtomic(ops: AtomicSqlOp[]) {
      await this.ensureSchema();
      const checkPaths = [...new Set(ops.map((o) => o.path))];
      const existingRows = await this.getManyRows(checkPaths);
      const existingMap = new Map(existingRows.map((r) => [r.path, r]));

      for (const op of ops) {
        const cur = existingMap.get(op.path);
        if (op.kind === 'check') {
          if (Boolean(cur) !== op.exists || (cur && cur.version !== op.version)) {
            return { ok: false, status: 409, code: 'ABORTED', message: 'Transaction version conflict' };
          }
        } else if (op.kind === 'create') {
          if (cur) {
            return { ok: false, status: 409, code: 'ALREADY_EXISTS', grpcCode: 6, message: `Document already exists: ${op.path}` };
          }
        } else if (op.kind === 'upsert' && op.expectedExists) {
          if (!cur) {
            return { ok: false, status: 404, code: 'NOT_FOUND', grpcCode: 5, message: `Document not found: ${op.path}` };
          }
          if (cur.version !== op.expectedVersion) {
            return { ok: false, status: 409, code: 'ABORTED', message: 'Concurrent update conflict' };
          }
        } else if (op.kind === 'delete' && cur && cur.version !== op.expectedVersion) {
          return { ok: false, status: 409, code: 'ABORTED', message: 'Concurrent delete conflict' };
        }
      }

      const stmts: D1PreparedStatement[] = [];
      for (const op of ops) {
        if (op.kind === 'check') continue;
        if (op.kind === 'create') {
          stmts.push(
            db
              .prepare('INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at) VALUES(?, ?, ?, ?, 1, ?)')
              .bind(op.path, op.collection, op.docId, op.dataJson, op.updatedAt),
          );
        } else if (op.kind === 'upsert') {
          if (op.expectedExists) {
            stmts.push(
              db
                .prepare('UPDATE permanent_docs SET data_json = ?, version = version + 1, updated_at = ? WHERE path = ? AND version = ?')
                .bind(op.dataJson, op.updatedAt, op.path, op.expectedVersion),
            );
          } else {
            stmts.push(
              db
                .prepare(
                  `INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at)
                   VALUES(?, ?, ?, ?, 1, ?)
                   ON CONFLICT(path) DO UPDATE SET data_json = excluded.data_json, version = permanent_docs.version + 1, updated_at = excluded.updated_at`,
                )
                .bind(op.path, op.collection, op.docId, op.dataJson, op.updatedAt),
            );
          }
        } else if (op.kind === 'delete') {
          stmts.push(db.prepare('DELETE FROM permanent_docs WHERE path = ?').bind(op.path));
        }
      }
      if (!stmts.length) return { ok: true };
      try {
        const results = await db.batch(stmts);
        let idx = 0;
        for (const op of ops) {
          if (op.kind === 'check') continue;
          const res = results[idx++];
          if (op.kind === 'upsert' && op.expectedExists && Number(res?.meta?.changes ?? 0) !== 1) {
            return { ok: false, status: 409, code: 'ABORTED', message: 'Concurrent CAS mismatch' };
          }
        }
        return { ok: true };
      } catch (err) {
        const msg = String((err as Error)?.message || '');
        if (/UNIQUE constraint|PRIMARY KEY/i.test(msg)) {
          return { ok: false, status: 409, code: 'ALREADY_EXISTS', grpcCode: 6, message: 'Document already exists' };
        }
        throw err;
      }
    },
  };
}

export function createDoSqlAdapter(storage: DurableObjectStorage): SqlAdapter {
  let schemaReady = false;
  return {
    engine: 'do_sqlite',
    async ensureSchema() {
      if (schemaReady) return;
      for (const stmt of SCHEMA_STATEMENTS) {
        storage.sql.exec(stmt);
      }
      schemaReady = true;
    },
    async getRow(path: string) {
      await this.ensureSchema();
      const row = storage.sql
        .exec<{ data_json: string; version: number; updated_at: number }>(
          'SELECT data_json, version, updated_at FROM permanent_docs WHERE path = ?',
          path,
        )
        .toArray()[0];
      return row ?? null;
    },
    async getManyRows(paths: string[]) {
      await this.ensureSchema();
      const out: Array<{ path: string; data_json: string; version: number; updated_at: number }> = [];
      for (const p of paths) {
        const row = storage.sql
          .exec<{ path: string; data_json: string; version: number; updated_at: number }>(
            'SELECT path, data_json, version, updated_at FROM permanent_docs WHERE path = ?',
            p,
          )
          .toArray()[0];
        if (row) out.push(row);
      }
      return out;
    },
    async listCollection(collection: string, options?: ListCollectionOptions) {
      await this.ensureSchema();
      const clauses = ['collection = ?'];
      const binds: unknown[] = [collection];
      for (const f of options?.filters ?? []) {
        clauses.push('json_extract(data_json, ?) = ?');
        binds.push(f.fieldPath, f.value);
      }
      let sql = `SELECT path, doc_id, data_json, version, updated_at FROM permanent_docs WHERE ${clauses.join(' AND ')}`;
      if (options?.limit && options.limit > 0) {
        sql += ' ORDER BY doc_id ASC LIMIT ?';
        binds.push(options.limit);
      }
      return storage.sql
        .exec<{ path: string; doc_id: string; data_json: string; version: number; updated_at: number }>(
          sql,
          ...binds,
        )
        .toArray();
    },
    async deleteByCollection(collection: string) {
      await this.ensureSchema();
      storage.sql.exec('DELETE FROM permanent_docs WHERE collection = ? OR path LIKE ?', collection, `${collection}/%`);
      return 1;
    },
    async commitAtomic(ops: AtomicSqlOp[]) {
      await this.ensureSchema();
      return storage.transactionSync(() => {
        for (const op of ops) {
          const cur = storage.sql
            .exec<{ version: number }>('SELECT version FROM permanent_docs WHERE path = ?', op.path)
            .toArray()[0];
          if (op.kind === 'check') {
            if (Boolean(cur) !== op.exists || (cur && cur.version !== op.version)) {
              return { ok: false as const, status: 409, code: 'ABORTED', message: 'Transaction version conflict' };
            }
          } else if (op.kind === 'create') {
            if (cur) {
              return { ok: false as const, status: 409, code: 'ALREADY_EXISTS', grpcCode: 6, message: `Document already exists: ${op.path}` };
            }
          } else if (op.kind === 'upsert' && op.expectedExists) {
            if (!cur) {
              return { ok: false as const, status: 404, code: 'NOT_FOUND', grpcCode: 5, message: `Document not found: ${op.path}` };
            }
            if (cur.version !== op.expectedVersion) {
              return { ok: false as const, status: 409, code: 'ABORTED', message: 'Concurrent update conflict' };
            }
          } else if (op.kind === 'delete' && cur && cur.version !== op.expectedVersion) {
            return { ok: false as const, status: 409, code: 'ABORTED', message: 'Concurrent delete conflict' };
          }
        }
        for (const op of ops) {
          if (op.kind === 'check') continue;
          if (op.kind === 'create') {
            storage.sql.exec(
              'INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at) VALUES(?, ?, ?, ?, 1, ?)',
              op.path,
              op.collection,
              op.docId,
              op.dataJson,
              op.updatedAt,
            );
          } else if (op.kind === 'upsert') {
            storage.sql.exec(
              `INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at)
               VALUES(?, ?, ?, ?, 1, ?)
               ON CONFLICT(path) DO UPDATE SET data_json = excluded.data_json, version = permanent_docs.version + 1, updated_at = excluded.updated_at`,
              op.path,
              op.collection,
              op.docId,
              op.dataJson,
              op.updatedAt,
            );
          } else if (op.kind === 'delete') {
            storage.sql.exec('DELETE FROM permanent_docs WHERE path = ?', op.path);
          }
        }
        return { ok: true as const };
      });
    },
  };
}

export async function handlePermanentD1Request(adapter: SqlAdapter, body: Record<string, unknown>): Promise<{ status: number; body: Record<string, unknown> }> {
  const command = String(body?.command || '');

  if (command === 'health') {
    await adapter.ensureSchema();
    return { status: 200, body: { success: true, ready: true, engine: adapter.engine, permanentStore: 'cloudflare_d1_v1' } };
  }

  if (command === 'get') {
    const { path, docId } = splitDocPath(body.path);
    const row = await adapter.getRow(path);
    if (!row) {
      return { status: 200, body: { success: true, exists: false, path, id: docId, data: null, version: 0 } };
    }
    return {
      status: 200,
      body: { success: true, exists: true, path, id: docId, data: JSON.parse(row.data_json), version: row.version },
    };
  }

  if (command === 'mget') {
    demand(Array.isArray(body.paths) && body.paths.length <= 200, 'paths array (max 200) required', 400);
    const parsed = body.paths.map((p) => splitDocPath(p));
    const rows = await adapter.getManyRows(parsed.map((p) => p.path));
    const rowMap = new Map(rows.map((r) => [r.path, r]));
    return {
      status: 200,
      body: {
        success: true,
        docs: parsed.map((p) => {
          const r = rowMap.get(p.path);
          return r
            ? { exists: true, path: p.path, id: p.docId, data: JSON.parse(r.data_json), version: r.version }
            : { exists: false, path: p.path, id: p.docId, data: null, version: 0 };
        }),
      },
    };
  }

  if (command === 'query') {
    const collection = normalizeCollectionPath(body.collection);
    const wheres = Array.isArray(body.wheres) ? (body.wheres as Array<{ field: string; op: string; value: unknown }>) : [];
    const orderBys = Array.isArray(body.orderBys) ? (body.orderBys as Array<{ field: string; dir?: string }>) : [];
    const limit = typeof body.limit === 'number' && Number.isInteger(body.limit) && body.limit > 0 ? Math.min(body.limit, 5000) : 0;
    const sqlFilters: SqlFilter[] = [];
    for (const w of wheres) {
      if (
        w.op === '==' &&
        typeof w.field === 'string' &&
        /^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*$/.test(w.field) &&
        (typeof w.value === 'string' || (typeof w.value === 'number' && Number.isFinite(w.value)))
      ) {
        sqlFilters.push({ fieldPath: `$.${w.field}`, value: w.value });
      }
    }
    const sqlLimit =
      orderBys.length === 0 &&
      (body.startAfter === undefined || body.startAfter === null) &&
      limit > 0 &&
      sqlFilters.length === wheres.length
        ? limit
        : undefined;
    const rawRows = await adapter.listCollection(collection, {
      filters: sqlFilters,
      limit: sqlLimit,
    });
    let docs = rawRows.map((r) => ({
      path: r.path,
      id: r.doc_id,
      docId: r.doc_id,
      version: r.version,
      data: JSON.parse(r.data_json) as Record<string, unknown>,
    }));
    if (wheres.length) {
      docs = docs.filter((d) => wheres.every((w) => matchesWhere(d, w)));
    }
    if (orderBys.length) {
      docs.sort((a, b) => {
        for (const o of orderBys) {
          const cmp = compareValues(readField(a, o.field), readField(b, o.field));
          if (cmp !== 0) return String(o.dir || 'asc').toLowerCase() === 'desc' ? -cmp : cmp;
        }
        return compareValues(a.docId, b.docId);
      });
    } else {
      docs.sort((a, b) => compareValues(a.docId, b.docId));
    }
    if (body.startAfter !== undefined && body.startAfter !== null) {
      const sa = body.startAfter as { id?: string; path?: string; values?: unknown[] };
      if (typeof sa.path === 'string' || typeof sa.id === 'string') {
        const idx = docs.findIndex((d) => (sa.path ? d.path === sa.path : d.id === sa.id));
        if (idx >= 0) docs = docs.slice(idx + 1);
      } else if (Array.isArray(sa.values) && orderBys.length) {
        docs = docs.filter((d) => {
          for (let i = 0; i < orderBys.length && i < sa.values!.length; i++) {
            const cmp = compareValues(readField(d, orderBys[i].field), sa.values![i]);
            if (cmp !== 0) return String(orderBys[i].dir || 'asc').toLowerCase() === 'desc' ? cmp < 0 : cmp > 0;
          }
          return false;
        });
      }
    }
    if (limit > 0) {
      docs = docs.slice(0, limit);
    }
    return {
      status: 200,
      body: {
        success: true,
        docs: docs.map((d) => ({ exists: true, path: d.path, id: d.id, data: d.data, version: d.version })),
      },
    };
  }

  if (command === 'commit') {
    const checks = Array.isArray(body.checks) ? (body.checks as Array<{ path: string; exists: boolean; version: number }>) : [];
    const writes = Array.isArray(body.writes)
      ? (body.writes as Array<{ op: 'create' | 'set' | 'update' | 'delete'; path: string; data?: Record<string, unknown>; merge?: boolean }>)
      : [];
    demand(checks.length <= 200 && writes.length <= 500, 'Commit batch too large', 400);

    const parsedWrites = writes.map((w) => ({ ...w, ...splitDocPath(w.path) }));
    const needReadPaths = [...new Set([...checks.map((c) => splitDocPath(c.path).path), ...parsedWrites.map((w) => w.path)])];
    const currentRows = await adapter.getManyRows(needReadPaths);
    const currentMap = new Map(currentRows.map((r) => [r.path, r]));
    const now = Date.now();
    const sqlOps: AtomicSqlOp[] = [];

    for (const c of checks) {
      const p = splitDocPath(c.path).path;
      const cur = currentMap.get(p);
      if (Boolean(cur) !== Boolean(c.exists) || (cur && cur.version !== Number(c.version || 0))) {
        return { status: 409, body: { success: false, code: 'ABORTED', message: 'Transaction version conflict' } };
      }
      sqlOps.push({ kind: 'check', path: p, exists: Boolean(c.exists), version: Number(c.version || 0) });
    }

    // Fold multiple writes to the same path sequentially in order.
    const working = new Map<string, { exists: boolean; data: Record<string, unknown>; initialExists: boolean; initialVersion: number }>();
    for (const w of parsedWrites) {
      if (!working.has(w.path)) {
        const cur = currentMap.get(w.path);
        working.set(w.path, {
          exists: Boolean(cur),
          data: cur ? JSON.parse(cur.data_json) : {},
          initialExists: Boolean(cur),
          initialVersion: cur ? cur.version : 0,
        });
      }
      const state = working.get(w.path)!;
      if (w.op === 'create') {
        if (state.exists) {
          return { status: 409, body: { success: false, code: 'ALREADY_EXISTS', grpcCode: 6, message: `Document already exists: ${w.path}` } };
        }
        demand(isPlainObject(w.data), 'create requires object data', 400);
        state.exists = true;
        state.data = cloneJson(w.data);
        sqlOps.push({
          kind: 'create',
          path: w.path,
          collection: w.collection,
          docId: w.docId,
          dataJson: JSON.stringify(state.data),
          updatedAt: now,
        });
      } else if (w.op === 'set') {
        demand(isPlainObject(w.data), 'set requires object data', 400);
        state.data = w.merge && state.exists ? mergeObjects(state.data, w.data) : cloneJson(w.data);
        state.exists = true;
        sqlOps.push({
          kind: 'upsert',
          path: w.path,
          collection: w.collection,
          docId: w.docId,
          dataJson: JSON.stringify(state.data),
          expectedExists: state.initialExists,
          expectedVersion: state.initialVersion,
          updatedAt: now,
        });
      } else if (w.op === 'update') {
        if (!state.exists) {
          return { status: 404, body: { success: false, code: 'NOT_FOUND', grpcCode: 5, message: `Document not found: ${w.path}` } };
        }
        demand(isPlainObject(w.data), 'update requires object data', 400);
        state.data = applyDotUpdates(state.data, w.data);
        sqlOps.push({
          kind: 'upsert',
          path: w.path,
          collection: w.collection,
          docId: w.docId,
          dataJson: JSON.stringify(state.data),
          expectedExists: true,
          expectedVersion: state.initialVersion,
          updatedAt: now,
        });
      } else if (w.op === 'delete') {
        state.exists = false;
        state.data = {};
        sqlOps.push({
          kind: 'delete',
          path: w.path,
          expectedVersion: state.initialVersion,
        });
      } else {
        demand(false, `Unsupported write op: ${w.op}`, 400);
      }
    }

    const res = await adapter.commitAtomic(sqlOps);
    if (!res.ok) {
      return { status: res.status, body: { success: false, code: res.code, ...(res.grpcCode ? { grpcCode: res.grpcCode } : {}), message: res.message } };
    }
    return { status: 200, body: { success: true, committed: parsedWrites.length } };
  }

  if (command === 'recursiveDelete') {
    const collection = normalizeCollectionPath(body.collection);
    const deleted = await adapter.deleteByCollection(collection);
    return { status: 200, body: { success: true, deleted } };
  }

  if (command === 'seedIfAbsent') {
    demand(Array.isArray(body.docs) && body.docs.length <= 200, 'docs array (max 200) required', 400);
    const parsed = (body.docs as Array<{ path: string; data: Record<string, unknown> }>).map((d) => ({
      ...splitDocPath(d.path),
      data: d.data,
    }));
    const existing = await adapter.getManyRows(parsed.map((p) => p.path));
    const existingSet = new Set(existing.map((r) => r.path));
    const now = Date.now();
    const sqlOps: AtomicSqlOp[] = [];
    for (const p of parsed) {
      if (existingSet.has(p.path)) continue;
      demand(isPlainObject(p.data), 'seedIfAbsent requires object data', 400);
      sqlOps.push({
        kind: 'create',
        path: p.path,
        collection: p.collection,
        docId: p.docId,
        dataJson: JSON.stringify(p.data),
        updatedAt: now,
      });
    }
    if (sqlOps.length) {
      await adapter.commitAtomic(sqlOps);
    }
    return { status: 200, body: { success: true, seeded: sqlOps.length, skipped: parsed.length - sqlOps.length } };
  }

  demand(false, `Unknown permanent D1 command: ${command}`, 400);
}
