const UPSTREAM_URL = "https://vidya-saarthi-school-cloud.vidya-saarthi-cscticket01.workers.dev/school-cloud";

async function fetchWithRetry(url, init, attempts = 2) {
  let lastResponse;
  let lastError;
  for (let i = 0; i < attempts; i += 1) {
    try {
      const res = await fetch(url, init);
      if (res.status !== 502 && res.status !== 503 && res.status !== 504) {
        return res;
      }
      lastResponse = res;
    } catch (err) {
      lastError = err;
    }
    if (i + 1 < attempts) {
      await new Promise((r) => setTimeout(r, 800));
    }
  }
  if (lastResponse) return lastResponse;
  throw lastError;
}

export async function onRequest(context) {
  const { request } = context;
  if (request.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "POST, OPTIONS",
        "access-control-allow-headers": "Authorization, Content-Type",
        "cache-control": "no-store",
      },
    });
  }
  if (request.method !== "POST") {
    return new Response(JSON.stringify({ success: false, message: "Method not allowed" }), {
      status: 405,
      headers: { "content-type": "application/json", "cache-control": "no-store" },
    });
  }

  const forwardHeaders = new Headers();
  const auth = request.headers.get("authorization");
  if (auth) forwardHeaders.set("authorization", auth);
  forwardHeaders.set("content-type", request.headers.get("content-type") || "application/json");

  const bodyBytes = await request.arrayBuffer();
  const upstream = await fetchWithRetry(UPSTREAM_URL, {
    method: "POST",
    headers: forwardHeaders,
    body: bodyBytes,
  });

  const respHeaders = new Headers(upstream.headers);
  respHeaders.set("cache-control", "no-store");
  return new Response(upstream.body, {
    status: upstream.status,
    statusText: upstream.statusText,
    headers: respHeaders,
  });
}
