import { createApp } from "./app.js";
import { config } from "./config.js";
import { startSchedule } from "./schedule.js";

const app = createApp();
app.listen(config.port, () => {
  startSchedule(config.port, console.log, { minute: () => app.locals.push.tick() });
  console.log(`tinker-server listening on :${config.port} (db=${config.dbBackend}${config.dbBackend === "sqlite" ? " " + config.dbPath : ""}, project=${config.project || "-"}, emulator=${config.emulator}, godot=${config.godotBin})`);
});
