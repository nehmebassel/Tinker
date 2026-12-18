extends StaticBody2D
## Cannon (item 15) — fires one cannonball along its barrel (local +x, so the angle is the
## placement's 15 degree rotation step).
##   state.charge 1..3 picks a fixed muzzle speed from the def's "speeds" (px/s).
##   state.delay  ticks after the start to fire by itself; -1 = only when triggered.
## Triggers: a switch / button plate (toggle()), or a circuit (fires when power arrives).
## The ball is an extra part created at attach time, so creation order stays fixed.

var def: Dictionary
var fill: Color = Color.WHITE
var charge: int = 2
var delay: int = 20
var fired: bool = false
var fire_tick: int = -1
var ball: Node2D = null
var running: bool = false
var powered: bool = false
var _ticks: int = 0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	charge = clampi(int(PartFactory.state_of(self, "charge", 2)), 1, 3)
	delay = int(PartFactory.state_of(self, "delay", 20))
	queue_redraw()


func on_attach(sim: Node) -> void:
	var script: Script = load("res://scripts/parts/cannonball.gd")
	var b: Node2D = script.new()
	b.position = muzzle()
	ball = sim.add_extra_part(b, "cannonball", self)


func muzzle() -> Vector2:
	return global_position + Vector2(52, 0).rotated(global_rotation)


func muzzle_speed() -> float:
	var sp: Array = def.get("speeds", [0, 650, 900, 1150])
	return float(sp[charge])


func set_running(p_running: bool) -> void:
	running = p_running
	_ticks = 0


func toggle() -> void:
	_fire()


func set_wired(_w: bool) -> void:
	pass


func set_power(on: bool, _current: int) -> void:
	if on and not powered:
		_fire()
	powered = on


func _fire() -> void:
	if fired or not running or ball == null:
		return
	fired = true
	fire_tick = _ticks
	ball.fire(Vector2(muzzle_speed(), 0).rotated(global_rotation))
	queue_redraw()


func is_busy() -> bool:
	return running and not fired and delay >= 0


func _physics_process(_delta: float) -> void:
	if not running:
		return
	_ticks += 1
	if not fired and delay >= 0 and _ticks >= delay:
		_fire()


func snapshot() -> String:
	return "%s fired=%s at=%d" % [name, fired, fire_tick]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	# Carriage stays level; the barrel is this node, so it turns with the placement.
	var up := -global_rotation
	var base := PackedVector2Array()
	for p in [Vector2(-30, 10), Vector2(30, 10), Vector2(22, 26), Vector2(-22, 26)]:
		base.append(p.rotated(up))
	draw_colored_polygon(base, Art.INK)
	Art.rect(self, Rect2(-36, -18, 66, 36), fill)
	Art.rect(self, Rect2(26, -22, 14, 44), fill.darkened(0.25), false)
	for i in 3:
		draw_line(Vector2(-24 + i * 14, -18), Vector2(-24 + i * 14, 18), fill.darkened(0.3), 3.0)
	Art.wheel(self, Vector2(0, 14).rotated(up), 16.0, 0.0, Color("8a6d4b"), 6)
	# Charge pips.
	for i in 3:
		draw_circle(Vector2(-26 + i * 9, -6), 3.0, Color("ffd166") if i < charge else Art.INK)
	if fired:
		draw_circle(Vector2(46, 0), 6.0, Color(1, 1, 1, 0.6))
