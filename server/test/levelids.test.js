// Stable campaign level ids (campaign rebuild, PR #14), against the Firestore emulator:
// resolveLevel and 410s for 0.3.x numbers, rewards keyed by id (never paid twice across the move),
// replays by id, the validator's new goals and themes, and the migration script (dry run + apply).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

if (!process.env.FIRESTORE_EMULATOR_HOST && process.env.DB_PATH !== ":memory:") throw new Error("Refusing to run: FIRESTORE_EMULATOR_HOST is not set.");
process.env.ADMIN_TOKEN = process.env.ADMIN_TOKEN || "test-admin";
const { createApp, db, publicId } = await import("../src/app.js");
const { resolveLevel, oldNumberTarget, alreadyRewarded, legacyRewardKey } = await import("../src/levelids.js");
const { validLevel } = await import("../src/validate.js");
const { migrateLevelIds, migrateRewardKeys } = await import("../src/migrate-level-ids.js");

const lvl = async (n) => JSON.parse(await readFile(new URL(`../../levels/campaign/${String(n).padStart(3, "0")}.json`, import.meta.url), "utf8"));
const L6 = await lvl(6);  // new number 6 is the old level 5 (id c005)
const fakeReplay = async (level, sol) => {
  const goal = JSON.stringify(sol) === JSON.stringify(level.reference_solution);
  return { ok: true, result: goal ? "goal" : "timeout", parts: sol.length, ticks: 600, hash: "h" + sol.length };
};
const COLS = ["settings", "wallets", "ledger", "progress", "progress_levels", "progress_levels_retired", "progress_worlds", "devices", "ratelimits"];
const wipe = async () => { for (const c of COLS) { const s = await db.collection(c).get(); await Promise.all(s.docs.map((d) => d.ref.delete())); } };

let server, base;
before(async () => {
  await wipe();
  server = createApp({ replayFn: fakeReplay }).listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(async () => { server.close(); await wipe(); });
const j = async (method, path, body) => {
  const r = await fetch(base + path, { method, headers: { "content-type": "application/json" }, body: body ? JSON.stringify(body) : undefined });
  return { status: r.status, body: await r.json().catch(() => null) };
};

test("resolveLevel: ids for 0.4.0, old numbers mapped, retired and replaced ones 410, unknown 404", async () => {
  assert.deepEqual(await resolveLevel(6, "c005"), { n: 6, id: "c005", world: 1 });
  assert.equal((await resolveLevel(5, "c005")).status, 400, "id and number disagree");
  assert.equal((await resolveLevel(6, "x5")).status, 400, "bad id");
  assert.deepEqual(await resolveLevel(5), { n: 6, id: "c005", world: 1 }, "0.3.x level 5 is the new level 6");
  assert.equal((await resolveLevel(6)).status, 410, "old level 6 (c006) is retired");
  assert.equal((await resolveLevel(14)).status, 410, "old level 14 was replaced by c120");
  assert.equal((await resolveLevel(999)).status, 404);
  assert.equal((await resolveLevel(0)).status, 400);
  assert.deepEqual(await oldNumberTarget(14), { id: "c014", retired: true, replaced_by: "c120" });
});

test("reward keys: by id, and a 0.3.x key for the same level counts as paid", () => {
  assert.equal(legacyRewardKey("c005"), "c5");
  assert.equal(legacyRewardKey("c120"), null, "new levels never had a legacy key");
  assert.ok(alreadyRewarded(["c5"], "c005"));
  assert.ok(alreadyRewarded(["c005"], "c005"));
  assert.ok(!alreadyRewarded(["c6"], "c005"));
  assert.deepEqual(migrateRewardKeys(["c5", "c005", "c40", "x9", "c120"]), ["c005", "c040", "x9", "c120"]);
});

test("progress/level by id; a 0.3.x client's old number lands on the same level; no double reward", async () => {
  const D = "lid-device-0001";
  await j("POST", "/wallet", { device_id: D });
  const r = await j("POST", "/progress/level", { device_id: D, level: 6, level_id: "c005", solution: L6.reference_solution, name: "Rami", country: "LB" });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.level, 6);
  assert.equal(r.body.level_id, "c005");
  assert.ok(r.body.coins_added > 0);
  const row = (await db.collection("progress_levels").doc(`${D}_6`).get()).data();
  assert.equal(row.level_id, "c005");
  assert.equal(row.world, 1);
  assert.ok((await db.collection("wallets").doc(D).get()).data().rewarded.includes("c005"));
  const old = await j("POST", "/progress/level", { device_id: D, level: 5, solution: L6.reference_solution });
  assert.equal(old.status, 200, JSON.stringify(old.body));
  assert.equal(old.body.level, 6);
  assert.equal(old.body.coins_added, 0);
  assert.equal((await j("POST", "/progress/level", { device_id: D, level: 6, solution: [] })).status, 410, "0.3.x level 6 is retired");
  assert.equal((await j("POST", "/progress/level", { device_id: D, level: 5, level_id: "c005", solution: [] })).status, 400);
  assert.equal((await j("POST", "/wallet/earn", { device_id: D, reason: "campaign", level: 14, solution: [] })).status, 410);
});

test("a level paid under the 0.3.x key is not paid again by id", async () => {
  const D = "lid-device-0002";
  await j("POST", "/wallet", { device_id: D });
  await db.collection("wallets").doc(D).update({ rewarded: ["c5"] });
  const r = await j("POST", "/wallet/earn", { device_id: D, reason: "campaign", level: 6, level_id: "c005", solution: L6.reference_solution });
  assert.equal(r.status, 409, JSON.stringify(r.body));
  const p = await j("POST", "/progress/level", { device_id: D, level: 6, level_id: "c005", solution: L6.reference_solution });
  assert.equal(p.status, 200);
  assert.equal(p.body.coins_added, 0);
});

test("replay and share link take the level id too", async () => {
  const pid = publicId("lid-device-0001");
  const r = await j("GET", `/replay/${pid}/c005`);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.level, 6);
  assert.equal(r.body.level_id, "c005");
  assert.equal((await j("GET", `/replay/${pid}/6`)).body.level_id, "c005");
  assert.equal((await j("GET", `/replay/${pid}/c999`)).status, 400);
  const link = await fetch(`${base}/r/${pid}/c005`, { redirect: "manual" });
  assert.equal(link.status, 302);
  assert.equal(link.headers.get("location"), `/play/?replay=${encodeURIComponent(pid + ".6")}`);
});

test("validator: at_least and float goals, sandbox theme 0..6", async () => {
  const base = { id: "x", title: "T", fixed: [], tray: [{ part: "ball", count: 1 }], slots: 1, reference_solution: [{ part: "ball", x: 10, y: 10, rot: 0 }] };
  assert.equal(validLevel({ ...base, goal: { type: "at_least", index: 0, key: "pressure_pct", value: 200 } }), "");
  assert.equal(validLevel({ ...base, goal: { type: "at_least", index: 0, key: "Bad Key!", value: 200 } }), "bad goal");
  assert.equal(validLevel({ ...base, goal: { type: "float", index: 0 } }), "");
  for (const g of ["sensor", "glass", "bulb"]) assert.equal(validLevel({ ...base, goal: { type: "state", index: 0, key: g, value: true } }), "", g);
  assert.equal(validLevel({ ...base, goal: { type: "basket" }, theme: 6 }), "");
  assert.equal(validLevel({ ...base, goal: { type: "basket" }, theme: 0 }), "");
  assert.equal(validLevel({ ...base, goal: { type: "basket" }, theme: 7 }), "bad theme");
  assert.equal(validLevel({ ...base, goal: { type: "basket" }, theme: "3" }), "bad theme");
  assert.equal(validLevel({ ...base, goal: { type: "teleport" } }), "bad goal");
});

test("migration: dry run writes nothing; apply moves rows by id, retires old ones, rekeys rewards; twice is a no-op", async () => {
  await wipe();
  const D = "mig-device-0001", E = "mig-device-0002";
  const row = (d, n, stars, parts, world) => ({ device_id: d, player: publicId(d), level: n, world, parts, stars, hash: "h", ms: 1000, solution: [], verified_at: "2026-12-01T00:00:00Z" });
  // 0.3.x rows: old 5 (kept -> new 6), old 6 (retired), old 14 (replaced by c120), old 1 (kept, same number)
  await db.collection("progress_levels").doc(`${D}_5`).set(row(D, 5, 3, 3, 1));
  await db.collection("progress_levels").doc(`${D}_6`).set(row(D, 6, 2, 5, 1));
  await db.collection("progress_levels").doc(`${D}_14`).set(row(D, 14, 1, 7, 2));
  await db.collection("progress_levels").doc(`${D}_1`).set(row(D, 1, 3, 1, 1));
  await db.collection("progress_worlds").doc(`${D}_2`).set({ device_id: D, world: 2, solved: 1, parts: 7, stars: 1 });
  // E already played on 0.4.0: its row has level_id and must be left as it is
  await db.collection("progress_levels").doc(`${E}_6`).set({ ...row(E, 6, 3, 3, 1), level_id: "c005" });
  await db.collection("wallets").doc(D).set({ device_id: D, coins: 10, rewarded: ["c5", "c6", "c14", "c1", "c101"] });

  const dry = await migrateLevelIds({ apply: false, log: () => {} });
  assert.equal(dry.wallets_changed, 1);
  assert.equal(dry.rows_retired, 2);
  assert.equal((await db.collection("progress_levels").doc(`${D}_5`).get()).exists, true, "dry run wrote nothing");
  assert.deepEqual((await db.collection("wallets").doc(D).get()).data().rewarded, ["c5", "c6", "c14", "c1", "c101"]);

  const r = await migrateLevelIds({ apply: true, log: () => {} });
  assert.equal(r.rows_moved, 1);
  assert.equal(r.rows_same_number, 1);
  assert.equal(r.rows_retired, 2);
  assert.equal(r.devices_recomputed, 1);
  const six = (await db.collection("progress_levels").doc(`${D}_6`).get()).data();
  assert.equal(six.level_id, "c005");
  assert.equal(six.stars, 3, "the old level 5 row, not the retired level 6 row");
  assert.equal(six.migrated_from, 5);
  assert.equal((await db.collection("progress_levels").doc(`${D}_1`).get()).data().level_id, "c001");
  for (const gone of ["5", "14"]) assert.equal((await db.collection("progress_levels").doc(`${D}_${gone}`).get()).exists, false);
  const ret = await db.collection("progress_levels_retired").get();
  assert.deepEqual(ret.docs.map((d) => d.id).sort(), [`${D}_c006`, `${D}_c014`]);
  assert.equal(ret.docs.find((d) => d.id.endsWith("c014")).data().replaced_by, "c120");
  assert.deepEqual((await db.collection("wallets").doc(D).get()).data().rewarded, ["c005", "c006", "c014", "c001", "c101"]);
  const totals = (await db.collection("progress").doc(D).get()).data();
  assert.equal(totals.solved, 2);
  assert.equal(totals.stars, 6);
  assert.equal((await db.collection("progress_worlds").doc(`${D}_2`).get()).exists, false, "stale world row dropped");
  assert.equal((await db.collection("progress_worlds").doc(`${D}_1`).get()).data().solved, 2);
  assert.equal((await db.collection("progress_levels").doc(`${E}_6`).get()).data().migrated_from, undefined, "a 0.4.0 row is untouched");

  const again = await migrateLevelIds({ apply: true, log: () => {} });
  assert.equal(again.wallets_changed, 0);
  assert.equal(again.rows_moved + again.rows_retired + again.devices_recomputed, 0);
});
