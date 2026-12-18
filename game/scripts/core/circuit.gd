class_name Circuit
extends RefCounted
## Circuit — batteries, wires, switches and loads (item 21).
##
## Built by every attach pass from integer placements; solved every tick from discrete state only
## (switch toggles, button plates, timer ticks), so it adds no float drift to a replay.
##
## Parts take part through an "electric" block in their JSON:
##   {"role": "source" | "load" | "switch" | "wire", "terminals": [[x, y], [x, y]]}
## Terminals are local pixel offsets (multiples of 24, so they land on cell centres).
##   * wire   : placed like a rope: end A on the terminal at its cell, end B on the terminal it is
##              aimed at (15 degree steps). See build().
##   * terminals of different parts within JOIN_PX of each other touch (a bulb set on a battery).
##   * switch : closed when node.circuit_closed(tick) is true (switch plate, button, timer).
## A load is POWERED when, for some source, one load terminal reaches the source's + side and the
## other reaches its - side through closed switches, wires and OTHER loads (series), and the source
## is not shorted by wires and switches alone. current = how many sources power it (2 batteries in a
## loop pull an electromagnet twice as hard).
## Only WIRED elements are driven: a motor, fan or switch with no wire behaves exactly as before.

const SNAP_PX := 40.0
const JOIN_PX := 14.0
const AIM_DEG := 30
const REACH_PX := 384.0  # 16 cells
const FREE_PX := 96.0  # a wire aimed at nothing sticks out 4 cells

var elements: Array = []  # {node, role, a, b} a/b = point ids
var _n_points := 0
var _base_parent: PackedInt32Array = PackedInt32Array()  # joins that never change (wires, touching)


static func build(sim: Node) -> Circuit:
	var c := Circuit.new()
	var pts: Array[Vector2] = []
	var owner_of: Array[int] = []  # element index per point
	var wires: Array = []
	for p in sim.parts:
		var d: Dictionary = PartRegistry.get_def(str(p.get_meta("part_id"))).get("electric", {})
		if d.is_empty():
			continue
		var role := str(d.get("role", "load"))
		if role == "wire":
			wires.append(p)
			continue
		var t: Array = d.get("terminals", [[-24, 0], [24, 0]])
		var e := {"node": p, "role": role, "a": pts.size(), "b": pts.size() + 1}
		for k in 2:
			pts.append(p.to_global(Vector2(float(t[k][0]), float(t[k][1]))))
			owner_of.append(c.elements.size())
		c.elements.append(e)
	if c.elements.is_empty() and wires.is_empty():
		return null
	# Wires, in creation order. End A snaps to the nearest terminal within SNAP_PX of the wire's
	# cell. End B goes to the terminal BEST ALIGNED with the wire's facing (smallest angle, whole
	# degrees; ties: nearest, then lowest id) within AIM_DEG and REACH_PX. Earlier wires' ends are
	# terminals too, so wires can be chained into corners.
	for w in wires:
		var ei := c.elements.size()
		var a_pos: Vector2 = w.global_position
		var bd := SNAP_PX
		for i in pts.size():
			var dd: float = pts[i].distance_to(w.global_position)
			if dd < bd - 0.001:
				bd = dd
				a_pos = pts[i]
		var dir := Vector2.RIGHT.rotated(w.global_rotation)
		var b_pos: Vector2 = a_pos + dir * FREE_PX
		var best_dev := AIM_DEG + 1
		var best_d := INF
		for i in pts.size():
			var v: Vector2 = pts[i] - a_pos
			var dist := v.length()
			if dist <= JOIN_PX or dist > REACH_PX:
				continue
			var dev := int(roundi(rad_to_deg(absf(dir.angle_to(v)))))
			if dev > AIM_DEG:
				continue
			if dev < best_dev or (dev == best_dev and dist < best_d - 0.001):
				best_dev = dev
				best_d = dist
				b_pos = pts[i]
		var e := {"node": w, "role": "wire", "a": pts.size(), "b": pts.size() + 1}
		pts.append(a_pos)
		pts.append(b_pos)
		owner_of.append(ei)
		owner_of.append(ei)
		w.set_ends(a_pos, b_pos)
		c.elements.append(e)
	c._n_points = pts.size()
	c._base_parent.resize(c._n_points)
	for i in c._n_points:
		c._base_parent[i] = i
	# Points of DIFFERENT elements that coincide are one junction.
	for i in c._n_points:
		for j in range(i + 1, c._n_points):
			if owner_of[i] != owner_of[j] and pts[i].distance_to(pts[j]) <= JOIN_PX:
				_union(c._base_parent, i, j)
	# An element takes part in the circuit only when a terminal of it shares a junction with a wire
	# or a battery. So a motor, fan or switch that merely sits next to another one (every level
	# before circuits existed) keeps behaving exactly as before.
	var live := {}
	for e in c.elements:
		if e["role"] == "wire" or e["role"] == "source":
			live[_find(c._base_parent, int(e["a"]))] = true
			live[_find(c._base_parent, int(e["b"]))] = true
	for ei in c.elements.size():
		var e: Dictionary = c.elements[ei]
		var wired := false
		if e["role"] == "wire":
			wired = true
		elif e["role"] == "source":
			for k in ["a", "b"]:
				var r := _find(c._base_parent, int(e[k]))
				for i in c._n_points:
					if owner_of[i] != ei and _find(c._base_parent, i) == r:
						wired = true
		else:
			wired = live.has(_find(c._base_parent, int(e["a"]))) or live.has(_find(c._base_parent, int(e["b"])))
		e["wired"] = wired
		if e["node"].has_method("set_wired"):
			e["node"].set_wired(wired)
	return c


func solve(tick: int) -> void:
	var closed: Array[bool] = []
	for e in elements:
		match str(e["role"]):
			"wire":
				closed.append(true)
			"switch":
				closed.append(bool(e["wired"]) and e["node"].circuit_closed(tick))
			_:
				closed.append(false)
	# Short test: junctions joined by wires and closed switches only.
	var conductors := _base_parent.duplicate()
	for i in elements.size():
		if closed[i]:
			_union(conductors, int(elements[i]["a"]), int(elements[i]["b"]))
	for li in elements.size():
		var ld: Dictionary = elements[li]
		if ld["role"] != "load" or not ld["wired"]:
			continue
		var current := 0
		for si in elements.size():
			var src: Dictionary = elements[si]
			if src["role"] != "source" or not src["wired"]:
				continue
			if _find(conductors, int(src["a"])) == _find(conductors, int(src["b"])):
				continue  # shorted: no current reaches any load
			# Every other load and source conducts; this load and this source do not.
			var g := conductors.duplicate()
			for oi in elements.size():
				if oi == li or oi == si:
					continue
				var r := str(elements[oi]["role"])
				if r == "load" or r == "source":
					_union(g, int(elements[oi]["a"]), int(elements[oi]["b"]))
			var la := _find(g, int(ld["a"]))
			var lb := _find(g, int(ld["b"]))
			var sp := _find(g, int(src["a"]))
			var sn := _find(g, int(src["b"]))
			if la != lb and ((la == sp and lb == sn) or (la == sn and lb == sp)):
				current += 1
		ld["node"].set_power(current > 0, current)
	for e in elements:
		if e["role"] == "wire":
			e["node"].live = false
	# Wires glow when they sit in a loop that carries current (visual + snapshot).
	for e in elements:
		if e["role"] == "load" and e["wired"] and e["node"].get("powered") == true:
			for w in elements:
				if w["role"] == "wire":
					var r := _find(conductors, int(w["a"]))
					if r == _find(conductors, int(e["a"])) or r == _find(conductors, int(e["b"])):
						w["node"].live = true


static func _find(par: PackedInt32Array, i: int) -> int:
	while par[i] != i:
		par[i] = par[par[i]]
		i = par[i]
	return i


static func _union(par: PackedInt32Array, a: int, b: int) -> void:
	var ra := _find(par, a)
	var rb := _find(par, b)
	if ra == rb:
		return
	# Smaller id becomes the root: the result never depends on call order.
	if ra < rb:
		par[rb] = ra
	else:
		par[ra] = rb
