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


## Drawing only (Bassel 2026-12-21: "too small and unclear what they are"): two posts and a bar like a
## real light gate, a dashed beam between the posts, a large stopwatch and a speed badge that turns green
## when the gate is satisfied. The sensing area (size) is unchanged.
func _draw() -> void:
	var h := size.y / 2.0
	var post := Color("4a4670")
	var lit := passed and ok
	var beam := Color("7bd389") if lit else (Color("ff6b6b") if passed else Color("ffd166"))
	# Posts and caps, wider than the sensing strip so the gate reads as a doorway.
	Art.rect(self, Rect2(-20, -h - 14, 40, 16), post, true, 4.0)
	Art.rect(self, Rect2(-20, h - 2, 40, 16), post, true, 4.0)
	Art.rect(self, Rect2(-18, -h, 8, size.y), Color("6d68a0"), false, 3.0)
	Art.rect(self, Rect2(10, -h, 8, size.y), Color("6d68a0"), false, 3.0)
	# The beam: dashes from cap to cap.
	var n := 7
	for i in n:
		var y := -h + 4 + i * (size.y - 8) / float(n)
		draw_line(Vector2(0, y), Vector2(0, y + (size.y - 8) / float(n) * 0.6), beam, 5.0)
	# Stopwatch, kept upright, beside the gate.
	var up := -global_rotation
	var c := Vector2(44, -h + 10).rotated(up)
	Art.circle(self, c, 22.0, Color("fff7e6"))
	draw_rect(Rect2(c + Vector2(-4, -30).rotated(up), Vector2(8, 8)), Art.INK)
	var frac := 0.0 if not passed else fmod(seconds(), 1.0)
	draw_line(c, c + Vector2(0, -16).rotated(frac * TAU + up), Art.INK, 3.0)
	var f := ThemeDB.fallback_font
	draw_set_transform(c + Vector2(28, -12).rotated(up), up)
	if passed:
		draw_string(f, Vector2(0, 4), "%.2f s" % seconds(), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Art.INK)
		draw_string(f, Vector2(0, 32), "%d px/s" % pass_speed, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color("2f9e44") if ok else Color("c92a2a"))
	elif min_speed > 0:
		draw_string(f, Vector2(0, 4), "FAST!", HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Art.INK)
		draw_string(f, Vector2(0, 32), ">= %d px/s" % min_speed, HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color("5b5478"))
	draw_set_transform(Vector2.ZERO, 0.0)
