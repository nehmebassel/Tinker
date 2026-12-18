extends Node2D
## Wire (item 21) — placed like a rope: end A on the terminal at its cell, end B on the terminal it
## is aimed at. The circuit solver works the ends out (Circuit.build) and hands them back here.
## Glows while it carries current.

var def: Dictionary
var fill: Color = Color.WHITE
var a_pos: Vector2 = Vector2.ZERO
var b_pos: Vector2 = Vector2(96, 0)
var live: bool = false:
	set(v):
		if v != live:
			live = v
			queue_redraw()
var _has_ends: bool = false


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	queue_redraw()


func set_ends(a: Vector2, b: Vector2) -> void:
	a_pos = a
	b_pos = b
	_has_ends = true
	queue_redraw()


func set_running(_r: bool) -> void:
	pass


func snapshot() -> String:
	return "%s a=%s b=%s" % [name, PartFactory.fmt_pos(a_pos), PartFactory.fmt_pos(b_pos)]


func set_ghost(on: bool) -> void:
	modulate.a = 0.45 if on else 1.0


func _draw() -> void:
	var a := to_local(a_pos) if _has_ends else Vector2.ZERO
	var b := to_local(b_pos) if _has_ends else Vector2(96, 0)
	# A gentle sag so it reads as a cable, not a stick.
	var pts := PackedVector2Array()
	var sag := minf(18.0, a.distance_to(b) * 0.08)
	var down := (Vector2.DOWN.rotated(-global_rotation))
	for i in 13:
		var t := i / 12.0
		pts.append(a.lerp(b, t) + down * sag * 4.0 * t * (1.0 - t))
	draw_polyline(pts, Art.INK, 7.0)
	draw_polyline(pts, Color("ffd166") if live else fill, 3.0)
	for e in [a, b]:
		draw_circle(e, 5.0, Art.INK)
		draw_circle(e, 3.0, Color("c0c0c0"))
