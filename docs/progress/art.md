# Art progress (ART fork, branch art-work)

Everything here is drawn in code, original, anime-cartoon style (bold ink outlines, cel shading,
expressive faces, a vivid palette per world). No outside images, fonts or characters.
Screenshots: docs/screenshots/art/ (rendered with `tests/art_shots.gd` under xvfb).

- [x] 28 WorldBackdrop: `scripts/ui/art/world_backdrop.gd` + `world_themes.gd` (6 themes, cycles with a hue turn
      for later worlds, seed theme for Daily/Sandbox) + `toon.gd` drawing kit. Parallax, drifting clouds, moving
      life (bubbles, gulls, waves, sparkles, smoke), props bounce on `flash()`, per-level variation seeded by the
      level number (render only), build grid only while building (`set_building`), `flash(kind)` for
      win / lose / chain / boom / start.
- [x] 5, 6, 4 Cast: hero Pip, rival Vanta Krook, crowd strip, text bubbles (`scripts/ui/art/cast.gd`): idle, cheer, despair, wince, taunt, laugh and shock poses,
      `react(event)` for start / near_miss / chain / win / lose / idle, crowd cheers, gasps and boos, touches pass through
- [x] docs/ART_HOOKS.md: snippets for level_screen.gd (FEEL fork owns that file)
- [x] 29 Map story: each world is a cel-shaded scene in its level palette (sky, sun, skyline, ground, clouds),
      the marble track is the path between worlds, a story card from Pip under each world plate, and
      Krook's lair (boss marker) beside each world's last gear; it shows "Lair cleared!" once beaten.
      The rival's level gear gets a spiky magenta ring.
- [x] 30 Three stars on solved map gears (Stars.for_level, read once per map) + star total on each world plate.
      The "N parts" label moved into the gear's tooltip.
- [x] Hook 1 (SERVER_WORK_HOOKS): Friends button on the map, only when the console turns friends on
- [x] 33 Polish: menu backdrop (WorkshopBg, used by board, settings, sandbox) is now the world 1 attic at
      menu strength (warm sky, sun rays, cel clouds, pegboard fading in); clouds everywhere drawn opaque so
      their bumps no longer show see-through overlaps; cloud underside cel shade instead of a flat bar.

## Checks (2026-12-18, this VM, Godot 4.5.1)
- Headless tests `--replays=100`: 360 passed, 0 failed. `levels/hashes.txt` unchanged, this run's hashes match it.
- UI smoke (001, t_ui_attach, 031, 034): 4 SMOKE PASS. Campaign flow: FLOW PASS.
- Power check: map 11.8, level:1 12.2, level:34 13.2 frames rendered per second (CI limit 20).

## Not done here, waits for Bassel's yes
- Voice lines for the cast (ElevenLabs credits). Lines are text in `Cast.LINES` so audio can be matched later.
