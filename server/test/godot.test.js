// The Godot wrapper must turn a spawn failure into a result, never an unhandled 'error' event.
import { test } from "node:test";
import assert from "node:assert/strict";

test("replay with a missing Godot binary returns a failure instead of crashing", async () => {
  process.env.GODOT_BIN = "/nonexistent/godot";
  const { replay } = await import("../src/godot.js?missing-bin");
  const r = await replay({ id: "x" }, []);
  assert.equal(r.ok, false);
});

test("the API tests refuse to run without the emulator", async () => {
  const { spawnSync } = await import("node:child_process");
  const env = { ...process.env };
  delete env.FIRESTORE_EMULATOR_HOST;
  delete env.DB_PATH;            // the SQLite store is the other way the API tests may run
  delete env.NODE_TEST_CONTEXT;  // else the child reports into this runner and exits 0
  const r = spawnSync(process.execPath, [new URL("./api.test.js", import.meta.url).pathname], { env, encoding: "utf8" });
  assert.notEqual(r.status, 0);
  assert.match(r.stdout + r.stderr, /Refusing to run: FIRESTORE_EMULATOR_HOST is not set/);
});

test("Godot runs beyond REPLAY_CONCURRENCY wait their turn (item 35, one VM)", async () => {
  const { mkdtemp, writeFile, chmod } = await import("node:fs/promises");
  const { tmpdir } = await import("node:os");
  const dir = await mkdtemp(tmpdir() + "/fake-godot-");
  const bin = dir + "/godot";
  await writeFile(bin, "#!/bin/sh\nsleep 0.4\necho '{\"ok\":true,\"result\":\"goal\"}'\n");
  await chmod(bin, 0o755);
  const { config } = await import("../src/config.js");
  const { replay, godotLoad } = await import("../src/godot.js?queue");
  const was = [config.godotBin, config.replayConcurrency];
  config.godotBin = bin;
  config.replayConcurrency = 1;
  try {
    const all = Promise.all([replay({ id: "a" }, []), replay({ id: "b" }, []), replay({ id: "c" }, [])]);
    await new Promise((r) => setTimeout(r, 150));
    assert.deepEqual(godotLoad(), { running: 1, waiting: 2, max: 1 });
    const out = await all;
    assert.ok(out.every((r) => r.ok), "every queued run still finishes");
    assert.deepEqual(godotLoad(), { running: 0, waiting: 0, max: 1 });
  } finally {
    [config.godotBin, config.replayConcurrency] = was;
  }
});
