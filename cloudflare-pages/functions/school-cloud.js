const UPSTREAM_URL = "https://saarthi-oauth-staging.onrender.com/school-cloud";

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

  const upstream = await fetch(UPSTREAM_URL, {
    method: "POST",
    headers: forwardHeaders,
    body: request.body,
  });

  const respHeaders = new Headers(upstream.headers);
  respHeaders.set("cache-control", "no-store");
  return new Response(upstream.body, {
    status: upstream.status,
    statusText: upstream.statusText,
    headers: respHeaders,
  });
}
