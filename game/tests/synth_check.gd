extends SceneTree
func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var bad := []
	for k in Audio.SLOTS:
		var t := Time.get_ticks_msec()
		var w := Synth.make(k)
		if w == null or w.data.size() < 200:
			bad.append(k)
		print("%s %d ms %d bytes" % [k, Time.get_ticks_msec() - t, w.data.size() if w else 0])
	print("TOTAL %d ms, bad=%s" % [Time.get_ticks_msec() - t0, bad])
	quit(0 if bad.is_empty() else 1)
