class_name Optics
extends RefCounted
## Optics (items 17-20) — deterministic 2D ray tracing, recomputed from scratch every tick.
##
## Light comes from parts with an `emit_rays()` method (laser: one coloured ray, lamp: a
## parallel beam of five white rays). Optical parts expose their geometry in WORLD space:
##   optic_kind() == "mirror": optic_segment() -> [a, b]          reflects (both faces)
##   optic_kind() == "lens":   optic_segment() + focal_px          thin lens, bends toward focus
##   optic_kind() == "medium": optic_polygon() + optic_n() [nR,nG,nB] glass block / prism (Snell,
##                             total internal reflection; unequal n splits white into colours)
##   optic_kind() == "sensor": optic_center() + optic_radius()     absorbs and records colours
## Rays carry a colour mask (1 red, 2 green, 4 blue; 7 = white) and an intensity (1 per ray).
##
## Heat: a point where three or more units of light cross within BURN_RADIUS heats up. Targets
## (an unlit candle's wick, a balloon, a rope) burn after BURN_TICKS of focused light. Only a
## lens (or a well-aimed set of mirrors) gathers that much light: one laser ray never burns.
##
## DETERMINISM: sources, optics and targets are visited in creation order; the trace has fixed
## caps (MAX_SEGMENTS, MAX_DEPTH); light only changes discrete state (lit, popped, burnt, hit).

const RED := 1
const GREEN := 2
const BLUE := 4
const WHITE := 7
const MAX_SEGMENTS := 256
const MAX_DEPTH := 24
const MAX_LEN := 3000.0
const EPS := 0.01
const BURN_RADIUS := 8.0
const BURN_INTENSITY := 3
const BURN_TICKS := 30

var sim: Node
var sources: Array = []
var optics: Array = []
var sensors: Array = []
var segments: Array = []  # [{a, b, mask, w}] of the latest trace, for drawing and hit tests
var heat: Dictionary = {}  # target key -> ticks of focused light
var _layer: Node2D


static func build(p_sim: Node) -> Optics:
	var o := Optics.new()
	o.sim = p_sim
	for p in p_sim.parts:
		if p.has_method("emit_rays"):
			o.sources.append(p)
		if p.has_method("optic_kind"):
			if p.optic_kind() == "sensor":
				o.sensors.append(p)
			else:
				o.optics.append(p)
	if o.sources.is_empty():
		return null
	o._layer = _BeamLayer.new()
	o._layer.optics = o
	o._layer.z_index = 4
	p_sim._links.add_child(o._layer)
	o.trace()
	return o


func is_busy() -> bool:
	for k in heat:
		if heat[k] > 0:
			return true
	return false


## One tick while running: trace, then apply the light to sensors and burnable targets.
func step() -> void:
	trace()
	for s in sensors:
		s.clear_light()
	for seg in segments:
		for s in sensors:
			if _seg_dist(s.optic_center(), seg["a"], seg["b"]) <= s.optic_radius() + 1.0:
				s.add_light(seg["mask"])
	_burn()


func trace() -> void:
	segments = []
	var queue: Array = []
	for src in sources:
		for r in src.emit_rays():
			queue.append({"o": r["o"], "d": r["d"], "mask": int(r["mask"]), "w": int(r.get("w", 1)), "in": null, "depth": 0})
	var qi := 0
	while qi < queue.size() and segments.size() < MAX_SEGMENTS:
		var ray: Dictionary = queue[qi]
		qi += 1
		if int(ray["depth"]) > MAX_DEPTH:
			continue
		if ray["in"] != null:
			_trace_inside(ray, queue)
		else:
			_trace_outside(ray, queue)
	if _layer:
		_layer.queue_redraw()


func _trace_outside(ray: Dictionary, queue: Array) -> void:
	var o: Vector2 = ray["o"]
	var d: Vector2 = ray["d"]
	var best_t := _bounds_t(o, d)
	var best: Node = null
	var best_n := Vector2.ZERO
	var best_edge := -1
	for op in optics:
		match op.optic_kind():
			"mirror", "lens":
				var sg: Array = op.optic_segment()
				var t := _ray_seg(o, d, sg[0], sg[1])
				if t > EPS and t < best_t:
					best_t = t
					best = op
					best_n = (sg[1] - sg[0]).orthogonal().normalized()
					best_edge = -1
			"medium":
				var poly: PackedVector2Array = op.optic_polygon()
				for e in poly.size():
					var a := poly[e]
					var b := poly[(e + 1) % poly.size()]
					var t := _ray_seg(o, d, a, b)
					if t > EPS and t < best_t:
						var n := _outward(poly, e)
						if d.dot(n) < 0.0:  # entering through this face
							best_t = t
							best = op
							best_n = n
							best_edge = e
	for s in sensors:
		var t := _ray_circle(o, d, s.optic_center(), s.optic_radius())
		if t > EPS and t < best_t:
			best_t = t
			best = s
	var hit := o + d * best_t
	segments.append({"a": o, "b": hit, "mask": ray["mask"], "w": ray["w"]})
	if best == null or best.optic_kind() == "sensor":
		return
	var depth := int(ray["depth"]) + 1
	match best.optic_kind():
		"mirror":
			var n := best_n if d.dot(best_n) < 0.0 else -best_n
			queue.append(_ray(hit, (d - 2.0 * d.dot(n) * n).normalized(), ray, null, depth))
		"lens":
			queue.append(_ray(hit, _lens_dir(best, hit, d), ray, null, depth))
		"medium":
			var ns: Array = best.optic_n()
			for part in _split(ray["mask"], ns):
				var n_in: float = part[1]
				var r := _refract(d, best_n, 1.0, n_in)
				if r == Vector2.ZERO:
					var n2 := best_n
					queue.append(_ray(hit, (d - 2.0 * d.dot(n2) * n2).normalized(), ray, null, depth, part[0]))
				else:
					var nr := _ray(hit, r, ray, best, depth, part[0])
					nr["n"] = n_in
					queue.append(nr)


func _trace_inside(ray: Dictionary, queue: Array) -> void:
	var m: Node = ray["in"]
	var o: Vector2 = ray["o"]
	var d: Vector2 = ray["d"]
	var poly: PackedVector2Array = m.optic_polygon()
	var best_t := MAX_LEN
	var best_n := Vector2.ZERO
	for e in poly.size():
		var t := _ray_seg(o, d, poly[e], poly[(e + 1) % poly.size()])
		if t > EPS and t < best_t:
			best_t = t
			best_n = _outward(poly, e)
	var hit := o + d * best_t
	segments.append({"a": o, "b": hit, "mask": ray["mask"], "w": ray["w"]})
	if best_n == Vector2.ZERO:
		return
	var n_in: float = float(ray.get("n", 1.5))
	var depth := int(ray["depth"]) + 1
	var r := _refract(d, -best_n, n_in, 1.0)
	if r == Vector2.ZERO:
		var nr := _ray(hit, (d - 2.0 * d.dot(best_n) * best_n).normalized(), ray, m, depth)
		nr["n"] = n_in
		queue.append(nr)  # total internal reflection
	else:
		queue.append(_ray(hit, r, ray, null, depth))


static func _ray(o: Vector2, d: Vector2, src: Dictionary, medium, depth: int, mask: int = -1) -> Dictionary:
	return {"o": o + d * EPS * 2.0, "d": d, "mask": src["mask"] if mask < 0 else mask, "w": src["w"], "in": medium, "depth": depth}


## White light splits only where the medium's indices differ per colour (a prism).
static func _split(mask: int, ns: Array) -> Array:
	var out := []
	var same: bool = ns[0] == ns[1] and ns[1] == ns[2]
	if same:
		return [[mask, float(ns[0])]]
	for k in 3:
		var bit := 1 << k
		if mask & bit:
			out.append([bit, float(ns[k])])
	return out


## Snell's law with the surface normal n pointing against d. ZERO = total internal reflection.
static func _refract(d: Vector2, n: Vector2, n1: float, n2: float) -> Vector2:
	var cos_i := -d.dot(n)
	var eta := n1 / n2
	var k := 1.0 - eta * eta * (1.0 - cos_i * cos_i)
	if k < 0.0:
		return Vector2.ZERO
	return (d * eta + n * (eta * cos_i - sqrt(k))).normalized()


## Thin lens: every ray leaves toward the point where the undeviated chief ray (through the lens
## centre, same direction) meets the focal plane on the far side.
static func _lens_dir(lens: Node, hit: Vector2, d: Vector2) -> Vector2:
	var sg: Array = lens.optic_segment()
	var c: Vector2 = (sg[0] + sg[1]) * 0.5
	var axis: Vector2 = (sg[1] - sg[0]).orthogonal().normalized()
	if d.dot(axis) < 0.0:
		axis = -axis
	var f: float = lens.focal_px
	var p := c + d * (f / maxf(d.dot(axis), 0.05))
	return (p - hit).normalized()


static func _outward(poly: PackedVector2Array, e: int) -> Vector2:
	var a := poly[e]
	var b := poly[(e + 1) % poly.size()]
	var n := (b - a).orthogonal().normalized()
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= poly.size()
	if n.dot((a + b) * 0.5 - c) < 0.0:
		n = -n
	return n


static func _ray_seg(o: Vector2, d: Vector2, a: Vector2, b: Vector2) -> float:
	var e := b - a
	var den := d.cross(e)
	if absf(den) < 1e-9:
		return INF
	var t := (a - o).cross(e) / den
	var u := (a - o).cross(d) / den
	if u < 0.0 or u > 1.0:
		return INF
	return t


static func _ray_circle(o: Vector2, d: Vector2, c: Vector2, r: float) -> float:
	var oc := o - c
	var b := oc.dot(d)
	var cc := oc.dot(oc) - r * r
	var disc := b * b - cc
	if disc < 0.0:
		return INF
	var t := -b - sqrt(disc)
	return t if t > EPS else INF


static func _bounds_t(o: Vector2, d: Vector2) -> float:
	var t := MAX_LEN
	var w := float(Grid.STAGE_PX.x)
	var h := float(Grid.STAGE_PX.y)
	if d.x > 0.0:
		t = minf(t, (w - o.x) / d.x)
	elif d.x < 0.0:
		t = minf(t, -o.x / d.x)
	if d.y > 0.0:
		t = minf(t, (h + 240.0 - o.y) / d.y)
	elif d.y < 0.0:
		t = minf(t, (-240.0 - o.y) / d.y)
	return maxf(t, 0.0)


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))


## Light units crossing near point p this tick (each segment counts once).
func intensity_at(p: Vector2) -> int:
	var total := 0
	for seg in segments:
		if _seg_dist(p, seg["a"], seg["b"]) <= BURN_RADIUS:
			total += int(seg["w"])
	return total


func _burn() -> void:
	var targets: Array = []  # [key, point, action] in creation order
	for p in sim.parts:
		match str(p.get_meta("part_id")):
			"candle":
				if not p.lit:
					targets.append(["c%d" % p.get_meta("part_index"), p.to_global(Vector2(0, -p.size.y / 2.0 - 6.0)), p])
			"balloon":
				if not p.popped:
					targets.append(["b%d" % p.get_meta("part_index"), p.global_position, p])
	for i in sim.rope_lines.size():
		var rl = sim.rope_lines[i]
		if rl.burnt:
			continue
		# A rope burns where focused light crosses it: test the focus points against its path.
		targets.append(["r%d" % i, null, rl])
	for t in targets:
		var hot := 0
		if t[1] == null:
			hot = _rope_intensity(t[2])
		else:
			hot = intensity_at(t[1])
			if str(t[0]).begins_with("b"):
				hot = maxi(hot, _circle_intensity(t[1], t[2].radius))
		var k: String = t[0]
		if hot >= BURN_INTENSITY:
			heat[k] = int(heat.get(k, 0)) + 1
			if heat[k] >= BURN_TICKS:
				heat[k] = 0
				_ignite(t[2])
		else:
			heat[k] = 0


## Focused light inside a balloon: count rays passing within its radius of the same focus.
func _circle_intensity(c: Vector2, r: float) -> int:
	var best := 0
	for seg in segments:
		if _seg_dist(c, seg["a"], seg["b"]) > r:
			continue
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(c, seg["a"], seg["b"])
		best = maxi(best, intensity_at(q))
	return best


func _rope_intensity(rl) -> int:
	var best := 0
	for i in range(rl.chain.size() - 1):
		var a: Vector2 = rl.pt(i)
		var b: Vector2 = rl.pt(i + 1)
		for seg in segments:
			var pts := Geometry2D.get_closest_points_between_segments(a, b, seg["a"], seg["b"])
			if pts[0].distance_to(pts[1]) <= 2.0:
				best = maxi(best, intensity_at(pts[0]))
	return best


static func _ignite(target) -> void:
	if target is Object and target.has_method("light"):
		target.light()
	elif target is Object and target.has_method("pop"):
		target.pop()
	else:
		target.burn()


class _BeamLayer extends Node2D:
	var optics: Optics

	func _draw() -> void:
		if optics == null:
			return
		for seg in optics.segments:
			var c := _color(int(seg["mask"]))
			draw_line(seg["a"], seg["b"], Color(c, 0.25), 9.0)
			draw_line(seg["a"], seg["b"], Color(c, 0.95), 3.0)

	static func _color(mask: int) -> Color:
		match mask:
			1:
				return Color("ff4d4d")
			2:
				return Color("3ddc6a")
			4:
				return Color("4d8dff")
			7:
				return Color("ffcf3a")
		return Color(float(mask & 1), float((mask >> 1) & 1), float((mask >> 2) & 1))
