class_name Magnetism
extends RefCounted
## Magnetic forces (item 39), shared by the magnet, the electromagnet and the magnet cart.
##   * iron (a part with ferrous == true) is always pulled toward an active magnet:
##       F = K * s / d^2  toward the magnet
##   * two magnets: each has a moment m = s * axis (axis = its facing). For the force on B from A,
##       F = -K * (mA . mB) / d^2 * r_hat   (r_hat from A to B): same facing -> attract,
##       opposite facing -> repel.
## d is clamped to D_MIN and the force to F_MAX, beyond `reach` nothing happens. Forces are applied
## in part creation order, one source at a time, so the sums are always added in the same order.

const K := 3.0e8
const D_MIN := 48.0
const F_MAX := 30000.0


static func apply(source: Node2D, sim: Node, strength: float, reach: float) -> void:
	if strength == 0.0:
		return
	apply_moment(source, sim, Vector2.RIGHT.rotated(source.global_rotation) * strength, reach)


static func apply_moment(source: Node2D, sim: Node, m_src: Vector2, reach: float) -> void:
	var strength := m_src.length()
	if strength == 0.0:
		return
	for p in sim.parts:
		if p == source or not (p is RigidBody2D) or p.freeze:
			continue
		var r: Vector2 = p.global_position - source.global_position
		var d := r.length()
		if d > reach or d < 0.001:
			continue
		var dd := maxf(d, D_MIN)
		var rh := r / d
		var f := Vector2.ZERO
		if p.get("ferrous") == true:
			f = -rh * K * absf(strength) / (dd * dd)
		elif p.has_method("magnet_moment"):
			var mb: Vector2 = p.magnet_moment()
			f = -rh * K * m_src.dot(mb) / (dd * dd)
		else:
			continue
		if f.length() > F_MAX:
			f = f.normalized() * F_MAX
		p.apply_central_force(f)
