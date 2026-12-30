/**
 * Vidya Saarthi Cloudflare Edge Shield
 * Lightweight WAF, bot filter, path guard, rate-burst limiter, and security-header proxy
 * sitting in front of Firebase Hosting (https://vidyasaarthi.web.app).
 */

const ALLOWED_METHODS = new Set(["GET", "HEAD", "OPTIONS", "POST"]);
const MAX_URL_LENGTH = 4096;
const MAX_BODY_BYTES = 1048576; // 1 MB
const RATE_WINDOW_MS = 10_000;
const RATE_LIMIT_PER_WINDOW = 250; // Generous for Flutter Web asset bursts

const BAD_BOT_RE =
  /(sqlmap|nikto|nmap|masscan|zgrab|gobuster|dirbuster|wfuzz|hydra|acunetix|nessus|openvas|nuclei|havij|sqlninja|commix|burpsuite|w3af|skipfish|semrushbot|ahrefsbot|mj12bot|dotbot|blexbot|bytespider)/i;

const BLOCKED_PATH_RE =
  /(\/wp-login\.php|\/wp-admin|\/wp-content|\/wp-includes|\/xmlrpc\.php|\/\.env|\/\.git|\/\.svn|\/\.htaccess|\/\.htpasswd|\/wp-config\.php|\/config\.php|\/phpinfo\.php|\/phpmyadmin|\/adminer|\/cgi-bin\/|\/etc\/passwd|\.\.\/|\.\.\\)/i;

const SQLI_XSS_RE =
  /(union\s+(all\s+)?select\b|select\s+.+\s+from\s+information_schema|sleep\s*\(\s*\d+\s*\)|benchmark\s*\(|waitfor\s+delay|'\s*or\s+'?1'?\s*=\s*'?1|;\s*drop\s+table|;\s*delete\s+from|xp_cmdshell|<script[\s>]|javascript:|onerror\s*=|onload\s*=|document\.cookie)/i;

const ipBuckets = new Map();

/**
 * Best-effort safe URL decoding for WAF inspection without throwing on malformed %.
 */
function safeDecode(value) {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

/**
 * Checks per-isolate IP burst rate limit. Returns true if allowed, false if throttled.
 */
function checkRateLimit(ip, now = Date.now()) {
  if (!ip) return true;
  if (ipBuckets.size > 5000) {
    for (const [key, entry] of ipBuckets) {
      if (now - entry.windowStart > RATE_WINDOW_MS) {
        ipBuckets.delete(key);
      }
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

/**
 * Evaluates a request against Edge Shield WAF rules.
 * Returns null if clean, or { status, reason, code } if blocked.
 */
export function inspectRequest(request, now = Date.now()) {
  const urlString = request.url;
  if (urlString.length > MAX_URL_LENGTH) {
    return { status: 414, code: "URI_TOO_LONG", reason: "Request URL exceeds 4096 bytes" };
  }

  if (!ALLOWED_METHODS.has(request.method.toUpperCase())) {
    return { status: 405, code: "METHOD_NOT_ALLOWED", reason: `Method ${request.method} is not allowed` };
  }

  const contentLength = Number(request.headers.get("content-length") || "0");
  if (Number.isFinite(contentLength) && contentLength > MAX_BODY_BYTES) {
    return { status: 413, code: "PAYLOAD_TOO_LARGE", reason: "Request body exceeds 1 MB limit" };
  }

  const ua = request.headers.get("user-agent") || "";
  if (BAD_BOT_RE.test(ua)) {
    return { status: 403, code: "BAD_BOT_BLOCKED", reason: "Automated scanner or scraper blocked" };
  }

  const url = new URL(urlString);
  const decodedRaw = safeDecode(urlString);
  const decodedTarget = `${safeDecode(url.pathname)} ${safeDecode(url.search)}`;

  if (BLOCKED_PATH_RE.test(decodedRaw) || BLOCKED_PATH_RE.test(decodedTarget)) {
    return { status: 403, code: "PROBE_PATH_BLOCKED", reason: "Blocked exploit or sensitive path probe" };
  }

  if (SQLI_XSS_RE.test(decodedTarget)) {
    return { status: 403, code: "WAF_INJECTION_BLOCKED", reason: "Potential SQLi or XSS payload blocked" };
  }

  const clientIp = request.headers.get("cf-connecting-ip") || "";
  if (!checkRateLimit(clientIp, now)) {
    return { status: 429, code: "RATE_LIMITED", reason: "Too many requests from this IP" };
  }

  return null;
}

function blockedResponse(block) {
  const headers = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-edge-shield": "blocked",
    "x-shield-code": block.code,
  };
  if (block.status === 429) {
    headers["retry-after"] = "10";
  }
  return new Response(
    JSON.stringify({
      error: block.code,
      message: "Blocked by Vidya Saarthi Edge Shield",
    }),
    { status: block.status, headers },
  );
}

/**
 * Applies defensive security headers to proxied responses while preserving
 * Firebase Auth iframe/handler behavior on /__/auth/*.
 */
function applySecurityHeaders(headers, pathname) {
  headers.set("x-edge-shield", "vidya-saarthi-active");
  headers.set("strict-transport-security", "max-age=31536000; includeSubDomains");
  if (!headers.has("x-content-type-options")) {
    headers.set("x-content-type-options", "nosniff");
  }
  if (!headers.has("referrer-policy")) {
    headers.set("referrer-policy", "strict-origin-when-cross-origin");
  }
  if (!pathname.startsWith("/__/auth/") && !headers.has("x-frame-options")) {
    headers.set("x-frame-options", "DENY");
  }
  const csp = headers.get("content-security-policy");
  if (csp && csp.includes("script-src ") && !/script-src[^;]*https:\/\/accounts\.google\.com/.test(csp)) {
    headers.set(
      "content-security-policy",
      csp.replace("script-src ", "script-src https://accounts.google.com "),
    );
  }
}

export function resetRateLimiterForTests() {
  ipBuckets.clear();
}

export default {
  async fetch(request, env) {
    const incomingUrl = new URL(request.url);

    if (incomingUrl.pathname === "/__shield/health") {
      return new Response(
        JSON.stringify({
          status: "ok",
          shield: "vidya-saarthi-shield",
          origin: env.ORIGIN_URL,
        }),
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

    const block = inspectRequest(request);
    if (block) {
      console.warn(
        JSON.stringify({
          event: "shield_blocked",
          code: block.code,
          status: block.status,
          method: request.method,
          path: incomingUrl.pathname,
          ip: request.headers.get("cf-connecting-ip") || "unknown",
        }),
      );
      return blockedResponse(block);
    }

    const originBase = new URL(env.ORIGIN_URL || "https://vidyasaarthi.web.app");
    const targetUrl = new URL(incomingUrl.pathname + incomingUrl.search, originBase);

    const forwardHeaders = new Headers(request.headers);
    forwardHeaders.delete("host");
    forwardHeaders.delete("cf-connecting-ip");
    forwardHeaders.delete("cf-ray");
    forwardHeaders.delete("cf-visitor");

    const init = {
      method: request.method,
      headers: forwardHeaders,
      redirect: "manual",
    };

    if (request.method !== "GET" && request.method !== "HEAD") {
      init.body = request.body;
    }

    try {
      const originResponse = await fetch(targetUrl.toString(), init);
      const responseHeaders = new Headers(originResponse.headers);
      applySecurityHeaders(responseHeaders, incomingUrl.pathname);

      return new Response(originResponse.body, {
        status: originResponse.status,
        statusText: originResponse.statusText,
        headers: responseHeaders,
      });
    } catch (error) {
      console.error(
        JSON.stringify({
          event: "shield_origin_error",
          path: incomingUrl.pathname,
          error: error instanceof Error ? error.message : String(error),
        }),
      );
      return new Response(
        JSON.stringify({ error: "ORIGIN_UNAVAILABLE", message: "Upstream origin unreachable" }),
        {
          status: 502,
          headers: {
            "content-type": "application/json; charset=utf-8",
            "cache-control": "no-store",
            "x-edge-shield": "origin-error",
          },
        },
      );
    }
  },
  async scheduled(_controller, env) {
    const healthUrl = env.SCHOOL_CLOUD_HEALTH_URL;
    if (!healthUrl) return;
    try {
      const res = await fetch(healthUrl, { signal: AbortSignal.timeout(15000) });
      console.log(JSON.stringify({ event: "school_cloud_keepalive", status: res.status }));
    } catch (error) {
      console.warn(
        JSON.stringify({
          event: "school_cloud_keepalive_failed",
          error: error instanceof Error ? error.message : String(error),
        }),
      );
    }
  },
};
