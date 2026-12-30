const TURNSTILE_SITEKEY = "0x4AAAAAAHI0m2w9Bfvca1bZ";
const GATE_COOKIE_NAME = "vs_cf_gate";
const GATE_TTL_SECONDS = 8 * 60 * 60; // 8 hours

const ALLOWED_METHODS = new Set(["GET", "HEAD", "OPTIONS", "POST"]);
const MAX_URL_LENGTH = 4096;
const MAX_BODY_BYTES = 2 * 1024 * 1024;
const RATE_WINDOW_MS = 10_000;
const RATE_LIMIT_PER_WINDOW = 250;

const BAD_BOT_RE =
  /(sqlmap|nikto|nmap|masscan|zgrab|gobuster|dirbuster|wfuzz|hydra|acunetix|nessus|openvas|nuclei|havij|sqlninja|commix|burpsuite|w3af|skipfish|semrushbot|ahrefsbot|mj12bot|dotbot|blexbot|bytespider)/i;

const BLOCKED_PATH_RE =
  /(\/wp-login\.php|\/wp-admin|\/wp-content|\/wp-includes|\/xmlrpc\.php|\/\.env|\/\.git|\/\.svn|\/\.htaccess|\/\.htpasswd|\/wp-config\.php|\/config\.php|\/phpinfo\.php|\/phpmyadmin|\/adminer|\/cgi-bin\/|\/etc\/passwd|\.\.\/|\.\.\\)/i;

const SQLI_XSS_RE =
  /(union\s+(all\s+)?select\b|select\s+.+\s+from\s+information_schema|sleep\s*\(\s*\d+\s*\)|benchmark\s*\(|waitfor\s+delay|'\s*or\s+'?1'?\s*=\s*'?1|;\s*drop\s+table|;\s*delete\s+from|xp_cmdshell|<script[\s>]|javascript:|onerror\s*=|onload\s*=|document\.cookie)/i;

const ipBuckets = new Map();

function safeDecode(value) {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

function checkRateLimit(ip, now = Date.now()) {
  if (!ip) return true;
  if (ipBuckets.size > 5000) {
    for (const [key, entry] of ipBuckets) {
      if (now - entry.windowStart > RATE_WINDOW_MS) ipBuckets.delete(key);
    }
  }
  const current = ipBuckets.get(ip);
  if (!current || now - current.windowStart > RATE_WINDOW_MS) {
    ipBuckets.set(ip, { windowStart: now, count: 1 });
    return true;
  }
  current.count += 1;
  return current.count <= RATE_LIMIT_PER_WINDOW;
}

function blockedJson(status, code) {
  const headers = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-edge-shield": "blocked",
    "x-shield-code": code,
  };
  if (status === 429) headers["retry-after"] = "10";
  return new Response(
    JSON.stringify({ error: code, message: "Blocked by Vidya Saarthi Edge Shield" }),
    { status, headers },
  );
}

async function signValue(secret, payload) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(payload));
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padLeft ? b.toString(16).padStart(2, "0") : b.toString(16).padStart(2, "0"))
    .join("");
}

function timingSafeEqual(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function getCookie(request, name) {
  const raw = request.headers.get("cookie") || "";
  for (const part of raw.split(";")) {
    const idx = part.indexOf("=");
    if (idx === -1) continue;
    if (part.slice(0, idx).trim() === name) {
      return part.slice(idx + 1).trim();
    }
  }
  return "";
}

async function hasValidGateCookie(request, secret) {
  if (!secret) return true;
  const cookie = getCookie(request, GATE_COOKIE_NAME);
  const [expStr, sig] = cookie.split(".");
  if (!expStr || !sig) return false;
  const exp = Number(expStr);
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return false;
  const expected = await signValue(secret, expStr);
  return timingSafeEqual(sig, expected);
}

function isPageNavigation(pathname, request) {
  if (
    pathname === "/__shield/health" ||
    pathname === "/__shield/verify" ||
    pathname === "/school-cloud" ||
    pathname.startsWith("/downloads/") ||
    pathname.startsWith("/__/")
  ) {
    return false;
  }
  if (pathname === "/" || pathname === "/index.html") return true;
  const accept = request.headers.get("accept") || "";
  const isAsset = /\.[a-z0-9]{2,8}$/i.test(pathname);
  return !isAsset && accept.includes("text/html");
}

function turnstileGateHtml() {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Vidya Saarthi • Cloudflare Security Check</title>
  <script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer></script>
  <style>
    body { margin:0; min-height:100vh; display:flex; align-items:center; justify-content:center; background:#0b1220; color:#eaf3ff; font-family:system-ui,-apple-system,sans-serif; }
    .card { max-width:420px; width:90%; padding:28px; border-radius:16px; background:#121c30; border:1px solid #243656; text-align:center; box-shadow:0 20px 50px rgba(0,0,0,.45); }
    .badge { display:inline-block; padding:4px 12px; border-radius:999px; font-size:12px; font-weight:600; background:#132a4f; color:#6cb6ff; margin-bottom:14px; }
    h1 { font-size:20px; margin:0 0 8px; }
    p { font-size:14px; color:#9bb3d3; margin:0 0 20px; line-height:1.5; }
    .cf-turnstile { display:flex; justify-content:center; min-height:65px; }
    #status { margin-top:14px; font-size:13px; color:#7ee787; min-height:18px; }
  </style>
</head>
<body>
  <div class="card">
    <div class="badge">Cloudflare Edge Shield</div>
    <h1>Vidya Saarthi Security Verification</h1>
    <p>Verifying your connection before opening the Vidya Saarthi portal...</p>
    <div class="cf-turnstile" data-sitekey="${TURNSTILE_SITEKEY}" data-theme="dark" data-callback="onTurnstilePass"></div>
    <div id="status"></div>
  </div>
  <script>
    async function onTurnstilePass(token) {
      const status = document.getElementById("status");
      status.textContent = "Verified. Opening Vidya Saarthi...";
      const res = await fetch("/__shield/verify", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ token })
      });
      if (res.ok) {
        window.location.reload();
      } else {
        status.style.color = "#ff7b72";
        status.textContent = "Verification failed. Please refresh and try again.";
      }
    }
  </script>
</body>
</html>`;
}

export async function onRequest(context) {
  const { request, env } = context;
  const urlString = request.url;

  if (urlString.length > MAX_URL_LENGTH) return blockedJson(414, "URI_TOO_LONG");
  if (!ALLOWED_METHODS.has(request.method.toUpperCase())) return blockedJson(405, "METHOD_NOT_ALLOWED");
  const contentLength = Number(request.headers.get("content-length") || "0");
  if (Number.isFinite(contentLength) && contentLength > MAX_BODY_BYTES) return blockedJson(413, "PAYLOAD_TOO_LARGE");

  const ua = request.headers.get("user-agent") || "";
  if (BAD_BOT_RE.test(ua)) return blockedJson(403, "BAD_BOT_BLOCKED");

  const url = new URL(urlString);
  const decodedRaw = safeDecode(urlString);
  const decodedTarget = `${safeDecode(url.pathname)} ${safeDecode(url.search)}`;

  if (BLOCKED_PATH_RE.test(decodedRaw) || BLOCKED_PATH_RE.test(decodedTarget)) {
    return blockedJson(403, "PROBE_PATH_BLOCKED");
  }
  if (SQLI_XSS_RE.test(decodedTarget)) {
    return blockedJson(403, "WAF_INJECTION_BLOCKED");
  }

  const ip = request.headers.get("cf-connecting-ip") || "";
  if (!checkRateLimit(ip)) return blockedJson(429, "RATE_LIMITED");

  if (url.pathname === "/__shield/health") {
    return new Response(
      JSON.stringify({ status: "ok", shield: "vidya-saarthi-pages-shield", turnstile: Boolean(env?.TURNSTILE_SECRET) }),
      {
        status: 200,
        headers: {
          "content-type": "application/json; charset=utf-8",
          "cache-control": "no-store",
          "x-edge-shield": "vidya-saarthi-active",
        },
      },
    );
  }

  if (url.pathname === "/__shield/verify" && request.method === "POST") {
    const secret = env?.TURNSTILE_SECRET;
    if (!secret) {
      return new Response(JSON.stringify({ ok: false, error: "TURNSTILE_NOT_CONFIGURED" }), {
        status: 500,
        headers: { "content-type": "application/json" },
      });
    }
    const body = await request.json().catch(() => ({}));
    const token = typeof body?.token === "string" ? body.token : "";
    if (!token) {
      return new Response(JSON.stringify({ ok: false, error: "MISSING_TOKEN" }), {
        status: 400,
        headers: { "content-type": "application/json" },
      });
    }
    const form = new URLSearchParams({ secret, response: token });
    if (ip) form.set("remoteip", ip);

    const verifyRes = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
      method: "POST",
      body: form,
    });
    const outcome = await verifyRes.json();
    const allowedHosts = new Set(["vidyasaarthi.pages.dev", "localhost", "127.0.0.1"]);
    const hostOk = !outcome.hostname || allowedHosts.has(outcome.hostname) || outcome.hostname.endsWith(".vidyasaarthi.pages.dev");
    if (!outcome.success || !hostOk) {
      return new Response(JSON.stringify({ ok: false, error: "TURNSTILE_FAILED" }), {
        status: 403,
        headers: { "content-type": "application/json" },
      });
    }

    const exp = String(Math.floor(Date.now() / 1000) + GATE_TTL_SECONDS);
    const sig = await signValue(secret, exp);
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: {
        "content-type": "application/json",
        "cache-control": "no-store",
        "set-cookie": `${GATE_COOKIE_NAME}=${exp}.${sig}; Path=/; Max-Age=${GATE_TTL_SECONDS}; HttpOnly; Secure; SameSite=Lax`,
      },
    });
  }

  if (env?.TURNSTILE_SECRET && isPageNavigation(url.pathname, request)) {
    const verified = await hasValidGateCookie(request, env.TURNSTILE_SECRET);
    if (!verified) {
      return new Response(turnstileGateHtml(), {
        status: 200,
        headers: {
          "content-type": "text/html; charset=utf-8",
          "cache-control": "no-store",
          "x-edge-shield": "turnstile-challenge",
          "x-content-type-options": "nosniff",
          "x-frame-options": "DENY",
        },
      });
    }
  }

  const response = await context.next();
  const headers = new Headers(response.headers);
  headers.set("x-edge-shield", "vidya-saarthi-active");
  headers.set("strict-transport-security", "max-age=31536000; includeSubDomains");
  if (!headers.has("x-content-type-options")) {
    headers.set("x-content-type-options", "nosniff");
  }
  if (!headers.has("referrer-policy")) {
    headers.set("referrer-policy", "strict-origin-when-cross-origin");
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}
