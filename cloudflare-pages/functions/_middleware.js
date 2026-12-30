const ALLOWED_METHODS = new Set(["GET", "HEAD", "OPTIONS", "POST"]);
const MAX_URL_LENGTH = 4096;
const MAX_BODY_BYTES = 2 * 1024 * 1024; // 2 MB for global ID uploads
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

export async function onRequest(context) {
  const { request } = context;
  const urlString = request.url;

  if (urlString.length > MAX_URL_LENGTH) {
    return blockedJson(414, "URI_TOO_LONG");
  }
  if (!ALLOWED_METHODS.has(request.method.toUpperCase())) {
    return blockedJson(405, "METHOD_NOT_ALLOWED");
  }
  const contentLength = Number(request.headers.get("content-length") || "0");
  if (Number.isFinite(contentLength) && contentLength > MAX_BODY_BYTES) {
    return blockedJson(413, "PAYLOAD_TOO_LARGE");
  }
  const ua = request.headers.get("user-agent") || "";
  if (BAD_BOT_RE.test(ua)) {
    return blockedJson(403, "BAD_BOT_BLOCKED");
  }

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
  if (!checkRateLimit(ip)) {
    return blockedJson(429, "RATE_LIMITED");
  }

  if (url.pathname === "/__shield/health") {
    return new Response(
      JSON.stringify({ status: "ok", shield: "vidya-saarthi-pages-shield" }),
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
