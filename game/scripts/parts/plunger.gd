extends RigidBody2D
## A syringe's plunger (extra part): head inside the barrel, rod, and a push plate on top.

var def: Dictionary
var fill: Color = Color.WHITE


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	mass = float(def.get("mass", 2.0))
	lock_rotation = true
	gravity_scale = float(def.get("gravity_scale", 0.0))  # weightless along the barrel: only loads squeeze the air
	linear_damp = float(def.get("linear_damp", 3.0))
	var pm := PhysicsMaterial.new()
	pm.friction = 0.8
	pm.bounce = 0.0
	physics_material_override = pm
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	can_sleep = false
	for r in [Rect2(-22, -6, 44, 12), Rect2(-4, -54, 8, 48), Rect2(-36, -66, 72, 12)]:
		var cs := CollisionShape2D.new()
		var rs := RectangleShape2D.new()
		rs.size = r.size
		cs.shape = rs
		cs.position = r.position + r.size / 2.0
		add_child(cs)
	queue_redraw()


func set_running(running: bool) -> void:
	freeze = not running


func snapshot() -> String:
	return "%s p=%s v=%s" % [name, PartFactory.fmt_pos(global_position), PartFactory.fmt_pos(linear_velocity)]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	Art.rect(self, Rect2(-4, -54, 8, 48), Color("d9d4e8"), false, 3.0)
	Art.rect(self, Rect2(-36, -66, 72, 12), fill)
	Art.rect(self, Rect2(-22, -6, 44, 12), Color("4a4e63"), false, 3.0)
