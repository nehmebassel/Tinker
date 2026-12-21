class_name Audio
extends Node
## Audio — music and sound effects for every screen. A child of App (App.audio).
##
##   Buses: "Music" and "SFX" are declared in res://default_bus_layout.tres. They MUST exist at startup:
##          the web build plays sounds as Web Audio samples routed through a bus graph built at boot,
##          and buses added at run time are never connected to the output (the web build was silent).
##          _make_bus() below only covers a missing layout file. Volumes from Settings (music_volume / sfx_volume, 0..1),
##          changed on the Settings screen — nothing hard-coded.
##   Music: three loops (menu / build / run), crossfaded. play_music("build").
##   SFX:   sfx("place"), one-shots from a small player pool, plus named loops (fan, motor) that the
##          SoundWatcher switches on and off while a machine runs.
##   Every button in the game taps (node_added hook), unless it carries meta "no_tap".
##
## Audio never touches the simulation: it is fed by observers, so replays stay bit-identical.
## Assets: res://assets/audio — music, effects and voices by ElevenLabs (see docs/SOUND_SLOTS.md).

const DIR := "res://assets/audio/"
const MUSIC := {"menu": "music_menu.ogg", "map": "music_map.ogg", "build": "music_build.ogg", "run": "music_run.ogg"}
const SFX := ["ui_tap", "pick", "place", "rotate", "play", "rewind", "impact_wood", "impact_metal",
	"spring", "pop", "switch", "candle", "mouse", "cat", "goal", "fail", "basket", "pulley", "deny"]
const LOOPS := {"fan": "fan_loop", "motor": "motor_loop"}
## Slots made in code by Synth (original sounds) until a recorded file with the same name ships in
## res://assets/audio (<slot>.ogg or <slot>.wav). The list of files to make, and what each should sound
## like, is docs/SOUND_SLOTS.md. A slot ending in "_loop" is a loop (set_loop with the part before it).
const SLOTS := ["whoosh", "whoosh_big", "clang", "clang_small", "thud", "bounce", "roll_loop", "splash",
	"sizzle", "fizz", "zap", "magnet_hum_loop", "cannon", "gear_click", "glass_ring", "glass_shatter",
	"laser_hum_loop", "pendulum_tick", "pressure_hiss", "cork_pop", "chain_hit", "combo_1", "combo_2",
	"combo_3", "star_1", "star_2", "star_3", "near_miss", "crowd_cheer", "crowd_boo", "crowd_gasp",
	"crowd_ooh", "crowd_murmur_loop", "crowd_clap", "hero_cheer", "hero_hmm", "villain_laugh",
	"villain_grumble", "result_win", "result_lose", "panel_in", "toast"]
const POOL := 10
const FADE_S := 0.8
const MUSIC_DB := -6.0  # music sits under the effects at equal slider positions

var _streams: Dictionary = {}
var _music: Array[AudioStreamPlayer] = []
var _music_now := ""
var _music_cur := 0
var _pool: Array[AudioStreamPlayer] = []
var _next := 0
var _loops: Dictionary = {}  # name -> AudioStreamPlayer
var _tween: Tween
var history: PackedStringArray = []  # every effect played, newest last (tests read it; capped)


func _ready() -> void:
	name = "Audio"
	process_mode = Node.PROCESS_MODE_ALWAYS
	_make_bus("Music")
	_make_bus("SFX")
	for k in MUSIC:
		var s: AudioStream = load(DIR + MUSIC[k])
		if s is AudioStreamOggVorbis:
			s.loop = true
		_streams["m_" + k] = s
	for k in SFX:
		_streams[k] = load(DIR + k + ".ogg")
	_load_slots()
	for k in LOOPS:
		var s: AudioStream = load(DIR + LOOPS[k] + ".ogg")
		if s is AudioStreamOggVorbis:
			s.loop = true
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		p.stream = s
		p.volume_db = -8.0
		add_child(p)
		_loops[k] = p
	for i in 2:
		var m := AudioStreamPlayer.new()
		m.bus = "Music"
		m.volume_db = -80.0
		# Web: music streams instead of playing as a "sample". A sample is the whole track decoded
		# into memory (about 40 MB for each two-minute track, ~180 MB for the four), which an iPhone's
		# browser cannot afford: suspected cause of the game freezing mid-session (Bassel 2026-12-21,
		# level 8). Short effects stay samples (instant start, tiny).
		if OS.has_feature("web"):
			m.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
		add_child(m)
		_music.append(m)
	for i in POOL:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_pool.append(p)
	apply_volumes()
	get_tree().node_added.connect(_on_node_added)
	_watch_web_visibility()


## Bug (Bassel 2026-11-05): music kept playing with the app closed. The app mutes the Master bus
## while it is in the background (Android/iOS app: PAUSED/RESUMED). The web build cannot rely on
## this (iOS stops running the page's code when it is hidden), so the page itself suspends Web Audio
## on visibilitychange/pagehide (export_presets.cfg head_include, checked by tools/web_audio_check.js).
##
## Bug again (Bassel 2026-12-21, iPhone home-screen app): sound stayed on after leaving the app. The page
## guard now also zeroes a gain in front of the speakers, and the game mutes Master itself when the page
## says it is hidden (_web_visibility), so either side alone silences it.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		set_backgrounded(true)
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		set_backgrounded(false)
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT and OS.has_feature("web"):
		_web_visibility()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN and OS.has_feature("web"):
		_web_visibility()


var _vis_cb: JavaScriptObject  # kept alive: the page calls it on every visibility change


func _watch_web_visibility() -> void:
	if not OS.has_feature("web"):
		return
	_vis_cb = JavaScriptBridge.create_callback(func(_args: Array) -> void: _web_visibility())
	var doc := JavaScriptBridge.get_interface("document")
	var win := JavaScriptBridge.get_interface("window")
	if doc:
		doc.addEventListener("visibilitychange", _vis_cb)
	if win:
		win.addEventListener("pagehide", _vis_cb)
		win.addEventListener("pageshow", _vis_cb)


func _web_visibility() -> void:
	var hidden := str(JavaScriptBridge.eval("(document.hidden || document.visibilityState === 'hidden' || window.__tinkerHidden === true) ? '1' : '0'", true)) == "1"
	set_backgrounded(hidden)


func set_backgrounded(on: bool) -> void:
	AudioServer.set_bus_mute(0, on)  # Master; the Settings sliders use Music / SFX, never Master


func _make_bus(bus: String) -> void:
	if AudioServer.get_bus_index(bus) >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, bus)
	AudioServer.set_bus_send(i, "Master")


## Slider value 0..1 -> bus volume. 0 mutes the bus.
func apply_volumes() -> void:
	var s: Settings = get_parent().settings  # App (parent); no global identifier in headless scripts
	_set_bus("Music", s.music_volume)
	_set_bus("SFX", s.sfx_volume)


func _set_bus(bus: String, v: float) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i < 0:
		return
	AudioServer.set_bus_mute(i, v <= 0.001)
	AudioServer.set_bus_volume_db(i, linear_to_db(clampf(v, 0.001, 1.0)))


# ------------------------------------------------------------------ slots (recorded file or Synth)

var _slot_thread_task := -1
var _synth_done: Dictionary = {}  # slot -> AudioStreamWAV, filled by the worker thread
var _synth_mutex := Mutex.new()


## A recorded file wins; every other slot is synthesised on a worker thread (no startup hitch).
func _load_slots() -> void:
	var todo: Array[String] = []
	for k in SLOTS:
		var f := _recorded(k)
		if f != null:
			_add_slot(k, f)
		else:
			todo.append(k)
	if todo.is_empty():
		return
	if OS.has_feature("web") and not OS.has_feature("threads"):
		for k in todo:  # no threads in this web build: make them now (well under a second)
			_add_slot(k, Synth.make(k))
		return
	_slot_thread_task = WorkerThreadPool.add_task(func() -> void:
		for k in todo:
			var w := Synth.make(k)
			_synth_mutex.lock()
			_synth_done[k] = w
			_synth_mutex.unlock())


static func _recorded(k: String) -> AudioStream:
	for ext in [".ogg", ".wav"]:
		if ResourceLoader.exists(DIR + k + ext):
			var s: AudioStream = load(DIR + k + ext)
			if s is AudioStreamOggVorbis and k.ends_with("_loop"):
				s.loop = true
			return s
	return null


func _add_slot(k: String, s: AudioStream) -> void:
	if s == null:
		return
	if k.ends_with("_loop"):
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		p.stream = s
		p.volume_db = -10.0
		add_child(p)
		_loops[k.trim_suffix("_loop")] = p
	else:
		_streams[k] = s


func _process(_delta: float) -> void:
	if _synth_done.is_empty():
		return
	_synth_mutex.lock()
	var got := _synth_done.duplicate()
	_synth_done.clear()
	_synth_mutex.unlock()
	for k in got:
		_add_slot(k, got[k])


## Tests: wait until every slot has a stream.
func slots_ready() -> bool:
	for k in SLOTS:
		if not _streams.has(k) and not _loops.has(k.trim_suffix("_loop")):
			return false
	return true


func _exit_tree() -> void:
	if _slot_thread_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_slot_thread_task)


# ------------------------------------------------------------------ music

## Optional tracks (docs/SOUND_SLOTS.md): "boss" and "world_N" play when their file ships, else the
## closest base track does ("boss" -> run, "world_N" -> build).
func play_music(track: String) -> void:
	if not _streams.has("m_" + track):
		var f := "music_%s.ogg" % track
		if ResourceLoader.exists(DIR + f):
			var st: AudioStream = load(DIR + f)
			if st is AudioStreamOggVorbis:
				st.loop = true
			_streams["m_" + track] = st
		elif track == "boss":
			track = "run"
		elif track.begins_with("world_"):
			track = "build"
	if track == _music_now or not _streams.has("m_" + track):
		return
	_music_now = track
	var old := _music[_music_cur]
	_music_cur = 1 - _music_cur
	var new := _music[_music_cur]
	new.stream = _streams["m_" + track]
	new.volume_db = -40.0
	new.play()
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(new, "volume_db", MUSIC_DB, FADE_S)
	_tween.tween_property(old, "volume_db", -60.0, FADE_S)
	_tween.chain().tween_callback(old.stop)


func current_music() -> String:
	return _music_now


# ------------------------------------------------------------------ effects

## One-shot. `gain_db` for quieter/louder variants, `pitch` for variety (impacts vary per part).
func sfx(sound: String, gain_db: float = 0.0, pitch: float = 1.0) -> void:
	var s: AudioStream = _streams.get(sound)
	if s == null:
		return
	history.append(sound)
	if history.size() > 200:
		history.remove_at(0)
	var p := _pool[_next]
	_next = (_next + 1) % POOL
	p.stream = s
	p.volume_db = gain_db
	p.pitch_scale = pitch
	p.play()


## Short vibration for touch feedback (phones and phone browsers; iOS Safari has no vibration API).
## Off when the player turned Vibration off in Settings.
func buzz(ms: int) -> void:
	if not get_parent().settings.haptics:
		return
	if OS.has_feature("mobile") or OS.has_feature("web"):
		Input.vibrate_handheld(ms)


func set_loop(loop: String, on: bool, gain_db: float = NAN) -> void:
	var p: AudioStreamPlayer = _loops.get(loop)
	if p == null:
		return
	if not is_nan(gain_db):
		p.volume_db = gain_db
	if on and not p.playing:
		p.play()
	elif not on and p.playing:
		p.stop()


func stop_loops() -> void:
	for k in _loops:
		_loops[k].stop()


func _on_node_added(n: Node) -> void:
	if n is BaseButton:
		n.pressed.connect(func() -> void:
			if not n.get_meta("no_tap", false):
				sfx("ui_tap", -4.0))

