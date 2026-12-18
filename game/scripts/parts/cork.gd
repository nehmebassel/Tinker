extends RigidBody2D
## A fizz bottle's cork (extra part). Held in the neck until the bottle launches it.

var def: Dictionary
var fill: Color = Color.WHITE
var launched: bool = false
var _v := Vector2.ZERO


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	mass = float(def.get("mass", 1.0))
	var pm := PhysicsMaterial.new()
	pm.friction = 0.7
	pm.bounce = 0.3
	physics_material_override = pm
	continuous_cd = RigidBody2D.CCD_MODE_CAST_SHAPE
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	can_sleep = false
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_running(running: bool) -> void:
	launched = false
	freeze = true
	if not running:
		return


func launch(v: Vector2) -> void:
	launched = true
	freeze = false
	linear_velocity = v


func snapshot() -> String:
	return "%s p=%s v=%s" % [name, PartFactory.fmt_pos(global_position), PartFactory.fmt_pos(linear_velocity)]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	var w := float(def["shape"]["w"])
	var h := float(def["shape"]["h"])
	Art.rect(self, Rect2(-w / 2.0, -h / 2.0, w, h), fill)
	for i in 3:
		draw_circle(Vector2(-4 + i * 4, -2 + (i % 2) * 4), 1.5, Color(Art.INK, 0.35))
