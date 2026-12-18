extends "res://scripts/parts/ball.gd"
## Baking-soda tablet (item 40). A small light disc; it dissolves when it falls into a fizz bottle.

var dissolved: bool = false


func dissolve() -> void:
	dissolved = true
	set_deferred("freeze", true)
	for c in get_children():
		if c is CollisionShape2D:
			c.set_deferred("disabled", true)
	visible = false


func set_running(running: bool) -> void:
	if dissolved:
		return
	super.set_running(running)


func snapshot() -> String:
	return super.snapshot() + (" dissolved" if dissolved else "")
