class_name Synth
extends RefCounted
## Synth — original sound effects made in code, so the game has a full, varied soundscape before any
## recorded or generated files exist. Every slot in Audio.SLOTS has a recipe here. When a file named
## res://assets/audio/<slot>.ogg ships (ElevenLabs list in docs/SOUND_SLOTS.md, generated only with
## Bassel's yes), Audio plays the file instead and this recipe is never run.
##
## Nothing here touches the simulation. The random generator is seeded per sound only so each sound is
## the same on every launch (not for replays: audio is an observer).
##
## Output: 16-bit mono AudioStreamWAV at RATE Hz. Recipes are short loops over samples; the longest
## (crowd) is ~2.4 s. Audio builds them on a worker thread at startup, so the first frame never waits.

const RATE := 22050


static func make(slot: String) -> AudioStreamWAV:
	var buf: PackedFloat32Array
	var loop := false
	match slot:
		"whoosh": buf = _whoosh(0.45, 900.0, 3200.0)
		"whoosh_big": buf = _whoosh(0.8, 400.0, 2400.0)
		"clang": buf = _metal(0.9, [523.0, 1187.0, 1873.0, 2741.0], 3.5)
		"clang_small": buf = _metal(0.4, [880.0, 2017.0, 3311.0], 8.0)
		"thud": buf = _thud(0.35, 70.0)
		"bounce": buf = _boing(0.35, 260.0, 520.0)
		"roll_loop": buf = _roll(1.2); loop = true
		"splash": buf = _splash(0.9)
		"sizzle": buf = _noise_env(0.8, 5200.0, 0.6, 0.02, 0.5)
		"fizz": buf = _fizz(1.2)
		"zap": buf = _zap(0.35)
		"magnet_hum_loop": buf = _hum(1.0, 110.0); loop = true
		"cannon": buf = _cannon(1.1)
		"gear_click": buf = _click(0.06, 2400.0)
		"glass_ring": buf = _metal(1.4, [1318.0, 2637.0, 3951.0], 2.0)
		"glass_shatter": buf = _shatter(1.0)
		"laser_hum_loop": buf = _hum(1.0, 440.0, 0.25); loop = true
		"pendulum_tick": buf = _click(0.08, 1200.0)
		"pressure_hiss": buf = _noise_env(0.7, 3800.0, 0.35, 0.05, 0.3)
		"cork_pop": buf = _cork(0.3)
		"chain_hit": buf = _metal(0.3, [660.0, 1480.0], 12.0)
		"combo_1": buf = _sting([523.25, 659.25], 0.18)
		"combo_2": buf = _sting([587.33, 739.99, 880.0], 0.2)
		"combo_3": buf = _sting([659.25, 830.61, 987.77, 1318.5], 0.24)
		"star_1": buf = _chime(1046.5, 0.6)
		"star_2": buf = _chime(1318.5, 0.6)
		"star_3": buf = _chime(1568.0, 0.9)
		"near_miss": buf = _sting([392.0, 369.99], 0.22)
		"crowd_cheer": buf = _crowd(2.4, 1.0, 1.0)
		"crowd_boo": buf = _crowd(2.0, 0.55, -1.0)
		"crowd_gasp": buf = _crowd(0.9, 0.9, 0.5)
		"crowd_ooh": buf = _crowd(1.4, 0.7, 0.0)
		"crowd_murmur_loop": buf = _crowd(2.4, 0.25, 0.0, true); loop = true
		"crowd_clap": buf = _claps(2.0)
		"hero_cheer": buf = _babble(0.9, 330.0, 1.25, 11)
		"hero_hmm": buf = _babble(0.6, 280.0, 0.9, 12)
		"villain_laugh": buf = _laugh(1.4, 150.0)
		"villain_grumble": buf = _babble(0.8, 120.0, 0.8, 13)
		"result_win": buf = _sting([523.25, 659.25, 783.99, 1046.5], 0.5)
		"result_lose": buf = _sting([392.0, 349.23, 311.13, 261.63], 0.55)
		"panel_in": buf = _whoosh(0.25, 1600.0, 4200.0)
		"toast": buf = _chime(1760.0, 0.18)
		_: return null
	return _wav(buf, loop)


# ------------------------------------------------------------------ building blocks

static func _wav(buf: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var peak := 0.0001
	for s in buf:
		peak = maxf(peak, absf(s))
	var g := 0.85 / peak
	var bytes := PackedByteArray()
	bytes.resize(buf.size() * 2)
	for i in buf.size():
		bytes.encode_s16(i * 2, int(clampf(buf[i] * g, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = buf.size()
	return w


static func _n(secs: float) -> int:
	return int(secs * RATE)


static func _rng(seed_text: String) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(seed_text)
	return r


## One-pole low-pass in place (cutoff in Hz).
static func _lp(buf: PackedFloat32Array, cutoff: float) -> void:
	var a := 1.0 - exp(-TAU * cutoff / RATE)
	var y := 0.0
	for i in buf.size():
		y += a * (buf[i] - y)
		buf[i] = y


## Simple band-pass (2-pole resonator), returns a new buffer.
static func _bp(buf: PackedFloat32Array, f: float, q: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(buf.size())
	var w := TAU * f / RATE
	var r := 1.0 - w / maxf(q, 0.5)
	r = clampf(r, 0.5, 0.9995)
	var c := 2.0 * r * cos(w)
	var y1 := 0.0
	var y2 := 0.0
	for i in buf.size():
		var y := (1.0 - r) * buf[i] + c * y1 - r * r * y2
		y2 = y1
		y1 = y
		out[i] = y
	return out


static func _noise(n: int, r: RandomNumberGenerator) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		b[i] = r.randf_range(-1.0, 1.0)
	return b


static func _env(i: int, n: int, attack: float, release_pow: float = 1.0) -> float:
	var t := float(i) / RATE
	var a := minf(1.0, t / maxf(attack, 0.0005))
	var d := pow(1.0 - float(i) / n, release_pow)
	return a * d


# ------------------------------------------------------------------ recipes

static func _whoosh(secs: float, f0: float, f1: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("whoosh%f" % secs)
	var src := _noise(n, r)
	var out := PackedFloat32Array()
	out.resize(n)
	# Sweeping band-pass, done in blocks so the filter moves.
	var block := 256
	var i := 0
	while i < n:
		var k := float(i) / n
		var f := lerpf(f0, f1, sin(k * PI * 0.5))
		var seg := src.slice(i, mini(i + block, n))
		var y := _bp(seg, f, 2.5)
		for j in y.size():
			var t := float(i + j) / n
			out[i + j] = y[j] * sin(t * PI) * 3.0
		i += block
	return out


static func _metal(secs: float, partials: Array, decay: float) -> PackedFloat32Array:
	var n := _n(secs)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var s := 0.0
		for k in partials.size():
			var f: float = partials[k]
			s += sin(TAU * f * t) * exp(-t * decay * (1.0 + k * 0.6)) / (1.0 + k * 0.5)
		out[i] = s * minf(1.0, t / 0.001)
	return out


static func _thud(secs: float, f: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("thud")
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var pitch := f * (1.0 + 1.5 * exp(-t * 30.0))
		out[i] = sin(TAU * pitch * t) * exp(-t * 14.0) + r.randf_range(-0.3, 0.3) * exp(-t * 60.0)
	return out


static func _boing(secs: float, f0: float, f1: float) -> PackedFloat32Array:
	var n := _n(secs)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := f0 + (f1 - f0) * exp(-t * 18.0) + 30.0 * sin(TAU * 18.0 * t) * exp(-t * 6.0)
		ph += TAU * f / RATE
		out[i] = sin(ph) * exp(-t * 9.0)
	return out


static func _roll(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("roll")
	var out := _noise(n, r)
	_lp(out, 380.0)
	for i in n:
		var t := float(i) / RATE
		out[i] *= 0.7 + 0.3 * sin(TAU * 7.0 * t)
	return out


static func _splash(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("splash")
	var out := _noise(n, r)
	var hi := _bp(out, 2200.0, 1.2)
	_lp(out, 900.0)
	for i in n:
		var t := float(i) / RATE
		var bubbles := sin(TAU * (600.0 + 400.0 * sin(t * 37.0)) * t) * 0.15 * exp(-t * 4.0)
		out[i] = (out[i] * 1.5 + hi[i]) * _env(i, n, 0.004, 2.0) + bubbles
	return out


static func _noise_env(secs: float, f: float, q: float, attack: float, rel: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("ne%f" % f)
	var out := _bp(_noise(n, r), f, q)
	for i in n:
		out[i] *= _env(i, n, attack, rel + 0.5)
	return out


static func _fizz(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("fizz")
	var out := PackedFloat32Array()
	out.resize(n)
	var base := _bp(_noise(n, r), 6000.0, 0.8)
	for i in n:
		out[i] = base[i] * 0.4 * _env(i, n, 0.05, 0.6)
	# Little pops.
	for k in 70:
		var at := r.randi_range(0, n - 400)
		var f := r.randf_range(1800.0, 5200.0)
		for j in 300:
			var t := float(j) / RATE
			out[at + j] += sin(TAU * f * t) * exp(-t * 300.0) * 0.6
	return out


static func _zap(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("zap")
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := 1400.0 * exp(-t * 6.0) + 120.0
		ph += TAU * f / RATE
		var saw := fmod(ph / TAU, 1.0) * 2.0 - 1.0
		out[i] = (saw * 0.6 + r.randf_range(-0.4, 0.4)) * _env(i, n, 0.001, 1.5)
	return out


static func _hum(secs: float, f: float, buzz: float = 0.6) -> PackedFloat32Array:
	var n := _n(secs)
	var out := PackedFloat32Array()
	out.resize(n)
	# Whole number of cycles so the loop is seamless.
	var cycles := roundf(f * secs)
	var ff := cycles / secs
	for i in n:
		var t := float(i) / RATE
		out[i] = sin(TAU * ff * t) + buzz * 0.3 * sin(TAU * ff * 2.0 * t) + buzz * 0.15 * sin(TAU * ff * 3.0 * t)
	return out


static func _cannon(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("cannon")
	var low := _noise(n, r)
	_lp(low, 240.0)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		out[i] = low[i] * 4.0 * exp(-t * 3.5) + sin(TAU * 48.0 * t) * exp(-t * 6.0) * 1.2 + r.randf_range(-1, 1) * exp(-t * 40.0) * 0.8
	return out


static func _click(secs: float, f: float) -> PackedFloat32Array:
	var n := _n(secs)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		out[i] = sin(TAU * f * t) * exp(-t * 120.0) + sin(TAU * f * 1.7 * t) * exp(-t * 200.0) * 0.5
	return out


static func _shatter(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("shatter")
	var out := _bp(_noise(n, r), 4500.0, 1.0)
	for i in n:
		out[i] *= _env(i, n, 0.001, 3.0) * 1.5
	for k in 40:
		var at := r.randi_range(0, n / 2)
		var f := r.randf_range(2500.0, 7000.0)
		for j in 1500:
			if at + j >= n:
				break
			var t := float(j) / RATE
			out[at + j] += sin(TAU * f * t) * exp(-t * 40.0) * 0.4
	return out


static func _cork(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := 900.0 - 600.0 * minf(1.0, t * 8.0)
		ph += TAU * f / RATE
		out[i] = sin(ph) * exp(-t * 18.0) + (1.0 if i < 30 else 0.0)
	return out


static func _sting(notes: Array, secs: float) -> PackedFloat32Array:
	var n := _n(secs + 0.25)
	var out := PackedFloat32Array()
	out.resize(n)
	var step := secs / notes.size()
	for k in notes.size():
		var f: float = notes[k]
		var start := _n(step * k)
		for i in range(start, n):
			var t := float(i - start) / RATE
			var e := minf(1.0, t / 0.005) * exp(-t * 5.0)
			out[i] += (sin(TAU * f * t) + 0.35 * sin(TAU * f * 2.0 * t) + 0.12 * sin(TAU * f * 3.0 * t)) * e
	return out


static func _chime(f: float, secs: float) -> PackedFloat32Array:
	return _metal(secs, [f, f * 2.76, f * 5.4], 4.0)


## Crowd: many voices = band-passed noise with a slow random swell, plus formant "ahh/ooh" bands.
## mood > 0 rises (cheer), < 0 falls (boo), 0 holds. A seamless loop when `loop`.
static func _crowd(secs: float, loud: float, mood: float, loop: bool = false) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("crowd%f%f" % [loud, mood])
	var src := _noise(n, r)
	var vowel1 := _bp(src, 700.0 if mood >= 0 else 450.0, 3.0)
	var vowel2 := _bp(src, 1200.0 if mood >= 0 else 800.0, 4.0)
	var hiss := _bp(src, 3000.0, 1.0)
	var out := PackedFloat32Array()
	out.resize(n)
	var sw_a := r.randf_range(0.0, TAU)
	for i in n:
		var t := float(i) / RATE
		var k := float(i) / n
		var shape: float
		if loop:
			shape = 0.8 + 0.2 * sin(TAU * 2.0 * k + sw_a)
		elif mood > 0.0:
			shape = sin(minf(1.0, k * 3.0) * PI * 0.5) * (1.0 - pow(k, 3.0))
		elif mood < 0.0:
			shape = minf(1.0, k * 4.0) * (1.0 - k)
		else:
			shape = sin(k * PI)
		var swell := 0.75 + 0.25 * sin(TAU * 3.1 * t + sw_a) * sin(TAU * 0.7 * t)
		out[i] = (vowel1[i] * 1.2 + vowel2[i] * 0.8 + hiss[i] * 0.25) * shape * swell * loud
	if mood > 0.0:  # cheer: a few whistles on top
		for w in 3:
			var at := r.randi_range(_n(0.2), _n(secs * 0.5))
			var f0 := r.randf_range(1800.0, 2600.0)
			for j in _n(0.5):
				if at + j >= n:
					break
				var t := float(j) / RATE
				out[at + j] += sin(TAU * (f0 + 600.0 * sin(t * 5.0)) * t) * 0.12 * sin(PI * t / 0.5)
	return out


static func _claps(secs: float) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("claps")
	var out := PackedFloat32Array()
	out.resize(n)
	for c in 90:
		var at := r.randi_range(0, n - 800)
		var f := r.randf_range(900.0, 2400.0)
		var amp := r.randf_range(0.3, 1.0) * (1.0 - float(at) / n)
		var burst := _bp(_noise(700, r), f, 1.2)
		for j in burst.size():
			var t := float(j) / RATE
			out[at + j] += burst[j] * exp(-t * 90.0) * amp
	return out


## Wordless character voice: short pitched syllables (an original "toon babble", not speech).
static func _babble(secs: float, f: float, rise: float, seed_n: int) -> PackedFloat32Array:
	var n := _n(secs)
	var r := _rng("babble%d" % seed_n)
	var out := PackedFloat32Array()
	out.resize(n)
	var syl := r.randi_range(4, 7)
	var len_s := secs / syl
	var ph := 0.0
	for s in syl:
		var start := _n(len_s * s)
		var stop := mini(n, _n(len_s * (s + 0.85)))
		var pf := f * r.randf_range(0.85, 1.2) * lerpf(1.0, rise, float(s) / syl)
		var formant := r.randf_range(600.0, 1400.0)
		for i in range(start, stop):
			var t := float(i - start) / RATE
			var tl := float(stop - start) / RATE
			ph += TAU * pf / RATE
			var src := fmod(ph / TAU, 1.0) * 2.0 - 1.0
			var e := sin(PI * t / tl)
			out[i] = (src * 0.4 + sin(ph) * 0.6 + sin(ph * formant / pf) * 0.2) * e
	_lp(out, 2600.0)
	return out


static func _laugh(secs: float, f: float) -> PackedFloat32Array:
	var n := _n(secs)
	var out := PackedFloat32Array()
	out.resize(n)
	var beats := 7
	var ph := 0.0
	for b in beats:
		var start := _n(secs * b / beats)
		var stop := mini(n, start + _n(secs / beats * 0.7))
		var pf := f * (1.25 - 0.05 * b)
		for i in range(start, stop):
			var t := float(i - start) / RATE
			var tl := float(stop - start) / RATE
			ph += TAU * pf / RATE
			var saw := fmod(ph / TAU, 1.0) * 2.0 - 1.0
			out[i] = (saw * 0.6 + sin(ph * 3.0) * 0.3) * sin(PI * t / tl)
	_lp(out, 1800.0)
	return out
