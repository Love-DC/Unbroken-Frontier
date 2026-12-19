extends SceneTree

## Normal-window benchmark, no product changes or fixed FPS.
## Center-only wheel zoom; stable active keys prove chunks are already warm.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAMPLE_FRAMES := 128
const SPACING := 4
const ZOOM_STEP := 1.15
var world: Node
var center := Vector2.ZERO
var anchor := Vector2.ZERO
var low_zoom := 1.0


func _initialize() -> void:
	start.call_deferred()


func start() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-warm-zoom"]) or not isolated():
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		quit(1)
		return
	await frames(22)
	if not await click_menu("ColoniesButton"):
		quit(1)
		return
	await frames(8)
	if not await click_menu("CreateColony"):
		quit(1)
		return
	var limit := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < limit:
		if current_scene != null and current_scene.has_method("colony_object") and current_scene.call("colony_object") != null:
			world = current_scene
			break
		await process_frame
	if world == null or bool(world.call("load_failed")) or world.call("colonist_ids").size() != 2:
		quit(1)
		return
	var hud := world.get_node("HUD")
	await frames(24)
	var start_button := hud.find_child("GuideStartButton", true, false) as Button
	if start_button == null or not start_button.is_visible_in_tree():
		quit(1)
		return
	await click(start_button.get_global_rect().get_center())
	if bool(hud.call("guide_visible")) or not await wait_for_warm():
		print("UF_WARM_ZOOM_RESULT valid=0 lanes=0 stage=warmup")
		quit(1)
		return
	if not is_equal_approx(float(world.call("player_simulation_speed")), 1.0):
		quit(1)
		return
	center = root.get_visible_rect().get_center()
	anchor = world.call("camera_position")
	low_zoom = float(world.call("camera_zoom"))
	if low_zoom < 0.5 or low_zoom * pow(ZOOM_STEP, 4.0) >= 3.0:
		print("UF_WARM_ZOOM_RESULT valid=0 lanes=0 stage=zoomrange")
		quit(1)
		return
	var pointer := InputEventMouseMotion.new()
	pointer.position = center
	pointer.global_position = center
	root.push_input(pointer, true)
	print("UF_WARM_ZOOM_CONFIG fpscap=%d vsync=%d" % [Engine.max_fps, DisplayServer.window_get_vsync_mode()])
	var valid_lanes := 0
	world.call("set_simulation_paused", true)
	valid_lanes += int(await measure("P0", true, false, low_zoom))
	valid_lanes += int(await measure("P1", true, true, low_zoom))
	valid_lanes += int(await measure("P2", true, true, low_zoom))
	valid_lanes += int(await measure("P3", true, false, low_zoom))
	for _i in 4:
		wheel(true)
		await frames(4)
	var high: float = low_zoom * pow(ZOOM_STEP, 4.0)
	valid_lanes += int(await measure("H0", true, false, high))
	valid_lanes += int(await measure("H1", true, false, high))
	for _i in 4:
		wheel(false)
		await frames(4)
	world.call("set_simulation_paused", false)
	valid_lanes += int(await measure("R0", false, false, low_zoom))
	valid_lanes += int(await measure("R1", false, true, low_zoom))
	valid_lanes += int(await measure("R2", false, true, low_zoom))
	valid_lanes += int(await measure("R3", false, false, low_zoom))
	print("UF_WARM_ZOOM_RESULT valid=%d lanes=%d stage=done" % [int(valid_lanes == 10), valid_lanes])
	quit(0 if valid_lanes == 10 else 1)


func isolated() -> bool:
	if DirAccess.dir_exists_absolute("user://saves") or DisplayServer.get_name() == "headless" or DisplayServer.window_get_size() != Vector2i(900, 600):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-warm-zoom.").is_empty()
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows":
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var token := home.get_file().trim_prefix("uf-ci-warm-zoom-")
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home == OS.get_environment("UF_CI_WARM_ZOOM_PROFILE").replace("\\", "/").trim_suffix("/") \
		and home.is_absolute_path() and home == home.simplify_path() and home.get_file().begins_with("uf-ci-warm-zoom-") \
		and token.length() == 32 and token.is_valid_hex_number(false) \
		and profile.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

func frames(count: int) -> void:
	for _i in count:
		await process_frame


func click(point: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		root.push_input(e, true)
		await process_frame


func click_menu(name: String) -> bool:
	var b := current_scene.find_child(name, true, false) as BaseButton
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	await click(b.get_global_rect().get_center())
	return true


func wheel(up: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = center
	e.global_position = center
	e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	e.pressed = true
	e.factor = 1.0
	root.push_input(e, true)


func idle_stream(s: Dictionary) -> bool:
	return int(s.get("pending_chunks", -1)) == 0 and int(s.get("op_queue_size", -1)) == 0 \
		and int(s.get("active_chunks", 0)) > 0


func wait_for_warm() -> bool:
	var until := Time.get_ticks_msec() + 24000
	var settled := 0
	var last_loaded := -1
	while Time.get_ticks_msec() < until:
		await process_frame
		var s: Dictionary = world.call("get_streamer_stats")
		var count: int = int(s.get("loaded", -1))
		settled = settled + 1 if idle_stream(s) and count == last_loaded else 0
		if settled >= 40:
			return true
		last_loaded = count
	return false


func stat_delta(last: Dictionary, first: Dictionary, key: String) -> int:
	return int(last.get(key, 0)) - int(first.get(key, 0))


func percentile(values: Array[int], rank: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return values[clampi(ceili(rank * values.size()) - 1, 0, values.size() - 1)]


func measure(phase: String, paused: bool, with_wheel: bool, initial: float) -> bool:
	await frames(24)
	var engine_stream: Object = world.get("_streamer")
	var keys_before: Array = engine_stream.call("active_chunk_keys")
	keys_before.sort()
	var first: Dictionary = world.call("get_streamer_stats")
	var fg_first: Dictionary = world.call("get_fog_stats")
	var draw_first: Dictionary = world.call("get_tile_ops_stats")
	var sim_first: float = float(world.call("simulation_time"))
	var last := first
	var wall: Array[int] = []
	var wheel_wall: Array[int] = []
	var quiet_wall: Array[int] = []
	var draw_calls: Array[int] = []
	var objects: Array[int] = []
	var sampling: Array[int] = []
	var frames_over_33 := 0
	var max_ops := 0
	var total_ops := 0
	var stream_frames := 0
	var accepted := 0
	var previous_zoom: float = float(world.call("camera_zoom"))
	var zoom_floor := previous_zoom
	var zoom_peak := previous_zoom
	var camera_chunk: Vector2i = first.get("camera_chunk", Vector2i.ZERO)
	var valid: bool = idle_stream(first) and is_equal_approx(previous_zoom, initial) \
		and bool(world.call("is_simulation_paused")) == paused
	var start := Time.get_ticks_usec()
	for i in SAMPLE_FRAMES:
		var should_wheel: bool = with_wheel and i % SPACING == 0
		if should_wheel:
			var up := floori(float(i) / SPACING) % 8 < 4
			wheel(up)
			var z: float = float(world.call("camera_zoom"))
			var factor := ZOOM_STEP if up else 1.0 / ZOOM_STEP
			valid = valid and is_equal_approx(z, previous_zoom * factor)
			if not is_equal_approx(z, previous_zoom):
				accepted += 1
			previous_zoom = z
			zoom_floor = minf(z, zoom_floor)
			zoom_peak = maxf(z, zoom_peak)
		await process_frame
		var now := Time.get_ticks_usec()
		var frame_us := now - start
		start = now
		wall.append(frame_us)
		if should_wheel:
			wheel_wall.append(frame_us)
		else:
			quiet_wall.append(frame_us)
		frames_over_33 += int(frame_us >= 33333)
		var stats: Dictionary = world.call("get_streamer_stats")
		var pos: Vector2 = world.call("camera_position")
		var real_zoom: float = float(world.call("camera_zoom"))
		var loaded_change := stat_delta(stats, last, "loaded") != 0 or stat_delta(stats, last, "generated") != 0
		var observed_chunk: Vector2i = stats.get("camera_chunk", Vector2i.ZERO)
		var streamed: bool = loaded_change or not idle_stream(stats) or observed_chunk != camera_chunk
		stream_frames += int(streamed)
		valid = valid and not streamed and anchor.distance_to(pos) <= 0.01 and is_equal_approx(real_zoom, previous_zoom)
		var ops: int = int(stats.get("tile_ops_last_frame", 0))
		total_ops += ops
		max_ops = maxi(max_ops, ops)
		draw_calls.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		objects.append(int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)))
		last = stats
		sampling.append(Time.get_ticks_usec() - now)
	var keys_after: Array = engine_stream.call("active_chunk_keys")
	keys_after.sort()
	var fg_last: Dictionary = world.call("get_fog_stats")
	var draw_last: Dictionary = world.call("get_tile_ops_stats")
	var sim_last: float = float(world.call("simulation_time"))
	var generated := stat_delta(last, first, "generated")
	var loaded := stat_delta(last, first, "loaded")
	var unloaded := stat_delta(last, first, "unloaded")
	var refreshed := stat_delta(draw_last, draw_first, "view_refreshed")
	var fog := stat_delta(fg_last, fg_first, "total_newly_revealed")
	var sampling95 := percentile(sampling, 0.95)
	valid = valid and generated == 0 and loaded == 0 and unloaded == 0 and keys_before == keys_after
	valid = valid and ((sim_last == sim_first) if paused else (sim_last > sim_first))
	valid = valid and accepted == (32 if with_wheel else 0) and is_equal_approx(previous_zoom, initial)
	valid = valid and sampling95 < 3000
	print("UF_WARM_ZOOM_PHASE %s valid=%d n=%d wheel=%d zoom_lo=%d zoom_hi=%d p50=%d p95=%d p99=%d max=%d wheel95=%d quiet95=%d over33=%d sampler95=%d gen=%d load=%d unload=%d stream=%d tile_sum=%d tile_max=%d refresh=%d fog=%d draws50=%d objects95=%d" % [
		phase, int(valid), wall.size(), accepted, roundi(zoom_floor * 1000.0), roundi(zoom_peak * 1000.0),
		percentile(wall, 0.50), percentile(wall, 0.95), percentile(wall, 0.99), percentile(wall, 1.0),
		percentile(wheel_wall, 0.95), percentile(quiet_wall, 0.95), frames_over_33, sampling95,
		generated, loaded, unloaded, stream_frames, total_ops, max_ops, refreshed, fog,
		percentile(draw_calls, 0.50), percentile(objects, 0.95)])
	return valid
