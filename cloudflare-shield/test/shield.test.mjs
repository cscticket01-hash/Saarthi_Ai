import test from "node:test";
import assert from "node:assert/strict";
import worker, { inspectRequest, resetRateLimiterForTests } from "../src/index.js";

test("health endpoint returns 200 with shield metadata", async () => {
  const req = new Request("https://vidya-saarthi-shield.workers.dev/__shield/health");
  const res = await worker.fetch(req, { ORIGIN_URL: "https://vidyasaarthi.web.app" });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.status, "ok");
  assert.equal(body.shield, "vidya-saarthi-shield");
  assert.equal(body.origin, "https://vidyasaarthi.web.app");
});

test("blocks bad scraper bots and vulnerability scanners with 403", () => {
  const req = new Request("https://vidya-saarthi-shield.workers.dev/", {
    headers: { "user-agent": "sqlmap/1.7.2" },
  });
  const block = inspectRequest(req);
  assert.equal(block?.status, 403);
  assert.equal(block?.code, "BAD_BOT_BLOCKED");
});

test("blocks wp-login and sensitive dotfile probes with 403", () => {
  for (const path of ["/wp-login.php", "/.env", "/.git/config", "/../../etc/passwd"]) {
    const req = new Request(`https://vidya-saarthi-shield.workers.dev${path}`, {
      headers: { "user-agent": "Mozilla/5.0" },
    });
    const block = inspectRequest(req);
    assert.equal(block?.status, 403, `Expected 403 for ${path}`);
    assert.equal(block?.code, "PROBE_PATH_BLOCKED");
  }
});

test("blocks SQLi and XSS query probes with 403", () => {
  const attacks = [
    "/?id=1%20UNION%20SELECT%20password%20FROM%20users",
    "/?q=<script>alert(1)</script>",
    "/?name=' OR '1'='1",
  ];
  for (const path of attacks) {
    const req = new Request(`https://vidya-saarthi-shield.workers.dev${path}`, {
      headers: { "user-agent": "Mozilla/5.0" },
    });
    const block = inspectRequest(req);
    assert.equal(block?.status, 403, `Expected 403 for ${path}`);
    assert.equal(block?.code, "WAF_INJECTION_BLOCKED");
  }
});

test("rejects disallowed HTTP methods with 405", () => {
  const req = new Request("https://vidya-saarthi-shield.workers.dev/", {
    method: "DELETE",
    headers: { "user-agent": "Mozilla/5.0" },
  });
  const block = inspectRequest(req);
  assert.equal(block?.status, 405);
  assert.equal(block?.code, "METHOD_NOT_ALLOWED");
});

test("allows normal Flutter Web and Firebase Auth URLs cleanly", () => {
  resetRateLimiterForTests();
  const validPaths = [
    "/",
    "/main.dart.js",
    "/downloads/windows.exe",
    "/__/auth/handler?apiKey=AIzaSyTest&appName=%5BDEFAULT%5D&authType=signInViaPopup",
  ];
  for (const path of validPaths) {
    const req = new Request(`https://vidya-saarthi-shield.workers.dev${path}`, {
      headers: { "user-agent": "Mozilla/5.0", "cf-connecting-ip": "198.51.100.10" },
    });
    assert.equal(inspectRequest(req), null, `Expected clean pass for ${path}`);
  }
});

test("proxies clean requests to origin and injects security headers", async () => {
  resetRateLimiterForTests();
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    assert.equal(url, "https://vidyasaarthi.web.app/downloads/android.apk");
    assert.equal(init.redirect, "manual");
    return new Response(null, {
      status: 302,
      headers: { location: "https://github.com/example/app.apk" },
    });
  };
  try {
    const req = new Request("https://vidya-saarthi-shield.workers.dev/downloads/android.apk", {
      headers: { "user-agent": "Mozilla/5.0", "cf-connecting-ip": "198.51.100.11" },
    });
    const res = await worker.fetch(req, { ORIGIN_URL: "https://vidyasaarthi.web.app" });
    assert.equal(res.status, 302);
    assert.equal(res.headers.get("location"), "https://github.com/example/app.apk");
    assert.equal(res.headers.get("x-edge-shield"), "vidya-saarthi-active");
    assert.equal(res.headers.get("x-content-type-options"), "nosniff");
    assert.equal(res.headers.get("x-frame-options"), "DENY");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("ensures accounts.google.com is allowed in script-src CSP for Google Sign-In", async () => {
  resetRateLimiterForTests();
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response("<html></html>", {
      status: 200,
      headers: {
        "content-type": "text/html",
        "content-security-policy":
          "default-src 'self'; script-src 'self' https://www.gstatic.com; frame-src 'self' https://accounts.google.com",
      },
    });
  try {
    const req = new Request("https://vidya-saarthi-shield.workers.dev/", {
      headers: { "user-agent": "Mozilla/5.0", "cf-connecting-ip": "198.51.100.12" },
    });
    const res = await worker.fetch(req, { ORIGIN_URL: "https://vidyasaarthi.web.app" });
    const csp = res.headers.get("content-security-policy") || "";
    assert.match(csp, /script-src[^;]*https:\/\/accounts\.google\.com/);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
