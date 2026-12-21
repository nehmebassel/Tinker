// Item 32/34/37/38/43 backend behaviour (server-work branch, 2026-12-18), against the Firestore emulator.
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8081 GOOGLE_CLOUD_PROJECT=tinker-ci ADMIN_TOKEN=ci-admin npm test
// The replay and the generator are fakes; test/godot.test.js covers the real verifier.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

if (!process.env.FIRESTORE_EMULATOR_HOST && process.env.DB_PATH !== ":memory:") throw new Error("Refusing to run: FIRESTORE_EMULATOR_HOST is not set.");
process.env.ADMIN_TOKEN = process.env.ADMIN_TOKEN || "test-admin";
// Env-first secrets: these are read at import, so they are set before the app loads. Test values only.
process.env.STRIPE_SECRET_KEY = "sk_test_envonly";
process.env.FACEBOOK_APP_SECRET = "fb-test-secret";
const { createApp, db } = await import("../src/app.js");
const { gameToday, addDays, setDayRule } = await import("../src/config.js");
const { durableLimited, setLimits } = await import("../src/ratelimit.js");

const LEGACY = { "x-admin-token": process.env.ADMIN_TOKEN };
const D1 = "be-device-0001", D2 = "be-device-0002", D3 = "be-device-0003";
const level1 = JSON.parse(await readFile(new URL("../../game/levels/campaign/001.json", import.meta.url), "utf8"));

const replays = [];
const fakeReplay = async (level, sol) => {
  replays.push(level.number ?? level.id);
  const goal = JSON.stringify(sol) === JSON.stringify(level.reference_solution);
  return { ok: true, result: goal ? "goal" : "timeout", parts: sol.length, ticks: 600, hash: "h" + sol.length };
};
let genMode = "ok";
const genCalls = [];
const fakeGenerate = async (date, salt) => {
  genCalls.push([date, salt]);
  if (genMode === "fail" || (genMode === "salt1" && salt < 1)) return { ok: false, error: "no level found", detail: "fake" };
  return { ok: true, level: { ...level1, id: "d-" + date }, info: { template: "fake" } };
};
const fbCalls = [];
const fakeFetch = async (url) => {
  fbCalls.push(String(url));
  const u = String(url);
  let body = {};
  if (u.includes("/debug_token")) body = { data: { is_valid: true, app_id: "1234567890", user_id: "777" } };
  else if (u.includes("/me/friends")) body = { data: [{ id: "888" }] };
  else if (u.includes("/me?")) body = { id: "777", name: "Rana" };
  return { ok: true, json: async () => body };
};

let server, base;
before(async () => {
  for (const c of ["settings", "wallets", "ledger", "referrals", "progress", "progress_levels", "progress_worlds", "scores", "devices",
    "daily", "friends", "accounts", "admins", "admin_ops", "admin_audit", "alerts", "ratelimits"]) {
    const s = await db.collection(c).get();
    await Promise.all(s.docs.map((d) => d.ref.delete()));
  }
  const app = createApp({ replayFn: fakeReplay, generateFn: fakeGenerate, fetchFn: fakeFetch });
  server = app.listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(async () => {
  server.close();
  setDayRule({ tz: "UTC", reset_hour: 0 });
  const s = await db.collection("settings").get();
  await Promise.all(s.docs.map((d) => d.ref.delete()));
});

const j = async (method, path, body, headers = {}) => {
  const r = await fetch(base + path, { method, headers: { "content-type": "application/json", ...headers }, body: body ? JSON.stringify(body) : undefined });
  const t = await r.text();
  let b; try { b = JSON.parse(t); } catch { b = t; }
  return { status: r.status, body: b };
};
// Change console settings the way the admin page does (with the version).
async function settings(fn, headers = LEGACY) {
  const g = await j("GET", "/admin/economy", null, headers);
  fn(g.body.config);
  const p = await j("PUT", "/admin/economy", { config: g.body.config, version: g.body.version }, headers);
  assert.equal(p.status, 200, JSON.stringify(p.body));
  return p.body;
}

test("config: game day, board size and the new public sections", async () => {
  const c = (await j("GET", "/config")).body;
  assert.equal(c.today, gameToday());
  assert.equal(c.day_offset_s, 0);
  assert.equal(c.board_size, 100);
  assert.equal(c.economy.tries.start, c.tries_limit);
  assert.equal(c.economy.tries.free_test_runs, false);
  assert.equal(c.economy.social.friends, true);
  assert.equal(c.economy.social.facebook_signin, false, "sign-in is off by default");
  assert.ok(c.economy.products.some((p) => p.id === "coins_200"));
  assert.deepEqual(c.economy.server, { today: c.today, day_offset_s: 0, board_size: 100, api_base_url: "", public_base_url: "" },
    "the server facts ride inside economy so the game needs no new hook");
});

test("day rule: the reset timezone and hour move the game date", async () => {
  await settings((cfg) => { cfg.day = { tz: "Pacific/Kiritimati", reset_hour: 0 }; });  // UTC+14
  const c = (await j("GET", "/config")).body;
  const want = new Intl.DateTimeFormat("en-CA", { timeZone: "Pacific/Kiritimati" }).format(new Date());
  assert.equal(c.today, want);
  assert.equal(c.day_offset_s, 14 * 3600);
  const bad = await j("GET", "/admin/economy", null, LEGACY);
  bad.body.config.day = { tz: "Mars/Olympus", reset_hour: 0 };
  assert.equal((await j("PUT", "/admin/economy", { config: bad.body.config }, LEGACY)).status, 400);
  await settings((cfg) => { cfg.day = { tz: "UTC", reset_hour: 0 }; });
  assert.equal((await j("GET", "/config")).body.today, new Date().toISOString().slice(0, 10));
});

test("PUT /admin/economy: a stale version is refused with the current config", async () => {
  const g = (await j("GET", "/admin/economy", null, LEGACY)).body;
  const first = await j("PUT", "/admin/economy", { config: g.config, version: g.version }, LEGACY);
  assert.equal(first.status, 200);
  const stale = await j("PUT", "/admin/economy", { config: g.config, version: g.version }, LEGACY);
  assert.equal(stale.status, 409);
  assert.equal(stale.body.version, g.version + 1);
  assert.ok(stale.body.config);
  // Scripts that send no version still save.
  assert.equal((await j("PUT", "/admin/economy", { config: g.config }, LEGACY)).status, 200);
});

test("generator: retries with a new salt, stores an alert when every try fails", async () => {
  const today = gameToday();
  genMode = "fail"; genCalls.length = 0;
  const r1 = (await j("POST", "/admin/generate?days=1", null, LEGACY)).body;
  assert.equal(r1.failed.length, 1);
  assert.deepEqual(genCalls.map((c) => c[1]), [0, 1, 2]);
  const al = (await j("GET", "/admin/alerts", null, LEGACY)).body.alerts;
  assert.equal(al[0].id, today);
  assert.equal(al[0].acknowledged, false);
  genMode = "salt1"; genCalls.length = 0;
  const r2 = (await j("POST", "/admin/generate?days=1", null, LEGACY)).body;
  assert.deepEqual(r2.made, [today]);
  assert.equal((await db.collection("daily").doc(today).get()).data().info.salt, 1);
  assert.equal((await j("GET", "/admin/alerts", null, LEGACY)).body.alerts.length, 0, "a later success clears the alert");
  genMode = "ok";
});

test("daily: tomorrow's level is not served early", async () => {
  const today = gameToday(), later = addDays(today, 2);
  await db.collection("daily").doc(later).set({ date: later, level: { ...level1, id: "d-" + later } });
  assert.equal((await j("GET", "/daily/" + later)).status, 404);
  assert.equal((await j("GET", "/daily/" + today)).status, 200);
});

test("score: elapsed_ms is checked against the replay", async () => {
  const today = gameToday();
  const sol = level1.reference_solution;
  const zero = await j("POST", "/score", { device_id: D1, date: today, solution: sol, elapsed_ms: 0 });
  assert.equal(zero.status, 400);
  const fast = await j("POST", "/score", { device_id: D1, date: today, solution: sol, elapsed_ms: 900 });
  assert.equal(fast.status, 400);
  // 1000 + 250 per part + 0.5 * 600 ticks at 60/s = 1000 + 250n + 5000
  assert.equal(fast.body.min_ms, 1000 + 250 * sol.length + 5000);
  const ok = await j("POST", "/score", { device_id: D1, date: today, solution: sol, elapsed_ms: 60000, name: "Lina", country: "LB" });
  assert.equal(ok.status, 201, JSON.stringify(ok.body));
});

test("rate limit: replays are counted in Firestore", async () => {
  setLimits({ replay_per_min: 2 });
  const key = "test:" + Date.now();
  assert.equal(await durableLimited(key), false);
  assert.equal(await durableLimited(key), false);
  assert.equal(await durableLimited(key), true);
  const docs = (await db.collection("ratelimits").where("key", "==", key).get()).docs;
  assert.equal(docs.length, 1);
  assert.equal(docs[0].data().n, 2, "the memory check stopped the third before Firestore");
  assert.ok(docs[0].data().expire_at, "TTL field for the Firestore TTL policy");
  setLimits({ replay_per_min: 6 });
});

test("daily board: test users hidden by default, friends pinned with their rank", async () => {
  const today = gameToday();
  await j("POST", "/admin/test-users", null, LEGACY);
  const hidden = (await j("GET", `/board/${today}?device_id=${D1}`)).body;
  assert.equal(hidden.rows.length, 1);
  assert.equal(hidden.me.rank, 1);
  assert.equal(hidden.board_size, 100);
  await settings((cfg) => { cfg.server.hide_test_users = false; cfg.server.board_cache_seconds = 0; cfg.server.board_size = 5; });
  const shown = (await j("GET", `/board/${today}?device_id=${D1}`)).body;
  assert.equal(shown.rows.length, 5);
  assert.equal(shown.board_size, 5);
  // A friend outside the top 5 still shows, with a real rank.
  await j("POST", "/wallet", { device_id: D1 });
  const code = (await j("GET", "/friends?device_id=" + D1)).body.code;
  assert.equal((await j("POST", "/friends/add", { device_id: D2, code })).body.result, "added");
  await j("POST", "/score", { device_id: D2, date: today, solution: level1.reference_solution, elapsed_ms: 999999, name: "Omar", country: "LB" });
  const withFriend = (await j("GET", `/board/${today}?device_id=${D1}`)).body;
  const f = withFriend.friends.find((x) => x.name === "Omar");
  assert.ok(f, JSON.stringify(withFriend.friends));
  assert.ok(f.rank > 5);
  await j("DELETE", "/admin/test-users", null, LEGACY);
  await settings((cfg) => { cfg.server.hide_test_users = true; cfg.server.board_size = 100; });
});

test("friends/add names the friend from their campaign progress when the device has no name", async () => {
  const DZ = "dev-zeina-friend-name";
  await j("POST", "/wallet", { device_id: DZ });
  assert.equal((await j("POST", "/progress/level", { device_id: DZ, level: 1, solution: level1.reference_solution, name: "Zeina", country: "LB" })).status, 200);
  const code = (await j("GET", "/friends?device_id=" + DZ)).body.code;
  const DY = "dev-yara-adds-zeina";
  await j("POST", "/wallet", { device_id: DY });
  const add = (await j("POST", "/friends/add", { device_id: DY, code })).body;
  assert.equal(add.friend.name, "Zeina", JSON.stringify(add));
  assert.equal((await j("POST", "/friends/add", { device_id: DY, code })).body.result, "already");
});

test("replay: a player's best verified solution by public id, no device id; share link opens /play", async () => {
  const { publicId } = await import("../src/app.js");
  const DR = "dev-replay-sharer-01";
  assert.equal((await j("POST", "/progress/level", { device_id: DR, level: 1, solution: level1.reference_solution, ms: 5000, attempts: 1, name: "Maya", country: "LB" })).status, 200);
  const pid = publicId(DR);
  const r = await j("GET", `/replay/${pid}/1`);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.player, pid);
  assert.equal(r.body.level, 1);
  assert.equal(r.body.name, "Maya");
  assert.equal(r.body.stars, 3);
  assert.deepEqual(r.body.solution, level1.reference_solution.map(({ part, x, y, rot }) => ({ part, x, y, rot })));
  assert.ok(!JSON.stringify(r.body).includes(DR), "the device id never leaves the server");
  assert.equal((await j("GET", `/replay/${pid}/2`)).status, 404, "no solve of that level");
  assert.equal((await j("GET", "/replay/not-an-id!/1")).status, 400);
  assert.equal((await j("GET", `/replay/${pid}/0`)).status, 400);
  const link = await fetch(`${base}/r/${pid}/1`, { redirect: "manual" });
  assert.equal(link.status, 302);
  assert.equal(link.headers.get("location"), `/play/?replay=${encodeURIComponent(pid + ".1")}`);
  assert.equal((await fetch(`${base}/r/bad/1`, { redirect: "manual" })).status, 404);
});

test("campaign: a verified level gives stars, world totals, a reward once, and legacy totals don't overwrite it", async () => {
  replays.length = 0;
  const r = await j("POST", "/progress/level", { device_id: D1, level: 1, solution: level1.reference_solution, ms: 5000, attempts: 1, name: "Lina", country: "LB" });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.stars, 3);
  assert.deepEqual([r.body.star_parts, r.body.star_time, r.body.star_attempts], [true, true, true]);
  assert.equal(r.body.totals.solved, 1);
  assert.equal(r.body.totals.stars, 3);
  assert.equal(replays.length, 1);
  const again = await j("POST", "/progress/level", { device_id: D1, level: 1, solution: level1.reference_solution, ms: 6000, attempts: 1 });
  assert.equal(again.body.improved, false);
  assert.equal(again.body.coins_added, 0, "first-solve coins once");
  assert.equal(replays.length, 1, "nothing to gain: no replay");
  assert.equal((await j("POST", "/progress/level", { device_id: D1, level: 1, solution: [] })).status, 422, "no proof, no progress");
  assert.equal((await j("POST", "/progress/level", { device_id: D1, level: 999, solution: [] })).status, 404);
  // The old endpoint cannot raise verified totals.
  await j("POST", "/progress", { device_id: D1, solved: 40, parts: 1, name: "Lina", country: "LB" });
  const b = (await j("GET", "/board-campaign?device_id=" + D1)).body;
  assert.equal(b.me.solved, 1);
  assert.equal(b.me.stars, 3);
  const w = (await j("GET", "/board-campaign?world=1&device_id=" + D1)).body;
  assert.equal(w.world, 1);
  assert.equal(w.me.stars, 3);
  const cty = (await j("GET", "/board-campaign?scope=country&country=LB&device_id=" + D1)).body;
  assert.ok(cty.rows.every((x) => x.country === "LB"));
  // D2 (a friend) appears on my campaign board's friends list.
  await j("POST", "/progress", { device_id: D2, solved: 2, parts: 4, name: "Omar", country: "LB" });
  const fb = (await j("GET", "/board-campaign?device_id=" + D1)).body;
  assert.ok(fb.friends.some((x) => x.name === "Omar"));
});

test("friends: mutual, removable, invite acceptance adds both", async () => {
  const mine = (await j("GET", "/friends?device_id=" + D2)).body;
  assert.equal(mine.friends.length, 1);
  assert.ok(mine.share.whatsapp.startsWith("https://wa.me/?text="));
  assert.ok(mine.share.facebook.startsWith("https://www.facebook.com/sharer"));
  const pid = mine.friends[0].player;
  assert.equal((await j("POST", "/friends/remove", { device_id: D2, player: pid })).status, 200);
  assert.equal((await j("GET", "/friends?device_id=" + D1)).body.friends.length, 0, "removal is mutual");
  const code = (await j("GET", "/friends?device_id=" + D1)).body.code;
  assert.equal((await j("POST", "/friends/add", { device_id: D1, code })).status, 400, "own code");
  await j("POST", "/wallet", { device_id: D3 });
  assert.equal((await j("POST", "/referral/claim", { device_id: D3, code })).status, 200);
  assert.equal((await j("GET", "/friends?device_id=" + D1)).body.friends.length, 1);
  await settings((cfg) => { cfg.social.friends = false; });
  assert.equal((await j("GET", "/friends?device_id=" + D1)).status, 403);
  await settings((cfg) => { cfg.social.friends = true; });
});

test("sign-in: off by default; Facebook links the account and friends who linked", async () => {
  assert.equal((await j("POST", "/auth/facebook", { device_id: D2, access_token: "x".repeat(30) })).status, 403);
  assert.equal((await j("POST", "/auth/playgames", { device_id: D2, server_auth_code: "x".repeat(30) })).status, 403);
  await settings((cfg) => { cfg.social.facebook_signin = true; cfg.social.facebook_app_id = "1234567890"; });
  assert.equal((await j("GET", "/config")).body.economy.social.facebook_signin, true);
  await db.collection("accounts").doc("fb_888").set({ provider: "fb", device_id: D3 });
  const r = await j("POST", "/auth/facebook", { device_id: D2, access_token: "x".repeat(30) });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.friends_added, 1);
  assert.equal((await db.collection("accounts").doc("fb_777").get()).data().device_id, D2);
  assert.ok(fbCalls.some((u) => u.includes("debug_token")));
  // Play Games needs its env secret, which this run does not set.
  await settings((cfg) => { cfg.social.play_games_signin = true; cfg.social.play_games_client_id = "123-abc.apps.googleusercontent.com"; cfg.social.facebook_signin = false; });
  assert.equal((await j("POST", "/auth/playgames", { device_id: D2, server_auth_code: "x".repeat(30) })).status, 403);
  await settings((cfg) => { cfg.social.play_games_signin = false; });
});

test("shop items: bought with coins once, owned in the wallet", async () => {
  await settings((cfg) => { cfg.products = cfg.products.map((p) => (p.id === "skin_hero_astro" ? { ...p, active: true } : p)); });
  await j("POST", "/admin/grant", { device_id: D1, coins: 1000, op: "be-grant-skin-0001" }, LEGACY);
  const buy = await j("POST", "/wallet/buy-item", { device_id: D1, product: "skin_hero_astro", expected_cost: 400 });
  assert.equal(buy.status, 200, JSON.stringify(buy.body));
  assert.ok(buy.body.wallet.owned.skins.includes("astro") || buy.body.wallet.owned.skins.length === 1);
  assert.equal((await j("POST", "/wallet/buy-item", { device_id: D1, product: "skin_hero_astro" })).status, 409);
  assert.equal((await j("POST", "/wallet/buy-item", { device_id: D1, product: "coins_200" })).status, 404);
});

test("admin ops are idempotent: a repeated grant or push with the same op runs once", async () => {
  const before = (await j("POST", "/wallet", { device_id: D3 })).body.wallet.coins;
  const a = await j("POST", "/admin/grant", { device_id: D3, coins: 7, op: "be-op-once-0001" }, LEGACY);
  const b = await j("POST", "/admin/grant", { device_id: D3, coins: 7, op: "be-op-once-0001" }, LEGACY);
  assert.equal(a.status, 200);
  assert.equal(b.body.replay, true);
  assert.equal((await j("POST", "/wallet", { device_id: D3 })).body.wallet.coins - before, 7);
  assert.equal((await j("POST", "/admin/grant", { device_id: D3, coins: 7, op: "bad op!" }, LEGACY)).status, 400);
  const m1 = await j("POST", "/admin/grant-many", { device_ids: [D3], coins: 3, op: "be-op-many-0001" }, LEGACY);
  const m2 = await j("POST", "/admin/grant-many", { device_ids: [D3], coins: 3, op: "be-op-many-0001" }, LEGACY);
  assert.equal(m1.status, 200, JSON.stringify(m1.body));
  assert.equal(m2.body.replay, true);
});

test("secrets: env wins, the Firestore copy is refused by default", async () => {
  const g = (await j("GET", "/admin/economy", null, LEGACY)).body;
  assert.equal(g.secrets.source.stripe_secret_key, "env");
  assert.equal(g.env.facebook_app_secret, true);
  assert.equal(JSON.stringify(g).includes("sk_test_envonly"), false, "never sent back in full");
  assert.equal((await j("PUT", "/admin/secrets", { stripe_secret_key: "sk_test_y" }, LEGACY)).status, 403);
});

test("admin accounts: hashed passwords, sessions, roles, legacy token switch, audit", async () => {
  const pw = "correct-horse-battery-9";
  assert.equal((await j("POST", "/admin/admins", { email: "Owner@Tinker.test", password: pw, role: "owner" }, LEGACY)).status, 201);
  assert.equal((await j("POST", "/admin/admins", { email: "ed@tinker.test", password: "short", role: "editor" }, LEGACY)).status, 400);
  assert.equal((await j("POST", "/admin/admins", { email: "ed@tinker.test", password: pw + "x", role: "editor" }, LEGACY)).status, 201);
  const stored = (await db.collection("admins").doc("owner@tinker.test").get()).data();
  assert.ok(stored.pw.startsWith("scrypt$"));
  assert.equal(JSON.stringify(stored).includes(pw), false);
  assert.equal((await j("POST", "/admin/login", { email: "owner@tinker.test", password: "wrong-password-xx" })).status, 401);
  const login = await j("POST", "/admin/login", { email: "owner@tinker.test", password: pw });
  assert.equal(login.status, 200);
  const OWNER = { authorization: "Bearer " + login.body.token };
  assert.equal((await j("GET", "/admin/me", null, OWNER)).body.role, "owner");
  const ed = await j("POST", "/admin/login", { email: "ed@tinker.test", password: pw + "x" });
  const EDITOR = { authorization: "Bearer " + ed.body.token };
  assert.equal((await j("GET", "/admin/economy", null, EDITOR)).status, 200);
  assert.equal((await j("GET", "/admin/admins", null, EDITOR)).status, 403);
  // An editor cannot change the admin section.
  const g = (await j("GET", "/admin/economy", null, EDITOR)).body;
  g.config.admin.legacy_token_enabled = false;
  assert.equal((await j("PUT", "/admin/economy", { config: g.config, version: g.version }, EDITOR)).status, 403);
  await settings((cfg) => { cfg.admin.legacy_token_enabled = false; }, OWNER);
  assert.equal((await j("GET", "/admin/stats", null, LEGACY)).status, 401);
  assert.equal((await j("GET", "/admin/stats", null, OWNER)).status, 200);
  // Sign out everywhere: the old session stops working.
  await j("POST", "/admin/logout-all", null, OWNER);
  assert.equal((await j("GET", "/admin/me", null, OWNER)).status, 401);
  const again = await j("POST", "/admin/login", { email: "owner@tinker.test", password: pw });
  const OWNER2 = { authorization: "Bearer " + again.body.token };
  const audit = (await j("GET", "/admin/audit", null, OWNER2)).body;
  assert.ok(audit.entries.some((e) => e.actor === "owner@tinker.test" && e.method === "PUT"));
  assert.equal(JSON.stringify(audit).includes(pw), false, "bodies are never logged");
  await settings((cfg) => { cfg.admin.legacy_token_enabled = true; }, OWNER2);
});
