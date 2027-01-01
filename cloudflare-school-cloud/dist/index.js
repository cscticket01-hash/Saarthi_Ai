var __create = Object.create;
var __defProp = Object.defineProperty;
var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
var __getOwnPropNames = Object.getOwnPropertyNames;
var __getProtoOf = Object.getPrototypeOf;
var __hasOwnProp = Object.prototype.hasOwnProperty;
var __name = (target, value) => __defProp(target, "name", { value, configurable: true });
var __commonJS = (cb, mod) => function __require() {
  try {
    return mod || (0, cb[__getOwnPropNames(cb)[0]])((mod = { exports: {} }).exports, mod), mod.exports;
  } catch (e) {
    throw mod = 0, e;
  }
};
var __copyProps = (to, from, except, desc) => {
  if (from && typeof from === "object" || typeof from === "function") {
    for (let key of __getOwnPropNames(from))
      if (!__hasOwnProp.call(to, key) && key !== except)
        __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
  }
  return to;
};
var __toESM = (mod, isNodeMode, target) => (target = mod != null ? __create(__getProtoOf(mod)) : {}, __copyProps(
  // If the importer is in node compatibility mode or this is not an ESM
  // file that has been converted to a CommonJS file using a Babel-
  // compatible transform (i.e. "__esModule" has not been set), then set
  // "default" to the CommonJS "module.exports" for node compatibility.
  isNodeMode || !mod || !mod.__esModule ? __defProp(target, "default", { value: mod, enumerable: true }) : target,
  mod
));

// node-built-in-modules:node:crypto
import libDefault from "node:crypto";
var require_node_crypto = __commonJS({
  "node-built-in-modules:node:crypto"(exports, module) {
    module.exports = libDefault;
  }
});

// ../functions/repair-knowledge.js
var require_repair_knowledge = __commonJS({
  "../functions/repair-knowledge.js"(exports, module) {
    "use strict";
    var { createPrivateKey, createHash, createHmac, sign } = require_node_crypto();
    var PROTOCOL = 1;
    var DAY = 864e5;
    var MODULES = /* @__PURE__ */ new Set(["all", "students_directory", "teachers_directory", "documents", "fee_ledger", "fee_payments", "school_expenses", "school_notices", "attendance_records", "exams", "exam_results", "school_config"]);
    var CATEGORIES = /* @__PURE__ */ new Set(["networkPath", "timeout", "server", "quota", "conflict", "configuration", "validation", "fileMissing", "unknown", "idCardInputs"]);
    var CODES = /* @__PURE__ */ new Set([
      "RECORD_REVISION_CONFLICT",
      "OPERATION_ID_CONFLICT",
      "SCRIPT_RECORD_REVISION_CONFLICT",
      "SCRIPT_OPERATION_ID_CONFLICT",
      "SCRIPT_DOCUMENT_REVISION_CONFLICT",
      "SCRIPT_TIMEOUT",
      "SCRIPT_QUOTA_EXCEEDED",
      "SCRIPT_PERMISSION_DENIED",
      "SCRIPT_RECORD_VERIFY_FAILED",
      "SCRIPT_LEGACY_RECORD_REVIEW_REQUIRED",
      "FIELD_DELTA_UNAVAILABLE",
      "ACK_UNVERIFIED",
      "SCRIPT_TRANSPORT_ERROR",
      "SCRIPT_RESPONSE_READ_FAILED",
      "SCRIPT_HTTP_ERROR",
      "SCRIPT_MIGRATION_PENDING",
      "SCRIPT_MIGRATION_CONFLICT",
      "SCRIPT_STORAGE_NOT_PREPARED",
      "SCRIPT_JSON_READBACK_FAILED",
      "SCRIPT_EXTERNAL_EDIT_REVIEW_REQUIRED"
    ]);
    var ACTIONS = { retry_floor: [5, 900], record_probe_cooldown: [300, 3600], card_probe_cooldown: [120, 3600], batch_cap: [2, 10] };
    var hash = /* @__PURE__ */ __name((v) => createHash("sha256").update(v).digest("hex"), "hash");
    function fail2(status, code) {
      throw Object.assign(Error(code), { status, code, publicMessage: true });
    }
    __name(fail2, "fail");
    function exact(v, keys) {
      if (!v || Object.getPrototypeOf(v) !== Object.prototype || Object.keys(v).some((k) => !keys.includes(k))) fail2(400, "REPAIR_KNOWLEDGE_SCHEMA");
    }
    __name(exact, "exact");
    function policy(input) {
      exact(input, ["enabled", "rules"]);
      if (typeof input.enabled !== "boolean" || !Array.isArray(input.rules) || input.rules.length > 20 || !input.enabled && input.rules.length) fail2(400, "REPAIR_KNOWLEDGE_SCHEMA");
      const seen = /* @__PURE__ */ new Set();
      const rules = input.rules.map((r) => {
        exact(r, ["id", "module", "category", "action", "value", "rolloutPercent"]);
        if (!/^[a-z][a-z0-9_-]{0,63}$/.test(r.id || "") || seen.has(r.id) || !MODULES.has(r.module) || !CATEGORIES.has(r.category) || !Object.hasOwn(ACTIONS, r.action) || !Number.isSafeInteger(r.value) || r.value < ACTIONS[r.action][0] || r.value > ACTIONS[r.action][1] || !Number.isInteger(r.rolloutPercent) || r.rolloutPercent < 1 || r.rolloutPercent > 100) fail2(400, "REPAIR_KNOWLEDGE_RULE");
        if (r.action === "retry_floor" && (!["networkPath", "timeout", "server", "quota"].includes(r.category) || r.module !== "all") || r.action === "card_probe_cooldown" && (r.module !== "documents" || r.category !== "idCardInputs") || r.action === "record_probe_cooldown" && r.category !== "conflict") fail2(400, "REPAIR_KNOWLEDGE_RULE");
        seen.add(r.id);
        return { id: r.id, module: r.module, category: r.category, action: r.action, value: r.value, rolloutPercent: r.rolloutPercent };
      });
      return { enabled: input.enabled, rules };
    }
    __name(policy, "policy");
    var policyHash = /* @__PURE__ */ __name((p) => hash(JSON.stringify(policy(p))), "policyHash");
    function reports(input) {
      if (!Array.isArray(input) || input.length > 20) fail2(400, "REPAIR_KNOWLEDGE_REPORT");
      return input.map((r) => {
        exact(r, ["module", "category", "outcome", "code"]);
        if (!MODULES.has(r.module) || r.module === "all" || !CATEGORIES.has(r.category) || !["detected", "retry", "resolved", "recurred"].includes(r.outcome) || r.code !== void 0 && !CODES.has(r.code)) fail2(400, "REPAIR_KNOWLEDGE_REPORT");
        return { module: r.module, category: r.category, outcome: r.outcome, ...r.code ? { code: r.code } : {} };
      });
    }
    __name(reports, "reports");
    function createRepairKnowledge({ db, now = Date.now, enabled = false, privateKey, keyId = "repair-v1", reportSalt } = {}) {
      let key, configured = enabled;
      if (enabled) {
        try {
          key = createPrivateKey(privateKey);
          if (key.asymmetricKeyType !== "ed25519" || !/^[a-zA-Z0-9_-]{1,64}$/.test(keyId) || typeof reportSalt !== "string" || reportSalt.length < 32) throw Error();
        } catch {
          configured = false;
          key = void 0;
        }
      }
      const head = /* @__PURE__ */ __name(() => db.doc("repair_knowledge/published"), "head");
      const versionRef = /* @__PURE__ */ __name((sequence) => db.doc("repair_knowledge/version-" + sequence), "versionRef");
      function envelope(sequence, p, proofExpiresAt) {
        const issuedAt = now();
        const expiresAt = Math.min(issuedAt + DAY, proofExpiresAt || issuedAt + DAY);
        const payload = Buffer.from(JSON.stringify({ protocol: PROTOCOL, purpose: "vidya-sync-repair", sequence, issuedAt, expiresAt, ...p })).toString("base64url");
        return { keyId, payload, signature: sign(null, Buffer.from(payload), key).toString("base64url") };
      }
      __name(envelope, "envelope");
      function proof(value, p) {
        return value?.passed === true && value.protocol === PROTOCOL && value.suite === "shared-repair-policy-v1" && value.policyHash === policyHash(p) && /^[a-f0-9]{40}$/.test(value.sourceCommit || "") && Number.isSafeInteger(value.expiresAt) && value.expiresAt > now() && Number.isSafeInteger(value.verifiedAt) && value.verifiedAt <= now() && value.expiresAt - value.verifiedAt <= 7 * DAY && value.expiresAt > value.verifiedAt;
      }
      __name(proof, "proof");
      function ready() {
        if (!configured || !key) fail2(503, "REPAIR_KNOWLEDGE_DISABLED");
      }
      __name(ready, "ready");
      async function published() {
        ready();
        return db.runTransaction(async (tx) => {
          const r = head(), saved = await tx.get(r);
          if (!saved.exists) return null;
          const old = saved.data();
          if (!Number.isSafeInteger(old.sequence) || old.sequence < 1) fail2(503, "REPAIR_KNOWLEDGE_STATE");
          const p = policy(old.policy), proofRow = p.enabled ? await tx.get(db.doc("repair_knowledge_evidence/" + old.evidenceId)) : null;
          const usable = !p.enabled || proof(proofRow?.data(), p);
          if (usable && old.expiresAt > now() + 36e5) return old.envelope;
          const next = usable ? p : { enabled: false, rules: [] }, sequence = old.sequence + 1, e = envelope(sequence, next, usable && next.enabled ? proofRow.data().expiresAt : void 0);
          const archive = versionRef(sequence);
          if ((await tx.get(archive)).exists) fail2(409, "REPAIR_KNOWLEDGE_ARCHIVE_CONFLICT");
          const expiresAt = JSON.parse(Buffer.from(e.payload, "base64url")).expiresAt;
          const publication = { ...old, sequence, policy: next, envelope: e, expiresAt };
          tx.set(archive, {
            protocol: PROTOCOL,
            sequence,
            policy: next,
            envelope: e,
            policyHash: policyHash(next),
            publishedAt: now(),
            evidenceId: next.enabled ? old.evidenceId : null,
            previousSequence: old.sequence,
            disabledByExpiredEvidence: !usable
          });
          tx.set(r, publication);
          return e;
        });
      }
      __name(published, "published");
      async function ingest(identity, body) {
        exact(body, ["batchId", "reports"]);
        const rows = reports(body.reports);
        if (!/^[a-f0-9]{64}$/.test(body.batchId || "")) fail2(400, "REPAIR_KNOWLEDGE_REPORT");
        if (!rows.length) return;
        const source = createHmac("sha256", reportSalt).update(identity.schoolId).digest("hex");
        await db.runTransaction(async (tx) => {
          const sourceRef = db.doc("repair_knowledge_sources/" + source), catalogRef = db.doc("repair_knowledge/catalog");
          const [prior, catalog] = await Promise.all([tx.get(sourceRef), tx.get(catalogRef)]), p = prior.data() || {}, hour = Math.floor(now() / 36e5);
          const ids = p.hour === hour && Array.isArray(p.batchIds) ? p.batchIds : [];
          if (ids.includes(body.batchId)) return;
          const count = p.hour === hour ? p.count : 0;
          if (count >= 6) fail2(429, "REPAIR_KNOWLEDGE_REPORT_LIMIT");
          const patterns = { ...catalog.data()?.patterns || {} };
          for (const row of rows) {
            const id = hash(JSON.stringify(row));
            if (!patterns[id] && Object.keys(patterns).length >= 1e3) continue;
            patterns[id] = { ...row, observations: Math.min(1e9, (patterns[id]?.observations || 0) + 1), lastHour: hour, untrusted: true };
          }
          tx.set(sourceRef, { hour, count: count + 1, batchIds: [...ids, body.batchId] });
          tx.set(catalogRef, { protocol: PROTOCOL, patterns });
        });
      }
      __name(ingest, "ingest");
      return {
        async pull(identity, b2) {
          ready();
          if (!/^vs-[a-f0-9]{32}$/.test(identity?.schoolId || "")) fail2(403, "REPAIR_KNOWLEDGE_IDENTITY");
          exact(b2, ["batchId", "reports"]);
          if (b2.reports !== void 0) {
            try {
              await ingest(identity, b2);
            } catch (e) {
              if (e.status !== 429) throw e;
            }
          } else if (b2.batchId !== void 0) fail2(400, "REPAIR_KNOWLEDGE_REPORT");
          return { repairKnowledgeProtocol: PROTOCOL, envelope: await published() };
        },
        async status() {
          const saved = await head().get(), catalog = await db.doc("repair_knowledge/catalog").get();
          return { configured, sequence: saved.data()?.sequence || 0, policy: saved.data()?.policy || { enabled: false, rules: [] }, patterns: Object.values(catalog.data()?.patterns || {}) };
        },
        async publish(input, uid) {
          ready();
          exact(input, ["expectedSequence", "policy", "evidenceId"]);
          const p = policy(input.policy);
          if (!Number.isSafeInteger(input.expectedSequence) || input.expectedSequence < 0 || typeof uid !== "string" || !uid) fail2(400, "REPAIR_KNOWLEDGE_PUBLISH");
          if (p.enabled && !/^[a-f0-9]{64}$/.test(input.evidenceId || "")) fail2(400, "REPAIR_KNOWLEDGE_EVIDENCE");
          return db.runTransaction(async (tx) => {
            const r = head(), old = await tx.get(r), sequence = old.data()?.sequence || 0;
            const evidence = p.enabled ? await tx.get(db.doc("repair_knowledge_evidence/" + input.evidenceId)) : null;
            if (sequence !== input.expectedSequence) fail2(409, "REPAIR_KNOWLEDGE_VERSION_CONFLICT");
            if (p.enabled && !proof(evidence?.data(), p)) fail2(409, "REPAIR_KNOWLEDGE_EVIDENCE");
            const e = envelope(sequence + 1, p, p.enabled ? evidence.data().expiresAt : void 0);
            const archive = versionRef(sequence + 1);
            if ((await tx.get(archive)).exists) fail2(409, "REPAIR_KNOWLEDGE_ARCHIVE_CONFLICT");
            const expiresAt = JSON.parse(Buffer.from(e.payload, "base64url")).expiresAt;
            const record = {
              protocol: PROTOCOL,
              sequence: sequence + 1,
              policy: p,
              policyHash: policyHash(p),
              evidenceId: p.enabled ? input.evidenceId : null,
              envelope: e,
              expiresAt,
              publishedBy: uid,
              publishedAt: now(),
              previousSequence: sequence
            };
            tx.set(archive, record);
            tx.set(r, record);
            return { sequence: sequence + 1, envelope: e };
          });
        }
      };
    }
    __name(createRepairKnowledge, "createRepairKnowledge");
    module.exports = { createRepairKnowledge, policy, policyHash, reports, MODULES, CATEGORIES, CODES, ACTIONS };
  }
});

// ../functions/live-sync-canonical.js
var require_live_sync_canonical = __commonJS({
  "../functions/live-sync-canonical.js"(exports, module) {
    "use strict";
    function canonical(v) {
      if (Array.isArray(v)) return "[" + v.map(canonical).join(",") + "]";
      if (v && typeof v === "object") return "{" + Object.keys(v).sort().map((k) => JSON.stringify(k) + ":" + canonical(v[k])).join(",") + "}";
      return JSON.stringify(v);
    }
    __name(canonical, "canonical");
    module.exports = { canonical };
  }
});

// ../functions/live-domain-delivery.js
var require_live_domain_delivery = __commonJS({
  "../functions/live-domain-delivery.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    var DOMAINS = Object.freeze({
      financial: /* @__PURE__ */ new Set(["fee_settings", "fee_ledger", "fee_payments", "teacher_salary"]),
      attendance: /* @__PURE__ */ new Set(["attendance_records", "attendance_logs", "teacher_attendance", "teacher_schedules"]),
      exams: /* @__PURE__ */ new Set(["exams", "exam_results", "exam_center_results"])
    });
    var GC_COLLECTIONS = /* @__PURE__ */ new Set(["students_directory", "teachers_directory", "attendance_logs", "teacher_attendance", "attendance_records", "teacher_schedules", "school_calendar", "exam_results", "teacher_salary", "school_config", "school_settings", "fee_settings", "fee_ledger", "fee_payments", "school_expenses", "student_scan_index", "scanner_devices", "documents", "backups", "exams", "exam_center_results"]);
    var canGcRecord = /* @__PURE__ */ __name((request) => request?.action === "managed_records" && GC_COLLECTIONS.has(request.collection), "canGcRecord");
    var STUDENT_DEPENDENT = /* @__PURE__ */ new Set(["fee_ledger", "fee_payments", "attendance_records", "attendance_logs", "exam_results", "exam_center_results", "documents", "student_scan_index"]);
    var domainFor = /* @__PURE__ */ __name((collection) => Object.entries(DOMAINS).find(([, collections]) => collections.has(collection))?.[0] || null, "domainFor");
    var refuse = /* @__PURE__ */ __name((status, code) => {
      throw Object.assign(Error("Domain delivery needs verification; saved work is retained."), { status, code, publicMessage: true });
    }, "refuse");
    var validId = /* @__PURE__ */ __name((id) => typeof id === "string" && id.length > 0 && id.length <= 200 && !id.includes("/") && ![".", "..", "__proto__", "prototype", "constructor"].includes(id), "validId");
    var deliveryId = /* @__PURE__ */ __name((school, request) => createHash("sha256").update(JSON.stringify([school, request.action, [request.collection, request.id, request.operationId]])).digest("hex"), "deliveryId");
    function validate(school, request, identityOnly = false, gc = false) {
      if (!SCHOOL.test(school) || !request || request.action !== "managed_records" || !(gc ? canGcRecord(request) : domainFor(request.collection)) || !["write", "delete"].includes(request.operation) || request.syncProtocol !== 2 || !validId(request.id) || !/^[A-Za-z0-9_-]{16,100}$/.test(request.operationId || "") || typeof request.expectedRecordRevision !== "string" || request.expectedRecordRevision.length > 100 || /^(live-|cf-)/.test(request.expectedRecordRevision)) refuse(400, "DOMAIN_OPERATION_INVALID");
      if (!identityOnly && request.operation === "write" && (!request.data || typeof request.data !== "object" || Array.isArray(request.data) || request.data.schoolId !== school)) refuse(403, "DOMAIN_SCHOOL_MISMATCH");
      if (Buffer.byteLength(JSON.stringify(request)) > 256e3) refuse(413, "DOMAIN_OPERATION_TOO_LARGE");
    }
    __name(validate, "validate");
    function domainPayloadHash(record) {
      return createHash("sha256").update(canonical({ deleted: record._syncDeleted === true, data: Object.fromEntries(Object.entries(record).filter(([key]) => key !== "id" && !key.startsWith("_sync"))) })).digest("hex");
    }
    __name(domainPayloadHash, "domainPayloadHash");
    function scrubDomainReceipt(school, result, request) {
      validate(school, request, false, true);
      const record = result?.record;
      if (result?.success !== true || result.schoolId !== school || result.syncProtocol !== 2 || typeof result.recordRevision !== "string" || !result.recordRevision || /^(live-|cf-)/.test(result.recordRevision) || !record || record.schoolId !== school || record.id !== void 0 && record.id !== request.id || record._syncRevision !== result.recordRevision || record._syncOperationId !== request.operationId || record._syncDeleted === true !== (request.operation === "delete")) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
      const patch = request.data?._syncFieldPatch;
      const deleted = { schoolId: school, _syncDeleted: true };
      if (request.operation === "delete" && request.collection === "documents" && record.documentRevision !== void 0) {
        if (typeof record.documentRevision !== "string" || record.documentRevision !== (request.expectedRevision || "")) refuse(502, "DOMAIN_CONTENT_UNVERIFIED");
        deleted.documentRevision = record.documentRevision;
      }
      if (request.operation === "write" && patch) {
        if (patch.version !== 1 || !patch.set || typeof patch.set !== "object" || Array.isArray(patch.set) || !Array.isArray(patch.remove) || Object.entries(patch.set).some(([key, value]) => !Object.hasOwn(record, key) || canonical(record[key]) !== canonical(value)) || patch.remove.some((key) => Object.hasOwn(record, key))) refuse(502, "DOMAIN_CONTENT_UNVERIFIED");
      } else if (domainPayloadHash(record) !== domainPayloadHash(request.operation === "delete" ? deleted : request.data)) refuse(502, "DOMAIN_CONTENT_UNVERIFIED");
      return { ...result, record: null, recordSource: { version: 1, collection: request.collection, id: request.id, recordRevision: result.recordRevision, operationId: request.operationId, payloadHash: domainPayloadHash(record) } };
    }
    __name(scrubDomainReceipt, "scrubDomainReceipt");
    async function hydrateDomainReceipt(school, result, readDrive) {
      const source = result?.recordSource;
      if (!source) return result;
      if (!SCHOOL.test(school) || result.success !== true || result.schoolId !== school || result.syncProtocol !== 2 || source.version !== 1 || !GC_COLLECTIONS.has(source.collection) || !validId(source.id) || typeof source.recordRevision !== "string" || !source.recordRevision || source.recordRevision !== result.recordRevision || /^(live-|cf-)/.test(source.recordRevision) || !/^[A-Za-z0-9_-]{16,100}$/.test(source.operationId || "") || !/^[a-f0-9]{64}$/.test(source.payloadHash || "")) refuse(502, "DOMAIN_SOURCE_UNVERIFIED");
      if (result.record) {
        const record2 = result.record;
        if (record2.schoolId !== school || record2.id !== void 0 && record2.id !== source.id || record2._syncRevision !== source.recordRevision || record2._syncOperationId !== source.operationId || domainPayloadHash(record2) !== source.payloadHash) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
        return result;
      }
      if (typeof readDrive !== "function") refuse(503, "DOMAIN_CANONICAL_READ_REQUIRED");
      const reply = await readDrive({ action: "managed_records", operation: "read", collection: source.collection, id: source.id, syncProtocol: 2 });
      const record = reply?.records?.[source.id];
      if (reply?.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || reply.pointRead !== true || !record || record.schoolId !== school || record.id !== void 0 && record.id !== source.id) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
      if (record._syncRevision !== source.recordRevision || record._syncOperationId !== source.operationId) refuse(409, "RECORD_REVISION_CONFLICT");
      if (domainPayloadHash(record) !== source.payloadHash) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
      return { ...result, record };
    }
    __name(hydrateDomainReceipt, "hydrateDomainReceipt");
    function createLiveDomainDelivery({ edgeDelivery, edge, emitHint = /* @__PURE__ */ __name(async () => {
    }, "emitHint"), assertStudentDependency }) {
      async function assertChildGeneration(school, request) {
        if (!SCHOOL.test(school)) refuse(403, "DOMAIN_SCHOOL_MISMATCH");
        if (request.operation === "write" && STUDENT_DEPENDENT.has(request.collection) && request.data?.role !== "teacher" && request.data?.ownerRole !== "teacher") {
          const data = request.data, generation = data?.personId;
          const studentId = data?.studentDocId || data?.studentDocumentId || data?.studentId;
          if (typeof generation === "string" && /^p-[a-f0-9]{32,64}$/.test(generation) && validId(studentId)) {
            if (typeof assertStudentDependency !== "function") refuse(503, "DOMAIN_STUDENT_DEPENDENCY_UNVERIFIED");
            await assertStudentDependency(school, studentId, generation);
          }
        }
      }
      __name(assertChildGeneration, "assertChildGeneration");
      async function submit(school, request, readDrive) {
        validate(school, request);
        await assertChildGeneration(school, request);
        const receipt = await edgeDelivery.record(school, request, readDrive);
        if (receipt.schoolId !== school || receipt.success !== true) refuse(502, "DOMAIN_RECEIPT_UNVERIFIED");
        if (receipt.driveState === "pending") {
          const id = deliveryId(school, request);
          if (receipt.edgeDeliveryVersion !== 1 || receipt.delivery?.lane !== "records" || receipt.delivery?.id !== id || receipt.recordRevision !== void 0) refuse(502, "DOMAIN_RECEIPT_UNVERIFIED");
          try {
            await emitHint(school, { domainDeliveryVersion: 1, domain: domainFor(request.collection), collection: request.collection, id: request.id, operationId: request.operationId, delivery: { lane: "records", id } });
          } catch {
          }
        } else if (receipt.driveState !== "verified" || receipt.syncProtocol !== 2 || typeof receipt.recordRevision !== "string" || !receipt.recordRevision || /^(live-|cf-)/.test(receipt.recordRevision)) refuse(502, "DOMAIN_RECEIPT_UNVERIFIED");
        return receipt;
      }
      __name(submit, "submit");
      async function projection(school, descriptor, readDrive) {
        if (!SCHOOL.test(school) || descriptor?.lane !== "records" || !/^[a-f0-9]{64}$/.test(descriptor.id || "")) refuse(400, "DOMAIN_DELIVERY_INVALID");
        const stored = await edge.rpc(school, "records", { command: "projection", id: descriptor.id });
        if (stored?.id !== descriptor.id || !["pending", "retry", "processing", "completed", "needsAttention", "superseded"].includes(stored.state)) refuse(502, "DOMAIN_PROJECTION_UNVERIFIED");
        const request = stored.request || stored.identity;
        if (!request) refuse(503, "DOMAIN_PROJECTION_SOURCE_UNAVAILABLE");
        validate(school, request, !["pending", "retry", "processing"].includes(stored.state));
        if (deliveryId(school, request) !== descriptor.id) refuse(502, "DOMAIN_PROJECTION_UNVERIFIED");
        const identity = { success: true, schoolId: school, domainDeliveryVersion: 1, domain: domainFor(request.collection), collection: request.collection, id: request.id, operationId: request.operationId, delivery: { lane: "records", id: descriptor.id } };
        if (["pending", "retry", "processing"].includes(stored.state)) {
          return { ...identity, disposition: "pending", authoritative: false, driveState: "pending", proposal: { operation: request.operation, expectedRecordRevision: request.expectedRecordRevision, ...request.operation === "write" ? { data: request.data } : {} } };
        }
        if (stored.state === "needsAttention" || stored.state === "superseded") return { ...identity, disposition: "review", authoritative: false, driveState: "review", proposal: null };
        const receipt = await hydrateDomainReceipt(school, await edgeDelivery.status(school, "records", descriptor.id), readDrive);
        if (receipt?.success !== true || receipt.schoolId !== school || receipt.syncProtocol !== 2 || receipt.driveState !== "verified" || typeof receipt.recordRevision !== "string" || !receipt.recordRevision || /^(live-|cf-)/.test(receipt.recordRevision)) refuse(502, "DOMAIN_RECEIPT_UNVERIFIED");
        let record = receipt.record;
        if (!record) {
          if (typeof readDrive !== "function") refuse(503, "DOMAIN_CANONICAL_READ_REQUIRED");
          const verified = await readDrive({ action: "managed_records", operation: "read", collection: request.collection, id: request.id, syncProtocol: 2 });
          if (verified?.success !== true || verified.schoolId !== school || verified.syncProtocol !== 2 || verified.pointRead !== true) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
          record = verified.records?.[request.id];
        }
        if (!record || record.schoolId !== school || record.id !== void 0 && record.id !== request.id || typeof record._syncRevision !== "string" || /^(live-|cf-)/.test(record._syncRevision)) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
        if (record._syncRevision !== receipt.recordRevision || record._syncOperationId !== request.operationId) return { ...identity, disposition: "superseded", authoritative: false, driveState: "verified", record: null, reconcileRequired: true };
        if (record._syncDeleted === true !== (request.operation === "delete")) refuse(502, "DOMAIN_CANONICAL_UNVERIFIED");
        return { ...identity, disposition: "verified", authoritative: true, driveState: "verified", recordRevision: receipt.recordRevision, record };
      }
      __name(projection, "projection");
      return { handles: /* @__PURE__ */ __name((request) => request?.action === "managed_records" && domainFor(request.collection) !== null, "handles"), submit, projection, assertChildGeneration };
    }
    __name(createLiveDomainDelivery, "createLiveDomainDelivery");
    module.exports = { createLiveDomainDelivery, domainFor, deliveryId, domainPayloadHash, scrubDomainReceipt, hydrateDomainReceipt, canGcRecord };
  }
});

// ../functions/cloudflare-delivery.js
var require_cloudflare_delivery = __commonJS({
  "../functions/cloudflare-delivery.js"(exports, module) {
    "use strict";
    var { createHash, randomUUID } = require_node_crypto();
    var { canGcRecord, scrubDomainReceipt, hydrateDomainReceipt } = require_live_domain_delivery();
    var digest = /* @__PURE__ */ __name((v) => createHash("sha256").update(v).digest("hex"), "digest");
    var FILE = /^file-[a-f0-9]{64}$/;
    var OP = /^[A-Za-z0-9_-]{16,100}$/;
    var REV = /^[A-Za-z0-9_-]{1,200}$/;
    var fail2 = /* @__PURE__ */ __name((status, code) => {
      throw Object.assign(Error("Cloud delivery pending; original work retained."), { status, code, publicMessage: true });
    }, "fail");
    var terminal = /* @__PURE__ */ new Set(["DOCUMENT_OWNER_CONFLICT", "SCRIPT_STUDENT_SCAN_LIMIT", "SCRIPT_STUDENT_SCAN_REVIEW", "DELETE_EVERYWHERE_FIREBASE_PERMISSION_DENIED", "RECORD_REVISION_CONFLICT", "OPERATION_ID_CONFLICT", "SCRIPT_RECORD_REVISION_CONFLICT", "SCRIPT_OPERATION_ID_CONFLICT", "SCRIPT_DOCUMENT_REVISION_CONFLICT", "SCRIPT_PERMISSION_DENIED", "SCRIPT_INVALID_SYNC_OPERATION", "SCRIPT_BLANK_SCHOOL_PROFILE", "SCRIPT_EMPTY_PROFILE_OVERWRITE", "SCRIPT_STUDENT_GENERATION_DELETED", "SCRIPT_EXTERNAL_EDIT_REVIEW_REQUIRED", "SCRIPT_STUDENT_SLOT_CONFLICT", "STUDENT_SLOT_CONFLICT", "SCRIPT_WORKBOOK_IDENTITY_MISMATCH", "SCRIPT_RECORD_VERIFY_FAILED"]);
    function validatedPhotoRecord(school, record, sha256) {
      const r = record, d = r?.data;
      if (r?.version !== 1 || r.schoolId !== school || !["students_directory", "teachers_directory"].includes(r.collection) || r.operation !== "write" || !REV.test(r.id || "") || !OP.test(r.operationId || "") || typeof r.expectedRecordRevision !== "string" || r.expectedRecordRevision.length > 100 || r.mediaPrefix !== "photo" || !/^[a-f0-9]{64}$/.test(r.sourceHash || "") || !d || typeof d !== "object" || Array.isArray(d) || d.schoolId !== school || d.photoSourceHash !== r.sourceHash || d.photoUrl !== void 0 || d.photoFileId !== void 0 || Object.keys(d).some((k) => /base64|localpath|password|private_key|secret/i.test(k)) || JSON.stringify(r).length > 19e4 || typeof sha256 !== "string" || !/^[a-f0-9]{64}$/.test(sha256)) fail2(400, "INVALID_PHOTO_RECORD_STAGE");
      return structuredClone(r);
    }
    __name(validatedPhotoRecord, "validatedPhotoRecord");
    function createCloudflareDelivery({ edge, now = Date.now, recordParallelism = 1, payloadGcEnabled = false, atomicSmallFilesEnabled = false, diagnostics = /* @__PURE__ */ __name((entry) => console.info(JSON.stringify(entry)), "diagnostics") }) {
      const gcEnabled = /* @__PURE__ */ __name((school) => typeof payloadGcEnabled === "function" ? payloadGcEnabled(school) === true : payloadGcEnabled === true, "gcEnabled");
      const identity = /* @__PURE__ */ __name((request) => ({ action: request.action, collection: request.collection, id: request.id, operation: request.operation, syncProtocol: 2, operationId: request.operationId, expectedRecordRevision: request.expectedRecordRevision }), "identity");
      async function hydrate(school, result, readDrive) {
        if (result.recordSource) return hydrateDomainReceipt(school, result, readDrive);
        if (Array.isArray(result.acknowledgements)) {
          const acknowledgements = [];
          for (const ack of result.acknowledgements) acknowledgements.push(ack.recordSource ? await hydrateDomainReceipt(school, ack, readDrive) : ack);
          return { ...result, acknowledgements };
        }
        return result;
      }
      __name(hydrate, "hydrate");
      async function scrub(school, result, request, deliver) {
        let proof = result;
        if (!proof.record) {
          const readback = await deliver({ action: "managed_records", operation: "read", collection: request.collection, id: request.id, syncProtocol: 2 });
          if (readback?.success !== true || readback.schoolId !== school || readback.syncProtocol !== 2 || readback.pointRead !== true || !readback.records?.[request.id]) fail2(502, "DOMAIN_CANONICAL_UNVERIFIED");
          proof = { ...result, record: readback.records[request.id] };
        }
        return scrubDomainReceipt(school, proof, request);
      }
      __name(scrub, "scrub");
      const pending = /* @__PURE__ */ __name((school, lane, id) => ({ success: true, schoolId: school, edgeDeliveryVersion: 1, cloudflareAccepted: true, driveState: "pending", delivery: { lane, id } }), "pending");
      async function status(school, lane, id, readDrive) {
        if (!(lane === "records" || FILE.test(lane)) || !/^[a-f0-9]{64}$/.test(id) || FILE.test(lane) && lane !== "file-" + id) fail2(400, "INVALID_EDGE_RECEIPT");
        const row = await edge.rpc(school, lane, { command: "status", id });
        return statusFromRow(school, lane, id, row, readDrive);
      }
      __name(status, "status");
      async function statusFromRow(school, lane, id, row, readDrive) {
        const timing = row.response?.timing;
        const measured = timing && timing.version === 1 && ["deliveryMillis", "observedAt"].every((k) => Number.isSafeInteger(timing[k]) && timing[k] >= 0) ? { deliveryTiming: { version: 1, deliveryMillis: timing.deliveryMillis, observedAt: timing.observedAt, ...Number.isSafeInteger(timing.queueWaitMillis) && timing.queueWaitMillis >= 0 ? { queueWaitMillis: timing.queueWaitMillis } : {} } } : {};
        const source = row.response?.driveProgress, total = row.manifest?.sizeBytes;
        const driveProgress = FILE.test(lane) && Number.isSafeInteger(total) && total > 0 && source?.version === 1 && source.totalBytes === total && Number.isSafeInteger(source.acknowledgedBytes) && source.acknowledgedBytes >= 0 && source.acknowledgedBytes < total ? { driveProgress: { version: 1, acknowledgedBytes: source.acknowledgedBytes, totalBytes: total } } : {};
        const verifiedDuration = FILE.test(lane) && Number.isSafeInteger(timing?.totalElapsedMillis) && timing.totalElapsedMillis >= 0 ? { driveDurationMillis: timing.totalElapsedMillis } : {};
        if (row.state === "completed" && row.response?.result) {
          const result = row.response.result;
          if (result.recordWriteBatchVersion === 1 && (!Array.isArray(result.acknowledgements) || result.acknowledgements.length === 0))
            fail2(502, "ACK_UNVERIFIED");
          if (Array.isArray(result.acknowledgements) && result.acknowledgements.some((ack) => !ack || typeof ack.success !== "boolean")) fail2(502, "ACK_UNVERIFIED");
          const rejected = Array.isArray(result.acknowledgements) ? result.acknowledgements.find((ack) => ack?.success !== true) : null;
          if (rejected) fail2(409, terminal.has(rejected.code) ? rejected.code : "EDGE_DELIVERY_REVIEW_REQUIRED");
          return { ...await hydrate(school, result, readDrive), cloudflareAccepted: true, driveState: "verified", ...measured, ...verifiedDuration };
        }
        if (row.state === "needsAttention" || row.state === "superseded") {
          const code = row.response?.failureCode || "EDGE_DELIVERY_REVIEW_REQUIRED";
          const rawStatus = row.response?.failureStatus;
          const status2 = terminal.has(code) && (!Number.isInteger(rawStatus) || rawStatus >= 500) ? 422 : rawStatus || 409;
          fail2(status2, code);
        }
        if (row.response?.failureStatus === 429) throw Object.assign(Error("Provider quota reached; staged work retained."), { status: 429, code: row.response.failureCode || "SCRIPT_QUOTA_EXCEEDED", retryAfterMs: Math.max(1e3, row.due - now()), publicMessage: true });
        return { ...pending(school, lane, id), ...measured, ...driveProgress, deliveryStatus: {
          state: row.state,
          ...row.state === "retry" && Number.isSafeInteger(row.due) ? { retryAtMillis: row.due } : {},
          .../^[A-Z_]{1,80}$/.test(row.response?.failureCode || "") ? { failureCode: row.response.failureCode } : {}
        } };
      }
      __name(statusFromRow, "statusFromRow");
      async function record(school, request, readDrive) {
        const identity2 = request.action === "managed_records_batch" ? request.operations.map((op) => [op.collection, op.id, op.operationId]) : [request.collection, request.id, request.operationId];
        const id = digest(JSON.stringify([school, request.action, identity2]));
        const durable = await edge.rpc(school, "records", { command: "enqueue", id, request });
        if (durable?.id === id && durable.state === "pending" && durable.response == null)
          return pending(school, "records", id);
        return status(school, "records", id, readDrive);
      }
      __name(record, "record");
      function fileIdentity(school, uploadKey) {
        const id = digest(JSON.stringify([school, uploadKey]));
        return { id, lane: "file-" + id };
      }
      __name(fileIdentity, "fileIdentity");
      async function file(school, request) {
        const { id, lane } = fileIdentity(school, request.uploadKey);
        const manifest = { uploadKey: request.uploadKey, sha256: request.sha256, sizeBytes: request.sizeBytes, name: request.name, mime: request.mime };
        if (request.document !== void 0) {
          const d = request.document;
          if (d?.version !== 1 || d.schoolId !== school || !REV.test(d.id || "") || !OP.test(d.operationId || "") || d.data?.schoolId !== school || d.data?.documentId !== d.id || d.data?.documentRevision !== d.operationId || d.data?.contentHash !== manifest.sha256 || d.expectedRevision !== void 0 && (typeof d.expectedRevision !== "string" || d.expectedRevision.length > 100 || d.expectedRevision.length > 0 && !d.expectedRecordRevision) || d.expectedUploadedAt !== void 0 && (!Number.isFinite(d.expectedUploadedAt) || d.expectedUploadedAt < 0))
            fail2(400, "INVALID_DOCUMENT_STAGE");
          manifest.document = structuredClone(d);
        }
        if (request.record !== void 0) {
          if (request.document !== void 0) fail2(400, "MULTIPLE_FILE_OWNERS");
          manifest.record = validatedPhotoRecord(school, request.record, manifest.sha256);
        }
        const row = await edge.rpc(school, lane, { command: "begin", id, manifest });
        if (request.operation === "part") {
          const bytes = Buffer.from(request.base64, "base64");
          for (let pos = 0; pos < bytes.length; pos += 512 * 1024) {
            const chunk = bytes.subarray(pos, pos + 512 * 1024);
            await edge.rpc(school, lane, { command: "part", id, offset: request.offset + pos, base64: chunk.toString("base64"), chunkSha256: digest(chunk) });
          }
        }
        const current = request.operation === "part" || request.operation === "status" ? await edge.rpc(school, lane, { command: "status", id }) : row;
        if (current.manifest.received === manifest.sizeBytes) return statusFromRow(school, lane, id, current);
        return { success: true, schoolId: school, uploadResumableVersion: 1, uploadKey: manifest.uploadKey, sha256: manifest.sha256, sizeBytes: manifest.sizeBytes, offset: current.manifest.received, committed: false, cloudflareAccepted: true, driveState: "receiving" };
      }
      __name(file, "file");
      async function wholeFile(school, request) {
        if (!request.uploadKey) fail2(400, "EDGE_UPLOAD_KEY_REQUIRED");
        if (typeof request.base64 !== "string" || !/^[A-Za-z0-9+/]*={0,2}$/.test(request.base64)) fail2(400, "INVALID_EDGE_FILE");
        const bytes = Buffer.from(request.base64, "base64");
        if (bytes.toString("base64") !== request.base64 || !bytes.length || bytes.length > 20 * 1024 * 1024) fail2(400, "INVALID_EDGE_FILE");
        const m = { uploadKey: request.uploadKey, sha256: digest(bytes), sizeBytes: bytes.length, name: request.name, mime: request.mime };
        if (request.document !== void 0) {
          const d = request.document, meta = d?.data;
          if (d?.version !== 1 || d.schoolId !== school || !REV.test(d.id || "") || !OP.test(d.operationId || "") || typeof d.expectedRecordRevision !== "string" || d.expectedRecordRevision.length > 100 || !meta || typeof meta !== "object" || Array.isArray(meta) || meta.schoolId !== school || meta.documentId !== d.id || meta.documentRevision !== d.operationId || meta.contentHash !== m.sha256 || typeof meta.studentId !== "string" || !meta.studentId || Object.keys(meta).some((k) => /base64|localpath|password|private_key|secret/i.test(k) || ["fileId", "fileUrl", "_syncRevision", "_syncOperationId"].includes(k)) || JSON.stringify(d).length > 24e3 || d.expectedRevision !== void 0 && (typeof d.expectedRevision !== "string" || d.expectedRevision.length > 100 || d.expectedRevision.length > 0 && !d.expectedRecordRevision) || d.expectedUploadedAt !== void 0 && (!Number.isFinite(d.expectedUploadedAt) || d.expectedUploadedAt < 0)) fail2(400, "INVALID_DOCUMENT_STAGE");
          m.document = structuredClone(d);
        }
        if (request.record !== void 0) {
          if (request.document !== void 0) fail2(400, "MULTIPLE_FILE_OWNERS");
          m.record = validatedPhotoRecord(school, request.record, m.sha256);
        }
        const { id, lane } = fileIdentity(school, m.uploadKey);
        if (atomicSmallFilesEnabled && bytes.length <= 256 * 1024) {
          const row2 = await edge.rpc(school, lane, { command: "putSmall", id, manifest: m, base64: bytes.toString("base64") });
          if (row2.id !== id || row2.manifest?.sha256 !== m.sha256 || row2.manifest?.received !== m.sizeBytes) fail2(502, "EDGE_SMALL_FILE_ACK_UNVERIFIED");
          if (row2.state === "completed" || row2.state === "needsAttention") return status(school, lane, id);
          if (!["pending", "retry", "processing"].includes(row2.state)) fail2(502, "EDGE_SMALL_FILE_ACK_UNVERIFIED");
          return pending(school, lane, id);
        }
        const row = await edge.rpc(school, lane, { command: "begin", id, manifest: m });
        if (row.state === "completed") return status(school, lane, id);
        for (let offset = row.manifest.received; offset < bytes.length; offset += 512 * 1024) {
          const chunk = bytes.subarray(offset, offset + 512 * 1024);
          await edge.rpc(school, lane, { command: "part", id, offset, base64: chunk.toString("base64"), chunkSha256: digest(chunk) });
        }
        return status(school, lane, id);
      }
      __name(wholeFile, "wholeFile");
      function verifiedRecord(result, school, request) {
        if (result?.success !== true || result.schoolId !== school || result.syncProtocol !== 2 || typeof result.recordRevision !== "string" || !result.recordRevision || /^(live-|cf-)/.test(result.recordRevision)) return false;
        const record2 = result.record;
        if (request?.operation === "delete" && request.deleteEverywhereVersion === 1) {
          if (result.deleteEverywhereVersion !== 1 || result.driveDeletionComplete !== true || result.firebaseDeletionComplete !== true || record2?._syncDeleted !== true || record2._syncErasePlan?.complete !== true || record2._syncRevision !== result.recordRevision)
            return false;
        }
        if (!record2) return true;
        if (record2.schoolId !== school || record2._syncRevision !== void 0 && record2._syncRevision !== result.recordRevision) return false;
        if (!request) return true;
        if (request.collection === "students_directory" && request.operation === "delete" && record2._syncDeleted === true && record2._syncRevision === result.recordRevision && typeof request.expectedRecordRevision === "string" && request.expectedRecordRevision.length > 0 && request.expectedRecordRevision === result.recordRevision && (record2.id === void 0 || record2.id === request.id)) return true;
        return (record2.id === void 0 ? record2._syncOperationId === request.operationId : record2.id === request.id) && (record2._syncOperationId === void 0 || record2._syncOperationId === request.operationId);
      }
      __name(verifiedRecord, "verifiedRecord");
      async function drainOne(school, lane, deliver, job) {
        const claim = randomUUID();
        if (!await edge.rpc(school, lane, { command: "claim", id: job.id, claim, expires: now() + 12e4 })) return { processed: 0 };
        const started = now(), original = JSON.parse(job.payload);
        const finish = /* @__PURE__ */ __name((values) => edge.rpc(school, lane, { command: "finish", id: job.id, claim, values: { ...values, timing: { version: 1, deliveryMillis: Math.max(0, now() - started), observedAt: now(), ...Number.isSafeInteger(job.created) && job.created > 0 ? { queueWaitMillis: Math.max(0, started - job.created), totalElapsedMillis: Math.max(0, now() - job.created) } : {} } } }), "finish");
        let phase = "deliver", partial = job.response ? JSON.parse(job.response).partial || {} : {};
        try {
          let result;
          if (lane === "records") {
            if (original.action === "managed_records_batch") {
              const remaining = original.operations.filter((op) => !partial[op.operationId]);
              const reply = await deliver({ ...original, operations: remaining });
              phase = "verify";
              if (reply.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || reply.recordWriteBatchVersion !== 1 || !Array.isArray(reply.acknowledgements)) fail2(502, "ACK_UNVERIFIED");
              const seen = /* @__PURE__ */ new Set();
              for (const ack of reply.acknowledgements) {
                if (!remaining.some((op) => op.operationId === ack.operationId) || seen.has(ack.operationId) || typeof ack.success !== "boolean" || ack.success && !verifiedRecord({ ...ack, success: true, schoolId: school, syncProtocol: 2 }, school, remaining.find((op) => op.operationId === ack.operationId))) fail2(502, "ACK_UNVERIFIED");
                seen.add(ack.operationId);
              }
              for (const ack of reply.acknowledgements) if (ack.success || terminal.has(ack.code)) partial[ack.operationId] = ack;
              if (original.operations.some((op) => !partial[op.operationId])) {
                const refusal = reply.acknowledgements.find((ack) => !ack.success && !terminal.has(ack.code));
                const providerStatuses = {
                  SCRIPT_QUOTA_EXCEEDED: 429,
                  SCRIPT_TIMEOUT: 504,
                  SCRIPT_OPERATION_FAILED: 502,
                  SCRIPT_TRANSPORT_ERROR: 503,
                  SCRIPT_RESPONSE_READ_FAILED: 503,
                  SCRIPT_SHEET_RECOVERY_REQUIRED: 503,
                  SCRIPT_STUDENT_PARENT_PENDING: 503,
                  SCRIPT_STORAGE_NOT_PREPARED: 502,
                  SCRIPT_MIGRATION_PENDING: 503
                };
                if (refusal && Object.hasOwn(providerStatuses, refusal.code)) fail2(providerStatuses[refusal.code], refusal.code);
                fail2(503, "EDGE_DELIVERY_PENDING");
              }
              const terminalRefusal = original.operations.map((op) => partial[op.operationId]).find((ack) => ack?.success !== true);
              if (terminalRefusal) fail2(409, terminal.has(terminalRefusal.code) ? terminalRefusal.code : "EDGE_DELIVERY_REVIEW_REQUIRED");
              result = { success: true, schoolId: school, syncProtocol: 2, recordWriteBatchVersion: 1, acknowledgements: original.operations.map((op) => partial[op.operationId]) };
            } else {
              result = await deliver(original);
              phase = "verify";
              if (!verifiedRecord(result, school, original)) fail2(502, "ACK_UNVERIFIED");
            }
          } else {
            if (!FILE.test(lane)) fail2(400, "INVALID_EDGE_RECEIPT");
            const request = { action: "managed_upload_resumable", uploadKey: original.uploadKey, sha256: original.sha256, sizeBytes: original.sizeBytes, name: original.name, mime: original.mime };
            let progress = await deliver({ ...request, operation: "begin" });
            const valid = /* @__PURE__ */ __name((p) => p?.success === true && p.schoolId === school && p.uploadResumableVersion === 1 && p.uploadKey === original.uploadKey && p.sha256 === original.sha256 && p.sizeBytes === original.sizeBytes && Number.isSafeInteger(p.offset) && p.offset >= 0 && p.offset <= original.sizeBytes && typeof p.committed === "boolean" && (p.committed || p.offset < original.sizeBytes) && (!p.committed || p.offset === original.sizeBytes && /^[A-Za-z0-9_-]{1,200}$/.test(p.fileId || "")), "valid");
            if (!valid(progress)) fail2(502, "UPLOAD_ACK_UNVERIFIED");
            if (!progress.committed) {
              const chunk = await edge.rpc(school, lane, { command: "readPart", id: job.id, offset: progress.offset });
              const bytes = Buffer.from(chunk.base64, "base64");
              if (chunk.offset !== progress.offset || bytes.length !== chunk.sizeBytes || digest(bytes) !== chunk.sha256) fail2(502, "EDGE_FILE_HASH_MISMATCH");
              progress = await deliver({ ...request, operation: "part", offset: progress.offset, base64: chunk.base64, chunkSha256: chunk.sha256 });
              if (!valid(progress)) fail2(502, "UPLOAD_ACK_UNVERIFIED");
            }
            if (!progress.committed) {
              await finish({
                state: "retry",
                nextAttemptAt: now() + 250,
                driveProgress: { version: 1, acknowledgedBytes: progress.offset, totalBytes: original.sizeBytes }
              });
              return { processed: 0 };
            }
            result = { ...progress, fileUrl: "https://drive.google.com/file/d/" + progress.fileId + "/view" };
            if (original.document) {
              phase = "publishDocument";
              const document = original.document;
              let alreadyCommitted = null;
              if (typeof document.expectedRevision === "string" && document.expectedRevision.length > 0) {
                phase = "verifyOriginalDocumentOwner";
                const owned = await deliver({ action: "managed_records", operation: "read", collection: "documents", id: document.id, syncProtocol: 2 });
                if (owned?.success !== true || owned.schoolId !== school || owned.syncProtocol !== 2 || owned.pointRead !== true || !owned.records || typeof owned.records !== "object")
                  fail2(502, "DOCUMENT_OWNER_READ_UNVERIFIED");
                const old = owned.records[document.id];
                if (old?.schoolId === school && old.id === document.id && old.studentId === document.data.studentId && old._syncDeleted !== true && old.documentRevision === document.operationId && old.contentHash === original.sha256 && old.fileId === progress.fileId && old._syncOperationId === document.operationId && typeof old._syncRevision === "string" && old._syncRevision.length > 0 && !/^(live-|cf-)/.test(old._syncRevision)) {
                  alreadyCommitted = { success: true, schoolId: school, syncProtocol: 2, recordRevision: old._syncRevision, record: old };
                } else if (!old || old.schoolId !== school || old.studentId !== document.data.studentId || old._syncDeleted === true || old.documentRevision !== document.expectedRevision || old._syncRevision !== document.expectedRecordRevision || document.expectedUploadedAt !== void 0 && old.uploadedAt !== document.expectedUploadedAt)
                  fail2(409, "DOCUMENT_OWNER_CONFLICT");
              }
              phase = "publishDocument";
              const write = {
                action: "managed_records",
                collection: "documents",
                operation: "write",
                syncProtocol: 2,
                id: document.id,
                operationId: document.operationId,
                expectedRecordRevision: document.expectedRecordRevision,
                ...document.expectedRevision !== void 0 ? { expectedRevision: document.expectedRevision } : {},
                ...document.expectedUploadedAt !== void 0 ? { expectedUploadedAt: document.expectedUploadedAt } : {},
                data: { ...document.data, fileId: progress.fileId, fileUrl: result.fileUrl }
              };
              const ack = alreadyCommitted || await deliver(write);
              phase = "verifyDocument";
              if (!verifiedRecord(ack, school, write)) fail2(502, "DOCUMENT_ACK_UNVERIFIED");
              let record2 = ack.record;
              if (!record2 || record2.fileId !== progress.fileId || record2._syncRevision !== ack.recordRevision) {
                const read = await deliver({
                  action: "managed_records",
                  collection: "documents",
                  operation: "read",
                  id: document.id,
                  syncProtocol: 2
                });
                if (read?.success !== true || read.schoolId !== school || read.syncProtocol !== 2)
                  fail2(502, "DOCUMENT_ACK_UNVERIFIED");
                record2 = read.records?.[document.id];
              }
              if (!record2 || record2.schoolId !== school || record2.id !== document.id || record2.fileId !== progress.fileId || record2.documentRevision !== document.operationId || record2.contentHash !== original.sha256 || record2._syncOperationId !== document.operationId || record2._syncRevision !== ack.recordRevision)
                fail2(502, "DOCUMENT_ACK_UNVERIFIED");
              result.documentRecord = {
                id: document.id,
                operationId: document.operationId,
                recordRevision: ack.recordRevision,
                fileId: progress.fileId,
                contentHash: original.sha256
              };
            }
            if (original.record) {
              phase = "publishPhotoRecord";
              const record2 = original.record;
              const write = {
                action: "managed_records",
                operation: "write",
                syncProtocol: 2,
                collection: record2.collection,
                id: record2.id,
                operationId: record2.operationId,
                expectedRecordRevision: record2.expectedRecordRevision,
                data: {
                  ...record2.data,
                  photoUrl: result.fileUrl,
                  photoFileId: progress.fileId,
                  photoSourceHash: record2.sourceHash
                }
              };
              const ack = await deliver(write);
              phase = "verifyPhotoRecord";
              if (!verifiedRecord(ack, school, write)) fail2(502, "PHOTO_RECORD_ACK_UNVERIFIED");
              let saved = ack.record;
              if (!saved || saved.photoFileId !== progress.fileId || saved._syncRevision !== ack.recordRevision) {
                const read = await deliver({
                  action: "managed_records",
                  operation: "read",
                  collection: record2.collection,
                  id: record2.id,
                  syncProtocol: 2
                });
                if (read?.success !== true || read.schoolId !== school || read.syncProtocol !== 2)
                  fail2(502, "PHOTO_RECORD_ACK_UNVERIFIED");
                saved = read.records?.[record2.id];
              }
              if (!saved || saved.schoolId !== school || saved.id !== void 0 && saved.id !== record2.id || saved.photoFileId !== progress.fileId || saved.photoSourceHash !== record2.sourceHash || saved._syncOperationId !== record2.operationId || saved._syncRevision !== ack.recordRevision)
                fail2(502, "PHOTO_RECORD_ACK_UNVERIFIED");
              result.mediaRecord = {
                collection: record2.collection,
                id: record2.id,
                operationId: record2.operationId,
                recordRevision: ack.recordRevision,
                fileId: progress.fileId,
                sourceHash: record2.sourceHash,
                fileSha256: original.sha256
              };
            }
          }
          phase = "commit";
          let cleanup = {};
          if (lane === "records" && gcEnabled(school)) {
            if (original.action === "managed_records_batch") {
              if (original.operations.every(canGcRecord) && result.acknowledgements.every((ack) => ack.success === true)) {
                const acknowledgements = [];
                for (const op of original.operations) {
                  const ack = result.acknowledgements.find((item) => item.operationId === op.operationId);
                  acknowledgements.push(await scrub(school, { ...ack, success: true, schoolId: school, syncProtocol: 2 }, op, deliver));
                }
                result = { ...result, acknowledgements };
                cleanup = { payloadPurged: true, identity: { action: "managed_records_batch", operations: original.operations.map(identity) } };
              }
            } else if (canGcRecord(original)) {
              result = await scrub(school, result, original, deliver);
              cleanup = { payloadPurged: true, identity: identity(original) };
            }
          }
          const stored = await finish({ state: "completed", nextAttemptAt: Number.MAX_SAFE_INTEGER, result, completedAt: now(), ...cleanup });
          return { processed: stored === true ? 1 : 0 };
        } catch (error) {
          const known = /* @__PURE__ */ new Set([...terminal, "ACK_UNVERIFIED", "UPLOAD_ACK_UNVERIFIED", "DOCUMENT_ACK_UNVERIFIED", "DOCUMENT_OWNER_READ_UNVERIFIED", "PHOTO_RECORD_ACK_UNVERIFIED", "EDGE_DELIVERY_PENDING", "SCRIPT_TIMEOUT", "SCRIPT_TRANSPORT_ERROR", "SCRIPT_RESPONSE_READ_FAILED", "SCRIPT_HTTP_ERROR", "SCRIPT_OPERATION_FAILED", "SCRIPT_TYPE_ERROR", "SCRIPT_PARSE_ERROR", "SCRIPT_IDENTITY_MISMATCH", "SCRIPT_SIGNED_RESPONSE_UNVERIFIED", "SCRIPT_QUOTA_EXCEEDED", "SCRIPT_SHEET_RECOVERY_REQUIRED", "SCRIPT_STUDENT_PARENT_PENDING", "SCRIPT_DELETE_EVERYWHERE_PENDING", "DELETE_EVERYWHERE_FIREBASE_PERMISSION_DENIED", "SCRIPT_STORAGE_NOT_PREPARED", "SCRIPT_MIGRATION_PENDING", "CLOUDFLARE_SYNC_UNAVAILABLE"]);
          try {
            diagnostics({ event: "edge_delivery_failure", lane: lane === "records" ? "records" : "file", phase, code: known.has(error.code) ? error.code : "EDGE_DELIVERY_PENDING", status: Number.isInteger(error.status) && error.status >= 400 && error.status <= 599 ? error.status : 503 });
          } catch (_) {
          }
          const review = terminal.has(error.code) || [400, 401, 403, 409, 422].includes(error.status);
          const prior = job.response ? JSON.parse(job.response) : {};
          const attempts = Number.isSafeInteger(prior.retryCount) && prior.retryCount >= 0 && prior.retryCount <= 20 ? prior.retryCount : 0;
          const cleanupPending = error.status === 503 && error.code === "SCRIPT_DELETE_EVERYWHERE_PENDING" && lane === "records" && original.action === "managed_records" && original.operation === "delete" && original.syncProtocol === 2 && original.deleteEverywhereVersion === 1;
          const priorCleanup = Number.isSafeInteger(prior.cleanupContinuationCount) && prior.cleanupContinuationCount >= 0 ? Math.min(prior.cleanupContinuationCount, 32) : 0;
          const cleanupContinuation = cleanupPending && priorCleanup < 32;
          const cleanupContinuationCount = cleanupPending ? Math.min(priorCleanup + 1, 32) : priorCleanup;
          const retryCount = cleanupContinuation ? attempts : Math.min(attempts + 1, 10);
          const providerDelay = Number.isSafeInteger(error.retryAfterMs) && error.retryAfterMs > 0 ? Math.min(864e5, error.retryAfterMs) : 0;
          const floor = error.status === 429 ? 6e4 : 5e3;
          const backoff = cleanupContinuation ? 5e3 : Math.min(3e5, floor * 2 ** (retryCount - 1));
          await finish({
            state: review ? "needsAttention" : "retry",
            nextAttemptAt: review ? Number.MAX_SAFE_INTEGER : now() + Math.max(backoff, providerDelay),
            ...lane !== "records" && prior.driveProgress?.version === 1 && prior.driveProgress.totalBytes === original.sizeBytes && Number.isSafeInteger(prior.driveProgress.acknowledgedBytes) && prior.driveProgress.acknowledgedBytes >= 0 && prior.driveProgress.acknowledgedBytes < original.sizeBytes ? { driveProgress: prior.driveProgress } : {},
            ...!review ? { retryCount } : {},
            ...cleanupContinuationCount ? { cleanupContinuationCount } : {},
            partial,
            failureStatus: Number.isInteger(error.status) && error.status >= 400 && error.status <= 599 ? error.status : 503,
            failureCode: typeof error.code === "string" && /^[A-Z_]{1,80}$/.test(error.code) ? error.code : "EDGE_DELIVERY_PENDING"
          });
          return { processed: 0 };
        }
      }
      __name(drainOne, "drainOne");
      async function drain(school, lane, deliver) {
        let limit = 1;
        const configured = typeof recordParallelism === "function" ? recordParallelism(school) : recordParallelism;
        if (lane === "records" && (configured === 2 || configured === 3)) {
          const capability = await edge.rpc(school, lane, { command: "capabilities" });
          if (capability?.recordSchedulingVersion === 1 && (configured === 2 || capability.recordMaxParallelism === 3)) limit = configured;
        }
        const jobs = await edge.rpc(school, lane, { command: "pending", limit });
        if (!Array.isArray(jobs) || jobs.length > limit) fail2(502, "EDGE_SCHEDULER_UNVERIFIED");
        const results = await Promise.all(jobs.map((job) => drainOne(school, lane, deliver, job)));
        return { processed: results.reduce((n, r) => n + r.processed, 0) };
      }
      __name(drain, "drain");
      return { record, file, wholeFile, status, drain };
    }
    __name(createCloudflareDelivery, "createCloudflareDelivery");
    module.exports = { createCloudflareDelivery };
  }
});

// ../functions/delete-everywhere.js
var require_delete_everywhere = __commonJS({
  "../functions/delete-everywhere.js"(exports, module) {
    "use strict";
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    var COLLECTIONS = /* @__PURE__ */ new Set(["students_directory", "teachers_directory", "attendance_logs", "teacher_attendance", "attendance_records", "teacher_schedules", "school_calendar", "school_notices", "exam_results", "teacher_salary", "school_config", "school_settings", "fee_settings", "fee_ledger", "fee_payments", "school_expenses", "student_scan_index", "scanner_devices", "documents", "backups", "exams", "exam_center_results", "mobile_sessions", "mobile_users", "mobile_complaints"]);
    var validId = /* @__PURE__ */ __name((id) => typeof id === "string" && id.length > 0 && id.length <= 200 && !id.includes("/") && ![".", "..", "__proto__", "prototype", "constructor"].includes(id), "validId");
    var fail2 = /* @__PURE__ */ __name((code) => {
      throw Object.assign(Error("Verified cloud deletion is pending; original operation retained."), { status: 409, code, publicMessage: true });
    }, "fail");
    function rethrowFirestorePermission(error, stage) {
      if ([7, "7", "PERMISSION_DENIED", "permission-denied"].includes(error?.code)) {
        console.info(JSON.stringify({
          event: "delete_everywhere_firebase_failure",
          stage,
          code: "PERMISSION_DENIED"
        }));
        throw Object.assign(
          Error("Firebase delete permission denied; original operation retained."),
          { status: 503, code: "DELETE_EVERYWHERE_FIREBASE_PERMISSION_DENIED", publicMessage: true }
        );
      }
      throw error;
    }
    __name(rethrowFirestorePermission, "rethrowFirestorePermission");
    function createDeleteEverywhere({ db }) {
      async function finish(school, request, result) {
        if (request.deleteEverywhereVersion !== 1) return result;
        const canonical = result?.record;
        if (!SCHOOL.test(school) || request.operation !== "delete" || request.syncProtocol !== 2 || !COLLECTIONS.has(request.collection) || !validId(request.id) || typeof request.operationId !== "string" || !request.operationId || result?.success !== true || result.schoolId !== school || result.syncProtocol !== 2 || result.deleteEverywhereVersion !== 1 || result.driveDeletionComplete !== true || typeof result.recordRevision !== "string" || !result.recordRevision || /^(?:cf-|live-)/.test(result.recordRevision) || // A successful HTTP response or a Drive flag alone must not clear Firebase.
        // The Script must return the same completed, immutable original delete.
        !canonical || canonical.schoolId !== school || canonical.id !== void 0 && canonical.id !== request.id || canonical._syncDeleted !== true || canonical._syncRevision !== result.recordRevision || canonical._syncOperationId !== request.operationId || canonical._syncErasePlan?.complete !== true || !Array.isArray(result.deletionTargets) || result.deletionTargets.length < 1 || result.deletionTargets.length > 5e3) {
          console.info(JSON.stringify({
            event: "delete_everywhere_ack_fence",
            schoolOk: SCHOOL.test(school),
            requestDelete: request.operation === "delete",
            protocolOk: request.syncProtocol === 2,
            collectionOk: COLLECTIONS.has(request.collection),
            idOk: validId(request.id),
            operationIdOk: typeof request.operationId === "string" && !!request.operationId,
            providerSuccess: result?.success === true,
            providerSchoolOk: result?.schoolId === school,
            providerProtocolOk: result?.syncProtocol === 2,
            versionOk: result?.deleteEverywhereVersion === 1,
            driveComplete: result?.driveDeletionComplete === true,
            revisionOk: typeof result?.recordRevision === "string" && !!result.recordRevision,
            canonicalPresent: !!canonical,
            canonicalSchoolOk: canonical?.schoolId === school,
            canonicalIdOk: canonical?.id === request.id,
            canonicalDeleted: canonical?._syncDeleted === true,
            canonicalRevisionOk: canonical?._syncRevision === result?.recordRevision,
            canonicalOperationOk: canonical?._syncOperationId === request.operationId,
            canonicalPlanComplete: canonical?._syncErasePlan?.complete === true,
            targetsOk: Array.isArray(result?.deletionTargets) && result.deletionTargets.length >= 1 && result.deletionTargets.length <= 5e3
          }));
          fail2("DELETE_EVERYWHERE_ACK_UNVERIFIED");
        }
        const targets = result.deletionTargets, keys = /* @__PURE__ */ new Set();
        for (const target of targets) {
          if (!target || !COLLECTIONS.has(target.collection) || !validId(target.id) || target.generation !== void 0 && (typeof target.generation !== "string" || !target.generation || target.generation.length > 200) || keys.has(target.collection + "/" + target.id)) fail2("DELETE_EVERYWHERE_TARGET_UNVERIFIED");
          keys.add(target.collection + "/" + target.id);
        }
        if (!keys.has(request.collection + "/" + request.id)) fail2("DELETE_EVERYWHERE_TARGET_UNVERIFIED");
        const root = targets.find((target) => target.collection === request.collection && target.id === request.id);
        if (root?.revision !== result.recordRevision || // A signed Google plan, not an arbitrary response list, must determine
        // every Firebase path. Byte-for-byte target identity is required.
        JSON.stringify(canonical._syncErasePlan.targets) !== JSON.stringify(targets)) {
          console.info(JSON.stringify({
            event: "delete_everywhere_target_fence",
            rootRevisionMatches: root?.revision === result.recordRevision,
            exactSignedPlanMatches: JSON.stringify(canonical._syncErasePlan.targets) === JSON.stringify(targets)
          }));
          fail2("DELETE_EVERYWHERE_ACK_UNVERIFIED");
        }
        let deleted = 0;
        const refs = targets.map((target) => db.doc("schools/" + school + "/" + target.collection + "/" + target.id));
        const parallelLimit = 4;
        for (let offset = 0; offset < targets.length; offset += parallelLimit) {
          const results = await Promise.allSettled(
            targets.slice(offset, offset + parallelLimit).map(async (target, index) => {
              const ref = refs[offset + index];
              try {
                return await db.runTransaction(async (tx) => {
                  const snapshot = await tx.get(ref);
                  if (!snapshot.exists) return false;
                  const row = snapshot.data();
                  if (row.schoolId !== void 0 && row.schoolId !== school)
                    fail2("DELETE_EVERYWHERE_FOREIGN_RECORD");
                  const generation = row.mobileStableId || row.personId || row._syncDeletedOwner;
                  if (target.generation && generation && generation !== target.generation)
                    fail2("DELETE_EVERYWHERE_GENERATION_CONFLICT");
                  const sameGeneration = target.generation && generation === target.generation;
                  const sourceMatches = typeof target.sourceRevision === "string" && target.sourceRevision.length > 0 && row._syncRevision === target.sourceRevision;
                  const tombstoneMatches = row._syncDeleted === true && typeof target.revision === "string" && target.revision.length > 0 && row._syncRevision === target.revision;
                  if (!sameGeneration && !sourceMatches && !tombstoneMatches)
                    fail2("DELETE_EVERYWHERE_GENERATION_UNPROVEN");
                  if (typeof tx.delete !== "function")
                    throw Object.assign(
                      Error("Atomic Firebase delete is unavailable."),
                      { status: 503, code: "DELETE_EVERYWHERE_FIREBASE_UNAVAILABLE" }
                    );
                  tx.delete(ref);
                  return true;
                });
              } catch (error) {
                rethrowFirestorePermission(error, "transaction");
              }
            })
          );
          const rejected = results.find((result2) => result2.status === "rejected");
          if (rejected) throw rejected.reason;
          deleted += results.filter((result2) => result2.status === "fulfilled" && result2.value === true).length;
        }
        for (let i = 0; i < refs.length; i += 100) {
          const batch = refs.slice(i, i + 100);
          let snapshots;
          try {
            snapshots = typeof db.getAll === "function" ? await db.getAll(...batch) : await Promise.all(batch.map((ref) => ref.get()));
          } catch (error) {
            rethrowFirestorePermission(error, "readback");
          }
          if (!Array.isArray(snapshots) || snapshots.length !== batch.length || snapshots.some((row) => row?.exists !== false))
            fail2("DELETE_EVERYWHERE_FIREBASE_READBACK_UNVERIFIED");
        }
        return { ...result, firebaseDeletionComplete: true, firebaseDeletedRecords: deleted };
      }
      __name(finish, "finish");
      return { finish };
    }
    __name(createDeleteEverywhere, "createDeleteEverywhere");
    module.exports = { createDeleteEverywhere };
  }
});

// ../functions/provider-pressure.js
var require_provider_pressure = __commonJS({
  "../functions/provider-pressure.js"(exports, module) {
    "use strict";
    var QUOTA_CODES = /* @__PURE__ */ new Set(["SCRIPT_QUOTA_EXCEEDED", "CLOUDFLARE_QUOTA_EXCEEDED", "FIREBASE_QUOTA_EXCEEDED"]);
    function firebaseQuota(error) {
      return [8, "8", "resource-exhausted", "RESOURCE_EXHAUSTED", "firestore/resource-exhausted"].includes(error?.code);
    }
    __name(firebaseQuota, "firebaseQuota");
    function isQuota(error) {
      return error?.status === 429 || QUOTA_CODES.has(error?.code) || firebaseQuota(error);
    }
    __name(isQuota, "isQuota");
    function retryAfterMillis(value, now = Date.now()) {
      if (typeof value !== "string" || !value.trim()) return 0;
      const seconds = /^\d+(?:\.\d+)?$/.test(value.trim()) ? Number(value) : NaN;
      const millis = Number.isFinite(seconds) ? seconds * 1e3 : /^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun), \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} GMT$/.test(value.trim()) ? Date.parse(value) - now : NaN;
      return Number.isFinite(millis) && millis > 0 ? Math.min(864e5, Math.ceil(millis)) : 0;
    }
    __name(retryAfterMillis, "retryAfterMillis");
    function quotaError(code, retryAfterMs = 6e4) {
      return Object.assign(Error("Provider request limit reached; pending work retained for automatic recovery."), { status: 429, code, publicMessage: true, retryAfterMs });
    }
    __name(quotaError, "quotaError");
    async function journalBudget(work, millis) {
      let timer;
      try {
        return await Promise.race([work, new Promise((_, reject) => {
          timer = setTimeout(() => reject(Object.assign(Error("Provider recovery coordination unavailable; pending work retained."), { status: 503, code: "PROVIDER_PRESSURE_UNAVAILABLE", publicMessage: true })), millis);
        })]);
      } finally {
        clearTimeout(timer);
      }
    }
    __name(journalBudget, "journalBudget");
    function createProviderPressure({ now = Date.now, maxEntries = 2e3, isQuotaError = isQuota, journal = null, journalBudgetMs = 1e3 } = {}) {
      const states = /* @__PURE__ */ new Map();
      async function run(key, code, work) {
        const stateKey = code + "\n" + key;
        const previous = states.get(stateKey);
        if (previous?.until > now()) throw quotaError(code, previous.until - now());
        if (previous?.probing) throw quotaError(code, 1e3);
        if (previous) previous.probing = true;
        let ticket;
        try {
          if (journal) {
            ticket = await journalBudget(journal.admit(code, key), journalBudgetMs);
            if (ticket?.wait) throw quotaError(code, ticket.wait);
          }
          const result = await work();
          if (journal && ticket?.claim) await journalBudget(journal.succeeded(ticket), Math.min(250, journalBudgetMs)).catch(() => {
          });
          if (states.get(stateKey) === previous) states.delete(stateKey);
          return result;
        } catch (error) {
          if (ticket?.wait) throw error;
          if (!isQuotaError(error)) throw error;
          const attempts = Math.min(10, (states.get(stateKey)?.attempts || 0) + 1);
          const delay = Math.max(Math.min(9e5, 6e4 * 2 ** (attempts - 1)), Math.min(864e5, Number(error.retryAfterMs) || 0));
          let until = Math.max(states.get(stateKey)?.until || 0, now() + delay);
          if (journal && !ticket?.wait) {
            try {
              until = Math.max(until, await journalBudget(journal.failedQuota(code, key, delay), journalBudgetMs));
            } catch (_) {
            }
          }
          if (!states.has(stateKey) && states.size >= maxEntries) states.delete(states.keys().next().value);
          states.set(stateKey, { attempts, until });
          throw quotaError(code, until - now());
        } finally {
          if (states.get(stateKey) === previous && previous) previous.probing = false;
        }
      }
      __name(run, "run");
      return { run, retryAt: /* @__PURE__ */ __name((key, code) => {
        const until = states.get(code + "\n" + key)?.until || 0;
        return until > now() ? until : 0;
      }, "retryAt") };
    }
    __name(createProviderPressure, "createProviderPressure");
    module.exports = { createProviderPressure, retryAfterMillis, isQuota, firebaseQuota, quotaError };
  }
});

// ../functions/windows-theme.js
var require_windows_theme = __commonJS({
  "../functions/windows-theme.js"(exports, module) {
    "use strict";
    var { randomUUID } = require_node_crypto();
    var DEFAULT_THEME = Object.freeze({ schemaVersion: 1, red: 0, green: 140, blue: 120, revision: "default" });
    var PRESET_COLOURS = Object.freeze({
      "midnight-glass": [141, 219, 235],
      "neon-teal": [0, 217, 192],
      "electric-blue": [22, 139, 255],
      "mint-light": [0, 140, 120],
      "sunset-ember": [255, 112, 91],
      "aurora-violet": [139, 92, 255],
      "aurora-liquid-glass": [67, 106, 232],
      "emerald-gold": [216, 187, 101]
    });
    var PRESET_IDS = new Set(Object.keys(PRESET_COLOURS));
    function theme(value) {
      if (!value || value.schemaVersion !== 1 || !["red", "green", "blue"].every((k) => Number.isInteger(value[k]) && value[k] >= 0 && value[k] <= 255)) throw Object.assign(Error("Use whole RGB values from 0 to 255"), { status: 400, publicMessage: true });
      if (value.presetId != null && !PRESET_IDS.has(value.presetId)) throw Object.assign(Error("Unknown Windows theme preset"), { status: 400, publicMessage: true });
      return { ...value.presetId ? { presetId: value.presetId } : {}, schemaVersion: 1, red: value.red, green: value.green, blue: value.blue, revision: typeof value.revision === "string" ? value.revision : "default" };
    }
    __name(theme, "theme");
    function createWindowsTheme({ db, now = Date.now }) {
      const ref = /* @__PURE__ */ __name(() => db.doc("platform_configuration/windows_theme"), "ref");
      return {
        async read() {
          const row = await ref().get();
          return row.exists ? theme(row.data()) : { ...DEFAULT_THEME };
        },
        async readSchool(schoolId2) {
          const state = await db.doc("school_theme_state/" + schoolId2).get();
          if (state.exists) return theme(state.data().active);
          const published = await ref().get();
          return published.exists ? theme(published.data().activationBase || published.data()) : { ...DEFAULT_THEME };
        },
        async schoolState(schoolId2, deviceId, locked, devices) {
          if (typeof locked !== "boolean" || !devices.includes(deviceId) || devices.length > 5) throw Object.assign(Error("Verified PC lock state required"), { status: 400 });
          const stateRef = db.doc("school_theme_state/" + schoolId2);
          return db.runTransaction(async (tx) => {
            const [published, stored, registry] = await Promise.all([tx.get(ref()), tx.get(stateRef), tx.get(db.doc("managed_pc_registries/" + schoolId2))]);
            if (registry.exists) {
              devices = Object.values(registry.data().devices || {}).filter((d) => d.status === "active" && d.os === "Windows").map((d) => d.deviceIdentity);
              if (!devices.includes(deviceId)) throw Object.assign(Error("Active Windows PC required"), { status: 403 });
            }
            const latest = published.exists ? theme(published.data()) : { ...DEFAULT_THEME };
            const old = stored.exists ? stored.data() : {};
            const locks = Object.fromEntries(devices.map((id) => [id, old.locks?.[id] || { locked: false, at: 0 }]));
            let active = old.active ? theme(old.active) : published.exists ? theme(published.data().activationBase || published.data()) : { ...DEFAULT_THEME };
            if (devices.every((id) => locks[id].locked === true && now() - locks[id].at <= 65e3 && now() >= locks[id].at)) active = latest;
            locks[deviceId] = { locked, at: now() };
            if (devices.every((id) => locks[id].locked === true && now() - locks[id].at <= 65e3 && now() >= locks[id].at)) active = latest;
            tx.set(stateRef, { ...old, active, locks, updatedAt: now() });
            return active;
          });
        },
        // Called only by the native client after its local App Lock password succeeds.
        // Device authentication and school access are still verified by the API. This
        // acknowledges presentation for this PC; it grants no school/data access.
        async unlock(schoolId2, deviceId, devices) {
          if (!devices.includes(deviceId) || devices.length > 5) throw Object.assign(Error("Verified Windows PC required"), { status: 403 });
          const stateRef = db.doc("school_theme_state/" + schoolId2);
          return db.runTransaction(async (tx) => {
            const [published, stored, registry] = await Promise.all([tx.get(ref()), tx.get(stateRef), tx.get(db.doc("managed_pc_registries/" + schoolId2))]);
            if (registry.exists) {
              devices = Object.values(registry.data().devices || {}).filter((d) => d.status === "active" && d.os === "Windows").map((d) => d.deviceIdentity);
              if (!devices.includes(deviceId)) throw Object.assign(Error("Active Windows PC required"), { status: 403 });
            }
            const latest = published.exists ? theme(published.data()) : { ...DEFAULT_THEME };
            const old = stored.exists ? stored.data() : {};
            const pcThemes = Object.fromEntries(devices.filter((id) => old.pcThemes?.[id]).map((id) => [id, old.pcThemes[id]]));
            pcThemes[deviceId] = { theme: latest, appliedAt: now() };
            const active = old.active ? theme(old.active) : published.exists ? theme(published.data().activationBase || published.data()) : { ...DEFAULT_THEME };
            tx.set(stateRef, { ...old, active, locks: old.locks || {}, pcThemes, updatedAt: now() });
            return latest;
          });
        },
        async save(input, uid) {
          const next = theme(input);
          const preset = PRESET_COLOURS[input?.presetId];
          if (!preset || [input.red, input.green, input.blue].some((v, i) => v !== preset[i])) throw Object.assign(Error("Select one of the built-in theme presets"), { status: 400, publicMessage: true });
          if (typeof input.expectedRevision !== "string") throw Object.assign(Error("Reload theme before saving"), { status: 400, publicMessage: true });
          return db.runTransaction(async (tx) => {
            const r = ref(), old = await tx.get(r), revision = old.exists ? theme(old.data()).revision : "default";
            if (revision !== input.expectedRevision) throw Object.assign(Error("Theme changed. Reload before saving."), { status: 409, publicMessage: true });
            const saved = { ...next, activationBase: old.exists ? theme(old.data().activationBase || old.data()) : { ...DEFAULT_THEME }, revision: randomUUID(), updatedAt: now(), updatedBy: uid };
            tx.set(r, saved);
            return theme(saved);
          });
        }
      };
    }
    __name(createWindowsTheme, "createWindowsTheme");
    module.exports = { createWindowsTheme, theme, DEFAULT_THEME };
  }
});

// ../functions/developer-password-otp.js
var require_developer_password_otp = __commonJS({
  "../functions/developer-password-otp.js"(exports, module) {
    "use strict";
    var { randomBytes: randomBytes2, randomInt, createHmac, timingSafeEqual } = require_node_crypto();
    var OTP_TTL_MS = 5 * 60 * 1e3;
    function createDeveloperPasswordOtp({ auth, db, now = Date.now, fetchImpl = fetch, env = process.env }) {
      const reject = /* @__PURE__ */ __name((status, message) => {
        const e = new Error(message);
        e.status = status;
        e.publicMessage = true;
        throw e;
      }, "reject");
      const digest = /* @__PURE__ */ __name((uid, nonce, code) => createHmac("sha256", env.SAARTHI_DEVELOPER_OTP_PEPPER).update(uid + "\n" + nonce + "\n" + code).digest("hex"), "digest");
      const matchesDigest = /* @__PURE__ */ __name((stored, actual) => {
        const expected = Buffer.from(stored || "", "hex");
        return expected.length === 32 && timingSafeEqual(expected, Buffer.from(actual, "hex"));
      }, "matchesDigest");
      return /* @__PURE__ */ __name(async function handle(action, body, admin, req) {
        const pepper = env.SAARTHI_DEVELOPER_OTP_PEPPER || "";
        const apiKey = env.SAARTHI_DEVELOPER_OTP_RESEND_API_KEY || "";
        const from = env.SAARTHI_DEVELOPER_OTP_FROM || "";
        if (pepper.length < 32 || !apiKey || !/^\S+@\S+\.\S+$/.test(from))
          reject(503, "Developer email OTP is not configured; password remains unchanged");
        const uid = admin.uid, t = now(), ref = db.doc("developer_password_otp/" + uid);
        const account = await auth.getUser(uid);
        if (!account?.email || account.emailVerified !== true)
          reject(403, "Verify the registered developer email before changing password");
        const bearer = String(req.headers?.authorization || "").replace(/^Bearer\s+/i, "");
        const verified = await auth.verifyIdToken(bearer, true);
        const authTime = verified.auth_time;
        const age = t - authTime * 1e3;
        if (verified.uid !== uid || !Number.isFinite(authTime) || age < 0 || age >= OTP_TTL_MS + 18e4)
          reject(401, "Re-enter the current password before requesting OTP");
        if (action === "developer/managed/security/otp/send") {
          if (age > 18e4)
            reject(401, "Re-enter the current password before requesting OTP");
          const code = String(randomInt(1e6)).padStart(6, "0");
          const nonce = randomBytes2(24).toString("hex");
          await db.runTransaction(async (tx) => {
            const row = await tx.get(ref), old = row.exists ? row.data() : {};
            const inWindow = Number(old.windowStartAt) > 0 && t - Number(old.windowStartAt) < 864e5;
            if (t - Number(old.lastSentAt || 0) < 6e4) reject(429, "Wait before resending OTP");
            if (inWindow && Number(old.sentInWindow || 0) >= 6) reject(429, "Too many OTP requests today");
            tx.set(ref, {
              nonce,
              hash: digest(uid, nonce, code),
              sentAt: t,
              expiresAt: t + OTP_TTL_MS,
              email: account.email,
              authTime,
              lastSentAt: t,
              attempts: 0,
              verifiedAt: 0,
              consumedAt: 0,
              windowStartAt: inWindow ? old.windowStartAt : t,
              sentInWindow: (inWindow ? Number(old.sentInWindow || 0) : 0) + 1
            });
          });
          try {
            const response = await fetchImpl("https://api.resend.com/emails", {
              method: "POST",
              headers: { Authorization: "Bearer " + apiKey, "Content-Type": "application/json" },
              body: JSON.stringify({
                from,
                to: [account.email],
                subject: "Saarthi AI developer security code",
                text: "Your Saarthi AI developer verification code is " + code + ". It expires in 5 minutes. If you did not request this, ignore the email."
              }),
              signal: AbortSignal.timeout(12e3)
            });
            if (!response?.ok) throw Error("Mail provider rejected delivery");
          } catch (_) {
            await db.runTransaction(async (tx) => {
              const row = await tx.get(ref);
              if (row.exists && row.data().nonce === nonce) tx.set(ref, { hash: "", expiresAt: 0 }, { merge: true });
            });
            reject(503, "OTP email could not be sent; password remains unchanged");
          }
          return { success: true, expiresAt: t + OTP_TTL_MS, resendAfter: t + 6e4 };
        }
        if (action === "developer/managed/security/otp/verify") {
          const code = String(body.otp || "");
          if (!/^\d{6}$/.test(code)) reject(400, "Enter a valid six-digit OTP");
          return db.runTransaction(async (tx) => {
            const row = await tx.get(ref), value = row.exists ? row.data() : null;
            if (!value || value.authTime !== authTime || value.email !== account.email || !value.hash || value.expiresAt <= t || value.consumedAt || Number(value.attempts || 0) >= 5) reject(403, "OTP expired or unavailable");
            if (value.verifiedAt) reject(409, "OTP was already verified");
            if (!matchesDigest(value.hash, digest(uid, value.nonce, code))) {
              tx.set(ref, { attempts: Number(value.attempts || 0) + 1 }, { merge: true });
              return { success: false, verified: false };
            }
            const proof = randomBytes2(32).toString("hex");
            tx.set(ref, { verifiedAt: t, hash: "", proofHash: digest(uid, value.nonce, proof) }, { merge: true });
            return { success: true, verified: true, proof, expiresAt: value.expiresAt };
          });
        }
        if (action === "developer/managed/security/otp/change") {
          const { password, proof } = body;
          if (typeof password !== "string" || password.length < 12 || password.length > 128)
            reject(400, "Password must contain 12\u2013128 characters");
          if (typeof proof !== "string" || !/^[a-f0-9]{64}$/.test(proof))
            reject(403, "Verify a fresh email OTP before changing password");
          await db.runTransaction(async (tx) => {
            const row = await tx.get(ref), value = row.exists ? row.data() : null;
            if (!value || value.authTime !== authTime || value.email !== account.email || !value.verifiedAt || value.consumedAt || value.expiresAt <= t || !matchesDigest(value.proofHash, digest(uid, value.nonce, proof)))
              reject(403, "Verify a fresh email OTP before changing password");
            tx.set(ref, { consumedAt: t, hash: "", proofHash: "" }, { merge: true });
          });
          await auth.updateUser(uid, { password });
          await auth.revokeRefreshTokens(uid);
          await db.collection("platform_audit").add({ action, actor: uid, at: t });
          return { success: true, passwordChanged: true };
        }
        reject(400, "Unknown developer security action");
      }, "handle");
    }
    __name(createDeveloperPasswordOtp, "createDeveloperPasswordOtp");
    module.exports = { createDeveloperPasswordOtp };
  }
});

// node-built-in-modules:node:util
import libDefault2 from "node:util";
var require_node_util = __commonJS({
  "node-built-in-modules:node:util"(exports, module) {
    module.exports = libDefault2;
  }
});

// ../functions/school-admin-security.js
var require_school_admin_security = __commonJS({
  "../functions/school-admin-security.js"(exports, module) {
    "use strict";
    var { randomBytes: randomBytes2, createHash, timingSafeEqual, scrypt } = require_node_crypto();
    var { promisify } = require_node_util();
    var { canonical } = require_live_sync_canonical();
    var derive = promisify(scrypt);
    var hash = /* @__PURE__ */ __name((value) => createHash("sha256").update(value).digest("hex"), "hash");
    var ADMIN_WORK_FACTOR = { N: 16384, r: 8, p: 1, maxmem: 64 * 1024 * 1024 };
    var PASSWORD_MIN = 4;
    var NEW_PASSWORD_MAX = 10;
    var PASSWORD_MAX = 128;
    var LOCK_AFTER_FAILURES = 5;
    var LOCK_DURATION_MS = 15 * 60 * 1e3;
    var APPROVAL_WINDOW_MS = 2 * 60 * 1e3;
    function denied(status, code, message) {
      const error = new Error(message);
      error.status = status;
      error.code = code;
      error.publicMessage = true;
      throw error;
    }
    __name(denied, "denied");
    function goodPassword(password) {
      if (typeof password !== "string" || password.length < PASSWORD_MIN || password.length > NEW_PASSWORD_MAX || password.trim() !== password)
        denied(400, "ADMIN_PASSWORD_POLICY", "Admin password must contain 4\u201310 characters and no surrounding spaces");
    }
    __name(goodPassword, "goodPassword");
    async function passwordHash(password, salt) {
      const bytes = await derive(password, Buffer.from(salt, "hex"), 32, ADMIN_WORK_FACTOR);
      return bytes.toString("hex");
    }
    __name(passwordHash, "passwordHash");
    function mutationBinding(identity, intent) {
      const id = /* @__PURE__ */ __name((value) => typeof value === "string" && /^[^/]{1,200}$/.test(value) && ![".", "..", "__proto__", "constructor", "prototype"].includes(value), "id");
      const revision = /* @__PURE__ */ __name((value) => typeof value === "string" && value.length > 0 && value.length <= 100, "revision");
      if (!intent || typeof intent !== "object" || Array.isArray(intent) || !/^vs-[a-f0-9]{32}$/.test(identity.schoolId || "") || typeof identity.uid !== "string" || !identity.uid || !/^[A-Za-z0-9_-]{16,100}$/.test(intent.operationId || "") || !id(intent.id) || !revision(intent.recordRevision) || !/^p-[a-f0-9]{32,64}$/.test(intent.generation || "") || !/^[a-f0-9]{64}$/.test(intent.payloadHash || ""))
        denied(400, "ADMIN_MUTATION_INVALID", "Exact original record operation required");
      const base = ["scope", "collection", "id", "operationId", "recordRevision", "generation", "payloadHash"];
      let target;
      if (intent.scope === "person-delete") {
        if (!["students_directory", "teachers_directory"].includes(intent.collection) || Object.keys(intent).some((k) => !base.includes(k)))
          denied(400, "ADMIN_MUTATION_INVALID", "Invalid person deletion binding");
        target = intent.collection + "/" + intent.id;
      } else if (intent.scope === "force-promotion") {
        if (intent.collection !== "students_directory" || !id(intent.examId) || !revision(intent.examRevision) || !revision(intent.resultRevision) || Object.keys(intent).some((k) => ![...base, "examId", "examRevision", "resultRevision"].includes(k)))
          denied(400, "ADMIN_MUTATION_INVALID", "Exact final exam and result revisions required");
        target = intent.id + "/" + intent.examId;
      } else denied(400, "ADMIN_MUTATION_INVALID", "Unknown protected mutation");
      const fingerprint = hash(canonical({ version: 1, schoolId: identity.schoolId, uid: identity.uid, intent }));
      return { target, fingerprint };
    }
    __name(mutationBinding, "mutationBinding");
    function createSchoolAdminSecurity({ db, auth, now = Date.now }) {
      const credentialRef = /* @__PURE__ */ __name((school) => db.doc("school_admin_security/" + school), "credentialRef");
      const approvalRef = /* @__PURE__ */ __name((school, uid, token) => db.doc("school_admin_action_approvals/" + hash(school + "/" + uid + "/" + token)), "approvalRef");
      const mutationRef = /* @__PURE__ */ __name((school, operationId) => db.doc("school_admin_mutation_approvals/" + hash(school + "/" + operationId)), "mutationRef");
      async function freshSchoolLogin(proof, identity) {
        if (typeof proof !== "string" || proof.length < 100 || proof.length > 1e4)
          denied(401, "FRESH_SCHOOL_LOGIN_REQUIRED", "Re-enter the school login password");
        let verified;
        try {
          verified = await auth.verifyIdToken(proof, true);
        } catch (_) {
          denied(401, "FRESH_SCHOOL_LOGIN_REQUIRED", "Fresh school login verification failed");
        }
        const age = Math.floor(now() / 1e3) - Number(verified.auth_time);
        if (verified.uid !== identity.uid || !Number.isFinite(age) || age < -30 || age > 300)
          denied(403, "FRESH_SCHOOL_LOGIN_REQUIRED", "Use a fresh login to the same school account");
      }
      __name(freshSchoolLogin, "freshSchoolLogin");
      async function checkPassword(identity, password) {
        const ref = credentialRef(identity.schoolId);
        const snapshot = await ref.get();
        if (!snapshot.exists) denied(409, "ADMIN_PASSWORD_NOT_CONFIGURED", "Set the independent Admin Password first");
        const current = snapshot.data();
        if (Number(current.lockUntil || 0) > now())
          denied(429, "ADMIN_PASSWORD_LOCKED", "Admin password temporarily locked. Retry later");
        if (typeof password !== "string" || password.length > PASSWORD_MAX)
          denied(401, "ADMIN_PASSWORD_INVALID", "Admin password is incorrect");
        if (!/^[a-f0-9]{32}$/.test(current.salt || "") || !/^[a-f0-9]{64}$/.test(current.passwordHash || "") || current.hashVersion !== 1)
          denied(503, "ADMIN_PASSWORD_RECOVERY_REQUIRED", "School Admin Password needs verified recovery");
        const derived = await passwordHash(password, current.salt);
        const matches = timingSafeEqual(
          Buffer.from(derived, "hex"),
          Buffer.from(current.passwordHash, "hex")
        );
        const result = await db.runTransaction(async (tx) => {
          const latest = await tx.get(ref);
          if (!latest.exists || latest.data().passwordHash !== current.passwordHash || latest.data().salt !== current.salt)
            denied(409, "ADMIN_PASSWORD_CHANGED", "Admin Password changed. Re-enter it");
          const row = latest.data();
          if (Number(row.lockUntil || 0) > now())
            denied(429, "ADMIN_PASSWORD_LOCKED", "Admin password temporarily locked. Retry later");
          const failures = Number(row.failedAttempts || 0);
          const next = row.lockUntil && row.lockUntil <= now() ? 1 : failures + 1;
          if (matches) tx.update(ref, { failedAttempts: 0, lockUntil: 0 });
          else tx.update(ref, {
            failedAttempts: next >= LOCK_AFTER_FAILURES ? 0 : next,
            lockUntil: next >= LOCK_AFTER_FAILURES ? now() + LOCK_DURATION_MS : 0
          });
          return matches;
        });
        if (!result) denied(401, "ADMIN_PASSWORD_INVALID", "Admin password is incorrect");
        return current.passwordHash;
      }
      __name(checkPassword, "checkPassword");
      async function handle(body, identity) {
        const operation = body.operation;
        const ref = credentialRef(identity.schoolId);
        if (operation === "status") {
          const existing = await ref.get();
          return {
            success: true,
            schoolId: identity.schoolId,
            configured: existing.exists,
            passwordPolicyVersion: 1,
            updatedAt: existing.exists ? Number(existing.data().updatedAt || 0) : null
          };
        }
        if (operation === "enroll" || operation === "recover") {
          goodPassword(body.newPassword);
          if (operation === "recover") await freshSchoolLogin(body.freshIdToken, identity);
          const salt = randomBytes2(16).toString("hex");
          const nextHash = await passwordHash(body.newPassword, salt);
          const auditRef = db.doc("platform_audit/" + randomBytes2(16).toString("hex"));
          await db.runTransaction(async (tx) => {
            const previous = await tx.get(ref);
            if (operation === "enroll" && previous.exists)
              denied(409, "ADMIN_PASSWORD_ALREADY_CONFIGURED", "Admin Password is already configured");
            if (operation === "recover" && !previous.exists)
              denied(409, "ADMIN_PASSWORD_NOT_CONFIGURED", "Set the Admin Password first");
            tx.set(ref, {
              schoolId: identity.schoolId,
              salt,
              passwordHash: nextHash,
              hashVersion: 1,
              failedAttempts: 0,
              lockUntil: 0,
              updatedAt: now(),
              updatedBy: identity.uid
            });
            tx.set(auditRef, {
              action: operation === "enroll" ? "school_admin_password_enrolled" : "school_admin_password_recovered",
              schoolId: identity.schoolId,
              actor: identity.uid,
              at: now()
            });
          });
          return { success: true, schoolId: identity.schoolId, configured: true };
        }
        if (operation === "change") {
          goodPassword(body.newPassword);
          const verifiedHash = await checkPassword(identity, body.password);
          if (body.password === body.newPassword)
            denied(400, "ADMIN_PASSWORD_REUSE", "Choose a different Admin Password");
          const salt = randomBytes2(16).toString("hex");
          const nextHash = await passwordHash(body.newPassword, salt);
          const auditRef = db.doc("platform_audit/" + randomBytes2(16).toString("hex"));
          await db.runTransaction(async (tx) => {
            const current = await tx.get(ref);
            if (!current.exists) denied(409, "ADMIN_PASSWORD_NOT_CONFIGURED", "Set the Admin Password first");
            if (current.data().passwordHash !== verifiedHash)
              denied(409, "ADMIN_PASSWORD_CHANGED", "Admin Password changed during the request");
            tx.update(ref, {
              salt,
              passwordHash: nextHash,
              hashVersion: 1,
              failedAttempts: 0,
              lockUntil: 0,
              updatedAt: now(),
              updatedBy: identity.uid
            });
            tx.set(auditRef, {
              action: "school_admin_password_changed",
              schoolId: identity.schoolId,
              actor: identity.uid,
              at: now()
            });
          });
          return { success: true, schoolId: identity.schoolId, configured: true };
        }
        if (operation === "unlock") {
          await checkPassword(identity, body.password);
          return {
            success: true,
            schoolId: identity.schoolId,
            verified: true,
            scope: "admin-panel",
            verifiedAt: now()
          };
        }
        if (operation === "authorize") {
          const scope = body.scope;
          const target = body.target;
          if (!["drive-connection", "person-delete", "force-promotion", "protected-settings"].includes(scope) || typeof target !== "string" || target.length < 1 || target.length > 1e3)
            denied(400, "ADMIN_APPROVAL_INVALID", "Invalid protected action");
          const verifiedHash = await checkPassword(identity, body.password);
          const token = randomBytes2(32).toString("hex");
          const grantRef = approvalRef(identity.schoolId, identity.uid, token);
          const auditRef = db.doc("platform_audit/" + randomBytes2(16).toString("hex"));
          const expiresAt = now() + APPROVAL_WINDOW_MS;
          await db.runTransaction(async (tx) => {
            const latest = await tx.get(ref);
            if (!latest.exists || latest.data().passwordHash !== verifiedHash)
              denied(409, "ADMIN_PASSWORD_CHANGED", "Admin Password changed. Re-enter it");
            tx.create(grantRef, {
              schoolId: identity.schoolId,
              uid: identity.uid,
              scope,
              targetHash: hash(target),
              credentialFingerprint: verifiedHash,
              issuedAt: expiresAt - APPROVAL_WINDOW_MS,
              expiresAt,
              ttlAt: new Date(expiresAt),
              usedAt: 0
            });
            tx.set(auditRef, {
              action: "school_admin_action_authorized",
              scope,
              targetHash: hash(target),
              schoolId: identity.schoolId,
              actor: identity.uid,
              at: now()
            });
          });
          return {
            success: true,
            schoolId: identity.schoolId,
            authorized: true,
            approvalToken: token,
            expiresAt
          };
        }
        if (operation === "bind-mutation") {
          return bindMutation(identity, body.approvalToken, body.intent);
        }
        if (operation === "consume") {
          const scope = body.scope, target = body.target;
          if (!["person-delete", "force-promotion", "protected-settings"].includes(scope) || typeof target !== "string" || target.length < 1 || target.length > 1e3) {
            denied(400, "ADMIN_APPROVAL_INVALID", "Invalid protected action");
          }
          const result = await consumeApproval(identity, body.approvalToken, scope, target);
          if (result.authorized !== true)
            denied(403, "ADMIN_APPROVAL_REQUIRED", "Verify Admin Password for this action");
          return { success: true, schoolId: identity.schoolId, authorized: true };
        }
        if (operation === "section-status") {
          const snap = await db.collection("school_admin_security/" + identity.schoolId + "/section_locks").get();
          const sections = {};
          for (const doc of snap.docs) {
            const d = doc.data() || {};
            sections[doc.id] = { configured: true, enabled: d.enabled !== false };
          }
          return { success: true, schoolId: identity.schoolId, sections };
        }
        if (operation === "section-set") {
          const sectionKey = String(body.sectionKey || "");
          if (!/^[a-zA-Z0-9_-]{1,64}$/.test(sectionKey)) {
            denied(400, "SECTION_KEY_INVALID", "Invalid section lock key");
          }
          const password = body.password;
          if (typeof password !== "string" || password.length < 4 || password.length > PASSWORD_MAX || password.trim() !== password) {
            denied(400, "SECTION_PASSWORD_POLICY", "Section password must be 4\u2013128 characters without surrounding spaces");
          }
          const salt = randomBytes2(16).toString("hex");
          const derived = await passwordHash(password, salt);
          const secRef = db.doc("school_admin_security/" + identity.schoolId + "/section_locks/" + sectionKey);
          await secRef.set({
            schoolId: identity.schoolId,
            sectionKey,
            hashVersion: 1,
            salt,
            passwordHash: derived,
            enabled: body.enabled !== false,
            updatedAt: now(),
            updatedBy: identity.uid,
            failedAttempts: 0,
            lockUntil: 0
          });
          return { success: true, schoolId: identity.schoolId, sectionKey, configured: true, enabled: body.enabled !== false };
        }
        if (operation === "section-toggle") {
          const sectionKey = String(body.sectionKey || "");
          if (!/^[a-zA-Z0-9_-]{1,64}$/.test(sectionKey)) {
            denied(400, "SECTION_KEY_INVALID", "Invalid section lock key");
          }
          const secRef = db.doc("school_admin_security/" + identity.schoolId + "/section_locks/" + sectionKey);
          const snap = await secRef.get();
          if (!snap.exists) denied(409, "SECTION_PASSWORD_NOT_CONFIGURED", "Configure section password first");
          const enabled = body.enabled === true;
          await secRef.update({ enabled, updatedAt: now(), updatedBy: identity.uid });
          return { success: true, schoolId: identity.schoolId, sectionKey, enabled };
        }
        if (operation === "section-verify") {
          const sectionKey = String(body.sectionKey || "");
          if (!/^[a-zA-Z0-9_-]{1,64}$/.test(sectionKey)) {
            denied(400, "SECTION_KEY_INVALID", "Invalid section lock key");
          }
          const secRef = db.doc("school_admin_security/" + identity.schoolId + "/section_locks/" + sectionKey);
          const snap = await secRef.get();
          if (!snap.exists) denied(409, "SECTION_PASSWORD_NOT_CONFIGURED", "Section password not configured");
          const current = snap.data() || {};
          if (Number(current.lockUntil || 0) > now()) {
            denied(429, "SECTION_PASSWORD_LOCKED", "Section password temporarily locked. Retry later");
          }
          const pw = body.password;
          if (typeof pw !== "string" || pw.length > PASSWORD_MAX || !/^[a-f0-9]{32}$/.test(current.salt || "") || !/^[a-f0-9]{64}$/.test(current.passwordHash || "")) {
            denied(401, "SECTION_PASSWORD_INVALID", "Section password is incorrect");
          }
          const candidate = await passwordHash(pw, current.salt);
          const ok = timingSafeEqual(Buffer.from(candidate, "hex"), Buffer.from(current.passwordHash, "hex"));
          if (!ok) {
            const failures = Number(current.failedAttempts || 0) + 1;
            await secRef.update({
              failedAttempts: failures >= LOCK_AFTER_FAILURES ? 0 : failures,
              lockUntil: failures >= LOCK_AFTER_FAILURES ? now() + LOCK_DURATION_MS : 0
            });
            denied(401, "SECTION_PASSWORD_INVALID", "Section password is incorrect");
          }
          if (Number(current.failedAttempts || 0) > 0) {
            await secRef.update({ failedAttempts: 0, lockUntil: 0 });
          }
          return { success: true, schoolId: identity.schoolId, sectionKey, verified: true };
        }
        denied(400, "ADMIN_SECURITY_OPERATION_INVALID", "Unknown school Admin Security operation");
      }
      __name(handle, "handle");
      async function consumeApproval(identity, token, scope, target) {
        const credential = await credentialRef(identity.schoolId).get();
        if (!credential.exists) return { legacy: true };
        if (typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token))
          denied(403, "ADMIN_APPROVAL_REQUIRED", "Verify the independent Admin Password for this action");
        const ref = approvalRef(identity.schoolId, identity.uid, token);
        const auditRef = db.doc("platform_audit/" + randomBytes2(16).toString("hex"));
        await db.runTransaction(async (tx) => {
          const currentCredential = await tx.get(credentialRef(identity.schoolId));
          const existing = await tx.get(ref);
          const record = existing.exists ? existing.data() : null;
          if (!currentCredential.exists || !record || record.schoolId !== identity.schoolId || record.uid !== identity.uid || record.scope !== scope || record.targetHash !== hash(target) || record.credentialFingerprint !== currentCredential.data().passwordHash || record.usedAt !== 0 || record.expiresAt <= now())
            denied(403, "ADMIN_APPROVAL_EXPIRED", "Admin approval expired or does not match this action");
          const consumedAt = now();
          tx.update(ref, { usedAt: consumedAt });
          tx.set(auditRef, {
            action: "school_admin_action_consumed",
            schoolId: identity.schoolId,
            actor: identity.uid,
            scope,
            targetHash: hash(target),
            at: consumedAt
          });
        });
        return { authorized: true };
      }
      __name(consumeApproval, "consumeApproval");
      async function bindMutation(identity, token, intent) {
        const { target, fingerprint } = mutationBinding(identity, intent);
        const durable = mutationRef(identity.schoolId, intent.operationId);
        const auditRef = db.doc("platform_audit/" + randomBytes2(16).toString("hex"));
        const credential = credentialRef(identity.schoolId);
        await db.runTransaction(async (tx) => {
          const current = await tx.get(credential), existing = await tx.get(durable);
          if (existing.exists) {
            const row = existing.data();
            if (row.fingerprint !== fingerprint || row.uid !== identity.uid || row.schoolId !== identity.schoolId)
              denied(409, "ADMIN_MUTATION_CONFLICT", "Original admin-approved operation differs");
            return;
          }
          if (!current.exists || typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token))
            denied(403, "ADMIN_APPROVAL_REQUIRED", "Verify the independent Admin Password");
          const grantRef = approvalRef(identity.schoolId, identity.uid, token);
          const snapshot = await tx.get(grantRef), grant = snapshot.exists ? snapshot.data() : null;
          if (!grant || grant.schoolId !== identity.schoolId || grant.uid !== identity.uid || grant.scope !== intent.scope || grant.targetHash !== hash(target) || grant.credentialFingerprint !== current.data().passwordHash || grant.usedAt !== 0 || grant.expiresAt <= now())
            denied(403, "ADMIN_APPROVAL_EXPIRED", "Admin approval expired or does not match this action");
          const acceptedAt = now();
          tx.update(grantRef, { usedAt: acceptedAt });
          tx.create(durable, {
            version: 1,
            schoolId: identity.schoolId,
            uid: identity.uid,
            operationId: intent.operationId,
            scope: intent.scope,
            fingerprint,
            acceptedAt
          });
          tx.set(auditRef, {
            action: "school_admin_mutation_bound",
            schoolId: identity.schoolId,
            actor: identity.uid,
            scope: intent.scope,
            operationId: intent.operationId,
            fingerprint,
            at: acceptedAt
          });
        });
        return { success: true, schoolId: identity.schoolId, authorized: true, operationId: intent.operationId };
      }
      __name(bindMutation, "bindMutation");
      async function assertMutationApproval(identity, intent) {
        const { fingerprint } = mutationBinding(identity, intent);
        const snapshot = await mutationRef(identity.schoolId, intent.operationId).get();
        const row = snapshot.exists ? snapshot.data() : null;
        if (!row || row.version !== 1 || row.schoolId !== identity.schoolId || row.uid !== identity.uid || row.operationId !== intent.operationId || row.scope !== intent.scope || row.fingerprint !== fingerprint)
          denied(403, "ADMIN_MUTATION_APPROVAL_REQUIRED", "Original Admin Password approval required");
        return { authorized: true, operationId: intent.operationId };
      }
      __name(assertMutationApproval, "assertMutationApproval");
      return { handle, consumeApproval, assertMutationApproval };
    }
    __name(createSchoolAdminSecurity, "createSchoolAdminSecurity");
    module.exports = { createSchoolAdminSecurity };
  }
});

// ../functions/school-app-lock-recovery.js
var require_school_app_lock_recovery = __commonJS({
  "../functions/school-app-lock-recovery.js"(exports, module) {
    "use strict";
    var { randomBytes: randomBytes2, createHash } = require_node_crypto();
    var digest = /* @__PURE__ */ __name((value) => createHash("sha256").update(value).digest("hex"), "digest");
    function createSchoolAppLockRecovery({ db, now = Date.now }) {
      const fail2 = /* @__PURE__ */ __name((status, message) => {
        const e = new Error(message);
        e.status = status;
        e.publicMessage = true;
        throw e;
      }, "fail");
      return /* @__PURE__ */ __name(async function handle(action, body, identity, device) {
        if (!identity?.uid || !/^vs-[a-f0-9]{32}$/.test(identity.schoolId) || body.recoverySchoolId !== identity.schoolId)
          fail2(403, "School verification failed.");
        if (!device || typeof device.deviceId !== "string" || !Array.isArray(device.devices) || !device.devices.includes(device.deviceId))
          fail2(403, "An active registered Windows PC is required.");
        const binding = { schoolId: identity.schoolId, uid: identity.uid, deviceId: device.deviceId };
        const ref = db.doc("school_admin_action_approvals/app-lock-recovery-" + digest(JSON.stringify(binding)));
        if (action === "managed/app-lock/recovery/verify") {
          const token = randomBytes2(32).toString("hex"), expiresAt = now() + 12e4;
          await db.runTransaction(async (tx) => {
            tx.set(ref, {
              ...binding,
              purpose: "school-id-app-lock-recovery",
              tokenHash: digest(token),
              expiresAt,
              ttlAt: new Date(expiresAt),
              used: false
            });
          });
          return { success: true, schoolId: identity.schoolId, authorized: true, approvalToken: token, expiresAt };
        }
        if (action === "managed/app-lock/recovery/consume") {
          const token = body.approvalToken;
          if (typeof token !== "string" || !/^[a-f0-9]{64}$/.test(token))
            fail2(403, "Recovery approval is invalid or expired.");
          await db.runTransaction(async (tx) => {
            const snap = await tx.get(ref), row = snap.exists ? snap.data() : null;
            if (!row || row.purpose !== "school-id-app-lock-recovery" || row.used !== false || row.schoolId !== binding.schoolId || row.uid !== binding.uid || row.deviceId !== binding.deviceId || !Number.isSafeInteger(row.expiresAt) || row.expiresAt <= now() || row.tokenHash !== digest(token))
              fail2(403, "Recovery approval is invalid or expired.");
            tx.set(ref, { used: true, tokenHash: null }, { merge: true });
          });
          return { success: true, schoolId: identity.schoolId, authorized: true };
        }
        fail2(400, "Unknown App Lock recovery action.");
      }, "handle");
    }
    __name(createSchoolAppLockRecovery, "createSchoolAppLockRecovery");
    module.exports = { createSchoolAppLockRecovery };
  }
});

// ../functions/school-sync-delivery.js
var require_school_sync_delivery = __commonJS({
  "../functions/school-sync-delivery.js"(exports, module) {
    "use strict";
    var { createHash, randomUUID } = require_node_crypto();
    function createSchoolSyncDelivery({ db, feed, now = Date.now, maxPending = 512 }) {
      const schoolRef = /* @__PURE__ */ __name((school) => {
        if (!/^vs-[a-f0-9]{32}$/.test(school)) throw Error("Invalid delivery school");
        return db.doc("school_sync_delivery/" + school);
      }, "schoolRef");
      async function mutate(school, change) {
        return db.runTransaction(async (tx) => {
          const ref = schoolRef(school), snap = await tx.get(ref), state = snap.exists ? snap.data() : {};
          if (state.schoolId && state.schoolId !== school) throw Error("Foreign notification state");
          const entries = { ...state.entries || {} }, result = change(entries);
          tx.set(ref, { version: 1, schoolId: school, entries });
          return result;
        });
      }
      __name(mutate, "mutate");
      async function prepare(school, body) {
        if (!feed.enabled || body.action !== "managed_records" || body.syncProtocol !== 2 || !["write", "delete"].includes(body.operation)) return null;
        const key = createHash("sha256").update(JSON.stringify([body.collection, body.id, body.operationId])).digest("hex");
        return mutate(school, (entries) => {
          if (entries[key]) return { school, key, ...entries[key] };
          if (Object.keys(entries).length >= maxPending) throw Object.assign(Error("Notification recovery backlog; retry pending write"), { status: 503, code: "SYNC_DELIVERY_BUSY", publicMessage: true });
          const value = {
            token: randomUUID(),
            collection: body.collection,
            id: body.id,
            operationId: body.operationId,
            operation: body.operation,
            createdAt: now(),
            attempts: 0,
            nextAttemptAt: 0,
            state: "prepared"
          };
          entries[key] = value;
          return { school, key, ...value };
        });
      }
      __name(prepare, "prepare");
      async function remove(ticket) {
        return mutate(ticket.school, (entries) => {
          if (entries[ticket.key]?.token === ticket.token) delete entries[ticket.key];
        });
      }
      __name(remove, "remove");
      async function rejected(ticket) {
        return mutate(ticket.school, (entries) => {
          if (entries[ticket.key]?.token === ticket.token && entries[ticket.key].state === "prepared") delete entries[ticket.key];
        });
      }
      __name(rejected, "rejected");
      async function publish(ticket) {
        const cols = ticket.operation === "delete" && ticket.collection === "students_directory" ? null : [ticket.collection];
        if (cols) await feed.publishMany(ticket.school, cols, ticket.id);
        else await feed.publishMany(ticket.school, feed.collections);
        await remove(ticket);
      }
      __name(publish, "publish");
      async function committed(ticket, revision) {
        if (!ticket) return;
        await mutate(ticket.school, (entries) => {
          if (entries[ticket.key]?.token === ticket.token) entries[ticket.key] = { ...entries[ticket.key], state: "committed", revision };
        });
        await publish(ticket);
      }
      __name(committed, "committed");
      async function recover(school, verify) {
        if (!feed.enabled) return { repaired: 0, pending: 0 };
        const snap = await schoolRef(school).get(), state = snap.exists ? snap.data() : {};
        if (state.schoolId && state.schoolId !== school) throw Error("Foreign notification state");
        const entries = Object.entries(state.entries || {}).filter(([, r]) => r.nextAttemptAt <= now()).sort((a, b2) => a[1].createdAt - b2[1].createdAt).slice(0, 5);
        let repaired = 0;
        for (const [key, row] of entries) {
          const ticket = { school, key, ...row };
          try {
            const claimed = await mutate(school, (items) => {
              if (items[key]?.token !== row.token || items[key].nextAttemptAt > now()) return false;
              items[key] = { ...items[key], nextAttemptAt: now() + 6e4 };
              return true;
            });
            if (!claimed) continue;
            if (row.state !== "committed" && !await verify(ticket)) {
              await mutate(school, (items) => {
                if (items[key]?.token === row.token) {
                  if (now() - row.createdAt > 864e5) delete items[key];
                  else items[key] = { ...items[key], attempts: row.attempts + 1, nextAttemptAt: now() + Math.min(36e5, 2e3 * 2 ** Math.min(row.attempts, 10)) };
                }
              });
              continue;
            }
            await publish(ticket);
            repaired++;
          } catch (_) {
            await mutate(school, (items) => {
              if (items[key]?.token === row.token) items[key] = {
                ...items[key],
                attempts: row.attempts + 1,
                nextAttemptAt: now() + Math.min(36e5, 2e3 * 2 ** Math.min(row.attempts, 10))
              };
            }).catch(() => {
            });
          }
        }
        return { repaired, pending: Object.keys(state.entries || {}).length - repaired };
      }
      __name(recover, "recover");
      return { prepare, committed, remove, rejected, recover };
    }
    __name(createSchoolSyncDelivery, "createSchoolSyncDelivery");
    module.exports = { createSchoolSyncDelivery };
  }
});

// ../functions/complaint-retention.js
var require_complaint_retention = __commonJS({
  "../functions/complaint-retention.js"(exports, module) {
    "use strict";
    var millis = /* @__PURE__ */ __name((v) => v?.toMillis?.() ?? v?.getTime?.() ?? (typeof v === "number" ? v : 0), "millis");
    function expiresAt(value) {
      const start = millis(value);
      if (!start) return 0;
      const date = new Date(start), day = date.getUTCDate();
      date.setUTCDate(1);
      date.setUTCMonth(date.getUTCMonth() + 3);
      const last = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + 1, 0)).getUTCDate();
      date.setUTCDate(Math.min(day, last));
      return date.getTime();
    }
    __name(expiresAt, "expiresAt");
    var expired = /* @__PURE__ */ __name((row, now) => row.status === "resolved" && expiresAt(row.resolvedAt) > 0 && expiresAt(row.resolvedAt) <= now, "expired");
    async function cleanupComplaints({ db, now = Date.now, schoolId: schoolId2 }) {
      let query = db.collection("platform_complaints").where("status", "==", "resolved");
      if (schoolId2) query = db.collection("platform_complaints").where("schoolId", "==", schoolId2);
      let cursor = null, deleted = 0;
      for (; ; ) {
        let q = query.orderBy("__name__").limit(100);
        if (cursor) q = q.startAfter(cursor);
        const rows = (await q.get()).docs;
        if (!rows.length) break;
        for (const snapshot of rows) {
          const ref = db.doc("platform_complaints/" + snapshot.id);
          const remove = await db.runTransaction(async (tx) => {
            const current = await tx.get(ref);
            if (!current.exists) return false;
            const row = current.data();
            if (schoolId2 && row.schoolId !== schoolId2) return false;
            if (row.status !== "resolved") return false;
            if (!millis(row.resolvedAt)) {
              tx.set(ref, { resolvedAt: row.updatedAt || new Date(now()) }, { merge: true });
              return false;
            }
            if (!expired(row, now())) return false;
            tx.set(ref, { purging: true }, { merge: true });
            return true;
          });
          if (remove) {
            await db.recursiveDelete(db.collection("platform_complaints/" + snapshot.id + "/messages"));
            if (snapshot.data().hasScreenshot === true) await db.recursiveDelete(db.collection("platform_complaints/" + snapshot.id + "/attachments"));
            await ref.delete();
            deleted++;
          }
        }
        cursor = rows[rows.length - 1].id;
        if (rows.length < 100) break;
      }
      return { deleted };
    }
    __name(cleanupComplaints, "cleanupComplaints");
    module.exports = { millis, expiresAt, expired, cleanupComplaints };
  }
});

// ../functions/support-change-feed.js
var require_support_change_feed = __commonJS({
  "../functions/support-change-feed.js"(exports, module) {
    "use strict";
    var { randomUUID } = require_node_crypto();
    var { expired } = require_complaint_retention();
    var instances = /* @__PURE__ */ new WeakMap();
    function supportFeed(db, plain, now) {
      if (instances.has(db)) return instances.get(db);
      const states = /* @__PURE__ */ new Map(), maxSchools = 48, maxRows = 500, keep = 32;
      function stop(school, state) {
        if (states.get(school) !== state) return;
        states.delete(school);
        clearTimeout(state.timer);
        state.unsubscribe?.();
        state.readyResolve(false);
      }
      __name(stop, "stop");
      function touch(school, state) {
        clearTimeout(state.timer);
        state.timer = setTimeout(() => stop(school, state), 12e4);
        state.timer.unref?.();
      }
      __name(touch, "touch");
      async function changes(school, cursor) {
        let state = states.get(school);
        if (!state) {
          const query = db.collection("platform_complaints").where("schoolId", "==", school).limit(maxRows + 1);
          if (typeof query.onSnapshot !== "function" || states.size >= maxSchools) return { fallback: true };
          let readyResolve;
          const ready = new Promise((r) => readyResolve = r);
          state = { epoch: randomUUID(), sequence: 0, rows: /* @__PURE__ */ new Map(), journal: [], ready, readyResolve, initialized: false };
          states.set(school, state);
          try {
            state.unsubscribe = query.onSnapshot((snapshot) => {
              if (states.get(school) !== state) return;
              try {
                if (snapshot.docs.length > maxRows) {
                  stop(school, state);
                  return;
                }
                const next = /* @__PURE__ */ new Map();
                for (const doc of snapshot.docs) {
                  const row = plain(doc);
                  if (row.schoolId !== school) throw Error("Foreign ticket");
                  if (!row.purging) next.set(doc.id, row);
                }
                const changed = /* @__PURE__ */ new Set();
                for (const [id, row] of next) if (JSON.stringify(state.rows.get(id)) !== JSON.stringify(row)) changed.add(id);
                for (const id of state.rows.keys()) if (!next.has(id)) changed.add(id);
                state.rows = next;
                if (changed.size) {
                  state.sequence++;
                  state.journal.push({ sequence: state.sequence, ids: [...changed] });
                  if (state.journal.length > keep) state.journal.shift();
                }
                state.initialized = true;
                readyResolve(true);
              } catch (_) {
                stop(school, state);
              }
            }, () => stop(school, state));
            if (states.get(school) !== state) {
              state.unsubscribe?.();
              return { fallback: true };
            }
          } catch (_) {
            stop(school, state);
            return { fallback: true };
          }
        }
        touch(school, state);
        if (!state.initialized) {
          let timer;
          const ok = await Promise.race([state.ready, new Promise((r) => timer = setTimeout(() => r(false), 4e3))]);
          clearTimeout(timer);
          if (!ok || states.get(school) !== state) {
            stop(school, state);
            return { fallback: true };
          }
        }
        const current = state.epoch + ":" + state.sequence;
        const parts = typeof cursor === "string" ? cursor.split(":") : [], after = Number(parts[1]);
        const floor = (state.journal[0]?.sequence ?? state.sequence + 1) - 1;
        const reset = parts.length !== 2 || parts[0] !== state.epoch || !Number.isSafeInteger(after) || after < floor || after > state.sequence;
        const ids = reset ? [...state.rows.keys()] : [...new Set(state.journal.filter((e) => e.sequence > after).flatMap((e) => e.ids))];
        const rows = [], removed = [];
        for (const id of ids) {
          const row = state.rows.get(id);
          if (row && !expired(row, now())) rows.push(row);
          else removed.push(id);
        }
        if (!reset) {
          for (const [id, row] of state.rows) if (expired(row, now()) && !removed.includes(id)) removed.push(id);
        }
        return { cursor: current, reset, complaints: rows, removed };
      }
      __name(changes, "changes");
      const api = { changes };
      instances.set(db, api);
      return api;
    }
    __name(supportFeed, "supportFeed");
    module.exports = { supportFeed };
  }
});

// ../functions/managed-support.js
var require_managed_support = __commonJS({
  "../functions/managed-support.js"(exports, module) {
    "use strict";
    var { expired } = require_complaint_retention();
    var { supportFeed } = require_support_change_feed();
    var { createHash } = require_node_crypto();
    var sha = /* @__PURE__ */ __name((v) => createHash("sha256").update(v).digest("hex"), "sha");
    var SUPPORT_ACTIONS = ["list", "changes", "create", "createWithScreenshot", "thread", "reply", "resolve", "markResolved", "attachment", "readReceipts"].map((x) => "managed/support/" + x);
    function createManagedSupport({ db, now, fail: fail2 }) {
      const text = /* @__PURE__ */ __name((value) => {
        const s = String(value || "").trim();
        if (s.length < 3 || s.length > 3e3) fail2(400, "Use 3\u20133000 characters");
        return s;
      }, "text");
      const id = /* @__PURE__ */ __name((value) => {
        if (typeof value !== "string" || !/^[-_a-zA-Z0-9]{1,120}$/.test(value)) fail2(400, "Invalid complaint identity");
        return value;
      }, "id");
      const millis = /* @__PURE__ */ __name((v) => v?.toMillis?.() ?? v?.getTime?.() ?? (typeof v === "number" ? v : 0), "millis");
      const plain = /* @__PURE__ */ __name((d) => {
        const v = d.data();
        const { screenshotBase64, ...metadata } = v;
        return { id: d.id, ...metadata, createdAt: millis(v.createdAt), resolvedAt: millis(v.resolvedAt), ...v.updatedAt !== void 0 ? { updatedAt: millis(v.updatedAt) } : {}, ...v.developerUpdatedAt !== void 0 ? { developerUpdatedAt: millis(v.developerUpdatedAt) } : {} };
      }, "plain");
      async function page(query, cursor) {
        if (cursor !== void 0) query = query.startAfter(id(cursor));
        const rows = (await query.limit(51).get()).docs;
        return { rows: rows.slice(0, 50).map(plain), cursor: rows.length > 50 ? rows[49].id : null };
      }
      __name(page, "page");
      return async (action, b2, m) => {
        const schoolId2 = m.schoolId;
        const legacyTicket = /* @__PURE__ */ __name((v) => !m.legacyMonitor || v.source === "windows" && v.role === "admin" && v.audience !== "school", "legacyTicket");
        if (action === "managed/support/changes") {
          if (b2.cursor !== void 0 && (typeof b2.cursor !== "string" || !/^[a-f0-9-]{36}:[0-9]{1,15}$/.test(b2.cursor))) fail2(400, "Invalid support cursor");
          const result = await supportFeed(db, plain, now).changes(schoolId2, b2.cursor);
          return { success: true, schoolId: schoolId2, ...result };
        }
        if (action === "managed/support/list") {
          const p = await page(db.collection("platform_complaints").where("schoolId", "==", schoolId2).orderBy("__name__"), b2.cursor);
          if (p.rows.some((r) => r.schoolId !== schoolId2)) fail2(502, "Complaint school identity mismatch");
          const complaints = p.rows.filter((r) => !r.purging && !expired(r, now()));
          const revision = sha(JSON.stringify([complaints, p.cursor]));
          return {
            success: true,
            schoolId: schoolId2,
            revision,
            cursor: p.cursor,
            ...b2.ifRevision === revision ? { unchanged: true } : { complaints }
          };
        }
        if (action === "managed/support/readReceipts") {
          if (!Array.isArray(b2.keys) || b2.keys.length > 100 || b2.keys.some((k) => typeof k !== "string" || !/^[a-f0-9]{64}$/.test(k)) || !Array.isArray(b2.marked) || b2.marked.length > 100 || b2.marked.some((k) => !b2.keys.includes(k))) fail2(400, "Invalid support read receipts");
          const keys = [...new Set(b2.keys)], marked = new Set(b2.marked);
          const receipt = /* @__PURE__ */ __name((k) => db.doc("platform_support_reads/" + schoolId2 + "/receipts/" + k), "receipt");
          if (marked.size) {
            const limit = db.doc("platform_support_limits/reads_" + schoolId2);
            await db.runTransaction(async (tx) => {
              const rate = await tx.get(limit);
              const newKeys = [];
              for (const k of marked) {
                const existing = await tx.get(receipt(k));
                if (!existing.exists) newKeys.push(k);
              }
              if (!newKeys.length) return;
              const day = Math.floor(now() / 864e5), v = rate.exists ? rate.data() : {};
              const used = v.day === day ? Number(v.count || 0) : 0;
              if (used + newKeys.length > 2e3) fail2(429, "Support read receipt daily limit reached; local read status is retained");
              for (const k of newKeys) tx.set(receipt(k), { schoolId: schoolId2, readAt: new Date(now()) });
              tx.set(limit, { day, count: used + newKeys.length });
            });
          }
          const found = await Promise.all(keys.map(async (k) => {
            const d = await receipt(k).get();
            return d.exists && d.data().schoolId === schoolId2 ? k : null;
          }));
          return { success: true, schoolId: schoolId2, read: found.filter(Boolean) };
        }
        const complaintId = id(b2.complaintId), ref = db.doc("platform_complaints/" + complaintId);
        if (action === "managed/support/create" || action === "managed/support/createWithScreenshot") {
          if (!new RegExp("^" + schoolId2 + "_[a-f0-9]{32}$").test(complaintId)) fail2(400, "Invalid school complaint identity");
          const message = text(b2.message), limit = db.doc("platform_support_limits/" + schoolId2);
          let screenshotBase64, screenshotSha256;
          if (action === "managed/support/createWithScreenshot") {
            screenshotBase64 = b2.screenshot;
            if (typeof screenshotBase64 !== "string" || screenshotBase64.length > 131072 || !/^[A-Za-z0-9+/]+={0,2}$/.test(screenshotBase64)) fail2(400, "Invalid screenshot");
            const bytes = Buffer.from(screenshotBase64, "base64");
            if (bytes.length < 57 || bytes.length > 98304 || bytes.toString("base64") !== screenshotBase64 || bytes.subarray(0, 8).toString("hex") !== "89504e470d0a1a0a" || bytes.readUInt32BE(8) !== 13 || bytes.toString("ascii", 12, 16) !== "IHDR" || bytes.readUInt32BE(16) < 1 || bytes.readUInt32BE(16) > 1280 || bytes.readUInt32BE(20) < 1 || bytes.readUInt32BE(20) > 1280 || bytes.subarray(-12).toString("hex") !== "0000000049454e44ae426082") fail2(400, "Use a valid bounded PNG screenshot");
            screenshotSha256 = sha(bytes);
          }
          await db.runTransaction(async (tx) => {
            const old = await tx.get(ref), rate = await tx.get(limit);
            if (old.exists) {
              if (!legacyTicket(old.data()) || old.data().schoolId !== schoolId2 || old.data().message !== message || (old.data().screenshotSha256 || null) !== (screenshotSha256 || null)) fail2(409, "Complaint identity already used");
              return;
            }
            if (rate.exists && now() - Number(rate.data().lastSentAt?.toMillis?.() ?? rate.data().lastSentAt) < 3e4) fail2(429, "Wait 30 seconds before sending another complaint");
            tx.set(ref, { schoolId: schoolId2, source: "windows", role: "admin", message, status: "open", version: String(b2.version || "").slice(0, 32), createdAt: new Date(now()), supportHistoryVersion: 1, ...screenshotBase64 ? { screenshotSha256, hasScreenshot: true } : {} });
            if (screenshotBase64) tx.set(db.doc("platform_complaints/" + complaintId + "/attachments/screenshot"), { schoolId: schoolId2, base64: screenshotBase64, sha256: screenshotSha256 });
            tx.set(limit, { lastSentAt: new Date(now()), complaintId });
          });
          return { success: true, schoolId: schoolId2, complaintId, ...screenshotSha256 ? { screenshotSha256 } : {} };
        }
        const parent = await ref.get();
        if (!parent.exists || !legacyTicket(parent.data()) || parent.data().schoolId !== schoolId2 || parent.data().purging || expired(parent.data(), now())) fail2(404, "Complaint not found for this school");
        if (action === "managed/support/attachment") {
          const v = parent.data();
          if (v.audience === "school" || v.hasScreenshot !== true) fail2(404, "Screenshot unavailable");
          const file = await db.doc("platform_complaints/" + complaintId + "/attachments/screenshot").get();
          const a = file.exists ? file.data() : null;
          if (!a || a.schoolId !== schoolId2 || typeof a.base64 !== "string" || a.base64.length > 131072 || a.sha256 !== v.screenshotSha256 || sha(Buffer.from(a.base64, "base64")) !== v.screenshotSha256) fail2(404, "Screenshot unavailable");
          return { success: true, schoolId: schoolId2, complaintId, screenshot: a.base64, screenshotSha256: v.screenshotSha256 };
        }
        if (action === "managed/support/markResolved") {
          const complaint = await db.runTransaction(async (tx) => {
            const current = await tx.get(ref), v = current.data();
            if (!current.exists || !legacyTicket(v) || v.schoolId !== schoolId2 || v.audience === "school" || v.source !== "windows" || v.role !== "admin" || v.purging || expired(v, now())) fail2(404, "Support ticket unavailable");
            if (v.status === "resolved" && millis(v.resolvedAt) > 0) return plain({ id: complaintId, data: /* @__PURE__ */ __name(() => v, "data") });
            const update = { status: "resolved", resolvedAt: new Date(now()), updatedAt: new Date(now()) };
            tx.set(ref, update, { merge: true });
            return plain({ id: complaintId, data: /* @__PURE__ */ __name(() => ({ ...v, ...update }), "data") });
          });
          return { success: true, schoolId: schoolId2, complaintId, status: "resolved", complaint };
        }
        if (action === "managed/support/resolve") {
          await db.runTransaction(async (tx) => {
            const current = await tx.get(ref), v = current.data();
            if (!current.exists || v.schoolId !== schoolId2 || v.audience !== "school" || v.purging || expired(v, now())) fail2(404, "School complaint unavailable");
            const status = b2.status;
            if (!["open", "in_progress", "resolved"].includes(status)) fail2(400, "Invalid status");
            const reply = String(b2.reply || "").trim();
            if (reply.length > 3e3) fail2(400, "Use at most 3000 characters");
            tx.set(ref, { status, schoolReply: reply, updatedAt: new Date(now()), resolvedAt: status === "resolved" ? v.resolvedAt || new Date(now()) : null }, { merge: true });
          });
          return { success: true, schoolId: schoolId2, complaintId };
        }
        if (action === "managed/support/thread") {
          if (parent.data().audience === "school") fail2(404, "Use school complaint management for this ticket");
          const p = await page(db.collection("platform_complaints/" + complaintId + "/messages").orderBy("__name__"), b2.cursor);
          if (p.rows.some((r) => r.schoolId !== schoolId2)) fail2(502, "Complaint message school identity mismatch");
          return { success: true, schoolId: schoolId2, complaint: plain(parent), messages: p.rows, cursor: p.cursor };
        }
        if (action === "managed/support/reply") {
          const message = text(b2.message), messageId = id(b2.messageId);
          if (!/^[0-9]{13}_[a-f0-9]{32}$/.test(messageId)) fail2(400, "Invalid reply identity");
          const messageRef = db.doc("platform_complaints/" + complaintId + "/messages/" + messageId), limit = db.doc("platform_support_limits/reply_" + schoolId2);
          await db.runTransaction(async (tx) => {
            const current = await tx.get(ref), old = await tx.get(messageRef), rate = await tx.get(limit);
            if (!current.exists || !legacyTicket(current.data()) || current.data().schoolId !== schoolId2 || current.data().audience === "school" || current.data().purging || expired(current.data(), now())) fail2(404, "Complaint not found for this school");
            if (old.exists) {
              if (old.data().schoolId !== schoolId2 || old.data().role !== "school" || old.data().message !== message) fail2(409, "Reply identity already used");
              return;
            }
            if (rate.exists && now() - millis(rate.data().lastSentAt) < 3e3) fail2(429, "Wait 3 seconds before another reply");
            tx.set(limit, { lastSentAt: new Date(now()) });
            tx.set(messageRef, { schoolId: schoolId2, role: "school", message, createdAt: new Date(now()) });
            tx.set(ref, { status: "open", resolvedAt: null, updatedAt: new Date(now()) }, { merge: true });
          });
          return { success: true, schoolId: schoolId2, complaintId, messageId };
        }
        fail2(400, "Unknown complaint action");
      };
    }
    __name(createManagedSupport, "createManagedSupport");
    module.exports = { createManagedSupport, SUPPORT_ACTIONS };
  }
});

// ../functions/managed-card-reader.js
var require_managed_card_reader = __commonJS({
  "../functions/managed-card-reader.js"(exports, module) {
    "use strict";
    var { createHash, createPrivateKey, createPublicKey, sign, verify } = require_node_crypto();
    var hash = /* @__PURE__ */ __name((value) => createHash("sha256").update(value).digest("hex"), "hash");
    var TTL = 9e5;
    function deny(status, code) {
      const e = new Error(code);
      e.status = status;
      e.code = code;
      e.publicMessage = true;
      throw e;
    }
    __name(deny, "deny");
    function claims(token, key, purpose, t) {
      if (typeof token !== "string" || token.length > 5e3) deny(401, "CARD_RECEIPT_REQUIRED");
      const p = token.split(".");
      if (p.length !== 2 || !/^[A-Za-z0-9_-]+$/.test(p[0]) || !/^[A-Za-z0-9_-]{86}$/.test(p[1]) || !verify(null, Buffer.from(p[0]), key, Buffer.from(p[1], "base64url"))) deny(401, "CARD_RECEIPT_INVALID");
      let c;
      try {
        c = JSON.parse(Buffer.from(p[0], "base64url").toString());
      } catch {
        deny(401, "CARD_RECEIPT_INVALID");
      }
      if (c.version !== 1 || c.purpose !== purpose || !Number.isSafeInteger(c.issuedAt) || !Number.isSafeInteger(c.expiresAt) || c.issuedAt > t || c.expiresAt <= t || c.expiresAt <= c.issuedAt) deny(401, "CARD_RECEIPT_EXPIRED");
      return c;
    }
    __name(claims, "claims");
    function createManagedCardReader({ db, enforced = false, privateKey, now = Date.now }) {
      let signingKey, publicKey;
      if (enforced) {
        signingKey = typeof privateKey === "string" ? createPrivateKey(privateKey) : privateKey;
        if (signingKey?.type !== "private" || signingKey.asymmetricKeyType !== "ed25519") throw Error("Card reader Ed25519 signing key required");
        publicKey = createPublicKey(signingKey);
      }
      function bound(input) {
        if (!/^vs-[a-f0-9]{32}$/.test(input.schoolId || "") || !["student", "teacher", "office_staff", "other_staff"].includes(input.role) || typeof input.personId !== "string" || !input.personId || input.personId.length > 200 || input.personId.includes("/") || typeof input.linkToken !== "string" || input.linkToken.length < 20 || input.linkToken.length > 128 || typeof input.deviceId !== "string" || !/^[A-Za-z0-9_-]{32,160}$/.test(input.deviceId) || typeof input.sessionToken !== "string" || input.sessionToken.length < 40) deny(400, "CARD_IDENTITY_INVALID");
      }
      __name(bound, "bound");
      async function registry(school, role, person, document) {
        const ids = [...new Set([person, document].filter(Boolean))], rows = await Promise.all(ids.map(async (id) => {
          const snapshot = await db.doc("school_card_issue_registry/" + hash(JSON.stringify([school, role, id]))).get();
          return snapshot.exists ? { id, ...snapshot.data() } : null;
        }));
        const found = rows.filter(Boolean);
        if (found.length > 1) deny(409, "CARD_IDENTITY_AMBIGUOUS");
        const row = found[0];
        if (row && (row.schoolId !== school || row.role !== role || !ids.includes(row.personId))) deny(403, "CARD_SCHOOL_MISMATCH");
        return row;
      }
      __name(registry, "registry");
      function state(row, issue, qr, t) {
        if (!row) {
          if (issue) deny(403, "CARD_ISSUE_UNKNOWN");
          return "legacy_unregistered";
        }
        if (!issue || row.currentIssueId !== issue || row.qrHash !== qr || row.state !== "active" || !Number.isSafeInteger(row.expiresAt) || row.expiresAt <= t) deny(403, "CARD_ISSUE_NOT_AUTHORIZED");
        return "active";
      }
      __name(state, "state");
      function token(payload) {
        const value = Buffer.from(JSON.stringify(payload)).toString("base64url");
        return value + "." + sign(null, Buffer.from(value), signingKey).toString("base64url");
      }
      __name(token, "token");
      function output(c, cardState, t, limit) {
        return {
          cardReaderEnforced: true,
          cardIssueId: c.cardIssueId || null,
          cardState,
          cardAuthorizationToken: token({ ...c, purpose: "card-online-session", issuedAt: t, expiresAt: Math.min(limit, t + 30 * 864e5) }),
          cardOfflineLease: token({ ...c, purpose: "card-offline", issuedAt: t, expiresAt: Math.min(limit, t + TTL) }),
          cardOfflineExpiresAt: Math.min(limit, t + TTL)
        };
      }
      __name(output, "output");
      return {
        async verifyLogin(input, verifiedLogin) {
          if (!enforced) {
            if (input.cardIssueId) deny(503, "CARD_READER_DISABLED");
            return { cardReaderEnforced: false };
          }
          const t = now();
          if (!Number.isSafeInteger(t) || t < 0) deny(503, "CARD_SERVER_CLOCK_INVALID");
          const sessionToken = verifiedLogin?.sessionToken;
          bound({ ...input, sessionToken });
          const stable = verifiedLogin?.personId, profile = verifiedLogin?.person;
          const documentAlias = !input.cardIssueId && profile?.id === input.personId && typeof stable === "string" && profile.mobileStableId === stable;
          if (verifiedLogin.role !== input.role || stable !== input.personId && !documentAlias || verifiedLogin.projectId !== input.schoolId || verifiedLogin.schoolId !== input.schoolId || !profile || !Number.isSafeInteger(verifiedLogin.expiresAt) || verifiedLogin.expiresAt <= t) deny(403, "CARD_PROVIDER_IDENTITY_MISMATCH");
          if (input.cardIssueId && !/^[a-f0-9]{64}$/.test(input.cardIssueId)) deny(400, "CARD_ISSUE_INVALID");
          const qrHash = hash(input.role + "/" + input.personId + "/" + input.linkToken), row = await registry(input.schoolId, input.role, stable, verifiedLogin.person.id);
          const cardState = state(row, input.cardIssueId, qrHash, t), limit = Math.min(verifiedLogin.expiresAt, row?.expiresAt || verifiedLogin.expiresAt);
          const c = { version: 1, schoolId: input.schoolId, role: input.role, personId: input.personId, stablePersonId: stable, registryPersonId: row?.personId || stable, documentId: verifiedLogin.person.id || input.personId, cardIssueId: input.cardIssueId || null, qrHash, sessionHash: hash(sessionToken), deviceHash: hash(input.deviceId) };
          return output(c, cardState, t, limit);
        },
        async authorizeOnline({ schoolId: schoolId2, deviceId, sessionToken, cardAuthorizationToken, role, personId, documentId, linkToken, cardIssueId }) {
          if (!enforced) return { cardReaderEnforced: false };
          const t = now();
          if (!Number.isSafeInteger(t) || t < 0) deny(503, "CARD_SERVER_CLOCK_INVALID");
          const c = claims(cardAuthorizationToken, publicKey, "card-online-session", t);
          if (c.schoolId !== schoolId2 || c.deviceHash !== hash(String(deviceId)) || c.sessionHash !== hash(String(sessionToken))) deny(403, "CARD_SESSION_BINDING_MISMATCH");
          if (role !== void 0 && role !== c.role || personId !== void 0 && personId !== c.personId && personId !== c.stablePersonId || documentId !== void 0 && documentId !== c.documentId || linkToken !== void 0 && hash(c.role + "/" + c.personId + "/" + String(linkToken)) !== c.qrHash || cardIssueId !== void 0 && cardIssueId !== c.cardIssueId) deny(403, "CARD_PERSON_BINDING_MISMATCH");
          const row = await registry(schoolId2, c.role, c.registryPersonId, c.documentId), cardState = state(row, c.cardIssueId, c.qrHash, t);
          return output(c, cardState, t, Math.min(c.expiresAt, row?.expiresAt || c.expiresAt));
        },
        verifyCapture({ schoolId: schoolId2, request, acceptedAt }) {
          if (!enforced) return { cardReaderEnforced: false };
          const t = now(), captured = request?.clientCapturedAt;
          if (!Number.isSafeInteger(captured) || captured <= 0 || captured > t + 12e4 || typeof request.originalAttendancePermit !== "string" || request.originalPermitHash !== hash(request.originalAttendancePermit) || request.attendancePermit !== request.originalAttendancePermit) deny(409, "CARD_CAPTURE_APPROVAL_INVALID");
          const c = claims(request.originalCardOfflineLease, publicKey, "card-offline", captured);
          const received = acceptedAt === void 0 ? t : acceptedAt;
          if (!Number.isSafeInteger(received) || received > t || received >= c.expiresAt || c.expiresAt - c.issuedAt > TTL || c.schoolId !== schoolId2 || c.role !== request.role || c.personId !== request.personId && c.stablePersonId !== request.personId || request.documentId !== void 0 && c.documentId !== request.documentId || c.cardIssueId !== (request.cardIssueId || null) || c.deviceHash !== hash(String(request.deviceId)) || c.sessionHash !== hash(String(request.sessionToken)) || c.qrHash !== hash(request.role + "/" + c.personId + "/" + request.linkToken)) deny(409, "CARD_CAPTURE_APPROVAL_EXPIRED");
          return { cardReaderEnforced: true, originalApprovedUntil: c.expiresAt };
        },
        publicKeyRaw() {
          return publicKey ? publicKey.export({ format: "der", type: "spki" }).subarray(-32).toString("base64url") : null;
        }
      };
    }
    __name(createManagedCardReader, "createManagedCardReader");
    module.exports = { createManagedCardReader };
  }
});

// ../functions/school-change-feed.js
var require_school_change_feed = __commonJS({
  "../functions/school-change-feed.js"(exports, module) {
    "use strict";
    var { randomUUID } = require_node_crypto();
    function createSchoolChangeFeed({ db, collections, waitMillis = 2e4, maxWaiters = 2500, idleGraceMillis = 0 }) {
      const allowed = new Set(collections);
      let waiting = 0;
      const perSchool = /* @__PURE__ */ new Map(), subscriptions = /* @__PURE__ */ new Map();
      const enabled = typeof db.doc("school_sync_hints/probe").onSnapshot === "function";
      const ref = /* @__PURE__ */ __name((id) => db.doc("school_sync_hints/" + id), "ref");
      const pageSize = 64, retainedPages = 32;
      const pageRef = /* @__PURE__ */ __name((school, epoch, index) => db.doc("school_sync_hints/" + school + "/pages/" + epoch + "-" + index), "pageRef");
      function observe(school, next, error) {
        let entry = subscriptions.get(school);
        if (!entry) {
          if (subscriptions.size >= maxWaiters) throw Object.assign(Error("Change feed busy"), { status: 429, publicMessage: true });
          entry = { waiters: /* @__PURE__ */ new Set(), started: false, ready: false };
          subscriptions.set(school, entry);
        }
        clearTimeout(entry.idleTimer);
        const waiter = { next, error };
        entry.waiters.add(waiter);
        if (entry.ready) queueMicrotask(() => {
          if (entry.waiters.has(waiter)) next(entry.latest);
        });
        if (!entry.started) {
          entry.started = true;
          try {
            entry.unsubscribe = ref(school).onSnapshot((snapshot) => {
              entry.latest = snapshot;
              entry.ready = true;
              for (const listener of [...entry.waiters]) listener.next(snapshot);
            }, (failure) => {
              for (const listener of [...entry.waiters]) listener.error(failure);
            });
          } catch (failure) {
            for (const listener of [...entry.waiters]) listener.error(failure);
          }
          if (!entry.waiters.size) {
            entry.unsubscribe?.();
            if (subscriptions.get(school) === entry) subscriptions.delete(school);
          }
        }
        return () => {
          entry.waiters.delete(waiter);
          if (!entry.waiters.size) {
            const close = /* @__PURE__ */ __name(() => {
              if (!entry.waiters.size) {
                entry.unsubscribe?.();
                if (subscriptions.get(school) === entry) subscriptions.delete(school);
              }
            }, "close");
            if (idleGraceMillis > 0) {
              entry.idleTimer = setTimeout(close, Math.min(3e4, idleGraceMillis));
              entry.idleTimer.unref?.();
            } else close();
          }
        };
      }
      __name(observe, "observe");
      function valid(id) {
        if (!/^vs-[a-f0-9]{32}$/.test(id)) throw Error("Invalid hint school");
      }
      __name(valid, "valid");
      function validRecordId(id) {
        return typeof id === "string" && id.length > 0 && id.length <= 200 && ![".", "..", "__proto__", "prototype", "constructor"].includes(id) && !id.includes("/");
      }
      __name(validRecordId, "validRecordId");
      function project(state, cursor) {
        const epoch = state?.epoch || "empty", sequence = state?.sequence ?? 0, current = epoch + ":" + sequence;
        if (!/^(?:empty|[a-f0-9-]{36})$/.test(epoch) || !Number.isSafeInteger(sequence) || sequence < 0 || sequence > 999999999999999)
          throw Object.assign(Error("Change feed state requires review"), { status: 503, code: "CHANGE_FEED_UNAVAILABLE", publicMessage: true });
        const events = Array.isArray(state?.events) ? state.events : [];
        const split = cursor?.split(":"), after = Number(split?.[1]);
        const intact = events.length <= 64 && events.every((e, i) => e && allowed.has(e.collection) && Number.isSafeInteger(e.sequence) && e.sequence === sequence - events.length + i + 1 && (!Object.hasOwn(e, "id") || validRecordId(e.id))) && (sequence === 0 || events.length > 0);
        const reset = !intact || !cursor || split[0] !== epoch || !Number.isSafeInteger(after) || after > sequence || after < (events[0]?.sequence ?? sequence) - 1;
        if (cursor === current && !reset) return null;
        const selected = reset ? [] : events.filter((e) => e.sequence > after);
        const names = reset ? [...allowed] : [...new Set(selected.map((e) => e.collection))];
        const records = {};
        for (const col of names) {
          const rows = selected.filter((e) => e.collection === col);
          if (!reset && rows.length && rows.every((e) => validRecordId(e.id))) records[col] = [...new Set(rows.map((e) => e.id))];
        }
        return { cursor: current, reset, collections: names, records };
      }
      __name(project, "project");
      async function publishMany(school, collections2, id) {
        valid(school);
        const selected = [...new Set(collections2)].filter((c) => allowed.has(c));
        if (!enabled || !selected.length) return;
        await db.runTransaction(async (tx) => {
          const r = ref(school), snap = await tx.get(r), old = snap.exists ? snap.data() : {};
          const previous = Number.isSafeInteger(old.sequence) ? old.sequence : 0;
          const events = selected.map((collection, index) => ({
            sequence: previous + index + 1,
            collection,
            ...validRecordId(id) ? { id } : {}
          }));
          project(old);
          if (previous + events.length > 999999999999999) throw Error("Change sequence exhausted; review required");
          const epoch = old.epoch || randomUUID(), pages = /* @__PURE__ */ new Map();
          if (typeof tx.delete !== "function") {
            tx.set(r, {
              version: 1,
              epoch,
              sequence: previous + events.length,
              events: [...Array.isArray(old.events) ? old.events : [], ...events].slice(-64)
            });
            return;
          }
          for (const event of events) {
            const index = Math.floor((event.sequence - 1) / pageSize);
            if (!pages.has(index)) {
              const snap2 = await tx.get(pageRef(school, epoch, index)), value = snap2.exists ? snap2.data() : null;
              if (value && (value.schoolId !== school || value.epoch !== epoch || value.index !== index || !Array.isArray(value.events) || value.events.length > pageSize)) throw Error("Change replay page identity unverified");
              pages.set(index, value?.events || []);
            }
            pages.get(index).push(event);
          }
          tx.set(r, {
            version: 1,
            replayVersion: 1,
            epoch,
            sequence: previous + events.length,
            events: [...Array.isArray(old.events) ? old.events : [], ...events].slice(-64)
          });
          for (const [index, entries] of pages) {
            tx.set(pageRef(school, epoch, index), { version: 1, schoolId: school, epoch, index, events: entries });
            if (index >= retainedPages && previous < index * pageSize + 1 && typeof tx.delete === "function") tx.delete(pageRef(school, epoch, index - retainedPages));
          }
        }, { maxAttempts: 2 });
      }
      __name(publishMany, "publishMany");
      async function replay(school, cursor, fallback) {
        if (!cursor || !fallback.reset) return fallback;
        const [epoch, text] = cursor.split(":"), after = Number(text);
        return db.runTransaction(async (tx) => {
          const snap = await tx.get(ref(school)), head = snap.exists ? snap.data() : null;
          if (!head || head.epoch !== epoch || head.replayVersion !== 1) return fallback;
          project(head);
          const end = Math.min(head.sequence, after + pageSize);
          if (after >= end || after < Math.max(0, (Math.floor((head.sequence - 1) / pageSize) - retainedPages + 1) * pageSize)) return fallback;
          const entries = [];
          for (let index = Math.floor(after / pageSize); index <= Math.floor((end - 1) / pageSize); index++) {
            const page = await tx.get(pageRef(school, epoch, index)), value = page.exists ? page.data() : null;
            if (!value || value.version !== 1 || value.schoolId !== school || value.epoch !== epoch || value.index !== index || !Array.isArray(value.events) || value.events.length > pageSize) return fallback;
            entries.push(...value.events.filter((e) => e && e.sequence > after && e.sequence <= end));
          }
          if (entries.length !== end - after || entries.some((e, i) => e.sequence !== after + i + 1 || !allowed.has(e.collection) || Object.hasOwn(e, "id") && !validRecordId(e.id))) return fallback;
          const collections2 = [...new Set(entries.map((e) => e.collection))], records = {};
          for (const collection of collections2) {
            const rows = entries.filter((e) => e.collection === collection);
            if (rows.every((e) => validRecordId(e.id))) records[collection] = [...new Set(rows.map((e) => e.id))];
          }
          return { cursor: epoch + ":" + end, reset: false, collections: collections2, records, replayVersion: 1, hasMore: end < head.sequence };
        }, { maxAttempts: 2 });
      }
      __name(replay, "replay");
      return { enabled, collections: [...allowed], publishMany, async publish(school, collection, id) {
        return publishMany(school, [collection], id);
      }, async wait(school, cursor, { replayVersion = 0 } = {}) {
        valid(school);
        if (!enabled) throw Object.assign(Error("Change feed unavailable"), { status: 503, code: "CHANGE_FEED_UNAVAILABLE", publicMessage: true });
        if (cursor !== void 0 && (typeof cursor !== "string" || cursor.length > 80 || !/^(?:empty|[a-f0-9-]{36}):[0-9]{1,15}$/.test(cursor))) throw Object.assign(Error("Invalid change cursor"), { status: 400, publicMessage: true });
        if (waiting >= maxWaiters || (perSchool.get(school) || 0) >= 10) throw Object.assign(Error("Change feed busy"), { status: 429, publicMessage: true });
        waiting++;
        perSchool.set(school, (perSchool.get(school) || 0) + 1);
        try {
          const event = await new Promise((resolve, reject) => {
            let done = false, unsubscribe, latest = cursor || "empty:0";
            const finish = /* @__PURE__ */ __name((error, value) => {
              if (done) return;
              done = true;
              clearTimeout(timer);
              unsubscribe?.();
              error ? reject(error) : resolve(value);
            }, "finish");
            const timer = setTimeout(() => finish(null, { cursor: latest, reset: false, collections: [], records: {} }), waitMillis);
            try {
              unsubscribe = observe(school, (snap) => {
                try {
                  const state = snap.exists ? snap.data() : null;
                  const event2 = project(state, cursor);
                  latest = (state?.epoch || "empty") + ":" + (state?.sequence || 0);
                  if (event2) finish(null, event2);
                } catch (error) {
                  finish(error);
                }
              }, (error) => finish(error));
              if (done) unsubscribe?.();
            } catch (error) {
              finish(error);
            }
          });
          return replayVersion === 1 ? await replay(school, cursor, event) : event;
        } finally {
          waiting--;
          const count = (perSchool.get(school) || 1) - 1;
          if (count) perSchool.set(school, count);
          else perSchool.delete(school);
        }
      }, project };
    }
    __name(createSchoolChangeFeed, "createSchoolChangeFeed");
    module.exports = { createSchoolChangeFeed };
  }
});

// ../functions/managed-device-registry.js
var require_managed_device_registry = __commonJS({
  "../functions/managed-device-registry.js"(exports, module) {
    "use strict";
    var { randomBytes: randomBytes2, randomUUID, createHash, timingSafeEqual } = require_node_crypto();
    var DAY = 864e5;
    var MAX_ACTIVE = 5;
    var MAX_RECENT = 100;
    var digest = /* @__PURE__ */ __name((value) => createHash("sha256").update(value).digest("hex"), "digest");
    function deny(status, code) {
      const error = new Error(code);
      error.status = status;
      error.code = code;
      throw error;
    }
    __name(deny, "deny");
    function generateDeviceCredential() {
      return randomBytes2(32).toString("base64url");
    }
    __name(generateDeviceCredential, "generateDeviceCredential");
    var FILTER_BYTES = 16384;
    function filterPositions(value) {
      const bytes = createHash("sha256").update(value).digest();
      return Array.from({ length: 7 }, (_, n) => bytes.readUInt32BE(n * 4) % (FILTER_BYTES * 8));
    }
    __name(filterPositions, "filterPositions");
    function filterHas(encoded, value) {
      if (!encoded) return false;
      const bytes = Buffer.from(encoded, "base64");
      if (bytes.length !== FILTER_BYTES) deny(503, "DEVICE_REVOCATION_FILTER_INVALID");
      return filterPositions(value).every((n) => (bytes[n >> 3] & 1 << (n & 7)) !== 0);
    }
    __name(filterHas, "filterHas");
    function filterAdd(encoded, value) {
      const bytes = encoded ? Buffer.from(encoded, "base64") : Buffer.alloc(FILTER_BYTES);
      if (bytes.length !== FILTER_BYTES) deny(503, "DEVICE_REVOCATION_FILTER_INVALID");
      for (const n of filterPositions(value)) bytes[n >> 3] |= 1 << (n & 7);
      return bytes.toString("base64");
    }
    __name(filterAdd, "filterAdd");
    function createManagedDeviceRegistry({ store, schoolId: schoolId2, now = Date.now, requireFreshAuthentication = false }) {
      if (!/^vs-[a-f0-9]{32}$/.test(schoolId2) || !store?.transaction) throw new Error("Invalid registry configuration");
      function actor(auth) {
        if (auth?.schoolId !== schoolId2 || auth.role !== "school_admin" || typeof auth.uid !== "string" || !auth.uid) deny(403, "DEVICE_ADMIN_REQUIRED");
      }
      __name(actor, "actor");
      function device(value) {
        if (typeof value !== "string" || !/^[A-Za-z0-9_-]{32,128}$/.test(value)) deny(400, "INVALID_DEVICE_ID");
        return digest(value);
      }
      __name(device, "device");
      function secret(value) {
        if (typeof value !== "string" || !/^[A-Za-z0-9_-]{43}$/.test(value)) deny(400, "INVALID_DEVICE_CREDENTIAL");
        return digest(schoolId2 + "\n" + value);
      }
      __name(secret, "secret");
      function prune(state, t) {
        if (state.schoolId !== schoolId2 || state.schemaVersion !== 1 || !state.devices || Array.isArray(state.devices)) deny(403, "FOREIGN_DEVICE_REGISTRY");
        const devices = {};
        for (const [id, row] of Object.entries(state.devices)) {
          if (row.schoolId !== schoolId2 || row.deviceIdentity !== id || !["active", "revoked", "blocked"].includes(row.status)) deny(403, "FOREIGN_DEVICE_REGISTRY");
          if (row.status === "active" || row.status === "blocked" || row.revokedAt > t - DAY) devices[id] = { ...row };
        }
        const next = { ...state, devices };
        for (const [credential, id] of Object.entries(state.revokedCredentials || {})) {
          next.revokedCredentialFilter = filterAdd(next.revokedCredentialFilter, credential);
          next.revokedDeviceFilter = filterAdd(next.revokedDeviceFilter, id);
        }
        delete next.revokedCredentials;
        return next;
      }
      __name(prune, "prune");
      function equal(a, b2) {
        return typeof a === "string" && /^[a-f0-9]{64}$/.test(a) && timingSafeEqual(Buffer.from(a, "hex"), Buffer.from(b2, "hex"));
      }
      __name(equal, "equal");
      function valid(state, id, credential) {
        const row = state.devices[id];
        if (!row || row.status !== "active" || !equal(row.credentialHash, credential)) deny(401, "DEVICE_AUTHORIZATION_REJECTED");
        return row;
      }
      __name(valid, "valid");
      function connectionMetadata(value, t) {
        return value === "WiFi" || value === "LAN" ? { connectionType: value, connectionSeenAt: t } : {};
      }
      __name(connectionMetadata, "connectionMetadata");
      function safe(row, t) {
        return {
          deviceIdentity: row.deviceIdentity,
          name: row.name,
          os: row.os,
          type: row.type,
          status: row.status,
          generationHash: digest(row.credentialHash + "\n" + row.authorizedAt),
          authorizedAt: row.authorizedAt,
          lastSeenAt: row.lastSeenAt,
          connectionType: row.connectionType || "Unknown",
          connectionSeenAt: row.connectionSeenAt || null,
          ...row.status === "revoked" ? { revokedAt: row.revokedAt } : {},
          ...row.status === "blocked" ? { blockedAt: row.blockedAt } : {},
          // Absence of a recent heartbeat is not proof that the PC is offline.
          activity: row.status === "active" ? t >= row.lastSeenAt && t - row.lastSeenAt <= 12e4 ? "recently_seen" : "unknown" : row.status
        };
      }
      __name(safe, "safe");
      async function transact(work) {
        const t = now();
        if (!Number.isSafeInteger(t) || t < 0) throw new Error("Invalid server clock");
        return store.transaction(schoolId2, async (existing) => work(prune(existing || { schemaVersion: 1, schoolId: schoolId2, devices: {} }, t), t));
      }
      __name(transact, "transact");
      function audit(auth, id, event, t) {
        return { eventId: randomUUID(), schoolId: schoolId2, deviceIdentity: id, actorHash: digest(auth.uid), event, at: t };
      }
      __name(audit, "audit");
      return {
        async register(auth, input, { existingSessionEnrollment = false } = {}) {
          actor(auth);
          const id = device(input.deviceId), credential = secret(input.credential);
          const name = String(input.name || "Windows PC").trim(), os = String(input.os || "Windows").trim();
          if (!name || name.length > 100 || os.length > 80 || /[\x00-\x1f]/.test(name + os)) deny(400, "INVALID_DEVICE_METADATA");
          return transact((state, t) => {
            const old = state.devices[id];
            if (old?.status === "blocked") deny(403, "DEVICE_BLOCKED");
            if (old?.status === "active") {
              if (!equal(old.credentialHash, credential)) deny(409, "DEVICE_CREDENTIAL_CONFLICT");
              if (existingSessionEnrollment) {
                if (t - old.lastSeenAt >= 6e4) old.lastSeenAt = t;
                if (input.name !== void 0) old.name = name;
                if (input.os !== void 0) old.os = os;
              }
              Object.assign(old, connectionMetadata(input.connectionType, t));
              return { state, result: { ...safe(old, t), duplicate: true } };
            }
            if (existingSessionEnrollment && (old || filterHas(state.revokedDeviceFilter, id))) deny(401, "DEVICE_AUTHORIZATION_REJECTED");
            if (requireFreshAuthentication && !existingSessionEnrollment && (!Number.isSafeInteger(auth.authenticatedAt) || auth.authenticatedAt > t || t - auth.authenticatedAt > 3e5 || old?.status === "revoked" && auth.authenticatedAt <= old.revokedAt)) deny(401, "DEVICE_FRESH_LOGIN_REQUIRED");
            if (filterHas(state.revokedCredentialFilter, credential) || old && equal(old.credentialHash, credential)) deny(401, "REAUTHORIZATION_REQUIRES_NEW_CREDENTIAL");
            if (Object.values(state.devices).filter((r) => r.status === "active").length >= MAX_ACTIVE) deny(409, "DEVICE_LIMIT_REACHED");
            if (Object.values(state.devices).some((r) => equal(r.credentialHash, credential))) deny(409, "DEVICE_CREDENTIAL_REUSED");
            if (!old && Object.keys(state.devices).length >= MAX_RECENT) deny(429, "DEVICE_RECENT_HISTORY_LIMIT");
            const row = { schoolId: schoolId2, deviceIdentity: id, credentialHash: credential, name, os, type: "pc", status: "active", authorizedAt: t, lastSeenAt: t, ...connectionMetadata(input.connectionType, t) };
            state.devices[id] = row;
            return { state, audit: audit(auth, id, old || filterHas(state.revokedDeviceFilter, id) ? "reauthorized" : "registered", t), result: { ...safe(row, t), duplicate: false } };
          });
        },
        async verify({ deviceId, credential, connectionType }) {
          const id = device(deviceId), proof = secret(credential);
          return transact((state, t) => {
            const row = valid(state, id, proof);
            if (t - row.lastSeenAt >= 6e4) row.lastSeenAt = t;
            if (connectionType !== void 0 && connectionType !== row.connectionType)
              Object.assign(row, connectionMetadata(connectionType, t));
            return { state, result: safe(row, t) };
          });
        },
        async revoke(auth, { currentDeviceId, currentCredential, targetDeviceId, targetDeviceIdentity }) {
          actor(auth);
          if (targetDeviceId !== void 0 === (targetDeviceIdentity !== void 0)) deny(400, "INVALID_DEVICE_TARGET");
          if (targetDeviceIdentity !== void 0 && !/^[a-f0-9]{64}$/.test(targetDeviceIdentity)) deny(400, "INVALID_DEVICE_TARGET");
          const current = device(currentDeviceId), target = targetDeviceIdentity || device(targetDeviceId), proof = secret(currentCredential);
          if (current === target) deny(409, "CURRENT_DEVICE_PROTECTED");
          return transact((state, t) => {
            valid(state, current, proof);
            const row = state.devices[target];
            if (!row) deny(404, "DEVICE_NOT_FOUND");
            if (row.status === "revoked") return { state, result: { ...safe(row, t), duplicate: true } };
            state.revokedCredentialFilter = filterAdd(state.revokedCredentialFilter, row.credentialHash);
            state.revokedDeviceFilter = filterAdd(state.revokedDeviceFilter, target);
            row.status = "revoked";
            row.revokedAt = t;
            return { state, audit: audit(auth, target, "revoked", t), result: { ...safe(row, t), duplicate: false } };
          });
        },
        async block(auth, { currentDeviceId, currentCredential, targetDeviceId, targetDeviceIdentity }) {
          actor(auth);
          if (targetDeviceId !== void 0 === (targetDeviceIdentity !== void 0)) deny(400, "INVALID_DEVICE_TARGET");
          if (targetDeviceIdentity !== void 0 && !/^[a-f0-9]{64}$/.test(targetDeviceIdentity)) deny(400, "INVALID_DEVICE_TARGET");
          const current = device(currentDeviceId), target = targetDeviceIdentity || device(targetDeviceId), proof = secret(currentCredential);
          if (current === target) deny(409, "CURRENT_DEVICE_PROTECTED");
          return transact((state, t) => {
            valid(state, current, proof);
            const row = state.devices[target];
            if (!row) deny(404, "DEVICE_NOT_FOUND");
            if (row.status === "blocked") return { state, result: { ...safe(row, t), duplicate: true } };
            state.revokedCredentialFilter = filterAdd(state.revokedCredentialFilter, row.credentialHash);
            state.revokedDeviceFilter = filterAdd(state.revokedDeviceFilter, target);
            row.status = "blocked";
            row.blockedAt = t;
            return { state, audit: audit(auth, target, "blocked", t), result: { ...safe(row, t), duplicate: false } };
          });
        },
        async unblock(auth, { currentDeviceId, currentCredential, targetDeviceId, targetDeviceIdentity }) {
          actor(auth);
          if (targetDeviceId !== void 0 === (targetDeviceIdentity !== void 0)) deny(400, "INVALID_DEVICE_TARGET");
          if (targetDeviceIdentity !== void 0 && !/^[a-f0-9]{64}$/.test(targetDeviceIdentity)) deny(400, "INVALID_DEVICE_TARGET");
          const current = device(currentDeviceId), target = targetDeviceIdentity || device(targetDeviceId), proof = secret(currentCredential);
          if (current === target) deny(409, "CURRENT_DEVICE_PROTECTED");
          return transact((state, t) => {
            valid(state, current, proof);
            const row = state.devices[target];
            if (!row) deny(404, "DEVICE_NOT_FOUND");
            if (row.status !== "blocked") return { state, result: { ...safe(row, t), duplicate: true } };
            row.status = "revoked";
            row.revokedAt = t;
            return { state, audit: audit(auth, target, "unblocked", t), result: { ...safe(row, t), duplicate: false } };
          });
        },
        async list(auth) {
          actor(auth);
          return transact((state, t) => ({ state, result: Object.values(state.devices).map((row) => safe(row, t)) }));
        }
      };
    }
    __name(createManagedDeviceRegistry, "createManagedDeviceRegistry");
    function firestoreManagedDeviceStore(db) {
      return { transaction(schoolId2, work) {
        if (!/^vs-[a-f0-9]{32}$/.test(schoolId2)) throw new Error("Invalid school");
        const ref = db.doc("managed_pc_registries/" + schoolId2);
        return db.runTransaction(async (tx) => {
          const snapshot = await tx.get(ref), change = await work(snapshot.exists ? snapshot.data() : null);
          tx.set(ref, change.state);
          if (change.audit) tx.create(ref.collection("audit").doc(change.audit.eventId), change.audit);
          return change.result;
        });
      } };
    }
    __name(firestoreManagedDeviceStore, "firestoreManagedDeviceStore");
    module.exports = { createManagedDeviceRegistry, firestoreManagedDeviceStore, generateDeviceCredential };
  }
});

// ../functions/managed-device-access.js
var require_managed_device_access = __commonJS({
  "../functions/managed-device-access.js"(exports, module) {
    "use strict";
    var { createPrivateKey, createPublicKey, sign, verify } = require_node_crypto();
    var { createManagedDeviceRegistry } = require_managed_device_registry();
    var MAX_OFFLINE_MS = 15 * 60 * 1e3;
    var DAILY_OFFLINE_MS = 24 * 60 * 60 * 1e3;
    function reject(status, code) {
      const error = new Error(code);
      error.status = status;
      error.code = code;
      error.publicMessage = true;
      throw error;
    }
    __name(reject, "reject");
    function header(req, key) {
      const value = req?.headers?.[key];
      if (typeof value !== "string") reject(401, "DEVICE_PROOF_REQUIRED");
      return value;
    }
    __name(header, "header");
    function createManagedDeviceAccess({
      store,
      enforced = false,
      managementEnabled = false,
      enrollmentEnabled = false,
      authorizeRevoke,
      offlinePrivateKey,
      now = Date.now,
      offlineWindowMs = MAX_OFFLINE_MS
    }) {
      if (![MAX_OFFLINE_MS, DAILY_OFFLINE_MS].includes(offlineWindowMs))
        throw new Error("Unsupported offline device lease interval");
      let key;
      if (enforced) {
        if (!offlinePrivateKey) throw new Error("Offline device signing key required for enforced rollout");
        key = typeof offlinePrivateKey === "string" || Buffer.isBuffer(offlinePrivateKey) ? createPrivateKey(offlinePrivateKey) : offlinePrivateKey;
        if (key.type !== "private" || key.asymmetricKeyType !== "ed25519") throw new Error("Ed25519 offline device key required");
      }
      function context(identity, body) {
        if (!/^vs-[a-f0-9]{32}$/.test(identity?.schoolId) || typeof identity.uid !== "string" || !identity.uid) reject(403, "DEVICE_VERIFIED_IDENTITY_REQUIRED");
        if (body.schoolId !== void 0 && body.schoolId !== identity.schoolId) reject(403, "DEVICE_SCHOOL_MISMATCH");
        return { ...identity, role: "school_admin" };
      }
      __name(context, "context");
      function lease(auth, device, entitlement) {
        const issuedAt = now(), expiresAt = Math.min(Number(entitlement.expiresAt), issuedAt + offlineWindowMs);
        if (entitlement.allowed !== true || !Number.isSafeInteger(expiresAt) || expiresAt <= issuedAt) reject(403, "DEVICE_ENTITLEMENT_EXPIRED");
        const data = { version: 1, purpose: "vidya-pc-offline", schoolId: auth.schoolId, uid: auth.uid, deviceIdentity: device.deviceIdentity, generationHash: device.generationHash, issuedAt, expiresAt };
        const payload = Buffer.from(JSON.stringify(data)).toString("base64url");
        return { offlineLease: payload + "." + sign(null, Buffer.from(payload), key).toString("base64url"), offlineExpiresAt: expiresAt, device };
      }
      __name(lease, "lease");
      async function enrollSession(req, body, identity, entitlement) {
        if (!enrollmentEnabled || enforced || managementEnabled) return;
        const auth = context(identity, body);
        if (!Number.isSafeInteger(auth.authenticatedAt) || auth.authenticatedAt < 0 || auth.authenticatedAt > now()) reject(401, "DEVICE_FRESH_LOGIN_REQUIRED");
        if (entitlement?.allowed !== true || Number(entitlement.expiresAt) <= now()) reject(403, "DEVICE_ENTITLEMENT_EXPIRED");
        const registry = createManagedDeviceRegistry({ store, schoolId: auth.schoolId, now, requireFreshAuthentication: true });
        return registry.register(auth, {
          deviceId: header(req, "x-vidya-device-id"),
          credential: header(req, "x-vidya-device-credential"),
          name: body.deviceName,
          os: body.deviceOs,
          connectionType: body.connectionType
        }, { existingSessionEnrollment: true });
      }
      __name(enrollSession, "enrollSession");
      return { async themeDevices(req, identity) {
        const registry = createManagedDeviceRegistry({ store, schoolId: identity.schoolId, now });
        const device = await registry.verify({ deviceId: header(req, "x-vidya-device-id"), credential: header(req, "x-vidya-device-credential") });
        return { deviceId: device.deviceIdentity, devices: (await registry.list({ ...identity, role: "school_admin" })).filter((d) => d.status === "active" && d.os === "Windows").map((d) => d.deviceIdentity) };
      }, observeSession: enrollSession, async observePresence(req, presence) {
        if (!enrollmentEnabled || enforced || managementEnabled) return;
        try {
          if (!/^vs-[a-f0-9]{32}$/.test(presence?.schoolId) || typeof presence.uid !== "string") return;
          const registry = createManagedDeviceRegistry({ store, schoolId: presence.schoolId, now });
          await registry.verify({ deviceId: header(req, "x-vidya-device-id"), credential: header(req, "x-vidya-device-credential") });
        } catch {
        }
      }, async authorize({ req, body, identity, entitlement }) {
        const action = body?.action;
        if (action === "managed/mobile" || typeof action !== "string" || !action.startsWith("managed/")) return { handled: false, mode: "non_pc" };
        const auth = context(identity, body), isDeviceAction = action.startsWith("managed/device/");
        if (!enforced && !managementEnabled && (!enrollmentEnabled || !isDeviceAction)) {
          if (isDeviceAction) reject(503, "DEVICE_ROLLOUT_DISABLED");
          return { handled: false, mode: "legacy_unenforced", deviceEnforced: false };
        }
        if (entitlement?.allowed !== true || Number(entitlement.expiresAt) <= now()) reject(403, "DEVICE_ENTITLEMENT_EXPIRED");
        const enrollmentOnly = !enforced && !managementEnabled;
        if (enrollmentOnly && action === "managed/device/register" && body.deviceManagementProtocol !== 2) reject(503, "DEVICE_ROLLOUT_DISABLED");
        if (enrollmentOnly && ["managed/device/revoke", "managed/device/block", "managed/device/unblock"].includes(action)) reject(503, "DEVICE_ENFORCEMENT_REQUIRED");
        const mode = enforced ? "enforced" : enrollmentOnly ? "enrollment" : "managed";
        const access = /* @__PURE__ */ __name((device2) => enforced ? { deviceEnforced: true, ...lease(auth, device2, entitlement) } : { deviceManaged: true, deviceEnforced: false, ...enrollmentOnly ? { deviceEnrollmentOnly: true } : {}, device: device2 }, "access");
        const proof = { deviceId: header(req, "x-vidya-device-id"), credential: header(req, "x-vidya-device-credential") };
        const registry = createManagedDeviceRegistry({ store, schoolId: auth.schoolId, now, requireFreshAuthentication: true });
        if (action === "managed/device/register") {
          const device2 = await registry.register(auth, { ...proof, name: body.deviceName, os: body.deviceOs, connectionType: body.connectionType });
          return { handled: true, mode, result: { success: true, schoolId: auth.schoolId, ...access(device2) } };
        }
        const device = enrollmentOnly && action === "managed/device/list" ? await enrollSession(req, body, identity, entitlement) : await registry.verify({ ...proof, connectionType: body.connectionType });
        if (action === "managed/device/check") return { handled: true, mode, result: { success: true, schoolId: auth.schoolId, ...access(device) } };
        if (action === "managed/device/list") return { handled: true, mode, result: { success: true, schoolId: auth.schoolId, serverTime: now(), deviceLimit: 5, canRevoke: !enrollmentOnly, recentActivityWindowMs: 12e4, devices: (await registry.list(auth)).map((row) => ({ ...row, current: row.deviceIdentity === device.deviceIdentity })) } };
        if (action === "managed/device/revoke") {
          if (authorizeRevoke) await authorizeRevoke(auth, body);
          const target = await registry.revoke(auth, { currentDeviceId: proof.deviceId, currentCredential: proof.credential, targetDeviceIdentity: body.targetDeviceIdentity });
          return { handled: true, mode, result: { success: true, schoolId: auth.schoolId, device: target } };
        }
        if (action === "managed/device/block") {
          if (authorizeRevoke) await authorizeRevoke(auth, body);
          const target = await registry.block(auth, { currentDeviceId: proof.deviceId, currentCredential: proof.credential, targetDeviceIdentity: body.targetDeviceIdentity });
          return { handled: true, mode, result: { success: true, schoolId: auth.schoolId, device: target } };
        }
        if (action === "managed/device/unblock") {
          if (authorizeRevoke) await authorizeRevoke(auth, body);
          const target = await registry.unblock(auth, { currentDeviceId: proof.deviceId, currentCredential: proof.credential, targetDeviceIdentity: body.targetDeviceIdentity });
          return { handled: true, mode, result: { success: true, schoolId: auth.schoolId, device: target } };
        }
        if (isDeviceAction) reject(400, "UNKNOWN_DEVICE_ACTION");
        if (action === "managed/session") return { handled: false, mode, ...access(device) };
        return { handled: false, mode, deviceManaged: managementEnabled, deviceEnforced: enforced, device };
      } };
    }
    __name(createManagedDeviceAccess, "createManagedDeviceAccess");
    function verifyOfflineDeviceLease(token, { publicKey, schoolId: schoolId2, uid, deviceIdentity, generationHash, now = Date.now, maxOfflineMs = MAX_OFFLINE_MS }) {
      if (![MAX_OFFLINE_MS, DAILY_OFFLINE_MS].includes(maxOfflineMs)) reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      if (typeof token !== "string" || token.length > 4096) reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      const parts = token.split(".");
      if (parts.length !== 2 || !/^[A-Za-z0-9_-]+$/.test(parts[0]) || !/^[A-Za-z0-9_-]{86}$/.test(parts[1])) reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      try {
        const key = typeof publicKey === "string" || Buffer.isBuffer(publicKey) ? createPublicKey(publicKey) : publicKey;
        if (key?.asymmetricKeyType !== "ed25519" || !verify(null, Buffer.from(parts[0]), key, Buffer.from(parts[1], "base64url"))) reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      } catch {
        reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      }
      let payload;
      try {
        payload = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
      } catch {
        reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      }
      const t = now();
      if (!Number.isSafeInteger(t) || t < 0) reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      if (payload.version !== 1 || payload.purpose !== "vidya-pc-offline" || payload.schoolId !== schoolId2 || payload.uid !== uid || payload.deviceIdentity !== deviceIdentity || payload.generationHash !== generationHash || !Number.isSafeInteger(payload.issuedAt) || !Number.isSafeInteger(payload.expiresAt) || payload.issuedAt > t || payload.expiresAt <= t || payload.expiresAt <= payload.issuedAt || payload.expiresAt - payload.issuedAt > maxOfflineMs) reject(401, "INVALID_OFFLINE_DEVICE_LEASE");
      return payload;
    }
    __name(verifyOfflineDeviceLease, "verifyOfflineDeviceLease");
    module.exports = { createManagedDeviceAccess, verifyOfflineDeviceLease, MAX_OFFLINE_MS, DAILY_OFFLINE_MS };
  }
});

// ../functions/managed-card-issue-authority.js
var require_managed_card_issue_authority = __commonJS({
  "../functions/managed-card-issue-authority.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var digest = /* @__PURE__ */ __name((text) => createHash("sha256").update(text).digest("hex"), "digest");
    var IDENT = /^[A-Za-z0-9_-]{1,120}$/;
    var OP = /^[A-Za-z0-9_-]{16,100}$/;
    function deny(status, message) {
      const e = new Error(message);
      e.status = status;
      e.publicMessage = true;
      throw e;
    }
    __name(deny, "deny");
    function validInput(request) {
      if (!request || !["issue", "reissue", "revoke", "status", "verify"].includes(request.operation) || !["student", "teacher", "office_staff", "other_staff"].includes(request.role) || !IDENT.test(request.personId || "") || request.schoolId !== void 0 && !/^vs-[a-f0-9]{32}$/.test(request.schoolId)) {
        deny(400, "Invalid school card identity");
      }
      if (["issue", "reissue", "revoke"].includes(request.operation) && !OP.test(request.operationId || "")) {
        deny(400, "An idempotent card operation ID is required");
      }
      if (request.operation === "revoke" || request.operation === "reissue" || request.operation === "verify") {
        if (!/^[a-f0-9]{64}$/.test(request.cardIssueId || "")) deny(400, "Exact card issue ID required");
      }
      if (["issue", "reissue"].includes(request.operation)) {
        if (!Number.isSafeInteger(request.expiresAt)) deny(400, "Card expiration required");
      }
      if (request.operation === "verify" && !/^[a-f0-9]{64}$/.test(request.qrHash || "")) {
        deny(400, "QR fingerprint required");
      }
    }
    __name(validInput, "validInput");
    function createManagedCardIssueAuthority({ db, now = Date.now }) {
      return /* @__PURE__ */ __name(async function cardIssue({ request, identity, readPerson }) {
        validInput(request);
        const schoolId2 = identity?.schoolId, actor = identity?.uid;
        if (!/^vs-[a-f0-9]{32}$/.test(schoolId2 || "") || !actor || request.schoolId !== void 0 && request.schoolId !== schoolId2) {
          deny(403, "Verified same-school administrator required");
        }
        const role = request.role, personId = request.personId;
        const key = digest(JSON.stringify([schoolId2, role, personId]));
        const registry = db.doc("school_card_issue_registry/" + key);
        const publicEntry = /* @__PURE__ */ __name((data) => ({
          success: true,
          schoolId: schoolId2,
          role,
          personId,
          currentIssueId: data?.currentIssueId || null,
          state: data?.state || "not_issued",
          expiresAt: data?.expiresAt || null,
          version: data?.version || 0
        }), "publicEntry");
        if (request.operation === "status" || request.operation === "verify") {
          const snapshot = await registry.get(), data = snapshot.exists ? snapshot.data() : null;
          if (data && (data.schoolId !== schoolId2 || data.personId !== personId || data.role !== role)) {
            deny(403, "Card registry belongs to a different identity");
          }
          if (request.operation === "status") return publicEntry(data);
          const valid = !!data && data.state === "active" && data.currentIssueId === request.cardIssueId && data.qrHash === request.qrHash && data.expiresAt > now();
          return { ...publicEntry(data), valid, reason: valid ? "active" : "not_authorized" };
        }
        let qrHash = null;
        if (request.operation !== "revoke") {
          if (typeof readPerson !== "function") deny(503, "Card identity verification unavailable");
          const person = await readPerson(schoolId2, role, personId);
          if (!person || person.schoolId !== schoolId2 || person._syncDeleted === true || person.deleted === true || person.active === false || typeof person.mobileLinkToken !== "string" || person.mobileLinkToken.length < 20) {
            deny(409, "Sync a verified school person and QR before issuing a card");
          }
          qrHash = digest(role + "/" + (person.mobileStableId || personId) + "/" + person.mobileLinkToken);
        }
        const operationId = request.operationId;
        const commandHash = digest(JSON.stringify([
          request.operation,
          schoolId2,
          role,
          personId,
          request.cardIssueId || null,
          request.expiresAt || null,
          operationId
        ]));
        const opKey = digest(JSON.stringify([schoolId2, operationId]));
        const event = db.doc("school_card_issue_events/" + opKey);
        return db.runTransaction(async (tx) => {
          const [existing, prior] = await Promise.all([tx.get(registry), tx.get(event)]);
          if (prior.exists) {
            const row = prior.data();
            if (row.schoolId !== schoolId2 || row.actor !== actor || row.commandHash !== commandHash) {
              deny(409, "Card operation replay does not match original command");
            }
            return row.result;
          }
          const prev = existing.exists ? existing.data() : null;
          if (prev && (prev.schoolId !== schoolId2 || prev.role !== role || prev.personId !== personId)) {
            deny(403, "Foreign school card registry");
          }
          const when = now();
          let result;
          let updated;
          if (request.operation === "revoke") {
            if (!prev || prev.state !== "active" || prev.currentIssueId !== request.cardIssueId) {
              deny(409, "Card was changed or already revoked");
            }
            updated = {
              ...prev,
              state: "revoked",
              revokedAt: when,
              updatedAt: when,
              version: prev.version + 1,
              updatedBy: actor
            };
            result = { ...publicEntry(updated), revoked: true };
          } else {
            if (request.expiresAt <= when + 6e4 || request.expiresAt > when + 2 * 365 * 864e5) {
              deny(400, "Card expiry must be in the next two years");
            }
            if (request.operation === "issue" && prev) deny(409, "Existing card identity requires reissue");
            if (request.operation === "reissue" && (!prev || prev.currentIssueId !== request.cardIssueId)) {
              deny(409, "Previous card issue changed; explicit review required");
            }
            const currentIssueId = digest(JSON.stringify([schoolId2, role, personId, operationId]));
            updated = {
              schoolId: schoolId2,
              role,
              personId,
              currentIssueId,
              qrHash,
              state: "active",
              issuedAt: when,
              expiresAt: request.expiresAt,
              version: (prev?.version || 0) + 1,
              updatedAt: when,
              updatedBy: actor,
              ...prev ? { previousIssueId: prev.currentIssueId } : {}
            };
            result = { ...publicEntry(updated), issued: true };
          }
          tx.set(registry, updated);
          tx.create(event, {
            schoolId: schoolId2,
            actor,
            commandHash,
            at: when,
            operationId,
            action: request.operation,
            result
          });
          return result;
        });
      }, "cardIssue");
    }
    __name(createManagedCardIssueAuthority, "createManagedCardIssueAuthority");
    module.exports = { createManagedCardIssueAuthority };
  }
});

// ../functions/student-import-plan.js
var require_student_import_plan = __commonJS({
  "../functions/student-import-plan.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var MAX_ROWS = 1e3;
    var FIELDS = /* @__PURE__ */ new Set(["schoolId", "studentId", "name", "class", "section", "rollNo", "expectedRevision"]);
    var dangerous = /* @__PURE__ */ new Set(["__proto__", "prototype", "constructor"]);
    function plain(value) {
      return value !== null && typeof value === "object" && !Array.isArray(value) && [Object.prototype, null].includes(Object.getPrototypeOf(value));
    }
    __name(plain, "plain");
    function canonical(value) {
      if (Array.isArray(value)) return "[" + value.map(canonical).join(",") + "]";
      if (plain(value)) return "{" + Object.keys(value).sort().map((k) => JSON.stringify(k) + ":" + canonical(value[k])).join(",") + "}";
      return JSON.stringify(value);
    }
    __name(canonical, "canonical");
    function digest(value) {
      return createHash("sha256").update(canonical(value)).digest("hex");
    }
    __name(digest, "digest");
    function text(v, max) {
      return typeof v === "string" && v.trim().length > 0 && v.length <= max && !/[\u0000-\u001f\u007f]/.test(v);
    }
    __name(text, "text");
    function roll(v) {
      return typeof v === "number" && Number.isSafeInteger(v) && v >= 0 ? String(v) : v;
    }
    __name(roll, "roll");
    function section(v) {
      return typeof v === "string" && v.length <= 100 && !/[\u0000-\u001f\u007f]/.test(v);
    }
    __name(section, "section");
    function id(v) {
      return text(v, 200) && v === v.trim() && !/[\/\\]/.test(v) && !dangerous.has(v) && ![".", ".."].includes(v);
    }
    __name(id, "id");
    function planStudentImport({ schoolId: schoolId2, rows, currentRecords } = {}) {
      if (!id(schoolId2)) throw new TypeError("Explicit school identity required");
      if (!Array.isArray(rows) || rows.length < 1 || rows.length > MAX_ROWS) throw new TypeError("Import requires 1\u20131000 rows");
      if (!Array.isArray(currentRecords) || currentRecords.length > 1e5) throw new TypeError("Bounded authoritative snapshot required");
      const existing = /* @__PURE__ */ new Map(), slots = /* @__PURE__ */ new Map(), warnings = [];
      for (const original of currentRecords) {
        if (!plain(original) || Object.keys(original).some((k) => dangerous.has(k)) || original.schoolId !== schoolId2 || !id(original.studentId) || !text(original.revision, 200)) throw new TypeError("Invalid or foreign authoritative snapshot");
        const r = { ...original, section: original.section ?? "", rollNo: roll(original.rollNo) };
        if (existing.has(r.studentId)) throw new TypeError("Duplicate authoritative student ID");
        existing.set(r.studentId, r);
        if (r.deleted === true) continue;
        if (!text(r.class, 100) || !section(r.section) || !text(r.rollNo, 40)) {
          warnings.push({ code: "LEGACY_SLOT_UNMEASURED", studentId: r.studentId });
          continue;
        }
        const slot = canonical([r.class.trim(), r.section.trim(), r.rollNo.trim()]);
        if (!slots.has(slot)) slots.set(slot, /* @__PURE__ */ new Set());
        slots.get(slot).add(r.studentId);
      }
      const errors = [], operations = [], seen = /* @__PURE__ */ new Set(), inputSlots = /* @__PURE__ */ new Set();
      rows.forEach((raw, index) => {
        const r = plain(raw) ? { ...raw, section: raw.section ?? "", rollNo: roll(raw.rollNo) } : raw;
        const issue = /* @__PURE__ */ __name((code) => errors.push({ row: index + 1, code }), "issue");
        if (!plain(r)) {
          issue("INVALID_ROW");
          return;
        }
        const keys = Object.keys(r);
        if (keys.some((k) => dangerous.has(k))) {
          issue("UNSAFE_KEY");
          return;
        }
        if (keys.some((k) => !FIELDS.has(k))) {
          issue("UNSUPPORTED_FIELD");
          return;
        }
        if (r.schoolId !== schoolId2) {
          issue("FOREIGN_SCHOOL");
          return;
        }
        if (!id(r.studentId) || !text(r.name, 300) || !text(r.class, 100) || !section(r.section) || !text(r.rollNo, 40)) {
          issue("INVALID_STUDENT_FIELDS");
          return;
        }
        if (seen.has(r.studentId)) {
          issue("DUPLICATE_STUDENT_ID");
          return;
        }
        seen.add(r.studentId);
        const record = { schoolId: schoolId2, studentId: r.studentId, name: r.name.trim(), class: r.class.trim(), section: r.section.trim(), rollNo: r.rollNo.trim() };
        const slot = canonical([record.class, record.section, record.rollNo]);
        if (inputSlots.has(slot)) {
          issue("DUPLICATE_CLASS_ROLL");
          return;
        }
        inputSlots.add(slot);
        if (slots.has(slot) && (slots.get(slot).size > 1 || !slots.get(slot).has(r.studentId))) {
          issue("EXISTING_CLASS_ROLL");
          return;
        }
        const prior = existing.get(r.studentId), expected = r.expectedRevision;
        if (prior?.deleted === true) {
          issue("TOMBSTONE_REQUIRES_RESTORE");
          return;
        }
        if (prior ? expected !== prior.revision : expected !== null) {
          issue("REVISION_CONFLICT");
          return;
        }
        if (prior && ["name", "class", "section", "rollNo"].every((k) => prior[k] === record[k])) return;
        const operation = { protocol: "student-import-preview-v1", schoolId: schoolId2, studentId: r.studentId, kind: prior ? "update" : "create", expectedRevision: prior ? prior.revision : null, record };
        operations.push({ ...operation, operationId: digest(operation) });
      });
      operations.sort((a, b2) => a.studentId.localeCompare(b2.studentId, "en"));
      const proposed = errors.length ? [] : operations;
      return { previewOnly: true, committable: false, valid: errors.length === 0, schoolId: schoolId2, rowCount: rows.length, errors, warnings, uniquenessScope: warnings.length ? "partial-legacy" : "measured-active-slots", operations: proposed, planId: digest({ protocol: "student-import-preview-v1", schoolId: schoolId2, operations: proposed, errors }) };
    }
    __name(planStudentImport, "planStudentImport");
    module.exports = { planStudentImport, MAX_ROWS, canonicalHash: digest };
  }
});

// ../functions/attendance-queue.js
var require_attendance_queue = __commonJS({
  "../functions/attendance-queue.js"(exports, module) {
    "use strict";
    var { isQuota } = require_provider_pressure();
    var { createHash, randomUUID } = require_node_crypto();
    var digest = /* @__PURE__ */ __name((s) => createHash("sha256").update(s).digest("hex"), "digest");
    async function boundedResults(rows, visit, limit = 4) {
      const results = new Array(rows.length);
      let next = 0;
      await Promise.all(Array.from({ length: Math.min(limit, rows.length) }, async () => {
        while (next < rows.length) {
          const index = next++;
          try {
            results[index] = { status: "fulfilled", value: await visit(rows[index]) };
          } catch (reason) {
            results[index] = { status: "rejected", reason };
          }
        }
      }));
      return results;
    }
    __name(boundedResults, "boundedResults");
    function createAttendanceQueue({ store, deliver, now = Date.now, batchSize = 100, minBatchSize = 25, maxBatchSize = 200, deliveryBatchSize = 25, random = Math.random, targetBatchMillis = 2e3, maxConcurrency = 2, retryAtForSchool = /* @__PURE__ */ __name(() => 0, "retryAtForSchool"), completionReceipt = null, onCompleted = null }) {
      if (typeof retryAtForSchool !== "function" || !Number.isInteger(minBatchSize) || !Number.isInteger(maxBatchSize) || minBatchSize < 1 || maxBatchSize > 200 || minBatchSize > maxBatchSize || !Number.isInteger(batchSize) || batchSize < minBatchSize || batchSize > maxBatchSize || !Number.isInteger(deliveryBatchSize) || deliveryBatchSize < 1 || deliveryBatchSize > 25 || !Number.isFinite(targetBatchMillis) || targetBatchMillis <= 0 || typeof random !== "function" || !Number.isInteger(maxConcurrency) || maxConcurrency < 1 || maxConcurrency > 2) throw new Error("Invalid bounded attendance batch configuration");
      let draining = false, currentBatchSize = batchSize, currentConcurrency = 1;
      const schoolCooldowns = /* @__PURE__ */ new Map();
      let lastSchool = null;
      const metrics = { accepted: 0, duplicates: 0, completed: 0, retried: 0, rejected: 0, batchSize: currentBatchSize, lastBatchMillis: 0, lastBatchFailures: 0, concurrency: currentConcurrency, lastPhaseTiming: null };
      async function enqueue({ schoolId: schoolId2, role, personId, day, mode, payload, classAdmission }) {
        if (!/^vs-[a-f0-9]{32}$/.test(schoolId2) || !["student", "teacher", "office_staff", "other_staff"].includes(role) || !["entry", "exit", "class"].includes(mode) || !/^\d{4}-\d{2}-\d{2}$/.test(day) || typeof personId !== "string" || !personId || personId.length > 200) throw new Error("Invalid attendance operation");
        const operationId = digest(JSON.stringify([schoolId2, role, personId, day, mode]));
        if (mode === "class" && (!classAdmission || role !== "teacher" || personId !== "class:" + classAdmission.classId || classAdmission.operationId !== operationId || classAdmission.schoolId !== schoolId2 || classAdmission.day !== day || !/^(?:[1-9]|1[0-2])$/.test(classAdmission.classId) || !/^[a-f0-9]{64}$/.test(classAdmission.submissionHash) || typeof classAdmission.actorPersonId !== "string" || typeof classAdmission.actorDocumentId !== "string" || !Number.isInteger(classAdmission.rosterCount) || classAdmission.rosterCount < 1 || classAdmission.rosterCount > 500))
          throw Object.assign(Error("Invalid class attendance operation"), { status: 400 });
        const row = {
          operationId,
          schoolId: schoolId2,
          day,
          mode,
          payload,
          state: "pending",
          attempts: 0,
          createdAt: now(),
          nextAttemptAt: now(),
          ...mode === "class" ? {
            classId: classAdmission.classId,
            actorPersonId: classAdmission.actorPersonId,
            actorDocumentId: classAdmission.actorDocumentId,
            submissionHash: classAdmission.submissionHash,
            rosterCount: classAdmission.rosterCount
          } : {}
        };
        const created = await store.create(operationId, row);
        if (mode === "class" && !created) {
          const prior = await store.get(operationId);
          if (!prior || prior.schoolId !== schoolId2 || prior.mode !== "class" || prior.classId !== row.classId || prior.actorPersonId !== row.actorPersonId || prior.actorDocumentId !== row.actorDocumentId || prior.submissionHash !== row.submissionHash || prior.rosterCount !== row.rosterCount)
            throw Object.assign(Error("Class already submitted; school review required"), { status: 409, code: "CLASS_ATTENDANCE_CONFLICT" });
        }
        if (created) metrics.accepted++;
        else metrics.duplicates++;
        return { accepted: true, operationId, duplicate: !created, message: created ? "Attendance accepted for processing." : "Attendance submission already accepted." };
      }
      __name(enqueue, "enqueue");
      async function drain() {
        if (draining) return { processed: 0, nextRetryAt: null };
        draining = true;
        let processed = 0, nextRetryAt = null, failures = 0;
        const started = now(), clock = performance.now();
        const phases = { queueReadMs: 0, claimMs: 0, scriptMs: 0, finishMs: 0, scriptBatches: 0 };
        try {
          let nextTurn = function() {
            for (let i = 0; i < work.length; i++) {
              const group = work[cursor++ % work.length];
              if (group.busy || group.blocked || group.offset >= group.rows.length) continue;
              const remaining = group.rows.slice(group.offset, group.offset + deliveryBatchSize);
              const classIndex = remaining.findIndex((row) => row.mode === "class");
              if (classIndex === 0 && performance.now() - clock > 35e3) {
                group.blocked = true;
                continue;
              }
              group.busy = true;
              const items = classIndex === 0 ? remaining.slice(0, 1) : classIndex > 0 ? remaining.slice(0, classIndex) : remaining;
              group.offset += items.length;
              lastSchool = group.school;
              return { group, items };
            }
            return null;
          };
          __name(nextTurn, "nextTurn");
          const queryStart = performance.now();
          const rows = await store.pending(currentBatchSize), groups = /* @__PURE__ */ new Map();
          phases.queueReadMs += Math.round(performance.now() - queryStart);
          for (const row of rows) {
            if (row.nextAttemptAt > now()) continue;
            const cooldown = schoolCooldowns.get(row.schoolId) || 0;
            if (cooldown > now()) {
              nextRetryAt = nextRetryAt === null ? cooldown : Math.min(nextRetryAt, cooldown);
              continue;
            }
            schoolCooldowns.delete(row.schoolId);
            if (!groups.has(row.schoolId)) groups.set(row.schoolId, []);
            groups.get(row.schoolId).push(row);
          }
          const processSchool = /* @__PURE__ */ __name(async ([school, candidates]) => {
            const providerDeadline = retryAtForSchool(school);
            if (Number.isSafeInteger(providerDeadline) && providerDeadline > now()) {
              nextRetryAt = nextRetryAt === null ? providerDeadline : Math.min(nextRetryAt, providerDeadline);
              return false;
            }
            for (let offset = 0; offset < candidates.length; offset += deliveryBatchSize) {
              const claimStart = performance.now();
              const claims = await boundedResults(candidates.slice(offset, offset + deliveryBatchSize), async (row) => {
                const claim = randomUUID();
                return await store.claim(row.operationId, claim, now(), now() + 12e4) ? { ...row, claim } : null;
              });
              phases.claimMs += Math.round(performance.now() - claimStart);
              const claimFailure = claims.find((x) => x.status === "rejected");
              const items = claims.filter((x) => x.status === "fulfilled" && x.value !== null).map((x) => x.value);
              if (!items.length) {
                if (claimFailure) throw claimFailure.reason;
                continue;
              }
              let acknowledgements, deliveryError;
              const scriptStart = performance.now();
              try {
                acknowledgements = await deliver(school, items);
              } catch (error) {
                deliveryError = error;
                acknowledgements = [];
              } finally {
                phases.scriptMs += Math.round(performance.now() - scriptStart);
                phases.scriptBatches++;
              }
              const receipts = /* @__PURE__ */ new Map(), duplicates = /* @__PURE__ */ new Set(), claimed = new Set(items.map((i) => i.operationId));
              for (const ack of Array.isArray(acknowledgements) ? acknowledgements : []) {
                if (!ack || !claimed.has(ack.operationId)) continue;
                if (receipts.has(ack.operationId)) {
                  duplicates.add(ack.operationId);
                  continue;
                }
                receipts.set(ack.operationId, ack);
              }
              const finishStart = performance.now();
              const finishes = await boundedResults(items, async (item) => {
                const ack = duplicates.has(item.operationId) ? null : receipts.get(item.operationId);
                const definitive = ack?.success === false && ack.authoritative === true;
                const exactClass = item.mode !== "class" || ack?.verifiedCount === item.rosterCount && ack?.submissionHash === item.submissionHash;
                const state = ack?.success === true && exactClass ? "completed" : definitive ? "needsAttention" : "retry";
                const progress = item.mode === "class" && ack?.submissionHash === item.submissionHash && Number.isSafeInteger(ack.verifiedCount) && ack.verifiedCount > (item.verifiedCount || 0) && ack.verifiedCount <= item.rosterCount;
                const attempts = item.attempts + 1;
                const retryAt = now() + (progress && ack.progress === true ? 2e3 : Math.max(isQuota(deliveryError) ? 6e4 : 0, Math.min(864e5, Number(deliveryError?.retryAfterMs) || 0), Math.min(36e5, Math.floor(5e3 * 2 ** Math.min(attempts, 9) * (0.5 + Math.max(0, Math.min(1, random())))))));
                let finishValues = {
                  state,
                  attempts,
                  ...progress ? { verifiedCount: ack.verifiedCount } : {},
                  ...state === "completed" ? { completedAt: now() } : {},
                  lastError: state === "completed" ? "" : definitive ? "Attendance requires school review." : "Attendance service unavailable; operation retained.",
                  nextAttemptAt: ["completed", "needsAttention"].includes(state) ? Number.MAX_SAFE_INTEGER : retryAt
                };
                if (state === "completed" && typeof completionReceipt === "function") finishValues = await completionReceipt({ school, item, ack, values: finishValues });
                const applied = await store.finish(item.operationId, item.claim, finishValues);
                if (applied === false) throw Error("Attendance finalization claim changed; original operation retained");
                if (finishValues.state === "completed" && onCompleted)
                  onCompleted({ school, item, values: finishValues });
                return { state, retryAt };
              });
              phases.finishMs += Math.round(performance.now() - finishStart);
              for (const outcome of finishes) {
                if (outcome.status !== "fulfilled") continue;
                const { state, retryAt } = outcome.value;
                processed++;
                if (state === "retry") {
                  failures++;
                  nextRetryAt = nextRetryAt === null ? retryAt : Math.min(nextRetryAt, retryAt);
                }
                if (state === "completed") metrics.completed++;
                else if (state === "retry") metrics.retried++;
                else metrics.rejected++;
              }
              const failedFinish = finishes.find((x) => x.status === "rejected");
              if (failedFinish) throw failedFinish.reason;
              if (claimFailure) throw claimFailure.reason;
              if (isQuota(deliveryError)) {
                const until = now() + Math.max(6e4, Math.min(864e5, Number(deliveryError.retryAfterMs) || 0));
                if (schoolCooldowns.size >= 2e3 && !schoolCooldowns.has(school)) schoolCooldowns.delete(schoolCooldowns.keys().next().value);
                schoolCooldowns.set(school, until);
                return false;
              }
            }
          }, "processSchool");
          const work = [...groups].map(([school, rows2]) => ({ school, rows: rows2, offset: 0, busy: false, blocked: false }));
          let cursor = 0;
          const previous = work.findIndex((group) => group.school === lastSchool);
          if (previous >= 0) cursor = (previous + 1) % work.length;
          const outcomes = await Promise.allSettled(Array.from({ length: Math.min(currentConcurrency, work.length) }, async () => {
            for (; ; ) {
              const turn = nextTurn();
              if (!turn) return;
              try {
                if (await processSchool([turn.group.school, turn.items]) === false) turn.group.blocked = true;
              } finally {
                turn.group.busy = false;
              }
            }
          }));
          const failedWorker = outcomes.find((result) => result.status === "rejected");
          if (failedWorker) throw failedWorker.reason;
          metrics.lastBatchMillis = Math.max(0, now() - started);
          metrics.lastBatchFailures = failures;
          if (failures || metrics.lastBatchMillis > targetBatchMillis) {
            currentBatchSize = Math.max(minBatchSize, Math.floor(currentBatchSize / 2));
            currentConcurrency = 1;
          } else if (processed === currentBatchSize) {
            currentBatchSize = Math.min(maxBatchSize, currentBatchSize + 25);
            currentConcurrency = Math.min(maxConcurrency, currentConcurrency + 1);
          }
          metrics.batchSize = currentBatchSize;
          metrics.concurrency = currentConcurrency;
        } finally {
          metrics.lastPhaseTiming = { ...phases, totalMs: Math.round(performance.now() - clock), processed };
          draining = false;
        }
        return { processed, nextRetryAt };
      }
      __name(drain, "drain");
      return { enqueue, drain, metrics };
    }
    __name(createAttendanceQueue, "createAttendanceQueue");
    function firestoreAttendanceStore(db, { schoolId: schoolId2 = null, collectionName = "attendance_outbox" } = {}) {
      if (schoolId2 !== null && !/^vs-[a-f0-9]{32}$/.test(schoolId2)) throw Error("Invalid attendance school scope");
      if (!["attendance_outbox", "attendance_test_outbox"].includes(collectionName)) throw Error("Invalid attendance collection");
      const collection = db.collection(collectionName);
      const isolatedTestQuery = schoolId2 !== null && collectionName === "attendance_test_outbox";
      const ref = /* @__PURE__ */ __name((id) => db.doc(collectionName + "/" + id), "ref");
      return {
        create: /* @__PURE__ */ __name(async (id, row) => {
          if (schoolId2 && row.schoolId !== schoolId2) throw Error("Foreign attendance school");
          try {
            await ref(id).create(row);
            return true;
          } catch (e) {
            if (e.code === 6 || e.code === "already-exists") return false;
            throw e;
          }
        }, "create"),
        get: /* @__PURE__ */ __name(async (id) => {
          const snap = await ref(id).get();
          if (!snap.exists) return null;
          const row = snap.data();
          return !schoolId2 || row.schoolId === schoolId2 ? row : null;
        }, "get"),
        pending: /* @__PURE__ */ __name(async (limit) => {
          const scope = schoolId2 && !isolatedTestQuery ? collection.where("schoolId", "==", schoolId2) : collection;
          const result = await scope.where("nextAttemptAt", "<=", Date.now()).orderBy("nextAttemptAt").limit(limit).get();
          return result.docs.map((d) => ({ ...d.data(), operationId: d.id })).filter((row) => !schoolId2 || row.schoolId === schoolId2);
        }, "pending"),
        claim: /* @__PURE__ */ __name((id, claim, at, expires) => db.runTransaction(async (tx) => {
          const r = ref(id), snap = await tx.get(r);
          if (!snap.exists) return false;
          const row = snap.data();
          if (schoolId2 && row.schoolId !== schoolId2) return false;
          if (!["pending", "retry", "processing"].includes(row.state) || row.nextAttemptAt > at || row.state === "processing" && row.claimExpiresAt > at) return false;
          tx.set(r, { state: "processing", claim, claimExpiresAt: expires, nextAttemptAt: expires }, { merge: true });
          return true;
        }), "claim"),
        finish: /* @__PURE__ */ __name((id, claim, values) => db.runTransaction(async (tx) => {
          const r = ref(id), snap = await tx.get(r);
          if (!snap.exists || snap.data().claim !== claim) return false;
          if (schoolId2 && snap.data().schoolId !== schoolId2) return false;
          tx.set(r, { ...values, claim: "", claimExpiresAt: 0 }, { merge: true });
          return true;
        }), "finish")
      };
    }
    __name(firestoreAttendanceStore, "firestoreAttendanceStore");
    function createAttendanceWorker({ drain, setTimer = setTimeout, clearTimer = clearTimeout, now = Date.now, onError = /* @__PURE__ */ __name(() => {
    }, "onError") }) {
      let timer = null, running = false, woken = false, stopped = false, earliestRetryAt = null, blockedUntil = 0;
      function schedule(delay) {
        if (stopped) return;
        if (timer !== null) clearTimer(timer);
        timer = setTimer(run, Math.max(delay, blockedUntil - now(), 0));
        timer?.unref?.();
      }
      __name(schedule, "schedule");
      async function run() {
        timer = null;
        if (running) {
          woken = true;
          return;
        }
        running = true;
        let delay = 24e4;
        try {
          if (earliestRetryAt !== null && earliestRetryAt <= now()) earliestRetryAt = null;
          const result = await drain();
          if (result?.processed > 0) delay = 2e3;
          if (Number.isSafeInteger(result?.nextRetryAt) && result.nextRetryAt > 0)
            earliestRetryAt = earliestRetryAt === null ? result.nextRetryAt : Math.min(earliestRetryAt, result.nextRetryAt);
          if (earliestRetryAt !== null) delay = Math.min(delay, Math.max(1e3, earliestRetryAt - now()));
        } catch (e) {
          onError(e);
          delay = 3e4;
          if (isQuota(e)) blockedUntil = Math.max(blockedUntil, now() + Math.max(6e4, Math.min(864e5, Number(e.retryAfterMs) || 0)));
          if (earliestRetryAt !== null) delay = Math.min(delay, Math.max(1e3, earliestRetryAt - now()));
        } finally {
          running = false;
          const urgent = woken;
          woken = false;
          schedule(urgent ? 0 : delay);
        }
      }
      __name(run, "run");
      function wake() {
        if (running) {
          woken = true;
          return;
        }
        schedule(0);
      }
      __name(wake, "wake");
      schedule(0);
      return { wake, stop: /* @__PURE__ */ __name(() => {
        stopped = true;
        if (timer !== null) clearTimer(timer);
        timer = null;
      }, "stop") };
    }
    __name(createAttendanceWorker, "createAttendanceWorker");
    module.exports = { createAttendanceQueue, firestoreAttendanceStore, createAttendanceWorker };
  }
});

// ../functions/school-delta-singleflight.js
var require_school_delta_singleflight = __commonJS({
  "../functions/school-delta-singleflight.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    function createSchoolDeltaSingleflight(maxConcurrent = 64) {
      if (!Number.isInteger(maxConcurrent) || maxConcurrent < 1 || maxConcurrent > 256)
        throw Error("Invalid school delta singleflight capacity");
      const inflight = /* @__PURE__ */ new Map();
      return /* @__PURE__ */ __name(function run(school, body, read) {
        if (typeof school !== "string" || !/^vs-[a-f0-9]{32}$/.test(school) || !body || body.action !== "managed_delta" || typeof read !== "function")
          throw Error("School-bound read-only delta required");
        const key = createHash("sha256").update(JSON.stringify([school, body])).digest("hex");
        const current = inflight.get(key);
        if (current) return current;
        const task = Promise.resolve().then(read);
        if (inflight.size >= maxConcurrent) return task;
        inflight.set(key, task);
        const release = /* @__PURE__ */ __name(() => {
          if (inflight.get(key) === task) inflight.delete(key);
        }, "release");
        task.then(release, release);
        return task;
      }, "run");
    }
    __name(createSchoolDeltaSingleflight, "createSchoolDeltaSingleflight");
    module.exports = { createSchoolDeltaSingleflight };
  }
});

// ../functions/oauth-drive-storage.js
var require_oauth_drive_storage = __commonJS({
  "../functions/oauth-drive-storage.js"(exports, module) {
    "use strict";
    var { createHash, randomBytes: randomBytes2 } = require_node_crypto();
    var SCHOOL_ID_RE2 = /^vs-[a-f0-9]{32}$/;
    var FILE_ID_RE = /^[A-Za-z0-9_-]{8,180}$/;
    var ALLOWED_COLLECTIONS = /* @__PURE__ */ new Set([
      "students_directory",
      "teachers_directory",
      "attendance_logs",
      "teacher_attendance",
      "attendance_records",
      "teacher_schedules",
      "school_notices",
      "school_calendar",
      "exam_results",
      "teacher_salary",
      "school_config",
      "school_settings",
      "fee_settings",
      "fee_ledger",
      "fee_payments",
      "school_expenses",
      "student_scan_index",
      "scanner_devices",
      "documents",
      "backups",
      "exams",
      "exam_center_results",
      "mobile_sessions",
      "mobile_users",
      "mobile_complaints"
    ]);
    function sha256Hex2(value) {
      return createHash("sha256").update(value).digest("hex");
    }
    __name(sha256Hex2, "sha256Hex");
    function stableJson(value) {
      if (Array.isArray(value)) return "[" + value.map(stableJson).join(",") + "]";
      if (value && typeof value === "object") {
        const keys = Object.keys(value).sort();
        return "{" + keys.map((k) => JSON.stringify(k) + ":" + stableJson(value[k])).join(",") + "}";
      }
      return JSON.stringify(value);
    }
    __name(stableJson, "stableJson");
    function storageError(message, code, status = 502) {
      return Object.assign(new Error(message), { code, status, publicMessage: true });
    }
    __name(storageError, "storageError");
    function validRecordId(id) {
      return typeof id === "string" && id.length >= 1 && id.length <= 200 && !id.includes("/") && id !== "." && id !== "..";
    }
    __name(validRecordId, "validRecordId");
    function istDay(ms = Date.now()) {
      const ist = new Date(Number(ms) + 198e5);
      const y = ist.getUTCFullYear();
      const m = String(ist.getUTCMonth() + 1).padStart(2, "0");
      const d = String(ist.getUTCDate()).padStart(2, "0");
      return `${y}-${m}-${d}`;
    }
    __name(istDay, "istDay");
    function normalizeDob(raw) {
      if (raw && typeof raw === "object") {
        if (typeof raw.__vsTimestamp === "string") return normalizeDob(raw.__vsTimestamp);
        if (typeof raw._seconds === "number") {
          return new Date(raw._seconds * 1e3 + 198e5).toISOString().slice(0, 10);
        }
      }
      const s = String(raw || "").trim();
      const m = s.match(/^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$/);
      if (m) return `${m[3]}-${m[2].padStart(2, "0")}-${m[1].padStart(2, "0")}`;
      const iso = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
      if (iso) return iso[0];
      if (s) {
        const parsed = Date.parse(s);
        if (Number.isFinite(parsed)) {
          return new Date(parsed + 198e5).toISOString().slice(0, 10);
        }
      }
      return s.toLowerCase();
    }
    __name(normalizeDob, "normalizeDob");
    function classNumber(value) {
      const raw = String(value || "").trim().toUpperCase().replace(/^CLASS\s*/, "");
      const romans = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII"];
      const idx = romans.indexOf(raw);
      if (idx >= 0) return String(idx + 1);
      return /^(?:[1-9]|1[0-2])$/.test(raw) ? raw : "";
    }
    __name(classNumber, "classNumber");
    function createOAuthDriveStorage({
      googleOAuth = null,
      fetchImpl = fetch,
      now = Date.now
    } = {}) {
      const schoolLocks = /* @__PURE__ */ new Map();
      const tokenCache = /* @__PURE__ */ new Map();
      const folderCache = /* @__PURE__ */ new Map();
      const collectionCache = /* @__PURE__ */ new Map();
      const resumableUploads = /* @__PURE__ */ new Map();
      async function withSchoolLock(schoolId2, fn) {
        const prev = schoolLocks.get(schoolId2) || Promise.resolve();
        const run = prev.then(fn, fn);
        const guard = run.catch(() => {
        });
        schoolLocks.set(schoolId2, guard);
        try {
          return await run;
        } finally {
          if (schoolLocks.get(schoolId2) === guard) schoolLocks.delete(schoolId2);
        }
      }
      __name(withSchoolLock, "withSchoolLock");
      async function refreshAccessToken(refreshToken, fallbackAccessToken = "") {
        if (typeof refreshToken !== "string" || refreshToken.trim().length < 10) {
          if (fallbackAccessToken) return fallbackAccessToken;
          throw storageError("Google Drive authorization token missing. Reconnect Google Drive.", "SCRIPT_PERMISSION_DENIED", 401);
        }
        const key = sha256Hex2(refreshToken);
        const cached = tokenCache.get(key);
        if (cached && cached.expiresAt > now() + 12e4) {
          return cached.accessToken;
        }
        const clientId = String(googleOAuth?.clientId || "").trim();
        const clientSecret = String(googleOAuth?.clientSecret || "").trim();
        const brokerRefreshUrl = String(googleOAuth?.brokerRefreshUrl || "").trim();
        let tokenData = null;
        if (clientId && clientSecret) {
          const resp = await fetchImpl("https://oauth2.googleapis.com/token", {
            method: "POST",
            redirect: "manual",
            signal: AbortSignal.timeout(2e4),
            headers: { "Content-Type": "application/x-www-form-urlencoded" },
            body: new URLSearchParams({
              client_id: clientId,
              client_secret: clientSecret,
              grant_type: "refresh_token",
              refresh_token: refreshToken
            }).toString()
          });
          if (resp.status === 400 || resp.status === 401) {
            tokenCache.delete(key);
            throw storageError("Google Drive permission expired. Reconnect Google Drive.", "SCRIPT_PERMISSION_DENIED", 401);
          }
          if (!resp.ok) {
            throw storageError("Google token service unavailable; retry shortly.", "SCRIPT_HTTP_ERROR", 502);
          }
          tokenData = await resp.json();
        } else if (brokerRefreshUrl) {
          const resp = await fetchImpl(brokerRefreshUrl, {
            method: "POST",
            redirect: "manual",
            signal: AbortSignal.timeout(2e4),
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ refresh_token: refreshToken })
          });
          if (resp.status === 400 || resp.status === 401) {
            tokenCache.delete(key);
            throw storageError("Google Drive permission expired. Reconnect Google Drive.", "SCRIPT_PERMISSION_DENIED", 401);
          }
          if (!resp.ok) {
            throw storageError("Google OAuth broker unavailable; retry shortly.", "SCRIPT_HTTP_ERROR", 502);
          }
          tokenData = await resp.json();
        } else if (fallbackAccessToken) {
          return fallbackAccessToken;
        } else {
          throw storageError("Direct Google Drive OAuth refresh is not configured on the server.", "SCRIPT_PERMISSION_DENIED", 503);
        }
        if (typeof tokenData?.access_token !== "string" || !tokenData.access_token) {
          throw storageError("Invalid Google OAuth token response.", "SCRIPT_INVALID_RESPONSE", 502);
        }
        const expiresInMs = Math.max(60, Number(tokenData.expires_in || 3600)) * 1e3;
        tokenCache.set(key, { accessToken: tokenData.access_token, expiresAt: now() + expiresInMs });
        return tokenData.access_token;
      }
      __name(refreshAccessToken, "refreshAccessToken");
      async function driveJson(token, pathOrUrl, options = {}) {
        const url = pathOrUrl.startsWith("https://") ? pathOrUrl : `https://www.googleapis.com/drive/v3/${pathOrUrl}`;
        const resp = await fetchImpl(url, {
          method: options.method || "GET",
          redirect: "manual",
          signal: AbortSignal.timeout(45e3),
          headers: {
            Authorization: `Bearer ${token}`,
            ...options.headers || {}
          },
          body: options.body
        });
        if (resp.status === 429) {
          throw storageError("Google Drive rate limit exceeded; retry shortly.", "SCRIPT_QUOTA_EXCEEDED", 429);
        }
        if (resp.status === 401) {
          throw storageError("Google Drive authorization expired.", "SCRIPT_PERMISSION_DENIED", 401);
        }
        if (!resp.ok) {
          throw storageError(`Google Drive API error (HTTP ${resp.status}).`, "SCRIPT_HTTP_ERROR", 502);
        }
        if (options.rawResponse) return resp;
        const text = await resp.text();
        return text ? JSON.parse(text) : {};
      }
      __name(driveJson, "driveJson");
      async function withFreshDrive(refreshToken, fn, fallbackAccessToken = "") {
        let token = await refreshAccessToken(refreshToken, fallbackAccessToken);
        try {
          return await fn(token);
        } catch (error) {
          if (error?.code === "SCRIPT_PERMISSION_DENIED" && refreshToken) {
            tokenCache.delete(sha256Hex2(refreshToken));
            token = await refreshAccessToken(refreshToken);
            return await fn(token);
          }
          throw error;
        }
      }
      __name(withFreshDrive, "withFreshDrive");
      async function fetchUserInfo(token) {
        const resp = await fetchImpl("https://www.googleapis.com/oauth2/v3/userinfo", {
          method: "GET",
          redirect: "manual",
          signal: AbortSignal.timeout(15e3),
          headers: { Authorization: `Bearer ${token}` }
        });
        if (!resp.ok) return {};
        return await resp.json().catch(() => ({}));
      }
      __name(fetchUserInfo, "fetchUserInfo");
      function escapeQueryLiteral(value) {
        return String(value || "").replace(/\\/g, "\\\\").replace(/'/g, "\\'");
      }
      __name(escapeQueryLiteral, "escapeQueryLiteral");
      async function ensureRootFolder(token, schoolId2) {
        const name = `Vidya Saarthi School Data (${schoolId2})`;
        const q = `name = '${escapeQueryLiteral(name)}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false`;
        const list = await driveJson(
          token,
          `files?q=${encodeURIComponent(q)}&fields=files(id,name,appProperties)&pageSize=10`
        );
        const matching = (list.files || []).filter(
          (f) => f && f.appProperties?.vidyaSaarthiSchoolId === schoolId2
        );
        if (matching.length > 0) return matching[0].id;
        const created = await driveJson(token, "files?fields=id,name,appProperties", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            name,
            mimeType: "application/vnd.google-apps.folder",
            appProperties: { vidyaSaarthiSchoolId: schoolId2, kind: "school_root" }
          })
        });
        return created.id;
      }
      __name(ensureRootFolder, "ensureRootFolder");
      async function ensureSubfolder(token, schoolId2, rootFolderId, folderName) {
        const cacheKey = `${schoolId2}:${rootFolderId}:${folderName}`;
        if (folderCache.has(cacheKey)) return folderCache.get(cacheKey);
        const q = `'${escapeQueryLiteral(rootFolderId)}' in parents and name = '${escapeQueryLiteral(folderName)}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false`;
        const list = await driveJson(
          token,
          `files?q=${encodeURIComponent(q)}&fields=files(id,name,appProperties)&pageSize=5`
        );
        let folderId = (list.files || [])[0]?.id;
        if (!folderId) {
          const created = await driveJson(token, "files?fields=id,name,appProperties", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              name: folderName,
              parents: [rootFolderId],
              mimeType: "application/vnd.google-apps.folder",
              appProperties: { vidyaSaarthiSchoolId: schoolId2, kind: "school_subfolder" }
            })
          });
          folderId = created.id;
        }
        folderCache.set(cacheKey, folderId);
        return folderId;
      }
      __name(ensureSubfolder, "ensureSubfolder");
      async function uploadMultipart(token, { name, parents, mimeType, bytes, appProperties }) {
        const boundary = "vs_" + randomBytes2(12).toString("hex");
        const meta = JSON.stringify({
          name,
          parents,
          mimeType,
          appProperties
        });
        const headerPart = Buffer.from(
          `--${boundary}\r
Content-Type: application/json; charset=UTF-8\r
\r
${meta}\r
--${boundary}\r
Content-Type: ${mimeType}\r
\r
`,
          "utf8"
        );
        const footerPart = Buffer.from(`\r
--${boundary}--`, "utf8");
        const payload = Buffer.concat([headerPart, bytes, footerPart]);
        return await driveJson(
          token,
          "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,size,mimeType,appProperties",
          {
            method: "POST",
            headers: { "Content-Type": `multipart/related; boundary=${boundary}` },
            body: payload
          }
        );
      }
      __name(uploadMultipart, "uploadMultipart");
      async function updateMedia(token, fileId, mimeType, bytes) {
        return await driveJson(
          token,
          `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(fileId)}?uploadType=media&fields=id,modifiedTime`,
          {
            method: "PATCH",
            headers: { "Content-Type": mimeType },
            body: bytes
          }
        );
      }
      __name(updateMedia, "updateMedia");
      async function loadCollectionStore(token, schoolId2, rootFolderId, collection) {
        if (!ALLOWED_COLLECTIONS.has(collection)) {
          throw storageError(`Unknown collection: ${collection}`, "SCRIPT_INVALID_SYNC_OPERATION", 400);
        }
        const cacheKey = `${schoolId2}:${rootFolderId}:${collection}`;
        if (collectionCache.has(cacheKey)) return collectionCache.get(cacheKey);
        const recordsFolderId = await ensureSubfolder(token, schoolId2, rootFolderId, "Saarthi_Records");
        const fileName = `records_${collection}.json`;
        const q = `'${escapeQueryLiteral(recordsFolderId)}' in parents and name = '${escapeQueryLiteral(fileName)}' and trashed = false`;
        const list = await driveJson(token, `files?q=${encodeURIComponent(q)}&fields=files(id,name,appProperties)&pageSize=5`);
        const existingFile = (list.files || [])[0];
        if (existingFile?.id) {
          const resp = await driveJson(token, `files/${encodeURIComponent(existingFile.id)}?alt=media`, { rawResponse: true });
          const parsed = await resp.json();
          if (parsed && parsed.schoolId === schoolId2 && parsed.collection === collection && parsed.records) {
            const entry2 = { fileId: existingFile.id, state: parsed };
            collectionCache.set(cacheKey, entry2);
            return entry2;
          }
          throw storageError("School collection identity mismatch.", "SCRIPT_IDENTITY_MISMATCH", 502);
        }
        const emptyState = {
          schemaVersion: 4,
          schoolId: schoolId2,
          collection,
          collectionRevision: "legacy",
          operationReceipts: {},
          records: {}
        };
        const created = await uploadMultipart(token, {
          name: fileName,
          parents: [recordsFolderId],
          mimeType: "application/json",
          bytes: Buffer.from(JSON.stringify(emptyState), "utf8"),
          appProperties: { vidyaSaarthiSchoolId: schoolId2, kind: "collection_store", collection }
        });
        const entry = { fileId: created.id, state: emptyState };
        collectionCache.set(cacheKey, entry);
        return entry;
      }
      __name(loadCollectionStore, "loadCollectionStore");
      async function saveCollectionStore(token, schoolId2, rootFolderId, entry) {
        const { state, fileId } = entry;
        const keys = Object.keys(state.operationReceipts || {});
        if (keys.length > 500) {
          const keep = keys.slice(keys.length - 400);
          const trimmed = {};
          for (const k of keep) trimmed[k] = state.operationReceipts[k];
          state.operationReceipts = trimmed;
        }
        await updateMedia(token, fileId, "application/json", Buffer.from(JSON.stringify(state), "utf8"));
        collectionCache.set(`${schoolId2}:${rootFolderId}:${state.collection}`, entry);
      }
      __name(saveCollectionStore, "saveCollectionStore");
      function applyFieldPatch(b2, existing, schoolId2) {
        const patch = b2.data && b2.data._syncFieldPatch;
        if (!patch) return null;
        if (b2.operation !== "write" || b2.syncProtocol !== 2 || typeof b2.expectedRecordRevision !== "string" || !b2.expectedRecordRevision || ["documents", "backups"].includes(b2.collection) || !existing || existing.schoolId !== schoolId2 || existing.id !== void 0 && existing.id !== b2.id || b2.data.schoolId !== schoolId2 || existing._syncDeleted === true || patch.version !== 1 || !patch.set || typeof patch.set !== "object" || Array.isArray(patch.set) || !Array.isArray(patch.remove) || patch.remove.length > 256 || !patch.before || typeof patch.before !== "object" || Object.keys(b2.data).some((k) => k !== "schoolId" && k !== "_syncFieldPatch")) {
          throw storageError("Invalid sync operation", "SCRIPT_INVALID_SYNC_OPERATION", 400);
        }
        const identity = patch.identity || {};
        const keys = [.../* @__PURE__ */ new Set([...Object.keys(patch.set), ...patch.remove])];
        if (keys.length > 256 || keys.some(
          (k) => typeof k !== "string" || !k || k.length > 200 || ["id", "schoolId", "createdAt", "__proto__", "prototype", "constructor"].includes(k) || k.startsWith("_sync")
        ) || patch.remove.some((k) => Object.prototype.hasOwnProperty.call(patch.set, k))) {
          throw storageError("Invalid sync operation", "SCRIPT_INVALID_SYNC_OPERATION", 400);
        }
        for (const key of Object.keys(identity)) {
          if (!["mobileStableId", "teacherId", "studentId", "personId"].includes(key) || typeof identity[key] !== "string" || !identity[key] || identity[key] !== existing[key]) {
            throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
          }
        }
        for (const key of ["studentId", "personId"]) {
          if (existing[key] && identity[key] !== existing[key]) {
            throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
          }
        }
        const personKey = b2.collection === "students_directory" ? "mobileStableId" : b2.collection === "teachers_directory" ? "teacherId" : null;
        if (personKey && (!identity[personKey] || identity[personKey] !== existing[personKey])) {
          throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
        }
        if (existing._syncRecreatesDeletedRevision && existing._syncRevision !== b2.expectedRecordRevision) {
          throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
        }
        for (const key of [personKey, "studentId", "personId"].filter(Boolean)) {
          if (Object.prototype.hasOwnProperty.call(patch.set, key) && patch.set[key] !== existing[key] || patch.remove.includes(key)) {
            throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
          }
        }
        if (existing._syncRevision !== b2.expectedRecordRevision) {
          for (const key of keys.filter((k) => k !== "updatedAt")) {
            const proof = patch.before[key];
            const exists = Object.prototype.hasOwnProperty.call(existing, key);
            const revision = existing._syncFieldRevisions && existing._syncFieldRevisions[key] || (exists ? existing._syncRevision : "absent");
            if (!proof || typeof proof.exists !== "boolean" || proof.exists !== exists || proof.revision !== revision) {
              throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
            }
          }
        }
        const merged = { ...existing, ...patch.set, schoolId: schoolId2 };
        for (const k of patch.remove) delete merged[k];
        delete merged._syncFieldRevisions;
        return merged;
      }
      __name(applyFieldPatch, "applyFieldPatch");
      function nextFieldRevisions(previous, nextData, revision) {
        const stamps = { ...previous && previous._syncFieldRevisions ? previous._syncFieldRevisions : {} };
        const keys = /* @__PURE__ */ new Set([...Object.keys(previous || {}), ...Object.keys(nextData || {})]);
        for (const key of keys) {
          if (key === "id" || key === "schoolId" || key.startsWith("_sync")) continue;
          const had = !!previous && Object.prototype.hasOwnProperty.call(previous, key);
          const has = Object.prototype.hasOwnProperty.call(nextData, key);
          if (!had || !has || stableJson(previous[key]) !== stableJson(nextData[key])) {
            stamps[key] = revision;
          } else if (!stamps[key]) {
            stamps[key] = previous && previous._syncRevision || revision;
          }
        }
        return stamps;
      }
      __name(nextFieldRevisions, "nextFieldRevisions");
      function personGenerationFor(collection, row, id) {
        if (!row || typeof row !== "object") return null;
        if (row._syncDeletedOwner) return row._syncDeletedOwner;
        if (collection === "students_directory") {
          return row.mobileStableId || row.personId || row.id || id || null;
        }
        if (collection === "teachers_directory") {
          return row.teacherId || row.mobileStableId || row.personId || row.id || id || null;
        }
        return row.personId || row.mobileStableId || null;
      }
      __name(personGenerationFor, "personGenerationFor");
      function ownsChildRecord(personKind, collection, row, docId, generation, aliases, teacherRow) {
        if (!row || typeof row !== "object") return false;
        if (row._syncDeleted && generation && row._syncDeletedOwner === generation) return true;
        if (generation && (row.mobileStableId === generation || row.personId === generation)) return true;
        if (personKind === "student") {
          if (aliases.includes(row.studentId)) return true;
          if (collection === "student_scan_index" && (aliases.includes(row.studentId) || aliases.includes(docId))) return true;
          return false;
        }
        if (personKind === "teacher") {
          const tid = teacherRow && teacherRow.teacherId || aliases[0];
          if (tid && (row.teacherId === tid || row.staffId === tid || row.id === tid)) return true;
          return aliases.includes(row.teacherId) || aliases.includes(row.staffId);
        }
        return false;
      }
      __name(ownsChildRecord, "ownsChildRecord");
      async function writeRecord(token, schoolId2, rootFolderId, b2, options = {}) {
        const collection = b2.collection;
        if (!validRecordId(b2.id)) {
          throw storageError("Invalid record ID", "SCRIPT_INVALID_SYNC_OPERATION", 400);
        }
        const entry = await loadCollectionStore(token, schoolId2, rootFolderId, collection);
        const { state } = entry;
        const opId = typeof b2.operationId === "string" ? b2.operationId : "";
        if (opId && state.operationReceipts[opId]) {
          const prev = state.operationReceipts[opId];
          if (prev.id !== b2.id || prev.operation !== b2.operation) {
            throw storageError("Sync operation ID conflict", "OPERATION_ID_CONFLICT", 409);
          }
          const existingRec = state.records[b2.id] || prev.record;
          const targets = existingRec?._syncErasePlan?.targets || [
            {
              collection,
              id: b2.id,
              sourceRevision: "",
              revision: prev.recordRevision
            }
          ];
          return {
            syncProtocol: 2,
            recordRevision: prev.recordRevision,
            collectionRevision: state.collectionRevision,
            record: existingRec,
            ...b2.operation === "delete" && b2.deleteEverywhereVersion === 1 ? {
              deleteEverywhereVersion: 1,
              driveDeletionComplete: true,
              deletionTargets: targets
            } : {},
            duplicate: true
          };
        }
        const existing = state.records[b2.id];
        const patched = applyFieldPatch(b2, existing, schoolId2);
        if (patched) b2 = { ...b2, data: patched };
        const expected = b2.expectedRecordRevision;
        const alreadyDeleted = b2.operation === "delete" && existing && existing._syncDeleted === true;
        if (b2.syncProtocol === 2 && typeof expected === "string" && !patched && !alreadyDeleted) {
          const currentRev = existing?._syncRevision || "";
          if (expected !== currentRev) {
            throw storageError("Record revision conflict", "RECORD_REVISION_CONFLICT", 409);
          }
        }
        const timestamp = now();
        const isDelete = b2.operation === "delete";
        if (isDelete && b2.deleteEverywhereVersion === 1) {
          const personKind = collection === "students_directory" ? "student" : collection === "teachers_directory" ? "teacher" : null;
          const generation = personGenerationFor(collection, existing, b2.id);
          const revision = alreadyDeleted && existing._syncRevision ? existing._syncRevision : sha256Hex2(
            JSON.stringify([
              schoolId2,
              collection,
              b2.id,
              timestamp,
              opId || randomBytes2(8).toString("hex"),
              "delete"
            ])
          );
          const targets = [
            {
              collection,
              id: b2.id,
              sourceRevision: existing?._syncRevision || "",
              revision,
              ...generation ? { generation } : {},
              ...existing?.teacherId ? { teacherId: existing.teacherId } : {}
            }
          ];
          const seen = /* @__PURE__ */ new Set([`${collection}/${b2.id}`]);
          if (personKind && existing && !options.deferSave) {
            const aliases = [
              b2.id,
              ...Array.isArray(existing.previousStudentIds) ? existing.previousStudentIds : []
            ];
            const childCollections = personKind === "student" ? [
              "documents",
              "attendance_records",
              "attendance_logs",
              "fee_ledger",
              "fee_payments",
              "exam_results",
              "exam_center_results",
              "student_scan_index",
              "mobile_sessions",
              "mobile_users",
              "mobile_complaints"
            ] : [
              "documents",
              "teacher_schedules",
              "teacher_salary",
              "teacher_attendance",
              "attendance_records",
              "mobile_sessions",
              "mobile_users",
              "mobile_complaints"
            ];
            for (const childCol of childCollections) {
              const childEntry = await loadCollectionStore(token, schoolId2, rootFolderId, childCol);
              let childDirty = false;
              for (const [cid, crow] of Object.entries(childEntry.state.records)) {
                if (seen.has(`${childCol}/${cid}`)) continue;
                if (!ownsChildRecord(personKind, childCol, crow, cid, generation, aliases, existing)) {
                  continue;
                }
                seen.add(`${childCol}/${cid}`);
                const owner = crow?.mobileStableId || crow?.personId || crow?._syncDeletedOwner || generation;
                const childRev = crow?._syncDeleted && crow?._syncRevision ? crow._syncRevision : sha256Hex2(JSON.stringify([schoolId2, childCol, cid, revision, opId]));
                targets.push({
                  collection: childCol,
                  id: cid,
                  sourceRevision: crow?._syncRevision || "",
                  revision: childRev,
                  ...owner ? { generation: owner } : {},
                  ...crow?.teacherId ? { teacherId: crow.teacherId } : {}
                });
                if (!crow?._syncDeleted) {
                  childEntry.state.records[cid] = {
                    schoolId: schoolId2,
                    _syncDeleted: true,
                    _syncRevision: childRev,
                    _syncUpdatedAt: timestamp,
                    _syncOperationId: sha256Hex2(JSON.stringify([opId, childCol, cid])),
                    ...owner ? { _syncDeletedOwner: owner } : {},
                    ...crow?.teacherId ? { _syncRetiredTeacherId: crow.teacherId } : {}
                  };
                  childEntry.state.collectionRevision = sha256Hex2(
                    JSON.stringify([childEntry.state.collectionRevision, childCol, cid, childRev])
                  );
                  childDirty = true;
                }
              }
              if (childDirty) {
                await saveCollectionStore(token, schoolId2, rootFolderId, childEntry);
              }
            }
          }
          const nextPayload2 = {
            schoolId: schoolId2,
            id: b2.id,
            _syncDeleted: true,
            _syncRevision: revision,
            _syncUpdatedAt: timestamp,
            ...opId ? { _syncOperationId: opId } : {},
            ...generation || b2.data?._syncDeletedOwner ? { _syncDeletedOwner: generation || b2.data._syncDeletedOwner } : {},
            _syncErasePlan: {
              version: 1,
              targets,
              complete: true,
              verifiedAt: timestamp
            }
          };
          state.records[b2.id] = nextPayload2;
          state.collectionRevision = sha256Hex2(
            JSON.stringify([state.collectionRevision, collection, b2.id, revision])
          );
          if (opId) {
            state.operationReceipts[opId] = {
              id: b2.id,
              operation: b2.operation,
              recordRevision: revision,
              record: nextPayload2
            };
          }
          if (!options.deferSave) {
            await saveCollectionStore(token, schoolId2, rootFolderId, entry);
          }
          return {
            syncProtocol: 2,
            recordRevision: revision,
            collectionRevision: state.collectionRevision,
            record: nextPayload2,
            deleteEverywhereVersion: 1,
            driveDeletionComplete: true,
            deletionTargets: targets,
            _entry: options.deferSave ? entry : void 0
          };
        }
        const nextPayload = isDelete ? {
          ...existing || {},
          schoolId: schoolId2,
          _syncDeleted: true,
          ...b2.data && typeof b2.data._syncDeletedOwner === "string" ? { _syncDeletedOwner: b2.data._syncDeletedOwner } : {}
        } : {
          ...b2.data && typeof b2.data === "object" ? b2.data : {},
          id: b2.id,
          schoolId: schoolId2
        };
        if (!isDelete) delete nextPayload._syncDeleted;
        const recordRevision = sha256Hex2(
          JSON.stringify([schoolId2, collection, b2.id, timestamp, opId || randomBytes2(8).toString("hex"), stableJson(nextPayload)])
        );
        if (!isDelete) {
          nextPayload._syncFieldRevisions = nextFieldRevisions(existing, nextPayload, recordRevision);
        }
        nextPayload._syncRevision = recordRevision;
        nextPayload._syncUpdatedAt = timestamp;
        if (opId) nextPayload._syncOperationId = opId;
        state.records[b2.id] = nextPayload;
        state.collectionRevision = sha256Hex2(
          JSON.stringify([state.collectionRevision, collection, b2.id, recordRevision])
        );
        if (opId) {
          state.operationReceipts[opId] = {
            id: b2.id,
            operation: b2.operation,
            recordRevision,
            record: nextPayload
          };
        }
        if (!options.deferSave) {
          await saveCollectionStore(token, schoolId2, rootFolderId, entry);
        }
        return {
          syncProtocol: 2,
          recordRevision,
          collectionRevision: state.collectionRevision,
          record: nextPayload,
          _entry: options.deferSave ? entry : void 0
        };
      }
      __name(writeRecord, "writeRecord");
      async function readRecords(token, schoolId2, rootFolderId, b2) {
        const entry = await loadCollectionStore(token, schoolId2, rootFolderId, b2.collection);
        const { state } = entry;
        const rev = state.collectionRevision || "legacy";
        if (b2.operation === "read" && b2.syncProtocol === 2 && b2.id !== void 0) {
          if (!validRecordId(b2.id)) throw storageError("Invalid record ID", "SCRIPT_INVALID_SYNC_OPERATION", 400);
          const item = state.records[b2.id];
          return {
            syncProtocol: 2,
            pointRead: true,
            collectionRevision: rev,
            records: item ? { [b2.id]: item } : {}
          };
        }
        if (b2.knownRecordRevisions !== void 0) {
          if (b2.knownRevision === rev) {
            return { syncProtocol: 2, collectionRevision: rev, records: {}, unchanged: true, partialRecords: true };
          }
          const known = b2.knownRecordRevisions || {};
          const out = {};
          for (const [id, rec] of Object.entries(state.records)) {
            if (known[id] === rec._syncRevision) continue;
            out[id] = rec;
          }
          return { syncProtocol: 2, collectionRevision: rev, records: out, partialRecords: true };
        }
        if (b2.syncProtocol === 2 && b2.knownRevision === rev) {
          return { syncProtocol: 2, collectionRevision: rev, records: {}, unchanged: true };
        }
        const records = {};
        for (const [id, rec] of Object.entries(state.records)) {
          if (b2.syncProtocol === 2 || !rec._syncDeleted) records[id] = rec;
        }
        return { syncProtocol: 2, collectionRevision: rev, records };
      }
      __name(readRecords, "readRecords");
      async function verifySchoolFile(token, schoolId2, fileId) {
        if (!FILE_ID_RE.test(String(fileId || ""))) {
          throw storageError("Invalid Drive file ID", "SCRIPT_INVALID_SYNC_OPERATION", 400);
        }
        const meta = await driveJson(
          token,
          `files/${encodeURIComponent(fileId)}?fields=id,name,mimeType,size,trashed,appProperties`
        );
        if (meta.trashed || meta.appProperties?.vidyaSaarthiSchoolId !== schoolId2) {
          throw storageError("File does not belong to this school Drive.", "SCRIPT_IDENTITY_MISMATCH", 403);
        }
        return meta;
      }
      __name(verifySchoolFile, "verifySchoolFile");
      async function handleMobile(token, schoolId2, rootFolderId, request, lease, delivery) {
        if (!lease || lease.schoolId !== schoolId2 || lease.expiresAt <= now()) {
          throw storageError("School licence is inactive", "SCRIPT_PERMISSION_DENIED", 403);
        }
        const action = request.action;
        const getCollection = /* @__PURE__ */ __name(async (col) => (await loadCollectionStore(token, schoolId2, rootFolderId, col)).state.records, "getCollection");
        const activeRows = /* @__PURE__ */ __name(async (col) => {
          const all = await getCollection(col);
          return Object.entries(all).filter(([, v]) => v && !v._syncDeleted).map(([id, v]) => ({ ...v, id }));
        }, "activeRows");
        const getDoc = /* @__PURE__ */ __name(async (col, id) => {
          const all = await getCollection(col);
          const item = all[String(id)];
          return item && !item._syncDeleted ? { ...item, id: String(id) } : null;
        }, "getDoc");
        const setDoc = /* @__PURE__ */ __name(async (col, id, data) => {
          return await writeRecord(token, schoolId2, rootFolderId, {
            action: "managed_records",
            operation: "write",
            collection: col,
            id: String(id),
            data: { ...data, schoolId: schoolId2 }
          });
        }, "setDoc");
        if (action === "mobile_project_info") {
          return { projectId: schoolId2, windowsAdminProtection: true, mobileProtocol: 3, mobileLoginOtpVersion: 1 };
        }
        const resolvePerson = /* @__PURE__ */ __name(async (b2) => {
          const role = b2.role || b2.type;
          const tokenStr = String(b2.linkToken || "");
          const personId2 = String(b2.personId || "");
          if (tokenStr.length < 20 || !validRecordId(personId2)) {
            throw storageError("Invalid school QR identity", "SCRIPT_OPERATION_FAILED", 403);
          }
          if (role === "office_staff" || role === "other_staff") {
            const dir = await getDoc("school_settings", "staff_payroll_directory") || {};
            const staffList = Array.isArray(dir.staff) ? dir.staff : [];
            const matches = staffList.filter((p2) => {
              if (!p2 || p2.mobileStableId !== personId2 || p2.mobileLinkToken !== tokenStr || p2.active === false || p2.deleted || p2._syncDeleted) {
                return false;
              }
              const cat = p2.role === "Office staff" ? "office_staff" : ["Other staff", "Driver", "Guard", "Support staff", "Other"].includes(String(p2.role || "")) ? "other_staff" : "";
              return cat === role;
            });
            if (matches.length !== 1) throw storageError("This staff QR is not active or its school record changed", "SCRIPT_OPERATION_FAILED", 403);
            return { person: { ...matches[0], schoolId: schoolId2 }, role };
          }
          if (role !== "student" && role !== "teacher") throw storageError("Invalid QR role", "SCRIPT_OPERATION_FAILED", 403);
          const col = role === "teacher" ? "teachers_directory" : "students_directory";
          let p = await getDoc(col, personId2);
          if (!p || p.mobileLinkToken !== tokenStr) {
            const rows = await activeRows(col);
            const found = rows.filter((r) => r.mobileLinkToken === tokenStr);
            p = found.length === 1 ? found[0] : null;
          }
          if (!p || p.active === false || p.inactive === true || p.deleted === true || p.mobileLinkToken !== tokenStr) {
            throw storageError("This QR does not belong to the active school", "SCRIPT_OPERATION_FAILED", 403);
          }
          return { person: p, role };
        }, "resolvePerson");
        if (action === "mobile_verify_login_identity") {
          const verified = await resolvePerson(request);
          const entered = normalizeDob(request.dob);
          const saved = normalizeDob(verified.person.dob || verified.person.dateOfBirth);
          if (!entered || !saved || entered !== saved) {
            throw storageError("Date of birth is incorrect", "SCRIPT_OPERATION_FAILED", 403);
          }
          const loc = await getDoc("school_settings", "school_location") || null;
          return {
            projectId: schoolId2,
            personId: verified.person.mobileStableId || verified.person.id,
            role: verified.role,
            name: String(verified.person.name || verified.person.fullName || ""),
            schoolLocation: loc,
            loginEmail: String(verified.role === "student" ? verified.person.guardianEmail || verified.person.parentEmail || verified.person.email || "" : verified.person.email || verified.person.emailAddress || "").trim()
          };
        }
        if (action === "mobile_login") {
          const verified = await resolvePerson(request);
          const p = verified.person;
          if (verified.role === "student") {
            const entered = normalizeDob(request.dob);
            const saved = normalizeDob(p.dob || p.dateOfBirth);
            if (!entered || !saved || entered !== saved) {
              throw storageError("Date of birth is incorrect", "SCRIPT_OPERATION_FAILED", 403);
            }
          }
          const sessionToken2 = randomBytes2(32).toString("hex");
          const expiresAt = now() + 30 * 864e5;
          const stable = p.mobileStableId || p.id;
          await setDoc("mobile_sessions", sha256Hex2(sessionToken2), {
            personId: stable,
            documentId: p.id,
            role: verified.role,
            ownerRole: verified.role,
            linkToken: p.mobileLinkToken,
            expiresAt,
            createdAt: now()
          });
          await setDoc("mobile_users", sha256Hex2(`${verified.role}/${stable}`), {
            role: verified.role,
            ownerRole: verified.role,
            personId: stable
          });
          const profile = await getDoc("school_config", "school_profile_cache") || {};
          return {
            projectId: schoolId2,
            sessionToken: sessionToken2,
            personId: stable,
            role: verified.role,
            expiresAt,
            person: p,
            messaging: null,
            schoolName: profile.schoolName || "School"
          };
        }
        const sessionToken = String(request.sessionToken || "");
        if (sessionToken.length < 40) throw storageError("School login required", "SCRIPT_OPERATION_FAILED", 401);
        const sessionDoc = await getDoc("mobile_sessions", sha256Hex2(sessionToken));
        if (!sessionDoc || action !== "mobile_refresh" && sessionDoc.expiresAt <= now()) {
          throw storageError("School session expired", "SCRIPT_OPERATION_FAILED", 401);
        }
        let person;
        if (sessionDoc.role === "office_staff" || sessionDoc.role === "other_staff") {
          const verified = await resolvePerson({ role: sessionDoc.role, personId: sessionDoc.personId, linkToken: sessionDoc.linkToken });
          person = verified.person;
        } else {
          const col = sessionDoc.role === "teacher" ? "teachers_directory" : "students_directory";
          person = await getDoc(col, sessionDoc.documentId);
          if (!person || person.mobileLinkToken !== sessionDoc.linkToken) {
            throw storageError("School record or ID card was changed; scan again", "SCRIPT_OPERATION_FAILED", 403);
          }
        }
        const personId = person.mobileStableId || sessionDoc.personId;
        const buildPolicy = /* @__PURE__ */ __name(async () => {
          const loc = await getDoc("school_settings", "school_location") || {};
          const day = istDay(now());
          const cal = await getDoc("school_calendar", day);
          const calCfg = await getDoc("school_settings", "calendar") || { closedWeekdays: [0] };
          const isOpen = cal && typeof cal.isOpen === "boolean" ? cal.isOpen : !(calCfg.closedWeekdays || [0]).includes((/* @__PURE__ */ new Date(`${day}T12:00:00+05:30`)).getUTCDay());
          const attRec = await getDoc("attendance_records", sha256Hex2(`${sessionDoc.role}/${personId}/${day}`));
          const scheduleIds = {
            student: "attendance_schedule",
            teacher: "teacher_attendance_schedule",
            office_staff: "office_staff_attendance_schedule",
            other_staff: "other_staff_attendance_schedule"
          };
          const cfg = await getDoc("school_settings", scheduleIds[sessionDoc.role] || "attendance_schedule");
          return {
            role: sessionDoc.role,
            personId,
            documentId: person.id,
            qrHash: sha256Hex2(`${sessionDoc.role}/${person.id}/${sessionDoc.linkToken}`),
            day,
            open: isOpen,
            latitude: loc.latitude,
            longitude: loc.longitude,
            radiusMeters: loc.radiusMeters || 200,
            scheduleVersion: 1,
            scheduleRole: sessionDoc.role,
            schedule: cfg ? { enabled: cfg.enabled, startMinute: cfg.startMinute, endMinute: cfg.endMinute, checkoutEnabled: cfg.checkoutEnabled !== false } : null,
            recorded: !!(attRec && (attRec.checkIn || attRec.checkOut || attRec.verifiedAbsent === true)),
            verifiedAbsent: !!(attRec && attRec.verifiedAbsent === true),
            checkedOut: !!(attRec && attRec.checkOut)
          };
        }, "buildPolicy");
        if (action === "mobile_session_verify") {
          return { projectId: schoolId2, personId, role: sessionDoc.role, expiresAt: sessionDoc.expiresAt };
        }
        if (action === "mobile_refresh") {
          const expiresAt = now() + 30 * 864e5;
          await setDoc("mobile_sessions", sha256Hex2(sessionToken), { ...sessionDoc, expiresAt });
          return { projectId: schoolId2, personId, role: sessionDoc.role, expiresAt, attendancePolicy: await buildPolicy() };
        }
        if (action === "mobile_logout") {
          await writeRecord(token, schoolId2, rootFolderId, { action: "managed_records", operation: "delete", collection: "mobile_sessions", id: sha256Hex2(sessionToken) });
          return { projectId: schoolId2, loggedOut: true };
        }
        if (action === "mobile_heartbeat") return { projectId: schoolId2, allowed: true };
        if (action === "mobile_messaging_config") return { projectId: schoolId2, messaging: null };
        if (action === "mobile_complaint") {
          const message = String(request.message || request.description || "").slice(0, 3e3);
          if (!message) throw storageError("Describe the problem", "SCRIPT_OPERATION_FAILED", 400);
          await setDoc("mobile_complaints", randomBytes2(16).toString("hex"), { message, role: sessionDoc.role, personId, createdAt: now() });
          return { projectId: schoolId2, message: "Problem reported to school" };
        }
        if (action === "mobile_asset") {
          const profile = await getDoc("school_config", "school_profile_cache") || {};
          const map = { photo: person.photoUrl, logo: profile.logoUrl, cover: profile.coverUrl || profile.schoolCoverUrl, signature: profile.principalSignatureUrl, seal: profile.sealUrl };
          const url = map[request.kind];
          const match = String(url || "").match(/\/file\/d\/([A-Za-z0-9_-]+)/);
          if (!match) return { projectId: schoolId2, available: false };
          const meta = await verifySchoolFile(token, schoolId2, match[1]);
          const resp = await driveJson(token, `files/${encodeURIComponent(match[1])}?alt=media`, { rawResponse: true });
          const buf = Buffer.from(await resp.arrayBuffer());
          return { projectId: schoolId2, available: true, base64: buf.toString("base64"), mime: meta.mimeType || "image/png" };
        }
        if (action === "mobile_document") {
          const doc = await getDoc("documents", String(request.documentId || ""));
          const ownsDoc = !!doc && !doc.deleted && !doc._syncDeleted && (doc.personId === personId || doc.studentId === person.id && (!doc.ownerRole || doc.ownerRole === sessionDoc.role));
          if (!ownsDoc) {
            throw storageError("School document is not accessible", "SCRIPT_OPERATION_FAILED", 403);
          }
          if (request.knownRevision && request.knownRevision === doc.documentRevision) {
            return { projectId: schoolId2, unchanged: true, documentRevision: doc.documentRevision };
          }
          const meta = await verifySchoolFile(token, schoolId2, doc.fileId);
          const resp = await driveJson(token, `files/${encodeURIComponent(doc.fileId)}?alt=media`, { rawResponse: true });
          const buf = Buffer.from(await resp.arrayBuffer());
          if (buf.length > 20 * 1024 * 1024) {
            throw storageError("File limit exceeded", "SCRIPT_INVALID_SYNC_OPERATION", 400);
          }
          return { projectId: schoolId2, base64: buf.toString("base64"), mime: meta.mimeType || doc.mimeType || "application/pdf", documentRevision: doc.documentRevision, contentHash: doc.contentHash };
        }
        if (action === "mobile_dashboard") {
          const policy = await buildPolicy();
          const profile = await getDoc("school_config", "school_profile_cache") || {};
          const templates = await getDoc("school_settings", "document_templates") || {};
          const calendarSettings = await getDoc("school_settings", "calendar") || { closedWeekdays: [0] };
          const notices = (await activeRows("school_notices")).sort((a, b2) => Number(b2.timestamp || b2.createdAt || 0) - Number(a.timestamp || a.createdAt || 0)).slice(0, 100);
          const docs = (await activeRows("documents")).filter((d) => d.personId === personId || d.studentId === person.id);
          const card = docs.find((d) => d.documentKind === "idCard" && d.ownerRole === sessionDoc.role);
          const result = {
            projectId: schoolId2,
            person,
            attendancePolicy: policy,
            sessionExpiresAt: sessionDoc.expiresAt,
            school: profile,
            templates,
            calendarSettings,
            notices,
            noticeIds: notices.map((n) => n.id),
            calendar: await activeRows("school_calendar"),
            documents: docs.filter((d) => d.documentKind !== "idCard").map((d) => ({ documentId: d.id, documentName: d.documentName, mimeType: d.mimeType, sizeBytes: d.sizeBytes, documentRevision: d.documentRevision, contentHash: d.contentHash })),
            idCardPackage: card ? { documentId: card.id, documentRevision: card.documentRevision, contentHash: card.contentHash, sizeBytes: card.sizeBytes } : null
          };
          if (sessionDoc.role === "student") {
            const feeRows = await activeRows("fee_ledger");
            const payRows = await activeRows("fee_payments");
            const examRows = await activeRows("exams");
            const resRows = [...await activeRows("exam_results"), ...await activeRows("exam_center_results")];
            result.fees = feeRows.filter((r) => r.personId === personId || r.studentId === person.id);
            result.payments = payRows.filter((r) => r.personId === personId || r.studentId === person.id);
            result.reportCards = resRows.filter((r) => r.personId === personId || r.studentId === person.id);
            result.examinations = examRows.filter((r) => !classNumber(person.class) || classNumber(r.studentClass || r.class) === classNumber(person.class));
            result.feeStructures = (await activeRows("fee_settings")).filter((r) => String(r.className || r.class || "").toLowerCase() === String(person.class || "").toLowerCase());
          } else {
            const ownerField = sessionDoc.role === "teacher" ? "teacherId" : "staffId";
            const ownerId = sessionDoc.role === "teacher" ? person.teacherId || person.id : person.id;
            result.salary = (await activeRows("teacher_salary")).filter((r) => r[ownerField] === ownerId);
          }
          result.revisions = { school: String(profile._syncRevision || "1"), templates: String(templates._syncRevision || "1") };
          result.revision = sha256Hex2(JSON.stringify([result.revisions, person._syncRevision || ""]));
          return result;
        }
        if (action === "mobile_mark_attendance") {
          if (sessionDoc.role === "student" && !delivery) {
            throw storageError("Student self-attendance is disabled", "SCRIPT_OPERATION_FAILED", 403);
          }
          const day = istDay(request.submittedAt || now());
          const id = sha256Hex2(`${sessionDoc.role}/${personId}/${day}`);
          const current = await getDoc("attendance_records", id) || {};
          const mode = request.mode === "exit" ? "exit" : "entry";
          if (mode === "entry" && (current.checkIn || current.checkOut)) {
            throw storageError("Today\u2019s attendance is already recorded", "SCRIPT_OPERATION_FAILED", 409);
          }
          const doc = {
            ...current,
            personId,
            documentId: person.id,
            role: sessionDoc.role,
            ownerRole: sessionDoc.role,
            name: person.name || "",
            studentClass: person.class || "",
            rollNo: person.rollNo || "",
            date: day,
            source: "ANDROID_QR",
            updatedAt: now(),
            [mode === "entry" ? "checkIn" : "checkOut"]: request.submittedAt || now()
          };
          if (request.operationId) doc[mode === "entry" ? "entryOperationId" : "exitOperationId"] = request.operationId;
          await setDoc("attendance_records", id, doc);
          return { projectId: schoolId2, message: mode === "entry" ? "Check-in recorded" : "Check-out recorded", record: doc };
        }
        if (action === "mobile_attendance_list") {
          const month = String(request.month || "");
          const list = (await activeRows("attendance_records")).filter((d) => d.role === sessionDoc.role && d.personId === personId && String(d.date || "").startsWith(`${month}-`));
          return { projectId: schoolId2, attendance: list, calendar: await activeRows("school_calendar"), calendarSettings: await getDoc("school_settings", "calendar") || { closedWeekdays: [0] } };
        }
        if (action === "mobile_attendance_summary") {
          const today = istDay(now());
          const rows = (await activeRows("attendance_records")).filter((d) => d.role === sessionDoc.role && d.personId === personId);
          const summary = { present: 0, absent: 0, leave: 0, total: 0 };
          for (const row of rows) {
            const day = String(row.date || "");
            if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || day > today) continue;
            if (row.verifiedAbsent === true) summary.absent++;
            else if (Number(row.checkIn || 0) > 0 || row.attendanceStatus === "present") summary.present++;
          }
          summary.total = summary.present + summary.absent + summary.leave;
          return { projectId: schoolId2, attendanceSummaryVersion: 1, asOf: today, summary };
        }
        if (action === "mobile_profile_update") {
          if (sessionDoc.role !== "student") throw storageError("Only student profiles can update the parent mobile number", "SCRIPT_OPERATION_FAILED", 403);
          const phone = String(request.mobileNumber || "").replace(/\D/g, "");
          if (!/^[6-9]\d{9}$/.test(phone)) throw storageError("Enter a valid 10-digit Indian mobile number", "SCRIPT_OPERATION_FAILED", 400);
          const ack = await setDoc("students_directory", person.id, { ...person, parentContact: phone, updatedAt: now() });
          return { projectId: schoolId2, success: true, parentContact: phone, recordRevision: ack.recordRevision };
        }
        if (action === "mobile_leave_request") {
          if (sessionDoc.role !== "student") {
            throw storageError("Only students can submit student leave requests", "SCRIPT_OPERATION_FAILED", 403);
          }
          const startDate = String(request.startDate || "").trim();
          const endDate = String(request.endDate || "").trim();
          const reason = String(request.reason || "").trim();
          const requestId = String(request.requestId || "").trim();
          if (!/^\d{4}-\d{2}-\d{2}$/.test(startDate) || !/^\d{4}-\d{2}-\d{2}$/.test(endDate) || endDate < startDate) {
            throw storageError("Select a valid leave date range", "SCRIPT_OPERATION_FAILED", 400);
          }
          if (reason.length < 5 || reason.length > 500 || !/^[-A-Za-z0-9_]{16,100}$/.test(requestId)) {
            throw storageError("Enter a reason and retry the leave request", "SCRIPT_OPERATION_FAILED", 400);
          }
          const id = "student_leave_" + sha256Hex2(JSON.stringify([schoolId2, personId, requestId]));
          const prior = await getDoc("school_settings", id);
          if (prior) {
            if (prior.personId !== personId || prior.requestId !== requestId || prior.startDate !== startDate || prior.endDate !== endDate || prior.reason !== reason) {
              throw storageError("Leave request identity conflict", "SCRIPT_OPERATION_FAILED", 409);
            }
            return { projectId: schoolId2, success: true, leaveRequest: prior, duplicate: true };
          }
          const row = {
            schoolId: schoolId2,
            id,
            requestType: "student_leave",
            role: "student",
            ownerRole: "student",
            personId,
            documentId: person.id,
            studentId: person.id,
            studentName: person.name || "",
            studentClass: person.class || "",
            rollNo: person.rollNo || "",
            startDate,
            endDate,
            reason,
            status: "pending",
            requestId,
            submittedAt: now(),
            updatedAt: now()
          };
          await setDoc("school_settings", id, row);
          return { projectId: schoolId2, success: true, leaveRequest: row, duplicate: false };
        }
        throw storageError(`Unsupported mobile action: ${action}`, "SCRIPT_OPERATION_FAILED", 400);
      }
      __name(handleMobile, "handleMobile");
      return {
        async connectOAuth({ schoolId: schoolId2, refreshToken, accessToken = "", expectedEmail = "" }) {
          if (!SCHOOL_ID_RE2.test(String(schoolId2 || ""))) {
            throw storageError("Valid School ID is required.", "SCRIPT_IDENTITY_MISMATCH", 400);
          }
          if (typeof refreshToken !== "string" || refreshToken.trim().length < 10) {
            throw storageError("Google offline Drive access permission (refresh token) was not granted. Please connect again.", "SCRIPT_PERMISSION_DENIED", 400);
          }
          const verifiedToken = await refreshAccessToken(refreshToken, accessToken);
          const info = await fetchUserInfo(verifiedToken);
          const verifiedEmail = String(info.email || expectedEmail || "").trim();
          const rootFolderId = await ensureRootFolder(verifiedToken, schoolId2);
          await ensureSubfolder(verifiedToken, schoolId2, rootFolderId, "Saarthi_Records");
          return {
            success: true,
            schoolId: schoolId2,
            storageReady: true,
            mode: "oauth_drive",
            rootFolderId,
            googleEmail: verifiedEmail
          };
        },
        async execute({ schoolId: schoolId2, refreshToken, rootFolderId = "", googleEmail = "", body, lease = null }) {
          if (!SCHOOL_ID_RE2.test(String(schoolId2 || ""))) {
            throw storageError("Valid School ID is required.", "SCRIPT_IDENTITY_MISMATCH", 400);
          }
          return withSchoolLock(
            schoolId2,
            async () => withFreshDrive(refreshToken, async (token) => {
              const activeRootId = rootFolderId || await ensureRootFolder(token, schoolId2);
              const action = body?.action;
              if (action === "managed_health") {
                return {
                  success: true,
                  schoolId: schoolId2,
                  storageReady: true,
                  mode: "oauth_drive",
                  googleEmail: googleEmail || "",
                  rootFolderId: activeRootId,
                  recordSyncVersion: 2,
                  recordFieldPatchVersion: 1,
                  recordWriteBatchVersion: 1,
                  recordPointReadVersion: 1,
                  recordDeltaBatchVersion: 1,
                  recordDeltaRecordsVersion: 1,
                  recordChangeHeadsVersion: 1,
                  uploadResumableVersion: 1,
                  documentVersions: 1,
                  photoReceiptVersion: 1,
                  deleteEverywhereVersion: 1
                };
              }
              if (action === "managed_records") {
                if (body.operation === "read") {
                  return { success: true, schoolId: schoolId2, ...await readRecords(token, schoolId2, activeRootId, body) };
                }
                if (body.operation === "write" || body.operation === "delete") {
                  return { success: true, schoolId: schoolId2, ...await writeRecord(token, schoolId2, activeRootId, body) };
                }
                throw storageError("Invalid records operation", "SCRIPT_INVALID_SYNC_OPERATION", 400);
              }
              if (action === "managed_records_batch") {
                const ops = Array.isArray(body.operations) ? body.operations : [];
                const acknowledgements = [];
                const dirtyEntries = /* @__PURE__ */ new Map();
                for (const op of ops) {
                  try {
                    const res = await writeRecord(token, schoolId2, activeRootId, op, { deferSave: true });
                    const { _entry, ...ack } = res;
                    if (_entry) dirtyEntries.set(op.collection, _entry);
                    acknowledgements.push({ operationId: op.operationId, collection: op.collection, success: true, ...ack });
                  } catch (err) {
                    acknowledgements.push({ operationId: op.operationId, collection: op.collection, success: false, code: err.code || "SCRIPT_OPERATION_FAILED" });
                  }
                }
                for (const [col, entry] of dirtyEntries.entries()) {
                  try {
                    await saveCollectionStore(token, schoolId2, activeRootId, entry);
                  } catch (err) {
                    collectionCache.delete(`${schoolId2}:${col}`);
                    for (let i = 0; i < acknowledgements.length; i++) {
                      if (acknowledgements[i].collection === col && acknowledgements[i].success) {
                        acknowledgements[i] = { operationId: acknowledgements[i].operationId, success: false, code: err.code || "SCRIPT_OPERATION_FAILED" };
                      }
                    }
                  }
                }
                for (const ack of acknowledgements) delete ack.collection;
                return { success: true, schoolId: schoolId2, syncProtocol: 2, recordWriteBatchVersion: 1, acknowledgements };
              }
              if (action === "managed_delta") {
                const cols = Array.isArray(body.collections) ? body.collections : [];
                const knownRevisions = body.knownRevisions && typeof body.knownRevisions === "object" ? body.knownRevisions : {};
                const knownRecordRevisions = body.knownRecordRevisions && typeof body.knownRecordRevisions === "object" ? body.knownRecordRevisions : {};
                if (body.headOnly === true) {
                  const revisions = {};
                  for (const col of cols) {
                    if (!ALLOWED_COLLECTIONS.has(col)) continue;
                    const entry = await loadCollectionStore(token, schoolId2, activeRootId, col);
                    revisions[col] = entry.state.collectionRevision || "legacy";
                  }
                  return { success: true, schoolId: schoolId2, syncProtocol: 2, headOnly: true, revisions };
                }
                const changes = {};
                for (const col of cols) {
                  if (!ALLOWED_COLLECTIONS.has(col)) continue;
                  const checkpoint = knownRecordRevisions[col];
                  changes[col] = await readRecords(token, schoolId2, activeRootId, {
                    action: "managed_records",
                    operation: "read",
                    collection: col,
                    syncProtocol: 2,
                    knownRevision: knownRevisions[col],
                    ...checkpoint ? { knownRecordRevisions: checkpoint } : {}
                  });
                }
                return { success: true, schoolId: schoolId2, syncProtocol: 2, changes };
              }
              if (action === "managed_upload" || action === "managed_upload_receipt") {
                const bytes = Buffer.from(String(body.base64 || ""), "base64");
                if (!bytes.length || bytes.length > 20 * 1024 * 1024) {
                  throw storageError("File limit exceeded", "SCRIPT_INVALID_SYNC_OPERATION", 400);
                }
                const subName = body.kind === "studentDocument" ? "Student_Documents" : body.kind === "photo" ? "Student_Photos" : "School_Assets";
                const folderId = await ensureSubfolder(token, schoolId2, activeRootId, subName);
                const file = await uploadMultipart(token, {
                  name: String(body.name || `upload_${now()}`).slice(0, 200),
                  parents: [folderId],
                  mimeType: String(body.mime || "application/octet-stream"),
                  bytes,
                  appProperties: {
                    vidyaSaarthiSchoolId: schoolId2,
                    kind: String(body.kind || "upload"),
                    sha256: sha256Hex2(bytes)
                  }
                });
                return {
                  success: true,
                  schoolId: schoolId2,
                  fileId: file.id,
                  fileUrl: `https://drive.google.com/file/d/${file.id}/view`,
                  sha256: sha256Hex2(bytes),
                  sizeBytes: bytes.length
                };
              }
              if (action === "managed_upload_resumable") {
                const sessionKey = String(body.uploadKey || body.uploadId || "");
                const uploadKey = `${schoolId2}:${sessionKey}`;
                const subFolderForKind = /* @__PURE__ */ __name((k) => k === "studentDocument" ? "Student_Documents" : k === "photo" ? "Student_Photos" : "School_Assets", "subFolderForKind");
                if (body.operation === "begin" || body.operation === "start") {
                  const existing = resumableUploads.get(uploadKey);
                  if (body.operation === "begin" && existing) {
                    if (existing.committed) {
                      return {
                        success: true,
                        schoolId: schoolId2,
                        uploadResumableVersion: 1,
                        uploadKey: sessionKey,
                        sha256: existing.sha256,
                        sizeBytes: existing.sizeBytes,
                        offset: existing.sizeBytes,
                        committed: true,
                        fileId: existing.fileId,
                        fileUrl: existing.fileUrl
                      };
                    }
                    return {
                      success: true,
                      schoolId: schoolId2,
                      uploadResumableVersion: 1,
                      uploadKey: sessionKey,
                      sha256: existing.sha256,
                      sizeBytes: existing.sizeBytes,
                      offset: existing.totalBytes,
                      committed: false
                    };
                  }
                  const up = {
                    name: String(body.name || `upload_${now()}`).slice(0, 200),
                    mime: String(body.mime || "application/octet-stream"),
                    kind: String(body.kind || "upload"),
                    sha256: String(body.sha256 || ""),
                    sizeBytes: Number(body.sizeBytes || 0),
                    totalBytes: 0,
                    chunks: [],
                    committed: false
                  };
                  if (up.sizeBytes > 20 * 1024 * 1024) {
                    throw storageError("File limit exceeded", "SCRIPT_INVALID_SYNC_OPERATION", 400);
                  }
                  resumableUploads.set(uploadKey, up);
                  if (body.operation === "start") {
                    return { success: true, schoolId: schoolId2, started: true };
                  }
                  return {
                    success: true,
                    schoolId: schoolId2,
                    uploadResumableVersion: 1,
                    uploadKey: sessionKey,
                    sha256: up.sha256,
                    sizeBytes: up.sizeBytes,
                    offset: 0,
                    committed: false
                  };
                }
                if (body.operation === "part") {
                  let up = resumableUploads.get(uploadKey);
                  if (!up && body.uploadKey && Number(body.offset || 0) === 0) {
                    up = {
                      name: String(body.name || `upload_${now()}`).slice(0, 200),
                      mime: String(body.mime || "application/octet-stream"),
                      kind: String(body.kind || "upload"),
                      sha256: String(body.sha256 || ""),
                      sizeBytes: Number(body.sizeBytes || 0),
                      totalBytes: 0,
                      chunks: [],
                      committed: false
                    };
                    resumableUploads.set(uploadKey, up);
                  }
                  if (!up) throw storageError("Upload session missing", "SCRIPT_OPERATION_FAILED", 404);
                  if (up.committed && body.uploadKey) {
                    return {
                      success: true,
                      schoolId: schoolId2,
                      uploadResumableVersion: 1,
                      uploadKey: sessionKey,
                      sha256: up.sha256,
                      sizeBytes: up.sizeBytes,
                      offset: up.sizeBytes,
                      committed: true,
                      fileId: up.fileId,
                      fileUrl: up.fileUrl
                    };
                  }
                  const chunk = Buffer.from(String(body.base64 || ""), "base64");
                  if (body.chunkSha256 && sha256Hex2(chunk) !== String(body.chunkSha256)) {
                    throw storageError("Chunk hash mismatch", "SCRIPT_INVALID_SYNC_OPERATION", 400);
                  }
                  if (body.uploadKey && Number.isSafeInteger(body.offset) && body.offset < up.totalBytes) {
                    return {
                      success: true,
                      schoolId: schoolId2,
                      uploadResumableVersion: 1,
                      uploadKey: sessionKey,
                      sha256: up.sha256,
                      sizeBytes: up.sizeBytes,
                      offset: up.totalBytes,
                      committed: false
                    };
                  }
                  up.totalBytes = (up.totalBytes || 0) + chunk.length;
                  if (up.totalBytes > 20 * 1024 * 1024) {
                    resumableUploads.delete(uploadKey);
                    throw storageError("File limit exceeded", "SCRIPT_INVALID_SYNC_OPERATION", 400);
                  }
                  up.chunks.push(chunk);
                  if (!body.uploadKey) {
                    return { success: true, schoolId: schoolId2, received: true };
                  }
                  if (up.totalBytes < up.sizeBytes) {
                    return {
                      success: true,
                      schoolId: schoolId2,
                      uploadResumableVersion: 1,
                      uploadKey: sessionKey,
                      sha256: up.sha256,
                      sizeBytes: up.sizeBytes,
                      offset: up.totalBytes,
                      committed: false
                    };
                  }
                  const bytes = Buffer.concat(up.chunks);
                  if (up.sha256 && sha256Hex2(bytes) !== up.sha256) {
                    resumableUploads.delete(uploadKey);
                    throw storageError("Upload hash mismatch", "SCRIPT_INVALID_SYNC_OPERATION", 400);
                  }
                  const folderId = await ensureSubfolder(token, schoolId2, activeRootId, subFolderForKind(up.kind));
                  const file = await uploadMultipart(token, {
                    name: up.name,
                    parents: [folderId],
                    mimeType: up.mime,
                    bytes,
                    appProperties: { vidyaSaarthiSchoolId: schoolId2, kind: up.kind, sha256: sha256Hex2(bytes) }
                  });
                  up.committed = true;
                  up.fileId = file.id;
                  up.fileUrl = `https://drive.google.com/file/d/${file.id}/view`;
                  up.chunks = [];
                  return {
                    success: true,
                    schoolId: schoolId2,
                    uploadResumableVersion: 1,
                    uploadKey: sessionKey,
                    sha256: sha256Hex2(bytes),
                    sizeBytes: bytes.length,
                    offset: bytes.length,
                    committed: true,
                    fileId: file.id,
                    fileUrl: up.fileUrl
                  };
                }
                if (body.operation === "finish") {
                  const up = resumableUploads.get(uploadKey);
                  if (!up) throw storageError("Upload session missing", "SCRIPT_OPERATION_FAILED", 404);
                  resumableUploads.delete(uploadKey);
                  const bytes = Buffer.concat(up.chunks);
                  const folderId = await ensureSubfolder(token, schoolId2, activeRootId, subFolderForKind(up.kind));
                  const file = await uploadMultipart(token, {
                    name: up.name,
                    parents: [folderId],
                    mimeType: up.mime,
                    bytes,
                    appProperties: { vidyaSaarthiSchoolId: schoolId2, kind: up.kind, sha256: sha256Hex2(bytes) }
                  });
                  return {
                    success: true,
                    schoolId: schoolId2,
                    fileId: file.id,
                    fileUrl: `https://drive.google.com/file/d/${file.id}/view`,
                    sha256: sha256Hex2(bytes),
                    sizeBytes: bytes.length
                  };
                }
              }
              if (action === "managed_binary_download" || action === "managed_file") {
                const meta = await verifySchoolFile(token, schoolId2, body.fileId);
                const resp = await driveJson(token, `files/${encodeURIComponent(body.fileId)}?alt=media`, { rawResponse: true });
                const buf = Buffer.from(await resp.arrayBuffer());
                return {
                  success: true,
                  schoolId: schoolId2,
                  fileId: meta.id,
                  mime: meta.mimeType || "application/octet-stream",
                  base64: buf.toString("base64"),
                  sha256: sha256Hex2(buf),
                  sizeBytes: buf.length
                };
              }
              if (action === "managed_binary_inventory") {
                const q = `trashed = false and mimeType != 'application/vnd.google-apps.folder' and mimeType != 'application/json'`;
                const list = await driveJson(token, `files?q=${encodeURIComponent(q)}&fields=files(id,name,mimeType,size,appProperties)&pageSize=1000`);
                const files = (list.files || []).filter((f) => f?.appProperties?.vidyaSaarthiSchoolId === schoolId2).map((f) => ({ id: f.id, name: f.name, mime: f.mimeType, size: Number(f.size || 0) }));
                return { success: true, schoolId: schoolId2, files };
              }
              if (action === "managed_backup" || action === "managed_backup_snapshot") {
                const snapshot = {};
                for (const col of ALLOWED_COLLECTIONS) {
                  const entry = await loadCollectionStore(token, schoolId2, activeRootId, col);
                  if (Object.keys(entry.state.records).length > 0) {
                    snapshot[col] = entry.state.records;
                  }
                }
                const bytes = Buffer.from(
                  JSON.stringify({ schemaVersion: 3, schoolId: schoolId2, createdAt: new Date(now()).toISOString(), records: snapshot }),
                  "utf8"
                );
                const folderId = await ensureSubfolder(token, schoolId2, activeRootId, "Backups");
                const file = await uploadMultipart(token, {
                  name: `School_Backup_${now()}.json`,
                  parents: [folderId],
                  mimeType: "application/json",
                  bytes,
                  appProperties: { vidyaSaarthiSchoolId: schoolId2, kind: "backup" }
                });
                return {
                  success: true,
                  schoolId: schoolId2,
                  fileId: file.id,
                  fileUrl: `https://drive.google.com/file/d/${file.id}/view`
                };
              }
              if (action === "managed_restore") {
                await verifySchoolFile(token, schoolId2, body.fileId);
                const resp = await driveJson(token, `files/${encodeURIComponent(body.fileId)}?alt=media`, { rawResponse: true });
                const backup = await resp.json();
                if (backup?.schemaVersion !== 3 || backup?.schoolId !== schoolId2 || typeof backup?.records !== "object") {
                  throw storageError("Foreign or unsupported backup", "SCRIPT_IDENTITY_MISMATCH", 400);
                }
                let copied = 0;
                let skipped = 0;
                for (const [col, rows] of Object.entries(backup.records)) {
                  if (!ALLOWED_COLLECTIONS.has(col) || !rows || typeof rows !== "object") continue;
                  const entry = await loadCollectionStore(token, schoolId2, activeRootId, col);
                  for (const [id, data] of Object.entries(rows)) {
                    if (entry.state.records[id]) {
                      skipped++;
                      continue;
                    }
                    await writeRecord(token, schoolId2, activeRootId, {
                      operation: "write",
                      collection: col,
                      id,
                      data
                    });
                    copied++;
                  }
                }
                return { success: true, schoolId: schoolId2, copied, skipped };
              }
              if (action === "managed_mobile") {
                return { success: true, schoolId: schoolId2, ...await handleMobile(token, schoolId2, activeRootId, body.request || {}, lease, false) };
              }
              if (action === "managed_attendance_batch") {
                const ops = Array.isArray(body.operations) ? body.operations : [];
                const acknowledgements = [];
                for (const op of ops) {
                  try {
                    await handleMobile(token, schoolId2, activeRootId, { ...op.request || {}, action: "mobile_mark_attendance", operationId: op.operationId }, body.lease || lease, true);
                    acknowledgements.push({ operationId: op.operationId, success: true });
                  } catch (err) {
                    acknowledgements.push({ operationId: op.operationId, success: false, authoritative: err.status === 403 || err.status === 409 });
                  }
                }
                return { success: true, schoolId: schoolId2, acknowledgements, deferredCount: 0, partial: false };
              }
              if (action === "managed_summary") {
                const students = await loadCollectionStore(token, schoolId2, activeRootId, "students_directory");
                const studentCount = Object.values(students.state.records).filter((r) => r && !r._syncDeleted).length;
                return { success: true, schoolId: schoolId2, studentCount, driveBytes: 0, partial: false };
              }
              if (action === "managed_storage_quota") {
                const about = await driveJson(token, "about?fields=storageQuota");
                return { success: true, schoolId: schoolId2, quota: about.storageQuota || {} };
              }
              if (action === "managed_recycle") {
                const op = String(b.operation || "list");
                const serverNow = Date.now();
                if (op === "list") {
                  const col = String(b.collection || "students_directory");
                  const entry = await loadCollectionStore(token, schoolId2, activeRootId, col);
                  const rawEntries = [];
                  for (const [id, rec] of Object.entries(entry.state.records || {})) {
                    if (!rec || rec._syncDeleted !== true) continue;
                    const deletedAt = typeof rec.deletedAt === "number" ? rec.deletedAt : typeof rec.updatedAt === "number" ? rec.updatedAt : serverNow;
                    const recoverUntil = deletedAt + 30 * 864e5;
                    rawEntries.push({
                      collection: col,
                      id: String(id),
                      fileId: `${col}::${id}`,
                      name: rec.name || rec.studentName || rec.teacherName || rec.title || rec.receiptNo || String(id),
                      deletedRevision: String(rec._syncRevision || `deleted-${deletedAt}`),
                      deletedAt,
                      deletedBy: rec.deletedBy || rec.updatedBy || "School Admin",
                      recoverUntil,
                      status: recoverUntil > serverNow ? "recoverable" : "expired"
                    });
                  }
                  rawEntries.sort((a, b2) => b2.deletedAt - a.deletedAt);
                  const limited = rawEntries.slice(0, 25);
                  return {
                    success: true,
                    schoolId: schoolId2,
                    recycleVersion: 1,
                    serverNow,
                    partial: rawEntries.length > 25,
                    nextAfter: rawEntries.length > 25 ? limited[limited.length - 1].id : null,
                    entries: limited
                  };
                }
                if (op === "restore") {
                  const fileId = String(b.fileId || "");
                  const sep = fileId.indexOf("::");
                  if (sep <= 0) throw storageError("Invalid recycle target", "RECYCLE_INVALID_TARGET", 400);
                  const col = fileId.slice(0, sep);
                  const id = fileId.slice(sep + 2);
                  const entry = await loadCollectionStore(token, schoolId2, activeRootId, col);
                  const rec = entry.state.records[id];
                  if (!rec || rec._syncDeleted !== true) {
                    throw storageError("Deleted record not found in Recycle Bin", "RECYCLE_NOT_FOUND", 404);
                  }
                  const newRev = `rev-${serverNow}-${Math.random().toString(36).slice(2, 8)}`;
                  delete rec._syncDeleted;
                  delete rec._syncDeletedOwner;
                  rec.deleted = false;
                  rec._syncRevision = newRev;
                  rec._syncRecycleRestoreId = String(b.operationId || "");
                  rec.updatedAt = serverNow;
                  entry.state.collectionRevision = newRev;
                  await saveCollectionStore(token, schoolId2, activeRootId, entry);
                  return {
                    success: true,
                    schoolId: schoolId2,
                    restored: true,
                    syncProtocol: 2,
                    collection: col,
                    id,
                    recordRevision: newRev
                  };
                }
                return { success: true, schoolId: schoolId2, entries: [] };
              }
              if (action === "managed_view") {
                const viewMap = [
                  ["exams", ["exams"]],
                  ["examResults", ["exam_center_results", "exam_results"]],
                  ["fee_settings", ["fee_settings"]],
                  ["fee_ledger", ["fee_ledger"]],
                  ["fee_payments", ["fee_payments"]],
                  ["school_notices", ["school_notices"]],
                  ["school_config", ["school_config"]],
                  ["school_settings", ["school_settings"]]
                ];
                const known = body.knownRevisions && typeof body.knownRevisions === "object" ? body.knownRevisions : {};
                const groups = {};
                const revisions = {};
                for (const [groupKey, cols] of viewMap) {
                  const merged = {};
                  const revParts = [];
                  for (const col of cols) {
                    const entry = await loadCollectionStore(token, schoolId2, activeRootId, col);
                    revParts.push(entry.state.collectionRevision || "legacy");
                    for (const [id, rec] of Object.entries(entry.state.records || {})) {
                      if (rec && !rec._syncDeleted && !rec.deleted) {
                        merged[id] = { ...rec, id, schoolId: schoolId2 };
                      }
                    }
                  }
                  const rev = sha256Hex2(revParts.join("|"));
                  revisions[groupKey] = rev;
                  if (known[groupKey] === rev) continue;
                  const allRows = Object.values(merged);
                  groups[groupKey] = { rows: allRows.slice(0, 100), count: allRows.length };
                }
                return { success: true, schoolId: schoolId2, groups, revisions };
              }
              throw storageError(`Unknown managed storage action: ${action}`, "SCRIPT_OPERATION_FAILED", 400);
            })
          );
        }
      };
    }
    __name(createOAuthDriveStorage, "createOAuthDriveStorage");
    module.exports = { createOAuthDriveStorage, ALLOWED_COLLECTIONS };
  }
});

// ../functions/mobile-login-otp.js
var require_mobile_login_otp = __commonJS({
  "../functions/mobile-login-otp.js"(exports, module) {
    "use strict";
    var { createCipheriv, createDecipheriv, createHmac, randomBytes: randomBytes2, randomInt, timingSafeEqual } = require_node_crypto();
    var TTL = 5 * 6e4;
    var RESEND_WAIT = 6e4;
    var SCHOOL_OTP_COOLDOWN_MS = 10 * 6e4;
    var SCHOOL_OTP_WINDOW_MS = 24 * 60 * 6e4;
    var SCHOOL_OTP_MAX_PER_24H = 3;
    var ROLES = /* @__PURE__ */ new Set(["student", "teacher", "office_staff", "other_staff"]);
    var CHANNELS = /* @__PURE__ */ new Set(["email", "school"]);
    var ALLOWED_EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
    function refuse(status, code, message) {
      throw Object.assign(new Error(message), { status, code, publicMessage: true });
    }
    __name(refuse, "refuse");
    function schoolDay(at) {
      return new Date(at + 198e5).toISOString().slice(0, 10);
    }
    __name(schoolDay, "schoolDay");
    function createMobileLoginOtp({ db, secret, sendEmail, now = Date.now }) {
      if (!/^[a-f0-9]{64}$/i.test(secret || "")) {
        throw new Error("Mobile login OTP secret is not configured");
      }
      const key = Buffer.from(secret, "hex");
      const hash = /* @__PURE__ */ __name((...parts) => createHmac("sha256", key).update(JSON.stringify(parts)).digest("hex"), "hash");
      function principalRef(principal) {
        if (!/^vs-[a-f0-9]{32}$/.test(principal?.schoolId || "") || !ROLES.has(principal.role) || typeof principal.personId !== "string" || !principal.personId || principal.personId.length > 200) throw new Error("Verified school member required");
        return db.doc("mobile_login_otp/" + hash("principal", principal.schoolId, principal.role, principal.personId));
      }
      __name(principalRef, "principalRef");
      function seal(code, requestId) {
        const iv = randomBytes2(12);
        const cipher = createCipheriv("aes-256-gcm", key, iv);
        cipher.setAAD(Buffer.from("school-otp:" + requestId));
        const body = Buffer.concat([cipher.update(code, "utf8"), cipher.final()]);
        return [iv, cipher.getAuthTag(), body].map((value) => value.toString("base64")).join(".");
      }
      __name(seal, "seal");
      function unseal(value, requestId) {
        const [iv, tag, body] = value.split(".").map((part) => Buffer.from(part, "base64"));
        const cipher = createDecipheriv("aes-256-gcm", key, iv);
        cipher.setAAD(Buffer.from("school-otp:" + requestId));
        cipher.setAuthTag(tag);
        return Buffer.concat([cipher.update(body), cipher.final()]).toString("utf8");
      }
      __name(unseal, "unseal");
      async function request({ principal, channel, installationId }) {
        if (!CHANNELS.has(channel) || !/^[a-f0-9]{32,128}$/i.test(installationId || "")) {
          refuse(400, "INVALID_OTP_REQUEST", "Invalid login code request.");
        }
        const email = String(principal?.email || "").trim().toLowerCase();
        if (channel === "email" && (!ALLOWED_EMAIL.test(email) || !sendEmail)) {
          refuse(409, "EMAIL_OTP_UNAVAILABLE", "Email OTP is unavailable for this school record.");
        }
        const ref = principalRef(principal);
        const at = now(), day = schoolDay(at);
        const quota = db.doc("mobile_login_otp_quota/brevo-" + day);
        const code = String(randomInt(0, 1e6)).padStart(6, "0");
        const requestId = randomBytes2(16).toString("hex");
        let resendWaitMs = RESEND_WAIT;
        await db.runTransaction(async (tx) => {
          const old = (await tx.get(ref)).data() || {};
          const counter = old.day === day ? old[channel] || 0 : 0;
          let schoolWindowStartAt = old.schoolWindowStartAt ?? null;
          let schoolWindowCount = old.schoolWindowCount || 0;
          let lastSchoolRequestAt = old.lastSchoolRequestAt ?? null;
          if (channel === "school") {
            resendWaitMs = SCHOOL_OTP_COOLDOWN_MS;
            if (schoolWindowStartAt == null || at >= schoolWindowStartAt + SCHOOL_OTP_WINDOW_MS) {
              schoolWindowStartAt = at;
              schoolWindowCount = 0;
            }
            if (schoolWindowCount >= SCHOOL_OTP_MAX_PER_24H) {
              refuse(429, "OTP_SCHOOL_24H_LIMIT", "School OTP limit (3) reached. Try again 24 hours after your first OTP.");
            }
            if (lastSchoolRequestAt != null && at < lastSchoolRequestAt + SCHOOL_OTP_COOLDOWN_MS) {
              const mins = Math.ceil((lastSchoolRequestAt + SCHOOL_OTP_COOLDOWN_MS - at) / 6e4);
              refuse(429, "OTP_SCHOOL_COOLDOWN", `Wait ${mins} minute(s) before requesting another School OTP.`);
            }
            schoolWindowCount += 1;
            lastSchoolRequestAt = at;
          } else {
            if (at < (old.lastRequestAt ?? -RESEND_WAIT) + RESEND_WAIT) {
              refuse(429, "OTP_RESEND_WAIT", "Wait 60 seconds before requesting another code.");
            }
            if (counter >= 4) refuse(429, "OTP_PERSON_DAILY_LIMIT", "Daily limit for this code type reached.");
          }
          if (channel === "email") {
            const usage = (await tx.get(quota)).data()?.count || 0;
            if (usage >= 300) refuse(429, "OTP_EMAIL_QUOTA", "Daily email limit reached. School code is available on campus.");
            tx.set(quota, { count: usage + 1, updatedAt: at });
          }
          tx.set(ref, {
            schoolId: principal.schoolId,
            role: principal.role,
            personId: principal.personId,
            displayName: String(principal.name || "").slice(0, 160),
            day,
            email: (old.day === day ? old.email || 0 : 0) + (channel === "email" ? 1 : 0),
            school: (old.day === day ? old.school || 0 : 0) + (channel === "school" ? 1 : 0),
            schoolWindowStartAt,
            schoolWindowCount,
            lastSchoolRequestAt,
            lastRequestAt: at,
            channel,
            requestId,
            expiresAt: at + TTL,
            installationHash: hash("installation", installationId),
            codeHash: hash("otp", requestId, code),
            attempts: 0,
            sealedSchoolCode: channel === "school" ? seal(code, requestId) : null
          });
        });
        if (channel === "email") await sendEmail({ email, code });
        return { requestId, expiresAt: at + TTL, resendAfter: at + resendWaitMs };
      }
      __name(request, "request");
      async function revealSchoolCode({ schoolId: schoolId2, principal, requestId }) {
        if (principal?.schoolId !== schoolId2) refuse(403, "OTP_SCHOOL_MISMATCH", "School request is unavailable.");
        const row = (await principalRef(principal).get()).data();
        if (!row || row.channel !== "school" || row.requestId !== requestId || row.expiresAt <= now() || row.attempts >= 5 || !row.sealedSchoolCode) {
          refuse(409, "OTP_EXPIRED", "School code is no longer available.");
        }
        return { code: unseal(row.sealedSchoolCode, requestId), expiresAt: row.expiresAt };
      }
      __name(revealSchoolCode, "revealSchoolCode");
      async function verify({ principal, installationId, requestId, code }) {
        if (!/^\d{6}$/.test(code || "") || !/^[a-f0-9]{32,128}$/i.test(installationId || "")) {
          refuse(400, "INVALID_OTP", "Enter a valid six-digit code.");
        }
        const ref = principalRef(principal);
        const accepted = await db.runTransaction(async (tx) => {
          const row = (await tx.get(ref)).data();
          if (!row || row.requestId !== requestId || row.expiresAt <= now() || row.attempts >= 5 || !row.codeHash || row.installationHash !== hash("installation", installationId)) return false;
          const expected = Buffer.from(hash("otp", requestId, code), "hex");
          const actual = Buffer.from(row.codeHash, "hex");
          const matched = actual.length === expected.length && timingSafeEqual(actual, expected);
          tx.set(ref, matched || row.attempts === 4 ? { attempts: row.attempts + 1, codeHash: null, sealedSchoolCode: null } : { attempts: row.attempts + 1 }, { merge: true });
          return matched;
        });
        if (!accepted) refuse(403, "OTP_REJECTED", "Code is incorrect, expired, or already used.");
      }
      __name(verify, "verify");
      async function listSchoolCodes(schoolId2) {
        const snapshot = await db.collection("mobile_login_otp").where("schoolId", "==", schoolId2).get();
        return snapshot.docs.map((doc) => doc.data()).filter((row) => row.channel === "school" && row.expiresAt > now() && row.attempts < 5 && row.sealedSchoolCode).map(({ role, personId, displayName, requestId, expiresAt }) => ({ role, personId, displayName, requestId, expiresAt })).sort((a, b2) => a.expiresAt - b2.expiresAt);
      }
      __name(listSchoolCodes, "listSchoolCodes");
      return { request, verify, revealSchoolCode, listSchoolCodes };
    }
    __name(createMobileLoginOtp, "createMobileLoginOtp");
    function createBrevoLoginSender({ apiKey, sender, fetchImpl = fetch }) {
      if (!apiKey || !ALLOWED_EMAIL.test(sender || "")) throw new Error("Brevo sender is not configured");
      return async ({ email, code }) => {
        const reply = await fetchImpl("https://api.brevo.com/v3/smtp/email", {
          method: "POST",
          headers: { "api-key": apiKey, "Content-Type": "application/json" },
          body: JSON.stringify({
            sender: { email: sender, name: "Vidya Saarthi" },
            to: [{ email }],
            subject: "Your Vidya Saarthi login code",
            textContent: "Your login code is " + code + ". It expires in 5 minutes."
          }),
          signal: AbortSignal.timeout(1e4)
        }).catch(() => {
          refuse(503, "OTP_EMAIL_SEND_FAILED", "The email code could not be sent.");
        });
        if (reply.status === 429) refuse(429, "OTP_EMAIL_QUOTA", "Email sending is temporarily limited. Request a school code on campus.");
        if (!reply.ok) refuse(503, "OTP_EMAIL_SEND_FAILED", "The email code could not be sent.");
      };
    }
    __name(createBrevoLoginSender, "createBrevoLoginSender");
    module.exports = { createMobileLoginOtp, createBrevoLoginSender };
  }
});

// ../functions/global-id-card-fonts.js
var require_global_id_card_fonts = __commonJS({
  "../functions/global-id-card-fonts.js"(exports, module) {
    "use strict";
    var idCardFontIds = /* @__PURE__ */ new Set(["sans", "noto-bengali", "noto-devanagari", "mono", "arimo", "cascadia-code", "cascadia-code-semibold", "carlito", "serif", "roboto", "roboto-mono", "open-sans", "poppins", "montserrat", "lora", "anton", "abril-fatface", "pacifico", "lobster", "bungee", "oswald", "raleway", "great-vibes", "dancing-script", "black-ops-one", "fredoka", "amiri", "libre-baskerville", "lexend", "comfortaa", "exo-2", "playfair-display", "cinzel", "teko", "yanone"]);
    module.exports = { idCardFontIds };
  }
});

// ../functions/global-id-card-mapping.js
var require_global_id_card_mapping = __commonJS({
  "../functions/global-id-card-mapping.js"(exports, module) {
    "use strict";
    var { idCardFontIds } = require_global_id_card_fonts();
    var fields = /* @__PURE__ */ new Set(["", "__static", "schoolName", "schoolAddress", "schoolLocation", "schoolEmail", "schoolContactNo", "name", "parentName", "dob", "class", "section", "rollNo", "designation", "subject", "contact", "email", "address", "pinCode", "district", "state", "country", "session", "employeeId", "bloodGroup", "emergencyContact", "academicSession", "confirmedUniversalStudentUid", "logo", "photo", "signature", "seal", "qr"]);
    var images = /* @__PURE__ */ new Set(["logo", "photo", "signature", "seal"]);
    var bad = /* @__PURE__ */ __name(() => {
      throw Object.assign(Error("Invalid mapping geometry or formatting"), { status: 400, publicMessage: true });
    }, "bad");
    function sanitizeMapping(slots, pages) {
      if (!Array.isArray(slots) || slots.length > 128 || !Array.isArray(pages) || pages.length < 1 || pages.length > 2) bad();
      const keys = /* @__PURE__ */ new Set();
      return slots.map((s) => {
        if (!s || !fields.has(s.key)) bad();
        const p = pages.find((p2) => p2.side === s.side);
        if (!p || !Number.isFinite(p.canvasWidth) || !Number.isFinite(p.canvasHeight)) bad();
        const key = s.side + ":" + s.key;
        if (s.key && s.key !== "__static" && keys.has(key)) bad();
        keys.add(key);
        const result = { key: s.key, side: s.side, kind: images.has(s.key) || !s.key || s.key === "__static" ? "image" : s.key === "qr" ? "qr" : "text" };
        for (const prefix of ["", "sample_"]) {
          const x = s[prefix + "x"] ?? s.x, y = s[prefix + "y"] ?? s.y, w = s[prefix + "width"] ?? s.width, h = s[prefix + "height"] ?? s.height;
          if (![x, y, w, h].every((v) => typeof v === "number" && Number.isFinite(v)) || x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > p.canvasWidth + 1e-6 || y + h > p.canvasHeight + 1e-6) bad();
          Object.assign(result, { [prefix + "x"]: x, [prefix + "y"]: y, [prefix + "width"]: Math.min(w, p.canvasWidth - x), [prefix + "height"]: Math.min(h, p.canvasHeight - y) });
        }
        if (s.fontSize != null) {
          if (typeof s.fontSize !== "number" || !Number.isFinite(s.fontSize) || s.fontSize < 6 || s.fontSize > 72) bad();
          result.fontSize = s.fontSize;
        }
        if (s.textColor != null) {
          if (typeof s.textColor !== "string" || !/^#[0-9a-f]{6}$/i.test(s.textColor)) bad();
          result.textColor = s.textColor;
        }
        if (s.align != null) {
          if (!["left", "center", "right"].includes(s.align)) bad();
          result.align = s.align;
        }
        result.rotation = result.kind === "text" && s.rotation === -90 ? -90 : 0;
        result.oval = result.kind === "image" && s.oval === true;
        result.sampleOval = s.sampleOval === true;
        result.bold = result.kind === "text" && s.bold === true;
        if (s.textCase !== void 0 && (!["original", "upper", "lower"].includes(s.textCase) || s.textCase !== "original" && (result.kind !== "text" || ["confirmedUniversalStudentUid", "employeeId"].includes(s.key)))) bad();
        if (result.kind === "text") {
          if (s.textCase && s.textCase !== "original") result.textCase = s.textCase;
          if (s.fontFamily != null) {
            if (!idCardFontIds.has(s.fontFamily)) bad();
            result.fontFamily = s.fontFamily;
          }
          for (const flag of ["italic", "underline"]) {
            if (s[flag] != null && typeof s[flag] !== "boolean") bad();
            if (s[flag] === true) result[flag] = true;
          }
        }
        result.wrap = result.kind === "text" && s.wrap === true;
        result.roleConfidence = s.roleConfidence === "low" ? "low" : "medium";
        result.manual = s.manual === true;
        return result;
      });
    }
    __name(sanitizeMapping, "sanitizeMapping");
    module.exports = { sanitizeMapping };
  }
});

// ../functions/global-id-card-package.js
var require_global_id_card_package = __commonJS({
  "../functions/global-id-card-package.js"(exports, module) {
    "use strict";
    var { idCardFontIds } = require_global_id_card_fonts();
    var { createHash } = require_node_crypto();
    var MAX = 8 * 1024 * 1024;
    var hash = /* @__PURE__ */ __name((b2) => createHash("sha256").update(b2).digest("hex"), "hash");
    var bad = /* @__PURE__ */ __name((message) => {
      throw Object.assign(Error(message), { status: 400, publicMessage: true });
    }, "bad");
    var fields = /* @__PURE__ */ new Set(["schoolName", "schoolAddress", "schoolLocation", "schoolEmail", "schoolContactNo", "name", "parentName", "dob", "class", "section", "rollNo", "designation", "subject", "contact", "email", "address", "pinCode", "district", "state", "country", "session", "employeeId", "bloodGroup", "emergencyContact", "academicSession", "confirmedUniversalStudentUid", "logo", "photo", "signature", "seal", "qr"]);
    var images = /* @__PURE__ */ new Set(["logo", "photo", "signature", "seal"]);
    var labels = /* @__PURE__ */ new Set(["", ": ", ":", "Name: ", "Father Name: ", "Father/Guardian: ", "Guardian: ", "D.O.B: ", "DOB: ", "Class: ", "Roll No: ", "Phone: ", "Contact: ", "Address: ", "PIN: ", "District: ", "State: ", "Country: ", "Designation: ", "Subject: ", "Employee ID: ", "Student ID - ", "School: ", "Town/Vill - ", "P.O - ", "PIN - ", "Dist - "]);
    var finite = /* @__PURE__ */ __name((v, min, max) => typeof v === "number" && Number.isFinite(v) && v >= min && v <= max, "finite");
    function png(raw, w, h) {
      if (typeof raw !== "string" || raw.length > Math.ceil(MAX / 3) * 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(raw)) bad("Invalid clean artwork");
      const b2 = Buffer.from(raw, "base64");
      if (b2.length < 45 || b2.length > MAX || b2.toString("base64") !== raw || b2.subarray(0, 8).toString("hex") !== "89504e470d0a1a0a") bad("Only bounded PNG artwork is accepted");
      let offset = 8, header = false, pixels = false, end = false;
      while (offset + 12 <= b2.length) {
        const n = b2.readUInt32BE(offset), type = b2.toString("ascii", offset + 4, offset + 8);
        if (n > b2.length - offset - 12) bad("Truncated PNG");
        if (!header) {
          if (type !== "IHDR" || n !== 13) bad("Invalid PNG header");
          const pw = b2.readUInt32BE(offset + 8), ph = b2.readUInt32BE(offset + 12);
          if (!pw || !ph || pw * ph > 2e7 || Math.abs(pw / ph - w / h) > 0.01) bad("Artwork dimensions do not match card");
          header = true;
        }
        if (type === "IDAT" && n > 0) pixels = true;
        offset += n + 12;
        if (type === "IEND") {
          end = n === 0 && offset === b2.length;
          break;
        }
      }
      if (!pixels || !end) bad("Incomplete PNG");
      return raw;
    }
    __name(png, "png");
    function validatePackage(input, id, { allowTextTruncation = false } = {}) {
      if (!input || typeof input !== "object" || Array.isArray(input) || Object.keys(input).some((k) => !["manifest", "backgrounds"].includes(k))) bad("Invalid package");
      const m = input.manifest;
      if (!m || m.id !== id || m.version !== 1 || !Array.isArray(m.regions) || m.regions.length < 2 || m.regions.length > 128) bad("Invalid manifest identity");
      const { canvasWidth: w, canvasHeight: h, printWidthMm: pw, printHeightMm: ph } = m;
      if (!finite(w, 1, 1e4) || !finite(h, 1, 1e4) || !finite(pw, 1, 150) || !finite(ph, 1, 150) || Math.abs(w / h - pw / ph) > 0.01) bad("Invalid physical dimensions");
      const keys = /* @__PURE__ */ new Set();
      const regions = m.regions.map((r) => {
        if (!r || !fields.has(r.key) || !["front", "back"].includes(r.side) || r.kind !== (images.has(r.key) ? "image" : r.key === "qr" ? "qr" : "text")) bad("Unsupported field or type");
        const key = r.side + ":" + r.key;
        if (keys.has(key) || !finite(r.x, 0, w) || !finite(r.y, 0, h) || !finite(r.width, 0.01, w - r.x) || !finite(r.height, 0.01, h - r.y)) bad("Duplicate or overflowing region");
        keys.add(key);
        const fontSize = r.fontSize ?? 12, minFontSize = r.minFontSize ?? 8, padding = r.padding ?? 0;
        const maxLines = r.maxLines ?? 1, wrap = r.wrap === true, rotation = r.rotation ?? 0, fit = r.fit ?? "contain", shape = r.shape ?? "rect";
        if (r.fontFamily !== void 0 && !idCardFontIds.has(r.fontFamily)) bad("Invalid font family");
        for (const flag of ["italic", "underline"]) if (r[flag] !== void 0 && typeof r[flag] !== "boolean") bad("Invalid text style");
        if (r.bold !== void 0 && typeof r.bold !== "boolean") bad("Invalid font weight");
        if (r.textCase !== void 0 && (!["original", "upper", "lower"].includes(r.textCase) || r.textCase !== "original" && (r.kind !== "text" || ["confirmedUniversalStudentUid", "employeeId"].includes(r.key)))) bad("Invalid text case");
        if (!labels.has(r.label ?? "") || !finite(fontSize, 6, 72) || !finite(minFontSize, 6, fontSize) || !finite(padding, 0, Math.min(r.width, r.height) / 2) || padding * 2 >= Math.min(r.width, r.height) || !Number.isInteger(maxLines) || maxLines < 1 || maxLines > 12 || !wrap && maxLines !== 1 || ![0, -90].includes(rotation) || rotation !== 0 && r.kind !== "text" || !["rect", "oval"].includes(shape) || shape === "oval" && r.kind !== "image" || !["contain", "cover"].includes(fit) || ["logo", "signature", "seal"].includes(r.key) && fit !== "contain" || !["left", "center", "right"].includes(r.align ?? "left") || !["ellipsis", "error"].includes(r.overflow ?? "ellipsis") || !/^#[0-9a-fA-F]{6}$/.test(r.textColor ?? "#000000") || !finite(r.focusX ?? 0.5, 0, 1) || !finite(r.focusY ?? 0.35, 0, 1)) bad("Invalid region formatting");
        if (!allowTextTruncation && r.kind === "text" && r.overflow !== void 0 && r.overflow !== "error") bad("Text truncation is not allowed in new ID templates: " + r.key);
        if (r.key === "qr" && (Math.min(r.width, r.height) * pw / w < 12 || Math.min(r.width, r.height) < 8)) bad("QR region too small");
        if (r.key === "photo" && (r.width * pw / w < 8 || r.height * ph / h < 10)) bad("Photo region too small");
        const allowOverlapWith = r.allowOverlapWith ?? [];
        if (!Array.isArray(allowOverlapWith) || allowOverlapWith.length >= m.regions.length || new Set(allowOverlapWith).size !== allowOverlapWith.length || allowOverlapWith.some((k) => k === r.key || k === "qr" || !fields.has(k)) || r.key === "qr" && allowOverlapWith.length) bad("Invalid overlap exception");
        return {
          key: r.key,
          side: r.side,
          kind: r.kind,
          x: r.x,
          y: r.y,
          width: r.width,
          height: r.height,
          ...r.kind === "text" && r.fontFamily && r.fontFamily !== "sans" ? { fontFamily: r.fontFamily } : {},
          ...r.kind === "text" && r.italic === true ? { italic: true } : {},
          ...r.kind === "text" && r.underline === true ? { underline: true } : {},
          ...r.kind === "text" && r.textCase && r.textCase !== "original" ? { textCase: r.textCase } : {},
          ...allowOverlapWith.length ? { allowOverlapWith } : {},
          label: r.label ?? "",
          fontSize,
          minFontSize,
          padding,
          wrap,
          maxLines,
          rotation,
          fit,
          shape,
          align: r.align ?? "left",
          ...r.kind === "text" && allowTextTruncation && r.overflow === "ellipsis" ? { textFitWarningAccepted: true } : {},
          overflow: r.kind === "text" && !allowTextTruncation ? "error" : r.overflow ?? "error",
          textColor: r.textColor ?? "#000000",
          bold: r.kind === "text" && r.bold === true,
          focusX: r.focusX ?? 0.5,
          focusY: r.focusY ?? 0.35,
          required: r.required === true && r.key !== "confirmedUniversalStudentUid"
        };
      });
      if (!keys.has("front:name") || !regions.some((r) => r.key === "qr")) bad("Name and authentication QR required");
      for (const a of regions) for (const key of a.allowOverlapWith ?? []) {
        const b2 = regions.find((r) => r.side === a.side && r.key === key);
        if (!b2?.allowOverlapWith?.includes(a.key)) bad("Invalid overlap exception reference");
      }
      for (let i = 0; i < regions.length; i++) for (const b2 of regions.slice(i + 1)) {
        const a = regions[i];
        if (a.side === b2.side && a.x < b2.x + b2.width && b2.x < a.x + a.width && a.y < b2.y + b2.height && b2.y < a.y + a.height && !(a.allowOverlapWith?.includes(b2.key) && b2.allowOverlapWith?.includes(a.key))) bad("Overlapping template regions");
      }
      const back = regions.some((r) => r.side === "back"), bg = input.backgrounds;
      if (!bg || typeof bg !== "object" || Array.isArray(bg) || Object.keys(bg).some((k) => !["front", "back"].includes(k)) || !!bg.back !== back) bad("Artwork sides must match manifest");
      const clean = {
        manifest: { id, version: 1, canvasWidth: w, canvasHeight: h, printWidthMm: pw, printHeightMm: ph, regions },
        backgrounds: { front: png(bg.front, w, h), ...back ? { back: png(bg.back, w, h) } : {} }
      };
      const bytes = Buffer.from(JSON.stringify(clean));
      if (bytes.length > MAX) bad("Clean package exceeds 8 MiB");
      return { bytes, sha256: hash(bytes), clean };
    }
    __name(validatePackage, "validatePackage");
    function verifySourceGeometry(clean, pages) {
      if (!Array.isArray(pages) || pages.length < 1 || pages.length > 2) bad("Source analysis required");
      const m = clean.manifest, hasBack = Boolean(clean.backgrounds.back);
      if (hasBack !== (pages.length === 2)) bad("Package side count differs from original PDF");
      const seen = /* @__PURE__ */ new Set();
      for (const page of pages) {
        if (!["front", "back"].includes(page.side) || seen.has(page.side) || !Number.isFinite(page.printWidthMm) || !Number.isFinite(page.printHeightMm) || Math.abs(page.printWidthMm - m.printWidthMm) > 0.1 || Math.abs(page.printHeightMm - m.printHeightMm) > 0.1) bad("Package physical dimensions differ from original PDF");
        seen.add(page.side);
      }
      if (!seen.has("front") || hasBack && !seen.has("back")) bad("Original PDF side identity mismatch");
    }
    __name(verifySourceGeometry, "verifySourceGeometry");
    module.exports = { validatePackage, verifySourceGeometry, hash };
  }
});

// node-built-in-modules:node:child_process
import libDefault3 from "node:child_process";
var require_node_child_process = __commonJS({
  "node-built-in-modules:node:child_process"(exports, module) {
    module.exports = libDefault3;
  }
});

// node-built-in-modules:node:fs/promises
import libDefault4 from "node:fs/promises";
var require_promises = __commonJS({
  "node-built-in-modules:node:fs/promises"(exports, module) {
    module.exports = libDefault4;
  }
});

// node-built-in-modules:node:os
import libDefault5 from "node:os";
var require_node_os = __commonJS({
  "node-built-in-modules:node:os"(exports, module) {
    module.exports = libDefault5;
  }
});

// node-built-in-modules:node:path
import libDefault6 from "node:path";
var require_node_path = __commonJS({
  "node-built-in-modules:node:path"(exports, module) {
    module.exports = libDefault6;
  }
});

// ../functions/global-id-card-ocr.js
var require_global_id_card_ocr = __commonJS({
  "../functions/global-id-card-ocr.js"(exports, module) {
    "use strict";
    var { execFile } = require_node_child_process();
    var { promisify } = require_node_util();
    var { mkdtemp, writeFile, rm } = require_promises();
    var { join } = require_node_path();
    var { tmpdir } = require_node_os();
    var run = promisify(execFile);
    var busy = false;
    var esc = /* @__PURE__ */ __name((s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&apos;"), "esc");
    function toPageXml(result, page) {
      if (!result || !Number.isInteger(result.width) || !Number.isInteger(result.height) || result.width < 1 || result.height < 1 || result.width * result.height > 6e6 || !Array.isArray(result.words)) throw Error("invalid OCR geometry");
      const sx = page.canvasWidth / result.width, sy = page.canvasHeight / result.height;
      const words = result.words.slice(0, 1024).flatMap((w) => {
        const b2 = w.bbox;
        if (typeof w.text !== "string" || w.text.length > 120 || !b2 || ![b2.x0, b2.y0, b2.x1, b2.y1, w.confidence].every(Number.isFinite) || w.confidence < 50 || b2.x0 < 0 || b2.y0 < 0 || b2.x1 > b2.x0 + result.width || b2.x1 > result.width || b2.y1 > result.height || b2.x1 <= b2.x0 || b2.y1 <= b2.y0) return [];
        return ['<word xMin="' + (b2.x0 * sx).toFixed(5) + '" yMin="' + (b2.y0 * sy).toFixed(5) + '" xMax="' + Math.min(page.canvasWidth, b2.x1 * sx).toFixed(5) + '" yMax="' + Math.min(page.canvasHeight, b2.y1 * sy).toFixed(5) + '">' + esc(w.text.trim()) + "</word>"];
      });
      return '<page width="' + page.canvasWidth + '" height="' + page.canvasHeight + '">' + words.join("") + "</page>";
    }
    __name(toPageXml, "toPageXml");
    async function recognize(png, mode = "all") {
      if (busy) throw Error("OCR busy");
      busy = true;
      let dir;
      try {
        dir = await mkdtemp(join(tmpdir(), "saarthi-id-ocr-"));
        const input = join(dir, "page.png");
        await writeFile(input, png, { mode: 384 });
        const { stdout } = await run(
          process.execPath,
          ["--max-old-space-size=128", join(__dirname, "../oauth-broker/id-ocr-worker.cjs"), input, mode],
          { cwd: dir, timeout: 3e4, maxBuffer: 512 * 1024, env: { PATH: "/usr/bin:/bin", LANG: "C", HOME: dir, TMPDIR: dir } }
        );
        return JSON.parse(stdout);
      } catch (e) {
        const phase = String(e?.stderr || "").match(/OCR_SAFE_PHASE ([a-z_]+)/)?.[1] || "unknown";
        const safe = Object.assign(Error("OCR process failed"), { phase, signal: e?.signal || null, killed: e?.killed === true, exitCode: typeof e?.code === "number" ? e.code : null });
        throw safe;
      } finally {
        try {
          if (dir) await rm(dir, { recursive: true, force: true });
        } finally {
          busy = false;
        }
      }
    }
    __name(recognize, "recognize");
    function preferredScript(words) {
      const text = words.map((w) => w.text).join(" ");
      const count = /* @__PURE__ */ __name((re) => (text.match(re) || []).length, "count");
      const hindi = count(/[\u0900-\u097f]/g), eastern = count(/[\u0980-\u09ff]/g);
      if (hindi >= 3 && hindi > eastern) return "hin";
      if (eastern >= 3 && eastern > hindi) return /[ৰৱ]/u.test(text) ? "asm" : "ben";
      return null;
    }
    __name(preferredScript, "preferredScript");
    module.exports = { recognize, toPageXml, preferredScript };
  }
});

// ../functions/global-id-card-analysis.js
var require_global_id_card_analysis = __commonJS({
  "../functions/global-id-card-analysis.js"(exports, module) {
    "use strict";
    var { execFile } = require_node_child_process();
    var { promisify } = require_node_util();
    var { mkdtemp, writeFile, readFile, stat, readdir, rm } = require_promises();
    var { tmpdir } = require_node_os();
    var { join, dirname } = require_node_path();
    var runRaw = promisify(execFile);
    var activeSandboxJob = false;
    async function run(executable, args, options) {
      if (process.env.SAARTHI_GLOBAL_ID_PDF_SANDBOX !== "landlock") {
        const configured = [process.env.SAARTHI_GLOBAL_ID_PDFTOTEXT, process.env.SAARTHI_GLOBAL_ID_PDFTOHTML, process.env.SAARTHI_GLOBAL_ID_PDFTOPPM];
        if (configured.includes(executable) && ["/usr/bin/pdftotext", "/usr/bin/pdftohtml", "/usr/bin/pdftoppm"].includes(executable))
          throw Object.assign(Error("Central PDF sandbox is not configured"), { status: 503, publicMessage: true });
        return runRaw(executable, args, options);
      }
      if (activeSandboxJob) throw Object.assign(Error("Central PDF analysis is busy; retry shortly"), { status: 503, publicMessage: true });
      activeSandboxJob = true;
      try {
        return await runRaw("/usr/bin/python3", ["-I", "-B", join(__dirname, "id-pdf-sandbox.py"), executable, ...args], {
          ...options,
          cwd: dirname(args.at(-2)),
          env: { PATH: "/usr/bin:/bin", LANG: "C", LC_ALL: "C" }
        });
      } finally {
        activeSandboxJob = false;
      }
    }
    __name(run, "run");
    async function probeSandbox() {
      const dir = await mkdtemp(join(tmpdir(), "saarthi-id-sandbox-"));
      try {
        const file = join(dir, "source.pdf");
        await writeFile(file, syntheticProbePdf(), { mode: 384 });
        const { stdout } = await runRaw("/usr/bin/python3", ["-I", "-B", join(__dirname, "id-pdf-sandbox.py"), "--self-test", file], {
          cwd: dir,
          timeout: 1e4,
          maxBuffer: 65536,
          env: { PATH: "/usr/bin:/bin", LANG: "C", LC_ALL: "C" }
        });
        return JSON.parse(stdout);
      } finally {
        await rm(dir, { recursive: true, force: true });
      }
    }
    __name(probeSandbox, "probeSandbox");
    var aliases = { name: "name", "student name": "name", "teacher name": "name", "staff name": "name", "father name": "parentName", "father/guardian": "parentName", "father / guardian": "parentName", "father/guardain": "parentName", "father/guardian name": "parentName", "father": "parentName", "parent name": "parentName", "guardian name": "parentName", "guardian": "parentName", "dob": "dob", "d.o.b": "dob", "d.o.b.": "dob", "date of birth": "dob", class: "class", "roll": "rollNo", "roll no": "rollNo", "roll number": "rollNo", "ph no": "contact", phone: "contact", "phone no": "contact", "contact no": "contact", "contact number": "contact", contact: "contact", email: "email", "email id": "email", "e-mail": "email", "e-mail id": "email", "email address": "email", "school email": "schoolEmail", address: "address", pin: "pinCode", "pin code": "pinCode", "pincode": "pinCode", district: "district", dist: "district", state: "state", country: "country", "school name": "schoolName", designation: "designation", subject: "subject", "student id": "confirmedUniversalStudentUid", "student uid": "confirmedUniversalStudentUid", "employee id": "employeeId", "teacher id": "employeeId", "staff id": "employeeId" };
    Object.assign(aliases, {
      "\u0928\u093E\u092E": "name",
      "\u0935\u093F\u0926\u094D\u092F\u093E\u0930\u094D\u0925\u0940 \u0915\u093E \u0928\u093E\u092E": "name",
      "\u092A\u093F\u0924\u093E \u0915\u093E \u0928\u093E\u092E": "parentName",
      "\u0905\u092D\u093F\u092D\u093E\u0935\u0915": "parentName",
      "\u091C\u0928\u094D\u092E \u0924\u093F\u0925\u093F": "dob",
      "\u0915\u0915\u094D\u0937\u093E": "class",
      "\u0905\u0928\u0941\u0915\u094D\u0930\u092E\u093E\u0902\u0915": "rollNo",
      "\u0930\u094B\u0932 \u0928\u0902\u092C\u0930": "rollNo",
      "\u0938\u0902\u092A\u0930\u094D\u0915 \u0928\u0902\u092C\u0930": "contact",
      "\u092A\u0924\u093E": "address",
      "\u0935\u093F\u0926\u094D\u092F\u093E\u0932\u092F \u0915\u093E \u0928\u093E\u092E": "schoolName",
      "\u092A\u0926": "designation",
      "\u0935\u093F\u0937\u092F": "subject",
      "\u0915\u0930\u094D\u092E\u091A\u093E\u0930\u0940 \u0906\u0908\u0921\u0940": "employeeId",
      "\u091B\u093E\u0924\u094D\u0930 \u0906\u0908\u0921\u0940": "confirmedUniversalStudentUid",
      "\u09A8\u09BE\u09AE": "name",
      "\u09AA\u09BF\u09A4\u09BE\u09B0 \u09A8\u09BE\u09AE": "parentName",
      "\u09AA\u09BF\u09A4\u09C3\u09F0 \u09A8\u09BE\u09AE": "parentName",
      "\u0985\u09AD\u09BF\u09AD\u09BE\u09AC\u0995": "parentName",
      "\u099C\u09A8\u09CD\u09AE \u09A4\u09BE\u09B0\u09BF\u0996": "dob",
      "\u099C\u09A8\u09CD\u09AE \u09A4\u09BE\u09F0\u09BF\u0996": "dob",
      "\u09B6\u09CD\u09B0\u09C7\u09A3\u09BF": "class",
      "\u09B6\u09CD\u09F0\u09C7\u09A3\u09C0": "class",
      "\u09B0\u09CB\u09B2 \u09A8\u09AE\u09CD\u09AC\u09B0": "rollNo",
      "\u09F0\u09CB\u09B2 \u09A8\u09AE\u09CD\u09AC\u09F0": "rollNo",
      "\u09AF\u09CB\u0997\u09BE\u09AF\u09CB\u0997 \u09A8\u09AE\u09CD\u09AC\u09B0": "contact",
      "\u09AF\u09CB\u0997\u09BE\u09AF\u09CB\u0997 \u09A8\u09AE\u09CD\u09AC\u09F0": "contact",
      "\u09A0\u09BF\u0995\u09BE\u09A8\u09BE": "address",
      "\u09AC\u09BF\u09A6\u09CD\u09AF\u09BE\u09B2\u09AF\u09BC\u09C7\u09B0 \u09A8\u09BE\u09AE": "schoolName",
      "\u09AC\u09BF\u09A6\u09CD\u09AF\u09BE\u09B2\u09AF\u09BC\u09F0 \u09A8\u09BE\u09AE": "schoolName",
      "\u09AA\u09A6\u09AC\u09C0": "designation",
      "\u09AC\u09BF\u09B7\u09AF\u09BC": "subject"
    });
    var normalized = /* @__PURE__ */ __name((s) => s.toLowerCase().replace(/[’‘]/g, "'").replace(/\s*\/\s*/g, "/").replace(/[.:：]+$/, "").trim().replace(/\s+/g, " "), "normalized");
    var union = /* @__PURE__ */ __name((words) => {
      const x = Math.min(...words.map((v) => v.x)), y = Math.min(...words.map((v) => v.y)), right = Math.max(...words.map((v) => v.right)), bottom = Math.max(...words.map((v) => v.bottom));
      return { x, y, width: right - x, height: bottom - y };
    }, "union");
    var categoryOf = /* @__PURE__ */ __name((lines) => {
      const matches = /* @__PURE__ */ new Set();
      for (const line of lines) {
        const t = normalized(line).replace(/[-–—]/g, " ");
        if (/\bstudent\s+(?:id|identity)\s+card\b/.test(t) || /(?:छात्र|विद्यार्थी)\s+पहचान\s+पत्र|(?:ছাত্র|শিক্ষার্থী)\s+পরিচয়\s+পত্র|ছাত্ৰ\s+পৰিচয়\s+পত্ৰ/u.test(t)) matches.add("studentId");
        if (/\bteacher\s+(?:id|identity)\s+card\b/.test(t) || /शिक्षक\s+पहचान\s+पत्र|শিক্ষক\s+(?:পরিচয়\s+পত্র|পৰিচয়\s+পত্ৰ)/u.test(t)) matches.add("teacherId");
        if (/\b(?:other\s+staff|office\s+staff|support\s+staff|staff|employee|non\s+teaching\s+staff|driver|guard|peon|principal)\s+(?:id|identity)\s+card\b/.test(t) || /कर्मचारी\s+पहचान\s+पत्र|কর্মচারী\s+পরিচয়\s+পত্র|কৰ্মচাৰী\s+পৰিচয়\s+(?:পত্ৰ|পত্র)/u.test(t)) matches.add("otherStaffId");
      }
      return matches.size === 1 ? { kind: [...matches][0], evidence: "explicit_card_heading" } : { kind: null, evidence: matches.size > 1 ? "conflicting_headings" : "unknown" };
    }, "categoryOf");
    var sampleMarkers = /* @__PURE__ */ new Map([
      ["sample school name", "schoolName"],
      ["sample school address", "schoolAddress"],
      ["sample student name", "name"],
      ["sample teacher name", "name"],
      ["sample staff name", "name"],
      ["sample guardian name", "parentName"],
      ["sample designation", "designation"],
      ["sample subject", "subject"],
      ["sample town/village", "address"],
      ["sample district", "district"],
      ["sample state", "state"],
      ["sample country", "country"],
      ["sample employee id", "employeeId"]
    ]);
    var decode = /* @__PURE__ */ __name((s) => s.replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&apos;/g, "'"), "decode");
    function parseCandidates(xml) {
      const pages = [...xml.matchAll(/<page\s+width="([\d.]+)"\s+height="([\d.]+)"[^>]*>([\s\S]*?)<\/page>/g)];
      if (pages.length < 1 || pages.length > 2) throw Object.assign(Error("Only one or two ID card pages are supported"), { status: 400, publicMessage: true });
      if (pages.length === 2) {
        const w0 = Number(pages[0][1]), h0 = Number(pages[0][2]), w1 = Number(pages[1][1]), h1 = Number(pages[1][2]);
        if (Math.abs(w0 - w1) > 1.5 || Math.abs(h0 - h1) > 1.5)
          throw Object.assign(Error("Front and back PDF pages must have the same size and orientation"), { status: 400, publicMessage: true });
      }
      return pages.map((page, n) => {
        const width = Number(page[1]), height = Number(page[2]);
        if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0 || width * 25.4 / 72 > 150 || height * 25.4 / 72 > 150) throw Object.assign(Error("PDF page is not a supported ID card size"), { status: 400, publicMessage: true });
        const candidates = [];
        const words = [...page[3].matchAll(/<word\s+xMin="([\d.]+)"\s+yMin="([\d.]+)"\s+xMax="([\d.]+)"\s+yMax="([\d.]+)"[^>]*>([^<]*)<\/word>/g)].slice(0, 2048).map((w) => ({ x: +w[1], y: +w[2], right: +w[3], bottom: +w[4], text: decode(w[5]).trim() })).filter((w) => w.text && w.x >= 0 && w.y >= 0 && w.right > w.x && w.bottom > w.y && w.right <= width && w.bottom <= height);
        const tall = words.filter((w) => w.text.length >= 2 && w.bottom - w.y > 1.65 * (w.right - w.x));
        const vertical = words.filter((w) => tall.includes(w) || /^(?:id|[-:–—])$/i.test(w.text) && tall.some((t) => Math.abs((t.x + t.right - w.x - w.right) / 2) < 3 && Math.max(0, t.y - w.bottom, w.y - t.bottom) < 8));
        const verticalIdWords = /* @__PURE__ */ new Set();
        const labelSlots = [], blankTextLabels = [], lineTexts = [];
        let previousAddress = null;
        const side = n ? "back" : "front";
        const add = /* @__PURE__ */ __name((key, value, extra = {}) => {
          if (!value.length) return;
          const rect = union(value);
          if (rect.x < 0 || rect.y < 0 || rect.width <= 0 || rect.height <= 0 || rect.x + rect.width > width || rect.y + rect.height > height) return;
          if (candidates.some((r) => r.key === key)) return;
          candidates.push({ key, side, ...rect, reviewRequired: true, ...extra });
        }, "add");
        const columns = [];
        for (const word of vertical) {
          const cx = (word.x + word.right) / 2;
          let column = columns.find((c) => Math.abs(c.cx - cx) <= Math.max(2, (word.right - word.x) * 0.65));
          if (!column) {
            column = { cx, words: [] };
            columns.push(column);
          }
          column.words.push(word);
        }
        for (const c of columns) {
          const list = c.words.sort((a, b2) => a.y - b2.y);
          const groups = [];
          for (const word of list) {
            const g = groups.at(-1), previous = g?.at(-1);
            if (previous && word.y - previous.bottom <= Math.max(5, (word.right - word.x) * 2)) g.push(word);
            else groups.push([word]);
          }
          for (const g of groups) {
            const phrase = g.map((w) => w.text).join(" "), reverse = [...g].reverse().map((w) => w.text).join(" ");
            if ([phrase, reverse].some((t) => /^student\s+id\s*[-:–—]\s*\S+/i.test(t))) {
              add("confirmedUniversalStudentUid", g, { evidence: "vertical_id_geometry", rotation: -90 });
              for (const word of g) verticalIdWords.add(word);
            }
          }
        }
        const horizontal = words.filter((w) => !verticalIdWords.has(w));
        horizontal.sort((a, b2) => a.y + a.bottom - (b2.y + b2.bottom) || a.x - b2.x);
        const rows = [];
        for (const word of horizontal) {
          const overlap = /* @__PURE__ */ __name((r) => Math.min(r.bottom, word.bottom) - Math.max(r.y, word.y), "overlap");
          const row = rows.find((r) => overlap(r) >= 0.6 * Math.min(r.bottom - r.y, word.bottom - word.y) && Math.abs((r.y + r.bottom - word.y - word.bottom) / 2) <= 0.45 * Math.max(r.bottom - r.y, word.bottom - word.y));
          if (row) row.words.push(word);
          else rows.push({ y: word.y, bottom: word.bottom, words: [word] });
        }
        const rowsByPosition = rows.sort((a, b2) => a.y - b2.y);
        for (const row of rowsByPosition) {
          const line = row.words.sort((a, b2) => a.x - b2.x), raw = line.map((w) => w.text).join(" "), norm = normalized(raw);
          lineTexts.push(raw);
          const reserved = sampleMarkers.get(norm);
          if (reserved) {
            add(reserved, line, { evidence: "reserved_sample_phrase" });
            continue;
          }
          if (norm === "school name") {
            add("schoolName", line, { evidence: "explicit_placeholder" });
            continue;
          }
          if (["logo", "school logo", "qr", "qr code", "photo", "student photo", "teacher photo", "staff photo"].includes(norm)) {
            const role = norm.includes("logo") ? "logo" : norm.includes("qr") ? "qr" : "photo";
            labelSlots.push({ role, side, ...union(line) });
            continue;
          }
          const anchors = [];
          for (let j = 0; j < line.length; j++) {
            for (let k = Math.min(j + 4, line.length - 1); k >= j; k--) {
              const label = normalized(line.slice(j, k + 1).map((w) => w.text).join(" "));
              if (!Object.hasOwn(aliases, label)) continue;
              const terminal = /[:：]$/.test(line[k].text);
              const next = line[k + 1];
              const gap = next ? next.x - line[k].right : 0;
              const separate = next && /^[:：]+$/.test(next.text);
              const attached = next && /^[:：]\S/.test(next.text);
              if (!terminal && !separate && !attached && !(next && gap >= Math.max(3, (line[k].bottom - line[k].y) * 0.48))) continue;
              anchors.push({ start: j, end: k + (separate ? 1 : 0), key: aliases[label] });
              j = k + (separate ? 1 : 0);
              break;
            }
          }
          if (previousAddress && anchors.length === 0 && line.length && !/^(?:logo|qr|photo|principal|signature|seal|student\s+id|school\s+name)\b/i.test(norm)) {
            const rect = union(line);
            const gap = rect.y - (previousAddress.y + previousAddress.height);
            if (gap >= -1 && gap <= Math.min(12, previousAddress.height * 1.35) && Math.abs(rect.x - previousAddress.x) <= Math.max(5, previousAddress.height * 0.85)) {
              const right = Math.max(rect.x + rect.width, previousAddress.x + previousAddress.width);
              previousAddress.width = right - previousAddress.x;
              previousAddress.height = rect.y + rect.height - previousAddress.y;
              previousAddress.wrap = true;
              continue;
            }
          }
          previousAddress = null;
          for (let i = 0; i < anchors.length; i++) {
            const anchor = anchors[i], value = line.slice(anchor.end + 1, anchors[i + 1]?.start ?? line.length);
            add(anchor.key, value, { evidence: "label_value_geometry" });
            if (value.length === 0) {
              const label = union(line.slice(anchor.start, anchor.end + 1));
              const next = anchors[i + 1];
              blankTextLabels.push({ key: anchor.key, ...label, rightLimit: next ? line[next.start].x : width });
            }
            if (anchor.key === "address") previousAddress = candidates.find((r) => r.key === "address") || null;
          }
          if (!anchors.some((a) => a.key === "confirmedUniversalStudentUid") && /^student\s+id\s*[-:–—]\s*\S+/i.test(raw))
            add("confirmedUniversalStudentUid", line, { evidence: "combined_id_placeholder", rotation: line.length === 1 && line[0].bottom - line[0].y > 2 * (line[0].right - line[0].x) ? -90 : 0 });
        }
        return { side, canvasWidth: width, canvasHeight: height, printWidthMm: width * 25.4 / 72, printHeightMm: height * 25.4 / 72, candidates: candidates.slice(0, 128), labelSlots, ...blankTextLabels.length ? { blankTextLabels: blankTextLabels.slice(0, 128) } : {}, category: categoryOf(lineTexts) };
      });
    }
    __name(parseCandidates, "parseCandidates");
    function parseImageCandidates(xml, pages) {
      const blocks = [...xml.matchAll(/<page\b([^>]*)>([\s\S]*?)<\/page>/g)];
      if (blocks.length !== pages.length) throw Error("PDF image geometry page count differs");
      const attrs = /* @__PURE__ */ __name((s) => Object.fromEntries([...s.matchAll(/([A-Za-z]+)="([^"]*)"/g)].map((x) => [x[1], x[2]])), "attrs");
      return blocks.map((block, index) => {
        const page = pages[index], a = attrs(block[1]), w = Number(a.width), h = Number(a.height);
        if (!(w > 0 && h > 0) || Math.abs(w / h - page.canvasWidth / page.canvasHeight) > 0.02) throw Error("PDF image geometry aspect differs");
        const sx = page.canvasWidth / w, sy = page.canvasHeight / h;
        const images = [];
        for (const match of block[2].matchAll(/<image\b([^>]*?)\/?\s*>/g)) {
          const a2 = attrs(match[1]), x = Number(a2.left) * sx, y = Number(a2.top) * sy, width = Number(a2.width) * sx, height = Number(a2.height) * sy;
          if (![x, y, width, height].every(Number.isFinite) || x < 0 || y < 0 || width <= 0 || height <= 0 || x + width > page.canvasWidth + 0.1 || y + height > page.canvasHeight + 0.1) continue;
          images.push({ side: page.side, x, y, width, height, kind: "image", role: "unclassified", reviewRequired: true });
          if (images.length >= 128) break;
        }
        return images;
      });
    }
    __name(parseImageCandidates, "parseImageCandidates");
    function suggestUnlabeledImageRoles(page, texts) {
      const images = page.imageCandidates || [];
      const roles = /* @__PURE__ */ new Map();
      for (const image of images) {
        if (image.suggestedRole) continue;
        const { y, width, height } = image;
        const fraction = width * height / (page.canvasWidth * page.canvasHeight);
        const centerY = (y + height / 2) / page.canvasHeight;
        const ratio = width / height;
        const hasNearbyName = page.candidates.some((r) => r.key === "name" && Math.abs(r.y + r.height / 2 - y - height / 2) < page.canvasHeight * 0.24);
        const hasHeaderText = texts.some((t) => t.y + t.height / 2 < page.canvasHeight * 0.3 && Math.abs(t.y + t.height / 2 - y - height / 2) < page.canvasHeight * 0.12);
        let role;
        if (fraction >= 0.72) role = "__static";
        else if (ratio >= 2.5 && centerY > 0.63 && fraction >= 3e-3 && fraction <= 0.1) role = "signature";
        else if (ratio >= 0.55 && ratio <= 1.35) {
          if (fraction >= 0.065 && fraction <= 0.34 && hasNearbyName) role = "photo";
          else if (fraction >= 8e-3 && fraction <= 0.075 && centerY < 0.28 && hasHeaderText) role = "logo";
          else if (fraction >= 0.012 && fraction <= 0.09 && centerY > 0.65) role = "seal";
        }
        if (!role) continue;
        if (!roles.has(role)) roles.set(role, []);
        roles.get(role).push(image);
      }
      for (const [role, candidates] of roles) {
        if (candidates.length === 1 && !images.some((r) => r.suggestedRole === role)) {
          Object.assign(candidates[0], { suggestedRole: role, roleEvidence: "layout_only", roleConfidence: "low" });
        }
      }
    }
    __name(suggestUnlabeledImageRoles, "suggestUnlabeledImageRoles");
    function enrichCandidates(xml, pages) {
      const attr = /* @__PURE__ */ __name((s) => Object.fromEntries([...s.matchAll(/([A-Za-z]+)="([^"]*)"/g)].map((x) => [x[1], x[2]])), "attr");
      const blocks = [...xml.matchAll(/<page\b([^>]*)>([\s\S]*?)<\/page>/g)];
      if (blocks.length !== pages.length) return;
      const imageLabels = /* @__PURE__ */ new Map([["photo", "photo"], ["student photo", "photo"], ["teacher photo", "photo"], ["staff photo", "photo"], ["school logo", "logo"], ["logo", "logo"], ["signature", "signature"], ["principal's signature", "signature"], ["principal signature", "signature"], ["principal\u2019s signature & seal", "signature"], ["principal's signature & seal", "signature"], ["principal signature & seal", "signature"], ["school seal", "seal"], ["seal", "seal"], ["qr code", "qr"], ["qr", "qr"]]);
      for (let i = 0; i < blocks.length; i++) {
        const block = blocks[i], page = pages[i], a = attr(block[1]), w = Number(a.width), h = Number(a.height);
        if (!(w > 0 && h > 0)) continue;
        const sx = page.canvasWidth / w, sy = page.canvasHeight / h, fonts = /* @__PURE__ */ new Map(), texts = [];
        for (const match of block[2].matchAll(/<fontspec\b([^>]*?)\/?\s*>/g)) {
          const a2 = attr(match[1]), family = String(a2.family || "").replace(/^[A-Z]{6}\+/, "");
          if (!/^[A-Za-z0-9 ._-]{1,80}$/.test(family)) continue;
          const size = Number(a2.size) * sy;
          if (!Number.isFinite(size) || size < 6 || size > 72 || !/^#[0-9a-f]{6}$/i.test(a2.color || "")) continue;
          fonts.set(a2.id, { sourceFont: family, fontSize: size, textColor: a2.color, bold: /bold|black|heavy|semibold/i.test(family), sourceItalic: /italic|oblique/i.test(family) });
        }
        for (const match of block[2].matchAll(/<text\b([^>]*)>([\s\S]*?)<\/text>/g)) {
          const a2 = attr(match[1]), x = Number(a2.left) * sx, y = Number(a2.top) * sy, width = Number(a2.width) * sx, height = Number(a2.height) * sy;
          if (![x, y, width, height].every(Number.isFinite) || x < 0 || y < 0 || width <= 0 || height <= 0 || x + width > page.canvasWidth + 0.5 || y + height > page.canvasHeight + 0.5) continue;
          const rawText = decode(match[2].replace(/<[^>]*>/g, ""));
          const text = normalized(rawText);
          const style = fonts.get(a2.font);
          if (/^student\s+id\s*[-:–—]\s*\S+/i.test(rawText.trim()) && height > width * 1.65 && !page.candidates.some((r) => r.key === "confirmedUniversalStudentUid"))
            page.candidates.push({ key: "confirmedUniversalStudentUid", side: page.side, x, y, width, height, rotation: -90, reviewRequired: true, evidence: "vertical_text_object" });
          if (text === "school name" && !page.candidates.some((r) => r.key === "schoolName"))
            page.candidates.push({ key: "schoolName", side: page.side, x, y, width, height, reviewRequired: true, evidence: "explicit_placeholder" });
          if (["logo", "school logo", "qr", "qr code", "photo", "student photo", "teacher photo", "staff photo"].includes(text)) {
            const role = imageLabels.get(text);
            if (role && !(page.labelSlots || []).some((r) => r.role === role))
              (page.labelSlots ??= []).push({ role, side: page.side, x, y, width, height });
          }
          texts.push({ x, y, width, height, role: imageLabels.get(text), style: style ? { ...style, bold: style.bold || /^\s*<b>[^<]*<\/b>\s*$/.test(match[2]), sourceItalic: style.sourceItalic || /<i>[^<]*<\/i>/.test(match[2]) } : null });
        }
        for (const r of page.candidates) {
          const matches = texts.filter((t) => Math.max(0, Math.min(t.x + t.width, r.x + r.width) - Math.max(t.x, r.x)) * Math.max(0, Math.min(t.y + t.height, r.y + r.height) - Math.max(t.y, r.y)) >= 0.8 * r.width * r.height);
          if (matches.length === 1 && matches[0].style) Object.assign(r, matches[0].style);
        }
        const images = page.imageCandidates || [], suggestions = [];
        for (const t of texts.filter((t2) => t2.role)) {
          const near = images.filter((r) => {
            const horizontal = Math.min(t.x + t.width, r.x + r.width) - Math.max(t.x, r.x);
            const vertical = Math.min(t.y + t.height, r.y + r.height) - Math.max(t.y, r.y);
            const dx = Math.max(0, t.x - r.x - r.width, r.x - t.x - t.width), dy = Math.max(0, t.y - r.y - r.height, r.y - t.y - t.height);
            return horizontal >= Math.min(t.width, r.width) * 0.55 && dy <= 10 || vertical >= Math.min(t.height, r.height) * 0.55 && dx <= 10;
          });
          if (near.length === 1) {
            const candidate = near[0];
            const fraction = candidate.width * candidate.height / (page.canvasWidth * page.canvasHeight);
            const ratio = candidate.width / candidate.height;
            if (t.role === "logo" && (fraction > 0.06 || ratio < 0.78 || ratio > 2.2)) continue;
            suggestions.push({ image: candidate, role: t.role });
          }
        }
        for (const s of suggestions) if (suggestions.filter((x) => x.image === s.image).length === 1 && suggestions.filter((x) => x.role === s.role).length === 1)
          Object.assign(s.image, { suggestedRole: s.role, roleEvidence: "unique_explicit_label", roleConfidence: "medium" });
        suggestUnlabeledImageRoles(page, texts);
      }
    }
    __name(enrichCandidates, "enrichCandidates");
    async function analyzePdf(bytes, executable, imageExecutable, { ocr = false, rasterizer = process.env.SAARTHI_GLOBAL_ID_PDFTOPPM } = {}) {
      if (!executable) throw Object.assign(Error("Central PDF analysis runtime is not configured"), { status: 503, publicMessage: true });
      const dir = await mkdtemp(join(tmpdir(), "saarthi-id-analysis-"));
      try {
        const file = join(dir, "source.pdf");
        await writeFile(file, bytes, { mode: 384 });
        const { stdout } = await run(executable, ["-f", "1", "-l", "3", "-bbox-layout", "-enc", "UTF-8", file, "-"], { timeout: 12e3, maxBuffer: 2 * 1024 * 1024, windowsHide: true });
        const pages = parseCandidates(stdout);
        const warnings = ["Review text positions, fonts, unlabeled fields and every sample element before publication."];
        if (imageExecutable) {
          try {
            const output = join(dir, "geometry.xml");
            await run(imageExecutable, ["-f", "1", "-l", "3", "-xml", "-zoom", "1", "-noroundcoord", file, output], { cwd: dir, timeout: 12e3, maxBuffer: 1024 * 1024, windowsHide: true });
            if ((await stat(output)).size > 2 * 1024 * 1024) throw Error("Image geometry too large");
            const xml = await readFile(output, "utf8");
            const images = parseImageCandidates(xml, pages);
            pages.forEach((page, i) => {
              page.imageCandidates = images[i];
            });
            enrichCandidates(xml, pages);
            warnings.push("Embedded image locations are candidates only; classify each image and check vector QR artwork.");
          } catch (_) {
            warnings.push("Image candidate extraction unavailable; manually review every photo/logo/seal/signature/QR region.");
          }
        } else warnings.push("Central image candidate runtime not configured.");
        if (ocr && rasterizer && pages.some((p) => p.candidates.length < 5 || !p.category?.kind)) {
          try {
            const { recognize, toPageXml, preferredScript } = require_global_id_card_ocr();
            const rasters = await renderReviewSource(bytes, pages, rasterizer, 300);
            for (const page of pages) {
              if (page.candidates.length >= 5 && page.category?.kind) continue;
              const png = Buffer.from(rasters[page.side], "base64");
              const result = await recognize(png);
              const recovered = parseCandidates(toPageXml(result, page))[0];
              const language = preferredScript(result.words);
              let retried = false;
              if (language && (!recovered.category?.kind || !recovered.candidates.some((r) => r.key === "name"))) {
                try {
                  const retry = await recognize(png, language);
                  const second = parseCandidates(toPageXml(retry, page))[0];
                  retried = true;
                  for (const field of second.candidates) if (!recovered.candidates.some((r) => r.key === field.key)) recovered.candidates.push(field);
                  for (const label of second.labelSlots) if (!recovered.labelSlots.some((r) => r.role === label.role)) recovered.labelSlots.push(label);
                  if (recovered.category?.evidence !== "conflicting_headings") {
                    if (second.category?.evidence === "conflicting_headings" || recovered.category?.kind && second.category?.kind && recovered.category.kind !== second.category.kind)
                      recovered.category = { kind: null, evidence: "conflicting_headings" };
                    else if (!recovered.category?.kind && second.category?.kind) recovered.category = second.category;
                  }
                } catch (_) {
                  warnings.push("Script-specific OCR retry unavailable; review unresolved fields.");
                }
              }
              for (const field of recovered.candidates) {
                if (!page.candidates.some((r) => r.key === field.key)) page.candidates.push({ ...field, side: page.side, evidence: "ocr_geometry" });
              }
              for (const label of recovered.labelSlots) {
                if (!page.labelSlots.some((r) => r.role === label.role)) page.labelSlots.push({ ...label, side: page.side });
              }
              if (page.category?.evidence !== "conflicting_headings") {
                if (page.category?.kind && recovered.category?.kind && page.category.kind !== recovered.category.kind)
                  page.category = { kind: null, evidence: "conflicting_headings" };
                else if (recovered.category?.evidence === "conflicting_headings" || !page.category?.kind && recovered.category?.kind) page.category = recovered.category;
              }
              page.ocr = { state: "recognized", languages: result.languages, wordCount: result.words.length, scriptRetry: retried };
            }
          } catch (_) {
            warnings.push("OCR fallback unavailable or timed out; review unresolved fields.");
            for (const page of pages) if (!page.ocr) page.ocr = { state: "unavailable" };
          }
        }
        const kinds = [...new Set(pages.map((p) => p.category?.kind).filter(Boolean))];
        const category = kinds.length === 1 && !pages.some((p) => p.category?.evidence === "conflicting_headings") ? { kind: kinds[0], evidence: "explicit_card_heading" } : { kind: null, evidence: kinds.length > 1 || pages.some((p) => p.category?.evidence === "conflicting_headings") ? "conflicting_headings" : "unknown" };
        return { pages, category, reviewRequired: true, warnings };
      } finally {
        await rm(dir, { recursive: true, force: true });
      }
    }
    __name(analyzePdf, "analyzePdf");
    async function renderReviewSource(bytes, pages, executable, dpi = 600) {
      if (![150, 300, 600].includes(dpi)) throw Error("Unsupported review resolution");
      if (!executable) throw Object.assign(Error("Central review rasterizer is not configured"), { status: 503, publicMessage: true });
      if (pages !== null && (!Array.isArray(pages) || pages.length < 1 || pages.length > 2)) throw Error("Analyze source before review");
      const dir = await mkdtemp(join(tmpdir(), "saarthi-id-review-"));
      try {
        const input = join(dir, "source.pdf"), prefix = join(dir, "review");
        await writeFile(input, bytes, { mode: 384 });
        await run(
          executable,
          ["-f", "1", "-l", String(pages?.length ?? 3), "-r", String(dpi), "-png", input, prefix],
          { cwd: dir, timeout: 2e4, maxBuffer: 1024 * 1024, windowsHide: true }
        );
        const names = (await readdir(dir)).filter((n) => /^review-\d+\.png$/.test(n)).sort((a, b2) => a.localeCompare(b2, void 0, { numeric: true }));
        if (pages ? names.length !== pages.length : names.length < 1 || names.length > 2) throw Error("Review page count mismatch");
        const rasters = {};
        let total = 0;
        for (let i = 0; i < names.length; i++) {
          const file = join(dir, names[i]);
          total += (await stat(file)).size;
          if (total > 8 * 1024 * 1024) throw Object.assign(Error("600 DPI review exceeds the 8 MiB raster budget; use reviewed artwork package"), { status: 413, publicMessage: true });
          const b2 = await readFile(file);
          if (b2.length < 24 || b2.subarray(0, 8).toString("hex") !== "89504e470d0a1a0a" || b2.readUInt32BE(16) * b2.readUInt32BE(20) > 2e7 || pages && Math.abs(b2.readUInt32BE(16) / b2.readUInt32BE(20) - pages[i].canvasWidth / pages[i].canvasHeight) > 0.01)
            throw Error("Review raster geometry mismatch");
          rasters[pages?.[i].side ?? (i === 0 ? "front" : "back")] = b2.toString("base64");
        }
        return rasters;
      } finally {
        await rm(dir, { recursive: true, force: true });
      }
    }
    __name(renderReviewSource, "renderReviewSource");
    function syntheticProbePdf() {
      const stream = "BT /F1 10 Tf 20 90 Td (Name: Synthetic) Tj ET\nq 24 0 0 18 175 30 cm /ProbeImage Do Q\n";
      const objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 242 153] /Resources << /Font << /F1 4 0 R >> /XObject << /ProbeImage 6 0 R >> >> /Contents 5 0 R >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        "<< /Length " + Buffer.byteLength(stream) + " >>\nstream\n" + stream + "endstream",
        "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 3 >>\nstream\nRGB\nendstream"
      ];
      let pdf = "%PDF-1.4\n";
      const offsets = [0];
      for (let i = 0; i < objects.length; i++) {
        offsets.push(Buffer.byteLength(pdf));
        pdf += i + 1 + " 0 obj\n" + objects[i] + "\nendobj\n";
      }
      const xref = Buffer.byteLength(pdf);
      pdf += "xref\n0 " + offsets.length + "\n0000000000 65535 f \n";
      for (const offset of offsets.slice(1)) pdf += String(offset).padStart(10, "0") + " 00000 n \n";
      pdf += "trailer\n<< /Size " + offsets.length + " /Root 1 0 R >>\nstartxref\n" + xref + "\n%%EOF\n";
      return Buffer.from(pdf, "ascii");
    }
    __name(syntheticProbePdf, "syntheticProbePdf");
    async function probeRuntime(analyzer, imageAnalyzer, rasterizer) {
      const checks = { text: false, imageGeometry: false, raster: false };
      if (!analyzer) return checks;
      try {
        const pdf = syntheticProbePdf(), analysis = await analyzePdf(pdf, analyzer, imageAnalyzer);
        checks.text = analysis.pages.length === 1 && analysis.pages[0].candidates.some((c) => c.key === "name");
        checks.imageGeometry = analysis.pages[0].imageCandidates?.some((r) => Math.abs(r.width - 24) < 1 && Math.abs(r.height - 18) < 1) === true;
        if (rasterizer) {
          const images = await renderReviewSource(pdf, analysis.pages, rasterizer);
          const png = Buffer.from(images.front, "base64");
          const page = analysis.pages[0];
          checks.raster = !images.back && Math.abs(png.readUInt32BE(16) - page.printWidthMm * 600 / 25.4) <= 1 && Math.abs(png.readUInt32BE(20) - page.printHeightMm * 600 / 25.4) <= 1;
        }
      } catch (_) {
      }
      return checks;
    }
    __name(probeRuntime, "probeRuntime");
    async function renderCleanCompanion(bytes, sourcePages, analyzer, rasterizer) {
      const analysis = await analyzePdf(bytes, analyzer, null);
      if (analysis.pages.length !== sourcePages.length) throw Object.assign(Error("Clean PDF side count differs from source"), { status: 400, publicMessage: true });
      for (let i = 0; i < sourcePages.length; i++) {
        const a = analysis.pages[i], b2 = sourcePages[i];
        if (a.side !== b2.side || Math.abs(a.printWidthMm - b2.printWidthMm) > 0.05 || Math.abs(a.printHeightMm - b2.printHeightMm) > 0.05)
          throw Object.assign(Error("Clean PDF dimensions differ from source"), { status: 400, publicMessage: true });
      }
      return renderReviewSource(bytes, sourcePages, rasterizer);
    }
    __name(renderCleanCompanion, "renderCleanCompanion");
    module.exports = { probeSandbox, parseCandidates, parseImageCandidates, enrichCandidates, analyzePdf, renderReviewSource, syntheticProbePdf, probeRuntime, renderCleanCompanion };
  }
});

// ../functions/global-id-card-library.js
var require_global_id_card_library = __commonJS({
  "../functions/global-id-card-library.js"(exports, module) {
    "use strict";
    var { createHash, randomUUID } = require_node_crypto();
    var { sanitizeMapping } = require_global_id_card_mapping();
    var { validatePackage, verifySourceGeometry } = require_global_id_card_package();
    var { analyzePdf, renderReviewSource, probeRuntime, renderCleanCompanion } = require_global_id_card_analysis();
    var MAX_PDF_BYTES = 8 * 1024 * 1024;
    var KINDS = /* @__PURE__ */ new Set(["studentId", "teacherId", "otherStaffId"]);
    var ID = /^gid-[a-f0-9]{32}$/;
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    var HASH = /^[a-f0-9]{64}$/;
    var sha256 = /* @__PURE__ */ __name((bytes) => createHash("sha256").update(bytes).digest("hex"), "sha256");
    function invalid(status, message) {
      throw Object.assign(new Error(message), { status, publicMessage: true });
    }
    __name(invalid, "invalid");
    function parseSource(body) {
      const name = typeof body.name === "string" ? body.name.trim() : "";
      if (!KINDS.has(body.kind) || !name || name.length > 100 || /[\x00-\x1f\x7f]/.test(name))
        invalid(400, "Template name and valid person category required");
      if (body.syntheticSampleConfirmed !== true)
        invalid(400, "Confirm the PDF contains only fictional sample data and authorized artwork");
      const raw = body.pdfBase64;
      if (typeof raw !== "string" || raw.length > Math.ceil(MAX_PDF_BYTES / 3) * 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(raw)) invalid(400, "Invalid or oversized PDF");
      const bytes = Buffer.from(raw, "base64");
      if (bytes.length < 16 || bytes.length > MAX_PDF_BYTES || bytes.toString("base64") !== raw || !/^%PDF-\d\.\d/.test(bytes.subarray(0, 12).toString("ascii")) || !/%%EOF\s*$/.test(bytes.subarray(-1024).toString("latin1")))
        invalid(400, "A complete PDF up to 8 MiB is required");
      return { name, kind: body.kind, bytes, sourceSha256: sha256(bytes) };
    }
    __name(parseSource, "parseSource");
    function publicEntry(row) {
      return {
        id: row.id,
        name: row.name,
        kind: row.kind,
        version: row.version,
        familyId: row.familyId || row.id,
        previousId: row.previousId || null,
        isCurrent: row.isCurrent !== false,
        state: row.state,
        mappingState: row.mappingState,
        accessType: row.accessType,
        pricePaise: row.pricePaise,
        currency: "INR",
        updatedAt: row.updatedAt
      };
    }
    __name(publicEntry, "publicEntry");
    async function verifyPrivateBucket(bucket) {
      try {
        const [meta] = await bucket.getMetadata();
        const config = meta.iamConfiguration;
        if (config?.uniformBucketLevelAccess?.enabled !== true || config?.publicAccessPrevention !== "enforced")
          return { ready: false, reason: "private_bucket_controls_required" };
        const [policy] = await bucket.iam.getPolicy({ requestedPolicyVersion: 3 });
        if (!Array.isArray(policy?.bindings) || policy.bindings.some((b2) => !Array.isArray(b2.members) || b2.members.some((m) => m === "allUsers" || m === "allAuthenticatedUsers")))
          return { ready: false, reason: "public_bucket_binding_or_unverified" };
        return { ready: true, reason: "private_controls_checked" };
      } catch (_) {
        return { ready: false, reason: "bucket_permission_or_metadata_unavailable" };
      }
    }
    __name(verifyPrivateBucket, "verifyPrivateBucket");
    function accessDecision(row, grant, school) {
      if (row?.state !== "published" || row.mappingState !== "verified" || row.packageVerified !== true || !HASH.test(row.packageSha256 || "")) return false;
      if (row.accessType === "free" && row.pricePaise === 0) return true;
      return row.accessType === "premium" && grant?.active === true && grant.schoolId === school && grant.templateId === row.id && grant.version === row.version && grant.source === "developer_grant";
    }
    __name(accessDecision, "accessDecision");
    function createGlobalIdCardLibrary({ db, bucket, now = Date.now, policyReviewed = process.env.SAARTHI_GLOBAL_ID_STORAGE_POLICY_VERIFIED === "true", analyzer = process.env.SAARTHI_GLOBAL_ID_PDFTOTEXT, imageAnalyzer = process.env.SAARTHI_GLOBAL_ID_PDFTOHTML, rasterizer = process.env.SAARTHI_GLOBAL_ID_PDFTOPPM, analyzeSource = analyzePdf, renderSource = renderReviewSource, ocrEnabled = process.env.SAARTHI_GLOBAL_ID_OCR_ENABLED === "true" }) {
      const collection = "global_id_card_library";
      const refs = /* @__PURE__ */ __name((id) => {
        if (!ID.test(id || "")) invalid(400, "Invalid template identity");
        return db.doc(collection + "/" + id);
      }, "refs");
      const familyRef = /* @__PURE__ */ __name((id) => {
        if (!ID.test(id || "")) invalid(400, "Invalid template family");
        return db.doc("global_id_card_families/" + id);
      }, "familyRef");
      let storageProbe = null;
      async function storageStatus() {
        if (!bucket) return { ready: false, reason: "not_configured" };
        if (!policyReviewed) return { ready: false, reason: "private_storage_review_required" };
        const t = now();
        if (storageProbe && t >= storageProbe.at && t - storageProbe.at < 6e4) return storageProbe.result;
        const result = await (bucket.verifyPrivateStorage?.() ?? verifyPrivateBucket(bucket));
        storageProbe = { at: now(), result };
        return result;
      }
      __name(storageStatus, "storageStatus");
      async function storage() {
        const status = await storageStatus();
        if (!status.ready) invalid(503, "Private template storage policy is not verified");
        return bucket;
      }
      __name(storage, "storage");
      async function list() {
        const snapshot = await db.collection(collection).orderBy("updatedAt", "desc").limit(200).get();
        const rows = snapshot.docs.map((doc) => doc.data());
        const families = [...new Set(rows.map((r) => r.familyId || r.id))];
        const current = new Map(await Promise.all(families.map(async (id) => {
          const s = await familyRef(id).get();
          return [id, s.exists ? s.data()?.currentId || null : void 0];
        })));
        return rows.map((row) => ({ ...row, isCurrent: current.get(row.familyId || row.id) === row.id || current.get(row.familyId || row.id) === void 0 && !row.previousId && row.state === "published" }));
      }
      __name(list, "list");
      async function developerAction(action, b2, actor) {
        if (action === "list") {
          const status = await storageStatus();
          return {
            success: true,
            templates: (await list()).filter((row) => row.state !== "deleted").map((row) => ({ ...publicEntry(row), schoolSelectionObserved: row.schoolSelectionObserved === true, detectedKind: row.analysis?.category?.kind || null, categoryEvidence: row.analysis?.category?.evidence || "unknown" })),
            paymentEnabled: false,
            storageConfigured: !!bucket,
            storageReady: status.ready,
            storageReason: status.reason,
            analysisConfigured: !!analyzer,
            imageAnalysisConfigured: !!imageAnalyzer,
            reviewRasterizerConfigured: !!rasterizer,
            ocrConfigured: ocrEnabled && !!rasterizer
          };
        }
        if (action === "runtime-check") {
          const status = await storageStatus();
          const checks = await probeRuntime(analyzer, imageAnalyzer, rasterizer);
          return {
            success: true,
            storageReady: status.ready,
            storageReason: status.reason,
            checks,
            ready: status.ready && checks.text && checks.imageGeometry && checks.raster
          };
        }
        if (action === "preflight") {
          const { bytes } = parseSource(b2);
          const analysis = await analyzeSource(bytes, analyzer, imageAnalyzer, { ocr: ocrEnabled, rasterizer });
          return { success: true, category: analysis.category, fields: [...new Set(analysis.pages.flatMap((p) => [
            ...p.candidates.map((r) => r.key),
            ...(p.imageCandidates || []).map((r) => r.suggestedRole).filter(Boolean),
            ...(p.labelSlots || []).map((r) => r.role)
          ]))] };
        }
        if (action === "create-revision") {
          const snap = await refs(b2.id).get(), row = snap.data();
          if (!snap.exists || row.state !== "published" || row.packageVerified !== true || row.accessType !== "free") invalid(409, "Only a published free template can be revised");
          const [source] = await (await storage()).file(row.sourcePath).download();
          if (source.length > MAX_PDF_BYTES || sha256(source) !== row.sourceSha256) invalid(503, "Original source checksum failed");
          return developerAction("upload", { name: row.name, kind: row.kind, previousId: row.id, syntheticSampleConfirmed: true, categoryConfirmed: true, pdfBase64: source.toString("base64") }, actor);
        }
        if (action === "upload") {
          const { name, kind, bytes, sourceSha256 } = parseSource(b2);
          const cleanTemplate = b2.cleanTemplate === true;
          let analysis = null;
          if (cleanTemplate) {
            if (b2.categoryConfirmed !== true) invalid(400, "Confirm the template category first.");
            let detected;
            try {
              detected = await analyzeSource(bytes, analyzer, imageAnalyzer, { ocr: false, rasterizer });
            } catch (error) {
              if (error.status === 400) throw error;
            }
            const rasters = await renderSource(bytes, detected?.pages ?? null, rasterizer, 600);
            if (detected && detected.pages.length !== Object.keys(rasters).length) invalid(400, "PDF analysis and render page counts differ.");
            const pages = detected?.pages ?? Object.entries(rasters).map(([side, png]) => {
              const header = Buffer.from(png.slice(0, 32), "base64");
              const w = header.readUInt32BE(16), h = header.readUInt32BE(20);
              if (w === 0 || h === 0 || w * 25.4 / 600 > 150.05 || h * 25.4 / 600 > 150.05)
                invalid(400, "PDF page is not a supported ID card size");
              return {
                side,
                canvasWidth: w * 72 / 600,
                canvasHeight: h * 72 / 600,
                printWidthMm: w * 25.4 / 600,
                printHeightMm: h * 25.4 / 600,
                candidates: []
              };
            });
            analysis = { ...detected, pages, cleanTemplate: true };
          } else if (analyzer) {
            analysis = await analyzeSource(bytes, analyzer, imageAnalyzer, { ocr: ocrEnabled, rasterizer });
          }
          if (analysis) {
            if (analysis.category?.evidence === "conflicting_headings") invalid(400, "PDF contains conflicting card categories. Correct the original PDF.");
            if (analysis.category?.kind && analysis.category.kind !== kind)
              invalid(400, "PDF category is " + analysis.category.kind + ". Select the matching category before uploading.");
            if (!analysis.category?.kind && b2.categoryConfirmed !== true)
              invalid(400, "PDF category could not be detected. Confirm the correct card category before uploading.");
          }
          const id = "gid-" + randomUUID().replaceAll("-", "");
          const ref = refs(id), sourcePath = "global-id-card-library/private/" + id + "/source.pdf";
          let parent = null;
          if (b2.previousId != null) {
            const snap = await refs(b2.previousId).get();
            parent = snap.data();
            if (!snap.exists || parent.state !== "published" || parent.kind !== kind || parent.accessType !== "free")
              invalid(409, "New revision requires an existing published free template of the same category");
          }
          const familyId = parent?.familyId || parent?.id || id;
          const family = familyRef(familyId);
          const object = (await storage()).file(sourcePath);
          await object.save(bytes, {
            resumable: false,
            validation: "crc32c",
            preconditionOpts: { ifGenerationMatch: 0 },
            metadata: {
              contentType: "application/pdf",
              cacheControl: "private,no-store",
              metadata: { sha256: sourceSha256 }
            }
          });
          const [readback] = await object.download();
          if (sha256(readback) !== sourceSha256) invalid(503, "Source storage readback failed; not registered");
          const row = {
            id,
            name,
            kind,
            familyId,
            previousId: parent?.id || null,
            version: 1,
            state: "draft",
            mappingState: "awaiting_analysis",
            packageVerified: false,
            sourcePath,
            sourceSha256,
            sourceBytes: bytes.length,
            ...analysis ? { mappingState: "review_required", analysis } : {},
            accessType: "free",
            pricePaise: 0,
            currency: "INR",
            createdBy: actor.uid,
            createdAt: now(),
            updatedAt: now()
          };
          await db.runTransaction(async (tx) => {
            const fs = await tx.get(family);
            const old = fs.data();
            if (parent) {
              const latest = await tx.get(refs(parent.id));
              if (latest.data()?.state !== "published" || latest.data()?.kind !== kind || latest.data()?.packageSha256 !== parent.packageSha256) invalid(409, "Previous version changed");
              row.version = Math.max(Number(old?.lastVersion) || 0, parent.version) + 1;
              if (row.version > 1e4) invalid(409, "Template version limit reached");
            } else if (fs.exists) invalid(409, "Template family already exists");
            tx.create(ref, row);
            tx.set(family, { familyId, lastVersion: row.version, currentId: fs.exists ? old.currentId ?? null : parent?.id || null, updatedAt: now() }, { merge: true });
          });
          return { success: true, template: publicEntry(row) };
        }
        if (action === "analyze") {
          const ref = refs(b2.id), snap = await ref.get(), row = snap.data();
          if (!snap.exists || row.state !== "draft") invalid(409, "Open a draft first");
          const [source] = await (await storage()).file(row.sourcePath).download();
          if (source.length > MAX_PDF_BYTES || sha256(source) !== row.sourceSha256) invalid(503, "Source checksum failed");
          const analysis = b2.force === true && !row.analysis?.cleanTemplate || !row.analysis?.pages?.length || !row.analysis.pages.every((p) => Array.isArray(p.candidates)) ? await analyzeSource(source, analyzer, imageAnalyzer, { ocr: ocrEnabled, rasterizer }) : row.analysis;
          await db.runTransaction(async (tx) => {
            const latest = await tx.get(ref);
            if (latest.data()?.state !== "draft" || latest.data()?.sourceSha256 !== row.sourceSha256) invalid(409, "Draft changed");
            tx.set(ref, { mappingState: "review_required", analysis, updatedAt: now() }, { merge: true });
          });
          return { success: true, analysis, sourceSha256: row.sourceSha256, mappingRevision: row.mappingRevision || 0, manualSlots: row.manualSlots ?? null };
        }
        async function verifiedMappingPackage(row) {
          if (row?.state !== "published" || row.packageVerified !== true || !HASH.test(row.packageSha256 || "") || !row.packagePath) invalid(409, "Open a published template first");
          const [bytes] = await (await storage()).file(row.packagePath).download();
          if (bytes.length > MAX_PDF_BYTES || sha256(bytes) !== row.packageSha256) invalid(503, "Package checksum failed");
          return JSON.parse(bytes.toString("utf8"));
        }
        __name(verifiedMappingPackage, "verifiedMappingPackage");
        if (action === "save-mapping" && b2.editPublished === true) {
          const ref = refs(b2.id), row = (await ref.get()).data();
          const pkg = await verifiedMappingPackage(row);
          const pages = Object.keys(pkg.backgrounds).map((side) => ({ ...pkg.manifest, side }));
          const manualSlots = sanitizeMapping(b2.slots, pages);
          const mappingRevision = b2.mappingRevision + 1;
          await db.runTransaction(async (tx) => {
            const current = (await tx.get(ref)).data();
            if (current?.state !== "published" || current.packageSha256 !== b2.sourceSha256 || current.packageSha256 !== row.packageSha256 || !Number.isInteger(b2.mappingRevision) || (current.publishedMappingDraft?.revision || 0) !== b2.mappingRevision)
              invalid(409, "Published template or draft changed. Reopen it.");
            tx.set(ref, { publishedMappingDraft: { manualSlots, revision: mappingRevision }, updatedAt: now() }, { merge: true });
          });
          return { success: true, mappingRevision };
        }
        if (action === "save-mapping") {
          const ref = refs(b2.id), snap = await ref.get(), row = snap.data();
          if (!snap.exists || row.state !== "draft" || row.packageVerified === true || row.sourceSha256 !== b2.sourceSha256 || !Number.isInteger(b2.mappingRevision) || b2.mappingRevision !== (row.mappingRevision || 0)) invalid(409, "Draft or mapping changed. Reopen it.");
          const [source] = await (await storage()).file(row.sourcePath).download();
          if (source.length > MAX_PDF_BYTES || sha256(source) !== row.sourceSha256) invalid(503, "Source checksum failed");
          const analysis = b2.force === true && !row.analysis?.cleanTemplate || !row.analysis?.pages?.length || !row.analysis.pages.every((p) => Array.isArray(p.candidates)) ? await analyzeSource(source, analyzer, imageAnalyzer, { ocr: ocrEnabled, rasterizer }) : row.analysis;
          const manualSlots = sanitizeMapping(b2.slots, analysis.pages), mappingRevision = b2.mappingRevision + 1;
          await db.runTransaction(async (tx) => {
            const latest = await tx.get(ref), current = latest.data();
            if (current?.state !== "draft" || current.packageVerified === true || current.sourceSha256 !== row.sourceSha256 || current.kind !== row.kind || (current.mappingRevision || 0) !== b2.mappingRevision) invalid(409, "Draft or mapping changed. Reopen it.");
            tx.set(ref, { manualSlots, mappingRevision, analysis, mappingState: "review_required", updatedAt: now(), mappingSavedBy: actor.uid }, { merge: true });
          });
          return { success: true, mappingRevision };
        }
        if (action === "preview") {
          const snap = await refs(b2.id).get(), row = snap.data();
          if (!snap.exists || row.state === "deleted") invalid(404, "Template not found");
          if (row.packageVerified === true && HASH.test(row.packageSha256 || "") && row.packagePath) {
            const [bytes] = await (await storage()).file(row.packagePath).download();
            if (bytes.length > MAX_PDF_BYTES || sha256(bytes) !== row.packageSha256) invalid(503, "Package checksum failed");
            const pkg = JSON.parse(bytes.toString("utf8"));
            const editing = b2.editPublished === true && row.state === "published";
            return {
              success: true,
              mode: "verified",
              rasters: pkg.backgrounds,
              manifest: pkg.manifest,
              ...editing ? {
                editPublished: true,
                sourceSha256: row.packageSha256,
                mappingRevision: row.publishedMappingDraft?.revision || 0,
                manualSlots: row.publishedMappingDraft?.manualSlots ?? null
              } : {}
            };
          }
          if (!["draft", "archived"].includes(row.state)) invalid(409, "Preview unavailable");
          if (!rasterizer) invalid(503, "Preview rasterizer unavailable");
          const [source] = await (await storage()).file(row.sourcePath).download();
          if (source.length > MAX_PDF_BYTES || sha256(source) !== row.sourceSha256) invalid(503, "Source checksum failed");
          const analysis = row.analysis?.pages?.length && row.analysis.pages.every((p) => Array.isArray(p.candidates)) ? row.analysis : await analyzeSource(source, analyzer, imageAnalyzer, { ocr: b2.trackMapping === true && ocrEnabled, rasterizer });
          return { success: true, mode: "private_reference", rasters: await renderSource(source, analysis.pages, rasterizer, b2.trackMapping === true ? 600 : 150), ...b2.trackMapping === true ? { analysis, sourceSha256: row.sourceSha256, mappingRevision: row.mappingRevision || 0, manualSlots: row.manualSlots ?? null } : {} };
        }
        if (action === "review-source") {
          const snap = await refs(b2.id).get(), row = snap.data();
          if (!snap.exists || row.state !== "draft" || row.mappingState !== "review_required" || row.sourceSha256 !== b2.sourceSha256 || !row.analysis?.pages) invalid(409, "Analyze the current draft first");
          const [source] = await (await storage()).file(row.sourcePath).download();
          if (source.length > MAX_PDF_BYTES || sha256(source) !== row.sourceSha256) invalid(503, "Source checksum failed");
          const rasters = await renderReviewSource(source, row.analysis.pages, rasterizer);
          return { success: true, sourceSha256: row.sourceSha256, rasters };
        }
        if (action === "review-clean-pdf") {
          const snap = await refs(b2.id).get(), row = snap.data();
          if (!snap.exists || row.state !== "draft" || row.mappingState !== "review_required" || row.sourceSha256 !== b2.sourceSha256 || !row.analysis?.pages) invalid(409, "Analyze the current draft first");
          await storage();
          const { bytes } = parseSource({ name: row.name, kind: row.kind, pdfBase64: b2.pdfBase64, syntheticSampleConfirmed: b2.syntheticSampleConfirmed });
          const rasters = await renderCleanCompanion(bytes, row.analysis.pages, analyzer, rasterizer);
          const latest = await refs(b2.id).get();
          if (latest.data()?.state !== "draft" || latest.data()?.sourceSha256 !== row.sourceSha256) invalid(409, "Draft changed");
          return { success: true, sourceSha256: row.sourceSha256, rasters };
        }
        if (action === "publish") {
          if (b2.reviewConfirmed !== true) invalid(400, "Confirm sample removal, geometry, fonts and real QR replacement");
          const ref = refs(b2.id), snap = await ref.get(), row = snap.data();
          const editing = b2.editPublished === true;
          if (editing) {
            const original = await verifiedMappingPackage(row);
            if (row.packageSha256 !== b2.sourceSha256 || !row.publishedMappingDraft?.manualSlots || row.publishedMappingDraft.revision !== b2.mappingRevision) invalid(409, "Published template or draft changed. Reopen it.");
            const incoming = b2.package?.manifest;
            if (!incoming || !Array.isArray(incoming.regions)) invalid(400, "Missing mapping regions");
            b2 = { ...b2, package: { manifest: { ...original.manifest, regions: incoming.regions }, backgrounds: original.backgrounds } };
          }
          if (!editing && (!snap.exists || row.state !== "draft" || row.mappingState !== "review_required" || b2.sourceSha256 !== row.sourceSha256)) invalid(409, "Analyze the current draft and review its clean package first");
          if (!editing && (row.mappingRevision || 0) !== (b2.mappingRevision ?? 0)) invalid(409, "Saved mapping changed. Regenerate final preview.");
          if (row.analysis?.category?.kind && row.analysis.category.kind !== row.kind)
            invalid(400, "PDF category mismatch. Correct the draft category before publishing.");
          if (row.analysis?.category?.evidence === "conflicting_headings") invalid(400, "Conflicting card categories");
          if (b2.package?.manifest?.regions?.some((r) => r?.key === "confirmedUniversalStudentUid" && r.overflow === "ellipsis"))
            invalid(400, "Student ID must fit in full. Resize the vertical output region.");
          const { bytes, sha256: packageSha256, clean } = validatePackage(b2.package, row.id, { allowTextTruncation: (editing || row.analysis?.cleanTemplate === true) && b2.textFitWarningConfirmed === true });
          if (editing && Object.keys(clean.backgrounds).length !== Object.keys(b2.package.backgrounds).length)
            invalid(400, "Published mapping must keep all verified artwork sides");
          if (!editing) verifySourceGeometry(clean, row.analysis?.pages);
          if (!editing && row.packageSha256 && row.packageSha256 !== packageSha256) invalid(409, "Published package is immutable; upload a new version as a new design");
          const nextVersion = editing ? Number(row.version || 1) + 1 : row.version;
          const packagePath = "global-id-card-library/verified/" + row.id + "/v" + nextVersion + "/" + packageSha256 + ".json";
          const object = (await storage()).file(packagePath);
          try {
            await object.save(bytes, {
              resumable: false,
              validation: "crc32c",
              preconditionOpts: { ifGenerationMatch: 0 },
              metadata: { contentType: "application/json", cacheControl: "private,no-store" }
            });
          } catch (e) {
            if (Number(e.code) !== 412) throw e;
          }
          const [readback] = await object.download();
          if (sha256(readback) !== packageSha256) invalid(503, "Clean package checksum failed");
          const published = await db.runTransaction(async (tx) => {
            const latest = await tx.get(ref), current = latest.data();
            const family = familyRef(row.familyId || row.id), fs = await tx.get(family), familyState = fs.data();
            if (editing) {
              if (current?.state !== "published" || current.packageSha256 !== row.packageSha256 || current.publishedMappingDraft?.revision !== b2.mappingRevision) invalid(409, "Published template or draft changed");
              const next2 = {
                version: nextVersion,
                packageSha256,
                packagePath,
                publishedMappingDraft: { revision: b2.mappingRevision },
                reviewedBy: actor.uid,
                reviewedAt: now(),
                updatedAt: now()
              };
              tx.set(ref, next2, { merge: true });
              return { ...current, ...next2 };
            }
            if (current?.state !== "draft" || current.sourceSha256 !== row.sourceSha256 || current.kind !== row.kind || (current.mappingRevision || 0) !== (row.mappingRevision || 0) || current.mappingState !== "review_required" || JSON.stringify(current.analysis?.category) !== JSON.stringify(row.analysis?.category) || JSON.stringify(current.analysis?.pages) !== JSON.stringify(row.analysis?.pages) || current.packageSha256 && current.packageSha256 !== packageSha256) invalid(409, "Draft changed");
            const next = {
              state: "published",
              mappingState: "verified",
              packageVerified: true,
              packageSha256,
              packagePath,
              reviewedBy: actor.uid,
              reviewedAt: now(),
              updatedAt: now()
            };
            tx.set(ref, next, { merge: true });
            if (!familyState?.currentId || row.version >= Number(familyState.currentVersion || 0))
              tx.set(family, {
                familyId: row.familyId || row.id,
                lastVersion: Math.max(row.version, Number(familyState?.lastVersion || 0)),
                currentId: row.id,
                currentVersion: row.version,
                updatedAt: now()
              }, { merge: true });
            return { ...current, ...next };
          });
          return { success: true, template: publicEntry(published) };
        }
        if (action === "make-current") {
          const ref = refs(b2.id), snap = await ref.get(), row = snap.data();
          if (!snap.exists || !["published", "archived"].includes(row.state) || row.mappingState !== "verified" || row.packageVerified !== true || row.accessType !== "free" || !HASH.test(row.packageSha256 || ""))
            invalid(409, "Only a verified free revision can be restored or made current");
          const [bytes] = await (await storage()).file(row.packagePath).download();
          if (bytes.length > MAX_PDF_BYTES || sha256(bytes) !== row.packageSha256) invalid(503, "Revision checksum failed");
          const family = familyRef(row.familyId || row.id);
          await db.runTransaction(async (tx) => {
            const latest = await tx.get(ref), fs = await tx.get(family), current = latest.data();
            if (!["published", "archived"].includes(current?.state) || current.packageSha256 !== row.packageSha256 || current.packageVerified !== true || current.accessType !== "free") invalid(409, "Revision changed");
            tx.set(ref, { state: "published", updatedAt: now(), updatedBy: actor.uid }, { merge: true });
            tx.set(family, {
              familyId: row.familyId || row.id,
              lastVersion: Math.max(row.version, Number(fs.data()?.lastVersion || 0)),
              currentId: row.id,
              currentVersion: row.version,
              updatedAt: now(),
              updatedBy: actor.uid
            }, { merge: true });
          });
          return { success: true };
        }
        if (action === "change-category") {
          if (!KINDS.has(b2.kind)) invalid(400, "Invalid category");
          const ref = refs(b2.id), snap = await ref.get(), row = snap.data();
          if (!snap.exists || row.state !== "draft" || row.packageVerified === true || row.previousId || row.version !== 1)
            invalid(409, "Only an unpublished original draft can change category");
          const [bytes] = await (await storage()).file(row.sourcePath).download();
          if (bytes.length > MAX_PDF_BYTES || sha256(bytes) !== row.sourceSha256) invalid(503, "Source checksum failed");
          const analysis = await analyzeSource(bytes, analyzer, imageAnalyzer, { ocr: ocrEnabled, rasterizer });
          if (analysis.category?.kind !== b2.kind) invalid(400, "PDF does not explicitly match the requested category");
          await db.runTransaction(async (tx) => {
            const latest = await tx.get(ref), current = latest.data();
            if (current?.state !== "draft" || current.packageVerified === true || current.previousId || current.version !== 1 || current.sourceSha256 !== row.sourceSha256 || current.kind !== row.kind) invalid(409, "Draft changed");
            tx.set(ref, { kind: b2.kind, analysis, mappingState: "review_required", updatedAt: now(), updatedBy: actor.uid }, { merge: true });
          });
          return { success: true };
        }
        if (action === "delete") {
          if (b2.confirmed !== true) invalid(400, "Confirm template deletion");
          const ref = refs(b2.id);
          await db.runTransaction(async (tx) => {
            const snap = await tx.get(ref), row = snap.data();
            if (!snap.exists) invalid(404, "Template not found");
            if (row.state === "deleted") return;
            if (!["draft", "archived", "published"].includes(row.state)) invalid(409, "Template cannot be deleted");
            const published = row.state === "published" || row.packageVerified === true || !!row.packagePath;
            if (published && b2.revokePublished !== true) invalid(400, "Confirm removal of this published template from all schools");
            if (published && row.schoolSelectionObserved === true) invalid(409, "Template is protected: a school selection has been observed.");
            if (published && b2.confirmUnused !== true) invalid(400, "Confirm no school has selected this template, including older or offline devices");
            const familyId = row.familyId || row.id, family = familyRef(familyId), fs = await tx.get(family);
            let replacement = null;
            if (fs.data()?.currentId === row.id) {
              let previousId = row.previousId;
              const seen = /* @__PURE__ */ new Set([row.id]);
              while (ID.test(previousId || "") && !seen.has(previousId) && seen.size <= 200) {
                seen.add(previousId);
                const prev = (await tx.get(refs(previousId))).data();
                if (!prev || (prev.familyId || prev.id) !== familyId || prev.kind !== row.kind) break;
                if (accessDecision(prev, null, null) && prev.accessType === "free") {
                  replacement = prev;
                  break;
                }
                previousId = prev.previousId;
              }
            }
            tx.set(ref, { state: "deleted", deletedAt: now(), deletedBy: actor.uid, updatedAt: now() }, { merge: true });
            if (fs.data()?.currentId === row.id) tx.set(family, { currentId: replacement?.id || null, currentVersion: replacement?.version || 0, updatedAt: now() }, { merge: true });
          });
          return { success: true };
        }
        if (action === "archive" || action === "restore") {
          const ref = refs(b2.id);
          const row = await db.runTransaction(async (tx) => {
            const snap = await tx.get(ref), old = snap.data();
            if (!snap.exists || old.state === "deleted") invalid(404, "Template not found");
            const family = familyRef(old.familyId || old.id), fs = await tx.get(family);
            const next = { state: action === "archive" ? "archived" : "draft", updatedAt: now(), updatedBy: actor.uid };
            tx.set(ref, next, { merge: true });
            if (action === "archive" && fs.data()?.currentId === old.id) tx.set(family, { currentId: null, currentVersion: 0, updatedAt: now() }, { merge: true });
            return { ...old, ...next };
          });
          return { success: true, template: publicEntry(row) };
        }
        if (action === "grant") {
          if (!SCHOOL.test(b2.schoolId || "")) invalid(400, "Invalid school identity");
          const ref = refs(b2.id);
          const schoolRef = db.doc("platform_schools/" + b2.schoolId);
          const grantRef = db.doc("global_id_card_entitlements/" + b2.schoolId + "/templates/" + b2.id);
          await db.runTransaction(async (tx) => {
            const [t, s] = await Promise.all([tx.get(ref), tx.get(schoolRef)]);
            const row = t.data();
            if (!t.exists || !s.exists || s.data().managed !== true || s.data().deletedAt || row.state !== "published" || row.packageVerified !== true) invalid(409, "Verified published template and active school required");
            tx.set(grantRef, {
              schoolId: b2.schoolId,
              templateId: b2.id,
              version: row.version,
              active: true,
              source: "developer_grant",
              actor: actor.uid,
              updatedAt: now()
            });
          });
          return { success: true };
        }
        invalid(400, "Unknown global ID card operation");
      }
      __name(developerAction, "developerAction");
      async function schoolAction(action, b2, member, { selectedKind } = {}) {
        if (action === "package" || action === "access") {
          await storage();
          const snap = await refs(b2.id).get(), row = snap.data();
          if (!snap.exists || (selectedKind ? row.kind !== selectedKind : row.version !== b2.version)) invalid(404, "Template version unavailable");
          const grant = row.accessType === "premium" ? (await db.doc("global_id_card_entitlements/" + member.schoolId + "/templates/" + row.id).get()).data() : null;
          if (!accessDecision(row, grant, member.schoolId)) invalid(403, "Template access not verified");
          if (action === "access") return { success: true, schoolId: member.schoolId, uid: member.uid, packageSha256: row.packageSha256 };
          const [bytes] = await (await storage()).file(row.packagePath).download();
          if (bytes.length > MAX_PDF_BYTES || sha256(bytes) !== row.packageSha256) invalid(503, "Template checksum failed");
          return { success: true, schoolId: member.schoolId, template: publicEntry(row), packageSha256: row.packageSha256, packageBase64: bytes.toString("base64") };
        }
        if (action !== "list") invalid(400, "Unknown global ID card operation");
        if (!(await storageStatus()).ready) invalid(503, "Private template storage policy is not verified");
        const rows = (await list()).filter((r) => r.state === "published" && r.mappingState === "verified" && r.packageVerified === true && HASH.test(r.packageSha256 || ""));
        const templates = await Promise.all(rows.map(async (row) => {
          const grant = row.accessType === "premium" ? (await db.doc("global_id_card_entitlements/" + member.schoolId + "/templates/" + row.id).get()).data() : null;
          return { ...publicEntry(row), packageSha256: row.packageSha256, unlocked: accessDecision(row, grant, member.schoolId) };
        }));
        const serverTime = now(), expiresAt = Math.min(serverTime + 24 * 36e5, Number(member.entitlement?.expiresAt || 0));
        return { success: true, schoolId: member.schoolId, uid: member.uid, templates, paymentEnabled: false, serverTime, expiresAt };
      }
      __name(schoolAction, "schoolAction");
      async function protectSchoolSelection(kind, id) {
        if (!KINDS.has(kind)) invalid(400, "Invalid ID category");
        const ref = refs(id);
        await db.runTransaction(async (tx) => {
          const snap = await tx.get(ref), row = snap.data();
          if (!snap.exists || row.kind !== kind || !accessDecision(row, null, null) || row.accessType !== "free")
            invalid(409, "Selected global template is unavailable. Choose another design.");
          if (row.schoolSelectionObserved !== true) tx.set(ref, { schoolSelectionObserved: true, schoolSelectionObservedAt: now() }, { merge: true });
        });
      }
      __name(protectSchoolSelection, "protectSchoolSelection");
      return { developerAction, schoolAction, protectSchoolSelection };
    }
    __name(createGlobalIdCardLibrary, "createGlobalIdCardLibrary");
    async function readSelectionUsagePage({ db, readSelection, cursor = null }) {
      if (cursor !== null && (typeof cursor !== "string" || !cursor || cursor.length > 200 || cursor.includes("/")))
        invalid(400, "Invalid usage cursor");
      const size = 4;
      let query = db.collection("platform_schools").orderBy("__name__");
      if (cursor !== null) query = query.startAfter(db.doc("platform_schools/" + cursor));
      const snapshot = await query.limit(size + 1).get();
      const docs = snapshot.docs.slice(0, size), counts = /* @__PURE__ */ Object.create(null);
      let verified = 0, unverified = 0;
      const reasons = /* @__PURE__ */ Object.create(null);
      const unknown = /* @__PURE__ */ __name((code) => {
        unverified++;
        reasons[code] = (reasons[code] || 0) + 1;
      }, "unknown");
      await Promise.all(docs.map(async (doc) => {
        const row = doc.data(), school = doc.id;
        if (row.managed !== true || row.deletedAt) return;
        if (!SCHOOL.test(school) || row.schoolId !== void 0 && row.schoolId !== school) {
          unknown("SCHOOL_IDENTITY_UNVERIFIED");
          return;
        }
        try {
          const reply = await readSelection(school);
          if (reply?.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || reply.pointRead !== true || reply.unchanged || reply.partial || reply.partialRecords || reply.missingRecords?.length || !reply.records || typeof reply.records !== "object" || Array.isArray(reply.records) || Object.keys(reply.records).some((key) => key !== "document_templates"))
            throw Object.assign(Error("Unverified selection response"), { code: "SELECTION_RESPONSE_UNVERIFIED" });
          const record = reply.records.document_templates;
          if (record !== void 0 && (!record || typeof record !== "object" || Array.isArray(record) || record.schoolId !== void 0 && record.schoolId !== school))
            throw Object.assign(Error("Invalid selection record"), { code: "SELECTION_RECORD_UNVERIFIED" });
          if (record && !record._syncDeleted && !record.deleted) {
            for (const kind of KINDS) {
              const value = record[kind];
              if (typeof value === "string" && value.startsWith("manifest:")) {
                const id = value.slice(9), key = kind + ":" + id;
                if (ID.test(id)) counts[key] = (counts[key] || 0) + 1;
              }
            }
          }
          verified++;
        } catch (error) {
          const code = typeof error?.code === "string" && /^[A-Z_0-9]{1,80}$/.test(error.code) ? error.code : "SELECTION_READ_UNAVAILABLE";
          unknown(code);
        }
      }));
      return {
        success: true,
        counts,
        verified,
        unverified,
        reasons,
        nextCursor: snapshot.docs.length > size ? docs[docs.length - 1].id : null
      };
    }
    __name(readSelectionUsagePage, "readSelectionUsagePage");
    module.exports = { createGlobalIdCardLibrary, parseSource, accessDecision, publicEntry, verifyPrivateBucket, MAX_PDF_BYTES, readSelectionUsagePage };
  }
});

// ../functions/promotion-authority.js
var require_promotion_authority = __commonJS({
  "../functions/promotion-authority.js"(exports, module) {
    "use strict";
    var deny = /* @__PURE__ */ __name((code) => {
      throw Object.assign(
        Error("Final Exam promotion requires verified school records."),
        { status: 409, code, publicMessage: true }
      );
    }, "deny");
    var cls = /* @__PURE__ */ __name((value) => {
      const found = /^Class ([1-9]|1[0-2])$/.exec(String(value ?? ""));
      return found ? Number(found[1]) : 0;
    }, "cls");
    var same = /* @__PURE__ */ __name((a, b2) => String(a ?? "") === String(b2 ?? ""), "same");
    function hasChangedPromotion(old, next) {
      if (!old || !next) return false;
      return old.promotionTransactionId !== next.promotionTransactionId || old.classMovement !== next.classMovement || old.promotionExamId !== next.promotionExamId || old.promotionExamId && (old.class !== next.class || old.studentClass !== next.studentClass);
    }
    __name(hasChangedPromotion, "hasChangedPromotion");
    function validatePromotionAuthority({ schoolId: schoolId2, studentId, previous, next, exam, result, policy }) {
      if (!previous || !next || !exam || !result || previous.schoolId !== schoolId2 || next.schoolId !== schoolId2 || exam.schoolId !== schoolId2 || result.schoolId !== schoolId2 || previous._syncDeleted === true || next._syncDeleted === true || previous.active === false || previous.deleted === true)
        deny("PROMOTION_SCHOOL_OR_OWNER_INVALID");
      const examId = next.promotionExamId, move = next.classMovement;
      if (typeof examId !== "string" || !examId || examId.includes("/") || next.promotionTransactionId !== "promotion:" + examId + ":" + studentId || exam.examId !== examId || exam.isFinal !== true || exam.completed === false || ["draft", "scheduled", "in_progress"].includes(exam.status) || result.examId !== void 0 && result.examId !== examId || result.studentId !== studentId || result._syncDeleted === true)
        deny("PROMOTION_FINAL_EXAM_INVALID");
      if (previous.mobileStableId !== next.mobileStableId || previous.rollNo !== next.rollNo || !same(previous.section, next.section) || result.personId != null && result.personId !== (previous.mobileStableId || studentId))
        deny("PROMOTION_PERSON_IDENTITY_CHANGED");
      const before = cls(previous.class ?? previous.studentClass), after = cls(next.class ?? next.studentClass);
      if (!before || !after || cls(exam.studentClass) !== before || result.studentClass && cls(result.studentClass) !== before || next.studentClass !== void 0 && next.studentClass !== next.class || next.previousClass !== void 0 && next.previousClass !== previous.class || !same(exam.academicSession, result.academicSession) || next.promotionPending !== true || next.promotionSyncState !== "Pending")
        deny("PROMOTION_CLASS_SESSION_MISMATCH");
      const subjects = exam.subjects, marks = result.marks;
      const full = exam.fullMarks, pass = exam.passMarks;
      if (!Array.isArray(subjects) || !subjects.length || subjects.some((s) => typeof s !== "string" || !s.trim()) || new Set(subjects.map((s) => s.toLowerCase())).size !== subjects.length || !marks || typeof marks !== "object" || Array.isArray(marks) || Object.keys(marks).length !== subjects.length || typeof full !== "number" || !Number.isFinite(full) || full <= 0 || typeof pass !== "number" || !Number.isFinite(pass) || pass < 0 || pass > full)
        deny("PROMOTION_MARKS_NOT_VERIFIED");
      const values = subjects.map((s) => marks[s]);
      if (values.some((v) => typeof v !== "number" || !Number.isFinite(v) || v < 0 || v > full))
        deny("PROMOTION_MARKS_INVALID");
      const actual = values.every((v) => v >= pass) ? "PASS" : "FAIL";
      if (result.result !== actual || next.lastExamResult !== actual)
        deny("PROMOTION_RESULT_MISMATCH");
      const isPass = actual === "PASS", isFail = actual === "FAIL";
      const permitted = move === "PROMOTED" && isPass && before < 12 && after === before + 1 || move === "RETAINED" && isFail && after === before || move === "GRADUATED" && isPass && before === 12 && after === 12 || move === "FORCE_PROMOTED" && isFail && before < 12 && after === before + 1 && previous.classMovement === "RETAINED" && previous.promotionExamId === examId && policy?.schoolId === schoolId2 && policy.allowForcedPromotion === true && typeof next.promotionOverrideReason === "string" && next.promotionOverrideReason.trim().length > 0 && next.promotionOverrideReason.length <= 500;
      if (!permitted) deny("PROMOTION_DECISION_NOT_AUTHORIZED");
      return { examId, movement: move, studentId };
    }
    __name(validatePromotionAuthority, "validatePromotionAuthority");
    module.exports = { hasChangedPromotion, validatePromotionAuthority };
  }
});

// ../functions/live-sync.js
var require_live_sync = __commonJS({
  "../functions/live-sync.js"(exports, module) {
    "use strict";
    var { createHash, createHmac } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var { hasChangedPromotion, validatePromotionAuthority } = require_promotion_authority();
    var COLLECTIONS = /* @__PURE__ */ new Set(["school_expenses", "school_calendar", "school_notices", "school_settings", "students_directory", "teachers_directory", "fee_settings", "fee_ledger", "fee_payments", "teacher_salary", "attendance_records", "attendance_logs", "teacher_attendance", "teacher_schedules", "exams", "exam_results", "exam_center_results", "documents", "student_scan_index", "scanner_devices", "school_config"]);
    var payloadHash = /* @__PURE__ */ __name((record) => createHash("sha256").update(canonical({ deleted: record._syncDeleted === true, data: Object.fromEntries(Object.entries(record).filter(([key]) => !key.startsWith("_sync"))) })).digest("hex"), "payloadHash");
    var refuse = /* @__PURE__ */ __name((status, code) => {
      throw Object.assign(Error("Live sync admission requires verified school state."), { status, code, publicMessage: true });
    }, "refuse");
    function createLiveSync({ edge, schools = [], now = Date.now }) {
      const enabled = /* @__PURE__ */ __name((school) => schools.includes(school) && edge?.enabled(school) === true, "enabled");
      async function command(school, body) {
        if (!enabled(school)) refuse(412, "LIVE_SYNC_DISABLED");
        return edge.rpc(school, "live", body);
      }
      __name(command, "command");
      async function resolve(school, collection, id, readDrive, cachedBaseline) {
        const result = await command(school, { command: "read", collection, id });
        if (result.source !== "drive") return { result, baseline: null };
        if (cachedBaseline && cachedBaseline.schoolId === school && cachedBaseline._syncRevision === result.recordRevision && payloadHash(cachedBaseline) === result.payloadHash) {
          return { result: { ...result, record: cachedBaseline }, baseline: { ...cachedBaseline, _syncRevision: result.driveRevision } };
        }
        const reply = await readDrive({ action: "managed_records", operation: "read", collection, id, syncProtocol: 2 });
        const record = reply?.records?.[id];
        if (reply?.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || reply.pointRead !== true || !record || record.schoolId !== school || record._syncRevision !== result.driveRevision || payloadHash(record) !== result.payloadHash) refuse(503, "LIVE_DRIVE_READ_UNVERIFIED");
        return { result: { ...result, record: { ...record, _syncRevision: result.recordRevision } }, baseline: record };
      }
      __name(resolve, "resolve");
      async function read(school, collection, id, readDrive) {
        return (await resolve(school, collection, id, readDrive)).result;
      }
      __name(read, "read");
      async function commit(school, body, readDrive) {
        const { cachedBaseline, promotionProof: _untrustedProof, ...wire } = body;
        const { result, baseline } = await resolve(school, body.collection, body.id, readDrive, cachedBaseline);
        if (body.collection === "teachers_directory" && result.teacherPhoneBackfillPending === true) {
          const changesPhone = body.operation === "write" ? body.data?.phone : body.operation === "patch" ? body.data?.set?.phone : null;
          if (changesPhone != null && String(changesPhone).replace(/\D/g, "") !== String(result.record?.phone ?? "").replace(/\D/g, "")) {
            const batch = await command(school, { command: "teacherPhoneBackfillList", collection: "teachers_directory" });
            if (batch?.schoolId !== school || batch.liveProtocol !== 1 || !Array.isArray(batch.ids) || batch.ids.length > 12)
              refuse(503, "TEACHER_PHONE_BACKFILL_UNVERIFIED");
            for (let offset = 0; offset < batch.ids.length; offset += 4) {
              await Promise.all(batch.ids.slice(offset, offset + 4).map(async (id) => {
                const peer = await resolve(school, "teachers_directory", id, readDrive);
                const record = peer.baseline ?? peer.result.record;
                if (!record || typeof peer.result.recordRevision !== "string") refuse(503, "TEACHER_PHONE_BACKFILL_UNVERIFIED");
                const saved = await command(school, {
                  command: "teacherPhoneBackfillApply",
                  collection: "teachers_directory",
                  id,
                  expectedRevision: peer.result.recordRevision,
                  record
                });
                if (saved?.schoolId !== school || saved.id !== id || saved.indexed !== true)
                  refuse(503, "TEACHER_PHONE_BACKFILL_UNVERIFIED");
              }));
            }
          }
        }
        let promotionProof;
        if (body.collection === "students_directory" && body.operation === "write" && result.record && body.data && hasChangedPromotion(result.record, body.data)) {
          const examId = body.data.promotionExamId, studentId = body.id;
          if (typeof examId !== "string" || !examId || typeof studentId !== "string")
            refuse(409, "PROMOTION_FINAL_EXAM_INVALID");
          const [examReply, resultReply] = await Promise.all([
            resolve(school, "exams", examId, readDrive),
            resolve(school, "exam_center_results", examId + "_" + studentId, readDrive)
          ]);
          const exam = examReply.result.record, marks = resultReply.result.record;
          const examRevision = examReply.result.recordRevision, resultRevision = resultReply.result.recordRevision;
          if (!exam || !marks || typeof examRevision !== "string" || typeof resultRevision !== "string")
            refuse(412, "PROMOTION_VERIFIED_SOURCE_REQUIRED");
          let policyReply;
          if (body.data.classMovement === "FORCE_PROMOTED") {
            policyReply = await resolve(school, "school_settings", "promotion_policy", readDrive);
            if (!policyReply.result.record || typeof policyReply.result.recordRevision !== "string")
              refuse(412, "PROMOTION_POLICY_PROOF_REQUIRED");
          }
          validatePromotionAuthority({
            schoolId: school,
            studentId,
            previous: result.record,
            next: body.data,
            exam,
            result: marks,
            policy: policyReply?.result.record
          });
          promotionProof = {
            examId,
            examRevision,
            resultId: examId + "_" + studentId,
            resultRevision,
            ...policyReply ? { policyRevision: policyReply.result.recordRevision } : {}
          };
        }
        return command(school, {
          ...wire,
          command: "commit",
          ...baseline ? { baseline } : {},
          ...promotionProof ? { promotionProof } : {}
        });
      }
      __name(commit, "commit");
      async function payrollRecovery(school, body, readDrive) {
        const publishing = body.command === "bundleCommit";
        if (!publishing && body.command !== "payrollRecoveryPreview") refuse(400, "PAYROLL_RECOVERY_INVALID_COMMAND");
        if (publishing) {
          const prior = await command(school, { command: "bundleReceipt", bundleId: body.bundleId, operations: body.operations });
          if (prior?.schoolId !== school || typeof prior.found !== "boolean") refuse(502, "PAYROLL_RECEIPT_UNVERIFIED");
          if (prior.found === true) return prior.receipt;
        }
        const targets = publishing ? body.operations : [{ collection: "teacher_salary", id: body.salaryId }, { collection: "school_settings", id: body.advanceId }];
        if (!Array.isArray(targets) || targets.length !== 2 || targets[0].collection !== "teacher_salary" || targets[1].collection !== "school_settings") refuse(400, "PAYROLL_RECOVERY_INVALID_PAIR");
        const records = await Promise.all(targets.map((op) => resolve(school, op.collection, op.id, readDrive)));
        if (records.some(({ result }, i) => result.schoolId !== school || !result.record || result.record._syncDeleted === true || publishing && result.recordRevision !== targets[i].expectedRevision)) refuse(409, "PAYROLL_RECOVERY_BASELINE_CHANGED");
        const payrollBaselines = records.map(({ baseline }) => baseline);
        return command(school, { ...body, payrollBaselines });
      }
      __name(payrollRecovery, "payrollRecovery");
      async function replay(school, body, readDrive) {
        const result = await command(school, body), cache = /* @__PURE__ */ new Map();
        const authority = body.command === "changes" ? await command(school, { command: "head" }) : null;
        const rows = body.command === "changes" ? result.events : result.records;
        if (!Array.isArray(rows)) refuse(502, "LIVE_REPLAY_UNVERIFIED");
        for (const entry of rows) {
          const collection = body.command === "changes" ? entry.collection : body.collection, key = collection + "/" + entry.id;
          if (authority?.collections?.find((item) => item.collection === collection)?.state === "legacy") {
            entry.record = null;
            entry.retired = true;
            entry.source = "drive";
            entry.recordAuthority = "school-drive";
            continue;
          }
          if (!cache.has(key)) cache.set(key, await read(school, collection, entry.id, readDrive));
          const current = cache.get(key);
          if (!current.record) refuse(503, "LIVE_DRIVE_READ_UNVERIFIED");
          entry.record = current.record;
          entry.coalesced = true;
        }
        if (body.command === "snapshot" && (await command(school, { command: "head" })).cursor !== body.at) refuse(409, "LIVE_SNAPSHOT_CHANGED");
        return result;
      }
      __name(replay, "replay");
      async function prepare(school, collection, read2) {
        if (!COLLECTIONS.has(collection)) refuse(412, "LIVE_COLLECTION_NOT_ADMITTED");
        const source = await read2({ action: "managed_records", operation: "read", collection, syncProtocol: 2 });
        if (source.success !== true || source.schoolId !== school || source.syncProtocol !== 2 || !source.records || typeof source.records !== "object" || Array.isArray(source.records) || typeof source.collectionRevision !== "string" || source.missingRecords?.length || source.partialRecords === true || source.partial === true || source.pointRead === true || source.unchanged === true) refuse(502, "LIVE_BASELINE_UNVERIFIED");
        const entries = Object.entries(source.records).filter(([id]) => collection !== "school_settings" || id !== "staff_payroll_directory");
        if (entries.length > 1e5) refuse(413, "LIVE_BASELINE_TOO_LARGE");
        const fingerprint = createHash("sha256").update(canonical(Object.fromEntries(entries))).digest("hex");
        const started = await command(school, { command: "seedBegin", collection, count: entries.length, fingerprint, sourceRevision: source.collectionRevision, replaceSeeding: true });
        if (started.state === "active") return { liveProtocol: 1, schoolId: school, state: "active" };
        let rows = [], bytes = 0;
        for (const [id, data] of entries) {
          const size = Buffer.byteLength(JSON.stringify({ id, data }));
          if (size > 25e4) refuse(413, "LIVE_BASELINE_RECORD_TOO_LARGE");
          if (rows.length && (rows.length === 100 || bytes + size > 25e4)) {
            await command(school, { command: "seedPage", collection, fingerprint, rows });
            rows = [];
            bytes = 0;
          }
          rows.push({ id, data });
          bytes += size;
        }
        if (rows.length) await command(school, { command: "seedPage", collection, fingerprint, rows });
        const verified = await read2({ action: "managed_records", operation: "read", collection, syncProtocol: 2, knownRevision: source.collectionRevision });
        if (verified.schoolId !== school || verified.success !== true || verified.syncProtocol !== 2 || verified.collectionRevision !== source.collectionRevision || verified.unchanged !== true) refuse(409, "LIVE_BASELINE_CHANGED");
        return { liveProtocol: 1, schoolId: school, ...await command(school, { command: "seedSeal", collection, fingerprint }) };
      }
      __name(prepare, "prepare");
      async function drain(school, deliver, readArchiveFile) {
        const { job } = await command(school, { command: "backupClaim" });
        if (!job) return { processed: 0 };
        const finish = /* @__PURE__ */ __name((values) => command(school, { command: "backupFinish", sequence: job.seq, claim: job.claim, ...values }), "finish");
        try {
          let archiveFiles;
          const document = job.request.collection === "documents" && job.request.operation === "write" ? job.request.data : null;
          if (document?.bundleId !== void 0) {
            if (typeof document.bundleId !== "string" || !Array.isArray(document.bundleMedia) || typeof document.bundleManifestHash !== "string") refuse(409, "LIVE_BUNDLE_ARCHIVE_INVALID");
            const archive = await command(school, { command: "bundleArchive", bundleId: document.bundleId });
            if (archive?.bundleProtocol !== 1 || archive.schoolId !== school || archive.bundleId !== document.bundleId || archive.archiveReady !== true || archive.mediaManifestHash !== document.bundleManifestHash || !Array.isArray(archive.files) || archive.files.length !== document.bundleMedia.length)
              refuse(503, "LIVE_MEDIA_ARCHIVE_PENDING");
            for (let i = 0; i < archive.files.length; i++) {
              const previous = document.bundleMedia[i], next = archive.files[i];
              if (next.kind !== previous.kind || next.id !== previous.id || next.sha256 !== previous.sha256 || next.sizeBytes !== previous.sizeBytes || next.mime !== previous.mime || typeof next.fileId !== "string" || !/^[A-Za-z0-9_-]{1,200}$/.test(next.fileId)) refuse(409, "LIVE_MEDIA_ARCHIVE_MISMATCH");
            }
            if (typeof readArchiveFile !== "function") refuse(503, "LIVE_DRIVE_FILE_READBACK_REQUIRED");
            for (const file of archive.files) {
              const maxBytes = file.kind === "photo" ? 40 * 1024 : file.kind === "idCard" ? 85 * 1024 : file.kind === "receipt" ? 30 * 1024 : file.kind === "marksheet" ? 150 * 1024 : 0;
              if (!maxBytes || !Number.isSafeInteger(file.sizeBytes) || file.sizeBytes < 16 || file.sizeBytes > maxBytes)
                refuse(409, "LIVE_DRIVE_FILE_PROOF_INVALID");
              const readback2 = await readArchiveFile(file.fileId);
              const encoded = readback2?.base64;
              if (readback2?.success !== true || readback2.schoolId !== school || readback2.mime !== file.mime || typeof encoded !== "string" || encoded.length !== Math.ceil(file.sizeBytes / 3) * 4 || !/^[A-Za-z0-9+/]*={0,2}$/.test(encoded))
                refuse(502, "LIVE_DRIVE_FILE_READ_UNVERIFIED");
              const bytes = Buffer.from(encoded, "base64");
              if (bytes.length !== file.sizeBytes || bytes.toString("base64") !== encoded || createHash("sha256").update(bytes).digest("hex") !== file.sha256)
                refuse(502, "LIVE_DRIVE_FILE_SHA_UNVERIFIED");
              if (file.kind !== "photo" && (bytes.subarray(0, 5).toString("ascii") !== "%PDF-" || !bytes.subarray(Math.max(0, bytes.length - 2048)).toString("latin1").includes("%%EOF")))
                refuse(502, "LIVE_DRIVE_PDF_READ_UNVERIFIED");
            }
            archiveFiles = archive.files;
            job.request.data = { ...document, bundleMedia: archiveFiles, fileId: archiveFiles[0].fileId };
          }
          const ack = await deliver(job.request);
          const record = ack?.record;
          if (job.request.operation === "delete" && job.request.deleteEverywhereVersion === 1 && (ack?.deleteEverywhereVersion !== 1 || ack.driveDeletionComplete !== true || ack.firebaseDeletionComplete !== true || record?._syncDeleted !== true || record?._syncErasePlan?.complete !== true))
            refuse(503, "LIVE_DELETE_EVERYWHERE_PENDING");
          if (ack?.success !== true || ack.schoolId !== school || ack.syncProtocol !== 2 || typeof ack.recordRevision !== "string" || !ack.recordRevision || /^(live-|cf-)/.test(ack.recordRevision) || record && (record.schoolId !== school || record._syncRevision !== void 0 && record._syncRevision !== ack.recordRevision || record.id !== void 0 && record.id !== job.request.id || record._syncOperationId !== void 0 && record._syncOperationId !== job.request.operationId)) refuse(502, "LIVE_BACKUP_ACK_UNVERIFIED");
          const readback = await deliver({
            action: "managed_records",
            operation: "read",
            collection: job.request.collection,
            id: job.request.id,
            syncProtocol: 2
          });
          if (readback?.success !== true || readback.schoolId !== school || readback.syncProtocol !== 2 || readback.pointRead !== true)
            refuse(502, "LIVE_BACKUP_READBACK_REQUIRED");
          const proof = readback.records?.[job.request.id];
          if (!proof || proof.schoolId !== school || proof._syncRevision !== ack.recordRevision || proof._syncOperationId !== job.request.operationId) refuse(502, "LIVE_BACKUP_ACK_UNVERIFIED");
          const expected = job.request.operation === "delete" ? { schoolId: school, _syncDeleted: true } : job.request.data;
          const savedRecord = { ...proof };
          if (!Object.hasOwn(expected, "id") && savedRecord.id === job.request.id) delete savedRecord.id;
          if (payloadHash(savedRecord) !== payloadHash(expected)) refuse(502, "LIVE_BACKUP_CONTENT_UNVERIFIED");
          const saved = await finish({ verified: true, driveRevision: ack.recordRevision, ...archiveFiles ? { archiveFiles } : {} });
          return { processed: saved.accepted ? 1 : 0 };
        } catch (error) {
          const review = [400, 401, 403, 409, 422].includes(error.status);
          await finish({ verified: false, review, retryAt: now() + Math.max(5e3, Math.min(864e5, Number(error.retryAfterMs) || 0)) });
          return { processed: 0 };
        }
      }
      __name(drain, "drain");
      async function rollback(school, collection, readDrive, rollbackToken, { readCollection = false } = {}) {
        if (!COLLECTIONS.has(collection)) refuse(412, "LIVE_COLLECTION_NOT_ADMITTED");
        const head = await command(school, { command: "head" });
        let driveRecords;
        if (readCollection) {
          const source = await readDrive({ action: "managed_records", operation: "read", collection, syncProtocol: 2 });
          if (source?.success !== true || source.schoolId !== school || source.syncProtocol !== 2 || typeof source.collectionRevision !== "string" || !source.records || typeof source.records !== "object" || Array.isArray(source.records) || source.partialRecords || source.partial || source.pointRead || source.unchanged || source.missingRecords?.length) refuse(503, "LIVE_ROLLBACK_DRIVE_UNVERIFIED");
          driveRecords = source.records;
        }
        const rows = [];
        let after = "";
        do {
          const page = await command(school, { command: "rollbackSnapshot", collection, at: head.cursor, after });
          if (!Array.isArray(page.records) || driveRecords && (page.schoolId !== school || page.liveProtocol !== 1 || page.cursor !== head.cursor)) refuse(502, "LIVE_ROLLBACK_UNVERIFIED");
          for (const entry of page.records) {
            if (!entry.driveRevision || !entry.payloadHash) refuse(409, "LIVE_BACKUP_PENDING");
            let record;
            if (driveRecords) {
              record = Object.hasOwn(driveRecords, entry.id) ? driveRecords[entry.id] : null;
            } else {
              const reply = await readDrive({ action: "managed_records", operation: "read", collection, id: entry.id, syncProtocol: 2 });
              if (reply?.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || reply.pointRead !== true) refuse(503, "LIVE_ROLLBACK_DRIVE_UNVERIFIED");
              record = reply.records?.[entry.id];
            }
            if (!record || record.schoolId !== school || record._syncRevision !== entry.driveRevision || payloadHash(record) !== entry.payloadHash) refuse(503, "LIVE_ROLLBACK_DRIVE_UNVERIFIED");
            rows.push({ id: entry.id, recordRevision: entry.recordRevision, driveRevision: entry.driveRevision, payloadHash: entry.payloadHash });
          }
          if (rows.length > 1e5) refuse(413, "LIVE_BASELINE_TOO_LARGE");
          if (page.next !== null && (typeof page.next !== "string" || page.next <= after)) refuse(502, "LIVE_ROLLBACK_UNVERIFIED");
          after = page.next;
        } while (after !== null);
        if (driveRecords && Object.keys(driveRecords).length !== rows.length) refuse(503, "LIVE_ROLLBACK_DRIVE_UNVERIFIED");
        const fingerprint = createHash("sha256").update(canonical(rows)).digest("hex");
        const result = await command(school, { command: "rollbackSeal", collection, cursor: head.cursor, fingerprint });
        return { success: true, ...result, rollbackToken };
      }
      __name(rollback, "rollback");
      return { enabled, command, prepare, drain, read, commit, payrollRecovery, replay, rollback };
    }
    __name(createLiveSync, "createLiveSync");
    function liveGrant({ schoolId: schoolId2, uid, key, endpoint, now = Date.now() }) {
      const value = Buffer.from(JSON.stringify({ version: 1, schoolId: schoolId2, uid, expiresAt: now + 6e4 })).toString("base64url");
      const grant = value + "." + createHmac("sha256", key).update("live-v1\n" + value).digest("hex");
      const url = new URL("/live", endpoint);
      url.protocol = "wss:";
      return { liveProtocol: 1, schoolId: schoolId2, endpoint: url.href, protocols: ["vidya-live-v1", "grant." + grant], expiresAt: now + 6e4 };
    }
    __name(liveGrant, "liveGrant");
    module.exports = { createLiveSync, liveGrant, COLLECTIONS };
  }
});

// ../functions/live-sync-reconciliation.js
var require_live_sync_reconciliation = __commonJS({
  "../functions/live-sync-reconciliation.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    var HASH = /^[a-f0-9]{64}$/;
    var hash = /* @__PURE__ */ __name((value) => createHash("sha256").update(canonical(value)).digest("hex"), "hash");
    var validId = /* @__PURE__ */ __name((value) => typeof value === "string" && value.length > 0 && value.length <= 200 && !value.includes("/") && value !== "." && value !== ".." && !["__proto__", "prototype", "constructor"].includes(value), "validId");
    var validOperation = /* @__PURE__ */ __name((value) => typeof value === "string" && /^[A-Za-z0-9_-]{16,100}$/.test(value), "validOperation");
    var syncMetadata = /* @__PURE__ */ new Set(["_syncRevision", "_syncOperationId", "_syncRequestHash", "_syncDeleted", "_syncDeletedFileId", "_syncFileCleanupComplete", "_syncFieldRevisions"]);
    function legacyRequestHash(request) {
      const data = {};
      if (request.operation === "write") {
        for (const [key, value] of Object.entries(request.data || {})) if (!syncMetadata.has(key)) data[key] = value;
      }
      return hash({ operation: request.operation, data });
    }
    __name(legacyRequestHash, "legacyRequestHash");
    function bindOperation(school, lane, request) {
      if (!SCHOOL.test(school) || !request || !["legacy", "live"].includes(lane) || !validId(request.id) || !validOperation(request.operationId) || typeof request.collection !== "string" || !/^[a-z][a-z0-9_]{0,99}$/.test(request.collection)) return null;
      if (lane === "legacy" && (request.action !== "managed_records" || request.syncProtocol !== 2 || !["write", "delete"].includes(request.operation))) return null;
      if (lane === "live" && (!["write", "delete", "patch"].includes(request.operation) || typeof request.expectedRevision !== "string" || request.expectedRevision.length > 100)) return null;
      const requestHash = lane === "legacy" ? legacyRequestHash(request) : hash({ collection: request.collection, id: request.id, operation: request.operation, operationId: request.operationId, expectedRevision: request.expectedRevision, data: request.data ?? null, ...request.createIntent === true ? { createIntent: true } : {} });
      return { version: 1, schoolId: school, lane, collection: request.collection, id: request.id, operation: request.operation, operationId: request.operationId, requestHash };
    }
    __name(bindOperation, "bindOperation");
    function validBinding(binding, school, lane, collection) {
      return binding?.version === 1 && binding.schoolId === school && binding.lane === lane && binding.collection === collection && validId(binding.id) && validOperation(binding.operationId) && HASH.test(binding.requestHash || "") && ["write", "delete", ...lane === "live" ? ["patch"] : []].includes(binding.operation);
    }
    __name(validBinding, "validBinding");
    function liveProofMatches(proof, binding) {
      const receipt = proof?.receipt;
      return proof?.liveProtocol === 1 && proof.schoolId === binding.schoolId && proof.operationId === binding.operationId && proof.found === true && proof.fingerprint === binding.requestHash && receipt?.liveProtocol === 1 && receipt.schoolId === binding.schoolId && receipt.operationId === binding.operationId && receipt.cloudState === "committed" && ["pending", "verified"].includes(receipt.backupState) && typeof receipt.recordRevision === "string" && receipt.recordRevision.startsWith("live-") && receipt.recordRevision.length > 5 && Number.isSafeInteger(receipt.cursor) && receipt.cursor >= 0;
    }
    __name(liveProofMatches, "liveProofMatches");
    function eraseFinished(record) {
      return !Object.hasOwn(record, "_syncErasePlan") || !!record._syncErasePlan && record._syncErasePlan.complete === true;
    }
    __name(eraseFinished, "eraseFinished");
    function driveProofMatches(proof, binding) {
      const record = proof?.records?.[binding.id];
      return proof?.success === true && proof.schoolId === binding.schoolId && proof.syncProtocol === 2 && proof.pointRead === true && record?.schoolId === binding.schoolId && (record.id === void 0 || record.id === binding.id) && record._syncOperationId === binding.operationId && record._syncRequestHash === binding.requestHash && typeof record._syncRevision === "string" && record._syncRevision.length > 0 && !/^(live-|cf-)/.test(record._syncRevision) && (binding.operation === "delete" ? record._syncDeleted === true && eraseFinished(record) : record._syncDeleted !== true);
    }
    __name(driveProofMatches, "driveProofMatches");
    function edgeProofMatches(proof, binding) {
      if (binding?.lane !== "legacy") return false;
      const expectedId = createHash("sha256").update(JSON.stringify([
        binding.schoolId,
        "managed_records",
        [binding.collection, binding.id, binding.operationId]
      ])).digest("hex");
      const result = proof?.response?.result, record = result?.record;
      const revision = result?.recordRevision;
      return Boolean(proof?.id === expectedId && proof.state === "completed" && result?.success === true && result.schoolId === binding.schoolId && result.syncProtocol === 2 && typeof revision === "string" && revision.length > 0 && !/^(live-|cf-)/.test(revision) && record && typeof record === "object" && !Array.isArray(record) && record.schoolId === binding.schoolId && (record.id === void 0 || record.id === binding.id) && record._syncOperationId === binding.operationId && record._syncRequestHash === binding.requestHash && record._syncRevision === revision && (binding.operation === "delete" ? record._syncDeleted === true && eraseFinished(record) : record._syncDeleted !== true));
    }
    __name(edgeProofMatches, "edgeProofMatches");
    function noticeProofMatches(proof, binding) {
      if (binding.lane !== "legacy" || binding.collection !== "school_notices" || proof?.schoolId !== binding.schoolId || proof.lane !== "notices") return false;
      const job = proof.job;
      if (job?.id !== createHash("sha256").update(JSON.stringify([binding.schoolId, binding.operationId])).digest("hex") || job.kind !== "notice" || job.state !== "completed" || typeof job.payload !== "string" || typeof job.response !== "string") return false;
      let payload, response;
      try {
        payload = JSON.parse(job.payload);
        response = JSON.parse(job.response);
      } catch {
        return false;
      }
      const request = payload?.request, ack = payload?.ack;
      return canonical(bindOperation(binding.schoolId, "legacy", request)) === canonical(binding) && payload.fingerprint === createHash("sha256").update(JSON.stringify(request)).digest("hex") && ack?.success === true && ack.schoolId === binding.schoolId && ack.syncProtocol === 2 && typeof ack.recordRevision === "string" && ack.recordRevision.startsWith("cf-") && ack.record?.schoolId === binding.schoolId && ack.record.id === binding.id && ack.record._syncOperationId === binding.operationId && ack.record._syncRevision === ack.recordRevision && (binding.operation === "delete" ? ack.record._syncDeleted === true : ack.record._syncDeleted !== true) && response?.state === "completed" && typeof response.driveRevision === "string" && response.driveRevision.length > 0 && !/^(live-|cf-)/.test(response.driveRevision);
    }
    __name(noticeProofMatches, "noticeProofMatches");
    function createLiveReconciliation({ db, readLiveReceipt, readDrive, readEdgeReceipt, readNoticeReceipt, now = Date.now }) {
      async function reconcile(school, { limit = 25 } = {}) {
        if (!SCHOOL.test(school) || !Number.isSafeInteger(limit) || limit < 1 || limit > 100) throw Object.assign(Error("Invalid admission reconciliation scope"), { status: 400, code: "LIVE_RECONCILIATION_SCOPE_INVALID" });
        const ref = db.doc("school_live_migrations/" + school), snapshot = (await ref.get()).data() || {};
        const candidates = ["inflight", "liveInflight"].flatMap((map) => Object.entries(snapshot[map] || {}).map(([token, marker]) => ({ map, token, marker }))).sort((a, b2) => (Number(a.marker.startedAt) || 0) - (Number(b2.marker.startedAt) || 0));
        let cleared = 0;
        const reasons = {}, proofs = /* @__PURE__ */ new Map();
        const retain = /* @__PURE__ */ __name((reason) => {
          reasons[reason] = (reasons[reason] || 0) + 1;
        }, "retain");
        for (const { map, token, marker } of candidates.slice(0, limit)) {
          const lane = map === "liveInflight" ? "live" : "legacy", binding = marker.operationBinding;
          if (!validBinding(binding, school, lane, marker.collection)) {
            retain("unbound");
            continue;
          }
          let verified = false;
          try {
            const proofKey = canonical([binding, marker.activeAttempts === 0]);
            if (!proofs.has(proofKey)) proofs.set(proofKey, (async () => {
              if (lane === "live" && typeof readLiveReceipt === "function") return liveProofMatches(await readLiveReceipt(school, binding.operationId), binding);
              if (lane === "legacy") {
                let readError = null;
                if (typeof readDrive === "function") {
                  try {
                    if (driveProofMatches(await readDrive(school, { action: "managed_records", operation: "read", collection: binding.collection, id: binding.id, syncProtocol: 2 }), binding)) return true;
                  } catch (error) {
                    readError = error;
                  }
                }
                if (marker.activeAttempts === 0 && typeof readEdgeReceipt === "function") {
                  try {
                    if (edgeProofMatches(await readEdgeReceipt(school, binding), binding)) return true;
                  } catch (error) {
                    readError ??= error;
                  }
                }
                if (readError) throw readError;
                if (marker.activeAttempts === 0 && binding.collection === "school_notices" && typeof readNoticeReceipt === "function")
                  return noticeProofMatches(await readNoticeReceipt(school, binding.operationId), binding);
              }
              return false;
            })());
            verified = await proofs.get(proofKey);
          } catch {
            retain("proof_unavailable");
            continue;
          }
          if (!verified) {
            retain("proof_unverified");
            continue;
          }
          const removed = await db.runTransaction(async (tx) => {
            const current = (await tx.get(ref)).data() || {}, markers = { ...current[map] };
            if (!markers[token] || canonical(markers[token]) !== canonical(marker)) return false;
            delete markers[token];
            tx.set(ref, { ...current, [map]: markers });
            return true;
          });
          if (removed) cleared++;
          else retain("marker_changed");
        }
        return { success: true, schoolId: school, scanned: Math.min(limit, candidates.length), cleared, retained: Object.values(reasons).reduce((a, b2) => a + b2, 0), more: candidates.length > limit, reasons };
      }
      __name(reconcile, "reconcile");
      return { reconcile };
    }
    __name(createLiveReconciliation, "createLiveReconciliation");
    module.exports = { bindOperation, legacyRequestHash, edgeProofMatches, createLiveReconciliation, noticeProofMatches };
  }
});

// ../functions/live-sync-rejection.js
var require_live_sync_rejection = __commonJS({
  "../functions/live-sync-rejection.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var { bindOperation } = require_live_sync_reconciliation();
    var rejected = /* @__PURE__ */ new WeakMap();
    function legacyFingerprint(school, body) {
      if (!bindOperation(school, "legacy", body)) return null;
      return createHash("sha256").update(canonical(body)).digest("hex");
    }
    __name(legacyFingerprint, "legacyFingerprint");
    function markNoticeRejection(error, school, body) {
      const fingerprint = legacyFingerprint(school, body);
      if (error && typeof error === "object" && fingerprint && error.status === 409 && ["RECORD_REVISION_CONFLICT", "OPERATION_ID_CONFLICT"].includes(error.code) && body.collection === "school_notices" && body.operation === "write")
        rejected.set(error, { school, fingerprint });
      return error;
    }
    __name(markNoticeRejection, "markNoticeRejection");
    function isNoticeRejection(error, school, body) {
      const proof = error && typeof error === "object" ? rejected.get(error) : null;
      return !!proof && proof.school === school && proof.fingerprint === legacyFingerprint(school, body);
    }
    __name(isNoticeRejection, "isNoticeRejection");
    module.exports = { legacyFingerprint, markNoticeRejection, isNoticeRejection };
  }
});

// ../functions/live-sync-migration.js
var require_live_sync_migration = __commonJS({
  "../functions/live-sync-migration.js"(exports, module) {
    "use strict";
    var { randomUUID } = require_node_crypto();
    var { COLLECTIONS } = require_live_sync();
    var { bindOperation } = require_live_sync_reconciliation();
    var { canonical } = require_live_sync_canonical();
    var { legacyFingerprint, isNoticeRejection } = require_live_sync_rejection();
    var NATIVE_LIFECYCLE_COLLECTIONS = /* @__PURE__ */ new Set(["students_directory", "teachers_directory", "documents", "student_scan_index", "fee_settings", "fee_ledger", "fee_payments", "teacher_salary", "attendance_records", "attendance_logs", "teacher_attendance", "teacher_schedules", "exams", "exam_results", "exam_center_results"]);
    var refuse = /* @__PURE__ */ __name((code) => {
      throw Object.assign(Error("Sync migration is pending; saved changes are retained."), { status: 503, code, publicMessage: true });
    }, "refuse");
    function createLiveMigration({ db, now = Date.now, drainGraceMs = 12e4 }) {
      const ref = /* @__PURE__ */ __name((school) => db.doc("school_live_migrations/" + school), "ref");
      async function settleAttempt(r, map, token, completed) {
        await db.runTransaction(async (tx) => {
          const state2 = (await tx.get(r)).data() || {}, markers = { ...state2[map] }, marker = markers[token];
          if (!marker) return;
          const active = Number.isSafeInteger(marker.activeAttempts) ? marker.activeAttempts : 1;
          const left = Math.max(0, active - 1);
          if (left === 0 && (completed || marker.completedAttempt === true)) delete markers[token];
          else markers[token] = { ...marker, activeAttempts: left, ...completed ? { completedAttempt: true } : {} };
          tx.set(r, { ...state2, [map]: markers });
        });
      }
      __name(settleAttempt, "settleAttempt");
      async function legacy(school, body, run) {
        if (body.action === "managed_mobile") return run();
        const read = body.action === "managed_records" && body.operation === "read" || ["managed_health", "managed_summary", "managed_delta", "managed_file", "managed_binary_inventory", "managed_binary_download"].includes(body.action);
        if (read) return run();
        let token = randomUUID();
        const r = ref(school), collection = body.action === "managed_records" ? body.collection : null;
        await db.runTransaction(async (tx) => {
          const state2 = (await tx.get(r)).data() || {}, collections = state2.collections || {};
          if (Object.entries(collections).some(([name, value]) => value.state !== "legacy" && (!collection || collection === name))) refuse("LIVE_LEGACY_WRITE_FENCED");
          const operationBinding = bindOperation(school, "legacy", body), requestFingerprint = legacyFingerprint(school, body);
          const inflight = { ...state2.inflight };
          if (operationBinding) {
            const prior = Object.entries(inflight).find(([, marker]) => marker.operationBinding && marker.requestFingerprint === requestFingerprint && canonical(marker.operationBinding) === canonical(operationBinding));
            if (prior) {
              token = prior[0];
              inflight[token] = { ...prior[1], activeAttempts: (Number.isSafeInteger(prior[1].activeAttempts) ? prior[1].activeAttempts : 0) + 1 };
              tx.set(r, { ...state2, inflight });
              return;
            }
          }
          if (Object.keys(inflight).length >= 100) refuse("LIVE_MIGRATION_ADMISSION_BUSY");
          inflight[token] = { collection: collection || "*", startedAt: now(), activeAttempts: 1, ...operationBinding ? { operationBinding, requestFingerprint } : {} };
          tx.set(r, { ...state2, inflight });
        });
        let completed = false;
        try {
          const result = await run();
          completed = true;
          return result;
        } catch (error) {
          completed = isNoticeRejection(error, school, body);
          throw error;
        } finally {
          await settleAttempt(r, "inflight", token, completed);
        }
      }
      __name(legacy, "legacy");
      async function prepare(school, collection, drained, seed) {
        if (NATIVE_LIFECYCLE_COLLECTIONS.has(collection)) refuse("LIVE_DEPENDENCY_GROUP_REQUIRED");
        if (!COLLECTIONS.has(collection)) refuse("LIVE_COLLECTION_NOT_ADMITTED");
        const r = ref(school);
        const active = await db.runTransaction(async (tx) => {
          const state3 = (await tx.get(r)).data() || {}, collections = { ...state3.collections };
          if (collections[collection]?.state === "active") return true;
          if (collections[collection] && !["preparing"].includes(collections[collection].state)) refuse("LIVE_MIGRATION_REVIEW_REQUIRED");
          collections[collection] = { state: "preparing", startedAt: collections[collection]?.startedAt ?? now() };
          tx.set(r, { ...state3, collections });
          return false;
        });
        if (active) return { liveProtocol: 1, schoolId: school, state: "active" };
        const state2 = (await r.get()).data();
        if (now() - state2.collections[collection].startedAt < drainGraceMs) refuse("LIVE_LEGACY_DRAIN_GRACE");
        if (Object.values(state2.inflight || {}).some((item) => item.collection === "*" || item.collection === collection)) refuse("LIVE_LEGACY_WRITES_IN_FLIGHT");
        if (!await drained()) refuse("LIVE_LEGACY_DELIVERY_PENDING");
        const result = await seed();
        if (result.state !== "active") refuse("LIVE_BASELINE_UNVERIFIED");
        await db.runTransaction(async (tx) => {
          const current = (await tx.get(r)).data() || {};
          if (current.collections?.[collection]?.state !== "preparing") refuse("LIVE_MIGRATION_STATE_CHANGED");
          tx.set(r, { ...current, collections: { ...current.collections, [collection]: { state: "active", activatedAt: now() } } });
        });
        return result;
      }
      __name(prepare, "prepare");
      async function assertActive(school, collection) {
        if ((await ref(school).get()).data()?.collections?.[collection]?.state !== "active") refuse("LIVE_MIGRATION_NOT_ACTIVE");
      }
      __name(assertActive, "assertActive");
      async function live(school, collection, run, request, additionalCollections = []) {
        const admitted = [collection, ...additionalCollections];
        if (new Set(admitted).size !== admitted.length || admitted.some((name) => !COLLECTIONS.has(name))) refuse("LIVE_COLLECTION_NOT_ADMITTED");
        const r = ref(school);
        let token = randomUUID();
        await db.runTransaction(async (tx) => {
          const state2 = (await tx.get(r)).data() || {};
          if (state2.nativeCohort?.state === "preparing" && admitted.some((name) => state2.nativeCohort.collections.includes(name))) refuse("LIVE_DEPENDENCY_PREPARING");
          if (admitted.some((name) => state2.collections?.[name]?.state !== "active")) refuse("LIVE_MIGRATION_NOT_ACTIVE");
          const liveInflight = { ...state2.liveInflight };
          const operationBinding = request ? bindOperation(school, "live", request) : null;
          if (operationBinding) {
            const prior = Object.entries(liveInflight).find(([, marker]) => marker.operationBinding && canonical(marker.operationBinding) === canonical(operationBinding) && canonical(marker.collections || [marker.collection]) === canonical(admitted));
            if (prior) {
              token = prior[0];
              liveInflight[token] = { ...prior[1], activeAttempts: (Number.isSafeInteger(prior[1].activeAttempts) ? prior[1].activeAttempts : 0) + 1 };
              tx.set(r, { ...state2, liveInflight });
              return;
            }
          }
          if (Object.keys(liveInflight).length >= 100) refuse("LIVE_MIGRATION_ADMISSION_BUSY");
          liveInflight[token] = { collection, ...additionalCollections.length ? { collections: admitted } : {}, startedAt: now(), activeAttempts: 1, ...operationBinding ? { operationBinding } : {} };
          tx.set(r, { ...state2, liveInflight });
        });
        let completed = false;
        try {
          const result = await run();
          completed = true;
          return result;
        } finally {
          await settleAttempt(r, "liveInflight", token, completed);
        }
      }
      __name(live, "live");
      function checkedRollbackProof(proof, school, collection, rollbackToken) {
        if (!proof || proof.success !== true || proof.liveProtocol !== 1 || proof.schoolId !== school || proof.collection !== collection || proof.state !== "legacy" || proof.driveVerified !== true || proof.pending !== 0 || proof.needsAttention !== 0 || !Number.isSafeInteger(proof.cursor) || proof.cursor < 0 || proof.rollbackToken !== rollbackToken || typeof proof.fingerprint !== "string" || !/^[a-f0-9]{64}$/.test(proof.fingerprint)) refuse("LIVE_ROLLBACK_UNVERIFIED");
        return { cursor: proof.cursor, fingerprint: proof.fingerprint, driveVerified: true };
      }
      __name(checkedRollbackProof, "checkedRollbackProof");
      async function rollback(school, collection, verifyAndSeal) {
        if (!COLLECTIONS.has(collection)) refuse("LIVE_COLLECTION_NOT_ADMITTED");
        const r = ref(school);
        const migration = await db.runTransaction(async (tx) => {
          const state3 = (await tx.get(r)).data() || {}, current = state3.collections?.[collection];
          if (state3.nativeCohort?.collections?.includes(collection)) refuse("LIVE_DEPENDENCY_ROLLBACK_REQUIRES_COHORT");
          if (current?.state === "legacy" && current.rollbackProof) return current;
          if (!current || !["active", "rolling_back"].includes(current.state)) refuse("LIVE_MIGRATION_NOT_ACTIVE");
          const next = current.state === "rolling_back" ? current : { ...current, state: "rolling_back", rollbackToken: randomUUID(), rollbackStartedAt: now() };
          tx.set(r, { ...state3, collections: { ...state3.collections, [collection]: next } });
          return next;
        });
        if (migration.state === "legacy") return { liveProtocol: 1, schoolId: school, collection, state: "legacy", ...migration.rollbackProof };
        const state2 = (await r.get()).data() || {};
        if (Object.values(state2.liveInflight || {}).some((item) => item.collection === collection || item.collections?.includes(collection))) refuse("LIVE_WRITES_IN_FLIGHT");
        if (Object.values(state2.inflight || {}).some((item) => item.collection === "*" || item.collection === collection)) refuse("LIVE_LEGACY_WRITES_IN_FLIGHT");
        if (typeof verifyAndSeal !== "function") refuse("LIVE_ROLLBACK_VERIFIER_REQUIRED");
        const proof = await verifyAndSeal({ schoolId: school, collection, rollbackToken: migration.rollbackToken });
        const rollbackProof = checkedRollbackProof(proof, school, collection, migration.rollbackToken);
        await db.runTransaction(async (tx) => {
          const state3 = (await tx.get(r)).data() || {}, current = state3.collections?.[collection];
          if (current?.state !== "rolling_back" || current.rollbackToken !== migration.rollbackToken) refuse("LIVE_MIGRATION_STATE_CHANGED");
          if (Object.values(state3.liveInflight || {}).some((item) => item.collection === collection || item.collections?.includes(collection))) refuse("LIVE_WRITES_IN_FLIGHT");
          tx.set(r, { ...state3, collections: { ...state3.collections, [collection]: { state: "legacy", rolledBackAt: now(), rollbackProof } } });
        });
        return { liveProtocol: 1, schoolId: school, collection, state: "legacy", ...rollbackProof };
      }
      __name(rollback, "rollback");
      async function prepareGroup(school, collections, drained, seed) {
        if (!Array.isArray(collections) || collections.length < 1 || collections.length > 22 || new Set(collections).size !== collections.length || collections.some((collection) => !COLLECTIONS.has(collection))) refuse("LIVE_DEPENDENCY_GROUP_INVALID");
        const ordered = [...collections].sort(), r = ref(school);
        const active = await db.runTransaction(async (tx) => {
          const current2 = (await tx.get(r)).data() || {}, group = current2.nativeCohort;
          if (group && canonical(group.collections) !== canonical(ordered)) refuse("LIVE_DEPENDENCY_GROUP_CHANGED");
          if (group?.state === "active") return true;
          if (group && group.state !== "preparing") refuse("LIVE_MIGRATION_REVIEW_REQUIRED");
          const states = { ...current2.collections };
          for (const collection of ordered) {
            const prior = states[collection];
            if (prior && !["legacy", "preparing", "active"].includes(prior.state) || prior?.rollbackProof) refuse("LIVE_MIGRATION_REVIEW_REQUIRED");
            if (prior?.state !== "active") states[collection] = { state: "preparing", startedAt: prior?.startedAt ?? now() };
          }
          tx.set(r, { ...current2, collections: states, nativeCohort: { state: "preparing", collections: ordered, startedAt: group?.startedAt ?? now() } });
          return false;
        });
        if (active) return { liveProtocol: 1, schoolId: school, state: "active", collections: ordered };
        const current = (await r.get()).data();
        if (now() - current.nativeCohort.startedAt < drainGraceMs) refuse("LIVE_LEGACY_DRAIN_GRACE");
        const relevant = /* @__PURE__ */ __name((item) => item.collection === "*" || ordered.includes(item.collection) || item.collections?.some((name) => ordered.includes(name)), "relevant");
        if (Object.values(current.inflight || {}).some(relevant)) refuse("LIVE_LEGACY_WRITES_IN_FLIGHT");
        if (Object.values(current.liveInflight || {}).some(relevant)) refuse("LIVE_WRITES_IN_FLIGHT");
        if (!await drained()) refuse("LIVE_LEGACY_DELIVERY_PENDING");
        for (const collection of ordered) {
          const result = await seed(collection);
          if (result.state !== "active") refuse("LIVE_BASELINE_UNVERIFIED");
        }
        await db.runTransaction(async (tx) => {
          const latest = (await tx.get(r)).data() || {}, group = latest.nativeCohort;
          if (group?.state === "active" && canonical(group.collections) === canonical(ordered)) return;
          if (group?.state !== "preparing" || canonical(group.collections) !== canonical(ordered)) refuse("LIVE_MIGRATION_STATE_CHANGED");
          if (Object.values(latest.inflight || {}).some(relevant) || Object.values(latest.liveInflight || {}).some(relevant)) refuse("LIVE_WRITES_IN_FLIGHT");
          const states = { ...latest.collections };
          for (const collection of ordered) states[collection] = { state: "active", activatedAt: now() };
          tx.set(r, { ...latest, collections: states, nativeCohort: { ...group, state: "active", activatedAt: now() } });
        });
        return { liveProtocol: 1, schoolId: school, state: "active", collections: ordered };
      }
      __name(prepareGroup, "prepareGroup");
      async function rollbackGroup(school, collections, verifyAndSeal) {
        const ordered = [...collections].sort(), r = ref(school);
        const migration = await db.runTransaction(async (tx) => {
          const state2 = (await tx.get(r)).data() || {}, group = state2.nativeCohort;
          if (!group || canonical(group.collections) !== canonical(ordered)) refuse("LIVE_DEPENDENCY_GROUP_CHANGED");
          if (group.state === "legacy") return group;
          if (!["active", "rolling_back"].includes(group.state)) refuse("LIVE_MIGRATION_NOT_ACTIVE");
          if (group.state === "rolling_back") return group;
          if (ordered.some((name) => state2.collections?.[name]?.state !== "active")) refuse("LIVE_MIGRATION_NOT_ACTIVE");
          const next = { ...group, state: "rolling_back", rollbackToken: randomUUID() };
          const states = { ...state2.collections };
          for (const name of ordered) states[name] = { ...states[name], state: "rolling_back" };
          tx.set(r, { ...state2, collections: states, nativeCohort: next });
          return next;
        });
        const response = { liveProtocol: 1, schoolId: school, state: "legacy", collections: ordered };
        if (migration.state === "legacy") return response;
        const relevant = /* @__PURE__ */ __name((item) => item.collection === "*" || ordered.includes(item.collection) || item.collections?.some((name) => ordered.includes(name)), "relevant");
        const requireIdle = /* @__PURE__ */ __name((state2) => {
          if (Object.values(state2.inflight || {}).some(relevant)) refuse("LIVE_LEGACY_WRITES_IN_FLIGHT");
          if (Object.values(state2.liveInflight || {}).some(relevant)) refuse("LIVE_WRITES_IN_FLIGHT");
        }, "requireIdle");
        requireIdle((await r.get()).data() || {});
        const proofs = {};
        for (const name of ordered) {
          const proof = await verifyAndSeal({ schoolId: school, collection: name, rollbackToken: migration.rollbackToken });
          proofs[name] = checkedRollbackProof(proof, school, name, migration.rollbackToken);
        }
        await db.runTransaction(async (tx) => {
          const state2 = (await tx.get(r)).data() || {}, group = state2.nativeCohort;
          if (group?.state === "legacy" && group.rollbackToken === migration.rollbackToken) return;
          if (group?.state !== "rolling_back" || group.rollbackToken !== migration.rollbackToken || ordered.some((name) => state2.collections?.[name]?.state !== "rolling_back"))
            refuse("LIVE_MIGRATION_STATE_CHANGED");
          requireIdle(state2);
          const states = { ...state2.collections };
          for (const name of ordered) states[name] = { state: "legacy", rolledBackAt: now(), rollbackProof: proofs[name] };
          tx.set(r, { ...state2, collections: states, nativeCohort: { ...group, state: "legacy", rolledBackAt: now() } });
        });
        return response;
      }
      __name(rollbackGroup, "rollbackGroup");
      async function assertCohortAdmission(school, collection) {
        const value = (await ref(school).get()).data()?.nativeCohort;
        if (!value || collection && !value.collections.includes(collection)) return;
        if (value.state === "preparing") refuse("LIVE_DEPENDENCY_PREPARING");
        if (value.state === "rolling_back") refuse("LIVE_ROLLBACK_PENDING");
      }
      __name(assertCohortAdmission, "assertCohortAdmission");
      async function state(school, collection) {
        return (await ref(school).get()).data()?.collections?.[collection]?.state || "legacy";
      }
      __name(state, "state");
      async function rolledBack(school, collection) {
        const value = (await ref(school).get()).data()?.collections?.[collection];
        return value?.state === "legacy" && !!value.rollbackProof;
      }
      __name(rolledBack, "rolledBack");
      return { legacy, prepare, prepareGroup, assertCohortAdmission, assertActive, live, rollback, rollbackGroup, state, rolledBack };
    }
    __name(createLiveMigration, "createLiveMigration");
    module.exports = { createLiveMigration, NATIVE_LIFECYCLE_COLLECTIONS };
  }
});

// ../functions/live-sync-gateway.js
var require_live_sync_gateway = __commonJS({
  "../functions/live-sync-gateway.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var { COLLECTIONS } = require_live_sync();
    var refuse = /* @__PURE__ */ __name((status, code) => {
      throw Object.assign(Error("Live sync verification is pending; saved changes are retained."), { status, code, publicMessage: true });
    }, "refuse");
    var revision = /* @__PURE__ */ __name((collection, cursor) => "live:" + collection + ":" + cursor, "revision");
    var validId = /* @__PURE__ */ __name((id) => typeof id === "string" && id.length > 0 && id.length <= 200 && !id.includes("/") && ![".", "..", "__proto__", "prototype", "constructor"].includes(id), "validId");
    function createLiveGateway({ liveSync, migration, maxRecords = 1e5, maxBytes = 20 * 1024 * 1024 }) {
      const envelope = /* @__PURE__ */ __name((school) => ({ success: true, schoolId: school, syncProtocol: 2, liveProtocol: 1, recordAuthority: "cloudflare-live" }), "envelope");
      function verifyRecord(school, id, record) {
        if (!validId(id) || !record || typeof record !== "object" || Array.isArray(record) || record.schoolId !== school || record.id !== void 0 && record.id !== id || typeof record._syncRevision !== "string" || !record._syncRevision || record._syncRevision.length > 100) refuse(502, "LIVE_GATEWAY_RECORD_UNVERIFIED");
      }
      __name(verifyRecord, "verifyRecord");
      async function reserved(school, collection, readDrive) {
        if (collection !== "school_settings") return { suffix: "", records: {} };
        const reply = await readDrive({ action: "managed_records", collection, operation: "read", id: "staff_payroll_directory", syncProtocol: 2 });
        if (reply?.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || reply.pointRead !== true) refuse(503, "LIVE_RESERVED_RECORD_UNVERIFIED");
        const record = reply.records?.staff_payroll_directory;
        if (record) {
          verifyRecord(school, "staff_payroll_directory", record);
          if (/^(live-|cf-)/.test(record._syncRevision)) refuse(503, "LIVE_RESERVED_RECORD_UNVERIFIED");
        }
        return { suffix: ":" + createHash("sha256").update(canonical(record || null)).digest("hex"), records: record ? { staff_payroll_directory: record } : {} };
      }
      __name(reserved, "reserved");
      async function head(school, collection, readDrive, current) {
        const value = current || await liveSync.command(school, { command: "head" }), item = value.collections?.find((row) => row.collection === collection && row.state === "active");
        if (value.schoolId !== school || value.liveProtocol !== 1 || !Number.isSafeInteger(value.cursor) || !item || !Number.isSafeInteger(item.cursor)) refuse(503, "LIVE_GATEWAY_HEAD_UNVERIFIED");
        const extra = await reserved(school, collection, readDrive);
        return { value, extra, collectionRevision: revision(collection, item.cursor) + extra.suffix };
      }
      __name(head, "head");
      async function records(school, body, readDrive) {
        if (body.liveProtocol !== 1 || body.syncProtocol !== 2) refuse(412, "LIVE_PROTOCOL_REQUIRED");
        if (!COLLECTIONS.has(body.collection)) refuse(412, "LIVE_COLLECTION_NOT_ADMITTED");
        if (!["read", "write", "delete"].includes(body.operation)) refuse(412, "LIVE_OPERATION_NOT_ADMITTED");
        if (body.operation === "read") {
          if (body.id !== void 0) {
            if (!validId(body.id)) refuse(400, "LIVE_RECORD_ID_INVALID");
            const result = await liveSync.read(school, body.collection, body.id, readDrive);
            if (result.schoolId !== school || result.liveProtocol !== 1 || !Number.isSafeInteger(result.cursor) || result.cursor < 0) refuse(502, "LIVE_GATEWAY_READ_UNVERIFIED");
            if (result.record) verifyRecord(school, body.id, result.record);
            else if (result.source !== "missing") refuse(503, "LIVE_GATEWAY_READ_UNVERIFIED");
            return { ...envelope(school), pointRead: true, records: result.record ? { [body.id]: result.record } : {} };
          }
          const head2 = await liveSync.command(school, { command: "head" });
          if (head2.schoolId !== school || head2.liveProtocol !== 1 || !Number.isSafeInteger(head2.cursor) || head2.cursor < 0) refuse(502, "LIVE_GATEWAY_HEAD_UNVERIFIED");
          const collectionHead = head2.collections?.find((item) => item.collection === body.collection);
          if (!collectionHead || !Number.isSafeInteger(collectionHead.cursor) || collectionHead.cursor < 0) refuse(502, "LIVE_GATEWAY_HEAD_UNVERIFIED");
          const extra = await reserved(school, body.collection, readDrive), collectionRevision = revision(body.collection, collectionHead.cursor) + extra.suffix;
          if (body.knownRevision === collectionRevision) return { ...envelope(school), collectionRevision, records: {}, unchanged: true };
          const found = /* @__PURE__ */ Object.create(null);
          let after = "", count = 0, bytes = 0;
          for (let pages = 0; pages <= maxRecords; pages++) {
            const page = await liveSync.replay(school, { command: "snapshot", collection: body.collection, at: head2.cursor, after }, readDrive);
            if (page.schoolId !== school || page.liveProtocol !== 1 || page.cursor !== head2.cursor || !Array.isArray(page.records) || page.records.length > 100) refuse(502, "LIVE_GATEWAY_SNAPSHOT_UNVERIFIED");
            let last = after;
            for (const entry of page.records) {
              if (!entry || !validId(entry.id) || Buffer.compare(Buffer.from(entry.id), Buffer.from(last)) <= 0 || Object.hasOwn(found, entry.id)) refuse(502, "LIVE_GATEWAY_SNAPSHOT_UNVERIFIED");
              verifyRecord(school, entry.id, entry.record);
              last = entry.id;
              bytes += Buffer.byteLength(JSON.stringify(entry));
              count++;
              if (count > maxRecords || bytes > maxBytes) refuse(413, "LIVE_GATEWAY_SNAPSHOT_TOO_LARGE");
              found[entry.id] = entry.record;
            }
            if (page.next !== (page.records.length ? last : null)) refuse(502, "LIVE_GATEWAY_SNAPSHOT_UNVERIFIED");
            if (page.next === null) {
              const verified = await liveSync.command(school, { command: "head" });
              if (verified.schoolId !== school || verified.liveProtocol !== 1 || verified.cursor !== head2.cursor) refuse(409, "LIVE_SNAPSHOT_CHANGED");
              const finalReserved = await reserved(school, body.collection, readDrive);
              if (finalReserved.suffix !== extra.suffix) refuse(409, "LIVE_SNAPSHOT_CHANGED");
              if (count + Object.keys(extra.records).length > maxRecords || bytes + Buffer.byteLength(JSON.stringify(extra.records)) > maxBytes) refuse(413, "LIVE_GATEWAY_SNAPSHOT_TOO_LARGE");
              Object.assign(found, extra.records);
              return { ...envelope(school), collectionRevision, records: found };
            }
            after = last;
          }
          refuse(413, "LIVE_GATEWAY_SNAPSHOT_TOO_LARGE");
        }
        if (!validId(body.id) || typeof body.operationId !== "string" || !/^[A-Za-z0-9_-]{16,100}$/.test(body.operationId) || typeof body.expectedRecordRevision !== "string" || body.expectedRecordRevision.length > 100) refuse(400, "LIVE_OPERATION_INVALID");
        if (body.operation === "write" && (!body.data || typeof body.data !== "object" || Array.isArray(body.data) || body.data.schoolId !== school)) refuse(400, "LIVE_OPERATION_INVALID");
        if (typeof migration?.live !== "function") refuse(503, "LIVE_MIGRATION_NOT_ACTIVE");
        const patch = body.data?._syncFieldPatch;
        if (patch && (body.operation !== "write" || patch.version !== 1 || !patch.set || typeof patch.set !== "object" || Array.isArray(patch.set) || !Array.isArray(patch.remove) || !patch.before || typeof patch.before !== "object" || Object.keys(body.data).some((k) => !["schoolId", "_syncFieldPatch"].includes(k)) || [...Object.keys(patch.set), ...patch.remove].some((k) => ["studentId", "personId", "mobileStableId", "teacherId"].includes(k)))) refuse(400, "LIVE_PATCH_INVALID");
        const request = { command: "commit", collection: body.collection, id: body.id, operation: patch ? "patch" : body.operation, operationId: body.operationId, expectedRevision: body.expectedRecordRevision, ...body.operation === "write" ? { data: patch ? { schoolId: school, set: patch.set, remove: patch.remove } : body.data } : {}, ...body.createIntent !== void 0 ? { createIntent: body.createIntent } : {}, ...body.deleteEverywhereVersion === 1 ? { deleteEverywhereVersion: 1 } : {}, ...body.cachedBaseline ? { cachedBaseline: body.cachedBaseline } : {} };
        return migration.live(school, body.collection, async () => {
          const result = await liveSync.commit(school, request, readDrive);
          if (result.liveProtocol !== 1 || result.schoolId !== school || result.cloudState !== "committed" || !["pending", "verified"].includes(result.backupState) || result.operationId !== body.operationId || typeof result.recordRevision !== "string" || !result.recordRevision) refuse(502, "LIVE_GATEWAY_ACK_UNVERIFIED");
          let record = result.record;
          if (!record) {
            const current = await liveSync.read(school, body.collection, body.id, readDrive);
            if (current.schoolId !== school || current.liveProtocol !== 1 || current.recordRevision !== result.recordRevision) refuse(409, "RECORD_REVISION_CONFLICT");
            record = current.record;
          }
          verifyRecord(school, body.id, record);
          if (record._syncRevision !== result.recordRevision || !result.unchanged && result.resolution !== "cloudRetained" && record._syncOperationId !== body.operationId) refuse(502, "LIVE_GATEWAY_ACK_UNVERIFIED");
          return { ...result, ...envelope(school), record };
        }, request);
      }
      __name(records, "records");
      return { records, head };
    }
    __name(createLiveGateway, "createLiveGateway");
    module.exports = { createLiveGateway };
  }
});

// ../functions/live-person-lifecycle.js
var require_live_person_lifecycle = __commonJS({
  "../functions/live-person-lifecycle.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var STUDENT_CHILDREN = ["documents", "attendance_records", "attendance_logs", "fee_ledger", "fee_payments", "exam_results", "exam_center_results", "student_scan_index", "mobile_sessions", "mobile_users", "mobile_complaints"];
    var hash = /* @__PURE__ */ __name((value) => createHash("sha256").update(canonical(value)).digest("hex"), "hash");
    var fail2 = /* @__PURE__ */ __name((status, code) => {
      throw Object.assign(Error("Person lifecycle verification is pending; saved changes are retained."), { status, code, publicMessage: true });
    }, "fail");
    var validId = /* @__PURE__ */ __name((v) => typeof v === "string" && v.length > 0 && v.length <= 200 && !v.includes("/") && ![".", "..", "__proto__", "prototype", "constructor"].includes(v), "validId");
    var business = /* @__PURE__ */ __name((record) => Object.fromEntries(Object.entries(record).filter(([key]) => key !== "id" && !key.startsWith("_sync"))), "business");
    function studentOwns(collection, id, data, generation, aliases) {
      if (!data || data._syncDeleted) return false;
      if (data.personId != null) return data.personId === generation && data.role !== "teacher" && data.ownerRole !== "teacher";
      if (data.role === "teacher" || data.ownerRole === "teacher") return false;
      if (collection === "mobile_users" && id === createHash("sha256").update("student/" + generation).digest("hex")) return true;
      return ["studentId", "studentDocId", "studentDocumentId", "documentId", "oldStudentId", "previousStudentId"].some((k) => typeof data[k] === "string" && aliases.includes(data[k])) || collection === "student_scan_index" && aliases.includes(id);
    }
    __name(studentOwns, "studentOwns");
    function teacherOwns(collection, id, data, generation, parentId, teacherId) {
      if (!data || data._syncDeleted || data.role === "student" || data.ownerRole === "student") return false;
      if (data.personId != null) return data.personId === generation && (data.role === "teacher" || data.ownerRole === "teacher" || typeof data.teacherId === "string");
      if (collection === "mobile_users" && id === createHash("sha256").update("teacher/" + generation).digest("hex")) return true;
      return data.teacherId === teacherId || data.teacherDocumentId === parentId || collection === "mobile_sessions" && data.role === "teacher" && data.documentId === parentId;
    }
    __name(teacherOwns, "teacherOwns");
    function createLivePersonLifecycle({ db, rpc, now = Date.now, maxChildren = 1e3 }) {
      if (typeof rpc !== "function") throw TypeError("Authenticated school Script RPC required");
      const handled = /* @__PURE__ */ __name((body) => body.action === "managed_records" && ["write", "delete"].includes(body.operation) && (["students_directory", "teachers_directory"].includes(body.collection) || body.collection === "school_settings" && body.id === "staff_payroll_directory"), "handled");
      async function read(school, collection, id) {
        const reply = await rpc(school, { action: "managed_records", operation: "read", collection, syncProtocol: 2, ...id !== void 0 ? { id } : {} });
        if (reply?.success !== true || reply.schoolId !== school || reply.syncProtocol !== 2 || !reply.records || typeof reply.records !== "object" || Array.isArray(reply.records) || id !== void 0 && reply.pointRead !== true || reply.missingRecords?.length) fail2(503, "PERSON_READ_UNVERIFIED");
        for (const [key, record] of Object.entries(reply.records)) if (!validId(key) || !record || record.schoolId !== school || record.id !== void 0 && record.id !== key || typeof record._syncRevision !== "string" || !record._syncRevision || /^(live-|cf-)/.test(record._syncRevision)) fail2(503, "PERSON_READ_UNVERIFIED");
        return id === void 0 ? reply.records : reply.records[id] || null;
      }
      __name(read, "read");
      async function plan(school, body, parent) {
        const student = body.collection === "students_directory", teacher = body.collection === "teachers_directory";
        if (!student && !teacher && body.data?._syncFieldPatch) {
          const patch = body.data._syncFieldPatch;
          if (!parent || parent._syncDeleted || patch.version !== 1 || !patch.set || typeof patch.set !== "object" || Array.isArray(patch.set) || !Array.isArray(patch.remove) || patch.remove.some((key) => typeof key !== "string" || key.startsWith("_sync") || ["id", "schoolId", "createdAt"].includes(key)) || Object.keys(patch.set).some((key) => key.startsWith("_sync") || ["id", "schoolId", "createdAt"].includes(key))) fail2(409, "STAFF_DIRECTORY_PATCH_INVALID");
          const data = { ...parent, ...patch.set };
          for (const key of patch.remove) delete data[key];
          body = { ...body, data };
        }
        const oldGeneration = parent ? student ? parent._syncDeletedOwner || parent.mobileStableId || body.id : teacher ? parent._syncDeletedOwner || parent.mobileStableId || body.id : body.id : "";
        let generation = oldGeneration, retiring = false, kind = student ? "student" : teacher ? "teacher" : "staff";
        if (body.operation === "write") {
          if (!body.data || body.data.schoolId !== school || typeof body.data !== "object" || Array.isArray(body.data)) fail2(400, "PERSON_IDENTITY_INVALID");
          if (body.data.id !== void 0 && body.data.id !== body.id) fail2(400, "PERSON_IDENTITY_INVALID");
          if (body.data._syncFieldPatch) {
            if (!student && !teacher) fail2(409, "STAFF_DIRECTORY_REQUIRES_FULL_CAS");
            const patch = body.data._syncFieldPatch;
            if (!parent || parent._syncDeleted || patch.version !== 1 || !patch.set || typeof patch.set !== "object" || !Array.isArray(patch.remove) || [...Object.keys(patch.set), ...patch.remove].some((k) => ["mobileStableId", "teacherId", "replacesStudentGeneration"].includes(k))) fail2(409, "PERSON_GENERATION_PATCH_REJECTED");
            retiring = teacher && !parent._syncDeleted && patch.set.active === false;
          } else if (student) {
            generation = body.data.mobileStableId;
            if (typeof generation !== "string" || !/^p-[a-f0-9]{32,64}$/.test(generation)) fail2(400, "PERSON_GENERATION_INVALID");
            if (parent && oldGeneration !== generation) {
              if (body.data.replacesStudentGeneration !== oldGeneration) fail2(409, "PERSON_GENERATION_REPLACEMENT_REQUIRED");
              retiring = !parent._syncDeleted;
            }
          } else if (teacher) {
            generation = body.data.mobileStableId || body.id;
            if (typeof generation !== "string" || !generation || generation.length > 200) fail2(400, "PERSON_GENERATION_INVALID");
            if (parent && (oldGeneration !== generation || (parent.teacherId || parent._syncRetiredTeacherId || body.id) !== (body.data.teacherId || body.id))) fail2(409, "TEACHER_IDENTITY_REPLACEMENT_REQUIRES_REVIEW");
            retiring = !!parent && !parent._syncDeleted && body.data.active === false;
          } else {
            if (!Array.isArray(body.data.staff) || body.data.staff.length > 1e3) fail2(400, "STAFF_DIRECTORY_INVALID");
            const ids = /* @__PURE__ */ new Set(), employees = /* @__PURE__ */ new Set(), generations = /* @__PURE__ */ new Set(), teachers = await read(school, "teachers_directory");
            const teacherIds = new Set(Object.entries(teachers).map(([id, r]) => String(r.teacherId || r._syncRetiredTeacherId || id).trim().toLowerCase()));
            for (const row of body.data.staff) {
              const employee = String(row?.employeeId || "").trim().toLowerCase();
              if (!row || !validId(row.id) || ids.has(row.id) || employee && (employee.length > 60 || employees.has(employee) || teacherIds.has(employee))) fail2(409, "STAFF_EMPLOYEE_ID_CONFLICT");
              const generation2 = row.mobileStableId;
              if (generation2 !== void 0) {
                if (typeof generation2 !== "string" || !/^p-[a-f0-9]{32,64}$/.test(generation2) || generations.has(generation2)) fail2(409, "STAFF_GENERATION_CONFLICT");
                generations.add(generation2);
              }
              ids.add(row.id);
              if (employee) employees.add(employee);
            }
            for (const previous of parent?.staff || []) {
              const current = body.data.staff.find((row) => row.id === previous.id);
              if (!current || String(previous.employeeId || "").trim() && current.employeeId !== previous.employeeId) fail2(409, "STAFF_IDENTITY_RETIREMENT_REQUIRES_REVIEW");
              if (previous.mobileStableId != null && current.mobileStableId !== previous.mobileStableId) fail2(409, "STAFF_GENERATION_CONFLICT");
            }
          }
        } else {
          if (!parent) fail2(409, "PERSON_DELETE_BASELINE_REQUIRED");
          if (!student && !teacher) fail2(409, "PERSON_RETIREMENT_DOMAIN_REQUIRED");
          if (student && body.deletedStudentGeneration !== oldGeneration || teacher && body.deletedTeacherGeneration !== void 0 && body.deletedTeacherGeneration !== oldGeneration) fail2(409, "PERSON_DELETE_GENERATION_REQUIRED");
          retiring = !parent._syncDeleted;
        }
        if ((parent?._syncRevision || "") !== body.expectedRecordRevision) fail2(409, "RECORD_REVISION_CONFLICT");
        if ((student || teacher) && retiring || kind === "staff") {
          const capability = await rpc(school, { action: "managed_health" });
          if (capability?.success !== true || capability.schoolId !== school || capability.recordSyncVersion !== 2 || (student ? capability.sheetLifecycleVersion === 1 && capability.recordJsonBackupVersion === 0 ? 1 : 0 : teacher ? capability.teacherRetirementVersion : capability.staffRetirementVersion) !== 1) fail2(412, "PERSON_RETIREMENT_UPGRADE_REQUIRED");
        }
        const children = [];
        if ((student || teacher) && retiring) {
          const aliases = [body.id, ...Array.isArray(parent.previousStudentIds) ? parent.previousStudentIds : []];
          for (const collection of student ? STUDENT_CHILDREN : ["documents", "teacher_schedules", "mobile_sessions", "mobile_users"]) {
            const records = await read(school, collection);
            for (const [id, data] of Object.entries(records)) if (student ? studentOwns(collection, id, data, oldGeneration, aliases) : teacherOwns(collection, id, data, oldGeneration, body.id, parent.teacherId || body.id)) {
              children.push({ collection, id, revision: data._syncRevision });
              if (children.length > maxChildren) fail2(413, "PERSON_CASCADE_TOO_LARGE");
            }
          }
        }
        return { kind, generation, retiredGeneration: retiring ? oldGeneration : null, parentWasDeleted: parent?._syncDeleted === true, children };
      }
      __name(plan, "plan");
      function deleteReceipt(school, body, record, ack) {
        const canonical2 = ack?.record, targets = ack?.deletionTargets;
        if (ack?.success !== true || ack.schoolId !== school || ack.syncProtocol !== 2 || ack.deleteEverywhereVersion !== 1 || ack.driveDeletionComplete !== true || ack.firebaseDeletionComplete !== true || !record || record._syncDeleted !== true || record._syncOperationId !== body.operationId || ack.recordRevision !== record._syncRevision || !canonical2 || canonical2.schoolId !== school || canonical2.id !== void 0 && canonical2.id !== body.id || canonical2._syncDeleted !== true || canonical2._syncRevision !== record._syncRevision || canonical2._syncOperationId !== body.operationId || canonical2._syncDeletedOwner !== record._syncDeletedOwner || canonical2._syncErasePlan?.complete !== true || !Array.isArray(targets) || targets.length < 1 || targets.length > 5e3 || JSON.stringify(canonical2._syncErasePlan.targets) !== JSON.stringify(targets) || !targets.some((target) => target.collection === body.collection && target.id === body.id && target.revision === record._syncRevision))
          fail2(503, "PERSON_DELETE_RECEIPT_UNVERIFIED");
        return ack;
      }
      __name(deleteReceipt, "deleteReceipt");
      function validate(school, body) {
        if (!/^vs-[a-f0-9]{32}$/.test(school) || !handled(body) || !validId(body.id) || body.syncProtocol !== 2 || !/^[A-Za-z0-9_-]{16,100}$/.test(body.operationId || "") || typeof body.expectedRecordRevision !== "string") fail2(400, "PERSON_OPERATION_INVALID");
        if (body.collection === "students_directory" && body.operation === "write" && body.data?.schoolId === school && !body.data._syncFieldPatch && !/^p-[a-f0-9]{32,64}$/.test(body.data.mobileStableId || ""))
          fail2(400, "PERSON_GENERATION_INVALID");
      }
      __name(validate, "validate");
      async function execute(school, body) {
        validate(school, body);
        const ownerId = hash([school, body.collection, body.id]), operationKey = hash([school, body.operationId]);
        const ownerRef = db.doc("school_person_lifecycle_owners/" + ownerId), operationRef = db.doc("school_person_lifecycle_operations/" + operationKey);
        const fingerprint = hash(body);
        let operation = (await operationRef.get()).data();
        if (operation && operation.fingerprint !== fingerprint) fail2(409, "OPERATION_ID_CONFLICT");
        if (!operation) {
          const parent = await read(school, body.collection, body.id), manifest = await plan(school, body, parent);
          operation = await db.runTransaction(async (tx) => {
            const old = (await tx.get(operationRef)).data(), owner = (await tx.get(ownerRef)).data();
            if (old) {
              if (old.fingerprint !== fingerprint) fail2(409, "OPERATION_ID_CONFLICT");
              return old;
            }
            if (owner?.operationId && owner.operationId !== body.operationId) fail2(503, "PERSON_LIFECYCLE_IN_FLIGHT");
            const next = { schoolId: school, collection: body.collection, id: body.id, operationId: body.operationId, fingerprint, state: "planned", startedAt: now(), ...manifest };
            tx.set(operationRef, next);
            tx.set(ownerRef, { schoolId: school, collection: body.collection, id: body.id, operationId: body.operationId, state: "fenced" });
            return next;
          });
        }
        if (operation.schoolId !== school || operation.collection !== body.collection || operation.id !== body.id) fail2(403, "PERSON_OPERATION_IDENTITY_MISMATCH");
        const everywhere = body.operation === "delete" && body.deleteEverywhereVersion === 1;
        if (operation.state === "verified") {
          let record2 = await read(school, body.collection, body.id), receipt2;
          if (everywhere && record2?._syncRevision === operation.recordRevision) {
            const ack2 = await rpc(school, body);
            record2 = await read(school, body.collection, body.id);
            receipt2 = deleteReceipt(school, body, record2, ack2);
          }
          return { ...receipt2, success: true, schoolId: school, syncProtocol: 2, personLifecycleVersion: 1, operationId: body.operationId, recordRevision: operation.recordRevision, record: record2?._syncRevision === operation.recordRevision ? record2 : null, reconcileRequired: record2?._syncRevision !== operation.recordRevision };
        }
        let record = await read(school, body.collection, body.id);
        const already = record?._syncOperationId === body.operationId || body.operation === "delete" && operation.parentWasDeleted && record?._syncDeleted && record._syncRevision === body.expectedRecordRevision;
        let ack;
        if (!already || everywhere) ack = await rpc(school, body);
        record = await read(school, body.collection, body.id);
        if (!record || ack && (ack.success !== true || ack.schoolId !== school || ack.syncProtocol !== 2 || ack.recordRevision !== record._syncRevision) || !already && record._syncOperationId !== body.operationId) fail2(503, "PERSON_ACK_UNVERIFIED");
        if (body.operation === "delete") {
          if (record._syncDeleted !== true || record._syncDeletedOwner !== operation.generation) fail2(503, "PERSON_GENERATION_UNVERIFIED");
        } else if (record._syncDeleted || operation.kind === "student" && record.mobileStableId !== operation.generation || operation.kind === "teacher" && (record.mobileStableId || body.id) !== operation.generation) fail2(503, "PERSON_GENERATION_UNVERIFIED");
        if (body.operation === "write" && !body.data._syncFieldPatch && hash(business(record)) !== hash(business(body.data))) fail2(503, "PERSON_CONTENT_UNVERIFIED");
        for (const child of operation.children) {
          const proof = await read(school, child.collection, child.id);
          if (!proof || proof._syncDeleted !== true || proof._syncDeletedOwner !== operation.retiredGeneration) fail2(503, "PERSON_CASCADE_UNVERIFIED");
        }
        const receipt = everywhere ? deleteReceipt(school, body, record, ack) : null;
        await db.runTransaction(async (tx) => {
          const current = (await tx.get(operationRef)).data(), owner = (await tx.get(ownerRef)).data();
          if (current?.fingerprint !== fingerprint || owner?.operationId !== body.operationId) fail2(409, "PERSON_LIFECYCLE_STATE_CHANGED");
          tx.set(operationRef, { ...current, state: "verified", recordRevision: record._syncRevision, verifiedAt: now() });
          tx.set(ownerRef, { schoolId: school, collection: body.collection, id: body.id, state: "verified", generation: operation.generation, retiredGeneration: operation.retiredGeneration });
        });
        return { ...receipt, success: true, schoolId: school, syncProtocol: 2, personLifecycleVersion: 1, operationId: body.operationId, recordRevision: record._syncRevision, record };
      }
      __name(execute, "execute");
      async function assertDependency(school, parentId, generation) {
        if (!validId(parentId) || typeof generation !== "string" || !generation) fail2(400, "PERSON_DEPENDENCY_INVALID");
        const owner = (await db.doc("school_person_lifecycle_owners/" + hash([school, "students_directory", parentId])).get()).data();
        if (owner?.state === "fenced") fail2(503, "PERSON_LIFECYCLE_IN_FLIGHT");
        const parent = await read(school, "students_directory", parentId);
        if (!parent || parent._syncDeleted || parent.mobileStableId !== generation) fail2(409, "PERSON_GENERATION_RETIRED");
      }
      __name(assertDependency, "assertDependency");
      return { handled, validate, execute, assertDependency, read };
    }
    __name(createLivePersonLifecycle, "createLivePersonLifecycle");
    module.exports = { createLivePersonLifecycle, studentOwns, STUDENT_CHILDREN };
  }
});

// ../functions/attendance-payload-receipt.js
var require_attendance_payload_receipt = __commonJS({
  "../functions/attendance-payload-receipt.js"(exports, module) {
    "use strict";
    var { createHash } = require_node_crypto();
    var { canonical } = require_live_sync_canonical();
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    var HASH = /^[a-f0-9]{64}$/;
    var hash = /* @__PURE__ */ __name((value) => createHash("sha256").update(canonical(value)).digest("hex"), "hash");
    var validDocument = /* @__PURE__ */ __name((id) => typeof id === "string" && id.length > 0 && id.length <= 200 && !id.includes("/") && id !== "." && id !== "..", "validDocument");
    var refuse = /* @__PURE__ */ __name(() => {
      throw Object.assign(Error("Verified attendance handoff required before payload removal"), { status: 409, code: "ATTENDANCE_PAYLOAD_RECEIPT_UNVERIFIED" });
    }, "refuse");
    function buildAttendancePayloadReceipt({ schoolId: schoolId2, operationId, row, request, verifiedAck }) {
      if (!SCHOOL.test(schoolId2) || !HASH.test(operationId || "") || !row || row.schoolId !== schoolId2 || row.operationId !== operationId || ![void 0, "cloudflare-v1"].includes(row.payloadTransport) || !["pending", "retry", "processing"].includes(row.state) || !/^\d{4}-\d{2}-\d{2}$/.test(row.day || "") || !["entry", "exit", "class"].includes(row.mode)) refuse();
      if (!verifiedAck || verifiedAck.success !== true || verifiedAck.schoolId !== schoolId2 || verifiedAck.operationId !== operationId) refuse();
      const envelope = row.payload;
      if (!envelope || typeof envelope !== "object" || Array.isArray(envelope) || typeof envelope.iv !== "string" || typeof envelope.body !== "string" || Buffer.from(envelope.body, "base64").length > (row.mode === "class" ? 18e4 : 2e4)) refuse();
      if (row.payloadTransport === "cloudflare-v1") {
        if (Buffer.from(envelope.iv, "base64").length !== 12 || Buffer.from(envelope.body, "base64").length < 17) refuse();
      } else {
        if (!/^[a-f0-9]{24}$/i.test(envelope.iv) || typeof envelope.tag !== "string" || !/^[a-f0-9]{32}$/i.test(envelope.tag) || Buffer.from(envelope.body, "base64").length < 1) refuse();
      }
      if (row.mode === "class") {
        const a = request?.classAdmission;
        if (request?.action !== "mobile_class_commit" || request.role !== "teacher" || !a || a.operationId !== operationId || a.schoolId !== schoolId2 || a.day !== row.day || a.classId !== row.classId || a.actorPersonId !== row.actorPersonId || a.actorDocumentId !== row.actorDocumentId || !validDocument(a.actorPersonId) || !validDocument(a.actorDocumentId) || a.submissionHash !== row.submissionHash || !HASH.test(a.submissionHash || "") || !Array.isArray(a.marks) || a.marks.length !== row.rosterCount || verifiedAck.verifiedCount !== row.rosterCount || verifiedAck.submissionHash !== row.submissionHash) refuse();
        return {
          version: 1,
          schoolId: schoolId2,
          operationId,
          role: "teacher",
          personId: a.actorPersonId,
          documentId: a.actorDocumentId,
          day: row.day,
          mode: "class",
          classId: row.classId,
          submissionHash: row.submissionHash,
          rosterCount: row.rosterCount,
          requestHash: hash(request),
          payloadHash: hash(envelope),
          driveVerified: true
        };
      }
      if (!request || request.action !== "mobile_mark_attendance" || !["student", "teacher", "office_staff", "other_staff"].includes(request.role) || !validDocument(request.personId) || !validDocument(request.documentId || request.personId) || request.schoolId !== void 0 && request.schoolId !== schoolId2 || request.projectId !== void 0 && request.projectId !== schoolId2 || (request.mode === "exit" ? "exit" : "entry") !== row.mode) refuse();
      if (request.clientCapturedAt !== void 0 && (!Number.isSafeInteger(request.clientCapturedAt) || request.clientCapturedAt <= 0 || new Date(request.clientCapturedAt + 198e5).toISOString().slice(0, 10) !== row.day)) refuse();
      return { version: 1, schoolId: schoolId2, operationId, role: request.role, personId: request.personId, documentId: request.documentId || request.personId, day: row.day, mode: row.mode, requestHash: hash(request), payloadHash: hash(envelope), driveVerified: true };
    }
    __name(buildAttendancePayloadReceipt, "buildAttendancePayloadReceipt");
    function attendancePayloadFinishValues({ schoolId: schoolId2, operationId, row, request, verifiedAck, values }) {
      if (!values || values.state !== "completed") return values;
      if (!Number.isSafeInteger(values.completedAt) || values.completedAt <= 0) refuse();
      return { ...values, attendanceOwnerReceipt: buildAttendancePayloadReceipt({ schoolId: schoolId2, operationId, row, request, verifiedAck }), attendancePayloadPurged: true };
    }
    __name(attendancePayloadFinishValues, "attendancePayloadFinishValues");
    function attendanceReceiptOwns({ schoolId: schoolId2, operationId, row, permit }) {
      const receipt = row?.attendanceOwnerReceipt;
      if (!SCHOOL.test(schoolId2) || !HASH.test(operationId || "") || row?.schoolId !== schoolId2 || row.operationId !== operationId || row.state !== "completed" || row.attendancePayloadPurged !== true || receipt?.version !== 1 || receipt.schoolId !== schoolId2 || receipt.operationId !== operationId || receipt.driveVerified !== true || !HASH.test(receipt.requestHash || "") || !HASH.test(receipt.payloadHash || "") || !["student", "teacher", "office_staff", "other_staff"].includes(receipt.role) || receipt.role !== permit?.role || !validDocument(receipt.documentId) || receipt.documentId !== permit.documentId || !/^\d{4}-\d{2}-\d{2}$/.test(receipt.day || "") || receipt.day !== row.day || !["entry", "exit"].includes(receipt.mode) || receipt.mode !== row.mode) return false;
      if ((receipt.personId ?? receipt.documentId) === (permit.personId ?? permit.documentId)) return true;
      if (receipt.personId !== void 0 && receipt.personId !== receipt.documentId) return false;
      if (!validDocument(permit.personId)) return false;
      return operationId === createHash("sha256").update(JSON.stringify([
        schoolId2,
        permit.role,
        permit.personId,
        receipt.day,
        receipt.mode
      ])).digest("hex");
    }
    __name(attendanceReceiptOwns, "attendanceReceiptOwns");
    module.exports = { buildAttendancePayloadReceipt, attendancePayloadFinishValues, attendanceReceiptOwns };
  }
});

// ../functions/mobile-complaints.js
var require_mobile_complaints = __commonJS({
  "../functions/mobile-complaints.js"(exports, module) {
    "use strict";
    var crypto2 = require_node_crypto();
    var { expired, millis } = require_complaint_retention();
    function createMobileComplaints({ db, now, fail: fail2, verify }) {
      return async (schoolId2, request) => {
        const identity = await verify(request.action === "mobile_complaint");
        const role = identity.attendancePolicy?.role || identity.role;
        const personId = identity.attendancePolicy?.personId || identity.personId;
        if (!["student", "teacher"].includes(role) || typeof personId !== "string" || !personId) fail2(403, "Verified school person required");
        const owner = crypto2.createHash("sha256").update(schoolId2 + "\n" + role + "\n" + personId).digest("hex");
        if (request.action === "mobile_complaints") {
          let q = db.collection("platform_complaints").where("schoolId", "==", schoolId2).orderBy("__name__");
          if (request.cursor !== void 0) {
            if (!/^[-_a-zA-Z0-9]{1,120}$/.test(request.cursor)) fail2(400, "Invalid history cursor");
            q = q.startAfter(request.cursor);
          }
          const rows = (await q.limit(101).get()).docs;
          const complaints = rows.slice(0, 100).filter((d) => {
            const v = d.data();
            return v.schoolId === schoolId2 && v.owner === owner && !v.purging && !expired(v, now());
          }).map((d) => {
            const v = d.data();
            return { id: d.id, message: v.message, status: v.status, createdAt: millis(v.createdAt), resolvedAt: millis(v.resolvedAt), reply: v.schoolReply || v.developerNote || "" };
          });
          return { success: true, schoolId: schoolId2, projectId: schoolId2, complaints, cursor: rows.length > 100 ? rows[99].id : null };
        }
        const message = String(request.message || "").trim();
        if (message.length < 3 || message.length > 3e3) fail2(400, "Use 3\u20133000 characters");
        const clientId = request.complaintId || crypto2.createHash("sha256").update(owner + "\n" + String(request.sessionToken || "") + "\n" + message).digest("hex").slice(0, 32);
        if (!/^[a-f0-9]{32}$/.test(clientId)) fail2(400, "Invalid complaint identity");
        const complaintId = schoolId2 + "_" + clientId, ref = db.doc("platform_complaints/" + complaintId), limit = db.doc("platform_support_limits/mobile_" + owner);
        const person = identity.person || {};
        await db.runTransaction(async (tx) => {
          const old = await tx.get(ref), rate = await tx.get(limit);
          if (old.exists) {
            if (old.data().owner !== owner || old.data().message !== message) fail2(409, "Complaint identity already used");
            return;
          }
          if (rate.exists && now() - millis(rate.data().lastSentAt) < 3e4) fail2(429, "Wait 30 seconds before another complaint");
          tx.set(ref, {
            schoolId: schoolId2,
            owner,
            personId,
            role,
            audience: "school",
            source: "android",
            message,
            status: "open",
            studentName: String(person.name || "").slice(0, 160),
            studentClass: String(person.class || "").slice(0, 80),
            rollNo: String(person.rollNo || "").slice(0, 40),
            device: String(request.device || "Android").slice(0, 240),
            deviceId: String(request.deviceId || "").slice(0, 160),
            version: String(request.version || "").slice(0, 32),
            createdAt: new Date(now()),
            supportHistoryVersion: 1
          });
          tx.set(limit, { lastSentAt: new Date(now()) });
        });
        return { success: true, schoolId: schoolId2, projectId: schoolId2, complaintId };
      };
    }
    __name(createMobileComplaints, "createMobileComplaints");
    module.exports = { createMobileComplaints };
  }
});

// ../functions/live-sync-rollout-status.js
var require_live_sync_rollout_status = __commonJS({
  "../functions/live-sync-rollout-status.js"(exports, module) {
    "use strict";
    var { COLLECTIONS } = require_live_sync();
    var deliveryLanes = ["records", "notices"];
    async function rolloutStatus({ schoolId: schoolId2, enabled, db, edge, readDrive }) {
      const state = (await db.doc("school_live_migrations/" + schoolId2).get()).data() || {};
      const collections = Object.fromEntries([...COLLECTIONS].map((name) => [name, state.collections?.[name]?.state || "legacy"]));
      const blockers = [];
      let workerVerified = false, scriptVerified = false, queuesVerified = false;
      let pending = null, needsAttention = null, scriptBundleVersion = null, deliveryQueues = null;
      if (!enabled) blockers.push("BROKER_SCHOOL_NOT_ENABLED");
      if (enabled) {
        try {
          const head = await edge.rpc(schoolId2, "live", { command: "head" });
          workerVerified = head?.schoolId === schoolId2 && head.liveProtocol === 1 && Number.isSafeInteger(head.cursor) && head.cursor >= 0;
        } catch (_) {
        }
        if (!workerVerified) blockers.push("WORKER_SCHOOL_NOT_VERIFIED");
        try {
          const health = await readDrive({ action: "managed_health" });
          scriptBundleVersion = typeof health?.scriptBundleVersion === "string" ? health.scriptBundleVersion : null;
          scriptVerified = health?.success === true && health.schoolId === schoolId2 && health.storageReady === true && health.recordSyncVersion === 2 && health.sheetLifecycleVersion === 1 && health.teacherRetirementVersion === 1 && health.staffRetirementVersion === 1 && health.deleteEverywhereVersion === 1;
        } catch (_) {
        }
        if (!scriptVerified) blockers.push("SCHOOL_SCRIPT_UPGRADE_OR_VERIFICATION_REQUIRED");
        try {
          const stats = await Promise.all(deliveryLanes.map((lane) => edge.rpc(schoolId2, lane, { command: "stats" })));
          queuesVerified = stats.every((s) => Number.isSafeInteger(s?.pending) && s.pending >= 0 && Number.isSafeInteger(s?.needsAttention) && s.needsAttention >= 0);
          if (queuesVerified) {
            pending = stats.reduce((n, s) => n + s.pending, 0);
            needsAttention = stats.reduce((n, s) => n + s.needsAttention, 0);
            deliveryQueues = Object.fromEntries(deliveryLanes.map((lane, index) => [
              lane,
              { pending: stats[index].pending, needsAttention: stats[index].needsAttention }
            ]));
          }
        } catch (_) {
        }
        if (!queuesVerified) blockers.push("LEGACY_DELIVERY_STATUS_UNVERIFIED");
        else if (pending || needsAttention) blockers.push("LEGACY_DELIVERY_PENDING");
      }
      const inflight = Object.keys(state.inflight || {}).length + Object.keys(state.liveInflight || {}).length;
      if (inflight) blockers.push("UNSETTLED_WRITES_REQUIRE_RECONCILIATION");
      if (Object.values(collections).some((s) => s !== "active")) blockers.push("VERIFIED_COLLECTION_MIGRATION_REQUIRED");
      return {
        success: true,
        schoolId: schoolId2,
        liveProtocol: 1,
        configured: enabled,
        workerVerified,
        scriptVerified,
        scriptBundleVersion,
        queuesVerified,
        pending,
        needsAttention,
        deliveryQueues,
        unsettledWrites: inflight,
        collections,
        blockers,
        // Server status cannot certify installed clients, p95 or physical devices.
        fullRolloutVerified: false
      };
    }
    __name(rolloutStatus, "rolloutStatus");
    module.exports = { rolloutStatus };
  }
});

// ../functions/managed-schools.js
var require_managed_schools = __commonJS({
  "../functions/managed-schools.js"(exports, module) {
    var { createRepairKnowledge } = require_repair_knowledge();
    var { createCloudflareDelivery } = require_cloudflare_delivery();
    var { createDeleteEverywhere } = require_delete_everywhere();
    var { createProviderPressure, retryAfterMillis, firebaseQuota, quotaError } = require_provider_pressure();
    var { createWindowsTheme, DEFAULT_THEME } = require_windows_theme();
    var { createDeveloperPasswordOtp } = require_developer_password_otp();
    var { createSchoolAdminSecurity } = require_school_admin_security();
    var { createSchoolAppLockRecovery } = require_school_app_lock_recovery();
    var { createSchoolSyncDelivery } = require_school_sync_delivery();
    var { createManagedSupport } = require_managed_support();
    var { createManagedCardReader } = require_managed_card_reader();
    var { createSchoolChangeFeed } = require_school_change_feed();
    var { createManagedDeviceAccess } = require_managed_device_access();
    var { createManagedCardIssueAuthority } = require_managed_card_issue_authority();
    var { firestoreManagedDeviceStore } = require_managed_device_registry();
    var { planStudentImport, canonicalHash } = require_student_import_plan();
    var { createAttendanceQueue, firestoreAttendanceStore } = require_attendance_queue();
    var { randomUUID, randomBytes: randomBytes2, createHash, createHmac, timingSafeEqual, createCipheriv, createDecipheriv } = require_node_crypto();
    var { createSchoolDeltaSingleflight } = require_school_delta_singleflight();
    var { createOAuthDriveStorage } = require_oauth_drive_storage();
    var { isDeepStrictEqual } = require_node_util();
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    var COLLECTIONS = /* @__PURE__ */ new Set(["students_directory", "teachers_directory", "attendance_logs", "teacher_attendance", "attendance_records", "teacher_schedules", "school_notices", "school_calendar", "exam_results", "teacher_salary", "school_config", "school_settings", "fee_settings", "fee_ledger", "fee_payments", "school_expenses", "student_scan_index", "scanner_devices", "documents", "backups", "exams", "exam_center_results"]);
    var hash = /* @__PURE__ */ __name((s) => createHash("sha256").update(s).digest("hex"), "hash");
    var fail2 = /* @__PURE__ */ __name((status, message, code) => {
      const e = new Error(message);
      e.status = status;
      e.publicMessage = true;
      if (code) e.code = code;
      throw e;
    }, "fail");
    function protect(value, key) {
      if (!/^[a-f0-9]{64}$/i.test(key || "")) fail2(503, "Managed storage encryption is not configured");
      const iv = randomBytes2(12), c = createCipheriv("aes-256-gcm", Buffer.from(key, "hex"), iv);
      return { iv: iv.toString("hex"), tag: null, body: Buffer.concat([c.update(value, "utf8"), c.final()]).toString("base64"), ...{ tag: c.getAuthTag().toString("hex") } };
    }
    __name(protect, "protect");
    function unprotect(v, key) {
      if (!/^[a-f0-9]{64}$/i.test(key || "")) fail2(503, "Managed storage encryption is not configured");
      const c = createDecipheriv("aes-256-gcm", Buffer.from(key, "hex"), Buffer.from(v.iv, "hex"));
      c.setAuthTag(Buffer.from(v.tag, "hex"));
      return Buffer.concat([c.update(Buffer.from(v.body, "base64")), c.final()]).toString("utf8");
    }
    __name(unprotect, "unprotect");
    function scriptUrl(value) {
      try {
        const u = new URL(value);
        if (u.protocol === "https:" && u.hostname === "script.google.com" && !u.username && !u.password && !u.port && !u.search && !u.hash && /^\/macros\/s\/[A-Za-z0-9_-]{10,300}\/exec$/.test(u.pathname)) return u.href;
      } catch {
      }
      fail2(400, "Use the exact school Apps Script /exec URL");
    }
    __name(scriptUrl, "scriptUrl");
    function clean(value, depth = 0) {
      if (depth > 12) fail2(400, "Record is too deeply nested");
      if (Array.isArray(value)) return value.map((v) => clean(v, depth + 1));
      if (value && typeof value === "object") {
        const out = {};
        for (const [k, v] of Object.entries(value)) {
          if (["__proto__", "prototype", "constructor"].includes(k) || /password|token|secret|private_key|base64|localpath/i.test(k) && k !== "mobileLinkToken") fail2(400, "Secrets and media cannot be stored in school records");
          out[k] = clean(v, depth + 1);
        }
        return out;
      }
      if (typeof value === "string" && value.startsWith("data:")) fail2(400, "Media belongs in Drive files");
      return value;
    }
    __name(clean, "clean");
    function createManagedSchools2({ mobileLoginOtpConfig = null, globalIdCardBucket = null, liveSyncSchools = [], atomicBundleTestSchools = [], edgeRecordParallelism = 1, cloudflareAtomicSmallFiles = false, repairKnowledgeOptions = {}, firebaseCredentialFingerprint = null, cloudflareAllDataEnabled = false, providerPressureJournal = null, googleQuotaScopes = {}, googleOAuth = null, changeFeedIdleGraceMillis = 0, deviceAccessEnforced = false, deviceManagementEnabled = false, deviceEnrollmentEnabled = false, deviceOfflinePrivateKey, deviceOfflineWindowMs, deviceStore, studentImportEnabled = false, cardIssueEnabled = false, cardReaderEnforced = false, cardReaderPrivateKey, auth, db, legacyDb = null, projectId, encryptionKey, fetchImpl = fetch, now = Date.now, cloudflareSync = null, attendanceStore, attendanceCollection = "attendance_outbox", messaging, scheduleHint = /* @__PURE__ */ __name((callback) => setTimeout(callback, 250), "scheduleHint"), pushDiagnostics = /* @__PURE__ */ __name((entry) => console.info(JSON.stringify(entry)), "pushDiagnostics"), monitor = /* @__PURE__ */ __name(async () => ({ available: false, reason: "Monitoring access has not been configured" }), "monitor"), cloudflareMonitor = /* @__PURE__ */ __name(async () => ({ available: false, reason: "Cloudflare analytics not configured" }), "cloudflareMonitor") }) {
      const oauthDriveStorage = createOAuthDriveStorage({ googleOAuth, fetchImpl, now });
      const otpModule = mobileLoginOtpConfig ? require_mobile_login_otp() : null;
      const mobileLoginOtp = otpModule?.createMobileLoginOtp({
        db,
        now,
        secret: mobileLoginOtpConfig.secret,
        sendEmail: otpModule.createBrevoLoginSender({ ...mobileLoginOtpConfig, fetchImpl })
      });
      const globalIdCards = require_global_id_card_library().createGlobalIdCardLibrary({ db, bucket: globalIdCardBucket, now });
      const schoolDeltaSingleflight = createSchoolDeltaSingleflight();
      const windowsTheme = createWindowsTheme({ db, now });
      const mobileAppearanceCache = /* @__PURE__ */ new Map();
      const developerPasswordOtp = createDeveloperPasswordOtp({ auth, db, now, fetchImpl });
      const schoolAdminSecurity = createSchoolAdminSecurity({ auth, db, now });
      const schoolAppLockRecovery = createSchoolAppLockRecovery({ db, now });
      const repairKnowledge = createRepairKnowledge({ ...repairKnowledgeOptions, db, now });
      const deviceAccess = createManagedDeviceAccess({
        authorizeRevoke: /* @__PURE__ */ __name(async (identity2, body) => {
          if (!/^[a-f0-9]{64}$/.test(body.targetDeviceIdentity || ""))
            fail2(400, "Invalid target PC", "DEVICE_TARGET_INVALID");
          const result = await schoolAdminSecurity.consumeApproval(
            identity2,
            body.adminApprovalToken,
            "protected-settings",
            "device/" + body.targetDeviceIdentity
          );
          if (result.authorized !== true)
            fail2(403, "Set an Admin Password before removing a PC", "ADMIN_APPROVAL_REQUIRED");
        }, "authorizeRevoke"),
        store: deviceStore || firestoreManagedDeviceStore(db),
        enforced: deviceAccessEnforced,
        managementEnabled: deviceManagementEnabled,
        enrollmentEnabled: deviceEnrollmentEnabled,
        offlinePrivateKey: deviceOfflinePrivateKey,
        now,
        ...deviceOfflineWindowMs == null ? {} : { offlineWindowMs: deviceOfflineWindowMs }
      });
      const cardAuthority = createManagedCardIssueAuthority({ db, now });
      const cardReader = createManagedCardReader({ db, enforced: cardReaderEnforced, privateKey: cardReaderPrivateKey, now });
      if (cardIssueEnabled && !cardReaderEnforced) throw Error("Card issuance requires all-reader enforcement");
      const changeFeed = createSchoolChangeFeed({ db, idleGraceMillis: changeFeedIdleGraceMillis, collections: [...COLLECTIONS].filter((c) => c !== "backups") });
      const syncDelivery = createSchoolSyncDelivery({ db, feed: changeFeed, now });
      async function changeHint(school, collection, id) {
        let timer;
        try {
          await Promise.race([
            changeFeed.publishMany(school, Array.isArray(collection) ? collection : [collection], id),
            new Promise((_, reject) => {
              timer = setTimeout(() => reject(Error("Hint publication budget exceeded")), 1e3);
            })
          ]);
        } catch (_) {
        } finally {
          clearTimeout(timer);
        }
      }
      __name(changeHint, "changeHint");
      const readCard = /* @__PURE__ */ __name((schoolId2, request) => cardReader.authorizeOnline({ schoolId: schoolId2, deviceId: request.deviceId, sessionToken: request.sessionToken, cardAuthorizationToken: request.cardAuthorizationToken, role: request.role, personId: request.personId, documentId: request.documentId, linkToken: request.linkToken, cardIssueId: request.cardIssueId }), "readCard");
      if (!["attendance_outbox", "attendance_test_outbox"].includes(attendanceCollection)) throw Error("Invalid attendance collection");
      const mobileStates = /* @__PURE__ */ new Map(), storageStates = /* @__PURE__ */ new Map(), developerViews = /* @__PURE__ */ new Map(), developerOverviews = /* @__PURE__ */ new Map(), readViews = /* @__PURE__ */ new Map(), uploadCapabilities = /* @__PURE__ */ new Map();
      let readBytes = 0, viewHits = 0, viewMisses = 0;
      function evictRead(key) {
        const entry = readViews.get(key);
        if (entry) {
          readBytes -= entry.bytes;
          readViews.delete(key);
        }
      }
      __name(evictRead, "evictRead");
      const otpCapabilities = /* @__PURE__ */ new Map();
      async function schoolOtpReady(m) {
        if (!mobileLoginOtp) return false;
        const capability = await cachedRead(otpCapabilities, m.schoolId, () => signedRequest(m, {
          action: "managed_mobile",
          request: { action: "mobile_project_info" },
          lease: { schoolId: m.schoolId, expiresAt: lease(m).expiresAt }
        }));
        if (capability.success !== true || capability.schoolId !== m.schoolId || capability.projectId !== m.schoolId || capability.mobileProtocol !== 3)
          fail2(502, "Mobile server readiness could not be verified", "MOBILE_HEALTH_UNVERIFIED");
        return capability.mobileLoginOtpVersion === 1;
      }
      __name(schoolOtpReady, "schoolOtpReady");
      function invalidate(id) {
        otpCapabilities.delete(id);
        mobileStates.delete(id);
        storageStates.delete(id);
        developerViews.delete(id);
        developerOverviews.delete(id);
        for (const [key, entry] of readViews) if (entry.schoolId === id) evictRead(key);
      }
      __name(invalidate, "invalidate");
      async function readView(schoolId2, body, read, mobile = false) {
        const key = schoolId2 + ":" + hash(JSON.stringify(body)), old = readViews.get(key);
        if (old && old.until > now()) {
          viewHits++;
          return structuredClone(await old.promise);
        }
        viewMisses++;
        evictRead(key);
        while (readViews.size >= 1e3 || readBytes > 32 * 1024 * 1024) evictRead(readViews.keys().next().value);
        const entry = { schoolId: schoolId2, bytes: 0, until: now() + 5e3 };
        readViews.set(key, entry);
        entry.promise = read().then((value) => {
          const size = Buffer.byteLength(JSON.stringify(value));
          const expiry = mobile ? Number(value.sessionExpiresAt) : now() + 5e3;
          if (!Number.isFinite(expiry) || expiry <= now() || size > 512 * 1024 || readBytes + size > 32 * 1024 * 1024) {
            if (readViews.get(key) === entry) evictRead(key);
            return value;
          }
          if (readViews.get(key) === entry) {
            entry.bytes = size;
            readBytes += size;
            entry.until = Math.min(entry.until, expiry);
          }
          return value;
        }).catch((error) => {
          if (readViews.get(key) === entry) evictRead(key);
          throw error;
        });
        return structuredClone(await entry.promise);
      }
      __name(readView, "readView");
      async function cachedRead(cache, id, read, ttl = 3e4) {
        const old = cache.get(id);
        if (old && old.until > now()) return old.promise;
        if (cache.size >= 5e3) cache.delete(cache.keys().next().value);
        const promise = read();
        const value = { promise, until: now() + ttl };
        cache.set(id, value);
        try {
          return await promise;
        } catch (e) {
          if (cache.get(id) === value) cache.delete(id);
          throw e;
        }
      }
      __name(cachedRead, "cachedRead");
      async function mobileState(id) {
        return cachedRead(mobileStates, id, async () => {
          const [school, entitlement] = await Promise.all([db.doc("platform_schools/" + id).get(), db.doc("school_entitlements/" + id).get()]);
          const e = { ...entitlement.data() };
          let licence;
          if (e.status !== "trial") licence = await db.doc("platform_license_status/" + e.licenseHash).get();
          return { school: school.exists ? { ...school.data() } : null, entitlement: entitlement.exists ? e : null, licence: licence?.exists ? { ...licence.data() } : null };
        });
      }
      __name(mobileState, "mobileState");
      function attendancePermit(schoolId2, sessionToken, policy, expiresAt) {
        if (!policy || typeof policy !== "object" || !["student", "teacher", "office_staff", "other_staff"].includes(policy.role) || typeof policy.personId !== "string" || typeof policy.documentId !== "string" || typeof policy.qrHash !== "string") return void 0;
        const value = Buffer.from(JSON.stringify({
          ...policy,
          purpose: "attendance",
          schoolId: schoolId2,
          sessionHash: hash(sessionToken),
          expiresAt: Math.min(expiresAt, now() + 9e5, Date.parse(policy.day + "T00:00:00+05:30") + 864e5)
        })).toString("base64url");
        return value + "." + createHmac("sha256", encryptionKey).update(value).digest("hex");
      }
      __name(attendancePermit, "attendancePermit");
      function verifyAttendanceIdentity(schoolId2, request) {
        const token = request.attendancePermit;
        if (typeof token !== "string" || token.length > 3e3) fail2(401, "Refresh school attendance verification.");
        const parts = token.split(".");
        if (parts.length !== 2 || !/^[a-f0-9]{64}$/.test(parts[1])) fail2(401, "Refresh school attendance verification.");
        if (!timingSafeEqual(createHmac("sha256", encryptionKey).update(parts[0]).digest(), Buffer.from(parts[1], "hex"))) fail2(401, "Attendance verification rejected.");
        let p;
        try {
          p = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
        } catch {
          fail2(401, "Attendance verification rejected.");
        }
        if (p.purpose !== "attendance" || p.schoolId !== schoolId2 || p.expiresAt <= now() || p.sessionHash !== hash(String(request.sessionToken || "")) || !["student", "teacher", "office_staff", "other_staff"].includes(p.role) || p.role !== request.role || !(p.personId === request.personId && p.documentId === (request.documentId ?? request.personId) || request.documentId === void 0 && p.documentId === request.personId) || p.qrHash !== hash(p.role + "/" + p.documentId + "/" + request.linkToken)) fail2(409, "Attendance verification expired or belongs to another person. Refresh school data and retry.");
        return p;
      }
      __name(verifyAttendanceIdentity, "verifyAttendanceIdentity");
      function verifyAttendance(schoolId2, request) {
        const p = verifyAttendanceIdentity(schoolId2, request);
        if (p.role === "student") fail2(400, "Student self-attendance is disabled", "ATTENDANCE_REQUEST_REJECTED");
        if (p.open !== true) fail2(400, "School is closed today. Attendance is disabled for everyone", "ATTENDANCE_SCHOOL_CLOSED");
        if (p.verifiedAbsent === true) fail2(409, "Attendance was verified absent by the school. Contact the administrator for correction.", "ATTENDANCE_VERIFIED_ABSENT");
        const scheduleApplies = p.role === "student" || p.scheduleRole === p.role;
        if (scheduleApplies && request.mode === "exit" && p.schedule?.checkoutEnabled === false) fail2(400, (p.role === "student" ? "Student" : p.role === "teacher" ? "Teacher" : p.role === "office_staff" ? "Office Staff" : "Other Staff") + " check-out is disabled by this school", "ATTENDANCE_CHECKOUT_DISABLED");
        if (scheduleApplies && request.mode !== "exit" && p.schedule != null) {
          const w = p.schedule, at = request.clientCapturedAt ?? now(), minute = new Date(at + 198e5).getUTCHours() * 60 + new Date(at + 198e5).getUTCMinutes();
          if (w.enabled !== false && (w.enabled !== true || !Number.isInteger(w.startMinute) || !Number.isInteger(w.endMinute) || w.startMinute < 0 || w.endMinute > 1440 || w.startMinute >= w.endMinute || minute < w.startMinute || minute >= w.endMinute)) fail2(400, (p.role === "student" ? "Student" : p.role === "teacher" ? "Teacher" : p.role === "office_staff" ? "Office Staff" : "Other Staff") + " attendance is outside the school schedule", "ATTENDANCE_SCHEDULE_CLOSED");
        }
        const lat = Number(request.latitude), lng = Number(request.longitude), accuracy = Number(request.accuracy), radius = Number(p.radiusMeters);
        if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180 || !Number.isFinite(accuracy) || accuracy < 0 || accuracy > radius || !Number.isFinite(radius) || radius < 25 || radius > 200 || !Number.isFinite(Number(p.latitude)) || !Number.isFinite(Number(p.longitude))) fail2(400, "Accurate school location required", "ATTENDANCE_LOCATION_ACCURACY");
        const rad = /* @__PURE__ */ __name((x) => x * Math.PI / 180, "rad"), h = Math.sin(rad(p.latitude - lat) / 2) ** 2 + Math.cos(rad(lat)) * Math.cos(rad(p.latitude)) * Math.sin(rad(p.longitude - lng) / 2) ** 2;
        if (6371e3 * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h)) > radius) fail2(400, "Attendance can be marked only within the school location", "ATTENDANCE_OUTSIDE_SCHOOL");
        return p;
      }
      __name(verifyAttendance, "verifyAttendance");
      let attendanceWake = /* @__PURE__ */ __name(() => {
      }, "attendanceWake");
      const legacyAttendanceStore = attendanceStore || firestoreAttendanceStore(db, { collectionName: attendanceCollection });
      const deliverAttendance = /* @__PURE__ */ __name(async (schoolId2, items) => {
        const state = await mobileState(schoolId2), e = state.entitlement;
        if (!state.school || !e || !e.active || e.blocked || state.school.deletedAt) return items.map((i) => ({ operationId: i.operationId, success: false, authoritative: true }));
        if (e.status !== "trial") {
          if (!state.licence || state.licence.revoked || state.licence.schoolId !== schoolId2) return items.map((i) => ({ operationId: i.operationId, success: false, authoritative: true }));
          e.expiresAt = Number(state.licence.expiresAt?.toMillis?.() ?? state.licence.expiresAt);
        }
        const m = { schoolId: schoolId2, entitlement: e };
        if (!lease(m).allowed || e.status !== "trial" && !e.activated) return items.map((i) => ({ operationId: i.operationId, success: false, authoritative: true }));
        const permitted = [], rejected = [];
        for (const item of items) {
          const request = item.payloadTransport === "cloudflare-v1" ? cloudflareSync.decryptAttendance(item.payload) : JSON.parse(unprotect(item.payload, encryptionKey));
          if (item.mode === "class") {
            const a = request.classAdmission;
            if (item.schoolId !== schoolId2 || request.action !== "mobile_class_commit" || request.role !== "teacher" || !a || a.version !== 1 || a.schoolId !== schoolId2 || a.operationId !== item.operationId || a.day !== item.day || a.classId !== item.classId || a.actorPersonId !== item.actorPersonId || a.actorDocumentId !== item.actorDocumentId || request.personId !== a.actorPersonId || request.documentId !== a.actorDocumentId || a.submissionHash !== item.submissionHash || !Array.isArray(a.roster) || a.roster.length !== item.rosterCount || !Array.isArray(a.marks) || a.marks.length !== item.rosterCount || hash(JSON.stringify(a.marks)) !== item.submissionHash || !Number.isSafeInteger(a.approvedAt) || !Number.isSafeInteger(item.createdAt) || Math.abs(a.approvedAt - item.createdAt) > 12e4) {
              rejected.push({ operationId: item.operationId, success: false, authoritative: true });
              continue;
            }
          }
          if (cardReaderEnforced && item.mode !== "class") {
            try {
              await readCard(schoolId2, request);
              cardReader.verifyCapture({ schoolId: schoolId2, request: { ...request, attendancePermit: request.originalAttendancePermit }, acceptedAt: item.createdAt });
            } catch (error) {
              if ([400, 401, 403, 409].includes(error.status)) {
                rejected.push({ operationId: item.operationId, success: false, authoritative: true });
                continue;
              }
              throw error;
            }
          }
          permitted.push({ operationId: item.operationId, request: { ...request, operationId: item.operationId, submittedAt: item.createdAt } });
        }
        if (!permitted.length) return rejected;
        const result = await signed(m, { action: "managed_attendance_batch", lease: { schoolId: schoolId2, expiresAt: lease(m).expiresAt }, operations: permitted });
        if (!Array.isArray(result.acknowledgements)) throw Error("Attendance acknowledgement missing");
        for (const ack of result.acknowledgements) {
          const item = items.find((i) => i.operationId === ack.operationId);
          if (item?.mode === "class" && ack.success === true && (ack.verifiedCount !== item.rosterCount || ack.submissionHash !== item.submissionHash))
            throw Error("Class attendance completion receipt mismatch");
        }
        if (result.acknowledgements.some((ack) => ack.success === true || ack.progress === true)) {
          invalidate(schoolId2);
          void (async () => {
            await changeHint(schoolId2, ["attendance_records", "attendance_logs", "teacher_attendance"]);
            await notifyChanged(schoolId2, "attendance-ack", false);
          })().catch(() => {
          });
        }
        return [...result.acknowledgements, ...rejected];
      }, "deliverAttendance");
      const queue = createAttendanceQueue({ store: legacyAttendanceStore, now, deliver: deliverAttendance, retryAtForSchool: /* @__PURE__ */ __name((school) => googlePressure.retryAt(googleQuotaScopes[school] || school, "SCRIPT_QUOTA_EXCEEDED"), "retryAtForSchool") });
      const edgeEnabled = /* @__PURE__ */ __name((school) => cloudflareSync?.enabled(school) === true, "edgeEnabled");
      const liveSync = require_live_sync().createLiveSync({ edge: cloudflareSync, schools: liveSyncSchools, now });
      async function publishedBundleBytes(schoolId2, bundleId, kind, id) {
        const pointer = await liveSync.command(schoolId2, {
          command: "bundleMedia",
          bundleId,
          kind,
          id
        });
        if (pointer?.bundleProtocol !== 1 || pointer.schoolId !== schoolId2 || pointer.bundleId !== bundleId || pointer.id !== id || pointer.kind !== kind || !/^[a-f0-9]{64}$/.test(pointer.sha256 || "") || !Number.isSafeInteger(pointer.sizeBytes) || pointer.sizeBytes < 1 || pointer.sizeBytes > (kind === "photo" ? 40 * 1024 : kind === "receipt" ? 30 * 1024 : kind === "marksheet" ? 150 * 1024 : 85 * 1024))
          fail2(502, "Unverified published atomic media identity");
        const fileLane = "file-" + id;
        const proof = await cloudflareSync.rpc(schoolId2, fileLane, {
          command: "bundleProof",
          id,
          requireDrive: false
        });
        if (proof?.version !== 1 || proof.schoolId !== schoolId2 || proof.staged !== true || proof.id !== id || proof.sha256 !== pointer.sha256 || proof.sizeBytes !== pointer.sizeBytes || proof.mime !== pointer.mime)
          fail2(502, "Published media proof changed");
        const part = await cloudflareSync.rpc(schoolId2, fileLane, {
          command: "readPart",
          id,
          offset: 0
        });
        if (part?.offset !== 0 || part.sizeBytes !== pointer.sizeBytes || part.sha256 !== pointer.sha256 || typeof part.base64 !== "string" || part.base64.length > 21e4 || !/^[A-Za-z0-9+/]*={0,2}$/.test(part.base64))
          fail2(502, "Atomic media bytes unavailable");
        const bytes = Buffer.from(part.base64, "base64");
        if (bytes.length !== pointer.sizeBytes || bytes.toString("base64") !== part.base64 || hash(bytes) !== pointer.sha256)
          fail2(502, "Atomic media bytes failed SHA-256 readback");
        return {
          success: true,
          schoolId: schoolId2,
          bundleProtocol: 1,
          bundleId,
          id,
          kind,
          mime: pointer.mime,
          sizeBytes: bytes.length,
          sha256: pointer.sha256,
          base64: part.base64,
          ownerRole: pointer.ownerRole,
          personId: pointer.personId,
          archiveReady: pointer.archiveReady === true,
          ...pointer.fileId ? { fileId: pointer.fileId } : {}
        };
      }
      __name(publishedBundleBytes, "publishedBundleBytes");
      const liveMigration = require_live_sync_migration().createLiveMigration({ db, now });
      const liveGateway = require_live_sync_gateway().createLiveGateway({ liveSync, migration: liveMigration });
      const allEdge = /* @__PURE__ */ __name((school) => cloudflareAllDataEnabled === true && edgeEnabled(school), "allEdge");
      const deleteEverywhere = createDeleteEverywhere({ db });
      const edgeDelivery = cloudflareSync ? createCloudflareDelivery({ edge: cloudflareSync, now, recordParallelism: edgeRecordParallelism, atomicSmallFilesEnabled: cloudflareAtomicSmallFiles === true && cloudflareAllDataEnabled === true, payloadGcEnabled: /* @__PURE__ */ __name((school) => liveSync.enabled(school), "payloadGcEnabled") }) : null;
      const personLifecycle = require_live_person_lifecycle().createLivePersonLifecycle({ db, rpc: /* @__PURE__ */ __name((schoolId2, body) => signedRequest({ schoolId: schoolId2 }, body), "rpc") });
      const domainDelivery = cloudflareSync ? require_live_domain_delivery().createLiveDomainDelivery({ edge: cloudflareSync, edgeDelivery: { record: /* @__PURE__ */ __name((school, body) => edgeDelivery.record(school, body, (record) => signedRequest({ schoolId: school }, record)), "record"), status: /* @__PURE__ */ __name((school, lane, id) => edgeDelivery.status(school, lane, id, (record) => signedRequest({ schoolId: school }, record)), "status") }, emitHint: /* @__PURE__ */ __name((school, hint) => changeHint(school, hint.collection, hint.id), "emitHint"), assertStudentDependency: /* @__PURE__ */ __name((school, studentId, generation) => personLifecycle.assertDependency(school, studentId, generation), "assertStudentDependency") }) : null;
      const edgeQueue = /* @__PURE__ */ __name((school, lane) => createAttendanceQueue({ store: cloudflareSync.attendanceStore(school, lane), now, deliver: deliverAttendance, retryAtForSchool: /* @__PURE__ */ __name((id) => googlePressure.retryAt(googleQuotaScopes[id] || id, "SCRIPT_QUOTA_EXCEEDED"), "retryAtForSchool"), completionReceipt: /* @__PURE__ */ __name(({ school: schoolId2, item, ack, values }) => {
        if (!liveSync.enabled(schoolId2) && item.mode !== "class") return values;
        const request = item.payloadTransport === "cloudflare-v1" ? cloudflareSync.decryptAttendance(item.payload) : JSON.parse(unprotect(item.payload, encryptionKey));
        return require_attendance_payload_receipt().attendancePayloadFinishValues({ schoolId: schoolId2, operationId: item.operationId, row: item, request, verifiedAck: { ...ack, schoolId: schoolId2 }, values });
      }, "completionReceipt"), onCompleted: /* @__PURE__ */ __name(({ school: schoolId2, item, values }) => {
        if (item.mode !== "class" || values.attendanceOwnerReceipt?.driveVerified !== true || !messaging) return;
        void (async () => {
          const request = item.payloadTransport === "cloudflare-v1" ? cloudflareSync.decryptAttendance(item.payload) : JSON.parse(unprotect(item.payload, encryptionKey));
          for (let attempt = 0; attempt < 3; attempt++) {
            try {
              await notifyClassAttendance(schoolId2, item.operationId, request);
              return;
            } catch (error) {
              if (attempt === 2) throw error;
              await new Promise((resolve) => setTimeout(resolve, 1e3 * 2 ** attempt));
            }
          }
        })().catch((error) => {
          try {
            pushDiagnostics({ event: "managed_attendance_notification_failure", code: error?.code || "FCM_UNAVAILABLE" });
          } catch {
          }
        });
      }, "onCompleted") }), "edgeQueue");
      const attendanceRow = /* @__PURE__ */ __name(async (school, id) => {
        if (edgeEnabled(school)) {
          const value = await cloudflareSync.attendanceStore(school).get(id);
          if (value) return { exists: true, source: "cloudflare", data: /* @__PURE__ */ __name(() => value, "data") };
        }
        const row = await db.doc(attendanceCollection + "/" + id).get();
        return { exists: row.exists, source: "firebase", data: /* @__PURE__ */ __name(() => row.data(), "data") };
      }, "attendanceRow");
      const noticeBaseline = /* @__PURE__ */ __name((school) => signedRequest({ schoolId: school }, { action: "managed_records", collection: "school_notices", operation: "read", syncProtocol: 2 }), "noticeBaseline");
      const pushDevices = /* @__PURE__ */ new Map();
      async function registerDevice(schoolId2, request, verified) {
        if (!messaging || request.action !== "mobile_refresh" || request.fcmToken === void 0) return;
        if (typeof request.fcmToken !== "string" || request.fcmToken.length < 20 || request.fcmToken.length > 4096 || typeof request.deviceId !== "string" || request.deviceId.length < 32 || request.deviceId.length > 160) fail2(400, "Invalid notification device");
        if (typeof verified.personId !== "string" || !verified.personId.length || verified.personId.length > 200 || !["student", "teacher", "office_staff", "other_staff"].includes(verified.role)) fail2(502, "Verified notification identity missing");
        const ref = db.doc("managed_notification_devices/" + hash(request.fcmToken)), deviceHash = hash(request.deviceId);
        await db.runTransaction(async (tx) => {
          const old = await tx.get(ref);
          if (old.exists && old.data().deviceHash !== deviceHash) fail2(403, "Notification device binding rejected");
          tx.set(ref, { schoolId: schoolId2, personId: verified.personId, role: verified.role, deviceHash, token: protect(request.fcmToken, encryptionKey), expiresAt: now() + 30 * 864e5 });
          if (old.exists) pushDevices.delete(old.data().schoolId);
        });
        pushDevices.delete(schoolId2);
      }
      __name(registerDevice, "registerDevice");
      const pendingHints = /* @__PURE__ */ new Map();
      function notifyChanged(schoolId2, operationId, notice, owner) {
        if (!messaging) return Promise.resolve();
        const key = JSON.stringify([schoolId2, notice ? "notice" : "sync", owner?.role || "", owner?.personId || ""]);
        const previous = pendingHints.get(key);
        if (previous) {
          previous.operationId = operationId;
          return previous.promise;
        }
        const item = { operationId };
        item.promise = new Promise((resolve, reject) => scheduleHint(() => {
          pendingHints.delete(key);
          sendChangedHint(schoolId2, item.operationId, notice, owner).then(resolve, reject);
        }));
        pendingHints.set(key, item);
        return item.promise;
      }
      __name(notifyChanged, "notifyChanged");
      async function sendChangedHint(schoolId2, operationId, notice, owner) {
        if (!messaging) return;
        const rows = await cachedRead(pushDevices, schoolId2, () => db.collection("managed_notification_devices").where("schoolId", "==", schoolId2).get());
        const tokens = [...new Set(rows.docs.filter((d) => d.data().schoolId === schoolId2 && d.data().expiresAt > now() && (!owner || d.data().personId === owner.personId && d.data().role === owner.role)).map((d) => unprotect(d.data().token, encryptionKey)))];
        for (let offset = 0; offset < tokens.length; offset += 500) {
          const sent = await messaging.sendEachForMulticast({ tokens: tokens.slice(offset, offset + 500), data: { schoolId: schoolId2, type: notice ? "school_notice" : "school_sync", operationId, ...notice ? { noticeId: operationId } : {} }, android: { priority: "high" } });
          if (sent?.failureCount > 0) try {
            pushDiagnostics({ event: "managed_push_hint_failure", code: "FCM_PARTIAL_FAILURE", count: sent.failureCount });
          } catch {
          }
        }
      }
      __name(sendChangedHint, "sendChangedHint");
      async function notifyMobileNoticeRecipients(schoolId2, noticeId, personIds) {
        if (!messaging || !Array.isArray(personIds) || !personIds.length) return;
        const recipients = new Set(personIds.filter((id) => typeof id === "string" && id.length > 0));
        if (!recipients.size) return;
        const rows = await cachedRead(pushDevices, schoolId2, () => db.collection("managed_notification_devices").where("schoolId", "==", schoolId2).get());
        const tokens = [];
        for (const doc of rows.docs) {
          const device = doc.data();
          if (device.schoolId !== schoolId2 || device.role !== "student" || device.expiresAt <= now() || !recipients.has(device.personId)) continue;
          const token = unprotect(device.token, encryptionKey);
          if (typeof token === "string" && token.length >= 20) tokens.push(token);
        }
        const unique = [...new Set(tokens)];
        if (!unique.length) return;
        const jobRef = db.doc("managed_mobile_notice_jobs/" + hash(schoolId2 + "/" + noticeId));
        const claim = await db.runTransaction(async (tx) => {
          const snap = await tx.get(jobRef), old = snap.exists ? snap.data() : {};
          if (old.completed === true || Number(old.leaseUntil || 0) > now()) return null;
          tx.set(jobRef, { schoolId: schoolId2, noticeId, leaseUntil: now() + 6e4, totalDevices: unique.length, updatedAt: now() }, { merge: true });
          return new Set(Array.isArray(old.sentTokenHashes) ? old.sentTokenHashes : []);
        });
        if (claim === null) return;
        const pending = unique.filter((token) => !claim.has(hash(token)));
        if (!pending.length) {
          await jobRef.set({ completed: true, leaseUntil: 0, updatedAt: now() }, { merge: true });
          return;
        }
        const sent = new Set(claim);
        try {
          for (let offset = 0; offset < pending.length; offset += 500) {
            const batch = pending.slice(offset, offset + 500);
            const result = await messaging.sendEach(batch.map((token) => ({ token, data: { schoolId: schoolId2, type: "school_notice", noticeId }, android: { priority: "high", ttl: "86400s" } })));
            result.responses.forEach((response, index) => {
              if (response.success) sent.add(hash(batch[index]));
            });
            await jobRef.set({ sentTokenHashes: [...sent], completed: sent.size >= unique.length, leaseUntil: 0, totalDevices: unique.length, updatedAt: now() }, { merge: true });
            if (result.failureCount > 0) try {
              pushDiagnostics({ event: "managed_mobile_notice_partial_failure", code: "FCM_PARTIAL_FAILURE", count: result.failureCount });
            } catch {
            }
          }
        } catch (error) {
          await jobRef.set({ leaseUntil: 0, updatedAt: now(), lastFailureCode: error?.code || "FCM_UNAVAILABLE" }, { merge: true });
          throw error;
        }
      }
      __name(notifyMobileNoticeRecipients, "notifyMobileNoticeRecipients");
      async function notifyClassAttendance(schoolId2, operationId, request) {
        if (!messaging) return;
        const admission = request?.classAdmission;
        if (!admission || admission.schoolId !== schoolId2 || !Array.isArray(admission.marks) || !Array.isArray(admission.roster)) return;
        const statusByPerson = /* @__PURE__ */ new Map();
        for (const mark of admission.marks) {
          if (!Array.isArray(mark) || mark.length !== 3 || typeof mark[1] !== "string" || !["present", "absent", "leave"].includes(mark[2])) return;
          statusByPerson.set(mark[1], mark[2]);
        }
        const nameByPerson = new Map(admission.roster.filter((row) => typeof row.personId === "string").map((row) => [row.personId, String(row.name || "Student")]));
        const rows = await cachedRead(pushDevices, schoolId2, () => db.collection("managed_notification_devices").where("schoolId", "==", schoolId2).get());
        const messages = [];
        for (const doc of rows.docs) {
          const device = doc.data();
          if (device.schoolId !== schoolId2 || device.role !== "student" || device.expiresAt <= now() || !statusByPerson.has(device.personId)) continue;
          const token = unprotect(device.token, encryptionKey);
          if (typeof token !== "string" || token.length < 20) continue;
          messages.push({
            token,
            data: {
              schoolId: schoolId2,
              type: "attendance_status",
              operationId,
              personId: device.personId,
              attendanceStatus: statusByPerson.get(device.personId),
              attendanceDate: String(admission.day || ""),
              studentName: nameByPerson.get(device.personId) || "Student",
              classId: String(admission.classId || "")
            },
            android: { priority: "high", ttl: "86400s" }
          });
        }
        if (!messages.length) return;
        const jobRef = db.doc("managed_attendance_notification_jobs/" + hash(schoolId2 + "/" + operationId));
        const sentHashes = await db.runTransaction(async (tx) => {
          const snap = await tx.get(jobRef), old = snap.exists ? snap.data() : {};
          if (old.completed === true || Number(old.leaseUntil || 0) > now()) return null;
          tx.set(jobRef, { schoolId: schoolId2, operationId, leaseUntil: now() + 6e4, totalDevices: messages.length, updatedAt: now() }, { merge: true });
          return new Set(Array.isArray(old.sentTokenHashes) ? old.sentTokenHashes : []);
        });
        if (sentHashes === null) return;
        const pending = messages.filter((message) => !sentHashes.has(hash(message.token)));
        if (!pending.length) {
          await jobRef.set({ completed: true, leaseUntil: 0, updatedAt: now() }, { merge: true });
          return;
        }
        try {
          const next = new Set(sentHashes);
          for (let offset = 0; offset < pending.length; offset += 500) {
            const batch = pending.slice(offset, offset + 500);
            const result = await messaging.sendEach(batch);
            result.responses.forEach((response, index) => {
              if (response.success || ["messaging/registration-token-not-registered", "messaging/invalid-registration-token"].includes(response.error?.code))
                next.add(hash(batch[index].token));
            });
            await jobRef.set({ sentTokenHashes: [...next], completed: false, leaseUntil: now() + 6e4, totalDevices: messages.length, updatedAt: now() }, { merge: true });
            if (result.failureCount > 0) try {
              pushDiagnostics({ event: "managed_attendance_notification_partial_failure", code: "FCM_PARTIAL_FAILURE", count: result.failureCount });
            } catch {
            }
          }
          if (!messages.every((message) => next.has(hash(message.token)))) throw Error("Attendance push delivery remains incomplete");
          await jobRef.set({ completed: true, leaseUntil: 0, updatedAt: now() }, { merge: true });
        } catch (error) {
          await jobRef.set({ leaseUntil: 0, updatedAt: now(), lastFailureCode: error?.code || "FCM_UNAVAILABLE" }, { merge: true });
          throw error;
        }
      }
      __name(notifyClassAttendance, "notifyClassAttendance");
      const binaryParts = /* @__PURE__ */ new Map(), binaryFlights = /* @__PURE__ */ new Map();
      let binaryCacheBytes = 0;
      async function binaryBytes(m, b2) {
        const result = await signed(m, { action: "managed_binary_download", fileId: b2.fileId, expectedSha256: b2.expectedSha256, expectedVersion: b2.expectedVersion });
        if (result.binaryDownloadVersion !== 1 || result.fileId !== b2.fileId || result.sha256 !== b2.expectedSha256 || result.version !== b2.expectedVersion || typeof result.base64 !== "string" || result.base64.length > 28 * 1024 * 1024 || !Number.isSafeInteger(result.sizeBytes) || result.sizeBytes < 1 || result.sizeBytes > 20 * 1024 * 1024) fail2(502, "Unverified binary download", "BINARY_DOWNLOAD_UNVERIFIED");
        const bytes = Buffer.from(result.base64, "base64");
        if (bytes.length !== result.sizeBytes || createHash("sha256").update(bytes).digest("hex") !== b2.expectedSha256) fail2(502, "Binary content verification failed", "BINARY_DOWNLOAD_UNVERIFIED");
        return { bytes, fileId: b2.fileId, sha256: b2.expectedSha256, version: b2.expectedVersion, sizeBytes: bytes.length };
      }
      __name(binaryBytes, "binaryBytes");
      async function rangedBinary(m, b2) {
        const key = hash(JSON.stringify([m.schoolId, b2.fileId, b2.expectedSha256, b2.expectedVersion]));
        for (const [id, item] of binaryParts) if (item.expiresAt <= now()) {
          binaryCacheBytes -= item.bytes.length;
          binaryParts.delete(id);
        }
        if (binaryParts.has(key)) return binaryParts.get(key);
        if (binaryFlights.has(key)) return binaryFlights.get(key);
        if (binaryFlights.size >= 2) fail2(503, "Media lane busy; retained transfer may retry", "MEDIA_BACKPRESSURE");
        const promise = (async () => {
          const item = await binaryBytes(m, b2);
          while (binaryCacheBytes + item.bytes.length > 24 * 1024 * 1024 && binaryParts.size) {
            const id = binaryParts.keys().next().value;
            binaryCacheBytes -= binaryParts.get(id).bytes.length;
            binaryParts.delete(id);
          }
          const cached = { ...item, expiresAt: now() + 12e4 };
          binaryParts.set(key, cached);
          binaryCacheBytes += item.bytes.length;
          return cached;
        })();
        binaryFlights.set(key, promise);
        try {
          return await promise;
        } finally {
          if (binaryFlights.get(key) === promise) binaryFlights.delete(key);
        }
      }
      __name(rangedBinary, "rangedBinary");
      const pairingTickets = /* @__PURE__ */ new Map();
      function presence(m, access) {
        if (!access.allowed || access.status !== "trial" && !access.activated) return void 0;
        if (!/^[a-f0-9]{64}$/i.test(encryptionKey || "")) return void 0;
        const value = Buffer.from(JSON.stringify({ purpose: "windows-presence", schoolId: m.schoolId, uid: m.uid, expiresAt: Math.min(access.expiresAt, now() + 9e5) })).toString("base64url");
        return value + "." + createHmac("sha256", encryptionKey).update(value).digest("hex");
      }
      __name(presence, "presence");
      function verifiedPresence(value) {
        if (typeof value !== "string" || value.length > 1e3 || !encryptionKey) fail2(401, "School presence verification required");
        const parts = value.split(".");
        if (parts.length !== 2 || !/^[a-f0-9]{64}$/.test(parts[1])) fail2(401, "School presence verification required");
        const expected = createHmac("sha256", encryptionKey).update(parts[0]).digest();
        if (!timingSafeEqual(expected, Buffer.from(parts[1], "hex"))) fail2(401, "School presence verification required");
        let data;
        try {
          data = JSON.parse(Buffer.from(parts[0], "base64url").toString());
        } catch {
          fail2(401, "School presence verification required");
        }
        if (data.purpose !== "windows-presence" || !SCHOOL.test(data.schoolId) || typeof data.uid !== "string" || data.expiresAt <= now() || data.expiresAt > now() + 9e5) fail2(401, "School presence verification required");
        return data;
      }
      __name(verifiedPresence, "verifiedPresence");
      async function user(req) {
        const token = String(req.headers.authorization || "").match(/^Bearer (.+)$/)?.[1];
        if (!token) fail2(401, "School login required");
        try {
          return await auth.verifyIdToken(token, true);
        } catch {
          fail2(401, "Login expired or disabled");
        }
      }
      __name(user, "user");
      async function developer(req) {
        const u = await user(req), m = await db.doc("school_memberships/" + u.uid).get();
        if (m.exists || !(u.developer === true || u.admin === true && !u.schoolId)) fail2(403, "Developer access required");
        return u;
      }
      __name(developer, "developer");
      async function identity(req, expected) {
        const u = await user(req), m = await db.doc("school_memberships/" + u.uid).get();
        if (!m.exists && db.wasLegacyQuotaBlocked?.("school_memberships/" + u.uid)) fail2(429, "Existing school migration is waiting for Firebase quota reset; retry shortly or create a new school.", "LEGACY_FIRESTORE_QUOTA_WAIT");
        if (!m.exists || m.data().managed !== true || m.data().active !== true || m.data().role !== "school_admin") fail2(403, "Managed school login is inactive");
        const id = m.data().schoolId;
        if (!SCHOOL.test(id) || expected && expected !== id) fail2(403, "Another school is not accessible");
        const e = await db.doc("school_entitlements/" + id).get();
        if (!e.exists || e.data().active !== true || e.data().blocked === true) fail2(403, "School is blocked or disabled");
        if (Number(e.data().sessionValidAfter || 0) > Number(u.auth_time || 0)) fail2(401, "Sign in again");
        const entitlement = { ...e.data() };
        if (entitlement.status !== "trial" && entitlement.licenseHash) {
          const licence = await db.doc("platform_license_status/" + entitlement.licenseHash).get();
          if (!licence.exists || licence.data().schoolId !== id || licence.data().revoked !== false) {
            entitlement.expiresAt = 0;
          } else {
            const end = licence.data().expiresAt;
            entitlement.expiresAt = typeof end?.toMillis === "function" ? end.toMillis() : Number(end || 0);
          }
        }
        return { uid: u.uid, schoolId: id, entitlement, authenticatedAt: Number(u.auth_time) * 1e3 };
      }
      __name(identity, "identity");
      const templateGlobalRef = db.doc("platform_feature_controls/templateforge");
      const templateRevision = /* @__PURE__ */ __name((v) => Number.isSafeInteger(v) && v >= 0 ? v : 0, "templateRevision");
      function templateGlobal(s) {
        const v = s.data() || {};
        return { uploadEnabled: v.uploadEnabled !== false, revision: templateRevision(v.revision) };
      }
      __name(templateGlobal, "templateGlobal");
      function templateSchool(e) {
        return { enabled: e?.customTemplateForgeEnabled === true, revision: templateRevision(e?.customTemplateForgeRevision) };
      }
      __name(templateSchool, "templateSchool");
      async function templatePolicy(m) {
        const global = templateGlobal(await templateGlobalRef.get()), school = templateSchool(m.entitlement);
        const t = now();
        return {
          success: true,
          schoolId: m.schoolId,
          uid: m.uid,
          customTemplates: school.enabled,
          uploadEnabled: global.uploadEnabled,
          schoolRevision: school.revision,
          globalRevision: global.revision,
          serverTime: t,
          expiresAt: Math.min(t + 864e5, lease(m).expiresAt)
        };
      }
      __name(templatePolicy, "templatePolicy");
      async function requireTemplateUpload(m) {
        const policy = await templatePolicy(m);
        if (!policy.customTemplates) fail2(403, "Custom TemplateForge is not activated for this school", "TEMPLATE_FEATURE_LOCKED");
        if (!policy.uploadEnabled) fail2(503, "TemplateForge uploads are under maintenance. Existing templates remain available.", "TEMPLATE_UPLOAD_MAINTENANCE");
        return policy;
      }
      __name(requireTemplateUpload, "requireTemplateUpload");
      function isTemplateUpload(b2) {
        return typeof b2.name === "string" && /^school_template_/i.test(b2.name);
      }
      __name(isTemplateUpload, "isTemplateUpload");
      async function guardTemplateManifest(m, op) {
        if (op.collection !== "school_settings" || op.id !== "document_templates" || !["write", "recover"].includes(op.operation)) return;
        const patch = op.data?._syncFieldPatch;
        const values = patch ? patch.set : op.data;
        if (!values || typeof values !== "object" || Array.isArray(values)) return;
        for (const kind of ["studentId", "teacherId", "otherStaffId"]) {
          const selected = values[kind];
          if (typeof selected === "string" && selected.startsWith("manifest:gid-"))
            await globalIdCards.protectSchoolSelection(kind, selected.slice("manifest:".length));
        }
        const assets = ["templateAssets", "templateAssetLatest"];
        const kinds = ["receipt", "reportCard", "payslip"];
        const changes = assets.filter((k) => Object.hasOwn(values, k));
        const selections = kinds.filter((k) => typeof values[k] === "string" && values[k].startsWith("imported:"));
        if (!changes.length && !selections.length) return;
        const policy = await templatePolicy(m);
        if (policy.customTemplates && policy.uploadEnabled) return;
        const reply = await signed(m, {
          action: "managed_records",
          operation: "read",
          collection: "school_settings",
          id: "document_templates",
          syncProtocol: 2,
          ...op.liveProtocol === 1 ? { liveProtocol: 1 } : {}
        });
        if (reply?.success !== true || reply.schoolId !== m.schoolId || reply.syncProtocol !== 2 || reply.pointRead !== true || !reply.records || typeof reply.records !== "object" || Array.isArray(reply.records))
          fail2(503, "Template catalog verification is pending; existing changes retained", "TEMPLATE_CATALOG_UNVERIFIED");
        const current = reply.records.document_templates || {};
        if (current.schoolId && current.schoolId !== m.schoolId)
          fail2(502, "Template catalog belongs to a different school", "TEMPLATE_CATALOG_UNVERIFIED");
        const base = current._syncDeleted === true ? {} : current;
        if (changes.some((k) => !isDeepStrictEqual(values[k], base[k])))
          fail2(
            policy.customTemplates ? 503 : 403,
            policy.customTemplates ? "TemplateForge uploads are under maintenance. Existing templates remain available." : "Custom TemplateForge is not activated for this school",
            policy.customTemplates ? "TEMPLATE_UPLOAD_MAINTENANCE" : "TEMPLATE_FEATURE_LOCKED"
          );
        for (const kind of selections) {
          if (!policy.customTemplates && values[kind] !== base[kind])
            fail2(403, "Custom TemplateForge is not activated for this school", "TEMPLATE_FEATURE_LOCKED");
          if (policy.customTemplates && values[kind] !== base[kind]) {
            const selected = values[kind].slice("imported:".length), catalog = base.templateAssets?.[kind];
            const candidates = catalog?.version === 1 || catalog?.version === 2 ? [catalog] : catalog && typeof catalog === "object" ? Object.values(catalog) : [];
            if (!candidates.some((asset) => asset && asset.approved === true && asset.schoolId === m.schoolId && asset.kind === kind && (asset.templateId || asset.sourceHash) === selected) || base["templateDeleted_" + kind + "_" + selected] === true || base["templateArchived_" + kind + "_" + selected] === true)
              fail2(409, "Select an existing verified template during maintenance", "TEMPLATE_SELECTION_UNVERIFIED");
          }
        }
      }
      __name(guardTemplateManifest, "guardTemplateManifest");
      function lease(m) {
        const e = m.entitlement, t = now(), paid = e.status !== "trial", start = Number(e.startsAt || 0), end = Number(e.expiresAt || 0);
        return { success: true, managed: true, schoolId: m.schoolId, uid: m.uid, projectId, serverTime: t, activated: e.activated === true, expiresAt: end, allowed: start <= t && end > t, status: start > t ? "pending" : end > t ? paid ? "licensed" : "trial" : "expired" };
      }
      __name(lease, "lease");
      const syncEvidenceWrites = /* @__PURE__ */ new Map();
      async function saveSyncEvidence(schoolId2, evidence) {
        const signature = JSON.stringify([evidence.outcome, evidence.stage, evidence.protocol ?? null, evidence.code ?? null]);
        const prior = syncEvidenceWrites.get(schoolId2);
        if (prior && prior.signature === signature && now() - prior.at < 6e4) return;
        try {
          await db.doc("platform_schools/" + schoolId2).update({ syncServerEvidence: { version: 1, observedAt: now(), ...evidence } });
          if (syncEvidenceWrites.size >= 1e3) syncEvidenceWrites.delete(syncEvidenceWrites.keys().next().value);
          syncEvidenceWrites.set(schoolId2, { at: now(), signature });
        } catch (_) {
        }
      }
      __name(saveSyncEvidence, "saveSyncEvidence");
      async function cascadeDeleteHints(school, request, ack) {
        if (request?.action !== "managed_records" || request.operation !== "delete" || ack?.deleteEverywhereVersion !== 1 || ack.driveDeletionComplete !== true || ack.firebaseDeletionComplete !== true || !Array.isArray(ack.deletionTargets))
          return;
        const children = /* @__PURE__ */ new Set();
        for (const target of ack.deletionTargets) {
          if (target?.collection !== request.collection && COLLECTIONS.has(target?.collection))
            children.add(target.collection);
        }
        if (children.size) await changeHint(school, [...children], request.id);
      }
      __name(cascadeDeleteHints, "cascadeDeleteHints");
      async function deliveryBudget(work, millis = 1e3) {
        let timer;
        try {
          return await Promise.race([work, new Promise((_, reject) => {
            timer = setTimeout(() => reject(Object.assign(Error("Notification recovery storage unavailable; retry"), { status: 503, code: "SYNC_DELIVERY_BUSY", publicMessage: true })), millis);
          })]);
        } finally {
          clearTimeout(timer);
        }
      }
      __name(deliveryBudget, "deliveryBudget");
      async function signed(m, body) {
        if (body.action === "managed_records" && body.operation === "delete" && body.deleteEverywhereVersion === 1) {
          const capability = await cachedRead(uploadCapabilities, m.schoolId, () => signedRequest(m, { action: "managed_health" }));
          if (capability.deleteEverywhereVersion !== 1) fail2(412, "Update the school Script before deleting all cloud copies", "DELETE_EVERYWHERE_UPGRADE_REQUIRED");
        }
        if (liveSync.enabled(m.schoolId) && body.action === "managed_records" && body.collection === "school_settings" && body.id === "staff_payroll_directory") {
          if (body.operation === "read") return signedRequest(m, body);
          const result = await personLifecycle.execute(m.schoolId, body);
          invalidate(m.schoolId);
          await changeHint(m.schoolId, "school_settings", body.id);
          return result;
        }
        if (liveSync.enabled(m.schoolId) && body.action === "managed_records" && require_live_sync().COLLECTIONS.has(body.collection)) {
          const state = await liveMigration.state(m.schoolId, body.collection);
          if (state === "active") {
            const result = await liveGateway.records(m.schoolId, body, (record) => signedRequest(m, record));
            if (body.operation !== "read") {
              invalidate(m.schoolId);
              await changeHint(m.schoolId, body.collection, body.id);
            }
            return result;
          }
          if (state === "rolling_back") fail2(503, "Verified rollback is pending; saved changes are retained", "LIVE_ROLLBACK_PENDING");
        }
        if (liveSync.enabled(m.schoolId) && personLifecycle.handled(body)) personLifecycle.validate(m.schoolId, body);
        return liveSync.enabled(m.schoolId) ? liveMigration.legacy(m.schoolId, body, () => signedLegacy(m, body)) : signedLegacy(m, body);
      }
      __name(signed, "signed");
      async function reconcileAdmission(m, limit = 1) {
        return require_live_sync_reconciliation().createLiveReconciliation({
          db,
          now,
          readLiveReceipt: /* @__PURE__ */ __name((school, operationId) => liveSync.command(school, { command: "operationReceipt", operationId }), "readLiveReceipt"),
          readDrive: /* @__PURE__ */ __name((school, body) => signedRequest({ ...m, schoolId: school }, body), "readDrive"),
          readEdgeReceipt: /* @__PURE__ */ __name((school, binding) => cloudflareSync.rpc(school, "records", {
            command: "status",
            id: hash(JSON.stringify([
              school,
              "managed_records",
              [binding.collection, binding.id, binding.operationId]
            ]))
          }), "readEdgeReceipt"),
          readNoticeReceipt: /* @__PURE__ */ __name(async (school, operationId) => ({ schoolId: school, lane: "notices", job: await cloudflareSync.rpc(school, "notices", { command: "get", id: hash(JSON.stringify([school, operationId])) }) }), "readNoticeReceipt")
        }).reconcile(m.schoolId, { limit });
      }
      __name(reconcileAdmission, "reconcileAdmission");
      async function signedLegacy(m, body) {
        const directNotice = body.collection === "school_notices" && liveSync.enabled(m.schoolId) && await liveMigration.rolledBack(m.schoolId, "school_notices");
        if (liveSync.enabled(m.schoolId) && personLifecycle.handled(body)) {
          const result = await personLifecycle.execute(m.schoolId, body);
          invalidate(m.schoolId);
          await changeHint(m.schoolId, body.collection, body.id);
          if (body.collection === "students_directory" && body.operation === "delete") await changeHint(m.schoolId, [...COLLECTIONS].filter((collection) => collection !== "backups" && collection !== "students_directory"));
          if (body.collection === "teachers_directory" && (body.operation === "delete" || body.data?.active === false || body.data?._syncFieldPatch?.set?.active === false)) await changeHint(m.schoolId, ["documents", "teacher_schedules"]);
          return result;
        }
        if (allEdge(m.schoolId) && m.edgeDeliveryVersion === 1) {
          if (body.action === "managed_records" && body.collection !== "school_notices" && ["write", "delete"].includes(body.operation)) {
            if (liveSync.enabled(m.schoolId)) {
              if (domainDelivery.handles(body)) return domainDelivery.submit(m.schoolId, body);
              if (["documents", "student_scan_index"].includes(body.collection)) await domainDelivery.assertChildGeneration(m.schoolId, body);
            }
            return edgeDelivery.record(m.schoolId, body, (record) => signedRequest(m, record));
          }
          if (body.action === "managed_records_batch" && body.operations?.some((op) => ["fee_payments", "fee_ledger"].includes(op?.collection) && op?.data?.feeBillingPolicyVersion === 1))
            fail2(409, "Versioned fee records cannot use a partial-ack batch", "FEE_CLOUDFLARE_VALIDATION_REQUIRED");
          if (body.action === "managed_records_batch") return edgeDelivery.record(m.schoolId, body, (record) => signedRequest(m, record));
          if (["managed_upload_resumable", "managed_upload"].includes(body.action)) {
            const capability = await cachedRead(uploadCapabilities, m.schoolId, () => signedRequest(m, { action: "managed_health" }), 3e5);
            if (capability.storageReady === true && capability.uploadResumableVersion === 1 && capability.schoolId === m.schoolId)
              return body.action === "managed_upload_resumable" ? edgeDelivery.file(m.schoolId, body) : edgeDelivery.wholeFile(m.schoolId, body);
            if (body.action === "managed_upload_resumable") fail2(503, "Cloudflare file staging requires a verified school Script provider", "EDGE_UPLOAD_PROVIDER_UNVERIFIED");
          }
        }
        if (!directNotice && edgeEnabled(m.schoolId) && body.action === "managed_records" && body.collection === "school_notices" && body.operation !== "read" && (body.syncProtocol !== 2 || !["write", "delete"].includes(body.operation))) fail2(409, "Cloudflare notice writes require versioned sync", "SYNC_PROTOCOL_REQUIRED");
        if (!directNotice && edgeEnabled(m.schoolId) && body.action === "managed_records" && body.collection === "school_notices" && body.syncProtocol === 2 && ["read", "write", "delete"].includes(body.operation)) {
          if (body.operation !== "read") {
            const ack = await cloudflareSync.writeNotice(m.schoolId, body, () => noticeBaseline(m.schoolId));
            invalidate(m.schoolId);
            await changeHint(m.schoolId, "school_notices", body.id);
            return ack;
          }
          const state = await cloudflareSync.notices(m.schoolId, () => noticeBaseline(m.schoolId));
          const records = body.id ? { ...state.records[body.id] ? { [body.id]: state.records[body.id] } : {} } : state.records;
          return { success: true, schoolId: m.schoolId, syncProtocol: 2, collectionRevision: state.revision, records: body.knownRevision === state.revision ? {} : records, ...body.id ? { pointRead: true } : {}, ...body.knownRevision === state.revision ? { unchanged: true } : {}, cloudflareAccepted: true };
        }
        const ticket = await deliveryBudget(syncDelivery.prepare(m.schoolId, body));
        try {
          const result = await signedRequest(m, body);
          if (body.action === "managed_health") {
            if (uploadCapabilities.size >= 5e3) uploadCapabilities.delete(uploadCapabilities.keys().next().value);
            uploadCapabilities.set(m.schoolId, { promise: Promise.resolve(result), until: now() + 3e5 });
          }
          if (["managed_records", "managed_delta", "managed_mobile"].includes(body.action)) {
            const ack = body.action === "managed_records" && body.operation !== "read" && result.syncProtocol === 2 && typeof result.recordRevision === "string" && result.recordRevision.length > 0;
            await saveSyncEvidence(m.schoolId, { outcome: ack ? "durable_ack" : "verified_response", stage: body.action, protocol: result.syncProtocol === 2 ? 2 : 1 });
          }
          if (body.action === "managed_records" && body.operation !== "read" && result.syncProtocol === 2 && typeof result.recordRevision === "string" && result.recordRevision) {
            invalidate(m.schoolId);
            if (ticket) {
              await deliveryBudget(syncDelivery.committed(ticket, result.recordRevision)).catch(() => {
              });
            } else await changeHint(m.schoolId, body.collection, body.id);
          }
          if (body.action === "managed_records" && body.operation === "delete" && result.syncProtocol === 2 && result.deleteEverywhereVersion === 1 && result.driveDeletionComplete === true && result.firebaseDeletionComplete === true)
            await cascadeDeleteHints(m.schoolId, body, result);
          else if (!ticket && body.action === "managed_records" && body.collection === "students_directory" && body.operation === "delete" && result.syncProtocol === 2 && typeof result.recordRevision === "string" && result.recordRevision)
            await changeHint(m.schoolId, [...COLLECTIONS].filter((c) => c !== "backups" && c !== "students_directory"));
          if (body.action === "managed_recycle" && body.operation === "restore") await changeHint(m.schoolId, [...COLLECTIONS].filter((c) => c !== "backups"));
          return result;
        } catch (error) {
          if (ticket && error.code === "RECORD_REVISION_CONFLICT") await syncDelivery.rejected(ticket).catch(() => {
          });
          if (["managed_records", "managed_delta", "managed_mobile"].includes(body.action)) await saveSyncEvidence(m.schoolId, { outcome: "failed", stage: body.action, code: ["RECORD_REVISION_CONFLICT", "OPERATION_ID_CONFLICT", "SCRIPT_TIMEOUT", "SCRIPT_PERMISSION_DENIED", "SCRIPT_QUOTA_EXCEEDED", "SCRIPT_HTTP_ERROR", "SCRIPT_IDENTITY_MISMATCH", "SCRIPT_TRANSPORT_ERROR", "SCRIPT_RESPONSE_READ_FAILED", "SCRIPT_OPERATION_FAILED", "SCRIPT_DELETE_ARCHIVE_PLAN_REVIEW", "SCRIPT_DELETE_ARCHIVE_SCAN_REVIEW", "SCRIPT_DELETE_ARCHIVE_GENERATION_REVIEW"].includes(error.code) ? error.code : "SCRIPT_UNVERIFIED" });
          if (error.status === 409 && ["RECORD_REVISION_CONFLICT", "OPERATION_ID_CONFLICT", "SCHOOL_STORAGE_NOT_CONNECTED"].includes(error.code) || [503, 504].includes(error.status) && ["SCRIPT_TRANSPORT_ERROR", "SCRIPT_RESPONSE_READ_FAILED", "SCRIPT_TIMEOUT"].includes(error.code)) {
            error.syncDiagnostic = {
              schoolId: m.schoolId,
              syncProtocol: body.syncProtocol === 2 ? 2 : 1,
              ...typeof body.operationId === "string" && /^[A-Za-z0-9_-]{16,100}$/.test(body.operationId) ? { operationId: body.operationId } : {},
              ...error.scriptTransport ? { scriptStage: error.scriptTransport.stage, transportKind: error.scriptTransport.kind } : {}
            };
          }
          throw error;
        }
      }
      __name(signedLegacy, "signedLegacy");
      function scriptTransportFailure(error, stage) {
        const timeout = ["AbortError", "TimeoutError"].includes(error?.name);
        const cause = error?.cause?.code;
        const kind = timeout ? "timeout" : ["ECONNRESET", "EPIPE", "UND_ERR_SOCKET"].includes(cause) ? "socket" : ["ENOTFOUND", "EAI_AGAIN"].includes(cause) ? "dns" : ["ECONNREFUSED", "UND_ERR_CONNECT_TIMEOUT"].includes(cause) ? "connection" : "other";
        const e = new Error("School script transport did not complete. Pending data is retained; retry the same operation.");
        Object.assign(e, {
          status: timeout ? 504 : 503,
          code: timeout ? "SCRIPT_TIMEOUT" : stage === "response" ? "SCRIPT_RESPONSE_READ_FAILED" : "SCRIPT_TRANSPORT_ERROR",
          publicMessage: true,
          scriptTransport: { stage, kind }
        });
        throw e;
      }
      __name(scriptTransportFailure, "scriptTransportFailure");
      async function fetchScript(url, options, stage = "request") {
        try {
          return await fetchImpl(url, options);
        } catch (error) {
          scriptTransportFailure(error, stage);
        }
      }
      __name(fetchScript, "fetchScript");
      async function readScript(response) {
        try {
          return await response.text();
        } catch (error) {
          scriptTransportFailure(error, "response");
        }
      }
      __name(readScript, "readScript");
      if (!googleQuotaScopes || Array.isArray(googleQuotaScopes) || typeof googleQuotaScopes !== "object" || Object.entries(googleQuotaScopes).some(([school, owner]) => !SCHOOL.test(school) || typeof owner !== "string" || !/^[a-f0-9]{64}$/.test(owner))) throw Error("Invalid trusted Google quota scopes");
      const googlePressure = createProviderPressure({ now, journal: providerPressureJournal, isQuotaError: /* @__PURE__ */ __name((error) => error?.code === "SCRIPT_QUOTA_EXCEEDED", "isQuotaError") });
      function rejectSignedRecord(school, body, code, message) {
        try {
          fail2(409, message, code);
        } catch (error) {
          throw require_live_sync_rejection().markNoticeRejection(error, school, body);
        }
      }
      __name(rejectSignedRecord, "rejectSignedRecord");
      async function signedRequest(m, body) {
        return googlePressure.run(googleQuotaScopes[m.schoolId] || m.schoolId, "SCRIPT_QUOTA_EXCEEDED", () => signedRequestRaw(m, body));
      }
      __name(signedRequest, "signedRequest");
      async function readDocumentTemplateSelection(schoolId2) {
        const record = {
          action: "managed_records",
          operation: "read",
          collection: "school_settings",
          id: "document_templates",
          syncProtocol: 2,
          liveProtocol: 1
        };
        const member = { schoolId: schoolId2 };
        if (liveSync.enabled(schoolId2)) {
          const state = await liveMigration.state(schoolId2, "school_settings");
          if (state === "active") return liveGateway.records(schoolId2, record, (body) => signedRequest(member, body));
          if (state === "rolling_back" || state === "preparing") fail2(503, "School selection authority is changing");
        }
        const { liveProtocol, ...legacy } = record;
        const reply = await signedRequest(member, legacy);
        if (reply.pointRead === true) return reply;
        if (reply.success === true && reply.schoolId === schoolId2 && reply.syncProtocol === 2 && typeof reply.collectionRevision === "string" && !reply.unchanged && !reply.partial && !reply.partialRecords && !reply.missingRecords?.length && reply.records && typeof reply.records === "object" && !Array.isArray(reply.records) && Object.hasOwn(reply.records, "document_templates")) {
          return { ...reply, pointRead: true, records: { document_templates: reply.records.document_templates } };
        }
        return reply;
      }
      __name(readDocumentTemplateSelection, "readDocumentTemplateSelection");
      async function signedRequestRaw(m, body) {
        const started = performance.now();
        const s = await cachedRead(storageStates, m.schoolId, () => db.doc("school_storage_private/" + m.schoolId).get());
        if (!s.exists || s.data().ready !== true) fail2(409, "Developer must connect this school Apps Script first", "SCHOOL_STORAGE_NOT_CONNECTED");
        const c = s.data();
        if (c.mode === "oauth_drive" && c.refreshToken) {
          const driveStarted = performance.now();
          const out2 = await oauthDriveStorage.execute({ schoolId: m.schoolId, refreshToken: unprotect(c.refreshToken, encryptionKey), rootFolderId: c.rootFolderId || "", googleEmail: c.googleEmail || "", body, lease: m.entitlement ? lease(m) : null });
          const verified2 = { ...out2, syncTiming: { brokerPreparationMillis: Math.round(driveStarted - started), scriptRoundTripMillis: Math.round(performance.now() - driveStarted) } };
          return body.action === "managed_records" && body.operation === "delete" && body.deleteEverywhereVersion === 1 ? await deleteEverywhere.finish(m.schoolId, body, verified2) : verified2;
        }
        const payload = JSON.stringify(body), timestamp = now(), nonce = randomBytes2(24).toString("hex"), signature = createHmac("sha256", unprotect(c.secret, encryptionKey)).update(m.schoolId + "\n" + timestamp + "\n" + nonce + "\n" + payload).digest("hex");
        let url = scriptUrl(c.url);
        const scriptStarted = performance.now(), scriptSignal = AbortSignal.timeout(9e4);
        let response = await fetchScript(url, { method: "POST", redirect: "manual", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ schoolId: m.schoolId, timestamp, nonce, payload, signature }), signal: scriptSignal });
        const redirects = /* @__PURE__ */ new Set([301, 302, 303, 307, 308]), seen = /* @__PURE__ */ new Set();
        let hops = 0;
        while (redirects.has(response.status)) {
          if (hops++ >= 5) fail2(502, "School script redirect limit exceeded", "SCRIPT_REDIRECT_LIMIT");
          let target;
          try {
            const location = response.headers.get("location");
            if (!location) throw Error();
            target = new URL(location, url);
          } catch {
            fail2(502, "School script redirect rejected", "SCRIPT_REDIRECT_REJECTED");
          }
          if (target.protocol !== "https:" || target.hostname !== "script.googleusercontent.com" || target.username || target.password || target.port) fail2(502, "School script redirect rejected", "SCRIPT_REDIRECT_REJECTED");
          if (seen.has(target.href)) fail2(502, "School script redirect limit exceeded", "SCRIPT_REDIRECT_LIMIT");
          seen.add(target.href);
          url = target.href;
          response = await fetchScript(url, { method: "GET", redirect: "manual", signal: scriptSignal }, "redirect");
        }
        if (response.status === 429) throw quotaError("SCRIPT_QUOTA_EXCEEDED", retryAfterMillis(response.headers?.get("retry-after"), now()) || 6e4);
        if (!response.ok) fail2(502, "School script request failed", "SCRIPT_HTTP_ERROR");
        const raw = await readScript(response);
        if (raw.length > 30 * 1024 * 1024) fail2(502, "School script response is too large");
        let out;
        try {
          out = JSON.parse(raw);
        } catch {
          fail2(502, "School script returned invalid JSON", "SCRIPT_INVALID_RESPONSE");
        }
        if (!out || typeof out !== "object" || Array.isArray(out)) fail2(502, "School script returned an invalid signed response; pending changes are retained", "SCRIPT_INVALID_RESPONSE");
        if (!Object.hasOwn(out, "schoolId")) fail2(502, "School script did not return an authenticated school identity; pending changes are retained", "SCRIPT_SIGNED_RESPONSE_UNVERIFIED");
        if (out.schoolId !== m.schoolId) fail2(502, "School script identity or operation failed", "SCRIPT_IDENTITY_MISMATCH");
        if (out.success !== true) {
          if (!out.code && typeof out.message === "string") {
            if (/quota|too many times|limit exceeded/i.test(out.message)) out.code = "SCRIPT_QUOTA_EXCEEDED";
            else if (/lock|timed out|timeout/i.test(out.message)) out.code = "SCRIPT_TIMEOUT";
          }
          if (out.code === "SCRIPT_QUOTA_EXCEEDED") fail2(429, "Google school storage quota is temporarily exceeded; pending changes are retained", "SCRIPT_QUOTA_EXCEEDED");
          if (out.code === "SCRIPT_TIMEOUT") fail2(504, "School storage is busy; retry Sync. Existing data and pending changes are retained", "SCRIPT_TIMEOUT");
          if (["SCRIPT_DELETE_ARCHIVE_PLAN_REVIEW", "SCRIPT_DELETE_ARCHIVE_SCAN_REVIEW", "SCRIPT_DELETE_ARCHIVE_GENERATION_REVIEW"].includes(out.code)) fail2(409, "School delete archive requires verified owner review; original data and operation are retained", out.code);
          if (["SCRIPT_SHEET_RECOVERY_REQUIRED", "SCRIPT_STUDENT_PARENT_PENDING", "SCRIPT_DELETE_EVERYWHERE_PENDING"].includes(out.code)) fail2(503, "Verified local Sheet recovery required before editing", out.code);
          if (out.code === "SCRIPT_EXTERNAL_EDIT_REVIEW_REQUIRED") fail2(409, "External Sheet edit requires review", out.code);
          if (["SCRIPT_RECOVERY_MISMATCH", "SCRIPT_STUDENT_GENERATION_DELETED", "SCRIPT_SYNC_STATE_IDENTITY", "SCRIPT_SYNC_STATE_UNAVAILABLE"].includes(out.code)) fail2(409, "School record recovery needs review", out.code);
          if (["SCRIPT_BLANK_SCHOOL_PROFILE", "SCRIPT_EMPTY_PROFILE_OVERWRITE", "SCRIPT_INVALID_SYNC_OPERATION"].includes(out.code)) fail2(422, "School record validation failed; original retained", out.code);
          if (["SCRIPT_STUDENT_SCAN_LIMIT", "SCRIPT_STUDENT_SCAN_REVIEW"].includes(out.code)) fail2(409, "Student scan inventory exceeds its limit or requires review; original retained", out.code);
          if (out.code === "SCRIPT_DOCUMENT_REVISION_CONFLICT" || out.message === "Newer cloud document retained; resolve version conflict") fail2(409, "Document version conflict; both copies retained", "SCRIPT_DOCUMENT_REVISION_CONFLICT");
          if (out.message === "Student class/section/roll conflict") fail2(409, "Student class/section/roll conflict", "STUDENT_SLOT_CONFLICT");
          if (out.message === "Record revision conflict") rejectSignedRecord(m.schoolId, body, "RECORD_REVISION_CONFLICT", "Record revision conflict");
          if (out.message === "Sync operation ID conflict") rejectSignedRecord(m.schoolId, body, "OPERATION_ID_CONFLICT", "Sync operation ID conflict");
          if (body.action === "managed_mobile" && out.message === "Student attendance is outside the school schedule") fail2(400, out.message, "ATTENDANCE_SCHEDULE_CLOSED");
          const safe = ["This QR is invalid or has not synced to this school. Ask the school to sync or regenerate the ID card.", "Ask your school to regenerate this ID card.", "Class, roll number or date of birth is incorrect", "School session expired. Scan your ID again.", "School session expired", "School login required", "School identity mismatch", "Date of birth is incorrect", "This QR does not belong to the active school", "School record or ID card was changed; scan again"];
          if (body.action === "managed_mobile" && safe.includes(out.message)) fail2(403, out.message);
          const codes = { "School data organization in progress; retry Sync. Pending data retained": "SCRIPT_MIGRATION_PENDING", "Migration conflict; both versions retained": "SCRIPT_MIGRATION_CONFLICT", "Verified school tab is missing; operator recovery required": "SCRIPT_MISSING_MIGRATED_TAB", "School record verification failed": "SCRIPT_RECORD_VERIFY_FAILED", "Managed storage not prepared": "SCRIPT_STORAGE_NOT_PREPARED" };
          fail2(502, "School script identity or operation failed", codes[out.message] || (["SCRIPT_ROOT_IDENTITY_MISMATCH", "SCRIPT_WORKBOOK_IDENTITY_MISMATCH", "SCRIPT_WORKBOOK_REVIEW_REQUIRED", "SCRIPT_LEGACY_RECORD_REVIEW_REQUIRED", "SCRIPT_FOREIGN_RECORD_REJECTED", "SCRIPT_INVALID_SYNC_OPERATION", "SCRIPT_DOCUMENT_REVISION_REQUIRED", "SCRIPT_DOCUMENT_REVISION_CONFLICT", "SCRIPT_MIGRATION_CONFLICT", "SCRIPT_MISSING_MIGRATED_TAB", "SCRIPT_RECORD_VERIFY_FAILED", "SCRIPT_STORAGE_NOT_PREPARED", "SCRIPT_MIGRATION_PENDING", "SCRIPT_PERMISSION_DENIED", "SCRIPT_QUOTA_EXCEEDED", "SCRIPT_TIMEOUT", "SCRIPT_TYPE_ERROR", "SCRIPT_PARSE_ERROR"].includes(out.code) ? out.code : "SCRIPT_OPERATION_FAILED"));
        }
        const verified = { ...out, syncTiming: { brokerPreparationMillis: Math.round(scriptStarted - started), scriptRoundTripMillis: Math.round(performance.now() - scriptStarted) } };
        return body.action === "managed_records" && body.operation === "delete" && body.deleteEverywhereVersion === 1 ? await deleteEverywhere.finish(m.schoolId, body, verified) : verified;
      }
      __name(signedRequestRaw, "signedRequestRaw");
      async function scriptRequest(url, body) {
        let response = await fetchImpl(url, { method: "POST", redirect: "manual", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body), signal: AbortSignal.timeout(3e4) });
        if ([301, 302, 303].includes(response.status)) {
          const target = new URL(response.headers.get("location"));
          if (target.protocol !== "https:" || target.hostname !== "script.googleusercontent.com" || target.username || target.password) fail2(502, "Unexpected script redirect");
          response = await fetchImpl(target.href, { redirect: "error", signal: AbortSignal.timeout(3e4) });
        }
        if (!response.ok) fail2(502, "School script is unavailable");
        const raw = await response.text();
        if (raw.length > 8192) fail2(502, "Invalid school script connection response");
        try {
          return JSON.parse(raw);
        } catch {
          fail2(502, "Update this school managed Apps Script deployment before connecting");
        }
      }
      __name(scriptRequest, "scriptRequest");
      const handler = /* @__PURE__ */ __name(async (req) => {
        const b2 = req.body || {}, action = b2.action;
        if (req.method !== "POST") fail2(405, "Use POST");
        if (action === "managed/live/drain") {
          if (!liveSync.enabled(b2.schoolId) || !cloudflareSync.verify(b2, req.headers || {})) fail2(403, "Cloudflare delivery authorization required");
          const state = await mobileState(b2.schoolId), e = { ...state.entitlement };
          if (!state.school || !e.active || e.blocked || state.school.deletedAt) fail2(403, "School is inactive");
          if (e.status !== "trial") {
            if (!state.licence || state.licence.revoked || state.licence.schoolId !== b2.schoolId) fail2(403, "School licence inactive");
            e.expiresAt = Number(state.licence.expiresAt?.toMillis?.() ?? state.licence.expiresAt);
          }
          const owner = { schoolId: b2.schoolId, entitlement: e };
          if (!lease(owner).allowed || e.status !== "trial" && !e.activated) fail2(403, "School licence inactive");
          return { success: true, schoolId: b2.schoolId, ...await liveSync.drain(
            b2.schoolId,
            (body) => signedRequest(owner, body),
            // Internal signed GS read, never a public arbitrary-file capability.
            (fileId) => signedRequest(owner, { action: "managed_file", fileId })
          ) };
        }
        if (action === "managed/cloudflare/drain") {
          if (!edgeEnabled(b2.schoolId) || !cloudflareSync.verify(b2, req.headers || {}) || !/^(?:attendance-[a-f0-9]{2}|notices|records|file-[a-f0-9]{64})$/.test(b2.lane || "")) fail2(403, "Cloudflare delivery authorization required");
          let result;
          if (b2.lane === "notices" || b2.lane === "records" || /^file-[a-f0-9]{64}$/.test(b2.lane || "")) {
            const state = await mobileState(b2.schoolId), e = { ...state.entitlement };
            if (!state.school || !e.active || e.blocked || state.school.deletedAt) fail2(403, "School is inactive");
            if (e.status !== "trial") {
              if (!state.licence || state.licence.revoked || state.licence.schoolId !== b2.schoolId) fail2(403, "School licence inactive");
              e.expiresAt = Number(state.licence.expiresAt?.toMillis?.() ?? state.licence.expiresAt);
            }
            const m2 = { schoolId: b2.schoolId, entitlement: e };
            if (!lease(m2).allowed || e.status !== "trial" && !e.activated) fail2(403, "School licence inactive");
            if (b2.lane === "notices") result = await cloudflareSync.drainNotices(b2.schoolId, (body) => signedRequest(m2, body));
            else result = await edgeDelivery.drain(b2.schoolId, b2.lane, async (body) => {
              const tickets = body.action === "managed_records_batch" ? await Promise.all(body.operations.map((op) => syncDelivery.prepare(m2.schoolId, op))) : [];
              const ack = await signedLegacy(m2, body);
              if (body.action === "managed_records_batch" && Array.isArray(ack.acknowledgements)) {
                for (const receipt of ack.acknowledgements) if (receipt.success && typeof receipt.recordRevision === "string") {
                  const index = body.operations.findIndex((op) => op.operationId === receipt.operationId);
                  if (index < 0) continue;
                  if (tickets[index]) await syncDelivery.committed(tickets[index], receipt.recordRevision).catch(() => {
                  });
                  else await changeHint(m2.schoolId, body.operations[index].collection, body.operations[index].id);
                }
              }
              if (body.action === "managed_records" && typeof ack.recordRevision === "string") {
                await cascadeDeleteHints(m2.schoolId, body, ack);
                const data = body.data || {};
                const owner = ["students_directory", "teachers_directory"].includes(body.collection) ? { personId: data.mobileStableId || body.id, role: body.collection === "students_directory" ? "student" : "teacher" } : data.personId ? { personId: data.personId, role: data.ownerRole || data.role || "student" } : void 0;
                void notifyChanged(m2.schoolId, body.operationId, false, owner).catch(() => {
                });
              }
              invalidate(m2.schoolId);
              return ack;
            });
          } else result = await edgeQueue(b2.schoolId, b2.lane).drain();
          return { success: true, schoolId: b2.schoolId, ...result };
        }
        if (action === "managed/platform/status") {
          const kind = String(b2.kind || ""), targetId = String(b2.id || "").trim();
          if (!["block", "license", "trial"].includes(kind) || !/^[a-zA-Z0-9_-]{5,100}$/.test(targetId)) fail2(400, "Invalid platform status lookup");
          if (kind === "block") {
            const s2 = await db.doc("platform_school_blocks/" + targetId).get();
            return { success: true, exists: s2.exists, blocked: s2.exists && s2.data()?.blocked === true };
          }
          if (kind === "license") {
            const s2 = await db.doc("platform_license_status/" + targetId).get();
            const d2 = s2.exists ? s2.data() || {} : {};
            return { success: true, exists: s2.exists, data: s2.exists ? { revoked: d2.revoked === true, expiresAt: d2.expiresAt ?? 0, days: d2.days ?? 0, schoolId: d2.schoolId || "" } : null };
          }
          const s = await db.doc("platform_school_trials/" + targetId).get();
          const d = s.exists ? s.data() || {} : {};
          return { success: true, exists: s.exists, data: s.exists ? { createdAt: d.createdAt ?? 0 } : null };
        }
        if (action === "managed/presence" && !deviceAccessEnforced && !deviceManagementEnabled) {
          const p = verifiedPresence(b2.presenceToken);
          if (b2.schoolId && b2.schoolId !== p.schoolId) fail2(403, "Another school is not accessible");
          if (deviceEnrollmentEnabled) scheduleHint(() => deviceAccess.observePresence(req, p).catch(() => {
          }));
          await db.doc("platform_schools/" + p.schoolId).set({ lastSeenAt: now() }, { merge: true });
          return { success: true, schoolId: p.schoolId };
        }
        if (action === "managed/storage/authorize") {
          const ticket = pairingTickets.get(hash(String(b2.ticket || "")));
          if (!ticket || ticket.used || ticket.expiresAt <= now() || ticket.schoolId !== b2.schoolId) fail2(403, "Invalid school storage connection ticket");
          const m2 = await identity(ticket.req, ticket.schoolId);
          await deviceAccess.authorize({ req: ticket.req, body: { action: "managed/storage/authorize", schoolId: ticket.schoolId }, identity: m2, entitlement: lease(m2) });
          if (!lease(m2).allowed || m2.entitlement.status !== "trial" && m2.entitlement.activated !== true) fail2(403, "School licence is inactive");
          ticket.used = true;
          return { success: true, schoolId: m2.schoolId };
        }
        if (action?.startsWith("developer/managed/")) {
          const admin = await developer(req), id = b2.schoolId;
          if (action === "developer/managed/id-library/selection-usage") {
            return require_global_id_card_library().readSelectionUsagePage({
              db,
              cursor: b2.cursor ?? null,
              readSelection: readDocumentTemplateSelection
            });
          }
          if (action.startsWith("developer/managed/id-library/")) return globalIdCards.developerAction(action.substring("developer/managed/id-library/".length), b2, admin);
          if (action?.startsWith("developer/managed/security/otp/")) return developerPasswordOtp(action, b2, admin, req);
          if (action === "developer/managed/repair-knowledge/status") return { success: true, ...await repairKnowledge.status() };
          if (action === "developer/managed/repair-knowledge/publish") return { success: true, ...await repairKnowledge.publish(b2.publication, admin.uid) };
          if (action === "developer/managed/theme/get") return { success: true, theme: await windowsTheme.read() };
          if (action === "developer/managed/theme/save") {
            const theme = await windowsTheme.save(b2.theme, admin.uid);
            mobileAppearanceCache.clear();
            return { success: true, theme };
          }
          if (action === "developer/managed/create") {
            const email = String(b2.email || "").trim().toLowerCase(), name = String(b2.schoolName || "").trim();
            if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || name.length < 2 || name.length > 160) fail2(400, "School name and valid login email required");
            const password = b2.password;
            if (password !== void 0 && (typeof password !== "string" || password.length < 12 || password.length > 128)) fail2(400, "Use an initial password of 12\u2013128 characters");
            const schoolId2 = "vs-" + randomUUID().replaceAll("-", "");
            let account, reused = false;
            try {
              account = await auth.createUser({ email, password: password ?? randomBytes2(32).toString("base64url"), disabled: false });
            } catch (e) {
              if (e.code !== "auth/email-already-exists" || b2.linkExistingGoogle !== true) throw e;
              if (password === void 0) fail2(400, "Enter the new school password before linking this Google login");
              account = await auth.getUserByEmail(email);
              const claims = account.customClaims || {};
              if (account.disabled || account.uid === admin.uid || Object.keys(claims).length > 0) fail2(409, "Existing account has protected access or is disabled; it cannot be converted");
              if (!account.providerData?.some((p) => p.providerId === "google.com")) fail2(409, "Only an unassigned Google login can be linked; other existing accounts require account recovery");
              const membership = await db.doc("school_memberships/" + account.uid).get(), profile = await db.doc("users/" + account.uid).get();
              if (membership.exists || profile.exists && (profile.data().role || profile.data().schoolId || profile.data().admin || profile.data().developer)) fail2(409, "Existing account is already assigned; account and school data are retained");
              const owned = await db.collection("schools").where("ownerUid", "==", account.uid).limit(1).get();
              if (!owned.empty) fail2(409, "Existing account owns school data; migration must be reviewed before linking");
              await auth.updateUser(account.uid, { password });
              await auth.revokeRefreshTokens(account.uid);
              reused = true;
            }
            try {
              const t = now(), batch = db.batch();
              batch.create(db.doc("school_memberships/" + account.uid), { schoolId: schoolId2, managed: true, role: "school_admin", active: true });
              batch.create(db.doc("schools/" + schoolId2), { schoolId: schoolId2, ownerUid: account.uid, schoolName: name, architecture: "managed-v1" });
              batch.create(db.doc("platform_schools/" + schoolId2), { schoolId: schoolId2, name, loginEmail: email, authUid: account.uid, managed: true, registrationState: "new", createdAt: t, trialStartedAt: t, blocked: false });
              batch.create(db.doc("school_entitlements/" + schoolId2), { active: true, blocked: false, status: "trial", startsAt: t, expiresAt: t + 5 * 864e5 });
              await batch.commit();
            } catch (e) {
              if (!reused) await auth.deleteUser(account.uid);
              throw e;
            }
            await db.collection("platform_audit").add({ action, schoolId: schoolId2, actor: admin.uid, at: now() });
            return { success: true, schoolId: schoolId2, email, ...password === void 0 ? { passwordSetupLink: await auth.generatePasswordResetLink(email) } : {} };
          }
          if (action === "developer/managed/features/global/get") return { success: true, ...templateGlobal(await templateGlobalRef.get()) };
          if (action === "developer/managed/features/global/set") {
            if (typeof b2.uploadEnabled !== "boolean" || !Number.isSafeInteger(b2.expectedRevision) || b2.expectedRevision < 0) fail2(400, "Invalid global feature change");
            const result = await db.runTransaction(async (tx) => {
              const current = templateGlobal(await tx.get(templateGlobalRef));
              if (current.revision !== b2.expectedRevision) fail2(409, "Global feature setting changed. Refresh before saving.", "FEATURE_REVISION_CONFLICT");
              if (current.uploadEnabled === b2.uploadEnabled) return current;
              const next = { uploadEnabled: b2.uploadEnabled, revision: current.revision + 1 };
              tx.set(templateGlobalRef, { ...next, updatedAt: now(), updatedBy: admin.uid }, { merge: true });
              tx.set(db.doc("platform_audit/" + randomUUID()), { action, actor: admin.uid, at: now(), before: current.uploadEnabled, after: next.uploadEnabled, revision: next.revision });
              return next;
            });
            return { success: true, ...result };
          }
          if (action === "developer/managed/monitor") {
            const started = now();
            const [metrics, cloudflare] = await Promise.all([monitor(), cloudflareMonitor()]);
            return { success: true, projectId, responseMs: now() - started, measuredAt: now(), metrics, cloudflare };
          }
          if (action === "developer/managed/platform/dashboard") {
            return cachedRead(developerViews, "platform:dashboard", async () => {
              const mapSnap = /* @__PURE__ */ __name((snap) => snap.docs.map((d) => ({ id: d.id, ...d.data() || {} })), "mapSnap");
              const [schools, summaries, licenses, trials, receipts, complaints] = await Promise.all([
                db.collection("platform_schools").get().then(mapSnap),
                db.collection("platform_school_summaries").get().then(mapSnap),
                db.collection("platform_licenses").get().then(mapSnap),
                db.collection("platform_school_trials").get().then(mapSnap),
                db.collection("platform_licence_receipts").get().then(mapSnap),
                db.collection("platform_complaints").get().then(mapSnap)
              ]);
              return { success: true, backend: db.isCloudflareD1 ? "cloudflare_d1" : "firestore", schools, summaries, licenses, trials, receipts, complaints };
            });
          }
          if (action === "developer/managed/notifications/list") {
            const audience = typeof b2.audience === "string" && b2.audience.trim() ? b2.audience.trim() : "all";
            if (audience !== "all" && !SCHOOL.test(audience)) fail2(400, "Invalid notification audience");
            const snap = await db.collection("platform_developer_notifications/" + audience + "/messages").orderBy("createdAt", "desc").limit(100).get();
            return { success: true, audience, messages: snap.docs.map((d) => ({ id: d.id, audience, ...d.data() || {} })) };
          }
          if (action === "developer/managed/notifications/send") {
            const audience = typeof b2.audience === "string" && b2.audience.trim() ? b2.audience.trim() : "all";
            if (audience !== "all" && !SCHOOL.test(audience)) fail2(400, "Invalid notification audience");
            const title = String(b2.title || "").trim().slice(0, 200), message = String(b2.message || b2.body || "").trim().slice(0, 4e3);
            if (!title || !message) fail2(400, "Notification title and message required");
            const t = now(), id2 = typeof b2.id === "string" && /^[a-zA-Z0-9_-]{4,80}$/.test(b2.id) ? b2.id : randomUUID();
            const docData = { id: id2, audience, title, message, body: message, createdAt: t, updatedAt: t, createdBy: admin.uid, active: true, ...Number.isSafeInteger(b2.expiresAt) ? { expiresAt: b2.expiresAt } : {} };
            await db.doc("platform_developer_notifications/" + audience + "/messages/" + id2).set(docData);
            await db.collection("platform_audit").add({ action, audience, id: id2, actor: admin.uid, at: t });
            return { success: true, id: id2, audience, notification: docData };
          }
          if (action === "developer/managed/complaints/messages") {
            const cid = String(b2.complaintId || "").trim();
            if (!/^[a-zA-Z0-9_-]{4,120}$/.test(cid)) fail2(400, "Invalid complaint ID");
            const snap = await db.collection("platform_complaints/" + cid + "/messages").orderBy("createdAt", "asc").limit(200).get();
            return { success: true, complaintId: cid, messages: snap.docs.map((d) => ({ id: d.id, ...d.data() || {} })) };
          }
          if (action === "developer/managed/complaints/reply") {
            const cid = String(b2.complaintId || "").trim(), text = String(b2.message || "").trim().slice(0, 3e3);
            if (!/^[a-zA-Z0-9_-]{4,120}$/.test(cid) || !text) fail2(400, "Complaint ID and reply message required");
            const t = now(), msgId = randomUUID();
            await db.runTransaction(async (tx) => {
              const cref = db.doc("platform_complaints/" + cid), cs = await tx.get(cref);
              if (!cs.exists) fail2(404, "Complaint not found");
              tx.set(db.doc("platform_complaints/" + cid + "/messages/" + msgId), { sender: "developer", senderUid: admin.uid, message: text, createdAt: t });
              tx.set(cref, { updatedAt: t, lastDeveloperReplyAt: t }, { merge: true });
            });
            return { success: true, complaintId: cid, messageId: msgId };
          }
          if (action === "developer/managed/complaints/status") {
            const cid = String(b2.complaintId || "").trim(), statusVal = String(b2.status || "").trim();
            if (!/^[a-zA-Z0-9_-]{4,120}$/.test(cid) || !["open", "in_progress", "resolved"].includes(statusVal)) fail2(400, "Invalid complaint status");
            await db.doc("platform_complaints/" + cid).set({ status: statusVal, updatedAt: now(), ...statusVal === "resolved" ? { resolvedAt: now() } : {} }, { merge: true });
            return { success: true, complaintId: cid, status: statusVal };
          }
          if (action === "developer/managed/migrate-firestore-to-d1") {
            if (!db.isCloudflareD1 || typeof db.seedDocs !== "function" || !legacyDb) fail2(400, "Cloudflare D1 adapter and legacy Firestore DB required for migration");
            const defaultCols = ["school_memberships", "schools", "platform_schools", "school_entitlements", "school_storage_private", "managed_pc_registries", "platform_licenses", "platform_license_status", "platform_licence_receipts", "platform_school_trials", "platform_device_trials", "platform_school_blocks", "platform_school_summaries", "platform_configuration", "platform_feature_controls", "school_theme_state", "school_admin_security", "school_registration_profiles", "platform_complaints", "global_id_card_library", "global_id_card_families", "global_id_card_entitlements", "global_id_card_storage", "managed_notification_devices"];
            const cols = Array.isArray(b2.collections) && b2.collections.length ? b2.collections.filter((c) => typeof c === "string" && /^[a-z0-9_]{2,64}$/.test(c)) : defaultCols;
            const summary = {};
            for (const col of cols) {
              const snap = await legacyDb.collection(col).get();
              const docs = snap.docs.map((d) => ({ path: col + "/" + d.id, data: d.data() || {} }));
              summary[col] = await db.seedDocs(docs);
            }
            db.clearCache?.();
            return { success: true, migrated: summary };
          }
          if (!SCHOOL.test(id || "")) fail2(400, "Invalid school ID");
          if (!["developer/managed/exams", "developer/managed/view", "developer/managed/sync/status", "developer/managed/overview"].includes(action)) invalidate(id);
          const school = await cachedRead(developerViews, id, () => db.doc("platform_schools/" + id).get());
          if (!school.exists || school.data().managed !== true) fail2(404, "Managed school not found");
          const data = school.data(), ref = db.doc("school_entitlements/" + id);
          if (action === "developer/managed/features/get" || action === "developer/managed/features/set") {
            if (data.deletedAt) fail2(409, "Archived school cannot change features");
            if (action.endsWith("/get")) {
              const snapshot = await ref.get();
              if (!snapshot.exists) fail2(404, "School entitlement missing");
              return { success: true, schoolId: id, ...templateSchool(snapshot.data()) };
            }
            if (typeof b2.enabled !== "boolean" || !Number.isSafeInteger(b2.expectedRevision) || b2.expectedRevision < 0) fail2(400, "Invalid school feature change");
            const result = await db.runTransaction(async (tx) => {
              const school2 = await tx.get(db.doc("platform_schools/" + id)), snapshot = await tx.get(ref);
              if (!school2.exists || school2.data().deletedAt || school2.data().managed !== true || !snapshot.exists) fail2(409, "School entitlement unavailable");
              const current = templateSchool(snapshot.data());
              if (current.revision !== b2.expectedRevision) fail2(409, "School feature setting changed. Refresh before saving.", "FEATURE_REVISION_CONFLICT");
              if (current.enabled === b2.enabled) return current;
              const next = { enabled: b2.enabled, revision: current.revision + 1 };
              tx.set(ref, { customTemplateForgeEnabled: next.enabled, customTemplateForgeRevision: next.revision }, { merge: true });
              tx.set(db.doc("platform_audit/" + randomUUID()), { action, schoolId: id, actor: admin.uid, at: now(), before: current.enabled, after: next.enabled, revision: next.revision });
              return next;
            });
            invalidate(id);
            return { success: true, schoolId: id, ...result };
          }
          if (action === "developer/managed/overview") {
            const cachedOv = developerOverviews.get(id);
            if (cachedOv && now() - cachedOv.at < 45e3 && b2.force !== true) return cachedOv.value;
            const registry = await db.doc("managed_pc_registries/" + id).get();
            const row = registry.exists ? registry.data() : null;
            if (row && (row.schoolId !== id || row.schemaVersion !== 1 || !row.devices || Array.isArray(row.devices))) fail2(403, "Device registry is inconsistent");
            const deviceCount = row ? Object.values(row.devices).filter((v) => v && v.schoolId === id && v.status === "active").length : 0;
            if (deviceCount > 5) fail2(502, "Invalid device registry capacity");
            const result = { success: true, schoolId: id, deviceCount, deviceLimit: 5, measuredAt: now() };
            const cachedGood = Number.isSafeInteger(data.studentCount) && data.studentCount >= 0 && Number.isSafeInteger(data.driveBytes) && data.driveBytes >= 0 && Number.isSafeInteger(data.summaryAt) && data.summaryAt > 0;
            if (cachedGood && now() - data.summaryAt < 3e5)
              return {
                ...result,
                studentCount: data.studentCount,
                driveBytes: data.driveBytes,
                driveBytesPartial: data.driveBytesPartial === true,
                summaryAt: data.summaryAt
              };
            const linked = await db.doc("school_storage_private/" + id).get();
            if (linked.exists && linked.data()?.ready === true && !data.deletedAt) {
              try {
                const m2 = await signed({ schoolId: id }, { action: "managed_summary" });
                if (m2.schoolId !== id || !Number.isSafeInteger(m2.studentCount) || m2.studentCount < 0 || !Number.isSafeInteger(m2.driveBytes) || m2.driveBytes < 0 || typeof m2.partial !== "boolean")
                  fail2(502, "Unverified school summary");
                const summaryAt = now();
                await db.doc("platform_schools/" + id).set({
                  studentCount: m2.studentCount,
                  driveBytes: m2.driveBytes,
                  driveBytesPartial: m2.partial,
                  summaryAt
                }, { merge: true });
                const val = {
                  ...result,
                  studentCount: m2.studentCount,
                  driveBytes: m2.driveBytes,
                  driveBytesPartial: m2.partial,
                  summaryAt
                };
                developerOverviews.set(id, { at: now(), value: val });
                return val;
              } catch (error) {
                return { ...result, ...cachedGood ? {
                  studentCount: data.studentCount,
                  driveBytes: data.driveBytes,
                  driveBytesPartial: data.driveBytesPartial === true,
                  summaryAt: data.summaryAt
                } : {}, summaryError: "School Drive summary not verified; retry later" };
              }
            }
            const fallbackVal = { ...result, ...cachedGood ? {
              studentCount: data.studentCount,
              driveBytes: data.driveBytes,
              driveBytesPartial: data.driveBytesPartial === true,
              summaryAt: data.summaryAt
            } : {}, ...cachedGood ? {} : { summaryError: "School Drive not connected or not yet measured" } };
            if (cachedGood) developerOverviews.set(id, { at: now(), value: fallbackVal });
            return fallbackVal;
          }
          if (action === "developer/managed/sync/status") {
            const fresh = (await db.doc("platform_schools/" + id).get()).data() || {};
            if (fresh.managed !== true) fail2(404, "Managed school not found");
            return { success: true, schoolId: id, serverEvidence: fresh.syncServerEvidence || null, latestWindowsReport: fresh.syncWindowsReport || null, measuredAt: now() };
          }
          if (action === "developer/managed/view") {
            const known = b2.knownRevisions || {};
            if (!known || typeof known !== "object" || Array.isArray(known) || JSON.stringify(known).length > 16e3) fail2(400, "Invalid school view checkpoint");
            const body = { action: "managed_view", knownRevisions: known };
            const out = await readView(id, body, () => signed({ schoolId: id }, body));
            if (!out.groups || typeof out.groups !== "object" || !out.revisions || typeof out.revisions !== "object") fail2(502, "Invalid school view response");
            const allowed = /* @__PURE__ */ new Set(["exams", "examResults", "fee_settings", "fee_ledger", "fee_payments", "school_notices", "school_config", "school_settings"]);
            for (const [key, group] of Object.entries(out.groups)) if (!allowed.has(key) || !group || !Array.isArray(group.rows) || group.rows.length > 100 || !Number.isSafeInteger(group.count) || group.count < group.rows.length || group.rows.some((row) => !row || row.schoolId !== id)) fail2(502, "School view identity mismatch");
            for (const [key, value] of Object.entries(out.revisions)) if (!allowed.has(key) || typeof value !== "string" || value.length > 1e3) fail2(502, "Invalid school view revision");
            return { success: true, schoolId: id, groups: out.groups, revisions: out.revisions, previewLimit: 100, verifiedAt: now() };
          }
          if (action === "developer/managed/exams") {
            const groups = {};
            for (const collection of ["exams", "exam_center_results", "exam_results"]) {
              const out = await signed({ schoolId: id }, { action: "managed_records", operation: "read", collection, syncProtocol: 2 });
              if (!out.records || typeof out.records !== "object" || Array.isArray(out.records)) fail2(502, "Invalid school exam response");
              for (const record of Object.values(out.records)) if (!record || record.schoolId !== id) fail2(502, "School exam identity mismatch");
              groups[collection] = out.records;
            }
            const removed = /* @__PURE__ */ new Set(), results = {};
            for (const collection of ["exam_center_results", "exam_results"]) for (const [key, row] of Object.entries(groups[collection])) {
              if (row._syncDeleted || row.deleted) removed.add(key);
              else if (!results[key] || Number(row.timestamp || row.updatedAt || 0) >= Number(results[key].timestamp || results[key].updatedAt || 0)) results[key] = { ...row, id: key };
            }
            return { success: true, schoolId: id, exams: Object.entries(groups.exams).filter(([, row]) => !row._syncDeleted && !row.deleted).map(([key, row]) => ({ ...row, id: key })), results: Object.entries(results).filter(([key]) => !removed.has(key)).map(([, row]) => row), verifiedAt: now() };
          }
          if (action === "developer/managed/password/change") {
            if (data.deletedAt || data.loginDisabled === true) fail2(409, "Enable the school login before changing its password");
            if (typeof b2.password !== "string" || b2.password.length < 12 || b2.password.length > 128) fail2(400, "Use a password of 12\u2013128 characters");
            if (typeof data.authUid !== "string" || !data.authUid || data.authUid === admin.uid) fail2(409, "School account mapping is invalid");
            const membership = await db.doc("school_memberships/" + data.authUid).get();
            if (!membership.exists || membership.data().managed !== true || membership.data().role !== "school_admin" || membership.data().schoolId !== id) fail2(409, "School account mapping is invalid");
            await auth.updateUser(data.authUid, { password: b2.password });
            await auth.revokeRefreshTokens(data.authUid);
            await ref.set({ sessionValidAfter: Math.floor(now() / 1e3) }, { merge: true });
            await db.collection("platform_audit").add({ action, schoolId: id, actor: admin.uid, at: now() });
            return { success: true, schoolId: id, passwordChanged: true };
          }
          if (action === "developer/managed/reset") return { success: true, passwordSetupLink: await auth.generatePasswordResetLink(data.loginEmail) };
          if (action === "developer/managed/delete") {
            await ref.set({ active: false, blocked: true, sessionValidAfter: Math.floor(now() / 1e3) }, { merge: true });
            await auth.updateUser(data.authUid, { disabled: true });
            await auth.revokeRefreshTokens(data.authUid);
            await db.doc("school_memberships/" + data.authUid).set({ active: false }, { merge: true });
            await db.doc("platform_schools/" + id).set({ deletedAt: now(), blocked: true, loginDisabled: true }, { merge: true });
          } else if (action === "developer/managed/block" || action === "developer/managed/disable") {
            const blocked = b2.blocked === true;
            await ref.set({ ...action.endsWith("/block") ? { blocked } : { active: !blocked }, sessionValidAfter: Math.floor(now() / 1e3) }, { merge: true });
            if (action.endsWith("/disable")) await auth.updateUser(data.authUid, { disabled: blocked });
            await auth.revokeRefreshTokens(data.authUid);
            await db.doc("platform_schools/" + id).set(action.endsWith("/disable") ? { loginDisabled: blocked } : { blocked }, { merge: true });
            if (action.endsWith("/block")) {
              if (blocked) await db.doc("platform_school_blocks/" + id).set({ blocked: true, at: now(), actor: admin.uid }, { merge: true });
              else await db.doc("platform_school_blocks/" + id).delete().catch(() => {
              });
            }
          } else if (action === "developer/managed/licence/renew") {
            if (!Number.isInteger(b2.days) || b2.days < 1 || b2.days > 3650) fail2(400, "Licence duration must be 1\u20133650 days");
            if (!/^[a-f0-9]{32}$/.test(b2.renewalId || "")) fail2(400, "Unique licence renewal request required");
            const amount = b2.amount === void 0 ? 0 : Number(b2.amount);
            if (!Number.isFinite(amount) || amount < 0 || amount > 1e8) fail2(400, "Invalid licence purchase amount");
            const t = now(), renewed = await db.runTransaction(async (tx) => {
              const entitlement = await tx.get(ref), currentSchool = await tx.get(db.doc("platform_schools/" + id));
              const e = entitlement.exists ? entitlement.data() : null, owner = currentSchool.exists ? currentSchool.data() : null;
              if (!e || !owner || e.active !== true || e.blocked === true || owner.deletedAt || owner.loginDisabled === true || owner.managed !== true || owner.blocked === true)
                fail2(403, "School is blocked or disabled");
              const licenceId = e.licenseHash;
              if (!/^[a-f0-9]{64}$/.test(licenceId || "") || e.status === "trial" || (owner.activeLicenseHash || owner.licenseId) !== licenceId)
                fail2(409, "No current existing licence to renew; generate the first key instead");
              const licenceRef = db.doc("platform_licenses/" + licenceId), statusRef = db.doc("platform_license_status/" + licenceId);
              const receiptRef = db.doc("platform_licence_receipts/" + b2.renewalId);
              const [licence, status, receipt] = await Promise.all([tx.get(licenceRef), tx.get(statusRef), tx.get(receiptRef)]);
              const l = licence.exists ? licence.data() : null, s = status.exists ? status.data() : null;
              if (!l || !s || l.schoolId !== id || s.schoolId !== id || l.revoked !== false || s.revoked !== false)
                fail2(409, "Existing licence was revoked or replaced; review the current school licence");
              if (receipt.exists) {
                const recorded = receipt.data();
                if (recorded.type !== "renew" || recorded.schoolId !== id || recorded.licenseId !== licenceId || recorded.days !== b2.days || recorded.amount !== amount || recorded.paid !== (b2.paid === true))
                  fail2(409, "Renewal request already belongs to another transaction");
                return { success: true, schoolId: id, renewed: true, unchanged: true, sameKey: true, licenseId: licenceId, expiresAt: recorded.expiresAt, activated: e.activated === true };
              }
              if (e.lastRenewalId === b2.renewalId) return { success: true, schoolId: id, renewed: true, unchanged: true, sameKey: true, licenseId: licenceId, expiresAt: e.expiresAt, activated: e.activated === true };
              const prior = Number(l.expiresAt?.toMillis?.() ?? l.expiresAt);
              if (!Number.isSafeInteger(prior) || prior <= 0) fail2(409, "Invalid licence expiry; review before renewing");
              if (prior <= t) fail2(409, "Expired licence cannot be extended. Generate a new school-bound key.");
              const expiry = prior + b2.days * 864e5;
              if (!Number.isSafeInteger(expiry)) fail2(400, "Invalid renewal expiry");
              tx.set(receiptRef, { type: "renew", schoolId: id, licenseId: licenceId, days: b2.days, amount, paid: b2.paid === true, at: t, previousExpiresAt: prior, expiresAt: expiry, actor: admin.uid });
              tx.set(licenceRef, { expiresAt: expiry, paid: b2.paid === true, amount, renewedAt: t, renewedBy: admin.uid }, { merge: true });
              tx.set(statusRef, { expiresAt: expiry, revoked: false }, { merge: true });
              tx.set(ref, { expiresAt: expiry, status: b2.paid === true ? "paid" : "licensed", lastRenewalId: b2.renewalId }, { merge: true });
              tx.set(db.doc("platform_schools/" + id), { licenseExpiresAt: expiry, purchased: b2.paid === true }, { merge: true });
              return { success: true, schoolId: id, renewed: true, sameKey: true, licenseId: licenceId, expiresAt: expiry, activated: e.activated === true };
            });
            if (!renewed.unchanged) await db.collection("platform_audit").add({ action, schoolId: id, actor: admin.uid, at: t, licenseId: renewed.licenseId, expiresAt: renewed.expiresAt });
            invalidate(id);
            return renewed;
          } else if (action === "developer/managed/licence") {
            if (!Number.isInteger(b2.days) || b2.days < 1 || b2.days > 3650) fail2(400, "Licence duration must be 1\u20133650 days");
            const amount = b2.amount === void 0 ? 0 : Number(b2.amount);
            if (!Number.isFinite(amount) || amount < 0 || amount > 1e8) fail2(400, "Invalid licence purchase amount");
            const t = now(), startsAt = b2.startsAt === void 0 ? t : Number(b2.startsAt);
            if (!Number.isSafeInteger(startsAt) || startsAt < 0 || startsAt > t + 365 * 864e5) fail2(400, "Invalid licence start date");
            const key = "VS-" + randomBytes2(16).toString("hex").toUpperCase(), licenseHash = hash(key), expiresAt = startsAt + b2.days * 864e5;
            await db.runTransaction(async (tx) => {
              const [current, schoolSnap] = await Promise.all([tx.get(ref), tx.get(db.doc("platform_schools/" + id))]);
              const prior = current.exists ? current.data() : {}, owner = schoolSnap.exists ? schoolSnap.data() : {};
              if (owner.deletedAt || owner.blocked === true || owner.loginDisabled === true || prior.blocked === true)
                fail2(403, "School is blocked or disabled");
              if (prior.status !== "trial" && /^[a-f0-9]{64}$/.test(prior.licenseHash || "")) {
                const previous = await tx.get(db.doc("platform_license_status/" + prior.licenseHash));
                if (previous.exists && previous.data().schoolId === id && previous.data().revoked === false && Number(previous.data().expiresAt?.toMillis?.() ?? previous.data().expiresAt) > t)
                  fail2(409, "Existing active school licence must be renewed, not replaced", "LICENCE_RENEW_EXISTING");
              }
              if (/^[a-f0-9]{64}$/.test(prior.licenseHash || "") && prior.licenseHash !== licenseHash) {
                tx.set(db.doc("platform_license_status/" + prior.licenseHash), { schoolId: id, revoked: true }, { merge: true });
                tx.set(db.doc("platform_licenses/" + prior.licenseHash), { revoked: true, revokedAt: t, revokedBy: admin.uid }, { merge: true });
              }
              tx.set(db.doc("platform_licence_receipts/" + licenseHash), { type: "issue", schoolId: id, licenseId: licenseHash, days: b2.days, amount, paid: b2.paid === true, at: t, expiresAt, actor: admin.uid });
              tx.set(db.doc("platform_licenses/" + licenseHash), { schoolId: id, issuedAt: t, expiresAt, startsAt, revoked: false, paid: b2.paid === true, amount, keyHint: key.slice(-6), issuedBy: admin.uid });
              tx.set(db.doc("platform_license_status/" + licenseHash), { schoolId: id, expiresAt, revoked: false });
              tx.set(ref, { status: b2.paid === true ? "paid" : "licensed", startsAt, expiresAt, licenseHash, activated: false, lastRenewalId: null }, { merge: true });
              tx.set(db.doc("platform_schools/" + id), { activeLicenseHash: licenseHash, licenseId: licenseHash, licenseExpiresAt: expiresAt, purchased: b2.paid === true }, { merge: true });
            });
            await db.collection("platform_audit").add({ action, schoolId: id, actor: admin.uid, at: t, licenseId: licenseHash, expiresAt });
            invalidate(id);
            return { success: true, key, expiresAt };
          } else if (action === "developer/managed/revoke" || action === "developer/managed/delete-licence") {
            const t = now(), snap = await ref.get(), e = snap.exists ? snap.data() : {};
            const batch = db.batch();
            batch.set(ref, { expiresAt: 0, activated: false, licenseHash: null }, { merge: true });
            if (e?.licenseHash) {
              batch.set(db.doc("platform_license_status/" + e.licenseHash), { schoolId: id, expiresAt: 0, revoked: true }, { merge: true });
              if (action.endsWith("/delete-licence")) batch.delete(db.doc("platform_licenses/" + e.licenseHash));
              else batch.set(db.doc("platform_licenses/" + e.licenseHash), { revoked: true, revokedAt: t, revokedBy: admin.uid }, { merge: true });
            }
            batch.set(db.doc("platform_schools/" + id), { licenseExpiresAt: 0, activeLicenseHash: null, licenseId: null }, { merge: true });
            await batch.commit();
          } else if (action === "developer/managed/storage") {
            const url = scriptUrl(b2.scriptUrl);
            if (!/^[a-f0-9]{64}$/.test(b2.secret || "")) fail2(400, "Copy the connection secret produced by school Script setup");
            const secret = protect(b2.secret, encryptionKey);
            const old = await db.doc("school_storage_private/" + id).get();
            const staged = { url, secret, ready: true };
            const timestamp = now(), nonce = randomBytes2(24).toString("hex"), payload = JSON.stringify({ action: "managed_health" }), signature = createHmac("sha256", b2.secret).update(id + "\n" + timestamp + "\n" + nonce + "\n" + payload).digest("hex");
            let r = await fetchImpl(url, { method: "POST", redirect: "manual", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ schoolId: id, timestamp, nonce, payload, signature }), signal: AbortSignal.timeout(3e4) });
            if ([301, 302, 303].includes(r.status)) {
              const u = new URL(r.headers.get("location"));
              if (u.protocol !== "https:" || u.hostname !== "script.googleusercontent.com" || u.username || u.password) fail2(502, "Unexpected script redirect");
              r = await fetchImpl(u.href, { redirect: "error", signal: AbortSignal.timeout(3e4) });
            }
            if (!r.ok) fail2(502, "School script is unavailable");
            const result = await r.json();
            if (result.schoolId !== id || result.success !== true || result.storageReady !== true) fail2(409, "Script is not prepared for this school");
            if (old.exists && old.data().url !== url && b2.replace !== true) fail2(409, "Existing storage retained. Explicit replacement required");
            await db.doc("school_storage_private/" + id).set(staged);
            await db.doc("platform_schools/" + id).set({ storageReady: true, storageCheckedAt: now() }, { merge: true });
            uploadCapabilities.delete(id);
            otpCapabilities.delete(id);
          } else fail2(400, "Unknown developer operation");
          await db.collection("platform_audit").add({ action, schoolId: id, actor: admin.uid, at: now() });
          invalidate(id);
          return { success: true };
        }
        if (action === "managed/mobile") {
          if (!SCHOOL.test(b2.schoolId || "")) fail2(400, "Invalid school ID");
          const state = await mobileState(b2.schoolId), school = state.school, entitlement = state.entitlement;
          if (!school || school.managed !== true || school.deletedAt || !entitlement || !entitlement.active || entitlement.blocked) fail2(403, "Unable to connect: school is unavailable");
          if (school.storageReady === false) fail2(403, "Google Drive is not linked on the school Windows app.");
          const e = { ...entitlement };
          if (e.status !== "trial") {
            const licence = state.licence;
            if (!licence || licence.revoked !== false || licence.schoolId !== b2.schoolId) fail2(403, "Unable to connect: school licence is inactive");
            const end = licence.expiresAt;
            e.expiresAt = typeof end?.toMillis === "function" ? end.toMillis() : Number(end || 0);
          }
          const m2 = { schoolId: b2.schoolId, entitlement: e };
          if (!lease(m2).allowed || e.status !== "trial" && e.activated !== true) fail2(403, "Unable to connect: school trial or licence has ended");
          if (!b2.request || typeof b2.request !== "object" || JSON.stringify(b2.request).length > (b2.request.action === "mobile_dashboard" ? 22e4 : b2.request.action === "mobile_class_submit" ? 15e4 : 16e3) || !["mobile_school_info", "mobile_login_otp_options", "mobile_login_otp_email", "mobile_login_otp_school", "mobile_login", "mobile_refresh", "mobile_logout", "mobile_heartbeat", "mobile_dashboard", "mobile_notice", "mobile_notice_create", "mobile_attendance_list", "mobile_attendance_summary", "mobile_profile_update", "mobile_leave_request", "mobile_mark_attendance", "mobile_attendance_status", "mobile_class_roster", "mobile_class_submit", "mobile_class_attendance_status", "mobile_asset", "mobile_current_id_template", "mobile_document", "mobile_atomic_idcard", "mobile_atomic_portrait", "mobile_atomic_document", "mobile_complaint", "mobile_complaints"].includes(b2.request.action)) fail2(400, "Invalid mobile operation");
          if (b2.request.action === "mobile_school_info") {
            return { success: true, schoolId: m2.schoolId, projectId: m2.schoolId, schoolName: String(school.schoolName || school.name || "").trim() };
          }
          if (b2.request.action === "mobile_login" && b2.request.cardIssueId && !cardReaderEnforced) fail2(503, "Issued card readers are not enabled", "CARD_READER_DISABLED");
          const schoolCode = b2.request.action === "mobile_login_otp_school";
          const otpRequest = schoolCode || b2.request.action === "mobile_login_otp_email";
          const otpOptions = b2.request.action === "mobile_login_otp_options";
          const otpResponse = { success: true, schoolId: m2.schoolId, projectId: m2.schoolId };
          const otpReady = (otpOptions || otpRequest || b2.request.action === "mobile_login") && await schoolOtpReady(m2);
          if (otpOptions && !otpReady) return { ...otpResponse, required: false };
          if (otpRequest && !otpReady) fail2(403, "Email login codes are unavailable");
          if (otpReady) {
            const { role, personId, linkToken, dob, deviceId, otpRequestId, otpCode } = b2.request;
            const identity2 = await signed(m2, {
              action: "managed_mobile",
              request: { action: "mobile_verify_login_identity", projectId: m2.schoolId, role, personId, linkToken, dob },
              lease: { schoolId: m2.schoolId, expiresAt: e.expiresAt }
            });
            if (identity2.success !== true || identity2.role !== role || typeof identity2.personId !== "string")
              fail2(403, "School login identity could not be verified");
            const principal = { schoolId: m2.schoolId, role: identity2.role, personId: identity2.personId, email: identity2.loginEmail, name: identity2.name };
            const installationId = typeof deviceId === "string" && /^[A-Za-z0-9_-]{43}=?$/.test(deviceId) ? hash(deviceId) : "";
            if (otpOptions) {
              const email = String(principal.email || "").trim();
              const parts = /^([^\s@])[^\s@]*@([^\s@]+\.[^\s@]+)$/.exec(email);
              return { ...otpResponse, required: true, maskedEmail: parts ? parts[1] + "***@" + parts[2] : "" };
            }
            if (otpRequest) {
              return { ...otpResponse, ...await mobileLoginOtp.request({
                principal,
                installationId,
                channel: schoolCode ? "school" : "email"
              }) };
            }
            await mobileLoginOtp.verify({ principal, installationId, requestId: otpRequestId, code: otpCode });
            b2.request = { ...b2.request };
            delete b2.request.otpRequestId;
            delete b2.request.otpCode;
          }
          const cardContext = b2.request.action === "mobile_login" ? null : await readCard(b2.schoolId, b2.request);
          if (b2.request.action === "mobile_current_id_template") {
            const session = await signed(m2, {
              action: "managed_mobile",
              request: { action: "mobile_session_verify", sessionToken: b2.request.sessionToken, includeIdCardUid: true },
              lease: { schoolId: m2.schoolId, expiresAt: e.expiresAt }
            });
            const kind = { student: "studentId", teacher: "teacherId", office_staff: "otherStaffId", other_staff: "otherStaffId" }[session.role];
            if (!kind || typeof session.personId !== "string") fail2(403, "School ID session is unavailable");
            const reply = await readDocumentTemplateSelection(m2.schoolId);
            if (reply.schoolId !== m2.schoolId || reply.success !== true || reply.syncProtocol !== 2 || reply.pointRead !== true || !reply.records || reply.partial || reply.partialRecords || reply.missingRecords?.length)
              fail2(503, "School ID template selection could not be verified");
            const row = reply.records.document_templates;
            if (row?.schoolId && row.schoolId !== m2.schoolId) fail2(502, "School template identity mismatch");
            const selection = row && !row._syncDeleted && !row.deleted ? row[kind] ?? null : null;
            const id = typeof selection === "string" && selection.startsWith("manifest:") ? selection.slice(9) : null;
            const response = {
              success: true,
              schoolId: m2.schoolId,
              projectId: m2.schoolId,
              selection,
              kind,
              ...cardContext,
              verifiedStudentUid: session.verifiedStudentUid || ""
            };
            if (/^gid-[a-f0-9]{32}$/.test(id || "")) {
              try {
                const packageReply = await globalIdCards.schoolAction(b2.request.includePackage === true ? "package" : "access", { id }, m2, { selectedKind: kind });
                const { uid, ...available } = packageReply;
                return { ...available, ...response };
              } catch (error) {
                if (error.status === 403 || error.status === 404) fail2(409, "Selected school ID template is unavailable");
                throw error;
              }
            }
            return response;
          }
          if (["mobile_atomic_idcard", "mobile_atomic_portrait"].includes(b2.request.action)) {
            const portraitRequest = b2.request.action === "mobile_atomic_portrait";
            if (!atomicBundleTestSchools.includes(b2.schoolId) || !liveSync.enabled(b2.schoolId))
              fail2(412, "Atomic mobile card is not enabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            const session = await signed(m2, {
              action: "managed_mobile",
              request: { action: "mobile_session_verify", sessionToken: b2.request.sessionToken },
              lease: { schoolId: m2.schoolId, expiresAt: lease(m2).expiresAt }
            });
            if (session?.success !== true || session.schoolId !== b2.schoolId || !["student", "teacher"].includes(session.role) || typeof session.personId !== "string" || session.personId.length < 1)
              fail2(403, "School card session did not verify");
            const bundle = await liveSync.command(b2.schoolId, {
              command: "ownerBundle",
              role: session.role,
              personId: session.personId
            });
            if (portraitRequest) {
              const pointer = bundle?.portrait;
              if (bundle?.found !== true || bundle.noPhoto === true || pointer == null)
                return {
                  success: true,
                  schoolId: b2.schoolId,
                  projectId: b2.schoolId,
                  mobileAtomicPortrait: true,
                  available: false,
                  ...cardContext
                };
              if (bundle.schoolId !== b2.schoolId || bundle.bundleProtocol !== 1 || typeof bundle.bundleId !== "string" || !/^[A-Za-z0-9_-]{16,100}$/.test(bundle.bundleId) || typeof pointer.id !== "string" || !/^[a-f0-9]{64}$/.test(pointer.id) || typeof pointer.sha256 !== "string" || !/^[a-f0-9]{64}$/.test(pointer.sha256) || !["image/jpeg", "image/png", "image/webp"].includes(pointer.mime) || !Number.isSafeInteger(pointer.sizeBytes) || pointer.sizeBytes < 1 || pointer.sizeBytes > 40 * 1024)
                fail2(502, "Published school portrait pointer invalid");
              let file2;
              try {
                file2 = await publishedBundleBytes(b2.schoolId, bundle.bundleId, "photo", pointer.id);
              } catch (error) {
                if ([400, 401, 403, 409, 412].includes(error?.status)) throw error;
                const archive = await liveSync.command(b2.schoolId, {
                  command: "bundleArchive",
                  bundleId: bundle.bundleId
                });
                if (archive?.bundleProtocol !== 1 || archive.schoolId !== b2.schoolId || archive.bundleId !== bundle.bundleId || archive.archiveReady !== true || !Array.isArray(archive.files))
                  fail2(503, "Verified archived portrait unavailable");
                const photos = archive.files.filter((f) => f.kind === "photo");
                const saved = photos.length === 1 ? photos[0] : null;
                if (!saved || saved.id !== pointer.id || saved.sha256 !== pointer.sha256 || saved.mime !== pointer.mime || saved.sizeBytes !== pointer.sizeBytes || typeof saved.fileId !== "string" || !/^[A-Za-z0-9_-]{1,200}$/.test(saved.fileId))
                  fail2(502, "Archived portrait identity differs from live bundle");
                const reply = await signed(m2, { action: "managed_file", fileId: saved.fileId });
                const encoded = reply?.base64;
                if (reply?.success !== true || reply.schoolId !== b2.schoolId || reply.mime !== pointer.mime || typeof encoded !== "string" || encoded.length !== Math.ceil(pointer.sizeBytes / 3) * 4 || !/^[A-Za-z0-9+/]*={0,2}$/.test(encoded))
                  fail2(502, "Signed school Drive portrait readback missing");
                const bytes = Buffer.from(encoded, "base64");
                if (bytes.length !== pointer.sizeBytes || bytes.toString("base64") !== encoded || hash(bytes) !== pointer.sha256)
                  fail2(502, "Archived portrait bytes differ from published SHA");
                const current = await liveSync.command(b2.schoolId, {
                  command: "ownerBundle",
                  role: session.role,
                  personId: session.personId
                });
                if (current?.found !== true || current.schoolId !== b2.schoolId || current.bundleId !== bundle.bundleId || current.noPhoto === true || current.portrait?.id !== pointer.id || current.portrait?.sha256 !== pointer.sha256)
                  fail2(409, "Published portrait changed during verified archive read");
                file2 = {
                  success: true,
                  schoolId: b2.schoolId,
                  bundleProtocol: 1,
                  bundleId: bundle.bundleId,
                  kind: "photo",
                  id: pointer.id,
                  mime: pointer.mime,
                  sizeBytes: bytes.length,
                  sha256: pointer.sha256,
                  base64: encoded,
                  ownerRole: session.role,
                  personId: session.personId,
                  fileId: saved.fileId,
                  archiveReady: true
                };
              }
              if (file2.ownerRole !== session.role || file2.personId !== session.personId || file2.sha256 !== pointer.sha256 || file2.mime !== pointer.mime || file2.sizeBytes !== pointer.sizeBytes)
                fail2(403, "Another person portrait is not accessible");
              return {
                ...file2,
                projectId: b2.schoolId,
                mobileAtomicPortrait: true,
                available: true,
                portraitRevision: "atomic-" + bundle.bundleId,
                contentHash: file2.sha256,
                ...cardContext
              };
            }
            if (bundle?.found !== true) return {
              success: true,
              schoolId: b2.schoolId,
              projectId: b2.schoolId,
              mobileAtomicIdCard: true,
              available: false,
              ...cardContext
            };
            if (bundle.schoolId !== b2.schoolId || bundle.bundleProtocol !== 1 || bundle.mime !== "application/pdf" || !/^[a-f0-9]{64}$/.test(bundle.sha256 || ""))
              fail2(502, "Published atomic card identity invalid");
            const file = await publishedBundleBytes(b2.schoolId, bundle.bundleId, "idCard", bundle.id);
            if (file.ownerRole !== session.role || file.personId !== session.personId || file.sha256 !== bundle.sha256)
              fail2(403, "Another person ID card is not accessible");
            return {
              ...file,
              projectId: b2.schoolId,
              mobileAtomicIdCard: true,
              available: true,
              documentRevision: "atomic-" + bundle.bundleId,
              contentHash: file.sha256,
              noPhoto: bundle.noPhoto === true,
              ...cardContext
            };
          }
          if (b2.request.action === "mobile_atomic_document") {
            if (!atomicBundleTestSchools.includes(b2.schoolId) || !liveSync.enabled(b2.schoolId))
              fail2(412, "Atomic school documents are not enabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            const kind = b2.request.kind, documentId = b2.request.documentId;
            if (!["receipt", "marksheet"].includes(kind) || typeof documentId !== "string" || documentId.length < 1 || documentId.length > 200 || documentId.includes("/") || [".", "..", "__proto__", "constructor", "prototype"].includes(documentId))
              fail2(400, "Invalid student financial document request");
            const session = await signed(m2, {
              action: "managed_mobile",
              request: { action: "mobile_session_verify", sessionToken: b2.request.sessionToken },
              lease: { schoolId: m2.schoolId, expiresAt: lease(m2).expiresAt }
            });
            if (session?.success !== true || session.schoolId !== b2.schoolId || session.role !== "student" || typeof session.personId !== "string" || session.personId.length < 1)
              fail2(403, "Student session does not own requested financial document");
            const role = kind === "receipt" ? "feeReceipt" : "marksheet";
            const bundle = await liveSync.command(b2.schoolId, {
              command: "ownerFinancialBundle",
              role,
              personId: session.personId,
              documentId
            });
            if (bundle?.found !== true)
              return {
                success: true,
                schoolId: b2.schoolId,
                projectId: b2.schoolId,
                mobileAtomicDocument: true,
                available: false,
                ...cardContext
              };
            if (bundle.schoolId !== b2.schoolId || bundle.bundleProtocol !== 1 || bundle.documentId !== documentId || bundle.kind !== kind || bundle.mime !== "application/pdf" || !/^[a-f0-9]{64}$/.test(bundle.sha256 || ""))
              fail2(502, "Authenticated financial document pointer invalid");
            const file = await publishedBundleBytes(b2.schoolId, bundle.bundleId, kind, bundle.id);
            if (file.ownerRole !== role || file.personId !== session.personId || file.sha256 !== bundle.sha256 || file.id !== bundle.id)
              fail2(403, "Another student financial document is not accessible");
            return {
              ...file,
              projectId: b2.schoolId,
              mobileAtomicDocument: true,
              available: true,
              documentId,
              documentRevision: "atomic-" + bundle.bundleId,
              contentHash: file.sha256,
              ...cardContext
            };
          }
          if (["mobile_complaint", "mobile_complaints"].includes(b2.request.action)) {
            const result2 = await require_mobile_complaints().createMobileComplaints({ db, now, fail: fail2, verify: /* @__PURE__ */ __name(async (details) => signed(m2, { action: "managed_mobile", request: { ...b2.request, action: details ? "mobile_dashboard" : "mobile_session_verify", afterSignal: true }, lease: { schoolId: m2.schoolId, expiresAt: lease(m2).expiresAt } }), "verify") })(b2.schoolId, b2.request);
            return { ...result2, ...cardContext, policyExpiresAt: Math.min(e.expiresAt, now() + 72 * 36e5) };
          }
          if (b2.request.action === "mobile_attendance_status") {
            const permit = verifyAttendanceIdentity(b2.schoolId, b2.request), ids = b2.request.operationIds;
            if (!Array.isArray(ids) || ids.length < 1 || ids.length > 25 || ids.some((id) => !/^[a-f0-9]{64}$/.test(id)) || new Set(ids).size !== ids.length) fail2(400, "Invalid attendance status batch");
            const rows = await Promise.all(ids.map((id) => attendanceRow(b2.schoolId, id)));
            const operations = rows.map((row, index) => {
              if (!row.exists) return { operationId: ids[index], state: "unknown" };
              const value = row.data();
              if (value.schoolId !== b2.schoolId) fail2(403, "Another school is not accessible");
              const payload = value.attendancePayloadPurged === true ? require_attendance_payload_receipt().attendanceReceiptOwns({ schoolId: b2.schoolId, operationId: ids[index], row: value, permit }) ? { personId: permit.personId, documentId: permit.documentId, role: permit.role } : null : value.payloadTransport === "cloudflare-v1" ? cloudflareSync.decryptAttendance(value.payload) : JSON.parse(unprotect(value.payload, encryptionKey));
              if (!payload) fail2(403, "Another person attendance is not accessible");
              const exact = payload.personId === permit.personId && (payload.documentId ?? payload.personId) === permit.documentId;
              const legacy = payload.documentId === void 0 && payload.personId === permit.documentId && ids[index] === hash(JSON.stringify([b2.schoolId, permit.role, permit.personId, value.day, value.mode]));
              if (!exact && !legacy || payload.role !== permit.role) fail2(403, "Another person attendance is not accessible");
              return {
                operationId: ids[index],
                state: value.state,
                createdAt: value.createdAt,
                ...value.state === "completed" ? { completedAt: value.completedAt } : {}
              };
            });
            return { success: true, schoolId: b2.schoolId, projectId: b2.schoolId, syncProtocol: 2, operations, ...cardContext };
          }
          if (b2.request.action === "mobile_class_attendance_status") {
            const permit = verifyAttendanceIdentity(b2.schoolId, b2.request), ids = b2.request.operationIds;
            if (permit.role !== "teacher" || !Array.isArray(ids) || ids.length !== 1 || !/^[a-f0-9]{64}$/.test(ids[0])) fail2(400, "Invalid class attendance status");
            const found = await attendanceRow(b2.schoolId, ids[0]), row = found.exists ? found.data() : null;
            if (!row || row.mode !== "class" || row.schoolId !== b2.schoolId || row.actorPersonId !== permit.personId || row.actorDocumentId !== permit.documentId)
              fail2(409, "Class attendance receipt unavailable; school review required", "CLASS_ATTENDANCE_REVIEW");
            const proof = row.attendanceOwnerReceipt;
            const verified = row.state === "completed" && row.attendancePayloadPurged === true && proof?.version === 1 && proof.driveVerified === true && proof.schoolId === b2.schoolId && proof.operationId === ids[0] && proof.mode === "class" && proof.role === "teacher" && proof.classId === row.classId && proof.day === row.day && /^[a-f0-9]{64}$/.test(proof.requestHash || "") && /^[a-f0-9]{64}$/.test(proof.payloadHash || "") && proof.personId === row.actorPersonId && proof.documentId === row.actorDocumentId && proof.submissionHash === row.submissionHash && proof.rosterCount === row.rosterCount && Number.isSafeInteger(row.rosterCount) && row.rosterCount > 0 && row.verifiedCount === row.rosterCount;
            return { success: true, schoolId: b2.schoolId, projectId: b2.schoolId, syncProtocol: 2, operations: [{
              operationId: ids[0],
              state: row.state === "completed" && !verified ? "needsAttention" : row.state,
              createdAt: row.createdAt,
              totalCount: row.rosterCount,
              verifiedCount: row.verifiedCount || 0,
              ...verified ? { completedAt: row.completedAt } : {}
            }], ...cardContext };
          }
          if (b2.request.action === "mobile_class_submit") {
            const request = b2.request, permit = verifyAttendanceIdentity(b2.schoolId, request);
            if (permit.role !== "teacher" || !edgeEnabled(b2.schoolId)) fail2(409, "Verified Cloudflare class attendance is unavailable", "CLASS_ATTENDANCE_REVIEW");
            if (!/^(?:[1-9]|1[0-2])$/.test(request.classId) || !/^\d{4}-\d{2}-\d{2}$/.test(request.day) || !Array.isArray(request.marks) || request.marks.length < 1 || request.marks.length > 500) fail2(400, "Invalid class attendance");
            const marks = request.marks.slice().sort((a2, b3) => String(a2?.[0]) < String(b3?.[0]) ? -1 : String(a2?.[0]) > String(b3?.[0]) ? 1 : 0);
            if (marks.some((mark) => !Array.isArray(mark) || mark.length !== 3 || typeof mark[0] !== "string" || typeof mark[1] !== "string" || !["present", "absent", "leave"].includes(mark[2])) || new Set(marks.map((mark) => mark[0])).size !== marks.length)
              fail2(400, "Invalid class attendance");
            const operationId = hash(JSON.stringify([b2.schoolId, "teacher", "class:" + request.classId, request.day, "class"])), submissionHash = hash(JSON.stringify(marks));
            const previous = await attendanceRow(b2.schoolId, operationId);
            if (previous.exists) {
              const row = previous.data();
              if (row.mode !== "class" || row.schoolId !== b2.schoolId || row.actorPersonId !== permit.personId || row.actorDocumentId !== permit.documentId || row.submissionHash !== submissionHash || row.rosterCount !== marks.length)
                fail2(409, "Class already submitted; school review required", "CLASS_ATTENDANCE_CONFLICT");
              if (previous.source !== "cloudflare") fail2(409, "Class attendance receipt needs school review", "CLASS_ATTENDANCE_REVIEW");
              if (row.state !== "staging")
                return { success: true, schoolId: b2.schoolId, projectId: b2.schoolId, syncProtocol: 2, accepted: true, duplicate: true, operationId, cloudflareAccepted: true, ...cardContext };
              const resumed = await edgeQueue(b2.schoolId).enqueue({
                schoolId: b2.schoolId,
                role: "teacher",
                personId: "class:" + row.classId,
                day: row.day,
                mode: "class",
                classAdmission: { ...row, rosterCount: row.rosterCount },
                payload: row.payload
              });
              return { success: true, schoolId: b2.schoolId, projectId: b2.schoolId, syncProtocol: 2, ...resumed, cloudflareAccepted: true, driveState: "pending", ...cardContext };
            }
            if (request.day !== permit.day || request.day !== new Date(now() + 198e5).toISOString().slice(0, 10))
              fail2(409, "Class attendance date expired; school review required", "CLASS_ATTENDANCE_REVIEW");
            const approval = await signed(m2, {
              action: "managed_mobile",
              request: { ...request, marks, action: "mobile_class_validate" },
              lease: { schoolId: m2.schoolId, expiresAt: lease(m2).expiresAt }
            });
            const a = approval.classAdmission;
            if (approval.classAdmissionDenied || !a || a.version !== 1 || a.schoolId !== b2.schoolId || a.actorPersonId !== permit.personId || a.actorDocumentId !== permit.documentId || a.operationId !== operationId || a.classId !== request.classId || a.day !== request.day || a.submissionHash !== submissionHash || a.rosterHash !== request.rosterHash || !Array.isArray(a.roster) || a.roster.length !== marks.length || !Array.isArray(a.marks) || hash(JSON.stringify(a.marks)) !== submissionHash || !Number.isSafeInteger(a.approvedAt) || a.approvedAt > now() + 12e4 || now() - a.approvedAt > 12e4)
              fail2(409, "Class permission, roster, check-in, GPS or schedule needs school review", "CLASS_ATTENDANCE_REVIEW");
            const original = JSON.stringify({
              action: "mobile_class_commit",
              role: "teacher",
              personId: permit.personId,
              documentId: permit.documentId,
              classAdmission: a,
              clientCapturedAt: a.capturedAt
            });
            if (Buffer.byteLength(original) > 175e3) fail2(413, "Class attendance exceeds verified payload size; original capture retained", "CLASS_ATTENDANCE_REVIEW");
            const result2 = await edgeQueue(b2.schoolId).enqueue({
              schoolId: b2.schoolId,
              role: "teacher",
              personId: "class:" + a.classId,
              day: a.day,
              mode: "class",
              classAdmission: { ...a, rosterCount: marks.length },
              payload: protect(original, encryptionKey)
            });
            void notifyChanged(b2.schoolId, operationId, false).catch(() => {
            });
            return { success: true, schoolId: b2.schoolId, projectId: b2.schoolId, syncProtocol: 2, ...result2, cloudflareAccepted: true, driveState: "pending", ...cardContext };
          }
          if (b2.request.action === "mobile_mark_attendance" && b2.request.attendancePermit) {
            const permit = verifyAttendance(b2.schoolId, b2.request);
            if (cardReaderEnforced) cardReader.verifyCapture({ schoolId: b2.schoolId, request: b2.request });
            const captured = b2.request.clientCapturedAt;
            if (captured !== void 0 && (!Number.isSafeInteger(captured) || captured <= 0 || captured > now() + 12e4 || new Date(captured + 198e5).toISOString().slice(0, 10) !== permit.day)) fail2(409, "Attendance capture date needs school review; original data retained.", "ATTENDANCE_CAPTURE_REVIEW");
            const result2 = await (edgeEnabled(b2.schoolId) ? edgeQueue(b2.schoolId) : queue).enqueue({ schoolId: b2.schoolId, role: permit.role, personId: permit.personId, day: permit.day, mode: b2.request.mode === "exit" ? "exit" : "entry", payload: protect(JSON.stringify({ ...b2.request, personId: permit.personId, documentId: permit.documentId, attendancePermit: void 0 }), encryptionKey) });
            if (!edgeEnabled(b2.schoolId)) attendanceWake();
            return { success: true, schoolId: b2.schoolId, projectId: b2.schoolId, syncProtocol: 2, ...result2, ...!cardReaderEnforced && edgeEnabled(b2.schoolId) ? { cloudflareLane: cloudflareSync.grant(permit) } : {}, ...cardContext };
          }
          const body = { action: "managed_mobile", request: b2.request, lease: { schoolId: m2.schoolId, expiresAt: lease(m2).expiresAt } };
          const noticeMigrationState = liveSync.enabled(b2.schoolId) ? await liveMigration.state(b2.schoolId, "school_notices") : "legacy";
          const liveNotices = noticeMigrationState === "active";
          const driveNotices = liveSync.enabled(b2.schoolId) && await liveMigration.rolledBack(b2.schoolId, "school_notices");
          let result = edgeEnabled(b2.schoolId) && b2.request.action === "mobile_notice" ? await signed(m2, { ...body, request: { ...b2.request, action: "mobile_session_verify" } }) : b2.request.action === "mobile_dashboard" && b2.request.afterSignal !== true ? await readView(m2.schoolId, body, () => signed(m2, body), true) : await signed(m2, body);
          if (b2.request.action === "mobile_class_roster" && result.classAttendance && edgeEnabled(b2.schoolId)) {
            const info = result.classAttendance;
            if (/^(?:[1-9]|1[0-2])$/.test(info.classId || "") && /^\d{4}-\d{2}-\d{2}$/.test(info.day || "")) {
              const id = hash(JSON.stringify([b2.schoolId, "teacher", "class:" + info.classId, info.day, "class"]));
              const found = await attendanceRow(b2.schoolId, id);
              if (found.exists) {
                const row = found.data();
                if (row.schoolId !== b2.schoolId || row.classId !== info.classId || row.day !== info.day || row.mode !== "class") fail2(409, "Class receipt needs review", "CLASS_ATTENDANCE_REVIEW");
                result = { ...result, classAttendance: { ...info, submissionState: row.state } };
              }
            }
          }
          if (edgeEnabled(b2.schoolId) && ["mobile_dashboard", "mobile_notice"].includes(b2.request.action)) {
            if (noticeMigrationState === "rolling_back") fail2(503, "Verified rollback pending; notices retained", "LIVE_ROLLBACK_PENDING");
            const state2 = liveNotices ? await (async () => {
              const view = await liveGateway.records(b2.schoolId, { operation: "read", collection: "school_notices", syncProtocol: 2, liveProtocol: 1 }, (record) => signedRequest(m2, record));
              return { records: view.records, revision: view.collectionRevision };
            })() : driveNotices ? await (async () => {
              const view = await signedRequest(m2, { action: "managed_records", operation: "read", collection: "school_notices", syncProtocol: 2 });
              if (view.syncProtocol !== 2 || !view.records || typeof view.collectionRevision !== "string") fail2(503, "School notices verification pending", "LIVE_ROLLBACK_UNVERIFIED");
              return { records: view.records, revision: view.collectionRevision };
            })() : await cloudflareSync.notices(b2.schoolId, () => noticeBaseline(b2.schoolId));
            if (b2.request.action === "mobile_notice") {
              const record = state2.records[b2.request.noticeId];
              if (!record || record._syncDeleted) fail2(404, "School notice unavailable");
              result = { ...result, notice: record };
            } else {
              const rows = Object.entries(state2.records).filter(([, r]) => !r._syncDeleted).map(([id, r]) => ({ ...r, id, _noticeRevision: r._syncRevision })).sort((a, b3) => Number(b3.timestamp || b3.createdAt || 0) - Number(a.timestamp || a.createdAt || 0)).slice(0, 100);
              result = { ...result, unchanged: false, notices: rows, revisions: { ...result.revisions, notices: state2.revision }, cloudflareNoticesVersion: 1 };
              if (b2.request.mobileRecordDeltaVersion === 1) {
                result.mobileRecordDeltaVersion = 1;
                result.groupRecordDeltas = { ...result.groupRecordDeltas, notices: { ids: rows.map((r) => r.id) } };
                result.notices = rows.map((r) => ({ ...r, _mobileRecordId: r.id, _mobileRecordRevision: hash(JSON.stringify(r)) }));
                delete result.noticesDelta;
                delete result.noticeIds;
              } else {
                result.noticesDelta = true;
                result.noticeIds = rows.map((r) => r.id);
              }
            }
          }
          if (b2.request.action === "mobile_dashboard" && atomicBundleTestSchools.includes(b2.schoolId) && liveSync.enabled(b2.schoolId)) {
            const session = await signed(m2, {
              action: "managed_mobile",
              request: { action: "mobile_session_verify", sessionToken: b2.request.sessionToken },
              lease: { schoolId: m2.schoolId, expiresAt: lease(m2).expiresAt }
            });
            if (session?.success === true && session.schoolId === b2.schoolId && ["student", "teacher"].includes(session.role) && typeof session.personId === "string") {
              result.atomicBundleDiscoveryVersion = 1;
              const bundle = await liveSync.command(b2.schoolId, {
                command: "ownerBundle",
                role: session.role,
                personId: session.personId
              });
              if (bundle?.found === true && bundle.schoolId === b2.schoolId && bundle.bundleProtocol === 1 && bundle.mime === "application/pdf" && /^[a-f0-9]{64}$/.test(bundle.sha256 || "")) {
                result.atomicIdCardBundle = {
                  bundleId: bundle.bundleId,
                  id: bundle.id,
                  sha256: bundle.sha256,
                  noPhoto: bundle.noPhoto === true
                };
                if (bundle.portrait && bundle.noPhoto !== true && typeof bundle.portrait.id === "string" && /^[a-f0-9]{64}$/.test(bundle.portrait.id) && typeof bundle.portrait.sha256 === "string" && /^[a-f0-9]{64}$/.test(bundle.portrait.sha256))
                  result.atomicPortraitBundle = {
                    bundleId: bundle.bundleId,
                    id: bundle.portrait.id,
                    sha256: bundle.portrait.sha256,
                    mime: bundle.portrait.mime,
                    sizeBytes: bundle.portrait.sizeBytes
                  };
              }
            }
          }
          if (b2.request.action === "mobile_mark_attendance") await changeHint(m2.schoolId, "attendance_records");
          if (b2.request.action === "mobile_leave_request") await changeHint(m2.schoolId, "school_settings");
          if (b2.request.action === "mobile_profile_update") {
            invalidate(m2.schoolId);
            await changeHint(m2.schoolId, "students_directory");
          }
          if (b2.request.action === "mobile_notice_create") {
            const notice = result.notice;
            if (!notice || notice.schoolId !== m2.schoolId || notice.kind !== "mobile_notice") fail2(502, "Mobile notice acknowledgement is invalid");
            const recipients = result.recipientPersonIds;
            delete result.recipientPersonIds;
            invalidate(m2.schoolId);
            try {
              await changeHint(m2.schoolId, "school_settings");
              if (notice.audience === "school") await notifyChanged(m2.schoolId, notice.id, true);
              else await notifyMobileNoticeRecipients(m2.schoolId, notice.id, recipients);
            } catch (error) {
              try {
                pushDiagnostics({ event: "managed_mobile_notice_push_failure", code: error?.code || "FCM_UNAVAILABLE" });
              } catch {
              }
            }
          }
          if (["mobile_logout", "mobile_mark_attendance", "mobile_leave_request", "mobile_complaint", "mobile_profile_update", "mobile_notice_create"].includes(b2.request.action)) invalidate(m2.schoolId);
          const verifiedCard = b2.request.action === "mobile_login" ? await cardReader.verifyLogin({ schoolId: b2.schoolId, role: b2.request.role, personId: b2.request.personId, linkToken: b2.request.linkToken, deviceId: b2.request.deviceId, cardIssueId: b2.request.cardIssueId }, result) : cardContext;
          await registerDevice(b2.schoolId, b2.request, result);
          if (result.attendancePolicy) result.attendancePermit = attendancePermit(b2.schoolId, b2.request.sessionToken || result.sessionToken, result.attendancePolicy, e.expiresAt);
          if (result.attendancePolicy) result.attendanceStatus = { version: result.attendancePolicy.scheduleVersion === 1 ? 1 : 0, day: result.attendancePolicy.day, recorded: result.attendancePolicy.recorded === true, verifiedAbsent: result.attendancePolicy.verifiedAbsent === true, checkedOut: result.attendancePolicy.checkedOut === true, ...typeof result.attendancePolicy.open === "boolean" ? { open: result.attendancePolicy.open } : {}, scheduleRole: result.attendancePolicy.scheduleRole ?? null, schedule: result.attendancePolicy.schedule ?? null };
          if (!cardReaderEnforced && edgeEnabled(b2.schoolId) && result.attendancePermit) {
            const permit = JSON.parse(Buffer.from(result.attendancePermit.split(".")[0], "base64url").toString("utf8"));
            result.cloudflareLane = cloudflareSync.grant(permit);
          }
          delete result.attendancePolicy;
          if (result.success === true && b2.request.appearanceProtocol === 1 && ["mobile_login", "mobile_dashboard"].includes(b2.request.action)) {
            try {
              result.publishedAppearance = await cachedRead(mobileAppearanceCache, "published", () => windowsTheme.read());
            } catch {
            }
          }
          return { ...result, ...verifiedCard, policyExpiresAt: Math.min(e.expiresAt, now() + 72 * 36e5) };
        }
        const m = await identity(req, b2.schoolId);
        m.edgeDeliveryVersion = b2.edgeDeliveryVersion === 1 ? 1 : 0;
        const deviceDecision = await deviceAccess.authorize({ req, body: b2, identity: m, entitlement: lease(m) });
        if (deviceDecision.handled) return deviceDecision.result;
        if (action === "managed/mobile-login-codes/list" || action === "managed/mobile-login-codes/reveal") {
          if (!lease(m).allowed || !await schoolOtpReady(m)) fail2(403, "Mobile login codes are unavailable");
          if (action.endsWith("/list")) return { success: true, schoolId: m.schoolId, requests: await mobileLoginOtp.listSchoolCodes(m.schoolId) };
          return { success: true, schoolId: m.schoolId, ...await mobileLoginOtp.revealSchoolCode({
            schoolId: m.schoolId,
            principal: { schoolId: m.schoolId, role: b2.role, personId: b2.personId },
            requestId: b2.requestId
          }) };
        }
        if (action.startsWith("managed/app-lock/otp/")) {
          fail2(400, "Email OTP App Lock recovery has been retired. Update the Windows app.");
        }
        if (action === "managed/app-lock/recovery/verify" || action === "managed/app-lock/recovery/consume") {
          if (!lease(m).allowed) fail2(403, "School licence is inactive");
          return schoolAppLockRecovery(action, b2, m, await deviceAccess.themeDevices(req, m));
        }
        if (action === "managed/admin/security") {
          if (!lease(m).allowed) fail2(403, "School licence is inactive");
          return schoolAdminSecurity.handle(b2, m);
        }
        if (action === "managed/repair-knowledge/pull") {
          if (!lease(m).allowed) fail2(403, "School licence is inactive");
          return { success: true, schoolId: m.schoolId, ...await repairKnowledge.pull(m, b2.observation || {}) };
        }
        if (["managed/support/list", "managed/support/changes", "managed/support/create", "managed/support/createWithScreenshot", "managed/support/thread", "managed/support/reply", "managed/support/resolve", "managed/support/markResolved", "managed/support/attachment", "managed/support/readReceipts"].includes(action)) return createManagedSupport({ db, now, fail: fail2 })(action, b2, m);
        if (action === "managed/session" && deviceEnrollmentEnabled && !deviceManagementEnabled && !deviceAccessEnforced)
          scheduleHint(() => deviceAccess.observeSession(req, b2, m, lease(m)).catch(() => {
          }));
        if (action === "managed/theme/unlock") {
          if (!lease(m).allowed) fail2(403, "School licence is inactive");
          const devices = await deviceAccess.themeDevices(req, m);
          return { success: true, schoolId: m.schoolId, activation: "app-lock-unlock-v2", windowsTheme: await windowsTheme.unlock(m.schoolId, devices.deviceId, devices.devices) };
        }
        if (action === "managed/theme/state") {
          if (!lease(m).allowed) fail2(403, "School licence is inactive");
          const devices = await deviceAccess.themeDevices(req, m);
          return { success: true, schoolId: m.schoolId, windowsTheme: await windowsTheme.schoolState(m.schoolId, devices.deviceId, b2.locked, devices.devices) };
        }
        if (action === "managed/presence") {
          const p = verifiedPresence(b2.presenceToken);
          if (p.schoolId !== m.schoolId || p.uid !== m.uid) fail2(403, "Another school is not accessible");
          await db.doc("platform_schools/" + m.schoolId).set({ lastSeenAt: now() }, { merge: true });
          return { success: true, schoolId: m.schoolId };
        }
        if (action === "managed/session") {
          const access = lease(m);
          let appearance;
          if (b2.appearance === true) {
            appearance = { ...DEFAULT_THEME };
            try {
              appearance = await windowsTheme.readSchool(m.schoolId);
            } catch (_) {
            }
          }
          const registration = await db.doc("school_registration_profiles/" + m.schoolId).get();
          const account = await db.doc("platform_schools/" + m.schoolId).get();
          access.registrationState = registration.exists ? "complete" : account.data()?.registrationState === "new" ? "new" : "unknown";
          const nextSeen = access.allowed ? now() : 0, prevSeen = Number(account.data()?.lastSeenAt || 0);
          if (nextSeen === 0 && prevSeen !== 0 || nextSeen > 0 && Math.abs(nextSeen - prevSeen) >= 45e3) await db.doc("platform_schools/" + m.schoolId).set({ lastSeenAt: nextSeen }, { merge: true });
          const storage = await db.doc("school_storage_private/" + m.schoolId).get();
          return { ...access, ...appearance ? { windowsTheme: appearance } : {}, deviceEnforced: deviceDecision.deviceEnforced === true, ...deviceDecision.deviceManaged === true ? { deviceManaged: true, device: deviceDecision.device } : {}, ...deviceDecision.deviceEnforced === true ? { device: deviceDecision.device, offlineLease: deviceDecision.offlineLease, offlineExpiresAt: deviceDecision.offlineExpiresAt } : {}, presenceToken: presence(m, access), storageReady: storage.exists && storage.data().ready === true, scriptUrl: storage.exists && storage.data().ready === true ? storage.data().url || "" : "", storageMode: storage.exists && storage.data().ready === true ? storage.data().mode || "" : "", googleEmail: storage.exists && storage.data().ready === true ? storage.data().googleEmail || "" : "" };
        }
        if (action === "managed/disconnect") {
          invalidate(m.schoolId);
          await db.doc("platform_schools/" + m.schoolId).set({ lastSeenAt: 0 }, { merge: true });
          return { success: true };
        }
        if (action === "managed/notifications/list") {
          const [allSnap, schoolSnap] = await Promise.all([
            db.collection("platform_developer_notifications/all/messages").orderBy("createdAt", "desc").limit(50).get(),
            db.collection("platform_developer_notifications/" + m.schoolId + "/messages").orderBy("createdAt", "desc").limit(50).get()
          ]);
          const items = [...allSnap.docs.map((d) => ({ id: d.id, audience: "all", ...d.data() || {} })), ...schoolSnap.docs.map((d) => ({ id: d.id, audience: m.schoolId, ...d.data() || {} }))].sort((a, b3) => Number(b3.createdAt || 0) - Number(a.createdAt || 0));
          return { success: true, schoolId: m.schoolId, messages: items };
        }
        if (action === "managed/summary") {
          if (!lease(m).allowed || m.entitlement.status !== "trial" && m.entitlement.activated !== true) fail2(403, "School licence is inactive");
          const school = await db.doc("platform_schools/" + m.schoolId).get();
          const cached = school.data() || {};
          if (Number.isSafeInteger(cached.summaryAt) && cached.summaryAt > 0 && cached.summaryAt <= now() && now() - cached.summaryAt < 3e5 && Number.isSafeInteger(cached.studentCount) && cached.studentCount >= 0 && Number.isSafeInteger(cached.driveBytes) && cached.driveBytes >= 0) return { success: true, schoolId: m.schoolId, cached: true, studentCount: cached.studentCount, driveBytes: cached.driveBytes, partial: cached.driveBytesPartial === true, measuredAt: cached.summaryAt };
          const result = await signed(m, { action: "managed_summary" });
          if (!Number.isSafeInteger(result.studentCount) || result.studentCount < 0 || !Number.isSafeInteger(result.driveBytes) || result.driveBytes < 0 || typeof result.partial !== "boolean") fail2(502, "Invalid school storage summary");
          await db.doc("platform_schools/" + m.schoolId).set({ studentCount: result.studentCount, driveBytes: result.driveBytes, driveBytesPartial: result.partial === true, summaryAt: now() }, { merge: true });
          return { success: true, schoolId: m.schoolId, cached: false, studentCount: result.studentCount, driveBytes: result.driveBytes, partial: result.partial === true, measuredAt: now() };
        }
        if (action === "managed/licence/activate") {
          const t = now();
          if (hash(String(b2.key || "").trim().toUpperCase()) !== m.entitlement.licenseHash || !lease(m).allowed) fail2(403, "Licence does not belong to this school or has expired");
          const ref = db.doc("school_entitlements/" + m.schoolId), statusRef = db.doc("platform_license_status/" + m.entitlement.licenseHash);
          await db.runTransaction(async (tx) => {
            const [current, statusSnap] = await Promise.all([tx.get(ref), tx.get(statusRef)]);
            const e = current.data(), s = statusSnap.exists ? statusSnap.data() : null;
            if (!e || e.active !== true || e.blocked === true || e.licenseHash !== m.entitlement.licenseHash || !s || s.revoked !== false || s.schoolId !== m.schoolId || Number(e.expiresAt) <= t || Number(e.startsAt || 0) > t) fail2(403, "School licence changed or access was blocked");
            tx.set(ref, { activated: true, activatedAt: e.activatedAt || t }, { merge: true });
          });
          invalidate(m.schoolId);
          return { ...lease(m), activated: true, status: "licensed" };
        }
        if (!lease(m).allowed || m.entitlement.status !== "trial" && m.entitlement.activated !== true) fail2(403, "Activate the school licence before normal operations");
        if (action.startsWith("managed/id-library/")) return globalIdCards.schoolAction(action.substring("managed/id-library/".length), b2, m);
        if (action === "managed/features") return templatePolicy(m);
        if (action === "managed/features/template-upload") return requireTemplateUpload(m);
        if (action === "managed/mobile/health") {
          const state = await mobileState(m.schoolId), school = state.school, entitlement = state.entitlement;
          if (!school || school.managed !== true || school.deletedAt || !entitlement || !entitlement.active || entitlement.blocked)
            fail2(403, "Unable to connect: school is unavailable");
          const e = { ...entitlement };
          if (e.status !== "trial") {
            const licence = state.licence;
            if (!licence || licence.revoked !== false || licence.schoolId !== m.schoolId) fail2(403, "School licence is inactive");
            const end = licence.expiresAt;
            e.expiresAt = typeof end?.toMillis === "function" ? end.toMillis() : Number(end || 0);
          }
          const mobileIdentity = { schoolId: m.schoolId, entitlement: e }, access = lease(mobileIdentity);
          if (!access.allowed || e.status !== "trial" && e.activated !== true) fail2(403, "School licence is inactive");
          const result = await signedRequest(m, {
            action: "managed_mobile",
            request: { action: "mobile_project_info" },
            lease: { schoolId: m.schoolId, expiresAt: access.expiresAt }
          });
          if (result.success !== true || result.schoolId !== m.schoolId || result.projectId !== m.schoolId || result.mobileProtocol !== 3)
            fail2(502, "Mobile server readiness could not be verified", "MOBILE_HEALTH_UNVERIFIED");
          return { success: true, schoolId: m.schoolId, mobileHealthVersion: 1, mobileReady: true, mobileProtocol: 3, observedAt: now() };
        }
        if (typeof action === "string" && action.startsWith("managed/live/")) {
          if (action === "managed/live/rollout-status") return require_live_sync_rollout_status().rolloutStatus({ schoolId: m.schoolId, enabled: liveSync.enabled(m.schoolId), db, edge: cloudflareSync, readDrive: /* @__PURE__ */ __name((body2) => signedRequest(m, body2), "readDrive") });
          if (!liveSync.enabled(m.schoolId)) fail2(412, "Live sync is not enabled for this school", "LIVE_SYNC_DISABLED");
          if (b2.liveProtocol !== 1) fail2(412, "Live sync protocol negotiation required", "LIVE_PROTOCOL_REQUIRED");
          const operation = action.slice("managed/live/".length);
          if (operation === "uid-status") {
            const result2 = await liveSync.command(m.schoolId, { command: "uidStatus" });
            if (result2?.schoolId !== m.schoolId || result2.uidProtocol !== 1 || !["test_ready", "migration_required", "recovery_required"].includes(result2.state))
              fail2(502, "School UID status could not be verified", "UID_STATUS_UNVERIFIED");
            return { success: true, ...result2 };
          }
          if (operation === "uid-reserve") {
            if (!["students_directory", "teachers_directory", "staff_payroll_directory"].includes(b2.collection) || typeof b2.id !== "string" || !/^[^/]{1,200}$/.test(b2.id) || [".", "..", "__proto__", "constructor", "prototype"].includes(b2.id) || !/^p-[a-f0-9]{32,64}$/.test(b2.generation || ""))
              fail2(400, "Verified person identity required", "UID_OWNER_INVALID");
            await liveMigration.assertCohortAdmission(m.schoolId, "school_config");
            let record;
            if (b2.collection === "staff_payroll_directory") {
              const directory = await personLifecycle.read(m.schoolId, "school_settings", "staff_payroll_directory");
              const matches = Array.isArray(directory?.staff) ? directory.staff.filter((row) => row?.id === b2.id || row?.mobileStableId === b2.generation) : [];
              if (directory?._syncDeleted !== true && matches.length === 1 && matches[0].id === b2.id) {
                const staff = matches[0];
                record = {
                  id: staff.id,
                  mobileStableId: staff.mobileStableId,
                  name: staff.name,
                  role: staff.role,
                  active: staff.active,
                  _syncDeleted: staff._syncDeleted,
                  deleted: staff.deleted
                };
              }
            } else {
              await liveMigration.assertCohortAdmission(m.schoolId, b2.collection);
              const current = await liveSync.read(m.schoolId, b2.collection, b2.id, (record2) => signedRequest(m, record2));
              if (current?.schoolId === m.schoolId && current.liveProtocol === 1 && current.record?.schoolId === m.schoolId && current.record._syncRevision === current.recordRevision)
                record = current.record;
            }
            if (!record || record.mobileStableId !== b2.generation || record._syncDeleted === true || record.deleted === true || record.active === false)
              fail2(409, "Person changed or pending cloud save", "UID_OWNER_CHANGED");
            const result2 = await liveSync.command(m.schoolId, {
              command: "uidReservePerson",
              collection: b2.collection,
              id: b2.id,
              generation: b2.generation,
              record
            });
            if (result2?.schoolId !== m.schoolId || result2.uidProtocol !== 1 || result2.personId !== b2.generation || typeof result2.universalUid !== "string" || result2.reservationId !== "universal_uid_v1_" + b2.generation || !["pending", "verified"].includes(result2.backupState))
              fail2(502, "School UID reservation could not be verified", "UID_RESERVATION_UNVERIFIED");
            if (result2.created === true) await changeHint(m.schoolId, "school_config", result2.reservationId);
            return { success: true, ...result2 };
          }
          if (operation === "settle-test-student-slot-review") {
            if (!atomicBundleTestSchools.includes(m.schoolId)) fail2(412, "Atomic bundle pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            if (!/^[a-f0-9]{64}$/.test(b2.id || "") || !/^[a-f0-9]{64}$/.test(b2.successorId || "") || !/^TEST2-DEMO-\d{6}$/.test(b2.recordId || ""))
              fail2(400, "Exact synthetic student slot receipts required");
            const source = await signedRequest(m, {
              action: "managed_records",
              operation: "read",
              collection: "students_directory",
              id: b2.recordId,
              syncProtocol: 2
            });
            const current = source.records?.[b2.recordId];
            if (source.syncProtocol !== 2 || source.pointRead !== true || current?.schoolId !== m.schoolId || current.syntheticTest !== true || current._syncDeleted === true || !/^p-[a-f0-9]{32,64}$/.test(current.mobileStableId || "") || !/^[A-Za-z0-9_-]{16,100}$/.test(current._syncOperationId || "") || typeof current._syncRevision !== "string" || !current._syncRevision)
              fail2(409, "Signed current synthetic student proof required", "STUDENT_SLOT_SUCCESSOR_UNVERIFIED");
            const result2 = await cloudflareSync.rpc(m.schoolId, "records", {
              command: "settleTestStudentSlotReview",
              id: b2.id,
              successorId: b2.successorId,
              recordId: b2.recordId,
              generation: current.mobileStableId,
              operationId: current._syncOperationId,
              revision: current._syncRevision
            });
            if (result2?.schoolId !== m.schoolId || result2.id !== b2.id || result2.successorId !== b2.successorId || result2.state !== "superseded") fail2(503, "Student slot review settlement unverified");
            return { success: true, ...result2 };
          }
          const requirePayrollBackup = /* @__PURE__ */ __name(async () => {
            const health = await signedRequest(m, { action: "managed_health" });
            if (health?.success !== true || health.schoolId !== m.schoolId || health.storageReady !== true || health.payrollLedgerVersion !== 2 || health.payrollLeaveVersion !== 1 || health.payrollRecoveryBackupVersion !== 1)
              fail2(412, "Deploy the updated school-owner Apps Script before paired salary recovery", "PAYROLL_SCRIPT_UPGRADE_REQUIRED");
          }, "requirePayrollBackup");
          if (operation === "payroll-recovery-preview") {
            if (!atomicBundleTestSchools.includes(m.schoolId)) fail2(412, "Payroll recovery pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            const validOp = /* @__PURE__ */ __name((value) => typeof value === "string" && /^[A-Za-z0-9_-]{16,100}$/.test(value), "validOp");
            if (b2.confirmIsolatedBundleTest !== true || !validOp(b2.bundleId) || !validOp(b2.salaryOperationId) || !validOp(b2.advanceOperationId) || b2.salaryOperationId === b2.advanceOperationId || typeof b2.salaryId !== "string" || !/^[^/]{1,200}$/.test(b2.salaryId) || !/^payroll_advance_[a-f0-9]{64}$/.test(b2.advanceId || "") || !Number.isSafeInteger(b2.amountPaise) || b2.amountPaise <= 0 || typeof b2.eventId !== "string" || !b2.eventId || b2.eventId.length > 200 || typeof b2.reference !== "string" || !b2.reference.trim() || b2.reference.length > 500)
              fail2(400, "Invalid payroll recovery proposal");
            for (const collection of ["teacher_salary", "school_settings"]) await liveMigration.assertActive(m.schoolId, collection);
            await requirePayrollBackup();
            const result2 = await liveSync.payrollRecovery(m.schoolId, {
              command: "payrollRecoveryPreview",
              bundleId: b2.bundleId,
              salaryId: b2.salaryId,
              advanceId: b2.advanceId,
              salaryOperationId: b2.salaryOperationId,
              advanceOperationId: b2.advanceOperationId,
              amountPaise: b2.amountPaise,
              eventId: b2.eventId,
              reference: b2.reference.trim()
            }, (body2) => signedRequest(m, body2));
            if (result2?.schoolId !== m.schoolId || result2.bundleProtocol !== 1 || result2.bundleId !== b2.bundleId || result2.preview !== true || !Array.isArray(result2.operations) || result2.operations.length !== 2 || !result2.operations.every((op, i) => op.collection === ["teacher_salary", "school_settings"][i] && op.id === [b2.salaryId, b2.advanceId][i] && op.operationId === [b2.salaryOperationId, b2.advanceOperationId][i] && op.operation === "write" && op.data?.schoolId === m.schoolId && typeof op.expectedRevision === "string" && op.expectedRevision))
              fail2(502, "Verified payroll proposal unavailable");
            return { success: true, ...result2 };
          }
          if (operation === "payroll-recovery-publish" || operation === "payroll-recovery-receipt") {
            if (!atomicBundleTestSchools.includes(m.schoolId)) fail2(412, "Payroll recovery pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            if (b2.confirmIsolatedBundleTest !== true || !/^[A-Za-z0-9_-]{16,100}$/.test(b2.bundleId || "") || !Array.isArray(b2.operations) || b2.operations.length !== 2 || JSON.stringify(b2).length > 256e3 || b2.media !== void 0 || b2.mediaManifestHash !== void 0) fail2(400, "Invalid paired payroll request");
            const [salary, advance] = b2.operations;
            if (salary?.collection !== "teacher_salary" || advance?.collection !== "school_settings" || !/^payroll_advance_[a-f0-9]{64}$/.test(advance?.id || "") || b2.operations.some((op) => !op || Object.keys(op).some((k) => !["collection", "id", "operation", "operationId", "expectedRevision", "data"].includes(k)) || op.operation !== "write" || typeof op.id !== "string" || !op.id || op.id.length > 200 || op.id.includes("/") || !/^[A-Za-z0-9_-]{16,100}$/.test(op.operationId || "") || typeof op.expectedRevision !== "string" || !op.expectedRevision || op.expectedRevision.length > 100 || !op.data || typeof op.data !== "object" || Array.isArray(op.data) || op.data.schoolId !== m.schoolId) || salary.operationId === advance.operationId) fail2(400, "Exact same-school payroll recovery snapshots required");
            const operations = b2.operations.map((item) => ({ ...item, data: clean(item.data) }));
            const wire = { bundleId: b2.bundleId, operations };
            const verifiedReceipt = /* @__PURE__ */ __name((result3) => result3?.schoolId === m.schoolId && result3.bundleProtocol === 1 && result3.bundleId === b2.bundleId && result3.cloudState === "committed" && ["pending", "verified"].includes(result3.backupState) && Array.isArray(result3.acknowledgements) && result3.acknowledgements.length === 2 && result3.acknowledgements.every((ack, i) => ack.operationId === operations[i].operationId && typeof ack.recordRevision === "string" && ack.recordRevision.startsWith("live-") && ack.cloudState === "committed"), "verifiedReceipt");
            if (operation === "payroll-recovery-receipt") {
              const result3 = await liveSync.command(m.schoolId, { command: "bundleReceipt", ...wire });
              if (result3?.found === false && result3.schoolId === m.schoolId) return { success: true, schoolId: m.schoolId, bundleProtocol: 1, found: false };
              if (result3?.found !== true || !verifiedReceipt(result3.receipt) || !Array.isArray(result3.backups) || result3.backups.length !== 2 || !result3.backups.every((proof, i) => proof.operationId === operations[i].operationId && proof.collection === operations[i].collection && proof.id === operations[i].id && proof.recordRevision === result3.receipt.acknowledgements[i].recordRevision) || result3.driveVerified !== result3.backups.every((proof) => proof.driveVerified === true))
                fail2(502, "Paired payroll receipt cannot be verified");
              return { success: true, schoolId: m.schoolId, ...result3 };
            }
            const result2 = await liveMigration.live(
              m.schoolId,
              "teacher_salary",
              async () => {
                await requirePayrollBackup();
                return liveSync.payrollRecovery(m.schoolId, { command: "bundleCommit", ...wire }, (body2) => signedRequest(m, body2));
              },
              {
                action: "managed_records",
                operation: "write",
                collection: "teacher_salary",
                id: salary.id,
                operationId: salary.operationId,
                expectedRecordRevision: salary.expectedRevision,
                data: operations[0].data
              },
              ["school_settings"]
            );
            if (!verifiedReceipt(result2)) fail2(502, "Paired payroll acknowledgement cannot be verified");
            return { success: true, schoolId: m.schoolId, ...result2 };
          }
          if (operation === "bundle-media") {
            if (!atomicBundleTestSchools.includes(m.schoolId))
              fail2(412, "Atomic media pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            if (!/^[A-Za-z0-9_-]{16,100}$/.test(b2.bundleId || "") || !["idCard", "photo", "receipt", "marksheet"].includes(b2.kind) || !/^[a-f0-9]{64}$/.test(b2.id || ""))
              fail2(400, "Invalid published atomic media lookup");
            return publishedBundleBytes(m.schoolId, b2.bundleId, b2.kind, b2.id);
          }
          if (operation === "bundle-receipt") {
            if (!atomicBundleTestSchools.includes(m.schoolId))
              fail2(412, "Atomic bundle pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            if (!/^[A-Za-z0-9_-]{16,100}$/.test(b2.bundleId || "") || !/^[a-f0-9]{64}$/.test(b2.mediaManifestHash || "") || !Array.isArray(b2.operations) || ![2, 3].includes(b2.operations.length) || !Array.isArray(b2.media) || b2.media.length < 1 || b2.media.length > 2 || JSON.stringify(b2).length > 256e3)
              fail2(400, "Invalid immutable atomic receipt lookup");
            const result2 = await liveSync.command(m.schoolId, {
              command: "bundleReceipt",
              bundleId: b2.bundleId,
              operations: b2.operations.map((item) => ({ ...item, data: clean(item.data) })),
              media: b2.media,
              mediaManifestHash: b2.mediaManifestHash
            });
            if (result2?.found === false) return {
              success: true,
              schoolId: m.schoolId,
              bundleProtocol: 1,
              found: false
            };
            if (result2?.found !== true || result2.schoolId !== m.schoolId || result2.bundleProtocol !== 1 || result2.receipt?.bundleId !== b2.bundleId || !Array.isArray(result2.backups) || result2.backups.length !== b2.operations.length)
              fail2(502, "Atomic bundle receipt cannot be verified");
            return { success: true, schoolId: m.schoolId, ...result2 };
          }
          if (operation === "bundle-stage") {
            if (!atomicBundleTestSchools.includes(m.schoolId) || !edgeEnabled(m.schoolId))
              fail2(412, "Atomic media pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            const kind = b2.kind, mime = b2.mime;
            const pdfLimits = { idCard: 85 * 1024, receipt: 30 * 1024, marksheet: 150 * 1024 };
            const limit = kind === "photo" ? 40 * 1024 : pdfLimits[kind];
            if (!["idCard", "photo", "receipt", "marksheet"].includes(kind) || !(kind === "photo" ? ["image/jpeg", "image/png", "image/webp"].includes(mime) : mime === "application/pdf") || typeof b2.uploadKey !== "string" || !/^[A-Za-z0-9_-]{1,150}$/.test(b2.uploadKey) || typeof b2.name !== "string" || b2.name.length < 1 || b2.name.length > 200 || /[/\\]/.test(b2.name) || typeof b2.base64 !== "string" || b2.base64.length < 1 || b2.base64.length > 21e4 || !/^[A-Za-z0-9+/]*={0,2}$/.test(b2.base64) || typeof b2.sha256 !== "string" || !/^[a-f0-9]{64}$/.test(b2.sha256) || !Number.isSafeInteger(b2.sizeBytes) || b2.sizeBytes < 1 || b2.sizeBytes > limit)
              fail2(400, "Invalid isolated atomic file stage");
            const bytes = Buffer.from(b2.base64, "base64");
            if (bytes.length !== b2.sizeBytes || bytes.toString("base64") !== b2.base64 || hash(bytes) !== b2.sha256) fail2(409, "Atomic file bytes differ from manifest");
            if (kind !== "photo") {
              if (!b2.name.toLowerCase().endsWith(".pdf") || bytes.length < 16 || bytes.subarray(0, 5).toString("ascii") !== "%PDF-" || !bytes.subarray(Math.max(0, bytes.length - 2048)).toString("latin1").includes("%%EOF"))
                fail2(400, "Invalid TEST school PDF container");
            }
            if (kind === "photo") {
              const suffix = b2.name.toLowerCase();
              const jpeg = mime === "image/jpeg" && /\.(jpg|jpeg)$/.test(suffix) && bytes.length >= 32 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255 && bytes[bytes.length - 2] === 255 && bytes[bytes.length - 1] === 217;
              const png = mime === "image/png" && suffix.endsWith(".png") && bytes.length >= 57 && bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])) && bytes.toString("ascii", 12, 16) === "IHDR" && bytes.readUInt32BE(8) === 13 && bytes.readUInt32BE(16) > 0 && bytes.readUInt32BE(20) > 0 && bytes.readUInt32BE(16) * bytes.readUInt32BE(20) <= 2e7 && bytes.readUInt32BE(bytes.length - 12) === 0 && bytes.toString("ascii", bytes.length - 8, bytes.length - 4) === "IEND";
              const webp = mime === "image/webp" && suffix.endsWith(".webp") && bytes.length >= 20 && bytes.toString("ascii", 0, 4) === "RIFF" && bytes.toString("ascii", 8, 12) === "WEBP" && ["VP8 ", "VP8L", "VP8X"].includes(bytes.toString("ascii", 12, 16)) && bytes.readUInt32LE(4) + 8 === bytes.length;
              if (!jpeg && !png && !webp)
                fail2(400, "Invalid TEST atomic photo container or MIME");
            }
            const provider = await cachedRead(
              uploadCapabilities,
              m.schoolId,
              () => signedRequest(m, { action: "managed_health" }),
              3e5
            );
            if (provider?.success !== true || provider.storageReady !== true || provider.schoolId !== m.schoolId || provider.uploadResumableVersion !== 1)
              fail2(503, "Verified school Drive uploader required", "EDGE_UPLOAD_PROVIDER_UNVERIFIED");
            const upload = await edgeDelivery.wholeFile(m.schoolId, {
              uploadKey: b2.uploadKey,
              name: b2.name,
              mime,
              base64: b2.base64
            });
            if (upload?.success !== true || upload.schoolId !== m.schoolId || upload.cloudflareAccepted !== true)
              fail2(502, "Atomic Cloudflare staging acknowledgement missing");
            const id = hash(JSON.stringify([m.schoolId, b2.uploadKey]));
            const proof = await cloudflareSync.rpc(m.schoolId, "file-" + id, {
              command: "bundleProof",
              id,
              requireDrive: false
            });
            if (proof?.version !== 1 || proof.schoolId !== m.schoolId || proof.id !== id || proof.uploadKey !== b2.uploadKey || proof.sha256 !== b2.sha256 || proof.sizeBytes !== b2.sizeBytes || proof.mime !== mime || proof.staged !== true)
              fail2(502, "Atomic file Durable Object proof unavailable");
            return {
              success: true,
              schoolId: m.schoolId,
              bundleProtocol: 1,
              mediaReady: true,
              cloudflareAccepted: true,
              driveVerified: proof.driveVerified === true,
              media: {
                kind,
                id,
                uploadKey: b2.uploadKey,
                sha256: b2.sha256,
                sizeBytes: b2.sizeBytes,
                mime
              },
              ...proof.driveVerified === true ? { fileId: proof.fileId } : {}
            };
          }
          if (operation === "bundle-preflight") {
            if (!/^[A-Za-z0-9_-]{16,100}$/.test(String(b2.bundleId || "")) || !Array.isArray(b2.media) || b2.media.length < 1 || b2.media.length > 2 || b2.requireDrive !== void 0 && typeof b2.requireDrive !== "boolean")
              fail2(400, "Invalid atomic media preflight request");
            const proof = await liveSync.command(m.schoolId, {
              command: "bundlePrepare",
              bundleId: b2.bundleId,
              media: b2.media,
              requireDrive: b2.requireDrive === true
            });
            if (proof?.schoolId !== m.schoolId || proof.mediaReady !== true || proof.bundleProtocol !== 1 || !/^[a-f0-9]{64}$/.test(proof.manifestHash || "") || !Array.isArray(proof.proofs) || proof.proofs.length !== b2.media.length || b2.requireDrive === true && (proof.archiveReady !== true || !proof.proofs.every((item) => item.driveVerified === true && /^[A-Za-z0-9_-]{1,200}$/.test(item.fileId || ""))))
              fail2(502, "Atomic media readiness proof unavailable");
            return { success: true, schoolId: m.schoolId, ...proof };
          }
          if (operation === "bundle-publish") {
            if (!atomicBundleTestSchools.includes(m.schoolId))
              fail2(412, "Atomic person bundle pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            if (b2.confirmIsolatedBundleTest !== true || !/^[A-Za-z0-9_-]{16,100}$/.test(b2.bundleId || "") || !/^[a-f0-9]{64}$/.test(b2.mediaManifestHash || "") || !Array.isArray(b2.media) || b2.media.length < 1 || b2.media.length > 2 || !Array.isArray(b2.operations) || ![2, 3].includes(b2.operations.length) || JSON.stringify(b2).length > 256e3)
              fail2(400, "Invalid isolated atomic bundle publish");
            const [first, ...rest] = b2.operations;
            const last = rest[rest.length - 1], type = b2.media[0]?.kind;
            const person = ["students_directory", "teachers_directory"].includes(first?.collection);
            const fee = first?.collection === "fee_payments" && b2.operations.length === 3 && b2.operations[1]?.collection === "fee_ledger" && type === "receipt";
            const exam = ["exam_results", "exam_center_results"].includes(first?.collection) && b2.operations.length === 2 && type === "marksheet";
            if (!last || last.collection !== "documents" || !(person && b2.operations.length === 2 && type === "idCard" || fee || exam))
              fail2(400, "Original school records and PDF bundle do not match");
            const collections = [...new Set(b2.operations.map((op) => op.collection))];
            for (const name of collections) if (await liveMigration.state(m.schoolId, name) !== "active")
              fail2(
                503,
                "Every atomic collection must have verified TEST baseline",
                "LIVE_MIGRATION_NOT_ACTIVE"
              );
            const operations = b2.operations.map((item) => ({ ...item, data: clean(item.data) }));
            const result2 = await liveMigration.live(
              m.schoolId,
              first.collection,
              () => liveSync.command(m.schoolId, {
                command: "bundlePublish",
                bundleId: b2.bundleId,
                operations,
                media: b2.media,
                mediaManifestHash: b2.mediaManifestHash
              }),
              {
                action: "managed_records",
                operation: "write",
                collection: first.collection,
                id: first.id,
                operationId: first.operationId,
                expectedRecordRevision: first.expectedRevision
              }
            );
            if (result2?.schoolId !== m.schoolId || result2.bundleProtocol !== 1 || result2.cloudState !== "committed" || result2.mediaReady !== true || typeof result2.archiveReady !== "boolean" || !Array.isArray(result2.acknowledgements) || result2.acknowledgements.length !== b2.operations.length)
              fail2(502, "Verified atomic bundle receipt unavailable");
            return { success: true, schoolId: m.schoolId, ...result2 };
          }
          if (operation === "reconcile") return reconcileAdmission(m, 25);
          const deliveryDrained = /* @__PURE__ */ __name(async () => {
            const stats = await Promise.all(["records", "notices"].map((lane) => cloudflareSync.rpc(m.schoolId, lane, { command: "stats" })));
            return stats.every((s) => s.pending === 0 && s.needsAttention === 0);
          }, "deliveryDrained");
          if (["prepare-person-bundle", "rollback-person-bundle"].includes(operation)) {
            if (!atomicBundleTestSchools.includes(m.schoolId))
              fail2(412, "Atomic person bundle pilot is disabled", "ATOMIC_BUNDLE_TEST_DISABLED");
            if (b2.confirmIsolatedBundleTest !== true || Object.hasOwn(b2, "collection") || Object.hasOwn(b2, "collections"))
              fail2(400, "Explicit confirmation of the fixed isolated person bundle group required");
            const collections = ["students_directory", "teachers_directory", "documents"];
            await reconcileAdmission(m);
            if (operation === "rollback-person-bundle") {
              const result3 = await liveMigration.rollbackGroup(
                m.schoolId,
                collections,
                (proof) => liveSync.rollback(m.schoolId, proof.collection, (body2) => signedRequest(m, body2), proof.rollbackToken, { readCollection: true })
              );
              return { success: true, ...result3 };
            }
            const result2 = await liveMigration.prepareGroup(
              m.schoolId,
              collections,
              deliveryDrained,
              (collection) => liveSync.prepare(m.schoolId, collection, (body2) => signedRequest(m, body2))
            );
            return { success: true, ...result2 };
          }
          if (operation === "prepare") {
            if (b2.confirmIsolatedMigration !== true) fail2(400, "Explicit isolated migration confirmation required");
            await reconcileAdmission(m);
            const prepared = await liveMigration.prepare(m.schoolId, b2.collection, deliveryDrained, () => liveSync.prepare(m.schoolId, b2.collection, (body2) => signedRequest(m, body2)));
            if (b2.collection === "school_notices") await cloudflareSync.rpc(m.schoolId, "notices", { command: "retireNoticeCache" });
            return { success: true, ...prepared };
          }
          if (operation === "rollback") {
            if (b2.confirmVerifiedRollback !== true) fail2(400, "Explicit verified rollback request required");
            await reconcileAdmission(m);
            return { success: true, ...await liveMigration.rollback(m.schoolId, b2.collection, (proof) => liveSync.rollback(m.schoolId, b2.collection, (body2) => signedRequest(m, body2), proof.rollbackToken)) };
          }
          if (operation === "grant") {
            await liveMigration.assertCohortAdmission(m.schoolId);
            return { success: true, ...cloudflareSync.liveGrant({ schoolId: m.schoolId, uid: m.uid }) };
          }
          const allowed = /* @__PURE__ */ new Set(["commit", "read", "head", "changes", "snapshot", "received", "stats", "operationReceipt", "backupHistory", "backupHourly"]);
          if (operation === "operationReceipt" && !/^[A-Za-z0-9_-]{16,100}$/.test(b2.operationId || "")) fail2(400, "Invalid live operation identity");
          if (!allowed.has(operation)) fail2(400, "Unknown live sync operation");
          const body = { command: operation, ...Object.fromEntries(["collection", "id", "operation", "operationId", "expectedRevision", "data", "after", "at", "cursor", "createIntent", "cachedBaseline"].filter((k) => b2[k] !== void 0).map((k) => [k, ["data", "cachedBaseline"].includes(k) ? clean(b2[k]) : b2[k]])), ...operation === "received" ? { device: hash(m.schoolId + "\n" + m.uid + "\n" + String(b2.deviceId || "")) } : {} };
          if (operation === "received" && !/^[A-Za-z0-9_-]{16,100}$/.test(b2.deviceId || "")) fail2(400, "Persistent device identity required");
          if (["read", "snapshot", "changes", "head"].includes(operation))
            await liveMigration.assertCohortAdmission(
              m.schoolId,
              ["read", "snapshot"].includes(operation) ? body.collection : void 0
            );
          const drive = /* @__PURE__ */ __name((record) => signedRequest(m, record), "drive");
          const result = operation === "read" ? await liveSync.read(m.schoolId, body.collection, body.id, drive) : operation === "commit" ? await liveMigration.live(m.schoolId, body.collection, () => liveSync.commit(m.schoolId, body, drive), body) : ["changes", "snapshot"].includes(operation) ? await liveSync.replay(m.schoolId, body, drive) : await liveSync.command(m.schoolId, body);
          return { success: true, schoolId: m.schoolId, ...result };
        }
        if (action === "managed/profile") {
          const ref = db.doc("school_registration_profiles/" + m.schoolId);
          if (b2.operation === "initialize") {
            const name = String(b2.schoolName || "").trim(), principal = String(b2.principalName || "").trim(), contact = String(b2.schoolContactNo || "").trim();
            if (contact && !/^\+?[0-9][0-9 -]{5,18}[0-9]$/.test(contact)) fail2(400, "Valid school contact number required");
            if (name.length < 2 || name.length > 160 || principal.length < 2 || principal.length > 160) fail2(400, "Valid school and principal names required");
            await db.runTransaction(async (tx) => {
              const entitlement = await tx.get(db.doc("school_entitlements/" + m.schoolId)), existing = await tx.get(ref);
              const current = { ...m, entitlement: entitlement.data() || {} };
              if (current.entitlement.active !== true || current.entitlement.blocked === true || !lease(current).allowed || current.entitlement.status !== "trial" && current.entitlement.activated !== true || current.entitlement.licenseHash !== m.entitlement.licenseHash) fail2(403, "School access changed during registration");
              if (!existing.exists) tx.set(ref, { schoolId: m.schoolId, schoolName: name, principalName: principal, ...contact ? { schoolContactNo: contact } : {}, completedAt: now() });
            });
          } else if (b2.operation !== "read") fail2(400, "Invalid school profile operation");
          const profile = await ref.get(), school = await db.doc("platform_schools/" + m.schoolId).get(), storage = await db.doc("school_storage_private/" + m.schoolId).get();
          const data = profile.data();
          if (profile.exists && (data.schoolId !== m.schoolId || typeof data.schoolName !== "string" || data.schoolName.trim().length < 2 || typeof data.principalName !== "string" || data.principalName.trim().length < 2)) fail2(409, "Saved school registration requires recovery");
          let registrationState = profile.exists ? "complete" : school.data()?.registrationState === "new" ? "new" : "unknown";
          let recovered = profile.exists ? { schoolId: m.schoolId, schoolName: data.schoolName, principalName: data.principalName, ...data.schoolContactNo ? { schoolContactNo: data.schoolContactNo } : {} } : null;
          if (registrationState === "unknown") {
            const account = school.data(), owned = await db.doc("schools/" + m.schoolId).get(), details = owned.data();
            if (account?.managed === true && account.authUid === m.uid && account.schoolId === m.schoolId && details?.schoolId === m.schoolId && details.ownerUid === m.uid && typeof account.name === "string" && account.name.trim().length >= 2 && typeof details.schoolName === "string" && account.name.trim() === details.schoolName.trim()) {
              registrationState = "recovery";
              recovered = { schoolId: m.schoolId, schoolName: account.name.trim(), principalName: "" };
            }
          }
          return { success: true, schoolId: m.schoolId, registrationState, profile: recovered, storageReady: storage.exists && storage.data().ready === true };
        }
        if (action === "managed/storage/connect") {
          uploadCapabilities.delete(m.schoolId);
          invalidate(m.schoolId);
          const url = scriptUrl(b2.scriptUrl), ref = db.doc("school_storage_private/" + m.schoolId), old = await ref.get();
          if (old.exists && old.data().ready === true) {
            if (old.data().url !== url) {
              if (b2.replace !== true || b2.expectedScriptUrl !== old.data().url) fail2(409, "Existing storage retained. Confirm the current school Drive connection before replacement");
            } else {
              const health = await signed(m, { action: "managed_health" });
              if (health.storageReady !== true) fail2(502, "School Drive verification failed");
              return { success: true, schoolId: m.schoolId, storageReady: true, scriptUrl: url, googleEmail: health.googleEmail || "" };
            }
          }
          for (const [k, v] of pairingTickets) if (v.expiresAt <= now()) pairingTickets.delete(k);
          if (pairingTickets.size >= 100) fail2(429, "Retry storage connection shortly");
          const ticket = randomBytes2(32).toString("hex"), ticketHash = hash(ticket), entry = { schoolId: m.schoolId, req, expiresAt: now() + 12e4, used: false };
          pairingTickets.set(ticketHash, entry);
          try {
            const result = await scriptRequest(url, { action: "managed_connect", schoolId: m.schoolId, ticket });
            if (!entry.used || result.success !== true || result.schoolId !== m.schoolId || result.storageReady !== true || !/^[a-f0-9]{64}$/.test(result.connectionSecret || "")) fail2(409, "Update and prepare the managed Apps Script for this School ID");
            const secret = result.connectionSecret, timestamp = now(), nonce = randomBytes2(24).toString("hex"), payload = JSON.stringify({ action: "managed_health" }), signature = createHmac("sha256", secret).update(m.schoolId + "\n" + timestamp + "\n" + nonce + "\n" + payload).digest("hex");
            const health = await scriptRequest(url, { schoolId: m.schoolId, timestamp, nonce, payload, signature });
            if (health.success !== true || health.schoolId !== m.schoolId || health.storageReady !== true) fail2(409, "Script is not prepared for this school");
            const fresh = await identity(req, m.schoolId);
            if (!lease(fresh).allowed || fresh.entitlement.status !== "trial" && fresh.entitlement.activated !== true) fail2(403, "School licence is inactive");
            await db.runTransaction(async (tx) => {
              const current = await tx.get(ref);
              const empty = /* @__PURE__ */ __name((s) => s.exists && s.data().ready !== true && !s.data().url && !s.data().secret && !s.data().refreshToken && (s.data().previousConnections === void 0 || Array.isArray(s.data().previousConnections) && s.data().previousConnections.length === 0), "empty");
              const disconnected = /* @__PURE__ */ __name((s) => s.exists && s.data().ready !== true && !s.data().url && !s.data().secret && !s.data().refreshToken, "disconnected");
              const firstPairing = empty(old) && empty(current);
              const canPairDisconnected = disconnected(old) && disconnected(current);
              if (current.exists && !firstPairing && !canPairDisconnected && (!old.exists || b2.replace !== true || b2.expectedScriptUrl !== current.data().url)) fail2(409, "Existing storage retained. Confirm the current school Drive connection before replacement");
              const archivePrevious = current.exists && !firstPairing && !!current.data().url && !!current.data().secret;
              tx.set(ref, { url, secret: protect(secret, encryptionKey), ready: true, ...archivePrevious ? { previousConnections: [...current.data().previousConnections || [], { url: current.data().url, secret: current.data().secret, at: now() }] } : {} }, { merge: true });
            });
            invalidate(m.schoolId);
            await db.doc("platform_schools/" + m.schoolId).set({ storageReady: true, storageCheckedAt: now() }, { merge: true });
            await db.collection("platform_audit").add({ action, schoolId: m.schoolId, actor: m.uid, at: now() });
            return { success: true, schoolId: m.schoolId, storageReady: true, scriptUrl: url, googleEmail: health.googleEmail || "" };
          } finally {
            pairingTickets.delete(ticketHash);
          }
        }
        if (action === "managed/storage/connect-oauth") {
          uploadCapabilities.delete(m.schoolId);
          invalidate(m.schoolId);
          const refreshToken = typeof b2.refreshToken === "string" ? b2.refreshToken.trim() : "";
          const accessToken = typeof b2.accessToken === "string" ? b2.accessToken.trim() : "";
          if (!refreshToken || refreshToken.length < 10) fail2(400, "Valid Google Drive offline refresh token is required");
          const connected = await oauthDriveStorage.connectOAuth({ schoolId: m.schoolId, refreshToken, accessToken, expectedEmail: b2.googleEmail || "" });
          const fresh = await identity(req, m.schoolId);
          if (!lease(fresh).allowed || fresh.entitlement.status !== "trial" && fresh.entitlement.activated !== true) fail2(403, "School licence is inactive");
          const ref = db.doc("school_storage_private/" + m.schoolId), old = await ref.get();
          await db.runTransaction(async (tx) => {
            const current = await tx.get(ref);
            const empty = /* @__PURE__ */ __name((s) => s.exists && s.data().ready !== true && !s.data().url && !s.data().secret && !s.data().refreshToken && (s.data().previousConnections === void 0 || Array.isArray(s.data().previousConnections) && s.data().previousConnections.length === 0), "empty");
            const disconnected = /* @__PURE__ */ __name((s) => s.exists && s.data().ready !== true && !s.data().url && !s.data().secret && !s.data().refreshToken, "disconnected");
            const firstPairing = empty(old) && empty(current);
            const canPairDisconnected = disconnected(old) && disconnected(current);
            const hasPrior = current.exists && (current.data().url && current.data().secret || current.data().mode === "oauth_drive" && current.data().refreshToken);
            if (current.exists && !firstPairing && !canPairDisconnected && b2.replace !== true) fail2(409, "Existing storage retained. Confirm the current school Drive connection before replacement");
            const prev = hasPrior ? [...current.data().previousConnections || [], { ...current.data().url ? { url: current.data().url, secret: current.data().secret } : {}, ...current.data().refreshToken ? { mode: current.data().mode || "oauth_drive", refreshToken: current.data().refreshToken, rootFolderId: current.data().rootFolderId || "", googleEmail: current.data().googleEmail || "" } : {}, at: now() }] : current.data()?.previousConnections || [];
            tx.set(ref, { mode: "oauth_drive", url: "", secret: null, refreshToken: protect(refreshToken, encryptionKey), rootFolderId: connected.rootFolderId, googleEmail: connected.googleEmail, ready: true, previousConnections: prev }, { merge: true });
          });
          invalidate(m.schoolId);
          await db.doc("platform_schools/" + m.schoolId).set({ storageReady: true, storageCheckedAt: now() }, { merge: true });
          await db.collection("platform_audit").add({ action, schoolId: m.schoolId, actor: m.uid, at: now() });
          return { success: true, schoolId: m.schoolId, storageReady: true, mode: "oauth_drive", rootFolderId: connected.rootFolderId, googleEmail: connected.googleEmail, scriptUrl: "" };
        }
        if (action === "managed/storage/disconnect") {
          uploadCapabilities.delete(m.schoolId);
          invalidate(m.schoolId);
          const ref = db.doc("school_storage_private/" + m.schoolId);
          await db.runTransaction(async (tx) => {
            const old = await tx.get(ref);
            const hasPrior = old.exists && (old.data().url && old.data().secret || old.data().mode === "oauth_drive" && old.data().refreshToken);
            const prev = hasPrior ? [...old.data().previousConnections || [], { ...old.data().url ? { url: old.data().url, secret: old.data().secret } : {}, ...old.data().refreshToken ? { mode: old.data().mode || "oauth_drive", refreshToken: old.data().refreshToken, rootFolderId: old.data().rootFolderId || "", googleEmail: old.data().googleEmail || "" } : {}, at: now() }] : old.data()?.previousConnections || [];
            tx.set(ref, { ready: false, mode: "", url: "", secret: null, refreshToken: null, rootFolderId: "", googleEmail: "", disconnectedAt: now(), previousConnections: prev }, { merge: true });
          });
          invalidate(m.schoolId);
          await db.doc("platform_schools/" + m.schoolId).set({ storageReady: false, storageCheckedAt: now() }, { merge: true });
          await db.collection("platform_audit").add({ action, schoolId: m.schoolId, actor: m.uid, at: now() });
          return { success: true, schoolId: m.schoolId, storageReady: false };
        }
        if (action === "managed/sync/status") {
          if (b2.report !== void 0) {
            const r = b2.report;
            if (!r || typeof r !== "object" || Array.isArray(r) || Object.keys(r).some((k) => !["pending", "needsAttention", "verifiedReceiptCount", "lastCloudAckMillis", "appVersion", "conflictCount", "documentPending", "lastReconciliationMillis", "lastLocalBackupMillis", "mediaPending", "mediaInventoryState", "lastClientSyncMillis", "cloudflareOwnedPendingDrive", "lastCloudflareHandoffMicros"].includes(k)) || !["pending", "needsAttention", "verifiedReceiptCount", "lastCloudAckMillis"].every((k) => Number.isSafeInteger(r[k]) && r[k] >= 0) || r.needsAttention > r.pending || r.pending > 1e5 || r.verifiedReceiptCount > 1e7 || r.lastCloudAckMillis > now() + 3e5) fail2(400, "Invalid aggregate Windows sync report");
            if (r.appVersion !== void 0 && (typeof r.appVersion !== "string" || !/^[A-Za-z0-9._+-]{1,80}$/.test(r.appVersion)) || ["conflictCount", "documentPending", "lastReconciliationMillis", "lastLocalBackupMillis", "mediaPending", "lastClientSyncMillis"].some((k) => r[k] !== void 0 && (!Number.isSafeInteger(r[k]) || r[k] < 0)) || r.conflictCount !== void 0 && r.conflictCount > r.needsAttention || r.documentPending !== void 0 && r.documentPending > r.pending || ["lastReconciliationMillis", "lastLocalBackupMillis", "lastClientSyncMillis"].some((k) => r[k] !== void 0 && r[k] > now() + 3e5)) fail2(400, "Invalid aggregate Windows sync evidence");
            if (r.mediaPending !== void 0 && (r.mediaPending > 1e5 || !["PARTIAL", "VERIFIED"].includes(r.mediaInventoryState)) || r.mediaInventoryState !== void 0 && !["UNKNOWN", "PARTIAL", "VERIFIED"].includes(r.mediaInventoryState)) fail2(400, "Invalid measured media evidence");
            if (r.cloudflareOwnedPendingDrive !== void 0 && (!Number.isSafeInteger(r.cloudflareOwnedPendingDrive) || r.cloudflareOwnedPendingDrive < 0 || r.cloudflareOwnedPendingDrive > 1e5) || r.lastCloudflareHandoffMicros !== void 0 && (!Number.isSafeInteger(r.lastCloudflareHandoffMicros) || r.lastCloudflareHandoffMicros < 0 || r.lastCloudflareHandoffMicros > 864e8)) fail2(400, "Invalid Cloudflare handoff evidence");
            const row2 = await db.doc("platform_schools/" + m.schoolId).get(), previous = row2.data()?.syncWindowsReport;
            if (!previous || now() - previous.receivedAt >= 3e5) await db.doc("platform_schools/" + m.schoolId).update({ syncWindowsReport: { version: 1, receivedAt: now(), source: "latest_windows_client_report", ...r } });
          }
          const row = await db.doc("platform_schools/" + m.schoolId).get(), data = row.data() || {};
          return { success: true, schoolId: m.schoolId, serverEvidence: data.syncServerEvidence || null, latestWindowsReport: data.syncWindowsReport || null, measuredAt: now() };
        }
        if (action === "managed/events") {
          if (!lease(m).allowed) fail2(403, "School licence is inactive");
          await deliveryBudget(syncDelivery.recover(m.schoolId, async (ticket) => {
            const response = await signed(m, { action: "managed_records", operation: "read", collection: ticket.collection, id: ticket.id, syncProtocol: 2 });
            const record = response.records?.[ticket.id];
            return response.schoolId === m.schoolId && response.syncProtocol === 2 && record?.schoolId === m.schoolId && record._syncOperationId === ticket.operationId && typeof record._syncRevision === "string" && !!record._syncRevision;
          })).catch(() => {
          });
          if (b2.changeFeedReplayVersion !== void 0 && b2.changeFeedReplayVersion !== 1) fail2(400, "Unsupported change replay version");
          const event = await changeFeed.wait(m.schoolId, b2.cursor, { replayVersion: b2.changeFeedReplayVersion || 0 });
          const fresh = await identity(req, m.schoolId);
          if (!lease(fresh).allowed || fresh.entitlement.status !== "trial" && fresh.entitlement.activated !== true) fail2(403, "School licence is inactive");
          await deviceAccess.authorize({ req, body: b2, identity: fresh, entitlement: lease(fresh) });
          return { success: true, schoolId: m.schoolId, changeFeedVersion: 1, ...event };
        }
        if (action === "managed/cloudflare/retry-delete") {
          if (!edgeEnabled(m.schoolId)) fail2(503, "Cloudflare delivery is not enabled", "EDGE_DELIVERY_DISABLED");
          const access = lease(m);
          if (!access.allowed || access.status !== "trial" && !access.activated) fail2(403, "School licence is inactive");
          if (b2.lane !== "records" || typeof b2.id !== "string" || !/^[a-f0-9]{64}$/.test(b2.id) || typeof b2.operationId !== "string" || !/^[A-Za-z0-9_-]{16,100}$/.test(b2.operationId) || typeof b2.recordId !== "string" || !/^[-A-Za-z0-9_]{1,200}$/.test(b2.recordId) || typeof b2.expectedRecordRevision !== "string" || !b2.expectedRecordRevision || b2.expectedRecordRevision.length > 100 || typeof b2.deletedStudentGeneration !== "string" || !/^p-[a-f0-9]{32,64}$/.test(b2.deletedStudentGeneration) || typeof b2.credentialFingerprint !== "string" || !/^[a-f0-9]{64}$/.test(b2.credentialFingerprint))
            fail2(400, "Invalid original Delete Everywhere review identity", "DELETE_REVIEW_INVALID");
          if (firebaseCredentialFingerprint !== null && b2.credentialFingerprint !== firebaseCredentialFingerprint)
            fail2(409, "Runtime Firebase identity changed", "DELETE_REVIEW_CREDENTIAL_MISMATCH");
          if (b2.diagnoseOnly === true) {
            const review = await cloudflareSync.rpc(m.schoolId, "records", {
              command: "diagnoseDeleteReview",
              id: b2.id,
              operationId: b2.operationId,
              recordId: b2.recordId,
              expectedRecordRevision: b2.expectedRecordRevision,
              deletedStudentGeneration: b2.deletedStudentGeneration,
              credentialFingerprint: b2.credentialFingerprint
            });
            if (!review || typeof review.state !== "string" || !Number.isInteger(review.retryCount) || typeof review.immutable !== "boolean")
              fail2(503, "Delete review diagnostic not verified", "DELETE_REVIEW_DIAGNOSTIC_UNVERIFIED");
            return { success: true, schoolId: m.schoolId, reviewDiagnosis: review, diagnosticReadOnly: true };
          }
          const reopened = await cloudflareSync.rpc(m.schoolId, "records", {
            command: "retryDeleteReview",
            id: b2.id,
            operationId: b2.operationId,
            recordId: b2.recordId,
            expectedRecordRevision: b2.expectedRecordRevision,
            deletedStudentGeneration: b2.deletedStudentGeneration,
            credentialFingerprint: b2.credentialFingerprint
          });
          if (reopened?.id !== b2.id || reopened.state !== "retry" || ![1, 2].includes(reopened.response?.reviewRetryCount) || reopened.response?.reviewCredentialFingerprint !== b2.credentialFingerprint)
            fail2(409, "Original Delete Everywhere receipt was not safely reopened", "DELETE_REVIEW_REOPEN_FAILED");
          const drained = await edgeDelivery.drain(m.schoolId, "records", (body) => signedRequest(m, body));
          const receipt = await edgeDelivery.status(m.schoolId, "records", b2.id, (body) => signedRequest(m, body));
          return { success: true, schoolId: m.schoolId, retried: true, processed: drained.processed, ...receipt };
        }
        if (action === "managed/cloudflare/operation") {
          if (!edgeEnabled(m.schoolId)) fail2(503, "Cloudflare delivery is not enabled", "EDGE_DELIVERY_DISABLED");
          const until = Date.now() + Math.min(2e4, Math.max(0, Number(b2.waitMillis) || 0));
          let result;
          do {
            result = await edgeDelivery.status(m.schoolId, b2.lane, b2.id, (record) => signedRequest(m, record));
            if (!result.delivery || Date.now() >= until) break;
            await new Promise((resolve) => setTimeout(resolve, 1e3));
          } while (true);
          return result;
        }
        if (action === "managed/domain/projection") {
          if (!liveSync.enabled(m.schoolId)) fail2(412, "Domain projection is not enabled", "LIVE_SYNC_DISABLED");
          return domainDelivery.projection(m.schoolId, { lane: b2.lane, id: b2.id }, (record) => signedRequest(m, record));
        }
        if (action === "managed/storage/quota") return signed(m, { action: "managed_storage_quota", schoolId: m.schoolId });
        if (action === "managed/storage/check") {
          const liveSyncCollections = [];
          if (liveSync.enabled(m.schoolId)) {
            for (const collection of require_live_sync().COLLECTIONS) if (await liveMigration.state(m.schoolId, collection) === "active") liveSyncCollections.push(collection);
          }
          if (b2.fresh === true) uploadCapabilities.delete(m.schoolId);
          return { ...liveSyncCollections.length ? { brokerLiveSyncVersion: 1, liveSyncCollections } : {}, ...b2.profilePhoto === true ? await signed(m, { action: "managed_health", profilePhoto: true }) : await cachedRead(uploadCapabilities, m.schoolId, () => signed(m, { action: "managed_health" }), 3e5), brokerEdgeDeliveryVersion: allEdge(m.schoolId) ? 1 : 0, brokerPersonDeleteHandoffVersion: allEdge(m.schoolId) ? 1 : 0, brokerSyncHandoffMonitorVersion: 1, brokerDocumentStageVersion: allEdge(m.schoolId) ? 1 : 0, brokerDocumentReplacementStageVersion: allEdge(m.schoolId) ? 1 : 0, brokerPhotoRecordStageVersion: allEdge(m.schoolId) ? 1 : 0, brokerPhotoReceiptVersion: 1, brokerAtomicSmallFilesVersion: cloudflareAtomicSmallFiles === true && allEdge(m.schoolId) ? 1 : 0, brokerUploadResumableVersion: 1, brokerSheetIntegrityAuditVersion: 1, brokerRecordSyncVersion: 2, brokerRecordWriteBatchVersion: 1, brokerRecordDeltaRecordsVersion: 1, brokerChangeHeadsVersion: 1, brokerChangeFeedVersion: changeFeed.enabled ? 1 : 0, brokerChangeFeedReplayVersion: changeFeed.enabled ? 1 : 0, brokerDisasterRehearsalVersion: 5, brokerDisasterReadbackVersion: 1 };
        }
        if (action === "managed/cloudflare/auditJournalPage") {
          if (!edgeEnabled(m.schoolId)) return {
            success: true,
            schoolId: m.schoolId,
            enabled: false,
            statusScope: "unavailable"
          };
          const lane = b2.lane, after = b2.after ?? 0, limit = b2.limit ?? 50;
          if (typeof lane !== "string" || !/^(?:records|notices|attendance-[a-f0-9]{2})$/.test(lane) || !Number.isSafeInteger(after) || after < 0 || !Number.isSafeInteger(limit) || limit < 1 || limit > 100)
            fail2(400, "Invalid school owner journal page", "EDGE_AUDIT_PAGE_INVALID");
          const result = await cloudflareSync.rpc(m.schoolId, lane, {
            command: "auditJournalPage",
            after,
            limit
          });
          const source = lane === "records" ? "records" : lane === "notices" ? "legacy-notices" : "legacy-attendance";
          const scope = lane === "records" ? "immutableSpoolOwnerJournal" : "legacyImmutableOwnerJournal";
          const entries = result?.entries;
          let last = after;
          const valid = Array.isArray(entries) && entries.length <= limit && entries.every((entry) => {
            if (!entry || typeof entry !== "object" || !Number.isSafeInteger(entry.sequence) || entry.sequence <= last || typeof entry.id !== "string" || !/^[a-f0-9]{64}$/.test(entry.id) || !["pending", "retry", "processing", "completed", "needsAttention", "staging", "superseded"].includes(entry.state) || typeof entry.driveOwnerReceiptPresent !== "boolean" || !(entry.acceptedAt === null || Number.isSafeInteger(entry.acceptedAt) && entry.acceptedAt > 0) || !(entry.verifiedAt === null || Number.isSafeInteger(entry.verifiedAt) && entry.verifiedAt > 0) || entry.driveOwnerReceiptPresent === true && entry.state !== "completed" || entry.driveOwnerReceiptPresent === false && entry.verifiedAt !== null || entry.verifiedAt !== null && (entry.acceptedAt === null || entry.verifiedAt < entry.acceptedAt))
              return false;
            last = entry.sequence;
            return true;
          });
          if (!result || result.version !== 1 || result.schoolId !== m.schoolId || result.scope !== scope || result.source !== source || result.lane !== lane || result.partial !== true || result.coverage !== "one-owner-journal-only" || !valid || !(result.nextCursor === null || Number.isSafeInteger(result.nextCursor) && entries.length > 0 && result.nextCursor === last))
            fail2(502, "Cloudflare owner audit page unverified", "EDGE_AUDIT_PAGE_UNVERIFIED");
          return {
            success: true,
            schoolId: m.schoolId,
            enabled: true,
            version: 1,
            statusScope: "one-owner-journal-only",
            source,
            lane,
            coverage: "one-owner-journal-only",
            partial: true,
            entries: entries.map((row) => ({
              sequence: row.sequence,
              id: row.id,
              state: row.state,
              acceptedAt: row.acceptedAt,
              driveOwnerReceiptPresent: row.driveOwnerReceiptPresent,
              verifiedAt: row.verifiedAt
            })),
            nextCursor: result.nextCursor
          };
        }
        if (action === "managed/cloudflare/backupHourly") {
          if (!edgeEnabled(m.schoolId)) return {
            success: true,
            schoolId: m.schoolId,
            enabled: false,
            statusScope: "unavailable"
          };
          const report = await cloudflareSync.rpc(m.schoolId, "records", { command: "backupHourly" });
          const safeCount = /* @__PURE__ */ __name((value) => Number.isSafeInteger(value) && value >= 0 && value <= 1e9, "safeCount");
          const fields = [
            "admitted",
            "proofStamped",
            "completedWithoutProofTimestamp",
            "pending",
            "retry",
            "processing",
            "needsAttention"
          ];
          const hourMs = 60 * 60 * 1e3;
          if (!report || report.version !== 1 || report.schoolId !== m.schoolId || report.scope !== "records_spool_only" || report.countUnit !== "original_spool_entries_batches_count_as_one" || !Number.isSafeInteger(report.observedAt) || report.observedAt <= 0 || !Number.isSafeInteger(report.firstHourMillis) || report.firstHourMillis <= 0 || !safeCount(report.unattributed) || !Array.isArray(report.hours) || report.hours.length !== 24 || Math.floor(report.observedAt / hourMs) * hourMs - 23 * hourMs !== report.firstHourMillis || !report.hours.every((h, i) => h && h.hourStartMillis === report.firstHourMillis + i * hourMs && fields.every((k) => safeCount(h[k])) && h.proofStamped + h.completedWithoutProofTimestamp <= h.admitted && h.pending + h.retry + h.processing + h.needsAttention <= h.admitted))
            fail2(502, "Cloudflare hourly record inventory unverified", "EDGE_HOURLY_UNVERIFIED");
          return {
            success: true,
            schoolId: m.schoolId,
            enabled: true,
            statusScope: "records_spool_only",
            countUnit: report.countUnit,
            observedAt: report.observedAt,
            firstHourMillis: report.firstHourMillis,
            hours: report.hours.map((h) => ({
              hourStartMillis: h.hourStartMillis,
              ...Object.fromEntries(fields.map((k) => [k, h[k]]))
            })),
            unattributed: report.unattributed
          };
        }
        if (action === "managed/cloudflare/status") {
          if (!edgeEnabled(m.schoolId)) return { success: true, schoolId: m.schoolId, enabled: false };
          return readView(m.schoolId, { action: "managed/cloudflare/status" }, async () => {
            const [notices, records, delivery] = await Promise.all([
              cloudflareSync.rpc(m.schoolId, "notices", { command: "stats" }),
              cloudflareSync.rpc(m.schoolId, "records", { command: "stats" }),
              cloudflareSync.rpc(m.schoolId, "delivery", { command: "stats" })
            ]);
            const valid = /* @__PURE__ */ __name((item, keys) => item && typeof item === "object" && keys.every((key) => Number.isSafeInteger(item[key]) && item[key] >= 0 && item[key] <= 1e9), "valid");
            if (!valid(notices, ["pending", "needsAttention"]) || !valid(records, ["pending", "needsAttention"]) || !valid(delivery, ["pendingPartitions", "needsAttention"]))
              fail2(502, "Cloudflare queue report unverified", "EDGE_STATUS_UNVERIFIED");
            return {
              success: true,
              schoolId: m.schoolId,
              enabled: true,
              // Files and mobile attendance have separate dynamic lanes; this is NOT
              // proof of a complete all-lane/hourly provider backup inventory.
              statusScope: "records_notices_delivery",
              observedAt: now(),
              notices,
              records: {
                pending: records.pending,
                needsAttention: records.needsAttention,
                ...Number.isSafeInteger(records.due) && records.due >= 0 ? { due: records.due } : {}
              },
              delivery
            };
          });
        }
        if (action === "managed/attendance/classPending") {
          const day = b2.day, classes = b2.classes;
          if (!/^\d{4}-\d{2}-\d{2}$/.test(day || "") || day !== new Date(now() + 198e5).toISOString().slice(0, 10) || !Array.isArray(classes) || classes.length < 1 || classes.length > 4 || classes.some((c) => typeof c !== "string" || !/^(?:[1-9]|1[0-2])$/.test(c)) || new Set(classes).size !== classes.length)
            fail2(400, "Invalid class receipt lookup");
          if (!edgeEnabled(m.schoolId)) return { success: true, schoolId: m.schoolId, day, classes, available: false, rows: [], receipts: [] };
          const results = await Promise.all(classes.map(async (cls) => {
            const op = hash(JSON.stringify([m.schoolId, "teacher", "class:" + cls, day, "class"]));
            const row = await cloudflareSync.attendanceStore(m.schoolId).get(op);
            if (!row) return { classId: cls, state: "notSubmitted", rows: [] };
            if (row.schoolId !== m.schoolId || row.operationId !== op || row.classId !== cls || row.day !== day || row.mode !== "class")
              fail2(502, "Class receipt identity needs review");
            if (row.state === "staging") return { classId: cls, state: "staging", rows: [] };
            if (row.state === "completed" || row.attendancePayloadPurged === true) {
              const proof = row.attendanceOwnerReceipt;
              const verified = row.state === "completed" && row.attendancePayloadPurged === true && proof?.driveVerified === true && proof.schoolId === m.schoolId && proof.operationId === op && proof.mode === "class" && proof.classId === cls && proof.submissionHash === row.submissionHash && proof.rosterCount === row.rosterCount && proof.personId === row.actorPersonId && proof.documentId === row.actorDocumentId && /^[a-f0-9]{64}$/.test(proof.requestHash || "") && /^[a-f0-9]{64}$/.test(proof.payloadHash || "");
              if (!verified) fail2(502, "Class completion proof needs review");
              return { classId: cls, state: "completed", operationId: op, submissionHash: row.submissionHash, rows: [] };
            }
            if (row.schoolId !== m.schoolId || row.operationId !== op || row.classId !== cls || row.day !== day || row.mode !== "class" || !["pending", "retry", "processing", "needsAttention"].includes(row.state))
              fail2(502, "Class receipt identity needs review");
            const request = JSON.parse(unprotect(row.payload, encryptionKey)), a = request.classAdmission;
            if (request.action !== "mobile_class_commit" || !a || a.schoolId !== m.schoolId || a.day !== day || a.operationId !== op || a.classId !== cls || a.actorPersonId !== row.actorPersonId || a.actorDocumentId !== row.actorDocumentId || a.submissionHash !== row.submissionHash || !Array.isArray(a.marks) || !Array.isArray(a.roster) || a.marks.length !== row.rosterCount || a.roster.length !== row.rosterCount || hash(JSON.stringify(a.marks)) !== a.submissionHash || hash(JSON.stringify(a.roster.map((p) => [p.documentId, p.personId]))) !== a.rosterHash)
              fail2(502, "Class original proof mismatch");
            const rows = a.roster.map((p, i) => {
              const mark = a.marks[i];
              if (!Array.isArray(mark) || mark[0] !== p.documentId || mark[1] !== p.personId || !["present", "absent", "leave"].includes(mark[2]))
                fail2(502, "Class original roster mismatch");
              return {
                schoolId: m.schoolId,
                role: "student",
                personId: p.personId,
                documentId: p.documentId,
                name: p.name,
                studentClass: "Class " + cls,
                rollNo: p.rollNo,
                date: day,
                source: "CLASS_TEACHER",
                attendanceStatus: mark[2],
                markedByPersonId: a.actorPersonId,
                markedByDocumentId: a.actorDocumentId,
                markedByName: a.actorName,
                markedByKind: a.kind,
                markedAt: a.capturedAt,
                classOperationId: op,
                classSubmissionHash: a.submissionHash,
                cloudflareState: row.state,
                cloudflareAcceptedAt: row.createdAt
              };
            });
            return { classId: cls, state: row.state, operationId: op, submissionHash: row.submissionHash, rows };
          }));
          return {
            success: true,
            schoolId: m.schoolId,
            day,
            classes,
            available: true,
            rows: results.flatMap((r) => r.rows),
            receipts: results.map(({ rows, ...receipt }) => receipt)
          };
        }
        if (action === "managed/attendance/status") {
          if (!Array.isArray(b2.operationIds) || b2.operationIds.length > 25 || b2.operationIds.some((id) => !/^[a-f0-9]{64}$/.test(id)) || new Set(b2.operationIds).size !== b2.operationIds.length) fail2(400, "Invalid attendance status batch");
          const rows = await Promise.all(b2.operationIds.map((id) => attendanceRow(m.schoolId, id)));
          const operations = rows.map((row, index) => {
            if (row.exists && row.data().schoolId !== m.schoolId) fail2(403, "Another school is not accessible");
            const value = row.data() || {}, operationId = b2.operationIds[index], receipt = value.attendanceOwnerReceipt;
            const verified = value.state === "completed" && value.attendancePayloadPurged === true && receipt?.version === 1 && receipt.schoolId === m.schoolId && receipt.operationId === operationId && receipt.driveVerified === true && /^[a-f0-9]{64}$/.test(receipt.payloadHash || "") && /^[a-f0-9]{64}$/.test(receipt.requestHash || "");
            return { operationId, state: row.exists ? value.state : "unknown", source: row.exists ? row.source : null, createdAt: value.createdAt || null, cloudflareAcceptedAt: row.exists && row.source === "cloudflare" && value.state !== "staging" ? value.createdAt || null : null, completedAt: value.state === "completed" ? value.completedAt : null, driveProofVerified: verified === true, ...value.mode === "class" ? { totalCount: value.rosterCount, verifiedCount: value.verifiedCount || 0 } : {} };
          });
          return { success: true, schoolId: m.schoolId, operations };
        }
        if (action === "managed/integrity/audit") {
          if (!COLLECTIONS.has(b2.collection) || !Number.isSafeInteger(b2.afterRow ?? 2) || (b2.afterRow ?? 2) < 2 || (b2.afterRow ?? 2) > 1e7) fail2(400, "Invalid integrity audit");
          return signed(m, { action: "managed_integrity_audit", collection: b2.collection, afterRow: b2.afterRow ?? 2 });
        }
        if (action === "managed/changes") {
          const collections = b2.collections, known = b2.knownRevisions || {};
          if (!Array.isArray(collections) || collections.length > 22 || new Set(collections).size !== collections.length || collections.some((col) => !COLLECTIONS.has(col)) || !known || typeof known !== "object" || Array.isArray(known) || Object.entries(known).some(([key, value]) => !collections.includes(key) || typeof value !== "string" || value.length > 1e3)) fail2(400, "Invalid delta checkpoint");
          if (b2.headOnly !== void 0 && typeof b2.headOnly !== "boolean") fail2(400, "Invalid delta mode");
          const recordCheckpoints = b2.knownRecordRevisions;
          if (recordCheckpoints !== void 0) {
            if (!recordCheckpoints || typeof recordCheckpoints !== "object" || Array.isArray(recordCheckpoints)) fail2(400, "Invalid record checkpoint");
            let count = 0;
            for (const [col, rows] of Object.entries(recordCheckpoints)) {
              if (!collections.includes(col) || !rows || typeof rows !== "object" || Array.isArray(rows)) fail2(400, "Invalid record checkpoint");
              for (const [id, revision] of Object.entries(rows)) if (++count > 1e5 || !id || id.length > 200 || id.includes("/") || [".", ".."].includes(id) || typeof revision !== "string" || !revision || revision.length > 1e3) fail2(400, "Invalid record checkpoint");
            }
          }
          const body = { action: "managed_delta", collections, knownRevisions: known, ...recordCheckpoints !== void 0 ? { knownRecordRevisions: recordCheckpoints } : {}, ...b2.headOnly === true ? { headOnly: true } : {} };
          const liveCollections = [];
          if (liveSync.enabled(m.schoolId)) for (const collection of collections) {
            if (!require_live_sync().COLLECTIONS.has(collection)) continue;
            const state = await liveMigration.state(m.schoolId, collection);
            if (state === "rolling_back") fail2(503, "Verified rollback pending; checkpoint retained", "LIVE_ROLLBACK_PENDING");
            if (state === "active") liveCollections.push(collection);
          }
          if (liveCollections.length && b2.liveProtocol !== 1) fail2(412, "Live sync protocol negotiation required", "LIVE_PROTOCOL_REQUIRED");
          const cfNotices = edgeEnabled(m.schoolId) && collections.includes("school_notices") && !liveCollections.includes("school_notices") && !(liveSync.enabled(m.schoolId) && await liveMigration.rolledBack(m.schoolId, "school_notices"));
          const excluded = /* @__PURE__ */ new Set([...liveCollections, ...cfNotices ? ["school_notices"] : []]);
          const driveBody = excluded.size ? { ...body, collections: collections.filter((c) => !excluded.has(c)), knownRevisions: Object.fromEntries(Object.entries(known).filter(([k]) => !excluded.has(k))), ...recordCheckpoints ? { knownRecordRevisions: Object.fromEntries(Object.entries(recordCheckpoints).filter(([k]) => !excluded.has(k))) } : {} } : body;
          const provider = driveBody.collections.length ? b2.headOnly === true ? await readView(m.schoolId, driveBody, () => signed(m, driveBody)) : await schoolDeltaSingleflight(m.schoolId, driveBody, () => signed(m, driveBody)) : { success: true, schoolId: m.schoolId, syncProtocol: 2, ...b2.headOnly === true ? { headOnly: true, revisions: {} } : { changes: {} } };
          const result = { ...provider, ...provider.changes ? { changes: { ...provider.changes } } : {}, ...provider.revisions ? { revisions: { ...provider.revisions } } : {} };
          if (cfNotices) {
            const state = await cloudflareSync.notices(m.schoolId, () => noticeBaseline(m.schoolId));
            if (b2.headOnly === true) result.revisions = { ...result.revisions, school_notices: state.revision };
            else {
              const checkpoint = recordCheckpoints?.school_notices;
              const unchanged = known.school_notices === state.revision;
              const records = unchanged ? {} : checkpoint ? Object.fromEntries(Object.entries(state.records).filter(([id, r]) => checkpoint[id] !== r._syncRevision)) : state.records;
              result.changes = { ...result.changes, school_notices: { syncProtocol: 2, collectionRevision: state.revision, records, unchanged, ...checkpoint ? { partialRecords: true } : {} } };
            }
          }
          if (liveCollections.length) {
            const head = await liveSync.command(m.schoolId, { command: "head" });
            for (const collection of liveCollections) {
              const cursor = head.collections?.find((item) => item.collection === collection && item.state === "active")?.cursor;
              if (!Number.isSafeInteger(cursor) || cursor < 0) fail2(503, "Live collection head unverified", "LIVE_HEAD_UNVERIFIED");
              const revision = (await liveGateway.head(m.schoolId, collection, (record) => signedRequest(m, record), head)).collectionRevision;
              if (b2.headOnly === true) {
                result.revisions = { ...result.revisions, [collection]: revision };
                continue;
              }
              const group = await liveGateway.records(m.schoolId, { operation: "read", collection, syncProtocol: 2, liveProtocol: 1, knownRevision: known[collection] }, (record) => signedRequest(m, record));
              const checkpoint = recordCheckpoints?.[collection];
              if (checkpoint) {
                group.records = Object.fromEntries(Object.entries(group.records).filter(([id, row]) => checkpoint[id] !== row._syncRevision));
                group.partialRecords = true;
              }
              result.changes = { ...result.changes, [collection]: group };
            }
          }
          if (b2.headOnly === true) {
            if (result.headOnly !== true || result.syncProtocol !== 2 || !result.revisions || typeof result.revisions !== "object" || Array.isArray(result.revisions) || Object.keys(result.revisions).length !== collections.length || collections.some((col) => typeof result.revisions[col] !== "string" || !result.revisions[col] || result.revisions[col].length > 1e3)) fail2(502, "Invalid school change heads");
            return { success: true, schoolId: m.schoolId, syncProtocol: 2, headOnly: true, revisions: result.revisions };
          }
          if (result.syncProtocol !== 2 || !result.changes || typeof result.changes !== "object" || Object.keys(result.changes).length !== collections.length) fail2(502, "Invalid delta response");
          for (const col of collections) {
            const group = result.changes[col];
            if (!group || group.partialRecords !== void 0 && typeof group.partialRecords !== "boolean" || group.partialRecords === true && (!recordCheckpoints || !Object.prototype.hasOwnProperty.call(recordCheckpoints, col)) || group.syncProtocol !== 2 || typeof group.collectionRevision !== "string" || !group.records || typeof group.records !== "object" || Array.isArray(group.records) || Object.values(group.records).some((row) => !row || row.schoolId !== m.schoolId)) fail2(502, "Foreign or invalid school delta");
          }
          return result;
        }
        if (["managed/student-import/preview", "managed/student-import/commit", "managed/student-import/sheet/setup", "managed/student-import/sheet/read"].includes(action)) {
          if (studentImportEnabled !== true) fail2(503, "Controlled student import is not enabled", "IMPORT_DISABLED");
          let importRows = b2.rows;
          const readSheet = /* @__PURE__ */ __name(async (create = false) => {
            const result = await signed(m, { action: create ? "managed_import_sheet_setup" : "managed_import_sheet_read", ...create ? { confirmCreate: b2.confirmCreate === true } : {} });
            if (result.headerVersion !== 1 || result.source !== "designated-sheet" || typeof result.sheetId !== "string" || result.sheetId.length > 200 || !Array.isArray(result.rows) || result.rows.length > 100 || typeof result.fingerprint !== "string" || result.fingerprint.length > 200) fail2(502, "Unverified designated Import Sheet");
            return result;
          }, "readSheet");
          if (action.endsWith("/sheet/setup")) {
            if (b2.confirmCreate !== true) fail2(400, "Confirm designated Import Sheet creation");
            return readSheet(true);
          }
          if (action.endsWith("/sheet/read")) return readSheet();
          let sourceFingerprint = null, sourceSheetId = null;
          if (b2.source !== void 0 && b2.source !== "designated-sheet") fail2(400, "Invalid import source");
          if (b2.source === "designated-sheet") {
            if (b2.rows !== void 0) fail2(400, "Sheet source cannot accept replacement rows");
            const source = await readSheet();
            importRows = source.rows;
            sourceFingerprint = source.fingerprint;
            sourceSheetId = source.sheetId;
          }
          if (!Array.isArray(importRows) || importRows.length < 1 || importRows.length > 100 || JSON.stringify(importRows).length > 1e5) fail2(400, "Import requires 1\u2013100 bounded rows");
          const rowsHash = canonicalHash(importRows);
          const read = /* @__PURE__ */ __name(async () => {
            const result = await signed(m, { action: "managed_records", collection: "students_directory", operation: "read", syncProtocol: 2 });
            if (result.syncProtocol !== 2 || typeof result.collectionRevision !== "string" || !result.records || typeof result.records !== "object" || Array.isArray(result.records) || Object.keys(result.records).length > 1e5) fail2(502, "Unverified student snapshot");
            for (const [id, r] of Object.entries(result.records)) if (["__proto__", "prototype", "constructor", ".", ".."].includes(id) || !r || r.schoolId !== m.schoolId || typeof r._syncRevision !== "string" || !r._syncRevision || r._syncRevision.length > 100) fail2(409, "Student snapshot needs administrator review");
            return result.records;
          }, "read");
          const records = await read();
          const refFor = /* @__PURE__ */ __name((slot) => db.doc("school_import_preview_private/" + hash(m.schoolId + "/" + slot)), "refFor");
          const relevant = /* @__PURE__ */ __name((r) => Object.fromEntries(Object.entries(r).filter(([k]) => !k.startsWith("_sync"))), "relevant");
          if (action.endsWith("/preview")) {
            let plan2;
            try {
              plan2 = planStudentImport({ schoolId: m.schoolId, rows: importRows, currentRecords: Object.entries(records).map(([studentId, r]) => ({ schoolId: m.schoolId, studentId, name: r.name, class: r.studentClass ?? r.class, section: r.section ?? "", rollNo: r.rollNo, revision: r._syncRevision, deleted: r._syncDeleted === true })) });
            } catch {
              fail2(409, "Student snapshot or import requires review");
            }
            if (!plan2.valid) return { success: true, ...plan2 };
            const operations = plan2.operations.map((op) => {
              const prior = records[op.studentId] || {};
              const data = { ...prior, schoolId: m.schoolId, name: op.record.name, studentClass: op.record.class, section: op.record.section, rollNo: op.record.rollNo };
              if (!records[op.studentId] || Object.hasOwn(prior, "class")) data.class = op.record.class;
              for (const key of Object.keys(data)) if (key.startsWith("_sync")) delete data[key];
              return { ...op, data, operationId: canonicalHash([op.operationId, data]) };
            });
            const planId = canonicalHash([plan2.planId, operations, sourceFingerprint, sourceSheetId]);
            if (Buffer.byteLength(JSON.stringify(operations)) > 5e5) fail2(400, "Import preview exceeds safe storage bound");
            const expiresAt = now() + 18e5, admission2 = db.doc("school_import_admission_private/" + m.schoolId);
            await db.runTransaction(async (tx) => {
              const saved2 = await tx.get(admission2);
              let ledger = { schoolId: m.schoolId, plans: [] };
              try {
                if (saved2.exists) ledger = JSON.parse(unprotect(saved2.data().sealed, encryptionKey));
              } catch {
                fail2(503, "Import admission requires administrator review");
              }
              if (ledger.schoolId !== m.schoolId || !Array.isArray(ledger.plans) || ledger.plans.length > 20) fail2(503, "Import admission requires administrator review");
              const active = ledger.plans.filter((p) => p.expiresAt > now());
              if (active.some((p) => !Number.isInteger(p.slot) || p.slot < 0 || p.slot >= 20) || new Set(active.map((p) => p.slot)).size !== active.length) fail2(503, "Import admission requires administrator review");
              const old = active.find((p) => p.planId === planId), occupied = new Set(active.map((p) => p.slot));
              if (!old && active.length >= 20) fail2(429, "Too many active import previews; wait for expiry");
              const slot = old ? old.slot : Array.from({ length: 20 }, (_, i) => i).find((i) => !occupied.has(i));
              tx.set(admission2, { sealed: protect(JSON.stringify({ schoolId: m.schoolId, plans: [...active.filter((p) => p.planId !== planId), { planId, expiresAt, slot }] }), encryptionKey) });
              tx.set(refFor(slot), { sealed: protect(JSON.stringify({ planId, schoolId: m.schoolId, actor: m.uid, rowsHash, sourceFingerprint, sourceSheetId, expiresAt, operations }), encryptionKey) });
            });
            return { success: true, ...plan2, planId, sourceFingerprint, sourceSheetId, expiresAt, operations: operations.map(({ data, ...op }) => op), requiresAdminCommit: true };
          }
          if (!/^[a-f0-9]{64}$/.test(b2.planId || "")) fail2(400, "Exact preview plan required");
          const admission = await db.doc("school_import_admission_private/" + m.schoolId).get();
          let entry;
          try {
            const ledger = admission.exists ? JSON.parse(unprotect(admission.data().sealed, encryptionKey)) : null;
            if (ledger?.schoolId === m.schoolId && Array.isArray(ledger.plans) && ledger.plans.length <= 20) entry = ledger.plans.find((p) => p.planId === b2.planId && p.expiresAt > now());
          } catch {
            fail2(409, "Import preview verification failed");
          }
          if (!entry || !Number.isInteger(entry.slot) || entry.slot < 0 || entry.slot >= 20) fail2(409, "Import preview changed or expired");
          const saved = await refFor(entry.slot).get();
          let plan;
          try {
            if (saved.exists) plan = JSON.parse(unprotect(saved.data().sealed, encryptionKey));
          } catch {
            fail2(409, "Import preview verification failed");
          }
          if (!saved.exists || plan.planId !== b2.planId || plan.schoolId !== m.schoolId || plan.actor !== m.uid || plan.rowsHash !== rowsHash || plan.sourceFingerprint !== sourceFingerprint || plan.sourceSheetId !== sourceSheetId || plan.expiresAt <= now()) fail2(409, "Import preview changed or expired");
          const outcomes = [];
          for (const op of plan.operations) {
            const current = records[op.studentId];
            if (current?._syncOperationId === op.operationId && canonicalHash(relevant(current)) === canonicalHash(op.data)) {
              outcomes.push({ studentId: op.studentId, operationId: op.operationId, state: "verified", recordRevision: current._syncRevision });
              continue;
            }
            if ((current?._syncRevision ?? null) !== op.expectedRevision) {
              outcomes.push({ studentId: op.studentId, operationId: op.operationId, state: "conflict" });
              break;
            }
            try {
              const fresh = await identity(req, m.schoolId);
              if (!lease(fresh).allowed || fresh.entitlement.status !== "trial" && fresh.entitlement.activated !== true) fail2(403, "School access changed");
              const ack = await signed(fresh, { action: "managed_records", collection: "students_directory", operation: "write", syncProtocol: 2, id: op.studentId, data: op.data, operationId: op.operationId, expectedRecordRevision: op.expectedRevision ?? "" });
              invalidate(m.schoolId);
              if (ack.syncProtocol !== 2 || typeof ack.recordRevision !== "string" || !ack.recordRevision) throw Error("Unverified import ACK");
              const final = (await read())[op.studentId];
              if (!final || final._syncRevision !== ack.recordRevision || final._syncOperationId !== op.operationId || canonicalHash(relevant(final)) !== canonicalHash(op.data)) throw Error("Import readback pending");
              outcomes.push({ studentId: op.studentId, operationId: op.operationId, state: "verified", recordRevision: ack.recordRevision });
            } catch (error) {
              outcomes.push({ studentId: op.studentId, operationId: op.operationId, state: error.status === 409 ? "conflict" : "pending" });
              break;
            }
          }
          return { success: true, schoolId: m.schoolId, planId: b2.planId, atomicBatch: false, outcomes, remaining: plan.operations.length - outcomes.length, verified: outcomes.length === plan.operations.length && outcomes.every((o) => o.state === "verified") };
        }
        if (["managed/card/issue", "managed/card/reissue", "managed/card/revoke", "managed/card/status", "managed/card/verify"].includes(action)) {
          if (cardIssueEnabled !== true) fail2(503, "Card lifecycle is not enabled", "CARD_ISSUE_DISABLED");
          const operation = action.substring("managed/card/".length);
          if (!lease(m).allowed || m.entitlement.status !== "trial" && m.entitlement.activated !== true) fail2(403, "School licence is inactive");
          const readPerson = /* @__PURE__ */ __name(async (school, role, personId) => {
            if (school !== m.schoolId) fail2(403, "Another school is not accessible");
            if (role === "office_staff" || role === "other_staff") {
              const result2 = await signed(m, { action: "managed_records", collection: "school_settings", id: "staff_payroll_directory", operation: "read", syncProtocol: 2 });
              if (!result2 || result2.syncProtocol !== 2 || !result2.records || typeof result2.records !== "object" || Array.isArray(result2.records)) fail2(502, "Verified staff directory required", "CARD_PERSON_UNVERIFIED");
              const directory = result2.records.staff_payroll_directory, rows = Array.isArray(directory?.staff) ? directory.staff : [];
              const matches2 = rows.filter((row) => row && row.mobileStableId === personId && row.active !== false && row.deleted !== true && row._syncDeleted !== true && (role === "office_staff" ? row.role === "Office staff" : ["Other staff", "Driver", "Guard", "Support staff", "Other"].includes(row.role)));
              if (matches2.length !== 1) fail2(409, "Staff card identity requires review");
              return { ...matches2[0], schoolId };
            }
            const collection = role === "student" ? "students_directory" : "teachers_directory";
            const result = await signed(m, { action: "managed_records", collection, operation: "read", syncProtocol: 2 });
            if (!result || result.syncProtocol !== 2 || !result.records || typeof result.records !== "object" || Array.isArray(result.records) || Object.keys(result.records).length > 1e5) fail2(502, "Verified school person inventory required", "CARD_PERSON_UNVERIFIED");
            const direct = result.records[personId];
            if (direct && direct.schoolId === school) return direct;
            const matches = Object.values(result.records).filter((r) => r && r.schoolId === school && r.mobileStableId === personId);
            if (matches.length !== 1) fail2(409, "Card person identity requires review");
            return matches[0];
          }, "readPerson");
          return cardAuthority({ request: { ...b2, operation }, identity: m, readPerson });
        }
        if (action === "managed/records/batch") {
          if (Array.isArray(b2.operations) && b2.operations.some((op) => op?.collection === "school_settings" && String(op.id || "").startsWith("attendance_class_receipt_"))) fail2(403, "Attendance receipt is managed by the delivery owner");
          if (Array.isArray(b2.operations) && b2.operations.some((op) => op?.collection === "school_config" && typeof op.id === "string" && op.id.startsWith("universal_uid_v1_"))) fail2(403, "UID reservations are server-owned", "UID_OWNER_REQUIRED");
          if (!Array.isArray(b2.operations) || b2.operations.length < 1 || b2.operations.length > 10 || JSON.stringify(b2.operations).length > 256e3) fail2(400, "Invalid record batch");
          if (b2.operations.some((op) => ["fee_payments", "fee_ledger"].includes(op?.collection) && op?.data?.feeBillingPolicyVersion === 1))
            fail2(409, "Versioned fee records require the Cloudflare financial validation path", "FEE_CLOUDFLARE_VALIDATION_REQUIRED");
          const seen = /* @__PURE__ */ new Set(), operationIds = /* @__PURE__ */ new Set();
          const operations = b2.operations.map((op) => {
            if (!op || !COLLECTIONS.has(op.collection) || ["students_directory", "teachers_directory", "documents", "backups"].includes(op.collection) || op.operation !== "write" || op.syncProtocol !== 2 || typeof op.id !== "string" || !/^[^/]{1,200}$/.test(op.id) || [".", "..", "__proto__", "prototype", "constructor"].includes(op.id) || !/^[A-Za-z0-9_-]{16,100}$/.test(op.operationId || "") || typeof op.expectedRecordRevision !== "string" || op.expectedRecordRevision.length > 100 || (seen.has(op.collection + "/" + op.id) || operationIds.has(op.operationId))) fail2(400, "Invalid batch operation");
            seen.add(op.collection + "/" + op.id);
            operationIds.add(op.operationId);
            return {
              action: "managed_records",
              operation: "write",
              collection: op.collection,
              id: op.id,
              ...b2.liveProtocol === 1 ? { liveProtocol: 1, createIntent: op.createIntent === true } : {},
              syncProtocol: 2,
              operationId: op.operationId,
              expectedRecordRevision: op.expectedRecordRevision,
              data: { ...clean(op.data), schoolId: m.schoolId }
            };
          });
          for (const op of operations) await guardTemplateManifest(m, op);
          if (liveSync.enabled(m.schoolId)) {
            const states = await Promise.all(operations.map((op) => liveMigration.state(m.schoolId, op.collection)));
            const rolledBackNotices = operations.some((op) => op.collection === "school_notices") && await liveMigration.rolledBack(m.schoolId, "school_notices");
            if (rolledBackNotices || states.some((state) => state === "active" || state === "rolling_back")) {
              if (b2.liveProtocol !== 1) fail2(412, "Live sync protocol negotiation required", "LIVE_PROTOCOL_REQUIRED");
              if (states.some((state) => state === "rolling_back" || state === "preparing")) fail2(503, "Sync migration pending; saved changes retained", "LIVE_MIGRATION_PENDING");
              const acknowledgements = [];
              for (const op of operations) {
                try {
                  acknowledgements.push({ ...await signed(m, op), operationId: op.operationId, success: true });
                } catch (error) {
                  acknowledgements.push({ operationId: op.operationId, success: false, code: error.code === "RECORD_REVISION_CONFLICT" ? "SCRIPT_RECORD_REVISION_CONFLICT" : error.code || "SCRIPT_OPERATION_FAILED" });
                }
              }
              return { success: true, schoolId: m.schoolId, syncProtocol: 2, recordWriteBatchVersion: 1, acknowledgements };
            }
          }
          if (!(allEdge(m.schoolId) && m.edgeDeliveryVersion === 1) && edgeEnabled(m.schoolId) && operations.some((op) => op.collection === "school_notices")) {
            const acknowledgements = [];
            for (const op of operations) {
              try {
                const ack = await signed(m, op);
                acknowledgements.push({ ...ack, operationId: op.operationId, success: true });
              } catch (error) {
                acknowledgements.push({ operationId: op.operationId, success: false, code: error.code === "RECORD_REVISION_CONFLICT" ? "SCRIPT_RECORD_REVISION_CONFLICT" : "SCRIPT_OPERATION_FAILED" });
              }
            }
            return { success: true, schoolId: m.schoolId, syncProtocol: 2, recordWriteBatchVersion: 1, acknowledgements };
          }
          if (allEdge(m.schoolId) && m.edgeDeliveryVersion === 1 && operations.some((op) => op.collection === "school_notices")) fail2(400, "Notice batches use their existing dedicated lane", "EDGE_BATCH_NOTICE_MIX");
          const tickets = [];
          for (const op of operations) tickets.push(await deliveryBudget(syncDelivery.prepare(m.schoolId, op)));
          const result = await signed(m, { action: "managed_records_batch", operations });
          if (result.edgeDeliveryVersion === 1 && result.delivery) return result;
          if (result.syncProtocol !== 2 || result.recordWriteBatchVersion !== 1 || !Array.isArray(result.acknowledgements) || result.acknowledgements.length > operations.length) fail2(502, "Invalid batch acknowledgement");
          const replied = /* @__PURE__ */ new Set();
          for (const ack of result.acknowledgements) {
            const index = operations.findIndex((op) => op.operationId === ack.operationId);
            if (index < 0 || replied.has(ack.operationId) || typeof ack.success !== "boolean" || ack.success && (typeof ack.recordRevision !== "string" || !ack.recordRevision)) fail2(502, "Unverified batch receipt");
            replied.add(ack.operationId);
            if (ack.success) {
              if (tickets[index]) await deliveryBudget(syncDelivery.committed(tickets[index], ack.recordRevision)).catch(() => {
              });
              else await changeHint(m.schoolId, operations[index].collection, operations[index].id);
            } else if (ack.code === "SCRIPT_RECORD_REVISION_CONFLICT" && tickets[index]) await syncDelivery.rejected(tickets[index]).catch(() => {
            });
          }
          invalidate(m.schoolId);
          return result;
        }
        if (action === "managed/records") {
          if (b2.collection === "school_settings" && b2.operation !== "read" && String(b2.id || "").startsWith("attendance_class_receipt_")) fail2(403, "Attendance receipt is managed by the delivery owner");
          if (b2.collection === "school_config" && b2.operation !== "read" && typeof b2.id === "string" && b2.id.startsWith("universal_uid_v1_")) fail2(403, "UID reservations are server-owned", "UID_OWNER_REQUIRED");
          if (!COLLECTIONS.has(b2.collection) || !["read", "write", "delete", "recover"].includes(b2.operation)) fail2(400, "Invalid school collection operation");
          if (b2.operation !== "read" && (!/^[^/]{1,200}$/.test(b2.id || "") || [".", ".."].includes(b2.id))) fail2(400, "Invalid record ID");
          const data = ["write", "recover"].includes(b2.operation) ? { ...clean(b2.data), schoolId: m.schoolId } : void 0;
          if (b2.operation !== "read" && ["fee_payments", "fee_ledger"].includes(b2.collection) && data?.feeBillingPolicyVersion === 1) {
            const feeStates = await Promise.all(["students_directory", "fee_payments", "fee_ledger"].map((collection) => liveMigration.state(m.schoolId, collection)));
            if (!(allEdge(m.schoolId) && liveSync.enabled(m.schoolId) && feeStates.every((state) => state === "active")))
              fail2(503, "Versioned fee writes require active Cloudflare student, payment and ledger baselines; local save retained", "FEE_CLOUDFLARE_VALIDATION_REQUIRED");
          }
          if (b2.expectedRevision !== void 0 && (b2.collection !== "documents" || typeof b2.expectedRevision !== "string" || b2.expectedRevision.length > 100)) fail2(400, "Invalid document version");
          if (b2.syncProtocol !== void 0 && b2.syncProtocol !== 2) fail2(400, "Invalid sync protocol");
          if (b2.syncProtocol === 2 && b2.operation !== "read" && (!/^[A-Za-z0-9_-]{16,100}$/.test(b2.operationId || "") || typeof b2.expectedRecordRevision !== "string" || b2.expectedRecordRevision.length > 100)) fail2(400, "Invalid sync operation");
          if (b2.deletedTeacherGeneration !== void 0 && (b2.collection !== "teachers_directory" || b2.operation !== "delete" || typeof b2.deletedTeacherGeneration !== "string" || !b2.deletedTeacherGeneration || b2.deletedTeacherGeneration.length > 200)) fail2(400, "Invalid teacher deletion generation");
          if (b2.deletedStudentGeneration !== void 0 && (b2.collection !== "students_directory" || b2.operation !== "delete" || typeof b2.deletedStudentGeneration !== "string" || !b2.deletedStudentGeneration || b2.deletedStudentGeneration.length > 200)) fail2(400, "Invalid student deletion generation");
          if (b2.deleteEverywhereVersion !== void 0 && (b2.deleteEverywhereVersion !== 1 || b2.operation !== "delete" || b2.syncProtocol !== 2)) fail2(400, "Invalid delete-everywhere operation");
          if (b2.operation === "read" && b2.collection === "school_settings" && b2.id === "document_templates" && b2.syncProtocol === 2 && b2.liveProtocol === 1 && b2.knownRevision === void 0)
            return readDocumentTemplateSelection(m.schoolId);
          await guardTemplateManifest(m, { ...b2, data });
          const acknowledged = await signed(m, {
            action: "managed_records",
            operation: b2.operation,
            collection: b2.collection,
            ...b2.liveProtocol === 1 ? { liveProtocol: 1, createIntent: b2.createIntent === true, ...b2.cachedBaseline ? { cachedBaseline: clean(b2.cachedBaseline) } : {} } : {},
            ...b2.syncProtocol === 2 ? { syncProtocol: 2, ...b2.operation === "read" ? { knownRevision: typeof b2.knownRevision === "string" ? b2.knownRevision : "" } : { operationId: b2.operationId, expectedRecordRevision: b2.expectedRecordRevision } } : {},
            ...b2.id ? { id: b2.id } : {},
            ...data ? { data } : {},
            ...b2.deletedStudentGeneration !== void 0 ? { deletedStudentGeneration: b2.deletedStudentGeneration } : {},
            ...b2.deletedTeacherGeneration !== void 0 ? { deletedTeacherGeneration: b2.deletedTeacherGeneration } : {},
            ...b2.expectedRevision !== void 0 ? { expectedRevision: b2.expectedRevision } : {},
            ...b2.deleteEverywhereVersion === 1 ? { deleteEverywhereVersion: 1 } : {},
            ...Number.isFinite(b2.expectedUploadedAt) ? { expectedUploadedAt: b2.expectedUploadedAt } : {}
          });
          if (b2.operation !== "read") invalidate(m.schoolId);
          const owner = b2.operation === "write" && (b2.collection === "students_directory" || b2.collection === "teachers_directory") ? { personId: data.mobileStableId || b2.id, role: b2.collection === "students_directory" ? "student" : "teacher" } : b2.operation === "write" && data?.personId ? { personId: data.personId, role: data.ownerRole || data.role || "student" } : void 0;
          if ((b2.syncProtocol === 2 || b2.collection === "documents" && typeof b2.expectedRevision === "string") && acknowledged.syncProtocol === 2 && typeof acknowledged.recordRevision === "string" && b2.operation !== "read" && ["school_notices", "school_config", "school_settings", "school_calendar", "students_directory", "teachers_directory", "teacher_schedules", "attendance_records", "attendance_logs", "teacher_attendance", "fee_settings", "fee_ledger", "fee_payments", "teacher_salary", "exams", "exam_center_results", "exam_results", "documents"].includes(b2.collection))
            void notifyChanged(m.schoolId, b2.operationId || hash(m.schoolId + "/" + b2.collection + "/" + b2.id + "/" + acknowledged.recordRevision), b2.collection === "school_notices" && b2.operation === "write", owner).catch((error) => {
              const safe = ["messaging/authentication-error", "messaging/mismatched-credential", "messaging/server-unavailable"];
              try {
                pushDiagnostics({ event: "managed_push_hint_failure", code: safe.includes(error.code) ? error.code : "FCM_UNAVAILABLE" });
              } catch {
              }
            });
          return acknowledged;
        }
        if (action === "managed/file/inventory") {
          if (b2.cursor !== void 0 && b2.cursor !== null && !/^[A-Za-z0-9_-]{1,200}$/.test(b2.cursor)) fail2(400, "Invalid binary inventory cursor");
          const result = await signed(m, { action: "managed_binary_inventory", ...b2.cursor ? { cursor: b2.cursor } : {} });
          if (result.binaryInventoryVersion !== 1 || !/^[a-f0-9]{64}$/.test(result.inventoryFingerprint || "") || result.inventoryScope !== "application_media_folders" || !Number.isSafeInteger(result.observedAt) || typeof result.partial !== "boolean" || typeof result.scanLimited !== "boolean" || typeof result.coverageComplete !== "boolean" || !Array.isArray(result.items) || result.items.length > 5 || result.nextCursor !== null && !/^[A-Za-z0-9_-]{1,200}$/.test(result.nextCursor || "")) fail2(502, "Unverified binary inventory", "BINARY_INVENTORY_UNVERIFIED");
          const ids = /* @__PURE__ */ new Set();
          for (const item of result.items) {
            if (!item || !/^[A-Za-z0-9_-]{1,200}$/.test(item.fileId || "") || ids.has(item.fileId) || !Number.isSafeInteger(item.sizeBytes) || item.sizeBytes < 0 || typeof item.name !== "string" || item.name.length > 1e3 || typeof item.mime !== "string" || item.mime.length > 200) fail2(502, "Invalid binary inventory", "BINARY_INVENTORY_UNVERIFIED");
            ids.add(item.fileId);
            if (item.verification === "bytes_hashed") {
              if (item.sizeBytes < 1 || item.sizeBytes > 20 * 1024 * 1024 || !/^[a-f0-9]{64}$/.test(item.sha256 || "") || typeof item.version !== "string" || item.version.length > 150) fail2(502, "Invalid binary verification", "BINARY_INVENTORY_UNVERIFIED");
            } else if (item.verification !== "unavailable" || result.partial !== true || result.coverageComplete !== false) fail2(502, "Binary hashes unavailable", "BINARY_INVENTORY_UNVERIFIED");
          }
          return { ...result, binaryRangeVersion: 1 };
        }
        if (action === "managed/file/download/part") {
          if (!/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "") || !/^[a-f0-9]{64}$/.test(b2.expectedSha256 || "") || typeof b2.expectedVersion !== "string" || b2.expectedVersion.length < 1 || b2.expectedVersion.length > 150 || !Number.isSafeInteger(b2.offset) || b2.offset < 0 || b2.offset >= 20 * 1024 * 1024 || !Number.isSafeInteger(b2.length) || b2.length < 1 || b2.length > 512 * 1024) fail2(400, "Invalid binary range");
          const item = await rangedBinary(m, b2);
          if (b2.offset >= item.sizeBytes) fail2(400, "Binary range exceeds verified file");
          const bytes = item.bytes.subarray(b2.offset, Math.min(item.sizeBytes, b2.offset + b2.length));
          return { success: true, schoolId: m.schoolId, binaryRangeVersion: 1, fileId: item.fileId, sha256: item.sha256, version: item.version, sizeBytes: item.sizeBytes, offset: b2.offset, nextOffset: b2.offset + bytes.length, chunkSha256: createHash("sha256").update(bytes).digest("hex"), base64: bytes.toString("base64") };
        }
        if (action === "managed/file/download") {
          if (!/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "") || !/^[a-f0-9]{64}$/.test(b2.expectedSha256 || "") || typeof b2.expectedVersion !== "string" || b2.expectedVersion.length < 1 || b2.expectedVersion.length > 150) fail2(400, "Invalid binary download");
          const result = await signed(m, { action: "managed_binary_download", fileId: b2.fileId, expectedSha256: b2.expectedSha256, expectedVersion: b2.expectedVersion });
          if (result.binaryDownloadVersion !== 1 || result.fileId !== b2.fileId || result.sha256 !== b2.expectedSha256 || result.version !== b2.expectedVersion || typeof result.base64 !== "string" || result.base64.length > 28 * 1024 * 1024 || !Number.isSafeInteger(result.sizeBytes) || result.sizeBytes < 1 || result.sizeBytes > 20 * 1024 * 1024) fail2(502, "Unverified binary download", "BINARY_DOWNLOAD_UNVERIFIED");
          const bytes = Buffer.from(result.base64, "base64");
          if (bytes.length !== result.sizeBytes || createHash("sha256").update(bytes).digest("hex") !== b2.expectedSha256) fail2(502, "Binary content verification failed", "BINARY_DOWNLOAD_UNVERIFIED");
          return result;
        }
        if (action === "managed/record/media/stage/resumable") {
          if (!allEdge(m.schoolId) || !edgeDelivery)
            fail2(503, "Cloudflare media record delivery is disabled", "PHOTO_RECORD_STAGE_UNAVAILABLE");
          const r = b2.record, d = r?.data;
          if (r?.version !== 1 || r.schoolId !== m.schoolId || !["students_directory", "teachers_directory"].includes(r.collection) || r.operation !== "write" || r.mediaPrefix !== "photo" || !/^[A-Za-z0-9_-]{1,200}$/.test(r.id || "") || !/^[A-Za-z0-9_-]{16,100}$/.test(r.operationId || "") || typeof r.expectedRecordRevision !== "string" || r.expectedRecordRevision.length > 100 || !/^[a-f0-9]{64}$/.test(r.sourceHash || "") || !d || typeof d !== "object" || Array.isArray(d) || d.schoolId !== m.schoolId || d.photoSourceHash !== r.sourceHash || Object.hasOwn(d, "photoUrl") || Object.hasOwn(d, "photoFileId") || Object.keys(d).some((k) => /base64|localpath|password|private_key|secret/i.test(k)) || JSON.stringify(r).length > 19e4)
            fail2(400, "Invalid original person/photo stage");
          if (!["begin", "part"].includes(b2.operation) || !/^[a-f0-9]{64}$/.test(b2.uploadKey || "") || !/^[a-f0-9]{64}$/.test(b2.sha256 || "") || b2.uploadKey !== hash(JSON.stringify([m.schoolId, r.collection, r.id, r.operationId, b2.sha256])) || !Number.isSafeInteger(b2.sizeBytes) || b2.sizeBytes < 1 || b2.sizeBytes > 20 * 1024 * 1024 || typeof b2.name !== "string" || !b2.name || b2.name.length > 200 || !/^[-\w.+]+\/[-\w.+]+$/.test(b2.mime || ""))
            fail2(400, "Invalid portrait chunk stage");
          if (b2.operation === "part") {
            if (!Number.isSafeInteger(b2.offset) || b2.offset < 0 || b2.offset >= b2.sizeBytes || typeof b2.base64 !== "string" || !b2.base64 || b2.base64.length > 7e5 || !/^[A-Za-z0-9+/]*={0,2}$/.test(b2.base64) || !/^[a-f0-9]{64}$/.test(b2.chunkSha256 || ""))
              fail2(400, "Invalid portrait chunk");
            const bytes = Buffer.from(b2.base64, "base64");
            if (!bytes.length || bytes.length > 512 * 1024 || b2.offset + bytes.length > b2.sizeBytes || bytes.toString("base64") !== b2.base64 || hash(bytes) !== b2.chunkSha256)
              fail2(400, "Invalid portrait chunk SHA-256");
          } else {
            const configured = await cachedRead(
              storageStates,
              m.schoolId,
              () => db.doc("school_storage_private/" + m.schoolId).get()
            );
            if (!configured.exists || configured.data().ready !== true)
              fail2(409, "Connect this school Drive before uploading", "SCHOOL_STORAGE_NOT_CONNECTED");
          }
          const out = await edgeDelivery.file(m.schoolId, {
            action: "managed_upload_resumable",
            operation: b2.operation,
            uploadKey: b2.uploadKey,
            sha256: b2.sha256,
            sizeBytes: b2.sizeBytes,
            name: b2.name,
            mime: b2.mime,
            record: clean(r),
            ...b2.operation === "part" ? {
              offset: b2.offset,
              base64: b2.base64,
              chunkSha256: b2.chunkSha256
            } : {}
          });
          if (out?.success === true && out.schoolId === m.schoolId && out.cloudflareAccepted === true && out.edgeDeliveryVersion === 1 && out.delivery?.lane === "file-" + out.delivery.id) return out;
          if (out?.success === true && out.schoolId === m.schoolId && out.uploadResumableVersion === 1 && out.uploadKey === b2.uploadKey && out.sha256 === b2.sha256 && out.sizeBytes === b2.sizeBytes && out.cloudflareAccepted === true && out.driveState === "receiving") return out;
          fail2(502, "Original portrait stage ACK unverified", "PHOTO_RECORD_STAGE_UNVERIFIED");
        }
        if (action === "managed/document/stage/resumable") {
          if (!allEdge(m.schoolId) || !edgeDelivery)
            fail2(503, "Cloudflare document delivery is not enabled", "DOCUMENT_STAGE_UNAVAILABLE");
          const d = b2.document, meta = d?.data;
          if (d?.version !== 1 || d.schoolId !== m.schoolId || !/^[A-Za-z0-9_-]{1,200}$/.test(d.id || "") || !/^[A-Za-z0-9_-]{16,100}$/.test(d.operationId || "") || typeof d.expectedRecordRevision !== "string" || d.expectedRecordRevision.length > 100 || d.expectedRevision !== void 0 && (typeof d.expectedRevision !== "string" || d.expectedRevision.length > 100 || d.expectedRevision.length > 0 && !d.expectedRecordRevision) || d.expectedUploadedAt !== void 0 && (!Number.isFinite(d.expectedUploadedAt) || d.expectedUploadedAt < 0) || !meta || typeof meta !== "object" || Array.isArray(meta) || meta.schoolId !== m.schoolId || meta.documentId !== d.id || meta.documentRevision !== d.operationId || typeof meta.studentId !== "string" || !meta.studentId || !/^[a-f0-9]{64}$/.test(meta.contentHash || "") || Object.keys(meta).some((k) => /base64|localpath|password|private_key|secret/i.test(k) || ["fileId", "fileUrl", "_syncRevision", "_syncOperationId"].includes(k)) || JSON.stringify(d).length > 24e3)
            fail2(400, "Invalid immutable document staging request");
          if (!["begin", "part"].includes(b2.operation) || !/^[a-f0-9]{64}$/.test(b2.uploadKey || "") || b2.uploadKey !== hash(d.id + ":" + d.operationId) || !/^[a-f0-9]{64}$/.test(b2.sha256 || "") || b2.sha256 !== meta.contentHash || !Number.isSafeInteger(b2.sizeBytes) || b2.sizeBytes < 1 || b2.sizeBytes > 20 * 1024 * 1024 || typeof b2.name !== "string" || !b2.name || b2.name.length > 200 || !/^[-\w.+]+\/[-\w.+]+$/.test(b2.mime || ""))
            fail2(400, "Invalid document chunk manifest");
          if (meta.scanQuotaVersion === 1 && (!Number.isSafeInteger(meta.pageCount) || meta.pageCount < 1 || meta.pageCount > 8 || meta.sizeBytes !== b2.sizeBytes || b2.sizeBytes > 500 * 1024)) fail2(422, "Student scan inventory limit exceeded", "SCRIPT_STUDENT_SCAN_LIMIT");
          if (b2.operation === "part") {
            if (!Number.isSafeInteger(b2.offset) || b2.offset < 0 || b2.offset >= b2.sizeBytes || typeof b2.base64 !== "string" || !b2.base64 || b2.base64.length > 7e5 || !/^[A-Za-z0-9+/]*={0,2}$/.test(b2.base64) || !/^[a-f0-9]{64}$/.test(b2.chunkSha256 || ""))
              fail2(400, "Invalid document chunk");
            const bytes = Buffer.from(b2.base64, "base64");
            if (!bytes.length || bytes.length > 512 * 1024 || b2.offset + bytes.length > b2.sizeBytes || bytes.toString("base64") !== b2.base64 || hash(bytes) !== b2.chunkSha256)
              fail2(400, "Invalid document chunk SHA-256");
          } else {
            const configured = await cachedRead(
              storageStates,
              m.schoolId,
              () => db.doc("school_storage_private/" + m.schoolId).get()
            );
            if (!configured.exists || configured.data().ready !== true)
              fail2(409, "Connect this school Drive before uploading", "SCHOOL_STORAGE_NOT_CONNECTED");
          }
          const out = await edgeDelivery.file(m.schoolId, {
            action: "managed_upload_resumable",
            operation: b2.operation,
            uploadKey: b2.uploadKey,
            sha256: b2.sha256,
            sizeBytes: b2.sizeBytes,
            name: b2.name,
            mime: b2.mime,
            document: clean(d),
            ...b2.operation === "part" ? { offset: b2.offset, base64: b2.base64, chunkSha256: b2.chunkSha256 } : {}
          });
          if (out?.success === true && out.schoolId === m.schoolId && out.cloudflareAccepted === true && out.edgeDeliveryVersion === 1 && out.delivery?.lane === "file-" + out.delivery.id) return out;
          if (out?.success === true && out.schoolId === m.schoolId && out.uploadResumableVersion === 1 && out.uploadKey === b2.uploadKey && out.sha256 === b2.sha256 && out.sizeBytes === b2.sizeBytes && out.cloudflareAccepted === true && out.driveState === "receiving") return out;
          fail2(502, "Document staged upload receipt unverified", "DOCUMENT_STAGE_UNVERIFIED");
        }
        if (action === "managed/document/stage") {
          if (!allEdge(m.schoolId) || !edgeDelivery)
            fail2(503, "Cloudflare document delivery is not enabled", "DOCUMENT_STAGE_UNAVAILABLE");
          const d = b2.document, meta = d?.data;
          if (d?.version !== 1 || d.schoolId !== m.schoolId || !/^[A-Za-z0-9_-]{1,200}$/.test(d.id || "") || !/^[A-Za-z0-9_-]{16,100}$/.test(d.operationId || "") || typeof d.expectedRecordRevision !== "string" || d.expectedRecordRevision.length > 100 || !meta || typeof meta !== "object" || Array.isArray(meta) || meta.schoolId !== m.schoolId || meta.documentId !== d.id || meta.documentRevision !== d.operationId || typeof meta.studentId !== "string" || !meta.studentId || !/^[a-f0-9]{64}$/.test(meta.contentHash || "") || Object.keys(meta).some((k) => /base64|localpath|password|private_key|secret/i.test(k) || ["fileId", "fileUrl", "_syncRevision", "_syncOperationId"].includes(k)) || JSON.stringify(d).length > 24e3)
            fail2(400, "Invalid immutable document staging request");
          if (!/^[a-f0-9]{64}$/.test(b2.uploadKey || "") || b2.uploadKey !== hash(d.id + ":" + d.operationId) || typeof b2.name !== "string" || !b2.name || b2.name.length > 200 || !/^[-\w.+]+\/[-\w.+]+$/.test(b2.mime || "") || typeof b2.base64 !== "string" || b2.base64.length > 28 * 1024 * 1024 || !/^[A-Za-z0-9+/]*={0,2}$/.test(b2.base64))
            fail2(400, "Invalid document file staging request");
          const bytes = Buffer.from(b2.base64, "base64");
          if (!bytes.length || bytes.length > 20 * 1024 * 1024 || bytes.toString("base64") !== b2.base64 || hash(bytes) !== meta.contentHash)
            fail2(400, "Document content SHA-256 mismatch");
          const configured = await cachedRead(
            storageStates,
            m.schoolId,
            () => db.doc("school_storage_private/" + m.schoolId).get()
          );
          if (!configured.exists || configured.data().ready !== true)
            fail2(409, "Connect this school Drive before uploading", "SCHOOL_STORAGE_NOT_CONNECTED");
          const result = await edgeDelivery.wholeFile(m.schoolId, {
            uploadKey: b2.uploadKey,
            name: b2.name,
            mime: b2.mime,
            base64: b2.base64,
            document: clean(d)
          });
          if (result?.success !== true || result.schoolId !== m.schoolId || result.cloudflareAccepted !== true || !["pending", "verified"].includes(result.driveState))
            fail2(502, "Durable Cloudflare document staging ACK missing", "DOCUMENT_STAGE_UNVERIFIED");
          return result;
        }
        if (action === "managed/file/upload/resumable") {
          if (isTemplateUpload(b2)) await requireTemplateUpload(m);
          if (!["begin", "status", "part"].includes(b2.operation) || !/^[A-Za-z0-9_-]{1,150}$/.test(b2.uploadKey || "") || !/^[a-f0-9]{64}$/.test(b2.sha256 || "") || !Number.isSafeInteger(b2.sizeBytes) || b2.sizeBytes < 1 || b2.sizeBytes > 20 * 1024 * 1024 || typeof b2.name !== "string" || !b2.name || b2.name.length > 200 || !/^[-\w.+]+\/[-\w.+]+$/.test(b2.mime || "") || b2.mime.startsWith("application/vnd.google-apps.")) fail2(400, "Invalid resumable school upload");
          const payload = { action: "managed_upload_resumable", operation: b2.operation, uploadKey: b2.uploadKey, sha256: b2.sha256, sizeBytes: b2.sizeBytes, name: b2.name, mime: b2.mime };
          if (b2.operation === "part") {
            if (!Number.isSafeInteger(b2.offset) || b2.offset < 0 || b2.offset >= b2.sizeBytes || typeof b2.base64 !== "string" || !b2.base64 || b2.base64.length > 7e5 || !/^[A-Za-z0-9+/]*={0,2}$/.test(b2.base64) || !/^[a-f0-9]{64}$/.test(b2.chunkSha256 || "")) fail2(400, "Invalid upload chunk");
            const bytes = Buffer.from(b2.base64, "base64");
            if (!bytes.length || bytes.length > 512 * 1024 || b2.offset + bytes.length > b2.sizeBytes || b2.offset + bytes.length < b2.sizeBytes && bytes.length % (256 * 1024) !== 0 || createHash("sha256").update(bytes).digest("hex") !== b2.chunkSha256) fail2(400, "Invalid upload chunk");
            Object.assign(payload, { offset: b2.offset, base64: b2.base64, chunkSha256: b2.chunkSha256 });
          }
          const out = await signed(m, payload);
          if (out.edgeDeliveryVersion === 1 && out.delivery) return out;
          if (out.uploadResumableVersion !== 1 || out.uploadKey !== b2.uploadKey || out.sha256 !== b2.sha256 || out.sizeBytes !== b2.sizeBytes || typeof out.committed !== "boolean" || !Number.isSafeInteger(out.offset) || out.offset < 0 || out.offset > b2.sizeBytes || out.committed && out.offset !== b2.sizeBytes || !out.committed && out.offset === b2.sizeBytes || out.committed && !/^[A-Za-z0-9_-]{1,200}$/.test(out.fileId || "")) fail2(502, "Upload progress or completion is unverified", "UPLOAD_ACK_UNVERIFIED");
          return { success: true, schoolId: m.schoolId, uploadResumableVersion: 1, uploadKey: b2.uploadKey, sha256: b2.sha256, sizeBytes: b2.sizeBytes, offset: out.offset, committed: out.committed, ...out.cloudflareAccepted === true && !out.committed && out.driveState === "receiving" ? { cloudflareAccepted: true, driveState: "receiving" } : {}, ...out.committed ? { fileId: out.fileId, fileUrl: "https://drive.google.com/file/d/" + out.fileId + "/view" } : {} };
        }
        if (action === "managed/file/receipt") {
          if (typeof b2.uploadKey !== "string" || !/^[A-Za-z0-9_-]{1,150}$/.test(b2.uploadKey) || !/^[a-f0-9]{64}$/.test(b2.sha256 || "") || !Number.isSafeInteger(b2.sizeBytes) || b2.sizeBytes < 1 || b2.sizeBytes > 512 * 1024 || typeof b2.name !== "string" || !b2.name || b2.name.length > 200 || !["image/jpeg", "image/png", "image/webp"].includes(b2.mime))
            fail2(400, "Invalid original photo receipt inquiry", "PHOTO_RECEIPT_INVALID");
          const result = await signed(m, {
            action: "managed_upload_receipt",
            uploadKey: b2.uploadKey,
            sha256: b2.sha256,
            sizeBytes: b2.sizeBytes,
            name: b2.name,
            mime: b2.mime
          });
          if (result?.success !== true || result.schoolId !== m.schoolId || result.photoReceiptVersion !== 1 || result.uploadKey !== b2.uploadKey || result.sha256 !== b2.sha256 || result.sizeBytes !== b2.sizeBytes || result.name !== b2.name || result.mime !== b2.mime || typeof result.verified !== "boolean" || result.verified === true && !/^[A-Za-z0-9_-]{1,200}$/.test(result.fileId || "") || result.verified === false && (result.fileId !== void 0 || result.fileUrl !== void 0 || result.status !== "unknown"))
            fail2(502, "Original photo Drive receipt is unverified", "PHOTO_RECEIPT_UNVERIFIED");
          return {
            success: true,
            schoolId: m.schoolId,
            photoReceiptVersion: 1,
            uploadKey: b2.uploadKey,
            sha256: b2.sha256,
            sizeBytes: b2.sizeBytes,
            name: b2.name,
            mime: b2.mime,
            verified: result.verified,
            ...result.verified === true ? {
              fileId: result.fileId,
              fileUrl: "https://drive.google.com/file/d/" + result.fileId + "/view"
            } : { status: "unknown" }
          };
        }
        if (action === "managed/file/upload") {
          if (isTemplateUpload(b2)) await requireTemplateUpload(m);
          if (typeof b2.base64 !== "string" || b2.base64.length > 28 * 1024 * 1024 || !b2.base64.length || !/^[-\w.+]+\/[-\w.+]+$/.test(b2.mime || "") || typeof b2.name !== "string" || b2.name.length > 200) fail2(400, "Invalid school file");
          if (b2.uploadKey !== void 0 && !/^[A-Za-z0-9_-]{1,150}$/.test(b2.uploadKey)) fail2(400, "Invalid upload key");
          return signed(m, { action: "managed_upload", name: b2.name, mime: b2.mime, base64: b2.base64, ...b2.uploadKey ? { uploadKey: b2.uploadKey } : {} });
        }
        if (action === "managed/file/read") {
          if (!/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "")) fail2(400, "Invalid file ID");
          return signed(m, { action: "managed_file", fileId: b2.fileId });
        }
        if (action === "managed/recycle") {
          if (b2.operation === "list") {
            if (!COLLECTIONS.has(b2.collection) || b2.after !== void 0 && typeof b2.after !== "string" || (b2.after || "").length > 200) fail2(400, "Invalid recycle inventory");
            return signed(m, { action: "managed_recycle", operation: "list", collection: b2.collection, after: b2.after || "" });
          }
          if (!["restore", "purge"].includes(b2.operation) || !/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "") || !/^[A-Za-z0-9_-]{16,100}$/.test(b2.operationId || "") || typeof b2.expectedRecordRevision !== "string" || b2.expectedRecordRevision.length > 100) fail2(400, "Invalid recycle operation");
          const result = await signed(m, { action: "managed_recycle", operation: b2.operation, fileId: b2.fileId, operationId: b2.operationId, expectedRecordRevision: b2.expectedRecordRevision });
          invalidate(m.schoolId);
          return result;
        }
        if (action === "managed/disaster/readback") {
          if (m.schoolId !== "vs-db8afb01a3be46a983c8284714d06e5d") fail2(403, "Disaster readback is isolated TEST only");
          if (!/^[a-f0-9]{64}$/.test(b2.operationId || "") || !/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "")) fail2(400, "Invalid disaster readback");
          const result = await signed(m, { action: "managed_disaster_readback", operationId: b2.operationId, fileId: b2.fileId });
          const bounded = /* @__PURE__ */ __name((key, max) => Number.isSafeInteger(result[key]) && result[key] >= 0 && result[key] <= max, "bounded");
          if (result.readbackVersion !== 1 || result.operationId !== b2.operationId || result.readOnly !== true || result.activeStorageChanged !== false || result.scope !== "completed_rehearsal_rows_and_bytes" || !["records", "binaries", "verified"].includes(result.phase) || typeof result.complete !== "boolean" || typeof result.verified !== "boolean" || !["recordCount", "rowCount", "checkedRows"].every((key) => bounded(key, 1e6)) || !["binaryCount", "checkedBinaries"].every((key) => bounded(key, 1e3)) || result.recordCount > result.rowCount || result.checkedRows > result.rowCount || result.checkedBinaries > result.binaryCount || !["startedAt", "observedAt", "verifiedAt"].every((key) => bounded(key, now() + 3e5)) || result.startedAt <= 0 || result.observedAt < result.startedAt || result.verified !== result.complete || result.complete !== (result.phase === "verified") || result.complete && (result.checkedRows !== result.rowCount || result.checkedBinaries !== result.binaryCount || result.verifiedAt < result.startedAt || result.verifiedAt > result.observedAt) || !result.complete && result.verifiedAt !== 0) fail2(502, "Unverified disaster readback", "SCRIPT_RESPONSE_INVALID");
          return result;
        }
        if (action === "managed/disaster") {
          if (m.schoolId !== "vs-db8afb01a3be46a983c8284714d06e5d") fail2(403, "Disaster rehearsal is isolated TEST only");
          if (!["backup", "rehearse"].includes(b2.operation) || !/^[a-f0-9]{64}$/.test(b2.operationId || "") || b2.operation === "rehearse" && !/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "") || b2.operation === "backup" && b2.fileId !== void 0) fail2(400, "Invalid disaster operation");
          return signed(m, { action: "managed_disaster", operation: b2.operation, operationId: b2.operationId, ...b2.operation === "rehearse" ? { fileId: b2.fileId } : {} });
        }
        if (action === "managed/backup/snapshot") return signed(m, { action: "managed_backup_snapshot", schoolId: m.schoolId });
        if (action === "managed/backup") return signed(m, { action: "managed_backup" });
        if (action === "managed/restore") {
          if (!/^[A-Za-z0-9_-]{1,200}$/.test(b2.fileId || "")) fail2(400, "Invalid backup file ID");
          return signed(m, { action: "managed_restore", fileId: b2.fileId });
        }
        fail2(400, "Unknown managed school operation");
      }, "handler");
      handler.syncReadMetrics = () => ({ hits: viewHits, misses: viewMisses, entries: readViews.size, bytes: readBytes, ttlMillis: 5e3 });
      handler.drainAttendance = queue.drain;
      handler.attendanceMetrics = queue.metrics;
      handler.setAttendanceWake = (wake) => {
        attendanceWake = wake;
      };
      const firebasePressure = createProviderPressure({ now, isQuotaError: /* @__PURE__ */ __name((error) => error?.code === "FIREBASE_QUOTA_EXCEEDED", "isQuotaError") });
      const firebaseWork = /* @__PURE__ */ __name((work) => firebasePressure.run(projectId, "FIREBASE_QUOTA_EXCEEDED", async () => {
        try {
          return await work();
        } catch (error) {
          if (firebaseQuota(error)) throw quotaError("FIREBASE_QUOTA_EXCEEDED", 9e5);
          throw error;
        }
      }), "firebaseWork");
      const wrapped = /* @__PURE__ */ __name(async (req) => firebaseWork(() => handler(req)), "wrapped");
      Object.assign(wrapped, handler);
      wrapped.drainAttendance = () => firebaseWork(() => queue.drain());
      return wrapped;
    }
    __name(createManagedSchools2, "createManagedSchools");
    module.exports = { createManagedSchools: createManagedSchools2, scriptUrl, protect, unprotect, clean, COLLECTIONS };
  }
});

// ../functions/cloudflare-sync.js
var require_cloudflare_sync = __commonJS({
  "../functions/cloudflare-sync.js"(exports, module) {
    "use strict";
    var { createHmac, timingSafeEqual, createHash, createDecipheriv } = require_node_crypto();
    var { createProviderPressure, retryAfterMillis, quotaError } = require_provider_pressure();
    var SCHOOL = /^vs-[a-f0-9]{32}$/;
    function createCloudflareSync2({ url, key, schools = [], fetchImpl = fetch, now = Date.now, providerPressureJournal = null }) {
      if (!url && !key) return null;
      const endpoint = new URL(url);
      if (endpoint.protocol !== "https:" || endpoint.username || endpoint.password || endpoint.pathname !== "/" || endpoint.search || endpoint.hash || !key || key.length < 32) throw Error("Invalid Cloudflare sync configuration");
      const scope = new Set(schools);
      if ([...scope].some((s) => s !== "*" && !SCHOOL.test(s))) throw Error("Invalid Cloudflare rollout school");
      const enabled = /* @__PURE__ */ __name((school) => SCHOOL.test(school) && (scope.has(school) || scope.has("*")), "enabled");
      const sign = /* @__PURE__ */ __name((raw) => {
        const timestamp = String(now());
        return { "X-Vidya-Time": timestamp, "X-Vidya-Signature": createHmac("sha256", key).update(timestamp + "\n" + raw).digest("hex") };
      }, "sign");
      const verify = /* @__PURE__ */ __name((body, headers) => {
        const raw = JSON.stringify(body), timestamp = String(headers["x-vidya-time"] || ""), sig = String(headers["x-vidya-signature"] || "");
        return /^\d{13}$/.test(timestamp) && Math.abs(now() - Number(timestamp)) <= 6e4 && /^[a-f0-9]{64}$/.test(sig) && timingSafeEqual(createHmac("sha256", key).update(timestamp + "\n" + raw).digest(), Buffer.from(sig, "hex"));
      }, "verify");
      const pressure = createProviderPressure({ now, journal: providerPressureJournal });
      async function rpc(school, lane2, body) {
        if (!enabled(school)) throw Error("Cloudflare school not enabled");
        return pressure.run(endpoint.origin, "CLOUDFLARE_QUOTA_EXCEEDED", () => rpcRaw(school, lane2, body));
      }
      __name(rpc, "rpc");
      async function rpcRaw(school, lane2, body) {
        if (!enabled(school)) throw Error("Cloudflare school not enabled");
        const raw = JSON.stringify({ ...body, schoolId: school, lane: lane2 });
        if (Buffer.byteLength(raw) > (/^file-[a-f0-9]{64}$/.test(lane2) ? 8e5 : 4e5)) throw Object.assign(Error("Sync request too large"), { status: 413 });
        const r = await fetchImpl(new URL("/internal", endpoint), { method: "POST", headers: { "Content-Type": "application/json", "User-Agent": "Vidya-Saarthi-Sync/1", ...sign(raw) }, body: raw, signal: AbortSignal.timeout(15e3) });
        if (r.status === 429) {
          await r.body?.cancel();
          throw quotaError("CLOUDFLARE_QUOTA_EXCEEDED", retryAfterMillis(r.headers?.get("retry-after"), now()) || 6e4);
        }
        const reader = r.body?.getReader();
        let length = 0;
        const parts = [];
        if (reader) {
          try {
            for (; ; ) {
              const { done, value } = await reader.read();
              if (done) break;
              length += value.length;
              if (length > 8 * 1024 * 1024) {
                await reader.cancel();
                throw Error("Cloudflare response too large");
              }
              parts.push(Buffer.from(value));
            }
          } finally {
            reader.releaseLock();
          }
        }
        const result = JSON.parse(Buffer.concat(parts).toString("utf8"));
        if (!r.ok || result.success !== true || result.schoolId !== school) {
          const message = result.message;
          const reviewErrors = {
            "Only a review-needed delete may be reopened": "DELETE_REVIEW_NOT_ATTENTION",
            "Original delete identity does not match the review request": "DELETE_REVIEW_IDENTITY_MISMATCH",
            "Only the original ACK retry or one retry after a changed Firebase credential is allowed": "DELETE_REVIEW_RETRY_FENCE",
            "Original immutable delete receipt fingerprint mismatch": "DELETE_REVIEW_HASH_MISMATCH",
            "Original delete review retry was not durably committed": "DELETE_REVIEW_COMMIT_FAILED"
          };
          const code = body.command === "retryDeleteReview" && r.status === 409 && Object.prototype.hasOwnProperty.call(reviewErrors, message) ? reviewErrors[message] : message === "Replay history compacted; snapshot required" ? "LIVE_SNAPSHOT_REQUIRED" : message === "Record revision conflict" ? "RECORD_REVISION_CONFLICT" : message === "Sync operation ID conflict" ? "OPERATION_ID_CONFLICT" : "CLOUDFLARE_SYNC_UNAVAILABLE";
          const error = Object.assign(Error(message === "Record revision conflict" || message === "Sync operation ID conflict" ? message : "Cloudflare sync unavailable; pending work retained"), {
            status: r.status === 409 ? 409 : 503,
            code,
            publicMessage: true
          });
          if (r.status === 409 && result.success === false && result.schoolId === school && lane2 === "notices" && body.command === "write")
            require_live_sync_rejection().markNoticeRejection(error, school, body.request);
          throw error;
        }
        return result.value;
      }
      __name(rpcRaw, "rpcRaw");
      const lane = /* @__PURE__ */ __name((id) => "attendance-" + id.slice(0, 2), "lane");
      const row = /* @__PURE__ */ __name((value) => {
        if (!value) return null;
        const original = JSON.parse(value.payload);
        return { ...original, state: value.state, nextAttemptAt: value.due, claim: value.claim, claimExpiresAt: value.claim_until, ...value.response ? JSON.parse(value.response) : {} };
      }, "row");
      function attendanceStore(school, partition) {
        return {
          create: /* @__PURE__ */ __name(async (id, value) => {
            if (value.schoolId !== school) throw Error("Foreign attendance school");
            return rpc(school, lane(id), { command: "create", id, row: value });
          }, "create"),
          get: /* @__PURE__ */ __name(async (id) => row(await rpc(school, lane(id), { command: "get", id })), "get"),
          pending: /* @__PURE__ */ __name(async (limit) => (await rpc(school, partition, { command: "pending", limit })).map(row), "pending"),
          claim: /* @__PURE__ */ __name(async (id, claim, at, expires) => rpc(school, lane(id), { command: "claim", id, claim, expires }), "claim"),
          finish: /* @__PURE__ */ __name(async (id, claim, values) => rpc(school, lane(id), { command: "finish", id, claim, values }), "finish")
        };
      }
      __name(attendanceStore, "attendanceStore");
      async function notices(school, readDrive) {
        let snapshot = await rpc(school, "notices", { command: "snapshot" });
        if (!snapshot.initialized) {
          const baseline = await readDrive();
          if (baseline.syncProtocol !== 2 || !baseline.records || Object.values(baseline.records).some((r) => r.schoolId !== school)) throw Error("Verified notice baseline required");
          await rpc(school, "notices", { command: "seed", records: baseline.records, revision: baseline.collectionRevision });
          snapshot = await rpc(school, "notices", { command: "snapshot" });
        }
        return snapshot;
      }
      __name(notices, "notices");
      async function writeNotice(school, request, readDrive) {
        await notices(school, readDrive);
        return rpc(school, "notices", { command: "write", request });
      }
      __name(writeNotice, "writeNotice");
      async function drainNotices(school, deliver) {
        const [job] = await rpc(school, "notices", { command: "pending", limit: 1 });
        if (!job) return { processed: 0 };
        const claim = require_node_crypto().randomUUID();
        if (!await rpc(school, "notices", { command: "claim", id: job.id, claim, expires: now() + 12e4 })) return { processed: 0 };
        const payload = JSON.parse(job.payload), request = { ...payload.request };
        let expected = payload.baseRevision;
        try {
          if (String(expected).startsWith("cf-")) {
            const parent = await rpc(school, "notices", { command: "receipt", revision: expected });
            if (parent?.state === "needsAttention") throw Object.assign(Error("Earlier notice requires school review"), { code: "RECORD_REVISION_CONFLICT" });
            if (parent?.state !== "completed" || typeof parent.response?.driveRevision !== "string") throw Error("Earlier notice delivery pending");
            expected = parent.response.driveRevision;
          }
          request.expectedRecordRevision = expected;
          if (request.operation === "write") {
            request.data = Object.fromEntries(Object.entries(payload.record).filter(([k]) => k !== "id" && !k.startsWith("_sync")));
          }
          const ack = await deliver({ ...request, action: "managed_records", collection: "school_notices" });
          if (ack.syncProtocol !== 2 || typeof ack.recordRevision !== "string" || !ack.recordRevision) throw Error("Verified Drive receipt required");
          await rpc(school, "notices", { command: "finish", id: job.id, claim, values: { state: "completed", nextAttemptAt: Number.MAX_SAFE_INTEGER, completedAt: now(), driveRevision: ack.recordRevision } });
          return { processed: 1 };
        } catch (e) {
          const attention = e.code === "RECORD_REVISION_CONFLICT";
          await rpc(school, "notices", { command: "finish", id: job.id, claim, values: { state: attention ? "needsAttention" : "retry", nextAttemptAt: attention ? Number.MAX_SAFE_INTEGER : now() + Math.max(3e4, Math.min(864e5, Number(e.retryAfterMs) || 0)), lastError: attention ? "Drive notice changed; school review required" : "Drive delivery pending" } });
          return { processed: 0 };
        }
      }
      __name(drainNotices, "drainNotices");
      function grant(policy) {
        if (!enabled(policy.schoolId) || !Number.isSafeInteger(policy.expiresAt) || policy.expiresAt <= now()) return void 0;
        const expiresAt = Math.min(policy.expiresAt, now() + 9e5);
        const value = Buffer.from(JSON.stringify({ ...policy, expiresAt })).toString("base64url");
        return { endpoint: new URL("/mobile", endpoint).href, schoolId: policy.schoolId, expiresAt, grant: value + "." + createHmac("sha256", key).update(value).digest("hex") };
      }
      __name(grant, "grant");
      function decryptAttendance(payload) {
        const cipher = Buffer.from(payload.body, "base64"), iv = Buffer.from(payload.iv, "base64");
        if (iv.length !== 12 || cipher.length < 17 || cipher.length > 2e4) throw Error("Invalid edge attendance envelope");
        const decoder = createDecipheriv("aes-256-gcm", createHash("sha256").update(key).digest(), iv);
        decoder.setAuthTag(cipher.subarray(-16));
        return JSON.parse(Buffer.concat([decoder.update(cipher.subarray(0, -16)), decoder.final()]).toString("utf8"));
      }
      __name(decryptAttendance, "decryptAttendance");
      const liveGrant = /* @__PURE__ */ __name((policy) => {
        if (!enabled(policy.schoolId)) throw Error("Cloudflare school not enabled");
        return require_live_sync().liveGrant({ ...policy, key, endpoint: endpoint.href, now: now() });
      }, "liveGrant");
      return { enabled, verify, rpc, attendanceStore, notices, writeNotice, drainNotices, grant, decryptAttendance, liveGrant };
    }
    __name(createCloudflareSync2, "createCloudflareSync");
    module.exports = { createCloudflareSync: createCloudflareSync2 };
  }
});

// src/firebase-rest.js
var SECURETOKEN_JWKS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";
var cachedJwks = null;
var cachedJwksExpiry = 0;
function base64UrlToUint8Array(input) {
  const normalized = input.replace(/-/g, "+").replace(/_/g, "/");
  const pad = normalized.length % 4 === 0 ? "" : "=".repeat(4 - normalized.length % 4);
  const raw = atob(normalized + pad);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) {
    bytes[i] = raw.charCodeAt(i);
  }
  return bytes;
}
__name(base64UrlToUint8Array, "base64UrlToUint8Array");
function uint8ArrayToBase64Url(bytes) {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
__name(uint8ArrayToBase64Url, "uint8ArrayToBase64Url");
function pemToArrayBuffer(pem) {
  const clean = pem.replace(/-----BEGIN PRIVATE KEY-----/g, "").replace(/-----END PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const raw = atob(clean);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) {
    bytes[i] = raw.charCodeAt(i);
  }
  return bytes.buffer;
}
__name(pemToArrayBuffer, "pemToArrayBuffer");
async function getJwks(fetchImpl = fetch) {
  const now = Date.now();
  if (cachedJwks && now < cachedJwksExpiry) {
    return cachedJwks;
  }
  const res = await fetchImpl(SECURETOKEN_JWKS_URL);
  if (!res.ok) throw new Error("Failed to load Firebase public keys");
  const data = await res.json();
  cachedJwks = data.keys || [];
  cachedJwksExpiry = now + 36e5;
  return cachedJwks;
}
__name(getJwks, "getJwks");
async function verifyFirebaseIdToken(token, projectId, { fetchImpl = fetch, nowSeconds } = {}) {
  if (typeof token !== "string") throw new Error("Missing token");
  const parts = token.split(".");
  if (parts.length !== 3) throw new Error("Malformed JWT");
  const [headerB64, payloadB64, sigB64] = parts;
  const header = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(headerB64)));
  const payload = JSON.parse(new TextDecoder().decode(base64UrlToUint8Array(payloadB64)));
  if (header.alg !== "RS256" || !header.kid) throw new Error("Unsupported JWT header");
  const now = typeof nowSeconds === "number" ? nowSeconds : Math.floor(Date.now() / 1e3);
  if (typeof payload.exp !== "number" || payload.exp <= now) throw new Error("Token expired");
  if (payload.aud !== projectId || payload.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new Error("Token audience or issuer mismatch");
  }
  if (typeof payload.sub !== "string" || !payload.sub) throw new Error("Missing subject");
  const keys = await getJwks(fetchImpl);
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("Unknown signing key");
  const key = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"]
  );
  const verified = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    key,
    base64UrlToUint8Array(sigB64),
    new TextEncoder().encode(`${headerB64}.${payloadB64}`)
  );
  if (!verified) throw new Error("Invalid token signature");
  return { uid: payload.sub, email: payload.email || "", claims: payload };
}
__name(verifyFirebaseIdToken, "verifyFirebaseIdToken");
async function mintServiceAccountAccessToken(serviceAccountJson, { fetchImpl = fetch } = {}) {
  const sa = typeof serviceAccountJson === "string" ? JSON.parse(serviceAccountJson) : serviceAccountJson;
  if (!sa?.client_email || !sa?.private_key) {
    throw new Error("Invalid service account JSON");
  }
  const now = Math.floor(Date.now() / 1e3);
  const header = uint8ArrayToBase64Url(new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claim = uint8ArrayToBase64Url(
    new TextEncoder().encode(
      JSON.stringify({
        iss: sa.client_email,
        scope: "https://www.googleapis.com/auth/identitytoolkit https://www.googleapis.com/auth/cloud-platform",
        aud: "https://oauth2.googleapis.com/token",
        iat: now,
        exp: now + 3600
      })
    )
  );
  const signingInput = `${header}.${claim}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(signingInput)
  );
  const assertion = `${signingInput}.${uint8ArrayToBase64Url(new Uint8Array(signature))}`;
  const res = await fetchImpl("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion
    }).toString()
  });
  const data = await res.json();
  if (!res.ok || !data.access_token) {
    throw new Error("Service account token exchange failed");
  }
  return data.access_token;
}
__name(mintServiceAccountAccessToken, "mintServiceAccountAccessToken");
async function updateFirebaseAuthUser(accessToken, projectId, uid, { disabled, password } = {}, { fetchImpl = fetch } = {}) {
  const payload = { localId: uid };
  if (typeof disabled === "boolean") payload.disableUser = disabled;
  if (typeof password === "string" && password.length >= 12) payload.password = password;
  const res = await fetchImpl(
    `https://identitytoolkit.googleapis.com/v1/projects/${projectId}/accounts:update`,
    {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: `Bearer ${accessToken}`
      },
      body: JSON.stringify(payload)
    }
  );
  if (!res.ok) {
    const errBody = await res.json().catch(() => ({}));
    const err = new Error(errBody?.error?.message || "Firebase Auth update failed");
    err.status = res.status;
    throw err;
  }
  return res.json();
}
__name(updateFirebaseAuthUser, "updateFirebaseAuthUser");
function toHex(bytes) {
  return Array.from(bytes).map((b2) => b2.toString(16).padStart(2, "0")).join("");
}
__name(toHex, "toHex");
function fromHex(hex) {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i += 1) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}
__name(fromHex, "fromHex");
async function hashPasswordPbkdf2(password) {
  const salt = new Uint8Array(16);
  crypto.getRandomValues(salt);
  const baseKey = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"]
  );
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", salt, iterations: 1e5, hash: "SHA-256" },
    baseKey,
    256
  );
  return `pbkdf2_sha256$100000$${toHex(salt)}$${toHex(new Uint8Array(bits))}`;
}
__name(hashPasswordPbkdf2, "hashPasswordPbkdf2");
async function verifyPasswordPbkdf2(password, stored) {
  if (typeof stored !== "string") return false;
  const [alg, iterStr, saltHex, hashHex] = stored.split("$");
  if (alg !== "pbkdf2_sha256" || !iterStr || !saltHex || !hashHex) return false;
  const iterations = Number(iterStr);
  if (!Number.isInteger(iterations) || iterations < 1e4) return false;
  const baseKey = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"]
  );
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", salt: fromHex(saltHex), iterations, hash: "SHA-256" },
    baseKey,
    256
  );
  const actual = toHex(new Uint8Array(bits));
  if (actual.length !== hashHex.length) return false;
  let diff = 0;
  for (let i = 0; i < actual.length; i += 1) diff |= actual.charCodeAt(i) ^ hashHex.charCodeAt(i);
  return diff === 0;
}
__name(verifyPasswordPbkdf2, "verifyPasswordPbkdf2");

// src/managed-worker.js
var import_managed_schools = __toESM(require_managed_schools(), 1);
var import_cloudflare_sync = __toESM(require_cloudflare_sync(), 1);

// src/d1-db.js
import { randomBytes } from "node:crypto";
function cloneJson(v) {
  return v === void 0 ? void 0 : JSON.parse(JSON.stringify(v));
}
__name(cloneJson, "cloneJson");
function normalizePath(raw) {
  return String(raw || "").replace(/^\/+|\/+$/g, "");
}
__name(normalizePath, "normalizePath");
function autoDocId() {
  return randomBytes(15).toString("base64url").replace(/[-_]/g, "A").slice(0, 20);
}
__name(autoDocId, "autoDocId");
function splitPath(path) {
  const norm = normalizePath(path);
  const idx = norm.lastIndexOf("/");
  if (idx <= 0 || idx === norm.length - 1) {
    throw new Error(`Invalid document path: ${path}`);
  }
  return { collection: norm.slice(0, idx), docId: norm.slice(idx + 1), path: norm };
}
__name(splitPath, "splitPath");
var D1Snap = class {
  static {
    __name(this, "D1Snap");
  }
  constructor(id, path, data) {
    this.id = id;
    this.ref = null;
    this._path = path;
    this.exists = data !== null && data !== void 0;
    this._data = data ? cloneJson(data) : void 0;
  }
  data() {
    return this._data ? cloneJson(this._data) : void 0;
  }
};
function applyFieldUpdate(base, patch) {
  const next = cloneJson(base || {});
  for (const [k, v] of Object.entries(patch || {})) {
    if (v && typeof v === "object" && v.__d1Delete === true) {
      delete next[k];
    } else if (v && typeof v === "object" && v.__d1Increment !== void 0) {
      next[k] = Number(next[k] || 0) + Number(v.__d1Increment);
    } else if (v && typeof v === "object" && v.__d1ServerTimestamp === true) {
      next[k] = Date.now();
    } else {
      next[k] = cloneJson(v);
    }
  }
  return next;
}
__name(applyFieldUpdate, "applyFieldUpdate");
function createD1Firestore(d1) {
  async function getRaw(path) {
    const norm = normalizePath(path);
    const row = await d1.prepare("SELECT data_json, version FROM permanent_docs WHERE path = ?").bind(norm).first();
    if (!row) return null;
    return { data: JSON.parse(row.data_json), version: Number(row.version || 1) };
  }
  __name(getRaw, "getRaw");
  async function queryRaw(collection, filters = [], limitCount = null) {
    const { results } = await d1.prepare("SELECT path, doc_id, data_json FROM permanent_docs WHERE collection = ?").bind(normalizePath(collection)).all();
    let docs = (results || []).map((r) => ({
      id: r.doc_id,
      path: r.path,
      data: JSON.parse(r.data_json)
    }));
    for (const f of filters) {
      docs = docs.filter((d) => {
        const val = d.data?.[f.field];
        if (f.op === "==") return val === f.value;
        if (f.op === "!=") return val !== f.value;
        if (f.op === "in") return Array.isArray(f.value) && f.value.includes(val);
        if (f.op === ">") return val > f.value;
        if (f.op === ">=") return val >= f.value;
        if (f.op === "<") return val < f.value;
        if (f.op === "<=") return val <= f.value;
        return true;
      });
    }
    if (typeof limitCount === "number" && limitCount >= 0) {
      docs = docs.slice(0, limitCount);
    }
    return docs;
  }
  __name(queryRaw, "queryRaw");
  async function commitOps(ops) {
    if (!ops.length) return;
    const now = Date.now();
    const stmts = [];
    for (const op of ops) {
      const { collection, docId, path } = splitPath(op.path);
      if (op.type === "delete") {
        stmts.push(d1.prepare("DELETE FROM permanent_docs WHERE path = ?").bind(path));
      } else if (op.type === "set") {
        let finalData = applyFieldUpdate({}, op.data);
        if (op.merge) {
          const prev = await getRaw(path);
          finalData = applyFieldUpdate(prev?.data || {}, op.data);
        }
        stmts.push(
          d1.prepare(
            "INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at) VALUES(?, ?, ?, ?, 1, ?) ON CONFLICT(path) DO UPDATE SET data_json=excluded.data_json, version=permanent_docs.version+1, updated_at=excluded.updated_at"
          ).bind(path, collection, docId, JSON.stringify(finalData), now)
        );
      } else if (op.type === "update") {
        const prev = await getRaw(path);
        if (!prev) throw new Error(`Document not found: ${path}`);
        const finalData = applyFieldUpdate(prev.data, op.data);
        stmts.push(
          d1.prepare(
            "UPDATE permanent_docs SET data_json=?, version=version+1, updated_at=? WHERE path=?"
          ).bind(JSON.stringify(finalData), now, path)
        );
      }
    }
    if (stmts.length) await d1.batch(stmts);
  }
  __name(commitOps, "commitOps");
  function docRef(path) {
    const { docId, path: norm } = splitPath(path);
    return {
      id: docId,
      path: norm,
      async get() {
        const raw = await getRaw(norm);
        const snap = new D1Snap(docId, norm, raw?.data ?? null);
        snap.ref = this;
        return snap;
      },
      async set(data, options = {}) {
        await commitOps([{ type: "set", path: norm, data, merge: options?.merge === true }]);
      },
      async update(data) {
        await commitOps([{ type: "update", path: norm, data }]);
      },
      async delete() {
        await commitOps([{ type: "delete", path: norm }]);
      },
      collection(sub) {
        return colRef(`${norm}/${normalizePath(sub)}`);
      }
    };
  }
  __name(docRef, "docRef");
  function colRef(collectionPath, filters = [], limitCount = null) {
    const norm = normalizePath(collectionPath);
    return {
      path: norm,
      doc(id) {
        return docRef(`${norm}/${id || autoDocId()}`);
      },
      where(field, op, value) {
        return colRef(norm, [...filters, { field, op, value }], limitCount);
      },
      limit(n) {
        return colRef(norm, filters, n);
      },
      orderBy() {
        return this;
      },
      async add(data) {
        const ref = this.doc();
        await ref.set(data);
        return ref;
      },
      async get() {
        const rows = await queryRaw(norm, filters, limitCount);
        const docs = rows.map((r) => {
          const snap = new D1Snap(r.id, r.path, r.data);
          snap.ref = docRef(r.path);
          return snap;
        });
        return { empty: docs.length === 0, size: docs.length, docs };
      }
    };
  }
  __name(colRef, "colRef");
  return {
    doc: docRef,
    collection: colRef,
    batch() {
      const ops = [];
      return {
        set(ref, data, options = {}) {
          ops.push({ type: "set", path: ref.path, data, merge: options?.merge === true });
          return this;
        },
        create(ref, data) {
          ops.push({ type: "set", path: ref.path, data, merge: false });
          return this;
        },
        update(ref, data) {
          ops.push({ type: "update", path: ref.path, data });
          return this;
        },
        delete(ref) {
          ops.push({ type: "delete", path: ref.path });
          return this;
        },
        async commit() {
          await commitOps(ops);
        }
      };
    },
    async runTransaction(fn) {
      const ops = [];
      const tx = {
        async get(refOrQuery) {
          return refOrQuery.get();
        },
        set(ref, data, options = {}) {
          ops.push({ type: "set", path: ref.path, data, merge: options?.merge === true });
          return tx;
        },
        create(ref, data) {
          ops.push({ type: "set", path: ref.path, data, merge: false });
          return tx;
        },
        update(ref, data) {
          ops.push({ type: "update", path: ref.path, data });
          return tx;
        },
        delete(ref) {
          ops.push({ type: "delete", path: ref.path });
          return tx;
        }
      };
      const result = await fn(tx);
      await commitOps(ops);
      return result;
    }
  };
}
__name(createD1Firestore, "createD1Firestore");

// src/managed-worker.js
var { createManagedSchools } = import_managed_schools.default;
var { createCloudflareSync } = import_cloudflare_sync.default;
var cachedKey = "";
var cachedHandler = null;
function getManagedHandler(env) {
  const projectId = String(env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b").trim();
  const syncKey = String(env.SAARTHI_CF_SYNC_KEY || "").trim();
  const syncUrl = String(
    env.SAARTHI_CF_SYNC_URL || "https://vidya-saarthi-sync.vidya-saarthi-cscticket01.workers.dev"
  ).trim();
  const storageKey = String(env.SAARTHI_MANAGED_STORAGE_KEY || "").trim();
  const clientId = String(env.SAARTHI_GOOGLE_DESKTOP_CLIENT_ID || "").trim();
  const clientSecret = String(env.SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET || "").trim();
  const cacheKey = `${projectId}|${syncUrl}|${Boolean(syncKey)}|${Boolean(storageKey)}|${Boolean(clientId)}|${Boolean(clientSecret)}`;
  if (cachedHandler && cachedKey === cacheKey) return cachedHandler;
  const db = createD1Firestore(env.DB);
  const auth = {
    async verifyIdToken(token) {
      return verifyFirebaseIdToken(token, projectId);
    }
  };
  const messaging = {
    async sendEachForMulticast() {
      return { responses: [] };
    },
    async sendEach() {
      return { responses: [] };
    }
  };
  const syncFetch = env.SYNC_WORKER ? (input, init) => env.SYNC_WORKER.fetch(input, init) : fetch;
  const cloudflareSync = syncUrl && syncKey ? createCloudflareSync({
    url: syncUrl,
    key: syncKey,
    schools: [],
    fetchImpl: syncFetch
  }) : null;
  cachedHandler = createManagedSchools({
    projectId,
    auth,
    db,
    messaging,
    encryptionKey: storageKey,
    cloudflareSync,
    cloudflareAllDataEnabled: true,
    cloudflareAtomicSmallFiles: true,
    deviceManagementEnabled: true,
    deviceEnrollmentEnabled: true,
    googleOAuth: { clientId, clientSecret },
    scheduleHint: /* @__PURE__ */ __name(() => {
    }, "scheduleHint")
  });
  cachedKey = cacheKey;
  return cachedHandler;
}
__name(getManagedHandler, "getManagedHandler");

// src/index.js
var SCHOOL_ID_RE = /^vs-[a-f0-9]{32}$/;
var HEX64_RE = /^[a-f0-9]{64}$/;
var HEX32_RE = /^[a-f0-9]{32}$/;
var DAY_MS = 864e5;
var OTP_WINDOW_MS = 10 * 6e4;
var OTP_MAX_ATTEMPTS = 5;
var otpRateBuckets = /* @__PURE__ */ new Map();
function checkOtpRateLimit(ip, now = Date.now()) {
  const key = ip || "unknown";
  if (otpRateBuckets.size > 2e3) {
    for (const [k, v] of otpRateBuckets) {
      if (now - v.start > OTP_WINDOW_MS) otpRateBuckets.delete(k);
    }
  }
  const entry = otpRateBuckets.get(key);
  if (!entry || now - entry.start > OTP_WINDOW_MS) {
    otpRateBuckets.set(key, { start: now, count: 1 });
    return true;
  }
  entry.count += 1;
  return entry.count <= OTP_MAX_ATTEMPTS;
}
__name(checkOtpRateLimit, "checkOtpRateLimit");
function resetOtpRateLimitsForTests() {
  otpRateBuckets.clear();
}
__name(resetOtpRateLimitsForTests, "resetOtpRateLimitsForTests");
function json(status, body, origin, allowedOrigins) {
  const headers = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff"
  };
  if (origin && allowedOrigins.includes(origin)) {
    headers["access-control-allow-origin"] = origin;
    headers["vary"] = "Origin";
  }
  return new Response(JSON.stringify(body), { status, headers });
}
__name(json, "json");
function fail(status, message, code = void 0) {
  const err = new Error(message);
  err.status = status;
  if (code) err.code = code;
  throw err;
}
__name(fail, "fail");
async function sha256Hex(value) {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest)).map((b2) => b2.toString(16).padStart(2, "0")).join("");
}
__name(sha256Hex, "sha256Hex");
function randomHex(byteCount) {
  const bytes = new Uint8Array(byteCount);
  crypto.getRandomValues(bytes);
  return Array.from(bytes).map((b2) => b2.toString(16).padStart(2, "0")).join("");
}
__name(randomHex, "randomHex");
async function callPermanentD1(env, body, fetchImpl = fetch) {
  const url = String(env.SAARTHI_CF_D1_URL || "").trim();
  const key = String(env.SAARTHI_CF_D1_KEY || "").trim();
  if (!url || !key) {
    fail(503, "Cloudflare D1 backend credentials not configured");
  }
  const res = await fetchImpl(url, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-vidya-sync-key": key
    },
    body: JSON.stringify(body)
  });
  const data = await res.json();
  if (!res.ok || data?.success === false) {
    fail(res.status || 503, data?.message || "D1 request failed", data?.code);
  }
  return data;
}
__name(callPermanentD1, "callPermanentD1");
async function d1GetDoc(env, path, fetchImpl) {
  if (env.DB) {
    const row = await env.DB.prepare("SELECT data_json, version FROM permanent_docs WHERE path = ?").bind(path).first();
    return row ? { exists: true, path, data: JSON.parse(row.data_json), version: Number(row.version || 1) } : { exists: false, path, data: null, version: 0 };
  }
  const res = await callPermanentD1(env, { command: "get", path }, fetchImpl);
  return res?.doc?.exists ? res.doc : { exists: false, path, data: null, version: 0 };
}
__name(d1GetDoc, "d1GetDoc");
async function d1QueryCollection(env, collection, fetchImpl) {
  if (env.DB) {
    const { results } = await env.DB.prepare("SELECT doc_id, data_json FROM permanent_docs WHERE collection = ?").bind(collection).all();
    return (results || []).map((r) => ({ id: r.doc_id, ...JSON.parse(r.data_json) }));
  }
  const res = await callPermanentD1(env, { command: "query", collection }, fetchImpl);
  const docs = Array.isArray(res?.docs) ? res.docs : [];
  return docs.map((d) => ({ id: d.id, ...d.data || {} }));
}
__name(d1QueryCollection, "d1QueryCollection");
async function d1Commit(env, { checks = [], writes = [] }, fetchImpl) {
  if (env.DB) {
    const now = Date.now();
    const stmts = [];
    for (const w of writes) {
      const parts = w.path.split("/");
      const docId = parts[parts.length - 1];
      const collection = parts.slice(0, -1).join("/");
      if (w.op === "delete") {
        stmts.push(env.DB.prepare("DELETE FROM permanent_docs WHERE path = ?").bind(w.path));
      } else {
        let nextData = w.data || {};
        if (w.merge) {
          const existing = await env.DB.prepare("SELECT data_json FROM permanent_docs WHERE path = ?").bind(w.path).first();
          if (existing?.data_json) {
            nextData = { ...JSON.parse(existing.data_json), ...nextData };
          }
        }
        stmts.push(
          env.DB.prepare(
            `INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at)
             VALUES(?, ?, ?, ?, 1, ?)
             ON CONFLICT(path) DO UPDATE SET data_json = excluded.data_json, version = permanent_docs.version + 1, updated_at = excluded.updated_at`
          ).bind(w.path, collection, docId, JSON.stringify(nextData), now)
        );
      }
    }
    if (stmts.length) await env.DB.batch(stmts);
    return { success: true };
  }
  return callPermanentD1(env, { command: "commit", checks, writes }, fetchImpl);
}
__name(d1Commit, "d1Commit");
async function disableOrEnableAuthUser(env, authUid, disabled, deps) {
  if (!authUid) return;
  if (deps.updateAuthUser) {
    await deps.updateAuthUser(authUid, { disabled });
    return;
  }
  if (!env.SAARTHI_FIREBASE_ADMIN_JSON) {
    fail(503, "Firebase service account secret not configured in Worker");
  }
  const fetchImpl = deps.fetchImpl || fetch;
  const projectId = env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b";
  const accessToken = await mintServiceAccountAccessToken(env.SAARTHI_FIREBASE_ADMIN_JSON, { fetchImpl });
  await updateFirebaseAuthUser(accessToken, projectId, authUid, { disabled }, { fetchImpl });
}
__name(disableOrEnableAuthUser, "disableOrEnableAuthUser");
async function handleSchoolCloud(request, env, deps = {}) {
  const fetchImpl = deps.fetchImpl || fetch;
  const verifyToken = deps.verifyToken || ((t, p) => verifyFirebaseIdToken(t, p, { fetchImpl }));
  const url = new URL(request.url);
  const origin = request.headers.get("origin");
  const allowedOrigins = String(env.ALLOWED_ORIGINS || "").split(",").map((s) => s.trim()).filter(Boolean);
  if (origin && !allowedOrigins.includes(origin)) {
    return json(403, { success: false, message: "Origin is not allowed" }, null, allowedOrigins);
  }
  if (request.method === "OPTIONS" && url.pathname === "/school-cloud") {
    const headers = {
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-headers": "Authorization, Content-Type, X-Vidya-Device-Id, X-Vidya-Device-Credential",
      "cache-control": "no-store"
    };
    if (origin) {
      headers["access-control-allow-origin"] = origin;
      headers["vary"] = "Origin";
    }
    return new Response(null, { status: 204, headers });
  }
  if (request.method === "GET" && url.pathname === "/school-cloud/healthz") {
    return json(
      200,
      {
        service: "vidya-saarthi-school-cloud-cf",
        runtime: "cloudflare-workers",
        projectId: env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b",
        d1Configured: Boolean(env.DB || env.SAARTHI_CF_D1_URL && env.SAARTHI_CF_D1_KEY),
        aiConfigured: Boolean(env.AI),
        ready: true
      },
      origin,
      allowedOrigins
    );
  }
  if (request.method === "POST" && url.pathname === "/ai/help") {
    let aiBody;
    try {
      aiBody = await request.json();
    } catch {
      return json(400, { success: false, message: "Invalid JSON" }, origin, allowedOrigins);
    }
    const prompt = typeof aiBody?.prompt === "string" ? aiBody.prompt.trim() : "";
    if (!prompt || prompt.length > 1e3) {
      return json(400, { success: false, message: "Prompt must be 1\u20131000 characters" }, origin, allowedOrigins);
    }
    if (!env.AI) {
      return json(503, { success: false, message: "Workers AI binding not configured" }, origin, allowedOrigins);
    }
    const result = await env.AI.run("@cf/meta/llama-3.1-8b-instruct", {
      messages: [
        { role: "system", content: "You are Vidya Saarthi Help assistant. Answer concisely and accurately." },
        { role: "user", content: prompt }
      ],
      max_tokens: 300
    });
    return json(200, { success: true, reply: result?.response || "" }, origin, allowedOrigins);
  }
  if (request.method === "POST" && url.pathname === "/auth/login") {
    let loginBody;
    try {
      loginBody = await request.json();
    } catch {
      return json(400, { success: false, message: "Invalid JSON" }, origin, allowedOrigins);
    }
    const email = String(loginBody?.email || "").trim().toLowerCase();
    const password = String(loginBody?.password || "");
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !password) {
      return json(400, { success: false, message: "Valid email and password required" }, origin, allowedOrigins);
    }
    try {
      const accountDoc = await d1GetDoc(env, `cloudflare_auth_accounts/${email}`, fetchImpl);
      if (!accountDoc.exists || !accountDoc.data || accountDoc.data.disabled === true) {
        return json(401, { success: false, message: "Invalid email or password" }, origin, allowedOrigins);
      }
      const ok = await verifyPasswordPbkdf2(password, accountDoc.data.passwordHash);
      if (!ok) {
        return json(401, { success: false, message: "Invalid email or password" }, origin, allowedOrigins);
      }
      return json(
        200,
        {
          success: true,
          authProvider: "cloudflare_d1",
          uid: accountDoc.data.uid,
          schoolId: accountDoc.data.schoolId,
          email,
          role: accountDoc.data.role || "school_admin"
        },
        origin,
        allowedOrigins
      );
    } catch (e) {
      return json(e.status || 503, { success: false, message: e.message || "Auth unavailable" }, origin, allowedOrigins);
    }
  }
  if (request.method !== "POST" || url.pathname !== "/school-cloud") {
    return json(405, { success: false, message: "POST required" }, origin, allowedOrigins);
  }
  let body;
  try {
    body = await request.json();
  } catch {
    return json(400, { success: false, message: "Invalid JSON" }, origin, allowedOrigins);
  }
  const action = String(body?.action || "");
  if (action === "managed/license/activate" || action === "managed/licence/activate" || action === "license/activate") {
    const authHeader = request.headers.get("authorization") || "";
    const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
    if (!token) {
      return json(401, { success: false, message: "School authentication required" }, origin, allowedOrigins);
    }
    let verified;
    try {
      verified = await verifyToken(token, env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b");
    } catch {
      return json(401, { success: false, message: "Invalid or expired token" }, origin, allowedOrigins);
    }
    try {
      const schoolId2 = String(body?.schoolId || "");
      const key = String(body?.key || "").trim();
      if (!SCHOOL_ID_RE.test(schoolId2)) fail(400, "Invalid school ID");
      if (!/^VS-[A-F0-9]{32}$/i.test(key)) fail(400, "Invalid licence key format");
      const licenseHash = await sha256Hex(key.toUpperCase());
      const now = Date.now();
      const [licDoc, statusDoc, entDoc] = await Promise.all([
        d1GetDoc(env, `platform_licenses/${licenseHash}`, fetchImpl),
        d1GetDoc(env, `platform_license_status/${licenseHash}`, fetchImpl),
        d1GetDoc(env, `school_entitlements/${schoolId2}`, fetchImpl)
      ]);
      if (!licDoc.exists || !statusDoc.exists || licDoc.data?.schoolId !== schoolId2 || statusDoc.data?.schoolId !== schoolId2) {
        fail(404, "Licence key not found for this school");
      }
      if (licDoc.data?.revoked === true || statusDoc.data?.revoked === true) {
        fail(403, "Licence key has been revoked");
      }
      const expiresAt = Number(licDoc.data?.expiresAt || 0);
      if (!Number.isSafeInteger(expiresAt) || expiresAt <= now) {
        fail(403, "Licence key has expired");
      }
      await d1Commit(
        env,
        {
          writes: [
            { op: "set", path: `school_entitlements/${schoolId2}`, data: { activated: true, activatedAt: now, activatedBy: verified.uid, licenseHash, expiresAt }, merge: true },
            { op: "set", path: `platform_licenses/${licenseHash}`, data: { activated: true, activatedAt: now }, merge: true }
          ]
        },
        fetchImpl
      );
      return json(200, { success: true, schoolId: schoolId2, activated: true, expiresAt, licenseId: licenseHash, backend: "cloudflare_d1" }, origin, allowedOrigins);
    } catch (e) {
      return json(e.status || 503, { success: false, message: e.message || "Activation failed" }, origin, allowedOrigins);
    }
  }
  if (action === "managed/erase-school-data") {
    const authHeader = request.headers.get("authorization") || "";
    const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
    if (!token) {
      return json(401, { success: false, message: "School authentication required" }, origin, allowedOrigins);
    }
    let verified;
    try {
      verified = await verifyToken(token, env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b");
    } catch {
      return json(401, { success: false, message: "Invalid or expired token" }, origin, allowedOrigins);
    }
    try {
      const schoolId2 = String(body?.schoolId || "");
      if (!SCHOOL_ID_RE.test(schoolId2)) fail(400, "Invalid school ID");
      const [schoolDoc, memberDoc] = await Promise.all([
        d1GetDoc(env, `platform_schools/${schoolId2}`, fetchImpl),
        d1GetDoc(env, `school_memberships/${verified.uid}`, fetchImpl)
      ]);
      const ownsSchool = schoolDoc.exists && schoolDoc.data?.authUid === verified.uid || memberDoc.exists && memberDoc.data?.active === true && memberDoc.data?.schoolId === schoolId2;
      if (!ownsSchool) {
        fail(403, "Only the authenticated school owner can erase this school's data");
      }
      const now = Date.now();
      await d1Commit(
        env,
        {
          writes: [
            {
              op: "set",
              path: `platform_schools/${schoolId2}`,
              data: { folderId: null, storageReady: false, erasedAt: now },
              merge: true
            },
            {
              op: "set",
              path: `platform_audit/${randomHex(16)}`,
              data: { action, schoolId: schoolId2, actor: verified.uid, at: now },
              merge: false
            }
          ]
        },
        fetchImpl
      );
      if (env.DB) {
        await env.DB.prepare("DELETE FROM permanent_docs WHERE path LIKE ? OR path = ?").bind(`schools/${schoolId2}/%`, `school_data/${schoolId2}`).run();
      }
      return json(200, { success: true, schoolId: schoolId2, erased: true }, origin, allowedOrigins);
    } catch (e) {
      return json(e.status || 503, { success: false, message: e.message || "Cloud erase failed" }, origin, allowedOrigins);
    }
  }
  const mobileAction = String(body?.request?.action || "");
  if (action.startsWith("developer/managed/security/otp/") || action === "managed/mobile" && (mobileAction === "mobile_login_otp_email" || mobileAction === "mobile_login_otp_school")) {
    const clientIp = request.headers.get("cf-connecting-ip") || "";
    if (!checkOtpRateLimit(clientIp)) {
      return json(429, { success: false, code: "OTP_RATE_LIMITED", message: "Too many OTP requests. Wait 10 minutes." }, origin, allowedOrigins);
    }
  }
  if (action.startsWith("developer/managed/")) {
    const authHeader = request.headers.get("authorization") || "";
    const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
    if (!token) {
      return json(401, { success: false, message: "Developer authentication required" }, origin, allowedOrigins);
    }
    let verified;
    try {
      verified = await verifyToken(token, env.FIREBASE_PROJECT_ID || "saarthi-ai-df12b");
    } catch {
      return json(401, { success: false, message: "Invalid or expired token" }, origin, allowedOrigins);
    }
    if (verified.claims?.admin !== true && verified.claims?.developer !== true) {
      return json(403, { success: false, message: "Developer claim required" }, origin, allowedOrigins);
    }
    try {
      if (action === "developer/managed/create") {
        const email = String(body?.email || "").trim().toLowerCase();
        const name = String(body?.schoolName || "").trim();
        const password = body?.password;
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || name.length < 2 || name.length > 160) {
          fail(400, "School name and valid login email required");
        }
        if (typeof password !== "string" || password.length < 12 || password.length > 128) {
          fail(400, "Use an initial password of 12\u2013128 characters");
        }
        const existing = await d1GetDoc(env, `cloudflare_auth_accounts/${email}`, fetchImpl);
        if (existing.exists && existing.data && existing.data.disabled !== true) {
          fail(409, "This email already has an active Cloudflare login.", "EMAIL_ALREADY_EXISTS");
        }
        const now = Date.now();
        const schoolId2 = `vs-${randomHex(16)}`;
        const uid = `cf-${randomHex(16)}`;
        const passwordHash = await hashPasswordPbkdf2(password);
        await d1Commit(
          env,
          {
            writes: [
              {
                op: "set",
                path: `cloudflare_auth_accounts/${email}`,
                data: { uid, email, schoolId: schoolId2, role: "school_admin", passwordHash, disabled: false, createdAt: now },
                merge: false
              },
              {
                op: "set",
                path: `school_memberships/${uid}`,
                data: { schoolId: schoolId2, managed: true, role: "school_admin", active: true },
                merge: false
              },
              {
                op: "set",
                path: `schools/${schoolId2}`,
                data: { schoolId: schoolId2, ownerUid: uid, schoolName: name, architecture: "cloudflare-d1-v1" },
                merge: false
              },
              {
                op: "set",
                path: `platform_schools/${schoolId2}`,
                data: { schoolId: schoolId2, name, loginEmail: email, authUid: uid, managed: true, registrationState: "new", createdAt: now, trialStartedAt: now, blocked: false },
                merge: false
              },
              {
                op: "set",
                path: `school_entitlements/${schoolId2}`,
                data: { active: true, blocked: false, status: "trial", startsAt: now, expiresAt: now + 5 * DAY_MS },
                merge: false
              },
              {
                op: "set",
                path: `platform_audit/${randomHex(16)}`,
                data: { action, schoolId: schoolId2, actor: verified.uid, at: now, authProvider: "cloudflare_d1" },
                merge: false
              }
            ]
          },
          fetchImpl
        );
        return json(200, { success: true, schoolId: schoolId2, email, authProvider: "cloudflare_d1" }, origin, allowedOrigins);
      }
      if (action === "developer/managed/platform/dashboard") {
        const [schools, trials, licenses, receipts, complaints, summaries] = await Promise.all([
          d1QueryCollection(env, "platform_schools", fetchImpl),
          d1QueryCollection(env, "platform_school_trials", fetchImpl),
          d1QueryCollection(env, "platform_licenses", fetchImpl),
          d1QueryCollection(env, "platform_licence_receipts", fetchImpl),
          d1QueryCollection(env, "platform_complaints", fetchImpl),
          d1QueryCollection(env, "platform_school_summaries", fetchImpl)
        ]);
        return json(
          200,
          { success: true, backend: "cloudflare_d1", schools, trials, licenses, receipts, complaints, summaries },
          origin,
          allowedOrigins
        );
      }
      if ([
        "developer/managed/delete",
        "developer/managed/block",
        "developer/managed/disable",
        "developer/managed/licence",
        "developer/managed/licence/renew",
        "developer/managed/revoke",
        "developer/managed/delete-licence"
      ].includes(action)) {
        const id = String(body?.schoolId || "");
        if (!SCHOOL_ID_RE.test(id)) fail(400, "Invalid school ID");
        const now = Date.now();
        const [schoolDoc, entDoc] = await Promise.all([
          d1GetDoc(env, `platform_schools/${id}`, fetchImpl),
          d1GetDoc(env, `school_entitlements/${id}`, fetchImpl)
        ]);
        if (!schoolDoc.exists || !schoolDoc.data) fail(404, "School not found");
        const school = schoolDoc.data;
        const ent = entDoc.data || {};
        if (action === "developer/managed/delete") {
          await disableOrEnableAuthUser(env, school.authUid, true, deps);
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `school_entitlements/${id}`,
                  data: { active: false, blocked: true, sessionValidAfter: Math.floor(now / 1e3) },
                  merge: true
                },
                ...school.authUid ? [{ op: "set", path: `school_memberships/${school.authUid}`, data: { active: false }, merge: true }] : [],
                {
                  op: "set",
                  path: `platform_schools/${id}`,
                  data: { deletedAt: now, blocked: true, loginDisabled: true },
                  merge: true
                },
                {
                  op: "set",
                  path: `platform_audit/${randomHex(16)}`,
                  data: { action, schoolId: id, actor: verified.uid, at: now },
                  merge: false
                }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id }, origin, allowedOrigins);
        }
        if (action === "developer/managed/block" || action === "developer/managed/disable") {
          const blocked = body?.blocked === true;
          if (action.endsWith("/disable")) {
            await disableOrEnableAuthUser(env, school.authUid, blocked, deps);
          }
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `school_entitlements/${id}`,
                  data: { ...action.endsWith("/block") ? { blocked } : { active: !blocked }, sessionValidAfter: Math.floor(now / 1e3) },
                  merge: true
                },
                {
                  op: "set",
                  path: `platform_schools/${id}`,
                  data: action.endsWith("/disable") ? { loginDisabled: blocked } : { blocked },
                  merge: true
                },
                ...action.endsWith("/block") ? [
                  blocked ? { op: "set", path: `platform_school_blocks/${id}`, data: { blocked: true, at: now, actor: verified.uid }, merge: true } : { op: "delete", path: `platform_school_blocks/${id}` }
                ] : []
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id, blocked }, origin, allowedOrigins);
        }
        if (action === "developer/managed/licence") {
          if (!Number.isInteger(body?.days) || body.days < 1 || body.days > 3650) {
            fail(400, "Licence duration must be 1\u20133650 days");
          }
          const amount = body?.amount === void 0 ? 0 : Number(body.amount);
          if (!Number.isFinite(amount) || amount < 0 || amount > 1e8) {
            fail(400, "Invalid licence purchase amount");
          }
          if (school.deletedAt || school.blocked === true || school.loginDisabled === true || ent.blocked === true) {
            fail(403, "School is blocked or disabled");
          }
          const startsAt = body?.startsAt === void 0 ? now : Number(body.startsAt);
          if (!Number.isSafeInteger(startsAt) || startsAt < 0 || startsAt > now + 365 * DAY_MS) {
            fail(400, "Invalid licence start date");
          }
          if (ent.status !== "trial" && HEX64_RE.test(ent.licenseHash || "")) {
            const prev = await d1GetDoc(env, `platform_license_status/${ent.licenseHash}`, fetchImpl);
            if (prev.exists && prev.data?.schoolId === id && prev.data?.revoked === false && Number(prev.data?.expiresAt || 0) > now) {
              fail(409, "Existing active school licence must be renewed, not replaced", "LICENCE_RENEW_EXISTING");
            }
          }
          const key = `VS-${randomHex(16).toUpperCase()}`;
          const licenseHash = await sha256Hex(key);
          const expiresAt = startsAt + body.days * DAY_MS;
          const paid = body?.paid === true;
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `platform_licence_receipts/${licenseHash}`,
                  data: { type: "issue", schoolId: id, licenseId: licenseHash, days: body.days, amount, paid, at: now, expiresAt, actor: verified.uid },
                  merge: false
                },
                {
                  op: "set",
                  path: `platform_licenses/${licenseHash}`,
                  data: { schoolId: id, issuedAt: now, expiresAt, startsAt, revoked: false, paid, amount, keyHint: key.slice(-6), issuedBy: verified.uid },
                  merge: false
                },
                {
                  op: "set",
                  path: `platform_license_status/${licenseHash}`,
                  data: { schoolId: id, expiresAt, revoked: false },
                  merge: false
                },
                {
                  op: "set",
                  path: `school_entitlements/${id}`,
                  data: { status: paid ? "paid" : "licensed", startsAt, expiresAt, licenseHash, activated: false, lastRenewalId: null },
                  merge: true
                },
                {
                  op: "set",
                  path: `platform_schools/${id}`,
                  data: { activeLicenseHash: licenseHash, licenseId: licenseHash, licenseExpiresAt: expiresAt, purchased: paid },
                  merge: true
                }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, key, expiresAt }, origin, allowedOrigins);
        }
        if (action === "developer/managed/licence/renew") {
          if (!Number.isInteger(body?.days) || body.days < 1 || body.days > 3650) {
            fail(400, "Licence duration must be 1\u20133650 days");
          }
          if (!HEX32_RE.test(body?.renewalId || "")) {
            fail(400, "Unique licence renewal request required");
          }
          const amount = body?.amount === void 0 ? 0 : Number(body.amount);
          if (!Number.isFinite(amount) || amount < 0 || amount > 1e8) {
            fail(400, "Invalid licence purchase amount");
          }
          if (!entDoc.exists || ent.active !== true || ent.blocked === true || school.deletedAt || school.loginDisabled === true || school.managed !== true || school.blocked === true) {
            fail(403, "School is blocked or disabled");
          }
          const licenceId = ent.licenseHash;
          if (!HEX64_RE.test(licenceId || "") || ent.status === "trial" || (school.activeLicenseHash || school.licenseId) !== licenceId) {
            fail(409, "No current existing licence to renew; generate the first key instead");
          }
          const [licDoc, statusDoc, receiptDoc] = await Promise.all([
            d1GetDoc(env, `platform_licenses/${licenceId}`, fetchImpl),
            d1GetDoc(env, `platform_license_status/${licenceId}`, fetchImpl),
            d1GetDoc(env, `platform_licence_receipts/${body.renewalId}`, fetchImpl)
          ]);
          const l = licDoc.data;
          const s = statusDoc.data;
          if (!l || !s || l.schoolId !== id || s.schoolId !== id || l.revoked !== false || s.revoked !== false) {
            fail(409, "Existing licence was revoked or replaced; review the current school licence");
          }
          const paid = body?.paid === true;
          if (receiptDoc.exists && receiptDoc.data) {
            const rec = receiptDoc.data;
            if (rec.type !== "renew" || rec.schoolId !== id || rec.licenseId !== licenceId || rec.days !== body.days || rec.amount !== amount || rec.paid !== paid) {
              fail(409, "Renewal request already belongs to another transaction");
            }
            return json(200, { success: true, schoolId: id, renewed: true, unchanged: true, sameKey: true, licenseId: licenceId, expiresAt: rec.expiresAt, activated: ent.activated === true }, origin, allowedOrigins);
          }
          const prior = Number(l.expiresAt);
          if (!Number.isSafeInteger(prior) || prior <= now) {
            fail(409, "Expired licence cannot be extended. Generate a new school-bound key.");
          }
          const expiry = prior + body.days * DAY_MS;
          await d1Commit(
            env,
            {
              writes: [
                {
                  op: "set",
                  path: `platform_licence_receipts/${body.renewalId}`,
                  data: { type: "renew", schoolId: id, licenseId: licenceId, days: body.days, amount, paid, at: now, previousExpiresAt: prior, expiresAt: expiry, actor: verified.uid },
                  merge: false
                },
                {
                  op: "set",
                  path: `platform_licenses/${licenceId}`,
                  data: { expiresAt: expiry, paid, amount, renewedAt: now, renewedBy: verified.uid },
                  merge: true
                },
                { op: "set", path: `platform_license_status/${licenceId}`, data: { expiresAt: expiry, revoked: false }, merge: true },
                { op: "set", path: `school_entitlements/${id}`, data: { expiresAt: expiry, status: paid ? "paid" : "licensed", lastRenewalId: body.renewalId }, merge: true },
                { op: "set", path: `platform_schools/${id}`, data: { licenseExpiresAt: expiry, purchased: paid }, merge: true }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id, renewed: true, sameKey: true, licenseId: licenceId, expiresAt: expiry, activated: ent.activated === true }, origin, allowedOrigins);
        }
        if (action === "developer/managed/revoke" || action === "developer/managed/delete-licence") {
          await d1Commit(
            env,
            {
              writes: [
                { op: "set", path: `school_entitlements/${id}`, data: { expiresAt: 0, activated: false, licenseHash: null }, merge: true },
                ...ent.licenseHash ? [
                  { op: "set", path: `platform_license_status/${ent.licenseHash}`, data: { schoolId: id, expiresAt: 0, revoked: true }, merge: true },
                  action.endsWith("/delete-licence") ? { op: "delete", path: `platform_licenses/${ent.licenseHash}` } : { op: "set", path: `platform_licenses/${ent.licenseHash}`, data: { revoked: true, revokedAt: now, revokedBy: verified.uid }, merge: true }
                ] : [],
                { op: "set", path: `platform_schools/${id}`, data: { licenseExpiresAt: 0, activeLicenseHash: null, licenseId: null }, merge: true }
              ]
            },
            fetchImpl
          );
          return json(200, { success: true, schoolId: id }, origin, allowedOrigins);
        }
      }
    } catch (e) {
      return json(
        e.status || 503,
        { success: false, ...e.code ? { code: e.code } : {}, message: e.message || "Operation failed" },
        origin,
        allowedOrigins
      );
    }
  }
  if (typeof action === "string" && action.startsWith("managed/") && env.DB && env.SAARTHI_MANAGED_STORAGE_KEY && env.SAARTHI_CF_SYNC_KEY) {
    try {
      const headers = {};
      for (const [k, v] of request.headers.entries()) {
        headers[k.toLowerCase()] = v;
      }
      const handleManaged = getManagedHandler(env);
      const result = await handleManaged({ method: "POST", headers, body });
      return json(200, result, origin, allowedOrigins);
    } catch (e) {
      const status = [400, 401, 403, 404, 405, 409, 412, 413, 422, 429, 502, 503, 504].includes(e?.status) ? e.status : 503;
      return json(
        status,
        { success: false, ...e?.code ? { code: e.code } : {}, message: e?.message || "Managed school request failed" },
        origin,
        allowedOrigins
      );
    }
  }
  if (env.LEGACY_UPSTREAM_URL) {
    const forwardHeaders = new Headers();
    for (const [k, v] of request.headers.entries()) {
      const lower = k.toLowerCase();
      if (lower === "authorization" || lower.startsWith("x-vidya-") || lower.startsWith("x-saarthi-")) {
        forwardHeaders.set(k, v);
      }
    }
    forwardHeaders.set("content-type", "application/json");
    const upstream = await fetchImpl(env.LEGACY_UPSTREAM_URL, {
      method: "POST",
      headers: forwardHeaders,
      body: JSON.stringify(body)
    });
    const respHeaders = new Headers(upstream.headers);
    respHeaders.set("cache-control", "no-store");
    if (origin && allowedOrigins.includes(origin)) {
      respHeaders.set("access-control-allow-origin", origin);
      respHeaders.set("vary", "Origin");
    }
    return new Response(upstream.body, {
      status: upstream.status,
      statusText: upstream.statusText,
      headers: respHeaders
    });
  }
  return json(501, { success: false, message: "Action requires legacy upstream or D1 configuration" }, origin, allowedOrigins);
}
__name(handleSchoolCloud, "handleSchoolCloud");
var index_default = {
  fetch(request, env) {
    return handleSchoolCloud(request, env);
  }
};
export {
  index_default as default,
  handleSchoolCloud,
  resetOtpRateLimitsForTests
};
//# sourceMappingURL=index.js.map
