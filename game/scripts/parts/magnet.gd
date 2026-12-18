extends StaticBody2D
## Magnet / electromagnet (item 39). Facing (rotation) is the magnet's axis, its N pole on the
## right side. A permanent magnet is always on; an electromagnet only while its circuit powers it,
## with strength = turns x current (state.turns 1..3). Forces: see Magnetism.

var def: Dictionary
var fill: Color = Color.WHITE
var electro: bool = false
var base_strength: float = 1.0
var reach: float = 360.0
var turns: int = 2
var wired: bool = false
var powered: bool = false
var current: int = 0
var running: bool = false
var _sim: Node = null


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	electro = bool(def.get("electro", false))
	base_strength = float(def.get("strength", 1.0))
	reach = float(def.get("reach", 360.0))
	turns = clampi(int(PartFactory.state_of(self, "turns", 2)), 1, 3)
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func on_attach(sim: Node) -> void:
	_sim = sim


func set_wired(w: bool) -> void:
	wired = w


func set_power(on: bool, c: int) -> void:
	if on != powered or c != current:
		powered = on
		current = c if on else 0
		queue_redraw()


func set_running(r: bool) -> void:
	running = r


func strength() -> float:
	if not electro:
		return base_strength
	return base_strength * float(turns) * float(current) if powered else 0.0


func _physics_process(_d: float) -> void:
	if running and _sim != null:
		Magnetism.apply(self, _sim, strength(), reach)


func snapshot() -> String:
	return "%s on=%s i=%d" % [name, strength() != 0.0, current]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	if electro:
		Art.rect(self, Rect2(-24, -14, 48, 28), Color("8d8aa8"))
		for i in 2 + turns * 2:
			var x := -18.0 + i * 36.0 / float(1 + turns * 2)
			draw_line(Vector2(x, -16), Vector2(x + 4, 16), Color("d08c60") if not powered else Color("ffb347"), 4.0)
		draw_line(Vector2(-18, 16), Vector2(-24, 24), Art.INK, 3.0)
		draw_line(Vector2(18, 16), Vector2(24, 24), Art.INK, 3.0)
		if powered:
			for k in 3:
				draw_arc(Vector2(26, 0), 8.0 + k * 7.0, -0.8, 0.8, 8, Color(1, 0.8, 0.3, 0.7 - k * 0.2), 2.0)
	else:
		# Horseshoe opening to the right: red N tip on top, blue S tip below.
		var pts := PackedVector2Array()
		for i in 13:
			pts.append(Vector2(-4, 0) + Vector2(-14, 0).rotated(-PI / 2.0 + i * PI / 12.0) * Vector2(1.0, 1.0))
		draw_arc(Vector2(-2, 0), 13.0, PI / 2.0, PI * 1.5, 16, Art.INK, 18.0)
		draw_arc(Vector2(-2, 0), 13.0, PI / 2.0, PI * 1.5, 16, fill, 11.0)
		Art.rect(self, Rect2(-2, -18, 24, 11), fill, false, 3.0)
		Art.rect(self, Rect2(-2, 7, 24, 11), Color("457b9d"), false, 3.0)
		Art.rect(self, Rect2(14, -18, 8, 11), Color("e9ecef"), false, 2.0)
		Art.rect(self, Rect2(14, 7, 8, 11), Color("e9ecef"), false, 2.0)
