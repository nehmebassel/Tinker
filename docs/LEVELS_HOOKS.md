# LEVELS hooks — changes for files the LEVELS fork does not own

The campaign was rebuilt (item 26/42): 64 levels in 6 themed worlds, each ending in a boss level
against Krook. Level NUMBERS changed; every level keeps a stable ID (`cNNN`). Old ids `c001`..`c040`
keep their meaning for kept levels; new levels use `c101`..`c144`. `levels/campaign/index.json`
(version 2) is the map: `worlds[].levels[] = {number, id, title, file, boss?, replaces?}` plus
`retired` (ids that are gone). `Campaign.id_of(n)`, `Campaign.number_of(id)`,
`Campaign.replaced_by(old_id)`, `Campaign.legacy_id(old_n)`, `Campaign.is_boss(n)`,
`Campaign.world_name(w)` read it. The app's own save (`SaveData`, version 2) is already keyed by id
and migrates a version 1 save on first load (tested in `run_tests.gd` `_test_save_migration`).

What follows needs the owner of each file (main session / INTEGRATE). Nothing here is applied yet.

## 1. Server: progress and rewards by level id (server/src/campaign.js, economy.js) — main session

Why: `progress_levels/{device}_{n}`, `/wallet/earn` reward keys `"c"+n` and `/replay/:player/:n`
all use the level NUMBER. After this release number 23 is a different level than in app 0.3.0.

1. `POST /progress/level` and `POST /wallet/earn` (reason `campaign`): accept an optional
   `level_id` (string, `/^c\d{3}$/`).
   - With `level_id`: read `levels/campaign/index.json` (already read by `worldFor`), find the entry
     with that id, refuse with 400 `"level id and number disagree"` if its number != `level`.
   - Without `level_id` (app 0.3.0 and older): treat `level` as an OLD number. Map it with
     `id = "c" + String(level).padStart(3, "0")`; if that id is in `index.retired` or is the
     `replaces` of a new level, answer 410 `"level retired, update the app"`; otherwise use the
     new number of that id. (Before the migration below runs, this keeps old apps scoring the
     right level.)
   Code sketch for campaign.js (economy.js the same, sharing one helper):
   ```js
   let idx = null;  // {byId: Map(id -> {number, world}), retired: Set, replaced: Set}
   async function campaignIndex() {
     if (!idx) {
       const j = JSON.parse(await readFile(join(config.gameDir, "levels", "campaign", "index.json"), "utf8"));
       idx = { byId: new Map(), retired: new Set(j.retired || []), replaced: new Set() };
       for (const w of j.worlds || []) for (const l of w.levels || []) {
         idx.byId.set(l.id, { number: l.number, world: w.number });
         if (l.replaces) idx.replaced.add(l.replaces);
       }
     }
     return idx;
   }
   export async function resolveLevel(level, levelId) {
     const x = await campaignIndex();
     if (typeof levelId === "string") {
       const e = x.byId.get(levelId);
       if (!e || e.number !== level) return { error: "level id and number disagree", status: 400 };
       return { n: e.number, id: levelId };
     }
     const id = "c" + String(level).padStart(3, "0");
     if (x.retired.has(id) || x.replaced.has(id) || !x.byId.has(id)) return { error: "level retired, update the app", status: 410 };
     return { n: x.byId.get(id).number, id };
   }
   ```
2. Reward keys: pay campaign rewards under the level ID (`key = id`, e.g. `"c031"`), not `"c"+n`, so
   a renumbered level never pays twice. One-off migration of `wallets/*.rewarded`: each `"cN"` key
   (N without zero padding) becomes `"c" + N.padStart(3,"0")` — the old numbers ARE the old ids.
3. One-off migration of `progress_levels` (run once, after the new server is live, before or with the
   app release): for each doc `{device}_{n}`: `id = c%03d of n`; if `id` is retired or replaced,
   delete the doc (or move it to `progress_levels_retired`); else write it to
   `{device}_{newNumber}` with `level: newNumber`, `world: newWorld`, `level_id: id`, and delete the
   old doc if the number changed. Then `recompute(device)` for every touched device so board totals
   match. Mapping table: `python3 levels/campaign/make_campaign.py` prints nothing extra; read
   `index.json` (id -> number) and treat old number N as id `c%03d`.
   Kept levels and their new numbers: c001 1, c002 2, c003 3, c004 4, c005 6, c008 9, c009 10,
   c019 11, c013 23, c023 29, c028 32, c020 33, c007 34, c031 35, c033 36, c016 40, c024 42, c038 43,
   c040 44, c022 51, c012 52, c026 54, c021 63. Old 10, 11, 14, 15, 17, 27, 36 were reworked or
   replaced (`replaces` in `index.json`), the rest retired (`retired` in `index.json`).
4. Optional, better long term: key progress docs by id (`{device}_{id}`) and store `level` only as a
   display number. Then later renumbering needs no migration.
5. `/replay/:player/:level` and `/r/...` keep working by number once step 3 has run.

## 2. Client: send the level id (game/scripts/core/wallet.gd) — main session / INTEGRATE

`earn_campaign(level, placements, ms)` posts `{level, solution, ms, name, country}`. Add
`"level_id": Campaign.id_of(level)` to that body (and to any other campaign progress post), so the
server can refuse a number/level mismatch (step 1).

## 3. Server validator: new parts and goals (server/src/validate.js) — INTEGRATE

Published sandbox levels now use every player part (`PartRegistry.player_ids()`) and two goal types
the validator refuses today:
- `PARTS`: add every non-internal part id in `game/parts/*.json` (all except those with
  `"internal": true`: cannonball, bob, cork ...). Same as PHYSICS hook 4.
- `GOALS`: add `"at_least"` and `"float"` (the sandbox "Squeeze the air" goal is
  `{"type":"at_least","index":i,"key":"pressure_pct","value":200}`; the sensor, glass and bulb goals
  are `{"type":"state", ...}` which already passes).
- A level may carry `"theme": 1..6` (sandbox look); allow an integer 0..6, ignore otherwise.

## 4. level_screen.gd — INTEGRATE

- Sandbox theme: in `_make_backdrop` (ART_HOOKS snippet), when not in campaign mode and the level
  dict has `"theme"` 1..6, use it as `world_n` (so `WorldBackdrop.make(theme, seed)` draws that
  world). `SandboxStore.to_level()` already emits it; `LevelData` must keep the key (or read it from
  the raw dict).
- Editor palette (`level_screen.gd` ~1964 and ~2452 loop `PartRegistry.defs.keys()`): use
  `PartRegistry.player_ids()` so internal bodies (cannonball, bob, cork) are not offered.
- Real-world note (item 16): every campaign level JSON has `"note": {"title", "text", "law"}`; show it
  on the result panel / info card.
- Boss: `Campaign.is_boss(level_number)` (index `"boss": true`) — Krook taunt / boss music hook.
- World names: `Campaign.world_name(w)` equals `WorldThemes.for_world(w).title` for w = 1..6
  (tested in `_test_campaign_index`).

## 5. CI smoke list (.github/workflows/ci.yml) — done by LEVELS

Old `031.json` (c031 Wrecking line, the rope case) is now `035.json`; old `034.json` (c034, a
one-candle level) was retired, so the fourth smoke level is now `032.json` (c028, one spring that the
smoke test turns to rot 2). Only the smoke list was edited.
