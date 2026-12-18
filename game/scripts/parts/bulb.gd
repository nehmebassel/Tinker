extends StaticBody2D
## Light bulb (item 21) — a load. `lit` while current flows (goal: state lit true).

var def: Dictionary
var fill: Color = Color.WHITE
var wired: bool = false
var lit: bool = false
var current: int = 0
var lit_ticks: int = 0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_wired(w: bool) -> void:
	wired = w


func set_power(on: bool, c: int) -> void:
	if on != lit or c != current:
		lit = on
		current = c
		queue_redraw()
	if on:
		lit_ticks += 1


func set_running(r: bool) -> void:
	if not r:
		lit = false
		current = 0
		lit_ticks = 0
		queue_redraw()


func snapshot() -> String:
	return "%s lit=%s i=%d n=%d" % [name, lit, current, lit_ticks]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	if lit:
		for k in 3:
			draw_circle(Vector2(0, -6), 26.0 + k * 10.0 * current, Color(1.0, 0.92, 0.5, 0.18))
	Art.circle(self, Vector2(0, -6), 16.0, Color("ffe066") if lit else fill)
	draw_line(Vector2(-5, -4), Vector2(0, -12), Color(Art.INK, 0.6), 2.0)
	draw_line(Vector2(0, -12), Vector2(5, -4), Color(Art.INK, 0.6), 2.0)
	Art.rect(self, Rect2(-10, 8, 20, 10), Color("8d8aa8"), false, 3.0)
	draw_line(Vector2(-24, 0), Vector2(-10, 12), Art.INK, 3.0)
	draw_line(Vector2(24, 0), Vector2(10, 12), Art.INK, 3.0)
