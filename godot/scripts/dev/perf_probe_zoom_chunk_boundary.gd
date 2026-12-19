extends SceneTree

## Diagnostic only: native Windows wheel input at a calibrated chunk boundary.
## Compare the first application draw and later draw gaps, not display latency.
const Coords := preload("res://scripts/world/chunk_coords.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-zoom-boundary"
const TILE_SPAN := Coords.CHUNK_SIZE * Coords.TILE_SIZE
const SAMPLE_FRAMES := 48
var world: Node
var hud: Node
var streamer: Object

func _initialize() -> void:
	_run.call_deferred()


func _refuse(stage: int) -> void:
	print("UF_ZOOM_BOUNDARY_REJECT stage=%d" % stage)
	quit(1)


func _isolated() -> bool:
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves"):
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-zoom-boundary-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func _stats() -> Dictionary:
	return world.call("get_streamer_stats")


func _keys() -> Array:
	return streamer.call("active_chunk_keys")


func _is_settled(s: Dictionary) -> bool:
	return int(s.pending_chunks) == 0 and int(s.op_queue_size) == 0


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _mouse_button(which: MouseButton, down: bool, target: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = which
	event.button_mask = (MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else MOUSE_BUTTON_MASK_LEFT) if down else 0
	event.pressed = down
	event.position = target
	event.global_position = target
	root.push_input(event, true)


func _click_menu(name: String) -> bool:
	var control := current_scene.find_child(name, true, false) as BaseButton
	if control == null or not control.is_visible_in_tree() or control.disabled:
		return false
	for down in [true, false]:
		_mouse_button(MOUSE_BUTTON_LEFT, down, control.get_global_rect().get_center())
		await process_frame
	return true



func _freeze_at_start() -> void:
	if current_scene != null and current_scene.has_method("session_slot"):
		current_scene.call("set_simulation_paused", true)


func _percentile(values: Array[int], rank: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return values[clampi(ceili(values.size() * rank) - 1, 0, values.size() - 1)]



func _wheel(point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_WHEEL_UP
	event.position = point
	event.global_position = point
	event.factor = 1.0
	event.pressed = true
	root.push_input(event, true)


func _capture(point: Vector2, origin: Vector2i, expect_cross: bool) -> Dictionary:
	var before: Dictionary = _stats()
	var viewport := root.get_visible_rect()
	var start := Time.get_ticks_usec()
	_wheel(point)
	if not is_equal_approx(float(world.call("camera_zoom")), 1.15):
		return {}
	var expected := origin + Vector2i.RIGHT if expect_cross else origin
	if Vector2i(_stats().camera_chunk) != expected:
		return {}
	var previous := start
	var prior_loaded := int(before.loaded)
	var gaps: Array[int] = []
	var apply_gaps: Array[int] = []
	var other_gaps: Array[int] = []
	var first := 0
	var apply_slow := 0
	var other_slow := 0
	for i in SAMPLE_FRAMES:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var gap := now - previous
		previous = now
		if i == 0:
			first = gap
		var stats: Dictionary = _stats()
		var loaded := int(stats.loaded)
		if i > 0:
			gaps.append(gap)
			if loaded > prior_loaded:
				apply_gaps.append(gap)
				apply_slow += int(gap >= 50000)
			else:
				other_gaps.append(gap)
				other_slow += int(gap >= 50000)
		prior_loaded = loaded
	var after: Dictionary = _stats()
	if root.get_visible_rect() != viewport or not is_zero_approx(float(world.call("simulation_time"))):
		return {}
	return {"first_us": first, "p95_us": _percentile(gaps, 0.95), "max_us": _percentile(gaps, 1.0),
		"apply_n": apply_gaps.size(), "apply_max_us": _percentile(apply_gaps, 1.0), "apply_slow": apply_slow,
		"other_p95_us": _percentile(other_gaps, 0.95), "other_slow": other_slow,
		"gen": int(after.generated) - int(before.generated), "load": int(after.loaded) - int(before.loaded),
		"evict": int(after.unloaded) - int(before.unloaded), "pending": int(after.pending_chunks)}


func _line(lane: int, stats: Dictionary) -> void:
	print("UF_ZOOM_BOUNDARY lane=%d first_us=%d p95_us=%d max_us=%d apply_n=%d apply_max_us=%d apply_slow=%d other_p95_us=%d other_slow=%d gen=%d load=%d evict=%d pending=%d" % [
		lane, stats.first_us, stats.p95_us, stats.max_us, stats.apply_n, stats.apply_max_us,
		stats.apply_slow, stats.other_p95_us, stats.other_slow, stats.gen, stats.load, stats.evict, stats.pending])


func _run() -> void:
	if not _isolated() or change_scene_to_file(MENU) != OK:
		_refuse(0)
		return
	await _frames(30)
	if not await _click_menu("ColoniesButton"):
		_refuse(0)
		return
	await _frames(8)
	scene_changed.connect(_freeze_at_start)
	if not await _click_menu("CreateColony"):
		_refuse(0)
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if world == null or not world.has_method("session_slot") or bool(world.call("load_failed")):
		_refuse(1)
		return
	hud = world.get_node("HUD")
	hud.call("dismiss_guide")
	world.call("set_simulation_paused", true)
	streamer = world.get("_streamer")
	var origin: Vector2i = _stats().camera_chunk
	var start_world: Vector2 = world.call("camera_position")
	var center := Vector2(float((origin.x + 1) * TILE_SPAN) - 10.0, start_world.y)
	world.call("debug_set_camera_zoom", 1.0)
	world.call("debug_move_camera", center)
	for _i in 600:
		if int(_stats().active_chunks) >= 49 and _is_settled(_stats()):
			break
		await process_frame
	await _frames(26)
	if not _is_settled(_stats()) or int(_stats().active_chunks) < 49 or _stats().camera_chunk != origin:
		_refuse(2)
		return
	var screen := root.get_visible_rect().get_center()
	await RenderingServer.frame_post_draw
	var control := await _capture(screen, origin, false)
	if control.is_empty() or int(control.gen) != 0 or int(control.load) != 0 or int(control.evict) != 0:
		_refuse(3)
		return
	_line(0, control)
	world.call("debug_set_camera_zoom", 1.0)
	world.call("debug_move_camera", center)
	await _frames(18)
	if not _is_settled(_stats()) or _stats().camera_chunk != origin:
		_refuse(4)
		return
	await RenderingServer.frame_post_draw
	var tested := await _capture(screen + Vector2(170, 0), origin, true)
	if tested.is_empty() or int(tested.load) < 1:
		_refuse(5)
		return
	_line(1, tested)
	quit(0)
