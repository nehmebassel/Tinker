class_name Settings
extends RefCounted
## Settings — user://settings.json. Everything a player or tester may need to change lives here and is
## edited on the in-game Settings screen; nothing is hard-coded in scripts.
##   server_url   : backend base URL. Initial value: project setting tinker/server_url (editable in the
##                  Godot editor's Project Settings), then whatever the player types in Settings.
##   device_id    : random id created on first launch; the only identity the backend ever sees.
##   name         : optional display name for boards (24 chars max).
##   push_enabled : daily reminder notification on/off.
##   music_volume / sfx_volume : 0..1 sliders on the Settings screen (0 = off).
##   haptics      : short vibrations on pick / place / solve (phones; ignored elsewhere).
##   tutorial_done: the level-1 walkthrough has been completed (Settings can show it again).
##   screen_shake : the board shakes on big hits during a run (visual only).
##   reduced_motion: calmer effects for players who get dizzy: no shake, no camera push, soft flashes.
##   after_end_seconds: how long the pieces keep tumbling after a win or loss before the result panel
##                  (0 = show it at once). Presentation only: the result is decided before.
##   show_cast    : Pip, Krook and the crowd react to runs (Settings "Show Pip and Krook").

const PATH := "user://settings.json"

var server_url: String = ""
var device_id: String = ""
var name: String = ""
var push_enabled: bool = true
var music_volume: float = 0.6
var sfx_volume: float = 0.8
var haptics: bool = true
var tutorial_done: bool = false
var screen_shake: bool = true
var reduced_motion: bool = false
var after_end_seconds: float = 3.0
var show_cast: bool = true  # hero Pip, rival Krook and the crowd react during runs (visual only)
const AFTER_END_MAX := 6.0
var battery_saver: bool = true  # FramePacer idle rate + web canvas pixel cap (see apply_battery_saver)
var _path := PATH
var _saved_url := false  # true when the player saved a server URL in Settings
var default_url := ""     # project setting tinker/server_url: the built-in address of this build


static func load_or_new(path: String = PATH) -> Settings:
	var s := Settings.new()
	s._path = path
	s.default_url = str(ProjectSettings.get_setting("tinker/server_url", "")).strip_edges()
	s.server_url = s.default_url
	# Built-in addresses of older builds (project setting tinker/retired_server_urls). Builds before 0.4.0
	# wrote the built-in address into settings.json on first launch, so it looked typed and pinned the app
	# to a server that no longer runs; such a value is treated as "not typed".
	var retired: Array = []
	for u in ProjectSettings.get_setting("tinker/retired_server_urls", PackedStringArray()):
		retired.append(str(u).strip_edges().trim_suffix("/"))
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		var j := JSON.new()
		if f and j.parse(f.get_as_text()) == OK and j.data is Dictionary:
			var d: Dictionary = j.data
			var saved := str(d.get("server_url", "")).strip_edges()
			if saved != "" and saved.trim_suffix("/") != s.default_url.trim_suffix("/") and not retired.has(saved.trim_suffix("/")):
				s.server_url = saved
				s._saved_url = true
			s.device_id = str(d.get("device_id", ""))
			s.name = str(d.get("name", ""))
			s.push_enabled = bool(d.get("push_enabled", true))
			s.music_volume = clampf(float(d.get("music_volume", s.music_volume)), 0.0, 1.0)
			s.sfx_volume = clampf(float(d.get("sfx_volume", s.sfx_volume)), 0.0, 1.0)
			s.haptics = bool(d.get("haptics", true))
			s.tutorial_done = bool(d.get("tutorial_done", false))
			s.battery_saver = bool(d.get("battery_saver", true))
			s.screen_shake = bool(d.get("screen_shake", true))
			s.reduced_motion = bool(d.get("reduced_motion", false))
			s.show_cast = bool(d.get("show_cast", true))
			s.after_end_seconds = clampf(float(d.get("after_end_seconds", s.after_end_seconds)), 0.0, AFTER_END_MAX)
	# In the browser build the game is served by the backend itself (at the root), so the page's own origin
	# is the server: zero setup for testers. A value typed in Settings still wins.
	if OS.has_feature("web") and not s._saved_url:
		var origin := str(JavaScriptBridge.eval("window.location.origin", true))
		if origin.begins_with("http"):
			s.server_url = origin
	if s.device_id.length() < 16:
		s.device_id = _new_device_id()
		s.save()
	return s


## What the player typed in Settings. Empty, or the built-in address, means "use Tinker's server":
## the built-in address, or the one the admin console sends.
func set_typed_url(text: String) -> void:
	var t := text.strip_edges()
	if t == "" or t.trim_suffix("/") == default_url.trim_suffix("/"):
		server_url = default_url
		_saved_url = false
	else:
		server_url = t
		_saved_url = true


static func _new_device_id() -> String:
	# Not part of any simulation: randomness here is fine.
	var bytes := Crypto.new().generate_random_bytes(18)
	return Marshalls.raw_to_base64(bytes).replace("+", "-").replace("/", "_").replace("=", "")


func save() -> void:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f:
		# Only an address the player typed is stored, so a new build's built-in address and the console's take over.
		f.store_string(JSON.stringify({"server_url": server_url if _saved_url else "", "device_id": device_id, "name": name, "push_enabled": push_enabled,
			"music_volume": music_volume, "sfx_volume": sfx_volume,
			"haptics": haptics, "tutorial_done": tutorial_done, "battery_saver": battery_saver,
			"screen_shake": screen_shake, "reduced_motion": reduced_motion, "after_end_seconds": after_end_seconds, "show_cast": show_cast}, "  "))


## Battery saver: slower idle animation, and in the browser a canvas capped at 2x pixel density
## (an iPhone renders 3x = 2.25x more pixels for no visible gain). The cap is read by the page before
## the engine starts (head_include in export_presets.cfg), so it applies from the next launch.
func apply_battery_saver() -> void:
	FramePacer.saver = battery_saver
	if OS.has_feature("web"):
		JavaScriptBridge.eval("try{localStorage.setItem('tinker_full_res','%s')}catch(e){}" % ("0" if battery_saver else "1"), true)


func base_url() -> String:
	return server_url.strip_edges().trim_suffix("/")


## ISO country from the store/system locale ("en_US" -> "US"); never from location services.
static func country() -> String:
	var parts := OS.get_locale().split("_")
	if parts.size() >= 2 and parts[1].length() == 2:
		return parts[1].to_upper()
	return "ZZ"
