// Push notifications via Firebase Cloud Messaging (firebase-admin).
// Devices register their FCM token; the token is stored on devices/{id} and subscribed to one topic.
// The daily "puzzle is ready" message goes to the topic, so sending is one call whatever the audience.
// Per-player pushes ("automatic with every action", Bassel 2026-12-21) go to one device's token:
// attempts_granted, attempts_refilled, overtaken (texts and on/off in the console: economy.push.events).
//
// Credentials (2026-12-21): push never worked on the AWS machine because firebase-admin only used
// Google's Application Default Credentials, which exist on Cloud Run but not there, and the AWS compose
// file sets PUSH_ENABLED=false. Now the owner pastes the Firebase service account JSON in the console
// (settings/secrets.firebase_service_account) and push works with no env change. Order:
//   1. FIREBASE_SERVICE_ACCOUNT in the server environment (env wins, like every other secret)
//   2. the service account saved in the console
//   3. Application Default Credentials (Cloud Run, or GOOGLE_APPLICATION_CREDENTIALS)
// The web/Android client configs and the VAPID key follow the same env-first rule.
//
// Collections:
//   settings/secrets     + firebase_service_account, firebase_web_config, firebase_android_config, fcm_vapid_key
//   settings/push_state  {enabled}: the last effective state, to subscribe saved devices when push comes on
//   push_due/{device}    {at, kind}: one pending "attempts refilled" push per device (sent by the minute job)
import { createHash } from "node:crypto";
import { config } from "./config.js";
import { db, FieldValue } from "./db.js";
import { getEconomy } from "./economy.js";
import { isDeviceId } from "./validate.js";
import { ownerOnly } from "./admins.js";

const S = () => db.collection("settings");
const D = () => db.collection("devices");
const DUE = () => db.collection("push_due");

// ---------------------------------------------------------------- Firebase secrets
// key -> the config field holding its env value, the env name, how a saved value is checked
export const FIREBASE_SECRETS = {
  firebase_service_account: { env: "firebaseServiceAccountText", envName: "FIREBASE_SERVICE_ACCOUNT", check: checkServiceAccount },
  firebase_web_config: { env: "firebaseWebText", envName: "FIREBASE_WEB_CONFIG", check: checkJsonObject },
  firebase_android_config: { env: "firebaseAndroidText", envName: "FIREBASE_ANDROID_CONFIG", check: checkJsonObject },
  fcm_vapid_key: { env: "vapidKey", envName: "FCM_VAPID_KEY", check: (v) => (/^[A-Za-z0-9_=-]{20,200}$/.test(v) ? "" : "the VAPID key is the long key from Firebase → Cloud Messaging → Web Push certificates") },
};
function parseObj(v) { try { const o = JSON.parse(v); return o && typeof o === "object" && !Array.isArray(o) ? o : null; } catch { return null; } }
function checkJsonObject(v) { return parseObj(v) ? "" : "paste the JSON object (starts with {)"; }
function checkServiceAccount(v) {
  const o = parseObj(v);
  if (!o) return "paste the whole service account key file (JSON)";
  if (typeof o.client_email !== "string" || typeof o.private_key !== "string" || typeof o.project_id !== "string" || !o.private_key.includes("PRIVATE KEY")) {
    return "the service account JSON needs client_email, private_key and project_id";
  }
  return "";
}

let secretCache = { at: 0, v: null };
export function dropPushCache() { secretCache = { at: 0, v: null }; }
// {key: {value, source: "env" | "console" | ""}}. Cached 15 s like the console settings.
export async function firebaseSecrets() {
  if (secretCache.v && Date.now() - secretCache.at < 15000) return secretCache.v;
  const snap = await S().doc("secrets").get();
  const saved = snap.exists ? snap.data() : {};
  const out = {};
  for (const [k, d] of Object.entries(FIREBASE_SECRETS)) {
    if (config[d.env]) out[k] = { value: config[d.env], source: "env" };
    else if (typeof saved[k] === "string" && saved[k]) out[k] = { value: saved[k], source: "console" };
    else out[k] = { value: "", source: "" };
  }
  secretCache = { at: Date.now(), v: out };
  return out;
}
const mask = (v) => (v ? "••••" + String(v).slice(-4) : "");
// For the console: masked values, where each comes from, its env name; the service account's project and
// address (not secret) so the owner can see which key is in.
export async function firebaseSecretsView() {
  const s = await firebaseSecrets();
  const out = {};
  for (const [k, d] of Object.entries(FIREBASE_SECRETS)) out[k] = { masked: mask(s[k].value), source: s[k].source, env: d.envName };
  const sa = parseObj(s.firebase_service_account.value);
  if (sa) Object.assign(out.firebase_service_account, { project_id: sa.project_id, client_email: sa.client_email });
  return out;
}

// Google's own credentials: on Cloud Run (K_SERVICE), where Firestore is used through them, or a key file
// named by GOOGLE_APPLICATION_CREDENTIALS.
const adcAvailable = () => Boolean(process.env.GOOGLE_APPLICATION_CREDENTIALS || process.env.K_SERVICE || config.dbBackend === "firestore");

// ---------------------------------------------------------------- the sender
let _app = null, _key = "", _pending = null;
async function messaging() {
  const s = await firebaseSecrets();
  const sa = parseObj(s.firebase_service_account.value);
  // A new or changed service account gets a fresh named app; the old one is dropped.
  const key = sa ? "sa-" + createHash("sha256").update(sa.client_email + "\n" + sa.private_key).digest("hex").slice(0, 16) : "adc";
  if (_app && _key === key) return (await import("firebase-admin/messaging")).getMessaging(_app);
  if (_pending && _pending.key === key) return _pending.p;
  const p = (async () => {
    const { initializeApp, getApps, cert, deleteApp } = await import("firebase-admin/app");
    const { getMessaging } = await import("firebase-admin/messaging");
    if (_app && _key !== key) { const old = _app; _app = null; await deleteApp(old).catch(() => {}); }
    const name = "tinker-" + key;
    const app = getApps().find((a) => a.name === name) || (sa
      ? initializeApp({ credential: cert(sa), projectId: sa.project_id }, name)
      : initializeApp(config.project ? { projectId: config.project } : {}, name));
    _app = app; _key = key;
    return getMessaging(app);
  })();
  _pending = { key, p };
  try { return await p; } finally { _pending = null; }
}

// The real sender. Tests inject a fake with the same methods (a fake without credentials() counts as
// having credentials).
export const fcm = {
  // Which credentials a send would use: {ok, source: "env" | "console" | "adc" | ""}.
  async credentials() {
    const s = (await firebaseSecrets()).firebase_service_account;
    if (parseObj(s.value)) return { ok: true, source: s.source };
    return adcAvailable() ? { ok: true, source: "adc" } : { ok: false, source: "" };
  },
  async subscribe(token, topic) {
    const r = await (await messaging()).subscribeToTopic([token], topic);
    return { ok: r.failureCount === 0, error: r.errors?.[0]?.error?.code };
  },
  async unsubscribe(token, topic) {
    const r = await (await messaging()).unsubscribeFromTopic([token], topic);
    return { ok: r.failureCount === 0, error: r.errors?.[0]?.error?.code };
  },
  // Campaigns: one message per device token, up to 500 per call. Returns [{ok, error}] in order.
  async sendEach(messages, dryRun = false) {
    if (!messages.length) return [];
    const r = await (await messaging()).sendEach(messages, dryRun);
    return r.responses.map((x) => ({ ok: x.success, error: x.error?.code || "" }));
  },
  async sendTopic(topic, { title, body, data }, dryRun = false) {
    const id = await (await messaging()).send({
      topic,
      notification: { title, body },
      data,
      android: { priority: "normal", notification: { channelId: "daily" } },
      apns: { payload: { aps: { sound: "default" } } },
    }, dryRun);
    return { ok: true, id };
  },
};

// Is push on, and why (shown in the console's Push tab). The rule:
//   on = console push.enabled AND credentials exist (env/console service account, or Google's own)
//        AND the environment's PUSH_ENABLED is not "false" -- except that a service account saved in the
//        console wins over that env switch (the AWS docker files set PUSH_ENABLED=false because the
//        machine had no credentials; pasting the key in the console is all it takes now).
export async function pushState(sender = fcm) {
  const cfg = await getEconomy();
  const creds = typeof sender.credentials === "function" ? await sender.credentials() : { ok: true, source: "injected" };
  const base = { credentials: creds.source, console_enabled: cfg.push.enabled, env_enabled: config.pushEnabled };
  if (!cfg.push.enabled) return { ...base, enabled: false, reason: "switched off in the console (Push → Push notifications)" };
  if (!creds.ok) return { ...base, enabled: false, reason: "no Firebase credentials: paste the Firebase service account JSON in Push → Firebase keys" };
  if (!config.pushEnabled && creds.source !== "console") return { ...base, enabled: false, reason: "PUSH_ENABLED=false in the server environment; saving the service account in the console turns push on" };
  const from = { console: "the service account saved in the console", env: "the service account in the server environment", adc: "Google Cloud's own credentials", injected: "a test sender" }[creds.source];
  return { ...base, enabled: true, reason: "on, using " + from };
}

// FCM registration tokens are long opaque strings: letters, digits, : _ - .
const TOKEN_RE = /^[A-Za-z0-9:_\-.]{20,4096}$/;
export function isFcmToken(s) {
  return typeof s === "string" && TOKEN_RE.test(s);
}

// text: the console's push section ({daily_title, daily_body}); the env values are its defaults.
export function dailyMessage(date, dayNumber, text = {}) {
  return {
    title: text.daily_title || config.pushTitle,
    body: (text.daily_body || config.pushBody).replace("{day}", String(dayNumber)),
    data: { kind: "daily", date },
  };
}

// {name} in a console text -> vars.name. Unknown placeholders are left as written.
export function fillText(t, vars = {}) {
  return String(t).replace(/\{(\w+)\}/g, (m, k) => (vars[k] !== undefined && vars[k] !== null ? String(vars[k]) : m));
}
const DEAD_TOKEN = /registration-token-not-registered|invalid-registration-token/;

// ---------------------------------------------------------------- routes and helpers
export function mountPush(app, admin, { fcm: sender = fcm, rateLimited, publicId }) {
  const bad = (res, s, e) => res.status(s).json({ error: e });
  const state = () => pushState(sender);

  // One push to each device that has a token and push on. kind: an event of economy.push.events, or
  // "test" with its own text. Tokens FCM calls dead are removed. Answers {sent, failed, skipped, reason}.
  async function sendToDevices(ids, kind, vars = {}, text = null) {
    const out = { sent: 0, failed: 0, skipped: 0, reason: "" };
    const list = [...new Set(ids)].filter(isDeviceId);
    if (!list.length) return out;
    const st = await state();
    if (!st.enabled) return { ...out, skipped: list.length, reason: "push is off: " + st.reason };
    const cfg = await getEconomy();
    const ev = text || cfg.push.events[kind];
    if (!ev || ev.on === false || !ev.title) return { ...out, skipped: list.length, reason: `the "${kind}" push is switched off` };
    const docs = await db.getAll(...list.map((id) => D().doc(id)));
    const targets = docs.filter((x) => x.exists && x.data().fcm_token && x.data().push_enabled !== false && !x.data().test);
    out.skipped = list.length - targets.length;
    if (!targets.length) out.reason = "no device with push on";
    const data = { kind, ...Object.fromEntries(Object.entries(vars).map(([k, v]) => [k, String(v)])) };
    for (let i = 0; i < targets.length; i += 500) {
      const chunk = targets.slice(i, i + 500);
      const results = await sender.sendEach(chunk.map((x) => ({
        token: x.data().fcm_token,
        notification: { title: fillText(ev.title, vars), body: fillText(ev.body, vars) },
        data,
        android: { priority: "high", notification: { channelId: "daily" } },
        webpush: { fcmOptions: { link: "/" } },
      })));
      const batch = db.batch();
      let dead = 0;
      chunk.forEach((x, k) => {
        const r = results[k] || { ok: false, error: "no result" };
        if (r.ok) { out.sent++; return; }
        out.failed++;
        out.reason = String(r.error || "failed").slice(0, 120);
        // A token FCM says is dead will never work again: drop it (the game registers a new one).
        if (DEAD_TOKEN.test(String(r.error))) { dead++; batch.update(x.ref, { fcm_token: FieldValue.delete(), push_enabled: false }); }
      });
      if (dead) await batch.commit();
    }
    return out;
  }
  const sendToDevice = (id, kind, vars, text) => sendToDevices([id], kind, vars, text);

  // Every saved device with push on is (re)subscribed to the Daily topic: after the first key is pasted,
  // tokens registered while push was off start getting the Daily.
  async function resubscribeAll() {
    const s = await D().where("push_enabled", "==", true).get();
    const out = { total: 0, subscribed: 0, failed: 0, error: "" };
    for (const x of s.docs) {
      const tok = x.data().fcm_token;
      if (!tok || x.data().test) continue;
      out.total++;
      const r = await sender.subscribe(tok, config.pushTopic).catch((e) => ({ ok: false, error: String(e?.code || e?.message || e) }));
      await x.ref.update({ topic_ok: Boolean(r.ok) }).catch(() => {});
      if (r.ok) { out.subscribed++; continue; }
      out.failed++; out.error = String(r.error || "failed").slice(0, 120);
      if (DEAD_TOKEN.test(String(r.error))) await x.ref.update({ fcm_token: FieldValue.delete(), push_enabled: false });
    }
    return out;
  }

  // Push off -> on (a key pasted, the switch turned on): subscribe the saved devices once.
  async function checkTransition() {
    const st = await state();
    const ref = S().doc("push_state");
    const prev = (await ref.get()).data();
    let resub = null;
    if (st.enabled && !prev?.enabled) resub = await resubscribeAll();
    if (!prev || prev.enabled !== st.enabled) await ref.set({ enabled: st.enabled, reason: st.reason, at: new Date().toISOString(), ...(resub ? { resubscribed: resub } : {}) });
    return { ...st, resubscribed: resub };
  }

  // Due "attempts refilled" pushes (one row per device), sent and removed. Run every minute.
  async function runDue(now = Date.now()) {
    const s = await DUE().where("at", "<=", Math.floor(now / 1000)).limit(500).get();
    let sent = 0;
    for (const x of s.docs) {
      const r = await sendToDevice(x.data().device_id, x.data().kind || "attempts_refilled", {}).catch((e) => ({ sent: 0, reason: e?.message }));
      sent += r.sent || 0;
      // Removed even when push is off: a "your attempts are back" sent hours late helps nobody.
      await x.ref.delete();
    }
    return { due: s.size, sent };
  }
  async function tick() {
    await checkTransition();
    return runDue();
  }

  app.locals.push = { state, sendToDevice, sendToDevices, resubscribeAll, checkTransition, runDue, tick };

  // ---------------------------------------------------------------- public
  // Push client config for the web page and the Android plugin (both fetch it at runtime).
  app.get("/push/config", async (_req, res, next) => {
    try {
      const st = await state(), s = await firebaseSecrets();
      res.set("Cache-Control", "public, max-age=300");
      res.json({ enabled: st.enabled, web: parseObj(s.firebase_web_config.value), android: parseObj(s.firebase_android_config.value),
        vapidKey: s.fcm_vapid_key.value || null, topic: config.pushTopic });
    } catch (e) { next(e); }
  });

  // The game reports when this device's attempts refill (unix seconds); the server pushes "your attempts
  // are back" then. at = 0 cancels (the player bought or was given attempts meanwhile).
  app.post("/push/attempts-refill", async (req, res) => {
    const { device_id: d, at } = req.body || {};
    if (!isDeviceId(d)) return bad(res, 400, "bad device_id");
    if (rateLimited("pushdue:" + d)) return bad(res, 429, "slow down");
    const now = Math.floor(Date.now() / 1000);
    if (!Number.isInteger(at) || (at !== 0 && (at < now - 3600 || at > now + 31 * 86400))) return bad(res, 400, "bad at: unix seconds within 31 days, or 0");
    const ref = DUE().doc(d);
    if (at === 0) { await ref.delete(); return res.json({ ok: true, at: 0 }); }
    await ref.set({ device_id: d, kind: "attempts_refilled", at, updated_at: new Date().toISOString() });
    res.json({ ok: true, at });
  });

  // ---------------------------------------------------------------- admin
  admin.get("/push/status", async (_req, res) => {
    const st = await state();
    const withToken = (await D().where("push_enabled", "==", true).get()).docs.filter((x) => x.data().fcm_token && !x.data().test).length;
    res.json({ ...st, topic: config.pushTopic, devices_with_push: withToken, secrets: await firebaseSecretsView() });
  });
  // Owners only, always allowed (unlike ad and Stripe keys): without them push cannot work on a machine
  // outside Google Cloud. A value starting with •••• (the masked one sent back) is left as it is; null clears.
  admin.put("/push/secrets", ownerOnly, async (req, res) => {
    const upd = {};
    for (const [k, d] of Object.entries(FIREBASE_SECRETS)) {
      const v = req.body?.[k];
      if (v === null) { upd[k] = ""; continue; }
      if (typeof v !== "string" || !v.trim() || v.startsWith("••••")) continue;
      if (v.length > 20000) return bad(res, 400, k + " is too long");
      const err = d.check(v.trim());
      if (err) return bad(res, 400, err);
      upd[k] = v.trim();
    }
    if (!Object.keys(upd).length) return bad(res, 400, "nothing to save");
    await S().doc("secrets").set(upd, { merge: true });
    dropPushCache();
    const st = await checkTransition();
    res.json({ ok: true, ...st, secrets: await firebaseSecretsView() });
  });
  admin.post("/push/resubscribe", async (_req, res) => {
    const st = await state();
    if (!st.enabled) return bad(res, 409, "push is off: " + st.reason);
    res.json({ ok: true, ...(await resubscribeAll()) });
  });
  // A test push to one player (public id as the boards and the Players tab show it, or a device id).
  admin.post("/push/test", async (req, res) => {
    const p = String(req.body?.player || "").trim();
    if (!p) return bad(res, 400, "which player?");
    let id = "";
    for (const x of (await D().get()).docs) if (publicId(x.id) === p || x.id === p) { id = x.id; break; }
    if (!id) return bad(res, 404, "no device with that player id");
    const title = String(req.body?.title || "Tinker test").slice(0, 80), body = String(req.body?.body || "If you can read this, push works.").slice(0, 240);
    const r = await sendToDevice(id, "test", {}, { on: true, title, body });
    res.json({ ok: r.sent > 0, ...r });
  });
  // For servers without the in-process minute job (Cloud Run: a Cloud Scheduler job every minute).
  admin.post("/push/due", async (_req, res) => res.json({ ok: true, ...(await tick()) }));

  return app.locals.push;
}
