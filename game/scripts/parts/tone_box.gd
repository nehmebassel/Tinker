extends StaticBody2D
## Tone box (item 41, sound) — plays one steady note. The dial sets the pitch: turn the part
## (rot % 8 + 1 = pitch 1..8, low to high); it does not matter which way it faces. Toggleable
## by a switch, or powered by a circuit. Sound reaches REACH_PX all around (see wine_glass.gd).

const REACH_PX := 384.0

var def: Dictionary
var fill: Color = Color.WHITE
var pitch: int = 1
var on: bool = true
var wired: bool = false
var running: bool = false
var _t: int = 0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	pitch = int(PartFactory.state_of(self, "pitch", int(get_meta("rot", 0)) % 8 + 1))
	on = bool(PartFactory.state_of(self, "on", true))
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func on_attach(_sim: Node) -> void:
	rotation = 0.0  # the dial, not the box, turns
	queue_redraw()


func sounding() -> bool:
	return running and on


func set_wired(w: bool) -> void:
	wired = w
	if w and on:
		toggle()


func set_power(p_on: bool, _c: int) -> void:
	if p_on != on:
		toggle()


func toggle() -> void:
	on = not on
	queue_redraw()


func set_running(p_running: bool) -> void:
	running = p_running
	_t = 0
	queue_redraw()


func _physics_process(_delta: float) -> void:
	if sounding():
		_t += 1
		if _t % 3 == 0:
			queue_redraw()


func snapshot() -> String:
	return "%s pitch=%d on=%s" % [name, pitch, on]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	Art.rect(self, Rect2(-24, -24, 48, 48), fill)
	Art.circle(self, Vector2(0, 2), 14.0, Color("3b3f55"), false)
	draw_circle(Vector2(0, 2), 6.0, Color("8d8aa8"))
	# Pitch dial: one lit pip per step.
	for i in 8:
		var c := Color("ffcf3a") if i < pitch else Color(Art.INK, 0.25)
		draw_circle(Vector2(-17 + i * 4.9, -17), 1.8, c)
	if sounding():
		var sp := 6.0 + pitch * 1.5
		for k in 3:
			var r := 24.0 + fmod(_t * sp * 0.5 + k * 22.0, 66.0)
			draw_arc(Vector2(0, 2), r, -0.7, 0.7, 12, Color(Art.INK, 0.45 * (1.0 - (r - 24.0) / 66.0)), 2.5)
			draw_arc(Vector2(0, 2), r, PI - 0.7, PI + 0.7, 12, Color(Art.INK, 0.45 * (1.0 - (r - 24.0) / 66.0)), 2.5)
