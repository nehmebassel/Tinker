extends StaticBody2D
## Battery (item 21) — the source of a circuit. Terminal a (left, -) and b (right, +).

var def: Dictionary
var fill: Color = Color.WHITE
var wired: bool = false


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_wired(w: bool) -> void:
	wired = w


func set_running(_r: bool) -> void:
	pass


func snapshot() -> String:
	return "%s wired=%s" % [name, wired]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	Art.rect(self, Rect2(-22, -12, 40, 24), fill)
	Art.rect(self, Rect2(-22, -12, 14, 24), Color("3a3a5a"), false)
	Art.rect(self, Rect2(18, -6, 6, 12), Color("8d8aa8"), false, 3.0)
	var f := ThemeDB.fallback_font
	draw_string(f, Vector2(-19, 6), "-", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	draw_string(f, Vector2(4, 6), "+", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Art.INK)
