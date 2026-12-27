const crypto = require('crypto');

const DAY = 86400000;

/**
 * Authoritative server-side billing catalog.
 * Client-submitted prices are never trusted; amounts are resolved strictly here.
 */
const BILLING_CATALOG = Object.freeze({
  license_6m: Object.freeze({
    sku: 'license_6m',
    title: 'School License (6 Months)',
    category: 'license',
    amountPaise: 299900,
    currency: 'INR',
    durationDays: 180,
    description: 'Full Windows Admin, Android App & Cloud Sync for 6 months.',
  }),
  license_annual: Object.freeze({
    sku: 'license_annual',
    title: 'School License (1 Year)',
    category: 'license',
    amountPaise: 499900,
    currency: 'INR',
    durationDays: 365,
    description: 'Full Windows Admin, Android App & Cloud Sync for 12 months.',
  }),
  template_pack_pro: Object.freeze({
    sku: 'template_pack_pro',
    title: 'Premium ID Card & Marksheet Pack',
    category: 'entitlement',
    amountPaise: 99900,
    currency: 'INR',
    durationDays: 0,
    description: 'Unlocks all Pro ID Card, Admit Card, Certificate & Marksheet templates.',
  }),
  addon_whatsapp_alerts: Object.freeze({
    sku: 'addon_whatsapp_alerts',
    title: 'Automated Parent Alerts Add-on (1 Year)',
    category: 'entitlement',
    amountPaise: 149900,
    currency: 'INR',
    durationDays: 365,
    description: 'Unlocks automated fee reminders, attendance & notice alerts.',
  }),
});

/**
 * Sliding-window in-memory rate limiter for API routes.
 */
class RateLimiter {
  constructor({ windowMs = 60000, maxRequests = 20 } = {}) {
    this.windowMs = windowMs;
    this.maxRequests = maxRequests;
    this._buckets = new Map();
  }

  check(key, now = Date.now()) {
    const k = String(key || 'anonymous');
    const cutoff = now - this.windowMs;
    const prev = this._buckets.get(k) || [];
    const active = prev.filter((t) => t > cutoff);
    if (active.length >= this.maxRequests) {
      this._buckets.set(k, active);
      return { allowed: false, remaining: 0, retryAfterMs: Math.max(1, active[0] + this.windowMs - now) };
    }
    active.push(now);
    this._buckets.set(k, active);
    return { allowed: true, remaining: this.maxRequests - active.length, retryAfterMs: 0 };
  }
}

function validIdempotencyKey(raw) {
  const key = String(raw || '').trim();
  return /^[A-Za-z0-9_-]{16,128}$/.test(key) ? key : '';
}

function verifyWebhookSignature({ rawBody, signature, secret }) {
  const sig = String(signature || '').trim();
  const sec = String(secret || '').trim();
  if (!sig || !sec || rawBody === undefined || rawBody === null) return false;
  const payload = Buffer.isBuffer(rawBody) ? rawBody : Buffer.from(String(rawBody), 'utf8');
  const expected = crypto.createHmac('sha256', sec).update(payload).digest('hex');
  const sigBuf = Buffer.from(sig, 'utf8');
  const expBuf = Buffer.from(expected, 'utf8');
  if (sigBuf.length !== expBuf.length) return false;
  return crypto.timingSafeEqual(sigBuf, expBuf);
}

async function createBillingOrder({ db, schoolId, sku, idempotencyKey, now = Date.now() }) {
  const item = BILLING_CATALOG[String(sku || '').trim()];
  if (!item) {
    const err = new Error('Unknown billing SKU.');
    err.status = 400;
    throw err;
  }
  const key = validIdempotencyKey(idempotencyKey);
  if (!key) {
    const err = new Error('Valid idempotencyKey (16-128 chars) is required.');
    err.status = 400;
    throw err;
  }
  if (!schoolId) {
    const err = new Error('Authenticated schoolId is required.');
    err.status = 401;
    throw err;
  }

  const orderId = `${schoolId}_${key}`;
  const ref = db.doc(`payment_orders/${orderId}`);
  return db.runTransaction(async (tx) => {
    const existing = await tx.get(ref);
    if (existing.exists) {
      return { reused: true, order: existing.data() };
    }
    const order = {
      orderId,
      idempotencyKey: key,
      schoolId,
      sku: item.sku,
      title: item.title,
      category: item.category,
      amountPaise: item.amountPaise,
      currency: item.currency,
      durationDays: item.durationDays,
      status: 'created',
      createdAt: now,
      updatedAt: now,
    };
    tx.create(ref, order);
    return { reused: false, order };
  });
}

async function processBillingWebhook({
  db,
  eventId,
  orderId,
  gatewayPaymentId,
  amountPaise,
  status,
  now = Date.now(),
}) {
  const cleanEventId = String(eventId || '').trim();
  const cleanOrderId = String(orderId || '').trim();
  if (!cleanEventId || !cleanOrderId) {
    const err = new Error('eventId and orderId are required.');
    err.status = 400;
    throw err;
  }

  const orderRef = db.doc(`payment_orders/${cleanOrderId}`);
  const auditRef = db.doc(`payment_audit/${cleanEventId}`);

  return db.runTransaction(async (tx) => {
    const auditSnap = await tx.get(auditRef);
    if (auditSnap.exists) {
      return { alreadyProcessed: true, status: 'duplicate_event' };
    }

    const orderSnap = await tx.get(orderRef);
    if (!orderSnap.exists) {
      const err = new Error('Payment order not found.');
      err.status = 404;
      throw err;
    }

    const order = orderSnap.data();
    if (order.status === 'paid') {
      tx.create(auditRef, {
        eventId: cleanEventId,
        orderId: cleanOrderId,
        schoolId: order.schoolId,
        result: 'already_paid',
        at: now,
      });
      return { alreadyProcessed: true, order };
    }

    if (String(status || '').toLowerCase() !== 'paid') {
      tx.update(orderRef, { status: String(status || 'failed'), updatedAt: now });
      tx.create(auditRef, {
        eventId: cleanEventId,
        orderId: cleanOrderId,
        schoolId: order.schoolId,
        result: String(status || 'failed'),
        at: now,
      });
      return { alreadyProcessed: false, unlocked: false, status: String(status || 'failed') };
    }

    if (Number(amountPaise) !== Number(order.amountPaise)) {
      const err = new Error('Webhook amount mismatch.');
      err.status = 400;
      throw err;
    }

    const item = BILLING_CATALOG[order.sku];
    if (!item) {
      const err = new Error('Order SKU no longer valid.');
      err.status = 400;
      throw err;
    }

    let licenseExpiresAt = null;
    if (item.category === 'license') {
      const schoolRef = db.doc(`schools/${order.schoolId}/school_config/license`);
      const schoolSnap = await tx.get(schoolRef);
      const currentExp = schoolSnap.exists ? Number(schoolSnap.data().expiresAt || 0) : 0;
      const base = Math.max(now, currentExp);
      licenseExpiresAt = base + item.durationDays * DAY;
      tx.set(
        schoolRef,
        {
          schoolId: order.schoolId,
          expiresAt: licenseExpiresAt,
          lastOrderId: cleanOrderId,
          purchased: true,
          updatedAt: now,
        },
        { merge: true }
      );
    } else {
      const entRef = db.doc(`schools/${order.schoolId}/school_config/entitlements`);
      const entSnap = await tx.get(entRef);
      const current = entSnap.exists ? entSnap.data() : {};
      const expiresAt = item.durationDays > 0 ? now + item.durationDays * DAY : null;
      tx.set(
        entRef,
        {
          ...current,
          [item.sku]: {
            active: true,
            orderId: cleanOrderId,
            unlockedAt: now,
            ...(expiresAt ? { expiresAt } : {}),
          },
          updatedAt: now,
        },
        { merge: true }
      );
    }

    const updatedOrder = {
      ...order,
      status: 'paid',
      gatewayPaymentId: String(gatewayPaymentId || ''),
      paidAt: now,
      updatedAt: now,
      ...(licenseExpiresAt ? { licenseExpiresAt } : {}),
    };
    tx.update(orderRef, updatedOrder);
    tx.create(auditRef, {
      eventId: cleanEventId,
      orderId: cleanOrderId,
      schoolId: order.schoolId,
      sku: order.sku,
      amountPaise: order.amountPaise,
      gatewayPaymentId: String(gatewayPaymentId || ''),
      result: 'paid_unlocked',
      at: now,
    });
    return { alreadyProcessed: false, unlocked: true, order: updatedOrder };
  });
}

async function getBillingEntitlements({ db, schoolId }) {
  if (!schoolId) return { catalog: Object.values(BILLING_CATALOG), entitlements: {}, license: null };
  const [entSnap, licSnap] = await Promise.all([
    db.doc(`schools/${schoolId}/school_config/entitlements`).get(),
    db.doc(`schools/${schoolId}/school_config/license`).get(),
  ]);
  return {
    catalog: Object.values(BILLING_CATALOG),
    entitlements: entSnap.exists ? entSnap.data() : {},
    license: licSnap.exists ? licSnap.data() : null,
  };
}

module.exports = {
  BILLING_CATALOG,
  RateLimiter,
  validIdempotencyKey,
  verifyWebhookSignature,
  createBillingOrder,
  processBillingWebhook,
  getBillingEntitlements,
};
