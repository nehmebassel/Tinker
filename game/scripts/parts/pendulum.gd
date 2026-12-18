extends StaticBody2D
## Pendulum (item 24) — a pivot with a rigid rod and a bob. The bob is an extra part created by
## the attach pass. The placement rotation is the start angle (rot 6 = held out sideways, 90
## degrees); state.length is the rod length in cells (fixed levels only; default 8).
## Period for small swings: T = 2 pi sqrt(L / g). The card shows it, and the pivot counts
## real half-swings while running (`swings`, goal "at_least").

var def: Dictionary
var fill: Color = Color.WHITE
var length_px: float = 192.0
var bob: RigidBody2D = null
var swings: int = 0
var running: bool = false
var _last_side: int = 0
var _start_angle: float = 0.0


func configure(p_def: Dictionary) -> void:
	def = p_def
	fill = PartFactory.color_of(def)
	length_px = float(PartFactory.state_of(self, "length", def.get("length_cells", 8))) * Grid.CELL
	var cs := CollisionShape2D.new()
	cs.shape = PartFactory.make_shape(def)
	add_child(cs)
	queue_redraw()


func period_s() -> float:
	var g := float(ProjectSettings.get_setting("physics/2d/default_gravity", 980.0))
	return TAU * sqrt(length_px / g)


func on_attach(sim: Node) -> void:
	# The rod hangs straight down at rot 0; the placement rotation swings it out.
	_start_angle = global_rotation
	var script: Script = load("res://scripts/parts/ball.gd")
	var b: Node2D = script.new()
	b.position = global_position + Vector2(0, length_px).rotated(_start_angle)
	bob = sim.add_extra_part(b, "bob", self)
	rotation = 0.0  # the pivot itself does not turn
	var j := PinJoint2D.new()
	j.position = global_position
	sim._links.add_child(j)
	j.node_a = j.get_path_to(self)
	j.node_b = j.get_path_to(bob)
	j.disable_collision = true
	queue_redraw()


func set_running(p_running: bool) -> void:
	running = p_running
	swings = 0
	_last_side = 0


func _physics_process(_delta: float) -> void:
	if bob == null:
		return
	queue_redraw()
	if not running:
		return
	var dx := bob.global_position.x - global_position.x
	var side := 1 if dx > 2.0 else (-1 if dx < -2.0 else 0)
	if side != 0:
		if _last_side != 0 and side != _last_side:
			swings += 1
		_last_side = side


func snapshot() -> String:
	return "%s swings=%d" % [name, swings]


func set_ghost(g: bool) -> void:
	modulate.a = 0.45 if g else 1.0


func _draw() -> void:
	if bob != null:
		var p := to_local(bob.global_position)
		draw_line(Vector2.ZERO, p, Art.INK, 7.0)
		draw_line(Vector2.ZERO, p, Color("b7b2c9"), 3.0)
	Art.rect(self, Rect2(-24, -12, 48, 12), fill)
	Art.circle(self, Vector2.ZERO, 8.0, Color("5b5f73"), false)
	var t := "T %.2f s" % period_s()
	draw_string(ThemeDB.fallback_font, Vector2(-26, -18), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Art.INK)
