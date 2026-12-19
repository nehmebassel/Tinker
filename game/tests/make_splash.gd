# Renders the loading-screen image (boot splash) from the app icon, so the splash always matches the icon.
#   godot --headless --path game -s res://tests/make_splash.gd   (from the repo root)
# Writes res://assets/icons/splash.png (384 x 384, transparent outside the icon).
extends SceneTree

func _init() -> void:
	var svg := FileAccess.get_file_as_string("res://assets/icons/icon.svg")
	var img := Image.new()
	var err := img.load_svg_from_string(svg, 0.75)
	if err != OK:
		push_error("icon.svg did not load: %d" % err)
		quit(1)
		return
	err = img.save_png("res://assets/icons/splash.png")
	print("splash.png %dx%d (%d)" % [img.get_width(), img.get_height(), err])
	quit(0 if err == OK else 1)
