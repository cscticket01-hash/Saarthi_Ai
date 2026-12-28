const test = require('node:test');
const assert = require('node:assert/strict');
const { redactMeta, logStructured } = require('../structured-logger');

test('logStructured emits JSON log with requestId and redacts secrets', () => {
  const entry = logStructured({
    requestId: 'req_123',
    action: 'billing/create-order',
    schoolId: 'vs-1234',
    status: 200,
    durationMs: 42,
    meta: {
      password: 'secret_password',
      schoolIdToken: 'jwt_token_value',
      sku: 'license_annual',
    },
  });
  assert.equal(entry.requestId, 'req_123');
  assert.equal(entry.action, 'billing/create-order');
  assert.equal(entry.password, '[REDACTED]');
  assert.equal(entry.schoolIdToken, '[REDACTED]');
  assert.equal(entry.sku, 'license_annual');
});

test('redactMeta handles nested sensitive keys', () => {
  const clean = redactMeta({ nested: { apiKey: 'sk_live_123', ok: true } });
  assert.equal(clean.nested.apiKey, '[REDACTED]');
  assert.equal(clean.nested.ok, true);
});
