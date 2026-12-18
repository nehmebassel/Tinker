extends SceneTree
## Renders the art (WorldBackdrop per world, Cast poses) to PNGs for review.
## xvfb-run -a godot --path game --rendering-driver opengl3 --resolution 540x960 -s res://tests/art_shots.gd -- --out=DIR [--what=backdrops|cast]

var out := "user://art"
var what := "backdrops"


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
		elif a.begins_with("--what="):
			what = a.trim_prefix("--what=")
	OS.low_processor_usage_mode = false  # every frame draws, so frame_post_draw always fires
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _save(name: String) -> void:
	await _frames(3)
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join(name + ".png"))
	print("shot ", name)


func _run() -> void:
	var vs := root.get_visible_rect().size
	if what in ["backdrops", "all"]:
		for w in [1, 2, 3, 4, 5, 6, 7]:
			for seed_v in [w * 10 - 9, w * 10 - 4]:
				var holder := Node2D.new()
				root.add_child(holder)
				var bd := WorldBackdrop.make(w, seed_v)
				holder.add_child(bd)
				bd.set_building(seed_v % 2 == 1)
				var cam := Camera2D.new()
				holder.add_child(cam)
				var zoom := vs.x / 1180.0
				cam.zoom = Vector2(zoom, zoom)
				cam.position = Vector2(540, 720 + 40)
				cam.make_current()
				# A few sample "parts" so readability on the wash can be judged.
				var parts := Node2D.new()
				parts.draw.connect(func() -> void:
					Toon.circle(parts, Vector2(300, 400), 40, Color("ff5d73"), Color("1f1a2e"), 6)
					Toon.shape(parts, Toon.rect_pts(Rect2(200, 700, 480, 40)), Color("c98a4a"), Color("1f1a2e"), 6, 10)
					Toon.shape(parts, Toon.rect_pts(Rect2(760, 1200, 200, 160)), Color("6ec6ff"), Color("1f1a2e"), 6, 16))
				holder.add_child(parts)
				await _save("backdrop_w%d_l%d" % [w, seed_v])
				if seed_v == w * 10 - 4:
					bd.flash("win")
					await _frames(20)
					await _save("backdrop_w%d_win" % w)
				holder.queue_free()
				await _frames(2)
	if what in ["cast", "all"]:
		var bg := ColorRect.new()
		bg.color = Color("ffe2b0")
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		root.add_child(bg)
		var cast := Cast.new()
		root.add_child(cast)
		cast.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		cast.bottom_margin = 200.0
		for ev in ["start", "near_miss", "chain", "win", "lose", "idle"]:
			cast.react(ev)
			await _frames(40)
			await _save("cast_" + ev)
		cast.queue_free()
		bg.queue_free()
		await _frames(2)
	if what in ["menu", "all"]:
		var mb := WorkshopBg.new()
		root.add_child(mb)
		var lbl := Label.new()
		lbl.text = "Settings\nMenu text sits on this backdrop."
		lbl.add_theme_font_size_override("font_size", 40)
		lbl.add_theme_color_override("font_color", Color("1f1a2e"))
		lbl.position = Vector2(40, 200)
		root.add_child(lbl)
		await _save("menu_bg")
		mb.queue_free()
		lbl.queue_free()
		await _frames(2)
	if what in ["map", "all"]:
		# The map with worlds 1 solved (varied part counts, so 1 to 3 stars) and world 2 half done.
		# Uses the VM's own save file and resets it after.
		var app: Node = root.get_node("App")
		for n in range(1, 16):
			app.save.record_solve(n, 2 + (n % 4), 1000, [])
		var ws: Control = load("res://scenes/world_select.tscn").instantiate()
		root.add_child(ws)
		await _frames(10)
		var sc: ScrollContainer = ws.get("_scroll")
		var ch: float = (ws.get("_canvas") as Control).custom_minimum_size.y
		var k := 0
		for y in [0.0, 900.0, 1800.0, 2700.0, 3600.0, ch]:
			sc.scroll_vertical = int(y)
			await _frames(6)
			await _save("map_%d" % k)
			k += 1
		ws.queue_free()
		app.save.reset()
	quit(0)
