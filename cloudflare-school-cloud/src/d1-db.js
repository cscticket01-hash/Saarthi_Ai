import { randomBytes } from "node:crypto";

function cloneJson(v) {
  return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
}

function normalizePath(raw) {
  return String(raw || "").replace(/^\/+|\/+$/g, "");
}

function autoDocId() {
  return randomBytes(15).toString("base64url").replace(/[-_]/g, "A").slice(0, 20);
}

function splitPath(path) {
  const norm = normalizePath(path);
  const idx = norm.lastIndexOf("/");
  if (idx <= 0 || idx === norm.length - 1) {
    throw new Error(`Invalid document path: ${path}`);
  }
  return { collection: norm.slice(0, idx), docId: norm.slice(idx + 1), path: norm };
}

class D1Snap {
  constructor(id, path, data) {
    this.id = id;
    this.ref = null;
    this._path = path;
    this.exists = data !== null && data !== undefined;
    this._data = data ? cloneJson(data) : undefined;
  }
  data() {
    return this._data ? cloneJson(this._data) : undefined;
  }
}

function applyFieldUpdate(base, patch) {
  const next = cloneJson(base || {});
  for (const [k, v] of Object.entries(patch || {})) {
    if (v && typeof v === "object" && v.__d1Delete === true) {
      delete next[k];
    } else if (v && typeof v === "object" && v.__d1Increment !== undefined) {
      next[k] = Number(next[k] || 0) + Number(v.__d1Increment);
    } else if (v && typeof v === "object" && v.__d1ServerTimestamp === true) {
      next[k] = Date.now();
    } else {
      next[k] = cloneJson(v);
    }
  }
  return next;
}

export function createD1Firestore(d1) {
  async function getRaw(path) {
    const norm = normalizePath(path);
    const row = await d1
      .prepare("SELECT data_json, version FROM permanent_docs WHERE path = ?")
      .bind(norm)
      .first();
    if (!row) return null;
    return { data: JSON.parse(row.data_json), version: Number(row.version || 1) };
  }

  async function queryRaw(collection, filters = [], limitCount = null) {
    const { results } = await d1
      .prepare("SELECT path, doc_id, data_json FROM permanent_docs WHERE collection = ?")
      .bind(normalizePath(collection))
      .all();
    let docs = (results || []).map((r) => ({
      id: r.doc_id,
      path: r.path,
      data: JSON.parse(r.data_json),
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
          d1
            .prepare(
              "INSERT INTO permanent_docs(path, collection, doc_id, data_json, version, updated_at) VALUES(?, ?, ?, ?, 1, ?) " +
                "ON CONFLICT(path) DO UPDATE SET data_json=excluded.data_json, version=permanent_docs.version+1, updated_at=excluded.updated_at",
            )
            .bind(path, collection, docId, JSON.stringify(finalData), now),
        );
      } else if (op.type === "update") {
        const prev = await getRaw(path);
        if (!prev) throw new Error(`Document not found: ${path}`);
        const finalData = applyFieldUpdate(prev.data, op.data);
        stmts.push(
          d1
            .prepare(
              "UPDATE permanent_docs SET data_json=?, version=version+1, updated_at=? WHERE path=?",
            )
            .bind(JSON.stringify(finalData), now, path),
        );
      }
    }
    if (stmts.length) await d1.batch(stmts);
  }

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
      },
    };
  }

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
      },
    };
  }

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
        },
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
        },
      };
      const result = await fn(tx);
      await commitOps(ops);
      return result;
    },
  };
}
