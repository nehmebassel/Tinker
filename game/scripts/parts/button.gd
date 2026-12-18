extends "res://scripts/parts/switch.gd"
## Push button (item 21) — a momentary switch: the circuit is closed only while something rests
## on the plate. Without wires it does nothing.


func on_attach(_sim: Node) -> void:
	target = null  # electrical only


func circuit_closed(_tick: int) -> bool:
	return occupied


func _draw() -> void:
	var base := Rect2(-size.x / 2.0, size.y / 2.0 - 10.0, size.x, 10.0)
	Art.rect(self, base, Color("4a4670"), true, 3.0)
	var h := 4.0 if occupied else 10.0
	Art.circle(self, Vector2(0, size.y / 2.0 - 10.0 - h / 2.0), 14.0 if not occupied else 12.0, fill if not occupied else fill.darkened(0.25), false)
	draw_circle(Vector2(size.x / 2.0 - 6.0, size.y / 2.0 - 5.0), 3.0, Color("7bd389") if occupied else Color("ff5d73"))
