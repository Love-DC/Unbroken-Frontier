extends SceneTree

## Windows-only evidence: normal colony startup; measured right-clicks enter the
## Godot native window queue from a separate process. No product changes.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Explore = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAMPLES := 64
const CAL_ROUNDS := 9
const MIN_CONTEXT_ROW := "single_timber_priority"
var world: Node
var hud: Node
var streamer: Object
var target := Vector2(-1.0, -1.0)
var lat_root := ""
var stage := 0
var recording := false
var recv_us := -1
var paint_us := -1


class Observer extends Node:
	var measurement: Callable
	func _input(event: InputEvent) -> void:
		if measurement.is_valid():
			measurement.call(event)


func _initialize() -> void:
	run.call_deferred()


func fail() -> void:
	print("UF_CONTEXT_LATENCY_REJECT stage=%d" % stage)
	quit(1)


func put(file: String, payload: String) -> bool:
	var dst := lat_root.path_join(file)
	var tmp := dst + ".part"
	var fd := FileAccess.open(tmp, FileAccess.WRITE)
	if fd == null:
		return false
	fd.store_string(payload)
	fd.close()
	return DirAccess.rename_absolute(tmp, dst) == OK


func calibrate(phase: int) -> bool:
	if not put("cal-%d.ready" % phase, "1"):
		return false
	# Intentional tight polling only outside measurement, so a rendered frame is
	# not mistaken for clock-alignment uncertainty. Scratch files are atomic.
	var end := Time.get_ticks_usec() + 7000000
	for i in CAL_ROUNDS:
		var incoming := "cal-%d-%d.in" % [phase, i]
		var outgoing := "cal-%d-%d.out" % [phase, i]
		while not FileAccess.file_exists(lat_root.path_join(incoming)):
			if Time.get_ticks_usec() > end:
				return false
			OS.delay_usec(200)
		var at := Time.get_ticks_usec()
		if not put(outgoing, str(at)):
			return false
	return true


func record_native(event: InputEvent) -> void:
	if not recording or not event is InputEventMouseButton:
		return
	var mouse := event as InputEventMouseButton
	if mouse.pressed and mouse.button_index == MOUSE_BUTTON_RIGHT and 			mouse.position.distance_to(target) <= 1.5 and recv_us < 0:
		recv_us = Time.get_ticks_usec()


func record_paint() -> void:
	if not recording or recv_us < 0 or paint_us >= 0:
		return
	if not bool(hud.call("context_menu_open")):
		return
	var menu_rect: Rect2 = hud.call("context_menu_rect")
	if menu_rect.size.x <= 0.0 or menu_rect.size.y <= 0.0:
		return
	for row in hud.call("context_menu_actions") as Array:
		if (row as Dictionary).get("id", "") == MIN_CONTEXT_ROW:
			paint_us = Time.get_ticks_usec()
			break


func find_target() -> Vector2:
	var camera := root.get_camera_2d()
	if camera == null:
		return Vector2(-1, -1)
	var world_center := Explore.world_pos_to_tile(camera.global_position)
	for dy in range(-13, 14):
		for dx in range(-13, 14):
			var tile: Vector2i = world_center + Vector2i(dx, dy)
			var screen: Vector2 = (root.get_canvas_transform() * Explore.tile_center_world(tile)).round()
			if not Rect2(220, 125, 460, 335).has_point(screen) 					or bool(world.call("_world_pointer_blocks_selection", screen)):
				continue
			var payload: Dictionary = world.call("context_actions_at_screen", screen)
			if (payload.get("target", {}) as Dictionary).get("kind", "") != "tree":
				continue
			for row in payload.get("actions", []) as Array:
				if (row as Dictionary).get("id", "") == MIN_CONTEXT_ROW:
					return screen
	return Vector2(-1, -1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-context-latency"]) or not isolated():
		quit(2)
		return
	lat_root = ProjectSettings.globalize_path("user://latency-scratch")
	if DirAccess.dir_exists_absolute(lat_root) or DirAccess.make_dir_recursive_absolute(lat_root) != OK:
		fail()
		return
	if change_scene_to_file(MENU) != OK:
		fail()
		return
	await frames(24)
	if not await click_menu("ColoniesButton"):
		fail()
		return
	await frames(8)
	if not await click_menu("CreateColony"):
		fail()
		return
	var world_deadline := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < world_deadline:
		if current_scene != null and current_scene.has_method("colony_object") and current_scene.call("colony_object") != null:
			world = current_scene
			break
		await process_frame
	if world == null or bool(world.call("load_failed")):
		fail()
		return
	world.call("set_simulation_paused", true)
	streamer = world.get("_streamer") as Object
	stage = 1
	await frames(24)
	hud = world.get_node("HUD")
	var start := hud.find_child("GuideStartButton", true, false) as Button
	if start == null or not start.is_visible_in_tree():
		fail()
		return
	await click(start.get_global_rect().get_center())
	if not await warm():
		fail()
		return
	target = find_target()
	if target.x < 0.0:
		fail()
		return
	var viewport := root.get_visible_rect()
	if viewport.size != Vector2(900, 600):
		fail()
		return
	var observer := Observer.new()
	observer.measurement = record_native
	root.add_child(observer)
	RenderingServer.frame_post_draw.connect(record_paint)
	stage = 2
	var handle: int = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if handle == 0 or not put("window.ready", "%d %d" % [handle, OS.get_process_id()]) or not calibrate(0):
		fail()
		return
	var before: Dictionary = streamer.call("fauna_stats")
	var before_streaming: Dictionary = world.call("get_streamer_stats")
	var time_start: float = float(world.call("simulation_time"))
	stage = 3
	for i in SAMPLES:
		var simulate: bool = i >= 16 and i < 48
		world.call("set_simulation_paused", not simulate)
		await process_frame
		recv_us = -1
		paint_us = -1
		recording = true
		if not put("sample-%d.ready" % i, "%d %d %d" % [int(target.x), int(target.y), int(simulate)]):
			fail()
			return
		var deadline := Time.get_ticks_msec() + 3500
		while paint_us < 0:
			if Time.get_ticks_msec() >= deadline:
				fail()
				return
			await process_frame
		recording = false
		if not put("sample-%d.out" % i, "%d %d" % [recv_us, paint_us]):
			fail()
			return
		hud.call("close_context_menu")
	stage = 4
	var last: Dictionary = streamer.call("fauna_stats")
	var end_streaming: Dictionary = world.call("get_streamer_stats")
	var elapsed: float = float(world.call("simulation_time")) - time_start
	var slices: int = int(last.get("slices_total", 0)) - int(before.get("slices_total", 0))
	var fa_ticks: int = int(last.get("ticks", 0)) - int(before.get("ticks", 0))
	if elapsed < 4.0 or slices < 24 or fa_ticks < 4 			or int(end_streaming.get("generated", -1)) != int(before_streaming.get("generated", -2)) 			or int(end_streaming.get("unloaded", -1)) != int(before_streaming.get("unloaded", -2)):
		fail()
		return
	if not calibrate(1) or not put("game.done", "%d %d %d" % [roundi(elapsed * 1000), fa_ticks, slices]):
		fail()
		return
	quit(0)


func warm() -> bool:
	var deadline := Time.get_ticks_msec() + 26000
	var steady := 0
	var prev := -1
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var sg: Dictionary = world.call("get_streamer_stats")
		var count: int = int(sg.get("loaded", -1))
		var warm_now: bool = int(sg.get("pending_chunks", -1)) == 0 and int(sg.get("op_queue_size", -1)) == 0 \
			and int(sg.get("active_chunks", 0)) >= 41
		steady = steady + 1 if warm_now and count == prev else 0
		if steady >= 36:
			return true
		prev = count
	return false


func isolated() -> bool:
	if DirAccess.dir_exists_absolute("user://saves") or DisplayServer.get_name() == "headless" or DisplayServer.window_get_size() != Vector2i(900, 600):
		return false
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows":
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var token := home.get_file().trim_prefix("uf-ci-context-latency-")
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home == OS.get_environment("UF_CI_CONTEXT_PROFILE").replace("\\", "/").trim_suffix("/") \
		and home.is_absolute_path() and home == home.simplify_path() and home.get_file().begins_with("uf-ci-context-latency-") \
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


