class_name Toon
extends RefCounted
## Toon — small drawing kit for the anime-cartoon look (item 28/5/6): flat fill, one hard cel-shade
## band on the side away from the light, a rim highlight, and a bold tinted ink outline.
## Every helper draws onto any CanvasItem inside its draw callback. Visual only.
##
## The shade band is the shape minus itself shifted toward the light (Geometry2D.clip_polygons),
## which gives the crisp crescent typical of cel shading without textures or shaders.

const LIGHT := Vector2(-0.6, -0.8)  # light comes from the upper left


static func ellipse(c: Vector2, r: Vector2, n: int = 28, rot: float = 0.0) -> PackedVector2Array:
	var p := PackedVector2Array()
	p.resize(n)
	for i in n:
		var a := TAU * i / n
		p[i] = c + Vector2(cos(a) * r.x, sin(a) * r.y).rotated(rot)
	return p


static func rect_pts(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


## Rounded rectangle as a polygon (corner radius k).
static func rrect(r: Rect2, k: float, seg: int = 4) -> PackedVector2Array:
	k = minf(k, minf(r.size.x, r.size.y) * 0.5)
	var p := PackedVector2Array()
	var corners := [r.position + Vector2(k, k), Vector2(r.end.x - k, r.position.y + k), r.end - Vector2(k, k), Vector2(r.position.x + k, r.end.y - k)]
	var start := [PI, PI * 1.5, 0.0, PI * 0.5]
	for i in 4:
		for s in seg + 1:
			var a: float = start[i] + PI * 0.5 * s / seg
			p.append(corners[i] + Vector2(cos(a), sin(a)) * k)
	return p


static func translate(pts: PackedVector2Array, d: Vector2) -> PackedVector2Array:
	var o := PackedVector2Array()
	o.resize(pts.size())
	for i in pts.size():
		o[i] = pts[i] + d
	return o


## Filled cel-shaded shape with an outline. `depth` = how wide the shade band is (pixels).
static func shape(ci: CanvasItem, pts: PackedVector2Array, fill: Color, ink: Color, ow: float = 4.0, depth: float = 0.0, rim: bool = true) -> void:
	if pts.size() < 3:
		return
	ci.draw_colored_polygon(pts, fill)
	if depth > 0.0:
		var shifted := translate(pts, LIGHT * depth)  # toward the light: what is left is the shadow side
		for band in Geometry2D.clip_polygons(pts, shifted):
			ci.draw_colored_polygon(band, WorldThemes.shade(fill))
		if rim:
			var away := translate(pts, LIGHT * -depth * 0.45)
			for band in Geometry2D.clip_polygons(pts, away):
				ci.draw_colored_polygon(band, Color(WorldThemes.light(fill, 0.35), 0.55))
	if ow > 0.0:
		var closed := pts.duplicate()
		closed.append(pts[0])
		ci.draw_polyline(closed, ink, ow, true)


static func circle(ci: CanvasItem, c: Vector2, r: float, fill: Color, ink: Color, ow: float = 4.0, depth: float = -1.0) -> void:
	shape(ci, ellipse(c, Vector2(r, r), maxi(16, int(r / 2.5))), fill, ink, ow, r * 0.28 if depth < 0.0 else depth)


static func oval(ci: CanvasItem, c: Vector2, r: Vector2, fill: Color, ink: Color, ow: float = 4.0, rot: float = 0.0) -> void:
	shape(ci, ellipse(c, r, maxi(16, int(maxf(r.x, r.y) / 2.5)), rot), fill, ink, ow, minf(r.x, r.y) * 0.3)


## A limb or thick stroke: a capsule from a to b, outlined.
static func limb(ci: CanvasItem, a: Vector2, b: Vector2, w: float, fill: Color, ink: Color, ow: float = 4.0) -> void:
	ci.draw_line(a, b, ink, w + ow * 2.0, true)
	ci.draw_circle(a, w * 0.5 + ow, ink)
	ci.draw_circle(b, w * 0.5 + ow, ink)
	ci.draw_line(a, b, fill, w, true)
	ci.draw_circle(a, w * 0.5, fill)
	ci.draw_circle(b, w * 0.5, fill)


## Vertical gradient quad.
static func vgrad(ci: CanvasItem, r: Rect2, top: Color, bottom: Color) -> void:
	ci.draw_polygon(rect_pts(r), PackedColorArray([top, top, bottom, bottom]))


## Soft round glow made of rings (no shader).
static func glow(ci: CanvasItem, c: Vector2, r: float, col: Color, rings: int = 6) -> void:
	for i in rings:
		var k := 1.0 - float(i) / rings
		ci.draw_circle(c, r * (0.4 + 0.6 * k), Color(col, col.a * 0.12))


## Anime sparkle: four-point star.
static func sparkle(ci: CanvasItem, c: Vector2, r: float, col: Color) -> void:
	var p := PackedVector2Array()
	for i in 8:
		var a := TAU * i / 8.0 - PI / 2.0
		p.append(c + Vector2.from_angle(a) * (r if i % 2 == 0 else r * 0.28))
	ci.draw_colored_polygon(p, col)


## Puffy cloud: overlapping circles, flat bottom, cel band underneath.
static func cloud(ci: CanvasItem, c: Vector2, w: float, fill: Color, ink: Color, ow: float = 3.0) -> void:
	var bumps := [Vector2(-0.38, 0.05), Vector2(-0.15, -0.18), Vector2(0.12, -0.24), Vector2(0.36, -0.02), Vector2(0.0, 0.08)]
	var radii := [0.2, 0.26, 0.3, 0.22, 0.28]
	for i in bumps.size():
		ci.draw_circle(c + bumps[i] * w, radii[i] * w + ow, ink)
	for i in bumps.size():
		ci.draw_circle(c + bumps[i] * w, radii[i] * w, fill)
	ci.draw_rect(Rect2(c + Vector2(-0.45 * w, 0.06 * w), Vector2(0.9 * w, 0.14 * w)), WorldThemes.shade(fill, 0.08))
	ci.draw_line(c + Vector2(-0.45 * w, 0.2 * w), c + Vector2(0.45 * w, 0.2 * w), ink, ow)
	ci.draw_circle(c + Vector2(-0.2, -0.3) * w, 0.08 * w, Color(1, 1, 1, 0.6))
