// Creates (or resets) an owner account for the admin console on a fresh install, e.g. the AWS server's new
// SQLite database. The password is typed by the owner in the terminal (hidden) and never echoed or logged.
//   docker compose -f deploy/vm/docker-compose.yml exec tinker-api node scripts/create-owner.js you@example.com
import { createInterface } from "node:readline";
import { db } from "../src/db.js";
import { hashPassword, normEmail, isEmail } from "../src/admins.js";

const email = normEmail(process.argv[2]);
if (!isEmail(email)) { console.error("usage: node scripts/create-owner.js <email>"); process.exit(2); }

function ask(q) {
  return new Promise((res) => {
    const rl = createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    rl._writeToOutput = (s) => { if (s.startsWith(q)) rl.output.write(q); };
    rl.question(q, (a) => { rl.close(); process.stdout.write("\n"); res(a); });
  });
}
const pw = await ask("New password (12+ characters): ");
if (String(pw).length < 12) { console.error("too short"); process.exit(1); }
if ((await ask("Same password again: ")) !== pw) { console.error("the two do not match"); process.exit(1); }
const ref = db.collection("admins").doc(email);
const cur = (await ref.get()).data();
await ref.set({ role: "owner", pw: await hashPassword(pw), disabled: false, epoch: (cur?.epoch || 0) + 1,
  created_at: cur?.created_at || new Date().toISOString(), created_by: cur?.created_by || "create-owner script" }, { merge: true });
console.log(`owner ${email} ready: sign in at /admin/ui`);
process.exit(0);
