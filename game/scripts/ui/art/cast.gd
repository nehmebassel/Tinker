class_name Cast
extends Control
## Cast — the hero, the rival and the crowd (items 4, 5, 6; Bassel 2026-12-18: "I would want that
## antagonist to be an anime character", "if there's a villain, then maybe there should be a hero",
## crowd cheering and booing). All three are ORIGINAL designs drawn in code, anime-cartoon style:
##
##   Pip          the hero, a young inventor: spiky teal hair, goggles pushed up, orange overalls,
##                teal scarf, wrench on the belt. Big amber eyes.
##   Vanta Krook  the rival tinkerer: tall, violet high-collar coat, magenta cape, swept magenta
##                fringe over one eye, a glowing red visor lens, a brass claw for a left hand.
##   The crowd    a strip of little round spectators in pastel colours who cheer, gasp and boo.
##
## The level screen calls react(event) (FEEL fork; docs/ART_HOOKS.md):
##   "start"      both slide in for a moment: Pip is keen, Krook taunts
##   "near_miss"  Pip winces, the crowd gasps
##   "chain"      Pip cheers the chain reaction on, the crowd hops
##   "win"        Pip cheers with sparkles, Krook is shocked, the crowd cheers
##   "lose"       Krook laughs, Pip is gutted, the crowd boos
##   "idle"       everyone slides away (building: the stage stays clear)
## Speech bubbles are text. Voice clips for these lines come later from the ElevenLabs list that waits
## for Bassel's yes (docs/progress/art.md); the lines live in LINES so audio can be matched to them.
##
## Visual only. Mouse/touch pass straight through (mouse_filter IGNORE). Redraws only while something
## moves, at FramePacer's pace.

const HERO_NAME := "Pip"
const RIVAL_NAME := "Vanta Krook"
const INK := Color("1f1a2e")
const SKIN := Color("ffd9bf")
const SKIN_R := Color("f1c3a6")

const LINES := {
	"hero": {
		"start": ["Okay, let's make this work!", "I've got a plan. Probably.", "Tools ready!"],
		"near_miss": ["So close!", "Almost had it!"],
		"chain": ["Go, go, go!", "Keep rolling!"],
		"win": ["It works!", "Chain reaction!", "Nailed it!"],
		"lose": ["Ugh... tweak and retry.", "One more go!", "Hmm, back to the bench."],
	},
	"rival": {
		"start": ["You'll never solve this one.", "My machines are better.", "Try it, little inventor."],
		"near_miss": ["Hah! Not quite."],
		"chain": ["Wh-what?"],
		"win": ["Impossible!", "Grr... lucky.", "My plans!"],
		"lose": ["Ha ha ha!", "Told you so!", "Back to the drawing board!"],
		# boss levels (the last of each world): Krook built this machine himself
		"boss_open": ["This is MY machine. Nobody beats it!", "Welcome to my workshop. You won't leave a winner.", "I built this one myself. Good luck, inventor."],
		"boss_win": ["NO! My best machine!", "This isn't over, inventor!", "How?! I'll be back!"],
	},
}

@export var bottom_margin := 340.0  # keep clear of the tray
@export var right_margin := 0.0  # keep clear of a button column on the right (the level screen's RUN)
@export var scale_factor := 1.0  # the level screen draws the cast a little smaller than the art size

var unit := 1.0
var _t := 0.0
var _count := 0
var _hero := {"show": 0.0, "pose": "idle", "say": "", "say_t": 0.0}
var _rival := {"show": 0.0, "pose": "idle", "say": "", "say_t": 0.0}
var _crowd := {"show": 0.0, "mood": "idle"}
var _hold := 0.0  # seconds until everyone leaves again
var _tw: Tween


func _ready() -> void:
	name = "Cast"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 5


func react(event: String) -> void:
	_count += 1
	match event:
		"start":
			_enter("cheer_small", "taunt", "idle", 2.6)
			_say(_hero, "hero", "start")
			_say(_rival, "rival", "start", 0.9)
		"near_miss":
			_enter("wince", "", "gasp", 2.0)
			_say(_hero, "hero", "near_miss")
		"chain":
			_enter("cheer", "", "cheer", 1.8)
			_say(_hero, "hero", "chain")
		"win":
			_enter("cheer", "shock", "cheer", 3.6)
			_say(_hero, "hero", "win")
			_say(_rival, "rival", "win", 0.7)
		"boss_open":  # a boss level opens: Krook alone, taunting, a little longer
			_enter("", "taunt", "gasp", 3.4)
			_say(_rival, "rival", "boss_open")
		"boss_win":  # a boss level is beaten: the biggest cheer, Krook storms off
			_enter("cheer", "shock", "cheer", 4.6)
			_say(_hero, "hero", "win")
			_say(_rival, "rival", "boss_win", 0.6)
		"lose":
			_enter("despair", "laugh", "boo", 3.4)
			_say(_rival, "rival", "lose")
			_say(_hero, "hero", "lose", 0.9)
		_:
			_leave()
	FramePacer.busy(600)
	queue_redraw()


func _enter(hero_pose: String, rival_pose: String, crowd_mood: String, hold: float) -> void:
	if _tw and _tw.is_valid():
		_tw.kill()
	_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if hero_pose != "":
		_hero["pose"] = hero_pose
		_tw.tween_method(func(v: float) -> void: _hero["show"] = v, _hero["show"], 1.0, 0.45)
	if rival_pose != "":
		_rival["pose"] = rival_pose
		_tw.tween_method(func(v: float) -> void: _rival["show"] = v, _rival["show"], 1.0, 0.5)
	if crowd_mood != "idle":
		_crowd["mood"] = crowd_mood
		_tw.tween_method(func(v: float) -> void: _crowd["show"] = v, _crowd["show"], 1.0, 0.35)
	_hold = hold


func _leave() -> void:
	if _tw and _tw.is_valid():
		_tw.kill()
	_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_tw.tween_method(func(v: float) -> void: _hero["show"] = v, _hero["show"], 0.0, 0.4)
	_tw.tween_method(func(v: float) -> void: _rival["show"] = v, _rival["show"], 0.0, 0.4)
	_tw.tween_method(func(v: float) -> void: _crowd["show"] = v, _crowd["show"], 0.0, 0.4)
	_hero["say"] = ""
	_rival["say"] = ""
	_hold = 0.0


func _say(who: Dictionary, key: String, event: String, delay: float = 0.0) -> void:
	var opts: Array = LINES[key].get(event, [])
	if opts.is_empty():
		return
	who["say"] = opts[_count % opts.size()]
	who["say_t"] = -delay


func is_active() -> bool:
	return _hero["show"] > 0.01 or _rival["show"] > 0.01 or _crowd["show"] > 0.01


func _process(delta: float) -> void:
	if not is_active() and _hold <= 0.0:
		return
	_t += delta
	_hero["say_t"] += delta
	_rival["say_t"] += delta
	if _hold > 0.0:
		_hold -= delta
		if _hold <= 0.0:
			_leave()
	FramePacer.busy(200)
	if FramePacer.anim():
		queue_redraw()


# ------------------------------------------------------------------ drawing

func _draw() -> void:
	unit = clampf(size.x / 1080.0, 0.4, 2.0) * scale_factor
	var floor_y := size.y - bottom_margin
	var u := unit
	if _hero["show"] > 0.01:
		var hx := lerpf(-260.0 * u, 170.0 * u, _hero["show"])
		var hop := 0.0
		if _hero["pose"] in ["cheer", "cheer_small"]:
			hop = -absf(sin(_t * 9.0)) * 26.0 * u
		draw_set_transform(Vector2(hx, floor_y + hop), 0.0, Vector2(u, u))
		_draw_hero(_hero["pose"])
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		_bubble(Vector2(hx + 40.0 * u, floor_y - 440.0 * u), _hero, Color("fff7e0"), HERO_NAME, false)
	if _rival["show"] > 0.01:
		var rx := lerpf(size.x + 280.0 * u, size.x - right_margin - 190.0 * u, _rival["show"])
		var shake := sin(_t * 40.0) * 4.0 * u if _rival["pose"] == "shock" else 0.0
		var bob := absf(sin(_t * 12.0)) * -10.0 * u if _rival["pose"] == "laugh" else 0.0
		draw_set_transform(Vector2(rx + shake, floor_y + bob), 0.0, Vector2(-u, u))  # faces left
		_draw_rival(_rival["pose"])
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if _rival["pose"] == "laugh":
			# "HA HA" drawn unmirrored, beside the head.
			var f := ThemeDB.fallback_font
			var hp := Vector2(rx - 170.0 * u, floor_y - 430.0 * u + bob)
			draw_string_outline(f, hp, "HA", HORIZONTAL_ALIGNMENT_LEFT, -1, int(44 * u), int(8 * u), Color.WHITE)
			draw_string(f, hp, "HA", HORIZONTAL_ALIGNMENT_LEFT, -1, int(44 * u), INK)
			draw_string_outline(f, hp + Vector2(-40, 60) * u, "HA", HORIZONTAL_ALIGNMENT_LEFT, -1, int(34 * u), int(8 * u), Color.WHITE)
			draw_string(f, hp + Vector2(-40, 60) * u, "HA", HORIZONTAL_ALIGNMENT_LEFT, -1, int(34 * u), INK)
		_bubble(Vector2(rx - 40.0 * u, floor_y - 500.0 * u), _rival, Color("f6e9ff"), RIVAL_NAME, true)
	# The crowd stands in front, like the front row of an audience.
	if _crowd["show"] > 0.01:
		_draw_crowd(floor_y)


func _bubble(anchor: Vector2, who: Dictionary, fill: Color, nm: String, right: bool) -> void:
	var txt: String = who["say"]
	if txt == "" or who["say_t"] < 0.0:
		return
	var font := ThemeDB.fallback_font
	var fs := int(34 * unit)
	var a := clampf(who["say_t"] / 0.18, 0.0, 1.0) * clampf(who["show"], 0.0, 1.0)
	var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 56.0 * unit
	var h := 84.0 * unit
	var x := anchor.x - (w - 70.0 * unit) if right else anchor.x - 70.0 * unit
	x = clampf(x, 12.0, maxf(12.0, size.x - right_margin - w - 12.0))
	var r := Rect2(Vector2(x, anchor.y - h), Vector2(w, h))
	var pop := 1.0 + 0.12 * (1.0 - clampf(who["say_t"] / 0.25, 0.0, 1.0))
	draw_set_transform(r.get_center() * (1.0 - pop), 0.0, Vector2(pop, pop))
	var tail_x := clampf(anchor.x, r.position.x + 40, r.end.x - 40)
	var tail := PackedVector2Array([Vector2(tail_x - 22 * unit, r.end.y - 4), Vector2(tail_x + 22 * unit, r.end.y - 4), Vector2(tail_x + (-10.0 if right else 10.0) * unit, r.end.y + 40 * unit)])
	var ink := Color(INK, a)
	draw_colored_polygon(Toon.translate(Toon.rrect(r, 34 * unit), Vector2(0, 6)), Color(0, 0, 0, 0.18 * a))
	draw_colored_polygon(tail, ink)
	draw_colored_polygon(Toon.rrect(r.grow(5 * unit), 38 * unit), ink)
	draw_colored_polygon(Toon.rrect(r, 34 * unit), Color(fill, a))
	draw_colored_polygon(PackedVector2Array([tail[0] + Vector2(6, -2), tail[1] + Vector2(-6, -2), tail[2] + Vector2(0, -12 * unit)]), Color(fill, a))
	draw_string(font, r.position + Vector2(28 * unit, h * 0.64), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)
	# Name tag.
	var nfs := int(24 * unit)
	var nw := font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, nfs).x + 28 * unit
	var nr := Rect2(r.position + Vector2(20 * unit if not right else r.size.x - nw - 20 * unit, -22 * unit), Vector2(nw, 36 * unit))
	draw_colored_polygon(Toon.rrect(nr.grow(3), 16), ink)
	draw_colored_polygon(Toon.rrect(nr, 14), Color(Color("2fb5a8") if not right else Color("b04ad1"), a))
	draw_string(font, nr.position + Vector2(14 * unit, nr.size.y * 0.74), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, nfs, Color(1, 1, 1, a))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ------------------------------------------------------------------ Pip (hero), feet at (0, 0)

func _draw_hero(pose: String) -> void:
	var ink := INK
	var suit := Color("ff8a3d")
	var navy := Color("2f3a6b")
	var teal := Color("2fd1c1")
	var breathe := sin(_t * 3.0) * 3.0
	# Scarf tail behind (flutters).
	var flut := sin(_t * 8.0) * 12.0
	Toon.shape(self, PackedVector2Array([Vector2(-20, -214), Vector2(-120, -230 + flut), Vector2(-104, -196 + flut * 0.6), Vector2(-14, -196)]), teal, ink, 4.0, 10.0)
	# Legs + boots.
	var spread := 20.0 if pose == "cheer" else 14.0
	Toon.limb(self, Vector2(-18, -110), Vector2(-spread - 8, -22), 30.0, navy, ink)
	Toon.limb(self, Vector2(18, -110), Vector2(spread + 8, -22), 30.0, navy, ink)
	Toon.oval(self, Vector2(-spread - 16, -12), Vector2(30, 16), Color("6b3f2a"), ink, 4.0)
	Toon.oval(self, Vector2(spread + 16, -12), Vector2(30, 16), Color("6b3f2a"), ink, 4.0)
	# Body: overalls.
	Toon.shape(self, Toon.rrect(Rect2(-54, -222 + breathe, 108, 128 - breathe), 30), suit, ink, 5.0, 18.0)
	draw_rect(Rect2(-54, -130, 108, 14), Color("6b3f2a"))
	draw_rect(Rect2(-12, -132, 24, 18), Color("ffd43b"))
	# Wrench on the belt.
	draw_line(Vector2(34, -124), Vector2(60, -70), ink, 12.0)
	draw_line(Vector2(34, -124), Vector2(60, -70), Color("c9d2e0"), 6.0)
	draw_circle(Vector2(62, -66), 12.0, ink)
	draw_circle(Vector2(62, -66), 7.0, Color("c9d2e0"))
	# Pocket with a pencil.
	Toon.shape(self, Toon.rrect(Rect2(-30, -196 + breathe, 40, 34), 8), suit.darkened(0.12), ink, 3.0, 0.0)
	draw_line(Vector2(-20, -196 + breathe), Vector2(-26, -226 + breathe), Color("ffd43b"), 7.0)
	# Arms by pose.
	var sh_l := Vector2(-50, -204 + breathe)
	var sh_r := Vector2(50, -204 + breathe)
	var hand_l: Vector2
	var hand_r: Vector2
	match pose:
		"cheer":
			var w := sin(_t * 10.0) * 10.0
			hand_l = Vector2(-96 + w, -330)
			hand_r = Vector2(96 - w, -330)
		"cheer_small":
			hand_l = Vector2(-80, -120)
			hand_r = Vector2(90, -300)  # fist pump
		"despair":
			hand_l = Vector2(-34, -258)
			hand_r = Vector2(34, -258)  # hands to the face
		"wince":
			hand_l = Vector2(-60, -280)
			hand_r = Vector2(70, -150)
		_:
			hand_l = Vector2(-70, -116)
			hand_r = Vector2(70, -116)
	var elbow_l := sh_l.lerp(hand_l, 0.5) + Vector2(-22, 6)
	var elbow_r := sh_r.lerp(hand_r, 0.5) + Vector2(22, 6)
	var arms_front := pose == "despair"
	if not arms_front:
		_arm(sh_l, elbow_l, hand_l, suit, ink)
		_arm(sh_r, elbow_r, hand_r, suit, ink)
	# Head.
	var tilt := 0.0
	match pose:
		"despair":
			tilt = 0.08
		"cheer":
			tilt = sin(_t * 6.0) * 0.06
	var hc := Vector2(0, -300 + breathe)
	_hero_head(hc, pose, tilt)
	if arms_front:
		_arm(sh_l, elbow_l, hand_l, suit, ink)
		_arm(sh_r, elbow_r, hand_r, suit, ink)
	if pose == "cheer":
		for i in 4:
			var a := _t * 2.0 + i * TAU / 4.0
			Toon.sparkle(self, hc + Vector2.from_angle(a) * 150.0, 16.0 + 8.0 * sin(_t * 7.0 + i), Color("fff3a0"))


func _arm(sh: Vector2, el: Vector2, hand: Vector2, sleeve: Color, ink: Color) -> void:
	Toon.limb(self, sh, el, 24.0, sleeve, ink)
	Toon.limb(self, el, hand, 20.0, SKIN, ink)
	Toon.circle(self, hand, 15.0, SKIN, ink, 4.0, 4.0)


func _hero_head(c: Vector2, pose: String, tilt: float) -> void:
	var ink := INK
	var hair := Color("2fd1c1")
	var r := 80.0
	# Back hair spikes.
	var spikes := PackedVector2Array()
	var n := 9
	for i in n + 1:
		var a := PI + PI * i / n + tilt
		var rr := r * (1.32 if i % 2 == 0 else 1.02)
		spikes.append(c + Vector2.from_angle(a) * rr + Vector2(0, -6))
	spikes.append(c + Vector2(r * 0.98, 10).rotated(tilt))
	spikes.append(c + Vector2(-r * 0.98, 10).rotated(tilt))
	Toon.shape(self, spikes, hair.darkened(0.1), ink, 5.0, 14.0)
	# Face.
	var face := Toon.ellipse(c + Vector2(0, 8), Vector2(r * 0.86, r * 0.92), 32, tilt)
	Toon.shape(self, face, SKIN, ink, 5.0, 14.0, false)
	# Fringe.
	var fr := PackedVector2Array([c + Vector2(-r * 0.9, -6), c + Vector2(-r * 0.62, -r * 0.82), c + Vector2(-r * 0.2, -r * 0.95), c + Vector2(r * 0.4, -r * 0.92), c + Vector2(r * 0.86, -r * 0.5), c + Vector2(r * 0.9, -6), c + Vector2(r * 0.55, -r * 0.34), c + Vector2(r * 0.34, -r * 0.1), c + Vector2(r * 0.1, -r * 0.4), c + Vector2(-r * 0.12, -r * 0.08), c + Vector2(-r * 0.34, -r * 0.42), c + Vector2(-r * 0.6, -r * 0.08)])
	Toon.shape(self, fr, hair, ink, 5.0, 12.0)
	# Goggles pushed up on the hair.
	draw_line(c + Vector2(-r * 0.95, -r * 0.55), c + Vector2(r * 0.95, -r * 0.55), ink, 16.0)
	draw_line(c + Vector2(-r * 0.95, -r * 0.55), c + Vector2(r * 0.95, -r * 0.55), Color("6b3f2a"), 9.0)
	for s: float in [-1.0, 1.0]:
		var g := c + Vector2(s * r * 0.36, -r * 0.62)
		Toon.circle(self, g, 26.0, Color("c9d2e0"), ink, 5.0, 6.0)
		draw_circle(g, 16.0, Color("7fe3ff"))
		draw_circle(g + Vector2(-6, -6), 5.0, Color(1, 1, 1, 0.9))
	# Eyes.
	var ey := c + Vector2(0, r * 0.12)
	for s: float in [-1.0, 1.0]:
		var e := ey + Vector2(s * r * 0.36, 0)
		match pose:
			"cheer", "cheer_small":
				# Happy closed eyes: ^ ^
				draw_polyline(PackedVector2Array([e + Vector2(-20, 8), e + Vector2(0, -10), e + Vector2(20, 8)]), ink, 7.0, true)
			"despair":
				draw_line(e + Vector2(-20, 0), e + Vector2(20, 4), ink, 7.0, true)
				# Tears.
				var drop := fposmod(_t * 120.0, 80.0)
				Toon.shape(self, Toon.ellipse(e + Vector2(s * 8, 18 + drop), Vector2(8, 12)), Color("7fd3ff"), ink, 3.0, 0.0)
			"wince":
				draw_polyline(PackedVector2Array([e + Vector2(-18 * s, -10), e + Vector2(14 * s, 0), e + Vector2(-18 * s, 10)]), ink, 7.0, true)
			_:
				_anime_eye(e, Color("ff9f1c"), 1.0)
	# Brows.
	var brow_dy := -38.0
	var brow_tilt := 0.0
	match pose:
		"despair", "wince":
			brow_tilt = -0.35
		"cheer":
			brow_dy = -44.0
	for s: float in [-1.0, 1.0]:
		var b := ey + Vector2(s * r * 0.36, brow_dy)
		draw_line(b + Vector2(-18, 0).rotated(brow_tilt * s), b + Vector2(18, 0).rotated(brow_tilt * s), hair.darkened(0.45), 7.0, true)
	# Blush.
	for s: float in [-1.0, 1.0]:
		draw_colored_polygon(Toon.ellipse(ey + Vector2(s * r * 0.56, 30), Vector2(16, 8)), Color("ff8fa3", 0.55))
	# Mouth.
	var m := c + Vector2(0, r * 0.58)
	match pose:
		"cheer":
			Toon.shape(self, PackedVector2Array([m + Vector2(-26, -8), m + Vector2(26, -8), m + Vector2(14, 22), m + Vector2(-14, 22)]), Color("c2185b"), ink, 5.0, 0.0)
			draw_colored_polygon(Toon.ellipse(m + Vector2(0, 14), Vector2(12, 6)), Color("ff7aa2"))
		"cheer_small":
			draw_arc(m + Vector2(0, -10), 22.0, 0.3, PI - 0.3, 12, ink, 6.0, true)
		"despair":
			var wav := PackedVector2Array()
			for i in 7:
				wav.append(m + Vector2(-24 + i * 8, (4.0 if i % 2 == 0 else -4.0)))
			draw_polyline(wav, ink, 5.0, true)
		"wince":
			Toon.shape(self, Toon.rrect(Rect2(m + Vector2(-22, -10), Vector2(44, 20)), 6), Color("fdfaf1"), ink, 5.0, 0.0)
			draw_line(m + Vector2(-22, 0), m + Vector2(22, 0), ink, 3.0)
		_:
			draw_arc(m + Vector2(0, -14), 18.0, 0.4, PI - 0.4, 10, ink, 6.0, true)


## Big anime eye: white, large iris with a darker top, pupil, two highlights. `open` 0..1.
func _anime_eye(e: Vector2, iris: Color, open: float) -> void:
	var ink := INK
	var rr := Vector2(20, 26 * open)
	draw_colored_polygon(Toon.ellipse(e, rr + Vector2(4, 4)), ink)
	draw_colored_polygon(Toon.ellipse(e, rr), Color.WHITE)
	draw_colored_polygon(Toon.ellipse(e + Vector2(2, 3), Vector2(15, 21 * open)), iris)
	draw_colored_polygon(Toon.ellipse(e + Vector2(2, -3), Vector2(15, 12 * open)), iris.darkened(0.35))
	draw_colored_polygon(Toon.ellipse(e + Vector2(2, 5), Vector2(7, 10 * open)), ink)
	draw_circle(e + Vector2(-5, -8), 6.0, Color.WHITE)
	draw_circle(e + Vector2(7, 10), 3.0, Color(1, 1, 1, 0.85))
	draw_line(e + Vector2(-24, -24 * open), e + Vector2(24, -26 * open), ink, 6.0, true)  # lash line


# ------------------------------------------------------------------ Vanta Krook (rival), feet at (0, 0), drawn facing right then mirrored

func _draw_rival(pose: String) -> void:
	var ink := INK
	var coat := Color("6c3fc9")
	var cape := Color("e0409c")
	var dark := Color("2b1d4d")
	var sway := sin(_t * 2.2) * 4.0
	# Cape behind.
	var cw := sin(_t * 5.0) * 14.0
	Toon.shape(self, PackedVector2Array([Vector2(-40, -300), Vector2(46, -300), Vector2(70 + cw, -40), Vector2(-90 - cw * 0.5, -30)]), cape.darkened(0.2), ink, 5.0, 20.0)
	# Legs: long and thin, pointed boots.
	Toon.limb(self, Vector2(-16, -150), Vector2(-26, -20), 24.0, dark, ink)
	Toon.limb(self, Vector2(16, -150), Vector2(22, -20), 24.0, dark, ink)
	Toon.shape(self, PackedVector2Array([Vector2(-44, -24), Vector2(-14, -24), Vector2(-4, -2), Vector2(-60, -2)]), Color("1a1230"), ink, 4.0, 0.0)
	Toon.shape(self, PackedVector2Array([Vector2(8, -24), Vector2(36, -24), Vector2(62, -2), Vector2(6, -2)]), Color("1a1230"), ink, 4.0, 0.0)
	# Coat: long, flared, high collar.
	Toon.shape(self, PackedVector2Array([Vector2(-50, -300 + sway), Vector2(50, -300 + sway), Vector2(66, -120), Vector2(40, -90), Vector2(-44, -90), Vector2(-70, -120)]), coat, ink, 5.0, 22.0)
	Toon.shape(self, PackedVector2Array([Vector2(-6, -300 + sway), Vector2(6, -300 + sway), Vector2(12, -96), Vector2(-12, -96)]), Color("ffcf4d"), ink, 3.0, 0.0)  # brass zip
	for k in 3:
		draw_circle(Vector2(-26, -260 + k * 44 + sway), 6.0, Color("ffcf4d"))
	Toon.shape(self, PackedVector2Array([Vector2(-58, -300 + sway), Vector2(-30, -360 + sway), Vector2(-4, -300 + sway)]), coat.darkened(0.2), ink, 4.0, 6.0)
	Toon.shape(self, PackedVector2Array([Vector2(58, -300 + sway), Vector2(30, -360 + sway), Vector2(4, -300 + sway)]), coat.darkened(0.2), ink, 4.0, 6.0)
	# Arms by pose. Right hand flesh, left hand a brass claw.
	var sh_f := Vector2(48, -284 + sway)  # front arm (claw), points at the hero
	var sh_b := Vector2(-48, -284 + sway)
	var hand_f: Vector2
	var hand_b: Vector2
	match pose:
		"taunt":
			hand_f = Vector2(170, -300)  # pointing
			hand_b = Vector2(-60, -170)  # on the hip
		"laugh":
			hand_f = Vector2(60, -150)  # holding the belly
			hand_b = Vector2(-40, -390)  # hand to the mouth (ho ho ho)
		"shock":
			hand_f = Vector2(110, -420)
			hand_b = Vector2(-110, -420)
		_:
			hand_f = Vector2(70, -170)
			hand_b = Vector2(-60, -170)
	var el_f := sh_f.lerp(hand_f, 0.5) + Vector2(18, 14)
	var el_b := sh_b.lerp(hand_b, 0.5) + Vector2(-18, 14)
	Toon.limb(self, sh_b, el_b, 22.0, coat, ink)
	Toon.limb(self, el_b, hand_b, 20.0, coat, ink)
	Toon.circle(self, hand_b, 14.0, SKIN, ink, 4.0, 4.0)
	# Head.
	var hc := Vector2(4, -400 + sway)
	if pose == "laugh":
		hc += Vector2(-8, -6)
	_rival_head(hc, pose)
	Toon.limb(self, sh_f, el_f, 22.0, coat, ink)
	Toon.limb(self, el_f, hand_f, 20.0, coat, ink)
	_claw(hand_f, pose == "taunt")
	if pose == "shock":
		# Anime shock lines.
		for i in 5:
			var a := -PI / 2.0 + (i - 2) * 0.35
			draw_line(hc + Vector2.from_angle(a) * 110.0, hc + Vector2.from_angle(a) * 150.0, ink, 6.0, true)


func _claw(p: Vector2, pointing: bool) -> void:
	var ink := INK
	var brass := Color("ffcf4d")
	Toon.circle(self, p, 18.0, brass, ink, 4.0, 5.0)
	var fingers := [-0.5, 0.0, 0.5] if not pointing else [0.0]
	for f: float in fingers:
		var d := Vector2.RIGHT.rotated(f)
		var tip := p + d * (46.0 if pointing else 34.0)
		Toon.shape(self, PackedVector2Array([p + d.orthogonal() * 7.0, tip, p - d.orthogonal() * 7.0]), brass.darkened(0.1), ink, 4.0, 0.0)


func _rival_head(c: Vector2, pose: String) -> void:
	var ink := INK
	var hair := Color("d43b8f")
	var r := 70.0
	# Back hair: sleek, swept back to points.
	Toon.shape(self, PackedVector2Array([c + Vector2(-r * 1.05, 0), c + Vector2(-r * 1.2, -r * 0.5), c + Vector2(-r * 0.6, -r * 1.12), c + Vector2(r * 0.4, -r * 1.15), c + Vector2(r * 1.0, -r * 0.62), c + Vector2(r * 0.96, r * 0.2), c + Vector2(-r * 1.4, r * 0.3)]), hair.darkened(0.25), ink, 5.0, 14.0)
	# Long narrow face with a pointed chin.
	var face := PackedVector2Array([c + Vector2(-r * 0.78, -r * 0.3), c + Vector2(-r * 0.7, r * 0.5), c + Vector2(-r * 0.2, r * 1.02), c + Vector2(r * 0.12, r * 1.08), c + Vector2(r * 0.62, r * 0.6), c + Vector2(r * 0.8, -r * 0.3), c + Vector2(r * 0.3, -r * 0.8), c + Vector2(-r * 0.4, -r * 0.8)])
	Toon.shape(self, face, Color("f6d0c4"), ink, 5.0, 12.0, false)
	# Eyes.
	var ey := c + Vector2(0, r * 0.08)
	if pose == "shock":
		for s: float in [-1.0, 1.0]:
			var e := ey + Vector2(s * r * 0.34, 0)
			draw_colored_polygon(Toon.ellipse(e, Vector2(18, 20)), ink)
			draw_colored_polygon(Toon.ellipse(e, Vector2(14, 16)), Color.WHITE)
			draw_circle(e, 4.0, ink)  # tiny pupils
		# Sweat drop.
		Toon.shape(self, PackedVector2Array([c + Vector2(r * 0.9, -r * 0.5), c + Vector2(r * 1.05, -r * 0.1), c + Vector2(r * 0.86, -r * 0.05), c + Vector2(r * 0.78, -r * 0.25)]), Color("8fdcff"), ink, 3.0, 0.0)
	else:
		for s: float in [-1.0, 1.0]:
			var e := ey + Vector2(s * r * 0.34, 0)
			# Sharp narrow eye: almond with a red iris.
			var almond := PackedVector2Array([e + Vector2(-22, 2), e + Vector2(-4, -12), e + Vector2(22, -6), e + Vector2(6, 10)])
			if pose == "laugh":
				draw_polyline(PackedVector2Array([e + Vector2(-20, 4), e + Vector2(0, -8), e + Vector2(20, 2)]), ink, 7.0, true)
				continue
			draw_colored_polygon(Toon.translate(almond, Vector2(0, 0)), Color.WHITE)
			draw_colored_polygon(Toon.ellipse(e + Vector2(3, 0), Vector2(8, 10)), Color("ff3355"))
			draw_circle(e + Vector2(3, 0), 3.5, ink)
			var closed := almond.duplicate()
			closed.append(almond[0])
			draw_polyline(closed, ink, 5.0, true)
			draw_line(e + Vector2(-26, -20), e + Vector2(24, -10), ink, 8.0, true)  # sharp brow
	# Fringe sweeping over one eye, with the visor lens peeking.
	Toon.shape(self, PackedVector2Array([c + Vector2(-r * 0.86, -r * 0.6), c + Vector2(r * 0.6, -r * 0.95), c + Vector2(r * 0.95, -r * 0.4), c + Vector2(r * 0.2, -r * 0.2), c + Vector2(-r * 0.1, r * 0.45), c + Vector2(-r * 0.45, -r * 0.1)]), hair, ink, 5.0, 12.0)
	var lens := c + Vector2(-r * 0.34, r * 0.08)
	if pose != "shock":
		Toon.glow(self, lens, 40.0, Color("ff3355", 0.9), 4)
		draw_arc(lens, 22.0, 0, TAU, 20, Color("ffcf4d"), 6.0, true)
	# Mouth.
	var m := c + Vector2(r * 0.06, r * 0.62)
	match pose:
		"laugh":
			Toon.shape(self, PackedVector2Array([m + Vector2(-30, -10), m + Vector2(30, -14), m + Vector2(10, 20), m + Vector2(-16, 18)]), Color("7a1036"), ink, 5.0, 0.0)
			draw_colored_polygon(PackedVector2Array([m + Vector2(-20, -10), m + Vector2(-12, -10), m + Vector2(-16, 2)]), Color.WHITE)  # fang
		"shock":
			Toon.shape(self, Toon.rrect(Rect2(m + Vector2(-24, -8), Vector2(48, 24)), 6), Color.WHITE, ink, 5.0, 0.0)
			for k in 3:
				draw_line(m + Vector2(-12 + k * 12, -8), m + Vector2(-12 + k * 12, 16), ink, 3.0)
		_:
			# Smirk: one corner up, a fang.
			draw_polyline(PackedVector2Array([m + Vector2(-24, 0), m + Vector2(4, 6), m + Vector2(26, -10)]), ink, 6.0, true)
			draw_colored_polygon(PackedVector2Array([m + Vector2(8, 4), m + Vector2(16, 2), m + Vector2(13, 14)]), Color.WHITE)


# ------------------------------------------------------------------ the crowd

func _draw_crowd(floor_y: float) -> void:
	var a: float = _crowd["show"]
	var mood: String = _crowd["mood"]
	var n := 16
	var u := unit
	var cols := [Color("ffb3c7"), Color("a8e6cf"), Color("ffd3a5"), Color("b5c7ff"), Color("ffe680"), Color("d7b8ff"), Color("9ee7f0")]
	var y0 := floor_y + (1.0 - a) * 60.0 * u + 30.0 * u
	draw_rect(Rect2(0, y0 - 10 * u, size.x, 60 * u), Color(INK, 0.35 * a))
	for i in n:
		var x := (i + 0.5) * size.x / n + (8.0 if i % 2 else -8.0) * u
		var hop := 0.0
		var ph := _t * 9.0 + i * 1.7
		if mood == "cheer":
			hop = -absf(sin(ph)) * 24.0 * u
		elif mood == "gasp":
			hop = -6.0 * u
		var col: Color = cols[i % cols.size()]
		col.a = a
		var ink := Color(INK, a)
		var hr := (26.0 + float(i % 3) * 4.0) * u
		var head := Vector2(x, y0 - hr * 1.4 + hop)
		var body := Rect2(Vector2(x - hr * 0.9, y0 - hr * 0.5 + hop), Vector2(hr * 1.8, hr * 1.4))
		# Arms.
		if mood == "cheer":
			for s: float in [-1.0, 1.0]:
				var tip := head + Vector2(s * hr * 1.3, -hr * 1.1 + sin(ph * 1.3) * 6.0 * u)
				draw_line(head + Vector2(s * hr * 0.7, hr * 1.2), tip, ink, 9.0 * u, true)
				draw_line(head + Vector2(s * hr * 0.7, hr * 1.2), tip, col.darkened(0.1), 5.0 * u, true)
		draw_colored_polygon(Toon.rrect(body.grow(3 * u), 16 * u), ink)
		draw_colored_polygon(Toon.rrect(body, 14 * u), col.darkened(0.12))
		draw_circle(head, hr + 3.0 * u, ink)
		draw_circle(head, hr, col)
		draw_circle(head + Vector2(-hr * 0.35, -hr * 0.35), hr * 0.28, Color(1, 1, 1, 0.45 * a))
		# Face.
		var ey := head + Vector2(0, -hr * 0.05)
		match mood:
			"cheer":
				for s: float in [-1.0, 1.0]:
					draw_polyline(PackedVector2Array([ey + Vector2(s * hr * 0.35 - 6 * u, 3 * u), ey + Vector2(s * hr * 0.35, -4 * u), ey + Vector2(s * hr * 0.35 + 6 * u, 3 * u)]), ink, 3.5 * u, true)
				draw_colored_polygon(Toon.ellipse(head + Vector2(0, hr * 0.4), Vector2(hr * 0.3, hr * 0.22)), Color(Color("c2185b"), a))
			"boo":
				for s: float in [-1.0, 1.0]:
					draw_circle(ey + Vector2(s * hr * 0.35, 0), 3.5 * u, ink)
					draw_line(ey + Vector2(s * hr * 0.55, -hr * 0.4), ey + Vector2(s * hr * 0.15, -hr * 0.22), ink, 3.5 * u, true)
				draw_arc(head + Vector2(0, hr * 0.55), hr * 0.25, PI + 0.4, TAU - 0.4, 8, ink, 3.5 * u, true)
			"gasp":
				for s: float in [-1.0, 1.0]:
					draw_circle(ey + Vector2(s * hr * 0.35, 0), 4.5 * u, ink)
				draw_circle(head + Vector2(0, hr * 0.42), hr * 0.18, ink)
			_:
				for s: float in [-1.0, 1.0]:
					draw_circle(ey + Vector2(s * hr * 0.35, 0), 3.5 * u, ink)
	# Shouts above the crowd.
	if mood in ["boo", "gasp", "cheer"]:
		var f := ThemeDB.fallback_font
		var word: String = {"boo": "BOO!", "gasp": "Ooooh!", "cheer": "YAY!"}[mood]
		for k in 3:
			var p := Vector2(size.x * (0.2 + 0.3 * k), y0 - 110 * u - absf(sin(_t * 4.0 + k)) * 14 * u)
			var fs := int(38 * u)
			draw_string_outline(f, p, word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, int(10 * u), Color(INK, a))
			draw_string(f, p, word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(Color("ffd43b") if mood == "cheer" else (Color("ff7a8a") if mood == "boo" else Color.WHITE), a))
