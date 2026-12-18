extends StaticBody2D
## Laser and lamp (items 17-20) — light sources. A laser sends one thin coloured ray; a lamp
## sends a parallel beam of five white rays (enough light for a lens to focus and burn with).
## Light leaves the front face (+X local). Toggleable by a switch; on a circuit it shines only
## while powered. See Optics for what the light does.

var def: Dictionary
var fill: Color = Color.WHITE
var on: bool = true
var wired: bool = false
var running: bool = false
var mask: int = 7
var _offsets: Array = []  # ray start offsets across the beam (local y)
var _muzzle: float = 30.0

const COLOR_MASKS := {"white": 7, "red": 1, "green": 2, "blue": 4}


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	var em: Dictionary = def.get("emitter", {})
	_offsets = em.get("rays", [0])
	_muzzle = float(em.get("muzzle", 30))
	on = bool(PartFactory.state_of(self, "on", true))
	mask = int(COLOR_MASKS.get(str(PartFactory.state_of(self, "color", em.get("color", "white"))), 7))
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func emit_rays() -> Array:
	if not on:
		return []
	var out := []
	var dir := Vector2.RIGHT.rotated(global_rotation)
	for y in _offsets:
		out.append({"o": to_global(Vector2(_muzzle, float(y))), "d": dir, "mask": mask, "w": 1})
	return out


func set_wired(w: bool) -> void:
	wired = w
	if w and on:
		toggle()


func set_power(p_on: bool, _current: int) -> void:
	if p_on != on:
		toggle()


func toggle() -> void:
	on = not on
	queue_redraw()


func set_running(p_running: bool) -> void:
	running = p_running


func snapshot() -> String:
	return "%s on=%s" % [name, on]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	var w := float(def["shape"]["w"])
	var h := float(def["shape"]["h"])
	var glow := Optics._BeamLayer._color(mask)
	if str(def.get("id", "")) == "lamp":
		# Lamp: a box with a round reflector and a glass front.
		Art.rect(self, Rect2(-w / 2.0, -h / 2.0, w * 0.7, h), fill)
		var front := PackedVector2Array([Vector2(w * 0.2, -h / 2.0), Vector2(w / 2.0, -h / 2.0 - 6), Vector2(w / 2.0, h / 2.0 + 6), Vector2(w * 0.2, h / 2.0)])
		draw_colored_polygon(front, Color("fff6c0") if on else Color("c9c4a8"))
		draw_polyline(front + PackedVector2Array([front[0]]), Art.INK, Art.OUTLINE_W)
		for k in 3:
			draw_line(Vector2(-w / 2.0 + 8 + k * 8, -h / 2.0 + 8), Vector2(-w / 2.0 + 8 + k * 8, h / 2.0 - 8), Color(Art.INK, 0.35), 2.0)
	else:
		# Laser: a body tube with a lens ring and a coloured diode.
		Art.rect(self, Rect2(-w / 2.0, -h / 2.0, w, h), fill)
		Art.rect(self, Rect2(w / 2.0 - 10, -h / 2.0 - 4, 10, h + 8), Color("5b5f73"), false)
		draw_circle(Vector2(-w / 2.0 + 14, 0), 6.0, glow if on else Color("6b6b7a"))
		draw_line(Vector2(-w / 2.0 + 26, -h / 2.0 + 5), Vector2(w / 2.0 - 16, -h / 2.0 + 5), Color(1, 1, 1, 0.35), 3.0)
	if on:
		draw_circle(Vector2(_muzzle - 2, 0), 5.0, Color(glow, 0.9))
