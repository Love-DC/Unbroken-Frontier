extends SceneTree

## Windows-only measurement of async streaming during one fast camera return.
## Same gameplay stream, no tile/range/cache changes. Simulation is paused so
## animal/work/plant advances cannot be mistaken for streamer costs.
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Stream := preload("res://scripts/world/chunk_streamer.gd")
const Save := preload("res://scripts/world/world_save.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-camera-roundtrip"
const EDGE_COUNT := 7
const LEG_FRAMES := 14
const TILE_SPAN := Coords.CHUNK_SIZE * Coords.TILE_SIZE
const FRAME_LIMIT := 360
var world: Node
var hud: Node
var streamer: Object
var phase := 0
var origin := Vector2i.ZERO
var last_frame_us := 0
var entered_home_us := -1
var ready_home_us := -1
var min_home_ready := 9
var home_keys: Array[String] = []
var stale_return := 0
var stale_before_ready := 0
var marker_key := ""
var marker_gone := false
var prior_loaded := 0
var prior_active: Dictionary = {}
var bad_attribution := false
var idle_wall: Array[int] = []
var travel_wall: Array[int] = []
var return_wall: Array[int] = []
var stale_wall: Array[int] = []
var other_wall: Array[int] = []


func _initialize() -> void:
	_run.call_deferred()


func _refuse(stage: int) -> void:
	print("UF_CAMERA_ROUNDTRIP_REJECT stage=%d" % stage)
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
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-camera-roundtrip-") \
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



func _freeze_at_start() -> void:
	if current_scene != null and current_scene.has_method("session_slot"):
		current_scene.call("set_simulation_paused", true)


func _mark_dirty() -> bool:
	var pinned: Dictionary = streamer.get("_pinned")
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			var coord: Vector2i = origin + Vector2i(x, y)
			var key: String = Coords.chunk_key(coord)
			if pinned.has(key) or coord == origin:
				continue
			var pos: Vector2i = Coords.chunk_to_world_origin(coord) + Vector2i(8, 8)
			var drop: Dictionary = world.call("debug_add_ground_items", pos, "wood.log", 3)
			if bool(drop.get("ok", false)):
				marker_key = key
				return true
	return false


func _save_signatures() -> Dictionary:
	var active: Dictionary = streamer.get("_active")
	var rows: Array = []
	for key in home_keys:
		var data: Object = active.get(key, null) as Object
		if data == null:
			return {}
		rows.append([key, data.call("serialize_for_save")])
	var result: Dictionary = world.call("player_save")
	if not bool(result.get("ok", false)):
		return {}
	var session: Object = world.get("_session") as Object
	if session == null or not session.has_method("last_save_path"):
		return {}
	var raw: String = FileAccess.get_file_as_string(str(session.call("last_save_path")))
	var root_save: Variant = JSON.parse_string(raw)
	if not root_save is Dictionary or raw.is_empty():
		return {}
	var cold := Save.new(str(result.get("slot", "")))
	var restored: Dictionary = cold.load_world()
	if not bool(restored.get("ok", false)):
		return {}
	var modified: Array = (root_save as Dictionary).get("modified_chunks", [])
	var marker := false
	for row: Dictionary in modified:
		marker = marker or str(row.get("key", "")) == marker_key
	if not marker or not marker_gone:
		return {}
	return {"home": JSON.stringify(rows, "", true, true).sha256_text(),
		"save": raw.sha256_text(), "modified": modified.size()}


func _home_ready_count() -> int:
	var active: Dictionary = streamer.get("_active")
	var ready := 0
	for key in home_keys:
		if active.get(key, null) != null:
			ready += 1
	return ready


func _sample() -> void:
	var now: int = Time.get_ticks_usec()
	var elapsed: int = now - last_frame_us
	last_frame_us = now
	var active: Dictionary = streamer.get("_active")
	var loaded: int = int(streamer.get("_loaded_count"))
	var delta: int = loaded - prior_loaded
	prior_loaded = loaded
	var saw_stale := false
	if delta > 0:
		var add := 0
		var camera: Vector2i = streamer.call("_camera_chunk")
		var pinned: Dictionary = streamer.get("_pinned")
		for key in active:
			if prior_active.has(key):
				continue
			add += 1
			var data: Object = active[key] as Object
			var coord: Vector2i = data.coord
			if phase >= 2 and maxi(absi(coord.x - camera.x), absi(coord.y - camera.y)) > Stream.UNLOAD_RADIUS and not pinned.has(key):
				stale_return += 1
				stale_before_ready += int(ready_home_us < 0)
				saw_stale = true
		if add != delta:
			bad_attribution = true
	prior_active = active.duplicate()
	marker_gone = marker_gone or not active.has(marker_key)
	if phase == 0:
		idle_wall.append(elapsed)
	else:
		travel_wall.append(elapsed)
		min_home_ready = mini(min_home_ready, _home_ready_count())
	if phase >= 2:
		return_wall.append(elapsed)
		if saw_stale:
			stale_wall.append(elapsed)
		else:
			other_wall.append(elapsed)
		if streamer.call("_camera_chunk") == origin:
			if entered_home_us < 0:
				entered_home_us = now
			if ready_home_us < 0 and _home_ready_count() == 9:
				ready_home_us = now


func _percentile(values: Array[int], rank: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return values[clampi(ceili(values.size() * rank) - 1, 0, values.size() - 1)]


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
	if scene_changed.is_connected(_freeze_at_start):
		scene_changed.disconnect(_freeze_at_start)
	hud = world.get_node("HUD")
	world.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	streamer = world.get("_streamer")
	for _i in 600:
		if int(_stats().active_chunks) >= 49 and _is_settled(_stats()):
			break
		await process_frame
	await _frames(26)
	var start: Dictionary = _stats()
	origin = start.camera_chunk
	var start_world: Vector2 = world.call("camera_position")
	var zoom: float = float(world.call("camera_zoom"))
	var bounds: Object = streamer.get("_world_bounds")
	for x in range(-3, EDGE_COUNT + 4):
		for y in range(-3, 4):
			if bounds != null and not bool(bounds.call("contains_chunk", origin + Vector2i(x, y))):
				_refuse(2)
				return
	for x in range(-1, 2):
		for y in range(-1, 2):
			home_keys.append(Coords.chunk_key(origin + Vector2i(x, y)))
	if not _is_settled(start) or int(start.active_chunks) < 49 or _home_ready_count() != 9 or zoom <= 0.0:
		_refuse(2)
		return
	var world_time: float = float(world.call("simulation_time"))
	var fauna_before: Dictionary = streamer.call("fauna_stats")
	if not is_zero_approx(world_time) or int(fauna_before.get("ticks", -1)) != 0 or not _mark_dirty():
		_refuse(7)
		return
	prior_loaded = int(start.loaded)
	prior_active = (streamer.get("_active") as Dictionary).duplicate()
	last_frame_us = Time.get_ticks_usec()
	for _i in 32:
		await process_frame
		_sample()
	var far_world: Vector2 = start_world + Vector2(EDGE_COUNT * TILE_SPAN, 0)
	var drag_step: float = float(EDGE_COUNT * TILE_SPAN) / LEG_FRAMES
	var pointer: Vector2 = root.get_visible_rect().get_center()
	phase = 1
	_mouse_button(MOUSE_BUTTON_MIDDLE, true, pointer)
	for _i in LEG_FRAMES:
		_drag(drag_step, zoom)
		await process_frame
		_sample()
	if (world.call("camera_position") as Vector2).distance_to(far_world) > 1.0 \
			or streamer.call("_camera_chunk") != origin + Vector2i(EDGE_COUNT, 0):
		_refuse(3)
		return
	var turn: Dictionary = _stats()
	phase = 2
	for _i in LEG_FRAMES:
		_drag(-drag_step, zoom)
		await process_frame
		_sample()
	_mouse_button(MOUSE_BUTTON_MIDDLE, false, pointer)
	if (world.call("camera_position") as Vector2).distance_to(start_world) > 1.0 \
			or streamer.call("_camera_chunk") != origin \
			or not is_equal_approx(float(world.call("camera_zoom")), zoom):
		_refuse(4)
		return
	phase = 3
	for step in FRAME_LIMIT:
		await process_frame
		_sample()
		if step >= 23 and _is_settled(_stats()) and ready_home_us >= 0:
			break
	var end: Dictionary = _stats()
	var fauna_after: Dictionary = streamer.call("fauna_stats")
	if not _is_settled(end) or entered_home_us < 0 or ready_home_us < entered_home_us \
			or not bool(world.call("is_simulation_paused")) \
			or not is_equal_approx(float(world.call("simulation_time")), world_time) \
			or fauna_before.get("ticks") != fauna_after.get("ticks") \
			or int(end.get("generation_epoch", -1)) != int(start.get("generation_epoch", -2)) \
			or bad_attribution:
		_refuse(5)
		return
	if int(end.generated) <= int(start.generated) or int(turn.pending_chunks) + int(turn.op_queue_size) <= 0:
		_refuse(6)
		return
	var proof: Dictionary = _save_signatures()
	if proof.is_empty():
		_refuse(8)
		return
	var file: FileAccess = FileAccess.open("user://roundtrip_pair.json", FileAccess.WRITE)
	if file == null:
		_refuse(8)
		return
	proof["ready_us"] = ready_home_us - entered_home_us
	proof["stale_pre_ready"] = stale_before_ready
	proof["stale_return"] = stale_return
	proof["bypass"] = int(end.get("outdated_generated_cached", 0)) - int(start.get("outdated_generated_cached", 0))
	proof["return_p95_us"] = _percentile(return_wall, 0.95)
	proof["return_max_us"] = _percentile(return_wall, 1.0)
	proof["generated"] = int(end.generated) - int(start.generated)
	proof["loaded"] = int(end.loaded) - int(start.loaded)
	proof["turn_pending"] = int(turn.pending_chunks) + int(turn.op_queue_size)
	proof["home_min"] = min_home_ready
	file.store_string(JSON.stringify(proof))
	file.close()
	quit(0)
