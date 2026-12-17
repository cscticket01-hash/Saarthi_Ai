import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { Miniflare, convertV4MiniflareOptions } from 'miniflare';

const key = 'development-only-not-a-production-secret-0000';
const workerScriptPath = fileURLToPath(new URL('../dist/worker.js', import.meta.url));

function signHeaders(body) {
  const time = String(Date.now());
  return {
    'content-type': 'application/json',
    'x-vidya-time': time,
    'x-vidya-signature': createHmac('sha256', key).update(time + '\n' + body).digest('hex'),
  };
}

const mfDoOnly = new Miniflare(
  convertV4MiniflareOptions({
    workers: [
      {
        name: 'sync',
        modules: true,
        scriptPath: workerScriptPath,
        compatibilityDate: '2026-10-28',
        compatibilityFlags: ['nodejs_compat'],
        durableObjects: { LANES: { className: 'SyncLane', useSQLite: true } },
        bindings: { EDGE_KEY: key, BROKER_URL: 'https://broker.invalid/school-cloud' },
      },
    ],
  }),
);

const mfWithD1 = new Miniflare(
  convertV4MiniflareOptions({
    workers: [
      {
        name: 'sync',
        modules: true,
        scriptPath: workerScriptPath,
        compatibilityDate: '2026-10-28',
        compatibilityFlags: ['nodejs_compat'],
        durableObjects: { LANES: { className: 'SyncLane', useSQLite: true } },
        d1Databases: { PERMANENT_DB: '00000000-0000-0000-0000-000000000001' },
        bindings: { EDGE_KEY: key, BROKER_URL: 'https://broker.invalid/school-cloud' },
      },
    ],
  }),
);

after(async () => {
  await mfDoOnly.dispose();
  await mfWithD1.dispose();
});

async function d1Rpc(mf, bodyObj) {
  const body = JSON.stringify(bodyObj);
  const r = await mf.dispatchFetch('https://worker.invalid/d1-internal', {
    method: 'POST',
    headers: signHeaders(body),
    body,
  });
  return { status: r.status, ...(await r.json()) };
}

test('/d1-internal rejects unsigned requests', async () => {
  const r = await mfDoOnly.dispatchFetch('https://worker.invalid/d1-internal', {
    method: 'POST',
    body: JSON.stringify({ command: 'health' }),
  });
  assert.equal(r.status, 401);
});

for (const [label, mf, expectedEngine] of [
  ['DO SQLite fallback', mfDoOnly, 'do_sqlite'],
  ['Cloudflare D1 binding', mfWithD1, 'd1'],
]) {
  test(`permanent store (${label}) handles CRUD, CAS transactions, queries, and recursiveDelete`, async () => {
    const h = await d1Rpc(mf, { command: 'health' });
    assert.equal(h.status, 200);
    assert.equal(h.engine, expectedEngine);

    // Create + conflict
    const c1 = await d1Rpc(mf, {
      command: 'commit',
      writes: [
        {
          op: 'create',
          path: 'school_memberships/uid_1',
          data: { schoolId: 'vs-' + 'a'.repeat(32), role: 'school_admin', active: true, managed: true },
        },
        {
          op: 'create',
          path: 'school_entitlements/' + 'vs-' + 'a'.repeat(32),
          data: { active: true, blocked: false, status: 'trial', expiresAt: 2000 },
        },
      ],
    });
    assert.equal(c1.status, 200);

    const dup = await d1Rpc(mf, {
      command: 'commit',
      writes: [{ op: 'create', path: 'school_memberships/uid_1', data: { role: 'other' } }],
    });
    assert.equal(dup.status, 409);
    assert.equal(dup.code, 'ALREADY_EXISTS');

    // Read & mget
    const g1 = await d1Rpc(mf, { command: 'get', path: 'school_memberships/uid_1' });
    assert.equal(g1.exists, true);
    assert.equal(g1.version, 1);
    assert.equal(g1.data.role, 'school_admin');

    const mg = await d1Rpc(mf, {
      command: 'mget',
      paths: ['school_memberships/uid_1', 'school_memberships/missing'],
    });
    assert.equal(mg.docs[0].exists, true);
    assert.equal(mg.docs[1].exists, false);

    // Conditional update + CAS version check
    const stale = await d1Rpc(mf, {
      command: 'commit',
      checks: [{ path: 'school_memberships/uid_1', exists: true, version: 99 }],
      writes: [{ op: 'update', path: 'school_memberships/uid_1', data: { active: false } }],
    });
    assert.equal(stale.status, 409);

    const upd = await d1Rpc(mf, {
      command: 'commit',
      checks: [{ path: 'school_memberships/uid_1', exists: true, version: 1 }],
      writes: [
        { op: 'update', path: 'school_memberships/uid_1', data: { 'meta.lastLogin': 1234 } },
        { op: 'set', path: 'school_storage_private/vs-' + 'a'.repeat(32), data: { mode: 'oauth_drive', ready: true }, merge: true },
      ],
    });
    assert.equal(upd.status, 200);

    const g2 = await d1Rpc(mf, { command: 'get', path: 'school_memberships/uid_1' });
    assert.equal(g2.version, 2);
    assert.equal(g2.data.meta.lastLogin, 1234);

    // Queries, ordering, startAfter, limit, recursiveDelete, seedIfAbsent
    await d1Rpc(mf, {
      command: 'seedIfAbsent',
      docs: [
        { path: 'platform_complaints/c1/messages/m1', data: { body: 'one', ts: 10 } },
        { path: 'platform_complaints/c1/messages/m2', data: { body: 'two', ts: 20 } },
        { path: 'platform_complaints/c1/messages/m3', data: { body: 'three', ts: 30 } },
      ],
    });
    const q1 = await d1Rpc(mf, {
      command: 'query',
      collection: 'platform_complaints/c1/messages',
      orderBys: [{ field: 'ts', dir: 'desc' }],
      limit: 2,
    });
    assert.deepEqual(
      q1.docs.map((d) => d.id),
      ['m3', 'm2'],
    );
    const q2 = await d1Rpc(mf, {
      command: 'query',
      collection: 'platform_complaints/c1/messages',
      orderBys: [{ field: 'ts', dir: 'desc' }],
      startAfter: { id: 'm2' },
      limit: 2,
    });
    assert.deepEqual(
      q2.docs.map((d) => d.id),
      ['m1'],
    );

    const del = await d1Rpc(mf, { command: 'recursiveDelete', collection: 'platform_complaints/c1/messages' });
    assert.equal(del.status, 200);
    const qAfter = await d1Rpc(mf, { command: 'query', collection: 'platform_complaints/c1/messages' });
    assert.equal(qAfter.docs.length, 0);
  });
}
