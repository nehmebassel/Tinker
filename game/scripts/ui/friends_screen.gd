class_name FriendsPanel
extends Control
## FriendsPanel — friends, as a modal over any screen (item 43, 2026-12-18). Opened from the
## leaderboard ("Friends" button in the drawer and on the after-Daily board); the map and Settings can
## open it too with FriendsPanel.open(get_tree().current_scene) (see docs/SERVER_WORK_HOOKS.md).
##
##   Your friend code (the same code as the invite code) and invite link, shared to WhatsApp or
##   Facebook (each a switch in the admin console) or copied.
##   Add a friend by their code. Friends are mutual: they see you too.
##   Your friends with their stars and levels; remove one with a tap.
##
## Everything comes from the server (GET /friends, POST /friends/add, /friends/remove); the panel shows
## nothing when the admin console has friends switched off. No chat of any kind (Bassel, 2026-12-18).
## Replay-clip sharing is a later client feature: see the TODO in docs/SERVER_WORK_HOOKS.md.

var data: Dictionary = {}
var loaded := false
var _body: VBoxContainer
var _status: Label
var _last_say := ""


static func open(parent: Node) -> FriendsPanel:
	var old := parent.get_node_or_null("FriendsLayer/FriendsPanel")
	if old:
		return old
	var f := FriendsPanel.new()
	f.name = "FriendsPanel"
	var layer := CanvasLayer.new()
	layer.layer = 52
	layer.name = "FriendsLayer"
	parent.add_child(layer)
	layer.add_child(f)
	return f


func _ready() -> void:
	if has_node("/root/App"):
		App.modal_open += 1
		tree_exiting.connect(func() -> void: App.modal_open = maxi(0, App.modal_open - 1))
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0.08, 0.05, 0.14, 0.75)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 28
	scroll.offset_right = -28
	scroll.offset_top = 70
	scroll.offset_bottom = -40
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var panel := PanelContainer.new()
	var st := UiKit.style(UiKit.PANEL, 36)
	st.content_margin_left = 30
	st.content_margin_right = 30
	st.content_margin_top = 26
	st.content_margin_bottom = 30
	panel.add_theme_stylebox_override("panel", st)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(panel)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 18)
	panel.add_child(_body)
	_build()
	reload()


func reload() -> void:
	loaded = false
	var r: Dictionary = await App.api.get_json("/friends?device_id=" + App.settings.device_id)
	if not is_inside_tree():
		return
	loaded = true
	if r["ok"] and r["body"] is Dictionary:
		data = r["body"]
	else:
		data = {}
		_last_say = "Friends are off right now." if int(r["status"]) == 403 else "Can't reach the server: " + str(r["error"])
	_build()


func _build() -> void:
	for c in _body.get_children():
		c.queue_free()
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 16)
	_body.add_child(head)
	var title := UiKit.label("Friends", 52, UiKit.PANEL_TXT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var x := UiKit.button("Close", UiKit.MUTED, UiKit.PANEL_TXT, 96)
	x.name = "FriendsClose"
	x.add_theme_font_size_override("font_size", 28)
	x.pressed.connect(close)
	head.add_child(x)
	_status = UiKit.label(_last_say if loaded else "Loading…", 28, Color("ffd43b"))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(_status)
	if data.is_empty():
		return

	# Your code and the ways to share it.
	var code := str(data.get("code", ""))
	var card := _card()
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 10)
	card.add_child(cv)
	cv.add_child(UiKit.label("Your friend code", 26, Color(UiKit.INK, 0.65)))
	var code_lbl := UiKit.label(code, 64)
	code_lbl.name = "FriendCode"
	cv.add_child(code_lbl)
	var share := HBoxContainer.new()
	share.add_theme_constant_override("separation", 12)
	cv.add_child(share)
	var links: Dictionary = data.get("share", {}) if data.get("share") is Dictionary else {}
	if str(links.get("whatsapp", "")) != "":
		share.add_child(_share_btn("WhatsApp", Color("25d366"), str(links["whatsapp"]), "ShareWhatsApp"))
	if str(links.get("facebook", "")) != "":
		share.add_child(_share_btn("Facebook", Color("4a7bd8"), str(links["facebook"]), "ShareFacebook"))
	var copy := UiKit.button("Copy link", UiKit.GO, UiKit.INK, 84)
	copy.name = "CopyInvite"
	copy.add_theme_font_size_override("font_size", 26)
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(str(data.get("share_text", data.get("link", ""))))
		_say("Invite copied. Paste it anywhere."))
	share.add_child(copy)
	_body.add_child(card)

	# Add a friend by code.
	var add := HBoxContainer.new()
	add.add_theme_constant_override("separation", 12)
	var field := LineEdit.new()
	field.name = "FriendCodeField"
	field.placeholder_text = "Friend's code"
	field.max_length = 8
	field.custom_minimum_size = Vector2(0, 90)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_size_override("font_size", 34)
	add.add_child(field)
	var go := UiKit.button("Add", UiKit.GO, UiKit.INK, 90)
	go.name = "AddFriend"
	go.add_theme_font_size_override("font_size", 28)
	go.pressed.connect(func() -> void: add_friend(field.text))
	add.add_child(go)
	_body.add_child(add)

	# The list.
	var friends: Array = data.get("friends", [])
	var max_n := int(data.get("max", 0))
	_body.add_child(UiKit.label("Your friends (%d%s)" % [friends.size(), "/%d" % max_n if max_n > 0 else ""], 34, Color(UiKit.PANEL_TXT, 0.85)))
	if friends.is_empty():
		var none := UiKit.label("No friends yet. Share your code, or add theirs. Friends show up on every leaderboard.", 26, Color(UiKit.PANEL_TXT, 0.7))
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_body.add_child(none)
	for f in friends:
		_body.add_child(_friend_row(f))


func add_friend(raw: String) -> Dictionary:
	var code := raw.strip_edges().to_upper()
	if code == "":
		_say("Type your friend's code first.")
		return {"ok": false}
	_say("Adding…")
	var r: Dictionary = await App.api.post_json("/friends/add", {"device_id": App.settings.device_id, "code": code})
	if r["ok"]:
		var who := str(r["body"].get("friend", {}).get("name", ""))
		var already := str(r["body"].get("result", "")) == "already"
		_last_say = ("%s was already your friend." if already else "%s is now your friend.") % (who if who != "" else "That player")
		App.audio.sfx("goal")
		await reload()
	else:
		_say(_why(r))
	return r


func remove_friend(player: String) -> Dictionary:
	var r: Dictionary = await App.api.post_json("/friends/remove", {"device_id": App.settings.device_id, "player": player})
	if r["ok"]:
		_last_say = "Removed."
		await reload()
	else:
		_say(_why(r))
	return r


static func _why(r: Dictionary) -> String:
	match int(r.get("status", 0)):
		404:
			return "No player has that code." if str(r["error"]).contains("code") else "That player isn't on your list."
		409:
			return "Your friend list is full."
		400:
			return "That's your own code." if str(r["error"]).contains("own") else "That code doesn't look right."
		403:
			return "Friends are off right now."
		429:
			return "Slow down a little and try again."
	return "Can't reach the server: " + str(r.get("error", ""))


func _friend_row(f: Dictionary) -> Control:
	var p := _card()
	p.name = "Friend_" + str(f.get("player", ""))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	p.add_child(h)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 0)
	h.add_child(v)
	var who := str(f.get("name", ""))
	if who == "":
		who = "Player " + str(f.get("player", "")).substr(0, 4)
	var n := UiKit.label(who, 34)
	n.clip_text = true
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(n)
	var cc := str(f.get("country", "ZZ"))
	v.add_child(UiKit.label("%s · %s%s" % [Words.count(int(f.get("stars", 0)), "star"), Words.count(int(f.get("solved", 0)), "level"), "" if cc == "ZZ" else " · " + cc], 24, Color(UiKit.INK, 0.6)))
	var rm := UiKit.button("Remove", UiKit.MUTED, UiKit.PANEL_TXT, 76)
	rm.add_theme_font_size_override("font_size", 24)
	var pid := str(f.get("player", ""))
	rm.pressed.connect(func() -> void:
		if rm.text != "Sure?":
			rm.text = "Sure?"  # a second tap removes: no accidental unfriending
			return
		remove_friend(pid))
	h.add_child(rm)
	return p


func _share_btn(label: String, color: Color, url: String, node_name: String) -> Button:
	var b := UiKit.button(label, color, Color.WHITE, 84)
	b.name = node_name
	b.add_theme_font_size_override("font_size", 26)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void:
		if url.begins_with("https://"):
			OS.shell_open(url))
	return b


func _card() -> PanelContainer:
	var p := PanelContainer.new()
	var st := UiKit.style(Color("fffdf7"), 24)
	st.content_margin_top = 14
	st.content_margin_bottom = 14
	st.content_margin_left = 18
	st.content_margin_right = 18
	p.add_theme_stylebox_override("panel", st)
	return p


func _say(t: String) -> void:
	_last_say = t
	if _status:
		_status.text = t


func close() -> void:
	get_parent().queue_free()
