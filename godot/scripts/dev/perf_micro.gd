extends SceneTree

## One-off subsystem timing helper used while profiling. Prints UF_MICRO.

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var scene: Node = (load("res://scenes/game/colony_world.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	for i in 60:
		await process_frame
	var out: Dictionary = {}

	# Fog refresh cost (single call over the visible union).
	var fog: Object = scene.get("fog")
	out["fog_refresh_ms"] = _time_ms(func() -> void: fog.call("refresh_visible"), 20)

	# HUD refresh.
	var hud: Node = scene.get_node("HUD")
	if hud.has_method("refresh_now"):
		out["hud_refresh_ms"] = _time_ms(func() -> void: hud.call("refresh_now"), 20)

	# Controller per-frame helpers.
	out["sync_nav_bindings_ms"] = _time_ms(func() -> void: scene.call("_sync_navigation_bindings"), 20)
	out["sync_pins_ms"] = _time_ms(func() -> void: scene.call("_sync_simulation_pins"), 20)

	# Navigation searches from the colony centre to several distances.
	var starts: Array[Vector2i] = [Vector2i(1, 1), Vector2i(4, 4), Vector2i(8, 8)]
	var targets: Array[Vector2i] = [Vector2i(30, 10), Vector2i(60, 20), Vector2i(100, 40), Vector2i(140, 90)]
	if scene.has_method("find_path"):
		var rows: Array = []
		for s in starts:
			for t in targets:
				var times: Array[float] = []
				var ok: bool = false
				var expanded: int = 0
				for rep in 3:
					var t0: int = Time.get_ticks_usec()
					var r: Dictionary = scene.call("find_path", s, t)
					times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
					ok = bool(r.get("ok", false))
					expanded = int(r.get("expanded", 0))
				times.sort()
				rows.append({"from": [s.x, s.y], "to": [t.x, t.y], "ok": ok, "expanded": expanded, "ms_min": snappedf(times[0], 0.01), "ms_med": snappedf(times[1], 0.01)})
		out["find_path"] = rows

	# Tile repaint cost on the terrain view.
	var view: Object = scene.get_node("TileMapLayer")
	if view.has_method("refresh_tiles"):
		var tiles: Array = []
		for x in range(0, 32):
			tiles.append(Vector2i(x, 8))
		out["view_refresh_32tiles_ms"] = _time_ms(func() -> void: view.call("refresh_tiles", tiles), 10)

	# Streamer per-frame bookkeeping with no queued work.
	var streamer: Node = scene.get_node("ChunkStreamer")
	out["streamer_update_ranges_ms"] = _time_ms(func() -> void: streamer.call("_update_ranges", Vector2i(0, 0)), 10)

	print("UF_MICRO " + JSON.stringify(out))
	quit(0)


func _time_ms(fn: Callable, reps: int) -> float:
	var total: int = 0
	for i in reps:
		var t0: int = Time.get_ticks_usec()
		fn.call()
		total += Time.get_ticks_usec() - t0
	return snappedf(float(total) / float(reps) / 1000.0, 0.01)
