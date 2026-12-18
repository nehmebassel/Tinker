extends RigidBody2D
## Bowling ball — heavy, reliable, rolls. Interacts with everything.
## Frozen until the simulation starts so the build phase has no motion.

var def: Dictionary
var radius: float = 36.0
var fill: Color = Color.WHITE
var pattern: String = "holes"
var ferrous: bool = false  # magnets pull it


func configure(p_def: Dictionary) -> void:
	def = p_def
	radius = float(def["shape"]["radius"])
	fill = PartFactory.color_of(def)
	pattern = str(def.get("pattern", "holes"))
	ferrous = bool(def.get("ferrous", false))
	mass = float(def.get("mass", 10.0))
	gravity_scale = float(def.get("gravity_scale", 1.0))
	var pm := PhysicsMaterial.new()
	pm.friction = float(def.get("friction", 0.8))
	pm.bounce = float(def.get("bounce", 0.1))
	physics_material_override = pm
	continuous_cd = RigidBody2D.CCD_MODE_CAST_SHAPE
	contact_monitor = true
	max_contacts_reported = 4
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	can_sleep = false
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func set_running(running: bool) -> void:
	freeze = not running


## Deterministic state string for the outcome hash.
func snapshot() -> String:
	return "%s p=%s r=%s v=%s" % [name, _q(global_position), _qf(global_rotation), _q(linear_velocity)]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


static func _q(v: Vector2) -> String:
	return PartFactory.fmt_pos(v)


static func _qf(f: float) -> String:
	return PartFactory.fmt_rot(f)


func _draw() -> void:
	Art.circle(self, Vector2.ZERO, radius, fill)
	match pattern:
		"rubber":
			# A seam band and a highlight, both turning with the ball.
			draw_arc(Vector2.ZERO, radius * 0.62, -0.9, 0.9, 12, fill.darkened(0.35), 4.0)
			draw_arc(Vector2.ZERO, radius * 0.62, PI - 0.9, PI + 0.9, 12, fill.darkened(0.35), 4.0)
			draw_circle(Vector2(-radius * 0.35, -radius * 0.35), radius * 0.16, fill.lightened(0.5))
			return
		"steel", "cannonball":
			# Polished metal: a bright glint and a rivet so rotation shows.
			draw_circle(Vector2(-radius * 0.38, -radius * 0.38), radius * 0.22, Color(1, 1, 1, 0.75))
			draw_circle(Vector2(radius * 0.45, 0), radius * 0.1, fill.darkened(0.5))
			return
		"wood":
			# Growth rings and a knot.
			for k in [0.3, 0.55, 0.8]:
				draw_arc(Vector2(radius * 0.15, 0), radius * k, 0.0, TAU, 24, fill.darkened(0.25), 2.0)
			draw_circle(Vector2(-radius * 0.45, radius * 0.2), radius * 0.08, fill.darkened(0.5))
			return
	# Three finger holes so rotation is visible.
	var hole := fill.darkened(0.55)
	for a in [-0.35, 0.0, 0.35]:
		draw_circle(Vector2(0, -radius * 0.42).rotated(a + 0.6), radius * 0.11, hole)
