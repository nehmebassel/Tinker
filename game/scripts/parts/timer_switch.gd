extends StaticBody2D
## Timer switch (item 21). The placement's rotation is the dial:
##   rot 0..11  : open at the start, CLOSES after rot * 0.5 s
##   rot 12..23 : closed at the start, OPENS after (rot - 12) * 0.5 s
## The body itself is not turned by the dial (the clock face stays upright).

const STEP_TICKS := 30

var def: Dictionary
var fill: Color = Color.WHITE
var wired: bool = false
var delay_ticks: int = 0
var closes: bool = true
var running: bool = false
var _ticks: int = 0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	var r := int(get_meta("rot", 0))
	closes = r < 12
	delay_ticks = (r % 12) * STEP_TICKS
	rotation = 0.0
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_wired(w: bool) -> void:
	wired = w


func set_running(r: bool) -> void:
	running = r
	_ticks = 0
	queue_redraw()


func is_busy() -> bool:
	return running and wired and _ticks < delay_ticks


func _physics_process(_d: float) -> void:
	if running:
		_ticks += 1
		if _ticks == delay_ticks:
			queue_redraw()


func circuit_closed(_tick: int) -> bool:
	var after := running and _ticks >= delay_ticks
	return after if closes else not after


func snapshot() -> String:
	return "%s closed=%s" % [name, circuit_closed(0)]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	Art.rect(self, Rect2(-22, -22, 44, 44), fill)
	Art.circle(self, Vector2(0, -2), 15.0, Color("fff7e6"), false)
	var frac := 0.0 if delay_ticks == 0 else clampf(float(_ticks) / float(delay_ticks), 0.0, 1.0)
	draw_arc(Vector2(0, -2), 11.0, -PI / 2.0, -PI / 2.0 + TAU * float(delay_ticks) / float(STEP_TICKS * 12), 16, Color("ff9f43"), 4.0)
	draw_line(Vector2(0, -2), Vector2(0, -2) + Vector2(0, -12).rotated(frac * TAU * float(delay_ticks) / float(STEP_TICKS * 12)), Art.INK, 2.0)
	draw_circle(Vector2(16, 16), 3.0, Color("7bd389") if circuit_closed(0) else Color("ff5d73"))
	if not closes:
		draw_line(Vector2(-16, 16), Vector2(-8, 16), Art.INK, 2.0)
