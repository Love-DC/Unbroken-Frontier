extends SceneTree

## Windows-only evidence: normal colony startup; measured right-clicks enter the
## Godot native window queue from a separate process. No product changes.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Explore = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAMPLES := 64
const CAL_ROUNDS := 9
var world: Node
var hud: Node
var streamer: Object
var target := Vector2(-1.0, -1.0)
var target_tile := Vector2i.ZERO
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
	var hit: Dictionary = hud.get("_context_target")
	if hit.get("kind", "") != "tree" or hit.get("tile", Vector2i(12345, 12345)) != target_tile:
		return
	if (hud.call("context_menu_actions") as Array).is_empty() and (hud.call("context_menu_notes") as Array).is_empty():
		return
	paint_us = Time.get_ticks_usec()


func find_target() -> Vector2:
	var view: Rect2 = Rect2(220, 125, 460, 335)
	var original: Vector2 = world.call("camera_position")
	var tiles: Array = world.call("debug_active_tree_tiles")
	var ordered: Array[Vector2i] = []
	var anchor: Vector2i = Explore.world_pos_to_tile(original)
	for tile_v in tiles:
		var tile: Vector2i = tile_v
		if Vector2(tile - anchor).length() <= 15.0 and int(world.call("tile_state", tile)) == Explore.VISIBLE:
			ordered.append(tile)
	ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da: int = (a - anchor).length_squared()
		var db: int = (b - anchor).length_squared()
		if da == db:
			return a.y < b.y or (a.y == b.y and a.x < b.x)
		return da < db)
	var zoom: float = float(world.call("camera_zoom"))
	for pass_index in 2:
		for tile in ordered:
			var actual_world: Vector2 = Explore.tile_center_world(tile)
			var point: Vector2 = (root.get_canvas_transform() * actual_world).round()
			if pass_index == 1:
				# Fixture setup only: a natural, already-visible tree gets a
				# fixed unobscured input point. Never spawn or mutate a plant.
				world.call("debug_move_camera", original + (point - Vector2(609, 300)) / zoom)
				await frames(4)
				point = (root.get_canvas_transform() * actual_world).round()
			if view.has_point(point) and not bool(world.call("_world_pointer_blocks_selection", point)):
				var hit: Dictionary = world.call("world_hit_at_screen", point)
				if hit.get("kind", "") == "tree" and hit.get("tile", Vector2i.ZERO) == tile:
					target_tile = tile
					return point
			if pass_index == 1:
				world.call("debug_move_camera", original)
				await frames(4)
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
	stage = 10
	await frames(24)
	hud = world.get_node("HUD")
	hud.call("dismiss_guide")
	if bool(hud.call("guide_visible")):
		fail()
		return
	stage = 11
	if not await warm():
		fail()
		return
	stage = 12
	target = await find_target()
	if target.x < 0.0:
		fail()
		return
	stage = 13
	var viewport := root.get_visible_rect()
	if viewport.size != Vector2(900, 600) or not await warm():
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


