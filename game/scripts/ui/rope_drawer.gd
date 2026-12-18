class_name RopeDrawer
extends Node2D
## Rope drawing (item 25). The player drags one path: it starts on a part's snap point, passes
## over fixed pulleys and under moving pulley blocks, and ends on another part's snap point.
## The path is turned into ordinary rope placements (part "rope", integer cell, rot in 15° steps),
## one per segment, so saved solutions, replays, hashes and the server validator are unchanged:
## the simulation merges the ropes that meet at a wheel into one line, exactly as for hand-placed
## ropes. For every segment the drawer searches the cells next to the segment's start (and then
## its end) and the 24 rotations, nearest first, and keeps the first placement whose
## Rope.resolve() ties exactly that pair of snap points. Everything is deterministic.
##
## While drawing it shows the stops it caught, each segment (green = a rope can tie it, red = it
## can't), the total length and the lift (mechanical advantage) a pulley block on the path gives.
## The host screen feeds it pointer events; see docs/PHYSICS_HOOKS.md for the snippet.

signal finished(plan: Dictionary)

const RopeScript := preload("res://scripts/parts/rope.gd")
const PICK_PX := 2.0 * 24.0  # how close the finger must pass to a snap point to catch it
const WHEELS := ["pulley", "pulley_block"]

var parts: Array = []  # the parts on the board (the host sets this; ropes are ignored)
var max_cells: int = 30
var active := false
var _path := PackedVector2Array()
var _stops: Array = []  # caught snap points [{node, off, pos}]
var _hover: Dictionary = {}  # snap point under the finger right now
var _plan: Dictionary = {}


func _init() -> void:
	z_index = 20


# ---------------------------------------------------------------- input (called by the host)

## Starts a drawing at `world_pos`. False (and nothing starts) when no snap point is near.
func begin(world_pos: Vector2) -> bool:
	var a := pick(_board(), world_pos, {})
	if a.is_empty():
		return false
	active = true
	_path = PackedVector2Array([a["pos"], world_pos])
	_stops = [a]
	_hover = {}
	_update_plan()
	return true


func drag(world_pos: Vector2) -> void:
	if not active:
		return
	_path.append(world_pos)
	var near := pick(_board(), world_pos, _stops[-1])
	_hover = {}
	if not near.is_empty():
		if near["node"].get_meta("part_id", "") in WHEELS and near["off"] == Vector2.ZERO:
			_stops.append(near)  # passing a wheel catches it
		else:
			_hover = near  # a possible end: caught only if the finger lifts here
	_update_plan()


## Ends the drawing. Returns (and emits) the plan; plan["ok"] tells whether to place it.
func finish(world_pos: Vector2) -> Dictionary:
	if not active:
		return {}
	drag(world_pos)
	if not _hover.is_empty():
		_stops.append(_hover)
	_hover = {}
	_update_plan()
	active = false
	var out := _plan
	finished.emit(out)
	_path = PackedVector2Array()
	queue_redraw()
	return out


func cancel() -> void:
	active = false
	_path = PackedVector2Array()
	_stops = []
	_hover = {}
	_plan = {}
	queue_redraw()


func _board() -> Array:
	var out := []
	for p in parts:
		if is_instance_valid(p) and p.has_meta("part_id") and p.get_meta("part_id") != "rope":
			out.append(p)
	return out


func _update_plan() -> void:
	var stops := _stops.duplicate()
	if not _hover.is_empty():
		stops.append(_hover)
	_plan = plan_stops(_board(), stops, max_cells)
	queue_redraw()


# ---------------------------------------------------------------- planning (pure, also used by tests)

## Nearest snap point to `pos` within PICK_PX, other than `last` ({} when none). Ties: part order.
static func pick(board: Array, pos: Vector2, last: Dictionary) -> Dictionary:
	var best := {}
	var bd := PICK_PX
	for a in RopeScript.anchors_of(board):
		if not last.is_empty() and a["node"] == last["node"] and a["off"] == last["off"]:
			continue
		var d: float = a["pos"].distance_to(pos)
		if d < bd - 0.001:
			bd = d
			best = a
	return best


## Rope placements for a path through `stops`. Every stop but the first and last must be a wheel.
## {"ok", "placements": [Placement], "segments": [{a, b, ok}], "length_px", "advantage", "error"}
static func plan_stops(board: Array, stops: Array, max_cells: int) -> Dictionary:
	var out := {"ok": false, "placements": [], "segments": [], "length_px": 0.0, "advantage": 1.0, "error": ""}
	if stops.size() < 2:
		out["error"] = "Drag to another part"
		return out
	for i in range(1, stops.size() - 1):
		var s: Dictionary = stops[i]
		if not (s["node"].get_meta("part_id", "") in WHEELS and s["off"] == Vector2.ZERO):
			out["error"] = "A rope can only pass over a pulley"
			return out
	var taken := {}
	var all_ok := true
	for i in range(stops.size() - 1):
		var pl := find_placement(board, stops[i], stops[i + 1], max_cells, taken)
		var ok := not pl.is_empty()
		out["segments"].append({"a": stops[i]["pos"], "b": stops[i + 1]["pos"], "ok": ok})
		out["length_px"] += stops[i]["pos"].distance_to(stops[i + 1]["pos"])
		if ok:
			taken[pl["cell"]] = true
			out["placements"].append(Placement.new("rope", pl["cell"], pl["rot"]))
		else:
			all_ok = false
	out["advantage"] = advantage(stops)
	out["ok"] = all_ok
	if not all_ok:
		out["error"] = "Too far or blocked: add a pulley on the way"
	return out


## One rope placement that ties exactly `from` and `to`, or {}. Tries the cells around `from`
## first (nearest first), then the cells around `to`; at each cell the rotation nearest the
## segment's direction first.
static func find_placement(board: Array, from: Dictionary, to: Dictionary, max_cells: int, taken: Dictionary = {}) -> Dictionary:
	for side in [[from, to], [to, from]]:
		var s: Dictionary = side[0]
		var e: Dictionary = side[1]
		var want: float = (e["pos"] - s["pos"]).angle()
		for cell in _cells_near(s["pos"]):
			if taken.has(cell):
				continue
			for r in _rots_toward(want):
				var res: Dictionary = RopeScript.resolve(board, cell, r, max_cells)
				if _same(res["a"], s) and _same(res["b"], e):
					return {"cell": cell, "rot": r}
	return {}


static func _same(x: Dictionary, y: Dictionary) -> bool:
	return not x.is_empty() and x["node"] == y["node"] and x["off"] == y["off"]


static func _cells_near(pos: Vector2) -> Array:
	var c0 := Grid.world_to_cell(pos)
	var lim := RopeScript.SNAP_A_CELLS * Grid.CELL
	var out := []
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var c := c0 + Vector2i(dx, dy)
			if not Grid.in_stage(c):
				continue
			var d := Grid.cell_to_world(c).distance_to(pos)
			if d <= lim:
				out.append([d, c.y, c.x, c])
	out.sort_custom(func(p, q): return p[0] < q[0] or (p[0] == q[0] and (p[1] < q[1] or (p[1] == q[1] and p[2] < q[2]))))
	return out.map(func(t): return t[3])


static func _rots_toward(angle: float) -> Array:
	var out := []
	for r in Grid.ROT_STEPS:
		var diff := absf(wrapf(Grid.steps_to_radians(r) - angle, -PI, PI))
		out.append([diff, r])
	out.sort_custom(func(p, q): return p[0] < q[0] or (p[0] == q[0] and p[1] < q[1]))
	return out.map(func(t): return t[1])


## Lift a load hanging from a pulley block on this path gets: |sum of the two unit pulls| at the
## block (2.0 when both segments are parallel). 1.0 when no block is on the path.
static func advantage(stops: Array) -> float:
	var best := 1.0
	for i in range(1, stops.size() - 1):
		if stops[i]["node"].get_meta("part_id", "") == "pulley_block":
			var p: Vector2 = stops[i]["pos"]
			var m: float = ((stops[i - 1]["pos"] - p).normalized() + (stops[i + 1]["pos"] - p).normalized()).length()
			best = maxf(best, m)
	return best


## The stops of an existing simulation rope line (used to check old levels can be redrawn).
static func stops_of_line(rl) -> Array:
	var out := []
	for i in rl.chain.size():
		out.append({"node": rl.chain[i], "off": rl.offs[i], "pos": rl.pt(i)})
	return out


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if not active and _plan.is_empty():
		return
	if active and _path.size() > 1:
		var local := PackedVector2Array()
		for p in _path:
			local.append(to_local(p))
		draw_polyline(local, Color(Art.INK, 0.25), 3.0)
	for seg in _plan.get("segments", []):
		var col := Color("5cb85c") if seg["ok"] else Color("e05a47")
		var a := to_local(seg["a"])
		var b := to_local(seg["b"])
		draw_line(a, b, Art.INK, 8.0)
		draw_line(a, b, col, 4.0)
	for s in _stops:
		draw_arc(to_local(s["pos"]), 14.0, 0, TAU, 24, Art.INK, 4.0)
		draw_arc(to_local(s["pos"]), 14.0, 0, TAU, 24, Color("ffcf3a"), 2.0)
	if not _hover.is_empty():
		draw_arc(to_local(_hover["pos"]), 18.0, 0, TAU, 24, Color(Art.INK, 0.6), 3.0)
	if _stops.is_empty():
		return
	var tip: Vector2 = _path[_path.size() - 1] if _path.size() > 0 else _stops[-1]["pos"]
	var txt := "%d cells" % roundi(_plan.get("length_px", 0.0) / Grid.CELL)
	var ma: float = _plan.get("advantage", 1.0)
	if ma > 1.05:
		txt += "  ·  lift ×%.1f" % ma
	if _plan.get("error", "") != "" and _stops.size() > 1:
		txt += "\n" + str(_plan["error"])
	var f := ThemeDB.fallback_font
	var at := to_local(tip) + Vector2(18, -18)
	draw_multiline_string_outline(f, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, -1, 6, Color.WHITE)
	draw_multiline_string(f, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, -1, Art.INK)
