extends Control
## LevelScreen — the play screen: stage, tray, drag/snap/rotate, play/stop, undo/redo.
##
## All editing produces integer Placements (see Grid). The screen never moves a physics body
## directly: every edit changes `placements` and asks the Simulation to rebuild, which keeps the
## thing on screen identical to what a replay would build.
##
## Touch rules (docs/DESIGN.md "Touch controls"):
##  * drag from the tray; the part floats above the finger, a ghost shows the snapped landing spot
##  * tap a placed part -> rotation ring; drag the handle in 15 degree steps; double-tap ring = quarter turn
##  * pinch to zoom, two-finger drag to pan, double-tap empty space to fit
##  * no long-press gestures; every gesture has a visible button that does the same thing
##  * minimum touch target 44 pt (we use 132 px at 1080 wide, about 48 pt on a 6" phone)

const LEVEL_PATH_DEFAULT := "res://levels/campaign/001.json"
const TOP_BAR_H := 236.0  # 72 title row + 132 buttons + margins
const TRAY_H := 320.0
const CAST_SCALE := 0.72  # Pip and Krook on the level screen, relative to their art size
const TRAY_TAB_H := 72.0
const BTN := 132.0  # touch target in px at design width
const LIFT := Vector2(0, -Grid.TILE * 1.25)  # part floats above the finger
const TAP_SLOP := 14.0  # px of movement before a touch counts as a drag
const RING_R := 150.0
const RING_HANDLE_R := 34.0
const RING_GRAB := 70.0

const C_BG := Color("fbf6ea")
const C_STAGE := Color("fdfaf1")
const C_GRID := Color("e2ebf3")
const C_GRID_MAJOR := Color("bfd3e6")
const C_WALL := Color("cfb48a")
const C_WALL_HOLE := Color("a88d64")
const C_WOOD := Color("b07a45")
const C_INK := Color("1f1a2e")
const C_ACCENT := Color("ff5d73")
const C_GO := Color("7bd389")
const C_PANEL := Color("2d2a4a")
const C_PANEL_TXT := Color("fbf6ea")
const C_BAD := Color("ff3b3b")

@export var level_path: String = LEVEL_PATH_DEFAULT
var level_number: int = 0  # campaign number when opened from the world select, else 0
var next_btn: Button
var levels_btn: Button
var back_btn: Button
var submit_btn: Button
var daily: Dictionary = {}  # set when playing the Daily (see App.daily)
var _solve_ms := 0  # Daily: time from first touch to THIS solve, frozen when the run reached the goal

var level: LevelData
var sim: Simulation
var sounds: SoundWatcher
var info_card: PartInfoCard = null
var tutorial: Tutorial = null
var intro: LevelIntro = null  # the level's start card (goal + explanation + part names)
## "campaign" | "daily" | "edit" (sandbox: build the layout) | "verify" (sandbox: author solves it to
## publish) | "shared" (a published level opened from a code or link). See App.sandbox.
var mode: String = "campaign"
var sandbox_index: int = -1
var setup_btn: Button  # editor: opens the level setup (goal, player parts, slots, title)
var publish_btn: Button
var remix_btn: Button
var copy_btn: Button
var edit_btn: Button
var _published_code := ""
var last_result: String = ""  # result of the last finished run ("" while editing / running)
var placements: Array[Placement] = []
var history: Array = []  # Array of Array[Placement] snapshots
var future: Array = []
var selected: int = -1  # index into placements
var first_touch_msec: int = -1
var solved_msec: int = -1
var run_ended: bool = false  # a run finished (goal or not) and is waiting for Stop/rewind

# Scene nodes
var world: Node2D
var camera: Camera2D
var stage_bg: Node2D
var backdrop: WorldBackdrop  # themed scene per world (item 28), behind everything
var rope_drawer: RopeDrawer  # item 25: draw a rope from ring to ring over pulleys
var _drawing_rope := false  # the rope tray item's "Draw" toggle is on
var cast: Cast  # hero Pip, rival Krook and the crowd (items 4-6), on the HUD, touch-transparent
var overlay: Node2D  # ghost, floating part, ring
var hud: CanvasLayer
var tray: PanelContainer
var tray_items: HBoxContainer
var tray_tab: Button
var play_btn: Button
var undo_btn: Button
var redo_btn: Button
var fit_btn: Button
var rot_btn: Button
var rot90_btn: Button
var state_btn: Button
var title_lbl: Label
var counter_lbl: Label
var toast_lbl: Label
var result_panel: PanelContainer
var result_lbl: Label
var note_box: VBoxContainer  # item 16 science note on the solved panel
var note_card: PanelContainer
var note_law: Label
var note_title: Label
var note_text: Label
var science_btn: Button
var result_face: Control  # sad face, failure only
var again_btn: Button
var tries_badge: Control  # attempts pill in the top bar
var timer_lbl: Label  # time on this level, from the first touch (Bassel Dec 21: "resets to 0 every level")
var stars_row: HBoxContainer  # the three stars on the result panel (parts, time, attempts)
var _stars_due: Array = []  # stars to fill once the result panel is on screen
var _board_due := false  # the board slides in after the stars
var tries_lbl: Label  # refill countdown next to the hearts
var _out_of_tries := false
var hint_btn: Button
var offers: VBoxContainer
var _hint_ghost: Node2D
var _hint_shown := -1  # index in the reference solution of the hinted part
var _rope_preview: Dictionary = {}  # while dragging a rope: {"a": snap point, "b": target} (see rope.gd)
const RopeScript := preload("res://scripts/parts/rope.gd")
const ROPE_MAGNET_CELLS := 3.0  # a dragged rope end jumps to a snap point this close

# Touch state
var touches: Dictionary = {}  # index -> screen position
var drag: Dictionary = {}  # active single-finger gesture, see _begin_*
var _touch_log: Label = null  # ?touchlog=1 on the web: last touches on screen (live testing)
var _touch_log_lines: Array[String] = []
var _touch_log_drag_ms := 0
var pinch_start_dist: float = 0.0
var pinch_start_zoom: float = 1.0
var pinch_start_cam: Vector2 = Vector2.ZERO
var pinch_start_mid: Vector2 = Vector2.ZERO
var fit_zoom: float = 1.0
var floating: Node2D = null
var ghost: Node2D = null
var ghost_valid: bool = true
var ring_pos: Vector2 = Vector2.ZERO
var ring_visible: bool = false
var tray_collapsed: bool = false
var tray_counts: Dictionary = {}
var smoke_mode: bool = false
var _shot_cards_dir: String = ""  # --shot-cards=dir: one PNG per part info card (docs / review)
var shot_path: String = ""  # --shot=path: render the level, save a PNG, quit (for docs/CI)
var _shot_number := 0  # --number=N with --shot: open the --level file as campaign level N (boss, world look)
var _shot_win := false  # --shot-win with --shot: also save <path>_win.png once the run reaches the goal
var _shot_theme := -1  # --shot-theme=N with --shot: open the --level file as a shared sandbox level with theme N

## Presentation events for anything that reacts to the run (crowd, hero/villain, music stingers):
## start, near_miss, chain, win, lose, idle. Observer-only: nothing listening may touch the simulation.
signal presentation_event(ev: String)
const IDLE_AFTER_S := 25.0  # no touch for this long while building: "idle" (the cast can fidget)
var fx: RunFx  # sparks, streaks, shake, combo, crowd (ui/run_fx.gd)
var view_shake := Vector2.ZERO  # screen-space offset added by _apply_view (RunFx shake)
var view_punch := 1.0  # zoom multiplier added by _apply_view (RunFx push-in on big moments)
var _panel_due := -1.0  # seconds until the after-the-end tumble stops; < 0 = not tumbling
var _panel_pending := false  # the result panel waits for the tumble to end
var _idle_s := 0.0
var share_btn: Button  # solved panel: share a link that plays my machine (item 43)
var watch_btn: Button  # watch mode: "Try it yourself"
var _watch: Dictionary = {}  # watch mode: the replay being shown (see App.open_replay)


func _ready() -> void:
	if has_node("/root/App"):
		App.attempts_granted.connect(func(n: int) -> void:
			if is_inside_tree():
				_toast("You got %s for free!" % Words.count(n, "attempt"))
				tries_badge.queue_redraw())
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			level_path = a.trim_prefix("--level=")
		elif a == "--smoke":
			smoke_mode = true
		elif a.begins_with("--shot="):
			shot_path = a.trim_prefix("--shot=")
		elif a.begins_with("--shot-cards="):
			_shot_cards_dir = a.trim_prefix("--shot-cards=")
		elif a.begins_with("--number="):
			_shot_number = int(a.trim_prefix("--number="))
		elif a == "--shot-win":
			_shot_win = true
		elif a.begins_with("--shot-theme="):
			_shot_theme = int(a.trim_prefix("--shot-theme="))
	_build_scene()
	TouchGuard.install()
	if TouchGuard.log_wanted():
		_touch_log = Label.new()
		_touch_log.name = "TouchLog"
		_touch_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_touch_log.position = Vector2(8, TOP_BAR_H + 8)
		_touch_log.add_theme_font_size_override("font_size", 16)
		_touch_log.add_theme_color_override("font_color", Color.WHITE)
		_touch_log.add_theme_color_override("font_outline_color", Color.BLACK)
		_touch_log.add_theme_constant_override("outline_size", 6)
		_touch_log.text = "touch log on"
		_touch_log.z_index = 100
		hud.add_child(_touch_log)
	level_number = App.level_number if has_node("/root/App") else 0
	if shot_path != "" and _shot_number > 0:
		level_number = _shot_number
	if shot_path != "" and _shot_theme >= 0 and has_node("/root/App"):
		var raw = JSON.parse_string(FileAccess.get_file_as_string(level_path))
		if raw is Dictionary:
			raw["theme"] = _shot_theme
			App.sandbox = {"mode": "shared", "code": "shot", "level": raw}
	daily = App.daily if has_node("/root/App") else {}
	var sb: Dictionary = App.sandbox if has_node("/root/App") else {}
	if has_node("/root/App") and not App.watch.is_empty():
		_watch = App.watch
		App.watch = {}
		mode = "watch"
	if not sb.is_empty():
		mode = str(sb["mode"])
		sandbox_index = int(sb.get("index", -1))
		_load_sandbox(sb)
	elif not daily.is_empty():
		mode = "daily"
		_load_level_data(LevelData.from_dict(daily["level"]))
	else:
		if level_number > 0:
			level_path = Campaign.path_for(level_number)
		_load_level(level_path)
	get_viewport().size_changed.connect(_on_resized)
	_fit_camera()
	if _has_app() and (mode == "campaign" or mode == "daily") and not smoke_mode and shot_path == "" and _shot_cards_dir == "" \
			and not (level_number == 1 and not App.settings.tutorial_done):
		_focus_on_action()
	_music("build")
	if mode == "watch":
		_start_watch()
	if level_number == 1 and daily.is_empty() and mode != "watch" and has_node("/root/App") and not App.settings.tutorial_done and not smoke_mode and shot_path == "":
		tutorial = Tutorial.start(hud, self)
		tutorial.top_offset = TOP_BAR_H
		tutorial.bottom_offset = TRAY_H
	_maybe_intro()
	if smoke_mode:
		_run_smoke()
	elif shot_path != "":
		_run_shot()
	elif _shot_cards_dir != "":
		_run_shot_cards()


# ------------------------------------------------------------------ scene construction

func _build_scene() -> void:
	var bg := ColorRect.new()
	bg.color = C_BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.z_index = -100  # below the board (z -10) and the parts' back layers (z -1)
	add_child(bg)

	world = Node2D.new()
	world.name = "World"
	add_child(world)
	stage_bg = Node2D.new()
	stage_bg.name = "StageBackground"
	stage_bg.z_index = -10  # behind parts' own back layers (e.g. the inside of the basket, z -1)
	world.add_child(stage_bg)
	sim = Simulation.new()
	sim.name = "Simulation"
	sim.finished.connect(_on_run_finished)
	world.add_child(sim)
	rope_drawer = RopeDrawer.new()
	rope_drawer.name = "RopeDrawer"
	world.add_child(rope_drawer)  # world space, like the parts
	sounds = SoundWatcher.new()
	sounds.name = "SoundWatcher"
	sounds.watch(sim)
	add_child(sounds)
	overlay = Node2D.new()
	overlay.name = "Overlay"
	overlay.z_index = 10
	overlay.draw.connect(_draw_overlay)
	world.add_child(overlay)
	camera = Camera2D.new()
	camera.name = "Camera"
	camera.position_smoothing_enabled = false
	# The camera only HOLDS the view (position, zoom); _apply_view() pushes it to the viewport when it
	# changes. An enabled Camera2D re-sends the canvas transform every frame, which makes Godot re-render
	# every frame even when nothing moves: the main cause of phones heating up (2026-11-03).
	camera.enabled = false
	world.add_child(camera)

	hud = CanvasLayer.new()
	hud.name = "HUD"
	add_child(hud)
	cast = Cast.new()
	cast.name = "Cast"
	cast.bottom_margin = TRAY_H + 20.0
	hud.add_child(cast)  # first child of the HUD: every button is drawn above it
	fx = RunFx.new()
	world.add_child(fx)
	fx.setup(self, hud, sim, sounds)
	fx.presentation.connect(_present)

	# Top bar: title, counter, undo, redo.
	# Top bar: two rows. Row 1: back, title, counter. Row 2: Undo Redo Turn 90 Fit (132 px targets).
	# Two rows because a one-row bar leaves ~200 px for the title at 1080 wide, which is not a title.
	var top := PanelContainer.new()
	top.name = "TopBar"
	top.add_theme_stylebox_override("panel", _panel_style(C_PANEL, 0))
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size.y = TOP_BAR_H
	hud.add_child(top)
	var top_v := VBoxContainer.new()
	top_v.add_theme_constant_override("separation", 8)
	top.add_child(top_v)
	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 16)
	top_v.add_child(row1)
	back_btn = _button("<", 96)
	back_btn.custom_minimum_size = Vector2(96, 72)
	back_btn.pressed.connect(_go_back)
	row1.add_child(back_btn)
	title_lbl = _label("", 40, C_PANEL_TXT)
	title_lbl.clip_text = true
	title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row1.add_child(title_lbl)
	# Tries pill: a heart, how many tries are left and a "+". Tap it to buy tries (and a hint) with coins.
	tries_badge = Control.new()
	tries_badge.name = "TriesBadge"
	tries_badge.custom_minimum_size = Vector2(150, 72)
	tries_badge.mouse_filter = Control.MOUSE_FILTER_STOP
	tries_badge.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tries_badge.tooltip_text = "Attempts: tap to get more"
	tries_badge.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT) or (e is InputEventScreenTouch and e.pressed):
			tries_badge.accept_event()
			open_shop())
	tries_badge.draw.connect(func() -> void:
		if _has_app():
			_draw_tries_pill(tries_badge, App.tries.left(_now())))
	row1.add_child(tries_badge)
	tries_lbl = _label("", 24, Color(C_PANEL_TXT, 0.75))
	tries_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row1.add_child(tries_lbl)
	if has_node("/root/App"):
		var chip := CoinChip.make(72)
		chip.custom_minimum_size.x = 170
		row1.add_child(chip)
	counter_lbl = _label("", 30, Color(C_PANEL_TXT, 0.8))
	counter_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row1.add_child(counter_lbl)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 16)
	row2.alignment = BoxContainer.ALIGNMENT_END
	top_v.add_child(row2)
	timer_lbl = _label("0:00", 34, C_PANEL_TXT)
	timer_lbl.name = "LevelTimer"
	timer_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	timer_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timer_lbl.visible = false
	row2.add_child(timer_lbl)
	undo_btn = _button("Undo", BTN)
	undo_btn.pressed.connect(_undo)
	row2.add_child(undo_btn)
	redo_btn = _button("Redo", BTN)
	redo_btn.pressed.connect(_redo)
	row2.add_child(redo_btn)
	rot_btn = _button("Turn", BTN)
	rot_btn.pressed.connect(func() -> void: _rotate_selected(1))
	row2.add_child(rot_btn)
	rot90_btn = _button("90°", BTN)
	rot90_btn.pressed.connect(func() -> void: _rotate_selected(6))
	row2.add_child(rot90_btn)
	state_btn = _button("Off", BTN)  # editor only: switch a candle / motor / fan / conveyor off or on
	state_btn.name = "StateButton"
	state_btn.pressed.connect(_toggle_selected_state)
	state_btn.visible = false
	row2.add_child(state_btn)
	fit_btn = _button("Fit", BTN)
	fit_btn.pressed.connect(_fit_camera)
	row2.add_child(fit_btn)
	setup_btn = _button("Next", BTN)
	setup_btn.name = "SetupButton"
	setup_btn.add_theme_stylebox_override("normal", _round_style(C_GO))
	setup_btn.add_theme_stylebox_override("hover", _round_style(C_GO))
	setup_btn.add_theme_color_override("font_color", C_INK)
	setup_btn.pressed.connect(_open_setup)
	setup_btn.visible = false
	row2.add_child(setup_btn)

	# Tray at the bottom with a collapse tab.
	tray = PanelContainer.new()
	tray.name = "Tray"
	tray.add_theme_stylebox_override("panel", _panel_style(C_PANEL, 28))
	tray.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	tray.custom_minimum_size.y = TRAY_H
	tray.offset_top = -TRAY_H
	hud.add_child(tray)
	var tray_v := VBoxContainer.new()
	tray.add_child(tray_v)
	tray_tab = _button("Hide tray", BTN)
	tray_tab.custom_minimum_size = Vector2(0, TRAY_TAB_H)
	tray_tab.flat = true
	tray_tab.pressed.connect(_toggle_tray)
	tray_v.add_child(tray_tab)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tray_v.add_child(scroll)
	tray_items = HBoxContainer.new()
	tray_items.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tray_items.add_theme_constant_override("separation", 24)
	scroll.add_child(tray_items)

	# Right-side column: Play (big), Fit, Rotate, 90.
	var side := VBoxContainer.new()
	side.name = "SideButtons"
	side.add_theme_constant_override("separation", 20)
	side.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	side.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	side.grow_vertical = Control.GROW_DIRECTION_BEGIN
	side.offset_right = -24
	side.offset_bottom = -TRAY_H - 24
	hud.add_child(side)
	play_btn = _button("RUN", BTN * 1.5)
	play_btn.name = "RunButton"
	play_btn.add_theme_font_size_override("font_size", 40)
	play_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Drawn icon (play triangle / stop square) above the label, and a glossy highlight.
	var run_icon := Control.new()
	run_icon.name = "RunIcon"
	run_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	run_icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	run_icon.draw.connect(func() -> void: _draw_run_icon(run_icon))
	play_btn.add_child(run_icon)
	play_btn.add_theme_stylebox_override("normal", _run_style(C_GO))
	play_btn.add_theme_stylebox_override("pressed", _run_style(C_GO.darkened(0.2)))
	play_btn.add_theme_stylebox_override("hover", _run_style(C_GO))
	play_btn.add_theme_color_override("font_color", C_INK)
	play_btn.pressed.connect(_toggle_play)
	play_btn.set_meta("no_tap", true)  # has its own start / rewind sound
	hint_btn = _button("Hint", BTN)
	hint_btn.name = "HintButton"
	hint_btn.add_theme_font_size_override("font_size", 30)
	hint_btn.pressed.connect(_buy_hint)
	hint_btn.visible = false
	side.add_child(hint_btn)
	side.add_child(play_btn)

	toast_lbl = _label("", 36, C_PANEL_TXT)
	toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_lbl.offset_top = TOP_BAR_H + 24
	toast_lbl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast_lbl.visible = false
	hud.add_child(toast_lbl)

	# Centered via a full-rect CenterContainer so the panel sizes to its content reliably.
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(center)
	result_panel = PanelContainer.new()
	var rp_style := _panel_style(C_PANEL, 36)
	rp_style.set_corner_radius_all(36)
	rp_style.border_color = C_INK
	rp_style.set_border_width_all(6)
	result_panel.add_theme_stylebox_override("panel", rp_style)
	result_panel.visible = false
	center.add_child(result_panel)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 24)
	result_panel.add_child(rv)
	var mc := MarginContainer.new()
	for side_name in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mc.add_theme_constant_override(side_name, 40)
	rv.add_child(mc)
	var rv2 := VBoxContainer.new()
	rv2.add_theme_constant_override("separation", 24)
	mc.add_child(rv2)
	result_face = Control.new()
	result_face.name = "SadFace"
	result_face.custom_minimum_size = Vector2(160, 150)
	result_face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	result_face.draw.connect(func() -> void: FailArt.sad_face(result_face, result_face.size / 2.0, 66.0))
	result_face.visible = false
	rv2.add_child(result_face)
	stars_row = HBoxContainer.new()
	stars_row.name = "StarsRow"
	stars_row.alignment = BoxContainer.ALIGNMENT_CENTER
	stars_row.add_theme_constant_override("separation", 18)
	stars_row.visible = false
	rv2.add_child(stars_row)
	result_lbl = _label("", 44, C_PANEL_TXT)
	result_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rv2.add_child(result_lbl)
	_build_note(rv2)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	rv2.add_child(row)
	var again := _button("      Try again", BTN)
	again.name = "TryAgain"
	again.custom_minimum_size.x = 300
	var icon := Control.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.position = Vector2(22, 34)
	icon.size = Vector2(64, 64)
	icon.draw.connect(func() -> void: FailArt.retry(icon, Vector2(32, 32), 22.0, C_PANEL_TXT if not again.disabled else Color(C_PANEL_TXT, 0.35)))
	again.add_child(icon)
	again.pressed.connect(func() -> void:
		result_panel.visible = false
		_stop_run()
		if mode == "watch":
			_start_run())
	row.add_child(again)
	again_btn = again
	levels_btn = _button("Levels", BTN)
	levels_btn.pressed.connect(func() -> void: App.open_world_select())
	row.add_child(levels_btn)
	next_btn = _button("Next", BTN)
	next_btn.add_theme_stylebox_override("normal", _round_style(C_GO))
	next_btn.add_theme_stylebox_override("hover", _round_style(C_GO))
	next_btn.add_theme_color_override("font_color", C_INK)
	next_btn.pressed.connect(func() -> void:
		next_btn.disabled = true
		await App.ads.maybe_interstitial()
		App.open_level(level_number + 1))
	row.add_child(next_btn)
	submit_btn = _button("Submit", BTN)
	submit_btn.add_theme_stylebox_override("normal", _round_style(C_GO))
	submit_btn.add_theme_stylebox_override("hover", _round_style(C_GO))
	submit_btn.add_theme_color_override("font_color", C_INK)
	submit_btn.pressed.connect(_submit_daily)
	submit_btn.visible = false
	row.add_child(submit_btn)
	publish_btn = _go_button("Publish", _publish)
	publish_btn.name = "PublishButton"
	row.add_child(publish_btn)
	copy_btn = _go_button("Copy link", _copy_link)
	copy_btn.name = "CopyLinkButton"
	row.add_child(copy_btn)
	remix_btn = _button("Remix", BTN)
	remix_btn.name = "RemixButton"
	remix_btn.pressed.connect(_remix)
	row.add_child(remix_btn)
	edit_btn = _button("Edit", BTN)
	edit_btn.name = "EditButton"
	edit_btn.pressed.connect(func() -> void: _save_draft_layout(); App.open_sandbox_level("edit", sandbox_index))
	row.add_child(edit_btn)
	share_btn = _go_button("Share", _share_replay)
	share_btn.name = "ShareReplayButton"
	row.add_child(share_btn)
	watch_btn = _go_button("Try it", func() -> void: App.open_level(level_number))
	watch_btn.name = "TryItButton"
	row.add_child(watch_btn)
	for b in [publish_btn, copy_btn, remix_btn, edit_btn, share_btn, watch_btn]:
		b.visible = false
	# Economy offers (admin console decides which exist): shown on failure / out of tries.
	offers = VBoxContainer.new()
	offers.name = "Offers"
	offers.add_theme_constant_override("separation", 14)
	offers.visible = false
	rv2.add_child(offers)


## Item 16: the real-world science behind a solved level. A card under the result ("Got it" folds
## it away) and a "Science" pill that opens it again. Built once; filled per level in _show_note.
func _build_note(parent: Control) -> void:
	note_box = VBoxContainer.new()
	note_box.name = "ScienceNote"
	note_box.add_theme_constant_override("separation", 12)
	note_box.visible = false
	parent.add_child(note_box)
	note_card = PanelContainer.new()
	note_card.name = "NoteCard"
	var st := _panel_style(Color("fff4d6"), 24)
	st.border_color = Color("ffd43b")
	st.set_border_width_all(4)
	st.content_margin_left = 28
	st.content_margin_right = 28
	st.content_margin_top = 20
	st.content_margin_bottom = 20
	note_card.add_theme_stylebox_override("panel", st)
	note_box.add_child(note_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	note_card.add_child(v)
	note_law = _label("", 26, Color("b07d00"))
	note_law.name = "NoteLaw"
	v.add_child(note_law)
	note_title = _label("", 36, C_INK)
	note_title.name = "NoteTitle"
	v.add_child(note_title)
	note_text = _label("", 30, Color("3b3552"))
	note_text.name = "NoteText"
	note_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note_text.custom_minimum_size.x = 720
	v.add_child(note_text)
	var got := _button("Got it", 88.0)
	got.name = "NoteGotIt"
	got.add_theme_font_size_override("font_size", 28)
	got.size_flags_horizontal = Control.SIZE_SHRINK_END
	got.pressed.connect(func() -> void: _set_note_open(false))
	v.add_child(got)
	science_btn = _button("Science", 96.0)
	science_btn.name = "ScienceButton"
	science_btn.add_theme_font_size_override("font_size", 30)
	science_btn.add_theme_stylebox_override("normal", _round_style(Color("ffd43b")))
	science_btn.add_theme_stylebox_override("hover", _round_style(Color("ffd43b")))
	science_btn.add_theme_color_override("font_color", C_INK)
	science_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	science_btn.pressed.connect(func() -> void: _set_note_open(true))
	note_box.add_child(science_btn)


## Fill the note for this level and show it open; hidden when the level has none.
func _show_note() -> void:
	if level == null or level.note.is_empty():
		note_box.visible = false
		return
	var law := str(level.note.get("law", ""))
	note_law.text = ("SCIENCE · " + law.to_upper()) if law != "" else "SCIENCE"
	note_title.text = str(level.note["title"])
	note_text.text = str(level.note["text"])
	note_box.visible = true
	_set_note_open(true, false)


func _set_note_open(open: bool, sound: bool = true) -> void:
	note_card.visible = open
	science_btn.visible = not open
	if open and sound:
		_snd("toast", -8.0)


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _button(text: String, min_h: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(min_h, min_h)
	b.add_theme_font_size_override("font_size", 30)
	b.add_theme_color_override("font_color", C_PANEL_TXT)
	b.add_theme_color_override("font_hover_color", C_PANEL_TXT)
	b.add_theme_color_override("font_pressed_color", C_PANEL_TXT)
	b.add_theme_color_override("font_disabled_color", Color(C_PANEL_TXT, 0.35))
	b.add_theme_stylebox_override("normal", _round_style(Color("4a4670")))
	b.add_theme_stylebox_override("hover", _round_style(Color("4a4670")))
	b.add_theme_stylebox_override("pressed", _round_style(Color("6d68a0")))
	b.add_theme_stylebox_override("disabled", _round_style(Color("3a3758")))
	_press_feel(b)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.focus_mode = Control.FOCUS_NONE
	return b


func _round_style(c: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.set_corner_radius_all(28)
	s.border_color = C_INK
	s.set_border_width_all(5)
	s.content_margin_left = 20
	s.content_margin_right = 20
	UiKit.key_shadow(s)
	return s


## RUN / STOP: label sits low (the icon is drawn above it), thicker ink border, deeper shadow.
func _run_style(c: Color) -> StyleBoxFlat:
	var st := _round_style(c)
	st.content_margin_top = 84
	st.content_margin_bottom = 8
	st.set_border_width_all(6)
	st.shadow_size = 4
	st.shadow_offset = Vector2(0, 9)
	st.set_corner_radius_all(36)
	return st


func _panel_style(c: Color, radius: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.content_margin_left = 24
	s.content_margin_right = 24
	s.content_margin_top = 12
	s.content_margin_bottom = 12
	return s


# ------------------------------------------------------------------ level

func _load_level(path: String) -> void:
	var l := LevelData.load_from_file(path)
	if l == null:
		title_lbl.text = "Level failed to load"
		return
	_load_level_data(l)


func _load_level_data(l: LevelData) -> void:
	level = l
	placements = []
	history = []
	future = []
	selected = -1
	first_touch_msec = -1
	solved_msec = -1
	run_ended = false
	sim.load_level(level)
	if timer_lbl:
		timer_lbl.visible = _has_app()
		timer_lbl.text = "0:00"
	if _has_app() and mode != "watch":
		# Every level starts with full attempts the first time it is opened (console switch).
		if App.tries.enter_level(_attempt_key(), App.economy.on("refill_tries_on_new_level")):
			tries_badge.queue_redraw()
			App.report_refill()
	if not daily.is_empty():
		title_lbl.text = "Daily · Day %d" % int(daily.get("day", 0))
	else:
		title_lbl.text = ("%d · " % level_number if level_number > 0 else "") + level.title
	back_btn.visible = level_number > 0 or not daily.is_empty() or mode in ["edit", "verify", "shared"]
	_rebuild_tray()
	_refresh_hud()
	stage_bg.queue_redraw()
	_make_backdrop()
	if _is_boss_level():
		_cast_react.call_deferred("boss_open")  # Krook taunts when his machine opens
	# A hint bought earlier for this level is shown again, free.
	if mode == "campaign" and level_number > 0 and has_node("/root/App") and App.save.has_hint(level_number) \
			and not level.reference_solution.is_empty() and _hint_shown < 0:
		_show_hint.call_deferred()


func _rebuild_tray() -> void:
	for c in tray_items.get_children():
		c.queue_free()
	tray_counts = {}
	for part in level.tray:
		tray_counts[part] = level.tray[part]
	for part in level.tray:
		var item := _make_tray_item(part)
		tray_items.add_child(item)
	_refresh_tray_counts()


func _make_tray_item(part: String) -> Control:
	var item := PanelContainer.new()
	item.name = "Tray_" + part
	item.custom_minimum_size = Vector2(220, 220)
	item.add_theme_stylebox_override("panel", _round_style(Color("3a3758")))
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.set_meta("part", part)
	# The icon lives in the tile's top band, clipped there: parts that draw past their shape (cart
	# wheels, the push button's cap) never run into the name and count line below.
	var icon_box := Control.new()  # PanelContainer stretches direct children; this keeps the band
	icon_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var icon_clip := Control.new()
	icon_clip.name = "IconClip"
	icon_clip.clip_contents = true
	icon_clip.position = Vector2(0, 0)
	icon_clip.size = Vector2(220, 156)
	icon_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_box.add_child(icon_clip)
	item.add_child(icon_box)
	var holder := Node2D.new()
	holder.position = Vector2(110, 80)
	icon_clip.add_child(holder)
	var preview := PartFactory.create(Placement.new(part, Vector2i.ZERO, 0), 9000, false)
	if preview:
		_disable_collisions(preview)
		var def := PartRegistry.get_def(part)
		var s: Dictionary = def["shape"]
		var w: float = float(s.get("w", s.get("radius", 40) * 2.0))
		var h: float = float(s.get("h", s.get("radius", 40) * 2.0))
		var k: float = minf(170.0 / maxf(w, 1.0), 76.0 / maxf(h, 1.0))
		preview.scale = Vector2(k, k)
		holder.add_child(preview)
	# "i" badge: what does this part do? (opens the info card with a live demo)
	var info := PanelContainer.new()
	info.name = "Info"
	var ist := StyleBoxFlat.new()
	ist.bg_color = Color("6ec6ff")
	ist.set_corner_radius_all(28)
	ist.border_color = C_INK
	ist.set_border_width_all(4)
	info.add_theme_stylebox_override("panel", ist)
	info.custom_minimum_size = Vector2(56, 56)
	info.size = Vector2(56, 56)
	info.position = Vector2(220 - 56 - 8, 8)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var il := _label("i", 34, C_INK)
	il.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	il.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	info.add_child(il)
	var badge_holder := Control.new()  # PanelContainer stretches direct children; this keeps the corner spot
	badge_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_holder.add_child(info)
	item.add_child(badge_holder)
	if part == "rope":
		# Item 25: "Draw" turns the next drag into a drawn rope path (ring -> pulleys -> ring).
		var dh := Control.new()
		dh.name = "DrawHolder"
		dh.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var draw := Button.new()
		draw.name = "DrawRope"
		draw.text = "Draw"
		draw.toggle_mode = true
		draw.position = Vector2(8, 8)
		draw.size = Vector2(104, 56)
		draw.add_theme_font_size_override("font_size", 26)
		for k in ["normal", "hover", "focus"]:
			draw.add_theme_stylebox_override(k, _round_style(Color("ffd43b")))
		draw.add_theme_stylebox_override("pressed", _round_style(Color("51cf66")))
		draw.add_theme_color_override("font_color", C_INK)
		draw.add_theme_color_override("font_pressed_color", C_INK)
		draw.toggled.connect(func(on: bool) -> void: _set_drawing_rope(on))
		dh.add_child(draw)
		item.add_child(dh)
	var count := _label("", 30, C_PANEL_TXT)
	count.name = "Count"
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Name and count on a fixed band at the tile's foot, under the icon band (PanelContainer would
	# stretch the label over the whole tile and centre the text on the icon).
	count.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	count.offset_top = -58
	count.offset_bottom = -6
	count.clip_text = true
	if str(PartRegistry.get_def(part).get("name", part)).length() > 9:
		count.add_theme_font_size_override("font_size", 24)  # "Magnet cart  ×1" fits the tile
	var count_box := Control.new()
	count_box.name = "CountBox"
	count_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count_box.add_child(count)
	item.add_child(count_box)
	return item


func _refresh_tray_counts() -> void:
	for item in tray_items.get_children():
		var part: String = item.get_meta("part")
		var left: int = _tray_left(part)
		var def := PartRegistry.get_def(part)
		item.get_node("CountBox/Count").text = ("%s  ∞" % def.get("name", part)) if mode == "edit" else ("%s  ×%d" % [def.get("name", part), left])
		item.modulate.a = 1.0 if left > 0 else 0.4


func _tray_left(part: String) -> int:
	var used := 0
	for p in placements:
		if p.part == part:
			used += 1
	return int(level.tray.get(part, 0)) - used


## Pip and Krook stand on the floor strip under the stage, a little smaller than their art size, and
## Krook stops left of the RUN/STOP column, so neither covers the machine's buttons, the tray or the
## top bar. While building the tray is up, so they stand above it.
func _layout_cast(editing: bool) -> void:
	if cast == null:
		return
	cast.scale_factor = CAST_SCALE
	cast.bottom_margin = (TRAY_H + 20.0) if editing and not tray_collapsed else 16.0
	var vw := get_viewport_rect().size.x
	cast.right_margin = maxf(0.0, vw - play_btn.get_global_rect().position.x + 12.0) if play_btn else 0.0
	cast.queue_redraw()


func _refresh_hud() -> void:
	var editing := not sim.running and not run_ended
	if backdrop:
		backdrop.set_building(editing)  # build grid only while placing parts
	_layout_cast(editing)
	counter_lbl.text = ("%d parts" % placements.size() if mode == "edit" else "%d / %d parts" % [placements.size(), level.slots]) if level else ""
	undo_btn.disabled = history.is_empty() or not editing
	redo_btn.disabled = future.is_empty() or not editing
	rot_btn.disabled = selected < 0 or not editing
	rot90_btn.disabled = rot_btn.disabled
	setup_btn.visible = mode == "edit" and editing
	hint_btn.visible = editing and _hint_available() and _hint_shown < 0
	var sk := _state_key(placements[selected].part) if selected >= 0 and selected < placements.size() else ""
	state_btn.visible = mode == "edit" and editing and sk != ""
	if state_btn.visible:
		var on := _state_value(placements[selected], sk)
		state_btn.text = ("Unlit" if on else "Light") if sk == "lit" else ("Off" if on else "On")
	tries_badge.visible = mode in ["campaign", "daily"]
	tries_lbl.visible = tries_badge.visible
	play_btn.text = "STOP" if (sim.running or run_ended) else ("TEST" if mode == "edit" else "RUN")
	play_btn.get_node("RunIcon").queue_redraw()
	play_btn.add_theme_stylebox_override("normal", _run_style(C_ACCENT if (sim.running or run_ended) else C_GO))
	play_btn.add_theme_stylebox_override("hover", _run_style(C_ACCENT if (sim.running or run_ended) else C_GO))
	play_btn.add_theme_stylebox_override("pressed", _run_style((C_ACCENT if (sim.running or run_ended) else C_GO).darkened(0.2)))
	tray.visible = editing and not tray_collapsed
	tray_tab.text = "Show tray" if tray_collapsed else "Hide tray"
	_refresh_tray_counts()
	ring_visible = selected >= 0 and editing
	if ring_visible:
		ring_pos = Grid.cell_to_world(placements[selected].cell)
	overlay.queue_redraw()


# ------------------------------------------------------------------ camera

func _stage_viewport_rect() -> Rect2:
	var vs := get_viewport_rect().size
	var bottom := vs.y - (TRAY_TAB_H + 24 if tray_collapsed else TRAY_H)
	return Rect2(0, TOP_BAR_H, vs.x, bottom - TOP_BAR_H)


func _fit_camera() -> void:
	var r := _stage_viewport_rect()
	var zoom := minf(r.size.x / Grid.STAGE_PX.x, r.size.y / Grid.STAGE_PX.y)
	fit_zoom = zoom
	camera.zoom = Vector2(zoom, zoom)
	# Put the stage centre at the centre of the available rect.
	var vs := get_viewport_rect().size
	var screen_center := r.get_center()
	camera.position = Vector2(Grid.STAGE_PX) / 2.0 - (screen_center - vs / 2.0) / zoom
	_clamp_camera()


## Small parts are hard to see when the whole stage fits a phone (Bassel 2026-12-21: the new levels'
## parts were "too small and unclear what they are"). A level opens zoomed on the parts that matter:
## every stage part but the plain planks, and where the player's parts go, with a margin; never closer
## than 2.2x the whole-stage view. Fit (and a double tap) still shows the whole stage.
func _focus_on_action() -> void:
	if level == null:
		return
	var box := Rect2()
	var any := false
	for pl in level.fixed + level.reference_solution:
		if pl.part == "plank" or pl.part == "rope":
			continue
		var sh: Dictionary = PartRegistry.get_def(pl.part).get("shape", {})
		var ext := Vector2(float(sh.get("w", float(sh.get("radius", 24)) * 2.0)), float(sh.get("h", float(sh.get("radius", 24)) * 2.0)))
		var r := Rect2(Grid.cell_to_world(pl.cell) - ext / 2.0, ext)
		box = r if not any else box.merge(r)
		any = true
	if not any:
		return
	box = box.grow(Grid.TILE * 2.5)
	var vr := _stage_viewport_rect()
	var zoom := clampf(minf(vr.size.x / box.size.x, vr.size.y / box.size.y), fit_zoom, fit_zoom * 2.2)
	if zoom < fit_zoom * 1.15:
		return
	camera.zoom = Vector2(zoom, zoom)
	var vs := get_viewport_rect().size
	camera.position = box.get_center() - (vr.get_center() - vs / 2.0) / zoom
	_clamp_camera()


func _clamp_camera() -> void:
	var z := camera.zoom.x
	var vs := get_viewport_rect().size
	var half := vs / (2.0 * z)
	var margin := Grid.TILE * 2.0
	var minp := Vector2(-margin, -margin) + half
	var maxp := Vector2(Grid.STAGE_PX) + Vector2(margin, margin) - half
	camera.position.x = clampf(camera.position.x, minf(minp.x, maxp.x), maxf(minp.x, maxp.x))
	camera.position.y = clampf(camera.position.y, minf(minp.y, maxp.y), maxf(minp.y, maxp.y))
	_apply_view()


## screen = (world - camera.position) * zoom + viewport_size / 2, set only when it actually changes.
func _apply_view() -> void:
	var z := camera.zoom.x * view_punch
	var xf := Transform2D(0.0, Vector2(z, z), 0.0, get_viewport_rect().size / 2.0 - camera.position * z + view_shake)
	if not get_viewport().canvas_transform.is_equal_approx(xf):
		get_viewport().canvas_transform = xf


func _on_resized() -> void:
	_fit_camera()


func _screen_to_world(p: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform().affine_inverse() * p


func _world_to_screen(p: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform() * p


# ------------------------------------------------------------------ input

## All touch handling lives here. Buttons are real Controls and get the (emulated) mouse
## events; a touch that starts on a Button is left alone. Mouse events are ignored on purpose:
## the project emulates touch from mouse, so desktop testing goes through the same path.
func _input(event: InputEvent) -> void:
	if _touch_log != null and (event is InputEventScreenTouch or event is InputEventScreenDrag):
		_log_touch(event)
	if (info_card != null and is_instance_valid(info_card)) or hud.has_node("SandboxSetup") \
			or (has_node("/root/App") and App.modal_open > 0):
		# Modal overlays (part card, sandbox setup, shop, ads) get the touches, but a finger lifted
		# meanwhile is still forgotten here, or it would stay "down" and turn every later one-finger
		# touch into a pinch (Bassel 2026-12-19: parts would not move until he had pinched).
		if event is InputEventScreenTouch and not event.pressed and touches.has(event.index):
			touches.erase(event.index)
			if drag.get("index", -1) == event.index:
				_cancel_drag()
			pinch_start_dist = 0.0
		return
	if intro != null and is_instance_valid(intro):
		# A tap on the top bar or the tray closes the card and still does what it does (Back, a part's
		# info, dragging a part out); a tap on the play area only closes the card. Buttons are pressed by
		# the mouse event Godot makes from a touch, so both kinds go through.
		if (event is InputEventScreenTouch or event is InputEventMouseButton) and event.pressed \
				and not _stage_viewport_rect().has_point(event.position):
			intro.close()
			intro = null
			return
		if event is InputEventScreenTouch:
			intro.on_touch(event.pressed)
			if not event.pressed and not is_instance_valid(intro):
				intro = null
		get_viewport().set_input_as_handled()
		return
	if _drawing_rope and _rope_draw_input(event):
		return
	if event is InputEventScreenTouch:
		_idle_s = 0.0
		if event.pressed and touches.is_empty() and _title_tapped(event.position):
			open_intro()
			get_viewport().set_input_as_handled()
			return
		if event.pressed and _panel_due >= 0.0:
			_end_tumble()  # a tap skips the after-the-end tumble
			return
		if event.pressed:
			_forget_lifted_fingers(event.index)
			if _on_hud_button(event.position):
				return
			touches[event.index] = event.position
			if touches.size() == 2:
				_lp_token += 1
				_cancel_drag()  # second finger means pinch/pan
				_begin_pinch()
			elif touches.size() == 1:
				var tray_part := _tray_part_at(event.position)
				if tray_part != "":
					_tray_touch(tray_part, event.index, event.position)
				else:
					_touch_down(event.index, event.position, event.double_tap)
			get_viewport().set_input_as_handled()
		else:
			if not touches.has(event.index):
				return
			if touches.size() == 2:
				pinch_start_dist = 0.0
			touches.erase(event.index)
			if drag.get("index", -1) == event.index:
				_end_drag(event.index, event.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		if not touches.has(event.index):
			return
		touches[event.index] = event.position
		if touches.size() >= 2:
			_update_pinch()
		elif drag.get("index", -1) == event.index:
			_update_drag(event.index, event.position)
		get_viewport().set_input_as_handled()


## Drops fingers the browser says are no longer down (see TouchGuard). Called on every new touch.
func _forget_lifted_fingers(just_pressed: int) -> void:
	if touches.is_empty():
		return
	for k in TouchGuard.stale(touches, just_pressed, TouchGuard.browser_ids()):
		touches.erase(k)
		if drag.get("index", -1) == k:
			_cancel_drag()
		pinch_start_dist = 0.0
		if _touch_log != null:
			_touch_log_line("forgot stale finger %s" % str(k))


func _log_touch(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_touch_log_line("%s #%d (%d,%d)%s" % ["down" if event.pressed else ("cancel" if event.canceled else "up"),
				event.index, int(event.position.x), int(event.position.y), " x2" if event.double_tap else ""])
	elif Time.get_ticks_msec() - _touch_log_drag_ms > 250:
		_touch_log_drag_ms = Time.get_ticks_msec()
		_touch_log_line("move #%d (%d,%d)" % [event.index, int(event.position.x), int(event.position.y)])


func _touch_log_line(line: String) -> void:
	TouchGuard.console("%s | fingers %s drag %s cam %s z %.2f" % [line, str(touches.keys()), str(drag.get("kind", "-")),
			str(camera.position.round()), camera.zoom.x])
	_touch_log_lines.append(line)
	while _touch_log_lines.size() > 14:
		_touch_log_lines.pop_front()
	var ids = TouchGuard.browser_ids()
	_touch_log.text = "fingers %s  browser %s  drag %s\n%s" % [str(touches.keys()), str(ids),
			str(drag.get("kind", "-")), "\n".join(_touch_log_lines)]


## Rope drawing (item 25): with the rope's "Draw" toggle on, one finger drags a path from a ring,
## over pulleys and under pulley blocks, to another ring. The drawer turns it into ordinary rope
## placements (one per segment), so solutions, replays and hashes see nothing new. Two fingers still
## pinch and pan; HUD buttons still work. True when the event was used.
func _rope_draw_input(event: InputEvent) -> bool:
	if sim.running or run_ended:
		_set_drawing_rope(false)
		return false
	if event is InputEventScreenTouch:
		if event.pressed and (_on_hud_button(event.position) or _tray_part_at(event.position) != ""):
			return false
		if event.pressed:
			_forget_lifted_fingers(event.index)
		if event.pressed and touches.size() == 0:
			rope_drawer.parts = sim.parts
			rope_drawer.max_cells = int(PartRegistry.get_def("rope").get("max_length_cells", 30))
			if rope_drawer.begin(_screen_to_world(event.position)):
				touches[event.index] = event.position
				_note_first_touch()
			else:
				_toast("Start the rope on a ring (a snap point)")
			get_viewport().set_input_as_handled()
			return true
		if not event.pressed and rope_drawer.active and touches.has(event.index) and touches.size() == 1:
			touches.erase(event.index)
			_finish_rope_drawing(rope_drawer.finish(_screen_to_world(event.position)))
			get_viewport().set_input_as_handled()
			return true
		if rope_drawer.active and event.pressed:
			rope_drawer.cancel()  # a second finger: give the touches back to pinch/pan
			touches.clear()
		return false
	if event is InputEventScreenDrag and rope_drawer.active and touches.size() == 1 and touches.has(event.index):
		touches[event.index] = event.position
		rope_drawer.drag(_screen_to_world(event.position))
		get_viewport().set_input_as_handled()
		return true
	return false


func _finish_rope_drawing(plan: Dictionary) -> void:
	rope_drawer.cancel()
	if not plan.get("ok", false):
		_toast(str(plan.get("error", "That path can't be tied")), true)
		return
	var new: Array = plan["placements"]
	if _tray_left("rope") < new.size():
		_toast("This path needs %d ropes, you have %d" % [new.size(), _tray_left("rope")], true)
		return
	if mode != "edit" and placements.size() + new.size() > level.slots:
		_toast("Not enough part slots for this path", true)
		return
	_push_history()
	for pl in new:
		placements.append(pl)
	selected = placements.size() - 1
	sim.set_player_parts(placements)
	_snd("place")
	_set_drawing_rope(false)
	_refresh_hud()


func _set_drawing_rope(on: bool) -> void:
	if on == _drawing_rope:
		return
	_drawing_rope = on
	if not on and rope_drawer:
		rope_drawer.cancel()
	var t := tray_items.get_node_or_null("Tray_rope/DrawHolder/DrawRope") as Button if tray_items else null
	if t:
		t.set_pressed_no_signal(on)
	if on:
		_cancel_drag()
		selected = -1
		_toast("Drag from a ring, over the pulleys, to another ring")
	_refresh_hud()


func _on_hud_button(pos: Vector2) -> bool:
	for b in _all_buttons(hud):
		if b.visible and b.is_visible_in_tree() and b.get_global_rect().has_point(pos):
			return true
	return false


func _all_buttons(n: Node) -> Array:
	var out := []
	if n is Button:
		out.append(n)
	for c in n.get_children():
		out.append_array(_all_buttons(c))
	return out


func _tray_part_at(pos: Vector2) -> String:
	if not tray.visible or tray_collapsed:
		return ""
	for item in tray_items.get_children():
		if item.get_global_rect().has_point(pos):
			return item.get_meta("part")
	return ""


func _tray_touch(part: String, index: int, pos: Vector2) -> void:
	if sim.running or run_ended:
		return
	var item := tray_items.get_node_or_null("Tray_" + part)
	if item and item.find_child("Info", true, false).get_global_rect().grow(18).has_point(pos):
		open_info(part)
		return
	if _tray_left(part) <= 0:
		_toast("No %s left" % str(PartRegistry.get_def(part).get("name", part)).to_lower(), true)
		return
	if placements.size() >= level.slots:
		_toast(("A level holds at most %d parts" % level.slots) if mode == "edit" else "No parts left: remove one to place another", true)
		return
	_note_first_touch()
	_begin_tray_drag(part, index, pos)


func _touch_down(index: int, pos: Vector2, double_tap: bool) -> void:
	if _touch_log != null:
		_touch_log_line("touch_down at %s stage %s running %s" % [str(pos.round()), str(_stage_viewport_rect()), str(sim.running or run_ended)])
	if sim.running or run_ended:
		return
	if not _stage_viewport_rect().has_point(pos):
		return
	var wp := _screen_to_world(pos)
	# Rotation ring handle?
	if ring_visible:
		var handle := ring_pos + Vector2(RING_R, 0).rotated(Grid.steps_to_radians(placements[selected].rot))
		if wp.distance_to(handle) <= RING_GRAB / camera.zoom.x * fit_zoom:
			_note_first_touch()
			drag = {"kind": "rotate", "index": index, "start": pos, "start_rot": placements[selected].rot}
			return
		var d := wp.distance_to(ring_pos)
		if double_tap and absf(d - RING_R) <= RING_GRAB:
			_rotate_selected(6)
			return
	# Parts crowded under the finger: a long press opens the picker (PartPicker).
	var under := _parts_under(wp)
	if under.size() >= 2:
		_arm_long_press(index, pos, under)
	# The selected part wins a touch near it: picking it in the picker is how a player reaches a part
	# that lies under or beside another one.
	var hit := -1
	if selected >= 0 and selected < placements.size() and _placed_distance(selected, wp) <= TOUCH_R / camera.zoom.x:
		hit = selected
	# A placed, movable part exactly under the finger?
	if hit < 0:
		hit = _part_at(wp)
	# A fixed part exactly under the finger: show what it does (beats a near miss on a placed part).
	var fixed_id := _fixed_part_at(wp) if hit < 0 else ""
	if hit < 0 and fixed_id == "":
		hit = _part_near(wp)  # finger-sized near miss (thin planks are ~9 pt tall on a phone)
	if _touch_log != null:
		_touch_log_line("touch_down hit %d fixed '%s' world %s" % [hit, fixed_id, str(wp.round())])
	if hit >= 0:
		_note_first_touch()
		drag = {"kind": "part", "index": index, "start": pos, "pidx": hit, "moved": false}
		return
	if fixed_id != "" and not double_tap:
		if under.size() >= 2:
			drag = {"kind": "fixed_tap", "index": index, "start": pos, "part": fixed_id}  # info on release, unless held
		else:
			open_info(fixed_id)
		return
	# Empty stage: double tap fits, single tap deselects.
	if double_tap:
		_fit_camera()
	selected = -1
	_refresh_hud()


func _begin_tray_drag(part: String, index: int, pos: Vector2) -> void:
	drag = {"kind": "tray", "index": index, "start": pos, "part": part}
	_spawn_floating(Placement.new(part, Vector2i.ZERO, 0))
	_snd("pick")
	_update_drag(index, pos)


func _update_drag(_index: int, pos: Vector2) -> void:
	match drag.get("kind", ""):
		"tray":
			_move_floating(pos)
		"part":
			if not drag["moved"] and pos.distance_to(drag["start"]) > TAP_SLOP:
				# Promote tap to drag: lift the part off the stage.
				drag["moved"] = true
				var pl: Placement = placements[drag["pidx"]]
				drag["lifted"] = pl.duplicate_placement()
				# Keep the part exactly where the finger holds it. (It used to jump LIFT above the
				# finger and land there, so the next touch where the finger was missed it; Bassel,
				# 2026-12-18: "I lose the ability to control the items by touch".)
				drag["grab"] = Grid.cell_to_world(pl.cell) - _screen_to_world(drag["start"])
				_remove_placement_silent(drag["pidx"])
				selected = -1
				_spawn_floating(drag["lifted"])
				_snd("pick")
			if drag["moved"]:
				_move_floating(pos)
		"rotate":
			var wp := _screen_to_world(pos)
			var ang := (wp - ring_pos).angle()
			var steps := Grid.radians_to_steps(ang)
			if steps != placements[selected].rot:
				placements[selected].rot = steps
				sim.set_player_parts(placements)
				_snd("rotate", -6.0)
				_refresh_hud()


func _end_drag(_index: int, pos: Vector2) -> void:
	_lp_token += 1  # a lifted finger is not a long press
	match drag.get("kind", ""):
		"fixed_tap":
			if pos.distance_to(drag["start"]) <= TAP_SLOP:
				open_info(str(drag["part"]))
		"tray":
			_drop_floating(pos, drag["part"], null)
		"part":
			if drag["moved"]:
				_drop_floating(pos, drag["lifted"].part, drag["lifted"])
			else:
				selected = drag["pidx"]
				_refresh_hud()
		"rotate":
			if placements[selected].rot != drag["start_rot"]:
				_commit_history_with_previous(drag["start_rot"])
	drag = {}


func _cancel_drag() -> void:
	if drag.get("kind", "") == "part" and drag.get("moved", false):
		# Put the lifted part back where it was.
		placements.append(drag["lifted"])
		sim.set_player_parts(placements)
	_clear_floating()
	drag = {}
	_refresh_hud()


## Rotation commits need the pre-rotation state in history, so rebuild that snapshot.
func _commit_history_with_previous(start_rot: int) -> void:
	var prev: Array[Placement] = []
	for p in placements:
		prev.append(p.duplicate_placement())
	prev[selected].rot = start_rot
	history.append(prev)
	future.clear()
	_refresh_hud()


# ------------------------------------------------------------------ long press on crowded parts

const LONG_PRESS_S := 0.45
var _lp_token := 0
var picker: PartPicker = null


## Every part whose outline is within a finger of wp (placed and level parts), nearest first.
func _parts_under(wp: Vector2) -> Array:
	var r := TOUCH_R / camera.zoom.x
	var out: Array = []
	for i in placements.size():
		var d := _placed_distance(i, wp)
		if d <= r:
			out.append({"kind": "placed", "index": i, "part": placements[i].part, "d": d, "cell": placements[i].cell})
	if level != null:
		for i in level.fixed.size():
			var pl: Placement = level.fixed[i]
			var shape: Dictionary = PartRegistry.get_def(pl.part).get("shape", {})
			if str(shape.get("type", "")) == "none":
				continue
			var d := shape_distance(shape, Grid.cell_to_world(pl.cell), Grid.steps_to_radians(pl.rot), wp)
			if d <= r:
				out.append({"kind": "fixed", "index": i, "part": pl.part, "d": d, "cell": pl.cell})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["d"] < b["d"])
	return out.slice(0, 6)


func _placed_distance(i: int, wp: Vector2) -> float:
	var pl: Placement = placements[i]
	var shape: Dictionary = PartRegistry.get_def(pl.part).get("shape", {})
	return shape_distance(shape, Grid.cell_to_world(pl.cell), Grid.steps_to_radians(pl.rot), wp)


func _arm_long_press(index: int, pos: Vector2, under: Array) -> void:
	_lp_token += 1
	var token := _lp_token
	get_tree().create_timer(LONG_PRESS_S).timeout.connect(func() -> void:
		if token != _lp_token or not is_inside_tree() or sim.running or run_ended:
			return
		if not touches.has(index) or touches.size() != 1 or touches[index].distance_to(pos) > TAP_SLOP:
			return
		if drag.get("moved", false):
			return
		_open_picker(pos, under))


func _open_picker(pos: Vector2, under: Array) -> void:
	drag = {}  # nothing was lifted yet: the press just becomes the picker
	selected = -1
	var entries: Array = []
	for u in under:
		var e: Dictionary = u.duplicate()
		e["screen"] = _world_to_screen(Grid.cell_to_world(u["cell"]))
		entries.append(e)
	var shot: Image = null
	var tex := get_viewport().get_texture()
	if tex != null:
		shot = tex.get_image()
	picker = PartPicker.open(hud, pos, entries, shot)
	picker.picked.connect(_on_picked)
	_snd("pick")
	_refresh_hud()


func _on_picked(e: Dictionary) -> void:
	picker = null
	if e["kind"] == "placed" and int(e["index"]) < placements.size():
		selected = int(e["index"])
		_snd("rotate", -6.0)
		_refresh_hud()
	elif e["kind"] == "fixed":
		open_info(str(e["part"]))


func _part_at(wp: Vector2) -> int:
	var space := world.get_world_2d().direct_space_state
	var q := PhysicsPointQueryParameters2D.new()
	q.position = wp
	q.collide_with_areas = false
	q.collide_with_bodies = true
	var hits := space.intersect_point(q, 8)
	var best := -1
	for h in hits:
		var node: Node = h["collider"]
		if node.has_meta("is_fixed") and not node.get_meta("is_fixed"):
			var idx: int = int(node.get_meta("part_index")) - level.fixed.size()
			if idx >= 0 and idx < placements.size():
				best = idx
	return best


## Bug (Bassel 2026-11-05, video): a placed plank could not be selected again until he zoomed in.
## At fit zoom a plank is 24 px thick = ~9 pt on an iPhone, and the old fallback only caught taps
## within ~22 pt of the plank's CENTRE, so taps on the plank's body missed and deselected instead.
## Now: the placed part whose outline is nearest the finger, within TOUCH_R screen px at any zoom.
const TOUCH_R := 60.0  # design px on screen = ~46 pt finger diameter on a phone

func _part_near(wp: Vector2) -> int:
	var r := TOUCH_R / camera.zoom.x
	var best := -1
	var best_d := INF
	for i in placements.size():
		var pl: Placement = placements[i]
		var shape: Dictionary = PartRegistry.get_def(pl.part).get("shape", {})
		var c := Grid.cell_to_world(pl.cell)
		var d := shape_distance(shape, c, Grid.steps_to_radians(pl.rot), wp)
		# Ties (finger inside two parts' reach): the closer centre wins.
		d += wp.distance_to(c) * 0.001
		if d <= r and d < best_d:
			best_d = d
			best = i
	return best


## Distance from p to a part's outline (0 inside). rect/basket = rotated box, circle = disc,
## shapeless parts (rope) = their placement point.
static func shape_distance(shape: Dictionary, center: Vector2, rot: float, p: Vector2) -> float:
	var local := (p - center).rotated(-rot)
	match str(shape.get("type", "")):
		"rect", "basket":
			var half := Vector2(float(shape.get("w", 0)), float(shape.get("h", 0))) / 2.0
			var q := Vector2(maxf(absf(local.x) - half.x, 0.0), maxf(absf(local.y) - half.y, 0.0))
			return q.length()
		"circle":
			return maxf(local.length() - float(shape.get("radius", 0)), 0.0)
		_:
			return local.length()


func _fixed_part_at(wp: Vector2) -> String:
	var space := world.get_world_2d().direct_space_state
	var q := PhysicsPointQueryParameters2D.new()
	q.position = wp
	q.collide_with_areas = false
	q.collide_with_bodies = true
	for h in space.intersect_point(q, 8):
		var node: Node = h["collider"]
		if node.has_meta("is_fixed") and node.get_meta("is_fixed"):
			return str(node.get_meta("part_id"))
	return ""


func open_info(part: String) -> void:
	if info_card != null and is_instance_valid(info_card):
		return
	touches.clear()
	_cancel_drag()
	info_card = PartInfoCard.open(hud, part)


# ------------------------------------------------------------------ floating part + ghost

func _spawn_floating(pl: Placement) -> void:
	_clear_floating()
	floating = PartFactory.create(pl, 9001, false)
	ghost = PartFactory.create(pl, 9002, false)
	for n in [floating, ghost]:
		if n:
			_disable_collisions(n)
			overlay.add_child(n)
	if ghost:
		ghost.set_ghost(true)
	drag["rot"] = pl.rot


func _move_floating(pos: Vector2) -> void:
	if floating == null:
		return
	var wp := _screen_to_world(pos) + _float_offset()
	floating.position = wp
	floating.rotation = Grid.steps_to_radians(drag["rot"])
	var cell := Grid.world_to_cell(wp)
	var over_tray := not _stage_viewport_rect().has_point(pos)
	_rope_preview = {}
	if ghost.get_meta("part_id") == "rope":
		cell = _snap_rope(wp, cell)
	ghost_valid = Grid.in_stage(cell) and not over_tray and not _overlaps(cell, drag["rot"])
	ghost.visible = not over_tray
	ghost.position = Grid.cell_to_world(cell)
	ghost.rotation = floating.rotation
	ghost.modulate = Color(1, 1, 1, 0.45) if ghost_valid else Color(1, 0.3, 0.3, 0.45)
	overlay.queue_redraw()


## Where the floating part sits relative to the finger, in world units. A part pulled from the tray
## floats LIFT above the finger so the finger doesn't hide it; a part picked up from the stage keeps
## the spot the finger grabbed, so it lands under the finger and the next touch finds it.
func _float_offset() -> Vector2:
	if drag.has("grab"):
		return drag["grab"]
	return LIFT / camera.zoom.x * fit_zoom


func _drop_floating(pos: Vector2, part: String, lifted: Placement) -> void:
	var wp := _screen_to_world(pos) + _float_offset()
	var cell := Grid.world_to_cell(wp)
	if part == "rope":
		cell = _snap_rope(wp, cell)
		var will := _rope_preview.duplicate()
		_rope_preview = {}
		if will.get("a", {}).is_empty():
			_toast("Drop the rope's end on a snap point (the rings)")
		elif will.get("b", {}).is_empty():
			_toast("Nothing to tie to in reach: point it at another snap point")
	var over_tray := not _stage_viewport_rect().has_point(pos)
	_clear_floating()
	if over_tray:
		# Returned to the tray. If it came from the stage, that is a removal (undoable).
		if lifted != null:
			placements.append(lifted)
			sim.set_player_parts(placements)
			_push_history()
			placements.pop_back()
			sim.set_player_parts(placements)
			future.clear()
		_refresh_hud()
		return
	if not Grid.in_stage(cell) or _overlaps(cell, drag["rot"]):
		_toast("Can't place it there", true)
		if lifted != null:
			placements.append(lifted)
			sim.set_player_parts(placements)
		_refresh_hud()
		return
	if lifted != null:
		placements.append(lifted)  # restore then record the move as one history step
	_push_history()
	if lifted != null:
		placements.pop_back()
	var placed := Placement.new(part, cell, drag["rot"])
	if lifted != null:
		placed.state = lifted.state.duplicate()  # a moved part keeps its start state (unlit, off)
	placements.append(placed)
	selected = placements.size() - 1
	sim.set_player_parts(placements)
	_snd("place")
	_refresh_hud()


## Rope auto-snap: the end jumps to the nearest snap point and the rope aims at the nearest target
## (pulleys first). Returns the snapped cell; updates drag["rot"] and the preview drawn in the overlay.
func _snap_rope(wp: Vector2, cell: Vector2i) -> Vector2i:
	var maxc := int(PartRegistry.get_def("rope").get("max_length_cells", 30))
	var a := RopeScript.snap_a(sim.parts, wp, ROPE_MAGNET_CELLS * Grid.CELL)
	if not a.is_empty():
		cell = Grid.world_to_cell(a["pos"])
		var r := RopeScript.best_rot(sim.parts, cell, int(drag.get("rot", 0)), maxc)
		if r >= 0:
			drag["rot"] = r
			if floating:
				floating.rotation = Grid.steps_to_radians(r)
	_rope_preview = RopeScript.resolve(sim.parts, cell, int(drag.get("rot", 0)), maxc)
	return cell


func _clear_floating() -> void:
	for n in [floating, ghost]:
		if n and is_instance_valid(n):
			n.queue_free()
	floating = null
	ghost = null
	overlay.queue_redraw()


func _disable_collisions(n: Node) -> void:
	if n is CollisionObject2D:
		n.collision_layer = 0
		n.collision_mask = 0
	for c in n.get_children():
		_disable_collisions(c)


## True when a part of this kind at (cell, rot) would overlap an existing part.
func _overlaps(cell: Vector2i, rot: int) -> bool:
	if ghost == null:
		return false
	var space := world.get_world_2d().direct_space_state
	var def := PartRegistry.get_def(ghost.get_meta("part_id"))
	var shape := PartFactory.make_shape(def)
	if shape == null:
		return false
	var q := PhysicsShapeQueryParameters2D.new()
	q.shape = shape
	q.transform = Transform2D(Grid.steps_to_radians(rot), Grid.cell_to_world(cell))
	q.collide_with_areas = false
	q.margin = -2.0
	var hits := space.intersect_shape(q, 8)
	var part_id: String = ghost.get_meta("part_id")
	for h in hits:
		var node: Node = h["collider"]
		if not node.has_meta("part_index") or int(node.get_meta("part_index")) >= 9000:
			continue
		if _attaches(part_id, cell, node):
			continue  # same-cell attachment (plank/conveyor/pulley on a motor), not an overlap
		return true
	return false


## A motor and a plank/conveyor/pulley on the SAME cell are an attachment, which the editor must
## allow even though their shapes intersect (see docs/DESIGN.md "Parts").
const ATTACHES_TO_MOTOR := ["plank", "conveyor", "pulley", "gear_small", "gear_large"]


func _attaches(part_id: String, cell: Vector2i, other: Node) -> bool:
	if Vector2i(other.get_meta("cell")) != cell:
		return false
	var other_id: String = other.get_meta("part_id")
	return (part_id == "motor" and other_id in ATTACHES_TO_MOTOR) or (other_id == "motor" and part_id in ATTACHES_TO_MOTOR)


# ------------------------------------------------------------------ pinch / pan

func _begin_pinch() -> void:
	if _touch_log != null:
		_touch_log_line("pinch begins")
	var pts := touches.values()
	pinch_start_dist = pts[0].distance_to(pts[1])
	pinch_start_zoom = camera.zoom.x
	pinch_start_cam = camera.position
	pinch_start_mid = (pts[0] + pts[1]) / 2.0


func _update_pinch() -> void:
	var pts := touches.values()
	if pts.size() < 2 or pinch_start_dist <= 0.0:
		return
	var dist: float = pts[0].distance_to(pts[1])
	var mid: Vector2 = (pts[0] + pts[1]) / 2.0
	var z: float = clampf(pinch_start_zoom * dist / pinch_start_dist, fit_zoom, fit_zoom * 3.0)
	camera.zoom = Vector2(z, z)
	camera.position = pinch_start_cam - (mid - pinch_start_mid) / z
	_clamp_camera()


# ------------------------------------------------------------------ editing ops

func _push_history() -> void:
	var snap: Array[Placement] = []
	for p in placements:
		snap.append(p.duplicate_placement())
	history.append(snap)
	future.clear()


func _restore(snap: Array) -> void:
	placements = []
	for p in snap:
		placements.append(p.duplicate_placement())
	selected = -1
	sim.set_player_parts(placements)
	_refresh_hud()


func _undo() -> void:
	if history.is_empty():
		return
	var cur: Array[Placement] = []
	for p in placements:
		cur.append(p.duplicate_placement())
	future.append(cur)
	_restore(history.pop_back())


func _redo() -> void:
	if future.is_empty():
		return
	var cur: Array[Placement] = []
	for p in placements:
		cur.append(p.duplicate_placement())
	history.append(cur)
	_restore(future.pop_back())


func _remove_placement_silent(idx: int) -> void:
	placements.remove_at(idx)
	sim.set_player_parts(placements)


func _rotate_selected(steps: int) -> void:
	if selected < 0 or sim.running or run_ended:
		return
	_note_first_touch()
	_push_history()
	placements[selected].rot = Grid.wrap_steps(placements[selected].rot + steps)
	sim.set_player_parts(placements)
	_snd("rotate")
	_refresh_hud()


## The boolean start-state a part has (candle "lit", motor / fan / conveyor "on"), or "".
func _state_key(part: String) -> String:
	var st: Dictionary = PartRegistry.get_def(part).get("state", {})
	for k in st:
		if st[k] is bool:
			return k
	return ""


func _state_value(p: Placement, key: String) -> bool:
	return bool(p.state.get(key, PartRegistry.get_def(p.part).get("state", {}).get(key, true)))


func _toggle_selected_state() -> void:
	if mode != "edit" or selected < 0 or sim.running or run_ended:
		return
	var key := _state_key(placements[selected].part)
	if key == "":
		return
	_push_history()
	var on := not _state_value(placements[selected], key)
	if on == bool(PartRegistry.get_def(placements[selected].part).get("state", {}).get(key, true)):
		placements[selected].state.erase(key)  # back to the default: keep the JSON minimal
	else:
		placements[selected].state[key] = on
	sim.set_player_parts(placements)
	_snd("place")
	_refresh_hud()


func _toggle_tray() -> void:
	tray_collapsed = not tray_collapsed
	tray.custom_minimum_size.y = TRAY_TAB_H + 24 if tray_collapsed else TRAY_H
	tray.offset_top = -tray.custom_minimum_size.y
	for c in tray.get_child(0).get_children():
		if c != tray_tab:
			c.visible = not tray_collapsed
	tray.visible = true
	_fit_camera()
	_refresh_hud()
	tray.visible = not sim.running


func _note_first_touch() -> void:
	if first_touch_msec < 0:
		first_touch_msec = Time.get_ticks_msec()
	if not daily.is_empty():
		App.daily_store.start_clock(daily["date"])  # persists: closing the app does not reset it


# ------------------------------------------------------------------ play / stop

func _toggle_play() -> void:
	if sim.running or run_ended:
		_stop_run()
	else:
		_start_run()


func _start_run() -> void:
	_set_drawing_rope(false)
	if placements.is_empty() and level.slots > 0:
		_toast("Place a part first")
		return
	var try_key := "c%d" % level_number if mode == "campaign" else mode
	if _has_app() and mode != "watch" and App.tries.left(_now()) <= 0 and App.tries.free_test_left(try_key) <= 0:
		_show_out_of_tries()
		return
	_cancel_drag()
	# A try is spent when RUN is pressed (Bassel 2026-11-03: stopping a run early used to cost nothing,
	# because only a failed run was counted). A solve refills them (economy switch), see _reward_solve.
	if _has_app() and mode != "watch":  # watching someone's replay costs nothing
		# Free test runs (admin switch, off by default): use_free_test answers false when off.
		if not App.tries.use_free_test(try_key):
			App.tries.use(_now())
		App.tries.count_run(_attempt_key())
		App.report_refill()
		tries_badge.queue_redraw()
	selected = -1
	run_ended = false
	result_panel.visible = false
	_panel_due = -1.0
	_panel_pending = false
	sim.set_player_parts(placements)
	sounds.reset()
	fx.run_started()
	last_result = ""
	sim.start()
	_snd("play")
	_music("run")
	_present("start")
	_refresh_hud()


func _stop_run() -> void:
	run_ended = false
	result_panel.visible = false
	var was_live := sim.running or run_ended
	_panel_due = -1.0
	_panel_pending = false
	fx.reset()  # ends the after-the-end tumble before the world is rebuilt
	sim.stop()
	sim.rebuild()
	sounds.reset()
	if was_live:
		_snd("rewind")
		_present("idle")
	_music("build")
	_refresh_hud()


func _on_run_finished(outcome: Dictionary) -> void:
	run_ended = true
	last_result = str(outcome["result"])
	sounds.reset()
	_snd("goal" if outcome["result"] == "goal" else "fail")
	fx.run_ended(last_result)
	_present("win" if last_result == "goal" else "lose")
	if outcome["result"] == "goal":
		_confetti(_is_boss_level())
	if mode == "edit":
		_toast("Test run: goal reached!" if outcome["result"] == "goal" else "Test run: the machine stopped. Press STOP to edit.")
		_tumble(false)
		_refresh_hud()
		return
	for b in [publish_btn, copy_btn, remix_btn, edit_btn, share_btn, watch_btn]:
		b.visible = false
	note_box.visible = false
	if mode == "watch":
		_watch_finished(outcome)
		_tumble(true)
		_refresh_hud()
		return
	stars_row.visible = false
	_stars_due = []
	_board_due = false
	match outcome["result"]:
		"goal":
			offers.visible = false
			_clear_hint()
			solved_msec = Time.get_ticks_msec()
			var secs := (solved_msec - first_touch_msec) / 1000.0 if first_touch_msec >= 0 else 0.0
			_solve_ms = int(secs * 1000.0)  # the Daily replaces it with its own clock below
			_reward_solve()
			result_face.visible = false
			again_btn.disabled = false
			_out_of_tries = false
			result_lbl.text = "Solved!\n%d part%s · %.1f s" % [outcome["parts_used"], "" if outcome["parts_used"] == 1 else "s", secs]
			if mode == "campaign" and level_number > 0 and _has_app():
				# One star each for few parts, a quick solve and few attempts (same rule as the server).
				var crit := Stars.criteria(level_number, placements.size(), _solve_ms, App.tries.runs_on(_attempt_key()))
				if not crit.is_empty():
					_show_stars(crit)
			if level_number > 0:
				var new_best := App.save.record_solve(level_number, int(outcome["parts_used"]), int(secs * 1000.0), placements)
				if new_best:
					result_lbl.text += "\nNew best!"
			next_btn.visible = level_number > 0 and App.has_next(level_number)
			levels_btn.visible = level_number > 0
			if not daily.is_empty():
				_solve_ms = App.daily_store.elapsed_ms(daily["date"])
				var ms: int = _solve_ms
				result_lbl.text = "Solved!\n%d part%s · %s\nSubmit is final: one entry per day." % [outcome["parts_used"], "" if outcome["parts_used"] == 1 else "s", _fmt_ms(ms)]
			submit_btn.visible = not daily.is_empty()
			if mode == "verify":
				result_lbl.text = "You solved your level with %d part%s.\nPublish it to get a link." % [outcome["parts_used"], "" if outcome["parts_used"] == 1 else "s"]
				publish_btn.visible = true
				edit_btn.visible = true
			elif mode == "shared":
				var ap := int(App.sandbox.get("author_parts", 0))
				result_lbl.text = "Solved!\n%d part%s (the author used %d)" % [outcome["parts_used"], "" if outcome["parts_used"] == 1 else "s", ap]
				remix_btn.visible = true
			if mode != "verify":
				_show_note()
			result_panel.visible = true
		"stalled", "timeout":
			_show_failure(str(outcome["result"]))
	_tumble(result_panel.visible)
	_refresh_hud()


## After the end: everything that was moving keeps tumbling for Settings.after_end_seconds, then the
## result panel slides in. All state (buttons, rewards, saves) was set above at once; only the panel
## waits. A tap skips the wait. The outcome and its hash were computed before (simulation._end).
func _tumble(with_panel: bool) -> void:
	var secs: float = App.settings.after_end_seconds if _has_app() else 0.0
	if secs <= 0.0:
		if with_panel:
			_show_result_panel()
		return
	if with_panel:
		result_panel.visible = false
	_panel_pending = with_panel
	_panel_due = secs
	fx.coast()


func _end_tumble() -> void:
	_panel_due = -1.0
	fx.end_coast()
	if _panel_pending:
		_panel_pending = false
		_show_result_panel()


## The result panel arrives with a little bounce and a sound (item 33).
func _show_result_panel() -> void:
	result_panel.visible = true
	if not _stars_due.is_empty():
		_fill_stars()
	if _board_due:
		_board_due = false
		_open_board_soon()
	result_panel.pivot_offset = result_panel.size / 2.0
	_snd("panel_in", -4.0)
	FramePacer.busy(600)
	var calm: bool = _has_app() and App.settings.reduced_motion
	result_panel.modulate.a = 0.0
	result_panel.scale = Vector2.ONE if calm else Vector2(0.82, 0.82)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(result_panel, "modulate:a", 1.0, 0.2)
	if not calm:
		tw.tween_property(result_panel, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# ------------------------------------------------------------------ replays (item 43)

## Watch mode: someone's verified solution on this level, run for you. No tries, no rewards, no saves.
func _start_watch() -> void:
	placements = []
	for p in _watch["solution"]:
		placements.append(p.duplicate_placement())
	sim.set_player_parts(placements)
	var who := str(_watch.get("name", ""))
	title_lbl.text = "%d · Watching %s" % [level_number, who if who != "" else "a player"]
	tray_collapsed = true
	_refresh_hud()
	await get_tree().create_timer(1.0).timeout
	if is_inside_tree() and not sim.running and not run_ended:
		_start_run()


func _watch_finished(outcome: Dictionary) -> void:
	var who := str(_watch.get("name", ""))
	var n := int(outcome["parts_used"])
	result_face.visible = outcome["result"] != "goal"
	if outcome["result"] == "goal":
		result_lbl.text = "That's how %s did it:\n%d part%s. Your turn!" % [who if who != "" else "they", n, "" if n == 1 else "s"]
	else:
		result_lbl.text = "This replay didn't reach the goal here.\nTry the level yourself."
	again_btn.text = "      Watch again"
	again_btn.disabled = false
	next_btn.visible = false
	submit_btn.visible = false
	offers.visible = false
	levels_btn.visible = true
	watch_btn.visible = true
	result_panel.visible = true


## Share a link that opens Tinker in the browser and plays my best solve of this level. The text
## comes from the console (economy.social.replay_share_text, {level} {parts} {link}) when it has one.
func _share_replay() -> void:
	var link := App.replay_link(level_number)
	var tpl := str(App.economy.social().get("replay_share_text", "I solved Tinker level {level} with {parts} part{s}. Watch my machine: {link}"))
	var text := tpl.format({"level": level_number, "parts": placements.size(), "s": "" if placements.size() == 1 else "s", "link": link})
	DisplayServer.clipboard_set(text)
	if OS.has_feature("web"):
		JavaScriptBridge.eval("navigator.share ? navigator.share({title: 'Tinker', text: %s}).catch(function(){}) : 0" % JSON.stringify(text), true)
	elif App.economy.social_on("share_whatsapp"):
		OS.shell_open("https://wa.me/?text=" + text.uri_encode())
	_toast("Link copied")


func _present(ev: String) -> void:
	_idle_s = 0.0
	presentation_event.emit(ev)
	if backdrop:
		var kind: String = {"start": "start", "win": "win", "lose": "lose", "near_miss": "lose", "chain": "chain"}.get(ev, "")
		if kind != "":
			backdrop.flash(kind)
	_cast_react("boss_win" if ev == "win" and _is_boss_level() else ev)


## The last level of each world is a boss level against Krook (campaign index "boss": true).
func _is_boss_level() -> bool:
	return mode == "campaign" and level_number > 0 and daily.is_empty() and Campaign.is_boss(level_number)


## A sandbox level's chosen look (0 = picked by its title, 1..6 = a campaign world's backdrop).
func _sandbox_theme() -> int:
	if not has_node("/root/App"):  # _has_app() is campaign/daily only
		return 0
	match mode:
		"edit", "verify":
			return clampi(int(_draft().get("theme", 0)), 0, SandboxStore.THEMES)
		"shared":
			return clampi(int(App.sandbox.get("level", {}).get("theme", 0)), 0, SandboxStore.THEMES)
	return 0


## A themed scene per world (item 28). Daily, Sandbox and test levels get a theme picked by their seed.
## The campaign world whose index lists this level file (0 when none does).
static func _world_of_file(file: String) -> int:
	for w in Campaign.worlds():
		for l in w["levels"]:
			if str(l["file"]) == file:
				return int(w["number"])
	return 0


func _make_backdrop() -> void:
	if backdrop:
		backdrop.queue_free()
	var world_n := 0
	var seed_v := level_number
	if mode == "campaign" and level_number > 0:
		world_n = Campaign.world_of(level_number)
	elif mode == "campaign" and level_path.begins_with(Campaign.DIR) and daily.is_empty():
		world_n = _world_of_file(level_path.get_file())  # opened by path (--level, docs shots, CI)
	elif not daily.is_empty():
		seed_v = int(daily.get("day", 0))
	elif _sandbox_theme() > 0:
		world_n = _sandbox_theme()
	else:
		seed_v = hash(level.title)
	backdrop = WorldBackdrop.make(world_n, seed_v)
	world.add_child(backdrop)
	world.move_child(backdrop, 0)  # behind everything; z_index -10 like stage_bg
	backdrop.set_building(not sim.running)


## INTEGRATION POINT (ART fork): the hero, villain and crowd visuals. A node named "Cast" anywhere
## under this screen gets react(ev) for every presentation event: start, near_miss, chain, win, lose,
## idle. Without such a node this does nothing. The Cast must never touch the simulation or parts.
func _cast_react(ev: String) -> void:
	if _has_app() and not App.settings.show_cast:
		return
	var c := find_child("Cast", true, false)
	if c != null and c.has_method("react"):
		c.react(ev)


## The machine stopped (or ran out of time) without reaching the goal: say so (the try was spent on RUN).
func _show_failure(why: String) -> void:
	var left := 99
	if _has_app():
		left = App.tries.left(_now())  # already spent when RUN was pressed
	result_face.visible = true
	next_btn.visible = false
	submit_btn.visible = false
	levels_btn.visible = level_number > 0
	var head := "Everything stopped." if why == "stalled" else "Time's up."
	remix_btn.visible = mode == "shared"
	edit_btn.visible = mode == "verify"
	if not _has_app():
		result_lbl.text = "%s\nThe goal wasn't reached." % head
		_out_of_tries = false
		result_panel.visible = true
		again_btn.queue_redraw()
		return
	if left > 0:
		result_lbl.text = "%s\nThe goal wasn't reached.\n%s left" % [head, Words.count(left, "attempt")]
		_out_of_tries = false
		again_btn.disabled = false
	else:
		_out_of_tries = true
		again_btn.disabled = false
		_update_out_of_tries_text(head + "\nThe goal wasn't reached.")
	_build_offers()
	result_panel.visible = true
	again_btn.queue_redraw()
	tries_badge.queue_redraw()


func _show_out_of_tries() -> void:
	result_face.visible = true
	next_btn.visible = false
	submit_btn.visible = false
	levels_btn.visible = level_number > 0
	_out_of_tries = true
	again_btn.disabled = false
	_update_out_of_tries_text("Out of attempts.")
	_build_offers()
	result_panel.visible = true


func _update_out_of_tries_text(head: String) -> void:
	var wait := App.tries.seconds_to_refill(_now()) if _has_app() else 0
	result_lbl.set_meta("head", head)
	result_lbl.text = "%s\nNew attempts in %s\nYou can keep building meanwhile." % [head, Tries.fmt_wait(wait)]


# ------------------------------------------------------------------ economy (coins, ads, hints, skip)

func _eco() -> bool:
	return has_node("/root/App") and mode in ["campaign", "daily"]


## Hints exist for campaign levels (their reference solution ships with the game); never for the
## Daily (its solution stays on the server, and the board must stay fair).
func _hint_available() -> bool:
	return _eco() and mode == "campaign" and level_number > 0 and App.economy.on("hints") \
		and level != null and not level.reference_solution.is_empty()


## Solving: a new level starts with full tries (admin switch), and the first solve of a campaign
## level pays coins.
func _reward_solve() -> void:
	# Every campaign solve goes to the server (boards rank verified progress), coins on or off
	# (server-work hook 2). Offline, earn_campaign answers ok=false and nothing is shown.
	if has_node("/root/App") and mode == "campaign" and level_number > 0 and App.settings.base_url() != "":
		_send_solve()
	if not _eco():
		return
	if App.economy.on("refill_tries_on_new_level"):
		App.tries.refill()
		tries_badge.queue_redraw()


func _send_solve() -> void:
	var key := _attempt_key()
	var attempts := App.tries.runs_on(key)
	var r: Dictionary = await App.wallet.earn_campaign(level_number, placements.duplicate(), _solve_ms, attempts)
	App.tries.forget_runs(key)
	if not r["ok"] or not is_inside_tree():
		return
	# The level ends on the board with your rank (Bassel Dec 21), once the stars have played.
	_show_board_after_solve()
	share_btn.visible = last_result == "goal"  # the server has the solution now: the link will play it
	var bits: Array[String] = []
	if int(r.get("stars", 0)) > 0:
		bits.append("%d★" % int(r["stars"]))
	if int(r.get("coins_added", 0)) > 0:
		bits.append("+%d coins" % int(r["coins_added"]))
	if not bits.is_empty():
		_toast("  ".join(bits))
		_snd("star_%d" % clampi(int(r.get("stars", 1)), 1, 3))


func _build_offers() -> void:
	for c in offers.get_children():
		offers.remove_child(c)  # now, not at frame end: the new buttons reuse the same names
		c.queue_free()
	offers.visible = false
	if not _eco():
		return
	var eco := App.economy
	var rows := []
	if _out_of_tries:
		if eco.on("rewarded_ads") and _ads_left():
			var n := eco.num("ad_reward_tries", 1)
			rows.append(_offer("OfferAd", "Watch an ad: +%s" % Words.count(n, "attempt"), -1, _offer_ad))
		if eco.on("extra_tries"):
			rows.append(_offer("OfferTry", "+1 attempt", eco.num("extra_try_cost"), _offer_spend.bind("extra_try")))
			rows.append(_offer("OfferRefill", "Refill all attempts", eco.num("refill_cost"), _offer_spend.bind("refill")))
	if mode == "campaign" and level_number > 0:
		if _hint_available() and _hint_shown < 0:
			if App.wallet.free_hints > 0:
				rows.append(_offer("OfferHint", "Hint", -1, _offer_hint))  # an ad gave one: the server spends it first
			else:
				rows.append(_offer("OfferHint", "Hint: where a part goes", eco.num("hint_cost"), _offer_hint))
			if eco.num("ad_reward_hints") > 0 and _ads_left():
				rows.append(_offer("OfferHintAd", "Watch an ad for a hint", -1, _offer_hint_ad))
		if eco.on("skip") and App.has_next(level_number):
			rows.append(_offer("OfferSkip", "Skip this level", eco.num("skip_cost"), _offer_skip))
	for r in rows:
		offers.add_child(r)
	offers.visible = not rows.is_empty()


## cost < 0: free (an ad).
func _offer(id: String, text: String, cost: int, cb: Callable) -> Button:
	var b := _button(text + ("   ·   %d coins" % cost if cost >= 0 else "   ·   free"), 104)
	b.name = id
	b.add_theme_font_size_override("font_size", 30)
	var fill := Color("ffd43b") if cost >= 0 else C_GO
	b.add_theme_stylebox_override("normal", _round_style(fill))
	b.add_theme_stylebox_override("hover", _round_style(fill))
	b.add_theme_stylebox_override("pressed", _round_style(fill.darkened(0.2)))
	b.add_theme_color_override("font_color", C_INK)
	b.add_theme_color_override("font_hover_color", C_INK)
	b.add_theme_color_override("font_pressed_color", C_INK)
	if cost >= 0 and App.wallet.synced and App.wallet.coins < cost:
		b.text = text + "   ·   needs %d coins" % cost
	b.pressed.connect(func() -> void:
		b.disabled = true
		await cb.call()
		if is_instance_valid(b):
			b.disabled = false)
	return b


## The server caps rewarded ads per day; don't make anyone watch an ad that can't pay out.
func _ads_left() -> bool:
	return not App.wallet.synced or App.wallet.ads_left_today > 0


func _offer_ad() -> void:
	if not _ads_left():
		_toast("No more ad rewards today", true)
		_build_offers()
		return
	if not await App.ads.show_rewarded("try"):
		_toast(App.ads.blocked if App.ads.blocked != "" else "No reward: the ad was closed early")
		return
	var r: Dictionary = await App.ad_for_try()  # tries added by App, even if this screen is gone
	if not is_inside_tree():
		return
	if not r["ok"]:
		_toast(str(r["error"]))
		return
	_tries_granted()


func _offer_spend(item: String) -> void:
	var ref := "c%d" % level_number if level_number > 0 else str(daily.get("date", ""))
	var r: Dictionary = await App.buy_tries(item, ref)  # tries added by App, even if this screen is gone
	if not is_inside_tree():
		return
	if not r["ok"]:
		_no_coins(r)
		return
	_tries_granted()


func _no_coins(r: Dictionary) -> void:
	if int(r.get("status", 0)) == 402:
		_toast("Not enough coins")
		ShopPanel.open(get_tree().current_scene)
	else:
		_toast(str(r["error"]))


## The tries were already added by App: refresh the screen.
func _tries_granted() -> void:
	_out_of_tries = false
	tries_badge.queue_redraw()
	App.audio.sfx("goal")
	result_panel.visible = false
	_stop_run()
	var left := App.tries.left(_now())
	_toast("%d tr%s left" % [left, "y" if left == 1 else "ies"])


func _offer_hint() -> void:
	result_panel.visible = false
	_stop_run()
	await _buy_hint()


## Rewarded ad -> the server keeps a free hint -> the hint is bought with it (server-work hook 4).
func _offer_hint_ad() -> void:
	if not await App.ads.show_rewarded("hint"):
		_toast(App.ads.blocked if App.ads.blocked != "" else "No reward: the ad was closed early")
		return
	var r: Dictionary = await App.ad_for_hint(level_number)
	if not is_inside_tree():
		return
	if not r["ok"]:
		_toast(str(r["error"]), true)
		return
	result_panel.visible = false
	_stop_run()
	_show_hint()


func _offer_skip() -> void:
	var n := level_number
	var r: Dictionary = await App.buy_skip(n)  # recorded by App even if this screen is gone by then
	if not is_inside_tree():
		return
	if not r["ok"]:
		_no_coins(r)
		return
	App.open_level(n + 1)


var _hint_buying := false  # one hint purchase in flight at a time (a double tap must not pay twice)


func _buy_hint() -> void:
	if not _hint_available() or _hint_shown >= 0 or _hint_buying:
		return
	_hint_buying = true
	hint_btn.disabled = true
	var r: Dictionary = await App.buy_hint(level_number)  # remembered in the save even if this screen is gone
	if not is_inside_tree():
		return
	_hint_buying = false
	hint_btn.disabled = false
	if not r["ok"]:
		_no_coins(r)
		return
	_show_hint()


## The hint: a see-through copy of one part of the reference solution at its cell and angle, gently
## pulsing. It stays until the level is solved or left.
func _show_hint() -> void:
	var sol: Array = level.reference_solution
	var pick := 0
	for i in sol.size():
		var placed := false
		for p in placements:
			placed = placed or (p.part == sol[i].part and p.cell == sol[i].cell and p.rot == sol[i].rot)
		if not placed:
			pick = i
			break
	_hint_shown = pick
	var pl: Placement = sol[pick]
	_hint_ghost = PartFactory.create(pl, 9100, false)
	if _hint_ghost:
		_hint_ghost.name = "HintGhost"
		_hint_ghost.modulate = Color(1, 1, 1, 0.45)
		_disable_collisions(_hint_ghost)
		_hint_ghost.process_mode = Node.PROCESS_MODE_DISABLED
		world.add_child(_hint_ghost)
		var tw := create_tween().set_loops()
		tw.tween_property(_hint_ghost, "modulate:a", 0.8, 0.7)
		tw.tween_property(_hint_ghost, "modulate:a", 0.3, 0.7)
	_toast("Hint: the %s goes here" % str(PartRegistry.get_def(pl.part).get("name", pl.part)).to_lower())
	App.audio.sfx("place")
	_refresh_hud()


func _clear_hint() -> void:
	if _hint_ghost and is_instance_valid(_hint_ghost):
		_hint_ghost.queue_free()
	_hint_ghost = null


## Tries count in the campaign and the Daily only: the editor, the author's test and shared
## (community) levels are free to retry.
## The key the attempts use for this level: one per campaign level, one per Daily.
func _attempt_key() -> String:
	if mode == "campaign":
		return "c%d" % level_number
	if not daily.is_empty():
		return "d" + str(daily.get("date", ""))
	return mode


## The level timer: 0:00 until the first touch, then the time on this level; it stops when solved.
func _update_timer() -> void:
	if timer_lbl == null or not timer_lbl.visible:
		return
	var ms := 0
	if first_touch_msec >= 0:
		ms = (solved_msec if solved_msec >= 0 else Time.get_ticks_msec()) - first_touch_msec
	var t := maxi(0, ms / 1000)
	timer_lbl.text = "%d:%02d" % [t / 60, t % 60]


## The three stars, filled one after the other with a pop and a sound: parts, time, attempts.
func _show_stars(crit: Dictionary) -> void:
	for c in stars_row.get_children():
		stars_row.remove_child(c)
		c.queue_free()
	stars_row.visible = true
	var items := [
		[bool(crit["parts_star"]), "%s or fewer" % Words.count(int(crit["three"]), "part")],
		[bool(crit["time_star"]), "under %s" % BoardView.fmt_ms(int(crit["time_s"]) * 1000)],
		[bool(crit["attempts_star"]), "first attempt" if int(crit["max_attempts"]) == 1 else "in %s" % Words.count(int(crit["max_attempts"]), "attempt")],
	]
	var cells: Array[Control] = []
	for it in items:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 4)
		var star := Control.new()
		star.custom_minimum_size = Vector2(120, 110)
		star.set_meta("on", false)
		star.draw.connect(func() -> void:
			_draw_star_shape(star, star.size / 2.0, 50.0, Color("ffd43b") if star.get_meta("on") else Color(1, 1, 1, 0.18)))
		v.add_child(star)
		var cap := _label(str(it[1]), 22, Color(C_PANEL_TXT, 0.85 if it[0] else 0.5))
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cap.custom_minimum_size.x = 150
		cap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(cap)
		stars_row.add_child(v)
		cells.append(star)
	_stars_due = []
	for i in items.size():
		if items[i][0]:
			_stars_due.append(cells[i])
	if result_panel.visible:
		_fill_stars()


## Fills the earned stars one after the other (called when the result panel is on screen).
func _fill_stars() -> void:
	var due := _stars_due
	_stars_due = []
	var earned := 0
	for i in due.size():
		earned += 1
		var st: Control = due[i]
		var n := earned
		get_tree().create_timer(0.45 + 0.4 * i).timeout.connect(func() -> void:
			if not is_instance_valid(st):
				return
			st.set_meta("on", true)
			st.pivot_offset = st.size / 2.0
			st.scale = Vector2(0.3, 0.3)
			var tw := st.create_tween()
			tw.tween_property(st, "scale", Vector2(1.25, 1.25), 0.16)
			tw.tween_property(st, "scale", Vector2.ONE, 0.14)
			st.queue_redraw()
			FramePacer.busy(600)
			_snd("star_%d" % clampi(n, 1, 3)))


static func _draw_star_shape(ci: CanvasItem, c: Vector2, r: float, fill: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := -PI / 2.0 + i * PI / 5.0
		pts.append(c + Vector2(cos(a), sin(a)) * (r if i % 2 == 0 else r * 0.45))
	ci.draw_colored_polygon(pts, fill)
	pts.append(pts[0])
	ci.draw_polyline(pts, UiKit.INK, 5.0, true)


## After a campaign solve the board slides in on the Campaign tab, with your rank (and how it moved).
func _show_board_after_solve() -> void:
	if result_panel.visible:
		_open_board_soon()
	else:
		_board_due = true  # opened by _show_result_panel once the pieces stopped tumbling


func _open_board_soon() -> void:
	await get_tree().create_timer(2.4).timeout
	if not is_inside_tree() or mode != "campaign" or not result_panel.visible:
		return
	var d: BoardDrawer = get_node_or_null("BoardLayer/BoardDrawer")
	if d == null:
		var layer := CanvasLayer.new()
		layer.name = "BoardLayer"
		layer.layer = 40  # over the result panel
		add_child(layer)
		d = BoardDrawer.new()
		d.edge_tab = false
		layer.add_child(d)
	d.open("campaign")


## The tries pill in the top bar: one heart, the number left and a "+" (it opens the shop).
static func _draw_tries_pill(ci: Control, left: int) -> void:
	var r := Rect2(Vector2(0, ci.size.y * 0.14), Vector2(ci.size.x, ci.size.y * 0.72))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("3b375e")
	sb.set_corner_radius_all(int(r.size.y / 2))
	sb.border_color = Color("ff6b6b")
	sb.set_border_width_all(4)
	ci.draw_style_box(sb, r)
	var s := r.size.y * 0.62
	FailArt.heart(ci, Vector2(r.position.x + r.size.y * 0.55, r.get_center().y), s, left > 0)
	ci.draw_string(ThemeDB.fallback_font, Vector2(r.position.x + r.size.y * 0.55 + s * 0.75, r.get_center().y + 12), str(left), HORIZONTAL_ALIGNMENT_LEFT, -1, 34, UiKit.PANEL_TXT)
	var px := r.end.x - 24
	ci.draw_line(Vector2(px - 9, r.get_center().y), Vector2(px + 9, r.get_center().y), Color("ff6b6b"), 4)
	ci.draw_line(Vector2(px, r.get_center().y - 9), Vector2(px, r.get_center().y + 9), Color("ff6b6b"), 4)


## The shop, with tries (and on a campaign level, this level's hint) for coins. When it closes the
## screen catches up with what was bought (a player out of tries can run again).
func open_shop() -> void:
	if not _has_app():
		return
	var hint_cb := Callable()
	if _hint_available() and _hint_shown < 0:
		hint_cb = func() -> void:
			result_panel.visible = false
			_stop_run()
			await _buy_hint()
	var shop := ShopPanel.open(get_tree().current_scene, hint_cb)
	if not shop.tree_exiting.is_connected(_after_shop):
		shop.tree_exiting.connect(_after_shop)


func _after_shop() -> void:
	if not is_inside_tree() or not _has_app():
		return
	tries_badge.queue_redraw()
	if _out_of_tries and App.tries.left(_now()) > 0:
		_tries_granted()
	elif result_panel.visible:
		_build_offers()


func _has_app() -> bool:
	return has_node("/root/App") and App.tries != null and mode in ["campaign", "daily"]


static func _now() -> int:
	return int(Time.get_unix_time_from_system())


# ------------------------------------------------------------------ drawing

## Workbench look: pegboard wall, a wooden frame, and a blueprint-ruled sheet (minor line every
## tile, major every 4 tiles) so the snap grid reads as engineering paper. Drawn once per level.
func _draw_stage() -> void:
	var r := Rect2(Vector2.ZERO, Vector2(Grid.STAGE_PX))
	# Pegboard wall around the stage (visible when zoomed out / at the edges).
	var wall := r.grow(1400)
	stage_bg.draw_rect(wall, C_WALL)
	var step := Grid.TILE
	var y := wall.position.y
	while y < wall.end.y:
		var x := wall.position.x
		while x < wall.end.x:
			if not r.grow(40).has_point(Vector2(x, y)):
				stage_bg.draw_circle(Vector2(x, y), 7.0, C_WALL_HOLE)
			x += step
		y += step
	# Frame: shadow, wood, ink edges, highlight, corner screws.
	stage_bg.draw_rect(Rect2(r.position + Vector2(14, 18), r.size).grow(30), Color(0, 0, 0, 0.18))
	stage_bg.draw_rect(r.grow(34), C_INK)
	stage_bg.draw_rect(r.grow(28), C_WOOD)
	stage_bg.draw_rect(Rect2(r.position - Vector2(24, 24), Vector2(r.size.x + 48, 8)), C_WOOD.lightened(0.25))
	for i in 6:
		var gy := -20.0 + i * (r.size.y + 40.0) / 5.0
		stage_bg.draw_line(Vector2(-26, gy), Vector2(-4, gy + 30), C_WOOD.darkened(0.2), 2.0)
		stage_bg.draw_line(Vector2(r.size.x + 4, gy), Vector2(r.size.x + 26, gy + 30), C_WOOD.darkened(0.2), 2.0)
	stage_bg.draw_rect(r.grow(6), C_INK)
	for c in [r.position + Vector2(-17, -17), Vector2(r.end.x + 17, r.position.y - 17), Vector2(r.position.x - 17, r.end.y + 17), r.end + Vector2(17, 17)]:
		stage_bg.draw_circle(c, 8.0, C_INK)
		stage_bg.draw_circle(c, 5.0, Color("c9c2b6"))
		stage_bg.draw_line(c + Vector2(-4, -4), c + Vector2(4, 4), C_INK, 2.0)
	# Sheet.
	stage_bg.draw_rect(r, C_STAGE)
	var cells := Grid.STAGE_CELLS
	for gx in range(0, cells.x + 1, 4):
		var px := Grid.cell_to_world(Vector2i(gx, 0)).x
		var major := gx % 16 == 0
		stage_bg.draw_line(Vector2(px, 0), Vector2(px, r.size.y), C_GRID_MAJOR if major else C_GRID, 2.5 if major else 1.5)
	for gy in range(0, cells.y + 1, 4):
		var py := Grid.cell_to_world(Vector2i(0, gy)).y
		var major := gy % 16 == 0
		stage_bg.draw_line(Vector2(0, py), Vector2(r.size.x, py), C_GRID_MAJOR if major else C_GRID, 2.5 if major else 1.5)
	# Title-block corner, like a drawing sheet.
	var tb := Rect2(r.end - Vector2(300, 64), Vector2(300, 64))
	stage_bg.draw_rect(tb, Color(C_GRID_MAJOR, 0.35))
	stage_bg.draw_rect(tb, C_GRID_MAJOR, false, 2.0)


var _tick_acc := 0.0


func _process(delta: float) -> void:
	if sim.running or confetti_left > 0.0:
		FramePacer.busy(200)
	confetti_left = maxf(0.0, confetti_left - delta)
	if _panel_due >= 0.0:
		FramePacer.busy(200)
		_panel_due -= delta
		if _panel_due < 0.0:
			_end_tumble()
	if not sim.running and not run_ended:
		_idle_s += delta
		if _idle_s >= IDLE_AFTER_S:
			_present("idle")
	if FramePacer.anim():
		overlay.queue_redraw()
	# RUN breathes gently once there is something to run, so the next step is obvious.
	var ready := not sim.running and not run_ended and not placements.is_empty()
	play_btn.pivot_offset = play_btn.size / 2.0
	var k := play_btn.scale.x if not FramePacer.anim() else 1.0 + (0.045 * (0.5 + 0.5 * sin(Time.get_ticks_msec() / 260.0)) if ready else 0.0)
	play_btn.scale = Vector2(k, k)
	_tick_acc += delta
	if _tick_acc < 0.5 or not _has_app():
		return
	_tick_acc = 0.0
	var now := _now()
	_update_timer()
	var wait := App.tries.seconds_to_refill(now)
	tries_lbl.text = Tries.fmt_wait(wait) if wait > 0 else ""
	tries_badge.queue_redraw()
	if _out_of_tries and result_panel.visible:
		if App.tries.left(now) > 0:
			_out_of_tries = false
			again_btn.disabled = false
			result_lbl.text = "Attempts refilled!"
			again_btn.queue_redraw()
		else:
			_update_out_of_tries_text(str(result_lbl.get_meta("head", "Out of attempts.")))


func _draw_overlay() -> void:
	if ring_visible and selected >= 0 and selected < placements.size():
		var rot := Grid.steps_to_radians(placements[selected].rot)
		overlay.draw_arc(ring_pos, RING_R, 0, TAU, 64, Color(C_INK, 0.35), 10.0, true)
		# Tick marks every 15 degrees, bolder every 90.
		for i in Grid.ROT_STEPS:
			var a := Grid.steps_to_radians(i)
			var inner := RING_R - (18.0 if i % 6 == 0 else 8.0)
			overlay.draw_line(ring_pos + Vector2(inner, 0).rotated(a), ring_pos + Vector2(RING_R + 6, 0).rotated(a), Color(C_INK, 0.5), 3.0)
		var handle := ring_pos + Vector2(RING_R, 0).rotated(rot)
		overlay.draw_line(ring_pos, handle, Color(C_ACCENT, 0.6), 4.0)
		overlay.draw_circle(handle, RING_HANDLE_R, C_INK)
		overlay.draw_circle(handle, RING_HANDLE_R - 6.0, C_ACCENT)
	if not sim.running:
		for p in sim.parts:
			if p.has_method("get_link_target") and p.get_link_target() != null:
				_draw_dashed(overlay, p.global_position + Vector2(0, -14), p.get_link_target().global_position, Color(C_INK, 0.45))
	_draw_rope_hints()
	if ghost and ghost.visible:
		# Landing crosshair.
		var p := ghost.position
		var c := Color(C_INK, 0.5) if ghost_valid else C_BAD
		overlay.draw_line(p + Vector2(-20, 0), p + Vector2(20, 0), c, 3.0)
		overlay.draw_line(p + Vector2(0, -20), p + Vector2(0, 20), c, 3.0)


# ------------------------------------------------------------------ sandbox (M5)

func _go_button(text: String, cb: Callable) -> Button:
	var b := _button(text, BTN)
	b.add_theme_stylebox_override("normal", _round_style(C_GO))
	b.add_theme_stylebox_override("hover", _round_style(C_GO))
	b.add_theme_color_override("font_color", C_INK)
	b.pressed.connect(cb)
	return b


func _draft() -> Dictionary:
	if sandbox_index < 0 or sandbox_index >= App.sandbox_store.drafts.size():
		return {}
	return App.sandbox_store.drafts[sandbox_index]


func _load_sandbox(sb: Dictionary) -> void:
	match mode:
		"edit":
			# The author builds the LAYOUT with every part, unlimited; these become the level's fixed parts.
			var d := _draft()
			var tray := []
			PartRegistry.ensure_loaded()
			for id in PartRegistry.player_ids():  # internal bodies (cannonball, bob...) are never offered
				tray.append({"part": id, "count": 99})
			var lv := {"id": "editor", "title": str(d.get("title", "My machine")), "goal": d.get("goal", {"type": "basket"}),
				"fixed": [], "tray": tray, "slots": SandboxStore.MAX_LAYOUT_PARTS, "reference_solution": []}
			sim.keep_player_state = true  # the layout keeps its lit / on states, as it will once published
			_load_level_data(LevelData.from_dict(lv))
			for f in d.get("fixed", []):
				placements.append(Placement.from_dict(f))
			sim.set_player_parts(placements)
			title_lbl.text = "Editor · " + str(d.get("title", ""))
			_refresh_hud()
		"verify":
			var d := _draft()
			_load_level_data(LevelData.from_dict(SandboxStore.to_level(d, false)))
			title_lbl.text = "Test · " + str(d.get("title", ""))
			_published_code = str(d.get("published_id", ""))
		"shared":
			_load_level_data(LevelData.from_dict(sb["level"]))
			title_lbl.text = "%s · %s" % [str(sb.get("code", "")), str(sb["level"].get("title", ""))]


func _go_back() -> void:
	if mode == "edit":
		_save_draft_layout()
	if mode in ["edit", "verify", "shared"]:
		App.open_sandbox()
	else:
		App.open_world_select()


## Editor: the parts on the board ARE the level's fixed layout.
func _save_draft_layout() -> void:
	if mode != "edit" or sandbox_index < 0:
		return
	var d := _draft()
	if d.is_empty():
		return
	var fixed := []
	for p in placements:
		fixed.append(p.to_dict())
	if fixed != d.get("fixed", []):
		d["fixed"] = fixed
		d["solution"] = []  # the layout changed: the author must solve it again before publishing
		d["published_id"] = ""
	App.sandbox_store.put(sandbox_index, d)


func _exit_tree() -> void:
	get_viewport().canvas_transform = Transform2D.IDENTITY  # the next screen (map, sandbox) is unscrolled
	if mode == "edit" and has_node("/root/App"):
		_save_draft_layout()


func _open_setup() -> void:
	_cancel_drag()
	_save_draft_layout()
	var setup := SandboxSetup.open(hud, sandbox_index)
	setup.tree_exited.connect(_sync_editor_from_draft)


## After Level setup closes ("Keep building"), TEST must check the goal and title just chosen there.
func _sync_editor_from_draft() -> void:
	if not is_inside_tree() or mode != "edit":
		return
	var d := _draft()
	if d.is_empty() or level == null:
		return
	level.goal = d.get("goal", level.goal).duplicate(true)
	if sim.level != null and sim.level != level:
		sim.level.goal = level.goal.duplicate(true)
	level.title = str(d.get("title", level.title))
	title_lbl.text = "Editor · " + level.title


func _publish() -> void:
	var d := _draft()
	if d.is_empty():
		return
	var sol := []
	for p in placements:
		sol.append(p.to_dict())
	var lv := SandboxStore.to_level(d, false)
	lv["reference_solution"] = sol
	publish_btn.disabled = true
	publish_btn.text = "Publishing…"
	var r: Dictionary = await App.api.post_json("/level", {"device_id": App.settings.device_id, "level": lv})
	publish_btn.disabled = false
	publish_btn.text = "Publish"
	if not r["ok"]:
		result_lbl.text = "Not published:\n" + str(r["error"])
		return
	_published_code = str(r["body"]["id"])
	d["solution"] = sol
	d["published_id"] = _published_code
	App.sandbox_store.put(sandbox_index, d)
	publish_btn.visible = false
	copy_btn.visible = true
	result_lbl.text = "Published! Code: %s\n%s" % [_published_code, App.share_link(_published_code)]
	_snd("goal")


func _copy_link() -> void:
	if _published_code == "":
		return
	var link := App.share_link(_published_code)
	DisplayServer.clipboard_set(link)
	if OS.has_feature("web"):
		JavaScriptBridge.eval("navigator.share ? navigator.share({title: 'Tinker level', url: %s}).catch(function(){}) : 0" % JSON.stringify(link), true)
	_toast("Link copied: " + link)


func _remix() -> void:
	var lv: Dictionary = App.sandbox.get("level", {})
	var idx := App.sandbox_store.add(SandboxStore.remix_of(lv, str(App.sandbox.get("code", ""))))
	App.open_sandbox_level("edit", idx)


const HAPTIC_MS := {"pick": 10, "place": 18, "rotate": 6, "goal": 60}


## RUN / STOP icon: a fat play triangle or a stop square, plus a glossy top highlight.
func _draw_run_icon(n: Control) -> void:
	var sz := n.size
	var c := Vector2(sz.x / 2.0, sz.y * 0.36)
	var stopping := sim != null and (sim.running or run_ended)
	# Gloss band.
	var gloss := StyleBoxFlat.new()
	gloss.bg_color = Color(1, 1, 1, 0.22)
	gloss.set_corner_radius_all(20)
	n.draw_style_box(gloss, Rect2(Vector2(12, 9), Vector2(sz.x - 24, sz.y * 0.28)))
	var r := minf(sz.x, sz.y) * 0.2
	if stopping:
		var q := Rect2(c - Vector2(r, r) * 0.8, Vector2(r, r) * 1.6)
		n.draw_rect(q.grow(4.0), C_INK)
		n.draw_rect(q, C_PANEL_TXT)
	else:
		var tri := PackedVector2Array([c + Vector2(-r * 0.75, -r), c + Vector2(r * 1.05, 0), c + Vector2(-r * 0.75, r)])
		var big := PackedVector2Array()
		for p in tri:
			big.append(c + (p - c) * 1.22)
		n.draw_colored_polygon(big, C_INK)
		n.draw_colored_polygon(tri, C_PANEL_TXT)


## Celebration burst from the top of the screen when a run reaches the goal. HUD layer only:
## it cannot touch the simulation. CPUParticles2D so it works in the web (Compatibility) build.
var confetti_left := 0.0  # seconds of full-rate animation left for the confetti


func _confetti(big: bool = false) -> void:
	confetti_left = 4.5 if big else 3.0
	var vs := get_viewport_rect().size
	var colors := [C_ACCENT, C_GO, Color("6ec6ff"), Color("ffd43b"), Color("b35fd1"), Color("e8833a")]
	var bursts := 4 if big else 2  # a beaten boss gets twice the bursts, more pieces, longer
	for i in bursts:
		var p := CPUParticles2D.new()
		p.name = "Confetti%d" % i
		p.position = Vector2(vs.x * (0.15 + 0.7 * float(i) / float(maxi(1, bursts - 1))) if big else vs.x * (0.3 + 0.4 * i), TOP_BAR_H - 20)
		p.amount = 110 if big else 70
		p.one_shot = true
		p.explosiveness = 0.9
		p.lifetime = 2.6
		p.direction = Vector2(0, 1)
		p.spread = 70.0
		p.initial_velocity_min = 380.0
		p.initial_velocity_max = 900.0
		p.gravity = Vector2(0, 900)
		p.angular_velocity_min = -420.0
		p.angular_velocity_max = 420.0
		p.scale_amount_min = 10.0
		p.scale_amount_max = 18.0
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.2, 0.4, 0.6, 0.8, 1.0])
		g.colors = PackedColorArray(colors)
		g.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
		p.color_initial_ramp = g
		hud.add_child(p)
		p.emitting = true
		get_tree().create_timer(3.5).timeout.connect(p.queue_free)


## Every board button squashes a little under the finger and springs back (item 33). Visual only.
func _press_feel(b: Button) -> void:
	b.button_down.connect(func() -> void:
		if b == play_btn:
			return  # RUN has its own breathing scale (_process)
		b.pivot_offset = b.size / 2.0
		create_tween().tween_property(b, "scale", Vector2(0.92, 0.92), 0.06)
		FramePacer.busy(300))
	b.button_up.connect(func() -> void:
		if b == play_btn:
			return
		create_tween().tween_property(b, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT))


## Sounds go through App.audio; level scenes opened without App (tools, shots) stay silent.
func _snd(sound: String, gain_db: float = 0.0) -> void:
	if has_node("/root/App") and App.audio:
		App.audio.sfx(sound, gain_db)
		var ms: int = HAPTIC_MS.get(sound, 0)
		if ms > 0:
			App.audio.buzz(ms)


func _music(track: String) -> void:
	if has_node("/root/App") and App.audio:
		App.audio.play_music(track)


## Snap points: rings on every part a rope can tie to, shown while a rope is dragged or selected;
## the chosen end and target glow, joined by the rope it will make (green) or a red "no target".
func _draw_rope_hints() -> void:
	if sim.running or run_ended:
		return
	var dragging: bool = ghost != null and ghost.visible and ghost.get_meta("part_id") == "rope"
	var sel_rope: bool = selected >= 0 and selected < placements.size() and placements[selected].part == "rope"
	if not dragging and not sel_rope:
		return
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 180.0)
	for a in RopeScript.anchors_of(sim.parts):
		overlay.draw_arc(a["pos"], 16.0, 0, TAU, 24, Color(C_INK, 0.55), 4.0, true)
		overlay.draw_circle(a["pos"], 5.0, Color(C_INK, 0.55))
	if not dragging:
		return
	var a: Dictionary = _rope_preview.get("a", {})
	var b: Dictionary = _rope_preview.get("b", {})
	if a.is_empty():
		return
	var ok := Color("2fbf71")
	overlay.draw_circle(a["pos"], 14.0 + 4.0 * pulse, Color(ok, 0.45))
	overlay.draw_arc(a["pos"], 18.0, 0, TAU, 24, ok, 5.0, true)
	if b.is_empty():
		var dir := RopeScript.dir_of(int(drag.get("rot", 0)))
		var end: Vector2 = a["pos"] + dir * Grid.CELL * 6.0
		_draw_dashed(overlay, a["pos"], end, C_BAD)
		overlay.draw_line(end + Vector2(-10, -10), end + Vector2(10, 10), C_BAD, 5.0)
		overlay.draw_line(end + Vector2(-10, 10), end + Vector2(10, -10), C_BAD, 5.0)
		return
	var bp: Vector2 = b["pos"]
	if b["node"].get_meta("part_id") == "pulley":
		bp = RopeScript.pulley_tangent(b["node"].global_position, b["node"].radius, a["pos"])
	overlay.draw_line(a["pos"], bp, Color(C_INK, 0.8), 9.0)
	overlay.draw_line(a["pos"], bp, Color("d9a066"), 5.0)
	overlay.draw_circle(b["pos"], 14.0 + 4.0 * pulse, Color(ok, 0.45))
	overlay.draw_arc(b["pos"], 18.0, 0, TAU, 24, ok, 5.0, true)


static func _fmt_ms(ms: int) -> String:
	var t := ms / 1000
	return "%d:%02d" % [t / 60, t % 60] if t >= 60 else "%.1f s" % (ms / 1000.0)


func _submit_daily() -> void:
	submit_btn.disabled = true
	submit_btn.text = "Checking…"
	var r: Dictionary = await App.submit_daily(placements, _solve_ms)
	if r["ok"] or r["status"] == 409:
		# The Daily reward is granted by the server with the verified score (POST /score).
		if int(r["body"].get("coins_added", 0)) > 0 if r["body"] is Dictionary else false:
			App.wallet.sync()
		App.open_board(daily["date"])
		return
	submit_btn.disabled = false
	submit_btn.text = "Submit"
	_toast(str(r["error"]))


func _draw_dashed(on: CanvasItem, a: Vector2, b: Vector2, c: Color) -> void:
	var d := a.distance_to(b)
	var n := int(d / 18.0)
	for i in range(0, n, 2):
		on.draw_line(a.lerp(b, float(i) / n), a.lerp(b, float(mini(i + 1, n)) / n), c, 3.0)
	on.draw_circle(b, 7.0, c)


## Messages over the board: a dark pill (always readable on the light sheet). warn = a red pill, the
## "nope" sound, a vibration and a little shake (no parts / no slots left; Bassel 2026-11-03).
func _toast(msg: String, warn: bool = false) -> void:
	toast_lbl.text = msg
	toast_lbl.visible = true
	var st := StyleBoxFlat.new()
	st.bg_color = C_ACCENT if warn else C_PANEL
	st.border_color = C_INK
	st.set_border_width_all(5)
	st.set_corner_radius_all(28)
	st.content_margin_left = 32
	st.content_margin_right = 32
	st.content_margin_top = 16
	st.content_margin_bottom = 16
	st.shadow_color = Color(0, 0, 0, 0.3)
	st.shadow_size = 10
	st.shadow_offset = Vector2(0, 6)
	toast_lbl.add_theme_stylebox_override("normal", st)
	toast_lbl.add_theme_color_override("font_color", Color.WHITE if warn else C_PANEL_TXT)
	if warn:
		_snd("deny")
		if has_node("/root/App"):
			App.audio.buzz(60)
		toast_lbl.pivot_offset = toast_lbl.size / 2.0
		var sh := create_tween()
		for dx in [18.0, -14.0, 10.0, -6.0, 0.0]:
			sh.tween_property(toast_lbl, "rotation", deg_to_rad(dx * 0.12), 0.05)
		FramePacer.busy(400)
	var t := get_tree().create_timer(2.6 if warn else 2.2)
	t.timeout.connect(func() -> void:
		if toast_lbl.text == msg:
			toast_lbl.visible = false)


# ------------------------------------------------------------------ level start card

## The first time a level opens (campaign and Daily): what to do, in plain words (LevelIntro).
func _maybe_intro() -> void:
	if not _has_app() or level == null or smoke_mode or shot_path != "" or _shot_cards_dir != "":
		return
	if mode != "campaign" and mode != "daily":
		return
	if tutorial != null:
		LevelIntro.mark_seen(level.id)  # level 1 teaches with the tutorial instead
		return
	if LevelIntro.seen(level.id):
		return
	open_intro.call_deferred()


## Also opened by tapping the level's title.
func open_intro() -> void:
	if level == null or sim.running or run_ended:
		return
	intro = LevelIntro.open(self, hud)
	_snd("toast", -8.0)


func _title_tapped(pos: Vector2) -> bool:
	return title_lbl != null and title_lbl.is_visible_in_tree() and title_lbl.get_global_rect().has_point(pos) \
			and not sim.running and not run_ended and level != null


# ------------------------------------------------------------------ smoke test (CI)
## Drives the real input path with synthetic touches: drag a plank from the tray to the
## reference cell, rotate it with the ring, press PLAY, wait for the result. Screenshots land in
## build/shots/. Exit code 0 only if the level is solved through the UI.

func _run_smoke() -> void:
	var outcome: Dictionary = await run_smoke_steps()
	var ok: bool = _smoke_ok and outcome.get("result", "") == "goal"
	print("SMOKE %s" % ("PASS" if ok else "FAIL"))
	get_tree().quit(0 if ok else 1)


var _smoke_ok := true


## Drives the real input path: drag the first tray part to the reference cell, rotate it with the
## ring, undo/redo, PLAY, wait for the result, screenshot every step. Returns the outcome.
func run_smoke_steps() -> Dictionary:
	if _has_app():
		App.tries.reset()  # each smoke run starts with full tries (runs share one save dir in CI)
		tries_badge.queue_redraw()
	_smoke_ok = true
	await get_tree().process_frame
	await get_tree().process_frame
	var shots_dir := "res://../build/shots"
	DirAccess.make_dir_recursive_absolute(shots_dir)
	_shot(shots_dir + "/01_start.png")
	var vw := get_viewport_rect().size.x
	for b in [undo_btn, redo_btn, rot_btn, rot90_btn, fit_btn]:
		_assert(b.get_global_rect().end.x <= vw + 0.5, "%s inside the viewport (right edge %.0f <= %.0f)" % [b.text, b.get_global_rect().end.x, vw])
	var item: Control = tray_items.get_child(0)
	# Info card: tap the "i", the live demo must be running in its own world, then close it.
	await _tap_button(item.find_child("Info", true, false))
	_assert(info_card != null and is_instance_valid(info_card), "tapping i opens the part info card")
	if info_card != null and is_instance_valid(info_card):
		await get_tree().create_timer(1.5).timeout
		var demo: Simulation = info_card._sim
		_assert((demo.running or demo.ticks > 0) and demo.parts.size() > 0, "info card demo started (%d parts, %d ticks)" % [demo.parts.size(), demo.ticks])  # a short demo may already rest on its goal
		_assert(demo.get_viewport() != get_viewport(), "info card demo has its own viewport/world")
		_shot(shots_dir + "/00_info_card.png")
		await _tap_button(info_card.find_child("CloseInfo", true, false))
		await get_tree().process_frame
		_assert(info_card == null or not is_instance_valid(info_card), "Got it closes the card")
		_assert(placements.is_empty(), "opening the card placed nothing")
	var from: Vector2 = item.get_global_rect().get_center()
	var target: Placement = level.reference_solution[0]
	var to: Vector2 = _world_to_screen(Grid.cell_to_world(target.cell) - LIFT)
	await _synthetic_drag(0, from, to, 12)
	_shot(shots_dir + "/02_dropped.png")
	_assert(placements.size() == 1, "one part placed")
	_assert(placements.size() == 1 and placements[0].cell == target.cell, "landed on cell %s (got %s)" % [target.cell, placements[0].cell if placements.size() else "none"])
	_assert(selected == 0, "dropped part is selected")
	if placements.is_empty():
		return {}
	await _smoke_regrab(target.cell)
	var rot_before: int = placements[0].rot  # a rope is auto-aimed on drop: the drag may be a no-op
	var handle_from: Vector2 = _world_to_screen(ring_pos + Vector2(RING_R, 0).rotated(Grid.steps_to_radians(placements[0].rot)))
	var handle_to: Vector2 = _world_to_screen(ring_pos + Vector2(RING_R, 0).rotated(Grid.steps_to_radians(target.rot)))
	await _synthetic_drag(0, handle_from, handle_to, 10)
	_shot(shots_dir + "/03_rotated.png")
	_assert(placements[0].rot == target.rot, "rotated to %d (got %d)" % [target.rot, placements[0].rot])
	if target.rot != 0 and rot_before != target.rot:
		_undo()
		_assert(placements[0].rot != target.rot, "undo reverted rotation")
		_redo()
		_assert(placements[0].rot == target.rot, "redo restored rotation")
	await _smoke_reselect()
	var outcome_box := {}
	sim.finished.connect(func(o: Dictionary) -> void: outcome_box["o"] = o, CONNECT_ONE_SHOT)
	var tries_before := App.tries.left(_now()) if _has_app() else 0
	await _tap_button(play_btn)
	_assert(sim.running, "simulation running after PLAY")
	if _has_app():
		_assert(App.tries.left(_now()) == tries_before - 1, "pressing RUN spent one try (%d -> %d)" % [tries_before, App.tries.left(_now())])
	await get_tree().create_timer(1.0).timeout
	_shot(shots_dir + "/04_running.png")
	while not outcome_box.has("o"):
		await get_tree().process_frame
	var outcome: Dictionary = outcome_box["o"]
	await get_tree().create_timer(0.5).timeout
	_assert(not result_panel.visible or not _has_app() or App.settings.after_end_seconds <= 0.0, "pieces tumble before the result panel")
	_shot(shots_dir + "/05_tumble.png")
	var wait_until := Time.get_ticks_msec() + int((Settings.AFTER_END_MAX + 3.0) * 1000.0)
	while not result_panel.visible and Time.get_ticks_msec() < wait_until:
		await get_tree().process_frame
	await get_tree().create_timer(0.4).timeout  # the panel's bounce
	_shot(shots_dir + "/05_result.png")
	_assert(outcome["result"] == "goal", "level solved through the UI (result=%s)" % outcome["result"])
	_assert(result_panel.visible, "result panel shown")
	if not level.note.is_empty():
		_assert(note_box.visible and note_card.visible, "science note open on the solved panel")
		_assert(note_title.text == str(level.note["title"]), "science note shows the level's title")
		await _tap_button(note_card.find_child("NoteGotIt", true, false))
		_assert(not note_card.visible and science_btn.visible, "Got it folds the note into a Science button")
		await _tap_button(science_btn)
		_assert(note_card.visible, "Science reopens the note")
		await get_tree().create_timer(0.3).timeout
		_shot(shots_dir + "/06_science.png")
	return outcome


## Regression (Bassel, 2026-12-18 call): after a part is dropped it must answer touch again at
## once, every time, with no zoom in between. Drag it away and back three times, finger on the part.
func _smoke_regrab(home: Vector2i) -> void:
	# The finger goes down on the part, moves, lets go; then it goes down again where it let go,
	# which is where a player's finger already is. The part must still be under it.
	if placements[0].part == "rope":
		return  # a rope's end snaps back to the nearest ring, so a short move is a no-op by design
	var finger := _world_to_screen(Grid.cell_to_world(placements[0].cell))
	for i in 6:
		var before: Vector2i = placements[0].cell
		var to := finger + Vector2(90.0 if i % 2 == 0 else -90.0, 0.0)
		await _synthetic_drag(0, finger, to, 8)
		_assert(placements.size() == 1 and placements[0].cell != before, "re-grab %d: the dropped part follows the finger again with no zoom (%s -> %s)" % [i + 1, before, placements[0].cell if placements.size() else "none"])
		finger = to
	# Put it back on the reference cell for the rest of the run.
	await _synthetic_drag(0, _world_to_screen(Grid.cell_to_world(placements[0].cell)), _world_to_screen(Grid.cell_to_world(home)), 8)
	_assert(placements[0].cell == home, "re-grab: part back on %s (got %s)" % [home, placements[0].cell])


## Regression (Bassel's video 2026-11-05): at fit zoom, deselect the placed part, then tap 30 px off
## its edge and away from its centre (a normal finger miss). It must be selected again.
func _smoke_reselect() -> void:
	_fit_camera()
	await get_tree().process_frame
	var empty := _smoke_empty_point()
	_assert(empty.x >= 0.0, "found an empty stage point to tap")
	if empty.x < 0.0:
		return
	await _synthetic_drag(0, empty, empty, 0)
	_assert(selected == -1, "tap on empty stage deselects")
	var pl: Placement = placements[0]
	var shape: Dictionary = PartRegistry.get_def(pl.part).get("shape", {})
	var c := Grid.cell_to_world(pl.cell)
	var ang := Grid.steps_to_radians(pl.rot)
	var tap_w := Vector2.INF
	for side in [1.0, -1.0]:
		var local := Vector2(30.0 * side, 0.0)
		match str(shape.get("type", "")):
			"rect", "basket":
				local = Vector2(float(shape.get("w", 0)) * 0.35 * side, (float(shape.get("h", 0)) / 2.0 + 30.0) * side)
			"circle":
				local = Vector2((float(shape.get("radius", 0)) + 30.0) * side, 0.0)
		var w := c + local.rotated(ang)
		var s := _world_to_screen(w)
		if _part_at(w) < 0 and _fixed_part_at(w) == "" and not _on_hud_button(s) and _stage_viewport_rect().has_point(s):
			tap_w = w
			break
	_assert(tap_w != Vector2.INF, "found a near-miss point beside the placed part")
	if tap_w == Vector2.INF:
		return
	var tap_s := _world_to_screen(tap_w)
	await _synthetic_drag(0, tap_s, tap_s, 0)
	_assert(selected == 0, "a finger-sized near miss re-selects the placed part at fit zoom (%.0f px from its centre)" % tap_w.distance_to(c))
	_shot("res://../build/shots/03b_reselected.png")


func _smoke_empty_point() -> Vector2:
	var r := _stage_viewport_rect().grow(-40)
	for gy in range(8):
		for gx in range(6):
			var s := r.position + r.size * Vector2((gx + 0.5) / 6.0, (gy + 0.5) / 8.0)
			var w := _screen_to_world(s)
			if ring_visible and w.distance_to(ring_pos) < RING_R + RING_GRAB * 2.0:
				continue  # keep clear of the rotation ring's handle
			if _part_at(w) < 0 and _fixed_part_at(w) == "" and _part_near(w) < 0 and not _on_hud_button(s):
				return s
	return Vector2(-1, -1)


func _run_shot() -> void:
	if _has_app():
		App.tries.reset()  # docs shots share one save dir: start each with full tries, like the smoke run
		tries_badge.queue_redraw()
	for i in 3:
		await get_tree().process_frame
	_shot(shot_path)
	if level and not level.reference_solution.is_empty():
		placements = []
		for p in level.reference_solution:
			placements.append(p.duplicate_placement())
		sim.set_player_parts(placements)
		_refresh_hud()
	_start_run()
	await get_tree().create_timer(1.0).timeout
	_shot(shot_path.get_basename() + "_run.png")
	if _shot_win:
		var waited := 0.0
		while not run_ended and waited < 30.0:
			await get_tree().create_timer(0.25).timeout
			waited += 0.25
		await get_tree().create_timer(1.3).timeout  # confetti and the cast mid-cheer
		_shot(shot_path.get_basename() + "_win.png")
	get_tree().quit(0)


func _run_shot_cards() -> void:
	DirAccess.make_dir_recursive_absolute(_shot_cards_dir)
	PartRegistry.ensure_loaded()
	for part in PartRegistry.player_ids():
		open_info(part)
		await get_tree().create_timer(2.2).timeout
		_shot("%s/card_%s.png" % [_shot_cards_dir, part])
		info_card.close()
		info_card = null
		await get_tree().process_frame
	get_tree().quit(0)


func _tap_button(b: Control) -> void:
	var xf := get_viewport().get_final_transform()
	var p := xf * b.get_global_rect().get_center()
	for pressed in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = p
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await get_tree().process_frame
	await get_tree().process_frame


func _assert(cond: bool, what: String) -> bool:
	print("  %s %s" % ["ok  " if cond else "FAIL", what])
	_smoke_ok = _smoke_ok and cond
	return cond


func _shot(path: String) -> void:
	# Headless (dummy renderer) has no framebuffer: reading it only logs engine errors.
	if DisplayServer.get_name() == "headless":
		return
	var img := get_viewport().get_texture().get_image()
	if img:
		img.save_png(path)


## Positions are viewport (design) coordinates; Input.parse_input_event wants window coordinates,
## so apply the stretch transform the way the OS layer would have.
func _synthetic_drag(index: int, from_vp: Vector2, to_vp: Vector2, steps: int) -> void:
	var xf := get_viewport().get_final_transform()
	var from := xf * from_vp
	var to := xf * to_vp
	var down := InputEventScreenTouch.new()
	down.index = index
	down.position = from
	down.pressed = true
	Input.parse_input_event(down)
	await get_tree().process_frame
	for i in range(1, steps + 1):
		var mv := InputEventScreenDrag.new()
		mv.index = index
		mv.position = from.lerp(to, float(i) / steps)
		mv.relative = (to - from) / steps
		Input.parse_input_event(mv)
		await get_tree().process_frame
	var up := InputEventScreenTouch.new()
	up.index = index
	up.position = to
	up.pressed = false
	Input.parse_input_event(up)
	await get_tree().process_frame
	await get_tree().process_frame
