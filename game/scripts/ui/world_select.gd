extends Control
## WorldSelect — the campaign MAP (M5 polish request): a blueprint sheet with a marble-run track
## winding through every level, like a Mario world map but built from engineering parts.
##
##   * Levels are gears on the track (green = solved, yellow pulse = next to play, world colour =
##     unlocked, grey bolt = locked). Each is a Button named "Level<n>" (the flow test taps them).
##   * The track is BUILT (brass rails on wooden sleepers) up to the current level and only drawn as
##     dashed blueprint lines beyond it: progress literally constructs the track.
##   * A marble sits on the current level. After a solve it rolls along the rails to the next gear
##     while the new section of track gets built behind it.
##   * Each world has its own animated physics decor: pendulum, meshing gears, Newton's cradle,
##     pulley with a bobbing counterweight.
##   * Top: title, solved count, Settings; below it Daily and Sandbox (and Friends when the console turns
##     friends on). Music: "map" (soothing).
##   * ART pass (items 29, 30, 2026-12-18): each world is a themed, cel-shaded scene (WorldThemes, the same
##     palette as that world's level backdrops) instead of one blueprint sheet. Every world opens with a
##     story card (hero Pip vs the rival Vanta Krook) and ends at Krook's lair, a boss marker beside the
##     world's last gear. Solved gears show their 1 to 3 stars (Stars.for_level, the server's rule) and
##     each world's plate shows its star total.

const C_INK := Color("1f1a2e")
const C_RAIL := Color("e0b44c")
const C_SLEEPER := Color("8a5a2f")
const C_SOLVED := Color("7bd389")
const C_CURRENT := Color("ffd43b")
const C_LOCK := Color("8d8aa8")
const TOP_H := 160.0
const ACTIONS_H := 160.0
const STEP_Y := 210.0
const WORLD_GAP := 220.0
const NODE_R := 64.0
const STORY_H := 170.0  # room under a world's plate for its story card
const C_BOSS := Color("b04ad1")
const C_BOSS_EYE := Color("ff3355")
const C_STAR := Color("ffd43b")

var _scroll: ScrollContainer
var _canvas: Control
var _curve := Curve2D.new()
var _nodes: Dictionary = {}  # level number -> Vector2 (canvas coords)
var _offsets: Dictionary = {}  # level number -> curve offset
var _world_bands: Array = []  # [{number, name, y0, y1}]
var _current := 1
var _marble_off := 0.0  # curve offset of the marble
var _built_off := 0.0  # track is built up to here
var _t := 0.0
var _anim: Tween
var _cum: PackedFloat32Array = []  # distance along the track at each baked point
var _marble_layer: Control
var _overlay: Control  # track, plates, story cards, lairs, decor: redrawn at the paced rate
var _stars: Dictionary = {}  # level number -> stars (0 = not solved), read once
var _plan_col := Color(0.12, 0.1, 0.18, 0.35)  # decor line colour for the band being drawn
var _band_bg := Color.WHITE


func _ready() -> void:
	App.audio.play_music("map")
	App.attempts_granted.connect(func(n: int) -> void:
		if is_inside_tree():
			_toast("You got %s for free!" % Words.count(n, "attempt")))
	var bg := ColorRect.new()
	bg.color = WorldThemes.for_world(1)["sky"][0]
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_build_top()
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scroll.offset_top = TOP_H + ACTIONS_H
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_canvas = Control.new()
	_canvas.name = "MapCanvas"
	_canvas.mouse_filter = Control.MOUSE_FILTER_PASS
	_canvas.draw.connect(_draw_map)  # the scenery: static, drawn once
	_scroll.add_child(_canvas)
	_overlay = Control.new()
	_overlay.name = "MapOverlay"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	_canvas.add_child(_overlay)
	_layout()
	_current = _current_level()
	# Arriving from a solve: the marble starts on the gear it left and rolls to the new one.
	var prev: int = App.map_last_node
	_marble_off = _offsets.get(_current, 0.0)
	_built_off = _marble_off
	if prev > 0 and prev < _current and _offsets.has(prev):
		_marble_off = _offsets[prev]
		_built_off = _marble_off
		_roll_to(_current)
	App.map_last_node = _current
	_scroll_to(_marble_off, false)
	_drawer = BoardDrawer.new()
	add_child(_drawer)
	_toast_lbl = UiKit.label("", 36, UiKit.INK)
	var ts := UiKit.style(Color("ffd43b"), 30)
	_toast_lbl.add_theme_stylebox_override("normal", ts)
	_toast_lbl.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast_lbl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast_lbl.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toast_lbl.offset_bottom = -60
	_toast_lbl.visible = false
	add_child(_toast_lbl)
	_economy_on_arrival.call_deferred()


var _drawer: BoardDrawer
var _toast_lbl: Label


## On the map: claim the daily login bonus (shown as a toast) and keep the campaign board up to date.
func _economy_on_arrival() -> void:
	if App.flow_test or App.settings.base_url() == "":
		return
	var pr := App.save.board_progress()
	App.api.post_json("/progress", {"device_id": App.settings.device_id, "solved": pr["solved"], "parts": pr["parts"],
		"name": App.settings.name, "country": Settings.country()})
	if not App.economy.cfg.has("features"):
		await App.economy_changed
	if not is_inside_tree() or not App.economy.on("daily_bonus"):
		return
	if not App.wallet.synced:
		await App.wallet.sync()
	if App.wallet.bonus_today or not is_inside_tree():
		return
	var r: Dictionary = await App.wallet.claim_bonus()
	if r["ok"] and is_inside_tree():
		var st := int(App.wallet.streak)
		_toast("Daily bonus: +%d coins%s" % [int(r.get("coins_added", 0)), (" · day %d streak" % st) if st > 1 else ""])
		App.audio.sfx("goal")


func _toast(t: String) -> void:
	_toast_lbl.text = "  " + t + "  "
	_toast_lbl.visible = true
	_toast_lbl.modulate.a = 1.0
	var tw := create_tween()
	tw.tween_interval(2.6)
	tw.tween_property(_toast_lbl, "modulate:a", 0.0, 0.5)
	tw.tween_callback(func() -> void: _toast_lbl.visible = false)


func _build_top() -> void:
	var top := PanelContainer.new()
	var st := StyleBoxFlat.new()
	st.bg_color = UiKit.PANEL
	st.content_margin_left = 32
	st.content_margin_top = 20
	st.content_margin_bottom = 20
	top.add_theme_stylebox_override("panel", st)
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size.y = TOP_H
	add_child(top)
	var h := HBoxContainer.new()
	top.add_child(h)
	var title := UiKit.label("Tinker", 64, UiKit.PANEL_TXT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(title)
	var solved := UiKit.label("%d / %d solved" % [App.save.solved_count(), Campaign.level_count()], 32, Color(UiKit.PANEL_TXT, 0.8))
	solved.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(solved)
	h.add_child(CoinChip.make(112))
	# The shop (tries, hints, coins), as a plain button too: the coin chip alone was not found.
	var shop := UiKit.button("Shop", Color("ffd43b"), UiKit.INK, 112)
	shop.add_theme_font_size_override("font_size", 28)
	shop.name = "ShopButton"
	shop.pressed.connect(func() -> void: ShopPanel.open(get_tree().current_scene))
	shop.visible = App.economy.on("coins")
	App.economy_changed.connect(func() -> void:
		if is_instance_valid(shop):
			shop.visible = App.economy.on("coins"))
	h.add_child(shop)
	var gear := UiKit.button("Settings", UiKit.MUTED, UiKit.PANEL_TXT, 112)
	gear.add_theme_font_size_override("font_size", 28)
	gear.name = "SettingsButton"
	gear.pressed.connect(func() -> void: App.open_settings())
	h.add_child(gear)
	var pad := Control.new()
	pad.custom_minimum_size.x = 16
	h.add_child(pad)

	var actions := HBoxContainer.new()
	actions.set_anchors_preset(Control.PRESET_TOP_WIDE)
	actions.offset_top = TOP_H + 14
	actions.offset_left = 24
	actions.offset_right = -24
	actions.custom_minimum_size.y = ACTIONS_H - 28
	actions.add_theme_constant_override("separation", 20)
	add_child(actions)
	actions.add_child(_daily_button())
	var sb := UiKit.button("Sandbox", Color("6ec6ff"), UiKit.INK, ACTIONS_H - 28)
	sb.name = "SandboxButton"
	sb.custom_minimum_size.x = 300
	sb.pressed.connect(func() -> void: App.open_sandbox())
	actions.add_child(sb)
	# Server work hook 1 (docs/SERVER_WORK_HOOKS.md): Friends, only when the console turns it on.
	if App.economy.social_on("friends"):
		var fr := UiKit.button("Friends", Color("ffd43b"), UiKit.INK, ACTIONS_H - 28)
		fr.name = "FriendsButton"
		fr.custom_minimum_size.x = 260
		fr.pressed.connect(func() -> void: FriendsPanel.open(get_tree().current_scene))
		actions.add_child(fr)


func _daily_button() -> Button:
	var today := DailyStore.today_utc()
	var done := App.daily_store.is_submitted(today)
	var streak := App.daily_store.streak()
	var label := "Daily · %s" % ("see board" if done else "play today's")
	if streak > 0:
		label += "\nstreak %d" % streak
	var b := UiKit.button(label, UiKit.ACCENT if not done else UiKit.GO, UiKit.INK, ACTIONS_H - 28)
	b.name = "DailyButton"
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void:
		b.disabled = true
		b.text = "Loading…"
		var err: String = await App.open_daily()
		if err != "":
			b.disabled = false
			b.text = err)
	return b


# ------------------------------------------------------------------ layout

func _layout() -> void:
	var w := get_viewport_rect().size.x
	var y := 150.0
	var i := 0
	_curve.clear_points()
	_curve.bake_interval = 6.0
	var pts: Array = []
	for wd in Campaign.worlds():
		var wn := int(wd["number"])
		var band := {"number": wn, "name": str(wd["name"]), "y0": y - 110.0, "theme": WorldThemes.for_world(wn),
			"stars": 0, "max": 0, "last": 0}
		y += WORLD_GAP * (0.0 if i == 0 else 0.35) + STORY_H
		for l in wd["levels"]:
			var n := int(l["number"])
			band["last"] = n
			band["max"] += 3
			var best := App.save.best(n)
			var st := 0
			if bool(best.get("solved", false)):
				st = Stars.for_level(n, int(best.get("best_parts", 0)))
			_stars[n] = st
			band["stars"] += st
			var x := w * 0.5 + w * 0.27 * sin(i * 0.95)
			var p := Vector2(x, y + 90.0)
			_nodes[n] = p
			pts.append([n, p])
			y += STEP_Y
			i += 1
		band["y1"] = y + 30.0
		_world_bands.append(band)
		y += WORLD_GAP * 0.65
	# Smooth curve: tangent at each node points from the previous to the next node.
	for k in pts.size():
		var p: Vector2 = pts[k][1]
		var prev: Vector2 = pts[k - 1][1] if k > 0 else p - Vector2(0, STEP_Y)
		var next: Vector2 = pts[k + 1][1] if k < pts.size() - 1 else p + Vector2(0, STEP_Y)
		var tan := (next - prev) * 0.28
		_curve.add_point(p, -tan, tan)
	for pair in pts:
		_offsets[pair[0]] = _curve.get_closest_offset(pair[1])
	_canvas.custom_minimum_size = Vector2(w, y + 200.0)
	_overlay.size = _canvas.custom_minimum_size
	# Each world's scenery runs from its top to the next world's top, so the map has no gaps.
	for k in _world_bands.size():
		_world_bands[k]["bg0"] = 0.0 if k == 0 else float(_world_bands[k]["y0"]) - 60.0
		_world_bands[k]["bg1"] = float(_world_bands[k + 1]["y0"]) - 60.0 if k < _world_bands.size() - 1 else y + 200.0
	for pair in pts:
		_canvas.add_child(_level_node(pair[0], pair[1]))
	# Baked points are not exactly bake_interval apart: measure the real distance along the track.
	var baked := _curve.get_baked_points()
	_cum.resize(baked.size())
	var acc := 0.0
	for k in baked.size():
		if k > 0:
			acc += baked[k].distance_to(baked[k - 1])
		_cum[k] = acc
	# The marble rolls above the gears, so it gets its own layer (added last = drawn on top).
	_marble_layer = Control.new()
	_marble_layer.name = "MarbleLayer"
	_marble_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marble_layer.size = _canvas.custom_minimum_size
	_marble_layer.draw.connect(func() -> void: _draw_marble(_marble_layer))
	_canvas.add_child(_marble_layer)


func _current_level() -> int:
	var count := Campaign.level_count()
	for n in range(1, count + 1):
		if Campaign.is_unlocked(n, App.save) and not App.save.is_solved(n):
			return n
	return count


func _level_node(number: int, at: Vector2) -> Button:
	var unlocked := Campaign.is_unlocked(number, App.save)
	var best := App.save.best(number)
	var solved := bool(best.get("solved", false))
	var b := Button.new()
	b.name = "Level%d" % number
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = not unlocked
	b.size = Vector2(NODE_R * 2.4, NODE_R * 2.4)
	b.position = at - b.size / 2.0
	for k in ["normal", "hover", "pressed", "disabled", "focus"]:
		b.add_theme_stylebox_override(k, StyleBoxEmpty.new())
	b.tooltip_text = str(Campaign.entry(number).get("title", ""))
	var face := Control.new()
	face.name = "Gear"
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	face.size = b.size
	face.draw.connect(func() -> void: _draw_gear(face, number, unlocked, solved))
	b.add_child(face)
	if solved:
		var parts := int(best["best_parts"])
		b.tooltip_text += "\nBest: %d part%s · %d star%s" % [parts, "" if parts == 1 else "s", int(_stars.get(number, 0)), "" if int(_stars.get(number, 0)) == 1 else "s"]
	b.pressed.connect(func() -> void: App.open_level(number))
	return b


# ------------------------------------------------------------------ animation

func _process(delta: float) -> void:
	_t += delta
	if not FramePacer.anim():
		return  # decor is visual only: paced (FramePacer) so an idle map does not heat the phone
	_overlay.queue_redraw()
	if _marble_layer:
		_marble_layer.queue_redraw()
	for c in _canvas.get_children():
		var g := c.get_node_or_null("Gear")
		if g:
			g.queue_redraw()


func _roll_to(number: int) -> void:
	var target: float = _offsets[number]
	if _anim and _anim.is_valid():
		_anim.kill()
	_anim = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_anim.tween_interval(0.5)
	_anim.tween_method(func(v: float) -> void:
		_marble_off = v
		_built_off = maxf(_built_off, v + 30.0)
		_scroll_to(v, false), _marble_off, target, 1.8)
	_anim.tween_callback(func() -> void:
		_built_off = target
		App.audio.sfx("place")
		App.audio.buzz(18))


func _scroll_to(off: float, _smooth: bool) -> void:
	var p := _curve.sample_baked(off)
	var view_h := get_viewport_rect().size.y - TOP_H - ACTIONS_H
	var target := int(clampf(p.y - view_h * 0.55, 0.0, maxf(0.0, _canvas.custom_minimum_size.y - view_h)))
	_scroll.set_deferred("scroll_vertical", target)


# ------------------------------------------------------------------ drawing

func _draw_map() -> void:
	# The scenery of every world, drawn once (static). Moving bits live in _draw_overlay.
	for band in _world_bands:
		_draw_band_scenery(_canvas, band)


func _draw_overlay() -> void:
	var c := _overlay
	for band in _world_bands:  # decor under the track
		_draw_band_decor(c, band)
	_draw_track(c)
	for band in _world_bands:  # plates, story cards and lairs over the rails, so nothing is crossed out
		_draw_world_band(c, band)


## A world's backdrop on the map: its sky, sun, a skyline in its own style and a ground strip, all in
## the palette its levels use (WorldThemes), cel-shaded with bold outlines.
func _draw_band_scenery(c: Control, band: Dictionary) -> void:
	var th: Dictionary = band["theme"]
	var w := c.custom_minimum_size.x
	var y0: float = band["bg0"]
	var y1: float = band["bg1"]
	var sky: Array = th["sky"]
	var ink: Color = th["ink"]
	# Sky: top colour to horizon colour, in 600 px slices so long bands stay cheap to cull.
	var h := y1 - y0
	var y := y0
	while y < y1:
		var t0 := (y - y0) / h
		var t1 := minf(y + 600.0, y1)
		Toon.vgrad(c, Rect2(0, y, w, t1 - y), (sky[0] as Color).lerp(sky[1], t0), (sky[0] as Color).lerp(sky[1], (t1 - y0) / h))
		y = t1
	# Sun or moon.
	var sun := Vector2(w * (0.78 if int(band["number"]) % 2 == 1 else 0.22), y0 + 260.0)
	Toon.glow(c, sun, 220.0, Color(th["sun"], 0.35), 5)
	c.draw_circle(sun, 70.0, th["sun"])
	# Skyline along the bottom of the band, in the world's own style.
	var base := y1 - 40.0
	var far: Color = th["far"]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(["map", band["number"]])
	var x := -40.0
	match str(th["kind"]):
		"harbour", "castle":
			# Hills (harbour) or castle towers on hills.
			var pts := PackedVector2Array([Vector2(-20, base + 60)])
			while x < w + 60:
				pts.append(Vector2(x, base - rng.randf_range(80, 220)))
				x += rng.randf_range(140, 220)
			pts.append(Vector2(w + 20, base + 60))
			Toon.shape(c, pts, far, Color(ink, 0.6), 4.0, 14.0, false)
			if th["kind"] == "castle":
				for k in 2:
					var tx := w * (0.2 + 0.6 * k)
					Toon.shape(c, Toon.rect_pts(Rect2(tx - 40, base - 330, 80, 300)), far.darkened(0.1), Color(ink, 0.6), 4.0, 14.0)
					Toon.shape(c, PackedVector2Array([Vector2(tx - 56, base - 330), Vector2(tx + 56, base - 330), Vector2(tx, base - 430)]), Color(th["accent"]).darkened(0.2), Color(ink, 0.6), 4.0, 10.0)
		"sky":
			for k in 7:
				var sp := Vector2(rng.randf_range(0, w), rng.randf_range(y0 + 80, y1 - 120))
				Toon.sparkle(c, sp, rng.randf_range(8, 16), Color(1, 1, 1, 0.8))
			Toon.shape(c, Toon.ellipse(Vector2(w * 0.5, base + 420), Vector2(w * 0.9, 480), 40), far, Color(ink, 0.6), 4.0, 20.0, false)
		_:
			# Rooftops (workshop), tanks (lab), tower blocks (site).
			while x < w + 60:
				var bw := rng.randf_range(90, 150)
				var bh := rng.randf_range(140, 300)
				var r := Rect2(x, base - bh, bw, bh + 60)
				if th["kind"] == "lab":
					Toon.shape(c, Toon.rrect(r, bw * 0.45), far, Color(ink, 0.55), 4.0, 14.0)
					c.draw_line(Vector2(x + bw * 0.5, base - bh + 30), Vector2(x + bw * 0.5, base), Color(th["accent"], 0.5), 8.0)
				else:
					Toon.shape(c, Toon.rect_pts(r), far, Color(ink, 0.55), 4.0, 14.0)
					if th["kind"] == "workshop":
						Toon.shape(c, PackedVector2Array([Vector2(x - 8, base - bh), Vector2(x + bw + 8, base - bh), Vector2(x + bw * 0.5, base - bh - 60)]), far.darkened(0.15), Color(ink, 0.55), 4.0, 8.0)
					for wy in range(int(base - bh + 30), int(base - 20), 56):
						c.draw_rect(Rect2(x + 18, wy, 20, 24), Color(th["sun"], 0.7))
						c.draw_rect(Rect2(x + bw - 38, wy, 20, 24), Color(th["sun"], 0.7))
				x += bw + rng.randf_range(10, 40)
	# Ground strip, then a soft fade into the next world.
	Toon.vgrad(c, Rect2(0, base, w, y1 - base), th["ground"], Color(th["ground"]).darkened(0.2))
	c.draw_line(Vector2(0, base), Vector2(w, base), ink, 4.0)
	# Clouds (static here; the level backdrops are the ones that drift).
	for k in 3:
		var cp := Vector2(rng.randf_range(80, w - 80), y0 + rng.randf_range(120, maxf(140.0, (y1 - y0) * 0.6)))
		Toon.cloud(c, cp, rng.randf_range(140, 220), th["cloud"], Color(ink).lerp(th["cloud"], 0.5))


func _draw_band_decor(c: Control, band: Dictionary) -> void:
	var th: Dictionary = band["theme"]
	_plan_col = Color(th["ink"], 0.4)
	_band_bg = (th["sky"] as Array)[1]
	var w := _canvas.custom_minimum_size.x
	var mid_y: float = (band["y0"] + band["y1"]) / 2.0
	match (int(band["number"]) - 1) % 4:
		0:
			_decor_pendulum(c, Vector2(w * 0.1, band["y0"] + 330))
			_decor_crates(c, Vector2(w * 0.9, mid_y + 260))
		1:
			_decor_gears(c, Vector2(w * 0.9, band["y0"] + 390))
			_decor_pipes(c, Vector2(w * 0.07, mid_y + 200))
		2:
			_decor_cradle(c, Vector2(w * 0.12, band["y0"] + 350))
			_decor_cheese(c, Vector2(w * 0.9, mid_y + 240))
		_:
			_decor_pulley(c, Vector2(w * 0.9, band["y0"] + 300))
			_decor_gears(c, Vector2(w * 0.1, mid_y + 220))


func _draw_world_band(c: Control, band: Dictionary) -> void:
	var th: Dictionary = band["theme"]
	var col: Color = Color(th["mid"])
	var ink: Color = th["ink"]
	var w := _canvas.custom_minimum_size.x
	var font := ThemeDB.fallback_font
	# Riveted name plate with the world's star total.
	var text := "World %d · %s" % [band["number"], band["name"]]
	var stars_txt := "%d/%d" % [band["stars"], band["max"]]
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x
	var sw := font.get_string_size(stars_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x + 52.0
	var plate := Rect2(Vector2((w - tw - sw) / 2.0 - 40, band["y0"] + 14), Vector2(tw + sw + 96, 70))
	c.draw_rect(Rect2(plate.position + Vector2(6, 10), plate.size), Color(0, 0, 0, 0.18))
	Toon.shape(c, Toon.rrect(plate, 18), col, ink, 6.0, 10.0)
	for p in [plate.position + Vector2(16, 16), Vector2(plate.end.x - 16, plate.position.y + 16), Vector2(plate.position.x + 16, plate.end.y - 16), plate.end - Vector2(16, 16)]:
		c.draw_circle(p, 6.0, ink)
		c.draw_circle(p, 4.0, Color("e8e1d4"))
	c.draw_string_outline(font, plate.position + Vector2(40, 48), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 38, 8, ink)
	c.draw_string(font, plate.position + Vector2(40, 48), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 38, Color("fdfaf1"))
	var sp := plate.position + Vector2(40 + tw + 34, 35)
	_draw_star(c, sp, 20.0, C_STAR, ink, true)
	c.draw_string_outline(font, sp + Vector2(28, 12), stars_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 32, 8, ink)
	c.draw_string(font, sp + Vector2(28, 12), stars_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 32, C_STAR)
	_draw_story_card(c, band)
	if int(band["last"]) > 0 and _nodes.has(int(band["last"])):
		_draw_lair(c, band)


## The story beat for this world: a speech card from Pip (WorldThemes story line).
func _draw_story_card(c: Control, band: Dictionary) -> void:
	var th: Dictionary = band["theme"]
	var ink: Color = th["ink"]
	var w := _canvas.custom_minimum_size.x
	var font := ThemeDB.fallback_font
	var fs := 30
	var card := Rect2(Vector2(w * 0.05, band["y0"] + 104), Vector2(w * 0.9, STORY_H - 34))
	c.draw_rect(Rect2(card.position + Vector2(6, 10), card.size), Color(0, 0, 0, 0.15))
	Toon.shape(c, Toon.rrect(card, 26), Color("fffdf6"), ink, 5.0, 0.0, false)
	# Pip's badge on the left: teal hair tuft and goggles, so the card reads as the hero talking.
	var bc := card.position + Vector2(62, card.size.y * 0.5)
	Toon.circle(c, bc, 42.0, Color("2fd1c1"), ink, 4.0, 6.0)
	c.draw_circle(bc + Vector2(0, 8), 30.0, Color("ffd9bf"))
	for s: float in [-1.0, 1.0]:
		c.draw_circle(bc + Vector2(s * 13, -14), 11.0, ink)
		c.draw_circle(bc + Vector2(s * 13, -14), 7.0, Color("7fe3ff"))
		c.draw_circle(bc + Vector2(s * 11, 8), 4.0, ink)
	c.draw_arc(bc + Vector2(0, 14), 9.0, 0.3, PI - 0.3, 8, ink, 3.0)
	var tx := card.position.x + 122.0
	c.draw_multiline_string(font, Vector2(tx, card.position.y + 50), str(th["story"]), HORIZONTAL_ALIGNMENT_LEFT, card.end.x - tx - 24.0, fs, 3, ink)


## Krook's lair: a crooked tower with his glowing red visor-eye, beside the world's last gear. Once that
## level is solved the eye goes dark and a white flag flies.
func _draw_lair(c: Control, band: Dictionary) -> void:
	var th: Dictionary = band["theme"]
	var ink: Color = th["ink"]
	var w := _canvas.custom_minimum_size.x
	var last := int(band["last"])
	var g: Vector2 = _nodes[last]
	var beaten := App.save.is_solved(last)
	var side := 1.0 if g.x < w * 0.5 else -1.0
	var p := Vector2(clampf(g.x + side * 210.0, 100.0, w - 100.0), g.y + 90.0)
	const K := 0.78  # drawn a little smaller than its design size so it never crowds the gears
	c.draw_set_transform(p * (1.0 - K), 0.0, Vector2(K, K))
	var body := PackedVector2Array([p + Vector2(-70, 0), p + Vector2(70, 0), p + Vector2(54, -190), p + Vector2(64, -200), p + Vector2(-52, -210), p + Vector2(-62, -196)])
	c.draw_colored_polygon(Toon.translate(body, Vector2(8, 10)), Color(0, 0, 0, 0.2))
	Toon.shape(c, body, Color("3b2a5e"), ink, 6.0, 18.0)
	# Spiky roof.
	Toon.shape(c, PackedVector2Array([p + Vector2(-86, -196), p + Vector2(84, -206), p + Vector2(30, -260), p + Vector2(6, -330), p + Vector2(-20, -262)]), C_BOSS, ink, 6.0, 12.0)
	# Flag.
	var fl := p + Vector2(6, -330)
	c.draw_line(fl, fl + Vector2(0, -60), ink, 5.0)
	var wave := sin(_t * 4.0) * 6.0
	var flag_col := Color("fdfaf1") if beaten else Color("e0409c")
	Toon.shape(c, PackedVector2Array([fl + Vector2(0, -60), fl + Vector2(56, -50 + wave), fl + Vector2(0, -32)]), flag_col, ink, 4.0, 0.0)
	# The visor eye window.
	var eye := p + Vector2(0, -120)
	if not beaten:
		Toon.glow(c, eye, 70.0, Color(C_BOSS_EYE, 0.55 + 0.2 * sin(_t * 3.0)), 4)
	Toon.circle(c, eye, 32.0, C_BOSS_EYE if not beaten else Color("5a4a6e"), ink, 5.0, 6.0)
	c.draw_arc(eye, 32.0, 0, TAU, 24, Color("ffcf4d"), 6.0)
	if not beaten:
		c.draw_circle(eye + Vector2(2, 2), 10.0, ink)
		c.draw_circle(eye + Vector2(-9, -10), 6.0, Color(1, 1, 1, 0.8))
	# Door.
	Toon.shape(c, Toon.rrect(Rect2(p + Vector2(-24, -64), Vector2(48, 64)), 22, 3), Color("1a1230"), ink, 4.0, 0.0)
	# Label.
	var font := ThemeDB.fallback_font
	var lbl := "Krook's lair" if not beaten else "Lair cleared!"
	var lw := font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 28).x + 30.0
	var lr := Rect2(p + Vector2(-lw / 2.0, 14), Vector2(lw, 42))
	Toon.shape(c, Toon.rrect(lr, 16), C_BOSS if not beaten else Color("2fbf71"), ink, 4.0, 0.0)
	c.draw_string(font, lr.position + Vector2(15, 31), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color("fdfaf1"))
	c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## A five-point star (cel style when `filled`), for map stars.
func _draw_star(c: CanvasItem, at: Vector2, r: float, fill: Color, ink: Color, filled: bool) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := -PI / 2.0 + i * PI / 5.0
		pts.append(at + Vector2.from_angle(a) * (r if i % 2 == 0 else r * 0.46))
	if filled:
		Toon.shape(c, pts, fill, ink, 4.0, r * 0.25, false)
		c.draw_circle(at + Vector2(-r * 0.2, -r * 0.25), r * 0.14, Color(1, 1, 1, 0.7))
	else:
		c.draw_colored_polygon(pts, Color(ink, 0.35))
		var closed := pts.duplicate()
		closed.append(pts[0])
		c.draw_polyline(closed, Color(ink, 0.7), 3.0, true)


func _draw_track(c: Control) -> void:
	var pts := _curve.get_baked_points()
	if pts.size() < 2:
		return
	# Planned section (beyond the built offset): dashed blueprint rails.
	for i in range(pts.size() - 1):
		var off := _cum[i]
		if off <= _built_off:
			continue
		if int(off / 18.0) % 2 == 0:
			var d := (pts[i + 1] - pts[i]).normalized().orthogonal() * 12.0
			c.draw_line(pts[i] + d, pts[i + 1] + d, Color(C_INK, 0.45), 3.0)
			c.draw_line(pts[i] - d, pts[i + 1] - d, Color(C_INK, 0.45), 3.0)
	# Built section: sleepers, then ink-edged brass rails.
	var next_sleeper := 0.0
	for i in range(0, pts.size() - 1):
		if _cum[i] > _built_off:
			break
		if _cum[i] < next_sleeper:
			continue
		next_sleeper = _cum[i] + 28.0
		var d := (pts[i + 1] - pts[i]).normalized()
		var n := d.orthogonal()
		var a := pts[i] + n * 20.0
		var b := pts[i] - n * 20.0
		c.draw_line(a, b, C_INK, 11.0)
		c.draw_line(a, b, C_SLEEPER, 7.0)
	var built := PackedVector2Array()
	for i in pts.size():
		if _cum[i] > _built_off:
			break
		built.append(pts[i])
	if built.size() >= 2:
		for side in [-1.0, 1.0]:
			var rail := PackedVector2Array()
			for i in built.size():
				var j := mini(i + 1, built.size() - 1)
				var h := maxi(i - 1, 0)
				var n := (built[j] - built[h]).normalized().orthogonal()
				rail.append(built[i] + n * 12.0 * side)
			c.draw_polyline(rail, C_INK, 8.0)
			c.draw_polyline(rail, C_RAIL, 4.0)


func _draw_marble(c: Control) -> void:
	var p := _curve.sample_baked(_marble_off)
	var r := 34.0
	var ang := _marble_off / r
	# On the rails between gears; perched on top of a gear when parked at one (like a map token).
	var near := INF
	for n in _nodes:
		near = minf(near, _nodes[n].distance_to(p))
	var perch := clampf(1.0 - near / (NODE_R * 1.6), 0.0, 1.0)
	var lift := Vector2(0, -r - 4.0 - perch * (NODE_R + 4.0))
	c.draw_circle(p + Vector2(5, 8), r, Color(0, 0, 0, 0.3))
	c.draw_circle(p + lift + Vector2.ZERO, r, C_INK)
	c.draw_circle(p + lift, r - 4.0, Color("ff5d73").darkened(0.15))
	c.draw_circle(p + lift + Vector2(-2, -2), r - 7.0, Color("ff5d73"))
	for a in [-0.35, 0.0, 0.35]:
		c.draw_circle(p + lift + Vector2(0, -r * 0.45).rotated(a + ang), 3.5, Color("7a2030"))
	c.draw_circle(p + lift + Vector2(-r * 0.35, -r * 0.4), 5.0, Color(1, 1, 1, 0.6))


func _draw_gear(n: Control, number: int, unlocked: bool, solved: bool) -> void:
	var c := n.size / 2.0
	var world := Campaign.world_of(number)
	var col: Color = Color(WorldThemes.for_world(world)["mid"]).lightened(0.08) if unlocked else C_LOCK
	var is_boss := false
	for band in _world_bands:
		if int(band["last"]) == number:
			is_boss = true
	if is_boss and unlocked and not solved:
		# The rival's level: a spiky magenta ring around the gear.
		var spikes := PackedVector2Array()
		for i in 32:
			var a := i * TAU / 32.0 - _t * 0.3
			spikes.append(c + Vector2.from_angle(a) * (NODE_R + (30.0 if i % 2 == 0 else 18.0)))
		n.draw_colored_polygon(spikes, Color(C_BOSS, 0.55))
	if solved:
		col = C_SOLVED
	var is_current := number == _current and unlocked and not solved
	if is_current:
		col = C_CURRENT
		var glow := 0.5 + 0.5 * sin(_t * 4.0)
		n.draw_circle(c, NODE_R + 18.0 + glow * 8.0, Color(C_CURRENT, 0.18 + 0.12 * glow))
	var spin := (_t * (0.6 if is_current else 0.15)) if unlocked else 0.0
	var teeth := 12
	n.draw_circle(c + Vector2(5, 8), NODE_R, Color(0, 0, 0, 0.3))
	for i in teeth:
		var a := spin + i * TAU / teeth
		var dir := Vector2.from_angle(a)
		var t := dir.orthogonal() * 11.0
		var base := c + dir * (NODE_R - 6.0)
		var tip := c + dir * (NODE_R + 12.0)
		n.draw_colored_polygon(PackedVector2Array([base - t * 1.2, tip - t * 0.8, tip + t * 0.8, base + t * 1.2]), C_INK)
		n.draw_colored_polygon(PackedVector2Array([base - t * 0.8 + dir * 2, tip - t * 0.45 - dir * 3, tip + t * 0.45 - dir * 3, base + t * 0.8 + dir * 2]), col.darkened(0.1))
	n.draw_circle(c, NODE_R, C_INK)
	n.draw_circle(c, NODE_R - 6.0, col)
	n.draw_circle(c + Vector2(-NODE_R * 0.3, -NODE_R * 0.35), NODE_R * 0.25, Color(1, 1, 1, 0.22))
	n.draw_circle(c, NODE_R * 0.62, Color(col.darkened(0.25), 0.6))
	var font := ThemeDB.fallback_font
	var txt := str(number)
	var fs := 50
	var tsize := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var txt_col := C_INK if (solved or is_current) else (Color("fdfaf1") if unlocked else Color(C_INK, 0.45))
	if unlocked:
		n.draw_string(font, c + Vector2(-tsize.x / 2.0, fs * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, txt_col)
	else:
		# Padlock.
		n.draw_rect(Rect2(c + Vector2(-18, -2), Vector2(36, 28)), C_INK)
		n.draw_rect(Rect2(c + Vector2(-14, 2), Vector2(28, 20)), Color("c9c2b6"))
		n.draw_arc(c + Vector2(0, -4), 12.0, PI, TAU, 12, C_INK, 6.0)
	if solved:
		var ck := c + Vector2(NODE_R * 0.62, -NODE_R * 0.62)
		n.draw_circle(ck, 20.0, C_INK)
		n.draw_circle(ck, 16.0, Color("fdfaf1"))
		n.draw_polyline(PackedVector2Array([ck + Vector2(-8, 0), ck + Vector2(-2, 7), ck + Vector2(9, -7)]), Color("2fbf71"), 5.0)
		# Stars (item 30): a pill under the gear with 1 to 3 of 3 filled.
		var got := int(_stars.get(number, 0))
		var pill := Rect2(Vector2(c.x - 62, n.size.y - 40), Vector2(124, 40))
		n.draw_colored_polygon(Toon.rrect(pill.grow(4), 22), C_INK)
		n.draw_colored_polygon(Toon.rrect(pill, 18), Color("fffdf6"))
		for k in 3:
			_draw_star(n, Vector2(pill.position.x + 22 + k * 40, pill.get_center().y), 15.0, C_STAR, C_INK, k < got)


# ------------------------------------------------------------------ decor (visual only)

func _decor_pendulum(c: Control, p: Vector2) -> void:
	c.draw_rect(Rect2(p + Vector2(-50, -8), Vector2(100, 12)), _plan_col)
	var a := sin(_t * 1.6) * 0.6
	var bob := p + Vector2(0, 130).rotated(a)
	c.draw_line(p, bob, _plan_col, 3.0)
	c.draw_circle(bob, 20.0, Color(_plan_col, 0.9))
	c.draw_arc(p, 130.0, PI / 2.0 - 0.6, PI / 2.0 + 0.6, 24, Color(_plan_col, 0.3), 2.0)


func _decor_crates(c: Control, p: Vector2) -> void:
	for q in [Vector2(-50, 0), Vector2(20, 0), Vector2(-15, -66)]:
		var r := Rect2(p + q, Vector2(64, 64))
		c.draw_rect(r, _plan_col, false, 3.0)
		c.draw_line(r.position, r.end, Color(_plan_col, 0.6), 2.0)
		c.draw_line(Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y), Color(_plan_col, 0.6), 2.0)


func _decor_gear_outline(c: Control, p: Vector2, r: float, teeth: int, a0: float) -> void:
	var pts := PackedVector2Array()
	for i in teeth * 4 + 1:
		var a := a0 + i * TAU / (teeth * 4)
		var rr := r + (8.0 if (i % 4) in [1, 2] else 0.0)
		pts.append(p + Vector2.from_angle(a) * rr)
	c.draw_polyline(pts, _plan_col, 3.0)
	c.draw_circle(p, r * 0.25, Color(_plan_col, 0.6))


func _decor_gears(c: Control, p: Vector2) -> void:
	# Two meshing gears turn in opposite directions (speed ratio = teeth ratio).
	_decor_gear_outline(c, p, 54.0, 12, _t * 0.5)
	_decor_gear_outline(c, p + Vector2(-48, 84), 34.0, 8, -_t * 0.75 + 0.2)


func _decor_pipes(c: Control, p: Vector2) -> void:
	var path := PackedVector2Array([p + Vector2(0, -120), p, p + Vector2(60, 0), p + Vector2(60, 110)])
	c.draw_polyline(path, _plan_col, 14.0)
	c.draw_polyline(path, _band_bg, 8.0)
	c.draw_circle(p + Vector2(60, -10), 16.0, Color(_plan_col, 0.8))
	var puff := fmod(_t * 0.8, 1.0)
	c.draw_circle(p + Vector2(60, 110 + puff * 40), 6.0 + puff * 14.0, Color(_plan_col, 0.4 * (1.0 - puff)))


func _decor_cradle(c: Control, p: Vector2) -> void:
	# Newton's cradle: the end balls swing in turn, the middle ones stay still.
	c.draw_line(p + Vector2(-80, 0), p + Vector2(80, 0), _plan_col, 4.0)
	var s := sin(_t * 3.0)
	for i in 5:
		var top := p + Vector2(-56 + i * 28, 0)
		var a := 0.0
		if i == 0 and s < 0.0:
			a = s * 0.5
		elif i == 4 and s > 0.0:
			a = s * 0.5
		var ball := top + Vector2(0, 100).rotated(a)
		c.draw_line(top, ball, Color(_plan_col, 0.7), 2.0)
		c.draw_circle(ball, 13.0, _plan_col)


func _decor_cheese(c: Control, p: Vector2) -> void:
	c.draw_colored_polygon(PackedVector2Array([p + Vector2(-50, 30), p + Vector2(50, 30), p + Vector2(50, -6), p + Vector2(-50, -30)]), Color(_plan_col, 0.25))
	c.draw_polyline(PackedVector2Array([p + Vector2(-50, 30), p + Vector2(50, 30), p + Vector2(50, -6), p + Vector2(-50, -30), p + Vector2(-50, 30)]), _plan_col, 3.0)
	var wob := sin(_t * 5.0) * 4.0
	c.draw_circle(p + Vector2(-110, 18 + wob * 0.2), 18.0, Color(_plan_col, 0.8))
	c.draw_circle(p + Vector2(-122, 2), 8.0, Color(_plan_col, 0.8))
	c.draw_line(p + Vector2(-128, 22), p + Vector2(-160, 10 + wob), _plan_col, 2.0)


func _decor_pulley(c: Control, p: Vector2) -> void:
	# Pulley with a counterweight bobbing on one side and a hook on the other.
	var bob := sin(_t * 1.2) * 30.0
	c.draw_line(p + Vector2(0, -60), p, _plan_col, 4.0)
	c.draw_circle(p, 26.0, Color(_plan_col, 0.35))
	c.draw_arc(p, 26.0, 0, TAU, 24, _plan_col, 3.0)
	c.draw_line(p + Vector2(-26, 0), p + Vector2(-26, 120 + bob), _plan_col, 2.0)
	c.draw_line(p + Vector2(26, 0), p + Vector2(26, 120 - bob), _plan_col, 2.0)
	c.draw_rect(Rect2(p + Vector2(-44, 120 + bob), Vector2(36, 40)), _plan_col, false, 3.0)
	c.draw_arc(p + Vector2(26, 132 - bob), 12.0, 0, PI, 12, _plan_col, 3.0)
