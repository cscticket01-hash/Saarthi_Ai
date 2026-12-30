import test from "node:test";
import assert from "node:assert/strict";
import { onRequest as middleware } from "../functions/_middleware.js";

test("Pages middleware returns 200 on /__shield/health", async () => {
  const req = new Request("https://vidyasaarthi.pages.dev/__shield/health");
  const res = await middleware({ request: req, next: async () => new Response("nope") });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.shield, "vidya-saarthi-pages-shield");
});

test("Pages middleware blocks SQLi, XSS, and bad bots with 403", async () => {
  for (const [url, ua] of [
    ["https://vidyasaarthi.pages.dev/?q=<script>alert(1)</script>", "Mozilla/5.0"],
    ["https://vidyasaarthi.pages.dev/wp-login.php", "Mozilla/5.0"],
    ["https://vidyasaarthi.pages.dev/", "sqlmap/1.7"],
  ]) {
    const req = new Request(url, { headers: { "user-agent": ua } });
    const res = await middleware({ request: req, next: async () => new Response("ok") });
    assert.equal(res.status, 403);
  }
});

test("Pages middleware passes clean Flutter Web request and adds security headers", async () => {
  const req = new Request("https://vidyasaarthi.pages.dev/", {
    headers: { "user-agent": "Mozilla/5.0", "cf-connecting-ip": "198.51.100.55" },
  });
  const res = await middleware({
    request: req,
    next: async () => new Response("<html></html>", { status: 200 }),
  });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("x-edge-shield"), "vidya-saarthi-active");
  assert.equal(res.headers.get("x-content-type-options"), "nosniff");
  assert.match(res.headers.get("strict-transport-security") || "", /max-age=31536000/);
});
