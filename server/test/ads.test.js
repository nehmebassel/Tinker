// Ads tab (server-work branch, 2026-12-18): ad networks, placements, audience, rewarded hints, ad keys.
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8081 GOOGLE_CLOUD_PROJECT=tinker-test ADMIN_TOKEN=t npm test
import { test, before, after } from "node:test";
import assert from "node:assert/strict";

if (!process.env.FIRESTORE_EMULATOR_HOST && process.env.DB_PATH !== ":memory:") throw new Error("Refusing to run: FIRESTORE_EMULATOR_HOST is not set.");
process.env.ADMIN_TOKEN = process.env.ADMIN_TOKEN || "test-admin";
// Env-first ad keys. Test values only.
process.env.AD_UNITY_S2S_SECRET = "unity-env-secret-9876";
const { createApp, db } = await import("../src/app.js");
const { validateAds, publicAds, adSecrets, networkDefaults, placementDefaults, audienceDefaults, ALL_SECRET_KEYS } = await import("../src/adnetworks.js");
const { DEFAULTS, validateConfig, migrateAds } = await import("../src/economy.js");

const ADMIN = { "x-admin-token": process.env.ADMIN_TOKEN };
let server, base;
const wipe = async () => {
  for (const c of ["settings", "wallets", "ledger", "ratelimits"]) {
    const s = await db.collection(c).get();
    await Promise.all(s.docs.map((d) => d.ref.delete()));
  }
};
before(async () => {
  await wipe();
  server = createApp({ playVerify: async () => ({ ok: false }), replayFn: async () => ({ ok: false }) }).listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(async () => { server.close(); await wipe(); });

const j = async (method, path, body, headers = {}) => {
  const r = await fetch(base + path, { method, headers: { "content-type": "application/json", ...headers }, body: body ? JSON.stringify(body) : undefined });
  return { status: r.status, body: await r.json().catch(() => null) };
};
const ads = () => ({ provider: "networks", networks: networkDefaults(), placements: placementDefaults(), audience: audienceDefaults() });
const getCfg = async () => (await j("GET", "/admin/economy", null, ADMIN)).body;
const save = async (mut) => {
  const e = await getCfg();
  mut(e.config);
  return j("PUT", "/admin/economy", { config: e.config, version: e.version }, ADMIN);
};

test("validateAds: good defaults pass, bad values are refused", () => {
  assert.equal(validateAds(ads()), "");
  const a = ads(); a.placements.rewarded.order = ["admob", "nonsense"];
  assert.match(validateAds(a), /unknown network/);
  const b = ads(); b.networks.admob.app_id_android = "ca-app-pub-1<script>";
  assert.match(validateAds(b), /AdMob/);
  const c = ads(); c.audience.max_content_rating = "MA";
  assert.match(validateAds(c), /18/);
  const d = ads(); d.audience.min_age = 10;
  assert.match(validateAds(d), /Families/);
  const e = ads(); e.placements.interstitial.per_day_max = -1;
  assert.ok(validateAds(e));
  const f = ads(); f.placements.banner.screens = "everywhere";
  assert.ok(validateAds(f));
});

test("publicAds: only switched-on networks, only public ids, never keys", () => {
  const a = ads();
  a.networks.admob = { ...a.networks.admob, enabled: true, test_mode: false, app_id_android: "ca-app-pub-1111~2222", rewarded_unit: "ca-app-pub-1111/3333" };
  a.networks.unity.game_id_android = "5555";            // filled in but switched off: not sent
  a.placements.rewarded.order = ["unity", "admob"];
  const p = publicAds(a);
  assert.deepEqual(Object.keys(p.networks), ["admob"]);
  assert.equal(p.networks.admob.app_id_android, "ca-app-pub-1111~2222");
  assert.deepEqual(p.placements.rewarded.order, ["admob"]);
  assert.equal(p.audience.max_content_rating, "T");
  assert.equal(p.audience.min_age, 13);
  assert.equal(JSON.stringify(p).includes("5555"), false);
  for (const k of ALL_SECRET_KEYS) assert.equal(JSON.stringify(p).includes(k), false);
});

test("adSecrets: the environment wins; the database only behind the owner switch", () => {
  const env = { AD_UNITY_S2S_SECRET: "from-env" };
  const fs = { ad_unity_s2s_secret: "from-db", ad_meta_report_token: "db-token" };
  const on = adSecrets(env, fs, true), off = adSecrets(env, fs, false);
  assert.deepEqual(on.ad_unity_s2s_secret, { value: "from-env", source: "env" });
  assert.deepEqual(on.ad_meta_report_token, { value: "db-token", source: "firestore" });
  assert.equal(off.ad_meta_report_token.value, "");
  assert.equal(off.ad_meta_report_token.source, "firestore-off");
});

test("old AdMob fields move into the AdMob card and are mirrored back", () => {
  const cfg = structuredClone(DEFAULTS);
  cfg.ads.admob_app_id = "ca-app-pub-9~1";
  cfg.ads.admob_rewarded_unit = "ca-app-pub-9/2";
  migrateAds(cfg);
  assert.equal(cfg.ads.networks.admob.app_id_android, "ca-app-pub-9~1");
  assert.equal(cfg.ads.networks.admob.rewarded_unit, "ca-app-pub-9/2");
  assert.equal(validateConfig({ ...cfg, products: [] }), "");
});

test("/config: the 13+ audience and no secrets; the console shows keys masked with their source", async () => {
  const pub = (await j("GET", "/config")).body.economy.ads;
  assert.equal(pub.audience.min_age, 13);
  assert.equal(pub.audience.families_program, false);
  assert.equal(pub.audience.max_content_rating, "T");
  assert.equal(pub.audience.npa_unknown_age, true);
  assert.deepEqual(Object.keys(pub.networks), []);
  const e = await getCfg();
  assert.equal(e.ad_networks.length, 10);
  assert.equal(e.ad_secrets.ad_unity_s2s_secret.source, "env");
  assert.equal(e.ad_secrets.ad_unity_s2s_secret.masked, "••••9876");
  assert.equal(e.ad_secrets.ad_unity_s2s_secret.env, "AD_UNITY_S2S_SECRET");
  assert.equal(JSON.stringify(e).includes("unity-env-secret"), false);
  assert.equal(JSON.stringify((await j("GET", "/config")).body).includes("9876"), false);
});

test("console save: networks and placements reach /config; bad values are refused", async () => {
  const ok = await save((c) => {
    c.ads.provider = "networks";
    c.ads.networks.applovin.enabled = true;
    c.ads.networks.applovin.sdk_key = "abcDEF123";
    c.ads.placements.interstitial.order = ["applovin", "admob"];
    c.ads.placements.interstitial.per_day_max = 4;
  });
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  const pub = (await j("GET", "/config")).body.economy.ads;
  assert.equal(pub.provider, "networks");
  assert.equal(pub.networks.applovin.sdk_key, "abcDEF123");
  assert.deepEqual(pub.placements.interstitial.order, ["applovin"]);
  assert.equal(pub.placements.interstitial.per_day_max, 4);
  const bad = await save((c) => { c.ads.audience.max_content_rating = "MA"; });
  assert.equal(bad.status, 400);
});

test("ad keys: refused while the switch is off, saved by an owner when it's on, env still wins", async () => {
  assert.equal((await j("PUT", "/admin/ad-secrets", { ad_meta_report_token: "meta-db-token-1234" }, ADMIN)).status, 403);
  assert.equal((await save((c) => { c.admin.allow_secrets_in_firestore = true; })).status, 200);
  const r = await j("PUT", "/admin/ad-secrets", { ad_meta_report_token: "meta-db-token-1234", ad_unity_s2s_secret: "db-loses", nonsense: "x" }, ADMIN);
  assert.equal(r.status, 200);
  assert.equal(r.body.ad_secrets.ad_meta_report_token.source, "firestore");
  assert.equal(r.body.ad_secrets.ad_meta_report_token.masked, "••••1234");
  assert.equal(r.body.ad_secrets.ad_unity_s2s_secret.source, "env");
  // A masked value sent back unchanged keeps the key; null clears it.
  await j("PUT", "/admin/ad-secrets", { ad_meta_report_token: "••••1234" }, ADMIN);
  assert.equal((await getCfg()).ad_secrets.ad_meta_report_token.masked, "••••1234");
  await j("PUT", "/admin/ad-secrets", { ad_meta_report_token: null }, ADMIN);
  assert.equal((await getCfg()).ad_secrets.ad_meta_report_token.masked, "");
  const doc = (await db.collection("settings").doc("secrets").get()).data();
  assert.equal("nonsense" in doc, false);
  assert.equal((await save((c) => { c.admin.allow_secrets_in_firestore = false; })).status, 200);
});

test("rewarded hint: off by default, then gives a free hint that is spent before coins", async () => {
  const D = "ads-device-0001";
  await j("POST", "/wallet", { device_id: D });
  assert.equal((await j("POST", "/ads/reward", { device_id: D, reward: "hint", provider: "house" })).status, 403);
  assert.equal((await save((c) => { c.economy.ad_reward_hints = 1; c.features.hints = true; })).status, 200);
  const r = await j("POST", "/ads/reward", { device_id: D, reward: "hint", provider: "admob" });
  assert.equal(r.status, 200);
  assert.equal(r.body.hints_added, 1);
  assert.equal(r.body.wallet.free_hints, 1);
  const before = r.body.wallet.coins;
  const s1 = await j("POST", "/wallet/spend", { device_id: D, item: "hint", level: 3 });
  assert.equal(s1.status, 200, JSON.stringify(s1.body));
  assert.equal(s1.body.free, true);
  assert.equal(s1.body.wallet.coins, before);
  assert.equal(s1.body.wallet.free_hints, 0);
  const s2 = await j("POST", "/wallet/spend", { device_id: D, item: "hint", level: 3 });
  assert.equal(s2.status, 200);
  assert.ok(s2.body.wallet.coins < before, "the next hint costs coins");
});

test("rewarded cooldown and daily cap come from the console", async () => {
  const D = "ads-device-0002";
  await j("POST", "/wallet", { device_id: D });
  assert.equal((await save((c) => { c.ads.placements.rewarded.cooldown_seconds = 60; c.economy.ads_per_day_cap = 5; })).status, 200);
  assert.equal((await j("POST", "/ads/reward", { device_id: D, reward: "coins" })).status, 200);
  const w = await j("POST", "/ads/reward", { device_id: D, reward: "coins" });
  assert.equal(w.status, 429);
  assert.match(w.body.error, /wait/);
  assert.equal((await save((c) => { c.ads.placements.rewarded.cooldown_seconds = 0; c.economy.ads_per_day_cap = 2; })).status, 200);
  assert.equal((await j("POST", "/ads/reward", { device_id: D, reward: "coins" })).status, 200);
  assert.equal((await j("POST", "/ads/reward", { device_id: D, reward: "coins" })).status, 429);
});

test("impressions are booked per format; unknown formats count as interstitial", async () => {
  const D = "ads-device-0003";
  for (const format of ["banner", "app_open", "weird", undefined]) {
    assert.equal((await j("POST", "/ads/impression", { device_id: D, provider: "admob", format })).status, 200);
  }
  const snap = await db.collection("ledger").where("device_id", "==", D).get();
  const types = snap.docs.map((d) => d.data().type).sort();
  assert.deepEqual(types, ["ad_app_open", "ad_banner", "ad_interstitial", "ad_interstitial"]);
});
