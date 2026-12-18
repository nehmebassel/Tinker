// Stable campaign level ids (2026-12-18, campaign rebuild in PR #14).
//
// Level NUMBERS changed with the rebuild (64 levels in 6 worlds); every level keeps a stable ID
// ("cNNN") in levels/campaign/index.json (version 2). Ids c001..c040 are the 0.3.x levels: an old
// app's level number N IS id c%03d. New levels use c101 and up. Retired ids are listed in
// index.retired; a level that took an old one's place names it in "replaces".
//
// resolveLevel(number, levelId):
//   with levelId (app 0.4.0+): the id must name that number, else 400;
//   without (0.3.x): the number is an OLD number; a kept level maps to its new number, a retired or
//   replaced one answers 410 "update the app".
// rewardKey(id) is the wallet's rewarded key for a campaign level ("c031"); legacyRewardKey(id) is the
// key 0.3.x servers wrote for the same level ("c31"), so a level is never paid twice across the move.
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { config } from "./config.js";

export const ID_RE = /^c\d{3}$/;
let idx = null;

export async function campaignIndex() {
  if (!idx) {
    const j = JSON.parse(await readFile(join(config.gameDir, "levels", "campaign", "index.json"), "utf8"));
    const x = { byId: new Map(), byNumber: new Map(), retired: new Set(j.retired || []), replaced: new Map() };
    for (const w of j.worlds || []) for (const l of w.levels || []) {
      const e = { id: l.id, number: l.number, world: w.number, boss: !!l.boss };
      x.byId.set(l.id, e);
      x.byNumber.set(l.number, e);
      if (l.replaces) x.replaced.set(l.replaces, l.id);
    }
    idx = x;
  }
  return idx;
}

export function resetCampaignIndex() { idx = null; }

export async function resolveLevel(level, levelId) {
  if (!Number.isInteger(level) || level < 1 || level > 1000) return { status: 400, error: "bad level" };
  const x = await campaignIndex();
  if (levelId !== undefined && levelId !== null) {
    if (typeof levelId !== "string" || !ID_RE.test(levelId)) return { status: 400, error: "bad level_id" };
    const e = x.byId.get(levelId);
    if (!e || e.number !== level) return { status: 400, error: "level id and number disagree" };
    return { n: e.number, id: e.id, world: e.world };
  }
  const id = "c" + String(level).padStart(3, "0");
  const e = x.byId.get(id);
  if (x.retired.has(id) || x.replaced.has(id)) return { status: 410, error: "level retired, update the app" };
  if (!e) return { status: 404, error: "no such level" };
  return { n: e.number, id, world: e.world };
}

// Where an OLD (0.3.x) level number went: {id, number, world} for a kept level, {id, retired: true} else.
export async function oldNumberTarget(oldN) {
  const x = await campaignIndex();
  const id = "c" + String(oldN).padStart(3, "0");
  const e = x.byId.get(id);
  if (!e || x.retired.has(id) || x.replaced.has(id)) return { id, retired: true, replaced_by: x.replaced.get(id) || "" };
  return { id, number: e.number, world: e.world };
}

// "c5" -> "c005" style keys written before ids existed (old number == old id).
export const rewardKey = (id) => id;
export function legacyRewardKey(id) {
  const n = Number(id.slice(1));
  return n >= 1 && n <= 99 ? "c" + n : null;  // 0.3.x levels were c1..c40
}
export function alreadyRewarded(rewarded, id) {
  const r = rewarded || [];
  const legacy = legacyRewardKey(id);
  return r.includes(rewardKey(id)) || (legacy !== null && r.includes(legacy));
}
