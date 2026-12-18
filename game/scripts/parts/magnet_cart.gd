extends "res://scripts/parts/cart.gd"
## Magnet cart (item 39) — a cart carrying a bar magnet. Its facing is the magnet axis (N on the
## right, red). The cart body never turns (lock_rotation), so the axis is fixed for the run.

var strength: float = 1.5
var reach: float = 360.0
var _axis: Vector2 = Vector2.RIGHT
var _sim: Node = null


func configure(p_def: Dictionary) -> void:
	super.configure(p_def)
	strength = float(def.get("strength", 1.5))
	reach = float(def.get("reach", 360.0))
	# The cart rides level whatever its placement; the magnet keeps the placement's facing.
	_axis = Vector2.RIGHT.rotated(rotation)
	rotation = 0.0


func on_attach(sim: Node) -> void:
	_sim = sim


func magnet_moment() -> Vector2:
	return _axis * strength


func _physics_process(delta: float) -> void:
	super._physics_process(delta)
	if not freeze and _sim != null:
		Magnetism.apply_moment(self, _sim, _axis * strength, reach)


func _draw() -> void:
	super._draw()
	var a := _axis * 28.0
	draw_line(-a, a, Art.INK, 14.0)
	draw_line(-a, Vector2.ZERO, Color("457b9d"), 8.0)
	draw_line(Vector2.ZERO, a, Color("e63946"), 8.0)
