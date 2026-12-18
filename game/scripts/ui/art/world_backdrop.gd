class_name WorldBackdrop
extends Node2D
## WorldBackdrop — the scenery behind a level (item 28). Replaces the old pegboard + blueprint sheet:
## each world has its own anime-cartoon place (attic workshop, glow lab, gull harbour, building site,
## clockwork castle, orbit lab; WorldThemes), and each level in it gets its own variation of that
## place (props, sun position, clouds), seeded by the level number so it is the same every time.
##
## Lives in world coordinates under the level's World node (same space as the parts), z -10.
##   Layers (back to front): sky, clouds (drift), far scenery, middle scenery, ground and frame,
##   stage wash (+ faint build grid), effects. Far and middle layers move a little with the camera
##   (parallax) so panning and zooming feel deep.
##   Static layers are drawn ONCE; idle motion only moves nodes (clouds, parallax) and redraws one
##   small "life" layer, at FramePacer's paced rate, so an idle level does not heat the phone.
##
## API used by the level screen (docs/ART_HOOKS.md):
##   WorldBackdrop.make(world_number, level_seed)   world 0 = not in a world (Daily, Sandbox)
##   set_building(on)   faint snap grid only while the player is placing parts
##   flash(kind)        "win" | "lose" | "chain" | "boom" | "start": big-moment effect, props react
##
## Visual only: never touches the simulation, so replays and hashes are unchanged.

const STAGE := Vector2(1080, 1440)  # Grid.STAGE_PX (kept literal so this file draws standalone in tests)
const MARGIN := 1400.0
const CELL := 96.0  # Grid.TILE: grid line spacing while building
const PARALLAX := {"far": 0.22, "clouds": 0.3, "mid": 0.1}

var theme: Dictionary = {}
var world_number := 1
var level_seed := 1
var building := true

var _sky: Node2D
var _clouds: Node2D
var _far: Node2D
var _mid: Node2D
var _near: Node2D
var _wash: Node2D
var _life: Node2D
var _fx: Node2D
var _rng := RandomNumberGenerator.new()
var _t := 0.0
var _fx_kind := ""
var _fx_t := 1.0  # 0 -> 1 over the effect
var _fx_tween: Tween
var _cloud_specs: Array = []  # [{pos, w}]
var _life_specs: Array = []  # small animated bits (bubbles, waves, gulls, twinkles)
var _last_cam := Vector2(INF, INF)
var _bounce := 0.0  # props hop on a win, droop on a loss


static func make(world: int, seed_value: int) -> WorldBackdrop:
	var b := WorldBackdrop.new()
	b.world_number = world
	b.level_seed = seed_value
	return b


func _ready() -> void:
	name = "WorldBackdrop"
	z_index = -10
	theme = WorldThemes.for_world(world_number) if world_number > 0 else WorldThemes.for_seed(level_seed)
	_rng.seed = hash([theme.get("kind", ""), level_seed])
	_sky = _layer("Sky", _draw_sky)
	_clouds = _layer("Clouds", _draw_clouds)
	_far = _layer("Far", _draw_far)
	_mid = _layer("Mid", _draw_mid)
	_near = _layer("Near", _draw_near)
	_wash = _layer("Wash", _draw_wash)
	_life = _layer("Life", _draw_life)
	_fx = _layer("Fx", _draw_fx)
	_plan()


func _layer(n: String, cb: Callable) -> Node2D:
	var l := Node2D.new()
	l.name = n
	l.draw.connect(cb)
	add_child(l)
	return l


func set_building(on: bool) -> void:
	if on == building:
		return
	building = on
	if _wash:
		_wash.queue_redraw()


func flash(kind: String) -> void:
	_fx_kind = kind
	_fx_t = 0.0
	if _fx_tween and _fx_tween.is_valid():
		_fx_tween.kill()
	var dur := {"win": 2.4, "lose": 1.8, "chain": 0.6, "boom": 0.5, "start": 0.7}.get(kind, 0.8) as float
	_fx_tween = create_tween()
	_fx_tween.tween_method(func(v: float) -> void:
		_fx_t = v
		_bounce = sin(v * PI * 3.0) * (1.0 - v) * (14.0 if kind == "win" else (-10.0 if kind == "lose" else 4.0))
		_mid.position.y = _bounce
		_fx.queue_redraw(), 0.0, 1.0, dur)
	FramePacer.busy(int(dur * 1000.0))


## Decide where everything goes, once (seeded: the same level always looks the same).
func _plan() -> void:
	_cloud_specs.clear()
	var n := 3 + _rng.randi_range(0, 3)
	if theme["kind"] in ["lab", "workshop"]:
		n = 2  # indoors: a few clouds seen through the window band only
	for i in n:
		_cloud_specs.append({"pos": Vector2(_rng.randf_range(-500, STAGE.x + 500), _rng.randf_range(-420, 520)), "w": _rng.randf_range(160, 320)})
	_life_specs.clear()
	for i in 14:
		_life_specs.append({"p": Vector2(_rng.randf_range(-400, STAGE.x + 400), _rng.randf_range(-500, STAGE.y + 420)), "ph": _rng.randf() * TAU, "s": _rng.randf_range(0.6, 1.4)})


func _process(delta: float) -> void:
	_t += delta
	var cam := _camera_center()
	if cam.distance_squared_to(_last_cam) > 1.0:
		_last_cam = cam
		var d := cam - STAGE / 2.0
		_far.position = d * PARALLAX["far"]
		_mid.position = Vector2(d.x * PARALLAX["mid"], d.y * PARALLAX["mid"] + _bounce)
	if not FramePacer.anim():
		return
	# Clouds drift (node move only: no redraw of the static layers).
	_clouds.position = (cam - STAGE / 2.0) * PARALLAX["clouds"] + Vector2(fposmod(_t * 9.0, 600.0) - 300.0, 0)
	_life.queue_redraw()


func _camera_center() -> Vector2:
	var vp := get_viewport()
	if vp == null:
		return STAGE / 2.0
	var xf := get_global_transform_with_canvas()  # world -> screen for this node
	return xf.affine_inverse() * (vp.get_visible_rect().size / 2.0)


func _ink(a: float = 1.0) -> Color:
	return Color(theme["ink"], a)


# ------------------------------------------------------------------ static layers

func _area() -> Rect2:
	return Rect2(Vector2.ZERO, STAGE).grow(MARGIN)


func _horizon() -> float:
	return STAGE.y - 300.0 + float(level_seed % 3) * 40.0


func _draw_sky() -> void:
	var a := _area()
	var sky: Array = theme["sky"]
	var h := _horizon()
	Toon.vgrad(_sky, Rect2(a.position, Vector2(a.size.x, h - a.position.y)), sky[0], sky[1])
	Toon.vgrad(_sky, Rect2(Vector2(a.position.x, h), Vector2(a.size.x, a.end.y - h)), sky[1], WorldThemes.shade(theme["ground"], -0.1))
	var kind: String = theme["kind"]
	if kind == "sky":
		# Stars: fixed pattern per level.
		var r := RandomNumberGenerator.new()
		r.seed = level_seed * 7919
		for i in 160:
			var p := Vector2(r.randf_range(a.position.x, a.end.x), r.randf_range(a.position.y, h))
			_sky.draw_circle(p, r.randf_range(1.0, 3.2), Color(1, 1, 1, r.randf_range(0.4, 0.95)))
	# Sun (or moon in orbit), position varies per level.
	var sx := STAGE.x * (0.2 + 0.6 * float((level_seed * 37) % 100) / 100.0)
	var sun := Vector2(sx, -160.0 + float((level_seed * 13) % 5) * 60.0)
	Toon.glow(_sky, sun, 420.0, Color(theme["sun"], 0.9), 7)
	_sky.draw_circle(sun, 120.0, Color(theme["sun"], 0.95))
	_sky.draw_circle(sun + Vector2(-30, -30), 70.0, Color(1, 1, 1, 0.35))
	if kind == "sky":
		# A ringed planet low on the horizon.
		var pl := Vector2(STAGE.x * 0.78 - sx * 0.3, h - 120.0)
		Toon.circle(_sky, pl, 190.0, theme["accent"].darkened(0.35), _ink(0.6), 5.0)
		_sky.draw_arc(pl, 300.0, PI * 0.95, PI * 2.05, 48, Color(theme["accent"], 0.7), 14.0)
		_sky.draw_arc(pl, 300.0, PI * 0.95, PI * 2.05, 48, _ink(0.5), 3.0)


func _draw_clouds() -> void:
	for c in _cloud_specs:
		Toon.cloud(_clouds, c["pos"], c["w"], theme["cloud"], Color(_ink()).lerp(theme["cloud"], 0.6), 3.0)


func _draw_far() -> void:
	var h := _horizon()
	var col: Color = theme["far"]
	var ink := _ink(0.45)
	match theme["kind"]:
		"workshop":
			# Rooftops through the big attic window, then the dark roof beams frame the scene.
			for i in 9:
				var x := -500.0 + i * 260.0 + float((level_seed * (i + 3)) % 60)
				var w := 220.0
				var top := h - 260.0 - float(((i + level_seed) * 53) % 160)
				Toon.shape(_far, Toon.rect_pts(Rect2(x, top, w, h + 600.0 - top)), col, ink, 3.0, 22.0)
				Toon.shape(_far, PackedVector2Array([Vector2(x - 20, top), Vector2(x + w / 2.0, top - 110), Vector2(x + w + 20, top)]), col.darkened(0.15), ink, 3.0, 16.0)
				for wy in 2:
					for wx in 2:
						_far.draw_rect(Rect2(x + 40 + wx * 90, top + 50 + wy * 110, 50, 60), Color(theme["accent"], 0.55))
		"lab":
			for i in 7:
				var x := -480.0 + i * 330.0
				var top := h - 700.0 - float(((i + level_seed) * 71) % 300)
				Toon.shape(_far, Toon.rrect(Rect2(x, top, 180, h + 700 - top), 40), col, ink, 3.0, 26.0)
				# Glowing tube up the tank.
				_far.draw_rect(Rect2(x + 70, top + 60, 40, h - top - 60), Color(theme["accent"], 0.45))
				_far.draw_circle(Vector2(x + 90, top + 60), 34, Color(theme["accent"], 0.55))
		"harbour":
			# Sea to the horizon, rolling hills and a lighthouse on the far shore.
			var pts := PackedVector2Array([Vector2(-1400, h)])
			for i in 15:
				pts.append(Vector2(-1400 + i * 280, h - 160 - 90 * sin(i * 1.3 + level_seed)))
			pts.append(Vector2(2500, h))
			Toon.shape(_far, pts, col, ink, 3.0, 24.0)
			var lx := STAGE.x * (0.15 + 0.7 * float(level_seed % 7) / 7.0)
			Toon.shape(_far, PackedVector2Array([Vector2(lx - 40, h - 150), Vector2(lx + 40, h - 150), Vector2(lx + 26, h - 420), Vector2(lx - 26, h - 420)]), Color("fdfaf1"), ink, 3.0, 12.0)
			for k in 3:
				_far.draw_rect(Rect2(lx - 34 + k * 3, h - 200 - k * 80, 68 - k * 6, 26), Color(theme["accent"], 0.9))
			_far.draw_circle(Vector2(lx, h - 440), 30, Color(theme["sun"], 0.95))
			Toon.vgrad(_far, Rect2(-1400, h, 4000, 1600), theme["ground"].lightened(0.25), theme["ground"])
		"site":
			for i in 12:
				var x := -600.0 + i * 200.0
				var top := h - 300.0 - float(((i * 37 + level_seed * 11) % 500))
				Toon.shape(_far, Toon.rect_pts(Rect2(x, top, 170, h + 600 - top)), col.lerp(theme["mid"], float(i % 3) * 0.2), ink, 3.0, 20.0)
				for wy in int((h - top) / 90.0):
					_far.draw_rect(Rect2(x + 26, top + 30 + wy * 90, 118, 30), Color(theme["sun"], 0.3))
		"castle":
			var pts := PackedVector2Array([Vector2(-1400, h)])
			for i in 11:
				pts.append(Vector2(-1400 + i * 400, h - 420 - 220 * absf(sin(i * 2.1 + level_seed * 0.3))))
				pts.append(Vector2(-1200 + i * 400, h - 200))
			pts.append(Vector2(2600, h))
			Toon.shape(_far, pts, col, ink, 3.0, 30.0)
			# Snow caps.
			for i in 11:
				var peak := Vector2(-1400 + i * 400, h - 420 - 220 * absf(sin(i * 2.1 + level_seed * 0.3)))
				_far.draw_colored_polygon(PackedVector2Array([peak, peak + Vector2(60, 70), peak + Vector2(-60, 70)]), Color(1, 1, 1, 0.75))
		"sky":
			# Floating rock islands far away.
			for i in 5:
				var c := Vector2(-400 + i * 500 + float((level_seed * 97 + i * 31) % 200), h - 300 - float(((i + level_seed) * 113) % 500))
				Toon.shape(_far, PackedVector2Array([c + Vector2(-140, 0), c + Vector2(140, 0), c + Vector2(40, 160), c + Vector2(-30, 190)]), col, ink, 3.0, 20.0)
				Toon.shape(_far, Toon.rrect(Rect2(c + Vector2(-150, -30), Vector2(300, 40)), 18), theme["accent"].darkened(0.4), ink, 3.0, 8.0)


func _draw_mid() -> void:
	var h := _horizon()
	var col: Color = theme["mid"]
	var ink := _ink(0.8)
	var acc: Color = theme["accent"]
	var side := [-260.0, STAGE.x + 260.0]
	match theme["kind"]:
		"workshop":
			# Roof beams framing the top corners, a hanging lamp, shelves with jars on the walls.
			for s: float in [-1.0, 1.0]:
				var x0 := -1400.0 if s < 0 else STAGE.x + 1400.0
				var x1 := STAGE.x * 0.5 - s * 120.0
				Toon.shape(_mid, PackedVector2Array([Vector2(x0, 260), Vector2(x1, -700), Vector2(x1, -560), Vector2(x0, 420)]), col.darkened(0.25), ink, 5.0, 26.0)
			var lx := STAGE.x * (0.3 + 0.4 * float(level_seed % 5) / 5.0)
			_mid.draw_line(Vector2(lx, -700), Vector2(lx, -230), ink, 5.0)
			Toon.shape(_mid, PackedVector2Array([Vector2(lx - 90, -150), Vector2(lx + 90, -150), Vector2(lx + 36, -240), Vector2(lx - 36, -240)]), acc.darkened(0.2), ink, 5.0, 18.0)
			Toon.glow(_mid, Vector2(lx, -130), 260.0, Color(acc, 0.8), 5)
			for sx: float in side:
				for k in 3:
					var y := 200.0 + k * 360.0
					Toon.shape(_mid, Toon.rect_pts(Rect2(sx - 170, y, 340, 26)), col, ink, 4.0, 8.0)
					for j in 3:
						var jc := Vector2(sx - 110 + j * 110, y - 50)
						Toon.shape(_mid, Toon.rrect(Rect2(jc - Vector2(36, 50), Vector2(72, 100)), 18), [acc, Color("7bd389"), Color("6ec6ff")][(j + k + level_seed) % 3].lerp(Color.WHITE, 0.2), ink, 4.0, 14.0)
		"lab":
			# Pipes across the top, round flasks on benches at the sides.
			for k in 2:
				var y := -320.0 - k * 90.0
				_mid.draw_line(Vector2(-1400, y), Vector2(STAGE.x + 1400, y), ink, 46.0)
				_mid.draw_line(Vector2(-1400, y), Vector2(STAGE.x + 1400, y), col.lightened(0.1 * k), 36.0)
				_mid.draw_line(Vector2(-1400, y - 8), Vector2(STAGE.x + 1400, y - 8), Color(1, 1, 1, 0.25), 6.0)
			for sx: float in side:
				Toon.shape(_mid, Toon.rect_pts(Rect2(sx - 220, h - 40, 440, 40)), col.darkened(0.2), ink, 4.0, 10.0)
				for j in 2:
					var fc := Vector2(sx - 90 + j * 180, h - 130)
					Toon.shape(_mid, Toon.ellipse(fc, Vector2(70, 80)), Color(acc, 0.85), ink, 5.0, 20.0)
					Toon.shape(_mid, Toon.rect_pts(Rect2(fc + Vector2(-20, -170), Vector2(40, 100))), Color(1, 1, 1, 0.6), ink, 4.0, 0.0)
		"harbour":
			# Houses on stilts at the sides, boats with masts in front of the sea.
			for sx: float in side:
				var hw := 300.0
				var hb := h + 60.0
				Toon.shape(_mid, Toon.rect_pts(Rect2(sx - hw / 2.0, hb - 360, hw, 360)), [Color("ffb3a7"), Color("ffe08a"), Color("9ad1ff")][int(sx) % 3 if sx > 0 else (level_seed % 3)], ink, 5.0, 26.0)
				Toon.shape(_mid, PackedVector2Array([Vector2(sx - hw / 2.0 - 30, hb - 360), Vector2(sx + hw / 2.0 + 30, hb - 360), Vector2(sx, hb - 520)]), acc, ink, 5.0, 20.0)
				Toon.shape(_mid, Toon.rrect(Rect2(sx - 50, hb - 250, 100, 120), 50), Color("fdfaf1"), ink, 4.0, 10.0)
			var bx := STAGE.x * (0.25 + 0.5 * float((level_seed * 3) % 7) / 7.0)
			Toon.shape(_mid, PackedVector2Array([Vector2(bx - 190, h + 40), Vector2(bx + 190, h + 40), Vector2(bx + 130, h + 130), Vector2(bx - 130, h + 130)]), Color("fdfaf1"), ink, 5.0, 16.0)
			_mid.draw_line(Vector2(bx, h + 40), Vector2(bx, h - 340), ink, 8.0)
			Toon.shape(_mid, PackedVector2Array([Vector2(bx + 8, h - 330), Vector2(bx + 8, h - 20), Vector2(bx + 200, h - 40)]), Color(1, 1, 1, 0.92), ink, 4.0, 16.0)
		"site":
			# A crane per level (side picked by the seed), steel girders and safety stripes.
			var cx: float = side[level_seed % 2]
			var top := -800.0
			for k in 14:
				var y0 := h - k * 120.0
				if y0 < top:
					break
				_mid.draw_line(Vector2(cx - 50, y0), Vector2(cx + 50, y0 - 120), ink, 6.0)
				_mid.draw_line(Vector2(cx + 50, y0), Vector2(cx - 50, y0 - 120), ink, 6.0)
			Toon.shape(_mid, Toon.rect_pts(Rect2(cx - 60, top, 14, h - top)), acc, ink, 4.0, 0.0)
			Toon.shape(_mid, Toon.rect_pts(Rect2(cx + 46, top, 14, h - top)), acc, ink, 4.0, 0.0)
			var dir := 1.0 if cx < 0 else -1.0
			Toon.shape(_mid, Toon.rect_pts(Rect2(minf(cx, cx + dir * 900), top - 40, 900, 40)), acc, ink, 5.0, 10.0)
			for k in 9:
				_mid.draw_line(Vector2(cx + dir * (k * 100), top - 40), Vector2(cx + dir * (k * 100 + 100), top), ink, 4.0)
			var hook := Vector2(cx + dir * 700, top)
			_mid.draw_line(hook, hook + Vector2(0, 360), ink, 4.0)
			Toon.shape(_mid, Toon.rect_pts(Rect2(hook + Vector2(-80, 360), Vector2(160, 50))), Color("ff8a3d"), ink, 4.0, 10.0)
			var other: float = side[(level_seed + 1) % 2]
			for k in 4:
				Toon.shape(_mid, Toon.rect_pts(Rect2(other - 200, h - 60 - k * 70, 400, 50)), col.lightened(0.15 * (k % 2)), ink, 4.0, 10.0)
		"castle":
			for sx: float in side:
				var tw := 240.0
				Toon.shape(_mid, Toon.rect_pts(Rect2(sx - tw / 2.0, h - 900, tw, 1000)), col, ink, 5.0, 30.0)
				for k in 4:
					Toon.shape(_mid, Toon.rect_pts(Rect2(sx - tw / 2.0 + k * 66 - 6, h - 960, 48, 60)), col, ink, 5.0, 10.0)
				Toon.shape(_mid, PackedVector2Array([Vector2(sx - tw / 2.0 - 30, h - 960), Vector2(sx + tw / 2.0 + 30, h - 960), Vector2(sx, h - 1220)]), acc.darkened(0.25), ink, 5.0, 20.0)
				_mid.draw_line(Vector2(sx, h - 1220), Vector2(sx, h - 1340), ink, 5.0)
				Toon.shape(_mid, PackedVector2Array([Vector2(sx, h - 1340), Vector2(sx + 90, h - 1310), Vector2(sx, h - 1280)]), Color("ff6b8a"), ink, 3.0, 0.0)
				Toon.shape(_mid, Toon.rrect(Rect2(sx - 40, h - 700, 80, 120), 40), theme["sun"].darkened(0.1), ink, 4.0, 6.0)
			# Clock face over the stage top.
			var ck := Vector2(STAGE.x / 2.0 + float(level_seed % 3 - 1) * 260.0, -360)
			Toon.circle(_mid, ck, 150.0, Color("fdf3d6"), ink, 7.0)
			for i in 12:
				_mid.draw_line(ck + Vector2.from_angle(TAU * i / 12.0) * 118, ck + Vector2.from_angle(TAU * i / 12.0) * 138, ink, 5.0)
		"sky":
			# Space-station modules with portholes at the sides.
			for sx: float in side:
				Toon.shape(_mid, Toon.rrect(Rect2(sx - 190, 300, 380, 700), 80), Color("dfe3ff"), ink, 5.0, 40.0)
				for k in 3:
					Toon.circle(_mid, Vector2(sx, 440 + k * 200), 48.0, Color(theme["accent"], 0.8), ink, 5.0)
				_mid.draw_line(Vector2(sx, 300), Vector2(sx, -300), ink, 10.0)
				Toon.shape(_mid, Toon.rect_pts(Rect2(sx - 260, -340, 520, 70)), Color("4d6bff"), ink, 5.0, 10.0)


func _draw_near() -> void:
	var r := Rect2(Vector2.ZERO, STAGE)
	var g: Color = theme["ground"]
	var ink := _ink()
	# Ground below the stage, cel banded.
	var gy := STAGE.y + 40.0
	if theme["kind"] != "harbour":
		Toon.vgrad(_near, Rect2(-MARGIN, gy, STAGE.x + MARGIN * 2.0, MARGIN), g, g.darkened(0.25))
		_near.draw_line(Vector2(-MARGIN, gy), Vector2(STAGE.x + MARGIN, gy), ink, 5.0)
		_near.draw_rect(Rect2(-MARGIN, gy + 4, STAGE.x + MARGIN * 2.0, 18), Color(g.lightened(0.25), 0.8))
		if theme["kind"] in ["workshop", "castle"]:
			var k := 0
			var x := -MARGIN
			while x < STAGE.x + MARGIN:
				_near.draw_line(Vector2(x, gy + 22), Vector2(x, gy + MARGIN), Color(ink, 0.25), 3.0)
				x += 160.0 + float(k % 3) * 20.0
				k += 1
	else:
		# Wooden dock over the water.
		Toon.shape(_near, Toon.rect_pts(Rect2(-MARGIN, gy, STAGE.x + MARGIN * 2.0, 90)), Color("c48a55"), ink, 5.0, 18.0)
		var x := -MARGIN
		while x < STAGE.x + MARGIN:
			_near.draw_line(Vector2(x, gy), Vector2(x, gy + 90), Color(ink, 0.4), 3.0)
			Toon.shape(_near, Toon.rect_pts(Rect2(x + 40, gy + 90, 40, 300)), Color("8f5c33"), ink, 4.0, 8.0)
			x += 180.0
	# Stage frame: a bold cel frame so the play area always reads as the play area.
	# Outlines only (filled=false): the stage itself stays see-through to the scenery.
	_near.draw_rect(Rect2(r.position + Vector2(14, 22), r.size).grow(13), Color(0, 0, 0, 0.16), false, 26.0)
	_near.draw_rect(r.grow(13), ink, false, 26.0)
	_near.draw_rect(r.grow(13), Color(theme["accent"]).darkened(0.1), false, 13.0)
	_near.draw_rect(Rect2(r.position - Vector2(16, 16), Vector2(r.size.x + 32, 5)), Color(1, 1, 1, 0.4))
	for c in [r.position + Vector2(-13, -13), Vector2(r.end.x + 13, r.position.y - 13), Vector2(r.position.x - 13, r.end.y + 13), r.end + Vector2(13, 13)]:
		_near.draw_circle(c, 9.0, ink)
		_near.draw_circle(c, 6.0, Color("fdfaf1"))


func _draw_wash() -> void:
	var r := Rect2(Vector2.ZERO, STAGE)
	# The scenery shows through a light wash: soft enough that bold-outlined parts always pop.
	_wash.draw_rect(r, Color(theme["wash"], 0.5))
	# Lower part brighter (where most machines stand).
	Toon.vgrad(_wash, Rect2(0, STAGE.y * 0.55, STAGE.x, STAGE.y * 0.45), Color(theme["wash"], 0.0), Color(theme["wash"], 0.3))
	if not building:
		return
	var col := Color(theme["ink"], 0.07)
	var major := Color(theme["ink"], 0.13)
	var x := 0.0
	var k := 0
	while x <= STAGE.x + 0.5:
		_wash.draw_line(Vector2(x, 0), Vector2(x, STAGE.y), major if k % 4 == 0 else col, 2.0 if k % 4 == 0 else 1.2)
		x += CELL
		k += 1
	var y := 0.0
	k = 0
	while y <= STAGE.y + 0.5:
		_wash.draw_line(Vector2(0, y), Vector2(STAGE.x, y), major if k % 4 == 0 else col, 2.0 if k % 4 == 0 else 1.2)
		y += CELL
		k += 1


# ------------------------------------------------------------------ moving bits

func _draw_life() -> void:
	var kind: String = theme["kind"]
	var acc: Color = theme["accent"]
	for i in _life_specs.size():
		var s: Dictionary = _life_specs[i]
		var p: Vector2 = s["p"]
		var ph: float = s["ph"] + _t * 1.3 * s["s"]
		var inside := Rect2(Vector2.ZERO, STAGE).has_point(p)
		var a := 0.35 if inside else 0.9  # quieter over the stage
		match kind:
			"lab":
				var rise := fposmod(_t * 40.0 * s["s"] + s["ph"] * 100.0, 300.0)
				_life.draw_circle(p - Vector2(0, rise), 8.0 * s["s"], Color(acc, a * (1.0 - rise / 300.0)))
			"harbour":
				if p.y > _horizon():
					_life.draw_arc(p + Vector2(sin(ph) * 20.0, 0), 22.0 * s["s"], PI * 1.1, PI * 1.9, 8, Color(1, 1, 1, a), 4.0)
				else:
					var g := p + Vector2(fposmod(_t * 30.0 * s["s"], 900.0) - 450.0, sin(ph) * 20.0)
					var flap := sin(ph * 4.0) * 10.0
					_life.draw_polyline(PackedVector2Array([g + Vector2(-22, -flap), g, g + Vector2(22, -flap)]), Color(_ink(), a), 4.0)
			"sky":
				Toon.sparkle(_life, p, 10.0 + 6.0 * sin(ph), Color(1, 1, 1, a * (0.5 + 0.5 * sin(ph))))
			"site":
				if i < 4:
					var y := fposmod(_t * 25.0 * s["s"] + s["ph"] * 80.0, 500.0)
					_life.draw_circle(p + Vector2(sin(ph) * 30.0, -y), 10.0 + y * 0.04, Color(theme["cloud"], a * 0.6 * (1.0 - y / 500.0)))
			"castle":
				if i < 6:
					Toon.sparkle(_life, p, 8.0 + 4.0 * sin(ph), Color(acc, a * (0.4 + 0.6 * absf(sin(ph)))))
			_:
				if i < 8:
					# Dust motes in the attic light.
					_life.draw_circle(p + Vector2(sin(ph) * 30.0, cos(ph * 0.7) * 20.0), 3.0 * s["s"], Color(theme["sun"], a * 0.8))


func _draw_fx() -> void:
	if _fx_kind == "" or _fx_t >= 1.0:
		return
	var r := Rect2(Vector2.ZERO, STAGE)
	var c := STAGE / 2.0
	var t := _fx_t
	match _fx_kind:
		"win":
			# Anime burst: rotating rays from the stage centre, then sparkles everywhere.
			var a := (1.0 - t) * 0.5
			for i in 18:
				var ang := TAU * i / 18.0 + t * 0.8
				var p1 := c + Vector2.from_angle(ang - 0.05) * 2400.0
				var p2 := c + Vector2.from_angle(ang + 0.05) * 2400.0
				_fx.draw_colored_polygon(PackedVector2Array([c, p1, p2]), Color(theme["sun"], a * 0.6))
			for i in 24:
				var p := Vector2(fposmod(i * 271.0, STAGE.x + 400) - 200, fposmod(i * 389.0, STAGE.y + 400) - 200)
				Toon.sparkle(_fx, p, 30.0 * sin(t * PI) * (0.6 + 0.4 * float(i % 3)), Color(1, 1, 1, (1.0 - t)))
		"lose":
			_fx.draw_rect(r.grow(MARGIN), Color(theme["ink"], 0.28 * sin(t * PI)))
			# Gloom lines (anime "shock" stripes) down the stage.
			for i in 14:
				var x := float(i) * STAGE.x / 13.0
				_fx.draw_line(Vector2(x, -200), Vector2(x, -200 + 900.0 * t), Color(theme["ink"], 0.18 * (1.0 - t)), 6.0)
		"chain":
			_fx.draw_arc(c, 200.0 + 900.0 * t, 0, TAU, 48, Color(theme["accent"], 0.5 * (1.0 - t)), 18.0 * (1.0 - t) + 2.0)
		"boom":
			_fx.draw_rect(r.grow(MARGIN), Color(1, 1, 1, 0.55 * (1.0 - t)))
		"start":
			_fx.draw_rect(r, Color(theme["accent"], 0.18 * (1.0 - t)))
