# ART hooks for level_screen.gd

The ART fork does not edit `game/scripts/ui/level_screen.gd` (the FEEL fork owns it). These are the exact
changes that wire in the new art. Every change is visual only: nothing here touches the simulation, so
`levels/hashes.txt` does not move.

New classes (all under `game/scripts/ui/art/`):

| Class | What | API |
|---|---|---|
| `WorldBackdrop` (Node2D) | Themed, parallax scene per world, replaces the pegboard/blueprint stage | `WorldBackdrop.make(world, seed)`, `set_building(on)`, `flash(kind)` with kind `win`, `lose`, `chain`, `boom`, `start` |
| `Cast` (Control) | Hero Pip, rival Vanta Krook, crowd strip, text bubbles | `react(event)` with event `start`, `near_miss`, `chain`, `win`, `lose`, `idle`; `bottom_margin` |
| `WorldThemes` | Palettes and story lines per world | `for_world(n)`, `for_seed(s)` |
| `Toon` | Drawing kit (cel shapes, outlines) | static helpers |

## 1. Backdrop instead of the pegboard stage

Add a member next to `stage_bg`:

```gdscript
var backdrop: WorldBackdrop
```

In `_build_scene()`, keep `stage_bg` (other code calls `stage_bg.queue_redraw()`), but stop it drawing the
old stage. Replace

```gdscript
	stage_bg.draw.connect(_draw_stage)
```

with nothing (delete the line). `_draw_stage()` can then be deleted, or kept as a fallback.

In `_load_level_data()`, right after `stage_bg.queue_redraw()`, add:

```gdscript
	_make_backdrop()
```

and add this function:

```gdscript
## A themed scene per world (item 28). Daily and Sandbox get a theme chosen by their seed.
func _make_backdrop() -> void:
	if backdrop:
		backdrop.queue_free()
	var world_n := 0
	var seed_v := level_number
	if mode == "campaign" and level_number > 0:
		world_n = Campaign.world_of(level_number)
	elif not daily.is_empty():
		seed_v = int(daily.get("day", 0))
	else:
		seed_v = hash(level.title)
	backdrop = WorldBackdrop.make(world_n, seed_v)
	world.add_child(backdrop)
	world.move_child(backdrop, 0)  # behind everything; z_index is -10 as stage_bg was
	backdrop.set_building(not sim.running)
```

`Campaign.world_of(n)` exists in `scripts/core/campaign.gd`. 1 to 4 are the campaign worlds, higher numbers
cycle the themes with a turned hue, 0 means "pick by seed".

## 2. Build grid only while building, flashes on events

In `_start_run()`, after `sim.start()`:

```gdscript
	if backdrop:
		backdrop.set_building(false)
		backdrop.flash("start")
	if cast:
		cast.react("start")
```

In `_stop_run()`, after `sim.rebuild()`:

```gdscript
	if backdrop:
		backdrop.set_building(true)
	if cast:
		cast.react("idle")
```

In `_on_run_finished(outcome)`, next to `_confetti()`:

```gdscript
	if outcome["result"] == "goal":
		_confetti()
		if backdrop:
			backdrop.flash("win")
		if cast:
			cast.react("win")
	else:
		if backdrop:
			backdrop.flash("lose")
		if cast:
			cast.react("lose" if not _was_near_miss(outcome) else "near_miss")
```

`_was_near_miss()` is yours to define (FEEL fork's near-miss detection). Without it, use `cast.react("lose")`.

Optional, wherever the FEEL fork detects a chain reaction or an explosion during a run:

```gdscript
	if backdrop:
		backdrop.flash("chain")   # or "boom" for an explosion
	if cast:
		cast.react("chain")
```

## 3. The cast on the HUD

Add a member:

```gdscript
var cast: Cast
```

In `_build_scene()`, after `add_child(hud)` and before the top bar is built (so buttons stay on top of it):

```gdscript
	cast = Cast.new()
	cast.bottom_margin = TRAY_H + 20.0
	hud.add_child(cast)
```

The cast ignores touches (`mouse_filter` IGNORE), draws nothing while it is hidden, and leaves the stage
by itself a few seconds after each reaction, so it never sits on top of the machine while the player builds.

## 4. Settings

The cast has no on/off switch yet. If Bassel wants one, it belongs in settings (FEEL fork owns
`settings_screen.gd`) as a saved player setting, and the level screen sets `cast.visible` from it.

## Checking it

`tests/art_shots.gd` renders every world's backdrop and every cast pose to PNGs:

```
xvfb-run -a -s "-screen 0 1200x2100x24" godot --path game --rendering-driver opengl3 \
  --resolution 540x960 -s res://tests/art_shots.gd -- --out=/tmp/art --what=all
```
