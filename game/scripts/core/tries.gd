class_name Tries
extends RefCounted
## Tries — a pool of runs (item 37, 2026-12-18). A player starts with `start` tries; pressing RUN
## costs one; passing a level adds `bonus_per_pass` (up to `max_pool`). When the pool is empty the
## player buys tries with coins / an ad, or waits `window_hours` from the moment it ran out, after
## which it refills to `start`. Optional free test runs (off by default) don't touch the pool.
##
## Every number is an admin console setting (GET /config: economy.tries, older servers: tries_limit /
## tries_window_hours) cached in user://tries.json; offline the project settings tinker/tries_limit and
## tinker/tries_window_hours are the fallback for start and wait. `now` is passed in (unix seconds) so
## the logic is testable without waiting hours.
##
## Kept for callers written for the old window model: limit (hearts to draw), left/use/add/refill/
## reset/seconds_to_refill/set_rules. refill() now means "a level was passed" (+bonus_per_pass).

const PATH := "user://tries.json"

var enabled: bool = true
var start: int = 3
var bonus_per_pass: int = 3
var max_pool: int = 30
var window_hours: float = 6.0
var free_test_runs: bool = false
var free_test_runs_per_level: int = 3
var pool: int = 3
var empty_since: int = 0  # unix seconds when the pool ran out, 0 = not empty
var free_used: Dictionary = {}  # level key -> free test runs used
var _path := PATH
var _remote_seen: Dictionary = {}
var follow_app := true  # tests turn this off so the running App's rules don't leak in

## Hearts to draw: the starting pool, or more after passes / purchases.
var limit: int:
	get:
		return maxi(start, pool)


static func load_or_new(path: String = PATH) -> Tries:
	var t := Tries.new()
	t._path = path
	t.start = int(ProjectSettings.get_setting("tinker/tries_limit", 3))
	t.window_hours = float(ProjectSettings.get_setting("tinker/tries_window_hours", 6.0))
	t.pool = t.start
	if FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary:
			t._load(d)
	return t


func _load(d: Dictionary) -> void:
	window_hours = float(d.get("window_hours", window_hours))
	if d.has("pool"):
		enabled = bool(d.get("enabled", enabled))
		start = int(d.get("start", start))
		bonus_per_pass = int(d.get("bonus_per_pass", bonus_per_pass))
		max_pool = int(d.get("max_pool", max_pool))
		free_test_runs = bool(d.get("free_test_runs", free_test_runs))
		free_test_runs_per_level = int(d.get("free_test_runs_per_level", free_test_runs_per_level))
		pool = int(d["pool"])
		empty_since = int(d.get("empty_since", 0))
		var f: Variant = d.get("free_used", {})
		free_used = f if f is Dictionary else {}
	else:
		# Save from the window model (0.3.x): limit - used tries left; an empty window keeps its timer.
		start = int(d.get("limit", start))
		pool = maxi(0, start - int(d.get("used", 0)))
		empty_since = int(d.get("window_start", 0)) if pool == 0 else 0


func save() -> void:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"enabled": enabled, "start": start, "bonus_per_pass": bonus_per_pass, "max_pool": max_pool,
			"window_hours": window_hours, "free_test_runs": free_test_runs, "free_test_runs_per_level": free_test_runs_per_level,
			"pool": pool, "empty_since": empty_since, "free_used": free_used}))


## Rules from an older server (tries_limit, tries_window_hours). Saved for the next offline launch.
## When the console raises the starting tries, every player is topped up to the new number at once
## (also a player who has used some, or is waiting for the refill): the admin's change reaches everyone.
## Lowering it never takes tries away.
func set_rules(p_limit: int, p_hours: float) -> void:
	var old_start := start
	start = maxi(1, p_limit)
	window_hours = maxf(0.01, p_hours)
	if start > old_start and pool < start:
		pool = start
		empty_since = 0
	save()


## Rules from the admin console (economy.tries). Unknown keys keep their current value.
func set_pool_rules(r: Variant) -> void:
	if not (r is Dictionary) or r.is_empty():
		return
	_remote_seen = r
	enabled = bool(r.get("enabled", enabled))
	set_rules(int(r.get("start", start)), float(r.get("wait_hours", window_hours)))
	bonus_per_pass = maxi(0, int(r.get("bonus_per_pass", bonus_per_pass)))
	max_pool = maxi(start, int(r.get("max_pool", max_pool)))
	free_test_runs = bool(r.get("free_test_runs", free_test_runs))
	free_test_runs_per_level = maxi(0, int(r.get("free_test_runs_per_level", free_test_runs_per_level)))
	if pool > max_pool:
		pool = max_pool
	save()


## Picks up economy.tries from the running app (App.economy), so the console's rules apply without
## another hook in app.gd. No-op in tests (no App) or when nothing changed.
func _sync() -> void:
	if not follow_app:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	var app := tree.root.get_node_or_null("App")
	if app == null or app.get("economy") == null:
		return
	var r: Variant = app.economy.cfg.get("tries", {})
	if r is Dictionary and not r.is_empty() and r != _remote_seen:
		set_pool_rules(r)


func _refresh(now: int) -> void:
	_sync()
	if pool <= 0 and empty_since > 0 and now >= empty_since + int(window_hours * 3600.0):
		pool = start
		empty_since = 0
		save()


func left(now: int) -> int:
	_refresh(now)
	if not enabled:
		return maxi(pool, start)
	return maxi(0, pool)


## Record one run (RUN pressed). Returns tries left.
func use(now: int) -> int:
	_refresh(now)
	if not enabled:
		return left(now)
	pool = maxi(0, pool - 1)
	if pool == 0 and empty_since == 0:
		empty_since = now
	save()
	return left(now)


## Seconds until the pool refills (0 when it isn't empty).
func seconds_to_refill(now: int) -> int:
	_refresh(now)
	if not enabled or pool > 0 or empty_since == 0:
		return 0
	return maxi(0, empty_since + int(window_hours * 3600.0) - now)


static func fmt_wait(secs: int) -> String:
	var h := secs / 3600
	var m := (secs % 3600) / 60
	var s := secs % 60
	return "%d:%02d:%02d" % [h, m, s] if h > 0 else "%d:%02d" % [m, s]


## Bought / earned tries (coins, a rewarded ad).
func add(n: int, now: int) -> void:
	_refresh(now)
	pool = mini(maxi(max_pool, start), pool + maxi(0, n))
	if pool > 0:
		empty_since = 0
	save()


## A level was passed (or skipped): +bonus_per_pass, up to max_pool, never below the starting pool.
func refill() -> void:
	_sync()
	pool = maxi(start, mini(max_pool, pool + bonus_per_pass))
	empty_since = 0
	save()


## Back to the starting pool (new install, tests).
func reset() -> void:
	pool = start
	empty_since = 0
	free_used = {}
	save()


## Free test runs (console switch, off by default): runs that don't use a try, per level.
func free_test_left(level_key: String) -> int:
	_sync()
	if not free_test_runs:
		return 0
	return maxi(0, free_test_runs_per_level - int(free_used.get(level_key, 0)))


## Spends one free test run. Returns false when none are left (the caller then uses a try).
func use_free_test(level_key: String) -> bool:
	if free_test_left(level_key) <= 0:
		return false
	free_used[level_key] = int(free_used.get(level_key, 0)) + 1
	save()
	return true
