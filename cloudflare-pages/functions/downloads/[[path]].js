const FALLBACKS = {
  "windows.exe":
    "https://github.com/cscticket01-hash/Saarthi_Ai/releases/download/windows-v2.1.403/Vidya_Saarthi_Setup_2.1.403.exe",
  "android.apk":
    "https://github.com/cscticket01-hash/Saarthi_Ai/releases/download/android-v1.0.953/Vidya-Saarthi-v1.0.953.apk",
};

let cachedTargets = null;
let cachedAt = 0;

async function resolveLatestTargets() {
  const now = Date.now();
  if (cachedTargets && now - cachedAt < 300_000) {
    return cachedTargets;
  }
  const next = { ...FALLBACKS };
  try {
    const res = await fetch(
      "https://api.github.com/repos/cscticket01-hash/Saarthi_Ai/releases?per_page=20",
      {
        headers: {
          "user-agent": "vidya-saarthi-pages-downloads",
          accept: "application/vnd.github+json",
        },
      },
    );
    if (res.ok) {
      const releases = await res.json();
      if (Array.isArray(releases)) {
        const winRel = releases.find((r) => String(r.tag_name || "").startsWith("windows-v"));
        const winAsset = winRel?.assets?.find((a) => /^Vidya_Saarthi_Setup_.*\.exe$/i.test(a.name || ""));
        if (winAsset?.browser_download_url) next["windows.exe"] = winAsset.browser_download_url;

        const andRel = releases.find((r) => String(r.tag_name || "").startsWith("android-v"));
        const andAsset = andRel?.assets?.find((a) => /^Vidya-Saarthi-v.*\.apk$/i.test(a.name || ""));
        if (andAsset?.browser_download_url) next["android.apk"] = andAsset.browser_download_url;
      }
      cachedTargets = next;
      cachedAt = now;
    }
  } catch {}
  return next;
}

const CORS_HEADERS = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET, HEAD, OPTIONS",
  "access-control-allow-headers": "*",
  "access-control-expose-headers": "Content-Length, Content-Disposition, Content-Type",
};

export async function onRequest(context) {
  const { request } = context;
  const url = new URL(request.url);
  const file = url.pathname.replace(/^\/downloads\//, "").toLowerCase();
  if (!Object.prototype.hasOwnProperty.call(FALLBACKS, file)) {
    return context.next();
  }
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  const targets = await resolveLatestTargets();
  const targetUrl = targets[file];
  const filename = targetUrl.split("/").pop() || file;
  const upstream = await fetch(targetUrl, {
    method: request.method === "HEAD" ? "HEAD" : "GET",
    redirect: "follow",
    headers: { "user-agent": "vidya-saarthi-pages-downloads" },
  });
  if (!upstream.ok && upstream.status !== 206) {
    return new Response("Download unavailable", {
      status: upstream.status || 502,
      headers: CORS_HEADERS,
    });
  }
  const headers = new Headers(CORS_HEADERS);
  headers.set(
    "content-type",
    upstream.headers.get("content-type") || "application/octet-stream",
  );
  const len = upstream.headers.get("content-length");
  if (len) headers.set("content-length", len);
  headers.set("content-disposition", `attachment; filename="${filename}"`);
  headers.set("cache-control", "public, max-age=300");
  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: upstream.status,
    headers,
  });
}
