'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {createMobileLoginOtp, createBrevoLoginSender} = require('../mobile-login-otp');

const schoolId = 'vs-' + 'a'.repeat(32);
const principal = {schoolId, role: 'student', personId: 'fixture', name: 'Test Member', email: 'parent@example.com'};
const installationId = 'a'.repeat(32);
const schoolLocation = {latitude: 26, longitude: 92, radiusMeters: 80};
const location = {...schoolLocation, accuracy: 15};

function fixture() {
  const rows = new Map(), sent = [];
  let time = Date.parse('2026-12-06T07:00:00Z');
  const db = {
    doc: name => ({name, get: async () => ({data: () => rows.get(name)})}),
    runTransaction: async action => {
      const writes = [];
      const result = await action({
        get: ref => ref.get(),
        set: (ref, data, options) => writes.push([ref.name, options?.merge ? {...rows.get(ref.name), ...data} : data]),
      });
      for (const [name, data] of writes) rows.set(name, data);
      return result;
    },
  };
  const otp = createMobileLoginOtp({db, secret: 'e'.repeat(64),
    sendEmail: async payload => sent.push(payload), now: () => time});
  return {otp, rows, sent, advance: ms => { time += ms; }};
}

test('email uses the stored parent address and code is installation-bound and single-use', async () => {
  const {otp, sent} = fixture();
  const {requestId} = await otp.request({principal, installationId, channel: 'email'});
  const {email, code} = sent[0];
  assert.equal(email, principal.email);
  const proof = {principal, installationId, requestId, code};
  await assert.rejects(otp.verify({...proof, installationId: 'b'.repeat(32)}), {code: 'OTP_REJECTED'});
  await otp.verify(proof);
  await assert.rejects(otp.verify(proof), {code: 'OTP_REJECTED'});
});

test('school code requires campus location and disappears on expiry', async () => {
  const {otp, advance, rows} = fixture();
  const request = {principal, installationId, channel: 'school', schoolLocation};
  await assert.rejects(otp.request({...request, location: {...location, latitude: 28}}), {code: 'OUTSIDE_SCHOOL'});
  const {requestId} = await otp.request({...request, location});
  const args = {schoolId, principal, requestId};
  const result = await otp.revealSchoolCode(args);
  assert.match(result.code, /^\d{6}$/);
  assert.ok([...rows.values()].every(row => !Object.values(row).includes(result.code)));
  await assert.rejects(otp.revealSchoolCode({...args, schoolId: 'vs-' + 'b'.repeat(32)}), {code: 'OTP_SCHOOL_MISMATCH'});
  advance(300_000);
  await assert.rejects(otp.revealSchoolCode(args), {code: 'OTP_EXPIRED'});
});

test('wrong attempts are committed and the fifth invalidates the correct OTP', async () => {
  const {otp, sent} = fixture();
  const {requestId} = await otp.request({principal, installationId, channel: 'email'});
  const code = sent[0].code;
  const proof = {principal, installationId, requestId};
  const wrong = code === '123456' ? '654321' : '123456';
  for (let i = 0; i < 5; i++) await assert.rejects(otp.verify({...proof, code: wrong}), {code: 'OTP_REJECTED'});
  await assert.rejects(otp.verify({...proof, code}), {code: 'OTP_REJECTED'});
});

test('limits are separate by channel and Brevo quota is shared', async () => {
  const {otp, rows, advance} = fixture();
  const email = {principal, installationId, channel: 'email'};
  const school = {...email, channel: 'school', schoolLocation, location};
  await otp.request(email);
  await assert.rejects(otp.request(email), {code: 'OTP_RESEND_WAIT'});
  for (let i = 0; i < 3; i++) {
    advance(60_000);
    await otp.request(email);
  }
  advance(60_000);
  await assert.rejects(otp.request(email), {code: 'OTP_PERSON_DAILY_LIMIT'});
  await otp.request(school);
  rows.set('mobile_login_otp_quota/brevo-2026-12-06', {count: 300});
  const other = { ...principal, personId: 'teacher-fixture', role: 'teacher' };
  await assert.rejects(otp.request({...email, principal: other}), {code: 'OTP_EMAIL_QUOTA'});
  await otp.request({...school, principal: other});
});

test('Brevo transport sends one transactional email to the resolved recipient', async () => {
  const sender = createBrevoLoginSender({apiKey: 'fixture', sender: 'login@example.com',
    fetchImpl: async (url, options) => {
      assert.equal(url, 'https://api.brevo.com/v3/smtp/email');
      const payload = JSON.parse(options.body);
      assert.deepEqual(payload.to, [{email: principal.email}]);
      assert.match(payload.textContent, /123456/);
      return {ok: true};
    }});
  await sender({email: principal.email, code: '123456'});
});

test('Brevo quota and network errors return safe login errors', async () => {
  const config = {apiKey: 'fixture', sender: 'login@example.com'};
  const message = {email: principal.email, code: '123456'};
  const limited = createBrevoLoginSender({...config, fetchImpl: async () => ({ok: false, status: 429})});
  await assert.rejects(limited(message), {status: 429, code: 'OTP_EMAIL_QUOTA'});
  const offline = createBrevoLoginSender({...config, fetchImpl: async () => { throw Error('private provider error'); }});
  await assert.rejects(offline(message), {status: 503, code: 'OTP_EMAIL_SEND_FAILED'});
});
