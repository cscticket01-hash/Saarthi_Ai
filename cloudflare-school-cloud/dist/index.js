var __defProp = Object.defineProperty;
var __name = (target, value) => __defProp(target, "name", { value, configurable: true });

// src/firebase-rest.js
var SECURETOKEN_JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
var cachedJwks = null;
var cachedJwksExpiry = 0;
function base64UrlToUint8Array(input) {
  const normalized = input.replace(/-/g, "+").replace(/_/g, "/");
  const pad = normalized.length % 4 === 0 ? "" : "=".repeat(4 - normalized.length % 4);
  const raw = atob(normalized + pad);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) {
    bytes[i] = raw.charCodeAt(i);
  }
  return bytes;
}
__name(base64UrlToUint8Array, "base64UrlToUint8Array");
function uint8ArrayToBase64Url(bytes) {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
__name(uint8ArrayToBase64Url, "uint8ArrayToBase64Url");
function pemToArrayBuffer(pem) {
  const clean = pem.replace(/-----BEGIN PRIVATE KEY-----/g, "").replace(/-----END PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const raw = atob(clean);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) {
    bytes[i] = raw.charCodeAt(i);
  }
  return bytes.buffer;
}
__name(pemToArrayBuffer, "pemToArrayBuffer");
async function getJwks(fetchImpl = fetch) {
  const now = Date.now();
  if (cachedJwks && now < cachedJwksExpiry) {
    return cachedJwks;
  }
  const res = await fetchImpl(SECURETOKEN_JWKS_URL);
  if (!res.ok) throw new Error("Failed to load Firebase public keys");
  const data = await res.json();
  cachedJwks = data.keys || [];
  cachedJwksExpiry = now + 36e5;
  return cachedJwks;
}
__name(getJwks, "getJwks");
async function verifyFirebaseIdToken(token, projectId, { fetchImpl = fetch, nowSeconds } = {}) {
  if (typeof token !== "string") throw new Error("Missing token");
  const parts = token.split(".");
  if (parts.length !== 3) throw new Error("Malformed JWT");
  const [headerB64, payloadB64, sigB64] = parts;
  const header = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(headerB64)));
  const payload = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(payloadB64)));
  if (header.alg !== "RS256" || !header.kid) throw new Error("Unsupported JWT header");
  const now = typeof nowSeconds === "number" ? nowSeconds : Math.floor(Date.now() / 1e3);
  if (typeof payload.exp !== "number" || payload.exp <= now) throw new Error("Token expired");
  if (payload.aud !== projectId || payload.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new Error("Token audience or issuer mismatch");
  }
  if (typeof payload.sub !== "string" || !payload.sub) throw new Error("Missing subject");
  const keys = await getJwks(fetchImpl);
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("Unknown signing key");
  const key = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"]
  );
  const verified = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    key,
    base64UrlToUint8Array(sigB64),
    new TextEncoder().encode(`${headerB64}.${payloadB64}`)
  );
  if (!verified) throw new Error("Invalid token signature");
  return { uid: payload.sub, email: payload.email || "", claims: payload };
}
__name(verifyFirebaseIdToken, "verifyFirebaseIdToken");
async function mintServiceAccountAccessToken(serviceAccountJson, { fetchImpl = fetch } = {}) {
  const sa = typeof serviceAccountJson === "string" ? JSON.parse(serviceAccountJson) : serviceAccountJson;
  if (!sa?.client_email || !sa?.private_key) {
    throw new Error("Invalid service account JSON");
  }
  const now = Math.floor(Date.now() / 1e3);
  const header = uint8ArrayToBase64Url(new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claim = uint8ArrayToBase64Url(
    new TextEncoder().encode(
      JSON.stringify({
        iss: sa.client_email,
        scope: "https://www.googleapis.com/auth/identitytoolkit https://www.googleapis.com/auth/cloud-platform",
        aud: "https://oauth2.googleapis.com/token",
        iat: now,
        exp: now + 3600
      })
    )
  );
  const signingInput = `${header}.${claim}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(signingInput)
  );
  const assertion = `${signingInput}.${uint8ArrayToBase64Url(new Uint8Array(signature))}`;
  const res = await fetchImpl("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion
    }).toString()
  });
  const data = await res.json();
  if (!res.ok || !data.access_token) {
    throw new Error("Service account token exchange failed");
  }
  return data.access_token;
}
__name(mintServiceAccountAccessToken, "mintServiceAccountAccessToken");
async function updateFirebaseAuthUser(accessToken, projectId, uid, { disabled, password } = {}, { fetchImpl = fetch } = {}) {
  const payload = { localId: uid };
  if (typeof disabled === "boolean") payload.disableUser = disabled;
  if (typeof password === "string" && password.length >= 12) payload.password = password;
  const res = await fetchImpl(
    `https://identitytoolkit.googleapis.com/v1/projects/${projectId}/accounts:update`,
    {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: `Bearer ${accessToken}`
      },
      body: JSON.stringify(payload)
    }
  );
  if (!res.ok) {
    const errBody = await res.json().catch(() => ({}));
    const err = new Error(errBody?.error?.message || "Firebase Auth update failed");
    err.status = res.status;
    throw err;
  }
  return res.json();
}
__name(updateFirebaseAuthUser, "updateFirebaseAuthUser");
function toHex(bytes) {
  return Array.from(bytes).map((b) => b.toString(16).padStart(2, "0")).join("");
}
__name(toHex, "toHex");
function fromHex(hex) {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i += 1) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}
__name(fromHex, "fromHex");
async function hashPasswordPbkdf2(password) {
  const salt = new Uint8Array(16);
  crypto.getRandomValues(salt);
  const baseKey = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"]
  );
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", salt, iterations: 1e5, hash: "SHA-256" },
    baseKey,
    256
  );
  return `pbkdf2_sha256$100000$${toHex(salt)}$${toHex(new Uint8Array(bits))}`;
}
__name(hashPasswordPbkdf2, "hashPasswordPbkdf2");
async function verifyPasswordPbkdf2(password, stored) {
  if (typeof stored !== "string") return false;
  const [alg, iterStr, saltHex, hashHex] = stored.split("$");
  if (alg !== "pbkdf2_sha256" || !iterStr || !saltHex || !hashHex) return false;
  const iterations = Number(iterStr);
  if (!Number.isInteger(iterations) || iterations < 1e4) return false;
  const baseKey = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"]
  );
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", salt: fromHex(saltHex), iterations, hash: "SHA-256" },
    baseKey,
    256
  );
  const actual = toHex(new Uint8Array(bits));
  if (actual.length !== hashHex.length) return false;
  let diff = 0;
  for (let i = 0; i < actual.length; i += 1) diff |= actual.charCodeAt(i) ^ hashHex.charCodeAt(i);
  return diff === 0;
}
__name(verifyPasswordPbkdf2, "verifyPasswordPbkdf2");

// src/index.js
var SCHOOL_ID_RE = /^vs-[a-f0-9]{32}$/;
var HEX64_RE = /^[a-f0-9]{64}$/;
var HEX32_RE = /^[a-f0-9]{32}$/;
var DAY_MS = 864e5;
var OTP_WINDOW_MS = 10 * 6e4;
var OTP_MAX_ATTEMPTS = 5;
var otpRateBuckets = /* @__PURE__ */ new Map();
function checkOtpRateLimit(ip, now = Date.now()) {
  const key = ip || "unknown";
  if (otpRateBuckets.size > 2e3) {
    for (const [k, v] of otpRateBuckets) {
      if (now - v.start > OTP_WINDOW_MS) otpRateBuckets.delete(k);
    }
  }
  const entry = otpRateBuckets.get(key);
  if (!entry || now - entry.start > OTP_WINDOW_MS) {
    otpRateBuckets.set(key, { start: now, count: 1 });
    return true;
  }
  entry.count += 1;
  return entry.count <= OTP_MAX_ATTEMPTS;
}
__name(checkOtpRateLimit, "checkOtpRateLimit");
function resetOtpRateLimitsForTests() {
  otpRateBuckets.clear();
}
__name(resetOtpRateLimitsForTests, "resetOtpRateLimitsForTests");
function json(status, body, origin, allowedOrigins) {
  const headers = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff"
  };
  if (origin && allowedOrigins.includes(origin)) {
    headers["access-control-allow-origin"] = origin;
    headers["vary"] = "Origin";
  }
  return new Response(JSON.stringify(body), { status, headers });
}
__name(json, "json");
function fail(status, message, code = void 0) {
  const err = new Error(message);
  err.status = status;
  if (code) err.code = code;
  throw err;
}
__name(fail, "fail");
async function sha256Hex(value) {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}
__name(sha256Hex, "sha256Hex");
function randomHex(byteCount) {
  const bytes = new Uint8Array(byteCount);
  crypto.getRandomValues(bytes);
  return Array.from(bytes).map((b) => b.toString(16).padStart(2, "0")).join("");
}
__name(randomHex, "randomHex");
async function callPermanentD1(env, body, fetchImpl = fetch) {
  const url = String(env.SAARTHI_CF_D1_URL || "").trim();
  const key = String(env.SAARTHI_CF_D1_KEY || "").trim();
  if (!url || !key) {
    fail(503, "Cloudflare D1 backend credentials not configured");
  }
  const res = await fetchImpl(url, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-vidya-sync-key": key
    },
    body: JSON.stringify(body)
  });
  const data = await res.json();
  if (!res.ok || data?.success === false) {
    fail(res.status || 503, data?.message || "D1 request failed", data?.code);
  }
  return data;
}
__name(callPermanentD1, "callPermanentD1");
async function d1GetDoc(env, path, fetchImpl) {
  if (env.DB) {
    const row = await env.DB.prepare("SELECT data_json, version FROM permanent_docs WHERE path = ?").bind(path).first();
    return row ? { exists: true, path, data: JSON.parse(row.data_json), version: Number(row.version || 1) } : { exists: false, path, data: null, version: 0 };
  }
  const res = await callPermanentD1(env, { command: "get", path }, fetchImpl);
  return res?.doc?.exists ? res.doc : { exists: false, path, data: null, version: 0 };
}
__name(d1GetDoc, "d1GetDoc");
async function d1QueryCollection(env, collection, fetchImpl) {
  if (env.DB) {
    const { results } = await env.DB.prepare("SELECT doc_id, data_json FROM permanent_docs WHERE collection = ?").bind(collection).all();
    return (results || []).map((r) => ({ id: r.doc_id, ...JSON.parse(r.data_json) }));
  }
  const res = await callPermanentD1(env, { command: "query", collection }, fetchImpl);
  const docs = Array.isArray(res?.docs) ? res.docs : [];
  return docs.map((d) => ({ id: d.id, ...d.data || {} }));
}
__name(d1QueryCollection, "d1QueryCollection");
async function d1Commit(env, { checks = [], writes = [] }, fetchImpl) {
  if (env.DB) {
    const now = Date.now();
    const stmts = [];
    for (const w of writes) {
      const parts = w.path.split("/");
      const docId = parts[parts.length - 1];
      const collection = parts.slice(0, -1).join("/");
      if (w.op === "delete") {
        stmts.push(env.DB.prepare("DELETE FROM permanent_docs WHERE path = ?").bind(w.path));
      } else {
        let nextData = w.data || {};
        if (w.merge) {
          const existing = await env.DB.prepare("SELECT data_json FROM permanent_docs WHERE path = ?").bind(w.path).first();
          if (existing?.data_json) {
            nextData = { ...JSON.parse(existing.data_json), ...nextData };
          }
        }
        stmts.push(
          env.DB.prepare(
            `INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at)
             VALUES(?, ?, ?, ?, 1, ?)
             ON CONFLICT(path) DO UPDATE SET data_json = excluded.data_json, version = permanent_docs.version + 1, updated_at = excluded.updated_at`
          ).bind(w.path, collection, docId, JSON.stringify(nextData), now)
        );
      }
    }
    if (stmts.length) await env.DB.batch(stmts);
    return { success: true };
  }
  return callPermanentD1(env, { command: "commit", checks, writes }, fetchImpl);
}
__name(d1Commit, "d1Commit");
async function disableOrEnableAuthUser(env, authUid, disabled, deps) {
  if (!authUid) return;
  if (deps.updateAuthUser) {
    await deps.updateAuthUser(authUid, { disabled });
    return;
  }
  if (!env.SAARTHI_FIREBASE_ADMIN_JSON) {
    fail(503, "Firebase service account secret not configured in Worker");
  }
  const fetchImpl = deps.fetchImpl || fetch;
  const projectId = env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b";
  const accessToken = await mintServiceAccountAccessToken(env.SAARTHI_FIREBASE_ADMIN_JSON, { fetchImpl });
  await updateFirebaseAuthUser(accessToken, projectId, authUid, { disabled }, { fetchImpl });
}
__name(disableOrEnableAuthUser, "disableOrEnableAuthUser");
async function handleSchoolCloud(request, env, deps = {}) {
  const fetchImpl = deps.fetchImpl || fetch;
  const verifyToken = deps.verifyToken || ((t, p) => verifyFirebaseIdToken(t, p, { fetchImpl }));
  const url = new URL(request.url);
  const origin = request.headers.get("origin");
  const allowedOrigins = String(env.ALLOWED_ORIGINS || "").split(",").map((s) => s.trim()).filter(Boolean);
  if (origin && !allowedOrigins.includes(origin)) {
    return json(403, { success: false, message: "Origin is not allowed" }, null, allowedOrigins);
  }
  if (request.method === "OPTIONS" && url.pathname === "/school-cloud") {
    const headers = {
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-headers": "Authorization, Content-Type, X-Vidya-Device-Id, X-Vidya-Device-Credential",
      "cache-control": "no-store"
    };
    if (origin) {
      headers["access-control-allow-origin"] = origin;
      headers["vary"] = "Origin";
    }
    return new Response(null, { status: 204, headers });
  }
  if (request.method === "GET" && url.pathname === "/school-cloud/healthz") {
    return json(
      200,
      {
        service: "vidya-saarthi-school-cloud-cf",
        runtime: "cloudflare-workers",
        projectId: env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b",
        d1Configured: Boolean(env.DB || env.SAARTHI_CF_D1_URL && env.SAARTHI_CF_D1_KEY),
        aiConfigured: Boolean(env.AI),
        ready: true
      },
      origin,
      allowedOrigins
    );
  }
  if (request.method === "POST" && url.pathname === "/ai/help") {
    let aiBody;
    try {
      aiBody = await request.json();
    } catch {
      return json(400, { success: false, message: "Invalid JSON" }, origin, allowedOrigins);
    }
    const prompt = typeof aiBody?.prompt === "string" ? aiBody.prompt.trim() : "";
    if (!prompt || prompt.length > 1e3) {
      return json(400, { success: false, message: "Prompt must be 1\u20131000 characters" }, origin, allowedOrigins);
    }
    if (!env.AI) {
      return json(503, { success: false, message: "Workers AI binding not configured" }, origin, allowedOrigins);
    }
    const result = await env.AI.run("@cf/meta/llama-3.1-8b-instruct", {
      messages: [
        { role: "system", content: "You are Vidya Saarthi Help assistant. Answer concisely and accurately." },
        { role: "user", content: prompt }
      ],
      max_tokens: 300
    });
    return json(200, { success: true, reply: result?.response || "" }, origin, allowedOrigins);
  }
  if (request.method === "POST" && url.pathname === "/auth/login") {
    let loginBody;
    try {
      loginBody = await request.json();
    } catch {
      return json(400, { success: false, message: "Invalid JSON" }, origin, allowedOrigins);
    }
    const email = String(loginBody?.email || "").trim().toLowerCase();
    const password = String(loginBody?.password || "");
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !password) {
      return json(400, { success: false, message: "Valid email and password required" }, origin, allowedOrigins);
    }
    try {
      const accountDoc = await d1GetDoc(env, `cloudflare_auth_accounts/${email}`, fetchImpl);
      if (!accountDoc.exists || !accountDoc.data || accountDoc.data.disabled === true) {
        return json(401, { success: false, message: "Invalid email or password" }, origin, allowedOrigins);
      }
      const ok = await verifyPasswordPbkdf2(password, accountDoc.data.passwordHash);
      if (!ok) {
        return json(401, { success: false, message: "Invalid email or password" }, origin, allowedOrigins);
      }
      return json(
        200,
        {
          success: true,
          authProvider: "cloudflare_d1",
          uid: accountDoc.data.uid,
          schoolId: accountDoc.data.schoolId,
          email,
          role: accountDoc.data.role || "school_admin"
        },
        origin,
        allowedOrigins
      );
    } catch (e) {
      return json(e.status || 503, { success: false, message: e.message || "Auth unavailable" }, origin, allowedOrigins);
    }
  }
  if (request.method !== "POST" || url.pathname !== "/school-cloud") {
    return json(405, { success: false, message: "POST required" }, origin, allowedOrigins);
  }
  let body;
  try {
    body = await request.json();
  } catch {
    return json(400, { success: false, message: "Invalid JSON" }, origin, allowedOrigins);
  }
  const action = String(body?.action || "");
  if (action === "managed/license/activate" || action === "license/activate") {
    const authHeader = request.headers.get("authorization") || "";
    const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
    if (!token) {
      return json(401, { success: false, message: "School authentication required" }, origin, allowedOrigins);
    }
    let verified;
    try {
      verified = await verifyToken(token, env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b");
    } catch {
      return json(401, { success: false, message: "Invalid or expired token" }, origin, allowedOrigins);
    }
    try {
      const schoolId = String(body?.schoolId || "");
      const key = String(body?.key || "").trim();
      if (!SCHOOL_ID_RE.test(schoolId)) fail(400, "Invalid school ID");
      if (!/^VS-[A-F0-9]{32}$/i.test(key)) fail(400, "Invalid licence key format");
      const licenseHash = await sha256Hex(key.toUpperCase());
      const now = Date.now();
      const [licDoc, statusDoc, entDoc] = await Promise.all([
        d1GetDoc(env, `platform_licenses/${licenseHash}`, fetchImpl),
        d1GetDoc(env, `platform_license_status/${licenseHash}`, fetchImpl),
        d1GetDoc(env, `school_entitlements/${schoolId}`, fetchImpl)
      ]);
      if (!licDoc.exists || !statusDoc.exists || licDoc.data?.schoolId !== schoolId || statusDoc.data?.schoolId !== schoolId) {
        fail(404, "Licence key not found for this school");
      }
      if (licDoc.data?.revoked === true || statusDoc.data?.revoked === true) {
        fail(403, "Licence key has been revoked");
      }
      const expiresAt = Number(licDoc.data?.expiresAt || 0);
      if (!Number.isSafeInteger(expiresAt) || expiresAt <= now) {
        fail(403, "Licence key has expired");
      }
      await d1Commit(
        env,
        {
          writes: [
            { op: "set", path: `school_entitlements/${schoolId}`, data: { activated: true, activatedAt: now, activatedBy: verified.uid, licenseHash, expiresAt }, merge: true },
            { op: "set", path: `platform_licenses/${licenseHash}`, data: { activated: true, activatedAt: now }, merge: true }
          ]
        },
        fetchImpl
      );
      return json(200, { success: true, schoolId, activated: true, expiresAt, licenseId: licenseHash, backend: "cloudflare_d1" }, origin, allowedOrigins);
    } catch (e) {
      return json(e.status || 503, { success: false, message: e.message || "Activation failed" }, origin, allowedOrigins);
    }
  }
  const mobileAction = String(body?.request?.action || "");
  if (action.startsWith("developer/managed/security/otp/") || action === "managed/mobile" && (mobileAction === "mobile_login_otp_email" || mobileAction === "mobile_login_otp_school")) {
    const clientIp = request.headers.get("cf-connecting-ip") || "";
    if (!checkOtpRateLimit(clientIp)) {
      return json(429, { success: false, code: "OTP_RATE_LIMITED", message: "Too many OTP requests. Wait 10 minutes." }, origin, allowedOrigins);
    }
  }
  if (action.startsWith("developer/managed/")) {
    const authHeader = request.headers.get("authorization") || "";
    const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
    if (!token) {
      return json(401, { success: false, message: "Developer authentication required" }, origin, allowedOrigins);
    }
    let verified;
    try {
      verified = await verifyToken(token, env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b");
    } catch {
      return json(401, { success: false, message: "Invalid or expired token" }, origin, allowedOrigins);
    }
    if (verified.claims?.admin !== true && verified.claims?.developer !== true) {
      return json(403, { success: false, message: "Developer claim required" }, origin, allowedOrigins);
    }
    try {
      if (action === "developer/managed/create") {
        const email = String(body?.email || "").trim().toLowerCase();
        const name = String(body?.schoolName || "").trim();
        const password = body?.password;
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || name.length < 2 || name.length > 160) {
          fail(400, "School name and valid login email required");
        }
        if (typeof password !== "string" || password.length < 12 || password.length > 128) {
          fail(400, "Use an initial password of 12\u2013128 characters");
        }
        const existing = await d1GetDoc(env, `cloudflare_auth_accounts/${email}`, fetchImpl);
        if (existing.exists && existing.data && existing.data.disabled !== true) {
          fail(409, "This email already has an active Cloudflare login.", "EMAIL_ALREADY_EXISTS");
        }
        const now = Date.now();
        const schoolId = `vs-${randomHex(16)}`;
        const uid = `cf-${randomHex(16)}`;
        const passwordHash = await hashPasswordPbkdf2(password);
        await d1Commit(
          env,
          {
            writes: [
              {
                op: "set",
                path: `cloudflare_auth_accounts/${email}`,
                data: { uid, email, schoolId, role: "school_admin", passwordHash, disabled: false, createdAt: now },
                merge: false
              },
              {
                op: "set",
                path: `school_memberships/${uid}`,
                data: { schoolId, managed: true, role: "school_admin", active: true },
                merge: false
              },
              {
                op: "set",
                path: `schools/${schoolId}`,
                data: { schoolId, ownerUid: uid, schoolName: name, architecture: "cloudflare-d1-v1" },
                merge: false
              },
              {
                op: "set",
                path: `platform_schools/${schoolId}`,
                data: { schoolId, name, loginEmail: email, authUid: uid, managed: true, registrationState: "new", createdAt: now, trialStartedAt: now, blocked: false },
                merge: false
              },
              {
                op: "set",
                path: `school_entitlements/${schoolId}`,
                data: { active: true, blocked: false, status: "trial", startsAt: now, expiresAt: now + 5 * DAY_MS },
                merge: false
              },
              {
                op: "set",
                path: `platform_audit/${randomHex(16)}`,
                data: { action, schoolId, actor: verified.uid, at: now, authProvider: "cloudflare_d1" },
                merge: false
              }
            ]
          },
          fetchImpl
        );
        return json(200, { success: true, schoolId, email, authProvider: "cloudflare_d1" }, origin, allowedOrigins);
      }
      if (action === "developer/managed/platform/dashboard") {
        const [schools, trials, licenses, receipts, complaints, summaries] = await Promise.all([
          d1QueryCollection(env, "platform_schools", fetchImpl),
          d1QueryCollection(env, "platform_school_trials", fetchImpl),
          d1QueryCollection(env, "platform_licenses", fetchImpl),
          d1QueryCollection(env, "platform_licence_receipts", fetchImpl),
          d1QueryCollection(env, "platform_complaints", fetchImpl),
          d1QueryCollection(env, "platform_school_summaries", fetchImpl)
        ]);
        return json(
          200,
          { success: true, backend: "cloudflare_d1", schools, trials, licenses, receipts, complaints, summaries },
          origin,
          allowedOrigins
        );
      }
      if ([
        "developer/managed/delete",
        "developer/managed/block",
        "developer/managed/disable",
        "developer/managed/licence",
        "developer/managed/licence/renew",
        "developer/managed/revoke",
        "developer/managed/delete-licence"
      ].includes(action)) {
        const id = String(body?.schoolId || "");
        if (!SCHOOL_ID_RE.test(id)) fail(400, "Invalid school ID");
        const now = Date.now();
        const [schoolDoc, entDoc] = await Promise.all([
          d1GetDoc(env, `platform_schools/${id}`, fetchImpl),
          d1GetDoc(env, `school_entitlements/${id}`, fetchImpl)
        ]);
        if (!schoolDoc.exists || !schoolDoc.data) fail(404, "School not found");
        const school = schoolDoc.data;
        const ent = entDoc.data || {};
        if (action === "developer/managed/delete") {
          await disableOrEnableAuthUser(env, school.authUid, true, deps);
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `school_entitlements/${id}`,
                  data: { active: false, blocked: true, sessionValidAfter: Math.floor(now / 1e3) },
                  merge: true
                },
                ...school.authUid ? [{ op: "set", path: `school_memberships/${school.authUid}`, data: { active: false }, merge: true }] : [],
                {
                  op: "set",
                  path: `platform_schools/${id}`,
                  data: { deletedAt: now, blocked: true, loginDisabled: true },
                  merge: true
                },
                {
                  op: "set",
                  path: `platform_audit/${randomHex(16)}`,
                  data: { action, schoolId: id, actor: verified.uid, at: now },
                  merge: false
                }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id }, origin, allowedOrigins);
        }
        if (action === "developer/managed/block" || action === "developer/managed/disable") {
          const blocked = body?.blocked === true;
          if (action.endsWith("/disable")) {
            await disableOrEnableAuthUser(env, school.authUid, blocked, deps);
          }
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `school_entitlements/${id}`,
                  data: { ...action.endsWith("/block") ? { blocked } : { active: !blocked }, sessionValidAfter: Math.floor(now / 1e3) },
                  merge: true
                },
                {
                  op: "set",
                  path: `platform_schools/${id}`,
                  data: action.endsWith("/disable") ? { loginDisabled: blocked } : { blocked },
                  merge: true
                },
                ...action.endsWith("/block") ? [
                  blocked ? { op: "set", path: `platform_school_blocks/${id}`, data: { blocked: true, at: now, actor: verified.uid }, merge: true } : { op: "delete", path: `platform_school_blocks/${id}` }
                ] : []
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id, blocked }, origin, allowedOrigins);
        }
        if (action === "developer/managed/licence") {
          if (!Number.isInteger(body?.days) || body.days < 1 || body.days > 3650) {
            fail(400, "Licence duration must be 1\u20133650 days");
          }
          const amount = body?.amount === void 0 ? 0 : Number(body.amount);
          if (!Number.isFinite(amount) || amount < 0 || amount > 1e8) {
            fail(400, "Invalid licence purchase amount");
          }
          if (school.deletedAt || school.blocked === true || school.loginDisabled === true || ent.blocked === true) {
            fail(403, "School is blocked or disabled");
          }
          const startsAt = body?.startsAt === void 0 ? now : Number(body.startsAt);
          if (!Number.isSafeInteger(startsAt) || startsAt < 0 || startsAt > now + 365 * DAY_MS) {
            fail(400, "Invalid licence start date");
          }
          if (ent.status !== "trial" && HEX64_RE.test(ent.licenseHash || "")) {
            const prev = await d1GetDoc(env, `platform_license_status/${ent.licenseHash}`, fetchImpl);
            if (prev.exists && prev.data?.schoolId === id && prev.data?.revoked === false && Number(prev.data?.expiresAt || 0) > now) {
              fail(409, "Existing active school licence must be renewed, not replaced", "LICENCE_RENEW_EXISTING");
            }
          }
          const key = `VS-${randomHex(16).toUpperCase()}`;
          const licenseHash = await sha256Hex(key);
          const expiresAt = startsAt + body.days * DAY_MS;
          const paid = body?.paid === true;
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `platform_licence_receipts/${licenseHash}`,
                  data: { type: "issue", schoolId: id, licenseId: licenseHash, days: body.days, amount, paid, at: now, expiresAt, actor: verified.uid },
                  merge: false
                },
                {
                  op: "set",
                  path: `platform_licenses/${licenseHash}`,
                  data: { schoolId: id, issuedAt: now, expiresAt, startsAt, revoked: false, paid, amount, keyHint: key.slice(-6), issuedBy: verified.uid },
                  merge: false
                },
                {
                  op: "set",
                  path: `platform_license_status/${licenseHash}`,
                  data: { schoolId: id, expiresAt, revoked: false },
                  merge: false
                },
                {
                  op: "set",
                  path: `school_entitlements/${id}`,
                  data: { status: paid ? "paid" : "licensed", startsAt, expiresAt, licenseHash, activated: false, lastRenewalId: null },
                  merge: true
                },
                {
                  op: "set",
                  path: `platform_schools/${id}`,
                  data: { activeLicenseHash: licenseHash, licenseId: licenseHash, licenseExpiresAt: expiresAt, purchased: paid },
                  merge: true
                }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, key, expiresAt }, origin, allowedOrigins);
        }
        if (action === "developer/managed/licence/renew") {
          if (!Number.isInteger(body?.days) || body.days < 1 || body.days > 3650) {
            fail(400, "Licence duration must be 1\u20133650 days");
          }
          if (!HEX32_RE.test(body?.renewalId || "")) {
            fail(400, "Unique licence renewal request required");
          }
          const amount = body?.amount === void 0 ? 0 : Number(body.amount);
          if (!Number.isFinite(amount) || amount < 0 || amount > 1e8) {
            fail(400, "Invalid licence purchase amount");
          }
          if (!entDoc.exists || ent.active !== true || ent.blocked === true || school.deletedAt || school.loginDisabled === true || school.managed !== true || school.blocked === true) {
            fail(403, "School is blocked or disabled");
          }
          const licenceId = ent.licenseHash;
          if (!HEX64_RE.test(licenceId || "") || ent.status === "trial" || (school.activeLicenseHash || school.licenseId) !== licenceId) {
            fail(409, "No current existing licence to renew; generate the first key instead");
          }
          const [licDoc, statusDoc, receiptDoc] = await Promise.all([
            d1GetDoc(env, `platform_licenses/${licenceId}`, fetchImpl),
            d1GetDoc(env, `platform_license_status/${licenceId}`, fetchImpl),
            d1GetDoc(env, `platform_licence_receipts/${body.renewalId}`, fetchImpl)
          ]);
          const l = licDoc.data;
          const s = statusDoc.data;
          if (!l || !s || l.schoolId !== id || s.schoolId !== id || l.revoked !== false || s.revoked !== false) {
            fail(409, "Existing licence was revoked or replaced; review the current school licence");
          }
          const paid = body?.paid === true;
          if (receiptDoc.exists && receiptDoc.data) {
            const rec = receiptDoc.data;
            if (rec.type !== "renew" || rec.schoolId !== id || rec.licenseId !== licenceId || rec.days !== body.days || rec.amount !== amount || rec.paid !== paid) {
              fail(409, "Renewal request already belongs to another transaction");
            }
            return json(200, { success: true, schoolId: id, renewed: true, unchanged: true, sameKey: true, licenseId: licenceId, expiresAt: rec.expiresAt, activated: ent.activated === true }, origin, allowedOrigins);
          }
          const prior = Number(l.expiresAt);
          if (!Number.isSafeInteger(prior) || prior <= now) {
            fail(409, "Expired licence cannot be extended. Generate a new school-bound key.");
          }
          const expiry = prior + body.days * DAY_MS;
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `platform_licence_receipts/${body.renewalId}`,
                  data: { type: "renew", schoolId: id, licenseId: licenceId, days: body.days, amount, paid, at: now, previousExpiresAt: prior, expiresAt: expiry, actor: verified.uid },
                  merge: false
                },
                {
                  op: "set",
                  path: `platform_licenses/${licenceId}`,
                  data: { expiresAt: expiry, paid, amount, renewedAt: now, renewedBy: verified.uid },
                  merge: true
                },
                { op: "set", path: `platform_license_status/${licenceId}`, data: { expiresAt: expiry, revoked: false }, merge: true },
                { op: "set", path: `school_entitlements/${id}`, data: { expiresAt: expiry, status: paid ? "paid" : "licensed", lastRenewalId: body.renewalId }, merge: true },
                { op: "set", path: `platform_schools/${id}`, data: { licenseExpiresAt: expiry, purchased: paid }, merge: true }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id, renewed: true, sameKey: true, licenseId: licenceId, expiresAt: expiry, activated: ent.activated === true }, origin, allowedOrigins);
        }
        if (action === "developer/managed/revoke" || action === "developer/managed/delete-licence") {
          await d1Commit(
            env,
            {
              writes: [
                { op: "set", path: `school_entitlements/${id}`, data: { expiresAt: 0, activated: false, licenseHash: null }, merge: true },
                ...ent.licenseHash ? [
                  { op: "set", path: `platform_license_status/${ent.licenseHash}`, data: { schoolId: id, expiresAt: 0, revoked: true }, merge: true },
                  action.endsWith("/delete-licence") ? { op: "delete", path: `platform_licenses/${ent.licenseHash}` } : { op: "set", path: `platform_licenses/${ent.licenseHash}`, data: { revoked: true, revokedAt: now, revokedBy: verified.uid }, merge: true }
                ] : [],
                { op: "set", path: `platform_schools/${id}`, data: { licenseExpiresAt: 0, activeLicenseHash: null, licenseId: null }, merge: true }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id }, origin, allowedOrigins);
        }
      }
    } catch (e) {
      return json(
        e.status || 503,
        { success: false, ...e.code ? { code: e.code } : {}, message: e.message || "Operation failed" },
        origin,
        allowedOrigins
      );
    }
  }
  if (env.LEGACY_UPSTREAM_URL) {
    const forwardHeaders = new Headers();
    for (const [k, v] of request.headers.entries()) {
      const lower = k.toLowerCase();
      if (lower === "authorization" || lower.startsWith("x-vidya-") || lower.startsWith("x-saarthi-")) {
        forwardHeaders.set(k, v);
      }
    }
    forwardHeaders.set("content-type", "application/json");
    const upstream = await fetchImpl(env.LEGACY_UPSTREAM_URL, {
      method: "POST",
      headers: forwardHeaders,
      body: JSON.stringify(body)
    });
    const respHeaders = new Headers(upstream.headers);
    respHeaders.set("cache-control", "no-store");
    if (origin && allowedOrigins.includes(origin)) {
      respHeaders.set("access-control-allow-origin", origin);
      respHeaders.set("vary", "Origin");
    }
    return new Response(upstream.body, {
      status: upstream.status,
      statusText: upstream.statusText,
      headers: respHeaders
    });
  }
  return json(501, { success: false, message: "Action requires legacy upstream or D1 configuration" }, origin, allowedOrigins);
}
__name(handleSchoolCloud, "handleSchoolCloud");
var index_default = {
  fetch(request, env) {
    return handleSchoolCloud(request, env);
  }
};
export {
  index_default as default,
  handleSchoolCloud,
  resetOtpRateLimitsForTests
};
//# sourceMappingURL=index.js.map
