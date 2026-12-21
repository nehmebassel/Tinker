// In-process daily jobs, for servers without Cloud Scheduler (the AWS/VM install). Same times as deploy.sh's
// Cloud Scheduler jobs: generate the coming week at 22:10 UTC, notify at 07:05 UTC. With the SQLite store a
// copy of the database is also taken every night at 03:30 UTC (keeps config.dbBackupKeep days).
// The jobs call the server's own admin routes over loopback with ADMIN_TOKEN, so they behave exactly like the
// scheduler calls they replace (idempotent; a missed run is simply done on the next tick of that minute).
// Every-minute work (2026-12-21: due "attempts refilled" pushes, push coming on) is passed in by index.js
// as `minute` and called directly, not over loopback, so it does not fill the admin change log.
import { config } from "./config.js";
import { db, backend } from "./db.js";

export const JOBS = [
  { name: "generate", at: "22:10", path: "/admin/generate?days=7" },
  { name: "notify", at: "07:05", path: "/admin/notify" },
  { name: "backup", at: "03:30", run: () => (backend === "sqlite" ? db.backup(config.dbBackupKeep) : null) },
];

export function startSchedule(port, log = console.log, { minute } = {}) {
  if (!config.scheduleJobs) return null;
  if (!config.adminToken) { log("schedule: ADMIN_TOKEN is empty, daily jobs not started"); return null; }
  const done = new Set();
  const tick = async () => {
    const now = new Date();
    const hm = now.toISOString().slice(11, 16), day = now.toISOString().slice(0, 10);
    for (const j of JOBS) {
      const key = j.name + day;
      if (j.at !== hm || done.has(key)) continue;
      done.add(key);
      try {
        if (j.run) { const r = await j.run(); log(`schedule: ${j.name} ok ${r ? JSON.stringify(r) : ""}`); continue; }
        const r = await fetch(`http://127.0.0.1:${port}${j.path}`, { method: "POST", headers: { "x-admin-token": config.adminToken } });
        log(`schedule: ${j.name} -> ${r.status} ${(await r.text()).slice(0, 300)}`);
      } catch (e) { log(`schedule: ${j.name} failed: ${e?.message || e}`); }
    }
    if (minute && !done.has("m" + day + hm)) {
      done.add("m" + day + hm);
      try {
        const r = await minute();
        if (r?.sent) log(`schedule: minute ${JSON.stringify(r)}`);
      } catch (e) { log(`schedule: minute failed: ${e?.message || e}`); }
    }
    // Keep today's daily-job keys; the minute keys of earlier minutes are no longer needed.
    if (done.size > 50) for (const k of [...done]) if (k.startsWith("m") && k !== "m" + day + hm) done.delete(k);
    if (done.size > 200) done.clear();
  };
  const t = setInterval(tick, 20_000);
  t.unref?.();
  log("schedule: daily jobs on (" + JOBS.map((j) => j.name + " " + j.at + " UTC").join(", ") + ")" + (minute ? ", push every minute" : ""));
  return t;
}
