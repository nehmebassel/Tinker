import express from "express";
import compression from "compression";
import { existsSync, createReadStream, statSync } from "node:fs";
import { join, resolve, sep, extname } from "node:path";
import { pipeline } from "node:stream/promises";
import { randomBytes, createHash } from "node:crypto";
import { config, gameToday, addDays, dayNumber, dayStartMs, dayShiftSeconds, getDayRule } from "./config.js";
import { fcm as realFcm, isFcmToken, dailyMessage, pushState, mountPush } from "./push.js";
import { col, db } from "./db.js";
import { replay, generateDaily } from "./godot.js";
import { mountEconomy, getEconomy, publicEconomy, adminGate } from "./economy.js";
import { mountOps } from "./ops.js";
import { mountAdmins, auditWrites } from "./admins.js";
import { mountSocial, makeFriends } from "./social.js";
import { mountCampaign, friendsOn } from "./campaign.js";
import { limited as rateLimited, durableLimited, setLimits } from "./ratelimit.js";
import { cached, bust, ranked, visibleTop } from "./boards.js";
import { isDate, isDeviceId, isCountry, isShortId, validSolution, validLevel, solutionFits, publicLevel } from "./validate.js";

// Rate limits: ratelimit.js (in memory, plus a Firestore-backed one for the Godot replays).

export function publicId(deviceId) {
  return createHash("sha256").update("tinker-player:" + deviceId).digest("base64url").slice(0, 10);
}

function shortId() {
  // 8 chars, lowercase alphanumerics: 36^8 ids, fine for shared levels.
  const alphabet = "abcdefghijklmnopqrstuvwxyz0123456789";
  const bytes = randomBytes(8);
  let s = "";
  for (const b of bytes) s += alphabet[b % alphabet.length];
  return s;
}

export function createApp({ replayFn = replay, generateFn = generateDaily, fcm = realFcm, playVerify, fetchFn, boardSize } = {}) {
  const app = express();
  // boardSize: a test override; otherwise the console's server.board_size.
  if (boardSize) app.locals.boardSize = boardSize;
  // rawBody: the Stripe webhook signature is over the exact bytes received.
  app.use(express.json({ limit: config.maxLevelBytes, verify: (req, _res, buf) => { if (req.originalUrl === "/stripe/webhook") req.rawBody = buf; } }));
  app.disable("x-powered-by");
  // API replies (JSON) go out as they are: "no-transform" asks Cloudflare not to compress them. The web
  // game could not read a compressed /config (Godot un-gzipped text the browser had already unpacked)
  // and started with every paid feature off (Dec 21, 2026). The game no longer asks for gzip in the
  // browser either; this keeps older web builds working too.
  app.use((_req, res, next) => {
    const json = res.json.bind(res);
    res.json = (body) => {
      const cc = res.get("Cache-Control");
      if (!cc) res.set("Cache-Control", "no-transform");
      else if (!/no-transform/.test(cc)) res.set("Cache-Control", cc + ", no-transform");
      return json(body);
    };
    next();
  });
  // The console settings (cached 15 s) carry the day rule and the rate limits: load them before any
  // route reads the game date. A Firestore hiccup leaves the last known values in place.
  app.use(async (_req, _res, next) => {
    try { setLimits((await getEconomy()).server); } catch (e) { console.error("settings unavailable:", e?.message || e); }
    next();
  });

  app.get("/health", (_req, res) => res.json({ ok: true, today: gameToday(), emulator: config.emulator }));
  // Game rules for clients (cached by the game; it falls back to its own defaults offline).
  // economy: features on/off, prices, rewards, ads and products, all set in the admin console.
  app.get("/config", async (_req, res, next) => {
    try {
      const cfg = await getEconomy();
      const eco = publicEconomy(cfg);
      // The same facts inside economy too: the game stores economy as a whole, so new fields reach
      // the board, the daily date and the API address with no other change to the app.
      eco.server = { today: gameToday(), day_offset_s: dayShiftSeconds(), board_size: app.locals.boardSize || cfg.server.board_size,
        api_base_url: cfg.server.api_base_url, public_base_url: cfg.server.public_base_url };
      res.set("Cache-Control", "public, max-age=60");
      res.json({
        // tries_limit / tries_window_hours: read by installed apps (0.3.x); newer ones use economy.tries.
        tries_limit: cfg.tries.start, tries_window_hours: cfg.tries.wait_hours, economy: eco,
        // The game's date: today, and seconds to add to UTC unix time so its UTC date is the game date.
        today: gameToday(), day_offset_s: dayShiftSeconds(), day: getDayRule(),
        board_size: app.locals.boardSize || cfg.server.board_size,
        // Empty = keep the address built into the app (item 35: the move to the VM is a setting).
        api_base_url: cfg.server.api_base_url, public_base_url: cfg.server.public_base_url,
      });
    } catch (e) { next(e); }
  });

  // ---------------------------------------------------------------- the game itself
  // /        : the browser (PWA) build — same origin as the API, so no CORS and no setup.
  //            (Until Dec 21, 2026 it lived at /play/. Bassel: one address only, "I would rather not keep
  //            slash play". /play/... now forwards to the same path at the root, so old home-screen
  //            icons and shared links still open the game.)
  // /download/tinker.apk : the Android build for side-loading.
  // Both are optional (WEB_DIR / DOWNLOAD_DIR); the API works without them.
  // Push client config (GET /push/config): push.js, mounted below.
  // The web push glue lives with the server (not the Godot export) so it ships with every deploy.
  const staticDir = new URL("../static/", import.meta.url).pathname;
  const pushJs = (_req, res) => res.set("Cache-Control", "no-cache").type("application/javascript").sendFile(staticDir + "push.js");
  const fcmSw = (scope) => (_req, res) => res.set({ "Cache-Control": "no-cache", "Service-Worker-Allowed": scope }).type("application/javascript").sendFile(staticDir + "fcm-sw.js");
  app.get("/push.js", pushJs);
  app.get("/fcm/sw.js", fcmSw("/fcm/"));
  // Kept at the old addresses, never redirected: a service worker script may not redirect, and browsers
  // that registered for push from /play/ keep checking /play/fcm/sw.js for updates.
  app.get("/play/push.js", pushJs);
  app.get("/play/fcm/sw.js", fcmSw("/play/fcm/"));
  // The game's own offline service worker from the /play/ days kept serving its cached (old) game to
  // home-screen icons. When such a browser checks for an update it gets this one instead: it clears the
  // game caches, removes itself and reloads the page, which the redirect below then takes to the root.
  app.get("/play/index.service.worker.js", (_req, res) => res.set("Cache-Control", "no-cache").type("application/javascript").send(
    "self.addEventListener('install',()=>self.skipWaiting());" +
    "self.addEventListener('activate',(e)=>e.waitUntil((async()=>{" +
    "for(const k of await caches.keys())if(k.startsWith('Tinker-sw-cache'))await caches.delete(k);" +
    "await self.registration.unregister();" +
    "for(const c of await self.clients.matchAll({type:'window'}))try{c.navigate('/')}catch(_){}})()));"));
  // Old address -> the root, same path and query (301: browsers and home-screen icons remember it).
  app.get(["/play", "/play/*rest"], (req, res) => {
    const q = req.originalUrl.indexOf("?");
    const rest = req.path.slice("/play".length) || "/";
    res.redirect(301, rest + (q >= 0 ? req.originalUrl.slice(q) : ""));
  });

  if (config.webDir && existsSync(config.webDir)) {
    // Cloud Run 500s non-streamed responses over 32 MiB. Gzip responses are streamed (chunked) by
    // compression(), but a client that refuses gzip would get index.wasm (~36 MB) with a
    // Content-Length -> stream large files chunked for those clients.
    const webRoot = resolve(config.webDir);
    const isGameFile = (p) => /^\/index\.[A-Za-z0-9.]+$/.test(p);
    app.get(/^\/index\.[A-Za-z0-9.]+$/, (req, res, next) => {
      if (req.acceptsEncodings("gzip")) return next();
      const file = resolve(webRoot, "." + decodeURIComponent(req.path));
      if (!file.startsWith(webRoot + sep)) return next();
      let st;
      try { st = statSync(file); } catch { return next(); }
      if (!st.isFile() || st.size <= 30 * 1024 * 1024) return next();
      res.type(extname(file)).set("Cache-Control", "no-cache");
      res.flushHeaders();
      pipeline(createReadStream(file), res).catch(() => {});
    });
    // Pre-compressed copies made at image build (index.wasm.br / .gz ...): sent as they are, with the
    // file's own type, to browsers that accept them. Brotli first (smallest), then gzip.
    const PRE = { ".wasm": "application/wasm", ".pck": "application/octet-stream", ".js": "application/javascript" };
    app.get(/^\/index\.(wasm|pck|js)$/, (req, res, next) => {
      const type = PRE[extname(req.path)];
      const enc = req.acceptsEncodings("br", "gzip");
      if (!type || !enc) return next();
      const file = join(webRoot, req.path.slice(1) + (enc === "br" ? ".br" : ".gz"));
      if (!existsSync(file)) return next();
      res.set({ "Content-Type": type, "Content-Encoding": enc, "Vary": "Accept-Encoding", "Cache-Control": "no-cache" });
      res.sendFile(file, { headers: { "Content-Type": type } }, (err) => { if (err && !res.headersSent) next(); });
    });
    const serveGame = express.static(config.webDir, {
      index: "index.html",
      setHeaders(res, path) {
        // Every file of the browser build keeps its name across deploys (index.pck, index.wasm, ...), so
        // browsers must ask again each time (a cheap 304 when nothing changed). With an hour of caching,
        // the offline service worker re-cached the OLD game after a deploy and players kept the old build
        // (Bassel, Dec 19: touch fixes "not working" were never loaded). Icons may stay cached a while.
        res.setHeader("Cache-Control", /\.(png|svg|ico)$/.test(path) ? "public, max-age=3600" : "no-cache");
      },
    });
    const gz = compression({ threshold: 1024 });
    // Only the game's own files (/, /index.*) come from the web folder; every other path is the API.
    app.get(["/", /^\/index\.[A-Za-z0-9.]+$/], (req, res, next) => (req.path === "/" || isGameFile(req.path) ? gz(req, res, () => serveGame(req, res, next)) : next()));
  }
  if (config.downloadDir && existsSync(config.downloadDir)) {
    // Streamed chunked, never with Content-Length: Cloud Run rejects (500) any non-streamed HTTP/1
    // response over 32 MiB, and the APK is ~60 MB. Chunked responses have no size cap.
    app.get("/download/:file", (req, res) => {
      const name = req.params.file;
      if (!/^[\w.-]+\.apk$/.test(name)) return res.status(404).end();
      const file = join(config.downloadDir, name);
      if (!existsSync(file)) return res.status(404).end();
      res.set({
        "Content-Type": "application/vnd.android.package-archive",
        "Content-Disposition": `attachment; filename="${name}"`,
        "Cache-Control": "no-cache",
      });
      if (req.method === "HEAD") return res.end();
      res.flushHeaders();  // headers go out now, without Content-Length -> Transfer-Encoding: chunked
      // pipeline closes the file when the client aborts (pipe() would leave the fd open).
      pipeline(createReadStream(file), res).catch(() => {});
    });
  }

  // ---------------------------------------------------------------- daily
  // Returns the day's level without its reference solution. Levels are pre-generated by
  // /admin/generate (a Cloud Scheduler job); nothing is generated in the request path.
  app.get("/daily/:date", async (req, res) => {
    const { date } = req.params;
    if (!isDate(date)) return res.status(400).json({ error: "bad date" });
    // Not before its day begins (Codex/Bassel item 34: tomorrow's puzzle was served a day early). A few
    // minutes early is allowed for device clocks that run fast (server.daily_early_minutes).
    const early = (await getEconomy()).server.daily_early_minutes * 60000;
    if (Date.now() + early < dayStartMs(date)) return res.status(404).json({ error: "not yet" });
    const snap = await col.daily().doc(date).get();
    if (!snap.exists) return res.status(404).json({ error: "no level for this date" });
    res.set("Cache-Control", "public, max-age=300");
    res.json({ date, day: dayNumber(date), level: publicLevel(snap.data().level) });
  });

  // ---------------------------------------------------------------- score
  app.post("/score", async (req, res) => {
    const { device_id, date, solution, elapsed_ms, country, name } = req.body || {};
    if (!isDeviceId(device_id)) return res.status(400).json({ error: "bad device_id" });
    if (rateLimited("score:" + device_id)) return res.status(429).json({ error: "slow down" });
    if (!isDate(date)) return res.status(400).json({ error: "bad date" });
    const today = gameToday();
    if (date !== today && date !== addDays(today, -1)) return res.status(400).json({ error: "date not open for submission" });
    const e = validSolution(solution);
    if (e) return res.status(400).json({ error: e });
    // A run can't have lasted longer than the time since its day began: up to ~48 h for yesterday's
    // puzzle, which stays open until today ends. +1 h slack for device clock skew. 0 is never a time.
    const maxMs = Date.now() - dayStartMs(date) + 3600000;
    if (!Number.isInteger(elapsed_ms) || elapsed_ms < 1 || elapsed_ms > maxMs) return res.status(400).json({ error: "bad elapsed_ms" });
    const ctry = isCountry(country) ? country : "ZZ";
    const dailySnap = await col.daily().doc(date).get();
    if (!dailySnap.exists) return res.status(404).json({ error: "no level for this date" });
    const level = dailySnap.data().level;
    if (!solutionFits(level, solution)) return res.status(400).json({ error: "solution does not fit tray/slots" });
    const scoreId = `${date}_${device_id}`;
    const existing = await col.scores().doc(scoreId).get();
    if (existing.exists) {
      // A resubmission (e.g. the first response was lost): make sure the Daily reward was granted.
      const reward = await app.locals.earnDaily?.(device_id, date).catch(() => null);
      return res.status(409).json({ error: "already submitted", entry: existing.data(), coins_added: reward?.coins_added || 0 });
    }
    // Replays cost a Godot run: limited per device per minute in Firestore (survives restarts).
    if (await durableLimited("score:" + device_id)) return res.status(429).json({ error: "slow down" });
    // The proof: replay on the server with the same simulation.
    const r = await replayFn(level, solution);
    if (!r.ok) return res.status(400).json({ error: "replay failed: " + r.error });
    if (r.result !== "goal") return res.status(422).json({ error: "solution does not reach the goal", result: r.result });
    // A time the run itself makes impossible: shorter than the machine's own run (the replay's ticks
    // at 60 per second, scaled for fast-forward), plus time to place each part (console: server.elapsed_*).
    const S = (await getEconomy()).server;
    const floor = Math.round(S.elapsed_min_ms + S.elapsed_ms_per_part * (r.parts || 0) + S.elapsed_sim_factor * ((r.ticks || 0) * 1000 / 60));
    if (elapsed_ms < floor) return res.status(400).json({ error: "bad elapsed_ms", min_ms: floor });
    const entry = {
      date, device_id, country: ctry, parts: r.parts, ms: elapsed_ms, hash: r.hash, ticks: r.ticks,
      name: typeof name === "string" ? name.slice(0, 24) : "",
      solution, created_at: new Date().toISOString(),
    };
    // Atomic: create() fails if another request for this device+day won the race during the replay.
    try {
      await col.scores().doc(scoreId).create(entry);
    } catch (err) {
      if (err?.code === 6 /* ALREADY_EXISTS */) {
        const first = (await col.scores().doc(scoreId).get()).data();
        return res.status(409).json({ error: "already submitted", entry: first });
      }
      throw err;
    }
    await col.devices().doc(device_id).set({ country: ctry, last_seen: entry.created_at, name: entry.name }, { merge: true });
    bust("daily:" + date + ":");
    // The reward first: the entry is already stored, so nothing after this point may cost the player
    // their Daily coins. A failing rank count answers rank 0 ("unknown" for every client; never null:
    // installed clients do int(rank) and GDScript cannot convert null; Codex PR #10) instead of a 500.
    const reward = await app.locals.earnDaily?.(device_id, date).catch((e) => { console.error("daily reward", e); return null; });
    const rank = await rankOf(date, "global", entry).catch((e) => { console.error("score rank", date, e?.message || e); return 0; });
    res.status(201).json({ ok: true, parts: entry.parts, ms: entry.ms, rank, coins_added: reward?.coins_added || 0 });
  });

  // ---------------------------------------------------------------- board
  // Rank by parts asc, then ms asc. Top N plus the caller's own row (scope global or country), plus the
  // caller's friends with their ranks (item 43). Demo players are hidden when server.hide_test_users.
  app.get("/board/:date", async (req, res) => {
    const { date } = req.params;
    if (!isDate(date)) return res.status(400).json({ error: "bad date" });
    const cfg = await getEconomy();
    const S = cfg.server;
    const scope = req.query.scope === "country" ? "country" : "global";
    const deviceId = isDeviceId(req.query.device_id) ? req.query.device_id : null;
    let country = isCountry(req.query.country) ? req.query.country : null;
    let mine = null;
    if (deviceId) {
      const s = await col.scores().doc(`${date}_${deviceId}`).get();
      if (s.exists) { mine = s.data(); if (!country) country = mine.country; }
    }
    if (scope === "country" && !country) return res.status(400).json({ error: "country required for country scope" });
    // One leaderboard per response: on a country board, my row only appears if my entry is in it.
    if (scope === "country" && mine && mine.country !== country) mine = null;
    const size = app.locals.boardSize || S.board_size;
    const q0 = (sc) => {
      let q = col.scores().where("date", "==", date);
      if (sc === "country") q = q.where("country", "==", country);
      return q;
    };
    const top = await cached(`daily:${date}:${scope}:${country || ""}:${S.hide_test_users}:${size}`, S.board_cache_seconds, () =>
      visibleTop(async (n) => (await q0(scope).orderBy("parts", "asc").orderBy("ms", "asc").limit(n).get()).docs, size, S.hide_test_users));
    // Competition ranking ("1, 1, 3"), the same policy as rankOf: a row's rank is 1 + the number of
    // entries strictly better (fewer parts, or same parts and faster). Ties share a rank.
    const rows = ranked(top, (a, b) => a.parts === b.parts && a.ms === b.ms).map(({ e, rank }) => row(e, rank, deviceId));
    // Hidden demo players ahead of an entry are not counted in its rank.
    const testAhead = {};
    const rankFor = async (e, sc) => {
      let n = await rankOf(date, sc, e);
      if (S.hide_test_users) {
        testAhead[sc] = testAhead[sc] || (await q0(sc).where("test", "==", true).limit(200).get()).docs.map((d) => d.data());
        n -= testAhead[sc].filter((t) => t.parts < e.parts || (t.parts === e.parts && t.ms < e.ms)).length;
      }
      return n;
    };
    // My row: straight from the top N when I am in it, otherwise counted. A failing count must never
    // take the whole board down (Bassel 2026-11-05: "Board unavailable: Internal").
    let own = rows.find((r) => r.is_me) || null;
    if (mine && !own && !(S.hide_test_users && mine.test)) {
      try { own = row(mine, await rankFor(mine, scope), deviceId); }
      catch (e) { console.error("board rank", date, scope, e?.message || e); }
    }
    const friends = await friendsOn(deviceId, cfg, rows,
      async (ids) => (await db.getAll(...ids.map((id) => col.scores().doc(`${date}_${id}`)))).filter((s) => s.exists).map((s) => s.data()),
      (e) => scope !== "country" || e.country === country, (e) => rankFor(e, scope), (e, rank) => row(e, rank, deviceId), (e) => rankFor(e, "global"));
    res.set("Cache-Control", `public, max-age=${S.board_cache_seconds}`);
    res.json({ date, scope, country: scope === "country" ? country : null, board_size: size, rows, me: own, friends });
  });

  // device_id is the device's private credential (it authorises /score and /push/register), so it is
  // never published. Boards carry a one-way public id and an is_me flag for the caller's own row.
  function row(e, rank, callerId) {
    return { rank, player: publicId(e.device_id), is_me: callerId === e.device_id, name: e.name || "", country: e.country, parts: e.parts, ms: e.ms };
  }

  async function rankOf(date, scope, entry) {
    // rank = 1 + entries strictly better (fewer parts, or same parts and faster) = the entries that sort
    // before mine in the board's own order. Counted with the board query itself (same composite index,
    // firestore.indexes.json). The old "parts < N" count needed a (date, parts) index that production
    // never had: every board with a "me" row and every /score answered 500 (2026-11-05). The emulator
    // does not enforce indexes: keep every composite query in the shape of a declared index.
    let q = col.scores().where("date", "==", date);
    if (scope === "country") q = q.where("country", "==", entry.country);
    q = q.orderBy("parts", "asc").orderBy("ms", "asc").endBefore(entry.parts, entry.ms);
    return 1 + (await q.count().get()).data().count;
  }

  // ---------------------------------------------------------------- push
  // A device registers (or refreshes) its FCM token; we keep it on the device doc and subscribe it to
  // the daily topic. enabled=false unsubscribes (the in-game "Daily reminder" toggle).
  app.post("/push/register", async (req, res) => {
    const { device_id, token, enabled = true } = req.body || {};
    if (!isDeviceId(device_id)) return res.status(400).json({ error: "bad device_id" });
    if (!isFcmToken(token)) return res.status(400).json({ error: "bad token" });
    if (rateLimited("push:" + device_id)) return res.status(429).json({ error: "slow down" });
    const ref = col.devices().doc(device_id);
    if (!(await pushState(fcm)).enabled) {
      // Push is off (switched off, or no Firebase credentials yet): keep the token so the device is
      // subscribed when push comes on (push.js checkTransition), and answer OK so the game shows no error.
      await ref.set({ fcm_token: token, push_enabled: Boolean(enabled), push_updated_at: new Date().toISOString() }, { merge: true });
      return res.json({ ok: true, topic: config.pushTopic, enabled: Boolean(enabled), skipped: "push disabled" });
    }
    const prev = (await ref.get()).data() || {};
    if (prev.fcm_token && prev.fcm_token !== token && prev.push_enabled) {
      await fcm.unsubscribe(prev.fcm_token, config.pushTopic).catch(() => {});
    }
    const r = enabled
      ? await fcm.subscribe(token, config.pushTopic).catch((e) => ({ ok: false, error: String(e?.code || e?.message || e) }))
      : await fcm.unsubscribe(token, config.pushTopic).catch((e) => ({ ok: false, error: String(e?.code || e?.message || e) }));
    // The token is kept even when the Daily topic sign-up fails (Dec 21, 2026: every sign-up failed with
    // messaging/authentication-error while direct sends worked, and the 502 here meant the phone was never
    // saved, so it got no push at all). topic_ok=false: the Daily goes to this phone directly instead.
    await ref.set({ fcm_token: token, push_enabled: Boolean(enabled), topic_ok: Boolean(enabled && r.ok), push_updated_at: new Date().toISOString() }, { merge: true });
    res.json({ ok: true, topic: config.pushTopic, enabled: Boolean(enabled), ...(r.ok ? {} : { topic_error: String(r.error || "failed").slice(0, 120) }) });
  });

  // ---------------------------------------------------------------- shared levels (sandbox)
  app.post("/level", async (req, res) => {
    const { device_id, level } = req.body || {};
    if (!isDeviceId(device_id)) return res.status(400).json({ error: "bad device_id" });
    if (rateLimited("level:" + device_id)) return res.status(429).json({ error: "slow down" });
    const e = validLevel(level);
    if (e) return res.status(400).json({ error: e });
    if (!solutionFits(level, level.reference_solution)) return res.status(400).json({ error: "author solution does not fit tray/slots" });
    if (await durableLimited("level:" + device_id)) return res.status(429).json({ error: "slow down" });
    const r = await replayFn(level, level.reference_solution);
    if (!r.ok) return res.status(400).json({ error: "replay failed: " + r.error });
    if (r.result !== "goal") return res.status(422).json({ error: "author solution does not reach the goal", result: r.result });
    // A level that finishes itself with no player parts is not a puzzle.
    const empty = await replayFn(level, []);
    if (empty.ok && empty.result === "goal") return res.status(422).json({ error: "the level solves itself with no parts placed" });
    let id = shortId();
    for (let i = 0; i < 5 && (await col.levels().doc(id).get()).exists; i++) id = shortId();
    const doc = {
      id, author: device_id, created_at: new Date().toISOString(), plays: 0, title: level.title, goal_type: level.goal.type,
      level: { ...level, id: "s-" + id, reference_solution: level.reference_solution },
      author_parts: r.parts, hash: r.hash,
    };
    await col.levels().doc(id).set(doc);
    res.status(201).json({ ok: true, id, author_parts: r.parts });
  });

  // Newest shared levels (Sandbox "Community" list). Public data only.
  app.get("/levels/recent", async (req, res) => {
    const limit = Math.min(Math.max(parseInt(req.query.limit || "20", 10) || 20, 1), 50);
    const snap = await col.levels().orderBy("created_at", "desc").limit(limit).get();
    res.set("Cache-Control", "public, max-age=60");
    res.json({ levels: snap.docs.map((d) => {
      const x = d.data();
      return { id: x.id, title: x.title || x.level?.title || "", goal: x.goal_type || x.level?.goal?.type || "", author_parts: x.author_parts, plays: x.plays || 0, created_at: x.created_at };
    }) });
  });

  // Share link: opens the browser build straight into the level (the game reads ?level=).
  app.get("/l/:id", (req, res) => {
    const { id } = req.params;
    if (!isShortId(id)) return res.status(404).end();
    res.redirect(302, "/?level=" + encodeURIComponent(id));
  });

  app.get("/level/:id", async (req, res) => {
    const { id } = req.params;
    if (!isShortId(id)) return res.status(400).json({ error: "bad id" });
    const snap = await col.levels().doc(id).get();
    if (!snap.exists) return res.status(404).json({ error: "not found" });
    const d = snap.data();
    col.levels().doc(id).update({ plays: (d.plays || 0) + 1 }).catch(() => {});
    res.set("Cache-Control", "public, max-age=300");
    res.json({ id, author_parts: d.author_parts, created_at: d.created_at, level: publicLevel(d.level) });
  });

  // ---------------------------------------------------------------- admin (curation)
  const admin = express.Router();
  admin.use(adminGate);
  admin.use(auditWrites);
  // Pre-generate missing dailies for today .. today+daysAhead. Idempotent; safe for Cloud Scheduler.
  admin.post("/generate", async (req, res) => {
    const days = Math.min(Number(req.query.days || config.daysAhead), 30);
    const start = gameToday();
    const made = [], skipped = [], failed = [];
    for (let i = 0; i < days; i++) {
      const date = addDays(start, i);
      const ref = col.daily().doc(date);
      if ((await ref.get()).exists) { skipped.push(date); continue; }
      // A generator failure is retried with a new salt (a different random level for the same day);
      // when every attempt fails, an alert is stored for the console (alerts/{date}).
      const tries = (await getEconomy()).server.generate_retries;
      let g = null;
      const errors = [];
      for (let salt = 0; salt < tries; salt++) {
        g = await generateFn(date, salt);
        if (g.ok) { g.salt = salt; break; }
        console.error(`generate ${date} salt ${salt} failed: ${g.error}\n${g.detail || ""}`);
        errors.push({ salt, error: g.error, detail: (g.detail || "").slice(-800) });
      }
      if (!g.ok) {
        failed.push({ date, error: g.error, detail: (g.detail || "").slice(-800), attempts: errors.length });
        await col.alerts().doc(date).set({ date, kind: "daily_generation", message: `No Daily for ${date}: the generator failed ${errors.length} times`,
          errors, acknowledged: false, created_at: new Date().toISOString() }).catch((e) => console.error("alert write failed", e?.message));
        continue;
      }
      // create(), not set(): a level curated while this one was generating must win.
      try {
        await ref.create({ date, level: g.level, curated: false, source: "generator", info: { ...g.info, salt: g.salt }, created_at: new Date().toISOString() });
        if (g.salt > 0) await col.alerts().doc(date).delete().catch(() => {});
        made.push(date);
      } catch (err) {
        if (err?.code === 6) { skipped.push(date); continue; }
        throw err;
      }
    }
    res.json({ made, skipped, failed });
  });
  // Alerts for the console (a Daily the generator could not make, ...). Open ones first.
  admin.get("/alerts", async (_req, res) => {
    const s = await col.alerts().orderBy("created_at", "desc").limit(100).get();
    res.json({ alerts: s.docs.map((d) => ({ id: d.id, ...d.data() })) });
  });
  admin.post("/alerts/:id/ack", async (req, res) => {
    const ref = col.alerts().doc(String(req.params.id).slice(0, 64));
    if (!(await ref.get()).exists) return res.status(404).json({ error: "not found" });
    await ref.update({ acknowledged: true, acknowledged_by: req.admin?.email || "", acknowledged_at: new Date().toISOString() });
    res.json({ ok: true });
  });
  // The curation queue: what players will get for the coming days.
  admin.get("/queue", async (_req, res) => {
    const start = gameToday();
    const snap = await col.daily().where("date", ">=", start).orderBy("date").limit(31).get();
    res.json({ days: snap.docs.map((d) => { const x = d.data(); return { date: x.date, curated: x.curated, source: x.source, template: x.info?.template, title: x.level.title, tray: x.level.tray, slots: x.level.slots }; }) });
  });
  // Swap a day's level (broken or dull). The replacement must carry a verified reference solution.
  admin.put("/daily/:date", async (req, res) => {
    const { date } = req.params;
    if (!isDate(date)) return res.status(400).json({ error: "bad date" });
    const level = req.body?.level;
    const e = validLevel(level);
    if (e) return res.status(400).json({ error: e });
    const r = await replayFn(level, level.reference_solution);
    if (!r.ok || r.result !== "goal") return res.status(422).json({ error: "reference solution does not reach the goal", detail: r });
    await col.daily().doc(date).set({ date, level: { ...level, id: "d-" + date }, curated: true, source: "curated", created_at: new Date().toISOString() });
    await col.alerts().doc(date).delete().catch(() => {});
    res.json({ ok: true, date, parts: r.parts });
  });
  // Send "today's puzzle is ready" to the topic — once per day (idempotent: Cloud Scheduler retries
  // must not double-notify). ?dry_run=1 validates with FCM without delivering.
  admin.post("/notify", async (req, res) => {
    const st = await pushState(fcm);
    if (!st.enabled) return res.json({ ok: true, skipped: "push disabled: " + st.reason });
    if (!(await getEconomy()).push.events.daily.on) return res.json({ ok: true, skipped: "the daily push is switched off" });
    const date = isDate(req.query.date) ? req.query.date : gameToday();
    const dry = req.query.dry_run === "1";
    const daily = await col.daily().doc(date).get();
    if (!daily.exists) return res.status(409).json({ error: "no level for " + date + " (generate first)" });
    const ref = col.push().doc(date);
    if (dry) {
      const r = await fcm.sendTopic(config.pushTopic, dailyMessage(date, dayNumber(date), (await getEconomy()).push), true);
      return res.json({ ok: true, date, dry_run: true, id: r.id });
    }
    // Claim the day atomically BEFORE sending: of two overlapping calls only one creates the claim.
    // If the send fails, the claim is released so the scheduler's retry can try again.
    try {
      await ref.create({ date, topic: config.pushTopic, status: "sending", claimed_at: new Date().toISOString() });
    } catch (err) {
      if (err?.code === 6) return res.json({ ok: true, skipped: "already sent", date });
      throw err;
    }
    // The topic reaches every phone that signed up to it. Phones whose sign-up failed (topic_ok false)
    // get the same message directly: on Dec 21, 2026 every topic sign-up failed with
    // messaging/authentication-error while sends to a phone's own token worked.
    let r;
    const msg = dailyMessage(date, dayNumber(date), (await getEconomy()).push);
    try {
      r = await fcm.sendTopic(config.pushTopic, msg, false);
    } catch (err) {
      await ref.delete().catch(() => {});
      throw err;
    }
    let direct = { sent: 0, failed: 0 };
    try {
      const s = await col.devices().where("push_enabled", "==", true).get();
      const ids = s.docs.filter((x) => x.data().fcm_token && !x.data().test && x.data().topic_ok !== true).map((x) => x.id);
      if (ids.length) direct = await app.locals.push.sendToDevices(ids, "daily", { date }, { on: true, title: msg.title, body: msg.body });
    } catch (err) { console.error("daily direct push:", err?.message || err); }
    await ref.update({ status: "sent", id: r.id, direct_sent: direct.sent || 0, direct_failed: direct.failed || 0, sent_at: new Date().toISOString() });
    res.json({ ok: true, date, dry_run: false, id: r.id, direct_sent: direct.sent || 0, direct_failed: direct.failed || 0 });
  });
  admin.get("/daily/:date/full", async (req, res) => {
    const snap = await col.daily().doc(req.params.date).get();
    if (!snap.exists) return res.status(404).json({ error: "not found" });
    res.json(snap.data());
  });
  // Privacy policy (Google Play requires a public URL). Company / contact / website come from the
  // admin console (settings/economy.legal), so nothing about the publisher is hard-coded.
  app.get("/privacy", async (_req, res, next) => {
    try {
      const { legal } = await getEconomy();
      const esc = (s) => String(s || "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
      const tpl = await import("node:fs/promises").then((fs) => fs.readFile(staticDir + "privacy.html", "utf8"));
      const contact = legal.contact_email ? `<a href="mailto:${esc(legal.contact_email)}">${esc(legal.contact_email)}</a>` : "the contact address in the store listing";
      res.set("Cache-Control", "public, max-age=600").type("html").send(tpl
        .replaceAll("{{COMPANY}}", esc(legal.company)).replaceAll("{{CONTACT}}", contact)
        .replaceAll("{{WEBSITE}}", esc(legal.website)).replaceAll("{{UPDATED}}", esc(legal.updated)));
    } catch (e) { next(e); }
  });
  // Admin console page (static, holds no secrets; every call it makes needs the admin token).
  app.get("/admin/ui", (_req, res) => res.set({ "Cache-Control": "no-cache", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer" }).sendFile(staticDir + "admin.html"));
  app.locals.makeFriends = makeFriends;
  mountAdmins(app, admin);
  const ecoAdmin = mountEconomy(app, { rateLimited, publicId, replayFn, ...(playVerify ? { playVerify } : {}), ...(fetchFn ? { fetchFn } : {}) });
  mountOps(app, ecoAdmin, { fcm, rateLimited, publicId });
  mountCampaign(app, { rateLimited, durableLimited, publicId, replayFn });
  mountPush(app, admin, { fcm, rateLimited, publicId });
  mountSocial(app, { rateLimited, publicId, ensureWallet: app.locals.ensureWallet, ...(fetchFn ? { fetchFn } : {}) });
  app.use("/admin", admin);
  app.use("/admin", ecoAdmin);

  app.use((err, _req, res, _next) => {
    if (err?.type === "entity.too.large") return res.status(413).json({ error: "payload too large" });
    if (err?.type === "entity.parse.failed") return res.status(400).json({ error: "bad json" });
    console.error(err);
    res.status(500).json({ error: "internal" });
  });
  return app;
}

export { db };
