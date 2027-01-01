const ALLOWED_ERRORS = new Set([
  "invalid_grant",
  "access_denied",
  "temporarily_unavailable",
  "server_error",
]);
const CLIENT_PATTERN = /^[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$/;

export function validInput(body) {
  if (
    !body ||
    typeof body !== "object" ||
    Array.isArray(body) ||
    Object.keys(body).some((k) => !["code", "code_verifier", "redirect_uri"].includes(k))
  ) {
    return false;
  }
  if (
    typeof body.code !== "string" ||
    !/^[A-Za-z0-9_./~-]{1,4096}$/.test(body.code) ||
    typeof body.code_verifier !== "string" ||
    !/^[A-Za-z0-9._~-]{43,128}$/.test(body.code_verifier)
  ) {
    return false;
  }
  if (typeof body.redirect_uri !== "string") return false;
  try {
    const u = new URL(body.redirect_uri);
    return (
      u.protocol === "http:" &&
      u.hostname === "127.0.0.1" &&
      Number(u.port) >= 1024 &&
      Number(u.port) <= 65535 &&
      u.pathname === "/oauth2/callback" &&
      !u.username &&
      !u.password &&
      !u.search &&
      !u.hash &&
      body.redirect_uri === u.href
    );
  } catch {
    return false;
  }
}

export async function exchange(body, { clientId, clientSecret, fetchImpl = fetch }) {
  if (!validInput(body)) return { status: 400, body: { error: "invalid_request" } };
  if (!CLIENT_PATTERN.test(clientId || "") || typeof clientSecret !== "string" || !clientSecret.trim()) {
    return { status: 503, body: { error: "server_configuration_error" } };
  }
  try {
    const response = await fetchImpl("https://oauth2.googleapis.com/token", {
      method: "POST",
      redirect: "manual",
      signal: AbortSignal.timeout(20000),
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: clientId,
        client_secret: clientSecret,
        grant_type: "authorization_code",
        ...body,
      }).toString(),
    });
    const data = await response.json();
    if (response.status !== 200) {
      return {
        status: response.status === 400 ? 400 : 502,
        body: { error: ALLOWED_ERRORS.has(data?.error) ? data.error : "server_configuration_error" },
      };
    }
    if (
      typeof data.access_token !== "string" ||
      !data.access_token ||
      typeof data.scope !== "string" ||
      !data.scope ||
      String(data.token_type).toLowerCase() !== "bearer" ||
      !Number.isInteger(data.expires_in) ||
      data.expires_in <= 0
    ) {
      return { status: 502, body: { error: "invalid_token_response" } };
    }
    return {
      status: 200,
      body: {
        access_token: data.access_token,
        scope: data.scope,
        token_type: "Bearer",
        expires_in: data.expires_in,
        ...(data.scope.split(" ").includes("https://www.googleapis.com/auth/drive.file") &&
        typeof data.refresh_token === "string"
          ? { refresh_token: data.refresh_token }
          : {}),
      },
    };
  } catch {
    return { status: 502, body: { error: "temporarily_unavailable" } };
  }
}

export async function refresh(body, { clientId, clientSecret, fetchImpl = fetch }) {
  if (
    !body ||
    typeof body !== "object" ||
    Array.isArray(body) ||
    Object.keys(body).length !== 1 ||
    typeof body.refresh_token !== "string" ||
    !/^[A-Za-z0-9_./~-]{10,4096}$/.test(body.refresh_token)
  ) {
    return { status: 400, body: { error: "invalid_request" } };
  }
  if (!CLIENT_PATTERN.test(clientId || "") || typeof clientSecret !== "string" || !clientSecret.trim()) {
    return { status: 503, body: { error: "server_configuration_error" } };
  }
  try {
    const r = await fetchImpl("https://oauth2.googleapis.com/token", {
      method: "POST",
      redirect: "manual",
      signal: AbortSignal.timeout(20000),
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: clientId,
        client_secret: clientSecret,
        grant_type: "refresh_token",
        refresh_token: body.refresh_token,
      }).toString(),
    });
    const data = await r.json();
    if (r.status !== 200) {
      return {
        status: 400,
        body: { error: ALLOWED_ERRORS.has(data?.error) ? data.error : "invalid_grant" },
      };
    }
    if (
      typeof data.access_token !== "string" ||
      !data.access_token ||
      !Number.isInteger(data.expires_in) ||
      data.expires_in <= 0
    ) {
      return { status: 502, body: { error: "invalid_token_response" } };
    }
    return {
      status: 200,
      body: { access_token: data.access_token, expires_in: data.expires_in, token_type: "Bearer" },
    };
  } catch {
    return { status: 502, body: { error: "temporarily_unavailable" } };
  }
}

function json(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
    },
  });
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/healthz") {
      const clientId = String(env.SAARTHI_GOOGLE_DESKTOP_CLIENT_ID || "").trim();
      const configured =
        CLIENT_PATTERN.test(clientId) &&
        typeof env.SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET === "string" &&
        env.SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET.trim().length > 0;
      const clientIdFingerprint = CLIENT_PATTERN.test(clientId) ? await sha256Hex(clientId) : "";
      return json(200, {
        status: "ok",
        service: "saarthi-oauth-exchange",
        oauthConfigured: configured,
        ...(clientIdFingerprint ? { clientIdFingerprint } : {}),
      });
    }

    if (
      request.method !== "POST" ||
      (url.pathname !== "/oauth/exchange" && url.pathname !== "/oauth/token" && url.pathname !== "/oauth/refresh")
    ) {
      return json(404, { error: "not_found" });
    }
    if (request.headers.get("origin") || !/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type") || "")) {
      return json(400, { error: "invalid_request" });
    }
    const contentLength = Number(request.headers.get("content-length") || "0");
    if (Number.isFinite(contentLength) && contentLength > 8192) {
      return json(413, { error: "invalid_request" });
    }

    let body;
    try {
      const raw = await request.text();
      if (raw.length > 8192) return json(413, { error: "invalid_request" });
      body = JSON.parse(raw);
    } catch {
      return json(400, { error: "invalid_request" });
    }

    const opts = {
      clientId: env.SAARTHI_GOOGLE_DESKTOP_CLIENT_ID,
      clientSecret: env.SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET,
    };
    const result = url.pathname === "/oauth/refresh" ? await refresh(body, opts) : await exchange(body, opts);
    return json(result.status, result.body);
  },
};
