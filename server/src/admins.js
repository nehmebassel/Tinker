// Admin accounts (2026-12-18, Bassel item 34: "per-admin accounts with hashed passwords instead of one
// shared token"). Each admin signs in to /admin/ui with an email and a password; the server answers a
// signed session token (Authorization: Bearer ...). The shared ADMIN_TOKEN keeps working while the
// console setting admin.legacy_token_enabled is on, so the first owner can be created with it and the
// token retired afterwards (the console refuses to turn it off while no owner account exists).
//
// Collections:
//   admins/{email}       role (owner | editor), pw (scrypt), disabled, epoch (bumped to sign out everywhere)
//   admin_audit/{id}     every admin write: who, what, when, result (never the request body)
//
// Roles: an owner can do everything; an editor everything except admin accounts, secrets and audit.
import { scrypt as scryptCb, randomBytes, timingSafeEqual, createHmac } from "node:crypto";
import { promisify } from "node:util";
import { db } from "./db.js";
import { config } from "./config.js";
import { getEconomy } from "./economy.js";

const scrypt = promisify(scryptCb);
const A = () => db.collection("admins");
const AU = () => db.collection("admin_audit");
const EMAIL_RE = /^[^\s@/]{1,64}@[^\s@/]{1,190}\.[a-z]{2,24}$/i;
const ROLES = ["owner", "editor"];
const MIN_PW = 12;

export const normEmail = (e) => String(e || "").trim().toLowerCase();
export const isEmail = (e) => EMAIL_RE.test(e) && e.length <= 254;

export async function hashPassword(pw) {
  const salt = randomBytes(16);
  const h = await scrypt(String(pw), salt, 64, { N: 16384, r: 8, p: 1 });
  return `scrypt$16384$8$1$${salt.toString("base64")}$${h.toString("base64")}`;
}
export async function checkPassword(pw, stored) {
  const m = /^scrypt\$(\d+)\$(\d+)\$(\d+)\$([^$]+)\$([^$]+)$/.exec(String(stored || ""));
  if (!m) return false;
  const want = Buffer.from(m[5], "base64");
  const got = await scrypt(String(pw), Buffer.from(m[4], "base64"), want.length, { N: +m[1], r: +m[2], p: +m[3] });
  return got.length === want.length && timingSafeEqual(got, want);
}

// The key that signs sessions: ADMIN_SESSION_KEY, else derived from ADMIN_TOKEN. None: no sign-in.
function sessionKey() {
  if (config.adminSessionKey) return config.adminSessionKey;
  return config.adminToken ? createHmac("sha256", config.adminToken).update("tinker-admin-session").digest("hex") : "";
}
const b64 = (s) => Buffer.from(s).toString("base64url");
function sign(body) { return createHmac("sha256", sessionKey()).update(body).digest("base64url"); }

export function makeSession(email, epoch, hours) {
  const body = b64(JSON.stringify({ e: email, v: epoch, x: Date.now() + hours * 3600000 }));
  return body + "." + sign(body);
}

const adminCache = new Map();  // email -> { at, doc }
async function adminDoc(email, fresh = false) {
  const c = adminCache.get(email);
  if (!fresh && c && Date.now() - c.at < 30000) return c.doc;
  const s = await A().doc(email).get();
  const doc = s.exists ? s.data() : null;
  adminCache.set(email, { at: Date.now(), doc });
  return doc;
}

async function verifySession(tok) {
  if (!sessionKey()) return null;
  const [body, sig] = String(tok).split(".");
  if (!body || !sig) return null;
  const want = Buffer.from(sign(body)), got = Buffer.from(sig);
  if (want.length !== got.length || !timingSafeEqual(want, got)) return null;
  let p;
  try { p = JSON.parse(Buffer.from(body, "base64url").toString("utf8")); } catch { return null; }
  if (!p || typeof p.e !== "string" || !(p.x > Date.now())) return null;
  const a = await adminDoc(p.e);
  if (!a || a.disabled || (a.epoch || 0) !== p.v) return null;
  return { email: p.e, role: a.role };
}

// ---------------------------------------------------------------- lockout (wrong token or password)
const fails = new Map();
function lockState(ip, cfg) {
  const f = fails.get(ip) || { n: 0, t: Date.now() };
  if (Date.now() - f.t > cfg.server.admin_lockout_minutes * 60000) { f.n = 0; f.t = Date.now(); }
  return f;
}
function noteFail(ip, f) { f.n++; fails.set(ip, f); if (fails.size > 10000) fails.clear(); }

export async function adminGate(req, res, next) {
  if (!config.adminToken && !sessionKey()) return res.status(404).end();
  const cfg = await getEconomy();
  const ip = req.ip || "?";
  const f = lockState(ip, cfg);
  if (f.n >= cfg.server.admin_lockout_attempts) return res.status(429).json({ error: `too many attempts, wait ${cfg.server.admin_lockout_minutes} minutes` });
  const bearer = /^Bearer\s+(\S+)$/i.exec(req.get("authorization") || "");
  if (bearer) {
    const a = await verifySession(bearer[1]);
    if (a) { req.admin = a; return next(); }
    noteFail(ip, f);
    return res.status(401).json({ error: "signed out", relogin: true });
  }
  const tok = String(req.get("x-admin-token") || "");
  if (config.adminToken && tok) {
    const got = Buffer.from(tok), want = Buffer.from(config.adminToken);
    if (got.length === want.length && timingSafeEqual(got, want)) {
      if (!cfg.admin.legacy_token_enabled) return res.status(401).json({ error: "the shared admin token is turned off: sign in with your admin account" });
      req.admin = { email: "shared-token", role: "owner", legacy: true };
      return next();
    }
  }
  noteFail(ip, f);
  res.status(401).json({ error: "unauthorized" });
}

export function ownerOnly(req, res, next) {
  if (req.admin?.role === "owner") return next();
  res.status(403).json({ error: "owners only" });
}

// Records every admin write after it answers (never the body: it may hold a password or a key).
export function auditWrites(req, res, next) {
  if (req.method === "GET" || req.method === "HEAD") return next();
  res.on("finish", () => {
    AU().add({ ts: new Date().toISOString(), actor: req.admin?.email || "?", method: req.method, path: req.originalUrl.split("?")[0].slice(0, 200),
      status: res.statusCode, ip: req.ip || "" }).catch((e) => console.error("audit write failed", e?.message));
  });
  next();
}

export async function enabledOwners() {
  const s = await A().where("role", "==", "owner").get();
  return s.docs.filter((d) => !d.data().disabled).length;
}

// ---------------------------------------------------------------- routes
// login is mounted on the app (no gate); the rest on the gated admin router.
export function mountAdmins(app, admin) {
  app.post("/admin/login", async (req, res) => {
    if (!sessionKey()) return res.status(404).end();
    const cfg = await getEconomy();
    const ip = req.ip || "?";
    const f = lockState(ip, cfg);
    if (f.n >= cfg.server.admin_lockout_attempts) return res.status(429).json({ error: `too many attempts, wait ${cfg.server.admin_lockout_minutes} minutes` });
    const email = normEmail(req.body?.email), pw = req.body?.password;
    const a = isEmail(email) && typeof pw === "string" ? await adminDoc(email, true) : null;
    // The same answer for an unknown email and a wrong password.
    if (!a || a.disabled || !(await checkPassword(pw, a.pw))) { noteFail(ip, f); return res.status(401).json({ error: "wrong email or password" }); }
    await A().doc(email).update({ last_login: new Date().toISOString() });
    res.json({ ok: true, token: makeSession(email, a.epoch || 0, cfg.admin.session_hours), email, role: a.role,
      expires_at: new Date(Date.now() + cfg.admin.session_hours * 3600000).toISOString() });
  });

  admin.get("/me", (req, res) => res.json({ email: req.admin.email, role: req.admin.role, legacy: Boolean(req.admin.legacy) }));

  admin.get("/admins", ownerOnly, async (_req, res) => {
    const s = await A().get();
    res.json({ admins: s.docs.map((d) => { const x = d.data(); return { email: d.id, role: x.role, disabled: Boolean(x.disabled), created_at: x.created_at || "", created_by: x.created_by || "", last_login: x.last_login || "" }; }) });
  });
  admin.post("/admins", ownerOnly, async (req, res) => {
    const email = normEmail(req.body?.email), pw = req.body?.password, role = req.body?.role || "editor";
    if (!isEmail(email)) return res.status(400).json({ error: "bad email" });
    if (!ROLES.includes(role)) return res.status(400).json({ error: "role is owner or editor" });
    if (typeof pw !== "string" || pw.length < MIN_PW || pw.length > 200) return res.status(400).json({ error: `password: ${MIN_PW} to 200 characters` });
    try {
      await A().doc(email).create({ role, pw: await hashPassword(pw), disabled: false, epoch: 0, created_at: new Date().toISOString(), created_by: req.admin.email });
    } catch (e) {
      if (e?.code === 6) return res.status(409).json({ error: "that admin exists" });
      throw e;
    }
    res.status(201).json({ ok: true, email, role });
  });
  // An owner changes anyone; any admin can change their own password.
  admin.put("/admins/:email", async (req, res) => {
    const email = normEmail(req.params.email);
    const self = req.admin.email === email;
    if (req.admin.role !== "owner" && !self) return res.status(403).json({ error: "owners only" });
    const ref = A().doc(email);
    const cur = (await ref.get()).data();
    if (!cur) return res.status(404).json({ error: "no such admin" });
    const upd = {};
    const { password, role, disabled } = req.body || {};
    if (password !== undefined) {
      if (typeof password !== "string" || password.length < MIN_PW || password.length > 200) return res.status(400).json({ error: `password: ${MIN_PW} to 200 characters` });
      upd.pw = await hashPassword(password);
      upd.epoch = (cur.epoch || 0) + 1;  // a new password signs every old session out
    }
    if (role !== undefined || disabled !== undefined) {
      if (req.admin.role !== "owner") return res.status(403).json({ error: "owners only" });
      if (role !== undefined && !ROLES.includes(role)) return res.status(400).json({ error: "role is owner or editor" });
      const losesOwner = cur.role === "owner" && !cur.disabled && ((role !== undefined && role !== "owner") || disabled === true);
      if (losesOwner && (await enabledOwners()) <= 1) {
        const cfg = await getEconomy();
        if (!cfg.admin.legacy_token_enabled) return res.status(409).json({ error: "this is the last owner: add another owner first" });
      }
      if (role !== undefined) upd.role = role;
      if (disabled !== undefined) { upd.disabled = Boolean(disabled); upd.epoch = (cur.epoch || 0) + 1; }
    }
    if (!Object.keys(upd).length) return res.status(400).json({ error: "nothing to change" });
    await ref.update({ ...upd, updated_at: new Date().toISOString(), updated_by: req.admin.email });
    adminCache.delete(email);
    res.json({ ok: true });
  });
  admin.delete("/admins/:email", ownerOnly, async (req, res) => {
    const email = normEmail(req.params.email);
    const cur = (await A().doc(email).get()).data();
    if (!cur) return res.status(404).json({ error: "no such admin" });
    if (cur.role === "owner" && !cur.disabled && (await enabledOwners()) <= 1 && !(await getEconomy()).admin.legacy_token_enabled) {
      return res.status(409).json({ error: "this is the last owner: add another owner first" });
    }
    await A().doc(email).delete();
    adminCache.delete(email);
    res.json({ ok: true });
  });
  // Sign out everywhere (bumps the epoch every session carries).
  admin.post("/logout-all", async (req, res) => {
    if (req.admin.legacy) return res.json({ ok: true });
    const ref = A().doc(req.admin.email);
    const cur = (await ref.get()).data();
    await ref.update({ epoch: (cur?.epoch || 0) + 1 });
    adminCache.delete(req.admin.email);
    res.json({ ok: true });
  });
  admin.get("/audit", ownerOnly, async (req, res) => {
    const limit = Math.min(Math.max(parseInt(req.query.limit || "200", 10) || 200, 1), 1000);
    const s = await AU().orderBy("ts", "desc").limit(limit).get();
    res.json({ entries: s.docs.map((d) => d.data()) });
  });
}
