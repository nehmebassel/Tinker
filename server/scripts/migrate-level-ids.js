#!/usr/bin/env node
// One-time data move for the campaign rebuild (Tinker 0.4.0, PR #14): see src/migrate-level-ids.js.
//
// DRY RUN by default: it reads and prints the plan, writes nothing.
//   GOOGLE_CLOUD_PROJECT=<project> node scripts/migrate-level-ids.js
// Apply (needs Bassel's yes for any real project; run AFTER the new server is deployed):
//   GOOGLE_CLOUD_PROJECT=<project> node scripts/migrate-level-ids.js --apply --project=<project>
// --project must repeat the target project, so a wrong shell environment cannot write to another one.
// The database is FIRESTORE_DATABASE (default "tinker"), the same as the server's.
import { config } from "../src/config.js";
import { migrateLevelIds } from "../src/migrate-level-ids.js";

const args = process.argv.slice(2);
const apply = args.includes("--apply");
const named = (args.find((a) => a.startsWith("--project=")) || "").slice(10);
const target = process.env.FIRESTORE_EMULATOR_HOST ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : `project ${config.project || "(default credentials)"}`;
console.log(`migrate-level-ids: ${target}, database ${config.database || "(default)"}, ${apply ? "APPLY" : "dry run"}`);
if (apply && !process.env.FIRESTORE_EMULATOR_HOST && named !== config.project) {
  console.error("Refusing to apply: pass --project=<the GOOGLE_CLOUD_PROJECT you mean>.");
  process.exit(2);
}
const r = await migrateLevelIds({ apply });
if (args.includes("--verbose")) for (const p of r.plan) console.log(JSON.stringify(p));
process.exit(0);
