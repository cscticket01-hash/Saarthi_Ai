'use strict';

const {createCipheriv, createDecipheriv, createHmac, randomBytes, randomInt, timingSafeEqual} = require('node:crypto');

const TTL = 5 * 60_000;
const RESEND_WAIT = 60_000;
const SCHOOL_OTP_COOLDOWN_MS = 10 * 60_000;
const SCHOOL_OTP_WINDOW_MS = 24 * 60 * 60_000;
const SCHOOL_OTP_MAX_PER_24H = 3;
const ROLES = new Set(['student', 'teacher', 'office_staff', 'other_staff']);
const CHANNELS = new Set(['email', 'school']);
const ALLOWED_EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function refuse(status, code, message) {
  throw Object.assign(new Error(message), {status, code, publicMessage: true});
}

function schoolDay(at) {
  return new Date(at + 19_800_000).toISOString().slice(0, 10);
}

// The broker must obtain principal and installationId from its verified school
// records, never from QR fields or from a role/email supplied by the client.
// School login codes can be requested remotely (e.g. from home over a phone
// call) and are only shown to an authenticated school admin on Windows.
function createMobileLoginOtp({db, secret, sendEmail, now = Date.now}) {
  if (!/^[a-f0-9]{64}$/i.test(secret || '')) {
    throw new Error('Mobile login OTP secret is not configured');
  }
  const key = Buffer.from(secret, 'hex');
  const hash = (...parts) => createHmac('sha256', key)
    .update(JSON.stringify(parts)).digest('hex');

  function principalRef(principal) {
    if (!/^vs-[a-f0-9]{32}$/.test(principal?.schoolId || '') ||
        !ROLES.has(principal.role) ||
        typeof principal.personId !== 'string' || !principal.personId ||
        principal.personId.length > 200) throw new Error('Verified school member required');
    return db.doc('mobile_login_otp/' +
      hash('principal', principal.schoolId, principal.role, principal.personId));
  }

  function seal(code, requestId) {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', key, iv);
    cipher.setAAD(Buffer.from('school-otp:' + requestId));
    const body = Buffer.concat([cipher.update(code, 'utf8'), cipher.final()]);
    return [iv, cipher.getAuthTag(), body].map(value => value.toString('base64')).join('.');
  }

  function unseal(value, requestId) {
    const [iv, tag, body] = value.split('.').map(part => Buffer.from(part, 'base64'));
    const cipher = createDecipheriv('aes-256-gcm', key, iv);
    cipher.setAAD(Buffer.from('school-otp:' + requestId));
    cipher.setAuthTag(tag);
    return Buffer.concat([cipher.update(body), cipher.final()]).toString('utf8');
  }

  async function request({principal, channel, installationId}) {
    if (!CHANNELS.has(channel) || !/^[a-f0-9]{32,128}$/i.test(installationId || '')) {
      refuse(400, 'INVALID_OTP_REQUEST', 'Invalid login code request.');
    }
    const email = String(principal?.email || '').trim().toLowerCase();
    if (channel === 'email' && (!ALLOWED_EMAIL.test(email) || !sendEmail)) {
      refuse(409, 'EMAIL_OTP_UNAVAILABLE', 'Email OTP is unavailable for this school record.');
    }
    const ref = principalRef(principal);
    const at = now(), day = schoolDay(at);
    const quota = db.doc('mobile_login_otp_quota/brevo-' + day);
    const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
    const requestId = randomBytes(16).toString('hex');
    let resendWaitMs = RESEND_WAIT;
    await db.runTransaction(async tx => {
      const old = (await tx.get(ref)).data() || {};
      const counter = old.day === day ? old[channel] || 0 : 0;
      let schoolWindowStartAt = old.schoolWindowStartAt ?? null;
      let schoolWindowCount = old.schoolWindowCount || 0;
      let lastSchoolRequestAt = old.lastSchoolRequestAt ?? null;
      if (channel === 'school') {
        resendWaitMs = SCHOOL_OTP_COOLDOWN_MS;
        if (schoolWindowStartAt == null || at >= schoolWindowStartAt + SCHOOL_OTP_WINDOW_MS) {
          schoolWindowStartAt = at;
          schoolWindowCount = 0;
        }
        if (schoolWindowCount >= SCHOOL_OTP_MAX_PER_24H) {
          refuse(429, 'OTP_SCHOOL_24H_LIMIT', 'School OTP limit (3) reached. Try again 24 hours after your first OTP.');
        }
        if (lastSchoolRequestAt != null && at < lastSchoolRequestAt + SCHOOL_OTP_COOLDOWN_MS) {
          const mins = Math.ceil((lastSchoolRequestAt + SCHOOL_OTP_COOLDOWN_MS - at) / 60_000);
          refuse(429, 'OTP_SCHOOL_COOLDOWN', `Wait ${mins} minute(s) before requesting another School OTP.`);
        }
        schoolWindowCount += 1;
        lastSchoolRequestAt = at;
      } else {
        if (at < (old.lastRequestAt ?? -RESEND_WAIT) + RESEND_WAIT) {
          refuse(429, 'OTP_RESEND_WAIT', 'Wait 60 seconds before requesting another code.');
        }
        if (counter >= 4) refuse(429, 'OTP_PERSON_DAILY_LIMIT', 'Daily limit for this code type reached.');
      }
      if (channel === 'email') {
        const usage = (await tx.get(quota)).data()?.count || 0;
        if (usage >= 300) refuse(429, 'OTP_EMAIL_QUOTA', 'Daily email limit reached. School code is available on campus.');
        tx.set(quota, {count: usage + 1, updatedAt: at});
      }
      tx.set(ref, {
        schoolId: principal.schoolId, role: principal.role, personId: principal.personId,
        displayName: String(principal.name || '').slice(0, 160),
        day, email: (old.day === day ? old.email || 0 : 0) + (channel === 'email' ? 1 : 0),
        school: (old.day === day ? old.school || 0 : 0) + (channel === 'school' ? 1 : 0),
        schoolWindowStartAt, schoolWindowCount, lastSchoolRequestAt,
        lastRequestAt: at, channel, requestId, expiresAt: at + TTL,
        installationHash: hash('installation', installationId),
        codeHash: hash('otp', requestId, code), attempts: 0,
        sealedSchoolCode: channel === 'school' ? seal(code, requestId) : null,
      });
    });
    if (channel === 'email') await sendEmail({email, code});
    return {requestId, expiresAt: at + TTL, resendAfter: at + resendWaitMs};
  }

  async function revealSchoolCode({schoolId, principal, requestId}) {
    if (principal?.schoolId !== schoolId) refuse(403, 'OTP_SCHOOL_MISMATCH', 'School request is unavailable.');
    const row = (await principalRef(principal).get()).data();
    if (!row || row.channel !== 'school' || row.requestId !== requestId ||
        row.expiresAt <= now() || row.attempts >= 5 || !row.sealedSchoolCode) {
      refuse(409, 'OTP_EXPIRED', 'School code is no longer available.');
    }
    return {code: unseal(row.sealedSchoolCode, requestId), expiresAt: row.expiresAt};
  }

  async function verify({principal, installationId, requestId, code}) {
    if (!/^\d{6}$/.test(code || '') || !/^[a-f0-9]{32,128}$/i.test(installationId || '')) {
      refuse(400, 'INVALID_OTP', 'Enter a valid six-digit code.');
    }
    const ref = principalRef(principal);
    const accepted = await db.runTransaction(async tx => {
      const row = (await tx.get(ref)).data();
      if (!row || row.requestId !== requestId || row.expiresAt <= now() ||
          row.attempts >= 5 || !row.codeHash ||
          row.installationHash !== hash('installation', installationId)) return false;
      const expected = Buffer.from(hash('otp', requestId, code), 'hex');
      const actual = Buffer.from(row.codeHash, 'hex');
      const matched = actual.length === expected.length && timingSafeEqual(actual, expected);
      tx.set(ref, matched || row.attempts === 4
        ? {attempts: row.attempts + 1, codeHash: null, sealedSchoolCode: null}
        : {attempts: row.attempts + 1}, {merge: true});
      return matched;
    });
    if (!accepted) refuse(403, 'OTP_REJECTED', 'Code is incorrect, expired, or already used.');
  }

  async function listSchoolCodes(schoolId) {
    const snapshot = await db.collection('mobile_login_otp').where('schoolId', '==', schoolId).get();
    return snapshot.docs.map(doc => doc.data()).filter(row => row.channel === 'school' &&
      row.expiresAt > now() && row.attempts < 5 && row.sealedSchoolCode)
      .map(({role, personId, displayName, requestId, expiresAt}) =>
        ({role, personId, displayName, requestId, expiresAt}))
      .sort((a, b) => a.expiresAt - b.expiresAt);
  }

  return {request, verify, revealSchoolCode, listSchoolCodes};
}

function createBrevoLoginSender({apiKey, sender, fetchImpl = fetch}) {
  if (!apiKey || !ALLOWED_EMAIL.test(sender || '')) throw new Error('Brevo sender is not configured');
  return async ({email, code}) => {
    const reply = await fetchImpl('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: {'api-key': apiKey, 'Content-Type': 'application/json'},
      body: JSON.stringify({
        sender: {email: sender, name: 'Vidya Saarthi'},
        to: [{email}],
        subject: 'Your Vidya Saarthi login code',
        textContent: 'Your login code is ' + code + '. It expires in 5 minutes.',
      }),
      signal: AbortSignal.timeout(10_000),
    }).catch(() => {
      refuse(503, 'OTP_EMAIL_SEND_FAILED', 'The email code could not be sent.');
    });
    if (reply.status === 429) refuse(429, 'OTP_EMAIL_QUOTA', 'Email sending is temporarily limited. Request a school code on campus.');
    if (!reply.ok) refuse(503, 'OTP_EMAIL_SEND_FAILED', 'The email code could not be sent.');
  };
}

module.exports = {createMobileLoginOtp, createBrevoLoginSender};
