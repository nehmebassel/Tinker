extends StaticBody2D
## Gear (item 39) — small (pitch radius 48) or large (96). Gears mesh when their pitch circles
## touch (GearTrain). A motor on the same cell drives it. It offers the same face as a motor
## (on, speed, direction, winch_speed, attached), so a plank, pulley or conveyor on its cell is
## driven at the GEAR's speed: that is where the ratio shows.

const BASE_WINCH := 120.0
const BASE_SPEED := 3.5

var def: Dictionary
var fill: Color = Color.WHITE
var pitch_radius: float = 48.0
var teeth: int = 12
var omega: float = 0.0
var on: bool = false
var speed: float = 0.0
var direction: int = 1
var winch_speed: float = 0.0
var attached: Node2D = null
var _angle: float = 0.0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	pitch_radius = float(def.get("pitch_radius", 48))
	teeth = int(def.get("teeth", 12))
	add_to_group("gear")
	# Gears are drawn on the machine's back plate: nothing collides with them (a plank pinned to a
	# gear must be able to sweep past the gear next to it).
	collision_layer = 0
	collision_mask = 0
	queue_redraw()


func drive(w: float) -> void:
	var was_on := on
	omega = w
	on = absf(w) > 0.0001
	speed = absf(w)
	direction = 1 if w >= 0.0 else -1
	winch_speed = BASE_WINCH * speed / BASE_SPEED
	_angle += w / 60.0
	if on != was_on and attached != null and attached.has_method("set_motor_on"):
		attached.set_motor_on(on)
	if on:
		queue_redraw()


func set_running(r: bool) -> void:
	if not r:
		drive(0.0)
		_angle = 0.0


func toggle() -> void:
	pass


func snapshot() -> String:
	return "%s w=%s a=%s" % [name, PartFactory.fmt_rot(omega), PartFactory.fmt_rot(_angle)]


func set_ghost(on_: bool) -> void:
	modulate.a = 0.45 if on_ else 1.0


func _draw() -> void:
	Art.wheel(self, Vector2.ZERO, pitch_radius - 8.0, _angle, fill, 5 if teeth > 12 else 3, teeth)
