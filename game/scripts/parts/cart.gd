extends RigidBody2D
## Cart / heavy cart (item 7-11, Newton 3) — a box on free-rolling wheels: almost no friction,
## does not tip. Mass from the def (heavy cart = 3 x cart).

var def: Dictionary
var size: Vector2 = Vector2(72, 36)
var fill: Color = Color.WHITE
var load_bricks: int = 0
var _roll: float = 0.0


func configure(p_def: Dictionary) -> void:
	def = p_def
	size = Vector2(float(def["shape"]["w"]), float(def["shape"]["h"]))
	fill = PartFactory.color_of(def)
	mass = float(def.get("mass", 4.0))
	load_bricks = int(def.get("load", 0))
	lock_rotation = true
	can_sleep = false
	var pm := PhysicsMaterial.new()
	pm.friction = float(def.get("friction", 0.02))
	pm.bounce = 0.0
	physics_material_override = pm
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	continuous_cd = RigidBody2D.CCD_MODE_CAST_SHAPE
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_running(running: bool) -> void:
	freeze = not running


func _physics_process(delta: float) -> void:
	if not freeze:
		_roll += linear_velocity.x * delta / 12.0
		queue_redraw()


func snapshot() -> String:
	return "%s p=%s v=%s" % [name, PartFactory.fmt_pos(global_position), PartFactory.fmt_pos(linear_velocity)]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	var h := size.y / 2.0
	Art.rect(self, Rect2(-size.x / 2.0, -h, size.x, size.y - 10.0), fill)
	for i in load_bricks:
		Art.rect(self, Rect2(-30 + i * 20, -h - 16, 18, 14), Color("d9534f"), false, 3.0)
	for x in [-22.0, 22.0]:
		Art.wheel(self, Vector2(x, h - 6.0), 9.0, _roll, Color("fff7e6"), 3)
