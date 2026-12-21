// All configuration comes from the environment (Cloud Run env vars / secrets). Nothing is hard-coded.
const env = process.env;

export const config = {
  port: Number(env.PORT || 8080),
  project: env.GOOGLE_CLOUD_PROJECT || env.GCLOUD_PROJECT || "",
  database: env.FIRESTORE_DATABASE || "tinker",
  // Where data lives: "firestore" (Google Cloud) or "sqlite" (one file on the machine, e.g. the AWS stack).
  // DB_PATH is the SQLite file; keep it on a mounted volume. Nightly copies go to <dir>/backups.
  dbBackend: (env.DB_BACKEND || (env.DB_PATH ? "sqlite" : "firestore")).toLowerCase(),
  dbPath: env.DB_PATH || "/data/tinker.db",
  // On a VM there is no Cloud Scheduler: SCHEDULE_JOBS=1 runs the daily generate/notify calls and the backup in-process.
  scheduleJobs: env.SCHEDULE_JOBS === "1",
  dbBackupKeep: Math.max(1, Number(env.DB_BACKUP_KEEP || 7)),
  adminToken: env.ADMIN_TOKEN || "",              // required for /admin/*; empty disables admin routes
  godotBin: env.GODOT_BIN || "godot",
  gameDir: env.GAME_DIR || new URL("../../game/", import.meta.url).pathname,
  replayTimeoutMs: Number(env.REPLAY_TIMEOUT_MS || 60000),
  generateTimeoutMs: Number(env.GENERATE_TIMEOUT_MS || 600000),
  rateLimitPerMin: Number(env.RATE_LIMIT_PER_MIN || 20),
  boardSize: Number(env.BOARD_SIZE || 100),
  daysAhead: Number(env.DAILY_DAYS_AHEAD || 7),
  maxLevelBytes: Number(env.MAX_LEVEL_BYTES || 32768),
  emulator: Boolean(env.FIRESTORE_EMULATOR_HOST),
  webDir: env.WEB_DIR || "",
  // Firebase client configs (public by design: they identify the app, they grant nothing) and the
  // service account that sends. Since 2026-12-21 all four can be pasted in the admin console (Push tab);
  // a value here (Cloud Run env, deploy.sh) wins over the console's. Kept as JSON text, only when valid.
  firebaseWebText: jsonText(env.FIREBASE_WEB_CONFIG),
  firebaseAndroidText: jsonText(env.FIREBASE_ANDROID_CONFIG),
  firebaseServiceAccountText: jsonText(env.FIREBASE_SERVICE_ACCOUNT),
  vapidKey: env.FCM_VAPID_KEY || "",
  downloadDir: env.DOWNLOAD_DIR || "",
  // "false" turns push off unless a service account is saved in the console (push.js pushState).
  pushEnabled: (env.PUSH_ENABLED || "true") === "true",
  pushTopic: env.PUSH_TOPIC || "tinker-daily",
  pushTitle: env.PUSH_TITLE || "Today's Tinker is ready",
  pushBody: env.PUSH_BODY || "Day {day}: same parts for everyone. How few do you need?",
  dailyEpoch: env.DAILY_EPOCH || "2026-11-01",
  androidPackage: env.ANDROID_PACKAGE || "my.otono.tinker",  // Google Play purchase verification
  // Game rules served to clients at GET /config. Since 2026-12-18 they live in the admin console
  // (settings/economy.tries); these env values only seed the defaults of a fresh install.
  triesLimit: Math.max(1, Number(env.TRIES_LIMIT || 3)),
  triesWindowHours: Math.max(0.01, Number(env.TRIES_WINDOW_HOURS || 6)),
  // Secrets: from the environment (Cloud Run / the VM's env file, filled from Secret Manager), never
  // from Firestore. A value still in Firestore settings/secrets is used as a fallback and the admin
  // console says so, so it can be moved.
  stripeSecretKey: env.STRIPE_SECRET_KEY || "",
  stripeWebhookSecret: env.STRIPE_WEBHOOK_SECRET || "",
  adminSessionKey: env.ADMIN_SESSION_KEY || "",   // signs admin sign-in sessions; falls back to ADMIN_TOKEN
  playGamesClientSecret: env.PLAY_GAMES_CLIENT_SECRET || "",
  facebookAppSecret: env.FACEBOOK_APP_SECRET || "",
  replayConcurrency: Math.max(1, Number(env.REPLAY_CONCURRENCY || 2)), // Godot replays at once (VM: 2)
};

function parseJson(s) {
  try { return s ? JSON.parse(s) : null; } catch { return null; }
}
function jsonText(s) { return parseJson(s) ? s : ""; }

export function todayUtc(now = new Date()) {
  return now.toISOString().slice(0, 10);
}

export function addDays(dateStr, n) {
  const d = new Date(dateStr + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

// ------------------------------------------------------------------ game day
// When the game's day (the Daily, the login bonus, the ad cap) turns over. Set in the admin console
// (settings/economy.day: tz = an IANA time zone, reset_hour 0..23). Defaults: UTC, midnight — the
// behaviour before 2026-12-18. economy.js calls setDayRule() whenever it loads the settings.
let dayRule = { tz: "UTC", reset_hour: 0 };
export function setDayRule(r) {
  const tz = typeof r?.tz === "string" && r.tz ? r.tz : "UTC";
  try { new Intl.DateTimeFormat("en-US", { timeZone: tz }); } catch { return; }
  const h = Number.isInteger(r?.reset_hour) && r.reset_hour >= 0 && r.reset_hour <= 23 ? r.reset_hour : 0;
  dayRule = { tz, reset_hour: h };
}
export function getDayRule() { return { ...dayRule }; }

// Offset of a time zone from UTC at a given instant, in ms (positive east of Greenwich).
export function tzOffsetMs(tz, at = Date.now()) {
  const f = new Intl.DateTimeFormat("en-US", { timeZone: tz, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" });
  const p = Object.fromEntries(f.formatToParts(new Date(at)).map((x) => [x.type, x.value]));
  const asUtc = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
  return asUtc - Math.floor(at / 1000) * 1000;
}

// Seconds to add to a UTC unix time so that its UTC date is the game date (sent to clients in /config).
export function dayShiftSeconds(at = Date.now()) {
  return Math.round(tzOffsetMs(dayRule.tz, at) / 1000) - dayRule.reset_hour * 3600;
}

// Today's game date.
export function gameToday(now = new Date()) {
  const at = now.getTime();
  return new Date(at + dayShiftSeconds(at) * 1000).toISOString().slice(0, 10);
}

// The instant (ms) a game date begins.
export function dayStartMs(dateStr) {
  const naive = Date.parse(dateStr + "T00:00:00Z");
  // Two passes: the offset at the day start may differ from the offset 12 h earlier (DST).
  let t = naive - dayShiftSeconds(naive) * 1000;
  t = naive - dayShiftSeconds(t) * 1000;
  return t;
}

export const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

// Day number shown to players ("Day 12"): days since DAILY_EPOCH, 1-based.
export function dayNumber(dateStr) {
  const a = Date.parse(config.dailyEpoch + "T00:00:00Z");
  const b = Date.parse(dateStr + "T00:00:00Z");
  return Math.floor((b - a) / 86400000) + 1;
}
