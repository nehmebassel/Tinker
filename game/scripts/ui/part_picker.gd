class_name PartPicker
extends Control
## Long press on parts that overlap (Bassel 2026-12-21: "make selecting items easier when 2 or more
## items are overlapping make a long press magnify the area pressed and explode the items and allow
## selecting one of them").
##
## A lens shows the pressed spot magnified; the parts under the finger fan out around it as big tiles,
## each joined to its real spot by a line. Tapping a tile picks that part: a part you placed is selected
## (its turn ring shows, and the next drag that starts near it moves it, not its neighbour); a part of the
## level opens its info card. A tap anywhere else closes the picker.

signal picked(entry: Dictionary)

const LENS_R := 150.0
const ZOOM := 2.4
const TILE := 190.0

var entries: Array = []  # {"kind": "placed"|"fixed", "index": int, "part": String, "screen": Vector2}
var at := Vector2.ZERO
var _lens_tex: Texture2D
var _tiles: Array = []  # [Control, Vector2 target]


static func open(hud: CanvasLayer, p_at: Vector2, p_entries: Array, shot: Image) -> PartPicker:
	var p := PartPicker.new()
	p.name = "PartPicker"
	p.at = p_at
	p._press = p_at
	p.entries = p_entries
	if shot != null:
		p._lens_tex = ImageTexture.create_from_image(shot)
	hud.add_child(p)
	return p


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if has_node("/root/App"):
		App.modal_open += 1
		tree_exiting.connect(func() -> void: App.modal_open = maxi(0, App.modal_open - 1))
	var vs := get_viewport_rect().size
	var c := Vector2(clampf(at.x, LENS_R + 20, vs.x - LENS_R - 20), clampf(at.y, LENS_R + 140, vs.y - LENS_R - 140))
	at = c
	# Tiles around the lens, evenly, starting at the top.
	var n := entries.size()
	var ring := LENS_R + TILE * 0.75
	for i in n:
		var e: Dictionary = entries[i]
		var ang := -PI / 2.0 + TAU * i / float(n)
		var pos := c + Vector2(cos(ang), sin(ang)) * ring
		pos.x = clampf(pos.x, TILE / 2.0 + 8, vs.x - TILE / 2.0 - 8)
		pos.y = clampf(pos.y, TILE / 2.0 + 8, vs.y - TILE / 2.0 - 8)
		var t := _tile(e)
		t.position = pos - t.size / 2.0
		add_child(t)
		_tiles.append([t, c + (e["screen"] - _press_center()) * ZOOM])
		# Fan out from the centre with a little bounce.
		t.scale = Vector2(0.2, 0.2)
		t.pivot_offset = t.size / 2.0
		var from_pos := t.position
		t.position = c - t.size / 2.0
		var tw := create_tween().set_parallel(true)
		tw.tween_property(t, "position", from_pos, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(t, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	queue_redraw()


## The screen point the lens magnifies (the finger), before it was moved inside the screen.
var _press := Vector2.INF
func _press_center() -> Vector2:
	return _press if _press != Vector2.INF else at


func _tile(e: Dictionary) -> Control:
	var b := Button.new()
	b.name = "Pick_%s_%d" % [e["part"], int(e["index"])]
	b.custom_minimum_size = Vector2(TILE, TILE)
	b.size = Vector2(TILE, TILE)
	b.focus_mode = Control.FOCUS_NONE
	var st := StyleBoxFlat.new()
	st.bg_color = Color("fff4d6") if e["kind"] == "placed" else Color("e9e6ff")
	st.border_color = Color("1f1a2e")
	st.set_border_width_all(5)
	st.set_corner_radius_all(30)
	for k in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(k, st)
	var holder := Node2D.new()
	holder.position = Vector2(TILE / 2.0, TILE * 0.42)
	b.add_child(holder)
	var preview := PartFactory.create(Placement.new(e["part"], Vector2i.ZERO, 0), 9100, false)
	if preview:
		_no_physics(preview)
		var def := PartRegistry.get_def(e["part"])
		var s: Dictionary = def.get("shape", {})
		var w: float = float(s.get("w", float(s.get("radius", 40)) * 2.0))
		var h: float = float(s.get("h", float(s.get("radius", 40)) * 2.0))
		var k: float = minf(140.0 / maxf(w, 1.0), 90.0 / maxf(h, 1.0))
		preview.scale = Vector2(k, k)
		holder.add_child(preview)
	var l := Label.new()
	l.text = LevelIntro.part_name(e["part"]) + ("" if e["kind"] == "placed" else " (level)")
	l.add_theme_font_size_override("font_size", 24)
	l.add_theme_color_override("font_color", Color("1f1a2e"))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.position = Vector2(6, TILE - 64)
	l.size = Vector2(TILE - 12, 60)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(l)
	b.pressed.connect(func() -> void:
		picked.emit(e)
		queue_free())
	return b


static func _no_physics(n: Node) -> void:
	if n is CollisionObject2D:
		(n as CollisionObject2D).collision_layer = 0
		(n as CollisionObject2D).collision_mask = 0
	if n is RigidBody2D:
		(n as RigidBody2D).freeze = true
	n.process_mode = Node.PROCESS_MODE_DISABLED
	for c in n.get_children():
		_no_physics(c)


var _pressed_after_open := false  # the long-pressing finger's own release must not close it


func _gui_input(event: InputEvent) -> void:
	# A tap that misses every tile closes the picker.
	var press := (event is InputEventMouseButton or event is InputEventScreenTouch)
	if not press:
		return
	if event.pressed:
		_pressed_after_open = true
	elif _pressed_after_open:
		queue_free()
	accept_event()


func _draw() -> void:
	var vs := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vs), Color(0.07, 0.06, 0.12, 0.6))
	# The lens: the pressed spot, magnified, in a ring. The screenshot can be bigger or smaller than
	# the design-size viewport (stretch), so its pixels are mapped through that ratio.
	if _lens_tex != null:
		var tsz := Vector2(_lens_tex.get_size())
		var k := tsz / vs
		var centre := _press_center() * k
		var half := Vector2(LENS_R, LENS_R) / ZOOM * k
		var pts := PackedVector2Array()
		var uvs := PackedVector2Array()
		for i in 48:
			var a := TAU * i / 48.0
			var d := Vector2(cos(a), sin(a))
			pts.append(at + d * LENS_R)
			uvs.append((centre + d * half) / tsz)
		draw_colored_polygon(pts, Color.WHITE, uvs, _lens_tex)
	draw_arc(at, LENS_R, 0.0, TAU, 64, Color("1f1a2e"), 10.0)
	draw_arc(at, LENS_R, 0.0, TAU, 64, Color("ffd43b"), 5.0)
	# Lines from each tile to its part's spot in the lens (over the lens, under the tiles).
	for t in _tiles:
		var tile: Control = t[0]
		draw_line(tile.position + tile.size / 2.0, t[1], Color("1f1a2e"), 9.0)
		draw_line(tile.position + tile.size / 2.0, t[1], Color("ffd43b"), 5.0)
		draw_circle(t[1], 11.0, Color("1f1a2e"))
		draw_circle(t[1], 7.0, Color("ffd43b"))


var _fly_left := 0.35


func _process(d: float) -> void:
	queue_redraw()  # the tiles fly out: keep the lines on them, then stop drawing every frame
	_fly_left -= d
	if _fly_left <= 0.0:
		set_process(false)
