extends StaticBody2D
## Mirror, glass block, lens and prism (items 17-20). Fixed or placed like any part; the light
## itself is traced by Optics. Geometry comes from the def's "optic" block, in local space:
##   mirror: a flat reflecting strip along local X (both faces reflect)
##   lens:   a thin converging lens along local X; "focal" in px
##   medium: a glass polygon ("poly") with refractive index "n" = [red, green, blue]
## Solid: balls roll off them like off any part.

var def: Dictionary
var fill: Color = Color.WHITE
var kind: String = "mirror"
var focal_px: float = 144.0
var _n: Array = [1.5, 1.5, 1.5]
var _poly := PackedVector2Array()
var _half: float = 48.0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	var o: Dictionary = def.get("optic", {})
	kind = str(o.get("kind", "mirror"))
	focal_px = float(o.get("focal", focal_px))
	_n = o.get("n", _n)
	_half = float(def["shape"].get("w", 96)) / 2.0
	for pt in o.get("poly", []):
		_poly.append(Vector2(float(pt[0]), float(pt[1])))
	if kind == "medium" and _poly.size() >= 3:
		var cp := CollisionPolygon2D.new()
		cp.polygon = _poly
		add_child(cp)
	else:
		var cs := CollisionShape2D.new()
		cs.shape = PartFactory.make_shape(def)
		add_child(cs)
	queue_redraw()


func optic_kind() -> String:
	return kind


func optic_segment() -> Array:
	return [to_global(Vector2(-_half, 0)), to_global(Vector2(_half, 0))]


func optic_polygon() -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in _poly:
		out.append(to_global(p))
	return out


func optic_n() -> Array:
	return _n


func set_running(_r: bool) -> void:
	pass


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	match kind:
		"mirror":
			Art.rect(self, Rect2(-_half, -2, _half * 2.0, 10), Color("8d8aa8"))
			Art.rect(self, Rect2(-_half, -8, _half * 2.0, 8), fill, false)
			for k in 4:
				var x := -_half + 14 + k * 22
				draw_line(Vector2(x, -6), Vector2(x + 10, -2), Color(1, 1, 1, 0.8), 2.0)
		"lens":
			var pts := PackedVector2Array()
			for i in 17:
				var t := -1.0 + i / 8.0
				pts.append(Vector2(t * _half, -10.0 * (1.0 - t * t) - 2.0))
			for i in 17:
				var t := 1.0 - i / 8.0
				pts.append(Vector2(t * _half, 10.0 * (1.0 - t * t) + 2.0))
			Art.shadow_poly(self, pts)
			draw_colored_polygon(pts, Color(fill, 0.75))
			draw_polyline(pts + PackedVector2Array([pts[0]]), Art.INK, Art.OUTLINE_W)
			draw_line(Vector2(-_half * 0.5, -5), Vector2(_half * 0.2, -7), Color(1, 1, 1, 0.8), 2.0)
			# Focus marks on both sides.
			for s in [-1.0, 1.0]:
				draw_circle(Vector2(0, s * minf(focal_px, 60.0)), 2.5, Color(Art.INK, 0.35))
		"medium":
			Art.shadow_poly(self, _poly)
			draw_colored_polygon(_poly, Color(fill, 0.55))
			draw_polyline(_poly + PackedVector2Array([_poly[0]]), Art.INK, Art.OUTLINE_W)
			var c := Vector2.ZERO
			for p in _poly:
				c += p
			c /= _poly.size()
			draw_line(c + Vector2(-14, -8), c + Vector2(6, -14), Color(1, 1, 1, 0.75), 3.0)
			if _n[0] != _n[2]:
				for k in 3:
					draw_line(c + Vector2(-8 + k * 8, 10), c + Vector2(-4 + k * 8, 18), [Color("ff4d4d"), Color("3ddc6a"), Color("4d8dff")][k], 2.0)


func snapshot() -> String:
	return "%s %s" % [name, kind]
