import test from "node:test";
import assert from "node:assert/strict";
import { onRequest as middleware } from "../functions/_middleware.js";

test("Pages middleware returns 200 on /__shield/health", async () => {
  const req = new Request("https://vidyasaarthi.pages.dev/__shield/health");
  const res = await middleware({ request: req, env: {}, next: async () => new Response("nope") });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.shield, "vidya-saarthi-pages-shield");
  assert.equal(body.twoStepGate, true);
});

test("Pages middleware blocks SQLi, XSS, and bad bots with 403", async () => {
  for (const [url, ua] of [
    ["https://vidyasaarthi.pages.dev/?q=<script>alert(1)</script>", "Mozilla/5.0"],
    ["https://vidyasaarthi.pages.dev/wp-login.php", "Mozilla/5.0"],
    ["https://vidyasaarthi.pages.dev/", "sqlmap/1.7"],
  ]) {
    const req = new Request(url, { headers: { "user-agent": ua } });
    const res = await middleware({ request: req, env: {}, next: async () => new Response("ok") });
    assert.equal(res.status, 403);
  }
});

test("Pages middleware serves 2-step Turnstile + math gate before login page when unverified", async () => {
  const req = new Request("https://vidyasaarthi.pages.dev/", {
    headers: { "user-agent": "Mozilla/5.0", "cf-connecting-ip": "198.51.100.55" },
  });
  const res = await middleware({
    request: req,
    env: { TURNSTILE_SECRET: "test-secret" },
    next: async () => new Response("<html>login</html>", { status: 200 }),
  });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("x-edge-shield"), "turnstile-challenge");
  const html = await res.text();
  assert.match(html, /challenges\.cloudflare\.com\/turnstile\/v0\/api\.js/);
  assert.match(html, /Step 2 of 2/);
});

test("Pages middleware rejects /__shield/verify when second challenge answer is wrong", async () => {
  const gateReq = new Request("https://vidyasaarthi.pages.dev/");
  const gateRes = await middleware({
    request: gateReq,
    env: { TURNSTILE_SECRET: "test-secret" },
    next: async () => new Response("ok"),
  });
  const html = await gateRes.text();
  const match = html.match(/challengeToken = "([^"]+)"/);
  assert.ok(match);

  const verifyReq = new Request("https://vidyasaarthi.pages.dev/__shield/verify", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ token: "dummy-turnstile", challengeToken: match[1], answer: "9999" }),
  });
  const verifyRes = await middleware({
    request: verifyReq,
    env: { TURNSTILE_SECRET: "test-secret" },
    next: async () => new Response("ok"),
  });
  assert.equal(verifyRes.status, 403);
  const body = await verifyRes.json();
  assert.equal(body.error, "SECOND_CHALLENGE_FAILED");
});

test("Pages middleware bypasses Turnstile gate for public OAuth verification pages", async () => {
  for (const path of ["/home", "/privacy", "/googleb7106cab4c8a4975.html"]) {
    const req = new Request(`https://vidyasaarthi.pages.dev${path}`, {
      headers: { accept: "text/html" },
    });
    const res = await middleware({
      request: req,
      env: { TURNSTILE_SECRET: "test-secret" },
      next: async () => new Response("public-oauth", { status: 200 }),
    });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("x-edge-shield"), "vidya-saarthi-active");
    assert.equal(await res.text(), "public-oauth");
  }
});
