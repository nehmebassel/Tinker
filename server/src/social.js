// Friends, invite links and sign-in (2026-12-18, Bassel item 43: "friends are in the scoreboard no
// matter"). No player chat of any kind (Bassel: no voice chat).
//
// A player's friend code is their invite code (wallets.ref_code, referrals/{code}); the invite link
// /i/{code} opens the game, which claims the code as an invite (new players) and adds the friend.
// Friendship is mutual and stored on both sides.
//
// Collections:
//   friends/{device}      { list: [device ids], updated_at }
//   accounts/{provider_id} { provider, device_id, name, linked_at }   (fb_<id>, pg_<id>)
//
// Sign-in (Facebook, Google Play Games) is off until the admin turns it on and enters the app id /
// client id; the secrets are server env (FACEBOOK_APP_SECRET, PLAY_GAMES_CLIENT_SECRET).
import { db } from "./db.js";
import { config } from "./config.js";
import { isDeviceId } from "./validate.js";
import { getEconomy } from "./economy.js";

const F = () => db.collection("friends");
const AC = () => db.collection("accounts");
const CODE_RE = /^[A-Z0-9]{6,8}$/;

export async function friendIds(deviceId) {
  if (!isDeviceId(deviceId)) return [];
  const s = await F().doc(deviceId).get();
  return s.exists ? s.data().list || [] : [];
}

// Mutual add, atomically. Returns "added" | "already" | "full".
export async function makeFriends(a, b, max) {
  if (a === b) return "self";
  const ra = F().doc(a), rb = F().doc(b);
  return db.runTransaction(async (tx) => {
    const [sa, sb] = [await tx.get(ra), await tx.get(rb)];
    const la = sa.exists ? sa.data().list || [] : [], lb = sb.exists ? sb.data().list || [] : [];
    if (la.includes(b) && lb.includes(a)) return "already";
    if (la.length >= max || lb.length >= max) return "full";
    const now = new Date().toISOString();
    tx.set(ra, { list: [...new Set([...la, b])], updated_at: now });
    tx.set(rb, { list: [...new Set([...lb, a])], updated_at: now });
    return "added";
  });
}

async function unfriend(a, b) {
  const ra = F().doc(a), rb = F().doc(b);
  await db.runTransaction(async (tx) => {
    const [sa, sb] = [await tx.get(ra), await tx.get(rb)];
    if (sa.exists) tx.set(ra, { list: (sa.data().list || []).filter((x) => x !== b), updated_at: new Date().toISOString() });
    if (sb.exists) tx.set(rb, { list: (sb.data().list || []).filter((x) => x !== a), updated_at: new Date().toISOString() });
  });
}

// The address links point at: the console's public_base_url, else the address this request came to.
export function publicBase(req, cfg) {
  return cfg.server.public_base_url || `${req.protocol}://${req.get("host")}`;
}

export function shareLinks(text, link, cfg) {
  const t = encodeURIComponent(text);
  return {
    whatsapp: cfg.social.share_whatsapp ? `https://wa.me/?text=${t}` : "",
    facebook: cfg.social.share_facebook ? `https://www.facebook.com/sharer/sharer.php?u=${encodeURIComponent(link)}` : "",
  };
}

export function mountSocial(app, { rateLimited, publicId, fetchFn = fetch, ensureWallet }) {
  const bad = (res, s, e) => res.status(s).json({ error: e });
  const guard = (req, res, key) => {
    const d = req.body?.device_id ?? req.query?.device_id;
    if (!isDeviceId(d)) { bad(res, 400, "bad device_id"); return null; }
    if (rateLimited(key + ":" + d)) { bad(res, 429, "slow down"); return null; }
    return d;
  };

  // My code, my invite link, share links and my friends (public ids only, never device ids).
  app.get("/friends", async (req, res) => {
    const d = guard(req, res, "friends"); if (!d) return;
    const cfg = await getEconomy();
    if (!cfg.social.friends) return bad(res, 403, "friends are off");
    const w = await ensureWallet(d, cfg);
    const link = `${publicBase(req, cfg)}/i/${w.ref_code}`;
    const text = cfg.social.share_text.replaceAll("{code}", w.ref_code).replaceAll("{link}", link);
    const ids = await friendIds(d);
    const [devs, prog] = await Promise.all([
      ids.length ? db.getAll(...ids.map((id) => db.collection("devices").doc(id))) : [],
      ids.length ? db.getAll(...ids.map((id) => db.collection("progress").doc(id))) : [],
    ]);
    const friends = ids.map((id, i) => {
      const dv = devs[i]?.exists ? devs[i].data() : {}, p = prog[i]?.exists ? prog[i].data() : {};
      return { player: publicId(id), name: dv.name || p.name || "", country: dv.country || p.country || "ZZ", solved: p.solved || 0, stars: p.stars || 0, last_seen: dv.last_seen || "" };
    });
    res.json({ code: w.ref_code, link, share_text: text, share: shareLinks(text, link, cfg), max: cfg.social.max_friends, friends });
  });

  app.post("/friends/add", async (req, res) => {
    const d = guard(req, res, "friends"); if (!d) return;
    const cfg = await getEconomy();
    if (!cfg.social.friends) return bad(res, 403, "friends are off");
    const code = String(req.body.code || "").toUpperCase().trim();
    if (!CODE_RE.test(code)) return bad(res, 400, "bad code");
    const owner = await db.collection("referrals").doc(code).get();
    if (!owner.exists) return bad(res, 404, "unknown code");
    const other = owner.data().device_id;
    if (other === d) return bad(res, 400, "that's your own code");
    const r = await makeFriends(d, other, cfg.social.max_friends);
    if (r === "full") return bad(res, 409, "friend list is full");
    // Same name rule as GET /friends: the device's name, else the name on its campaign progress.
    const [dv, pg] = await Promise.all([db.collection("devices").doc(other).get(), db.collection("progress").doc(other).get()]);
    const name = (dv.exists && dv.data().name) || (pg.exists && pg.data().name) || "";
    res.json({ ok: true, result: r, friend: { player: publicId(other), name } });
  });

  app.post("/friends/remove", async (req, res) => {
    const d = guard(req, res, "friends"); if (!d) return;
    const pid = String(req.body.player || "");
    const other = (await friendIds(d)).find((id) => publicId(id) === pid);
    if (!other) return bad(res, 404, "not a friend");
    await unfriend(d, other);
    res.json({ ok: true });
  });

  // ---------------------------------------------------------------- sign-in (off by default)
  // Links a provider account to this device: the player's name comes along and, for Facebook, friends
  // who also play (and linked) become game friends. Progress stays keyed by the device.
  async function link(provider, pid, name, d) {
    const id = `${provider}_${pid}`;
    const ref = AC().doc(id);
    const prev = await ref.get();
    await ref.set({ provider, device_id: d, name: String(name || "").slice(0, 40), linked_at: new Date().toISOString(),
      ...(prev.exists && prev.data().device_id !== d ? { previous_device: prev.data().device_id } : {}) }, { merge: true });
    await db.collection("devices").doc(d).set({ [provider + "_linked"]: true, ...(name ? { account_name: String(name).slice(0, 40) } : {}) }, { merge: true });
    return id;
  }

  app.post("/auth/facebook", async (req, res) => {
    const d = guard(req, res, "auth"); if (!d) return;
    const cfg = await getEconomy();
    if (!cfg.social.facebook_signin || !cfg.social.facebook_app_id || !config.facebookAppSecret) return bad(res, 403, "Facebook sign-in is off");
    const tok = req.body.access_token;
    if (typeof tok !== "string" || tok.length < 20 || tok.length > 4096) return bad(res, 400, "bad token");
    const appTok = `${cfg.social.facebook_app_id}|${config.facebookAppSecret}`;
    const g = "https://graph.facebook.com/v19.0";
    try {
      const dbg = await (await fetchFn(`${g}/debug_token?input_token=${encodeURIComponent(tok)}&access_token=${encodeURIComponent(appTok)}`)).json();
      const data = dbg?.data || {};
      if (!data.is_valid || String(data.app_id) !== cfg.social.facebook_app_id) return bad(res, 401, "Facebook did not accept the sign-in");
      const me = await (await fetchFn(`${g}/me?fields=id,name&access_token=${encodeURIComponent(tok)}`)).json();
      if (!me?.id || String(me.id) !== String(data.user_id)) return bad(res, 401, "Facebook did not accept the sign-in");
      await link("fb", me.id, me.name, d);
      let added = 0;
      if (cfg.social.friends) {
        const fr = await (await fetchFn(`${g}/me/friends?limit=500&access_token=${encodeURIComponent(tok)}`)).json();
        for (const f of (fr?.data || []).slice(0, cfg.social.max_friends)) {
          const a = await AC().doc(`fb_${f.id}`).get();
          if (a.exists && a.data().device_id && a.data().device_id !== d) {
            if ((await makeFriends(d, a.data().device_id, cfg.social.max_friends)) === "added") added++;
          }
        }
      }
      res.json({ ok: true, provider: "facebook", name: me.name || "", friends_added: added });
    } catch (e) { console.error("facebook sign-in", e?.message || e); bad(res, 502, "Facebook could not be reached"); }
  });

  // Play Games Services v2: the app sends a server auth code (requestServerSideAccess).
  app.post("/auth/playgames", async (req, res) => {
    const d = guard(req, res, "auth"); if (!d) return;
    const cfg = await getEconomy();
    if (!cfg.social.play_games_signin || !cfg.social.play_games_client_id || !config.playGamesClientSecret) return bad(res, 403, "Play Games sign-in is off");
    const code = req.body.server_auth_code;
    if (typeof code !== "string" || code.length < 10 || code.length > 2048) return bad(res, 400, "bad code");
    try {
      const t = await fetchFn("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ code, client_id: cfg.social.play_games_client_id, client_secret: config.playGamesClientSecret, grant_type: "authorization_code", redirect_uri: "" }) });
      const tj = await t.json();
      if (!t.ok || !tj.access_token) return bad(res, 401, "Google did not accept the sign-in");
      const p = await (await fetchFn("https://games.googleapis.com/games/v1/players/me", { headers: { Authorization: "Bearer " + tj.access_token } })).json();
      if (!p?.playerId) return bad(res, 401, "Google did not accept the sign-in");
      await link("pg", p.playerId, p.displayName, d);
      res.json({ ok: true, provider: "playgames", name: p.displayName || "" });
    } catch (e) { console.error("play games sign-in", e?.message || e); bad(res, 502, "Google could not be reached"); }
  });
}
