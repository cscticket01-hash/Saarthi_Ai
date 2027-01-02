import managedSchoolsMod from "../../functions/managed-schools.js";
import cloudflareSyncMod from "../../functions/cloudflare-sync.js";
import { createD1Firestore } from "./d1-db.js";
import { verifyFirebaseIdToken } from "./firebase-rest.js";

const { createManagedSchools } = managedSchoolsMod;
const { createCloudflareSync } = cloudflareSyncMod;

let cachedKey = "";
let cachedHandler = null;

function createR2LibraryBucket(r2) {
  if (!r2) return null;
  return {
    verifyPrivateStorage: async () => ({
      ready: true,
      reason: "private_controls_checked",
      private: true,
      source: "cloudflare_r2",
    }),
    file(key) {
      return {
        async download() {
          const obj = await r2.get(key);
          if (!obj) throw Object.assign(new Error("Object not found"), { code: 404 });
          return [Buffer.from(await obj.arrayBuffer())];
        },
        async save(bytes, opts = {}) {
          const existing = opts?.preconditionOpts?.ifGenerationMatch === 0 ? await r2.head(key) : null;
          if (existing) throw Object.assign(new Error("Precondition failed"), { code: 412 });
          await r2.put(key, bytes, {
            httpMetadata: opts?.metadata?.contentType
              ? { contentType: opts.metadata.contentType, cacheControl: opts.metadata.cacheControl }
              : undefined,
          });
        },
        async delete() {
          await r2.delete(key);
        },
      };
    },
  };
}

export function getManagedHandler(env) {
  const projectId = String(env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b").trim();
  const syncKey = String(env.SAARTHI_CF_SYNC_KEY || "").trim();
  const syncUrl = String(
    env.SAARTHI_CF_SYNC_URL || "https://vidya-saarthi-sync.vidya-saarthi-cscticket01.workers.dev",
  ).trim();
  const storageKey = String(env.SAARTHI_MANAGED_STORAGE_KEY || "").trim();
  const clientId = String(env.SAARTHI_GOOGLE_DESKTOP_CLIENT_ID || "").trim();
  const clientSecret = String(env.SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET || "").trim();

  const cacheKey = `${projectId}|${syncUrl}|${Boolean(syncKey)}|${Boolean(storageKey)}|${Boolean(clientId)}|${Boolean(clientSecret)}|${Boolean(env.ID_LIBRARY_R2)}`;
  if (cachedHandler && cachedKey === cacheKey) return cachedHandler;

  const db = createD1Firestore(env.DB);
  const auth = {
    async verifyIdToken(token) {
      const decoded = await verifyFirebaseIdToken(token, projectId);
      return {
        ...(decoded.claims || {}),
        uid: decoded.uid,
        email: decoded.email,
        auth_time: decoded.claims?.auth_time,
      };
    },
  };
  const messaging = {
    async sendEachForMulticast() {
      return { responses: [] };
    },
    async sendEach() {
      return { responses: [] };
    },
  };

  const syncFetch = env.SYNC_WORKER
    ? (input, init) => env.SYNC_WORKER.fetch(input, init)
    : fetch;

  const cloudflareSync =
    syncUrl && syncKey
      ? createCloudflareSync({
          url: syncUrl,
          key: syncKey,
          schools: ["*"],
          fetchImpl: syncFetch,
        })
      : null;

  cachedHandler = createManagedSchools({
    projectId,
    auth,
    db,
    messaging,
    globalIdCardBucket: createR2LibraryBucket(env.ID_LIBRARY_R2),
    globalIdCardPolicyReviewed: Boolean(env.ID_LIBRARY_R2),
    encryptionKey: storageKey,
    cloudflareSync,
    cloudflareAllDataEnabled: true,
    cloudflareAtomicSmallFiles: true,
    deviceManagementEnabled: false,
    deviceEnrollmentEnabled: true,
    googleOAuth: { clientId, clientSecret },
    scheduleHint: () => {},
  });
  cachedKey = cacheKey;
  return cachedHandler;
}
