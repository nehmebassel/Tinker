// Rate limits (2026-12-18, item 34: "a rate limit that survives restarts").
//   limited(key)        in memory, per process: cheap endpoints (wallet, presence, push...).
//   durableLimited(key) in Firestore: the endpoints that start a Godot replay (Daily score, campaign
//                       level proof, shared level). A restart, a new revision or a second instance does
//                       not reset it. Docs carry expire_at for a Firestore TTL policy (docs/VM_MOVE.md).
// Limits come from the admin console (server.rate_limit_per_min, server.replay_per_min) via setLimits().
import { db } from "./db.js";
import { config } from "./config.js";

let perMin = config.rateLimitPerMin;
let replayPerMin = 6;
export function setLimits({ rate_limit_per_min, replay_per_min } = {}) {
  if (Number.isFinite(rate_limit_per_min) && rate_limit_per_min >= 1) perMin = rate_limit_per_min;
  if (Number.isFinite(replay_per_min) && replay_per_min >= 1) replayPerMin = replay_per_min;
}

const buckets = new Map();
export function limited(key, limit = perMin) {
  const now = Date.now();
  const b = buckets.get(key) || { start: now, n: 0 };
  if (now - b.start > 60000) { b.start = now; b.n = 0; }
  b.n += 1;
  buckets.set(key, b);
  if (buckets.size > 50000) buckets.clear();
  return b.n > limit;
}

// One doc per key per minute. Fails open (a Firestore hiccup must not lock players out), and the
// in-memory limiter still applies.
export async function durableLimited(key) {
  if (limited("d:" + key, replayPerMin)) return true;
  const minute = Math.floor(Date.now() / 60000);
  const id = (key.replace(/[^\w.-]/g, "_").slice(0, 120)) + "_" + minute;
  const ref = db.collection("ratelimits").doc(id);
  try {
    return await db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      const n = (s.exists ? s.data().n : 0) + 1;
      tx.set(ref, { n, key: key.slice(0, 120), expire_at: new Date((minute + 2) * 60000) });
      return n > replayPerMin;
    });
  } catch (e) {
    console.error("durable rate limit unavailable:", e?.message || e);
    return false;
  }
}
