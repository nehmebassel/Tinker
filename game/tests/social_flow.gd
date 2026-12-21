extends SceneTree
## Social / shop flow against a staging server (items 32, 38, 43), run by tools/ci_daily.sh under Xvfb:
##   godot --path game --rendering-driver opengl3 --resolution 540x960 -s res://tests/social_flow.gd \
##     -- --server=http://127.0.0.1:8090 --admin-token=ci-admin
## A second player (made through the public API) solves level 1 for real (server replay); this player
## adds them by friend code in the Friends panel, sees them pinned on the Campaign board with their
## stars, then buys a hero skin for coins in the shop (the skin is switched on through the admin API,
## as an admin would in the console). Screenshots: build/shots/social_*.png. Prints SOCIAL PASS / FAIL.

var ok := true
var admin_token := ""
var server := ""


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--admin-token="):
			admin_token = a.trim_prefix("--admin-token=")
		elif a.begins_with("--server="):
			server = a.trim_prefix("--server=")
	_run.call_deferred()


func _check(cond: bool, what: String) -> void:
	print(("  ok   " if cond else "  FAIL ") + what)
	ok = ok and cond


# The UI scripts name the App autoload, which a -s script cannot see while it compiles: load them at run time.
func _ui(file: String) -> GDScript:
	return load("res://scripts/ui/%s.gd" % file)


func _app() -> Node:
	return root.get_node("App")


func _http(method: int, path: String, body: Variant = null, admin := false) -> Dictionary:
	var h := HTTPRequest.new()
	root.add_child(h)
	var headers := PackedStringArray(["content-type: application/json"])
	if admin:
		headers.append("x-admin-token: " + admin_token)
	h.request(server + path, headers, method, JSON.stringify(body) if body != null else "")
	var res: Array = await h.request_completed
	h.queue_free()
	var txt := (res[3] as PackedByteArray).get_string_from_utf8()
	return {"status": res[1], "body": JSON.parse_string(txt) if txt != "" else null}


func _shot(file: String) -> void:
	await process_frame
	await process_frame
	var dir := ProjectSettings.globalize_path("res://").path_join("../build/shots")
	DirAccess.make_dir_recursive_absolute(dir)
	root.get_viewport().get_texture().get_image().save_png(dir.path_join(file))


func _wait(cond: Callable, frames: int = 600) -> bool:
	for i in frames:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _run() -> void:
	var app := _app()
	_check(server != "" and admin_token != "", "flow arguments (--server, --admin-token)")
	await _wait(func() -> bool: return app.economy.cfg.has("social"), 900)
	_check(app.economy.social_on("friends"), "friends are on in the console defaults")
	# Make sure this player has a wallet (and so a friend code) on the server.
	await app.wallet.sync()

	# Player B: a fresh device that solves level 1 with the shipped reference solution.
	var b_id := "socialflowB" + str(Time.get_ticks_usec())
	var wb := await _http(HTTPClient.METHOD_POST, "/wallet", {"device_id": b_id})
	var b_code := str(wb["body"].get("wallet", wb["body"]).get("ref_code", "")) if wb["body"] is Dictionary else ""
	_check(b_code.length() >= 4, "player B has a friend code (%s)" % b_code)
	var lv: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Campaign.path_for(1)))
	var pb := await _http(HTTPClient.METHOD_POST, "/progress/level", {"device_id": b_id, "level": 1, "solution": lv["reference_solution"], "ms": 9000, "attempts": 1, "name": "Friend Fadi", "country": "LB"})
	_check(pb["status"] == 200 and int(pb["body"].get("stars", 0)) == int(Stars.criteria(1, lv["reference_solution"].size(), 9000, 1).get("stars", 0)),
		"player B's level 1 is verified by replay with the same stars as the game shows (%s)" % str(pb["body"]))

	# Friends panel: my code shows, adding B by code works, B is listed.
	var main := Control.new()
	main.name = "FlowRoot"
	main.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(main)
	current_scene = main
	var bg := ColorRect.new()
	bg.color = Color("2b2350")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	main.add_child(bg)
	var fp: Node = _ui("friends_screen").open(main)
	await _wait(func() -> bool: return fp.loaded)
	var code_lbl: Label = fp.find_child("FriendCode", true, false)
	_check(code_lbl != null and code_lbl.text == app.wallet.ref_code and code_lbl.text != "", "Friends panel shows my code")
	_check(fp.find_child("ShareWhatsApp", true, false) != null and fp.find_child("ShareFacebook", true, false) != null, "WhatsApp and Facebook share buttons (console switches on)")
	var field: LineEdit = fp.find_child("FriendCodeField", true, false)
	field.text = b_code.to_lower()
	var r: Dictionary = await fp.add_friend(field.text)
	_check(r["ok"], "adding a friend by code (%s)" % str(r.get("error", "")))
	await _wait(func() -> bool: return fp.loaded and fp.data.get("friends", []).size() == 1)
	_check(fp.data.get("friends", []).size() == 1 and str(fp.data["friends"][0].get("name", "")) == "Friend Fadi", "friend listed by name")
	await _shot("social_1_friends.png")
	var pid := str(fp.data["friends"][0].get("player", "")) if fp.data.get("friends", []).size() > 0 else ""
	fp.close()
	await process_frame

	# Campaign board: the friend is on it with stars, even though I have no entry myself.
	var bv: Control = _ui("board_view").new()
	bv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bv.offset_left = 24
	bv.offset_right = -24
	bv.offset_top = 40
	main.add_child(bv)
	await process_frame
	bv.load_tab("campaign")
	await _wait(func() -> bool: return bv.loaded)
	await process_frame
	var row: Node = bv.find_child("Friend_" + pid, true, false)
	_check(pid != "" and row != null, "friend %s shown on the Campaign board" % pid)
	_check(row != null and _has_text(row, " star"), "the friend's row shows stars")
	await _shot("social_2_board_friend.png")
	bv.world = 1
	bv.load_tab("campaign")
	await _wait(func() -> bool: return bv.loaded)
	await process_frame
	_check(bv.find_child("Friend_" + pid, true, false) != null, "friend shown on the World 1 board too")
	bv.queue_free()

	# Shop: an admin switches the astronaut skin on; I buy it for coins.
	var eco := await _http(HTTPClient.METHOD_GET, "/admin/economy", null, true)
	var cfg: Dictionary = eco["body"]["config"]
	for p in cfg["products"]:
		if p["id"] == "skin_hero_astro":
			p["active"] = true
	var put := await _http(HTTPClient.METHOD_PUT, "/admin/economy", {"config": cfg, "version": eco["body"]["version"]}, true)
	_check(put["status"] == 200, "admin switches the skin on (versioned save)")
	var g := await _http(HTTPClient.METHOD_POST, "/admin/grant", {"device_id": app.settings.device_id, "coins": 500, "op": "socialflow" + str(Time.get_ticks_usec())}, true)
	_check(g["status"] == 200, "admin grants 500 coins")
	# The game picks up the new product list the same way it does every minute.
	var c := await _http(HTTPClient.METHOD_GET, "/config")
	app.economy.set_config(c["body"]["economy"])
	await app.wallet.sync()
	var coins0: int = app.wallet.coins
	var shop: Node = _ui("shop_panel").open(main)
	await process_frame
	await process_frame
	var buy: Button = shop.find_child("Item_skin_hero_astro", true, false)
	_check(buy != null and buy.text == "400 coins", "the skin is offered for 400 coins")
	await _shot("social_3_shop_skin.png")
	if buy:
		buy.pressed.emit()
		await _wait(func() -> bool: return app.wallet.owns("skins", "hero_astro"), 900)
	_check(app.wallet.owns("skins", "hero_astro") and app.wallet.coins == coins0 - 400, "bought: skin owned, 400 coins spent (%d -> %d)" % [coins0, app.wallet.coins])
	await process_frame
	var owned: Button = shop.find_child("Item_skin_hero_astro", true, false)
	_check(owned != null and owned.text == "Owned" and owned.disabled, "the card now says Owned")
	await _shot("social_4_shop_owned.png")
	shop.close()

	# My own solve, the way the level screen reports it: replayed on the server, stars back, coins paid
	# once, and I'm on the Campaign board. Placements are what the level screen holds (part, cell, rot).
	var mine := []
	for p in lv["reference_solution"]:
		mine.append({"part": p["part"], "cell": Vector2i(int(p["x"]), int(p["y"])), "rot": int(p.get("rot", 0))})
	var before: int = app.wallet.coins
	var e: Dictionary = await app.wallet.earn_campaign(1, mine, 4200, 1)
	_check(e["ok"] and int(e.get("stars", 0)) == 3, "my level 1 solve is verified with 3 stars (%s)" % str(e.get("error", "")))
	_check(app.wallet.coins == before + int(e.get("coins_added", 0)) and int(e.get("coins_added", 0)) > 0, "first-solve coins in my wallet (%d -> %d)" % [before, app.wallet.coins])
	var again: Dictionary = await app.wallet.earn_campaign(1, mine, 4200)
	_check(again["ok"] and int(again.get("coins_added", -1)) == 0, "a second report of the same solve pays nothing")
	var bv2: Control = _ui("board_view").new()
	main.add_child(bv2)
	bv2.load_tab("campaign")
	await _wait(func() -> bool: return bv2.loaded)
	_check(int(bv2.me_rank) >= 1, "I'm ranked on the Campaign board (rank %d)" % int(bv2.me_rank))
	bv2.queue_free()

	print("SOCIAL PASS" if ok else "SOCIAL FAIL")
	quit(0 if ok else 1)


func _has_text(n: Node, needle: String) -> bool:
	if n is Label and (n as Label).text.contains(needle):
		return true
	for ch in n.get_children():
		if _has_text(ch, needle):
			return true
	return false
