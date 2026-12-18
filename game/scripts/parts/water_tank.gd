extends StaticBody2D
## Water tank (item 13, Archimedes) — an open glass tank of water. Every free body in the water
## gets a buoyant force equal to the weight of the water it displaces:
##   F_up = m g (submerged fraction) / (relative density)      (relative density from the def,
##   "density": wood 0.6 floats, steel 7.8 sinks; default 2.0)   water = 1.0)
## plus water drag. A body floats where F_up = m g, i.e. with (density) of it under water.
## Goal "float": the body rests in a tank, partly under water.

const DRAG := 3.0  # per second, scaled by the submerged fraction
const WALL := 12.0

var def: Dictionary
var fill: Color = Color.WHITE
var size: Vector2 = Vector2(240, 168)
var level: float = 0.75  # water depth as a fraction of the inner height
var running: bool = false
var _water: Area2D
var _t: int = 0  # visual ripple phase (ticks)


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	size = Vector2(float(def["shape"]["w"]), float(def["shape"]["h"]))
	level = float(PartFactory.state_of(self, "level", 0.75))
	# Walls: left, right, bottom.
	for r in [Rect2(-size.x / 2.0, -size.y / 2.0, WALL, size.y), Rect2(size.x / 2.0 - WALL, -size.y / 2.0, WALL, size.y),
			Rect2(-size.x / 2.0, size.y / 2.0 - WALL, size.x, WALL)]:
		var cs := CollisionShape2D.new()
		var rs := RectangleShape2D.new()
		rs.size = r.size
		cs.shape = rs
		cs.position = r.position + r.size / 2.0
		add_child(cs)
	_water = Area2D.new()
	_water.name = "Water"
	_water.monitorable = false
	var wcs := CollisionShape2D.new()
	var ws := RectangleShape2D.new()
	ws.size = Vector2(size.x - 2.0 * WALL, size.y - WALL)
	wcs.shape = ws
	wcs.position = Vector2(0, -WALL / 2.0)
	_water.add_child(wcs)
	add_child(_water)
	queue_redraw()


## World y of the water surface.
func surface_y() -> float:
	var inner_h := size.y - WALL
	return to_global(Vector2(0, size.y / 2.0 - WALL - inner_h * level)).y


func _inner_x() -> Vector2:
	var a := to_global(Vector2(-size.x / 2.0 + WALL, 0)).x
	var b := to_global(Vector2(size.x / 2.0 - WALL, 0)).x
	return Vector2(minf(a, b), maxf(a, b))


## Fraction (0..1) of a body below the surface, from its shape's vertical extent.
func submerged(body: Node2D) -> float:
	var xr := _inner_x()
	if body.global_position.x < xr.x or body.global_position.x > xr.y:
		return 0.0
	var half := _half_height(body)
	var top := body.global_position.y - half
	var bottom := body.global_position.y + half
	var s := surface_y()
	if bottom <= s:
		return 0.0
	if top >= s:
		return 1.0
	var h := (bottom - s) / (2.0 * half)  # 0..1 depth fraction
	if body.get("radius") != null:
		# Circle: area of the circular segment below the surface.
		var r := half
		var d := clampf(h * 2.0 * r, 0.0, 2.0 * r)
		var seg := r * r * acos((r - d) / r) - (r - d) * sqrt(maxf(0.0, 2.0 * r * d - d * d))
		return clampf(seg / (PI * r * r), 0.0, 1.0)
	return clampf(h, 0.0, 1.0)


static func _half_height(body: Node2D) -> float:
	if body.get("radius") != null:
		return float(body.radius)
	var d := PartRegistry.get_def(str(body.get_meta("part_id")))
	var sh: Dictionary = d.get("shape", {})
	if sh.has("h"):
		var w := float(sh.get("w", 0)) / 2.0
		var hh := float(sh["h"]) / 2.0
		var r := absf(body.global_rotation)
		return absf(hh * cos(r)) + absf(w * sin(r))
	return 12.0


func is_floating(body: Node2D) -> bool:
	if not (body is RigidBody2D) or body.freeze:
		return false
	var f := submerged(body)
	return f > 0.05 and f < 0.95 and body.linear_velocity.length() < 20.0


func set_running(p_running: bool) -> void:
	running = p_running
	_t = 0


func _physics_process(_delta: float) -> void:
	if not running:
		return
	_t += 1
	if _t % 4 == 0:
		queue_redraw()
	var g := float(ProjectSettings.get_setting("physics/2d/default_gravity", 980.0))
	for body in PartFactory.sorted_bodies(_water):
		if not (body is RigidBody2D) or body.freeze:
			continue
		var f := submerged(body)
		if f <= 0.0:
			continue
		var bdef: Dictionary = PartRegistry.get_def(str(body.get_meta("part_id")))
		var rho := float(bdef.get("density", 2.0))
		var m: float = body.mass
		var lift: float = m * g * f / rho
		body.apply_central_force(Vector2(0, -lift))
		body.apply_central_force(-body.linear_velocity * DRAG * m * f)
		body.apply_torque(-body.angular_velocity * DRAG * 0.5 * f * body.mass * 400.0)


func snapshot() -> String:
	return "%s level=%s" % [name, PartFactory.fmt_rot(level)]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	var hw := size.x / 2.0
	var hh := size.y / 2.0
	var inner_h := size.y - WALL
	var sy := hh - WALL - inner_h * level
	var pts := PackedVector2Array()
	for i in 13:
		var x := -hw + WALL + (size.x - 2.0 * WALL) * i / 12.0
		pts.append(Vector2(x, sy + 2.5 * sin(i * 1.3 + _t * 0.08)))
	pts.append(Vector2(hw - WALL, hh - WALL))
	pts.append(Vector2(-hw + WALL, hh - WALL))
	draw_colored_polygon(pts, Color(fill, 0.55))
	draw_polyline(pts.slice(0, 13), Color(1, 1, 1, 0.8), 3.0)
	var glass := Color("d7eefc")
	for r in [Rect2(-hw, -hh, WALL, size.y), Rect2(hw - WALL, -hh, WALL, size.y), Rect2(-hw, hh - WALL, size.x, WALL)]:
		Art.rect(self, r, glass, false, 3.0)
	draw_line(Vector2(-hw + 4, -hh + 10), Vector2(-hw + 4, hh - 20), Color(1, 1, 1, 0.8), 2.0)
