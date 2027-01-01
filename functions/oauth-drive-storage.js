'use strict';

const { createHash, randomBytes } = require('node:crypto');

const SCHOOL_ID_RE = /^vs-[a-f0-9]{32}$/;
const FILE_ID_RE = /^[A-Za-z0-9_-]{8,180}$/;

const ALLOWED_COLLECTIONS = new Set([
  'students_directory',
  'teachers_directory',
  'attendance_logs',
  'teacher_attendance',
  'attendance_records',
  'teacher_schedules',
  'school_notices',
  'school_calendar',
  'exam_results',
  'teacher_salary',
  'school_config',
  'school_settings',
  'fee_settings',
  'fee_ledger',
  'fee_payments',
  'school_expenses',
  'student_scan_index',
  'scanner_devices',
  'documents',
  'backups',
  'exams',
  'exam_center_results',
  'mobile_sessions',
  'mobile_users',
  'mobile_complaints',
]);

function sha256Hex(value) {
  return createHash('sha256').update(value).digest('hex');
}

function stableJson(value) {
  if (Array.isArray(value)) return '[' + value.map(stableJson).join(',') + ']';
  if (value && typeof value === 'object') {
    const keys = Object.keys(value).sort();
    return '{' + keys.map((k) => JSON.stringify(k) + ':' + stableJson(value[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

function storageError(message, code, status = 502) {
  return Object.assign(new Error(message), { code, status, publicMessage: true });
}

function validRecordId(id) {
  return typeof id === 'string' && id.length >= 1 && id.length <= 200 && !id.includes('/') && id !== '.' && id !== '..';
}

function istDay(ms = Date.now()) {
  const ist = new Date(Number(ms) + 19800000);
  const y = ist.getUTCFullYear();
  const m = String(ist.getUTCMonth() + 1).padStart(2, '0');
  const d = String(ist.getUTCDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function istMinutes(ms = Date.now()) {
  const ist = new Date(Number(ms) + 19800000);
  return ist.getUTCHours() * 60 + ist.getUTCMinutes();
}

function normalizeDob(raw) {
  if (raw && typeof raw === 'object') {
    if (typeof raw.__vsTimestamp === 'string') return normalizeDob(raw.__vsTimestamp);
    if (typeof raw._seconds === 'number') {
      return new Date(raw._seconds * 1000 + 19800000).toISOString().slice(0, 10);
    }
  }
  const s = String(raw || '').trim();
  const m = s.match(/^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$/);
  if (m) return `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`;
  const iso = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (iso) return iso[0];
  if (s) {
    const parsed = Date.parse(s);
    if (Number.isFinite(parsed)) {
      return new Date(parsed + 19800000).toISOString().slice(0, 10);
    }
  }
  return s.toLowerCase();
}

function classNumber(value) {
  const raw = String(value || '').trim().toUpperCase().replace(/^CLASS\s*/, '');
  const romans = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X', 'XI', 'XII'];
  const idx = romans.indexOf(raw);
  if (idx >= 0) return String(idx + 1);
  return /^(?:[1-9]|1[0-2])$/.test(raw) ? raw : '';
}

function haversineMeters(lat1, lng1, lat2, lng2) {
  const rad = (x) => (x * Math.PI) / 180;
  const h =
    Math.sin(rad(lat2 - lat1) / 2) ** 2 +
    Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(rad(lng2 - lng1) / 2) ** 2;
  return 6371000 * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
}

function createOAuthDriveStorage({
  googleOAuth = null,
  fetchImpl = fetch,
  now = Date.now,
} = {}) {
  const schoolLocks = new Map();
  const tokenCache = new Map(); // refreshHash -> { accessToken, expiresAt }
  const folderCache = new Map(); // `${schoolId}:${rootFolderId}:${name}` -> folderId
  const collectionCache = new Map(); // `${schoolId}:${rootFolderId}:${col}` -> { fileId, state }
  const resumableUploads = new Map(); // `${schoolId}:${uploadId}` -> { name, mime, kind, totalBytes, chunks }

  async function withSchoolLock(schoolId, fn) {
    const prev = schoolLocks.get(schoolId) || Promise.resolve();
    const run = prev.then(fn, fn);
    const guard = run.catch(() => {});
    schoolLocks.set(schoolId, guard);
    try {
      return await run;
    } finally {
      if (schoolLocks.get(schoolId) === guard) schoolLocks.delete(schoolId);
    }
  }

  async function refreshAccessToken(refreshToken, fallbackAccessToken = '') {
    if (typeof refreshToken !== 'string' || refreshToken.trim().length < 10) {
      if (fallbackAccessToken) return fallbackAccessToken;
      throw storageError('Google Drive authorization token missing. Reconnect Google Drive.', 'SCRIPT_PERMISSION_DENIED', 401);
    }
    const key = sha256Hex(refreshToken);
    const cached = tokenCache.get(key);
    if (cached && cached.expiresAt > now() + 120000) {
      return cached.accessToken;
    }

    const clientId = String(googleOAuth?.clientId || '').trim();
    const clientSecret = String(googleOAuth?.clientSecret || '').trim();
    const brokerRefreshUrl = String(googleOAuth?.brokerRefreshUrl || '').trim();

    let tokenData = null;
    if (clientId && clientSecret) {
      const resp = await fetchImpl('https://oauth2.googleapis.com/token', {
        method: 'POST',
        redirect: 'manual',
        signal: AbortSignal.timeout(20000),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          client_id: clientId,
          client_secret: clientSecret,
          grant_type: 'refresh_token',
          refresh_token: refreshToken,
        }).toString(),
      });
      if (resp.status === 400 || resp.status === 401) {
        tokenCache.delete(key);
        throw storageError('Google Drive permission expired. Reconnect Google Drive.', 'SCRIPT_PERMISSION_DENIED', 401);
      }
      if (!resp.ok) {
        throw storageError('Google token service unavailable; retry shortly.', 'SCRIPT_HTTP_ERROR', 502);
      }
      tokenData = await resp.json();
    } else if (brokerRefreshUrl) {
      const resp = await fetchImpl(brokerRefreshUrl, {
        method: 'POST',
        redirect: 'manual',
        signal: AbortSignal.timeout(20000),
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ refresh_token: refreshToken }),
      });
      if (resp.status === 400 || resp.status === 401) {
        tokenCache.delete(key);
        throw storageError('Google Drive permission expired. Reconnect Google Drive.', 'SCRIPT_PERMISSION_DENIED', 401);
      }
      if (!resp.ok) {
        throw storageError('Google OAuth broker unavailable; retry shortly.', 'SCRIPT_HTTP_ERROR', 502);
      }
      tokenData = await resp.json();
    } else if (fallbackAccessToken) {
      return fallbackAccessToken;
    } else {
      throw storageError('Direct Google Drive OAuth refresh is not configured on the server.', 'SCRIPT_PERMISSION_DENIED', 503);
    }

    if (typeof tokenData?.access_token !== 'string' || !tokenData.access_token) {
      throw storageError('Invalid Google OAuth token response.', 'SCRIPT_INVALID_RESPONSE', 502);
    }
    const expiresInMs = Math.max(60, Number(tokenData.expires_in || 3600)) * 1000;
    tokenCache.set(key, { accessToken: tokenData.access_token, expiresAt: now() + expiresInMs });
    return tokenData.access_token;
  }

  async function driveJson(token, pathOrUrl, options = {}) {
    const url = pathOrUrl.startsWith('https://')
      ? pathOrUrl
      : `https://www.googleapis.com/drive/v3/${pathOrUrl}`;
    const resp = await fetchImpl(url, {
      method: options.method || 'GET',
      redirect: 'manual',
      signal: AbortSignal.timeout(45000),
      headers: {
        Authorization: `Bearer ${token}`,
        ...(options.headers || {}),
      },
      body: options.body,
    });
    if (resp.status === 429) {
      throw storageError('Google Drive rate limit exceeded; retry shortly.', 'SCRIPT_QUOTA_EXCEEDED', 429);
    }
    if (resp.status === 401) {
      throw storageError('Google Drive authorization expired.', 'SCRIPT_PERMISSION_DENIED', 401);
    }
    if (!resp.ok) {
      throw storageError(`Google Drive API error (HTTP ${resp.status}).`, 'SCRIPT_HTTP_ERROR', 502);
    }
    if (options.rawResponse) return resp;
    const text = await resp.text();
    return text ? JSON.parse(text) : {};
  }

  async function withFreshDrive(refreshToken, fn, fallbackAccessToken = '') {
    let token = await refreshAccessToken(refreshToken, fallbackAccessToken);
    try {
      return await fn(token);
    } catch (error) {
      if (error?.code === 'SCRIPT_PERMISSION_DENIED' && refreshToken) {
        tokenCache.delete(sha256Hex(refreshToken));
        token = await refreshAccessToken(refreshToken);
        return await fn(token);
      }
      throw error;
    }
  }

  async function fetchUserInfo(token) {
    const resp = await fetchImpl('https://www.googleapis.com/oauth2/v3/userinfo', {
      method: 'GET',
      redirect: 'manual',
      signal: AbortSignal.timeout(15000),
      headers: { Authorization: `Bearer ${token}` },
    });
    if (!resp.ok) return {};
    return await resp.json().catch(() => ({}));
  }

  function escapeQueryLiteral(value) {
    return String(value || '').replace(/\\/g, '\\\\').replace(/'/g, "\\'");
  }

  async function ensureRootFolder(token, schoolId) {
    const name = `Vidya Saarthi School Data (${schoolId})`;
    const q = `name = '${escapeQueryLiteral(name)}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false`;
    const list = await driveJson(
      token,
      `files?q=${encodeURIComponent(q)}&fields=files(id,name,appProperties)&pageSize=10`,
    );
    const matching = (list.files || []).filter(
      (f) => f && f.appProperties?.vidyaSaarthiSchoolId === schoolId,
    );
    if (matching.length > 0) return matching[0].id;
    const created = await driveJson(token, 'files?fields=id,name,appProperties', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name,
        mimeType: 'application/vnd.google-apps.folder',
        appProperties: { vidyaSaarthiSchoolId: schoolId, kind: 'school_root' },
      }),
    });
    return created.id;
  }

  async function ensureSubfolder(token, schoolId, rootFolderId, folderName) {
    const cacheKey = `${schoolId}:${rootFolderId}:${folderName}`;
    if (folderCache.has(cacheKey)) return folderCache.get(cacheKey);
    const q = `'${escapeQueryLiteral(rootFolderId)}' in parents and name = '${escapeQueryLiteral(folderName)}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false`;
    const list = await driveJson(
      token,
      `files?q=${encodeURIComponent(q)}&fields=files(id,name,appProperties)&pageSize=5`,
    );
    let folderId = (list.files || [])[0]?.id;
    if (!folderId) {
      const created = await driveJson(token, 'files?fields=id,name,appProperties', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          name: folderName,
          parents: [rootFolderId],
          mimeType: 'application/vnd.google-apps.folder',
          appProperties: { vidyaSaarthiSchoolId: schoolId, kind: 'school_subfolder' },
        }),
      });
      folderId = created.id;
    }
    folderCache.set(cacheKey, folderId);
    return folderId;
  }

  async function uploadMultipart(token, { name, parents, mimeType, bytes, appProperties }) {
    const boundary = 'vs_' + randomBytes(12).toString('hex');
    const meta = JSON.stringify({
      name,
      parents,
      mimeType,
      appProperties,
    });
    const headerPart = Buffer.from(
      `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${meta}\r\n` +
        `--${boundary}\r\nContent-Type: ${mimeType}\r\n\r\n`,
      'utf8',
    );
    const footerPart = Buffer.from(`\r\n--${boundary}--`, 'utf8');
    const payload = Buffer.concat([headerPart, bytes, footerPart]);
    return await driveJson(
      token,
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,size,mimeType,appProperties',
      {
        method: 'POST',
        headers: { 'Content-Type': `multipart/related; boundary=${boundary}` },
        body: payload,
      },
    );
  }

  async function updateMedia(token, fileId, mimeType, bytes) {
    return await driveJson(
      token,
      `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(fileId)}?uploadType=media&fields=id,modifiedTime`,
      {
        method: 'PATCH',
        headers: { 'Content-Type': mimeType },
        body: bytes,
      },
    );
  }

  async function loadCollectionStore(token, schoolId, rootFolderId, collection) {
    if (!ALLOWED_COLLECTIONS.has(collection)) {
      throw storageError(`Unknown collection: ${collection}`, 'SCRIPT_INVALID_SYNC_OPERATION', 400);
    }
    const cacheKey = `${schoolId}:${rootFolderId}:${collection}`;
    if (collectionCache.has(cacheKey)) return collectionCache.get(cacheKey);
    const recordsFolderId = await ensureSubfolder(token, schoolId, rootFolderId, 'Saarthi_Records');
    const fileName = `records_${collection}.json`;
    const q = `'${escapeQueryLiteral(recordsFolderId)}' in parents and name = '${escapeQueryLiteral(fileName)}' and trashed = false`;
    const list = await driveJson(token, `files?q=${encodeURIComponent(q)}&fields=files(id,name,appProperties)&pageSize=5`);
    const existingFile = (list.files || [])[0];
    if (existingFile?.id) {
      const resp = await driveJson(token, `files/${encodeURIComponent(existingFile.id)}?alt=media`, { rawResponse: true });
      const parsed = await resp.json();
      if (parsed && parsed.schoolId === schoolId && parsed.collection === collection && parsed.records) {
        const entry = { fileId: existingFile.id, state: parsed };
        collectionCache.set(cacheKey, entry);
        return entry;
      }
      throw storageError('School collection identity mismatch.', 'SCRIPT_IDENTITY_MISMATCH', 502);
    }
    const emptyState = {
      schemaVersion: 4,
      schoolId,
      collection,
      collectionRevision: 'legacy',
      operationReceipts: {},
      records: {},
    };
    const created = await uploadMultipart(token, {
      name: fileName,
      parents: [recordsFolderId],
      mimeType: 'application/json',
      bytes: Buffer.from(JSON.stringify(emptyState), 'utf8'),
      appProperties: { vidyaSaarthiSchoolId: schoolId, kind: 'collection_store', collection },
    });
    const entry = { fileId: created.id, state: emptyState };
    collectionCache.set(cacheKey, entry);
    return entry;
  }

  async function saveCollectionStore(token, schoolId, rootFolderId, entry) {
    const { state, fileId } = entry;
    const keys = Object.keys(state.operationReceipts || {});
    if (keys.length > 500) {
      const keep = keys.slice(keys.length - 400);
      const trimmed = {};
      for (const k of keep) trimmed[k] = state.operationReceipts[k];
      state.operationReceipts = trimmed;
    }
    await updateMedia(token, fileId, 'application/json', Buffer.from(JSON.stringify(state), 'utf8'));
    collectionCache.set(`${schoolId}:${rootFolderId}:${state.collection}`, entry);
  }

  function applyFieldPatch(b, existing, schoolId) {
    const patch = b.data && b.data._syncFieldPatch;
    if (!patch) return null;
    if (
      b.operation !== 'write' ||
      b.syncProtocol !== 2 ||
      typeof b.expectedRecordRevision !== 'string' ||
      !b.expectedRecordRevision ||
      ['documents', 'backups'].includes(b.collection) ||
      !existing ||
      existing.schoolId !== schoolId ||
      (existing.id !== undefined && existing.id !== b.id) ||
      b.data.schoolId !== schoolId ||
      existing._syncDeleted === true ||
      patch.version !== 1 ||
      !patch.set ||
      typeof patch.set !== 'object' ||
      Array.isArray(patch.set) ||
      !Array.isArray(patch.remove) ||
      patch.remove.length > 256 ||
      !patch.before ||
      typeof patch.before !== 'object' ||
      Object.keys(b.data).some((k) => k !== 'schoolId' && k !== '_syncFieldPatch')
    ) {
      throw storageError('Invalid sync operation', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
    }
    const identity = patch.identity || {};
    const keys = [...new Set([...Object.keys(patch.set), ...patch.remove])];
    if (
      keys.length > 256 ||
      keys.some(
        (k) =>
          typeof k !== 'string' ||
          !k ||
          k.length > 200 ||
          ['id', 'schoolId', 'createdAt', '__proto__', 'prototype', 'constructor'].includes(k) ||
          k.startsWith('_sync'),
      ) ||
      patch.remove.some((k) => Object.prototype.hasOwnProperty.call(patch.set, k))
    ) {
      throw storageError('Invalid sync operation', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
    }
    for (const key of Object.keys(identity)) {
      if (
        !['mobileStableId', 'teacherId', 'studentId', 'personId'].includes(key) ||
        typeof identity[key] !== 'string' ||
        !identity[key] ||
        identity[key] !== existing[key]
      ) {
        throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
      }
    }
    for (const key of ['studentId', 'personId']) {
      if (existing[key] && identity[key] !== existing[key]) {
        throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
      }
    }
    const personKey =
      b.collection === 'students_directory'
        ? 'mobileStableId'
        : b.collection === 'teachers_directory'
          ? 'teacherId'
          : null;
    if (personKey && (!identity[personKey] || identity[personKey] !== existing[personKey])) {
      throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
    }
    if (existing._syncRecreatesDeletedRevision && existing._syncRevision !== b.expectedRecordRevision) {
      throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
    }
    for (const key of [personKey, 'studentId', 'personId'].filter(Boolean)) {
      if (
        (Object.prototype.hasOwnProperty.call(patch.set, key) && patch.set[key] !== existing[key]) ||
        patch.remove.includes(key)
      ) {
        throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
      }
    }
    if (existing._syncRevision !== b.expectedRecordRevision) {
      for (const key of keys.filter((k) => k !== 'updatedAt')) {
        const proof = patch.before[key];
        const exists = Object.prototype.hasOwnProperty.call(existing, key);
        const revision =
          (existing._syncFieldRevisions && existing._syncFieldRevisions[key]) ||
          (exists ? existing._syncRevision : 'absent');
        if (!proof || typeof proof.exists !== 'boolean' || proof.exists !== exists || proof.revision !== revision) {
          throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
        }
      }
    }
    const merged = { ...existing, ...patch.set, schoolId };
    for (const k of patch.remove) delete merged[k];
    delete merged._syncFieldRevisions;
    return merged;
  }

  function nextFieldRevisions(previous, nextData, revision) {
    const stamps = { ...(previous && previous._syncFieldRevisions ? previous._syncFieldRevisions : {}) };
    const keys = new Set([...Object.keys(previous || {}), ...Object.keys(nextData || {})]);
    for (const key of keys) {
      if (key === 'id' || key === 'schoolId' || key.startsWith('_sync')) continue;
      const had = !!previous && Object.prototype.hasOwnProperty.call(previous, key);
      const has = Object.prototype.hasOwnProperty.call(nextData, key);
      if (!had || !has || stableJson(previous[key]) !== stableJson(nextData[key])) {
        stamps[key] = revision;
      } else if (!stamps[key]) {
        stamps[key] = (previous && previous._syncRevision) || revision;
      }
    }
    return stamps;
  }

  function personGenerationFor(collection, row, id) {
    if (!row || typeof row !== 'object') return null;
    if (row._syncDeletedOwner) return row._syncDeletedOwner;
    if (collection === 'students_directory') {
      return row.mobileStableId || row.personId || row.id || id || null;
    }
    if (collection === 'teachers_directory') {
      return row.teacherId || row.mobileStableId || row.personId || row.id || id || null;
    }
    return row.personId || row.mobileStableId || null;
  }

  function ownsChildRecord(personKind, collection, row, docId, generation, aliases, teacherRow) {
    if (!row || typeof row !== 'object') return false;
    if (row._syncDeleted && generation && row._syncDeletedOwner === generation) return true;
    if (generation && (row.mobileStableId === generation || row.personId === generation)) return true;
    if (personKind === 'student') {
      if (aliases.includes(row.studentId)) return true;
      if (collection === 'student_scan_index' && (aliases.includes(row.studentId) || aliases.includes(docId))) return true;
      return false;
    }
    if (personKind === 'teacher') {
      const tid = (teacherRow && teacherRow.teacherId) || aliases[0];
      if (tid && (row.teacherId === tid || row.staffId === tid || row.id === tid)) return true;
      return aliases.includes(row.teacherId) || aliases.includes(row.staffId);
    }
    return false;
  }

  async function writeRecord(token, schoolId, rootFolderId, b, options = {}) {
    const collection = b.collection;
    if (!validRecordId(b.id)) {
      throw storageError('Invalid record ID', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
    }
    const entry = await loadCollectionStore(token, schoolId, rootFolderId, collection);
    const { state } = entry;
    const opId = typeof b.operationId === 'string' ? b.operationId : '';
    if (opId && state.operationReceipts[opId]) {
      const prev = state.operationReceipts[opId];
      if (prev.id !== b.id || prev.operation !== b.operation) {
        throw storageError('Sync operation ID conflict', 'OPERATION_ID_CONFLICT', 409);
      }
      const existingRec = state.records[b.id] || prev.record;
      const targets = existingRec?._syncErasePlan?.targets || [
        {
          collection,
          id: b.id,
          sourceRevision: '',
          revision: prev.recordRevision,
        },
      ];
      return {
        syncProtocol: 2,
        recordRevision: prev.recordRevision,
        collectionRevision: state.collectionRevision,
        record: existingRec,
        ...(b.operation === 'delete' && b.deleteEverywhereVersion === 1
          ? {
              deleteEverywhereVersion: 1,
              driveDeletionComplete: true,
              deletionTargets: targets,
            }
          : {}),
        duplicate: true,
      };
    }

    const existing = state.records[b.id];
    const patched = applyFieldPatch(b, existing, schoolId);
    if (patched) b = { ...b, data: patched };

    const expected = b.expectedRecordRevision;
    const alreadyDeleted = b.operation === 'delete' && existing && existing._syncDeleted === true;
    if (b.syncProtocol === 2 && typeof expected === 'string' && !patched && !alreadyDeleted) {
      const currentRev = existing?._syncRevision || '';
      if (expected !== currentRev) {
        throw storageError('Record revision conflict', 'RECORD_REVISION_CONFLICT', 409);
      }
    }

    const timestamp = now();
    const isDelete = b.operation === 'delete';
    if (isDelete && b.deleteEverywhereVersion === 1) {
      const personKind =
        collection === 'students_directory'
          ? 'student'
          : collection === 'teachers_directory'
            ? 'teacher'
            : null;
      const generation = personGenerationFor(collection, existing, b.id);
      const revision =
        alreadyDeleted && existing._syncRevision
          ? existing._syncRevision
          : sha256Hex(
              JSON.stringify([
                schoolId,
                collection,
                b.id,
                timestamp,
                opId || randomBytes(8).toString('hex'),
                'delete',
              ]),
            );
      const targets = [
        {
          collection,
          id: b.id,
          sourceRevision: existing?._syncRevision || '',
          revision,
          ...(generation ? { generation } : {}),
          ...(existing?.teacherId ? { teacherId: existing.teacherId } : {}),
        },
      ];
      const seen = new Set([`${collection}/${b.id}`]);
      if (personKind && existing && !options.deferSave) {
        const aliases = [
          b.id,
          ...(Array.isArray(existing.previousStudentIds) ? existing.previousStudentIds : []),
        ];
        const childCollections =
          personKind === 'student'
            ? [
                'documents',
                'attendance_records',
                'attendance_logs',
                'fee_ledger',
                'fee_payments',
                'exam_results',
                'exam_center_results',
                'student_scan_index',
                'mobile_sessions',
                'mobile_users',
                'mobile_complaints',
              ]
            : [
                'documents',
                'teacher_schedules',
                'teacher_salary',
                'teacher_attendance',
                'attendance_records',
                'mobile_sessions',
                'mobile_users',
                'mobile_complaints',
              ];
        for (const childCol of childCollections) {
          const childEntry = await loadCollectionStore(token, schoolId, rootFolderId, childCol);
          let childDirty = false;
          for (const [cid, crow] of Object.entries(childEntry.state.records)) {
            if (seen.has(`${childCol}/${cid}`)) continue;
            if (!ownsChildRecord(personKind, childCol, crow, cid, generation, aliases, existing)) {
              continue;
            }
            seen.add(`${childCol}/${cid}`);
            const owner = crow?.mobileStableId || crow?.personId || crow?._syncDeletedOwner || generation;
            const childRev =
              crow?._syncDeleted && crow?._syncRevision
                ? crow._syncRevision
                : sha256Hex(JSON.stringify([schoolId, childCol, cid, revision, opId]));
            targets.push({
              collection: childCol,
              id: cid,
              sourceRevision: crow?._syncRevision || '',
              revision: childRev,
              ...(owner ? { generation: owner } : {}),
              ...(crow?.teacherId ? { teacherId: crow.teacherId } : {}),
            });
            if (!crow?._syncDeleted) {
              childEntry.state.records[cid] = {
                schoolId,
                _syncDeleted: true,
                _syncRevision: childRev,
                _syncUpdatedAt: timestamp,
                _syncOperationId: sha256Hex(JSON.stringify([opId, childCol, cid])),
                ...(owner ? { _syncDeletedOwner: owner } : {}),
                ...(crow?.teacherId ? { _syncRetiredTeacherId: crow.teacherId } : {}),
              };
              childEntry.state.collectionRevision = sha256Hex(
                JSON.stringify([childEntry.state.collectionRevision, childCol, cid, childRev]),
              );
              childDirty = true;
            }
          }
          if (childDirty) {
            await saveCollectionStore(token, schoolId, rootFolderId, childEntry);
          }
        }
      }

      const nextPayload = {
        schoolId,
        id: b.id,
        _syncDeleted: true,
        _syncRevision: revision,
        _syncUpdatedAt: timestamp,
        ...(opId ? { _syncOperationId: opId } : {}),
        ...(generation || b.data?._syncDeletedOwner
          ? { _syncDeletedOwner: generation || b.data._syncDeletedOwner }
          : {}),
        _syncErasePlan: {
          version: 1,
          targets,
          complete: true,
          verifiedAt: timestamp,
        },
      };
      state.records[b.id] = nextPayload;
      state.collectionRevision = sha256Hex(
        JSON.stringify([state.collectionRevision, collection, b.id, revision]),
      );
      if (opId) {
        state.operationReceipts[opId] = {
          id: b.id,
          operation: b.operation,
          recordRevision: revision,
          record: nextPayload,
        };
      }
      if (!options.deferSave) {
        await saveCollectionStore(token, schoolId, rootFolderId, entry);
      }
      return {
        syncProtocol: 2,
        recordRevision: revision,
        collectionRevision: state.collectionRevision,
        record: nextPayload,
        deleteEverywhereVersion: 1,
        driveDeletionComplete: true,
        deletionTargets: targets,
        _entry: options.deferSave ? entry : undefined,
      };
    }

    const nextPayload = isDelete
      ? {
          ...(existing || {}),
          schoolId,
          _syncDeleted: true,
          ...(b.data && typeof b.data._syncDeletedOwner === 'string'
            ? { _syncDeletedOwner: b.data._syncDeletedOwner }
            : {}),
        }
      : {
          ...(b.data && typeof b.data === 'object' ? b.data : {}),
          id: b.id,
          schoolId,
        };
    if (!isDelete) delete nextPayload._syncDeleted;

    const recordRevision = sha256Hex(
      JSON.stringify([schoolId, collection, b.id, timestamp, opId || randomBytes(8).toString('hex'), stableJson(nextPayload)]),
    );
    if (!isDelete) {
      nextPayload._syncFieldRevisions = nextFieldRevisions(existing, nextPayload, recordRevision);
    }
    nextPayload._syncRevision = recordRevision;
    nextPayload._syncUpdatedAt = timestamp;
    if (opId) nextPayload._syncOperationId = opId;

    state.records[b.id] = nextPayload;
    state.collectionRevision = sha256Hex(
      JSON.stringify([state.collectionRevision, collection, b.id, recordRevision]),
    );
    if (opId) {
      state.operationReceipts[opId] = {
        id: b.id,
        operation: b.operation,
        recordRevision,
        record: nextPayload,
      };
    }
    if (!options.deferSave) {
      await saveCollectionStore(token, schoolId, rootFolderId, entry);
    }
    return {
      syncProtocol: 2,
      recordRevision,
      collectionRevision: state.collectionRevision,
      record: nextPayload,
      _entry: options.deferSave ? entry : undefined,
    };
  }

  async function readRecords(token, schoolId, rootFolderId, b) {
    const entry = await loadCollectionStore(token, schoolId, rootFolderId, b.collection);
    const { state } = entry;
    const rev = state.collectionRevision || 'legacy';

    if (b.operation === 'read' && b.syncProtocol === 2 && b.id !== undefined) {
      if (!validRecordId(b.id)) throw storageError('Invalid record ID', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
      const item = state.records[b.id];
      return {
        syncProtocol: 2,
        pointRead: true,
        collectionRevision: rev,
        records: item ? { [b.id]: item } : {},
      };
    }

    if (b.knownRecordRevisions !== undefined) {
      if (b.knownRevision === rev) {
        return { syncProtocol: 2, collectionRevision: rev, records: {}, unchanged: true, partialRecords: true };
      }
      const known = b.knownRecordRevisions || {};
      const out = {};
      for (const [id, rec] of Object.entries(state.records)) {
        if (known[id] === rec._syncRevision) continue;
        out[id] = rec;
      }
      return { syncProtocol: 2, collectionRevision: rev, records: out, partialRecords: true };
    }

    if (b.syncProtocol === 2 && b.knownRevision === rev) {
      return { syncProtocol: 2, collectionRevision: rev, records: {}, unchanged: true };
    }
    const records = {};
    for (const [id, rec] of Object.entries(state.records)) {
      if (b.syncProtocol === 2 || !rec._syncDeleted) records[id] = rec;
    }
    return { syncProtocol: 2, collectionRevision: rev, records };
  }

  async function verifySchoolFile(token, schoolId, fileId) {
    if (!FILE_ID_RE.test(String(fileId || ''))) {
      throw storageError('Invalid Drive file ID', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
    }
    const meta = await driveJson(
      token,
      `files/${encodeURIComponent(fileId)}?fields=id,name,mimeType,size,trashed,appProperties`,
    );
    if (meta.trashed || meta.appProperties?.vidyaSaarthiSchoolId !== schoolId) {
      throw storageError('File does not belong to this school Drive.', 'SCRIPT_IDENTITY_MISMATCH', 403);
    }
    return meta;
  }

  async function handleMobile(token, schoolId, rootFolderId, request, lease, delivery) {
    if (!lease || lease.schoolId !== schoolId || lease.expiresAt <= now()) {
      throw storageError('School licence is inactive', 'SCRIPT_PERMISSION_DENIED', 403);
    }
    const action = request.action;
    const getCollection = async (col) => (await loadCollectionStore(token, schoolId, rootFolderId, col)).state.records;
    const activeRows = async (col) => {
      const all = await getCollection(col);
      return Object.entries(all)
        .filter(([, v]) => v && !v._syncDeleted)
        .map(([id, v]) => ({ ...v, id }));
    };
    const getDoc = async (col, id) => {
      const all = await getCollection(col);
      const item = all[String(id)];
      return item && !item._syncDeleted ? { ...item, id: String(id) } : null;
    };
    const setDoc = async (col, id, data) => {
      return await writeRecord(token, schoolId, rootFolderId, {
        action: 'managed_records',
        operation: 'write',
        collection: col,
        id: String(id),
        data: { ...data, schoolId },
      });
    };

    if (action === 'mobile_project_info') {
      return { projectId: schoolId, windowsAdminProtection: true, mobileProtocol: 3, mobileLoginOtpVersion: 1 };
    }

    const resolvePerson = async (b) => {
      const role = b.role || b.type;
      const tokenStr = String(b.linkToken || '');
      const personId = String(b.personId || '');
      if (tokenStr.length < 20 || !validRecordId(personId)) {
        throw storageError('Invalid school QR identity', 'SCRIPT_OPERATION_FAILED', 403);
      }
      if (role === 'office_staff' || role === 'other_staff') {
        const dir = (await getDoc('school_settings', 'staff_payroll_directory')) || {};
        const staffList = Array.isArray(dir.staff) ? dir.staff : [];
        const matches = staffList.filter((p) => {
          if (!p || p.mobileStableId !== personId || p.mobileLinkToken !== tokenStr || p.active === false || p.deleted || p._syncDeleted) {
            return false;
          }
          const cat = p.role === 'Office staff' ? 'office_staff' : ['Other staff', 'Driver', 'Guard', 'Support staff', 'Other'].includes(String(p.role || '')) ? 'other_staff' : '';
          return cat === role;
        });
        if (matches.length !== 1) throw storageError('This staff QR is not active or its school record changed', 'SCRIPT_OPERATION_FAILED', 403);
        return { person: { ...matches[0], schoolId }, role };
      }
      if (role !== 'student' && role !== 'teacher') throw storageError('Invalid QR role', 'SCRIPT_OPERATION_FAILED', 403);
      const col = role === 'teacher' ? 'teachers_directory' : 'students_directory';
      let p = await getDoc(col, personId);
      if (!p || p.mobileLinkToken !== tokenStr) {
        const rows = await activeRows(col);
        const found = rows.filter((r) => r.mobileLinkToken === tokenStr);
        p = found.length === 1 ? found[0] : null;
      }
      if (!p || p.active === false || p.inactive === true || p.deleted === true || p.mobileLinkToken !== tokenStr) {
        throw storageError('This QR does not belong to the active school', 'SCRIPT_OPERATION_FAILED', 403);
      }
      return { person: p, role };
    };

    if (action === 'mobile_verify_login_identity') {
      const verified = await resolvePerson(request);
      const entered = normalizeDob(request.dob);
      const saved = normalizeDob(verified.person.dob || verified.person.dateOfBirth);
      if (!entered || !saved || entered !== saved) {
        throw storageError('Date of birth is incorrect', 'SCRIPT_OPERATION_FAILED', 403);
      }
      const loc = (await getDoc('school_settings', 'school_location')) || null;
      return {
        projectId: schoolId,
        personId: verified.person.mobileStableId || verified.person.id,
        role: verified.role,
        name: String(verified.person.name || verified.person.fullName || ''),
        schoolLocation: loc,
        loginEmail: String(verified.role === 'student' ? (verified.person.guardianEmail || verified.person.parentEmail || verified.person.email || '') : (verified.person.email || verified.person.emailAddress || '')).trim(),
      };
    }

    if (action === 'mobile_login') {
      const verified = await resolvePerson(request);
      const p = verified.person;
      if (verified.role === 'student') {
        const entered = normalizeDob(request.dob);
        const saved = normalizeDob(p.dob || p.dateOfBirth);
        if (!entered || !saved || entered !== saved) {
          throw storageError('Date of birth is incorrect', 'SCRIPT_OPERATION_FAILED', 403);
        }
      }
      const sessionToken = randomBytes(32).toString('hex');
      const expiresAt = now() + 30 * 86400000;
      const stable = p.mobileStableId || p.id;
      await setDoc('mobile_sessions', sha256Hex(sessionToken), {
        personId: stable,
        documentId: p.id,
        role: verified.role,
        ownerRole: verified.role,
        linkToken: p.mobileLinkToken,
        expiresAt,
        createdAt: now(),
      });
      await setDoc('mobile_users', sha256Hex(`${verified.role}/${stable}`), {
        role: verified.role,
        ownerRole: verified.role,
        personId: stable,
      });
      const profile = (await getDoc('school_config', 'school_profile_cache')) || {};
      return {
        projectId: schoolId,
        sessionToken,
        personId: stable,
        role: verified.role,
        expiresAt,
        person: p,
        messaging: null,
        schoolName: profile.schoolName || 'School',
      };
    }

    const sessionToken = String(request.sessionToken || '');
    if (sessionToken.length < 40) throw storageError('School login required', 'SCRIPT_OPERATION_FAILED', 401);
    const sessionDoc = await getDoc('mobile_sessions', sha256Hex(sessionToken));
    if (!sessionDoc || (action !== 'mobile_refresh' && sessionDoc.expiresAt <= now())) {
      throw storageError('School session expired', 'SCRIPT_OPERATION_FAILED', 401);
    }
    let person;
    if (sessionDoc.role === 'office_staff' || sessionDoc.role === 'other_staff') {
      const verified = await resolvePerson({ role: sessionDoc.role, personId: sessionDoc.personId, linkToken: sessionDoc.linkToken });
      person = verified.person;
    } else {
      const col = sessionDoc.role === 'teacher' ? 'teachers_directory' : 'students_directory';
      person = await getDoc(col, sessionDoc.documentId);
      if (!person || person.mobileLinkToken !== sessionDoc.linkToken) {
        throw storageError('School record or ID card was changed; scan again', 'SCRIPT_OPERATION_FAILED', 403);
      }
    }
    const personId = person.mobileStableId || sessionDoc.personId;

    const buildPolicy = async () => {
      const loc = (await getDoc('school_settings', 'school_location')) || {};
      const day = istDay(now());
      const cal = await getDoc('school_calendar', day);
      const calCfg = (await getDoc('school_settings', 'calendar')) || { closedWeekdays: [0] };
      const isOpen = cal && typeof cal.isOpen === 'boolean' ? cal.isOpen : !(calCfg.closedWeekdays || [0]).includes(new Date(`${day}T12:00:00+05:30`).getUTCDay());
      const attRec = await getDoc('attendance_records', sha256Hex(`${sessionDoc.role}/${personId}/${day}`));
      const scheduleIds = {
        student: 'attendance_schedule',
        teacher: 'teacher_attendance_schedule',
        office_staff: 'office_staff_attendance_schedule',
        other_staff: 'other_staff_attendance_schedule',
      };
      const cfg = await getDoc('school_settings', scheduleIds[sessionDoc.role] || 'attendance_schedule');
      return {
        role: sessionDoc.role,
        personId,
        documentId: person.id,
        qrHash: sha256Hex(`${sessionDoc.role}/${person.id}/${sessionDoc.linkToken}`),
        day,
        open: isOpen,
        latitude: loc.latitude,
        longitude: loc.longitude,
        radiusMeters: loc.radiusMeters || 200,
        scheduleVersion: 1,
        scheduleRole: sessionDoc.role,
        schedule: cfg ? { enabled: cfg.enabled, startMinute: cfg.startMinute, endMinute: cfg.endMinute, checkoutEnabled: cfg.checkoutEnabled !== false } : null,
        recorded: !!(attRec && (attRec.checkIn || attRec.checkOut || attRec.verifiedAbsent === true)),
        verifiedAbsent: !!(attRec && attRec.verifiedAbsent === true),
        checkedOut: !!(attRec && attRec.checkOut),
      };
    };

    if (action === 'mobile_session_verify') {
      return { projectId: schoolId, personId, role: sessionDoc.role, expiresAt: sessionDoc.expiresAt };
    }
    if (action === 'mobile_refresh') {
      const expiresAt = now() + 30 * 86400000;
      await setDoc('mobile_sessions', sha256Hex(sessionToken), { ...sessionDoc, expiresAt });
      return { projectId: schoolId, personId, role: sessionDoc.role, expiresAt, attendancePolicy: await buildPolicy() };
    }
    if (action === 'mobile_logout') {
      await writeRecord(token, schoolId, rootFolderId, { action: 'managed_records', operation: 'delete', collection: 'mobile_sessions', id: sha256Hex(sessionToken) });
      return { projectId: schoolId, loggedOut: true };
    }
    if (action === 'mobile_heartbeat') return { projectId: schoolId, allowed: true };
    if (action === 'mobile_messaging_config') return { projectId: schoolId, messaging: null };
    if (action === 'mobile_complaint') {
      const message = String(request.message || request.description || '').slice(0, 3000);
      if (!message) throw storageError('Describe the problem', 'SCRIPT_OPERATION_FAILED', 400);
      await setDoc('mobile_complaints', randomBytes(16).toString('hex'), { message, role: sessionDoc.role, personId, createdAt: now() });
      return { projectId: schoolId, message: 'Problem reported to school' };
    }
    if (action === 'mobile_asset') {
      const profile = (await getDoc('school_config', 'school_profile_cache')) || {};
      const map = { photo: person.photoUrl, logo: profile.logoUrl, cover: profile.coverUrl || profile.schoolCoverUrl, signature: profile.principalSignatureUrl, seal: profile.sealUrl };
      const url = map[request.kind];
      const match = String(url || '').match(/\/file\/d\/([A-Za-z0-9_-]+)/);
      if (!match) return { projectId: schoolId, available: false };
      const meta = await verifySchoolFile(token, schoolId, match[1]);
      const resp = await driveJson(token, `files/${encodeURIComponent(match[1])}?alt=media`, { rawResponse: true });
      const buf = Buffer.from(await resp.arrayBuffer());
      return { projectId: schoolId, available: true, base64: buf.toString('base64'), mime: meta.mimeType || 'image/png' };
    }
    if (action === 'mobile_document') {
      const doc = await getDoc('documents', String(request.documentId || ''));
      const ownsDoc = !!doc && !doc.deleted && !doc._syncDeleted &&
        ((doc.personId === personId) ||
         (doc.studentId === person.id && (!doc.ownerRole || doc.ownerRole === sessionDoc.role)));
      if (!ownsDoc) {
        throw storageError('School document is not accessible', 'SCRIPT_OPERATION_FAILED', 403);
      }
      if (request.knownRevision && request.knownRevision === doc.documentRevision) {
        return { projectId: schoolId, unchanged: true, documentRevision: doc.documentRevision };
      }
      const meta = await verifySchoolFile(token, schoolId, doc.fileId);
      const resp = await driveJson(token, `files/${encodeURIComponent(doc.fileId)}?alt=media`, { rawResponse: true });
      const buf = Buffer.from(await resp.arrayBuffer());
      if (buf.length > 20 * 1024 * 1024) {
        throw storageError('File limit exceeded', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
      }
      return { projectId: schoolId, base64: buf.toString('base64'), mime: meta.mimeType || doc.mimeType || 'application/pdf', documentRevision: doc.documentRevision, contentHash: doc.contentHash };
    }
    if (action === 'mobile_dashboard') {
      const policy = await buildPolicy();
      const profile = (await getDoc('school_config', 'school_profile_cache')) || {};
      const templates = (await getDoc('school_settings', 'document_templates')) || {};
      const calendarSettings = (await getDoc('school_settings', 'calendar')) || { closedWeekdays: [0] };
      const notices = (await activeRows('school_notices')).sort((a, b) => Number(b.timestamp || b.createdAt || 0) - Number(a.timestamp || a.createdAt || 0)).slice(0, 100);
      const docs = (await activeRows('documents')).filter((d) => d.personId === personId || d.studentId === person.id);
      const card = docs.find((d) => d.documentKind === 'idCard' && d.ownerRole === sessionDoc.role);
      const result = {
        projectId: schoolId,
        person,
        attendancePolicy: policy,
        sessionExpiresAt: sessionDoc.expiresAt,
        school: profile,
        templates,
        calendarSettings,
        notices,
        noticeIds: notices.map((n) => n.id),
        calendar: await activeRows('school_calendar'),
        documents: docs.filter((d) => d.documentKind !== 'idCard').map((d) => ({ documentId: d.id, documentName: d.documentName, mimeType: d.mimeType, sizeBytes: d.sizeBytes, documentRevision: d.documentRevision, contentHash: d.contentHash })),
        idCardPackage: card ? { documentId: card.id, documentRevision: card.documentRevision, contentHash: card.contentHash, sizeBytes: card.sizeBytes } : null,
      };
      if (sessionDoc.role === 'student') {
        const feeRows = await activeRows('fee_ledger');
        const payRows = await activeRows('fee_payments');
        const examRows = await activeRows('exams');
        const resRows = [...(await activeRows('exam_results')), ...(await activeRows('exam_center_results'))];
        result.fees = feeRows.filter((r) => r.personId === personId || r.studentId === person.id);
        result.payments = payRows.filter((r) => r.personId === personId || r.studentId === person.id);
        result.reportCards = resRows.filter((r) => r.personId === personId || r.studentId === person.id);
        result.examinations = examRows.filter((r) => !classNumber(person.class) || classNumber(r.studentClass || r.class) === classNumber(person.class));
        result.feeStructures = (await activeRows('fee_settings')).filter((r) => String(r.className || r.class || '').toLowerCase() === String(person.class || '').toLowerCase());
      } else {
        const ownerField = sessionDoc.role === 'teacher' ? 'teacherId' : 'staffId';
        const ownerId = sessionDoc.role === 'teacher' ? (person.teacherId || person.id) : person.id;
        result.salary = (await activeRows('teacher_salary')).filter((r) => r[ownerField] === ownerId);
      }
      result.revisions = { school: String(profile._syncRevision || '1'), templates: String(templates._syncRevision || '1') };
      result.revision = sha256Hex(JSON.stringify([result.revisions, person._syncRevision || '']));
      return result;
    }
    if (action === 'mobile_mark_attendance') {
      if (sessionDoc.role === 'student' && !delivery) {
        throw storageError('Student self-attendance is disabled', 'SCRIPT_OPERATION_FAILED', 403);
      }
      const day = istDay(request.submittedAt || now());
      const id = sha256Hex(`${sessionDoc.role}/${personId}/${day}`);
      const current = (await getDoc('attendance_records', id)) || {};
      const mode = request.mode === 'exit' ? 'exit' : 'entry';
      if (mode === 'entry' && (current.checkIn || current.checkOut)) {
        throw storageError('Today’s attendance is already recorded', 'SCRIPT_OPERATION_FAILED', 409);
      }
      const doc = {
        ...current,
        personId,
        documentId: person.id,
        role: sessionDoc.role,
        ownerRole: sessionDoc.role,
        name: person.name || '',
        studentClass: person.class || '',
        rollNo: person.rollNo || '',
        date: day,
        source: 'ANDROID_QR',
        updatedAt: now(),
        [mode === 'entry' ? 'checkIn' : 'checkOut']: request.submittedAt || now(),
      };
      if (request.operationId) doc[mode === 'entry' ? 'entryOperationId' : 'exitOperationId'] = request.operationId;
      await setDoc('attendance_records', id, doc);
      return { projectId: schoolId, message: mode === 'entry' ? 'Check-in recorded' : 'Check-out recorded', record: doc };
    }
    if (action === 'mobile_attendance_list') {
      const month = String(request.month || '');
      const list = (await activeRows('attendance_records')).filter((d) => d.role === sessionDoc.role && d.personId === personId && String(d.date || '').startsWith(`${month}-`));
      return { projectId: schoolId, attendance: list, calendar: await activeRows('school_calendar'), calendarSettings: (await getDoc('school_settings', 'calendar')) || { closedWeekdays: [0] } };
    }
    if (action === 'mobile_attendance_summary') {
      const today = istDay(now());
      const rows = (await activeRows('attendance_records')).filter((d) => d.role === sessionDoc.role && d.personId === personId);
      const summary = { present: 0, absent: 0, leave: 0, total: 0 };
      for (const row of rows) {
        const day = String(row.date || '');
        if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || day > today) continue;
        if (row.verifiedAbsent === true) summary.absent++;
        else if (Number(row.checkIn || 0) > 0 || row.attendanceStatus === 'present') summary.present++;
      }
      summary.total = summary.present + summary.absent + summary.leave;
      return { projectId: schoolId, attendanceSummaryVersion: 1, asOf: today, summary };
    }
    if (action === 'mobile_profile_update') {
      if (sessionDoc.role !== 'student') throw storageError('Only student profiles can update the parent mobile number', 'SCRIPT_OPERATION_FAILED', 403);
      const phone = String(request.mobileNumber || '').replace(/\D/g, '');
      if (!/^[6-9]\d{9}$/.test(phone)) throw storageError('Enter a valid 10-digit Indian mobile number', 'SCRIPT_OPERATION_FAILED', 400);
      const ack = await setDoc('students_directory', person.id, { ...person, parentContact: phone, updatedAt: now() });
      return { projectId: schoolId, success: true, parentContact: phone, recordRevision: ack.recordRevision };
    }
    if (action === 'mobile_leave_request') {
      if (sessionDoc.role !== 'student') {
        throw storageError('Only students can submit student leave requests', 'SCRIPT_OPERATION_FAILED', 403);
      }
      const startDate = String(request.startDate || '').trim();
      const endDate = String(request.endDate || '').trim();
      const reason = String(request.reason || '').trim();
      const requestId = String(request.requestId || '').trim();
      if (!/^\d{4}-\d{2}-\d{2}$/.test(startDate) || !/^\d{4}-\d{2}-\d{2}$/.test(endDate) || endDate < startDate) {
        throw storageError('Select a valid leave date range', 'SCRIPT_OPERATION_FAILED', 400);
      }
      if (reason.length < 5 || reason.length > 500 || !/^[-A-Za-z0-9_]{16,100}$/.test(requestId)) {
        throw storageError('Enter a reason and retry the leave request', 'SCRIPT_OPERATION_FAILED', 400);
      }
      const id = 'student_leave_' + sha256Hex(JSON.stringify([schoolId, personId, requestId]));
      const prior = await getDoc('school_settings', id);
      if (prior) {
        if (prior.personId !== personId || prior.requestId !== requestId || prior.startDate !== startDate || prior.endDate !== endDate || prior.reason !== reason) {
          throw storageError('Leave request identity conflict', 'SCRIPT_OPERATION_FAILED', 409);
        }
        return { projectId: schoolId, success: true, leaveRequest: prior, duplicate: true };
      }
      const row = {
        schoolId,
        id,
        requestType: 'student_leave',
        role: 'student',
        ownerRole: 'student',
        personId,
        documentId: person.id,
        studentId: person.id,
        studentName: person.name || '',
        studentClass: person.class || '',
        rollNo: person.rollNo || '',
        startDate,
        endDate,
        reason,
        status: 'pending',
        requestId,
        submittedAt: now(),
        updatedAt: now(),
      };
      await setDoc('school_settings', id, row);
      return { projectId: schoolId, success: true, leaveRequest: row, duplicate: false };
    }
    throw storageError(`Unsupported mobile action: ${action}`, 'SCRIPT_OPERATION_FAILED', 400);
  }

  return {
    async connectOAuth({ schoolId, refreshToken, accessToken = '', expectedEmail = '' }) {
      if (!SCHOOL_ID_RE.test(String(schoolId || ''))) {
        throw storageError('Valid School ID is required.', 'SCRIPT_IDENTITY_MISMATCH', 400);
      }
      if (typeof refreshToken !== 'string' || refreshToken.trim().length < 10) {
        throw storageError('Google offline Drive access permission (refresh token) was not granted. Please connect again.', 'SCRIPT_PERMISSION_DENIED', 400);
      }
      const verifiedToken = await refreshAccessToken(refreshToken, accessToken);
      const info = await fetchUserInfo(verifiedToken);
      const verifiedEmail = String(info.email || expectedEmail || '').trim();
      const rootFolderId = await ensureRootFolder(verifiedToken, schoolId);
      await ensureSubfolder(verifiedToken, schoolId, rootFolderId, 'Saarthi_Records');
      return {
        success: true,
        schoolId,
        storageReady: true,
        mode: 'oauth_drive',
        rootFolderId,
        googleEmail: verifiedEmail,
      };
    },

    async execute({ schoolId, refreshToken, rootFolderId = '', googleEmail = '', body, lease = null }) {
      if (!SCHOOL_ID_RE.test(String(schoolId || ''))) {
        throw storageError('Valid School ID is required.', 'SCRIPT_IDENTITY_MISMATCH', 400);
      }
      return withSchoolLock(schoolId, async () =>
        withFreshDrive(refreshToken, async (token) => {
          const activeRootId = rootFolderId || (await ensureRootFolder(token, schoolId));
          const action = body?.action;

          if (action === 'managed_health') {
            return {
              success: true,
              schoolId,
              storageReady: true,
              mode: 'oauth_drive',
              googleEmail: googleEmail || '',
              rootFolderId: activeRootId,
              recordSyncVersion: 2,
              recordFieldPatchVersion: 1,
              recordWriteBatchVersion: 1,
              recordPointReadVersion: 1,
              recordDeltaBatchVersion: 1,
              recordDeltaRecordsVersion: 1,
              recordChangeHeadsVersion: 1,
              uploadResumableVersion: 1,
              documentVersions: 1,
              photoReceiptVersion: 1,
              deleteEverywhereVersion: 1,
            };
          }
          if (action === 'managed_records') {
            if (body.operation === 'read') {
              return { success: true, schoolId, ...(await readRecords(token, schoolId, activeRootId, body)) };
            }
            if (body.operation === 'write' || body.operation === 'delete') {
              return { success: true, schoolId, ...(await writeRecord(token, schoolId, activeRootId, body)) };
            }
            throw storageError('Invalid records operation', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
          }
          if (action === 'managed_records_batch') {
            const ops = Array.isArray(body.operations) ? body.operations : [];
            const acknowledgements = [];
            const dirtyEntries = new Map();
            for (const op of ops) {
              try {
                const res = await writeRecord(token, schoolId, activeRootId, op, { deferSave: true });
                const { _entry, ...ack } = res;
                if (_entry) dirtyEntries.set(op.collection, _entry);
                acknowledgements.push({ operationId: op.operationId, collection: op.collection, success: true, ...ack });
              } catch (err) {
                acknowledgements.push({ operationId: op.operationId, collection: op.collection, success: false, code: err.code || 'SCRIPT_OPERATION_FAILED' });
              }
            }
            for (const [col, entry] of dirtyEntries.entries()) {
              try {
                await saveCollectionStore(token, schoolId, activeRootId, entry);
              } catch (err) {
                collectionCache.delete(`${schoolId}:${col}`);
                for (let i = 0; i < acknowledgements.length; i++) {
                  if (acknowledgements[i].collection === col && acknowledgements[i].success) {
                    acknowledgements[i] = { operationId: acknowledgements[i].operationId, success: false, code: err.code || 'SCRIPT_OPERATION_FAILED' };
                  }
                }
              }
            }
            for (const ack of acknowledgements) delete ack.collection;
            return { success: true, schoolId, syncProtocol: 2, recordWriteBatchVersion: 1, acknowledgements };
          }
          if (action === 'managed_delta') {
            const cols = Array.isArray(body.collections) ? body.collections : [];
            const knownRevisions = body.knownRevisions && typeof body.knownRevisions === 'object' ? body.knownRevisions : {};
            const knownRecordRevisions =
              body.knownRecordRevisions && typeof body.knownRecordRevisions === 'object' ? body.knownRecordRevisions : {};
            if (body.headOnly === true) {
              const revisions = {};
              for (const col of cols) {
                if (!ALLOWED_COLLECTIONS.has(col)) continue;
                const entry = await loadCollectionStore(token, schoolId, activeRootId, col);
                revisions[col] = entry.state.collectionRevision || 'legacy';
              }
              return { success: true, schoolId, syncProtocol: 2, headOnly: true, revisions };
            }
            const changes = {};
            for (const col of cols) {
              if (!ALLOWED_COLLECTIONS.has(col)) continue;
              const checkpoint = knownRecordRevisions[col];
              changes[col] = await readRecords(token, schoolId, activeRootId, {
                action: 'managed_records',
                operation: 'read',
                collection: col,
                syncProtocol: 2,
                knownRevision: knownRevisions[col],
                ...(checkpoint ? { knownRecordRevisions: checkpoint } : {}),
              });
            }
            return { success: true, schoolId, syncProtocol: 2, changes };
          }
          if (action === 'managed_upload' || action === 'managed_upload_receipt') {
            const bytes = Buffer.from(String(body.base64 || ''), 'base64');
            if (!bytes.length || bytes.length > 20 * 1024 * 1024) {
              throw storageError('File limit exceeded', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
            }
            const subName = body.kind === 'studentDocument' ? 'Student_Documents' : body.kind === 'photo' ? 'Student_Photos' : 'School_Assets';
            const folderId = await ensureSubfolder(token, schoolId, activeRootId, subName);
            const file = await uploadMultipart(token, {
              name: String(body.name || `upload_${now()}`).slice(0, 200),
              parents: [folderId],
              mimeType: String(body.mime || 'application/octet-stream'),
              bytes,
              appProperties: {
                vidyaSaarthiSchoolId: schoolId,
                kind: String(body.kind || 'upload'),
                sha256: sha256Hex(bytes),
              },
            });
            return {
              success: true,
              schoolId,
              fileId: file.id,
              fileUrl: `https://drive.google.com/file/d/${file.id}/view`,
              sha256: sha256Hex(bytes),
              sizeBytes: bytes.length,
            };
          }
          if (action === 'managed_upload_resumable') {
            const sessionKey = String(body.uploadKey || body.uploadId || '');
            const uploadKey = `${schoolId}:${sessionKey}`;
            const subFolderForKind = (k) =>
              k === 'studentDocument' ? 'Student_Documents' : k === 'photo' ? 'Student_Photos' : 'School_Assets';

            if (body.operation === 'begin' || body.operation === 'start') {
              const existing = resumableUploads.get(uploadKey);
              if (body.operation === 'begin' && existing) {
                if (existing.committed) {
                  return {
                    success: true,
                    schoolId,
                    uploadResumableVersion: 1,
                    uploadKey: sessionKey,
                    sha256: existing.sha256,
                    sizeBytes: existing.sizeBytes,
                    offset: existing.sizeBytes,
                    committed: true,
                    fileId: existing.fileId,
                    fileUrl: existing.fileUrl,
                  };
                }
                return {
                  success: true,
                  schoolId,
                  uploadResumableVersion: 1,
                  uploadKey: sessionKey,
                  sha256: existing.sha256,
                  sizeBytes: existing.sizeBytes,
                  offset: existing.totalBytes,
                  committed: false,
                };
              }
              const up = {
                name: String(body.name || `upload_${now()}`).slice(0, 200),
                mime: String(body.mime || 'application/octet-stream'),
                kind: String(body.kind || 'upload'),
                sha256: String(body.sha256 || ''),
                sizeBytes: Number(body.sizeBytes || 0),
                totalBytes: 0,
                chunks: [],
                committed: false,
              };
              if (up.sizeBytes > 20 * 1024 * 1024) {
                throw storageError('File limit exceeded', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
              }
              resumableUploads.set(uploadKey, up);
              if (body.operation === 'start') {
                return { success: true, schoolId, started: true };
              }
              return {
                success: true,
                schoolId,
                uploadResumableVersion: 1,
                uploadKey: sessionKey,
                sha256: up.sha256,
                sizeBytes: up.sizeBytes,
                offset: 0,
                committed: false,
              };
            }
            if (body.operation === 'part') {
              let up = resumableUploads.get(uploadKey);
              if (!up && body.uploadKey && Number(body.offset || 0) === 0) {
                up = {
                  name: String(body.name || `upload_${now()}`).slice(0, 200),
                  mime: String(body.mime || 'application/octet-stream'),
                  kind: String(body.kind || 'upload'),
                  sha256: String(body.sha256 || ''),
                  sizeBytes: Number(body.sizeBytes || 0),
                  totalBytes: 0,
                  chunks: [],
                  committed: false,
                };
                resumableUploads.set(uploadKey, up);
              }
              if (!up) throw storageError('Upload session missing', 'SCRIPT_OPERATION_FAILED', 404);
              if (up.committed && body.uploadKey) {
                return {
                  success: true,
                  schoolId,
                  uploadResumableVersion: 1,
                  uploadKey: sessionKey,
                  sha256: up.sha256,
                  sizeBytes: up.sizeBytes,
                  offset: up.sizeBytes,
                  committed: true,
                  fileId: up.fileId,
                  fileUrl: up.fileUrl,
                };
              }
              const chunk = Buffer.from(String(body.base64 || ''), 'base64');
              if (body.chunkSha256 && sha256Hex(chunk) !== String(body.chunkSha256)) {
                throw storageError('Chunk hash mismatch', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
              }
              if (body.uploadKey && Number.isSafeInteger(body.offset) && body.offset < up.totalBytes) {
                return {
                  success: true,
                  schoolId,
                  uploadResumableVersion: 1,
                  uploadKey: sessionKey,
                  sha256: up.sha256,
                  sizeBytes: up.sizeBytes,
                  offset: up.totalBytes,
                  committed: false,
                };
              }
              up.totalBytes = (up.totalBytes || 0) + chunk.length;
              if (up.totalBytes > 20 * 1024 * 1024) {
                resumableUploads.delete(uploadKey);
                throw storageError('File limit exceeded', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
              }
              up.chunks.push(chunk);
              if (!body.uploadKey) {
                return { success: true, schoolId, received: true };
              }
              if (up.totalBytes < up.sizeBytes) {
                return {
                  success: true,
                  schoolId,
                  uploadResumableVersion: 1,
                  uploadKey: sessionKey,
                  sha256: up.sha256,
                  sizeBytes: up.sizeBytes,
                  offset: up.totalBytes,
                  committed: false,
                };
              }
              const bytes = Buffer.concat(up.chunks);
              if (up.sha256 && sha256Hex(bytes) !== up.sha256) {
                resumableUploads.delete(uploadKey);
                throw storageError('Upload hash mismatch', 'SCRIPT_INVALID_SYNC_OPERATION', 400);
              }
              const folderId = await ensureSubfolder(token, schoolId, activeRootId, subFolderForKind(up.kind));
              const file = await uploadMultipart(token, {
                name: up.name,
                parents: [folderId],
                mimeType: up.mime,
                bytes,
                appProperties: { vidyaSaarthiSchoolId: schoolId, kind: up.kind, sha256: sha256Hex(bytes) },
              });
              up.committed = true;
              up.fileId = file.id;
              up.fileUrl = `https://drive.google.com/file/d/${file.id}/view`;
              up.chunks = [];
              return {
                success: true,
                schoolId,
                uploadResumableVersion: 1,
                uploadKey: sessionKey,
                sha256: sha256Hex(bytes),
                sizeBytes: bytes.length,
                offset: bytes.length,
                committed: true,
                fileId: file.id,
                fileUrl: up.fileUrl,
              };
            }
            if (body.operation === 'finish') {
              const up = resumableUploads.get(uploadKey);
              if (!up) throw storageError('Upload session missing', 'SCRIPT_OPERATION_FAILED', 404);
              resumableUploads.delete(uploadKey);
              const bytes = Buffer.concat(up.chunks);
              const folderId = await ensureSubfolder(token, schoolId, activeRootId, subFolderForKind(up.kind));
              const file = await uploadMultipart(token, {
                name: up.name,
                parents: [folderId],
                mimeType: up.mime,
                bytes,
                appProperties: { vidyaSaarthiSchoolId: schoolId, kind: up.kind, sha256: sha256Hex(bytes) },
              });
              return {
                success: true,
                schoolId,
                fileId: file.id,
                fileUrl: `https://drive.google.com/file/d/${file.id}/view`,
                sha256: sha256Hex(bytes),
                sizeBytes: bytes.length,
              };
            }
          }
          if (action === 'managed_binary_download' || action === 'managed_file') {
            const meta = await verifySchoolFile(token, schoolId, body.fileId);
            const resp = await driveJson(token, `files/${encodeURIComponent(body.fileId)}?alt=media`, { rawResponse: true });
            const buf = Buffer.from(await resp.arrayBuffer());
            return {
              success: true,
              schoolId,
              fileId: meta.id,
              mime: meta.mimeType || 'application/octet-stream',
              base64: buf.toString('base64'),
              sha256: sha256Hex(buf),
              sizeBytes: buf.length,
            };
          }
          if (action === 'managed_binary_inventory') {
            const q = `trashed = false and mimeType != 'application/vnd.google-apps.folder' and mimeType != 'application/json'`;
            const list = await driveJson(token, `files?q=${encodeURIComponent(q)}&fields=files(id,name,mimeType,size,appProperties)&pageSize=1000`);
            const files = (list.files || [])
              .filter((f) => f?.appProperties?.vidyaSaarthiSchoolId === schoolId)
              .map((f) => ({ id: f.id, name: f.name, mime: f.mimeType, size: Number(f.size || 0) }));
            return { success: true, schoolId, files };
          }
          if (action === 'managed_backup' || action === 'managed_backup_snapshot') {
            const snapshot = {};
            for (const col of ALLOWED_COLLECTIONS) {
              const entry = await loadCollectionStore(token, schoolId, activeRootId, col);
              if (Object.keys(entry.state.records).length > 0) {
                snapshot[col] = entry.state.records;
              }
            }
            const bytes = Buffer.from(
              JSON.stringify({ schemaVersion: 3, schoolId, createdAt: new Date(now()).toISOString(), records: snapshot }),
              'utf8',
            );
            const folderId = await ensureSubfolder(token, schoolId, activeRootId, 'Backups');
            const file = await uploadMultipart(token, {
              name: `School_Backup_${now()}.json`,
              parents: [folderId],
              mimeType: 'application/json',
              bytes,
              appProperties: { vidyaSaarthiSchoolId: schoolId, kind: 'backup' },
            });
            return {
              success: true,
              schoolId,
              fileId: file.id,
              fileUrl: `https://drive.google.com/file/d/${file.id}/view`,
            };
          }
          if (action === 'managed_restore') {
            await verifySchoolFile(token, schoolId, body.fileId);
            const resp = await driveJson(token, `files/${encodeURIComponent(body.fileId)}?alt=media`, { rawResponse: true });
            const backup = await resp.json();
            if (backup?.schemaVersion !== 3 || backup?.schoolId !== schoolId || typeof backup?.records !== 'object') {
              throw storageError('Foreign or unsupported backup', 'SCRIPT_IDENTITY_MISMATCH', 400);
            }
            let copied = 0;
            let skipped = 0;
            for (const [col, rows] of Object.entries(backup.records)) {
              if (!ALLOWED_COLLECTIONS.has(col) || !rows || typeof rows !== 'object') continue;
              const entry = await loadCollectionStore(token, schoolId, activeRootId, col);
              for (const [id, data] of Object.entries(rows)) {
                if (entry.state.records[id]) {
                  skipped++;
                  continue;
                }
                await writeRecord(token, schoolId, activeRootId, {
                  operation: 'write',
                  collection: col,
                  id,
                  data,
                });
                copied++;
              }
            }
            return { success: true, schoolId, copied, skipped };
          }
          if (action === 'managed_mobile') {
            return { success: true, schoolId, ...(await handleMobile(token, schoolId, activeRootId, body.request || {}, lease, false)) };
          }
          if (action === 'managed_attendance_batch') {
            const ops = Array.isArray(body.operations) ? body.operations : [];
            const acknowledgements = [];
            for (const op of ops) {
              try {
                await handleMobile(token, schoolId, activeRootId, { ...(op.request || {}), action: 'mobile_mark_attendance', operationId: op.operationId }, body.lease || lease, true);
                acknowledgements.push({ operationId: op.operationId, success: true });
              } catch (err) {
                acknowledgements.push({ operationId: op.operationId, success: false, authoritative: err.status === 403 || err.status === 409 });
              }
            }
            return { success: true, schoolId, acknowledgements, deferredCount: 0, partial: false };
          }
          if (action === 'managed_summary') {
            const students = await loadCollectionStore(token, schoolId, activeRootId, 'students_directory');
            const studentCount = Object.values(students.state.records).filter((r) => r && !r._syncDeleted).length;
            return { success: true, schoolId, studentCount, driveBytes: 0, partial: false };
          }
          if (action === 'managed_storage_quota') {
            const about = await driveJson(token, 'about?fields=storageQuota');
            return { success: true, schoolId, quota: about.storageQuota || {} };
          }
          if (action === 'managed_recycle') {
            const op = String(b.operation || 'list');
            const serverNow = Date.now();
            if (op === 'list') {
              const col = String(b.collection || 'students_directory');
              const entry = await loadCollectionStore(token, schoolId, activeRootId, col);
              const rawEntries = [];
              for (const [id, rec] of Object.entries(entry.state.records || {})) {
                if (!rec || rec._syncDeleted !== true) continue;
                const deletedAt = typeof rec.deletedAt === 'number' ? rec.deletedAt : (typeof rec.updatedAt === 'number' ? rec.updatedAt : serverNow);
                const recoverUntil = deletedAt + 30 * 86400000;
                rawEntries.push({
                  collection: col,
                  id: String(id),
                  fileId: `${col}::${id}`,
                  name: rec.name || rec.studentName || rec.teacherName || rec.title || rec.receiptNo || String(id),
                  deletedRevision: String(rec._syncRevision || `deleted-${deletedAt}`),
                  deletedAt,
                  deletedBy: rec.deletedBy || rec.updatedBy || 'School Admin',
                  recoverUntil,
                  status: recoverUntil > serverNow ? 'recoverable' : 'expired',
                });
              }
              rawEntries.sort((a, b2) => b2.deletedAt - a.deletedAt);
              const limited = rawEntries.slice(0, 25);
              return {
                success: true,
                schoolId,
                recycleVersion: 1,
                serverNow,
                partial: rawEntries.length > 25,
                nextAfter: rawEntries.length > 25 ? limited[limited.length - 1].id : null,
                entries: limited,
              };
            }
            if (op === 'restore') {
              const fileId = String(b.fileId || '');
              const sep = fileId.indexOf('::');
              if (sep <= 0) throw storageError('Invalid recycle target', 'RECYCLE_INVALID_TARGET', 400);
              const col = fileId.slice(0, sep);
              const id = fileId.slice(sep + 2);
              const entry = await loadCollectionStore(token, schoolId, activeRootId, col);
              const rec = entry.state.records[id];
              if (!rec || rec._syncDeleted !== true) {
                throw storageError('Deleted record not found in Recycle Bin', 'RECYCLE_NOT_FOUND', 404);
              }
              const newRev = `rev-${serverNow}-${Math.random().toString(36).slice(2, 8)}`;
              delete rec._syncDeleted;
              delete rec._syncDeletedOwner;
              rec.deleted = false;
              rec._syncRevision = newRev;
              rec._syncRecycleRestoreId = String(b.operationId || '');
              rec.updatedAt = serverNow;
              entry.state.collectionRevision = newRev;
              await saveCollectionStore(token, schoolId, activeRootId, entry);
              return {
                success: true,
                schoolId,
                restored: true,
                syncProtocol: 2,
                collection: col,
                id,
                recordRevision: newRev,
              };
            }
            return { success: true, schoolId, entries: [] };
          }
          if (action === 'managed_view') {
            const viewMap = [
              ['exams', ['exams']],
              ['examResults', ['exam_center_results', 'exam_results']],
              ['fee_settings', ['fee_settings']],
              ['fee_ledger', ['fee_ledger']],
              ['fee_payments', ['fee_payments']],
              ['school_notices', ['school_notices']],
              ['school_config', ['school_config']],
              ['school_settings', ['school_settings']],
            ];
            const known = body.knownRevisions && typeof body.knownRevisions === 'object' ? body.knownRevisions : {};
            const groups = {};
            const revisions = {};
            for (const [groupKey, cols] of viewMap) {
              const merged = {};
              const revParts = [];
              for (const col of cols) {
                const entry = await loadCollectionStore(token, schoolId, activeRootId, col);
                revParts.push(entry.state.collectionRevision || 'legacy');
                for (const [id, rec] of Object.entries(entry.state.records || {})) {
                  if (rec && !rec._syncDeleted && !rec.deleted) {
                    merged[id] = { ...rec, id, schoolId };
                  }
                }
              }
              const rev = sha256Hex(revParts.join('|'));
              revisions[groupKey] = rev;
              if (known[groupKey] === rev) continue;
              const allRows = Object.values(merged);
              groups[groupKey] = { rows: allRows.slice(0, 100), count: allRows.length };
            }
            return { success: true, schoolId, groups, revisions };
          }
          throw storageError(`Unknown managed storage action: ${action}`, 'SCRIPT_OPERATION_FAILED', 400);
        }),
      );
    },
  };
}

module.exports = { createOAuthDriveStorage, ALLOWED_COLLECTIONS };
