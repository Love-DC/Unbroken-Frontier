extends SceneTree

## Diagnostic using actual engine frames and middle-drag input. The game runs
## the normal async streamer and ecology at 1x. No frame forcing or render switch.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-camera-frame-tail"
const PHASE_FRAMES := 96
const EDGE_COUNT := 3
const TILE_SPAN := Coords.CHUNK_SIZE * Coords.TILE_SIZE
const INPUT_TOLERANCE := 1.0

var world: Node
var hud: Node
var streamer: Object
var original_keys: Dictionary = {}
var admission: Dictionary = {}
var applications: Dictionary = {}
var crossing: Array[Vector2i] = []
var origin_chunk := Vector2i.ZERO
var last_chunk := Vector2i.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _refuse(stage: String) -> void:
	print("UF_CAMERA_TAIL refused=", stage)
	quit(1)


func _isolated() -> bool:
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves"):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-camera-frame-tail.").is_empty()
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-camera-frame-tail-") \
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


func _drag(world_step: float, zoom: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = root.get_visible_rect().get_center()
	event.global_position = event.position
	event.relative = Vector2(-world_step * zoom, 0.0)
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(event, true)


func _click_menu(name: String) -> bool:
	var control := current_scene.find_child(name, true, false) as BaseButton
	if control == null or not control.is_visible_in_tree() or control.disabled:
		return false
	for down in [true, false]:
		_mouse_button(MOUSE_BUTTON_LEFT, down, control.get_global_rect().get_center())
		await process_frame
	return true


func _remember_key(key: String, applied := false) -> void:
	if key.is_empty() or original_keys.has(key):
		return
	admission[key] = true
	if applied:
		applications[key] = true


func _observe_work(s: Dictionary) -> void:
	var chunk: Vector2i = s.camera_chunk
	if chunk != last_chunk:
		crossing.append(chunk)
		last_chunk = chunk
	# Fast jobs can be admitted and applied between observations, so take the
	# union of real pending records, queued applies and active chunks. Counters
	# and unchanged generation epoch independently reject lost or canceled work.
	for pending: Dictionary in (streamer.get("_pending") as Dictionary).values():
		_remember_key(str(pending.get("key", "")))
	for queued: Dictionary in streamer.get("_ops"):
		if queued.get("kind") == "apply":
			_remember_key(str(queued.get("key", "")))
	for key: String in _keys():
		_remember_key(key, true)


func _p(values: Array[float], percentile: float, bucket_ms := 5.0) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return clampi(int(floor(values[clampi(ceili(values.size() * percentile) - 1, 0, values.size() - 1)] / bucket_ms)), 0, 400)


func _measure(phase: String, limit: int, distance: float, zoom: float, observe: bool, settle: bool = false) -> Dictionary:
	var intervals: Array[float] = []
	var cpu: Array[float] = []
	var collection: Array[float] = []
	var apply_wall: Array[float] = []
	var no_apply_wall: Array[float] = []
	var slow := 0
	var slow_apply := 0
	var slow_generate := 0
	var slow_hud := 0
	var prior := _stats()
	var last := Time.get_ticks_usec()
	if distance != 0.0:
		_mouse_button(MOUSE_BUTTON_MIDDLE, true, root.get_visible_rect().get_center())
	for step in range(limit):
		if distance != 0.0:
			# Use a fixed displacement per measured frame, not elapsed-time-
			# dependent motion which would change work when a runner hiccups.
			var part := distance / float(limit)
			if phase == "local" and step >= limit / 2:
				part = -part
			_drag(part, zoom)
		await process_frame
		var now := Time.get_ticks_usec()
		var wall_ms := float(now - last) / 1000.0
		last = now
		var current := _stats()
		if observe:
			_observe_work(current)
		var applied := int(current.loaded) > int(prior.loaded) or int(current.tile_ops_last_frame) > 0
		var generated := int(current.generated) > int(prior.generated)
		var hud_pass := float(hud.get("_elapsed")) == 0.0
		prior = current
		intervals.append(wall_ms)
		cpu.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		if applied:
			apply_wall.append(wall_ms)
		else:
			no_apply_wall.append(wall_ms)
		if wall_ms >= 50.0:
			slow += 1
			slow_apply += int(applied)
			slow_generate += int(generated)
			slow_hud += int(hud_pass)
		collection.append(float(Time.get_ticks_usec() - now) / 1000.0)
		if settle and step >= 23 and _is_settled(current):
			break
	if distance != 0.0:
		_mouse_button(MOUSE_BUTTON_MIDDLE, false, root.get_visible_rect().get_center())
	return {"phase": phase, "samples": intervals.size(), "wall_p95_5ms": _p(intervals, 0.95),
		"wall_p99_5ms": _p(intervals, 0.99), "wall_max_5ms": _p(intervals, 1.0),
		"cpu_p95_5ms": _p(cpu, 0.95), "sample_cost_p95_qms": _p(collection, 0.95, 0.25),
		"stream_ops_p95_5ms": _p(apply_wall, 0.95), "without_stream_ops_p95_5ms": _p(no_apply_wall, 0.95),
		"stream_ops_frames": apply_wall.size(), "slow": slow, "slow_stream_ops": slow_apply,
		"slow_generate": slow_generate, "slow_hud": slow_hud}


func _run() -> void:
	if not _isolated() or change_scene_to_file(MENU) != OK:
		_refuse("profile_or_menu")
		return
	await _frames(30)
	if not await _click_menu("ColoniesButton"):
		_refuse("menu")
		return
	await _frames(8)
	if not await _click_menu("CreateColony"):
		_refuse("new_colony")
		return
	for _i in range(300):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if world == null or not world.has_method("session_slot") or bool(world.call("load_failed")):
		_refuse("world")
		return
	hud = world.get_node("HUD")
	hud.call("dismiss_guide")
	streamer = world.get("_streamer")
	for _i in range(600):
		if int(_stats().active_chunks) >= 49 and _is_settled(_stats()):
			break
		await process_frame
	await _frames(30)
	var start := _stats()
	var start_world: Vector2 = world.call("camera_position")
	var zoom := float(world.call("camera_zoom"))
	origin_chunk = start.camera_chunk
	last_chunk = origin_chunk
	if not _is_settled(start) or int(start.active_chunks) != 49 or world.call("colonist_ids").size() != 2 \
			or not is_equal_approx(float(world.call("player_simulation_speed")), 1.0) \
			or bool(world.call("is_simulation_paused")):
		_refuse("initial_work")
		return
	var bounds: Object = streamer.get("_world_bounds")
	for x in range(-3, EDGE_COUNT + 4):
		for y in range(-3, 4):
			var cell := origin_chunk + Vector2i(x, y)
			if bounds != null and not bool(bounds.call("contains_chunk", cell)):
				_refuse("route_bounds")
				return
			if x <= 3:
				original_keys[Coords.chunk_key(cell)] = true
	var warm := {}
	for key: String in _keys():
		warm[key] = true
	if warm != original_keys:
		_refuse("initial_keys")
		return
	var clock_start := float(world.call("simulation_time"))
	var idle := await _measure("idle", PHASE_FRAMES, 0.0, zoom, true)
	var local_start := _stats()
	var offset := start_world.x - float(origin_chunk.x * TILE_SPAN)
	var local_distance := 144.0 if offset < float(TILE_SPAN) / 2.0 else -144.0
	var local_drag := await _measure("local", PHASE_FRAMES, local_distance, zoom, true)
	var cold_start := _stats()
	if int(local_start.loaded) != int(start.loaded) or int(cold_start.loaded) != int(start.loaded) \
			or not crossing.is_empty() or not admission.is_empty() \
			or (world.call("camera_position") as Vector2).distance_to(start_world) > INPUT_TOLERANCE:
		_refuse("local_input")
		return
	var cold_drag := await _measure("cold_drag", PHASE_FRAMES, float(EDGE_COUNT * TILE_SPAN), zoom, true)
	var settle := await _measure("settle", 300, 0.0, zoom, true, true)
	var stop := _stats()
	var expected: Dictionary = {}
	for x in range(4, 4 + EDGE_COUNT):
		for y in range(-3, 4):
			expected[Coords.chunk_key(origin_chunk + Vector2i(x, y))] = true
	var route: Array[Vector2i] = []
	for x in range(1, EDGE_COUNT + 1):
		route.append(origin_chunk + Vector2i(x, 0))
	var end_world: Vector2 = world.call("camera_position")
	if crossing != route or end_world.distance_to(start_world + Vector2(EDGE_COUNT * TILE_SPAN, 0)) > INPUT_TOLERANCE \
			or not is_equal_approx(float(world.call("camera_zoom")), zoom):
		_refuse("cold_input")
		return
	if not _is_settled(stop) or admission != expected or applications != expected \
			or int(stop.loaded) - int(cold_start.loaded) != expected.size() \
			or int(stop.generated) - int(cold_start.generated) != expected.size() \
			or int(stop.generation_epoch) != int(cold_start.generation_epoch) \
			or int(stop.stale_results_dropped) != int(cold_start.stale_results_dropped) \
			or int(stop.cache_hits) != int(cold_start.cache_hits) or int(stop.disk_hits) != int(cold_start.disk_hits):
		_refuse("cold_work")
		return
	if not is_equal_approx(float(world.call("player_simulation_speed")), 1.0) \
			or float(world.call("simulation_time")) <= clock_start or bool(world.call("is_simulation_paused")):
		_refuse("speed")
		return
	print("UF_CAMERA_TAIL matched=1 edges=3 cold_generated=21 cold_applied=21")
	for record: Dictionary in [idle, local_drag, cold_drag, settle]:
		print("UF_CAMERA_TAIL_PHASE ", JSON.stringify(record, "", true))
	quit(0)
