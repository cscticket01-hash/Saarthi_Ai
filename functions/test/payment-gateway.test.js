const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');

const {
  RateLimiter,
  verifyWebhookSignature,
  createBillingOrder,
  processBillingWebhook,
  getBillingEntitlements,
} = require('../payment-gateway');

function makeFakeDb() {
  const store = new Map();
  const doc = (path) => ({
    path,
    async get() {
      const has = store.has(path);
      return { exists: has, data: () => (has ? structuredClone(store.get(path)) : undefined) };
    },
    async set(data, opts) {
      if (opts && opts.merge && store.has(path)) {
        store.set(path, { ...store.get(path), ...structuredClone(data) });
      } else {
        store.set(path, structuredClone(data));
      }
    },
  });
  return {
    doc,
    async runTransaction(fn) {
      const tx = {
        async get(ref) { return ref.get(); },
        create(ref, data) {
          if (store.has(ref.path)) throw new Error('Already exists: ' + ref.path);
          store.set(ref.path, structuredClone(data));
        },
        set(ref, data, opts) {
          if (opts && opts.merge && store.has(ref.path)) {
            store.set(ref.path, { ...store.get(ref.path), ...structuredClone(data) });
          } else {
            store.set(ref.path, structuredClone(data));
          }
        },
        update(ref, data) {
          if (!store.has(ref.path)) throw new Error('Missing: ' + ref.path);
          store.set(ref.path, { ...store.get(ref.path), ...structuredClone(data) });
        },
      };
      return fn(tx);
    },
  };
}

test('RateLimiter enforces maxRequests per window and recovers after window', () => {
  const limiter = new RateLimiter({ windowMs: 1000, maxRequests: 2 });
  assert.equal(limiter.check('school_a', 100).allowed, true);
  assert.equal(limiter.check('school_a', 200).allowed, true);
  assert.equal(limiter.check('school_a', 300).allowed, false);
  assert.equal(limiter.check('school_b', 300).allowed, true);
  assert.equal(limiter.check('school_a', 1200).allowed, true);
});

test('createBillingOrder is idempotent and enforces server-side pricing', async () => {
  const db = makeFakeDb();
  const first = await createBillingOrder({
    db,
    schoolId: 'school_1',
    sku: 'license_annual',
    idempotencyKey: 'idem_key_1234567890',
    now: 1000,
  });
  assert.equal(first.reused, false);
  assert.equal(first.order.amountPaise, 499900);

  const retry = await createBillingOrder({
    db,
    schoolId: 'school_1',
    sku: 'license_annual',
    idempotencyKey: 'idem_key_1234567890',
    now: 2000,
  });
  assert.equal(retry.reused, true);
  assert.equal(retry.order.createdAt, 1000);
});

test('verifyWebhookSignature validates HMAC-SHA256 and rejects tampering', () => {
  const secret = 'whsec_test_secret_123';
  const body = JSON.stringify({ eventId: 'evt_1', orderId: 'ord_1', status: 'paid' });
  const sig = crypto.createHmac('sha256', secret).update(body).digest('hex');

  assert.equal(verifyWebhookSignature({ rawBody: body, signature: sig, secret }), true);
  assert.equal(verifyWebhookSignature({ rawBody: body + ' ', signature: sig, secret }), false);
  assert.equal(verifyWebhookSignature({ rawBody: body, signature: 'bad', secret }), false);
});

test('processBillingWebhook atomically extends license and unlocks entitlements once', async () => {
  const db = makeFakeDb();
  const licOrder = await createBillingOrder({
    db,
    schoolId: 'school_1',
    sku: 'license_annual',
    idempotencyKey: 'idem_lic_1234567890',
    now: 5000,
  });
  const res1 = await processBillingWebhook({
    db,
    eventId: 'evt_lic_1',
    orderId: licOrder.order.orderId,
    gatewayPaymentId: 'pay_1',
    amountPaise: 499900,
    status: 'paid',
    now: 6000,
  });
  assert.equal(res1.unlocked, true);

  const dup = await processBillingWebhook({
    db,
    eventId: 'evt_lic_1',
    orderId: licOrder.order.orderId,
    gatewayPaymentId: 'pay_1',
    amountPaise: 499900,
    status: 'paid',
    now: 7000,
  });
  assert.equal(dup.alreadyProcessed, true);

  const tplOrder = await createBillingOrder({
    db,
    schoolId: 'school_1',
    sku: 'template_pack_pro',
    idempotencyKey: 'idem_tpl_1234567890',
    now: 8000,
  });
  await processBillingWebhook({
    db,
    eventId: 'evt_tpl_1',
    orderId: tplOrder.order.orderId,
    gatewayPaymentId: 'pay_2',
    amountPaise: 99900,
    status: 'paid',
    now: 9000,
  });

  const summary = await getBillingEntitlements({ db, schoolId: 'school_1' });
  assert.equal(summary.license.purchased, true);
  assert.equal(summary.entitlements.template_pack_pro.active, true);
});
