// Push from the console, per-player pushes and admin attempt grants (2026-12-21).
//   DB_PATH=:memory: GOOGLE_CLOUD_PROJECT=tinker-ci ADMIN_TOKEN=ci-admin npm test
// Runs like the AWS machine: PUSH_ENABLED=false in the environment and no Google credentials, so push
// only comes on when the service account is pasted in the console. The FCM sender is a fake that uses
// the real credentials() check.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

if (!process.env.FIRESTORE_EMULATOR_HOST && process.env.DB_PATH !== ":memory:") throw new Error("Refusing to run: FIRESTORE_EMULATOR_HOST is not set.");
process.env.ADMIN_TOKEN = process.env.ADMIN_TOKEN || "test-admin";
process.env.PUSH_ENABLED = "false";
delete process.env.GOOGLE_APPLICATION_CREDENTIALS;
delete process.env.K_SERVICE;
delete process.env.FIREBASE_SERVICE_ACCOUNT;
const { createApp, db, publicId } = await import("../src/app.js");
const { fcm: realFcm, fillText } = await import("../src/push.js");
const { campaignScore } = await import("../src/campaign.js");
// These run against the in-memory store (the AWS shape: no Google credentials); the Firestore-emulator
// run of the suite (tools/ci_daily.sh) skips them, the "test" CI job runs them.
const AWS_SHAPE = process.env.DB_PATH === ":memory:";

const LEGACY = { "x-admin-token": process.env.ADMIN_TOKEN };
const level1 = JSON.parse(await readFile(new URL("../../game/levels/campaign/001.json", import.meta.url), "utf8"));
const calls = [];
const fakeFcm = {
  credentials: realFcm.credentials,
  async subscribe(token, topic) { calls.push(["sub", token, topic]); return token.endsWith("dead") ? { ok: false, error: "messaging/registration-token-not-registered" } : { ok: true }; },
  async unsubscribe(token, topic) { calls.push(["unsub", token, topic]); return { ok: true }; },
  async sendTopic(topic, msg, dry) { calls.push(["topic", topic, msg, dry]); return { ok: true, id: "projects/x/messages/1" }; },
  async sendEach(msgs) {
    for (const m of msgs) calls.push(["each", m]);
    return msgs.map((m) => (m.token.endsWith("dead") ? { ok: false, error: "messaging/registration-token-not-registered" } : { ok: true }));
  },
};
const fakeReplay = async (level, sol) => ({ ok: true, result: JSON.stringify(sol) === JSON.stringify(level.reference_solution) ? "goal" : "timeout", parts: sol.length, ticks: 600, hash: "h" });
const sent = (kind) => calls.filter((c) => c[0] === "each" && c[1].data.kind === kind).map((c) => c[1]);

let server, base, app;
before(async () => {
  if (!AWS_SHAPE) return;
  for (const c of ["settings", "wallets", "ledger", "referrals", "progress", "progress_levels", "progress_worlds", "devices", "daily", "push", "push_due", "admins", "admin_ops", "admin_audit", "ratelimits"]) {
    const s = await db.collection(c).get();
    await Promise.all(s.docs.map((d) => d.ref.delete()));
  }
  const fakeGenerate = async (date) => ({ ok: true, level: { ...level1, id: "d-" + date }, info: { template: "fake" } });
  app = createApp({ replayFn: fakeReplay, generateFn: fakeGenerate, fcm: fakeFcm });
  server = app.listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server?.close());

const j = async (method, path, body, headers = {}) => {
  const r = await fetch(base + path, { method, headers: { "content-type": "application/json", ...headers }, body: body ? JSON.stringify(body) : undefined });
  return { status: r.status, body: await r.json().catch(() => null) };
};
async function settings(fn) {
  const g = await j("GET", "/admin/economy", null, LEGACY);
  fn(g.body.config);
  return j("PUT", "/admin/economy", { config: g.body.config, version: g.body.version }, LEGACY);
}
const P1 = "push-device-0001", P2 = "push-device-0002", P3 = "push-device-0003", TEST = "test-user-0099";
const TOK1 = "tok1-" + "x".repeat(30), TOK2 = "tok2-" + "x".repeat(30) + "dead";
const SA = JSON.stringify({ type: "service_account", project_id: "gen-lang-client-0293187856", private_key_id: "k1",
  private_key: "-----BEGIN PRIVATE KEY-----\nMIIfakefakefake\n-----END PRIVATE KEY-----\n", client_email: "push@gen-lang-client-0293187856.iam.gserviceaccount.com" });

test("push is off with no credentials: tokens are kept, the Daily is skipped, the console says why", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  const st = (await j("GET", "/admin/push/status", null, LEGACY)).body;
  assert.equal(st.enabled, false);
  assert.match(st.reason, /no Firebase credentials/);
  assert.equal((await j("GET", "/push/config")).body.enabled, false);
  const r = await j("POST", "/push/register", { device_id: P1, token: TOK1, enabled: true });
  assert.equal(r.body.skipped, "push disabled");
  await j("POST", "/push/register", { device_id: P2, token: TOK2, enabled: true });
  assert.equal(calls.length, 0, "nothing is sent while push is off");
  assert.equal((await db.collection("devices").doc(P1).get()).data().fcm_token, TOK1, "the token waits for push to come on");
  await j("POST", "/admin/generate?days=1", null, LEGACY);
  assert.match((await j("POST", "/admin/notify", null, LEGACY)).body.skipped, /push disabled/);
  assert.equal((await j("POST", "/admin/push", { title: "Hi", body: "There", target: "all" }, LEGACY)).status, 409, "campaigns say push is off");
  // Deleting my data still works without push (no topic to leave).
  await db.collection("devices").doc("push-device-gone").set({ fcm_token: "tokgone-" + "x".repeat(30), push_enabled: true });
  assert.equal((await j("POST", "/me/delete", { device_id: "push-device-gone" })).status, 200);
});

test("pasting the service account turns push on (over PUSH_ENABLED=false) and subscribes the saved devices", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  assert.equal((await j("PUT", "/admin/push/secrets", { firebase_service_account: "{not json" }, LEGACY)).status, 400);
  assert.equal((await j("PUT", "/admin/push/secrets", { firebase_service_account: JSON.stringify({ project_id: "x" }) }, LEGACY)).status, 400);
  // Editors may not touch keys.
  await j("POST", "/admin/admins", { email: "ed@push.test", password: "editor-password-1", role: "editor" }, LEGACY);
  const ed = (await j("POST", "/admin/login", { email: "ed@push.test", password: "editor-password-1" })).body.token;
  assert.equal((await j("PUT", "/admin/push/secrets", { firebase_service_account: SA }, { authorization: "Bearer " + ed })).status, 403);
  const r = await j("PUT", "/admin/push/secrets", { firebase_service_account: SA, firebase_web_config: JSON.stringify({ apiKey: "web-key", projectId: "gen-lang-client-0293187856" }), fcm_vapid_key: "B" + "v".repeat(60) }, LEGACY);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.enabled, true);
  assert.match(r.body.reason, /console/);
  assert.equal(r.body.credentials, "console");
  assert.deepEqual([r.body.resubscribed.total, r.body.resubscribed.subscribed, r.body.resubscribed.failed], [2, 1, 1]);
  assert.ok(calls.some((c) => c[0] === "sub" && c[1] === TOK1));
  const dead = (await db.collection("devices").doc(P2).get()).data();
  assert.deepEqual([dead.fcm_token, dead.push_enabled], [undefined, false], "a dead token is dropped");
  const st = (await j("GET", "/admin/push/status", null, LEGACY)).body;
  assert.equal(st.secrets.firebase_service_account.project_id, "gen-lang-client-0293187856");
  assert.equal(st.secrets.firebase_service_account.source, "console");
  assert.match(st.secrets.fcm_vapid_key.masked, /^••••/);
  assert.equal(JSON.stringify(st).includes("PRIVATE KEY"), false, "the key never comes back");
  assert.equal(st.devices_with_push, 1);
  const pc = (await j("GET", "/push/config")).body;
  assert.deepEqual([pc.enabled, pc.web.apiKey, pc.vapidKey.length], [true, "web-key", 61]);
  // The masked value sent back by the page changes nothing; a second save does not resubscribe again.
  const again = await j("PUT", "/admin/push/secrets", { firebase_service_account: "••••abcd", fcm_vapid_key: "B" + "w".repeat(60) }, LEGACY);
  assert.equal(again.body.resubscribed, null);
  // Deleting the stored Stripe/ad keys leaves the Firebase keys in place.
  assert.equal((await j("DELETE", "/admin/secrets", null, LEGACY)).status, 200);
  assert.equal((await j("GET", "/admin/push/status", null, LEGACY)).body.enabled, true);
  // Registering now subscribes at once; the Daily goes out.
  await j("POST", "/push/register", { device_id: P3, token: "tok3-" + "x".repeat(30), enabled: true });
  assert.ok(calls.some((c) => c[0] === "sub" && c[1].startsWith("tok3")));
  assert.equal((await j("POST", "/admin/notify", null, LEGACY)).body.dry_run, false);
});

test("console switch: push off and on again subscribes once more; the daily push has its own switch", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  assert.equal((await settings((c) => { c.push.enabled = false; })).status, 200);
  const off = (await j("GET", "/admin/push/status", null, LEGACY)).body;
  assert.deepEqual([off.enabled, off.console_enabled], [false, false]);
  assert.equal((await j("POST", "/admin/push/resubscribe", null, LEGACY)).status, 409);
  const subs = calls.filter((c) => c[0] === "sub").length;
  assert.equal((await settings((c) => { c.push.enabled = true; })).status, 200);
  assert.equal(calls.filter((c) => c[0] === "sub").length - subs, 2, "P1 and P3 subscribed again when push came back");
  const rs = await j("POST", "/admin/push/resubscribe", null, LEGACY);
  assert.deepEqual([rs.status, rs.body.subscribed], [200, 2]);
  await settings((c) => { c.push.events.daily.on = false; });
  await db.collection("push").doc(new Date().toISOString().slice(0, 10)).delete();
  assert.match((await j("POST", "/admin/notify", null, LEGACY)).body.skipped, /switched off/);
  await settings((c) => { c.push.events.daily.on = true; });
});

test("push texts: validated, placeholders filled", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  assert.equal(fillText("{name} passed you, now #{rank} {x}", { name: "Rana", rank: 4 }), "Rana passed you, now #4 {x}");
  assert.equal((await settings((c) => { c.push.events.overtaken.title = ""; })).status, 400);
  assert.equal((await settings((c) => { c.push.events.attempts_granted.body = "x".repeat(241); })).status, 400);
  assert.equal((await settings((c) => { c.push.overtaken_max = 0; })).status, 400);
  assert.equal((await settings((c) => { c.push.events.attempts_granted.title = "Gift: {n} attempts"; })).status, 200);
});

test("test push to one player by public id; unknown players are refused", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  const r = await j("POST", "/admin/push/test", { player: publicId(P1) }, LEGACY);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual([r.body.ok, r.body.sent], [true, 1]);
  assert.equal(sent("test").at(-1).token, TOK1);
  assert.equal((await j("POST", "/admin/push/test", { player: "nobody-here" }, LEGACY)).status, 404);
  const none = await j("POST", "/admin/push/test", { player: P2 }, LEGACY);
  assert.deepEqual([none.body.ok, none.body.reason], [false, "no device with push on"]);
});

test("grant attempts: to listed players, test users, everyone, the active ones; pending on the wallet, ledger, push", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  for (const d of [P1, P2, P3, TEST]) await j("POST", "/wallet", { device_id: d });
  const bad = (b) => j("POST", "/admin/grant-attempts", b, LEGACY);
  assert.equal((await bad({ attempts: 0, target: "all" })).status, 400);
  assert.equal((await bad({ attempts: 101, target: "all" })).status, 400);
  assert.equal((await bad({ attempts: 2, target: "friends" })).status, 400);
  assert.equal((await bad({ attempts: 2, target: "players", players: [] })).status, 400);
  const r = await j("POST", "/admin/grant-attempts", { attempts: 5, target: "players", players: [publicId(P1), P2, "nobody"], note: "sorry for the bug", op: "op-grant-att-0001" }, LEGACY);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual([r.body.ok, r.body.granted, r.body.not_found, r.body.pushed], [true, 2, ["nobody"], 1]);
  const again = await j("POST", "/admin/grant-attempts", { attempts: 5, target: "players", players: [publicId(P1)], op: "op-grant-att-0001" }, LEGACY);
  assert.equal(again.body.replay, true, "the same op grants once");
  assert.equal((await j("POST", "/wallet", { device_id: P1 })).body.wallet.granted_attempts, 5);
  assert.equal((await j("POST", "/wallet", { device_id: P2 })).body.wallet.granted_attempts, 5);
  assert.equal((await j("POST", "/wallet", { device_id: P3 })).body.wallet.granted_attempts, 0);
  const msg = sent("attempts_granted").at(-1);
  assert.deepEqual([msg.token, msg.notification.title, msg.data.n], [TOK1, "Gift: 5 attempts", "5"]);
  const led = (await db.collection("ledger").where("type", "==", "admin_grant_attempts").get()).docs.map((x) => x.data());
  assert.equal(led.length, 2);
  assert.deepEqual([led[0].kind, led[0].attempts, led[0].note], ["attempts", 5, "sorry for the bug"]);
  assert.ok((await db.collection("admin_audit").get()).docs.some((x) => x.data().path === "/admin/grant-attempts"), "audited");

  const t = await j("POST", "/admin/grant-attempts", { attempts: 3, target: "test" }, LEGACY);
  assert.equal(t.body.granted, 1);
  assert.equal((await j("POST", "/wallet", { device_id: TEST })).body.wallet.granted_attempts, 3);
  const all = await j("POST", "/admin/grant-attempts", { attempts: 1, target: "all" }, LEGACY);
  assert.equal(all.body.granted, 3, "every real wallet, no test users");
  assert.equal((await j("POST", "/wallet", { device_id: TEST })).body.wallet.granted_attempts, 3);
  // A wallet untouched for 8 days, on a device not seen for 8 days, is not "active".
  const old = new Date(Date.now() - 8 * 86400000).toISOString();
  await db.collection("wallets").doc(P3).update({ updated_at: old, created_at: old });
  await db.collection("devices").doc(P3).set({ last_seen: old }, { merge: true });
  const act = await j("POST", "/admin/grant-attempts", { attempts: 1, target: "active_7d" }, LEGACY);
  assert.equal(act.body.granted, 2);
  assert.equal((await j("POST", "/wallet", { device_id: P1 })).body.wallet.granted_attempts, 7);
  assert.equal((await j("POST", "/wallet", { device_id: P3 })).body.wallet.granted_attempts, 1);
  // Capped at 999 pending.
  await db.collection("wallets").doc(P3).update({ granted_attempts: 990 });
  await j("POST", "/admin/grant-attempts", { attempts: 50, target: "players", players: [P3] }, LEGACY);
  assert.equal((await j("POST", "/wallet", { device_id: P3 })).body.wallet.granted_attempts, 999);
  // The event can be switched off.
  await settings((c) => { c.push.events.attempts_granted.on = false; });
  const quiet = await j("POST", "/admin/grant-attempts", { attempts: 1, target: "players", players: [P1] }, LEGACY);
  assert.deepEqual([quiet.body.granted, quiet.body.pushed], [1, 0]);
  await settings((c) => { c.push.events.attempts_granted.on = true; });
});

test("claim attempts: all pending at once, then 0; a retried op answers the same number", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  const before = (await j("POST", "/wallet", { device_id: P1 })).body.wallet.granted_attempts;
  assert.ok(before > 0);
  const a = await j("POST", "/wallet/claim-attempts", { device_id: P1, op: "claim-op-0001" });
  assert.equal(a.status, 200, JSON.stringify(a.body));
  assert.deepEqual([a.body.ok, a.body.attempts, a.body.replay, a.body.wallet.granted_attempts], [true, before, false, 0]);
  const b = await j("POST", "/wallet/claim-attempts", { device_id: P1, op: "claim-op-0001" });
  assert.deepEqual([b.body.attempts, b.body.replay], [before, true]);
  const c = await j("POST", "/wallet/claim-attempts", { device_id: P1, op: "claim-op-0002" });
  assert.equal(c.body.attempts, 0);
  assert.equal((await j("POST", "/wallet/claim-attempts", { device_id: "x" })).status, 400);
  const led = (await db.collection("ledger").where("type", "==", "claim_attempts").get()).docs.map((x) => x.data());
  assert.deepEqual(led.map((x) => [x.device_id, x.attempts]), [[P1, before]]);
});

test("attempts refilled: the game reports the time, the minute job pushes once and forgets it; 0 cancels", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  const now = Math.floor(Date.now() / 1000);
  assert.equal((await j("POST", "/push/attempts-refill", { device_id: P1, at: "soon" })).status, 400);
  assert.equal((await j("POST", "/push/attempts-refill", { device_id: P1, at: now + 40 * 86400 })).status, 400);
  assert.deepEqual((await j("POST", "/push/attempts-refill", { device_id: P1, at: now + 3600 })).body, { ok: true, at: now + 3600 });
  assert.equal((await db.collection("push_due").doc(P1).get()).data().at, now + 3600);
  let due = await j("POST", "/admin/push/due", null, LEGACY);
  assert.deepEqual([due.body.due, due.body.sent], [0, 0], "not yet");
  assert.deepEqual((await j("POST", "/push/attempts-refill", { device_id: P1, at: 0 })).body, { ok: true, at: 0 });
  assert.equal((await db.collection("push_due").doc(P1).get()).exists, false, "cancelled");
  await j("POST", "/push/attempts-refill", { device_id: P1, at: now + 3600 });
  await j("POST", "/push/attempts-refill", { device_id: P1, at: now - 5 });  // one row per device: the newest time wins
  const n = sent("attempts_refilled").length;
  due = await app.locals.push.tick();
  assert.deepEqual([due.due, due.sent], [1, 1]);
  assert.equal(sent("attempts_refilled").length - n, 1);
  assert.equal(sent("attempts_refilled").at(-1).notification.title, "Your attempts are back");
  assert.equal((await db.collection("push_due").doc(P1).get()).exists, false);
  assert.equal((await app.locals.push.tick()).due, 0, "sent once");
});

test("overtaken: players passed by a solve are told who and their rank, at most once an hour", { skip: !AWS_SHAPE && "needs the in-memory store" }, async () => {
  const V = "push-victim-0001", W = "push-victim-0002";
  await db.collection("devices").doc(V).set({ fcm_token: "tokV-" + "x".repeat(30), push_enabled: true, name: "Vera" });
  await db.collection("devices").doc(W).set({ fcm_token: "tokW-" + "x".repeat(30), push_enabled: true, name: "Wes" });
  await db.collection("progress").doc(V).set({ device_id: V, name: "Vera", country: "LB", solved: 1, parts: 9, stars: 1, verified: true, score: campaignScore(1, 1, 9) });
  // W is far ahead: not passed.
  await db.collection("progress").doc(W).set({ device_id: W, name: "Wes", country: "LB", solved: 9, parts: 9, stars: 27, verified: true, score: campaignScore(27, 9, 9) });
  const wait = async (fn) => { for (let i = 0; i < 50 && !fn(); i++) await new Promise((r) => setTimeout(r, 20)); return fn(); };
  const r = await j("POST", "/progress/level", { device_id: "push-solver-0001", level: 1, solution: level1.reference_solution, ms: 5000, attempts: 1, name: "Sol" });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.ok(await wait(() => sent("overtaken").length === 1), "one overtaken push");
  const m = sent("overtaken")[0];
  assert.equal(m.token, "tokV-" + "x".repeat(30));
  assert.equal(m.notification.title, "Sol passed you");
  assert.match(m.notification.body, /You are now #3\./, "Wes and Sol are ahead of Vera");
  assert.deepEqual([m.data.name, m.data.rank], ["Sol", "3"]);
  // A second solver passing Vera within the hour: no second push.
  await j("POST", "/progress/level", { device_id: "push-solver-0002", level: 1, solution: level1.reference_solution, ms: 5000, attempts: 1, name: "Tia" });
  await new Promise((r) => setTimeout(r, 300));
  assert.equal(sent("overtaken").length, 1);
});
