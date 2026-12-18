// Ad networks for the admin console's Ads tab (Bassel, 2026-12-18: "the keys of all the major ads
// networks in the admin interface, and the parameters for every one, so that I only enter my keys and
// I'm connected; then switch ads on and off, how often, and what they reward").
//
// Two kinds of field per network:
//   public  ids the app itself must carry (app ids, SDK keys, ad unit / placement ids). Saved in the
//           economy settings and sent to the game in GET /config (economy.ads.networks).
//   secret  server-only keys (reporting APIs, server-to-server reward callbacks). Read from the server
//           environment first (env var shown in the console, filled from Secret Manager); a Firestore
//           copy is used only when an owner has switched on admin.allow_secrets_in_firestore, exactly like
//           the Stripe keys. Never sent to the game, never returned unmasked to the console.
//
// Placement ids per type: rewarded, interstitial, banner, app_open (where the network has the format).
// `rating` = the network supports a maximum ad content rating (sent as "T": Tinker is 13+, not in the
// Families programme). `npa` = the network supports a non-personalised / limited-ads request flag.

export const PLACEMENTS = ["rewarded", "interstitial", "banner", "app_open"];

const unit = (types, label = "ad unit id") => types.map((t) => ({ k: t + "_unit", label: `${t.replace("_", "-")} ${label}`, placement: t }));

export const AD_NETWORKS = [
  { id: "admob", label: "Google AdMob", rating: true, npa: true,
    hint: "AdMob → Apps → App settings (app id ca-app-pub-…~…) and Ad units (ca-app-pub-…/…). Also the mediation hub for the networks below.",
    fields: [{ k: "publisher_id", label: "publisher id (pub-…), for app-ads.txt" }, { k: "app_id_android", label: "Android app id" }, { k: "app_id_ios", label: "iOS app id" }, ...unit(PLACEMENTS)],
    secrets: [] },
  { id: "applovin", label: "AppLovin MAX", rating: false, npa: true,
    hint: "AppLovin dashboard → Account → Keys (SDK key) and MAX → Ad units.",
    fields: [{ k: "sdk_key", label: "SDK key" }, ...unit(PLACEMENTS)],
    secrets: [{ k: "report_key", label: "Report key (revenue reporting API)" }] },
  { id: "unity", label: "Unity Ads (LevelPlay)", rating: false, npa: true,
    hint: "Unity Cloud → Monetization → Ad units (game ids and placement ids).",
    fields: [{ k: "game_id_android", label: "Android game id" }, { k: "game_id_ios", label: "iOS game id" }, ...unit(["rewarded", "interstitial", "banner"], "placement id")],
    secrets: [{ k: "stats_api_key", label: "Monetization stats API key" }, { k: "s2s_secret", label: "Server-to-server reward secret" }] },
  { id: "ironsource", label: "ironSource LevelPlay", rating: false, npa: true,
    hint: "LevelPlay → Apps (app key) and Ad units.",
    fields: [{ k: "app_key", label: "app key" }, ...unit(["rewarded", "interstitial", "banner"])],
    secrets: [{ k: "secret_key", label: "Reporting secret key" }, { k: "refresh_token", label: "Reporting refresh token" }, { k: "s2s_private_key", label: "Server-to-server callback private key" }] },
  { id: "meta", label: "Meta Audience Network", rating: false, npa: true,
    hint: "Monetization Manager → Properties → placements (APPID_PLACEMENTID). New apps get Meta demand only through bidding in a mediation (AdMob, MAX or LevelPlay).",
    fields: [{ k: "app_id", label: "Meta app id" }, ...unit(["rewarded", "interstitial", "banner"], "placement id")],
    secrets: [{ k: "report_token", label: "Reporting access token (system user)" }] },
  { id: "liftoff", label: "Liftoff Monetize (Vungle)", rating: false, npa: true,
    hint: "Liftoff Monetize dashboard → Applications (app id) and Placements (reference ids).",
    fields: [{ k: "app_id", label: "app id" }, ...unit(["rewarded", "interstitial", "banner", "app_open"], "placement reference id")],
    secrets: [{ k: "reporting_api_key", label: "Reporting API key" }] },
  { id: "mintegral", label: "Mintegral", rating: false, npa: true,
    hint: "Mintegral → App setting (app id, app key) and Placement & Unit (unit ids).",
    fields: [{ k: "app_id", label: "app id" }, { k: "app_key", label: "app key" }, ...unit(PLACEMENTS, "unit id")],
    secrets: [{ k: "reporting_skey", label: "Reporting API skey" }, { k: "reporting_secret", label: "Reporting API secret" }] },
  { id: "pangle", label: "Pangle", rating: false, npa: true,
    hint: "Pangle → Apps (app id) and Ad placements (placement ids).",
    fields: [{ k: "app_id", label: "app id" }, ...unit(PLACEMENTS, "placement id")],
    secrets: [{ k: "reporting_security_key", label: "Reporting security key" }] },
  { id: "inmobi", label: "InMobi", rating: false, npa: true,
    hint: "InMobi Publisher → Inventory (account id, placement ids).",
    fields: [{ k: "account_id", label: "account id" }, ...unit(["rewarded", "interstitial", "banner"], "placement id")],
    secrets: [{ k: "reporting_api_key", label: "Reporting API key" }] },
  { id: "chartboost", label: "Chartboost", rating: false, npa: true,
    hint: "Chartboost → Apps (app id, app signature) and named locations.",
    fields: [{ k: "app_id", label: "app id" }, { k: "app_signature", label: "app signature" }, ...unit(["rewarded", "interstitial", "banner"], "location name")],
    secrets: [{ k: "reporting_user_signature", label: "Reporting user signature" }] },
];

export const NETWORK_IDS = AD_NETWORKS.map((n) => n.id);

// Env var that holds a network's secret, e.g. AD_UNITY_S2S_SECRET.
export const secretEnv = (net, k) => `AD_${net}_${k}`.toUpperCase();
export const secretKey = (net, k) => `ad_${net}_${k}`;

export function networkDefaults() {
  const o = {};
  for (const n of AD_NETWORKS) {
    o[n.id] = { enabled: false, test_mode: true };
    for (const f of n.fields) o[n.id][f.k] = "";
  }
  return o;
}

// Per placement: which networks in which order (first with an ad wins; the house ad is the last fallback),
// how often. 0 = no limit for the *_max fields. Rewarded rewards themselves are in economy (ad_reward_*).
export function placementDefaults() {
  return {
    rewarded: { order: ["admob"], cooldown_seconds: 0, per_session_max: 0, min_level: 1 },
    interstitial: { order: ["admob"], cooldown_seconds: 180, per_session_max: 3, per_day_max: 8, min_level: 6 },
    banner: { enabled: false, order: ["admob"], screens: "map", min_level: 3 },
    app_open: { enabled: false, order: ["admob"], cooldown_seconds: 14400, per_day_max: 2, min_level: 3 },
  };
}

// Who the ads are for. Tinker is 13+ and not in Google Play's Families programme (Bassel, 2026-12-18:
// "we can make it 13 plus"), so every network may be used, with a Teen ceiling on ad content.
export function audienceDefaults() {
  return {
    min_age: 13,
    families_program: false,
    max_content_rating: "T",          // G | PG | T | MA (AdMob's ceiling; T = Teen)
    // The game does not ask players their age. Until it does, everyone's age is unknown, and unknown
    // counts as under 18: non-personalised ads for all. Turn this off to allow personalised ads.
    npa_unknown_age: true,
    npa_under_18: true,
    tag_under_age_of_consent: false,  // EEA/UK under the age of consent (AdMob TFUA)
  };
}

const PUBLIC_RE = /^[\w.~\-/:@]{0,200}$/;
export function validateAds(ads) {
  for (const n of AD_NETWORKS) {
    const c = ads.networks[n.id];
    for (const f of n.fields) if (!PUBLIC_RE.test(String(c[f.k] ?? ""))) return `${n.label}: ${f.label} has characters an id can't have`;
  }
  for (const p of PLACEMENTS) {
    const pl = ads.placements[p];
    if (!Array.isArray(pl.order) || pl.order.some((x) => !NETWORK_IDS.includes(x))) return `${p}: unknown network in the order`;
    if (pl.order.length > NETWORK_IDS.length) return `${p}: order too long`;
  }
  for (const p of PLACEMENTS) for (const [k, v] of Object.entries(ads.placements[p])) {
    if (typeof v === "number" && (!Number.isInteger(v) || v < 0 || v > 1e7)) return `${p}: ${k} must be a whole number, 0 or more`;
  }
  if (!["map", "map,levels", "levels"].includes(ads.placements.banner.screens)) return "banner screens: map, levels or map,levels";
  if (!["G", "PG", "T", "MA"].includes(ads.audience.max_content_rating)) return "max ad content rating: G, PG, T or MA";
  if (ads.audience.min_age < 13 && !ads.audience.families_program) return "under 13 needs the Families programme and certified networks only";
  if (ads.audience.max_content_rating === "MA" && ads.audience.min_age < 18) return "MA ads only for an 18+ app";
  return "";
}

// What the game may see: public ids of enabled networks, placements, audience flags. No secrets.
export function publicAds(ads) {
  const networks = {};
  for (const n of AD_NETWORKS) {
    const c = ads.networks[n.id];
    if (!c.enabled) continue;
    networks[n.id] = { test_mode: Boolean(c.test_mode), rating: n.rating, npa: n.npa };
    for (const f of n.fields) networks[n.id][f.k] = c[f.k] || "";
  }
  const placements = {};
  for (const p of PLACEMENTS) {
    const pl = ads.placements[p];
    placements[p] = { ...pl, order: pl.order.filter((id) => networks[id]) };
  }
  return { networks, placements, audience: ads.audience };
}

// Secrets of every network: env first, then the Firestore copy (only if the owner switch is on).
export function adSecrets(env, fsDoc, allowFirestore) {
  const out = {};
  for (const n of AD_NETWORKS) for (const s of n.secrets) {
    const key = secretKey(n.id, s.k), ev = secretEnv(n.id, s.k);
    if (env[ev]) out[key] = { value: env[ev], source: "env" };
    else if (allowFirestore && fsDoc[key]) out[key] = { value: fsDoc[key], source: "firestore" };
    else if (fsDoc[key]) out[key] = { value: "", source: "firestore-off" };
    else out[key] = { value: "", source: "" };
  }
  return out;
}

export const ALL_SECRET_KEYS = AD_NETWORKS.flatMap((n) => n.secrets.map((s) => secretKey(n.id, s.k)));
