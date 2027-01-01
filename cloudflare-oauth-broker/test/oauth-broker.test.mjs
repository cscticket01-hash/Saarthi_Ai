import test from "node:test";
import assert from "node:assert/strict";
import worker, { exchange, refresh, validInput } from "../src/index.js";

test("validInput accepts valid loopback PKCE request and rejects invalid redirect_uri", () => {
  const verifier = "a".repeat(43);
  assert.equal(
    validInput({
      code: "4/0A-valid-code",
      code_verifier: verifier,
      redirect_uri: "http://127.0.0.1:54321/oauth2/callback",
    }),
    true,
  );
  assert.equal(
    validInput({
      code: "4/0A-valid-code",
      code_verifier: verifier,
      redirect_uri: "https://evil.example/oauth2/callback",
    }),
    false,
  );
});

test("exchange returns 200 Bearer token and refresh_token when drive.file scope granted", async () => {
  const result = await exchange(
    {
      code: "4/0A-test-code",
      code_verifier: "b".repeat(43),
      redirect_uri: "http://127.0.0.1:49152/oauth2/callback",
    },
    {
      clientId: "12345-test.apps.googleusercontent.com",
      clientSecret: "secret-xyz",
      fetchImpl: async () =>
        new Response(
          JSON.stringify({
            access_token: "ya29.test",
            expires_in: 3600,
            scope: "https://www.googleapis.com/auth/drive.file",
            token_type: "Bearer",
            refresh_token: "1//0g-refresh-token",
          }),
          { status: 200 },
        ),
    },
  );
  assert.equal(result.status, 200);
  assert.equal(result.body.access_token, "ya29.test");
  assert.equal(result.body.refresh_token, "1//0g-refresh-token");
});

test("refresh returns 503 when OAuth secrets are not yet configured", async () => {
  const result = await refresh(
    { refresh_token: "1//0g-refresh-token-valid-length" },
    { clientId: "", clientSecret: "" },
  );
  assert.equal(result.status, 503);
  assert.equal(result.body.error, "server_configuration_error");
});

test("Worker /healthz returns 200 with oauthConfigured flag and clientIdFingerprint", async () => {
  const req = new Request("https://vidya-saarthi-oauth.workers.dev/healthz");
  const res = await worker.fetch(req, {});
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.status, "ok");
  assert.equal(body.service, "saarthi-oauth-exchange");
  assert.equal(body.oauthConfigured, false);

  const res2 = await worker.fetch(req, {
    SAARTHI_GOOGLE_DESKTOP_CLIENT_ID: "12345-test.apps.googleusercontent.com",
    SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET: "secret-xyz",
  });
  const body2 = await res2.json();
  assert.equal(body2.oauthConfigured, true);
  assert.match(body2.clientIdFingerprint, /^[a-f0-9]{64}$/);
});
