'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createHash, randomBytes } = require('node:crypto');
const { createOAuthDriveStorage } = require('../oauth-drive-storage');
const { fixture, A, B, key } = require('./helpers/managed-school-broker');
const { unprotect } = require('../managed-schools');

function createMockDriveServer() {
  const files = new Map();
  let seq = 0;

  function parseMultipart(bodyBuffer, contentType) {
    const m = String(contentType || '').match(/boundary=([^\s;]+)/);
    assert(m, 'Missing multipart boundary');
    const boundary = m[1];
    const parts = bodyBuffer.toString('utf8').split(`--${boundary}`);
    const jsonMeta = JSON.parse(parts[1].split('\r\n\r\n')[1].trim());
    const mediaRaw = parts[2].split('\r\n\r\n').slice(1).join('\r\n\r\n').replace(/\r\n$/, '');
    return { jsonMeta, mediaBytes: Buffer.from(mediaRaw, 'utf8') };
  }

  async function fetchImpl(url, opt = {}) {
    const u = new URL(url);
    const method = (opt.method || 'GET').toUpperCase();

    if (u.hostname === 'oauth2.googleapis.com' && u.pathname === '/token') {
      const form = new URLSearchParams(String(opt.body || ''));
      if (form.get('refresh_token') === 'expired-refresh-token') {
        return { status: 400, ok: false, json: async () => ({ error: 'invalid_grant' }) };
      }
      return {
        status: 200,
        ok: true,
        json: async () => ({
          access_token: 'access-' + form.get('refresh_token'),
          expires_in: 3600,
          token_type: 'Bearer',
        }),
      };
    }

    if (u.hostname === 'www.googleapis.com' && u.pathname === '/oauth2/v3/userinfo') {
      const auth = String(opt.headers?.Authorization || '');
      const email = auth.includes('second-gmail') ? 'second@gmail.com' : 'principal@gmail.com';
      return { status: 200, ok: true, json: async () => ({ sub: 'sub-1', email }) };
    }

    if (u.hostname === 'www.googleapis.com' && u.pathname === '/drive/v3/files' && method === 'GET') {
      const q = u.searchParams.get('q') || '';
      const matched = [];
      for (const file of files.values()) {
        if (file.trashed) continue;
        const nameMatch = q.match(/name = '([^']+)'/);
        if (nameMatch && file.name !== nameMatch[1].replace(/\\'/g, "'")) continue;
        const parentMatch = q.match(/'([^']+)' in parents/);
        if (parentMatch && !(file.parents || []).includes(parentMatch[1])) continue;
        if (q.includes("mimeType = 'application/vnd.google-apps.folder'") && file.mimeType !== 'application/vnd.google-apps.folder') continue;
        if (q.includes("mimeType != 'application/vnd.google-apps.folder'") && file.mimeType === 'application/vnd.google-apps.folder') continue;
        matched.push({ id: file.id, name: file.name, mimeType: file.mimeType, size: String(file.bytes?.length || 0), appProperties: file.appProperties || {} });
      }
      return { status: 200, ok: true, text: async () => JSON.stringify({ files: matched }) };
    }

    if (u.hostname === 'www.googleapis.com' && u.pathname === '/drive/v3/files' && method === 'POST') {
      const meta = JSON.parse(String(opt.body || '{}'));
      const id = 'drv-mock-' + (++seq);
      files.set(id, { id, ...meta, bytes: Buffer.alloc(0) });
      return { status: 200, ok: true, text: async () => JSON.stringify({ id, name: meta.name, appProperties: meta.appProperties || {} }) };
    }

    if (u.hostname === 'www.googleapis.com' && u.pathname === '/upload/drive/v3/files' && method === 'POST') {
      const { jsonMeta, mediaBytes } = parseMultipart(Buffer.from(opt.body), opt.headers?.['Content-Type']);
      const id = 'drv-mock-' + (++seq);
      files.set(id, { id, ...jsonMeta, bytes: mediaBytes });
      return { status: 200, ok: true, text: async () => JSON.stringify({ id, name: jsonMeta.name, mimeType: jsonMeta.mimeType, size: String(mediaBytes.length), appProperties: jsonMeta.appProperties || {} }) };
    }

    const fileIdMatch = u.pathname.match(/\/drive\/v3\/files\/([^/?]+)/);
    if (u.hostname === 'www.googleapis.com' && fileIdMatch) {
      const id = decodeURIComponent(fileIdMatch[1]);
      const file = files.get(id);
      if (!file) return { status: 404, ok: false, text: async () => '{}' };
      if (method === 'PATCH') {
        file.bytes = Buffer.from(opt.body);
        return { status: 200, ok: true, text: async () => JSON.stringify({ id, modifiedTime: new Date().toISOString() }) };
      }
      if (u.searchParams.get('alt') === 'media') {
        return {
          status: 200,
          ok: true,
          json: async () => JSON.parse(file.bytes.toString('utf8')),
          arrayBuffer: async () => file.bytes,
        };
      }
      return {
        status: 200,
        ok: true,
        text: async () => JSON.stringify({ id: file.id, name: file.name, mimeType: file.mimeType, size: String(file.bytes.length), trashed: false, appProperties: file.appProperties || {} }),
      };
    }

    return { status: 404, ok: false, text: async () => '{}' };
  }

  return { files, fetchImpl };
}

test('1-Click OAuth Drive connects folder, syncs CAS records, files, backups, and mobile login/dashboard', async () => {
  const drive = createMockDriveServer();
  const schoolId = 'vs-1234567890abcdef1234567890abcdef';
  const storage = createOAuthDriveStorage({
    googleOAuth: { clientId: 'cid.apps.googleusercontent.com', clientSecret: 'csec' },
    fetchImpl: drive.fetchImpl,
  });

  const conn = await storage.connectOAuth({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
  });
  assert.equal(conn.storageReady, true);
  assert.equal(conn.mode, 'oauth_drive');
  assert.equal(conn.googleEmail, 'principal@gmail.com');
  assert(conn.rootFolderId.startsWith('drv-'));

  const op1 = 'op-write-student-0001';
  const w1 = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    googleEmail: conn.googleEmail,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'students_directory',
      id: 'Class 1_Roll_1',
      syncProtocol: 2,
      operationId: op1,
      expectedRecordRevision: '',
      data: {
        name: 'Dilip',
        class: 'Class 1',
        rollNo: '1',
        dob: '2015-05-10',
        mobileLinkToken: 'token-12345678901234567890',
        mobileStableId: 'p-11112222333344445555666677778888',
      },
    },
  });
  assert.equal(w1.success, true);
  assert.equal(w1.record.name, 'Dilip');
  assert.equal(typeof w1.recordRevision, 'string');

  // CAS conflict protection rejects stale expectedRecordRevision
  await assert.rejects(
    storage.execute({
      schoolId,
      refreshToken: 'refresh-first-gmail-123456',
      rootFolderId: conn.rootFolderId,
      body: {
        action: 'managed_records',
        operation: 'write',
        collection: 'students_directory',
        id: 'Class 1_Roll_1',
        syncProtocol: 2,
        operationId: 'op-write-student-conflict',
        expectedRecordRevision: 'stale-rev',
        data: { name: 'OverwriteFail' },
      },
    }),
    (e) => e.code === 'RECORD_REVISION_CONFLICT',
  );

  // Binary photo upload & download stay scoped to school Drive
  const up = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_upload',
      kind: 'photo',
      name: 'dilip.png',
      mime: 'image/png',
      base64: Buffer.from('PNGDATA123').toString('base64'),
    },
  });
  assert.equal(up.success, true);
  const dl = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: { action: 'managed_binary_download', fileId: up.fileId },
  });
  assert.equal(Buffer.from(dl.base64, 'base64').toString('utf8'), 'PNGDATA123');

  // Android mobile login & dashboard work identically on OAuth Drive storage
  const lease = { schoolId, expiresAt: Date.now() + 86400000 };
  const login = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    lease,
    body: {
      action: 'managed_mobile',
      request: {
        action: 'mobile_login',
        role: 'student',
        personId: 'Class 1_Roll_1',
        linkToken: 'token-12345678901234567890',
        dob: '10/05/2015',
      },
    },
  });
  assert.equal(login.person.name, 'Dilip');
  assert(typeof login.sessionToken === 'string' && login.sessionToken.length >= 40);

  const dash = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    lease,
    body: {
      action: 'managed_mobile',
      request: { action: 'mobile_dashboard', sessionToken: login.sessionToken },
    },
  });
  assert.equal(dash.person.name, 'Dilip');
  assert.equal(dash.attendancePolicy.personId, 'p-11112222333344445555666677778888');

  // Backup & restore roundtrip
  const backup = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: { action: 'managed_backup' },
  });
  assert.equal(backup.success, true);
  assert(backup.fileId.startsWith('drv-'));
});

test('managed/storage/connect-oauth binds Drive encrypted, passes check/records/disconnect, and stays tenant isolated', async () => {
  const drive = createMockDriveServer();
  const f = fixture((url, opt) => drive.fetchImpl(url, opt), {
    googleOAuth: { clientId: 'cid.apps.googleusercontent.com', clientSecret: 'csec' },
  });
  const foreign = structuredClone(f.docs.get('school_storage_private/' + B));
  f.docs.set('school_storage_private/' + A, { ready: false });

  const connected = await f.call({
    action: 'managed/storage/connect-oauth',
    schoolId: A,
    refreshToken: 'refresh-school-a-123456',
  });
  assert.equal(connected.storageReady, true);
  assert.equal(connected.mode, 'oauth_drive');
  assert.equal(connected.googleEmail, 'principal@gmail.com');

  const stored = f.docs.get('school_storage_private/' + A);
  assert.equal(stored.mode, 'oauth_drive');
  assert.equal(stored.ready, true);
  assert.equal(unprotect(stored.refreshToken, key), 'refresh-school-a-123456');

  const check = await f.call({ action: 'managed/storage/check', schoolId: A });
  assert.equal(check.storageReady, true);
  assert.equal(check.mode, 'oauth_drive');
  assert.equal(check.googleEmail, 'principal@gmail.com');

  const write = await f.call({
    action: 'managed/records',
    schoolId: A,
    operation: 'write',
    collection: 'students_directory',
    id: 'Class 1_Roll_2',
    syncProtocol: 2,
    operationId: 'op-broker-oauth-001',
    expectedRecordRevision: '',
    data: { name: 'Bilal', class: 'Class 1', rollNo: '2' },
  });
  assert.equal(write.record.name, 'Bilal');

  const disconnected = await f.call({ action: 'managed/storage/disconnect', schoolId: A });
  assert.equal(disconnected.storageReady, false);
  const afterDisconnect = f.docs.get('school_storage_private/' + A);
  assert.equal(afterDisconnect.previousConnections.length, 1);
  assert.equal(afterDisconnect.previousConnections[0].mode, 'oauth_drive');

  const reconnected = await f.call({
    action: 'managed/storage/connect-oauth',
    schoolId: A,
    refreshToken: 'refresh-second-gmail-123456',
  });
  assert.equal(reconnected.storageReady, true);
  assert.equal(reconnected.googleEmail, 'second@gmail.com');
  assert.deepEqual(f.docs.get('school_storage_private/' + B), foreign);
});

test('oauth_drive mobile_document enforces per-student ownership and mobile_leave_request validates input', async () => {
  const drive = createMockDriveServer();
  const storage = createOAuthDriveStorage({
    googleOAuth: { clientId: 'cid.apps.googleusercontent.com', clientSecret: 'csec' },
    fetchImpl: (url, opt) => drive.fetchImpl(url, opt),
  });
  const schoolId = A;
  const conn = await storage.connectOAuth({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
  });
  await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'students_directory',
      id: 'Class 1_Roll_1',
      data: {
        name: 'Aarav',
        class: 'Class 1',
        rollNo: '1',
        dateOfBirth: '2012-05-10',
        mobileLinkToken: 'qr-link-token-student-one-1234567890',
        mobileStableId: 'Class 1_Roll_1',
      },
    },
  });
  const uploaded = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_upload',
      kind: 'studentDocument',
      name: 'other_student.pdf',
      mime: 'application/pdf',
      base64: Buffer.from('SECRET_DOC').toString('base64'),
    },
  });
  await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'documents',
      id: 'doc-student-two',
      data: {
        personId: 'Class 1_Roll_2',
        studentId: 'Class 1_Roll_2',
        ownerRole: 'student',
        fileId: uploaded.fileId,
        documentRevision: 'rev-1',
      },
    },
  });
  const lease = { schoolId, expiresAt: Date.now() + 60000 };
  const login = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    lease,
    body: {
      action: 'managed_mobile',
      request: {
        action: 'mobile_login',
        role: 'student',
        personId: 'Class 1_Roll_1',
        linkToken: 'qr-link-token-student-one-1234567890',
        dob: '2012-05-10',
      },
    },
  });
  await assert.rejects(
    () => storage.execute({
      schoolId,
      refreshToken: 'refresh-first-gmail-123456',
      rootFolderId: conn.rootFolderId,
      lease,
      body: {
        action: 'managed_mobile',
        request: {
          action: 'mobile_document',
          sessionToken: login.sessionToken,
          documentId: 'doc-student-two',
        },
      },
    }),
    (err) => err.status === 403 && /not accessible/i.test(err.message),
  );
  await assert.rejects(
    () => storage.execute({
      schoolId,
      refreshToken: 'refresh-first-gmail-123456',
      rootFolderId: conn.rootFolderId,
      lease,
      body: {
        action: 'managed_mobile',
        request: {
          action: 'mobile_leave_request',
          sessionToken: login.sessionToken,
          startDate: '2026-12-20',
          endDate: '2026-12-19',
          reason: 'Family function leave',
          requestId: 'leave-req-1234567890123456',
        },
      },
    }),
    (err) => err.status === 400,
  );

  const health = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    googleEmail: 'principal@gmail.com',
    body: { action: 'managed_health' },
  });
  assert.equal(health.success, true);
  assert.equal(health.storageReady, true);
  assert.equal(health.recordSyncVersion, 2);
  assert.equal(health.recordWriteBatchVersion, 1);
  assert.equal(health.recordPointReadVersion, 1);
  assert.equal(health.recordDeltaBatchVersion, 1);
  assert.equal(health.recordDeltaRecordsVersion, 1);
  assert.equal(health.recordChangeHeadsVersion, 1);
  assert.equal(health.uploadResumableVersion, 1);
  assert.equal(health.documentVersions, 1);
  assert.equal(health.photoReceiptVersion, 1);

  const heads = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: { action: 'managed_delta', collections: ['students_directory'], knownRevisions: {}, headOnly: true },
  });
  assert.equal(heads.success, true);
  assert.equal(heads.headOnly, true);
  assert.equal(typeof heads.revisions.students_directory, 'string');

  const delta = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: { action: 'managed_delta', collections: ['students_directory'], knownRevisions: {} },
  });
  assert.equal(delta.success, true);
  assert.equal(delta.changes.students_directory.records['Class 1_Roll_1'].name, 'Aarav');

  const photoBytes = Buffer.from('student-photo-bytes');
  const photoHash = createHash('sha256').update(photoBytes).digest('hex');
  const begin = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_upload_resumable',
      operation: 'begin',
      uploadKey: 'photo-key-1',
      sha256: photoHash,
      sizeBytes: photoBytes.length,
      name: 'student.jpg',
      mime: 'image/jpeg',
    },
  });
  assert.equal(begin.uploadResumableVersion, 1);
  assert.equal(begin.offset, 0);
  assert.equal(begin.committed, false);

  const part = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_upload_resumable',
      operation: 'part',
      uploadKey: 'photo-key-1',
      sha256: photoHash,
      sizeBytes: photoBytes.length,
      name: 'student.jpg',
      mime: 'image/jpeg',
      offset: 0,
      base64: photoBytes.toString('base64'),
      chunkSha256: photoHash,
    },
  });
  assert.equal(part.committed, true);
  assert.equal(part.offset, photoBytes.length);
  assert(part.fileId);

  const view = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: { action: 'managed_view', knownRevisions: {} },
  });
  assert.equal(view.success, true);
  assert.equal(view.schoolId, schoolId);
  assert(view.groups.exams);
  assert(view.groups.school_notices);
  assert.equal(typeof view.revisions.exams, 'string');
});

test('OAuth Drive supports recordFieldPatchVersion=1 edits, disjoint field patches, and deleteEverywhere targets', async () => {
  const drive = createMockDriveServer();
  const schoolId = 'vs-1234567890abcdef1234567890abcdef';
  const storage = createOAuthDriveStorage({
    googleOAuth: { clientId: 'cid.apps.googleusercontent.com', clientSecret: 'csec' },
    fetchImpl: drive.fetchImpl,
  });

  const conn = await storage.connectOAuth({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
  });

  const health = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: { action: 'managed_health' },
  });
  assert.equal(health.recordFieldPatchVersion, 1);
  assert.equal(health.recordPointReadVersion, 1);
  assert.equal(health.deleteEverywhereVersion, 1);

  const stableId = 'p-aaaabbbbccccddddeeeeffff11112222';
  const created = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'students_directory',
      id: 'Class 1_Roll_1',
      syncProtocol: 2,
      operationId: 'op-create-student-1',
      expectedRecordRevision: '',
      data: {
        schoolId,
        name: 'AARAV',
        parentName: 'RAMESH',
        class: 'Class 1',
        rollNo: '1',
        mobileStableId: stableId,
      },
    },
  });
  const rev1 = created.recordRevision;

  // Field-patch edit on name
  const patched1 = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'students_directory',
      id: 'Class 1_Roll_1',
      syncProtocol: 2,
      operationId: 'op-patch-name-123456',
      expectedRecordRevision: rev1,
      data: {
        schoolId,
        _syncFieldPatch: {
          version: 1,
          set: { name: 'AARAV SHARMA' },
          remove: [],
          before: { name: { exists: true, revision: rev1 } },
          identity: { mobileStableId: stableId },
        },
      },
    },
  });
  assert.equal(patched1.record.name, 'AARAV SHARMA');
  assert.equal(patched1.record.parentName, 'RAMESH');

  // Disjoint field patch from rev1 succeeds because parentName wasn't modified since rev1
  const patched2 = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'students_directory',
      id: 'Class 1_Roll_1',
      syncProtocol: 2,
      operationId: 'op-patch-parent-1234',
      expectedRecordRevision: rev1,
      data: {
        schoolId,
        _syncFieldPatch: {
          version: 1,
          set: { parentName: 'RAMESH SHARMA' },
          remove: [],
          before: { parentName: { exists: true, revision: rev1 } },
          identity: { mobileStableId: stableId },
        },
      },
    },
  });
  assert.equal(patched2.record.name, 'AARAV SHARMA');
  assert.equal(patched2.record.parentName, 'RAMESH SHARMA');

  // Stale same-field patch on name must fail with RECORD_REVISION_CONFLICT
  await assert.rejects(
    storage.execute({
      schoolId,
      refreshToken: 'refresh-first-gmail-123456',
      rootFolderId: conn.rootFolderId,
      body: {
        action: 'managed_records',
        operation: 'write',
        collection: 'students_directory',
        id: 'Class 1_Roll_1',
        syncProtocol: 2,
        operationId: 'op-patch-stale-name1',
        expectedRecordRevision: rev1,
        data: {
          schoolId,
          _syncFieldPatch: {
            version: 1,
            set: { name: 'STALE NAME' },
            remove: [],
            before: { name: { exists: true, revision: rev1 } },
            identity: { mobileStableId: stableId },
          },
        },
      },
    }),
    (e) => e.code === 'RECORD_REVISION_CONFLICT',
  );

  // Add a child payment record and verify deleteEverywhereVersion=1 removes both
  await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'write',
      collection: 'fee_payments',
      id: 'PAY-1',
      syncProtocol: 2,
      operationId: 'op-create-fee-0001',
      expectedRecordRevision: '',
      data: { schoolId, studentId: 'Class 1_Roll_1', mobileStableId: stableId, amount: 500 },
    },
  });

  const del = await storage.execute({
    schoolId,
    refreshToken: 'refresh-first-gmail-123456',
    rootFolderId: conn.rootFolderId,
    body: {
      action: 'managed_records',
      operation: 'delete',
      collection: 'students_directory',
      id: 'Class 1_Roll_1',
      syncProtocol: 2,
      deleteEverywhereVersion: 1,
      deletedStudentGeneration: stableId,
      operationId: 'op-delete-student-1',
      expectedRecordRevision: patched2.recordRevision,
      data: { _syncDeletedOwner: stableId },
    },
  });
  assert.equal(del.deleteEverywhereVersion, 1);
  assert.equal(del.driveDeletionComplete, true);
  assert.equal(del.record._syncDeleted, true);
  assert.equal(del.record._syncOperationId, 'op-delete-student-1');
  assert.equal(del.record._syncErasePlan.complete, true);
  assert.deepEqual(del.record._syncErasePlan.targets, del.deletionTargets);
  assert(del.deletionTargets.some((t) => t.collection === 'students_directory' && t.id === 'Class 1_Roll_1' && t.revision === del.recordRevision));
  assert(del.deletionTargets.some((t) => t.collection === 'fee_payments' && t.id === 'PAY-1'));
});
