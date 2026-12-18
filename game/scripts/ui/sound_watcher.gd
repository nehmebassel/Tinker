class_name SoundWatcher
extends Node
## SoundWatcher — turns what happens in a running Simulation into sounds.
##
## READ-ONLY by design: it only reads part state (flags, counters, velocities) after each physics
## tick and never writes to a part or a body, so it cannot change a replay. Everything it uses
## already exists for the simulation's own rules (popped, lit, caught_count, _launched...).
##
## Events:   balloon popped -> pop      candle lit -> candle     basket catch -> basket
##           spring launch  -> spring   switch pressed -> switch  cat wakes / mouse caught -> cat
##           cheese eaten   -> mouse    pulley line moving -> pulley (rate-limited)
##           a body's velocity jumps (it hit something) -> impact_wood / impact_metal, louder for
##           harder hits, pitch varies by part so a busy machine does not sound like one note.
##           physics parts: cannon fired -> cannon, bulb/lamp/laser/sensor on -> zap, electromagnet
##           powered -> zap, tone box -> glass_ring at its note, wine glass hum/shatter, fizz bottle
##           fizz/cork_pop, syringe pressure -> pressure_hiss, pendulum swing -> pendulum_tick,
##           gate passed -> chain_hit, turning gear -> gear_click, rope cut by light -> sizzle.
## Loops:    fan whirr while any fan is on; motor hum while any motor or conveyor is on;
##           magnet hum while an electromagnet is powered; soft hum while a laser or lamp shines.

const IMPACT_DV := 260.0  # px/s change in one tick that counts as a hit
const IMPACT_GAP_MS := 120  # per part
const GLOBAL_GAP_MS := 45  # between any two impact sounds
const PULLEY_GAP_MS := 900
const TICK_GAP_MS := 250  # gear clicks, glass hum, syringe hiss: repeating sounds, rate-limited per part
## Tone box and wine glass dial positions 1..8 as a major scale (semitones from the base note).
const SCALE := [0, 2, 4, 5, 7, 9, 11, 12]
const METAL := ["bucket", "motor", "conveyor", "switch", "spring", "pulley"]
const PITCH := {"ball": 1.0, "plank": 0.85, "bucket": 1.0, "balloon": 1.4, "cheese": 1.25, "mouse": 1.3, "cat": 0.9}

## Observers (RunFx, the crowd, the combo counter) hear every event here too. Same READ-ONLY rule.
signal hit(pos: Vector2, strength: float, metal: bool)  # strength 0..1
signal happened(kind: String, pos: Vector2)  # pop, lit, catch, launch, switch, wake, caught, eaten, part events

const WHOOSH_SPEED := 1500.0  # px/s: a body this fast whooshes once (per part, rate-limited)
const WHOOSH_GAP_MS := 700

var sim: Simulation
var _last_whoosh: Dictionary = {}
var _prev: Dictionary = {}  # instance id -> {v, flags...}
var _last_hit: Dictionary = {}  # instance id -> msec
var _last_global := 0
var _last_pulley := 0
var _line_len: Dictionary = {}
var _last_tick: Dictionary = {}  # instance id -> msec, for the repeating sounds
var _burnt: Dictionary = {}  # rope line instance id -> already sizzled


func watch(p_sim: Simulation) -> void:
	sim = p_sim
	process_physics_priority = 100  # after the simulation and the parts have stepped


func reset() -> void:
	_prev.clear()
	_last_hit.clear()
	_line_len.clear()
	_last_whoosh.clear()
	_last_tick.clear()
	_burnt.clear()
	var a := _audio()
	if a:
		a.stop_loops()


## Leaving the level mid-run (Back, Next) frees this watcher: the fan/motor loops belong to the
## persistent App.audio, so stop them here or they would keep playing over the menus.
func _exit_tree() -> void:
	var a := _audio()
	if a:
		a.stop_loops()


func _physics_process(_delta: float) -> void:
	var a := _audio()
	if sim == null or not sim.running:
		return
	var now := Time.get_ticks_msec()
	var fan_on := false
	var motor_on := false
	var magnet_on := false
	var laser_on := false
	for p in sim.parts:
		if not is_instance_valid(p):
			continue
		var id := p.get_instance_id()
		var kind: String = p.get_meta("part_id")
		var st: Dictionary = _prev.get(id, {})
		var first := st.is_empty()
		match kind:
			"balloon":
				if _rose(st, "popped", p.popped, first):
					_ev(a, "pop", p, "pop")
			"candle":
				if _rose(st, "lit", p.lit, first):
					_ev(a, "lit", p, "candle", 2.0)
			"basket":
				var c: int = p.caught_count
				if not first and c > int(st.get("caught", 0)):
					_ev(a, "catch", p, "basket")
				st["caught"] = c
			"spring":
				var n: int = p._launched.size()
				if not first and n > int(st.get("launched", 0)):
					_ev(a, "launch", p, "spring")
				st["launched"] = n
			"switch":
				if _rose(st, "pressed", p.pressed, first):
					_ev(a, "switch", p, "switch")
			"cat":
				if _rose(st, "awake", p.awake, first):
					_ev(a, "wake", p, "cat")
			"mouse":
				if _rose(st, "caught", p.caught, first):
					_ev(a, "caught", p, "cat", 0.0, 1.15)
			"cheese":
				if _rose(st, "eaten", p.eaten, first):
					_ev(a, "eaten", p, "mouse")
			# Parts from the physics items (docs/PHYSICS_HOOKS.md section 6). One-off moments go
			# through _ev (observers count them in the chain); repeating ones only make a sound.
			"cannon":
				if _rose(st, "fired", p.fired, first):
					_ev(a, "fired", p, "cannon", -2.0)
			"bulb":
				if _turned_on(st, "lit", p.lit):
					_ev(a, "lit", p, "zap", -4.0, 1.2)
			"laser", "lamp":
				laser_on = laser_on or p.on
				if _rose(st, "on", p.on, first):
					_ev(a, "lit", p, "zap", -6.0, 1.4)
			"electromagnet":
				magnet_on = magnet_on or p.powered
				if _turned_on(st, "powered", p.powered):
					_ev(a, "powered", p, "zap", -4.0, 0.8)
			"tone_box":
				if _rose(st, "sounding", p.sounding(), first):
					_ev(a, "tone", p, "glass_ring", -4.0, _scale_pitch(p.pitch))
			"wine_glass":
				var w: int = p.wobble
				if not first and w > int(st.get("wobble", 0)) and _tick_ok(id, now):
					if a:
						a.sfx("glass_ring", -12.0, _scale_pitch(p.pitch))
				st["wobble"] = w
				if _rose(st, "shattered", p.shattered, first):
					_ev(a, "shattered", p, "glass_shatter")
			"fizz_bottle":
				if _turned_on(st, "reacting", p.reacting):
					_ev(a, "fizz", p, "fizz", -4.0)
				if _rose(st, "popped", p.popped, first):
					_ev(a, "pop", p, "cork_pop")
			"syringe":
				var pp: int = p.pressure_pct
				if not first and absi(pp - int(st.get("pressure", pp))) >= 5 and _tick_ok(id, now):
					st["pressure"] = pp
					if a:
						a.sfx("pressure_hiss", -10.0, clampf(float(pp) / 100.0, 0.6, 1.6))
				elif first:
					st["pressure"] = pp
			"pendulum":
				var sw: int = p.swings
				if not first and sw > int(st.get("swings", 0)) and a:
					a.sfx("pendulum_tick", -8.0, randf_range(0.97, 1.03))
				st["swings"] = sw
			"gate":
				if _rose(st, "ok", p.ok, first):
					_ev(a, "gate", p, "chain_hit", -2.0, 1.1)
			"light_sensor":
				if _turned_on(st, "ok", p.ok):
					_ev(a, "sensor", p, "zap", -4.0, 1.6)
			"gear_small", "gear_large":
				if p.on and _tick_ok(id, now) and a:
					a.sfx("gear_click", -14.0, 1.25 if kind == "gear_small" else 0.85)
			"fan":
				fan_on = fan_on or p.on
			"motor", "conveyor":
				motor_on = motor_on or p.on
		# Parts added later (cannon, magnets, circuits, optics, chemistry...) announce their own moments:
		# they append a sound slot name to `sfx_events`; we read the new entries, never clear them.
		if "sfx_events" in p:
			var q: PackedStringArray = p.sfx_events
			var seen := int(st.get("q", 0 if not first else q.size()))
			for i in range(seen, q.size()):
				_ev(a, q[i], p, q[i])
			st["q"] = q.size()
		if p is RigidBody2D and not p.freeze:
			var v: Vector2 = p.linear_velocity
			if not first:
				var dv := (v - Vector2(st.get("v", v))).length()
				if dv > IMPACT_DV and now - int(_last_hit.get(id, 0)) > IMPACT_GAP_MS:
					_last_hit[id] = now
					var strength := clampf(remap(dv, IMPACT_DV, 1400.0, 0.0, 1.0), 0.0, 1.0)
					hit.emit(p.global_position, strength, kind in METAL)
					if a and now - _last_global > GLOBAL_GAP_MS:
						_last_global = now
						var loud := clampf(remap(dv, IMPACT_DV, 1400.0, -14.0, 0.0), -14.0, 0.0)
						a.sfx("impact_metal" if kind in METAL else "impact_wood", loud, float(PITCH.get(kind, 1.0)))
						# Big hits get a second layer so a crash sounds like a crash.
						if strength > 0.6:
							a.sfx("clang" if kind in METAL else "thud", loud - 4.0, randf_range(0.9, 1.1))
						elif kind == "ball" and strength > 0.25:
							a.sfx("bounce", loud - 8.0, randf_range(0.95, 1.15))
				var sp := v.length()
				if a and sp > WHOOSH_SPEED and float(st.get("sp", 0.0)) <= WHOOSH_SPEED and now - int(_last_whoosh.get(id, 0)) > WHOOSH_GAP_MS:
					_last_whoosh[id] = now
					a.sfx("whoosh_big" if kind in ["plank", "bucket", "cat"] else "whoosh", -10.0, randf_range(0.9, 1.15))
				st["sp"] = sp
			st["v"] = v
		_prev[id] = st
	if a == null:
		return
	a.set_loop("fan", fan_on)
	a.set_loop("motor", motor_on)
	a.set_loop("magnet_hum", magnet_on, -14.0)
	a.set_loop("laser_hum", laser_on, -18.0)
	# Pulley creak while a line through a pulley is actually moving (an end rose or fell).
	for rl in sim.rope_lines:
		# A rope cut by focused light sizzles once (Optics sets `burnt`).
		if rl.burnt and not _burnt.has(rl.get_instance_id()):
			_burnt[rl.get_instance_id()] = true
			happened.emit("burnt", rl.chain[0].global_position if rl.chain.size() > 0 and is_instance_valid(rl.chain[0]) else Vector2.ZERO)
			a.sfx("sizzle", -2.0)
		if rl.chain.size() < 3:
			continue
		var key: int = rl.get_instance_id()
		var y: float = rl.chain[0].global_position.y
		var before: float = float(_line_len.get(key, y))
		_line_len[key] = y
		if absf(y - before) > 1.5 and now - _last_pulley > PULLEY_GAP_MS:
			_last_pulley = now
			a.sfx("pulley", -6.0)


## One event: tell observers, then play its sound (when there is an App).
func _ev(a: Audio, kind: String, p: Node2D, sound: String, gain_db: float = 0.0, pitch: float = 1.0) -> void:
	happened.emit(kind, p.global_position)
	if a:
		a.sfx(sound, gain_db, pitch)


## App.audio, looked up at run time (headless test scripts have no global App identifier).
func _audio() -> Audio:
	var app := get_node_or_null("/root/App")
	return app.audio if app else null


## A repeating sound for this part may play again (one per TICK_GAP_MS).
func _tick_ok(id: int, now: int) -> bool:
	if now - int(_last_tick.get(id, 0)) < TICK_GAP_MS:
		return false
	_last_tick[id] = now
	return true


## Dial position 1..8 -> playback pitch on a major scale (1 = base note, 8 = one octave up).
static func _scale_pitch(step: int) -> float:
	return pow(2.0, float(SCALE[clampi(step, 1, 8) - 1]) / 12.0)


## Like _rose, but a state that is already on when the run starts counts too (a circuit that is
## closed before RUN lights its bulb, and powers its magnet, the moment the machine starts).
static func _turned_on(st: Dictionary, key: String, value: bool) -> bool:
	var was := bool(st.get(key, false))
	st[key] = value
	return value and not was


## True once when a flag goes false -> true (not when it starts true).
static func _rose(st: Dictionary, key: String, value: bool, first: bool) -> bool:
	var was := bool(st.get(key, value))
	st[key] = value
	return not first and value and not was
