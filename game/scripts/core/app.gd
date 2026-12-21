extends Node
## App — autoload: navigation between the world select and the level screen, plus the save.
## The level screen reads `level_number` when it starts; 0 means "use the --level= path or default".

const WORLD_SELECT := "res://scenes/world_select.tscn"
const LEVEL := "res://scenes/level.tscn"
const BOARD := "res://scenes/board.tscn"
const SETTINGS := "res://scenes/settings.tscn"
const SANDBOX := "res://scenes/sandbox.tscn"

var save: SaveData
var settings: Settings
var daily_store: DailyStore
var api: Api
var push: Push
var audio: Audio
var tries: Tries
var sandbox_store: SandboxStore
var modal_open: int = 0  # shop / ad overlays open: the level screen ignores touches meanwhile
var economy := Economy.new()  # admin-console rules from GET /config (empty = everything paid off)
var wallet: Wallet
var ads: Ads
var store: Store

signal economy_changed

const PRESENCE_S := 60.0  # heartbeat while the game is open: "online now" in the admin console
## Sandbox context for the level screen: {} for campaign/daily, else
## {"mode": "edit"|"verify", "index": draft} or {"mode": "shared", "code", "level", "author_parts"}.
var sandbox: Dictionary = {}
var map_last_node: int = -1  # level the map's marble sat on when the map was last shown (session only)
var level_number: int = 0
## The Daily currently open: {"date": String, "day": int, "level": Dictionary} or {} for campaign play.
var daily: Dictionary = {}
## A shared replay to watch (item 43): {"player", "level", "solution": Array[Placement], "name", "parts"}.
## The level screen takes it once (and clears it).
var watch: Dictionary = {}
var board_date: String = ""
var _nav_gen := 0  # bumped by every navigation; a slow async navigation checks it before switching
var flow_test: bool = false
var daily_test: String = ""
var economy_test: bool = false  # --economy-flow (CI, against a staging server)
var sandbox_test: String = ""  # "publish:<file to write the code>" or "play:<code>" (CI, two installs)  # --daily-flow=<solution.json>: CI test of the whole daily loop


## Any touch / click / scroll: animate at full rate for a moment (FramePacer), so dragging stays smooth.
func _input(_event: InputEvent) -> void:
	FramePacer.busy(600)


func _ready() -> void:
	save = SaveData.load_or_new()
	settings = Settings.load_or_new()
	settings.apply_battery_saver()
	daily_store = DailyStore.load_or_new()
	api = Api.new(settings)
	add_child(api)
	push = Push.new()
	push.name = "Push"
	add_child(push)
	audio = Audio.new()
	add_child(audio)
	tries = Tries.load_or_new()
	sandbox_store = SandboxStore.load_or_new()
	wallet = Wallet.new()
	wallet.name = "Wallet"
	add_child(wallet)
	ads = Ads.new()
	ads.name = "Ads"
	add_child(ads)
	store = Store.new()
	store.name = "Store"
	add_child(store)
	_fetch_rules.call_deferred()
	_start_presence.call_deferred()
	for a in OS.get_cmdline_user_args():
		if a == "--reset-save":
			save.reset()
			tries.reset()
		elif a == "--flow":
			flow_test = true
		elif a.begins_with("--server="):
			settings.server_url = a.trim_prefix("--server=")
			settings.save()
		elif a.begins_with("--daily-flow="):
			daily_test = a.trim_prefix("--daily-flow=")
		elif a.begins_with("--sandbox-publish="):
			sandbox_test = "publish:" + a.trim_prefix("--sandbox-publish=")
		elif a.begins_with("--sandbox-play="):
			sandbox_test = "play:" + a.trim_prefix("--sandbox-play=")
		elif a.begins_with("--shot-ws="):
			_shot_ws(a.trim_prefix("--shot-ws="))
		elif a == "--economy-flow":
			economy_test = true
		elif a.begins_with("--perf-probe="):
			_perf_probe(a.trim_prefix("--perf-probe="))
	if OS.has_feature("web") and not flow_test and daily_test == "" and sandbox_test == "":
		_open_link_level.call_deferred()
		_web_link_extras.call_deferred()
	_report_push_open.call_deferred()
	if flow_test:
		save.reset()
		tries.reset()
		_run_flow()
	elif sandbox_test != "":
		_run_sandbox_flow.call_deferred()
	elif economy_test:
		_run_economy_flow.call_deferred()
	elif daily_test != "":
		_run_daily_flow.call_deferred()


## Browser build opened from a share link (/l/CODE -> /play/?level=CODE): go straight to that level.
## A replay link (/r/PLAYER/N -> /play/?replay=PLAYER.N) opens that level and runs the player's machine.
func _open_link_level() -> void:
	var rep := str(JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('replay') || ''", true))
	var bits := rep.split(".")
	if bits.size() == 2 and bits[1].is_valid_int():
		await get_tree().process_frame
		var e: String = await open_replay(bits[0], int(bits[1]))
		if e != "":
			push_warning(e)
		return
	var code := str(JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('level') || ''", true))
	if code == "" or code == "null":
		return
	await get_tree().process_frame
	var err: String = await open_shared(code)
	if err != "":
		push_warning(err)


## Rules from the backend (GET /config): tries, and the economy (features, prices, ads, products) set
## in the admin console. Offline the cached tries rules stay and every paid feature stays off.
func _fetch_rules() -> void:
	if settings.base_url() == "":
		return
	var r: Dictionary = await api.get_json("/config")
	if r.get("ok", false) and r["body"] is Dictionary and r["body"].has("tries_limit"):
		tries.set_rules(int(r["body"]["tries_limit"]), float(r["body"].get("tries_window_hours", 6.0)))
		economy.set_config(r["body"].get("economy", {}))
		# The console's attempt rules (start, wait, bonus...) now, not only on the next count: a changed
		# wait reaches a waiting player at once (Bassel set 1 hour on Dec 21 and the game kept the old one).
		var tr: Variant = economy.cfg.get("tries", {})
		if tr is Dictionary and not tr.is_empty():
			tries.set_pool_rules(tr)
		economy_changed.emit()
		if economy.on("coins"):
			await wallet.sync()
		await claim_granted_attempts()
		report_refill()


## Heartbeat: who is online, on which platform / OS, and who used the app on which days (admin).
func _start_presence() -> void:
	if settings.base_url() == "" or flow_test or daily_test != "" or sandbox_test != "":
		return
	while is_inside_tree():
		await api.post_json("/presence", {"device_id": settings.device_id, "name": settings.name,
			"country": Settings.country(), "platform": platform(), "os": OS.get_name() + " " + OS.get_version(),
			"model": OS.get_model_name(), "browser": _browser(), "app_version": str(ProjectSettings.get_setting("application/config/version", ""))})
		await get_tree().create_timer(PRESENCE_S).timeout
		_fetch_rules()  # prices / switches changed in the admin console reach open games within a minute


static func platform() -> String:
	if OS.has_feature("web"):
		return "web"
	if OS.has_feature("android"):
		return "android"
	if OS.has_feature("ios"):
		return "ios"
	return OS.get_name().to_lower()


static func _browser() -> String:
	if not OS.has_feature("web"):
		return ""
	return str(JavaScriptBridge.eval("navigator.userAgent", true)).substr(0, 300)


## Web links: ?ref=CODE (invite: claim it for this new player), ?paid=1 (back from Stripe checkout).
func _web_link_extras() -> void:
	var ref := str(JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('ref') || ''", true))
	var paid := str(JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('paid') || ''", true))
	if ref != "" and ref != "null":
		await get_tree().create_timer(3.0).timeout  # after the wallet exists
		var r: Dictionary = await wallet.claim_referral(ref.to_upper())
		_toast_any(("Invite accepted: +%d coins" % int(r.get("coins_added", 0))) if r["ok"] else "")
	if paid == "1":
		await get_tree().create_timer(3.0).timeout
		await wallet.sync()
		_toast_any("Thanks! Your purchase is in your wallet.")


## A notification was tapped: tell the server (open rate per campaign in the admin console).
## Web: /play/?push=<recipient id> (set by the service worker). Android: the plugin's launch data.
func _report_push_open() -> void:
	var rcpt := ""
	if OS.has_feature("web"):
		rcpt = str(JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('push') || ''", true))
	elif Engine.has_singleton("TinkerPush") and Engine.get_singleton("TinkerPush").has_method("launchData"):
		rcpt = str(Engine.get_singleton("TinkerPush").launchData())
	if rcpt != "" and rcpt != "null" and settings.base_url() != "":
		await api.post_json("/push/event", {"rcpt": rcpt, "event": "opened", "device_id": settings.device_id})


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		_report_push_open()  # Android: the app was brought back by tapping a notification


func _toast_any(t: String) -> void:
	if t == "":
		return
	var s := get_tree().current_scene
	if s and s.has_method("_toast"):
		s._toast(t)


## Scene changes are deferred so the input event that triggered them (a button release) finishes
## before its scene is freed.
func open_level(number: int) -> void:
	_nav_gen += 1
	level_number = number
	daily = {}
	sandbox = {}
	get_tree().change_scene_to_file.call_deferred(LEVEL)


func open_world_select() -> void:
	_nav_gen += 1
	level_number = 0
	daily = {}
	sandbox = {}
	get_tree().change_scene_to_file.call_deferred(WORLD_SELECT)


func open_sandbox() -> void:
	_nav_gen += 1
	level_number = 0
	daily = {}
	sandbox = {}
	get_tree().change_scene_to_file.call_deferred(SANDBOX)


## Sandbox editor ("edit": build the layout) or author play-test ("verify": solve it to publish).
func open_sandbox_level(mode: String, index: int) -> void:
	_nav_gen += 1
	level_number = 0
	daily = {}
	sandbox = {"mode": mode, "index": index}
	get_tree().change_scene_to_file.call_deferred(LEVEL)


## Fetch a shared level by its code and play it. Returns "" or an error message.
func open_shared(code: String) -> String:
	code = code.strip_edges().to_lower()
	_nav_gen += 1
	var my_gen := _nav_gen
	var r: Dictionary = await api.get_json("/level/" + code.uri_encode())
	if my_gen != _nav_gen:
		return ""
	if not r["ok"]:
		return "Level %s: %s" % [code, str(r["error"])]
	var lv: Dictionary = r["body"]["level"]
	if LevelData.validate(lv) != "":
		return "That level is invalid"
	level_number = 0
	daily = {}
	sandbox = {"mode": "shared", "code": code, "level": lv, "author_parts": int(r["body"].get("author_parts", 0))}
	get_tree().change_scene_to_file.call_deferred(LEVEL)
	return ""


## Watch a player's best verified solution of campaign level `number` (GET /replay/{player}/{n}).
## Returns "" on success, else a message for the caller to show.
func open_replay(player: String, number: int) -> String:
	var re := RegEx.create_from_string("^[A-Za-z0-9_-]{10}$")
	if re.search(player) == null or number < 1:
		return "That replay link is broken"
	_nav_gen += 1
	var my_gen := _nav_gen
	var r: Dictionary = await api.get_json("/replay/%s/%d" % [player.uri_encode(), number])
	if my_gen != _nav_gen:
		return ""
	if not r["ok"]:
		return "Replay: %s" % str(r["error"])
	var sol: Array[Placement] = []
	for d in r["body"].get("solution", []):
		if not Placement.is_valid_dict(d):
			return "That replay is invalid"
		sol.append(Placement.from_dict(d))
	if Campaign.path_for(number) == "" or sol.is_empty():
		return "That level isn't in this version"
	level_number = number
	daily = {}
	sandbox = {}
	watch = {"player": player, "level": number, "solution": sol, "name": str(r["body"].get("name", "")),
		"parts": int(r["body"].get("parts", sol.size()))}
	get_tree().change_scene_to_file.call_deferred(LEVEL)
	return ""


## My public id: the same one the server shows on boards (server/src/app.js publicId). Never the
## device id itself.
func public_id() -> String:
	var b64 := Marshalls.raw_to_base64(("tinker-player:" + settings.device_id).sha256_buffer())
	return b64.replace("+", "-").replace("/", "_").left(10)


## Share link for my best solve of campaign level `number` (server GET /r/{player}/{n}).
func replay_link(number: int) -> String:
	return "%s/r/%s/%d" % [api.base_url(), public_id(), number]


## Public link for a published level (opens the browser build on it; see server GET /l/:id).
func share_link(code: String) -> String:
	return settings.base_url() + "/l/" + code


func open_settings() -> void:
	_nav_gen += 1
	get_tree().change_scene_to_file.call_deferred(SETTINGS)


func open_board(date: String) -> void:
	_nav_gen += 1
	board_date = date
	get_tree().change_scene_to_file.call_deferred(BOARD)


## Fetch today's Daily and open it — or its board when today's single submission is already used.
## Returns "" on success, else an error message for the caller to show.
func open_daily() -> String:
	var today := DailyStore.today_utc()
	if daily_store.is_submitted(today):
		open_board(today)
		return ""
	_nav_gen += 1
	var my_gen := _nav_gen
	var r: Dictionary = await api.get_json("/daily/" + today)
	if my_gen != _nav_gen:
		return ""  # the player went somewhere else while this was loading: don't yank them away
	if not r["ok"]:
		return "Daily unavailable: " + str(r["error"])
	var body: Dictionary = r["body"]
	var lv: Dictionary = body["level"]
	if LevelData.validate(lv) != "":
		return "Daily level is invalid"
	daily = {"date": today, "day": int(body.get("day", 0)), "level": lv}
	sandbox = {}
	level_number = 0
	get_tree().change_scene_to_file.call_deferred(LEVEL)
	return ""


## FCM registration token, set by the platform push plugin when it obtains one (Android/iOS builds).
## Empty on desktop and in tests, in which case push sync is a no-op.
var fcm_token: String = ""


## Tells the server this device's token and whether the daily reminder is on.
func sync_push() -> void:
	if fcm_token == "" or settings.base_url() == "":
		return
	await api.post_json("/push/register", {"device_id": settings.device_id, "token": fcm_token, "enabled": settings.push_enabled})


## Submits today's solution (once). Returns the server's answer.
func submit_daily(placements: Array, solve_ms: int) -> Dictionary:
	var date: String = daily.get("date", "")
	var sol := []
	for p in placements:
		sol.append({"part": p.part, "x": p.cell.x, "y": p.cell.y, "rot": p.rot})
	var body := {"device_id": settings.device_id, "date": date, "solution": sol,
		"elapsed_ms": solve_ms, "country": Settings.country(), "name": settings.name}
	var r: Dictionary = await api.post_json("/score", body)
	if r["ok"] or r["status"] == 409:
		var b: Dictionary = r["body"] if r["body"] is Dictionary else {}
		var e: Dictionary = b.get("entry", b)
		daily_store.record_submission(date, int(e.get("parts", sol.size())), int(e.get("ms", body["elapsed_ms"])), int(b.get("rank", 0)))
	return r


## Settings → Delete my data: the server deletes this device's records, then the local saves go and a
## new device id is made (a fresh start). Returns the server's answer.
func delete_my_data() -> Dictionary:
	var r: Dictionary = await api.post_json("/me/delete", {"device_id": settings.device_id})
	if not r["ok"]:
		return r
	for f in ["user://save.json", "user://wallet.json", "user://tries.json", "user://daily.json", "user://sandbox.json"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	save.reset()
	tries.reset()
	# Fresh in-memory stores too, or their next write would put the deleted data back (Codex PR #9).
	daily_store = DailyStore.load_or_new()
	sandbox_store = SandboxStore.load_or_new()
	settings.device_id = Settings._new_device_id()
	settings.name = ""
	settings.save()
	wallet.coins = 0
	wallet.changed.emit()
	return r


## Tries for coins / an ad, fulfilled here (persistent) so leaving the level mid-request can't lose them.
signal attempts_granted(n: int)

var _refill_reported := -1


## Attempts the admin console granted to this player: claimed once, added on top of the pool.
func claim_granted_attempts() -> void:
	if wallet.granted_attempts <= 0:
		return
	var r: Dictionary = await wallet.claim_attempts()
	var n := int(r.get("attempts", 0)) if r["ok"] else 0
	if n > 0:
		tries.add_granted(n)
		attempts_granted.emit(n)
		report_refill()


## Tells the server when the attempts refill (0 = not waiting), so it can send the "attempts are back"
## push at that time. Only when it changed.
func report_refill() -> void:
	if settings.base_url() == "" or flow_test or daily_test != "" or sandbox_test != "":
		return
	var at := tries.refill_at()
	if at == _refill_reported:
		return
	_refill_reported = at
	api.post_json("/push/attempts-refill", {"device_id": settings.device_id, "at": at})


## item: extra_try | refill. Returns the server's answer; on success the tries are already added.
func buy_tries(item: String, ref: String) -> Dictionary:
	var r: Dictionary = await wallet.spend(item, ref)
	if r["ok"]:
		tries.add(tries.limit if item == "refill" else 1, int(Time.get_unix_time_from_system()))
		report_refill()
	return r


func ad_for_try() -> Dictionary:
	var r: Dictionary = await wallet.ad_reward("try", ads.last_provider)
	if r["ok"]:
		tries.add(int(r.get("tries_added", 1)), int(Time.get_unix_time_from_system()))
		report_refill()
	return r


## Rewarded ad for a hint (console: economy.ad_reward_hints). The server keeps the earned hint and
## spends it before coins, so the buy_hint that follows is free.
func ad_for_hint(number: int) -> Dictionary:
	var r: Dictionary = await wallet.ad_reward("hint", ads.last_provider)
	if r["ok"]:
		r = await buy_hint(number)
	return r


## A hint for a campaign level, remembered in the save: shown again (free) whenever the level opens.
func buy_hint(number: int) -> Dictionary:
	var r: Dictionary = await wallet.spend("hint", "c%d" % number)
	if r["ok"]:
		save.record_hint(number)
	return r


## Skip a campaign level for coins. Lives in App (persistent), not the level screen: if the player
## leaves the level while the request is in flight, the paid skip is still recorded (Codex PR #9).
func buy_skip(number: int) -> Dictionary:
	var r: Dictionary = await wallet.spend("skip", "c%d" % number)
	if r["ok"]:
		save.record_skip(number)
		if economy.on("refill_tries_on_new_level"):
			tries.refill()
	return r


func has_next(number: int) -> bool:
	return not Campaign.entry(number + 1).is_empty()


## Power check (CI): with nobody touching the screen, how many frames does the current screen render
## per second? Prints "PERF rendered_per_s=… process_per_s=…" and quits. Arg: "<scene>" or "level:<file>".
func _perf_probe(what: String) -> void:
	await get_tree().process_frame
	if what.begins_with("level:"):
		open_level(int(what.trim_prefix("level:")))
	await get_tree().create_timer(4.0).timeout  # settle (map roll, music start)
	var drawn := [0]
	var cb := func() -> void: drawn[0] += 1
	RenderingServer.frame_post_draw.connect(cb)
	var f0 := Engine.get_process_frames()
	var t0 := Time.get_ticks_msec()
	await get_tree().create_timer(5.0).timeout
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	print("PERF %s rendered_per_s=%.1f process_per_s=%.1f" % [what, drawn[0] / secs, (Engine.get_process_frames() - f0) / secs])
	get_tree().quit(0)


func _shot_ws(path: String) -> void:
	for i in 4:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(path)
	get_tree().quit(0)


# ------------------------------------------------------------------ campaign flow test (CI)
## World select -> tap level 1 -> solve it through the touch path -> Next -> level 2 -> back ->
## world select shows 1 solved and 2 unlocked, and the save file has level 1. Exit 0 on success.

var _flow_ok := true


func _flow_assert(cond: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if cond else "FAIL", what])
	_flow_ok = _flow_ok and cond


func _tap(control: Control) -> void:
	# A finger can only press what is on screen: scroll a long panel (e.g. the sandbox setup, which
	# lists every part now) to the control first, like a player would.
	var n: Node = control.get_parent() if control else null
	while n != null:
		if n is ScrollContainer:
			(n as ScrollContainer).ensure_control_visible(control)
			await get_tree().process_frame
			await get_tree().process_frame
			break
		n = n.get_parent()
	var xf := get_viewport().get_final_transform()
	var p := xf * control.get_global_rect().get_center()
	for pressed in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = p
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await get_tree().process_frame
	await get_tree().process_frame


func _wait_scene(name: String, frames: int = 120) -> Node:
	for i in frames:
		var cs := get_tree().current_scene
		if cs != null and cs.name == name:
			await get_tree().process_frame
			return cs
		await get_tree().process_frame
	return null


func _run_flow() -> void:
	await get_tree().process_frame
	var ws := await _wait_scene("WorldSelect")
	_flow_assert(ws != null, "world select is the main scene")
	var b1: Button = ws.find_child("Level1", true, false)
	var b2: Button = ws.find_child("Level2", true, false)
	_flow_assert(b1 != null and not b1.disabled, "level 1 unlocked")
	_flow_assert(b2 != null and b2.disabled, "level 2 locked at start")
	await _tap(b1)
	var ls := await _wait_scene("LevelScreen")
	_flow_assert(ls != null and ls.level_number == 1, "tapping level 1 opens level 1")
	# Let the level screen's own smoke routine solve it, but keep the process alive.
	var outcome: Dictionary = await ls.run_smoke_steps()
	_flow_assert(outcome.get("result", "") == "goal", "level 1 solved through the touch path")
	_flow_assert(save.is_solved(1), "save records level 1")
	_flow_assert(ls.next_btn.visible, "Next button shown")
	await _tap(ls.next_btn)
	var ls2 := await _wait_scene("LevelScreen")
	_flow_assert(ls2 != null and ls2 != ls and ls2.level_number == 2, "Next opens level 2")
	await _tap(ls2.back_btn)
	var ws2 := await _wait_scene("WorldSelect")
	var b1b: Button = ws2.find_child("Level1", true, false)
	var b2b: Button = ws2.find_child("Level2", true, false)
	_flow_assert(b2b != null and not b2b.disabled, "level 2 unlocked after solving 1")
	_flow_assert(b1b != null and b1b.get_child_count() > 0, "level 1 shows its best")
	var reloaded := SaveData.load_or_new()
	_flow_assert(reloaded.is_solved(1) and int(reloaded.best(1)["best_parts"]) == 1, "save file persisted (1 part)")
	# Replay watch mode (item 43), offline: what open_replay sets after its GET /replay answers.
	var ref1 := LevelData.load_from_file(Campaign.path_for(1))
	var sol: Array[Placement] = []
	for p in ref1.reference_solution:
		sol.append(p.duplicate_placement())
	var now := int(Time.get_unix_time_from_system())
	var tries_before := tries.left(now)
	level_number = 1
	daily = {}
	sandbox = {}
	watch = {"player": "AbCdEfGh_1", "level": 1, "solution": sol, "name": "Maya", "parts": sol.size()}
	get_tree().change_scene_to_file.call_deferred(LEVEL)
	var wl := await _wait_scene("LevelScreen")
	_flow_assert(wl != null and wl.mode == "watch" and watch.is_empty(), "a replay opens the level in watch mode")
	if wl != null:
		var o: Dictionary = await wl.sim.finished
		_flow_assert(o["result"] == "goal", "the replay runs by itself and reaches the goal")
		_flow_assert(tries.left(int(Time.get_unix_time_from_system())) == tries_before, "watching spends no try")
		for i in 600:
			if wl.result_panel.visible:
				break
			await get_tree().process_frame
		_flow_assert(wl.result_panel.visible and wl.watch_btn.visible and not wl.share_btn.visible, "after the tumble: Try it offered, no Share")
	_flow_assert(public_id().length() == 10 and public_id() != settings.device_id.left(10), "public id is a hash, not the device id")
	print("FLOW %s" % ("PASS" if _flow_ok else "FAIL"))
	get_tree().quit(0 if _flow_ok else 1)


# ------------------------------------------------------------------ daily loop test (CI / staging)
## Needs a running backend (--server=) whose today's daily is a ONE-part level, and the reference
## solution file. World select -> Daily -> drag the part in through the touch path -> PLAY -> solved
## -> Submit -> board shows this device at rank >= 1 -> reopening Daily goes straight to the board.

func _run_daily_flow() -> void:
	daily_store.days = {}
	daily_store.save()
	var f := FileAccess.open(daily_test, FileAccess.READ)
	var sol: Array = JSON.parse_string(f.get_as_text()) if f else []
	_flow_assert(sol.size() == 1, "reference solution has one part")
	var ws := await _wait_scene("WorldSelect")
	var db: Button = ws.find_child("DailyButton", true, false)
	_flow_assert(db != null, "Daily button on the world select")
	await _tap(db)
	var ls := await _wait_scene("LevelScreen")
	_flow_assert(ls != null and not ls.daily.is_empty(), "Daily opens the level screen in daily mode")
	if ls == null:
		_finish_daily_flow()
		return
	var ref: Array[Placement] = [Placement.from_dict(sol[0])]
	ls.level.reference_solution = ref
	var outcome: Dictionary = await ls.run_smoke_steps()
	_flow_assert(outcome.get("result", "") == "goal", "daily solved through the touch path")
	_flow_assert(ls.submit_btn.visible, "Submit offered after solving")
	await _tap(ls.submit_btn)
	var bs := await _wait_scene("BoardScreen", 900)
	_flow_assert(bs != null, "submission opens the board")
	if bs:
		for i in 300:
			if bs.loaded:
				break
			await get_tree().process_frame
		_flow_assert(bs.me_rank >= 1, "board shows this device ranked (rank %d)" % bs.me_rank)
	_flow_assert(daily_store.is_submitted(DailyStore.today_utc()), "submission recorded locally")
	_flow_assert(daily_store.streak() == 1, "streak is 1")
	open_world_select()
	var ws2 := await _wait_scene("WorldSelect")
	await _tap(ws2.find_child("DailyButton", true, false))
	var bs2 := await _wait_scene("BoardScreen", 300)
	_flow_assert(bs2 != null, "second tap on Daily goes straight to the board (one submission only)")
	_finish_daily_flow()


func _finish_daily_flow() -> void:
	print("DAILY %s" % ("PASS" if _flow_ok else "FAIL"))
	get_tree().quit(0 if _flow_ok else 1)


# ------------------------------------------------------------------ sandbox test (CI): phone A -> phone B
## A (--sandbox-publish=FILE): map -> Sandbox -> New level -> build campaign level 1's layout ->
##   Next -> player gets 1 plank, 1 slot -> Solve it -> solve -> Publish -> code written to FILE.
## B (--sandbox-play=CODE, a different install): open the code (what the share link does) -> solve
##   -> Remix opens the editor with the same layout. Prints SANDBOX PASS / FAIL.
func _run_sandbox_flow() -> void:
	var kind := sandbox_test.get_slice(":", 0)
	var arg := sandbox_test.substr(kind.length() + 1)
	var ref := LevelData.load_from_file(Campaign.path_for(1))
	if kind == "publish":
		var ws := await _wait_scene("WorldSelect")
		await _tap(ws.find_child("SandboxButton", true, false))
		var sb := await _wait_scene("SandboxScreen")
		_flow_assert(sb != null, "map -> Sandbox")
		await _tap(sb.find_child("NewLevel", true, false))
		var ed := await _wait_scene("LevelScreen")
		_flow_assert(ed != null and ed.mode == "edit", "New level opens the editor")
		for pl in ref.fixed:
			ed.placements.append(pl.duplicate_placement())
		ed.sim.set_player_parts(ed.placements)
		ed._refresh_hud()
		await _tap(ed.setup_btn)
		await get_tree().process_frame
		var su: Node = ed.hud.get_node_or_null("SandboxSetup")
		_flow_assert(su != null, "Next opens the level setup")
		su._title.text = "CI machine"
		su._set_count("plank", 1)
		su._set_slots(1)
		await _tap(su.find_child("SolveToPublish", true, false))
		var vf := await _wait_scene("LevelScreen")
		_flow_assert(vf != null and vf != ed and vf.mode == "verify", "Solve it opens the author test")
		_flow_assert(vf.level.fixed.size() == ref.fixed.size(), "test level has the built layout")
		for pl in ref.reference_solution:
			vf.placements.append(pl.duplicate_placement())
		vf.sim.set_player_parts(vf.placements)
		vf._start_run()
		var o: Dictionary = await vf.sim.finished
		await get_tree().process_frame
		_flow_assert(o["result"] == "goal" and vf.publish_btn.visible, "author solves it; Publish offered")
		await _tap(vf.publish_btn)
		for i in 600:
			if vf._published_code != "":
				break
			await get_tree().process_frame
		_flow_assert(vf._published_code.length() == 8, "published with code '%s'" % vf._published_code)
		var f := FileAccess.open(arg, FileAccess.WRITE)
		f.store_string(vf._published_code)
		f.close()
	else:
		var err: String = await open_shared(arg)
		_flow_assert(err == "", "phone B opens code %s (%s)" % [arg, err])
		var ls := await _wait_scene("LevelScreen")
		_flow_assert(ls != null and ls.mode == "shared", "shared level opened")
		for pl in ref.reference_solution:
			ls.placements.append(pl.duplicate_placement())
		ls.sim.set_player_parts(ls.placements)
		ls._start_run()
		var o: Dictionary = await ls.sim.finished
		await get_tree().process_frame
		_flow_assert(o["result"] == "goal", "phone B solves the shared level")
		_flow_assert(ls.remix_btn.visible, "Remix offered")
		await _tap(ls.remix_btn)
		var ed := await _wait_scene("LevelScreen")
		_flow_assert(ed != null and ed != ls and ed.mode == "edit" and ed.placements.size() == ref.fixed.size(), "Remix opens the editor with the layout")
	print("SANDBOX %s" % ("PASS" if _flow_ok else "FAIL"))
	get_tree().quit(0 if _flow_ok else 1)


# ------------------------------------------------------------------ economy flow test (CI)
## Against a staging server with test users seeded: daily bonus on the map, the board drawer, a TEST
## purchase in the shop, out of tries -> rewarded (house) ad -> a try back, a try bought with coins,
## a hint. Screenshots in build/shots/econ_*.png. Prints ECON PASS / ECON FAIL.
func _run_economy_flow() -> void:
	_flow_ok = true
	save.reset()
	tries.reset()
	await get_tree().create_timer(0.5).timeout
	if not economy.cfg.has("features"):
		await economy_changed
	_flow_assert(economy.on("coins") and economy.on("rewarded_ads") and economy.on("hints"), "economy config from the server")
	# The game starts on the map, which claims the daily login bonus by itself.
	var ws := await _wait_scene("WorldSelect", 300)
	_flow_assert(ws != null, "map open")
	for i in 900:
		if wallet.bonus_today:
			break
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	var expect := economy.num("start_coins") + economy.num("daily_bonus")
	_flow_assert(wallet.bonus_today and wallet.coins == expect, "new wallet %d + daily bonus %d on the map = %d coins (got %d)" % [economy.num("start_coins"), economy.num("daily_bonus"), expect, wallet.coins])
	var chip: Control = ws.find_child("CoinChip", true, false)
	_flow_assert(chip != null and chip.visible, "coin chip visible")
	var shop_btn: Button = ws.find_child("ShopButton", true, false)
	_flow_assert(shop_btn != null and shop_btn.visible, "map shows a Shop button")
	await _shot_econ("econ_0_map.png")
	var drawer: BoardDrawer = ws.find_child("BoardDrawer", true, false)
	drawer.open("campaign")
	for i in 600:
		if drawer.view.loaded:
			break
		await get_tree().process_frame
	await get_tree().create_timer(0.6).timeout
	_flow_assert(drawer.view._list.get_child_count() >= 12, "campaign board lists the test users (%d rows)" % drawer.view._list.get_child_count())
	await _shot_econ("econ_1_board.png")
	drawer.close()
	await get_tree().create_timer(0.5).timeout
	var shop := ShopPanel.open(get_tree().current_scene)
	await get_tree().create_timer(0.8).timeout
	await _shot_econ("econ_2_shop.png")
	var c0 := wallet.coins
	var buy: Button = shop.find_child("Buy_coins_200", true, false)
	_flow_assert(buy != null, "shop offers coins_200")
	if buy:
		buy.pressed.emit()
		for i in 600:
			if wallet.coins != c0:
				break
			await get_tree().process_frame
	_flow_assert(wallet.coins == c0 + 200, "TEST purchase credited 200 coins (%d)" % wallet.coins)
	shop.close()
	open_level(1)
	var ls := await _wait_scene("LevelScreen", 300)
	_flow_assert(ls != null, "level 1 open")
	await get_tree().create_timer(0.5).timeout
	# Tries can be bought any time: the hearts pill opens the shop, which sells a try and this level's hint.
	var t_now := int(Time.get_unix_time_from_system())
	var t0 := tries.left(t_now)
	ls.open_shop()
	await get_tree().create_timer(0.8).timeout
	var lshop: Node = get_tree().root.find_child("ShopPanel", true, false)
	var shop_try: Button = lshop.find_child("ShopBuyTry", true, false) if lshop else null
	_flow_assert(shop_try != null and not shop_try.disabled, "tapping the tries pill opens the shop with +1 try")
	_flow_assert(lshop != null and lshop.find_child("ShopHint", true, false) != null, "the shop opened from a level sells that level's hint")
	await _shot_econ("econ_2b_shop_tries.png")
	var cs := wallet.coins
	if shop_try:
		shop_try.pressed.emit()
		for i in 600:
			if wallet.coins != cs:
				break
			await get_tree().process_frame
		await get_tree().create_timer(0.5).timeout
	_flow_assert(tries.left(int(Time.get_unix_time_from_system())) == t0 + 1 and wallet.coins == cs - economy.num("extra_try_cost"), "bought a try in the shop with tries left (tries %d -> %d, coins %d -> %d)" % [t0, tries.left(int(Time.get_unix_time_from_system())), cs, wallet.coins])
	await _shot_econ("econ_2c_shop_bought.png")
	if lshop:
		lshop.close()
	await get_tree().create_timer(0.4).timeout
	await _shot_econ("econ_2d_level_pill.png")
	for i in tries.limit:
		tries.use(int(Time.get_unix_time_from_system()))
	ls._show_out_of_tries()
	await get_tree().create_timer(0.4).timeout
	await _shot_econ("econ_3_offers.png")
	var ad: Button = ls.find_child("OfferAd", true, false)
	_flow_assert(ad != null, "out of tries offers a rewarded ad")
	if ad:
		ad.pressed.emit()
		await get_tree().create_timer(1.0).timeout
		await _shot_econ("econ_4_ad.png")
		await get_tree().create_timer(5.0).timeout
		var close: Button = get_tree().root.find_child("AdClose", true, false)
		_flow_assert(close != null, "house ad shows a close button")
		if close:
			close.pressed.emit()
		await get_tree().create_timer(2.0).timeout
	_flow_assert(tries.left(int(Time.get_unix_time_from_system())) == 1, "watching the ad gave a try back")
	for i in 1:
		tries.use(int(Time.get_unix_time_from_system()))
	ls._show_out_of_tries()
	await get_tree().create_timer(0.3).timeout
	var c1 := wallet.coins
	var buytry: Button = ls.find_child("OfferTry", true, false)
	if buytry:
		buytry.pressed.emit()
		await get_tree().create_timer(2.0).timeout
	_flow_assert(tries.left(int(Time.get_unix_time_from_system())) == 1 and wallet.coins == c1 - economy.num("extra_try_cost"), "bought a try with coins (tries %d, coins %d -> %d, button %s)" % [tries.left(int(Time.get_unix_time_from_system())), c1, wallet.coins, buytry != null])
	var c2 := wallet.coins
	await ls._buy_hint()
	await get_tree().create_timer(0.6).timeout
	_flow_assert(ls.find_child("HintGhost", true, false) != null and wallet.coins == c2 - economy.num("hint_cost"), "hint shows a part for coins")
	await _shot_econ("econ_5_hint.png")
	# Solving: the three stars fill in, then the board slides in with your rank, moving from the last
	# rank you saw (seeded here as 20th) with a sound.
	var fr := FileAccess.open(BoardView.RANKS_PATH, FileAccess.WRITE)
	fr.store_string(JSON.stringify({"campaign|global|0": 20}))
	fr = null
	ls._clear_hint()
	ls.run_smoke_steps()
	for i in 1200:
		if ls.result_panel.visible and ls.last_result == "goal":
			break
		await get_tree().process_frame
	_flow_assert(ls.last_result == "goal", "level 1 solved")
	await get_tree().create_timer(1.8).timeout
	_flow_assert(ls.stars_row.visible and ls.stars_row.get_child_count() == 3, "three stars shown at the end of the level")
	_flow_assert(ls.timer_lbl.visible and ls.timer_lbl.text != "", "level timer shown (%s)" % ls.timer_lbl.text)
	await _shot_econ("econ_6_stars.png")
	await get_tree().create_timer(2.0).timeout
	var bd: Node = ls.get_node_or_null("BoardLayer/BoardDrawer")
	_flow_assert(bd != null and bd.is_open(), "the board slides in after the level")
	await _shot_econ("econ_7_board_moving.png")
	await get_tree().create_timer(1.6).timeout
	var me_row: Node = bd.find_child("MeRow", true, false) if bd else null
	_flow_assert(me_row != null, "your row is on the board")
	_flow_assert(bd != null and bd.find_child("RankChange", true, false) != null, "your rank change is shown")
	await _shot_econ("econ_8_board_rank.png")
	# Delete my data: server records gone, local stores fresh, a new device id.
	sandbox_store.add(SandboxStore.new_draft("to be deleted"))
	var old_id := settings.device_id
	var del: Dictionary = await delete_my_data()
	var w2: Dictionary = await api.post_json("/wallet", {"device_id": old_id})
	_flow_assert(del["ok"] and settings.device_id != old_id and sandbox_store.drafts.is_empty() and not save.is_solved(1),
		"delete my data: local stores reset, new device id")
	_flow_assert(w2["ok"] and int(w2["body"]["wallet"]["coins"]) == economy.num("start_coins"), "delete my data: the old wallet is gone on the server (a request makes a fresh one)")
	print("ECON %s" % ("PASS" if _flow_ok else "FAIL"))
	get_tree().quit(0 if _flow_ok else 1)


func _shot_econ(file: String) -> void:
	await get_tree().process_frame
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://").path_join("../build/shots"))
	get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path("res://").path_join("../build/shots/" + file))
