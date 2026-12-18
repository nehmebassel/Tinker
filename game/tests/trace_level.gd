extends SceneTree
## Debug helper for building test levels (PHYSICS fork). Prints the snapshot of chosen parts
## every N ticks while a level runs headless:
##   godot --headless --fixed-fps 60 --path game -s res://tests/trace_level.gd -- --level=res://levels/tests/t_x.json --every=20 --parts=3,5

func _init() -> void:
	var path := ""
	var every := 20
	var only: Array = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			path = a.substr(8)
		elif a.begins_with("--every="):
			every = int(a.substr(8))
		elif a.begins_with("--parts="):
			for s in a.substr(8).split(","):
				only.append(int(s))
	_run.call_deferred(path, every, only)


func _run(path: String, every: int, only: Array) -> void:
	var level := LevelData.load_from_file(path)
	var sim := Simulation.new()
	root.add_child(sim)
	sim.load_level(level)
	sim.set_player_parts(level.reference_solution)
	var done := [false, ""]
	sim.finished.connect(func(o): done[0] = true; done[1] = "%s ticks=%d" % [o["result"], o["ticks"]])
	sim.start()
	if sim.optics != null:
		for seg in sim.optics.segments:
			print("ray %s -> %s mask=%d" % [seg["a"].round(), seg["b"].round(), seg["mask"]])
	var t := 0
	while not done[0] and t < 2000:
		await physics_frame
		t += 1
		if t % every == 0:
			var line := "t=%d" % t
			for i in sim.parts.size():
				if only.is_empty() or i in only:
					var q: Node = sim.parts[i]
					line += " | " + q.snapshot()
					if q is RigidBody2D:
						line += " [v=%.1f w=%.3f]" % [q.linear_velocity.length(), q.angular_velocity]
			print(line)
	print("END ", done[1])
	quit()
