# Physics hooks (for files the PHYSICS fork does not own)

The physics work (branch `physics-work`) only touched the simulation, parts, part JSON, level data,
tests and `part_info.gd`. These are the small changes other files need so players can use it all.
Each one is independent; none changes a level hash.

## 1. Rope drawing in `level_screen.gd` (item 25)

`game/scripts/ui/rope_drawer.gd` (`class_name RopeDrawer`) turns one dragged path
(part → over pulleys / under pulley blocks → part) into ordinary `rope` placements, one per
segment. The simulation merges ropes that meet at a wheel into one line, so saved solutions,
replays, hashes and the server validator do not change. `run_tests.gd` checks that all 32 rope
lines in every existing level can be redrawn this way, so **no old rope level needs redesign**;
the old drop-a-rope-and-auto-aim placement keeps working too.

Suggested wiring: a long-press (or a "draw" toggle) on the rope in the tray starts drawing mode.

```gdscript
# level_screen.gd — new members
var rope_drawer: RopeDrawer = null
var _drawing_rope := false  # set true by the tray's "draw a rope" gesture

# in _ready(), after `sim` exists (the drawer lives in world space, like the parts):
rope_drawer = RopeDrawer.new()
sim.get_parent().add_child(rope_drawer)   # same parent / transform as the sim
rope_drawer.max_cells = int(PartRegistry.get_def("rope").get("max_length_cells", 30))

# in _input(): before the normal touch handling
if _drawing_rope and event is InputEventScreenTouch and touches.size() <= 1:
	var wp := _screen_to_world(event.position)
	if event.pressed:
		rope_drawer.parts = sim.parts
		if not rope_drawer.begin(wp):
			_toast("Start the rope on a snap point (the rings)")
	else:
		var plan := rope_drawer.finish(wp)
		_drawing_rope = false
		if not plan.get("ok", false):
			_toast(str(plan.get("error", "")), true)
		elif _tray_left("rope") < plan["placements"].size():
			_toast("This path needs %d ropes" % plan["placements"].size(), true)
		else:
			_push_history()
			for pl in plan["placements"]:
				placements.append(pl)
			selected = placements.size() - 1
			sim.set_player_parts(placements)
			_snd("place")
			_refresh_hud()
		rope_drawer.cancel()
	get_viewport().set_input_as_handled()
	return
if _drawing_rope and event is InputEventScreenDrag:
	rope_drawer.drag(_screen_to_world(event.position))
	get_viewport().set_input_as_handled()
	return
```

While drawing, the drawer shows caught stops, green/red segments, the length in cells and
"lift ×2.0" when the path runs under a pulley block. At run time the pulley block itself shows
its live advantage (×1.9 etc.) next to the wheel.

## 2. Hide internal parts from trays, the sandbox and card shots

Four parts are bodies other parts create by themselves and must never be offered to players:
`cannonball`, `bob`, `plunger`, `cork` (`"internal": true` in their JSON). Use the new
`PartRegistry.player_ids()` instead of `PartRegistry.defs.keys()` at:

- `game/scripts/ui/level_screen.gd` ~line 1754 (author layout tray)
- `game/scripts/ui/level_screen.gd` ~line 2222 (`_run_shot_cards`)
- `game/scripts/ui/sandbox_setup.gd` ~line 90 (sandbox counters)

## 3. Gears on motors in the editor

`level_screen.gd` line 1132: add `"gear_small", "gear_large"` to `ATTACHES_TO_MOTOR` so a gear
dropped on a motor's cell is shown as attached (the simulation already drives it).

## 4. Server validator (`server/src/validate.js`, line 5)

`PARTS` lists only the 16 original parts, so a solution that uses any new part is rejected
server-side. Add these ids (or, better, read the non-internal ids from `game/parts/index.json`):

```
"rubber_ball", "steel_ball", "wood_ball", "cannon", "gate", "cart", "heavy_cart", "push_coil",
"battery", "wire", "bulb", "button", "timer", "electromagnet", "magnet", "magnet_cart",
"gear_small", "gear_large", "laser", "lamp", "mirror", "glass_block", "lens", "prism",
"light_sensor", "pendulum", "water_tank", "syringe", "fizz_bottle", "tablet", "tone_box",
"wine_glass", "pulley_block"
```

Never add the internal ids above.

## 5. Settings that only level authors set (fixed parts)

The validator rejects `state` on player placements, so these are authored on fixed parts only;
player-placed copies use the JSON default or their rotation dial:

| Part | State key | Meaning |
|---|---|---|
| cannon | `charge` (1..3) | launch speed level |
| motor | `level` (1..3) | speed setting |
| electromagnet | `turns` | coil strength |
| pendulum | `length` (cells) | rod length (period) |
| fizz_bottle | `strength` (1..3), `tablet` | pressure, reaction already started |
| tone_box | `pitch` (1..8) | default: rotation step % 8 + 1 |
| wine_glass | `pitch` (1..8) | natural note |
| light_sensor | `color` (any, white, red, green, blue) | colour it needs |
| gate | `min_speed` | speed goal |
| laser, lamp, tone_box, motor, fan | `on` | starts on/off (a switch toggles it) |

## 6. Sound cues for the FEEL fork

All read-only properties on the part nodes (poll them like `sound_watcher.gd` does today):

| Event | Part | Watch |
|---|---|---|
| cannon shot | cannon | `fired` false → true |
| bulb on | bulb | `lit` |
| laser / lamp on | laser, lamp | `on` |
| magnet energised | electromagnet | `powered` |
| tone playing | tone_box | `sounding()` (pitch in `pitch`, 1..8) |
| glass humming / breaking | wine_glass | `wobble` rising / `shattered` |
| fizzing / cork pop | fizz_bottle | `reacting` / `popped` |
| syringe hiss | syringe | `pressure_pct` changing |
| pendulum tick | pendulum | `swings` increments |
| gate passed / sensor lit | gate, light_sensor | `ok` |
| rope burnt | rope line | `line.burnt` (via the rope node's `line`) |
