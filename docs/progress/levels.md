# Levels progress (LEVELS fork, branch levels-work) — folds into PROGRESS.md

Bassel's "Build everything" (2026-12-18), the levels half: items 26 (clean-up), 7-14 / 15 / 17-21 /
24 / 25 / 27 / 39 / 40 / 41 (science levels), 16 (real-world note), 42 (difficulty curve),
31 (sandbox upgrade), and save migration for the new numbering.

How the campaign is made: `python3 levels/campaign/make_campaign.py` writes every `NNN.json` and
`index.json` (never edit those by hand). Check every level in seconds with
`godot --headless --fixed-fps 60 --path game -s res://tests/check_levels.gd -- --dir=res://levels/campaign`
(reference solution fits, reaches the goal, and an empty tray does NOT). Find placements with
`tests/design_levels.gd -- --designs=FILE` (writes FILE.out line by line).

## Requirements and tasks
- [x] 26 Clean-up: cut 6, 18, 34, 35, 29, 37 and the repeats 25, 32, 39 (also 30, retired); redesigned
      10, 17, 27 (27 -> c143 "Cut the right rope"; 10 and 17 -> lens + cat levels c115/c122, see "Dropped");
      harder 11 (c141 "Pick one", 3 parts for 1 slot), 14 (c120 "Bridge"), 15 (c142 "Two for one", 2 decoy
      parts, 1 slot); kept 1-5, 7-9, 19, 23, 38 and the good unnamed ones (12, 13, 16, 20-22, 24, 26, 28,
      31, 33, 40). Balloon levels became water-tank (Archimedes) levels, candle levels became lens levels.
- [x] Science levels: free fall (c101), Newton 1/2/3 (c002, c103, c102), speed and direction (c004 vectors, c019
      speed = distance / time), Archimedes (c116), Boyle (c117,
      c118), Pythagoras (c125), projectile (c133, c134, c135), reflection (c104, c110 periscope),
      refraction (c106), lens (c105, c112, c121, c143), prism (c107, c113, c139), circuits (c108, c109,
      c111), magnets / electromagnet / motor / gears (c126-c131), pendulum (c123), pulley block (c124),
      bouncing ball (c144), chemistry (c119), sound resonance (c136, c137).
- [x] 16 Real-world note on every level: `"note": {"title", "text", "law"}` (2-3 plain sentences). The
      level screen shows it once INTEGRATE wires it (docs/LEVELS_HOOKS.md 4).
- [x] 42 Difficulty curve: 6 worlds named after the art themes (Attic workshop, Glow lab, Gull harbour,
      Sky-high building site, Clockwork castle, Star lab in orbit), each teaches one idea, then
      combines, then chains, fewer spare parts later; last level of each world is a Krook boss
      (`"boss": true` in index.json). 64 levels in all.
- [x] Every level solver-verified: reference reaches the goal and the empty tray does not
      (`check_levels.gd`: CHECKED 64 levels, 0 bad; run_tests checks the same).
- [x] Hashes: `levels/hashes.txt` campaign lines replaced by id; every kept `c0xx` hash and every test
      level hash is unchanged (compared line by line).
- [x] Stable ids + save migration: SaveData v2 keyed by id, v1 saves migrated on load (kept levels keep
      their record, replaced levels stay solved as "skipped" with the hint kept, retired ones go to
      `retired` and leave the board count). `Campaign.id_of / number_of / replaced_by / is_boss /
      world_name`. Tests: `_test_save_migration`, `_test_campaign_index`.
- [x] Server needs (written for the main session, nothing in server/ edited): docs/LEVELS_HOOKS.md
      1-3 — progress and rewards are keyed by level NUMBER (`progress_levels/{device}_{n}`, reward key
      `"c"+n`); add `level_id`, map old numbers by id, migrate rows and reward keys once; validate.js
      needs the new parts and the `at_least` / `float` goals.
- [x] 31 Sandbox: every player part (`PartRegistry.player_ids()`), a "Look" picker (Surprise me + the
      6 world themes, saved as `"theme"`), new goals (Light the sensor, Break the glass, Light the
      bulb, Squeeze the air) aimed at the first matching part of the layout; old shares and drafts
      (basket/candle/cheese/pop) unchanged; remix turns a goal back into its sandbox name. Tests in
      run_tests. The level screen's backdrop and editor palette need INTEGRATE (LEVELS_HOOKS 4).
- [x] CI smoke list: 031 -> 035 (same rope level c031), 034 (retired) -> 032 (c028, one spring).
- [x] Screenshots: docs/screenshots/levels/ (first and boss level of each world, before and 1 s into
      the run).

## Dropped
- c115 "Cat nap" and c122 "Guard cat" (meant to replace old 10 and 17): the lens lights the candle,
  but by then the mouse has already reached the cat; no placement in a full search reaches the goal.
  Old 10 and 17 are therefore retired. The lens + critter idea lives on in c121 and c143.
- A timer level ("Wait for it"): its loop closed by itself with an empty tray. Replaced by c110
  "Periscope" (two mirrors).

## Checks (2026-12-18, this VM, Godot 4.5.1)
- check_levels: 64 levels, 0 bad.
- run_tests `--replays=100`: 645 passed, 0 failed; this run's hashes match `levels/hashes.txt`.
- UI smoke (001, t_ui_attach, 035, 032): 4 SMOKE PASS. Campaign flow: FLOW PASS.
  Power check: map 11.9, level:1 13.8, level:34 13.8 frames rendered per second (limit 20).
