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

export async function onRequest(context) {
  const url = new URL(context.request.url);
  const file = url.pathname.replace(/^\/downloads\//, "").toLowerCase();
  if (!Object.prototype.hasOwnProperty.call(FALLBACKS, file)) {
    return context.next();
  }
  const targets = await resolveLatestTargets();
  return Response.redirect(targets[file], 302);
}
