extends SceneTree

## Private real-window same-chunk camera experiment. Identical ground/vision
## and input in A/B/B/A; pause control/time indicator intentionally differ.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-fauna-projection-paired"
const N := 96
const HALF := 48
const STEP := 1.5
const CHUNK_PX := Coords.CHUNK_SIZE * Coords.TILE_SIZE
class Collector extends RefCounted:
	var calls := 0
	var paired := 0
	var seen_archives := 0
	var true_count := 0
	var mismatch := 0
	var bad_cache := 0
	var ab := 0
	var ba := 0
	var old_ab := 0
	var new_ab := 0
	var old_ba := 0
	var new_ba := 0
	var detach := true
	var frame_old := 0
	var frame_new := 0
	var frame_peak_old := 0
	var frame_peak_new := 0

	func next_sample() -> int:
		if detach:
			return -1
		calls += 1
		if calls % 8 != 0:
			return -1
		return (calls / 8) % 4 / 2

	func record_pair(order: int, equal: bool, cache_same: bool, archive: bool, live: bool,
			old_us: int, new_us: int) -> void:
		paired += 1
		mismatch += int(not equal)
		bad_cache += int(not cache_same)
		true_count += int(live)
		seen_archives += int(archive)
		if order == 0:
			ab += 1
			old_ab += old_us
			new_ab += new_us
		else:
			ba += 1
			old_ba += old_us
			new_ba += new_us
		frame_old += old_us
		frame_new += new_us

	func end_frame() -> void:
		frame_peak_old = maxi(frame_peak_old, frame_old)
		frame_peak_new = maxi(frame_peak_new, frame_new)
		frame_old = 0
		frame_new = 0


var world: Node
var hud: Node
var stream: Object
var collector := Collector.new()
var actors: Array[Node2D] = []
var tiles: Array[Vector2i] = []
var visible: Array = []
var active: Array = []
var start := Vector2.ZERO
var zoom := 1.0
var profile: Dictionary = {}
var slot := ""


func _initialize() -> void:
	_run.call_deferred()


func _isolated() -> bool:
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves"):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-fauna-projection-paired.").is_empty()
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-fauna-projection-paired-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func _refuse(stage: String) -> void:
	collector.detach = true
	print("UF_PROJECTION_PAIR denied=", stage)
	quit(1)


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _mouse(which: MouseButton, down: bool, point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = which
	event.button_mask = (MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else MOUSE_BUTTON_MASK_LEFT) if down else 0
	event.pressed = down
	event.position = point
	event.global_position = point
	root.push_input(event, true)


func _click(point: Vector2) -> void:
	for down in [true, false]:
		_mouse(MOUSE_BUTTON_LEFT, down, point)
		await process_frame


func _menu(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if button == null or not button.is_visible_in_tree() or button.disabled:
		return false
	await _click(button.get_global_rect().get_center())
	return true


func _set_paused(paused: bool) -> bool:
	if bool(world.call("is_simulation_paused")) != paused:
		var rect: Rect2 = hud.call("time_control_button_rect", "pause")
		if not rect.has_area() or not root.get_visible_rect().has_point(rect.get_center()):
			return false
		await _click(rect.get_center())
	return bool(world.call("is_simulation_paused")) == paused


func _drag(world_step: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = root.get_visible_rect().get_center()
	event.global_position = event.position
	event.relative = Vector2(-world_step * zoom, 0.0)
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(event, true)


func _actor_tiles() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for actor: Node2D in actors:
		result.append(actor.call("world_tile"))
	return result


func _visible_keys() -> Array:
	var state: Object = world.call("map_memory")
	var keys: Array = state.call("visible_keys")
	keys.sort()
	return keys


func _steady(a: Dictionary, b: Dictionary) -> bool:
	return int(a.generated) == int(b.generated) and int(a.loaded) == int(b.loaded) \
		and int(a.unloaded) == int(b.unloaded) and a.camera_chunk == b.camera_chunk \
		and int(a.pending_chunks) == 0 and int(b.pending_chunks) == 0 \
		and int(a.op_queue_size) == 0 and int(b.op_queue_size) == 0


func _same_state() -> bool:
	var current_profile: Dictionary = world.get("work_settings").call("serialize")
	return _actor_tiles() == tiles and _visible_keys() == visible and stream.call("active_chunk_keys") == active \
		and str(world.call("session_slot")) == slot and current_profile == profile


func _lane(label: String, pause: bool, direction: float) -> Dictionary:
	collector.detach = true
	if not await _set_paused(pause):
		return {}
	await _frames(14)
	if not pause:
		# Quiet fast rigs can finish the camera path before fauna's 10-second
		# slice is due. Warm naturally and start near a boundary, not at a
		# fake clock/set-speed; comparative checks still share one real call.
		var clock := float(world.call("simulation_time"))
		var target := maxf(18.0, floorf(clock / 10.0) * 10.0 + 8.5)
		if clock > target:
			target += 10.0
		var deadline := Time.get_ticks_usec() + 90000000
		while float(world.call("simulation_time")) < target and Time.get_ticks_usec() < deadline:
			await process_frame
		if float(world.call("simulation_time")) < target:
			return {}
	if not _same_state():
		return {}
	collector = Collector.new()
	stream.set("_private_projection_pair", collector)
	var base: Dictionary = world.call("get_streamer_stats")
	var slices_start := int(stream.get("_fauna_slices_total"))
	var clock_start := float(world.call("simulation_time"))
	var stable := true
	var elapsed_path := 0.0
	collector.detach = false
	_mouse(MOUSE_BUTTON_MIDDLE, true, root.get_visible_rect().get_center())
	for tick in N:
		var move := direction * STEP if tick < HALF else -direction * STEP
		_drag(move)
		elapsed_path += move
		await process_frame
		collector.end_frame()
		var current: Dictionary = world.call("get_streamer_stats")
		var expected := start + Vector2(elapsed_path, 0)
		var at: Vector2 = world.call("camera_position")
		stable = stable and _steady(base, current) and int(current.tile_ops_last_frame) == 0 \
			and _actor_tiles() == tiles and at.distance_to(expected) < 1.0
	_mouse(MOUSE_BUTTON_MIDDLE, false, root.get_visible_rect().get_center())
	collector.detach = true
	stream.set("_private_projection_pair", null)
	var slices := int(stream.get("_fauna_slices_total")) - slices_start
	var clock_end := float(world.call("simulation_time"))
	if not stable or not _same_state() or not is_equal_approx(float(world.call("camera_zoom")), zoom) \
			or not is_equal_approx(float(world.call("player_simulation_speed")), 1.0) \
			or bool(world.call("is_simulation_paused")) != pause \
			or (not is_equal_approx(clock_end, clock_start) if pause else clock_end <= clock_start) \
			or (pause and (collector.calls != 0 or slices != 0)) or collector.mismatch != 0 or collector.bad_cache != 0 or collector.paired != floori(float(collector.calls) / 8.0):
		return {}
	return {"lane": label, "slices": slices, "queries": collector.calls,
		"paired": collector.paired, "archived": collector.seen_archives, "true_count": collector.true_count,
		"ab": collector.ab, "ba": collector.ba, "old_ab": collector.old_ab, "new_ab": collector.new_ab,
		"old_ba": collector.old_ba, "new_ba": collector.new_ba, "peak_old": collector.frame_peak_old,
		"peak_new": collector.frame_peak_new, "parity": 1, "cache": 1}


func _run() -> void:
	collector.detach = true
	if not _isolated() or change_scene_to_file(MENU) != OK:
		_refuse("profile_or_menu")
		return
	await _frames(30)
	if not await _menu("ColoniesButton"):
		_refuse("menu")
		return
	await _frames(8)
	if not await _menu("CreateColony"):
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
	stream = world.get("_streamer")
	hud = world.get_node("HUD")
	hud.call("dismiss_guide")
	var ids: Array = world.call("colonist_ids")
	if ids.size() != 2:
		_refuse("actors")
		return
	for id: String in ids:
		var actor: Node2D = world.call("_colonist_by_id", id)
		for job in Settings.KNOWN_JOBS:
			world.call("set_work_priority", id, job, 0)
		world.call("_release_auto", actor)
		actor.call("stop")
		actors.append(actor)
	for _i in range(600):
		var stats: Dictionary = world.call("get_streamer_stats")
		if int(stats.active_chunks) == 49 and _steady(stats, stats):
			break
		await process_frame
	await _frames(24)
	start = world.call("camera_position")
	zoom = float(world.call("camera_zoom"))
	tiles = _actor_tiles()
	visible = _visible_keys()
	active = stream.call("active_chunk_keys")
	profile = world.get("work_settings").call("serialize")
	slot = str(world.call("session_slot"))
	if slot.is_empty() or active.size() != 49 or visible.is_empty():
		_refuse("initial_state")
		return
	var local_x := fposmod(start.x, float(CHUNK_PX))
	var direction := 1.0 if local_x < float(CHUNK_PX) / 2.0 else -1.0
	var a := await _lane("a_running", false, direction)
	var b := await _lane("b_paused", true, direction)
	var c := await _lane("c_paused", true, direction)
	var d := await _lane("d_running", false, direction)
	for lane: Dictionary in [a, b, c, d]:
		if lane.is_empty():
			_refuse("lane_parity")
			return
		print("UF_PROJECTION_PAIR_LANE ", JSON.stringify(lane, "", true))
	if int(a.paired) + int(d.paired) < 2000 or int(a.slices) + int(d.slices) <= 0:
		_refuse("no_fauna_work")
		return
	print("UF_PROJECTION_PAIR matched=1 frames=96 unchanged_route=1 parity=1 exact_cache=1")
	quit(0)
