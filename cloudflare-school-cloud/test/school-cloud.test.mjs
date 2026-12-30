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

test("developer/managed/create stores PBKDF2 account and school in Cloudflare D1 and /auth/login verifies it", async () => {
  const store = new Map();
  const fetchImpl = async (_url, init) => {
    const payload = JSON.parse(init.body);
    if (payload.command === "get") {
      const data = store.get(payload.path);
      return new Response(
        JSON.stringify({ success: true, doc: data ? { exists: true, data } : { exists: false } }),
        { status: 200 },
      );
    }
    if (payload.command === "commit") {
      for (const w of payload.writes) {
        if (w.op === "set") store.set(w.path, w.data);
      }
      return new Response(JSON.stringify({ success: true }), { status: 200 });
    }
    return new Response(JSON.stringify({ success: false }), { status: 500 });
  };

  const createReq = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer valid-token",
      origin: "https://vidyasaarthi.pages.dev",
    },
    body: JSON.stringify({
      action: "developer/managed/create",
      schoolName: "Sunrise Public School",
      email: "sunrise@example.com",
      password: "StrongPassword@123",
    }),
  });
  const createRes = await handleSchoolCloud(createReq, ENV, {
    verifyToken: async () => ({ uid: "dev-1", claims: { admin: true } }),
    fetchImpl,
  });
  assert.equal(createRes.status, 200);
  const created = await createRes.json();
  assert.equal(created.authProvider, "cloudflare_d1");
  assert.match(created.schoolId, /^vs-[a-f0-9]{32}$/);

  const loginReq = new Request("https://vidya-saarthi-school-cloud.workers.dev/auth/login", {
    method: "POST",
    headers: { "content-type": "application/json", origin: "https://vidyasaarthi.pages.dev" },
    body: JSON.stringify({ email: "sunrise@example.com", password: "StrongPassword@123" }),
  });
  const loginRes = await handleSchoolCloud(loginReq, ENV, { fetchImpl });
  assert.equal(loginRes.status, 200);
  const loginBody = await loginRes.json();
  assert.equal(loginBody.schoolId, created.schoolId);
  assert.equal(loginBody.authProvider, "cloudflare_d1");
});

test("managed/license/activate activates issued VS-* key in Cloudflare D1", async () => {
  const store = new Map();
  const fetchImpl = async (_url, init) => {
    const payload = JSON.parse(init.body);
    if (payload.command === "get") {
      const data = store.get(payload.path);
      return new Response(JSON.stringify({ success: true, doc: data ? { exists: true, data } : { exists: false } }), { status: 200 });
    }
    if (payload.command === "commit") {
      for (const w of payload.writes) {
        if (w.op === "set") store.set(w.path, { ...(store.get(w.path) || {}), ...w.data });
      }
      return new Response(JSON.stringify({ success: true }), { status: 200 });
    }
    return new Response(JSON.stringify({ success: false }), { status: 500 });
  };
  store.set(`platform_schools/${SCHOOL_ID}`, { managed: true });
  store.set(`school_entitlements/${SCHOOL_ID}`, { status: "trial" });

  const issueReq = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer dev", origin: "https://vidyasaarthi.pages.dev" },
    body: JSON.stringify({ action: "developer/managed/licence", schoolId: SCHOOL_ID, days: 365, amount: 5000, paid: true }),
  });
  const issueRes = await handleSchoolCloud(issueReq, ENV, { verifyToken: async () => ({ uid: "dev-1", claims: { admin: true } }), fetchImpl });
  const issued = await issueRes.json();

  const actReq = new Request("https://vidya-saarthi-school-cloud.workers.dev/school-cloud", {
    method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer school", origin: "https://vidyasaarthi.pages.dev" },
    body: JSON.stringify({ action: "managed/license/activate", schoolId: SCHOOL_ID, key: issued.key }),
  });
  const actRes = await handleSchoolCloud(actReq, ENV, { verifyToken: async () => ({ uid: "school-1", claims: {} }), fetchImpl });
  assert.equal(actRes.status, 200);
  const actBody = await actRes.json();
  assert.equal(actBody.activated, true);
  assert.equal(actBody.backend, "cloudflare_d1");
});
