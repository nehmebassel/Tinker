// Stars (2026-12-21): one star each for parts, time and attempts; the best run per level is kept.
//   DB_PATH=:memory: GOOGLE_CLOUD_PROJECT=tinker-ci ADMIN_TOKEN=ci-admin npm test
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

if (!process.env.FIRESTORE_EMULATOR_HOST && process.env.DB_PATH !== ":memory:") throw new Error("Refusing to run: FIRESTORE_EMULATOR_HOST is not set.");
process.env.ADMIN_TOKEN = process.env.ADMIN_TOKEN || "test-admin";
const { createApp, db } = await import("../src/app.js");
const { starsFor, betterRun } = await import("../src/campaign.js");

const LEGACY = { "x-admin-token": process.env.ADMIN_TOKEN };
const level1 = JSON.parse(await readFile(new URL("../../game/levels/campaign/001.json", import.meta.url), "utf8"));
const PAR = level1.reference_solution.length;
const replays = [];
const fakeReplay = async (level, sol) => {
  replays.push(sol.length);
  const goal = JSON.stringify(sol) === JSON.stringify(level.reference_solution);
  return { ok: true, result: goal ? "goal" : "timeout", parts: sol.length, ticks: 600, hash: "h" + sol.length };
};
const fakeFcm = { async subscribe() { return { ok: true }; }, async unsubscribe() { return { ok: true }; }, async sendTopic() { return { ok: true, id: "x" }; }, async sendEach(m) { return m.map(() => ({ ok: true })); } };

let server, base;
before(async () => {
  for (const c of ["settings", "wallets", "ledger", "progress", "progress_levels", "progress_worlds", "devices", "ratelimits"]) {
    const s = await db.collection(c).get();
    await Promise.all(s.docs.map((d) => d.ref.delete()));
  }
  server = createApp({ replayFn: fakeReplay, fcm: fakeFcm }).listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
  // More replays a minute than the default 6: this file replays one level many times on purpose.
  assert.equal((await settings((cfg) => { cfg.server.replay_per_min = 60; })).status, 200);
});
after(() => server.close());

const j = async (method, path, body, headers = {}) => {
  const r = await fetch(base + path, { method, headers: { "content-type": "application/json", ...headers }, body: body ? JSON.stringify(body) : undefined });
  return { status: r.status, body: await r.json().catch(() => null) };
};
async function settings(fn) {
  const g = await j("GET", "/admin/economy", null, LEGACY);
  fn(g.body.config);
  return j("PUT", "/admin/economy", { config: g.body.config, version: g.body.version }, LEGACY);
}
const CFG = { star_time_s: 60, star_attempts: 1, two_star_slack: 1 };

test("starsFor: one star each for parts, time and attempts; never fewer than one", () => {
  const lv = { reference_solution: [1, 2, 3] };
  assert.deepEqual(starsFor(lv, { parts: 3, ms: 60000, attempts: 1 }, CFG), { stars: 3, parts_star: true, time_star: true, attempts_star: true });
  assert.deepEqual(starsFor(lv, { parts: 4, ms: 60001, attempts: 2 }, CFG), { stars: 1, parts_star: false, time_star: false, attempts_star: false });
  assert.equal(starsFor(lv, { parts: 4, ms: 1000, attempts: 2 }, CFG).stars, 1, "time only");
  assert.equal(starsFor(lv, { parts: 2, ms: 0, attempts: 1 }, CFG).stars, 2, "no time sent: no time star");
  for (const a of [0, 1000, 1.5, "1", undefined, null]) assert.equal(starsFor(lv, { parts: 3, ms: 1000, attempts: a }, CFG).attempts_star, false, "bad attempts " + a);
  assert.equal(starsFor(lv, { parts: 3, ms: 1000, attempts: 3 }, { ...CFG, star_attempts: 3 }).attempts_star, true);
  assert.equal(starsFor(lv, { parts: 3, ms: 20000, attempts: 1 }, { ...CFG, star_time_s: 10 }).time_star, false);
  // A level's own thresholds win: stars.three for parts, stars.time_s for time (whole seconds only).
  const own = { reference_solution: [1, 2, 3], stars: { three: 5, time_s: 10 } };
  assert.equal(starsFor(own, { parts: 5, ms: 10000, attempts: 1 }, CFG).stars, 3);
  assert.equal(starsFor(own, { parts: 5, ms: 10001, attempts: 1 }, CFG).time_star, false);
  assert.equal(starsFor({ reference_solution: [1], stars: { time_s: 2.5 } }, { parts: 1, ms: 30000 }, CFG).time_star, true, "a fractional time_s falls back to the console");
});

test("betterRun: more stars, then fewer parts, then less time (no time counts as slowest)", () => {
  assert.equal(betterRun({ stars: 1, parts: 9, ms: 0 }, undefined), true);
  assert.equal(betterRun({ stars: 2, parts: 9, ms: 0 }, { stars: 1, parts: 3, ms: 100 }), true);
  assert.equal(betterRun({ stars: 2, parts: 3, ms: 900 }, { stars: 2, parts: 4, ms: 100 }), true);
  assert.equal(betterRun({ stars: 2, parts: 3, ms: 900 }, { stars: 2, parts: 3, ms: 1000 }), true);
  assert.equal(betterRun({ stars: 2, parts: 3, ms: 1000 }, { stars: 2, parts: 3, ms: 1000 }), false);
  assert.equal(betterRun({ stars: 2, parts: 3, ms: 500 }, { stars: 2, parts: 3, ms: 0 }), true, "a stored row without a time loses to a timed run");
  assert.equal(betterRun({ stars: 1, parts: 2, ms: 10 }, { stars: 2, parts: 9, ms: 99999 }), false);
});

test("/progress/level: stars of this run, the best kept, attempts stored, shortcut only when nothing can improve", async () => {
  const D = "stars-device-0001", sol = level1.reference_solution;
  const post = (b) => j("POST", "/progress/level", { device_id: D, level: 1, solution: sol, name: "Sami", country: "LB", ...b });
  let r = await post({ ms: 90000, attempts: 3 });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual([r.body.stars, r.body.star_parts, r.body.star_time, r.body.star_attempts, r.body.improved], [1, true, false, false, true]);
  let row = (await db.collection("progress_levels").doc(`${D}_1`).get()).data();
  assert.deepEqual([row.stars, row.ms, row.attempts, row.parts], [1, 90000, 3, PAR]);
  r = await post({ ms: 5000, attempts: 3 });
  assert.deepEqual([r.body.stars, r.body.star_time, r.body.improved], [2, true, true]);
  r = await post({ ms: 200000, attempts: 1 });
  assert.deepEqual([r.body.stars, r.body.improved, r.body.star_attempts, r.body.star_time], [2, false, true, false], "2 stars again but slower: the best stays");
  assert.equal((await db.collection("progress_levels").doc(`${D}_1`).get()).data().ms, 5000);
  r = await post({ ms: 5000, attempts: 1 });
  assert.deepEqual([r.body.stars, r.body.improved], [3, true]);
  assert.equal(r.body.totals.stars, 3);
  r = await post({ ms: 4000, attempts: 1 });
  assert.equal(r.body.improved, true, "3 stars again, faster: kept");
  assert.equal((await db.collection("progress_levels").doc(`${D}_1`).get()).data().ms, 4000);
  const n = replays.length;
  r = await post({ ms: 4500, attempts: 2 });
  assert.deepEqual([r.body.improved, r.body.stars, r.body.coins_added], [false, 3, 0]);
  assert.equal(r.body.star_attempts, false, "this run's stars are still reported");
  r = await post({ attempts: 1 });
  assert.equal(r.body.improved, false);
  assert.equal(replays.length, n, "nothing to gain: no replay");
  r = await post({ ms: 3000, attempts: 1 });
  assert.equal(r.body.improved, true, "faster than the best: replayed and kept");
  assert.equal(replays.length, n + 1);
});

test("console: star_time_s and star_attempts change the rule, are validated and reach /config", async () => {
  const c = (await j("GET", "/config")).body.economy.campaign;
  assert.deepEqual([c.star_time_s, c.star_attempts], [60, 1]);
  assert.equal((await settings((cfg) => { cfg.campaign.star_time_s = 4; })).status, 400);
  assert.equal((await settings((cfg) => { cfg.campaign.star_time_s = 3601; })).status, 400);
  assert.equal((await settings((cfg) => { cfg.campaign.star_attempts = 0; })).status, 400);
  assert.equal((await settings((cfg) => { cfg.campaign.star_attempts = 51; })).status, 400);
  assert.equal((await settings((cfg) => { cfg.campaign.star_attempts = 3; cfg.campaign.star_time_s = 120; })).status, 200);
  assert.deepEqual([(await j("GET", "/config")).body.economy.campaign.star_attempts, (await j("GET", "/config")).body.economy.campaign.star_time_s], [3, 120]);
  const r = await j("POST", "/progress/level", { device_id: "stars-device-0002", level: 1, solution: level1.reference_solution, ms: 100000, attempts: 3 });
  assert.equal(r.body.stars, 3, "3 attempts and 100 s now earn every star");
  await settings((cfg) => { cfg.campaign.star_attempts = 1; cfg.campaign.star_time_s = 60; });
});
