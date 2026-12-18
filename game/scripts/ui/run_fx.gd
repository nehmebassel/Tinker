class_name RunFx
extends Node2D
## RunFx — makes a running machine feel wild: sparks and dust where things hit, streaks behind fast
## parts, screen shake on big hits, a growing chain-reaction combo with rising stingers, a camera kick
## on the goal, and the crowd's reactions.
##
## OBSERVER ONLY. It listens to the SoundWatcher (which only reads part state) and reads positions and
## velocities; it never writes to a part, a body or the simulation, and it never changes time. So a
## run on a phone, its replay in the tests and the server's verification stay tick-identical.
## (A real slow motion would change the physics step, which would break replay verification, so the
## "slow-mo" moments here are a camera push-in, a flash and a pitch drop: presentation only.)
##
## Lives in the level's World (for particles and streaks in stage space). The level screen gives it the
## HUD layer for the combo label and calls react(name) for presentation events.

signal presentation(name: String)  # chain, near_miss (start/win/lose/idle come from the level screen)

const COMBO_WINDOW_S := 1.1  # events closer than this keep the chain going
const COMBO_SHOW_AT := 3  # the label appears from the third linked event
const TRAIL_SPEED := 700.0  # px/s: faster parts leave a streak
const TRAIL_POINTS := 10
const NEAR_MISS_TILES := 1.6  # a ball this close to the goal without scoring = "so close"

var screen: Node  # the LevelScreen (view shake + punch)
var hud: CanvasLayer
var sim: Simulation

var _combo := 0
var _combo_t := 0.0
var _combo_lbl: Label
var _shake := 0.0  # 0..1, decays
var _punch := 0.0  # 0..1, decays (push-in)
var _flash: ColorRect
var _trails: Dictionary = {}  # instance id -> PackedVector2Array (newest last)
var _closest := INF  # closest any free body came to the goal this run (px)
var _murmur := false
var _vel: Dictionary = {}  # body -> [linear, angular] on the last running tick (read only)
var coasting := false  # after the end: the bodies that were moving tumble on for a moment (see coast)


func setup(p_screen: Node, p_hud: CanvasLayer, p_sim: Simulation, watcher: SoundWatcher) -> void:
	screen = p_screen
	hud = p_hud
	sim = p_sim
	name = "RunFx"
	z_index = 9
	process_physics_priority = 101  # after the parts and the SoundWatcher
	watcher.hit.connect(_on_hit)
	watcher.happened.connect(_on_happened)
	_combo_lbl = Label.new()
	_combo_lbl.name = "ComboLabel"
	_combo_lbl.add_theme_font_size_override("font_size", 64)
	_combo_lbl.add_theme_color_override("font_color", Color("ffd43b"))
	_combo_lbl.add_theme_color_override("font_outline_color", Color("1f1a2e"))
	_combo_lbl.add_theme_constant_override("outline_size", 14)
	_combo_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_combo_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_combo_lbl.position = Vector2(-300, 260)
	_combo_lbl.size = Vector2(600, 90)
	_combo_lbl.pivot_offset = Vector2(300, 45)
	_combo_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_combo_lbl.visible = false
	hud.add_child(_combo_lbl)
	_flash = ColorRect.new()
	_flash.name = "Flash"
	_flash.color = Color(1, 1, 1, 0)
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(_flash)


## A new run (or a rewind): forget everything.
func reset() -> void:
	_combo = 0
	_combo_t = 0.0
	_combo_lbl.visible = false
	_trails.clear()
	_closest = INF
	_shake = 0.0
	_punch = 0.0
	end_coast()
	_vel.clear()
	_set_murmur(false)
	for c in get_children():
		c.queue_free()
	queue_redraw()
	_push_view()


func run_started() -> void:
	reset()
	_set_murmur(true)


## The run ended: closest call for the "so close" moment, murmur off.
func run_ended(result: String) -> void:
	_set_murmur(false)
	if result == "goal":
		_punch = 1.0
		_shake = maxf(_shake, 0.35)
		_flash_screen(Color(1, 1, 0.8, 0.55))
		_sfx("result_win", -2.0)
		_sfx("crowd_cheer", -3.0)
		_sfx("crowd_clap", -8.0)
	else:
		if near_miss():
			presentation.emit("near_miss")
			_sfx("near_miss", -3.0)
			_sfx("crowd_gasp", -4.0)
		_sfx("result_lose", -4.0)
		_sfx("crowd_boo", -10.0 if near_miss() else -7.0)


## After the result is decided and its hash recorded, the bodies that were moving keep tumbling with
## the speed they had (the simulation freezes them at the end). Presentation only: the outcome was
## computed before this, a replay never runs it, and STOP rebuilds the whole world from the level.
## Part logic stays off (part.running is false): it is just momentum, gravity and the ropes.
func coast() -> void:
	if coasting or _vel.is_empty():
		return
	coasting = true
	for p in _vel:
		if is_instance_valid(p):
			p.freeze = false
			p.linear_velocity = _vel[p][0]
			p.angular_velocity = _vel[p][1]


func end_coast() -> void:
	if not coasting:
		return
	coasting = false
	for p in _vel:
		if is_instance_valid(p):
			p.freeze = true


func near_miss() -> bool:
	return _closest < Grid.TILE * NEAR_MISS_TILES


func _physics_process(_delta: float) -> void:
	if coasting:
		for rl in sim.rope_lines:
			rl.enforce()
		return
	if sim == null or not sim.running:
		return
	var goal := _goal_point()
	_vel.clear()
	for p in sim.parts:
		if not is_instance_valid(p) or not (p is RigidBody2D) or p.freeze:
			continue
		_vel[p] = [p.linear_velocity, p.angular_velocity]
		var id := p.get_instance_id()
		var v: Vector2 = p.linear_velocity
		var pts: PackedVector2Array = _trails.get(id, PackedVector2Array())
		if v.length() > TRAIL_SPEED:
			pts.append(p.global_position)
			if pts.size() > TRAIL_POINTS:
				pts.remove_at(0)
		elif pts.size() > 0:
			pts.remove_at(0)
		_trails[id] = pts
		if goal != Vector2.INF and str(p.get_meta("part_id", "")) == "ball":
			_closest = minf(_closest, p.global_position.distance_to(goal))
	queue_redraw()


func _process(delta: float) -> void:
	if _combo > 0:
		_combo_t += delta
		if _combo_t > COMBO_WINDOW_S:
			_combo = 0
			var tw := create_tween()
			tw.tween_property(_combo_lbl, "modulate:a", 0.0, 0.3)
			tw.tween_callback(func() -> void: _combo_lbl.visible = false)
	var moving := _shake > 0.001 or _punch > 0.001
	_shake = maxf(0.0, _shake - delta * 2.2)
	_punch = maxf(0.0, _punch - delta * 1.4)
	if moving:
		FramePacer.busy(120)
		_push_view()


func _push_view() -> void:
	if screen == null:
		return
	var amp := 0.0
	if _shake_allowed():
		amp = _shake * _shake * 26.0
	var t := Time.get_ticks_msec() / 1000.0
	screen.view_shake = Vector2(sin(t * 63.0), cos(t * 71.0)) * amp
	screen.view_punch = 1.0 + (0.0 if _calm() else 0.06 * _ease_out(_punch))
	screen._apply_view()


static func _ease_out(x: float) -> float:
	return 1.0 - pow(1.0 - x, 3.0)


func _shake_allowed() -> bool:
	var app := get_node_or_null("/root/App")
	return app == null or (app.settings.screen_shake and not app.settings.reduced_motion)


func _calm() -> bool:
	var app := get_node_or_null("/root/App")
	return app != null and app.settings.reduced_motion


func _draw() -> void:
	for id in _trails:
		var pts: PackedVector2Array = _trails[id]
		if pts.size() < 2:
			continue
		for i in pts.size() - 1:
			var k := float(i + 1) / pts.size()
			draw_line(pts[i], pts[i + 1], Color(1, 1, 1, 0.55 * k), 6.0 + 14.0 * k, true)


# ------------------------------------------------------------------ events

func _on_hit(pos: Vector2, strength: float, metal: bool) -> void:
	_burst(pos, strength, metal)
	if strength > 0.45:
		_shake = maxf(_shake, strength * 0.8)
	if strength > 0.75:
		var app := get_node_or_null("/root/App")
		if app and app.audio:
			app.audio.buzz(14)  # a short thump in the hand on a big hit (off with Vibration in Settings)
	if strength > 0.3:
		_link(pos)


func _on_happened(kind: String, pos: Vector2) -> void:
	_burst(pos, 0.7, false, _event_color(kind))
	_shake = maxf(_shake, 0.3)
	_link(pos)


## One more linked event: grow the chain. 3+ shows "CHAIN x3", 5+ pushes the camera in.
func _link(_pos: Vector2) -> void:
	_combo += 1
	_combo_t = 0.0
	if _combo < COMBO_SHOW_AT:
		return
	_combo_lbl.text = "CHAIN x%d!" % _combo
	_combo_lbl.visible = true
	_combo_lbl.modulate.a = 1.0
	_combo_lbl.scale = Vector2(1.5, 1.5)
	_combo_lbl.rotation = deg_to_rad(randf_range(-6.0, 6.0))
	var tw := create_tween()
	tw.tween_property(_combo_lbl, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var step := clampi(_combo - COMBO_SHOW_AT + 1, 1, 3)
	_sfx("combo_%d" % step, -6.0, 1.0 + 0.04 * maxi(0, _combo - 5))
	presentation.emit("chain")
	if _combo == COMBO_SHOW_AT + 1:
		_sfx("crowd_ooh", -9.0)
	if _combo >= 5:
		_punch = maxf(_punch, 0.6)
		_flash_screen(Color(1, 1, 1, 0.18))


func _burst(pos: Vector2, strength: float, metal: bool, color: Color = Color(0, 0, 0, 0)) -> void:
	if get_child_count() > 24:  # a busy machine: keep the frame rate
		return
	var p := CPUParticles2D.new()
	p.position = pos
	p.amount = int(lerpf(6.0, 26.0, strength))
	p.one_shot = true
	p.explosiveness = 1.0
	p.lifetime = lerpf(0.35, 0.8, strength)
	p.spread = 180.0
	p.gravity = Vector2(0, 900 if metal else 300)
	p.initial_velocity_min = lerpf(120.0, 300.0, strength)
	p.initial_velocity_max = lerpf(260.0, 900.0, strength)
	p.scale_amount_min = 4.0 if metal else 8.0
	p.scale_amount_max = 9.0 if metal else 20.0
	if color.a > 0.0:
		p.color = color
	elif metal:
		p.color = Color("ffd43b")
	else:
		p.color = Color("c8a77a")
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	p.color_ramp = g
	add_child(p)
	p.emitting = true
	get_tree().create_timer(p.lifetime + 0.2).timeout.connect(p.queue_free)


static func _event_color(kind: String) -> Color:
	match kind:
		"pop": return Color("ff5d73")
		"lit", "sizzle", "cannon", "fired", "burnt": return Color("ff9f1c")
		"powered", "sensor", "gate": return Color("6ec6ff")
		"tone", "shattered": return Color("e6f7ff")
		"fizz": return Color("c4f1be")
		"catch", "caught": return Color("7bd389")
		"switch", "zap": return Color("6ec6ff")
		"launch", "bounce": return Color("b35fd1")
	return Color("ffffff")


func _flash_screen(c: Color) -> void:
	if _calm():
		c.a *= 0.3
	_flash.color = c
	var tw := create_tween()
	tw.tween_property(_flash, "color:a", 0.0, 0.35)


func _goal_point() -> Vector2:
	if sim.level == null or str(sim.level.goal.get("type", "basket")) != "basket":
		return Vector2.INF
	var baskets := sim.parts_of("basket")
	return baskets[0].global_position if baskets.size() > 0 else Vector2.INF


func _set_murmur(on: bool) -> void:
	if on == _murmur:
		return
	_murmur = on
	var app := get_node_or_null("/root/App")
	if app and app.audio:
		app.audio.set_loop("crowd_murmur", on, -22.0)


func _sfx(s: String, db: float = 0.0, pitch: float = 1.0) -> void:
	var app := get_node_or_null("/root/App")
	if app and app.audio:
		app.audio.sfx(s, db, pitch)
