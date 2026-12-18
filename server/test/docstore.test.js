// The SQLite document store used on the VM/AWS install (no Firestore). Runs without any emulator.
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DocStore, FieldValue } from "../src/docstore.js";

test("docstore: set/merge/update/create/delete and sentinels", async () => {
  const db = new DocStore(":memory:");
  const ref = db.collection("wallets").doc("a");
  await ref.set({ coins: 5, meta: { x: 1 } });
  await ref.set({ meta: { y: 2 } }, { merge: true });
  await ref.update({ coins: FieldValue.increment(3), "meta.x": FieldValue.delete() });
  assert.deepEqual((await ref.get()).data(), { coins: 8, meta: { y: 2 } });
  await assert.rejects(ref.create({ coins: 1 }), (e) => e.code === 6);
  await assert.rejects(db.collection("wallets").doc("nope").update({ a: 1 }), (e) => e.code === 5);
  await ref.delete();
  assert.equal((await ref.get()).exists, false);
});

test("docstore: where/orderBy/limit/endBefore/count like Firestore", async () => {
  const db = new DocStore(":memory:");
  const c = db.collection("scores");
  const rows = [["a", 3, 900], ["b", 2, 500], ["c", 2, 700], ["d", 1, 999], ["e", 2, 700]];
  for (const [id, parts, ms] of rows) await c.doc(id).set({ date: "2026-12-18", parts, ms });
  await c.doc("z").set({ date: "2026-12-17", parts: 1, ms: 1 });
  const q = c.where("date", "==", "2026-12-18").orderBy("parts", "asc").orderBy("ms", "asc");
  assert.deepEqual((await q.get()).docs.map((d) => d.id), ["d", "b", "c", "e", "a"]);
  assert.deepEqual((await q.limit(2).get()).docs.map((d) => d.id), ["d", "b"]);
  // Rank counting: how many are strictly better than (2 parts, 700 ms)?
  assert.equal((await q.endBefore(2, 700).count().get()).data().count, 2);
  assert.equal((await c.where("parts", ">=", 2).count().get()).data().count, 4);
});

test("docstore: transactions retry on conflict and stay consistent", async () => {
  const db = new DocStore(":memory:");
  const ref = db.collection("wallets").doc("w");
  await ref.set({ coins: 0 });
  await Promise.all(Array.from({ length: 20 }, () => db.runTransaction(async (tx) => {
    const s = await tx.get(ref);
    await new Promise((r) => setTimeout(r, Math.random() * 5));
    tx.update(ref, { coins: s.data().coins + 1 });
  })));
  assert.equal((await ref.get()).data().coins, 20);
});

test("docstore: nightly backup keeps the last N copies", async () => {
  const dir = mkdtempSync(join(tmpdir(), "tinker-db-"));
  const db = new DocStore(join(dir, "tinker.db"));
  await db.collection("daily").doc("2026-12-18").set({ date: "2026-12-18" });
  mkdirSync(join(dir, "backups"), { recursive: true });
  for (const d of ["2026-12-01", "2026-12-02", "2026-12-03"]) writeFileSync(join(dir, "backups", `tinker-${d}.db`), "old");
  const out = db.backup(2);
  assert.ok(out && out.endsWith(".db"));
  const kept = readdirSync(join(dir, "backups")).filter((f) => f.endsWith(".db")).sort();
  assert.equal(kept.length, 2);
  assert.ok(kept.includes(out.split("/").pop()));
  const copy = new DocStore(out);
  assert.equal((await copy.collection("daily").doc("2026-12-18").get()).exists, true);
});
