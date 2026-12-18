extends "res://scripts/parts/ball.gd"
## Cannonball — the cannon's shot. Sits in the barrel (frozen, no collisions) until fire().

var loaded: bool = true
var _layer: int = 1
var _mask: int = 1


func configure(p_def: Dictionary) -> void:
	super.configure(p_def)
	_layer = collision_layer
	_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	visible = false


func set_running(running: bool) -> void:
	freeze = true if loaded else not running


func fire(v: Vector2) -> void:
	loaded = false
	visible = true
	collision_layer = _layer
	collision_mask = _mask
	freeze = false
	linear_velocity = v


func snapshot() -> String:
	return super.snapshot() + " loaded=%s" % loaded
