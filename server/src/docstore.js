// A small Firestore-compatible document store on SQLite (node:sqlite, built into Node 22), so the
// Tinker API can run on any machine without Google Cloud (Dec 2026: moved to the AWS stack).
//
// It covers exactly the part of the @google-cloud/firestore API the server uses:
//   collection(name).doc(id?) / .add(data) / .where(f, op, v) / .orderBy(f, dir) / .limit(n)
//   .endBefore(...values) / .count().get() / .get()
//   ref.get() / .set(data, {merge}) / .update(paths) / .create(data) / .delete()
//   db.getAll(...refs), db.batch(), db.runTransaction(fn), FieldValue.increment / .delete
// Snapshots: exists, id, ref, data(), get(path); query snapshots: docs, size, empty, forEach.
// Errors use Firestore's gRPC codes (5 NOT_FOUND, 6 ALREADY_EXISTS, 10 ABORTED) so callers that
// check err.code behave the same.
//
// Storage: one table, docs(col, id, data JSON, ver). Filters and ordering run in SQL through
// json_extract, so a board query reads only its own rows. Transactions are optimistic like
// Firestore's: every read records the row version; commit re-checks them and retries the function.
import { DatabaseSync } from "node:sqlite";
import { mkdirSync, readdirSync, rmSync } from "node:fs";
import { dirname, join, basename } from "node:path";
import { randomBytes } from "node:crypto";

class Sentinel { constructor(kind, operand) { this.kind = kind; this.operand = operand; } }
export const FieldValue = {
  increment: (n) => new Sentinel("increment", Number(n) || 0),
  delete: () => new Sentinel("delete"),
  serverTimestamp: () => new Sentinel("serverTimestamp"),
};

const err = (code, message) => Object.assign(new Error(message), { code });
const AUTO = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
const autoId = () => { const b = randomBytes(20); let s = ""; for (const x of b) s += AUTO[x % AUTO.length]; return s; };
const isMap = (v) => v !== null && typeof v === "object" && !Array.isArray(v) && !(v instanceof Sentinel) && !(v instanceof Date);
const clone = (v) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v)));
const jsonPath = (field) => "$." + String(field).split(".").map((p) => `"${p.replace(/"/g, '""')}"`).join(".");

// Resolve sentinels against the current value at that spot.
function applyValue(cur, v) {
  if (v instanceof Sentinel) {
    if (v.kind === "increment") return (typeof cur === "number" ? cur : 0) + v.operand;
    if (v.kind === "serverTimestamp") return new Date().toISOString();
    return undefined; // delete
  }
  if (v instanceof Date) return v.toISOString();
  if (Array.isArray(v)) return v.map((x) => applyValue(undefined, x));
  if (isMap(v)) { const o = {}; for (const [k, x] of Object.entries(v)) { const r = applyValue(undefined, x); if (r !== undefined) o[k] = r; } return o; }
  return v;
}
function deepMerge(base, patch) {
  const out = isMap(base) ? { ...base } : {};
  for (const [k, v] of Object.entries(patch)) {
    if (isMap(v)) out[k] = deepMerge(out[k], v);
    else { const r = applyValue(out[k], v); if (r === undefined) delete out[k]; else out[k] = r; }
  }
  return out;
}
function setPath(obj, path, v) {
  const parts = path.split(".");
  let o = obj;
  for (let i = 0; i < parts.length - 1; i++) { if (!isMap(o[parts[i]])) o[parts[i]] = {}; o = o[parts[i]]; }
  const last = parts[parts.length - 1];
  const r = applyValue(o[last], v);
  if (r === undefined) delete o[last]; else o[last] = r;
}
function getPath(obj, path) {
  let o = obj;
  for (const p of String(path).split(".")) { if (!isMap(o)) return undefined; o = o[p]; }
  return o;
}
// SQLite has no boolean: json_extract returns 1/0 for true/false.
const bindable = (v) => (typeof v === "boolean" ? (v ? 1 : 0) : v instanceof Date ? v.toISOString() : v);

class DocSnapshot {
  constructor(ref, data) { this.ref = ref; this.id = ref.id; this._d = data; this.exists = data !== undefined; }
  data() { return this._d === undefined ? undefined : clone(this._d); }
  get(path) { return this._d === undefined ? undefined : clone(getPath(this._d, path)); }
}
class QuerySnapshot {
  constructor(docs) { this.docs = docs; this.size = docs.length; this.empty = docs.length === 0; }
  forEach(fn) { this.docs.forEach(fn); }
}

class DocRef {
  constructor(store, col, id) { this._s = store; this._col = col; this.id = id; this.path = `${col}/${id}`; this.parent = new Query(store, col); }
  async get() { return this._s._snap(this); }
  async set(data, opts) { this._s._write([{ op: "set", ref: this, data, merge: !!opts?.merge }]); return {}; }
  async update(...args) { this._s._write([{ op: "update", ref: this, data: updateArgs(args) }]); return {}; }
  async create(data) { this._s._write([{ op: "create", ref: this, data }]); return {}; }
  async delete() { this._s._write([{ op: "delete", ref: this }]); return {}; }
  collection() { throw new Error("subcollections are not supported by the SQLite store"); }
}
function updateArgs(args) {
  if (args.length === 1) return args[0];
  const o = {}; for (let i = 0; i + 1 < args.length; i += 2) o[args[i]] = args[i + 1]; return o;
}

class Query {
  constructor(store, col, q = { where: [], order: [], limit: null, endBefore: null }) { this._s = store; this._col = col; this._q = q; this.id = col; }
  _with(change) { return new Query(this._s, this._col, { ...this._q, ...change }); }
  where(field, op, value) {
    if (!["==", "!=", "<", "<=", ">", ">="].includes(op)) throw new Error(`where op ${op} is not supported`);
    return this._with({ where: [...this._q.where, { field, op, value }] });
  }
  orderBy(field, dir = "asc") { return this._with({ order: [...this._q.order, { field, dir: String(dir).toLowerCase() === "desc" ? "DESC" : "ASC" }] }); }
  limit(n) { return this._with({ limit: Math.max(0, Number(n) | 0) }); }
  endBefore(...values) { return this._with({ endBefore: values }); }
  count() { return { get: async () => { const n = this._s._count(this); return { data: () => ({ count: n }) }; } }; }
  async get() { return this._s._query(this); }
  doc(id) { return new DocRef(this._s, this._col, id === undefined ? autoId() : String(id)); }
  async add(data) { const ref = this.doc(); await ref.create(data); return ref; }
}

class WriteBatch {
  constructor(store) { this._s = store; this._ops = []; }
  set(ref, data, opts) { this._ops.push({ op: "set", ref, data, merge: !!opts?.merge }); return this; }
  update(ref, ...args) { this._ops.push({ op: "update", ref, data: updateArgs(args) }); return this; }
  create(ref, data) { this._ops.push({ op: "create", ref, data }); return this; }
  delete(ref) { this._ops.push({ op: "delete", ref }); return this; }
  async commit() { this._s._write(this._ops); this._ops = []; return []; }
}

class Transaction extends WriteBatch {
  constructor(store) { super(store); this._reads = new Map(); }
  _note(ref) { const k = ref.path; if (!this._reads.has(k)) this._reads.set(k, this._s._version(ref)); }
  async get(target) {
    if (target instanceof DocRef) { this._note(target); return this._s._snap(target); }
    const snap = this._s._query(target);
    for (const d of snap.docs) this._note(d.ref);
    return snap;
  }
  async getAll(...refs) { return refs.map((r) => { this._note(r); return this._s._snap(r); }); }
}

export class DocStore {
  constructor(file) {
    if (file !== ":memory:") mkdirSync(dirname(file), { recursive: true });
    this.file = file;
    this.sql = new DatabaseSync(file);
    this.sql.exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=5000;");
    this.sql.exec("CREATE TABLE IF NOT EXISTS docs (col TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, ver INTEGER NOT NULL DEFAULT 1, PRIMARY KEY (col, id)) WITHOUT ROWID");
    // Indexes for the hot board and admin queries (same fields as server/firestore.indexes.json).
    for (const [name, col, fields] of [
      ["scores_date", "scores", ["date", "parts", "ms"]],
      ["progress_score", "progress", ["verified", "score"]],
      ["worlds_score", "progress_worlds", ["world", "score"]],
      ["devices_seen", "devices", ["last_seen"]],
      ["daily_date", "daily", ["date"]],
    ]) {
      const cols = fields.map((f) => `json_extract(data, '${jsonPath(f)}')`).join(", ");
      this.sql.exec(`CREATE INDEX IF NOT EXISTS ix_${name} ON docs(col, ${cols}) WHERE col = '${col}'`);
    }
    this._get = this.sql.prepare("SELECT data, ver FROM docs WHERE col = ? AND id = ?");
    this._ver = this.sql.prepare("SELECT ver FROM docs WHERE col = ? AND id = ?");
    this._put = this.sql.prepare("INSERT INTO docs (col, id, data, ver) VALUES (?, ?, ?, 1) ON CONFLICT(col, id) DO UPDATE SET data = excluded.data, ver = docs.ver + 1");
    this._del = this.sql.prepare("DELETE FROM docs WHERE col = ? AND id = ?");
  }
  collection(name) { return new Query(this, String(name)); }
  batch() { return new WriteBatch(this); }
  async getAll(...refs) { return refs.map((r) => this._snap(r)); }
  async runTransaction(fn, { maxAttempts = 8 } = {}) {
    for (let attempt = 1; ; attempt++) {
      const tx = new Transaction(this);
      const result = await fn(tx);
      // Synchronous from here: nothing else runs between the version check and the writes.
      const stale = [...tx._reads].some(([path, ver]) => { const [c, ...rest] = path.split("/"); return this._version({ _col: c, id: rest.join("/") }) !== ver; });
      if (!stale) { this._write(tx._ops); return result; }
      if (attempt >= maxAttempts) throw err(10, "transaction aborted: too much contention");
      await new Promise((r) => setTimeout(r, Math.min(200, 5 * 2 ** attempt) * Math.random()));
    }
  }
  close() { this.sql.close(); }

  _version(ref) { const row = this._ver.get(ref._col, ref.id); return row ? row.ver : 0; }
  _read(ref) { const row = this._get.get(ref._col, ref.id); return row ? JSON.parse(row.data) : undefined; }
  _snap(ref) { return new DocSnapshot(ref, this._read(ref)); }
  _write(ops) {
    if (!ops.length) return;
    // Validate everything first so a failed create or update leaves nothing half-written.
    const staged = new Map();
    const cur = (ref) => (staged.has(ref.path) ? staged.get(ref.path).data : this._read(ref));
    for (const o of ops) {
      const before = cur(o.ref);
      let next;
      if (o.op === "delete") next = undefined;
      else if (o.op === "create") { if (before !== undefined) throw err(6, `ALREADY_EXISTS: ${o.ref.path}`); next = applyValue(undefined, o.data); }
      else if (o.op === "set") next = o.merge ? deepMerge(before, o.data) : applyValue(undefined, o.data);
      else { // update: keys are field paths
        if (before === undefined) throw err(5, `NOT_FOUND: ${o.ref.path}`);
        next = clone(before);
        for (const [k, v] of Object.entries(o.data)) setPath(next, k, v);
      }
      staged.set(o.ref.path, { ref: o.ref, data: next });
    }
    this.sql.exec("BEGIN IMMEDIATE");
    try {
      for (const { ref, data } of staged.values()) {
        if (data === undefined) this._del.run(ref._col, ref.id);
        else this._put.run(ref._col, ref.id, JSON.stringify(data));
      }
      this.sql.exec("COMMIT");
    } catch (e) { this.sql.exec("ROLLBACK"); throw e; }
  }
  _sql(query, select) {
    const { where, order, limit, endBefore } = query._q;
    const conds = ["col = ?"]; const args = [query._col];
    const ex = (f) => `json_extract(data, '${jsonPath(f)}')`;
    for (const w of where) {
      if (w.op === "!=") { conds.push(`${ex(w.field)} IS NOT NULL AND ${ex(w.field)} <> ?`); args.push(bindable(w.value)); continue; }
      const op = w.op === "==" ? "=" : w.op;
      if (w.value === null) { conds.push(w.op === "==" ? `json_type(data, '${jsonPath(w.field)}') = 'null'` : "0"); continue; }
      conds.push(`${ex(w.field)} ${op} ?`); args.push(bindable(w.value));
    }
    for (const o of order) conds.push(`${ex(o.field)} IS NOT NULL`);
    if (endBefore && order.length) {
      // Rows strictly before the cursor in the query's order: a lexicographic compare on the order fields.
      const ors = [];
      for (let i = 0; i < Math.min(order.length, endBefore.length); i++) {
        const parts = []; const a = [];
        for (let j = 0; j < i; j++) { parts.push(`${ex(order[j].field)} = ?`); a.push(bindable(endBefore[j])); }
        parts.push(`${ex(order[i].field)} ${order[i].dir === "ASC" ? "<" : ">"} ?`); a.push(bindable(endBefore[i]));
        ors.push(`(${parts.join(" AND ")})`); args.push(...a);
      }
      conds.push(`(${ors.join(" OR ")})`);
    }
    let s = `SELECT ${select} FROM docs WHERE ${conds.join(" AND ")}`;
    if (select !== "COUNT(*) AS n") {
      const ob = order.map((o) => `${ex(o.field)} ${o.dir}`);
      ob.push(`id ${order.length && order[order.length - 1].dir === "DESC" ? "DESC" : "ASC"}`);
      s += ` ORDER BY ${ob.join(", ")}`;
    }
    if (limit !== null && select !== "COUNT(*) AS n") s += ` LIMIT ${limit}`;
    return { s, args };
  }
  _query(query) {
    const { s, args } = this._sql(query, "id, data");
    const rows = this.sql.prepare(s).all(...args);
    return new QuerySnapshot(rows.map((r) => new DocSnapshot(new DocRef(this, query._col, r.id), JSON.parse(r.data))));
  }
  _count(query) {
    const { s, args } = this._sql(query, "COUNT(*) AS n");
    const q = query._q.limit !== null ? `SELECT MIN(n, ${query._q.limit}) AS n FROM (${s})` : s;
    return this.sql.prepare(q).get(...args).n;
  }

  // Nightly copy next to the database: VACUUM INTO makes a consistent file while the server runs.
  backup(keep = 7) {
    if (this.file === ":memory:") return null;
    const dir = join(dirname(this.file), "backups");
    mkdirSync(dir, { recursive: true });
    const out = join(dir, `${basename(this.file, ".db")}-${new Date().toISOString().slice(0, 10)}.db`);
    rmSync(out, { force: true });
    this.sql.exec(`VACUUM INTO '${out.replace(/'/g, "''")}'`);
    const old = readdirSync(dir).filter((f) => f.endsWith(".db")).sort().slice(0, -keep);
    for (const f of old) rmSync(join(dir, f), { force: true });
    return out;
  }
}
