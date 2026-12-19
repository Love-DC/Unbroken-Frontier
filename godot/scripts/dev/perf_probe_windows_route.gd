extends "res://scripts/dev/perf_probe_camera_return_pair.gd"

## One disposable Windows profile to create the fixture. Copy it to a new
## isolated profile for every replay. Never write into an existing save.
const SLOT := "colony_1"
const NOTCHES := 6
const STEP := 16.0
const LEG := 208
const TURN := 80 + LEG
const HOME := TURN + LEG
const FINISH := HOME + 56
const HZ := 20.0

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var create := args == PackedStringArray(["--uf-route-create"])
	var stationary := args == PackedStringArray(["--uf-route-stationary"])
	var paused := args == PackedStringArray(["--uf-route-paused"])
	var profile := OS.get_environment("APPDATA").replace("\\", "/").simplify_path()
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var path := Save.new(SLOT).save_path()
	if not (create or paused or stationary or args == PackedStringArray(["--uf-route-live"])) \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-route-") \
			or profile != OS.get_environment("UF_ROUTE_PROFILE").replace("\\", "/") \
			or app.to_lower() != profile.path_join("Godot/app_userdata/Unbroken Frontier").to_lower() \
			or (create and DirAccess.dir_exists_absolute("user://saves")) or FileAccess.file_exists(path) == create:
		_refuse(0)
		return
	if change_scene_to_file(MENU) != OK:
		_refuse(1)
		return
	await _frames(30)
	scene_changed.connect(_freeze_at_start)
	if not await _click_menu("ColoniesButton") or not await _click_menu("CreateColony" if create else "Load_" + SLOT):
		_refuse(2)
		return
	for i in 600:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if world == null or not world.has_method("session_slot") or world.session_slot() != SLOT or world.load_failed():
		_refuse(3)
		return
	streamer = world.get("_streamer")
	world.get_node("HUD").dismiss_guide()
	for i in 900:
		if not world.actor_location_restore_pending() and int(_stats().active_chunks) >= 49 and _is_settled(_stats()):
			break
		await process_frame
	await _frames(60)
	var start := _stats()
	var pos: Vector2 = world.camera_position()
	if not world.is_simulation_paused() or world.simulation_time() != 0.0 or world.actor_location_restore_pending() \
			or int(start.active_chunks) != 49 or not _is_settled(start) or not is_equal_approx(world.camera_zoom(), 1.0):
		print("Unexpected start ", start.active_chunks, " ", pos, " ", world.simulation_time(), " ", world.camera_zoom())
		_refuse(4)
		return
	if create:
		if not world.player_save().ok:
			_refuse(5)
			return
		print("UF_ROUTE created ", FileAccess.get_sha256(path))
		quit()
		return
	var digest := FileAccess.get_sha256(path)
	print("UF_ROUTE start ", digest, " ", pos, " ", RenderingServer.get_video_adapter_name(), " paused=", paused)
	var center := root.get_visible_rect().get_center()
	var intervals: Array[int] = []
	var idle: Array[int] = []
	var zoom: Array[int] = []
	var middle: Array[int] = []
	var wheel_frames: Array[int] = []
	var ticks: Array[int] = []
	var changes: Array[int] = []
	var peak_zoom := 0.0
	var last_tick := int(streamer.get("_fauna_ticks"))
	var last_load := int(start.loaded)
	var last_unload := int(start.unloaded)
	var crossings := 0
	var chunk: Vector2i = start.camera_chunk
	var route_ok := true
	await RenderingServer.frame_post_draw
	world.set_simulation_paused(paused)
	var start_us := Time.get_ticks_usec()
	var last := start_us
	var step := 0
	var slices := 0
	var wheels := 0
	var restarts := 0
	var sim := 0.0
	# Dispatch the same queued input every 50 ms on the 1x simulation
	# timeline. A stalled draw can owe multiple inputs, never skip one.
	while step < FINISH and Time.get_ticks_usec() - start_us < 150000000:
		var before_wheels := wheels
		while step < FINISH and step <= floori(sim * HZ):
			if step >= 40 and step < 76 and (step - 40) % 6 == 0:
				_wheel(MOUSE_BUTTON_WHEEL_UP, center)
				wheels += 1
			if step == 80:
				peak_zoom = world.camera_zoom()
				if not stationary:
					_mouse_button(MOUSE_BUTTON_MIDDLE, true, center)
			if not stationary and step == TURN:
				route_ok = route_ok and world.camera_position().distance_to(pos + Vector2(LEG * STEP, 0)) < 0.1
			if not stationary and step >= 80 and step < HOME:
				# Focus loss cancels a real drag. Press again before the next
				# scheduled motion, without skipping or changing its distance.
				if not world.get("_camera_dragging"):
					_mouse_button(MOUSE_BUTTON_MIDDLE, true, center)
					restarts += 1
				_drag(STEP if step < TURN else -STEP, peak_zoom)
			if not stationary and step == HOME:
				_mouse_button(MOUSE_BUTTON_MIDDLE, false, center)
			if step >= HOME and (step - HOME) % 10 == 0:
				_wheel(MOUSE_BUTTON_WHEEL_DOWN, center)
				wheels += 1
			step += 1
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var gap := now - last
		last = now
		intervals.append(gap)
		if wheels != before_wheels:
			wheel_frames.append(gap)
		if stationary and world.camera_position().distance_to(pos) > 0.1:
			route_ok = false
		if step > 80 and step <= HOME and not is_equal_approx(world.camera_zoom(), peak_zoom):
			route_ok = false
		if step <= 40:
			idle.append(gap)
		elif step <= 80 or step > HOME:
			zoom.append(gap)
		else:
			middle.append(gap)
		var next_tick := int(streamer.get("_fauna_ticks"))
		if next_tick != last_tick and int(world.get("_fauna_last_stats").get("slices", 0)) > 0:
			ticks.append(gap)
			slices += int(world.get("_fauna_last_stats").slices)
		last_tick = next_tick
		var loaded := int(streamer.get("_loaded_count"))
		var unloaded := int(streamer.get("_unloaded_count"))
		if loaded != last_load or unloaded != last_unload:
			changes.append(gap)
		last_load = loaded
		last_unload = unloaded
		var next: Vector2i = streamer.call("_camera_chunk")
		if next != chunk:
			crossings += 1
			chunk = next
		sim = float(now - start_us) / 1000000.0 if paused else world.simulation_time()
		if world.is_simulation_paused() != paused or not is_equal_approx(world.player_simulation_speed(), 1.0):
			route_ok = false
	var end := _stats()
	print("UF_ROUTE end sim=", world.simulation_time(), " peak=", peak_zoom, " crossings=", crossings,
		" loaded=", end.loaded - start.loaded, " unloaded=", end.unloaded - start.unloaded, " generated=", end.generated - start.generated,
		" restarts=", restarts, " ticks=", last_tick, " slices=", slices, " pos=", world.camera_position(), " zoom=", world.camera_zoom())
	var stream_ok: bool = end.loaded - start.loaded == (0 if stationary else 69) \
		and end.unloaded - start.unloaded == (0 if stationary else 55) \
		and end.generated - start.generated == (0 if stationary else 42)
	if step != FINISH or not route_ok or wheels != 2 * NOTCHES or crossings != (0 if stationary else 12) or not is_equal_approx(peak_zoom, pow(1.15, NOTCHES)) \
			or world.camera_position().distance_to(pos) > 0.1 or not is_equal_approx(world.camera_zoom(), 1.0) \
			or not _is_settled(end) or not stream_ok or (ticks.is_empty() != paused) or digest != FileAccess.get_sha256(path):
		_refuse(6)
		return
	_report("all", intervals)
	_report("idle", idle)
	_report("zoom", zoom)
	_report("wheel_frames", wheel_frames)
	_report("hold" if stationary else "travel", middle)
	_report("with_slices", ticks)
	_report("with_stream", changes)
	quit()

func _wheel(button: MouseButton, center: Vector2) -> void:
	_mouse_button(button, true, center)
	_mouse_button(button, false, center)


func _report(label: String, times: Array[int]) -> void:
	var slow := 0
	var total := 0
	for us in times:
		slow += int(us > 100000)
		total += us
	print("UF_ROUTE ", label, " n=", times.size(), " p95_us=", _percentile(times, 0.95),
		" max_us=", _percentile(times, 1.0), " gt100=", slow, " total_us=", total)
