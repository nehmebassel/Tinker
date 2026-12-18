class_name WorkshopBg
extends Control
## Light backdrop for menu screens (board, settings, sandbox). Drawn, no textures.
## ART pass (item 33, 2026-12-18): the attic workshop of world 1 (WorldThemes) at menu strength: a warm
## sky fading into the pegboard wall, a soft sun and a few cel clouds. Kept light, because menu text sits
## straight on it. Static: drawn once, and again only when the screen size changes.

const WALL := Color("ecdfc4")
const HOLE := Color("d8c39c")
const STEP := 56.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	var th := WorldThemes.for_world(1)
	var sky: Array = th["sky"]
	var top: Color = (sky[0] as Color).lerp(WALL, 0.55)
	var mid: Color = (sky[1] as Color).lerp(WALL, 0.5)
	Toon.vgrad(self, Rect2(0, 0, size.x, size.y * 0.45), top, mid)
	Toon.vgrad(self, Rect2(0, size.y * 0.45, size.x, size.y * 0.55 + 1.0), mid, WALL)
	# Soft sun and light rays from the top right.
	var sun := Vector2(size.x * 0.82, size.y * 0.1)
	Toon.glow(self, sun, size.x * 0.35, Color(th["sun"], 0.35), 5)
	for k in 5:
		var a := PI * 0.62 + k * 0.12
		var d := Vector2.from_angle(a)
		draw_colored_polygon(PackedVector2Array([sun, sun + d.rotated(-0.025) * size.y * 1.4, sun + d.rotated(0.025) * size.y * 1.4]), Color(1, 1, 1, 0.07))
	# A few cel clouds, faint.
	# Opaque colours pre-mixed with the sky: see-through circles would show where the bumps overlap.
	var ink: Color = Color(th["ink"]).lerp(top, 0.78)
	Toon.cloud(self, Vector2(size.x * 0.22, size.y * 0.13), size.x * 0.3, Color(th["cloud"]).lerp(top, 0.35), ink)
	Toon.cloud(self, Vector2(size.x * 0.7, size.y * 0.28), size.x * 0.22, Color(th["cloud"]).lerp(mid, 0.45), ink)
	# Pegboard holes, fading in toward the bottom (the workshop wall).
	var y := STEP * 0.5
	var row := 0
	while y < size.y:
		var a := clampf((y / size.y - 0.3) / 0.4, 0.0, 1.0)
		if a > 0.0:
			var x := STEP * (0.5 if row % 2 == 0 else 1.0)
			while x < size.x:
				draw_circle(Vector2(x, y), 6.0, Color(HOLE, a))
				draw_circle(Vector2(x + 1.5, y + 2.0), 4.0, Color(HOLE.darkened(0.12), a))
				x += STEP
		y += STEP
		row += 1
