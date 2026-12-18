extends SceneTree
## Campaign check (level design aid, not shipped: tests/ is excluded from exports).
##
##   godot --headless --fixed-fps 60 --path game -s res://tests/check_levels.gd -- --dir=res://levels/campaign [--only=c101,c102]
##
## For every level JSON in the folder (index.json skipped): does the reference solution fit the
## tray and slots, does it reach the goal, and does the level stay unsolved with nothing placed.
## Prints one JSON line per level and a summary; exit code 1 when any level fails a check.
## run_tests.gd makes the same checks in CI; this is the quick loop while designing.


func _initialize() -> void:
	_go()


func _run(sim: Simulation, level: LevelData, placements: Array) -> Dictionary:
	sim.load_level(level)
	sim.set_player_parts(placements)
	sim.start()
	var o: Dictionary = await sim.finished
	await process_frame
	return o


func _go() -> void:
	await process_frame
	var dir := "res://levels/campaign"
	var only: Array = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--dir="):
			dir = a.trim_prefix("--dir=")
		elif a.begins_with("--only="):
			only = a.trim_prefix("--only=").split(",")
	var files: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".json") and f != "index.json":
			files.append(f)
	files.sort()
	var sim := Simulation.new()
	root.add_child(sim)
	var bad := 0
	var n := 0
	for f in files:
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir + "/" + f))
		if not (d is Dictionary):
			print(JSON.stringify({"file": f, "error": "bad json"}))
			bad += 1
			continue
		if not only.is_empty() and not only.has(str(d.get("id", ""))):
			continue
		n += 1
		var level := LevelData.from_dict(d)
		var ref: Array = []
		for p in d.get("reference_solution", []):
			ref.append(Placement.from_dict(p))
		var fits := level.solution_fits(ref)
		var empty := await _run(sim, level, [])
		var r := await _run(sim, level, ref)
		var ok: bool = fits and str(r["result"]) == "goal" and str(empty["result"]) != "goal"
		if not ok:
			bad += 1
		print(JSON.stringify({"file": f, "id": d.get("id"), "ok": ok, "fits": fits, "ref": r["result"],
			"ticks": r.get("ticks", -1), "empty": empty["result"]}))
	print("CHECKED %d levels, %d bad" % [n, bad])
	quit(1 if bad > 0 else 0)
