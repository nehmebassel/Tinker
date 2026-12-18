extends StaticBody2D
## Syringe (item 12) — a barrel of trapped air and a plunger (an extra part). The plunger slides
## along the barrel (local -Y is out). See Pneumatics for Boyle's law and hose pairing.
## `pressure_pct` = P / P0 in percent (goal "at_least"); the barrel shows a gauge.

const BOTTOM := 48.0  # local y of the closed end (inside)
const TRAVEL := 88.0

var def: Dictionary
var fill: Color = Color.WHITE
var plunger: RigidBody2D = null
var hose_to: Node2D = null
var ratio: float = 1.0
var pressure_pct: int = 100
var max_pct: int = 100
var running: bool = false


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	add_to_group("syringe")
	# Barrel walls (open at the top) so the plunger head stays inside.
	for r in [Rect2(-30, -48, 6, 102), Rect2(24, -48, 6, 102), Rect2(-30, 48, 60, 8)]:
		var cs := CollisionShape2D.new()
		var rs := RectangleShape2D.new()
		rs.size = r.size
		cs.shape = rs
		cs.position = r.position + r.size / 2.0
		add_child(cs)
	queue_redraw()


func on_attach(sim: Node) -> void:
	var script: Script = load("res://scripts/parts/plunger.gd")
	var p: RigidBody2D = script.new()
	p.position = to_global(Vector2(0, -16))
	p.rotation = global_rotation
	plunger = sim.add_extra_part(p, "plunger", self)
	var j := GrooveJoint2D.new()
	j.position = to_global(Vector2(0, -16 - 42))
	j.rotation = global_rotation
	j.length = TRAVEL
	j.initial_offset = 42.0
	sim._links.add_child(j)
	j.node_a = j.get_path_to(self)
	j.node_b = j.get_path_to(plunger)
	j.disable_collision = true


## Gas column length in px, from the closed end to the plunger head.
func gas_length() -> float:
	if plunger == null:
		return 0.0
	return BOTTOM - (to_local(plunger.global_position).y + 6.0)


func set_ratio(r: float) -> void:
	ratio = r
	var pct := int(round(r * 100.0))
	if pct != pressure_pct:
		pressure_pct = pct
		max_pct = maxi(max_pct, pct)
		queue_redraw()


func push(force: float) -> void:
	if running and plunger != null and not plunger.freeze:
		plunger.apply_central_force(Vector2(0, -force).rotated(global_rotation))


func set_running(p_running: bool) -> void:
	running = p_running
	max_pct = pressure_pct


func _physics_process(_delta: float) -> void:
	if running:
		queue_redraw()


func snapshot() -> String:
	return "%s p=%d max=%d" % [name, pressure_pct, max_pct]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	# Gas: shade gets darker as it is squeezed.
	var top := BOTTOM - gas_length()
	var k := clampf((ratio - 1.0) / 3.0, 0.0, 1.0)
	draw_rect(Rect2(-24, top, 48, BOTTOM - top), Color(0.75, 0.9, 1.0, 0.35 + 0.45 * k))
	Art.rect(self, Rect2(-30, -48, 6, 102), fill, false, 3.0)
	Art.rect(self, Rect2(24, -48, 6, 102), fill, false, 3.0)
	Art.rect(self, Rect2(-30, 48, 60, 8), fill, false, 3.0)
	for i in 4:
		draw_line(Vector2(-24, -30 + i * 20), Vector2(-16, -30 + i * 20), Color(Art.INK, 0.5), 2.0)
	# Gauge
	Art.circle(self, Vector2(42, 30), 12.0, Color("ffffff"), false)
	var a := -PI * 0.75 + clampf((ratio - 0.5) / 4.0, 0.0, 1.0) * PI * 1.5
	draw_line(Vector2(42, 30), Vector2(42, 30) + Vector2(cos(a), sin(a)) * 9.0, Color("e8505b"), 2.5)
	if hose_to != null:
		var a2 := Vector2(0, 56)
		var b2 := to_local(hose_to.to_global(Vector2(0, 56)))
		var mid := (a2 + b2) / 2.0 + Vector2(0, 40)
		var pts := PackedVector2Array()
		for i in 13:
			var t := i / 12.0
			pts.append(a2.lerp(mid, t).lerp(mid.lerp(b2, t), t))
		draw_polyline(pts, Art.INK, 9.0)
		draw_polyline(pts, Color("7fc4a8"), 5.0)
