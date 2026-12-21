class_name BoardView
extends VBoxContainer
## BoardView — the leaderboard itself, used by the map's slide-in drawer and the after-Daily board
## screen (2026-11-03, Bassel: "make the board a real board"). Tabs: Today / Yesterday (the Daily,
## fewest parts then fastest) and Campaign (most levels solved, then fewest parts). World / country
## scope on every tab. Podium colours for the top 3, the player's own row highlighted and, when
## outside the visible top, pinned at the bottom.
## 2026-12-18 (items 32, 43): the Campaign tab ranks by stars, then levels, then fewest parts, and can
## show one world's total (All / 1 / 2 …); friends are always shown with their rank on the board you
## are looking at (or their world rank when they play from another country); the board size comes
## from the admin console.
## 2026-12-21 (Bassel: "very dull graphics and fonts"): bigger names, your name in its own colour on a
## gold-framed row, podium rows tinted, and when your rank changed since you last looked, your row
## slides from the old place to the new one with a sound and a "▲ 3" / "▼ 2" chip.

const C_CARD := Color("fffdf7")
const C_ME := Color("ffe9a8")
const MEDALS := [Color("f2c94c"), Color("c9d1d9"), Color("d9915a")]
const C_FRIEND := Color("dff3e4")
const C_STAR := Color("f2a93b")
const C_ME_NAME := Color("1d5fd6")  # your own name stands out in blue (Bassel Dec 21)
const C_ME_BORDER := Color("f2a93b")
const RANKS_PATH := "user://board_ranks.json"  # your last seen rank per board, for the move animation

var tab := "today"
var scope := "global"
var world := 0  # campaign tab: 0 = all worlds
var friends_shown := 0
var loaded := false
var me_rank := 0
var _list: VBoxContainer
var _scroll: ScrollContainer
var _status: Label
var _pinned: Control
var _tabs: Dictionary = {}
var _scopes: Dictionary = {}
var _worlds: Dictionary = {}
var _world_row: HBoxContainer
var _gen := 0


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 12)
	add_child(tabs)
	for t in [["today", "Today"], ["yesterday", "Yesterday"], ["campaign", "Campaign"]]:
		var b := UiKit.button(t[1], UiKit.MUTED, UiKit.PANEL_TXT, 88)
		b.name = "Tab_" + t[0]
		b.add_theme_font_size_override("font_size", 30)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void: load_tab(t[0], scope))
		tabs.add_child(b)
		_tabs[t[0]] = b
	var sc := HBoxContainer.new()
	sc.add_theme_constant_override("separation", 12)
	add_child(sc)
	# No country chip when the device doesn't say where it is (locale without a region: "ZZ").
	var scopes := [["global", "World"]]
	if Settings.country() != "ZZ":
		scopes.append(["country", Settings.country()])
	for s in scopes:
		var b := UiKit.button(s[1], UiKit.MUTED, UiKit.PANEL_TXT, 64)
		b.add_theme_font_size_override("font_size", 26)
		b.custom_minimum_size.x = 160
		b.pressed.connect(func() -> void: load_tab(tab, s[0]))
		sc.add_child(b)
		_scopes[s[0]] = b
	# One choice is no choice: with no country the row would hold a lone "World" chip.
	sc.visible = scopes.size() > 1
	var wscroll := ScrollContainer.new()
	wscroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	wscroll.custom_minimum_size.y = 76
	add_child(wscroll)
	_world_row = HBoxContainer.new()
	_world_row.name = "WorldChips"
	_world_row.add_theme_constant_override("separation", 10)
	wscroll.add_child(_world_row)
	var chips := [[0, "All worlds"]]
	for w in Campaign.worlds():
		chips.append([int(w.get("number", 0)), "World %d" % int(w.get("number", 0))])
	for c in chips:
		var b := UiKit.button(c[1], UiKit.MUTED, UiKit.PANEL_TXT, 60)
		b.name = "World_%d" % c[0]
		b.add_theme_font_size_override("font_size", 24)
		b.pressed.connect(func() -> void:
			world = c[0]
			load_tab("campaign", scope))
		_world_row.add_child(b)
		_worlds[c[0]] = b
	_status = UiKit.label("", 28, Color(UiKit.PANEL_TXT, 0.75))
	add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_list)
	_scroll = scroll
	_pinned = VBoxContainer.new()
	add_child(_pinned)


func _paint() -> void:
	for k in _tabs:
		_paint_btn(_tabs[k], k == tab)
	for k in _scopes:
		_paint_btn(_scopes[k], k == scope)
	for k in _worlds:
		_paint_btn(_worlds[k], k == world)
	_world_row.get_parent().visible = tab == "campaign"


static func _paint_btn(b: Button, on: bool) -> void:
	for st in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(st, UiKit.style(UiKit.GO if on else UiKit.MUTED))
	b.add_theme_color_override("font_color", UiKit.INK if on else UiKit.PANEL_TXT)


func load_tab(t: String, s: String = "global") -> void:
	tab = t
	scope = s
	loaded = false
	_paint()
	_status.text = "Loading…"
	for c in _list.get_children():
		c.queue_free()
	for c in _pinned.get_children():
		c.queue_free()
	_gen += 1
	var my_gen := _gen
	var q := ""
	if t == "campaign":
		q = "/board-campaign?scope=%s&device_id=%s" % [s, App.settings.device_id]
		if world > 0:
			q += "&world=%d" % world
		if s == "country":
			q += "&country=" + Settings.country()
	else:
		var date := DailyStore.today_utc()
		if t == "yesterday":
			date = DailyStore.add_days(date, -1)
		if t.begins_with("date:"):
			date = t.trim_prefix("date:")
		q = "/board/%s?scope=%s&device_id=%s" % [date, s, App.settings.device_id]
		if s == "country":
			q += "&country=" + Settings.country()
	var r: Dictionary = await App.api.get_json(q)
	if my_gen != _gen or not is_inside_tree():
		return
	loaded = true
	if not r["ok"]:
		_status.text = "Board unavailable: " + str(r["error"])
		return
	var b: Dictionary = r["body"]
	var rows: Array = b.get("rows", [])
	var size := int(b.get("board_size", App.economy.board_size()))
	_status.text = status_text(rows.size(), size)
	var friends: Array = b.get("friends", [])
	var friend_ids := {}
	for f in friends:
		friend_ids[str(f.get("player", ""))] = true
	var me_in := false
	for row in rows:
		me_in = me_in or bool(row.get("is_me", false))
		_list.add_child(_row(row, friend_ids.has(str(row.get("player", "")))))
	# Friends below the visible top (or on another country's board) stay on screen with their rank.
	friends_shown = 0
	var listed := {}
	for row in rows:
		listed[str(row.get("player", ""))] = true
	var rest := friends.filter(func(f: Dictionary) -> bool: return not listed.has(str(f.get("player", ""))))
	if not rest.is_empty():
		var head := UiKit.label("Your friends", 28, Color(UiKit.PANEL_TXT, 0.85))
		head.name = "FriendsHeader"
		_list.add_child(head)
		for f in rest:
			_list.add_child(_row(f, true))
			friends_shown += 1
	var me: Variant = b.get("me")
	me_rank = int(me["rank"]) if me is Dictionary else 0
	if me is Dictionary and not me_in:
		_pinned.add_child(_row(me))
	_rank_moved(me if me is Dictionary else {}, my_gen)


static func status_text(n: int, board_size: int) -> String:
	if n == 0:
		return "No one on this board yet. Be the first!"
	if n >= board_size:
		return "Top %d" % board_size
	return "%d player%s" % [n, "" if n == 1 else "s"]


func _row(row: Dictionary, is_friend: bool = false) -> Control:
	var is_me := bool(row.get("is_me", false))
	var rank := int(row.get("rank", 0))
	var p := PanelContainer.new()
	p.set_meta("rank", rank)
	if is_friend:
		p.name = "Friend_" + str(row.get("player", ""))
	var bg := C_ME if is_me else (C_FRIEND if is_friend else C_CARD)
	if not is_me and not is_friend and rank >= 1 and rank <= 3:
		bg = C_CARD.lerp(MEDALS[rank - 1], 0.28)  # podium rows tinted gold / silver / bronze
	var st := UiKit.style(bg, 22)
	st.content_margin_top = 12
	st.content_margin_bottom = 12
	st.content_margin_left = 14
	st.content_margin_right = 18
	st.set_border_width_all(6 if is_me else 3)
	if is_me:
		st.border_color = C_ME_BORDER
		p.name = "MeRow"
	p.add_theme_stylebox_override("panel", st)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	p.add_child(h)
	# Rank badge: medal for the podium, plain number below.
	var badge := Control.new()
	badge.custom_minimum_size = Vector2(76, 76)
	badge.draw.connect(func() -> void:
		var c := badge.size / 2.0
		if rank >= 1 and rank <= 3:
			badge.draw_circle(c, 34, UiKit.INK)
			badge.draw_circle(c, 29, MEDALS[rank - 1])
			badge.draw_arc(c, 22, 0, TAU, 32, Color(1, 1, 1, 0.5), 3.0)
		var f := ThemeDB.fallback_font
		var s := str(rank) if rank > 0 else "-"
		var fs := 34 if rank < 100 else (26 if rank < 10000 else 20)
		var w := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		badge.draw_string(f, c + Vector2(-w / 2.0, fs * 0.36), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UiKit.INK))
	h.add_child(badge)
	var who := str(row.get("name", ""))
	if who == "":
		who = "Player " + str(row.get("player", "")).substr(0, 4)
	if is_me:
		who += " (you)"
	elif is_friend:
		who += " · friend"
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	h.add_child(col)
	var n := UiKit.label(who, 42)
	if is_me:
		n.add_theme_color_override("font_color", C_ME_NAME)
	n.clip_text = true
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(n)
	var cc := str(row.get("country", ""))
	var sub_t := cc if cc != "ZZ" else ""
	if row.has("in_scope") and not bool(row["in_scope"]):
		sub_t = (sub_t + " · " if sub_t != "" else "") + "world rank"
	var sub := UiKit.label(sub_t, 24, Color(UiKit.INK, 0.6))
	col.add_child(sub)
	var stat := VBoxContainer.new()
	stat.add_theme_constant_override("separation", 0)
	h.add_child(stat)
	if row.has("solved"):
		var stars := _stat_label(Words.count(int(row.get("stars", 0)), "star"), 32)
		stars.add_theme_color_override("font_color", C_STAR)
		stat.add_child(stars)
		stat.add_child(_stat_label("%s · %s" % [Words.count(int(row["solved"]), "level"), Words.count(int(row.get("parts", 0)), "part")], 24))
	else:
		var parts := int(row.get("parts", 0))
		stat.add_child(_stat_label("%d part%s" % [parts, "" if parts == 1 else "s"], 32))
		stat.add_child(_stat_label(fmt_ms(int(row.get("ms", 0))), 24))
	return p


static func _stat_label(t: String, size: int) -> Label:
	var l := UiKit.label(t, size)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return l


static func fmt_ms(ms: int) -> String:
	var t := ms / 1000
	return "%d:%02d" % [t / 60, t % 60] if t >= 60 else "%.1f s" % (ms / 1000.0)


## Your rank on this board against the last time you saw it: your row slides from the old place to the
## new one (a copy of the row flies over the list), with a sound and a chip saying how far it moved.
func _rank_moved(me: Dictionary, my_gen: int) -> void:
	var key := "%s|%s|%d" % [tab, scope, world]
	var ranks := {}
	if FileAccess.file_exists(RANKS_PATH):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(RANKS_PATH))
		if d is Dictionary:
			ranks = d
	var now_rank := int(me.get("rank", 0))
	var was := int(ranks.get(key, 0))
	if now_rank > 0:
		ranks[key] = now_rank
		var f := FileAccess.open(RANKS_PATH, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(ranks))
	if now_rank <= 0 or was <= 0 or was == now_rank:
		await get_tree().process_frame
		await get_tree().process_frame
		var mine: Control = find_child("MeRow", true, false)
		if my_gen == _gen and mine != null and _list.is_ancestor_of(mine):
			_scroll.ensure_control_visible(mine)
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if my_gen != _gen or not is_inside_tree():
		return
	var row: Control = find_child("MeRow", true, false)
	if row == null:
		return
	if _list.is_ancestor_of(row):
		_scroll.ensure_control_visible(row)
		await get_tree().process_frame
	var up := now_rank < was
	var places := absi(was - now_rank)
	# Where the row was: the row now at the old rank, else the top/bottom edge of the list.
	var from_y := row.global_position.y + (-1.0 if up else 1.0) * minf(places, 6) * (row.size.y + 10.0)
	for c in _list.get_children():
		if c is PanelContainer and c != row and int(c.get_meta("rank", 0)) == was:
			from_y = c.global_position.y
	var ghost := _row(me)
	ghost.top_level = true
	ghost.z_index = 10
	add_child(ghost)
	ghost.size = row.size
	ghost.global_position = Vector2(row.global_position.x, from_y)
	row.modulate.a = 0.0
	if has_node("/root/App"):
		App.audio.sfx("whoosh")
	FramePacer.busy(1500)
	var tw := ghost.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(ghost, "global_position:y", row.global_position.y, 0.9)
	await tw.finished
	if is_instance_valid(row):
		row.modulate.a = 1.0
		var chip := UiKit.label(("▲ %d" if up else "▼ %d") % places, 30, Color("2f9e44") if up else Color("e03131"))
		chip.name = "RankChange"
		row.get_child(0).add_child(chip)
	if is_instance_valid(ghost):
		ghost.queue_free()
	if has_node("/root/App"):
		App.audio.sfx("crowd_cheer" if up else "crowd_gasp")
