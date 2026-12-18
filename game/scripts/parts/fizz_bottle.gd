extends StaticBody2D
## Fizz bottle (item 40, chemistry) — vinegar inside, a cork in the neck (the cork is an extra
## part). Drop a baking-soda tablet onto the neck and it falls in: the two react and make gas,
## the pressure climbs every tick, and at the bursting point the cork shoots out of the neck
## (local -Y) at a speed set by state.strength (1..3; fixed levels, default 2).
## state.tablet true = a tablet is already inside: the reaction starts with the run.

const BURST := 60  # ticks of fizzing to reach the bursting pressure

var def: Dictionary
var fill: Color = Color.WHITE
var cork: RigidBody2D = null
var strength: int = 2
var preloaded: bool = false
var reacting: bool = false
var fizz: int = 0
var popped: bool = false
var running: bool = false
var _mouth: Area2D


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	strength = clampi(int(PartFactory.state_of(self, "strength", 2)), 1, 3)
	preloaded = bool(PartFactory.state_of(self, "tablet", false))
	var cs := CollisionShape2D.new()
	var rs := RectangleShape2D.new()
	rs.size = Vector2(48, 72)
	cs.shape = rs
	cs.position = Vector2(0, 12)
	add_child(cs)
	var ncs := CollisionShape2D.new()
	var ns := RectangleShape2D.new()
	ns.size = Vector2(20, 24)
	ncs.shape = ns
	ncs.position = Vector2(0, -36)
	add_child(ncs)
	_mouth = Area2D.new()
	_mouth.monitorable = false
	var mcs := CollisionShape2D.new()
	var c := CircleShape2D.new()
	c.radius = 22.0
	mcs.shape = c
	mcs.position = Vector2(0, -66)
	_mouth.add_child(mcs)
	add_child(_mouth)
	queue_redraw()


func on_attach(sim: Node) -> void:
	var script: Script = load("res://scripts/parts/cork.gd")
	var k: Node2D = script.new()
	k.position = to_global(Vector2(0, -56))
	k.rotation = global_rotation
	cork = sim.add_extra_part(k, "cork", self)


func set_running(p_running: bool) -> void:
	running = p_running
	reacting = running and preloaded
	fizz = 0
	popped = false
	queue_redraw()


func is_busy() -> bool:
	return reacting and not popped


func _physics_process(_delta: float) -> void:
	if not running:
		return
	if not reacting:
		for body in PartFactory.sorted_bodies(_mouth):
			if body.get_meta("part_id", "") == "tablet" and not body.dissolved:
				body.dissolve()
				reacting = true
				break
	if reacting and not popped:
		fizz += 1
		if fizz % 6 == 0:
			queue_redraw()
		if fizz >= BURST:
			popped = true
			var speeds: Array = def.get("speeds", [0, 600, 900, 1200])
			if cork != null:
				cork.launch(Vector2(0, -float(speeds[strength])).rotated(global_rotation))
			queue_redraw()


func snapshot() -> String:
	return "%s fizz=%d popped=%s" % [name, fizz, popped]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	var body := PackedVector2Array([Vector2(-24, -14), Vector2(-10, -26), Vector2(-10, -48), Vector2(10, -48), Vector2(10, -26),
		Vector2(24, -14), Vector2(24, 48), Vector2(-24, 48)])
	Art.shadow_poly(self, body)
	draw_colored_polygon(body, Color(fill, 0.85))
	# Liquid, rising and frothy while it reacts.
	var lvl := 10.0 - minf(fizz, BURST) * 0.4
	draw_rect(Rect2(-20, lvl, 40, 44 - lvl), Color("f6e7a8"))
	if reacting and not popped:
		for i in 6:
			var x := -14 + (i * 23) % 28
			var y := lvl + 6 + ((fizz * 3 + i * 17) % 30)
			draw_circle(Vector2(x, y), 3.0, Color(1, 1, 1, 0.85))
	draw_polyline(body + PackedVector2Array([body[0]]), Art.INK, Art.OUTLINE_W)
	draw_line(Vector2(-16, -6), Vector2(-16, 36), Color(1, 1, 1, 0.6), 3.0)
	if popped:
		for i in 5:
			var a := -PI / 2.0 + (i - 2) * 0.35
			draw_line(Vector2(0, -50) + Vector2(cos(a), sin(a)) * 8.0, Vector2(0, -50) + Vector2(cos(a), sin(a)) * 20.0, Color("f6e7a8"), 3.0)
