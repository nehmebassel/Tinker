class_name GearTrain
extends RefCounted
## GearTrain — meshing gears (item 39). Two gears mesh when the distance between their centres is
## the sum of their pitch radii (within MESH_TOL). A gear on a motor's cell is DRIVEN by that motor.
## Every tick the speeds are propagated from the drivers through the mesh graph, in creation order:
##   omega_b = -omega_a * r_a / r_b     (real gear ratio: teeth are proportional to the radius)
## Two drivers that disagree jam their whole train (it stops), as real gears would.

const MESH_TOL := 14.0

var gears: Array = []
var edges: Array = []  # per gear: Array of neighbour indices (ascending)
var drivers: Array = []  # per gear: motor node or null


static func build(sim: Node) -> GearTrain:
	var g := GearTrain.new()
	for p in sim.parts:
		if p.is_in_group("gear"):
			g.gears.append(p)
	if g.gears.is_empty():
		return null
	for i in g.gears.size():
		g.edges.append([])
		var gi: Node2D = g.gears[i]
		var m: Node2D = sim.part_at_cell(gi.get_meta("cell"), gi, 0, func(p): return p.get_meta("part_id") == "motor")
		g.drivers.append(m)
		if m != null:
			m.attached = gi
			# The motor sits behind its gear: whatever the gear drives (a pinned plank) must not
			# collide with the motor's hub.
			m.collision_layer = 0
			m.collision_mask = 0
	for i in g.gears.size():
		for j in range(i + 1, g.gears.size()):
			var a: Node2D = g.gears[i]
			var b: Node2D = g.gears[j]
			var d := a.global_position.distance_to(b.global_position)
			if absf(d - (a.pitch_radius + b.pitch_radius)) <= MESH_TOL:
				g.edges[i].append(j)
				g.edges[j].append(i)
	return g


func step() -> void:
	var n := gears.size()
	var omega: Array[float] = []
	var seen: Array[bool] = []
	omega.resize(n)
	seen.resize(n)
	for i in n:
		omega[i] = 0.0
		seen[i] = false
	for i in n:
		if seen[i]:
			continue
		# Collect this train (BFS from the lowest index) and solve it from its first driver.
		var comp: Array[int] = [i]
		var w: Dictionary = {i: 1.0}  # relative speed to the component root
		seen[i] = true
		var q := 0
		while q < comp.size():
			var a: int = comp[q]
			q += 1
			for b in edges[a]:
				var rel: float = -float(w[a]) * gears[a].pitch_radius / gears[b].pitch_radius
				if not seen[b]:
					seen[b] = true
					w[b] = rel
					comp.append(b)
		var root_speed := 0.0
		var have := false
		var jam := false
		for a in comp:
			var m: Node2D = drivers[a]
			if m == null or not m.on:
				continue
			var want: float = m.speed * float(m.direction) / float(w[a])
			if not have:
				root_speed = want
				have = true
			elif absf(want - root_speed) > 0.001:
				jam = true
		if jam:
			root_speed = 0.0
		for a in comp:
			omega[a] = root_speed * float(w[a])
	for i in n:
		gears[i].drive(omega[i])
