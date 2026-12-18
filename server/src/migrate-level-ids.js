// Campaign rebuild data move (2026-12-18, PR #14): old level NUMBERS -> stable level IDS.
// Run through scripts/migrate-level-ids.js (dry run unless --apply). Safe to run twice: rows that
// already carry level_id are left alone, keys already in the new form are kept.
//
//   wallets/{device}.rewarded          "c5" -> "c005" (the old number IS the old id); deduplicated
//   progress_levels/{device}_{old n}   kept level  -> progress_levels/{device}_{new n} with level, world, level_id
//                                      retired one -> progress_levels_retired/{device}_{old id} (kept for support)
//   progress / progress_worlds         recomputed for every device that changed (world numbers moved)
import { db } from "./db.js";
import { oldNumberTarget } from "./levelids.js";
import { recomputeProgress } from "./campaign.js";

const LEGACY_KEY = /^c(\d{1,2})$/;

export function migrateRewardKeys(rewarded) {
  const out = [];
  for (const k of rewarded || []) {
    const m = LEGACY_KEY.exec(k);
    const nk = m ? "c" + m[1].padStart(3, "0") : k;
    if (!out.includes(nk)) out.push(nk);
  }
  return out;
}

const better = (a, b) => (a.stars !== b.stars ? (a.stars > b.stars ? a : b) : a.parts <= b.parts ? a : b);

export async function migrateLevelIds({ apply = false, log = console.log } = {}) {
  const r = { apply, wallets_seen: 0, wallets_changed: 0, rows_seen: 0, rows_moved: 0, rows_same_number: 0, rows_retired: 0, rows_merged: 0, rows_already: 0, devices_recomputed: 0, plan: [] };

  // 1. Reward keys.
  const ws = await db.collection("wallets").get();
  for (const doc of ws.docs) {
    r.wallets_seen++;
    const cur = doc.data().rewarded || [];
    const next = migrateRewardKeys(cur);
    if (next.length === cur.length && next.every((k, i) => k === cur[i])) continue;
    r.wallets_changed++;
    r.plan.push({ op: "wallet", device: doc.id, from: cur.length, to: next.length });
    if (apply) await doc.ref.update({ rewarded: next });
  }

  // 2. Progress rows, per device (all old rows are read before any write, so an old row whose id is a
  // new row's id is never lost or written twice).
  const pl = db.collection("progress_levels");
  const all = await pl.get();
  const byDevice = new Map();
  for (const doc of all.docs) {
    r.rows_seen++;
    const x = doc.data();
    if (!byDevice.has(x.device_id)) byDevice.set(x.device_id, []);
    byDevice.get(x.device_id).push({ ref: doc.ref, id: doc.id, x });
  }
  for (const [device, rows] of byDevice) {
    const old = rows.filter((row) => !row.x.level_id);
    if (!old.length) { r.rows_already += rows.length; continue; }
    const fresh = new Map(rows.filter((row) => row.x.level_id).map((row) => [row.id, row.x]));
    r.rows_already += fresh.size;
    const targets = new Map();  // new doc id -> data
    const retired = [];
    for (const row of old) {
      const t = await oldNumberTarget(row.x.level);
      if (t.retired) { retired.push({ row, t }); continue; }
      const id = `${device}_${t.number}`;
      let data = { ...row.x, level: t.number, world: t.world, level_id: t.id, migrated_from: row.x.level };
      if (t.number === row.x.level) r.rows_same_number++; else r.rows_moved++;
      const seen = targets.get(id) || fresh.get(id);
      if (seen) { data = better(seen, data); r.rows_merged++; }
      targets.set(id, data);
    }
    r.rows_retired += retired.length;
    r.plan.push({ op: "progress", device, moved: targets.size, retired: retired.map((e) => e.t.id) });
    if (!apply) continue;
    const batch = db.batch();
    for (const { row, t } of retired) batch.set(db.collection("progress_levels_retired").doc(`${device}_${t.id}`), { ...row.x, level_id: t.id, replaced_by: t.replaced_by, retired_at: new Date().toISOString() });
    for (const row of old) if (!targets.has(row.id)) batch.delete(row.ref);
    for (const [id, data] of targets) batch.set(pl.doc(id), data);
    // World totals move with the level numbers: drop the device's old world rows, recompute writes the new ones.
    const pw = await db.collection("progress_worlds").where("device_id", "==", device).get();
    for (const d of pw.docs) batch.delete(d.ref);
    await batch.commit();
    await recomputeProgress(device);
    r.devices_recomputed++;
  }
  log(`${apply ? "APPLIED" : "DRY RUN"}: wallets ${r.wallets_changed}/${r.wallets_seen} changed; rows ${r.rows_seen} seen, ${r.rows_moved} moved, ${r.rows_same_number} same number, ${r.rows_merged} merged, ${r.rows_retired} retired, ${r.rows_already} already migrated; ${r.devices_recomputed} devices recomputed`);
  return r;
}
