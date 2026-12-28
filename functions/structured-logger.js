'use strict';
const { randomUUID } = require('node:crypto');

const SENSITIVE_KEYS = new Set([
  'password',
  'adminpassword',
  'token',
  'idtoken',
  'schoolidtoken',
  'accesstoken',
  'refreshtoken',
  'secret',
  'apikey',
  'authorization',
]);

function redactMeta(meta) {
  if (!meta || typeof meta !== 'object') return {};
  const out = {};
  for (const [k, v] of Object.entries(meta)) {
    if (SENSITIVE_KEYS.has(k.toLowerCase())) {
      out[k] = '[REDACTED]';
    } else if (v && typeof v === 'object' && !Array.isArray(v)) {
      out[k] = redactMeta(v);
    } else {
      out[k] = v;
    }
  }
  return out;
}

function logStructured({ requestId, action, schoolId = '', status = 200, durationMs = 0, meta = {} }) {
  const entry = {
    ts: new Date().toISOString(),
    requestId: requestId || randomUUID(),
    action: String(action || 'unknown'),
    schoolId: String(schoolId || ''),
    status: Number(status) || 200,
    durationMs: Math.max(0, Math.round(Number(durationMs) || 0)),
    ...redactMeta(meta),
  };
  return entry;
}

module.exports = { redactMeta, logStructured };
