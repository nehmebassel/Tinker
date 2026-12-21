// Economy + monetization (2026-11-03): coins, tries, hints, skips, ads, no-ads passes, invites, store
// purchases, the earnings ledger and the admin console. Everything a business decision can change lives
// in Firestore settings/economy and is edited from /admin/ui. The DEFAULTS below are only what a fresh
// install starts with. Secrets (Stripe) live in settings/secrets and are never returned unmasked.
//
// Collections (named database "tinker"):
//   settings/economy   runtime config (features, prices, rewards, ads, products, payments)
//   settings/secrets   { stripe_secret_key, stripe_webhook_secret }
//   wallets/{device}   coins, no-ads expiry, invite code, streak, ad counters, rewarded levels
//   ledger/{id}        every money event (ads, purchases, refunds) and every coin movement
//   referrals/{code}   invite code -> device
//   progress/{device}  campaign progress for the campaign leaderboard
//
// Trust model: coins are server-side (a client can't mint them). Ad rewards are client-reported and
// capped per day; real ad revenue comes from the ad network's report, the ledger holds ESTIMATES
// (eCPM set in the console) and says so. Store purchases are verified with the store before credit.
import express from "express";
import { createHmac, timingSafeEqual, randomBytes } from "node:crypto";
import { db } from "./db.js";
import { config, gameToday, addDays, setDayRule } from "./config.js";
import { isDeviceId, isCountry, isDate, validSolution, solutionFits } from "./validate.js";
import { replay } from "./godot.js";
import { adminGate, ownerOnly, enabledOwners, auditWrites } from "./admins.js";
import { campaignScore } from "./campaign.js";
import { resolveLevel, rewardKey, alreadyRewarded } from "./levelids.js";
import { bust } from "./boards.js";
import { readFile } from "node:fs/promises";
import { AD_NETWORKS, NETWORK_IDS, networkDefaults, placementDefaults, audienceDefaults, validateAds, publicAds, adSecrets, secretKey, secretEnv, ALL_SECRET_KEYS } from "./adnetworks.js";
import { join } from "node:path";
import { FIREBASE_SECRETS } from "./push.js";

export const DEFAULTS = {
  features: {
    coins: true,                 // master switch for the economy
    daily_bonus: true,           // coins for opening the game each day (+ streak)
    refill_tries_on_new_level: true,
    extra_tries: true,           // spend coins on a try / a full refill
    hints: true,                 // spend coins: show where one part goes (campaign only)
    skip: true,                  // spend coins: mark a campaign level solved
    rewarded_ads: true,          // watch an ad -> a try or coins
    interstitial_ads: false,     // an ad between levels every N levels (off: they hurt retention early on)
    purchases: true,             // the shop (coin packs, no-ads passes)
    referrals: true,             // invite a friend -> both get coins
  },
  economy: {
    start_coins: 50,
    level_reward: 10,            // first solve of a campaign level
    daily_reward: 20,            // solving the Daily (server-verified score)
    daily_bonus: 10,             // opening the game, once per UTC day
    streak_step: 5,              // + per consecutive day, up to streak_max days
    streak_max: 7,
    extra_try_cost: 20,
    refill_cost: 50,
    hint_cost: 30,
    skip_cost: 100,
    ad_reward_coins: 15,
    ad_reward_tries: 1,
    ad_reward_hints: 0,          // hints for a rewarded ad (0 = the ad gives coins or tries only)
    ads_per_day_cap: 6,          // rewarded ads per device per UTC day
    referral_inviter: 100,       // paid when the invited friend solves their first level
    referral_invitee: 50,        // paid when the code is claimed
  },
  ads: {
    // house (placeholder, works everywhere) | h5 (web: Google H5 Games Ads) | admob (Android, AdMob only)
    // | networks (Android: the networks switched on below, in each placement's order; house ad as fallback)
    provider: "house",
    h5_client_id: "",            // ca-pub-... (AdSense, H5 Games Ads approved)
    h5_test_mode: true,
    admob_app_id: "",
    admob_rewarded_unit: "",
    admob_interstitial_unit: "",
    interstitial_every_levels: 4,
    est_ecpm_rewarded_usd: 8,    // estimate only, for the ledger; the ad network's report is the truth
    est_ecpm_interstitial_usd: 4,
    est_ecpm_banner_usd: 0.5,
    est_ecpm_app_open_usd: 5,
    networks: networkDefaults(),        // one card per ad network in the console (adnetworks.js)
    placements: placementDefaults(),    // per format: order of networks, caps, cooldowns
    audience: audienceDefaults(),       // 13+, not Families, Teen ad ceiling, non-personalised by default
  },
  payments: {
    mode: "test",                // test: purchases are granted free and marked TEST | live: real stores only
    google_play: true,
    stripe: false,               // web (PWA) checkout
    apple: false,                // App Store (needs the Apple account)
    stripe_publishable_key: "",
    currency: "USD",
  },
  legal: {
    company: "OTONOMY",          // shown on /privacy and in the store listing
    contact_email: "",           // privacy / support contact (required by Google Play); set in the console
    website: "https://otono.my",
    updated: "2026-11-03",
  },
  // Server behaviour (2026-12-18, Bassel: "every hardcoded server value becomes an admin setting").
  // Today's values are the defaults, so an install with nothing saved behaves exactly as before.
  server: {
    board_size: config.boardSize,      // rows on every board ("Top 100")
    board_cache_seconds: 30,           // boards are cached this long in the server (and by browsers)
    hide_test_users: true,             // demo players (admin "test users") never show on live boards
    online_seconds: 150,               // "online" = pinged within this many seconds (the game pings every 60 s)
    rate_limit_per_min: config.rateLimitPerMin, // requests per device per endpoint per minute
    replay_per_min: 6,                 // proofs (Daily score, campaign level, shared level) per device per minute; survives restarts
    admin_lockout_attempts: 10,        // wrong admin sign-ins from one address before a lockout
    admin_lockout_minutes: 10,
    invite_window_days: 7,             // a new player can claim an invite code this many days after install
    daily_early_minutes: 15,           // tomorrow's Daily is served this many minutes before the day turns (clock skew)
    generate_retries: 3,               // daily generator attempts (each with a new salt) before an alert
    elapsed_min_ms: 1000,              // a Daily score faster than this is refused
    elapsed_ms_per_part: 250,          // + this per part placed
    elapsed_sim_factor: 0.5,           // + this share of the machine's own run time (replay ticks)
    api_base_url: "",                  // the game's server address; empty = the address built into the app
    public_base_url: "",               // used in invite and share links; empty = this server's own address
  },
  // When the game's day turns over (the Daily, the login bonus, the ad cap).
  day: { tz: "UTC", reset_hour: 0 },
  push: {
    // Push on/off for the whole game. It only sends when credentials exist too (the Firebase service
    // account pasted in the console, or Google's own credentials on Cloud Run): push.js pushState().
    enabled: true,
    daily_title: config.pushTitle,
    daily_body: config.pushBody,       // {day} = the Daily's number
    // Pushes to one player when something happens to them. {placeholders} are filled in by the server.
    events: {
      daily: { on: true },             // "today's puzzle is ready" (texts above)
      attempts_granted: { on: true, title: "Free attempts for you", body: "You got {n} free attempts. Come and use them!" },
      attempts_refilled: { on: true, title: "Your attempts are back", body: "Your attempts have refilled. Ready for the next level?" },
      overtaken: { on: true, title: "{name} passed you", body: "{name} just overtook you on the Tinker board. You are now #{rank}." },
    },
    overtaken_max: 20,                 // players told "overtaken" after one solve, at most
    overtaken_gap_minutes: 60,         // at most one "overtaken" push per player in this many minutes
  },
  // Tries per level (item 37): start with `start`, +`bonus_per_pass` for every level passed (up to
  // `max_pool`). At 0: buy (economy.extra_try_cost / refill_cost) or wait `wait_hours` for a refill to
  // `start`. Free test runs: when on, the first N runs of a level cost nothing.
  tries: {
    enabled: true,
    start: config.triesLimit,
    bonus_per_pass: 3,
    max_pool: 30,
    wait_hours: config.triesWindowHours,
    free_test_runs: false,
    free_test_runs_per_level: 3,
  },
  // Friends, sharing and sign-in (item 43). Sign-in providers are off until their keys are entered.
  social: {
    friends: true,
    max_friends: 200,
    friends_on_boards: true,           // friends pinned with their rank on every board
    share_whatsapp: true,
    share_facebook: true,
    share_text: "Can you beat me in Tinker? My friend code is {code}: {link}",
    play_games_signin: false,
    play_games_client_id: "",          // OAuth web client id (Play Games Services); its secret is server env
    facebook_signin: false,
    facebook_app_id: "",               // the app secret is server env FACEBOOK_APP_SECRET
    board_friends_max: 50,             // friends whose rank is counted on one board (beyond the top rows)
  },
  campaign: {
    verified_only: false,              // campaign boards count only replay-verified levels (POST /progress/level)
    two_star_slack: 1,                 // no longer used by the star rule (2026-12-21); kept for older consoles and apps
    star_time_s: 60,                   // time star: solved within this many seconds (a level's stars.time_s wins)
    star_attempts: 1,                  // attempts star: solved within this many attempts, winning run included
  },
  admin: {
    legacy_token_enabled: true,        // the shared ADMIN_TOKEN still opens the console (turn off once admins exist)
    session_hours: 12,
    allow_secrets_in_firestore: false, // Stripe keys belong in the server environment (Secret Manager)
  },
  products: [
    { id: "coins_200", title: "Handful of coins", coins: 200, no_ads_days: 0, price_usd: 0.99, active: true },
    { id: "coins_1200", title: "Bag of coins", coins: 1200, no_ads_days: 0, price_usd: 4.99, active: true, badge: "Popular" },
    { id: "coins_2600", title: "Chest of coins", coins: 2600, no_ads_days: 0, price_usd: 9.99, active: true, badge: "Best value" },
    { id: "noads_7d", title: "No ads for 7 days", coins: 0, no_ads_days: 7, price_usd: 1.99, active: true },
    { id: "noads_30d", title: "No ads for 30 days", coins: 0, no_ads_days: 30, price_usd: 3.99, active: true },
    { id: "noads_forever", title: "No ads, forever", coins: 0, no_ads_days: 36500, price_usd: 7.99, active: true },
    { id: "starter_pack", title: "Starter pack: 500 coins + 7 days no ads", coins: 500, no_ads_days: 7, price_usd: 2.99, active: true, once: true },
    // Items (item 38). Off until the admin turns them on (and, for Google Play, creates the product id).
    // coin_price > 0 also sells it for coins in the game.
    { id: "skin_hero_astro", kind: "skin", title: "Astronaut hero", coins: 0, no_ads_days: 0, price_usd: 0.99, coin_price: 400, active: false, once: true, grants: { skins: ["hero_astro"] } },
    { id: "skin_hero_lab", kind: "skin", title: "Lab coat hero", coins: 0, no_ads_days: 0, price_usd: 0.99, coin_price: 400, active: false, once: true, grants: { skins: ["hero_lab"] } },
    { id: "world_pack_1", kind: "world", title: "Bonus world pack", coins: 0, no_ads_days: 0, price_usd: 1.99, coin_price: 0, active: false, once: true, grants: { worlds: ["bonus_1"] } },
    { id: "schools_edition", kind: "entitlement", title: "Schools edition", coins: 0, no_ads_days: 36500, price_usd: 19.99, coin_price: 0, active: false, once: true, grants: { entitlements: ["schools"] } },
  ],
};

const FIREBASE_SECRET_KEYS = () => Object.keys(FIREBASE_SECRETS);
const SPEND_ITEMS = { extra_try: "extra_try_cost", refill: "refill_cost", hint: "hint_cost", skip: "skip_cost" };
const SPEND_FEATURE = { extra_try: "extra_tries", refill: "extra_tries", hint: "hints", skip: "skip" };
const PRODUCT_ID_RE = /^[a-z0-9_.]{2,64}$/;
const CODE_RE = /^[A-Z0-9]{6,8}$/;
const TEST_PREFIX = "test-user-";

const S = () => db.collection("settings");
const W = () => db.collection("wallets");
const L = () => db.collection("ledger");
const R = () => db.collection("referrals");
const P = () => db.collection("progress");

function merge(def, over) {
  if (Array.isArray(def)) return Array.isArray(over) ? over : def;
  if (def && typeof def === "object") {
    const o = { ...def };
    for (const k of Object.keys(def)) if (over && over[k] !== undefined) o[k] = merge(def[k], over[k]);
    return o;
  }
  return over === undefined || over === null || typeof over !== typeof def ? def : over;
}

// Products saved before 2026-12-18 have no kind / grants / coin_price: fill them in.
export function normProduct(p) {
  const g = p.grants && typeof p.grants === "object" ? p.grants : {};
  const list = (v) => (Array.isArray(v) ? v.filter((x) => typeof x === "string" && /^[a-z0-9_.-]{1,40}$/.test(x)).slice(0, 50) : []);
  const grants = { skins: list(g.skins), worlds: list(g.worlds), entitlements: list(g.entitlements) };
  const kind = typeof p.kind === "string" && p.kind ? p.kind
    : grants.entitlements.length ? "entitlement" : grants.worlds.length ? "world" : grants.skins.length ? "skin" : p.coins ? "coins" : "no_ads";
  return { ...p, kind, grants, coin_price: Number.isInteger(p.coin_price) && p.coin_price > 0 ? p.coin_price : 0 };
}

let cache = { at: 0, cfg: null, version: 0 };
export async function getEconomy(force = false) {
  if (!force && cache.cfg && Date.now() - cache.at < 15000) return cache.cfg;
  const snap = await S().doc("economy").get();
  const raw = snap.exists ? snap.data() : {};
  const cfg = merge(DEFAULTS, raw);
  cfg.products = cfg.products.map(normProduct);
  migrateAds(cfg);
  setDayRule(cfg.day);
  cache = { at: Date.now(), cfg, version: Number.isInteger(raw.version) ? raw.version : 0 };
  return cfg;
}
// AdMob ids saved before the Ads tab (2026-12-18) move into the AdMob card; the old fields stay filled
// from the card, because installed 0.3.x games read them.
export function migrateAds(cfg) {
  const a = cfg.ads, m = a.networks.admob;
  if (!m.app_id_android && a.admob_app_id) m.app_id_android = a.admob_app_id;
  if (!m.rewarded_unit && a.admob_rewarded_unit) m.rewarded_unit = a.admob_rewarded_unit;
  if (!m.interstitial_unit && a.admob_interstitial_unit) m.interstitial_unit = a.admob_interstitial_unit;
  a.admob_app_id = m.app_id_android; a.admob_rewarded_unit = m.rewarded_unit; a.admob_interstitial_unit = m.interstitial_unit;
  for (const id of NETWORK_IDS) a.networks[id] = merge(networkDefaults()[id], a.networks[id] || {});
}

export async function economyVersion() { await getEconomy(); return cache.version; }
export function dropEconomyCache() { cache = { at: 0, cfg: null, version: 0 }; }

// Secrets come from the server environment (Cloud Run / the VM env file, filled from Secret Manager).
// A copy still stored in Firestore settings/secrets (the pre-2026-12-18 way) is used only when the
// environment has none, and the console flags it so it can be moved and deleted.
const SECRET_ENV = { stripe_secret_key: "stripeSecretKey", stripe_webhook_secret: "stripeWebhookSecret" };
async function getSecrets() {
  const s = await S().doc("secrets").get();
  const fs = s.exists ? s.data() : {};
  const out = {}, source = {};
  for (const [k, ck] of Object.entries(SECRET_ENV)) {
    if (config[ck]) { out[k] = config[ck]; source[k] = "env"; } else if (fs[k]) { out[k] = fs[k]; source[k] = "firestore"; } else { out[k] = ""; source[k] = ""; }
  }
  return { ...out, _source: source };
}

// For the console: each ad secret masked, where it comes from, and the env var that should hold it.
async function adSecretsView(cfg) {
  const snap = await S().doc("secrets").get();
  const all = adSecrets(process.env, snap.exists ? snap.data() : {}, cfg.admin.allow_secrets_in_firestore);
  const out = {};
  for (const n of AD_NETWORKS) for (const x of n.secrets) {
    const k = secretKey(n.id, x.k);
    out[k] = { masked: mask(all[k].value), source: all[k].source, env: secretEnv(n.id, x.k) };
  }
  return out;
}

// Server-side use (reward callbacks, revenue reports): the value of one ad secret, or "".
export async function adSecret(net, key) {
  const cfg = await getEconomy();
  const snap = await S().doc("secrets").get();
  return adSecrets(process.env, snap.exists ? snap.data() : {}, cfg.admin.allow_secrets_in_firestore)[secretKey(net, key)]?.value || "";
}

function mask(v) {
  return v ? "••••" + String(v).slice(-4) : "";
}

// What a client may see: no secrets, nothing about the ledger.
export function publicEconomy(cfg) {
  return {
    features: cfg.features,
    economy: cfg.economy,
    ads: {
      provider: cfg.ads.provider, h5_client_id: cfg.ads.h5_client_id, h5_test_mode: cfg.ads.h5_test_mode,
      admob_app_id: cfg.ads.admob_app_id, admob_rewarded_unit: cfg.ads.admob_rewarded_unit,
      admob_interstitial_unit: cfg.ads.admob_interstitial_unit, interstitial_every_levels: cfg.ads.interstitial_every_levels,
      ...publicAds(cfg.ads),
    },
    payments: { mode: cfg.payments.mode, google_play: cfg.payments.google_play, stripe: cfg.payments.stripe, apple: cfg.payments.apple, currency: cfg.payments.currency },
    legal: { company: cfg.legal.company, contact_email: cfg.legal.contact_email, website: cfg.legal.website },
    products: cfg.products.filter((p) => p.active).map(({ id, title, coins, no_ads_days, price_usd, badge, once, kind, grants, coin_price }) =>
      ({ id, title, coins, no_ads_days, price_usd, badge: badge || "", once: Boolean(once), kind, grants, coin_price })),
    tries: cfg.tries,
    social: {
      friends: cfg.social.friends, max_friends: cfg.social.max_friends, friends_on_boards: cfg.social.friends_on_boards,
      share_whatsapp: cfg.social.share_whatsapp, share_facebook: cfg.social.share_facebook, share_text: cfg.social.share_text,
      play_games_signin: cfg.social.play_games_signin && Boolean(cfg.social.play_games_client_id), play_games_client_id: cfg.social.play_games_client_id,
      facebook_signin: cfg.social.facebook_signin && Boolean(cfg.social.facebook_app_id), facebook_app_id: cfg.social.facebook_app_id,
    },
    campaign: { two_star_slack: cfg.campaign.two_star_slack, star_time_s: cfg.campaign.star_time_s, star_attempts: cfg.campaign.star_attempts },
  };
}

// Server-side checks for a config saved from the console.
const IANA_OK = (tz) => { try { new Intl.DateTimeFormat("en-US", { timeZone: tz }); return true; } catch { return false; } };
export function validateConfig(cfg) {
  if (!["house", "h5", "admob", "networks"].includes(cfg.ads.provider)) return "bad ad provider";
  const adErr = validateAds(cfg.ads);
  if (adErr) return adErr;
  if (!["test", "live"].includes(cfg.payments.mode)) return "bad payments mode";
  const ids = new Set();
  for (const p of cfg.products) {
    if (!PRODUCT_ID_RE.test(p.id || "") || !(p.price_usd >= 0) || !(p.coins >= 0) || !(p.no_ads_days >= 0) || !(p.coin_price >= 0)) return "bad product " + (p.id || "?");
    if (ids.has(p.id)) return "duplicate product " + p.id;
    ids.add(p.id);
  }
  for (const sec of ["economy", "server", "tries"]) {
    for (const [k, v] of Object.entries(cfg[sec])) if (typeof v === "number" && (!Number.isFinite(v) || v < 0)) return `bad number: ${sec}.${k}`;
  }
  const S = cfg.server, T = cfg.tries;
  if (!Number.isInteger(S.board_size) || S.board_size < 5 || S.board_size > 500) return "board size: 5 to 500";
  if (S.online_seconds < 30) return "online window: at least 30 seconds";
  if (S.rate_limit_per_min < 1 || S.replay_per_min < 1) return "rate limits: at least 1 a minute";
  if (S.admin_lockout_attempts < 3 || S.admin_lockout_minutes < 1) return "admin lockout: at least 3 attempts and 1 minute";
  if (!Number.isInteger(S.generate_retries) || S.generate_retries < 1 || S.generate_retries > 10) return "generator retries: 1 to 10";
  if (S.elapsed_sim_factor > 1) return "elapsed: the run-time share is 0 to 1";
  for (const k of ["api_base_url", "public_base_url"]) if (S[k] && !/^https:\/\/[a-z0-9.-]+(:\d+)?(\/[\w./-]*)?$/i.test(S[k])) return k + " must be an https:// address";
  if (!IANA_OK(cfg.day.tz)) return "unknown time zone: " + cfg.day.tz;
  if (!Number.isInteger(cfg.day.reset_hour) || cfg.day.reset_hour < 0 || cfg.day.reset_hour > 23) return "day reset hour: 0 to 23";
  if (!Number.isInteger(T.start) || T.start < 1 || T.max_pool < T.start) return "tries: start at least 1, pool at least start";
  if (T.wait_hours <= 0) return "tries: the wait must be more than 0 hours";
  if (cfg.admin.session_hours < 1 || cfg.admin.session_hours > 720) return "admin sessions: 1 to 720 hours";
  if (!cfg.push.daily_title.trim() || cfg.push.daily_title.length > 80 || !cfg.push.daily_body.trim() || cfg.push.daily_body.length > 240) return "push text: title 1-80, body 1-240 characters";
  for (const [k, ev] of Object.entries(cfg.push.events)) {
    if (ev.title === undefined) continue;
    if (!ev.title.trim() || ev.title.length > 80 || !ev.body.trim() || ev.body.length > 240) return `push "${k}" text: title 1-80, body 1-240 characters`;
  }
  if (!Number.isInteger(cfg.push.overtaken_max) || cfg.push.overtaken_max < 1 || cfg.push.overtaken_max > 100) return "overtaken pushes per solve: 1 to 100";
  if (!Number.isInteger(cfg.push.overtaken_gap_minutes) || cfg.push.overtaken_gap_minutes < 0 || cfg.push.overtaken_gap_minutes > 10080) return "minutes between overtaken pushes: 0 to 10080";
  const C = cfg.campaign;
  if (!Number.isInteger(C.star_time_s) || C.star_time_s < 5 || C.star_time_s > 3600) return "time star: 5 to 3600 seconds";
  if (!Number.isInteger(C.star_attempts) || C.star_attempts < 1 || C.star_attempts > 50) return "attempts star: 1 to 50 attempts";
  if (cfg.social.share_text.length > 300) return "share text: up to 300 characters";
  if (cfg.social.play_games_client_id && !/^[\w.-]{10,200}$/.test(cfg.social.play_games_client_id)) return "bad Play Games client id";
  if (cfg.social.facebook_app_id && !/^\d{5,30}$/.test(cfg.social.facebook_app_id)) return "the Facebook app id is digits";
  return "";
}

// Who showed an ad: house, h5 or one of the console's networks. Anything else books as house (no revenue).
function adProvider(p) { return p === "h5" || NETWORK_IDS.includes(p) ? p : "house"; }
function adIsTest(cfg, provider) {
  if (provider === "house") return true;
  if (provider === "h5") return Boolean(cfg.ads.h5_test_mode);
  return Boolean(cfg.ads.networks[provider]?.test_mode);
}

function newCode() {
  const a = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  let s = "";
  for (const b of randomBytes(6)) s += a[b % a.length];
  return s;
}

function walletView(w, cfg) {
  const now = new Date().toISOString();
  return {
    coins: w.coins || 0,
    no_ads: Boolean(w.no_ads_until && w.no_ads_until > now),
    no_ads_until: w.no_ads_until || "",
    ref_code: w.ref_code || "",
    referred_by: w.referred_by ? true : false,
    streak: w.streak || 0,
    bonus_today: w.last_bonus_date === gameToday(),
    ads_left_today: Math.max(0, cfg.economy.ads_per_day_cap - (w.ads_date === gameToday() ? w.ads_count || 0 : 0)),
    free_hints: w.free_hints || 0,
    granted_attempts: w.granted_attempts || 0,   // attempts an admin gave, waiting for /wallet/claim-attempts
    bought: w.bought || [],
    owned: { skins: w.owned?.skins || [], worlds: w.owned?.worlds || [], entitlements: w.owned?.entitlements || [] },
  };
}

async function ensureWallet(deviceId, cfg) {
  const ref = W().doc(deviceId);
  const snap = await ref.get();
  if (snap.exists) return snap.data();
  // Reserve a unique invite code, then create the wallet (create() fails if a parallel call won).
  let code = newCode();
  for (let i = 0; i < 5; i++) {
    try { await R().doc(code).create({ device_id: deviceId, created_at: new Date().toISOString() }); break; } catch (e) {
      if (e?.code !== 6) throw e;
      code = newCode();
    }
  }
  const w = { device_id: deviceId, coins: cfg.features.coins ? cfg.economy.start_coins : 0, no_ads_until: "", ref_code: code,
    referred_by: "", streak: 0, last_bonus_date: "", ads_date: "", ads_count: 0, rewarded: [], bought: [],
    test: deviceId.startsWith(TEST_PREFIX), created_at: new Date().toISOString() };
  try {
    await ref.create(w);
    if (w.coins) await ledger({ kind: "coins", type: "start", device_id: deviceId, coins: w.coins });
    return w;
  } catch (e) {
    if (e?.code === 6) { await R().doc(code).delete().catch(() => {}); return (await ref.get()).data(); }
    throw e;
  }
}

export async function ledger(e, tx = null) {
  const doc = { ts: new Date().toISOString(), date: gameToday(), amount_usd: 0, coins: 0, test: false, source: "", product: "", ref: "", ...e };
  const ref = e.id ? L().doc(e.id) : L().doc();
  delete doc.id;
  if (tx) tx.set(ref, doc); else await ref.set(doc);
}

// Coins in and out, atomically. fn(w) returns {coins, set, ledger[]} or throws {status, error}.
async function mutate(deviceId, cfg, fn) {
  await ensureWallet(deviceId, cfg);
  const ref = W().doc(deviceId);
  return db.runTransaction(async (tx) => {
    const w = (await tx.get(ref)).data();
    const r = await fn(w, tx);
    const coins = (w.coins || 0) + (r.coins || 0);
    if (coins < 0) throw { status: 402, error: "not enough coins" };
    // updated_at: when the wallet last changed (the "active in 7 days" audience of an attempts grant).
    tx.update(ref, { coins, ...(r.set || {}), updated_at: new Date().toISOString() });
    for (const e of r.ledger || []) await ledger({ device_id: deviceId, ...e }, tx);
    return { ...w, coins, ...(r.set || {}) };
  });
}

function grantFor(product) {
  const g = normProduct(product).grants;
  return { coins: product.coins || 0, no_ads_days: product.no_ads_days || 0, ...g };
}
// Skins, worlds and entitlements a product gives, merged into the wallet's `owned`.
function addOwned(owned, g) {
  const o = { skins: [...(owned?.skins || [])], worlds: [...(owned?.worlds || [])], entitlements: [...(owned?.entitlements || [])] };
  for (const k of ["skins", "worlds", "entitlements"]) for (const x of g[k] || []) if (!o[k].includes(x)) o[k].push(x);
  return o;
}
function ownsAll(owned, g) {
  const items = ["skins", "worlds", "entitlements"].flatMap((k) => (g[k] || []).map((x) => [k, x]));
  return items.length > 0 && items.every(([k, x]) => (owned?.[k] || []).includes(x));
}

function extendNoAds(current, days) {
  if (!days) return current || "";
  const base = current && current > new Date().toISOString() ? new Date(current) : new Date();
  base.setUTCDate(base.getUTCDate() + days);
  return base.toISOString();
}

// One purchase, once (keyed by the store's order id), credited atomically with its ledger line.
async function creditPurchase(deviceId, cfg, product, { source, orderId, amountUsd, test }) {
  const id = `buy_${source}_${String(orderId).replace(/[^\w.-]/g, "_").slice(0, 120)}`;
  if ((await L().doc(id).get()).exists) return { duplicate: true };
  const g = grantFor(product);
  const w = await mutate(deviceId, cfg, async (w, tx) => {
    if ((await tx.get(L().doc(id))).exists) throw { status: 409, error: "already credited" };
    // A one-time product paid for a second time (two checkouts opened in parallel) is still fulfilled:
    // the player paid, so they get it (flagged in the ledger for a refund decision). Codex PR #9.
    const again = Boolean(product.once && (w.bought || []).includes(product.id));
    if (again && source === "test") throw { status: 409, error: "already bought" };
    return {
      coins: g.coins,
      set: { no_ads_until: extendNoAds(w.no_ads_until, g.no_ads_days), bought: [...new Set([...(w.bought || []), product.id])], owned: addOwned(w.owned, g) },
      ledger: [{ id, kind: "money", type: "purchase", source, product: product.id, ref: String(orderId), amount_usd: amountUsd, coins: g.coins, test: Boolean(test), ...(again ? { duplicate_once: true } : {}) }],
    };
  });
  return { wallet: w };
}

// ------------------------------------------------------------------ store verification
// Google Play: purchases.products.get with the server's service account (granted in Play Console →
// Users and permissions). Injected in tests.
export async function verifyGooglePlay(packageName, productId, token) {
  const { GoogleAuth } = await import("google-auth-library");
  const auth = new GoogleAuth({ scopes: ["https://www.googleapis.com/auth/androidpublisher"] });
  const client = await auth.getClient();
  const base = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${encodeURIComponent(packageName)}/purchases/products/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(token)}`;
  let r;
  try { r = await client.request({ url: base }); } catch (e) { return { ok: false, error: "google: " + (e?.response?.data?.error?.message || e.message) }; }
  const d = r.data || {};
  if (d.purchaseState !== 0) return { ok: false, error: "purchase not completed (state " + d.purchaseState + ")" };
  // Consuming makes the product buyable again. It is done by the caller only AFTER the credit is stored
  // (Codex PR #9): consumed-but-not-credited would mean paid and nothing received. An unconsumed purchase
  // is re-sent by the app on its next start (queryPurchasesAsync), and the credit is idempotent per order.
  const consume = async () => {
    if (d.consumptionState === 0) await client.request({ url: base + ":consume", method: "POST" }).catch((e) => console.error("consume failed", e?.message));
  };
  return { ok: true, orderId: d.orderId || token.slice(-24), test: d.purchaseType === 0 /* license tester */, consume };
}

function stripeSigOk(raw, header, secret) {
  if (!raw || !header || !secret) return false;
  const parts = Object.fromEntries(String(header).split(",").map((kv) => kv.split("=")));
  if (!parts.t || !parts.v1) return false;
  if (Math.abs(Date.now() / 1000 - Number(parts.t)) > 600) return false;
  const want = createHmac("sha256", secret).update(`${parts.t}.${raw}`).digest("hex");
  const a = Buffer.from(want), b = Buffer.from(parts.v1);
  return a.length === b.length && timingSafeEqual(a, b);
}

// ------------------------------------------------------------------ test users (leaderboard demo data)
const TEST_NAMES = ["Gizmo Gwen", "Lever Leo", "Pulley Pia", "Cog Carl", "Sprocket Sam", "Ratchet Rae", "Widget Wes",
  "Bolt Bea", "Piston Pat", "Hinge Hana", "Axle Ari", "Spring Sol"];
const TEST_COUNTRIES = ["LB", "US", "GB", "FR", "DE", "CA", "AE", "JP", "BR", "IN", "AU", "ES"];

async function seedTestUsers(publicLevelFor) {
  const made = [];
  for (let i = 0; i < TEST_NAMES.length; i++) {
    const dev = `${TEST_PREFIX}${String(i + 1).padStart(4, "0")}`;
    const name = TEST_NAMES[i], country = TEST_COUNTRIES[i];
    await db.collection("devices").doc(dev).set({ name, country, test: true }, { merge: true });
    const solved = 3 + ((i * 7) % 34), parts = solved + (i % 5) * 2, stars = solved + (i % 4) * Math.floor(solved / 3);
    await P().doc(dev).set({ device_id: dev, name, country, solved, parts, stars, verified: true, score: campaignScore(stars, solved, parts), test: true, updated_at: new Date().toISOString() });
    for (const date of [gameToday(), addDays(gameToday(), -1)]) {
      if (!(await publicLevelFor(date))) continue;
      await db.collection("scores").doc(`${date}_${dev}`).set({ date, device_id: dev, country, name, parts: 1 + (i % 3), ms: 9000 + i * 3700 + (date === gameToday() ? 0 : 1500),
        hash: "test", ticks: 0, solution: [], test: true, created_at: new Date().toISOString() });
    }
    made.push(name);
  }
  bust("");
  return made;
}

async function removeTestUsers() {
  let n = 0;
  for (const c of ["scores", "progress", "devices", "wallets"]) {
    const snap = await db.collection(c).where("test", "==", true).get();
    await Promise.all(snap.docs.map((d) => d.ref.delete()));
    n += snap.size;
  }
  bust("");
  return n;
}

// ------------------------------------------------------------------ admin gate
// Admin accounts and the shared-token fallback: admins.js (2026-12-18).
export { adminGate } from "./admins.js";

// Admin writes that must happen once even when the console (or a flaky network) sends them twice:
// the caller passes an operation id; the first result is stored in admin_ops/{op} and replayed.
const OP_RE = /^[A-Za-z0-9_-]{8,64}$/;
export async function onceOp(op, fn) {
  if (!op) return fn();
  if (!OP_RE.test(op)) throw { status: 400, error: "bad op" };
  const ref = db.collection("admin_ops").doc(op);
  try { await ref.create({ status: "running", at: new Date().toISOString() }); } catch (e) {
    if (e?.code !== 6) throw e;
    const prev = (await ref.get()).data();
    if (prev?.status === "done") return { ...prev.result, replay: true };
    throw { status: 409, error: "this operation is still running" };
  }
  try {
    const result = await fn();
    await ref.set({ status: "done", result, at: new Date().toISOString() });
    return result;
  } catch (e) { await ref.delete().catch(() => {}); throw e; }
}

// ------------------------------------------------------------------ routes
// Campaign levels as shipped with the game (same files the client plays; the server image copies them).
const campaignCache = new Map();
async function campaignLevel(n) {
  if (!campaignCache.has(n)) {
    const f = join(config.gameDir, "levels", "campaign", String(n).padStart(3, "0") + ".json");
    campaignCache.set(n, await readFile(f, "utf8").then(JSON.parse).catch(() => null));
  }
  return campaignCache.get(n);
}

export function mountEconomy(app, { rateLimited, playVerify = verifyGooglePlay, fetchFn = fetch, publicId, replayFn = replay } = {}) {
  const bad = (res, status, error) => res.status(status).json({ error });
  const guard = (req, res, key) => {
    const d = req.body?.device_id;
    if (!isDeviceId(d)) { bad(res, 400, "bad device_id"); return null; }
    if (rateLimited(key + ":" + d)) { bad(res, 429, "slow down"); return null; }
    return d;
  };
  const findProduct = (cfg, id) => cfg.products.find((p) => p.id === id && p.active);
  const fail = (res, e) => (e && e.status ? bad(res, e.status, e.error) : (console.error(e), bad(res, 500, "internal")));

  app.post("/wallet", async (req, res) => {
    const d = guard(req, res, "wallet"); if (!d) return;
    try {
      const cfg = await getEconomy();
      res.json({ wallet: walletView(await ensureWallet(d, cfg), cfg) });
    } catch (e) { fail(res, e); }
  });

  // An invited friend's first rewarded solve (campaign or Daily) pays the inviter exactly once. One
  // transaction flags the friend's wallet referral_paid AND credits the inviter, so a failure leaves
  // neither done and the next rewarded solve retries it (Codex PR #9).
  const referralDue = (w, cfg) => (w.referred_by && !w.referral_paid && cfg.features.referrals ? w.referred_by : "");
  const payInviter = async (inviter, friend, cfg) => {
    if (!inviter) return;
    try {
      await ensureWallet(inviter, cfg);
      const fr = W().doc(friend), ir = W().doc(inviter);
      await db.runTransaction(async (tx) => {
        const [f, i] = [await tx.get(fr), await tx.get(ir)];
        if (!f.exists || !i.exists || f.data().referral_paid || f.data().referred_by !== inviter) return;
        const coins = cfg.economy.referral_inviter;
        tx.update(fr, { referral_paid: true });
        tx.update(ir, { coins: (i.data().coins || 0) + coins });
        await ledger({ device_id: inviter, kind: "coins", type: "referral_inviter", ref: friend.slice(0, 6), coins }, tx);
      });
    } catch (e) { console.error("referral payout failed (retried on the next solve):", e?.message || e); }
  };

  // Daily bonus: once per UTC day; the streak grows on consecutive days.
  app.post("/wallet/bonus", async (req, res) => {
    const d = guard(req, res, "bonus"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.coins || !cfg.features.daily_bonus) return bad(res, 403, "daily bonus is off");
      const today = gameToday();
      let got = 0;
      const w = await mutate(d, cfg, async (w) => {
        if (w.last_bonus_date === today) throw { status: 409, error: "already claimed today" };
        const streak = w.last_bonus_date === addDays(today, -1) ? Math.min((w.streak || 0) + 1, cfg.economy.streak_max) : 1;
        got = cfg.economy.daily_bonus + (streak - 1) * cfg.economy.streak_step;
        return { coins: got, set: { last_bonus_date: today, streak }, ledger: [{ kind: "coins", type: "daily_bonus", coins: got }] };
      });
      res.json({ coins_added: got, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });

  // Rewards for solving: a campaign level once, the Daily once per date (only with a verified score).
  app.post("/wallet/earn", async (req, res) => {
    const d = guard(req, res, "earn"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.coins) return bad(res, 403, "coins are off");
      const { reason, level, date } = req.body;
      let key, amount;
      let lid = null;
      if (reason === "campaign") {
        // Rewards are keyed by the level's stable id (c031), never its number (which changed in 0.4.0).
        lid = await resolveLevel(level, req.body.level_id);
        if (lid.error) return bad(res, lid.status, lid.error);
        key = rewardKey(lid.id); amount = cfg.economy.level_reward;
        // Proof of the solve: the server replays the player's solution on the shipped level (Codex PR #9),
        // exactly like a Daily score. Already-rewarded levels answer 409 before paying for a replay.
        const cur = (await W().doc(d).get()).data();
        if (alreadyRewarded(cur?.rewarded, lid.id)) return bad(res, 409, "already rewarded");
        const lv = await campaignLevel(lid.n);
        if (!lv) return bad(res, 404, "no such level");
        const sol = req.body.solution;
        if (!Array.isArray(sol) || validSolution(sol, lv.slots) || !solutionFits(lv, sol)) return bad(res, 400, "a valid solution is required");
        const r = await replayFn(lv, sol);
        if (!r.ok) return bad(res, 400, "replay failed: " + r.error);
        if (r.result !== "goal") return bad(res, 422, "solution does not reach the goal");
      } else if (reason === "daily" && isDate(date)) {
        if (!(await db.collection("scores").doc(`${date}_${d}`).get()).exists) return bad(res, 403, "no verified score for that day");
        key = "d" + date; amount = cfg.economy.daily_reward;
      } else return bad(res, 400, "bad reason");
      let inviter = "";
      const w = await mutate(d, cfg, async (w) => {
        const done = w.rewarded || [];
        if (lid ? alreadyRewarded(done, lid.id) : done.includes(key)) throw { status: 409, error: "already rewarded" };
        inviter = referralDue(w, cfg);
        return { coins: amount, set: { rewarded: [...done, key].slice(-2000) },
          ledger: [{ kind: "coins", type: "earn_" + reason, ref: key, coins: amount }] };
      });
      await payInviter(inviter, d, cfg);
      res.json({ coins_added: amount, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });

  app.post("/wallet/spend", async (req, res) => {
    const d = guard(req, res, "spend"); if (!d) return;
    try {
      const cfg = await getEconomy();
      const item = req.body.item;
      if (!SPEND_ITEMS[item]) return bad(res, 400, "bad item");
      if (!cfg.features.coins || !cfg.features[SPEND_FEATURE[item]]) return bad(res, 403, item + " is off");
      let cost = cfg.economy[SPEND_ITEMS[item]];
      // A hint earned from a rewarded ad (economy.ad_reward_hints) is used before coins.
      const freeHint = item === "hint" && ((await W().doc(d).get()).data()?.free_hints || 0) > 0;
      if (freeHint) cost = 0;
      // The client sends the price it showed; a price changed meanwhile in the console is not charged
      // silently: 409 with the new price, the client refreshes its rules (Codex PR #9).
      if (!freeHint && req.body.expected_cost !== undefined && Number(req.body.expected_cost) !== cost) return res.status(409).json({ error: "price changed", cost });
      const ref = typeof req.body.ref === "string" ? req.body.ref.slice(0, 40) : "";
      // Optional operation id: a retry after a lost response is answered "done" without a second debit,
      // so the client can still deliver what was bought (Codex PR #9).
      const op = typeof req.body.op === "string" && /^[A-Za-z0-9_-]{8,40}$/.test(req.body.op) ? req.body.op : "";
      let replay = false;
      const w = await mutate(d, cfg, async (w) => {
        const ops = w.spend_ops || [];
        replay = op !== "" && ops.includes(op);
        if (replay) return { coins: 0 };
        const set = op ? { spend_ops: [...ops, op].slice(-50) } : {};
        if (freeHint) {
          if ((w.free_hints || 0) < 1) throw { status: 409, error: "the free hint was already used", cost: cfg.economy.hint_cost };
          set.free_hints = w.free_hints - 1;
          return { coins: 0, set, ledger: [{ kind: "coins", type: "spend_hint_free", ref, coins: 0 }] };
        }
        return { coins: -cost, set, ledger: [{ kind: "coins", type: "spend_" + item, ref, coins: -cost }] };
      });
      res.json({ ok: true, item, cost, free: freeHint, replay, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });

  // Attempts an admin granted (POST /admin/grant-attempts) are held on the wallet until the game takes
  // them: this answers how many and sets the wallet's count to 0, in one transaction. op (like spend):
  // a retry after a lost answer gets the same number again instead of 0, so no grant is lost.
  app.post("/wallet/claim-attempts", async (req, res) => {
    const d = guard(req, res, "claim"); if (!d) return;
    try {
      const cfg = await getEconomy();
      const op = typeof req.body.op === "string" && /^[A-Za-z0-9_-]{8,40}$/.test(req.body.op) ? req.body.op : "";
      let n = 0, replay = false;
      const w = await mutate(d, cfg, async (w) => {
        const ops = w.claim_ops || [];
        const done = op ? ops.find((x) => x.op === op) : null;
        if (done) { replay = true; n = done.n; return { coins: 0 }; }
        n = w.granted_attempts || 0;
        const set = { granted_attempts: 0, ...(op ? { claim_ops: [...ops, { op, n }].slice(-20) } : {}) };
        return { coins: 0, set, ledger: n ? [{ kind: "attempts", type: "claim_attempts", attempts: n }] : [] };
      });
      res.json({ ok: true, attempts: n, replay, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });

  // Buy an item (skin, world pack, entitlement) with coins: products with coin_price > 0 (item 38).
  app.post("/wallet/buy-item", async (req, res) => {
    const d = guard(req, res, "spend"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.coins || !cfg.features.purchases) return bad(res, 403, "the shop is off");
      const p = findProduct(cfg, req.body.product);
      if (!p || !p.coin_price) return bad(res, 404, "not sold for coins");
      if (req.body.expected_cost !== undefined && Number(req.body.expected_cost) !== p.coin_price) return res.status(409).json({ error: "price changed", cost: p.coin_price });
      const op = typeof req.body.op === "string" && /^[A-Za-z0-9_-]{8,40}$/.test(req.body.op) ? req.body.op : "";
      const g = grantFor(p);
      let replay = false;
      const w = await mutate(d, cfg, async (w) => {
        const ops = w.spend_ops || [];
        replay = op !== "" && ops.includes(op);
        if (replay) return { coins: 0 };
        if (ownsAll(w.owned, g)) throw { status: 409, error: "already owned" };
        return { coins: -p.coin_price, set: { owned: addOwned(w.owned, g), bought: [...new Set([...(w.bought || []), p.id])], ...(op ? { spend_ops: [...ops, op].slice(-50) } : {}) },
          ledger: [{ kind: "coins", type: "buy_item", ref: p.id, coins: -p.coin_price }] };
      });
      res.json({ ok: true, product: p.id, cost: p.coin_price, replay, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });

  // A rewarded ad finished on the device. Capped per day; revenue is an eCPM ESTIMATE.
  app.post("/ads/reward", async (req, res) => {
    const d = guard(req, res, "ad"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.rewarded_ads) return bad(res, 403, "rewarded ads are off");
      const E = cfg.economy;
      // What one ad gives is set in the console (Ads tab): coins, tries or hints. A reward set to 0 is not offered.
      const reward = req.body.reward === "try" ? "try" : req.body.reward === "hint" ? "hint" : "coins";
      if (reward === "hint" && !(E.ad_reward_hints > 0)) return bad(res, 403, "ads don't give hints");
      const provider = adProvider(req.body.provider);
      const today = gameToday();
      const coins = reward === "coins" && cfg.features.coins ? E.ad_reward_coins : 0;
      const hints = reward === "hint" ? E.ad_reward_hints : 0;
      const est = provider === "house" ? 0 : cfg.ads.est_ecpm_rewarded_usd / 1000;
      const cooldownMs = (cfg.ads.placements.rewarded.cooldown_seconds || 0) * 1000;
      const w = await mutate(d, cfg, async (w) => {
        const n = w.ads_date === today ? w.ads_count || 0 : 0;
        if (n >= E.ads_per_day_cap) throw { status: 429, error: "no more rewarded ads today" };
        if (cooldownMs && w.ads_last_at && Date.now() - Date.parse(w.ads_last_at) < cooldownMs) throw { status: 429, error: "wait a little before the next ad" };
        const set = { ads_date: today, ads_count: n + 1, ads_last_at: new Date().toISOString() };
        if (hints) set.free_hints = (w.free_hints || 0) + hints;
        return { coins, set,
          ledger: [{ kind: "money", type: "ad_rewarded", source: provider, product: reward, amount_usd: est, coins, estimated: true, test: adIsTest(cfg, provider) }] };
      });
      res.json({ ok: true, reward, coins_added: coins, tries_added: reward === "try" ? E.ad_reward_tries : 0, hints_added: hints, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });

  app.post("/ads/impression", async (req, res) => {
    const d = guard(req, res, "imp"); if (!d) return;
    try {
      const cfg = await getEconomy();
      const provider = adProvider(req.body.provider);
      // interstitial (default, what 0.3.x sends), banner or app_open.
      const format = ["banner", "app_open"].includes(req.body.format) ? req.body.format : "interstitial";
      await ledger({ kind: "money", type: "ad_" + format, source: provider, device_id: d, estimated: true,
        amount_usd: provider === "house" ? 0 : cfg.ads["est_ecpm_" + format + "_usd"] / 1000, test: adIsTest(cfg, provider) });
      res.json({ ok: true });
    } catch (e) { fail(res, e); }
  });

  // Invite codes: a NEW player (wallet younger than server.invite_window_days, no solves yet) claims a
  // friend's code once.
  app.post("/referral/claim", async (req, res) => {
    const d = guard(req, res, "ref"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.referrals) return bad(res, 403, "invites are off");
      const code = String(req.body.code || "").toUpperCase().trim();
      if (!CODE_RE.test(code)) return bad(res, 400, "bad code");
      const owner = await R().doc(code).get();
      if (!owner.exists) return bad(res, 404, "unknown code");
      const inviter = owner.data().device_id;
      if (inviter === d) return bad(res, 400, "that's your own code");
      const w = await mutate(d, cfg, async (w) => {
        if (w.referred_by) throw { status: 409, error: "already used an invite code" };
        if ((w.rewarded || []).length > 0 || Date.now() - Date.parse(w.created_at) > cfg.server.invite_window_days * 86400000) throw { status: 403, error: "invite codes are for new players" };
        return { coins: cfg.economy.referral_invitee, set: { referred_by: inviter }, ledger: [{ kind: "coins", type: "referral_invitee", coins: cfg.economy.referral_invitee }] };
      });
      // An accepted invite also makes the two players friends (item 43).
      if (cfg.social.friends) await app.locals.makeFriends?.(d, inviter, cfg.social.max_friends).catch((e) => console.error("invite friends", e?.message));
      res.json({ ok: true, coins_added: cfg.economy.referral_invitee, wallet: walletView(w, cfg) });
    } catch (e) { fail(res, e); }
  });
  // Invite link: opens the web build, which claims the code (?ref=).
  app.get("/i/:code", (req, res) => {
    const code = String(req.params.code).toUpperCase();
    if (!CODE_RE.test(code)) return res.status(404).end();
    res.redirect(302, "/play/?ref=" + code);
  });

  // ---------------------------------------------------------------- purchases

  // TEST mode (no store account yet): granted free, marked TEST, never counted as revenue.
  app.post("/purchase/test", async (req, res) => {
    const d = guard(req, res, "buy"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.purchases || cfg.payments.mode !== "test") return bad(res, 403, "test purchases are off");
      const p = findProduct(cfg, req.body.product);
      if (!p) return bad(res, 404, "unknown product");
      const r = await creditPurchase(d, cfg, p, { source: "test", orderId: "test-" + Date.now() + "-" + randomBytes(4).toString("hex"), amountUsd: p.price_usd, test: true });
      res.json({ ok: true, test: true, wallet: walletView(r.wallet, cfg) });
    } catch (e) { fail(res, e); }
  });

  // Google Play: the app sends the purchase token; we verify with Google, consume, then credit.
  app.post("/purchase/google", async (req, res) => {
    const d = guard(req, res, "buy"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.purchases || !cfg.payments.google_play) return bad(res, 403, "Google Play purchases are off");
      const { product, token } = req.body;
      // Any product of the catalog, active or not: a purchase opened (or left outstanding) before an
      // admin switched the product off must still be fulfilled. New purchases are offered from the
      // active list only (client shop). Codex PR #9.
      const p = PRODUCT_ID_RE.test(String(product)) ? cfg.products.find((x) => x.id === product) : null;
      if (!p) return bad(res, 404, "unknown product");
      if (typeof token !== "string" || token.length < 10 || token.length > 4096) return bad(res, 400, "bad token");
      const v = await playVerify(config.androidPackage, product, token);
      if (!v.ok) return bad(res, 402, v.error);
      const r = await creditPurchase(d, cfg, p, { source: "google_play", orderId: v.orderId, amountUsd: v.test ? 0 : p.price_usd, test: v.test });
      // Credited (now or by an earlier attempt): only now let Google consume it.
      if (v.consume) await v.consume();
      if (r.duplicate) return res.json({ ok: true, duplicate: true, wallet: walletView(await ensureWallet(d, cfg), cfg) });
      res.json({ ok: true, wallet: walletView(r.wallet, cfg) });
    } catch (e) { fail(res, e); }
  });

  // Apple: needs the App Store account (App Store Server API keys). Off until then.
  app.post("/purchase/apple", async (_req, res) => bad(res, 501, "App Store purchases are not set up yet"));

  // Stripe (web/PWA): Checkout session; coins arrive via the signed webhook.
  app.post("/purchase/stripe", async (req, res) => {
    const d = guard(req, res, "buy"); if (!d) return;
    try {
      const cfg = await getEconomy();
      if (!cfg.features.purchases || !cfg.payments.stripe) return bad(res, 403, "card payments are off");
      const p = findProduct(cfg, req.body.product);
      if (!p) return bad(res, 404, "unknown product");
      if (p.once && ((await ensureWallet(d, cfg)).bought || []).includes(p.id)) return bad(res, 409, "already bought");
      const g = grantFor(p);
      const sec = await getSecrets();
      if (!sec.stripe_secret_key) return bad(res, 503, "Stripe is not configured");
      const origin = `${req.protocol}://${req.get("host")}`;
      const body = new URLSearchParams({
        mode: "payment", success_url: origin + "/play/?paid=1", cancel_url: origin + "/play/?paid=0",
        "line_items[0][quantity]": "1", "line_items[0][price_data][currency]": cfg.payments.currency.toLowerCase(),
        "line_items[0][price_data][unit_amount]": String(Math.round(p.price_usd * 100)),
        "line_items[0][price_data][product_data][name]": "Tinker: " + p.title,
        "metadata[device_id]": d, "metadata[product]": p.id,
        // The entitlement as sold: fulfilled from this snapshot even if the product is edited or
        // switched off before the webhook arrives (Codex PR #9).
        "metadata[coins]": String(p.coins || 0), "metadata[no_ads_days]": String(p.no_ads_days || 0), "metadata[once]": p.once ? "1" : "0",
        "metadata[grants]": JSON.stringify({ skins: g.skins, worlds: g.worlds, entitlements: g.entitlements }).slice(0, 480),
      });
      const r = await fetchFn("https://api.stripe.com/v1/checkout/sessions", { method: "POST", body,
        headers: { Authorization: "Bearer " + sec.stripe_secret_key, "Content-Type": "application/x-www-form-urlencoded" } });
      const j = await r.json();
      if (!r.ok) return bad(res, 502, "stripe: " + (j.error?.message || r.status));
      res.json({ ok: true, url: j.url });
    } catch (e) { fail(res, e); }
  });
  app.post("/stripe/webhook", async (req, res) => {
    try {
      const sec = await getSecrets();
      if (!stripeSigOk(req.rawBody?.toString("utf8"), req.get("stripe-signature"), sec.stripe_webhook_secret)) return bad(res, 400, "bad signature");
      const ev = req.body;
      const cfg = await getEconomy();
      if (ev.type === "checkout.session.completed" && ev.data?.object?.payment_status === "paid") {
        const s = ev.data.object;
        const m = s.metadata || {};
        // Fulfil what was sold (snapshot in the session), not today's catalog.
        let grants = {};
        try { grants = m.grants ? JSON.parse(m.grants) : {}; } catch { grants = {}; }
        const p = m.coins !== undefined ? { id: String(m.product || "?"), coins: parseInt(m.coins, 10) || 0, no_ads_days: parseInt(m.no_ads_days, 10) || 0, once: m.once === "1", grants }
          : cfg.products.find((x) => x.id === m.product);
        if (p && isDeviceId(m.device_id)) {
          await creditPurchase(s.metadata.device_id, cfg, p, { source: "stripe", orderId: s.id, amountUsd: (s.amount_total || 0) / 100, test: !ev.livemode });
        }
      } else if (ev.type === "charge.refunded") {
        const c = ev.data?.object || {};
        await ledger({ id: "refund_stripe_" + c.id, kind: "money", type: "refund", source: "stripe", ref: c.id, amount_usd: -(c.amount_refunded || 0) / 100, test: !ev.livemode });
      }
      res.json({ received: true });
    } catch (e) { fail(res, e); }
  });

  // Campaign progress and boards: campaign.js (2026-12-18, verified per level, stars, worlds).

  // ---------------------------------------------------------------- admin console
  // The Daily reward, granted by the server together with the verified score (POST /score), so a lost
  // response or a dropped follow-up request can never cost the player their coins (Codex PR #9).
  // Idempotent per date; a no-op when coins are off.
  app.locals.earnDaily = async (deviceId, date) => {
    const cfg = await getEconomy();
    if (!cfg.features.coins) return { coins_added: 0 };
    const key = "d" + date;
    try {
      let inviter = "";
      await mutate(deviceId, cfg, async (w) => {
        if ((w.rewarded || []).includes(key)) throw { status: 409 };
        inviter = referralDue(w, cfg);
        return { coins: cfg.economy.daily_reward, set: { rewarded: [...(w.rewarded || []), key].slice(-2000) },
          ledger: [{ kind: "coins", type: "earn_daily", ref: key, coins: cfg.economy.daily_reward }] };
      });
      await payInviter(inviter, deviceId, cfg);
      return { coins_added: cfg.economy.daily_reward };
    } catch (e) { if (e?.status === 409) return { coins_added: 0 }; throw e; }
  };
  // First solve of a campaign level, granted by POST /progress/level after its own replay (so the
  // proof is not replayed twice). Idempotent per level, same key as /wallet/earn.
  app.locals.rewardLevel = async (deviceId, levelId) => {
    const cfg = await getEconomy();
    if (!cfg.features.coins) return { coins_added: 0 };
    const key = rewardKey(levelId);
    try {
      let inviter = "";
      await mutate(deviceId, cfg, async (w) => {
        if (alreadyRewarded(w.rewarded, levelId)) throw { status: 409 };
        inviter = referralDue(w, cfg);
        return { coins: cfg.economy.level_reward, set: { rewarded: [...(w.rewarded || []), key].slice(-2000) },
          ledger: [{ kind: "coins", type: "earn_campaign", ref: key, coins: cfg.economy.level_reward }] };
      });
      await payInviter(inviter, deviceId, cfg);
      return { coins_added: cfg.economy.level_reward };
    } catch (e) { if (e?.status === 409) return { coins_added: 0 }; throw e; }
  };
  app.locals.ensureWallet = ensureWallet;
  // Used by the admin console (grant to one or many players).
  app.locals.grantCoins = async (deviceId, coins, note = "") => {
    const cfg = await getEconomy();
    const w = await mutate(deviceId, cfg, async () => ({ coins, ledger: [{ kind: "coins", type: "admin_grant", ref: String(note).slice(0, 80), coins }] }));
    return { coins: w.coins };
  };
  const admin = express.Router();
  admin.use(adminGate);
  admin.use(auditWrites);
  admin.get("/economy", async (_req, res) => {
    const cfg = await getEconomy(true);
    const sec = await getSecrets();
    res.json({ config: cfg, version: cache.version, today: gameToday(), defaults: DEFAULTS,
      secrets: { stripe_secret_key: mask(sec.stripe_secret_key), stripe_webhook_secret: mask(sec.stripe_webhook_secret), source: sec._source },
      env: { play_games_client_secret: Boolean(config.playGamesClientSecret), facebook_app_secret: Boolean(config.facebookAppSecret), admin_session_key: Boolean(config.adminSessionKey) },
      android_package: config.androidPackage, webhook_url: "/stripe/webhook",
      ad_networks: AD_NETWORKS, ad_secrets: await adSecretsView(cfg) });
  });
  // Saves the whole config. `version` (from GET) makes a save from a stale page fail with 409 and the
  // current config, instead of silently undoing another admin's change. Callers that send no version
  // (scripts) still save, as before.
  admin.put("/economy", async (req, res) => {
    const cfg = merge(DEFAULTS, req.body?.config || {});
    cfg.products = cfg.products.map(normProduct);
    const err = validateConfig(cfg);
    if (err) return bad(res, 400, err);
    const before = await getEconomy(true);
    if (JSON.stringify(cfg.admin) !== JSON.stringify(before.admin) && req.admin?.role !== "owner") return bad(res, 403, "only owners change the admin settings");
    if (!cfg.admin.legacy_token_enabled && before.admin.legacy_token_enabled && (await enabledOwners()) < 1) {
      return bad(res, 409, "create an owner account before turning the shared token off");
    }
    const want = req.body?.version;
    const ref = S().doc("economy");
    try {
      await db.runTransaction(async (tx) => {
        const snap = await tx.get(ref);
        const cur = snap.exists && Number.isInteger(snap.data().version) ? snap.data().version : 0;
        if (want !== undefined && want !== cur) throw { status: 409, error: "changed by someone else: reload", version: cur };
        tx.set(ref, { ...cfg, version: cur + 1, updated_at: new Date().toISOString(), updated_by: req.admin?.email || "" });
      });
    } catch (e) {
      if (e?.status === 409) { dropEconomyCache(); return res.status(409).json({ error: e.error, version: e.version, config: await getEconomy(true) }); }
      throw e;
    }
    dropEconomyCache();
    // Push may have been switched on: the saved devices are subscribed to the Daily topic (push.js).
    await app.locals.push?.checkTransition().catch((e) => console.error("push check", e?.message || e));
    res.json({ ok: true, config: await getEconomy(true), version: cache.version });
  });
  // Server-only keys of the ad networks (reporting, server-to-server rewards). Same rule as Stripe:
  // the environment first; saving here only when an owner allowed keys in the database.
  admin.put("/ad-secrets", ownerOnly, async (req, res) => {
    if (!(await getEconomy()).admin.allow_secrets_in_firestore) {
      return bad(res, 403, "keys belong in the server environment (Secret Manager), e.g. " + secretEnv("unity", "s2s_secret"));
    }
    const upd = {};
    for (const k of ALL_SECRET_KEYS) {
      const v = req.body?.[k];
      if (typeof v === "string" && v && !v.startsWith("••••")) {
        if (v.length > 4000) return bad(res, 400, k + " is too long");
        upd[k] = v.trim();
      }
      if (v === null) upd[k] = "";
    }
    await S().doc("secrets").set(upd, { merge: true });
    res.json({ ok: true, ad_secrets: await adSecretsView(await getEconomy(true)) });
  });
  // Deletes the stored Stripe and ad keys. The Firebase keys (Push tab) stay: they are meant to live here.
  admin.delete("/secrets", ownerOnly, async (_req, res) => {
    const cur = (await S().doc("secrets").get()).data() || {};
    const keep = Object.fromEntries(Object.entries(cur).filter(([k]) => FIREBASE_SECRET_KEYS().includes(k)));
    if (Object.keys(keep).length) await S().doc("secrets").set(keep); else await S().doc("secrets").delete();
    res.json({ ok: true });
  });
  admin.put("/secrets", ownerOnly, async (req, res) => {
    if (!(await getEconomy()).admin.allow_secrets_in_firestore) return bad(res, 403, "keys belong in the server environment (Secret Manager): STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET");
    const upd = {};
    for (const k of ["stripe_secret_key", "stripe_webhook_secret"]) {
      const v = req.body?.[k];
      if (typeof v === "string" && v && !v.startsWith("••••")) upd[k] = v.trim();
      if (v === null) upd[k] = "";
    }
    await S().doc("secrets").set(upd, { merge: true });
    res.json({ ok: true });
  });
  admin.get("/ledger", async (req, res) => {
    const days = Math.min(Math.max(parseInt(req.query.days || "30", 10) || 30, 1), 366);
    const from = addDays(gameToday(), -days + 1);
    const snap = await L().where("date", ">=", from).orderBy("date", "desc").limit(5000).get();
    const money = [], coins = { earned: 0, spent: 0, by_type: {} };
    const byDay = {}, bySource = {};
    for (const doc of snap.docs) {
      const e = doc.data();
      if (e.kind === "money") {
        money.push({ id: doc.id, ...e, device: e.device_id ? publicId(e.device_id) : "" });
        const k = e.test ? "test" : e.estimated ? "estimated" : "real";
        byDay[e.date] = byDay[e.date] || { real: 0, estimated: 0, test: 0, ads: 0, purchases: 0 };
        byDay[e.date][k] += e.amount_usd || 0;
        if (e.type.startsWith("ad_")) byDay[e.date].ads++; else if (e.type === "purchase") byDay[e.date].purchases++;
        const sk = `${e.source || "?"}:${e.type}`;
        bySource[sk] = bySource[sk] || { count: 0, real: 0, estimated: 0, test: 0 };
        bySource[sk].count++; bySource[sk][k] += e.amount_usd || 0;
      } else if (e.kind === "coins") {
        if (e.coins > 0) coins.earned += e.coins; else coins.spent -= e.coins;
        coins.by_type[e.type] = (coins.by_type[e.type] || 0) + e.coins;
      }
    }
    money.sort((a, b) => (a.ts < b.ts ? 1 : -1));
    const totals = { real: 0, estimated: 0, test: 0 };
    for (const v of Object.values(byDay)) { totals.real += v.real; totals.estimated += v.estimated; totals.test += v.test; }
    res.json({ from, days, totals, by_day: byDay, by_source: bySource, coins, entries: money.slice(0, 300) });
  });
  admin.get("/stats", async (_req, res) => {
    const wallets = await W().count().get();
    const testW = await W().where("test", "==", true).count().get();
    const dev = await db.collection("devices").count().get();
    const since = new Date(Date.now() - 86400000).toISOString();
    const active = await db.collection("devices").where("last_seen", ">=", since).count().get();
    const scoresToday = await db.collection("scores").where("date", "==", gameToday()).count().get();
    const levels = await db.collection("levels").count().get();
    const testUsers = await P().where("test", "==", true).count().get();
    res.json({ wallets: wallets.data().count, test_wallets: testW.data().count, devices: dev.data().count, active_24h: active.data().count,
      daily_scores_today: scoresToday.data().count, shared_levels: levels.data().count, test_users: testUsers.data().count });
  });
  admin.post("/test-users", async (_req, res) => {
    const made = await seedTestUsers(async (date) => (await db.collection("daily").doc(date).get()).exists);
    res.json({ ok: true, made });
  });
  admin.delete("/test-users", async (_req, res) => res.json({ ok: true, removed: await removeTestUsers() }));
  admin.post("/grant", async (req, res) => {
    const { device_id, coins, op } = req.body || {};
    if (!isDeviceId(device_id) || !Number.isInteger(coins) || Math.abs(coins) > 100000) return bad(res, 400, "bad grant");
    try {
      const cfg = await getEconomy();
      const r = await onceOp(op, async () => {
        const w = await mutate(device_id, cfg, async () => ({ coins, ledger: [{ kind: "coins", type: "admin_grant", ref: req.admin?.email || "", coins }] }));
        return { ok: true, wallet: walletView(w, cfg) };
      });
      res.json(r);
    } catch (e) { fail(res, e); }
  });
  // Attempts to many players at once (Bassel, 2026-12-21: "an admin grant of attempts that can be granted
  // to any user or group of users"). target: all (every real player's wallet) | active_7d (seen or wallet
  // changed in 7 days) | test (demo players) | players (public ids as the boards show them, or device ids).
  // Each wallet gets them pending in granted_attempts (capped 999) with one ledger line; the game claims
  // them with /wallet/claim-attempts. Each player with push on is told (push event "attempts_granted").
  admin.post("/grant-attempts", async (req, res) => {
    const { attempts: n, target, players, note, op } = req.body || {};
    if (!Number.isInteger(n) || n < 1 || n > 100) return bad(res, 400, "attempts: 1 to 100");
    if (!["all", "active_7d", "test", "players"].includes(target)) return bad(res, 400, "bad target");
    if (target === "players" && (!Array.isArray(players) || !players.length || players.length > 2000 || !players.every((x) => typeof x === "string"))) return bad(res, 400, "list the players");
    try {
      const cfg = await getEconomy();
      const out = await onceOp(op, async () => {
        const ids = await grantAudience(target, players);
        const memo = typeof note === "string" ? note.slice(0, 80) : "";
        const granted = [];
        for (const id of ids.found) {
          await mutate(id, cfg, async (w) => ({ coins: 0, set: { granted_attempts: Math.min(999, (w.granted_attempts || 0) + n) },
            ledger: [{ kind: "attempts", type: "admin_grant_attempts", attempts: n, note: memo, ref: req.admin?.email || "" }] }));
          granted.push(id);
        }
        const pushed = await app.locals.push?.sendToDevices(granted, "attempts_granted", { n }).catch((e) => { console.error("grant push", e?.message || e); return null; });
        return { ok: true, granted: granted.length, not_found: ids.missing, pushed: pushed?.sent || 0 };
      });
      res.json(out);
    } catch (e) { fail(res, e); }
  });
  // Device ids for a grant audience. Public ids are one-way hashes, so they are matched against every
  // known wallet and device; an id that is itself a known device id is taken as it is.
  async function grantAudience(target, players) {
    if (target === "test") return { found: (await W().where("test", "==", true).get()).docs.map((x) => x.id), missing: [] };
    if (target === "all") return { found: (await W().get()).docs.filter((x) => !x.data().test).map((x) => x.id), missing: [] };
    if (target === "active_7d") {
      const since = new Date(Date.now() - 7 * 86400000).toISOString();
      const ids = new Set();
      for (const q of [db.collection("devices").where("last_seen", ">=", since), W().where("updated_at", ">=", since), W().where("created_at", ">=", since)]) {
        for (const x of (await q.get()).docs) if (!x.data().test && !x.id.startsWith(TEST_PREFIX)) ids.add(x.id);
      }
      return { found: [...ids], missing: [] };
    }
    const known = new Map();
    for (const c of ["wallets", "devices"]) for (const x of (await db.collection(c).get()).docs) known.set(publicId(x.id), x.id);
    const devs = new Set([...known.values()]);
    const found = new Set(), missing = [];
    for (const raw of players) {
      const p = raw.trim();
      const id = known.get(p) || (devs.has(p) ? p : "");
      if (id) found.add(id); else if (p) missing.push(p.slice(0, 64));
    }
    return { found: [...found], missing: missing.slice(0, 50) };
  }
  return admin;
}
