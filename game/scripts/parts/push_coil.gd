extends Node2D
## Push spring (item 7-11, Newton 3) — a compressed spring held shut. On the first running tick it
## lets go: the nearest free body on its left and on its right (along its own x axis, within reach)
## each get the SAME impulse, in opposite directions. With one side empty it pushes off nothing
## (a wall) and only the body that is there moves.

var def: Dictionary
var fill: Color = Color.WHITE
var impulse: float = 1600.0
var reach: float = 96.0
var fired: bool = false
var running: bool = false
var _sim: Node = null


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	impulse = float(def.get("impulse", 1600.0))
	reach = float(def.get("reach", 96.0))
	queue_redraw()


func on_attach(sim: Node) -> void:
	_sim = sim


func set_running(p_running: bool) -> void:
	running = p_running


func is_busy() -> bool:
	return running and not fired


func _side(sgn: float) -> RigidBody2D:
	var best: RigidBody2D = null
	var bd := INF
	for p in _sim.parts:
		if not (p is RigidBody2D) or p.freeze:
			continue
		var l: Vector2 = to_local(p.global_position)
		if l.x * sgn <= 0.0 or absf(l.y) > 40.0 or absf(l.x) > reach:
			continue
		if absf(l.x) < bd - 0.001:
			bd = absf(l.x)
			best = p
	return best


func _physics_process(_delta: float) -> void:
	if not running or fired or _sim == null:
		return
	fired = true
	var dir := Vector2.RIGHT.rotated(global_rotation)
	var l := _side(-1.0)
	var r := _side(1.0)
	if l != null:
		l.apply_central_impulse(-dir * impulse)
	if r != null:
		r.apply_central_impulse(dir * impulse)
	queue_redraw()


func snapshot() -> String:
	return "%s fired=%s" % [name, fired]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


## Drawing only (Bassel 2026-12-21): a big, thick coil with end plates and a red latch, so it reads as
## a loaded spring between the carts. The push itself (reach, impulse) is unchanged.
func _draw() -> void:
	var w := 34.0 if not fired else 50.0
	var amp := 20.0
	var pts := PackedVector2Array()
	var n := 8
	for i in n + 1:
		pts.append(Vector2(-w + 2.0 * w * i / n, 0.0 if i == 0 or i == n else (-amp if i % 2 == 0 else amp)))
	draw_polyline(pts, Art.INK, 11.0)
	draw_polyline(pts, fill, 6.0)
	Art.rect(self, Rect2(-w - 9, -24, 9, 48), Color("4a4670"), false, 3.0)
	Art.rect(self, Rect2(w, -24, 9, 48), Color("4a4670"), false, 3.0)
	if not fired:
		draw_line(Vector2(-w, 0), Vector2(w, 0), Color("ff5d73"), 4.0)  # the latch cord
		Art.circle(self, Vector2(0, 0), 6.0, Color("ff5d73"), false)
