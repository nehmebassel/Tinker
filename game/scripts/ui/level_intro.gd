class_name LevelIntro
extends Control
## The level's start card (Bassel 2026-12-21: "the new drawings ... are too small and unclear what
## they are. maybe explaining what is required at the beginning can make things clear").
##
## The first time a level opens: a card with the goal in plain words and the level's own explanation
## (level.hint, written for every level but never shown before), and a name tag over every kind of part
## on the stage, the goal's part in yellow. A tap closes the card; the tags stay a few seconds more.
## Tapping the level title in the top bar opens it again. Presentation only: nothing here touches the
## simulation, so no hash can change.

const SEEN_PATH := "user://intro_seen.json"
const TAGS_AFTER_S := 4.0
const C_INK := Color("1f1a2e")
const C_GOLD := Color("b07d00")

var screen: Node  # LevelScreen (world_to_screen, level)
var _tags: Control
var _opened_ms := 0
var _pressed_since_open := false
var _tags_left := -1.0


## Opens the card for screen.level on `hud`. Returns the card.
static func open(p_screen: Node, hud: CanvasLayer) -> LevelIntro:
	var old: Node = hud.get_node_or_null("LevelIntro")
	if old:
		old.queue_free()
	var old_tags: Node = hud.get_node_or_null("PartTags")
	if old_tags:
		old_tags.queue_free()
	var c := LevelIntro.new()
	c.name = "LevelIntro"
	c.screen = p_screen
	hud.add_child(c)
	c._build()
	mark_seen(str(p_screen.level.id))
	return c


static func seen(id: String) -> bool:
	if id == "" or not FileAccess.file_exists(SEEN_PATH):
		return false
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(SEEN_PATH))
	return d is Dictionary and d.has(id)


static func mark_seen(id: String) -> void:
	if id == "":
		return
	var d: Variant = {}
	if FileAccess.file_exists(SEEN_PATH):
		d = JSON.parse_string(FileAccess.get_file_as_string(SEEN_PATH))
	if not (d is Dictionary):
		d = {}
	d[id] = true
	var f := FileAccess.open(SEEN_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(d))


## The goal as a sentence a player reads in one go.
static func goal_sentence(level: LevelData) -> String:
	if level.goal_text != "":
		return level.goal_text
	var g := level.goal
	var t := str(g.get("type", "basket"))
	var target := ""
	var idx := int(g.get("index", -1))
	if idx >= 0:
		var gid := goal_part_id(level)
		target = part_name(gid).to_lower() if gid != "" else "part you place"
	match t:
		"basket":
			var n := int(g.get("count", 1))
			return "Get the ball into the basket." if n <= 1 else "Get %d balls into the basket." % n
		"cheese":
			return "Get the cheese to the mouse."
		"candle":
			return "Light the candle."
		"pop":
			return "Pop the balloon."
		"caught":
			return "Catch the %s." % (target if target != "" else "falling part")
		"float":
			return "Make the %s float." % (target if target != "" else "part")
		"rotated":
			return "Turn the %s at least a quarter turn." % (target if target != "" else "part")
		"at_least":
			if str(g.get("key", "")) == "pressure_pct":
				return "Squeeze the %s to %d%% pressure." % [target if target != "" else "syringe", int(g.get("value", 0))]
			return "Make the %s reach %s." % [target, str(g.get("value", ""))]
		"state":
			var key := str(g.get("key", ""))
			if key == "lit":
				return "Light the %s." % (target if target != "" else "bulb")
			if key == "shattered":
				return "Shatter the %s." % (target if target != "" else "glass")
			if level.fixed.size() > idx and idx >= 0 and level.fixed[idx].part == "gate":
				return "Send a ball through the speed gate fast enough to turn it green."
			if level.fixed.size() > idx and idx >= 0 and level.fixed[idx].part == "light_sensor":
				return "Shine the light onto the light sensor."
			return "Switch on the %s." % target
		"displaced":
			var dx := float(g.get("min_dx", 0.0))
			var dy := float(g.get("min_dy", 0.0))
			var tiles := maxi(1, int(roundf(maxf(absf(dx), absf(dy)) / float(Grid.TILE))))
			var dist := "%d square%s" % [tiles, "" if tiles == 1 else "s"]
			if absf(dx) >= absf(dy):
				return "Move the %s %s to the %s." % [target, dist, "left" if dx < 0 else "right"]
			return "%s the %s %s." % ["Drop" if dy > 0 else "Lift", target, dist]
	return "Reach the goal."


## The part the goal's index points at: the stage parts come first, then the parts the player places
## (in reference-solution order, which is the tray's).
static func goal_part_id(level: LevelData) -> String:
	var idx := int(level.goal.get("index", -1))
	if idx < 0:
		return ""
	if idx < level.fixed.size():
		return level.fixed[idx].part
	return ""  # a part the player places (or one a part makes): named generically, never spoiled


static func part_name(id: String) -> String:
	var def: Dictionary = PartRegistry.get_def(id)
	return str(def.get("name", id.capitalize()))


## Parts the goal is about (their tags are yellow).
static func goal_parts(level: LevelData) -> Dictionary:
	var out := {}
	var idx := int(level.goal.get("index", -1))
	if idx >= 0 and idx < level.fixed.size():
		out[idx] = true
	var want := ""
	match str(level.goal.get("type", "")):
		"basket":
			want = "basket"
		"cheese":
			want = "mouse"
		"candle":
			want = "candle"
		"pop":
			want = "balloon"
	if want != "":
		for i in level.fixed.size():
			if level.fixed[i].part == want:
				out[i] = true
	return out


func _build() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # LevelScreen._input closes it on a tap
	_opened_ms = Time.get_ticks_msec()
	var dim := ColorRect.new()
	dim.color = Color(0.07, 0.06, 0.12, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var card := PanelContainer.new()
	card.name = "IntroCard"
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var st := StyleBoxFlat.new()
	st.bg_color = Color("fff4d6")
	st.set_corner_radius_all(28)
	st.border_color = Color("ffd43b")
	st.set_border_width_all(5)
	st.content_margin_left = 40
	st.content_margin_right = 40
	st.content_margin_top = 30
	st.content_margin_bottom = 30
	card.add_theme_stylebox_override("panel", st)
	center.add_child(card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)
	var level: LevelData = screen.level
	var n := int(screen.level_number)
	v.add_child(_lbl(("LEVEL %d" % n) if n > 0 else "TODAY'S PUZZLE", 26, C_GOLD))
	v.add_child(_lbl(level.title, 48, C_INK, "IntroTitle"))
	var goal_head := _lbl("GOAL", 26, C_GOLD)
	v.add_child(goal_head)
	v.add_child(_lbl(goal_sentence(level), 36, C_INK, "IntroGoal", true))
	if level.hint != "":
		v.add_child(_lbl(level.hint, 30, Color("3b3552"), "IntroHint", true))
	var parts := _part_list(level)
	if parts != "":
		v.add_child(_lbl(parts, 26, Color("5b5478"), "IntroParts", true))
	var go := _lbl("Tap to start", 28, Color("6d68a0"), "IntroStart")
	go.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.add_child(go)
	show_tags(-1.0)


## "You get: 1 push spring" — what the tray holds, by name.
static func _part_list(level: LevelData) -> String:
	var bits: Array[String] = []
	for id in level.tray:
		var c := int(level.tray[id])
		bits.append("%d %s" % [c, part_name(id).to_lower() + ("s" if c > 1 else "")])
	return ("You get: " + ", ".join(bits) + ".") if not bits.is_empty() else ""


func _lbl(text: String, size: int, color: Color, nm: String = "", wrap: bool = false) -> Label:
	var l := Label.new()
	if nm != "":
		l.name = nm
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = minf(760.0, get_viewport_rect().size.x - 160.0)
	return l


## A tap: closes the card (only a tap that started after it opened, so the tap that opened the level
## does not close it at once). Returns true when the touch was used.
func on_touch(pressed: bool) -> bool:
	if pressed:
		if Time.get_ticks_msec() - _opened_ms > 250:
			_pressed_since_open = true
		return true
	if _pressed_since_open:
		close()
	return true


func close() -> void:
	show_tags(TAGS_AFTER_S)
	visible = false  # at once: the tap that closed it (Back) must reach what is under it this frame
	queue_free()


## Name tags over the stage parts; secs < 0 = until the card closes.
func show_tags(secs: float) -> void:
	var hud: Node = get_parent()
	if hud == null:
		return
	var tags: TagLayer = hud.get_node_or_null("PartTags")
	if tags == null:
		tags = TagLayer.new()
		tags.name = "PartTags"
		tags.screen = screen
		hud.add_child(tags)
		hud.move_child(tags, get_index())  # under the card
	tags.life = secs


## The tags follow the stage (pan/zoom) every frame and fade out at the end of their life.
class TagLayer:
	extends Control
	var screen: Node
	var life := -1.0
	var _items: Array = []  # [label panel, world point]

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var level: LevelData = screen.level
		var goal := LevelIntro.goal_parts(level)
		var done := {}
		for i in level.fixed.size():
			var pl: Placement = level.fixed[i]
			var is_goal: bool = goal.has(i)
			if not is_goal and (pl.part == "plank" or done.has(pl.part)):
				continue  # planks are plain; one tag per kind of part
			done[pl.part] = true
			var def: Dictionary = PartRegistry.get_def(pl.part)
			var shape: Dictionary = def.get("shape", {})
			var h := float(shape.get("h", float(shape.get("radius", 24)) * 2.0))
			var wp := Grid.cell_to_world(pl.cell) - Vector2(0, h / 2.0 + 14.0)
			var box := PanelContainer.new()
			box.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var st := StyleBoxFlat.new()
			st.bg_color = Color("ffd43b") if is_goal else Color(1, 1, 1, 0.92)
			st.border_color = Color("1f1a2e")
			st.set_border_width_all(3)
			st.set_corner_radius_all(14)
			st.content_margin_left = 12
			st.content_margin_right = 12
			st.content_margin_top = 4
			st.content_margin_bottom = 4
			box.add_theme_stylebox_override("panel", st)
			var l := Label.new()
			l.text = ("GOAL: " if is_goal else "") + LevelIntro.part_name(pl.part)
			l.add_theme_font_size_override("font_size", 28)
			l.add_theme_color_override("font_color", Color("1f1a2e"))
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(l)
			add_child(box)
			_items.append([box, wp])
		_place()

	## Tags follow the camera, but only re-lay out when it (or the window) moved: an idle level must not
	## draw every frame (the CI power check; phones heated up before).
	var _seen_view := Transform2D()
	var _seen_size := Vector2.ZERO

	func _process(delta: float) -> void:
		var view := get_viewport().get_canvas_transform()
		var vs := get_viewport_rect().size
		if view != _seen_view or vs != _seen_size:
			_seen_view = view
			_seen_size = vs
			_place()
		if life < 0.0:
			return
		life -= delta
		if life <= 0.0:
			queue_free()
		elif life < 0.6:
			modulate.a = life / 0.6

	## Each tag sits above its part; a tag that would cover one already placed moves up a row, with a
	## line down to its part so it is clear which tag belongs to which part.
	var _lines: Array = []

	func _place() -> void:
		var vw := get_viewport_rect().size
		var taken: Array[Rect2] = []
		_lines.clear()
		var order := range(_items.size())
		order.sort_custom(func(a: int, b: int) -> bool: return screen._world_to_screen(_items[a][1]).y > screen._world_to_screen(_items[b][1]).y)
		for k in order:
			var box: Control = _items[k][0]
			var p: Vector2 = screen._world_to_screen(_items[k][1])
			var sz := box.get_combined_minimum_size()
			box.size = sz
			var r := Rect2(Vector2(clampf(p.x - sz.x / 2.0, 8.0, vw.x - sz.x - 8.0), clampf(p.y - sz.y, 8.0, vw.y - sz.y - 8.0)), sz)
			var guard := 0
			while guard < 8 and taken.any(func(t: Rect2) -> bool: return t.grow(4.0).intersects(r)):
				r.position.y = maxf(8.0, r.position.y - sz.y - 10.0)
				guard += 1
			taken.append(r)
			box.position = r.position
			if r.end.y < p.y - 6.0:
				_lines.append([Vector2(r.get_center().x, r.end.y), p])
		queue_redraw()

	func _draw() -> void:
		for l in _lines:
			draw_line(l[0], l[1], Color("1f1a2e"), 4.0)
			draw_circle(l[1], 6.0, Color("1f1a2e"))
