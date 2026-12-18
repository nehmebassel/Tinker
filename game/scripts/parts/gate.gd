extends Area2D
## Speed gate (items 7-11) — a light gate with a stopwatch. Times the FIRST rigid body that
## enters it (ticks since the start, so t = ticks / 60 s) and reads its speed in px/s (rounded).
##   state.min_speed: the gate is "ok" when that body was at least this fast (goal: state ok).
## Turn it 90 degrees (rot 6) to time something falling through it.

var def: Dictionary
var size: Vector2 = Vector2(24, 96)
var fill: Color = Color.WHITE
var min_speed: int = 0
var passed: bool = false
var pass_tick: int = -1
var pass_speed: int = 0
var who: String = ""
var ok: bool = false
var running: bool = false
var _ticks: int = 0


func configure(p_def: Dictionary) -> void:
	def = p_def
	size = Vector2(float(def["shape"]["w"]), float(def["shape"]["h"]))
	fill = PartFactory.color_of(def)
	monitorable = false
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	min_speed = int(PartFactory.state_of(self, "min_speed", 0))
	queue_redraw()


func set_running(p_running: bool) -> void:
	running = p_running
	_ticks = 0


func _physics_process(_delta: float) -> void:
	if not running:
		return
	_ticks += 1
	if passed:
		return
	for b in PartFactory.sorted_bodies(self):
		if b is RigidBody2D and not b.freeze:
			passed = true
			pass_tick = _ticks
			pass_speed = int(roundi(b.linear_velocity.length()))
			who = str(b.get_meta("part_id", ""))
			ok = pass_speed >= min_speed
			queue_redraw()
			return


func seconds() -> float:
	return float(pass_tick) / 60.0


func snapshot() -> String:
	return "%s passed=%s tick=%d v=%d" % [name, passed, pass_tick, pass_speed]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	var h := size.y / 2.0
	Art.rect(self, Rect2(-8, -h - 10, 16, 14), Color("4a4670"), false, 3.0)
	Art.rect(self, Rect2(-8, h - 4, 16, 14), Color("4a4670"), false, 3.0)
	var beam := fill if not passed else Color("ffd166")
	for i in 6:
		var y := -h + 6 + i * (size.y - 12) / 5.0
		draw_line(Vector2(0, y), Vector2(0, y + 8), beam, 3.0)
	# Stopwatch face, kept upright.
	var up := -global_rotation
	var c := Vector2(30, -h + 14).rotated(up)
	Art.circle(self, c, 14.0, Color("fff7e6"), false)
	var frac := 0.0 if not passed else fmod(seconds(), 1.0)
	draw_line(c, c + Vector2(0, -10).rotated(frac * TAU + up), Art.INK, 2.0)
	if passed:
		var f := ThemeDB.fallback_font
		draw_set_transform(c + Vector2(18, -8).rotated(up), up)
		draw_string(f, Vector2.ZERO, "%.2f s" % seconds(), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Art.INK)
		draw_string(f, Vector2(0, 16), "%d px/s" % pass_speed, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Art.INK)
		draw_set_transform(Vector2.ZERO, 0.0)
