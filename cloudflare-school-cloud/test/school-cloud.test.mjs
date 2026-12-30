import test from "node:test";
import assert from "node:assert/strict";
import { handleSchoolCloud, resetOtpRateLimitsForTests } from "../src/index.js";

const SCHOOL_ID = "vs-11111111111111111111111111111111";
const ENV = {
  FIREBASE_PROJECT_ID: "saarthi-ai-df12b",
  ALLOWED_ORIGINS: "https://vidyasaarthi.pages.dev",
  SAARTHI_CF_D1_URL: "https://vidya-saarthi-sync.example.workers.dev/d1",
  SAARTHI_CF_D1_KEY: "test-sync-key-1234567890",
};

test("healthz returns 200 with cloudflare-workers runtime info", async () => {
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud/healthz");
  const res = await handleSchoolCloud(req, ENV);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.runtime, "cloudflare-workers");
  assert.equal(body.d1Configured, true);
});

test("rejects unapproved Origin with 403", async () => {
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "OPTIONS",
    headers: { origin: "https://evil.example" },
  });
  const res = await handleSchoolCloud(req, ENV);
  assert.equal(res.status, 403);
});

test("rejects developer action without Bearer token with 401", async () => {
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: { "content-type": "application/json", origin: "https://vidyasaarthi.pages.dev" },
    body: JSON.stringify({ action: "developer/managed/platform/dashboard" }),
  });
  const res = await handleSchoolCloud(req, ENV);
  assert.equal(res.status, 401);
});

test("serves developer/managed/platform/dashboard directly from Cloudflare D1", async () => {
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer valid-token",
      origin: "https://vidyasaarthi.pages.dev",
    },
    body: JSON.stringify({ action: "developer/managed/platform/dashboard" }),
  });
  const res = await handleSchoolCloud(req, ENV, {
    verifyToken: async () => ({ uid: "dev-1", claims: { admin: true } }),
    fetchImpl: async () =>
      new Response(JSON.stringify({ success: true, docs: [{ id: SCHOOL_ID, data: { name: "Demo School" } }] }), { status: 200 }),
  });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.backend, "cloudflare_d1");
  assert.equal(body.schools.length, 1);
  assert.equal(body.schools[0].name, "Demo School");
});

test("developer/managed/delete disables Auth user and archives school in D1", async () => {
  const commits = [];
  let disabledUid = null;
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer valid-token",
      origin: "https://vidyasaarthi.pages.dev",
    },
    body: JSON.stringify({ action: "developer/managed/delete", schoolId: SCHOOL_ID }),
  });
  const res = await handleSchoolCloud(req, ENV, {
    verifyToken: async () => ({ uid: "dev-1", claims: { admin: true } }),
    updateAuthUser: async (uid, updates) => {
      disabledUid = { uid, updates };
    },
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(init.body);
      if (payload.command === "get") {
        return new Response(
          JSON.stringify({ success: true, doc: { exists: true, data: { authUid: "uid-school-1" } } }),
          { status: 200 },
        );
      }
      commits.push(payload);
      return new Response(JSON.stringify({ success: true }), { status: 200 });
    },
  });
  assert.equal(res.status, 200);
  assert.deepEqual(disabledUid, { uid: "uid-school-1", updates: { disabled: true } });
  assert.equal(commits.length, 1);
  assert.ok(commits[0].writes.some((w) => w.path === `platform_schools/${SCHOOL_ID}` && w.data.loginDisabled === true));
});

test("developer/managed/licence issues VS-* key and commits to D1", async () => {
  const commits = [];
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer valid-token",
      origin: "https://vidyasaarthi.pages.dev",
    },
    body: JSON.stringify({ action: "developer/managed/licence", schoolId: SCHOOL_ID, days: 365, amount: 5000, paid: true }),
  });
  const res = await handleSchoolCloud(req, ENV, {
    verifyToken: async () => ({ uid: "dev-1", claims: { admin: true } }),
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(init.body);
      if (payload.command === "get" && payload.path === `platform_schools/${SCHOOL_ID}`) {
        return new Response(JSON.stringify({ success: true, doc: { exists: true, data: { managed: true } } }), { status: 200 });
      }
      if (payload.command === "get") {
        return new Response(JSON.stringify({ success: true, doc: { exists: true, data: { status: "trial" } } }), { status: 200 });
      }
      commits.push(payload);
      return new Response(JSON.stringify({ success: true }), { status: 200 });
    },
  });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.match(body.key, /^VS-[A-F0-9]{32}$/);
  assert.equal(commits.length, 1);
});

test("rate-limits developer/managed/security/otp/* after 5 requests per IP", async () => {
  resetOtpRateLimitsForTests();
  for (let i = 0; i < 6; i += 1) {
    const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: "Bearer t",
        origin: "https://vidyasaarthi.pages.dev",
        "cf-connecting-ip": "198.51.100.77",
      },
      body: JSON.stringify({ action: "developer/managed/security/otp/send" }),
    });
    const res = await handleSchoolCloud(req, ENV, {
      verifyToken: async () => ({ uid: "dev-1", claims: { admin: true } }),
    });
    if (i < 5) {
      assert.notEqual(res.status, 429);
    } else {
      assert.equal(res.status, 429);
      const body = await res.json();
      assert.equal(body.code, "OTP_RATE_LIMITED");
    }
  }
});

test("Workers AI /ai/help returns concise reply when AI binding is present", async () => {
  const req = new Request("https://vidya-saarthi-school-cloud.workers.dev/ai/help", {
    method: "POST",
    headers: { "content-type": "application/json", origin: "https://vidyasaarthi.pages.dev" },
    body: JSON.stringify({ prompt: "How do I renew a school licence?" }),
  });
  const res = await handleSchoolCloud(
    req,
    { ...ENV, AI: { run: async () => ({ response: "Open the school menu and click Renew Existing Licence." }) } },
  );
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.success, true);
  assert.match(body.reply, /Renew Existing Licence/);
});
