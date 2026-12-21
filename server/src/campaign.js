// Campaign progress and the campaign boards (2026-12-18, Bassel items 32, 34, 43).
//
// POST /progress/level: one solved campaign level with its solution. The server replays it on the
// shipped level (the proof, like a Daily score), works out the stars, keeps the player's best per
// level, totals stars per world and overall, and pays the first-solve coins. No client claim counts.
// POST /progress (the old way: the client sends its totals) is kept for installed apps; its totals
// count 1 star per solved level and are marked unverified. Console switch campaign.verified_only makes
// the boards count only verified progress.
//
// Boards: GET /board-campaign?device_id&scope=global|country&country=XX&world=N
//   order: stars, then levels solved, then fewer parts. Friends are listed with their rank on every board.
//
// Collections:
//   progress_levels/{device}_{level}   best verified solve of one level: parts, stars, ms, attempts, world, player
//                                      (player = the public id, for shared replays; never the device id)
//
// Replays (item 43): GET /replay/{player}/{level} answers a player's best verified solution of a
// campaign level, by public id (the same id the boards show). GET /r/{player}/{level} is the share
// link: it opens the browser build with ?replay=player.level, which watches that machine run.
//   progress/{device}                  totals: solved, parts, stars, worlds{n: stars}, score, verified
//   progress_worlds/{device}_{world}   one world's totals for the world boards: world, country, score
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { db } from "./db.js";
import { config } from "./config.js";
import { isDeviceId, isCountry, validSolution, solutionFits } from "./validate.js";
import { getEconomy } from "./economy.js";
import { cached, bust, ranked, visibleTop } from "./boards.js";
import { friendIds } from "./social.js";
import { resolveLevel, campaignIndex, ID_RE } from "./levelids.js";

const P = () => db.collection("progress");
const PL = () => db.collection("progress_levels");
const PW = () => db.collection("progress_worlds");

// stars first, then solved, then fewer parts, in one number (exact up to 2^53: stars < 90000).
export const campaignScore = (stars, solved, parts) => stars * 1e8 + solved * 1e5 - Math.min(parts, 99999);

const levelCache = new Map();
export async function campaignLevel(n) {
  if (!levelCache.has(n)) {
    const f = join(config.gameDir, "levels", "campaign", String(n).padStart(3, "0") + ".json");
    levelCache.set(n, await readFile(f, "utf8").then(JSON.parse).catch(() => null));
  }
  return levelCache.get(n);
}

let worldOf = null;  // level number -> world number, from levels/campaign/index.json
async function worldFor(n, lv) {
  if (!worldOf) {
    worldOf = new Map();
    try {
      const idx = JSON.parse(await readFile(join(config.gameDir, "levels", "campaign", "index.json"), "utf8"));
      for (const w of idx.worlds || []) for (const l of w.levels || []) worldOf.set(l.number, w.number);
    } catch (e) { console.error("campaign index unreadable:", e?.message); }
  }
  return worldOf.get(n) || lv?.world || 1;
}

// Three stars, one for each thing done well (Bassel, 2026-12-21):
//   parts star     parts <= the level's stars.three, else the reference solution's part count (par)
//   time star      solved within the level's stars.time_s (whole seconds), else campaign.star_time_s
//   attempts star  solved within campaign.star_attempts attempts (the winning run included)
// Every solve gets at least one star. campaign.two_star_slack is kept in the config so older consoles
// and apps still read it, but this rule no longer uses it. The game uses the same rule
// (game/scripts/core/stars.gd). Pure: the caller passes the console's campaign section.
export function starsFor(lv, { parts, ms, attempts } = {}, cfgCampaign = {}) {
  const three = Number.isInteger(lv?.stars?.three) ? lv.stars.three : (lv?.reference_solution || []).length;
  const timeS = Number.isInteger(lv?.stars?.time_s) && lv.stars.time_s > 0 ? lv.stars.time_s : cfgCampaign.star_time_s;
  const parts_star = Number.isInteger(parts) && parts <= three;
  const time_star = Number.isInteger(ms) && ms > 0 && Number.isFinite(timeS) && ms <= timeS * 1000;
  const attempts_star = validAttempts(attempts) && attempts <= cfgCampaign.star_attempts;
  return { stars: Math.max(1, parts_star + time_star + attempts_star), parts_star, time_star, attempts_star };
}
// Attempts used on a level, winning run included (sent by the client): a whole number 1..999.
export const validAttempts = (a) => Number.isInteger(a) && a >= 1 && a <= 999;
// A missing or zero time sorts after every real time.
const msKey = (ms) => (Number.isInteger(ms) && ms > 0 ? ms : Infinity);
// Is a run better than the stored best? More stars, or the same stars with fewer parts, or the same
// stars and parts in less time.
export function betterRun(run, prev) {
  if (!prev) return true;
  if (run.stars !== prev.stars) return run.stars > prev.stars;
  if (run.parts !== prev.parts) return run.parts < prev.parts;
  return msKey(run.ms) < msKey(prev.ms);
}

// Totals for one device from its progress_levels rows (also used by scripts/migrate-level-ids.js).
export async function recomputeProgress(d, name, country) {
  const s = await PL().where("device_id", "==", d).get();
  let solved = 0, parts = 0, stars = 0;
  const worlds = {};
  for (const doc of s.docs) {
    const x = doc.data();
    solved++; parts += x.parts; stars += x.stars;
    const w = worlds[x.world] || (worlds[x.world] = { solved: 0, parts: 0, stars: 0 });
    w.solved++; w.parts += x.parts; w.stars += x.stars;
  }
  const dev = (await db.collection("devices").doc(d).get()).data() || {};
  const nm = name || dev.name || "", ctry = isCountry(country) ? country : dev.country || "ZZ";
  const now = new Date().toISOString();
  const batch = db.batch();
  batch.set(P().doc(d), { device_id: d, name: nm, country: ctry, solved, parts, stars, verified: true, score: campaignScore(stars, solved, parts),
    worlds: Object.fromEntries(Object.entries(worlds).map(([k, v]) => [k, v.stars])), updated_at: now }, { merge: true });
  for (const [w, v] of Object.entries(worlds)) {
    batch.set(PW().doc(`${d}_${w}`), { device_id: d, world: Number(w), name: nm, country: ctry, ...v, score: campaignScore(v.stars, v.solved, v.parts), updated_at: now });
  }
  await batch.commit();
  bust("camp:");
  return { solved, parts, stars, worlds };
}


export function mountCampaign(app, { rateLimited, durableLimited, publicId, replayFn }) {
  const bad = (res, s, e) => res.status(s).json({ error: e });
  app.post("/progress/level", async (req, res) => {
    const { device_id: d, level, level_id, solution, ms, attempts, name, country } = req.body || {};
    if (!isDeviceId(d)) return bad(res, 400, "bad device_id");
    if (rateLimited("plevel:" + d)) return bad(res, 429, "slow down");
    // 0.4.0+ sends level_id; 0.3.x sends its old level number, mapped to the new one (or 410).
    const lid = await resolveLevel(level, level_id);
    if (lid.error) return bad(res, lid.status, lid.error);
    const n = lid.n;
    const lv = await campaignLevel(n);
    if (!lv) return bad(res, 404, "no such level");
    if (!Array.isArray(solution) || validSolution(solution, lv.slots) || !solutionFits(lv, solution)) return bad(res, 400, "a valid solution is required");
    const cfg = await getEconomy();
    const runMs = Number.isInteger(ms) && ms >= 0 ? ms : 0;
    const runAttempts = validAttempts(attempts) ? attempts : 0;  // 0 = not sent (older apps): no attempts star
    const ref = PL().doc(`${d}_${n}`);
    const prev = (await ref.get()).data();
    const view = (st) => ({ star_parts: st.parts_star, star_time: st.time_star, star_attempts: st.attempts_star, run_stars: st.stars });
    // Nothing to gain: the best is already 3 stars with no more parts, and this run is no faster (or has
    // no time, so it can't earn the time star). Answered without paying for a replay.
    if (prev && prev.stars === 3 && prev.parts <= solution.length && (!(runMs > 0) || (prev.ms > 0 && prev.ms <= runMs))) {
      const st = starsFor(lv, { parts: solution.length, ms: runMs, attempts: runAttempts }, cfg.campaign);
      return res.json({ ok: true, level: n, level_id: lid.id, improved: false, stars: prev.stars, parts: prev.parts, ...view(st), coins_added: 0 });
    }
    if (await durableLimited("plevel:" + d)) return bad(res, 429, "slow down");
    const r = await replayFn(lv, solution);
    if (!r.ok) return bad(res, 400, "replay failed: " + r.error);
    if (r.result !== "goal") return bad(res, 422, "solution does not reach the goal");
    const st = starsFor(lv, { parts: r.parts, ms: runMs, attempts: runAttempts }, cfg.campaign);
    const better = betterRun({ stars: st.stars, parts: r.parts, ms: runMs }, prev);
    // The score before this solve, to find the players it overtakes (push "overtaken").
    const oldScore = better ? (await P().doc(d).get()).data()?.score || 0 : 0;
    if (better) {
      await ref.set({ device_id: d, player: publicId(d), level: n, level_id: lid.id, world: lid.world || await worldFor(n, lv), parts: r.parts, stars: st.stars, hash: r.hash,
        ms: runMs, attempts: runAttempts, solution, verified_at: new Date().toISOString() });
    }
    const nm = typeof name === "string" ? name.slice(0, 24) : "";
    const totals = better ? await recomputeProgress(d, nm, country) : null;
    const reward = await app.locals.rewardLevel?.(d, lid.id).catch((e) => { console.error("level reward", e); return null; });
    if (totals) {
      // In the background: the solver's answer never waits for other players' notifications.
      const newScore = campaignScore(totals.stars, totals.solved, totals.parts);
      notifyOvertaken(d, oldScore, newScore, nm).catch((e) => console.error("overtaken push", e?.message || e));
    }
    res.json({ ok: true, level: n, level_id: lid.id, improved: better, stars: better ? st.stars : prev.stars, parts: better ? r.parts : prev.parts, ...view(st),
      totals, coins_added: reward?.coins_added || 0 });
  });

  // "overtaken": players whose campaign score was above the solver's old score and is now below the
  // new one (at most push.overtaken_max a solve), each told the solver's name and their new rank. At
  // most one such push per player per push.overtaken_gap_minutes (devices.overtaken_push_at).
  async function notifyOvertaken(d, oldScore, newScore, name) {
    if (!(newScore > oldScore) || !app.locals.push) return;
    const cfg = await getEconomy();
    const ev = cfg.push.events.overtaken;
    if (!ev.on) return;
    const s = await P().where("score", ">", oldScore).where("score", "<", newScore).orderBy("score", "desc").limit(cfg.push.overtaken_max + 5).get();
    const who = name || (await P().doc(d).get()).data()?.name || "A player";
    const since = new Date(Date.now() - cfg.push.overtaken_gap_minutes * 60000).toISOString();
    let n = 0;
    for (const doc of s.docs) {
      const e = doc.data();
      if (e.device_id === d || e.test) continue;
      if (n++ >= cfg.push.overtaken_max) break;
      const dev = db.collection("devices").doc(e.device_id);
      const last = (await dev.get()).data()?.overtaken_push_at || "";
      if (last > since) continue;
      const rank = 1 + (await P().where("score", ">", e.score).count().get()).data().count;
      const r = await app.locals.push.sendToDevice(e.device_id, "overtaken", { name: who, rank });
      if (r.sent) await dev.set({ overtaken_push_at: new Date().toISOString() }, { merge: true });
    }
  }

  // A player's best verified solution of one campaign level, by public id. Only what a watcher needs:
  // no device id, no hash, no timestamps beyond the solve time.
  const PLAYER_RE = /^[A-Za-z0-9_-]{10}$/;
  // :level is the level number or its stable id ("c031").
  async function levelParam(v) {
    if (ID_RE.test(v)) return (await campaignIndex()).byId.get(v)?.number ?? NaN;
    return Number(v);
  }
  app.get("/replay/:player/:level", async (req, res) => {
    const { player } = req.params;
    const n = await levelParam(req.params.level);
    if (!PLAYER_RE.test(player)) return bad(res, 400, "bad player");
    if (!Number.isInteger(n) || n < 1 || n > 1000) return bad(res, 400, "bad level");
    if (rateLimited("replay:" + (req.ip || "?"))) return bad(res, 429, "slow down");
    const s = await PL().where("player", "==", player).where("level", "==", n).limit(1).get();
    if (s.empty) return bad(res, 404, "no replay");
    const x = s.docs[0].data();
    const who = (await P().doc(x.device_id).get()).data() || {};
    res.set("Cache-Control", "public, max-age=300");
    res.json({ ok: true, player, level: n, level_id: x.level_id || (await campaignIndex()).byNumber.get(n)?.id || "", world: x.world, parts: x.parts, stars: x.stars, ms: x.ms || 0,
      solution: (x.solution || []).map(({ part, x: cx, y, rot }) => ({ part, x: cx, y, rot })),
      name: who.name || "", country: who.country || "ZZ" });
  });

  // Share link for a replay: opens the browser build, which loads and runs it (/play/ reads ?replay=).
  app.get("/r/:player/:level", async (req, res) => {
    const { player } = req.params;
    const n = await levelParam(req.params.level);
    if (!PLAYER_RE.test(player) || !Number.isInteger(n) || n < 1 || n > 1000) return res.status(404).end();
    res.redirect(302, "/play/?replay=" + encodeURIComponent(player + "." + n));
  });

  // The old totals endpoint (installed apps). Never overwrites verified progress.
  app.post("/progress", async (req, res) => {
    const d = req.body?.device_id;
    if (!isDeviceId(d)) return bad(res, 400, "bad device_id");
    if (rateLimited("progress:" + d)) return bad(res, 429, "slow down");
    const { solved, parts, name, country } = req.body;
    if (!Number.isInteger(solved) || solved < 0 || solved > 1000 || !Number.isInteger(parts) || parts < 0 || parts > 100000) return bad(res, 400, "bad progress");
    const cfg = await getEconomy();
    const cur = (await P().doc(d).get()).data();
    const nm = typeof name === "string" ? name.slice(0, 24) : "", ctry = isCountry(country) ? country : "ZZ";
    if (cur?.verified) {
      await P().doc(d).set({ name: nm || cur.name || "", country: ctry, updated_at: new Date().toISOString() }, { merge: true });
      return res.json({ ok: true, verified: true });
    }
    if (cfg.campaign.verified_only) return res.json({ ok: true, counted: false });
    await P().doc(d).set({ device_id: d, solved, parts, stars: solved, verified: false, score: campaignScore(solved, solved, parts), name: nm,
      country: ctry, updated_at: new Date().toISOString() }, { merge: true });
    bust("camp:");
    res.json({ ok: true });
  });

  // ---------------------------------------------------------------- boards
  app.get("/board-campaign", async (req, res) => {
    const cfg = await getEconomy();
    const S = cfg.server;
    const me = isDeviceId(req.query.device_id) ? req.query.device_id : null;
    const scope = req.query.scope === "country" ? "country" : "global";
    const world = /^\d{1,3}$/.test(String(req.query.world || "")) ? Number(req.query.world) : 0;
    const coll = world ? PW() : P();
    const verifiedOnly = cfg.campaign.verified_only && !world;  // world totals are always verified
    let mine = null;
    if (me) {
      const m = await (world ? PW().doc(`${me}_${world}`) : P().doc(me)).get();
      if (m.exists && (!verifiedOnly || m.data().verified)) mine = m.data();
    }
    let country = isCountry(req.query.country) ? req.query.country : mine?.country || null;
    if (scope === "country" && !country) return bad(res, 400, "country required for country scope");
    if (scope === "country" && mine && mine.country !== country) mine = null;
    const size = app.locals.boardSize || S.board_size;
    const base = (sc = scope) => {
      let q = coll;
      if (world) q = q.where("world", "==", world);
      if (verifiedOnly) q = q.where("verified", "==", true);
      if (sc === "country") q = q.where("country", "==", country);
      return q;
    };
    const key = `camp:${world}:${scope}:${country || ""}:${verifiedOnly}:${S.hide_test_users}:${size}`;
    const top = await cached(key, S.board_cache_seconds, () =>
      visibleTop(async (n) => (await base().orderBy("score", "desc").limit(n).get()).docs, size, S.hide_test_users));
    const view = (e, rank) => ({ rank, player: publicId(e.device_id), is_me: e.device_id === me, name: e.name || "", country: e.country || "ZZ",
      solved: e.solved || 0, parts: e.parts || 0, stars: e.stars || 0, verified: e.verified !== false });
    const rows = ranked(top, (a, b) => a.score === b.score).map(({ e, rank }) => view(e, rank));
    // Rank of an entry outside the top: 1 + entries with a higher score (minus hidden demo players).
    const testRows = {};
    const rankOf = async (e, sc = scope) => {
      let n = (await base(sc).where("score", ">", e.score).count().get()).data().count;
      if (S.hide_test_users) {
        testRows[sc] = testRows[sc] || (await base(sc).where("test", "==", true).limit(200).get()).docs.map((d) => d.data());
        n -= testRows[sc].filter((t) => t.score > e.score).length;
      }
      return n + 1;
    };
    let own = rows.find((r) => r.is_me) || null;
    if (!own && mine && !(S.hide_test_users && mine.test)) {
      try { own = view(mine, await rankOf(mine)); } catch (e) { console.error("campaign rank", e?.message || e); }
    }
    const friends = await friendsOn(me, cfg, rows, async (ids) => {
      const snaps = await db.getAll(...ids.map((id) => (world ? PW().doc(`${id}_${world}`) : P().doc(id))));
      return snaps.filter((s) => s.exists).map((s) => s.data()).filter((e) => !verifiedOnly || e.verified);
    }, (e) => scope !== "country" || e.country === country, rankOf, view, (e) => rankOf(e, "global"));
    res.set("Cache-Control", `public, max-age=${S.board_cache_seconds}`);
    res.json({ scope, world, country: scope === "country" ? country : null, board_size: size, rows, me: own, friends });
  });
}

// Friends on a board (Bassel: "friends are in the scoreboard no matter"): every friend with an entry,
// with their rank on this board; a friend outside this board's scope (another country) gets their rank
// on the global board instead, marked in_scope: false. Ranks beyond the top rows are counted, up to
// social.board_friends_max friends.
export async function friendsOn(me, cfg, rows, load, inScope, rankOf, view, rankGlobal = rankOf) {
  if (!me || !cfg.social.friends || !cfg.social.friends_on_boards) return [];
  const ids = (await friendIds(me)).slice(0, cfg.social.max_friends);
  if (!ids.length) return [];
  const entries = (await load(ids)).filter((e) => !(cfg.server.hide_test_users && e.test));
  const out = [];
  let counted = 0;
  for (const e of entries) {
    const scoped = inScope(e);
    const pid = view(e, 0).player;
    const inTop = scoped ? rows.find((r) => r.player === pid) : null;
    let rank = inTop ? inTop.rank : 0;
    if (!inTop && counted < cfg.social.board_friends_max) {
      counted++;
      rank = await (scoped ? rankOf(e) : rankGlobal(e)).catch(() => 0);
    }
    out.push({ ...view(e, rank), is_friend: true, in_scope: scoped });
  }
  return out.sort((a, b) => (a.in_scope === b.in_scope ? (a.rank || 1e9) - (b.rank || 1e9) : a.in_scope ? -1 : 1));
}
