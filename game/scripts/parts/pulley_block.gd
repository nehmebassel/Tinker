extends RigidBody2D
## Pulley block — a MOVING pulley. Tie a rope from a fixed point down UNDER this wheel and up over
## a fixed pulley: the block hangs in the loop of rope, both segments pull it, so it lifts with
## TWICE the pull on the free end (mechanical advantage 2) while moving half as far.
## Hang the load from its HOOK with a second rope. Rope over the wheel = through it (merged line);
## rope at the hook = an ordinary tie. All from integer cells; the line solver is in Simulation.

const RopeScript := preload("res://scripts/parts/rope.gd")

var def: Dictionary
var radius: float = 24.0
var fill: Color = Color.WHITE
var _spin := 0.0
var _rope_ref := -1.0


func configure(p_def: Dictionary) -> void:
	def = p_def
	radius = float(def["shape"]["radius"])
	fill = PartFactory.color_of(def)
	mass = float(def.get("mass", 2.0))
	lock_rotation = true  # the hook always hangs straight down
	linear_damp = float(def.get("linear_damp", 0.5))
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	can_sleep = false
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_running(running: bool) -> void:
	freeze = not running
	_rope_ref = -1.0
	_spin = 0.0


func make_dynamic() -> void:
	pass  # already a body


func snapshot() -> String:
	return "%s p=%s v=%s" % [name, PartFactory.fmt_pos(global_position), PartFactory.fmt_pos(linear_velocity)]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


## Mechanical advantage the block currently gets from its line (0 when no rope runs under it).
func advantage() -> float:
	var sim := get_parent()
	if sim == null or sim.get("rope_lines") == null:
		return 0.0
	for rl in sim.rope_lines:
		var i: int = rl.chain.find(self)
		if i > 0 and i < rl.chain.size() - 1:
			return rl.advantage_at(i)
	return 0.0


func _process(_delta: float) -> void:
	var sim := get_parent()
	if sim == null or sim.get("running") != true:
		return
	for rl in sim.rope_lines:
		var i: int = rl.chain.find(self)
		if i > 0:
			var d: float = global_position.distance_to(rl.chain[0].global_position)
			if _rope_ref < 0.0:
				_rope_ref = d
			var a := (d - _rope_ref) / radius
			if absf(a - _spin) > 0.001:
				_spin = a
				queue_redraw()
			return


func _draw() -> void:
	# Cheek plates down to the hook.
	Art.rect(self, Rect2(-7, -4, 14, radius + 18), Color("8d8aa8"))
	Art.circle(self, Vector2.ZERO, radius, fill)
	Art.wheel(self, Vector2.ZERO, radius - 6.0, _spin, fill.lightened(0.15), 4)
	draw_arc(Vector2.ZERO, radius - 3.0, 0, TAU, 32, Color(Art.INK, 0.4), 2.0)
	# Hook.
	var h := Vector2(0, radius + 12)
	draw_arc(h + Vector2(0, 6), 6.0, -PI * 0.1, PI * 1.25, 12, Art.INK, 4.0)
	draw_circle(h, 3.0, Art.INK)
	_draw_rope_wrap()
	var ma := advantage()
	if ma > 0.5:
		var f := ThemeDB.fallback_font
		var txt := "×%.1f" % ma
		draw_string(f, Vector2(radius + 6, -radius + 4), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Art.INK)


## The rope runs UNDER the wheel: from the tangent point facing one end, round the bottom, to the
## tangent point facing the other.
func _draw_rope_wrap() -> void:
	var sim := get_parent()
	if sim == null or sim.get("rope_lines") == null:
		return
	for rl in sim.rope_lines:
		var i: int = rl.chain.find(self)
		if i <= 0 or i >= rl.chain.size() - 1:
			continue
		var c := global_position
		var t1 := RopeScript.pulley_tangent(c, radius, rl.pt(i - 1), true) - c
		var t2 := RopeScript.pulley_tangent(c, radius, rl.pt(i + 1), true) - c
		var a1 := t1.angle()
		var a2 := t2.angle()
		var d := wrapf(a2 - a1, -PI, PI)
		var mid := a1 + d / 2.0
		if sin(mid) < 0.0:
			d = d - TAU if d > 0.0 else d + TAU
		var col: Color = rl.ropes[0].color if not rl.ropes.is_empty() else Color("d9a066")
		var pts := PackedVector2Array()
		for k in 17:
			pts.append(Vector2.from_angle(a1 + d * k / 16.0) * radius)
		draw_polyline(pts, Art.INK, 9.0)
		draw_polyline(pts, col, 5.0)
