// The validator's part list comes from the game's own part files (game/parts), not a second list.
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const { PARTS, loadPlayerParts, validPlacement } = await import("../src/validate.js");

test("every non-internal part in game/parts is accepted, internal ones never", () => {
  for (const id of ["ball", "rope", "cannon", "rubber_ball", "gear_small", "laser", "prism", "water_tank", "fizz_bottle", "pulley_block"]) {
    assert.ok(PARTS.has(id), `${id} should be a player part`);
    assert.equal(validPlacement({ part: id, x: 10, y: 10, rot: 0 }), "");
  }
  for (const id of ["cannonball", "bob", "plunger", "cork"]) {
    assert.ok(!PARTS.has(id), `${id} is internal`);
    assert.match(validPlacement({ part: id, x: 10, y: 10, rot: 0 }), /unknown part/);
  }
  assert.match(validPlacement({ part: "rocket", x: 10, y: 10, rot: 0 }), /unknown part/);
});

test("loadPlayerParts reads the index and skips internal or missing files", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parts-"));
  fs.mkdirSync(path.join(dir, "parts"));
  fs.writeFileSync(path.join(dir, "parts", "index.json"), JSON.stringify({ parts: ["a", "b", "c"] }));
  fs.writeFileSync(path.join(dir, "parts", "a.json"), JSON.stringify({ name: "A" }));
  fs.writeFileSync(path.join(dir, "parts", "b.json"), JSON.stringify({ name: "B", internal: true }));
  assert.deepEqual([...loadPlayerParts(dir)], ["a"]);
});
