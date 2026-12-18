import { config } from "./config.js";

// Collections:
//   daily/{date}                 level JSON (with reference_solution; stripped before serving) + curated flag
//   scores/{date}_{deviceId}     one accepted entry per device per day
//   levels/{shortId}             sandbox levels (with the author's verified solution)
//   devices/{deviceId}           display name, country, FCM token + push_enabled
//   push/{date}                  one record per daily notification sent (idempotency)
//
// Two backends with the same API (see docstore.js):
//   firestore  a NAMED Firestore database (FIRESTORE_DATABASE, default "tinker") so Tinker never touches a
//              shared project's (default) database. Used on Cloud Run.
//   sqlite     one SQLite file (DB_PATH) on the machine. Used on the AWS stack since Dec 2026.
let db, FieldValue;
if (config.dbBackend === "sqlite") {
  const m = await import("./docstore.js");
  db = new m.DocStore(config.dbPath);
  FieldValue = m.FieldValue;
} else {
  const m = await import("@google-cloud/firestore");
  const opts = {};
  if (config.project) opts.projectId = config.project;
  if (config.database) opts.databaseId = config.database;
  db = new m.Firestore(opts);
  FieldValue = m.FieldValue;
}
export { db, FieldValue };
export const backend = config.dbBackend;

export const col = {
  daily: () => db.collection("daily"),
  scores: () => db.collection("scores"),
  levels: () => db.collection("levels"),
  devices: () => db.collection("devices"),
  push: () => db.collection("push"),
  alerts: () => db.collection("alerts"),  // console alerts (e.g. a Daily the generator could not make)
};
