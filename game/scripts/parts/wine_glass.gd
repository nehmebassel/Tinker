extends StaticBody2D
## Wine glass (item 41, resonance) — rings at its own natural pitch (state.pitch, default 5).
## A tone box within reach playing exactly that pitch drives it: the wobble grows every tick
## until the glass shatters (SHATTER_TICKS). One step off barely moves it; any other note, or
## silence, lets the wobble die away. A shattered glass drops whatever stood on it.
## Goal: {"type":"state","key":"shattered","value":true}.

const SHATTER_TICKS := 60
const NEAR_LIMIT := 12  # one pitch step off: the wobble cannot grow past this

var def: Dictionary
var fill: Color = Color.WHITE
var pitch: int = 5
var wobble: int = 0
var shattered: bool = false
var growing: bool = false  # driven at exactly its pitch this tick
var running: bool = false
var _sim: Node
var _shapes: Array = []


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	pitch = clampi(int(PartFactory.state_of(self, "pitch", 5)), 1, 8)
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	_shapes.append(cs)
	queue_redraw()


func on_attach(sim: Node) -> void:
	_sim = sim


func set_running(p_running: bool) -> void:
	running = p_running
	wobble = 0
	growing = false
	queue_redraw()


func is_busy() -> bool:
	return running and not shattered and growing


func _physics_process(_delta: float) -> void:
	if not running or shattered or _sim == null:
		return
	var best := 99
	for p in _sim.parts:
		if p.has_method("sounding") and p.sounding() and p.global_position.distance_to(global_position) <= p.REACH_PX:
			best = mini(best, absi(int(p.pitch) - pitch))
	var before := wobble
	growing = best == 0
	if best == 0:
		wobble += 1
	elif best == 1:
		wobble = mini(wobble + 1, NEAR_LIMIT)
	else:
		wobble = maxi(0, wobble - 2)
	if wobble >= SHATTER_TICKS:
		shattered = true
		for cs in _shapes:
			cs.set_deferred("disabled", true)
	if wobble != before or shattered:
		queue_redraw()


func snapshot() -> String:
	return "%s pitch=%d wobble=%d shattered=%s" % [name, pitch, wobble, shattered]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	var h := float(def["shape"]["h"])
	if shattered:
		for i in 7:
			var x := -24.0 + i * 8.0
			var y := h / 2.0 - 4.0 - (i % 3) * 3.0
			var tri := PackedVector2Array([Vector2(x, y), Vector2(x + 6, y - 5 - (i % 2) * 4), Vector2(x + 8, y + 2)])
			draw_colored_polygon(tri, Color(fill, 0.8))
			draw_polyline(tri + PackedVector2Array([tri[0]]), Art.INK, 1.5)
		return
	var shake := sin(wobble * 1.7) * minf(wobble, 30) * 0.12
	var top := -h / 2.0
	var bowl := PackedVector2Array([Vector2(-18 - shake, top), Vector2(18 + shake, top), Vector2(14, top + 26), Vector2(4, top + 34),
		Vector2(-4, top + 34), Vector2(-14, top + 26)])
	Art.shadow_poly(self, bowl)
	draw_colored_polygon(bowl, Color(fill, 0.55))
	draw_polyline(bowl + PackedVector2Array([bowl[0]]), Art.INK, Art.OUTLINE_W)
	draw_line(Vector2(0, top + 34), Vector2(0, h / 2.0 - 4), Art.INK, 5.0)
	draw_line(Vector2(0, top + 34), Vector2(0, h / 2.0 - 4), Color(fill, 0.9), 2.0)
	Art.rect(self, Rect2(-14, h / 2.0 - 6, 28, 6), Color(fill, 0.9), false, 2.5)
	draw_line(Vector2(-10, top + 6), Vector2(-7, top + 20), Color(1, 1, 1, 0.8), 2.0)
	# Natural pitch marks on the stem.
	for i in pitch:
		draw_line(Vector2(3, h / 2.0 - 12 - i * 3), Vector2(7, h / 2.0 - 12 - i * 3), Color(Art.INK, 0.5), 1.5)
	if wobble > 0:
		draw_arc(Vector2(0, top + 12), 26.0 + wobble * 0.2, -PI * 0.9, -PI * 0.1, 10, Color("ffcf3a", minf(wobble / 30.0, 1.0)), 2.0)
