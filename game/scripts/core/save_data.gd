class_name SaveData
extends RefCounted
## SaveData — campaign progress in user://save.json. Device-local, no account.
##
## {"version": 2, "levels": {"c007": {"solved": true, "best_parts": 2, "best_ms": 14230, "solution": [...]}}}
## Keyed by the level's stable id (Campaign.id_of), so a renumbered campaign keeps every record.
## The API still takes level NUMBERS (what the screens use) and maps them to ids.
## Version 1 files were keyed by the old level number; load_or_new migrates them once:
##   old number N -> id "c%03d" % N (Campaign.legacy_id). A kept level keeps its whole record; a
##   reworked level ("replaces" that id) keeps only solved/skipped/hint (its old score and solution
##   don't fit the new layout); a retired level's record moves to "retired" so nothing is lost.
## Best = fewest parts, then fastest time (the game's scoring order). The best solution is kept so a
## later "replay my best" and the server-side replay verifier (M4) have the exact integers.

const PATH := "user://save.json"
const VERSION := 2

var levels: Dictionary = {}  # level id -> Dictionary
var retired: Dictionary = {}  # records of retired levels (from a version 1 save), kept untouched
var _path: String = PATH


static func load_or_new(path: String = PATH) -> SaveData:
	var s := SaveData.new()
	s._path = path
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f:
			var j := JSON.new()
			if j.parse(f.get_as_text()) == OK and j.data is Dictionary:
				var d: Dictionary = j.data
				if d.get("levels") is Dictionary:
					s.levels = d["levels"]
				if d.get("retired") is Dictionary:
					s.retired = d["retired"]
				if int(d.get("version", 1)) < 2:
					s._migrate_v1()
					s.save()
	return s


## Version 1 -> 2: number keys become ids (see the header).
func _migrate_v1() -> void:
	var out := {}
	for k in levels:
		var key := str(k)
		var e: Dictionary = levels[k] if levels[k] is Dictionary else {}
		if not key.is_valid_int():
			out[key] = e  # already an id
			continue
		var old_id := Campaign.legacy_id(int(key))
		if Campaign.number_of(old_id) > 0:
			out[old_id] = e
			continue
		var new_id := Campaign.replaced_by(old_id)
		if new_id != "" and not out.has(new_id):
			var kept := {}
			for f in ["solved", "skipped", "hint"]:
				if e.has(f):
					kept[f] = e[f]
			if kept.get("solved", false) and not kept.get("skipped", false):
				kept["skipped"] = true  # solved in its old form: unlocks on, but no score for the new one
				kept["best_parts"] = 0
				kept["best_ms"] = 0
				kept["solution"] = []
			out[new_id] = kept
		retired[old_id] = e
	levels = out


## The key a level's record lives under: its stable id (the number itself if it is not in the campaign).
static func key_of(number: int) -> String:
	var id := Campaign.id_of(number)
	return id if id != "" else str(number)


func save() -> bool:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write save file %s" % _path)
		return false
	var d := {"version": VERSION, "levels": levels}
	if not retired.is_empty():
		d["retired"] = retired
	f.store_string(JSON.stringify(d, "  "))
	return true


func is_solved(number: int) -> bool:
	return bool(levels.get(key_of(number), {}).get("solved", false))


func solved_count() -> int:
	var n := 0
	for k in levels:
		if levels[k].get("solved", false):
			n += 1
	return n


func best(number: int) -> Dictionary:
	return levels.get(key_of(number), {})


## Records a solve. Returns true when it is a new best (fewer parts, or same parts and faster).
func record_solve(number: int, parts_used: int, elapsed_ms: int, solution: Array) -> bool:
	var key := key_of(number)
	var cur: Dictionary = levels.get(key, {})
	# A skipped level (bought with coins) has no real score: the first real solve always replaces it.
	var better: bool = not cur.get("solved", false) or cur.get("skipped", false) \
		or parts_used < int(cur.get("best_parts", 1 << 30)) \
		or (parts_used == int(cur.get("best_parts", 1 << 30)) and elapsed_ms < int(cur.get("best_ms", 1 << 30)))
	if better:
		var sol := []
		for p in solution:
			sol.append(p.to_dict() if p is Placement else p)
		levels[key] = {"solved": true, "best_parts": parts_used, "best_ms": elapsed_ms, "solution": sol}
		if cur.get("hint", false):
			levels[key]["hint"] = true  # a bought hint stays bought
	else:
		cur["solved"] = true
		levels[key] = cur
	save()
	return better


## A hint bought for this level (shown again whenever the level opens).
func record_hint(number: int) -> void:
	var key := key_of(number)
	var e: Dictionary = levels.get(key, {})
	e["hint"] = true
	levels[key] = e
	save()


func has_hint(number: int) -> bool:
	return bool(levels.get(key_of(number), {}).get("hint", false))


## Skipped with coins (economy "skip"): counts as solved so the next level unlocks; no best score.
func record_skip(number: int) -> void:
	var key := key_of(number)
	var cur: Dictionary = levels.get(key, {})
	if not cur.get("solved", false):
		levels[key] = {"solved": true, "skipped": true, "best_parts": 0, "best_ms": 0, "solution": []}
		if cur.get("hint", false):
			levels[key]["hint"] = true
		save()


## Campaign leaderboard numbers: levels solved (skips excluded) and the sum of best part counts.
func board_progress() -> Dictionary:
	var solved := 0
	var parts := 0
	for k in levels:
		var e: Dictionary = levels[k]
		if e.get("solved", false) and not e.get("skipped", false):
			solved += 1
			parts += int(e.get("best_parts", 0))
	return {"solved": solved, "parts": parts}


func reset() -> void:
	levels = {}
	retired = {}
	save()
