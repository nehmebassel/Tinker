extends SceneTree
## Headless test runner.
##
##   godot --headless --fixed-fps 60 --path game -s res://tests/run_tests.gd [-- --replays=100] [-- --level=c001]
##
## --fixed-fps 60 makes every rendered frame advance exactly one 60 Hz physics tick
## regardless of wall clock, so replays run far faster than real time with the
## exact same step size the phone uses.
##
## Exit code 0 = all passed. Writes build/test-report.txt and build/determinism-hashes.txt
## (hashes are compared across machines by CI).

const LEVEL_DIRS := ["res://levels/campaign/", "res://levels/tests/"]

var replays: int = 100
var only_level: String = ""
var failures: PackedStringArray = []
var passes: int = 0
var report: PackedStringArray = []
var hashes: PackedStringArray = []
var _levels_expected: int = 0


func _initialize() -> void:
	_parse_args()
	_run_all()


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--replays="):
			replays = int(a.trim_prefix("--replays="))
		elif a.begins_with("--level="):
			only_level = a.trim_prefix("--level=")


func _run_all() -> void:
	# Let autoloads finish _ready.
	await process_frame
	_log("Tinker headless tests — Godot %s — replays=%d" % [Engine.get_version_info()["string"], replays])
	_log("physics_ticks_per_second=%d jitter_fix=%s" % [Engine.physics_ticks_per_second, str(ProjectSettings.get_setting("physics/common/physics_jitter_fix"))])
	_check("physics step is 60 Hz", Engine.physics_ticks_per_second == 60)
	_check("jitter fix is off", float(ProjectSettings.get_setting("physics/common/physics_jitter_fix")) == 0.0)

	_test_grid()
	_test_placement()
	_test_level_note()
	_test_level_intro()
	_test_registry()
	var pids := PartRegistry.player_ids()
	_check("registry: internal parts are hidden from players", not ("cannonball" in pids or "bob" in pids or "plunger" in pids or "cork" in pids) and "pulley_block" in pids)
	_test_bus_layout()
	_test_tries()
	_test_server_work()
	_test_skip_then_solve()
	_test_save_migration()
	_test_campaign_index()
	await _test_rope_snap()
	await _test_rope_drawer()
	await _test_editor_state()
	await _test_levels()
	await _test_sound_watcher()

	_check("every level produced a determinism hash", hashes.size() == _levels_expected)
	_log("")
	_log("%d passed, %d failed" % [passes, failures.size()])
	for f in failures:
		_log("FAIL: " + f)
	_write_files()
	quit(0 if failures.is_empty() else 1)


## Campaign shape (items 16, 26, 42): unique stable ids, one boss closing every world, a real-world
## note on every level, numbers 1..N with no gap, world names from the art themes.
func _test_campaign_index() -> void:
	var ids := {}
	var notes_ok := true
	var bosses_ok := true
	var numbers_ok := true
	var n := 0
	for w in Campaign.worlds():
		var lv: Array = w["levels"]
		var bosses := 0
		for e in lv:
			n += 1
			numbers_ok = numbers_ok and int(e["number"]) == n
			ids[str(e["id"])] = true
			if e.get("boss", false):
				bosses += 1
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(Campaign.path_for(int(e["number"]))))
			var note: Dictionary = d.get("note", {}) if d is Dictionary else {}
			if str(note.get("title", "")) == "" or str(note.get("text", "")) == "" or str(note.get("law", "")) == "" \
					or str(d.get("id", "")) != str(e["id"]):
				notes_ok = false
				_log("  campaign: level %d (%s) has no note or a wrong id" % [n, e["id"]])
		bosses_ok = bosses_ok and bosses == 1 and lv[-1].get("boss", false)
	_check("campaign: %d levels in %d worlds, numbered 1..N" % [n, Campaign.worlds().size()], numbers_ok and n == Campaign.level_count() and n >= 60)
	_check("campaign: every level id is unique", ids.size() == n)
	_check("campaign: every world ends with one boss level", bosses_ok)
	_check("campaign: every level has a real-world note {title, text, law}", notes_ok)
	var names_ok := Campaign.worlds().size() == 6
	for w in Campaign.worlds():
		names_ok = names_ok and str(WorldThemes.for_world(int(w["number"])).get("title", "")) == str(w["name"])
	_check("campaign: world names follow the art themes", names_ok)


## Save version 1 (keyed by the old level numbers) moves to version 2 (keyed by stable level ids).
func _test_save_migration() -> void:
	var path := "user://save_migrate_test.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": 1, "levels": {
		"1": {"solved": true, "best_parts": 1, "best_ms": 900, "solution": [{"part": "plank", "x": 18, "y": 39, "rot": 4}]},
		"6": {"solved": true, "best_parts": 2, "best_ms": 3000, "solution": []},
		"11": {"solved": true, "best_parts": 1, "best_ms": 5000, "solution": [{"part": "fan", "x": 10, "y": 38, "rot": 0}], "hint": true},
		"40": {"solved": true, "best_parts": 2, "best_ms": 8000, "solution": []}}}))
	f.close()
	var s := SaveData.load_or_new(path)
	var n1 := Campaign.number_of("c001")
	var n40 := Campaign.number_of("c040")
	var n141 := Campaign.number_of("c141")  # "Pick one" replaces old level 11
	_check("save v1->v2: kept level keeps its record under its id", s.is_solved(n1) and int(s.best(n1)["best_parts"]) == 1)
	_check("save v1->v2: kept level found at its NEW number", n40 > 0 and n40 != 40 and s.is_solved(n40))
	_check("save v1->v2: reworked level stays solved (no old score), hint kept",
		n141 > 0 and s.is_solved(n141) and s.best(n141).get("skipped", false) and s.has_hint(n141))
	_check("save v1->v2: retired level kept aside, not counted", s.retired.has("c006") and not s.levels.has("6") and not s.levels.has("c006"))
	_check("save v1->v2: board counts only kept real solves", s.board_progress()["solved"] == 2)
	var again := SaveData.load_or_new(path)
	_check("save v1->v2: written back as version 2", again.levels.has("c001") and again.retired.has("c006")
		and int(JSON.parse_string(FileAccess.get_file_as_string(path)).get("version", 0)) == 2)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## A level skipped with coins, then solved for real: the real score replaces the skip (Codex PR #9).
func _test_skip_then_solve() -> void:
	var path := "user://save_skip_test.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var s := SaveData.load_or_new(path)
	s.record_skip(5)
	_check("skip: counts as solved (unlocks the next level)", s.is_solved(5))
	_check("skip: not on the campaign board", s.board_progress()["solved"] == 0)
	_check("skip then real solve: recorded as a new best", s.record_solve(5, 2, 4200, []))
	_check("skip then real solve: skip flag gone, real score kept", not s.best(5).get("skipped", false) and int(s.best(5)["best_parts"]) == 2)
	_check("skip then real solve: on the campaign board", s.board_progress()["solved"] == 1)
	s.record_hint(6)
	s.record_skip(6)
	_check("hint bought, then skipped: hint kept", s.has_hint(6))
	s.record_solve(6, 3, 5000, [])
	_check("hint bought, then solved: hint kept", s.has_hint(6))
	s.record_hint(7)
	s.record_solve(7, 4, 5000, [])
	s.record_solve(7, 2, 4000, [])
	_check("hint kept across new bests", s.has_hint(7))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Sandbox editor: the layout is loaded as player placements, but must keep its start states (Codex PR #8):
## an unlit candle / stopped motor must stay so in TEST, and a candle goal needs an unlit candle.
func _test_editor_state() -> void:
	var sim := Simulation.new()
	root.add_child(sim)
	sim.load_level(LevelData.from_dict({"id": "t-editor", "title": "t", "goal": {"type": "candle"}, "fixed": [], "tray": [], "slots": 0, "reference_solution": []}))
	var c := Placement.new("candle", Vector2i(10, 10), 0)
	c.state = {"lit": false}
	var m := Placement.new("motor", Vector2i(20, 10), 0)
	m.state = {"on": false}
	sim.set_player_parts([c, m])
	_check("editor off: player candle ignores state (campaign rule)", sim.parts[0].lit_at_start == true)
	sim.keep_player_state = true
	sim.set_player_parts([c, m])
	_check("editor on: unlit candle stays unlit", sim.parts[0].lit_at_start == false)
	_check("editor on: stopped motor stays stopped", bool(PartFactory.state_of(sim.parts[1], "on", true)) == false)
	sim.queue_free()
	await process_frame
	var d := SandboxStore.new_draft()
	d["goal"] = {"type": "candle"}
	d["tray"] = [{"part": "candle", "count": 1}]
	d["fixed"] = [{"part": "candle", "x": 10, "y": 10, "rot": 0}]
	_check("setup: candle goal without an unlit candle is refused", SandboxStore.problem(d).contains("unlit"))
	d["fixed"] = [{"part": "candle", "x": 10, "y": 10, "rot": 0, "state": {"lit": false}}]
	_check("setup: candle goal with an unlit candle is accepted", SandboxStore.problem(d) == "")
	var many := []
	for i in SandboxStore.MAX_LAYOUT_PARTS + 1:
		many.append({"part": "ball", "x": 2 + (i % 20) * 2, "y": 2 + (i / 20) * 4, "rot": 0})
	d["fixed"] = many + [{"part": "candle", "x": 10, "y": 50, "rot": 0, "state": {"lit": false}}]
	_check("setup: more than %d layout parts is refused (server limit)" % SandboxStore.MAX_LAYOUT_PARTS, SandboxStore.problem(d).begins_with("Too many parts"))
	# Sandbox upgrade (item 31): new goals aim at the first matching layout part; old goals and old
	# shares pass through unchanged; a theme survives a round trip; every player part is offered.
	var g := SandboxStore.new_draft()
	g["fixed"] = [{"part": "laser", "x": 5, "y": 20, "rot": 0}, {"part": "light_sensor", "x": 30, "y": 20, "rot": 0}]
	g["tray"] = [{"part": "mirror", "count": 1}]
	g["goal"] = {"type": "sensor"}
	g["theme"] = 2
	var gl := SandboxStore.to_level(g)
	_check("sandbox: sensor goal becomes state ok on the sensor", gl["goal"] == {"type": "state", "key": "ok", "value": true, "index": 1})
	_check("sandbox: theme is carried into the level", int(gl.get("theme", 0)) == 2)
	_check("sandbox: sensor goal with a sensor is accepted", SandboxStore.problem(g) == "")
	var back := SandboxStore.remix_of(gl, "ABC")
	_check("sandbox: remix turns the goal back into its sandbox name", back["goal"] == {"type": "sensor"} and int(back["theme"]) == 2)
	g["fixed"] = [{"part": "laser", "x": 5, "y": 20, "rot": 0}]
	_check("sandbox: sensor goal without a sensor on the board is refused", SandboxStore.problem(g).begins_with("This goal needs"))
	var old := {"title": "Old share", "goal": {"type": "pop"}, "fixed": [{"part": "balloon", "x": 9, "y": 9, "rot": 0}],
		"tray": [{"part": "plank", "count": 1}], "slots": 1}
	var od := SandboxStore.remix_of(old, "OLD1")
	_check("sandbox: an old share keeps its goal and has no theme", od["goal"] == {"type": "pop"} and not SandboxStore.to_level(od).has("theme"))
	PartRegistry.ensure_loaded()
	var ids := PartRegistry.player_ids()
	_check("sandbox: every player part is offered, internal ones are not", ids.has("cannon") and ids.has("lens") and not ids.has("cannonball"))


## Rope drawing (item 25): a drawn path becomes ordinary rope placements. Every rope line in every
## existing level must be redrawable (same snap points tied), and a pulley block shows lift x2.
func _test_rope_drawer() -> void:
	var checked := 0
	var bad: Array = []
	for dir in ["res://levels/campaign", "res://levels/tests", "res://levels/demos"]:
		var names := Array(DirAccess.get_files_at(dir))
		names.sort()
		for fname in names:
			if not fname.ends_with(".json"):
				continue
			var path: String = dir + "/" + fname
			if FileAccess.get_file_as_string(path).find("\"rope\"") < 0:
				continue
			var level := LevelData.load_from_file(path)
			var sim := Simulation.new()
			root.add_child(sim)
			sim.load_level(level)
			sim.set_player_parts(level.reference_solution)
			var board: Array = []
			for p in sim.parts:
				if p.get_meta("part_id") != "rope":
					board.append(p)
			for rl in sim.rope_lines:
				var plan := RopeDrawer.plan_stops(board, RopeDrawer.stops_of_line(rl), 30)
				checked += 1
				var ok: bool = plan["ok"] and plan["placements"].size() == rl.chain.size() - 1
				if ok:
					# The planned placements tie exactly the line's consecutive snap points.
					var stops := RopeDrawer.stops_of_line(rl)
					for k in plan["placements"].size():
						var pl: Placement = plan["placements"][k]
						var res: Dictionary = load("res://scripts/parts/rope.gd").resolve(board, pl.cell, pl.rot, 30)
						var pair := [res["a"].get("node"), res["b"].get("node")]
						if not (stops[k]["node"] in pair and stops[k + 1]["node"] in pair):
							ok = false
				if not ok:
					bad.append(fname)
			sim.free()
	_log("rope drawer: %d rope lines checked, %d not redrawable %s" % [checked, bad.size(), str(bad)])
	_check("rope drawer: every rope line in every level can be drawn (%d lines)" % checked, checked > 0 and bad.is_empty())
	var lv := LevelData.load_from_file("res://levels/tests/t_block_lift.json")
	var s2 := Simulation.new()
	root.add_child(s2)
	s2.load_level(lv)
	var ma := 0.0
	for rl in s2.rope_lines:
		ma = maxf(ma, RopeDrawer.advantage(RopeDrawer.stops_of_line(rl)))
	_check("rope drawer: a pulley block shows lift about x2 (%.2f)" % ma, ma > 1.9 and ma <= 2.0)
	s2.free()
	await process_frame


## Rope snap points + auto-aim (the editor and the simulation share these helpers).
func _test_rope_snap() -> void:
	var Rope: GDScript = load("res://scripts/parts/rope.gd")
	var level := Campaign.load_level(Campaign.number_of("c007"))  # Wrecking ball, by its stable id
	var sim := Simulation.new()
	root.add_child(sim)
	sim.load_level(level)
	sim.set_player_parts([Placement.new("pulley", Vector2i(22, 16), 0)])
	var near := Grid.cell_to_world(Vector2i(13, 29)) + Vector2(5, -3)
	var a: Dictionary = Rope.snap_a(sim.parts, near, 3.0 * Grid.CELL)
	_check("rope: end snaps to the ball's snap point", not a.is_empty() and a["node"].get_meta("part_id") == "ball")
	var r: int = Rope.best_rot(sim.parts, Vector2i(12, 30), 0, 30)
	var res: Dictionary = Rope.resolve(sim.parts, Vector2i(12, 30), r, 30)
	_check("rope: auto-aim finds the pulley (rot %d)" % r, r >= 0 and not res["b"].is_empty() and res["b"]["node"].get_meta("part_id") == "pulley")
	sim.set_player_parts([Placement.new("pulley", Vector2i(22, 16), 0), Placement.new("rope", Vector2i(12, 30), r)])
	sim.start()
	var o: Dictionary = await sim.finished
	await process_frame
	_check("rope: the auto-aimed rope solves Wrecking ball", o["result"] == "goal")
	var lv2 := LevelData.load_from_file("res://levels/tests/t_rope_pulley_buckets.json")
	sim.load_level(lv2)
	var line_ok := false
	for rl in sim.rope_lines:
		if rl.chain.size() == 3 and rl.chain[1].get_meta("part_id") == "pulley":
			line_ok = rl.chain[0].get_meta("part_id") == "bucket" and rl.chain[2].get_meta("part_id") == "bucket"
	_check("rope: a pulley beats a nearer ball as the target (bucket-pulley-bucket line)", line_ok)
	var bucket_off := Vector2.ZERO
	for rl in sim.rope_lines:
		bucket_off = rl.offs[0]
	_check("rope: bucket is tied at its handle, not its centre", bucket_off.y < -100.0)
	sim.free()


func _test_tries() -> void:
	var path := "user://tries_test.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var t := Tries.load_or_new(path)
	t.follow_app = false
	t.set_pool_rules({"start": 3, "wait_hours": 6, "bonus_per_pass": 3, "max_pool": 10, "free_test_runs": false, "free_test_runs_per_level": 2})
	var t0 := 1_800_000_000
	_check("tries: full at start", t.left(t0) == 3 and t.seconds_to_refill(t0) == 0)
	t.use(t0)
	_check("tries: a run costs one", t.left(t0 + 10) == 2)
	t.use(t0 + 3600)
	t.use(t0 + 7200)
	_check("tries: none left after three", t.left(t0 + 7300) == 0)
	_check("tries: the wait counts from when the pool ran out", t.seconds_to_refill(t0 + 7300) == 6 * 3600 - 100)
	_check("tries: still none 1 s before the wait ends", t.left(t0 + 7200 + 6 * 3600 - 1) == 0)
	_check("tries: refilled to the start when the wait ends", t.left(t0 + 7200 + 6 * 3600) == 3)
	var t2 := Tries.load_or_new(path)
	t2.follow_app = false
	_check("tries: state persists", t2.limit == 3 and t2.left(t0 + 9 * 3600) == 3 and t2.max_pool == 10)
	t2.refill()
	_check("tries: passing a level adds bonus_per_pass", t2.left(t0 + 9 * 3600) == 6 and t2.limit == 6)
	t2.refill()
	t2.refill()
	_check("tries: the pool stops at max_pool", t2.left(t0 + 9 * 3600) == 10)
	t2.add(5, t0 + 9 * 3600)
	_check("tries: bought tries stop at max_pool too", t2.left(t0 + 9 * 3600) == 10)
	_check("tries: free test runs are off by default", t2.free_test_left("1") == 0 and not t2.use_free_test("1"))
	t2.set_pool_rules({"free_test_runs": true})
	_check("tries: free test runs per level when switched on", t2.free_test_left("1") == 2)
	t2.use_free_test("1")
	t2.use_free_test("1")
	_check("tries: free test runs run out per level and spare the pool", t2.free_test_left("1") == 0 and not t2.use_free_test("1") and t2.free_test_left("2") == 2 and t2.left(t0 + 9 * 3600) == 10)
	var t5 := Tries.load_or_new("user://tries_test_raise.json")
	t5.follow_app = false
	t5.set_pool_rules({"start": 3, "wait_hours": 6, "max_pool": 30})
	t5.reset()
	t5.use(t0)
	t5.use(t0)
	t5.use(t0)
	_check("tries: empty and waiting before the console change", t5.left(t0) == 0 and t5.seconds_to_refill(t0) > 0)
	t5.set_pool_rules({"start": 10, "wait_hours": 1, "max_pool": 30})
	_check("tries: raising the start in the console tops everyone up at once", t5.left(t0) == 10 and t5.seconds_to_refill(t0) == 0)
	t5.use(t0)
	t5.set_pool_rules({"start": 10, "wait_hours": 1, "max_pool": 30})
	_check("tries: the same rules again change nothing", t5.left(t0) == 9)
	t5.set_pool_rules({"start": 5, "wait_hours": 1, "max_pool": 30})
	_check("tries: lowering the start takes no tries away", t5.left(t0) == 9)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://tries_test_raise.json"))
	var t6 := Tries.load_or_new("user://tries_test_levels.json")
	t6.follow_app = false
	t6.set_pool_rules({"start": 5, "wait_hours": 1, "max_pool": 30})
	t6.reset()
	for i in 5:
		t6.use(t0)
	_check("attempts: empty and waiting after five runs", t6.left(t0) == 0 and t6.refill_at() == t0 + 3600)
	_check("attempts: a new level gives full attempts at once", t6.enter_level("c3", true) and t6.left(t0) == 5 and t6.refill_at() == 0)
	t6.use(t0)
	_check("attempts: reopening the same level gives nothing", not t6.enter_level("c3", true) and t6.left(t0) == 4)
	_check("attempts: the console switch off gives nothing on a new level", not t6.enter_level("c4", false) and t6.left(t0) == 4)
	t6.add_granted(50)
	_check("attempts: granted attempts go past the usual cap", t6.left(t0) == 54)
	_check("attempts: runs are counted per level", t6.count_run("c5") == 1 and t6.count_run("c5") == 2 and t6.runs_on("c5") == 2 and t6.runs_on("c6") == 0)
	t6.forget_runs("c5")
	_check("attempts: runs are forgotten once solved", t6.runs_on("c5") == 0)
	var t7 := Tries.load_or_new("user://tries_test_levels.json")
	t7.follow_app = false
	_check("attempts: levels started and grants persist", t7.left(t0) == 54 and "c3" in t7.levels_started)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://tries_test_levels.json"))
	var lvj := {"reference_solution": [{}, {}], "stars": {"time_s": 30}}
	var cj := Stars.criteria_json(lvj, 2, 25000, 1, {"star_time_s": 60, "star_attempts": 1})
	_check("stars: parts, time and first attempt give three", int(cj["stars"]) == 3 and cj["parts_star"] and cj["time_star"] and cj["attempts_star"])
	cj = Stars.criteria_json(lvj, 3, 31000, 2, {"star_time_s": 60, "star_attempts": 1})
	_check("stars: none of the three still gives one for solving", int(cj["stars"]) == 1 and not cj["parts_star"] and not cj["time_star"] and not cj["attempts_star"])
	cj = Stars.criteria_json({"reference_solution": [{}]}, 1, 59000, 3, {"star_time_s": 60, "star_attempts": 3})
	_check("stars: console time and attempts when the level sets none", int(cj["stars"]) == 3 and int(cj["time_s"]) == 60)
	t2.set_pool_rules({"enabled": false})
	t2.use(t0 + 9 * 3600)
	_check("tries: switched off, a run costs nothing", t2.left(t0 + 9 * 3600) == 10)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"limit": 3, "used": 3, "window_start": t0, "window_hours": 6.0}))
	f = null
	var t3 := Tries.load_or_new(path)
	t3.follow_app = false
	_check("tries: an old empty window save keeps its wait", t3.left(t0 + 100) == 0 and t3.seconds_to_refill(t0 + 100) == 6 * 3600 - 100)
	f = FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"limit": 3, "used": 1, "window_start": t0, "window_hours": 6.0}))
	f = null
	var t4 := Tries.load_or_new(path)
	t4.follow_app = false
	_check("tries: an old save keeps the tries it had left", t4.left(t0 + 100) == 2)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Client side of the server work (items 32, 35, 37, 38, 43): rules that must match the server.
func _test_server_work() -> void:
	# Stars: the same rule as server/src/campaign.js starsFor.
	var lv := {"reference_solution": [{}, {}, {}]}
	_check("stars: at the reference count = 3", Stars.for_level_json(lv, 3, 1) == 3)
	_check("stars: one over = 2 with slack 1", Stars.for_level_json(lv, 4, 1) == 2)
	_check("stars: more = 1", Stars.for_level_json(lv, 5, 1) == 1)
	_check("stars: level thresholds win", Stars.for_level_json({"stars": {"three": 2.0, "two": 6.0}, "reference_solution": [{}]}, 6, 1) == 2)
	_check("words: 1 level, 2 levels, 0 stars", Words.count(1, "level") == "1 level" and Words.count(2, "level") == "2 levels" and Words.count(0, "star") == "0 stars")
	_check("stars: a real campaign level gives 3 for its reference", Stars.for_level(1, Campaign.load_level(1).reference_solution.size()) == 3)
	# Board size and header text.
	# Loaded at run time: board_view.gd uses the App autoload, which a test script can't name at compile time.
	var bv: GDScript = load("res://scripts/ui/board_view.gd")
	_check("board: header shows the console's size", bv.status_text(100, 100) == "Top 100" and bv.status_text(50, 50) == "Top 50")
	_check("board: fewer rows count players", bv.status_text(7, 100) == "7 players" and bv.status_text(1, 100) == "1 player")
	var eco := Economy.new()
	_check("economy: board size defaults to 100", eco.board_size() == 100)
	eco.set_config({"server": {"board_size": 25}, "social": {"friends": true}, "products": [{"id": "a", "kind": "skin"}, {"id": "b", "kind": "coins"}]})
	_check("economy: board size and switches from the console", eco.board_size() == 25 and eco.social_on("friends") and not eco.social_on("share_facebook"))
	_check("economy: products by kind", eco.products_of("skin").size() == 1 and eco.products_of("skin")[0]["id"] == "a")
	# The API address the console may set (item 35): https only.
	_check("api: an https address is accepted", Api.clean_base("https://api.example.org/") == "https://api.example.org")
	_check("api: http and junk are ignored", Api.clean_base("http://x.org") == "" and Api.clean_base("https://a b") == "" and Api.clean_base("javascript:alert(1)") == "")
	var sp := "user://settings_sw_test.json"
	var ap := "user://api_base_sw_test.json"
	for f in [sp, ap]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	var st := Settings.load_or_new(sp)
	st.server_url = "https://built-in.example"
	var fa := FileAccess.open(ap, FileAccess.WRITE)
	fa.store_string(JSON.stringify({"api_base_url": "https://vm.example/"}))
	fa = null
	var api := Api.new(st, ap)
	_check("api: a stored console address is used", api.remote_base == "https://vm.example" and (api.base_url() == "https://vm.example" or OS.has_feature("web")))
	st._saved_url = true
	_check("api: an address typed in Settings still wins", api.base_url() == "https://built-in.example")
	api.free()
	for f in [sp, ap]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	# Saved server address (0.4.0): only a typed address is stored; a retired built-in one is ignored.
	var rp := "user://settings_url_test.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(rp))
	var fr := FileAccess.open(rp, FileAccess.WRITE)
	fr.store_string(JSON.stringify({"server_url": "https://tinker-api-1053857179342.europe-west1.run.app", "device_id": "abcdefghijklmnopqrstuvwx"}))
	fr = null
	var s1 := Settings.load_or_new(rp)
	_check("settings: a retired built-in address saved by an old build is not treated as typed", not s1._saved_url and (s1.server_url == s1.default_url or OS.has_feature("web")))
	_check("settings: the built-in address is tinker.otono.my", s1.default_url == "https://tinker.otono.my")
	s1.save()
	var s2 := Settings.load_or_new(rp)
	_check("settings: the built-in address is not written as typed", not s2._saved_url)
	s2.set_typed_url(" https://test.example/ ")
	s2.save()
	var s3 := Settings.load_or_new(rp)
	_check("settings: a typed address is kept", s3._saved_url and s3.server_url == "https://test.example/")
	s3.set_typed_url("")
	_check("settings: an empty field goes back to the built-in address", not s3._saved_url and s3.server_url == s3.default_url)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(rp))
	# Touch: fingers the browser no longer has are forgotten (stuck finger = every touch became a pinch).
	_check("touch: a lifted finger the screen missed is forgotten", TouchGuard.stale({7: Vector2.ZERO, 9: Vector2.ONE}, 9, [9]) == [7])
	_check("touch: a real second finger is kept", TouchGuard.stale({7: Vector2.ZERO, 9: Vector2.ONE}, 9, [7, 9]).is_empty())
	_check("touch: nothing is dropped when the browser list is unknown", TouchGuard.stale({7: Vector2.ZERO}, 9, null).is_empty())
	_check("touch: nothing is dropped when the browser numbers differ from Godot's", TouchGuard.stale({0: Vector2.ZERO}, 1, [42]).is_empty())
	# Game date: no console offset = the UTC date.
	_check("daily: the game date is the UTC date without an offset", DailyStore.today_utc() == Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system())) or DailyStore.day_offset_s() != 0)


## The web build only routes buses that exist at startup (see audio.gd): they must come from the layout.
func _test_bus_layout() -> void:
	var layout: Resource = load("res://default_bus_layout.tres")
	_check("default_bus_layout.tres exists", layout is AudioBusLayout)
	for bus in ["Music", "SFX"]:
		_check("bus '%s' declared in default_bus_layout.tres" % bus, layout != null and ("&\"%s\"" % bus) in FileAccess.get_file_as_string("res://default_bus_layout.tres"))
		_check("bus '%s' exists at startup" % bus, AudioServer.get_bus_index(bus) >= 0)


# ---------------------------------------------------------------- sound must never change a replay

## Runs levels with and without a SoundWatcher: the outcome hash must be identical (the watcher only
## reads), and the events each level is built around must make their sound.
const SOUND_CASES := {
	"t_spring_ball": ["spring"],
	"t_balloon_candle_pop": ["pop"],
	"t_conveyor_ball": ["basket"],
	"t_candle_lights_candle": ["candle"],
	"t_rope_pulley_buckets": ["pulley"],
	"t_mouse_cheese": ["mouse"],
	# Physics parts (docs/PHYSICS_HOOKS.md section 6)
	"t_cannon_basket": ["cannon"],
	"t_circuit_bulb": ["zap"],
	"t_tone_shatter": ["glass_ring", "glass_shatter"],
	"t_fizz_cork": ["fizz", "cork_pop"],
	"t_pendulum_knock": ["pendulum_tick"],
	"t_laser_sensor": ["zap"],
	"t_lens_rope": ["sizzle"],
	"t_gears_ratio": ["gear_click"],
	"t_gate_free_fall": ["chain_hit"],
	"t_syringe_boyle": ["pressure_hiss"],
	"t_electromagnet_pull": ["zap"],
}


func _test_sound_watcher() -> void:
	var app: Node = root.get_node_or_null("App")
	if app == null:
		_check("sound watcher: App autoload present", false)
		return
	for id in SOUND_CASES:
		var level := LevelData.load_from_file("res://levels/tests/%s.json" % id)
		var sim := Simulation.new()
		root.add_child(sim)
		sim.load_level(level)
		sim.set_player_parts(level.reference_solution)
		sim.start()
		var plain: Dictionary = await sim.finished
		await process_frame
		var w := SoundWatcher.new()
		w.watch(sim)
		root.add_child(w)
		app.audio.history.clear()
		sim.start()
		var heard: Dictionary = await sim.finished
		await process_frame
		_check("sound: %s replay identical with the watcher" % id, heard["hash"] == plain["hash"])
		for snd in SOUND_CASES[id]:
			_check("sound: %s plays '%s'" % [id, snd], snd in app.audio.history)
		w.free()
		sim.free()
	app.audio.stop_loops()
	# Leaving mid-run must silence the machine loops (the watcher is freed with the level).
	var lv := LevelData.load_from_file("res://levels/tests/t_fan_balloon.json")
	var s2 := Simulation.new()
	root.add_child(s2)
	s2.load_level(lv)
	var w2 := SoundWatcher.new()
	w2.watch(s2)
	root.add_child(w2)
	s2.start()
	for i in 10:
		await physics_frame
	var loop_on: bool = app.audio._loops["fan"].playing
	w2.queue_free()
	s2.queue_free()
	await process_frame
	_check("sound: fan loop plays while a fan runs", loop_on)
	_check("sound: loops stop when the level is left mid-run", not app.audio._loops["fan"].playing)


# ---------------------------------------------------------------- unit tests

func _test_grid() -> void:
	_check("cell_to_world(1,2)", Grid.cell_to_world(Vector2i(1, 2)) == Vector2(24, 48))
	_check("world_to_cell rounds", Grid.world_to_cell(Vector2(35, 13)) == Vector2i(1, 1))
	_check("snap roundtrip", Grid.world_to_cell(Grid.cell_to_world(Vector2i(17, 33))) == Vector2i(17, 33))
	_check("rotation wraps", Grid.wrap_steps(25) == 1 and Grid.wrap_steps(-1) == 23)
	_check("steps<->radians", Grid.radians_to_steps(Grid.steps_to_radians(7)) == 7)
	_check("15 deg step", is_equal_approx(Grid.steps_to_radians(6), PI / 2.0))


func _test_level_note() -> void:
	var base := {"id": "n", "goal": {"type": "basket"}}
	_check("level note: optional", LevelData.validate(base) == "" and LevelData.from_dict(base).note.is_empty())
	var d := base.duplicate(true)
	d["note"] = {"title": "Gravity", "text": "Things fall.", "law": "Gravity"}
	_check("level note: parsed", LevelData.validate(d) == "" and LevelData.from_dict(d).note["law"] == "Gravity")
	d["note"] = {"title": "Gravity"}
	_check("level note: text required", LevelData.validate(d) != "")
	d["note"] = {"title": "Gravity", "text": "x", "law": 3}
	_check("level note: law must be text", LevelData.validate(d) != "")


## Level start card (Bassel 2026-12-21): every campaign level has a goal sentence and an explanation,
## the goal's part is marked, and the science levels read as he asked (speed gate, carts).
func _test_level_intro() -> void:
	PartRegistry.ensure_loaded()
	var bad: Array[String] = []
	for f in DirAccess.get_files_at("res://levels/campaign"):
		if not f.ends_with(".json") or f == "index.json":
			continue
		var l := LevelData.load_from_file("res://levels/campaign/" + f)
		var g := LevelIntro.goal_sentence(l)
		if g == "" or g == "Reach the goal." or g.contains("  ") or l.hint == "":
			bad.append("%s %s" % [f, g])
	_check("intro: every campaign level has a goal sentence and an explanation %s" % str(bad), bad.is_empty())
	var free_fall := LevelData.load_from_file("res://levels/campaign/005.json")
	_check("intro: Free fall asks for a fast ball through the speed gate", LevelIntro.goal_sentence(free_fall).contains("speed gate"))
	var carts := LevelData.load_from_file("res://levels/campaign/007.json")
	_check("intro: the carts level says which way and how far", LevelIntro.goal_sentence(carts) == "Move the cart 3 squares to the left.")
	_check("intro: the goal's part is marked (cart)", LevelIntro.goal_parts(carts).has(5))
	_check("intro: the tray is listed by name", LevelIntro._part_list(carts) == "You get: 1 push spring.")


func _test_placement() -> void:
	var p := Placement.new("plank", Vector2i(10, 20), 27)
	_check("placement wraps rot", p.rot == 3)
	var d := p.to_dict()
	var p2 := Placement.from_dict(d)
	_check("placement roundtrip", p.equals(p2))
	_check("rejects float cell", not Placement.is_valid_dict({"part": "plank", "x": 1.5, "y": 2, "rot": 0}))
	_check("rejects rot out of range", not Placement.is_valid_dict({"part": "plank", "x": 1, "y": 2, "rot": 24}))
	_check("rejects off-stage", not Placement.is_valid_dict({"part": "plank", "x": 999, "y": 2, "rot": 0}))
	_check("accepts json ints as floats", Placement.is_valid_dict({"part": "plank", "x": 1.0, "y": 2.0, "rot": 3.0}))


func _test_registry() -> void:
	PartRegistry.ensure_loaded()
	_check("registry has no load errors: " + ", ".join(PartRegistry.load_errors), PartRegistry.load_errors.is_empty())
	for id in ["ball", "plank", "basket"]:
		_check("registry has " + id, PartRegistry.has(id))
	_check("validate catches missing shape", PartRegistry.validate({"id": "x", "name": "x", "body": "rigid", "script": "res://scripts/parts/ball.gd", "color": "#fff"}) != "")


# ---------------------------------------------------------------- determinism

func _test_levels() -> void:
	var files := _list_levels()
	_check("found campaign levels", files.size() > 0)
	for path in files:
		var level := LevelData.load_from_file(path)
		if level == null:
			_check("load " + path, false)
			continue
		if only_level != "" and level.id != only_level:
			continue
		_levels_expected += 1
		_check("%s: reference solution fits tray/slots" % level.id, level.solution_fits(level.reference_solution))
		if level.reference_solution.is_empty() and level.slots > 0:
			_check("%s has a reference solution" % level.id, false)
			continue
		await _replay_level(level)


func _replay_level(level: LevelData) -> void:
	var sim := Simulation.new()
	root.add_child(sim)
	sim.load_level(level)
	sim.set_player_parts(level.reference_solution)
	var first_hash := ""
	var first_text := ""
	var identical := true
	var result := ""
	var ticks := 0
	for i in range(replays):
		sim.start()
		var o: Dictionary = await sim.finished
		await process_frame
		if i == 0:
			first_hash = o["hash"]
			first_text = sim.state_text()
			result = o["result"]
			ticks = o["ticks"]
		elif o["hash"] != first_hash:
			identical = false
			_log("  replay %d differs from replay 0:\n--- first\n%s\n--- this\n%s" % [i, first_text, sim.state_text()])
			break
	# A campaign level must not be solved by doing nothing.
	if level.slots > 0 and level.expect == "goal":
		sim.set_player_parts([])
		sim.start()
		var empty: Dictionary = await sim.finished
		await process_frame
		_check("%s: not solved with an empty tray (got %s)" % [level.id, empty["result"]], empty["result"] != "goal")
	root.remove_child(sim)
	sim.free()
	_log("%s: result=%s ticks=%d (%.2fs) hash=%s" % [level.id, result, ticks, ticks / 60.0, first_hash])
	if result != level.expect:
		_log("  final state:\n" + first_text)
	_check("%s: reference solution ends with '%s'" % [level.id, level.expect], result == level.expect)
	_check("%s: %d replays identical" % [level.id, replays], identical)
	hashes.append("%s %s %s %d" % [level.id, first_hash, result, ticks])


# ---------------------------------------------------------------- helpers

func _list_levels() -> PackedStringArray:
	var out := PackedStringArray()
	for d in LEVEL_DIRS:
		var dir := DirAccess.open(d)
		if dir == null:
			continue
		var names := PackedStringArray()
		dir.list_dir_begin()
		var f := dir.get_next()
		while f != "":
			if f.ends_with(".json") and f != "index.json":
				names.append(f)
			f = dir.get_next()
		names.sort()
		for n in names:
			out.append(d + n)
	return out


func _check(name: String, ok: bool) -> void:
	if ok:
		passes += 1
		_log("  ok   " + name)
	else:
		failures.append(name)
		_log("  FAIL " + name)


func _log(s: String) -> void:
	print(s)
	report.append(s)


func _write_files() -> void:
	DirAccess.make_dir_recursive_absolute("res://../build")
	var f := FileAccess.open("res://../build/test-report.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(report) + "\n")
	var h := FileAccess.open("res://../build/determinism-hashes.txt", FileAccess.WRITE)
	if h:
		h.store_string("\n".join(hashes) + "\n")
