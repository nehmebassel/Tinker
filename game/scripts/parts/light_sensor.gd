extends StaticBody2D
## Light sensor (items 17-20) — a goal target. Absorbs light; `ok` latches once light of the
## wanted colour reaches it. state.color: any | white | red | green | blue (a colour sensor needs
## that colour alone, as a prism makes it). Goal: {"type":"state","key":"ok","value":true}.

var def: Dictionary
var fill: Color = Color.WHITE
var want: String = "any"
var lit_now: bool = false
var ok: bool = false
var hit_ticks: int = 0
var radius: float = 18.0

const MASKS := {"white": 7, "red": 1, "green": 2, "blue": 4}


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	radius = float(def["shape"].get("radius", 18))
	want = str(PartFactory.state_of(self, "color", "any"))
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func optic_kind() -> String:
	return "sensor"


func optic_center() -> Vector2:
	return global_position


func optic_radius() -> float:
	return radius


func clear_light() -> void:
	if lit_now:
		lit_now = false
		queue_redraw()


func add_light(mask: int) -> void:
	var good := mask != 0 if want == "any" else mask == int(MASKS.get(want, 7))
	if good and not lit_now:
		lit_now = true
		hit_ticks += 1
		ok = true
		queue_redraw()


func set_running(r: bool) -> void:
	if not r:
		lit_now = false
		ok = false
		hit_ticks = 0
		queue_redraw()


func snapshot() -> String:
	return "%s ok=%s n=%d" % [name, ok, hit_ticks]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	var ring := Optics._BeamLayer._color(int(MASKS.get(want, 7))) if want != "any" else Color("fff6c0")
	Art.rect(self, Rect2(-radius, radius * 0.4, radius * 2.0, radius * 0.8), Color("5b5f73"))
	Art.circle(self, Vector2.ZERO, radius, Color("2f3245"))
	draw_circle(Vector2.ZERO, radius * 0.62, ring if lit_now or ok else Color(ring, 0.35))
	draw_circle(Vector2(-radius * 0.25, -radius * 0.25), radius * 0.18, Color(1, 1, 1, 0.7))
	if ok:
		draw_arc(Vector2.ZERO, radius + 7.0, 0.0, TAU, 28, Color(ring, 0.8), 3.0)
