extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const INSIDE := Vector2i(-128, 3)
const OUTSIDE := Vector2i(-129, 3)
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, name: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", name)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func stage(fog_enabled: bool) -> Node:
	if not Launch.stage_new(root, {"uf.finite_world": true, "uf.fog_of_war": fog_enabled}).ok:
		return null
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		return null
	await frames(20)
	if current_scene == null or not current_scene.has_method("session_slot") or current_scene.load_failed():
		return null
	current_scene.get("simulation_clock").set_paused(true)
	var hud := current_scene.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	current_scene.pan_camera(Memory.tile_center_world(INSIDE) - current_scene.camera_position())
	await frames(10)
	return current_scene

func press(button: MouseButton, pos: Vector2, down: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.position = pos
	ev.global_position = pos
	ev.pressed = down
	Input.parse_input_event(ev)

func click(button: MouseButton, pos: Vector2) -> void:
	press(button, pos, true)
	await frames(3)
	press(button, pos, false)
	await frames(3)

func drag(button: MouseButton, mask: MouseButtonMask, from: Vector2, by: Vector2) -> void:
	press(button, from, true)
	await frames(3)
	var ev := InputEventMouseMotion.new()
	ev.position = from + by
	ev.global_position = ev.position
	ev.relative = by
	ev.button_mask = mask
	Input.parse_input_event(ev)
	await frames(4)
	press(button, from + by, false)
	await frames(3)

func open_map(world: Node) -> Control:
	var hud := world.get_node("HUD")
	var button := hud.find_child("MapButton", true, false) as BaseButton
	if not check(button != null and button.is_visible_in_tree(), "HUD map button visible"):
		return null
	await click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
	var canvas := hud.find_child("MapCanvas", true, false) as Control
	if not check(hud.world_map_open() and canvas != null and canvas.is_visible_in_tree(), "real HUD map visible"):
		return null
	return canvas

func cell_pixel(canvas: Control, tile: Vector2i) -> Vector2:
	var rect: Rect2 = canvas.call("map_rect")
	var box: Rect2i = canvas.call("bounds")
	return rect.position + (Vector2(tile - box.position) + Vector2(0.5, 0.5)) * rect.size / float(box.size.x)

func screen(canvas: Control, local: Vector2) -> Vector2:
	return canvas.get_global_transform_with_canvas() * local

func wait_texture(canvas: Control) -> bool:
	for _i in 120:
		if canvas.get("_texture") != null:
			return true
		await process_frame
	return false

func capture(home: String, name: String) -> void:
	var out := home.path_join(name)
	await RenderingServer.frame_post_draw
	if Guard.no_links(out) and not FileAccess.file_exists(out) and not DirAccess.dir_exists_absolute(out):
		root.get_texture().get_image().save_png(out)

func sample(home: String, fog_enabled: bool) -> void:
	var world := await stage(fog_enabled)
	if not check(world != null, "finite scene enters with fog " + str(fog_enabled)):
		return
	var hud := world.get_node("HUD")
	var mem: Object = world.map_memory()
	if not fog_enabled:
		for _i in 180:
			if mem.is_visible(INSIDE):
				break
			await process_frame
		check(mem.is_visible(INSIDE) and mem.get_remembered_terrain(INSIDE) >= 0, "inside edge chunk naturally resident")
	# Resident chunks finish on worker threads even with simulation paused.
	var streamer := world.get_node("ChunkStreamer")
	for _i in 240:
		if int(streamer.get_debug_stats().pending_chunks) == 0:
			break
		await process_frame
	await frames(12)
	var before: Dictionary = mem.serialize()
	var position: Vector2 = world.camera_position()
	var canvas := await open_map(world)
	if canvas == null:
		return
	if fog_enabled:
		var rect: Rect2 = canvas.call("map_rect")
		var anchor := rect.position + rect.size * Vector2(0.71, 0.42)
		var at := screen(canvas, anchor)
		var tile: Vector2i = canvas.call("tile_at", anchor)
		check(canvas.call("span") == 128, "initial span 128")
		await click(MOUSE_BUTTON_WHEEL_UP, at)
		var zoomed: Vector2i = canvas.call("tile_at", anchor)
		print("MAP WHEEL UP ", tile, " -> ", zoomed)
		check(canvas.call("span") == 64 and zoomed == tile, "wheel up preserves exact negative pointer tile")
		await click(MOUSE_BUTTON_WHEEL_UP, at)
		check(canvas.call("span") == 64 and canvas.call("tile_at", anchor) == zoomed, "min zoom clamped without drift")
		await click(MOUSE_BUTTON_WHEEL_DOWN, at)
		check(canvas.call("span") == 128 and canvas.call("tile_at", anchor) == zoomed, "wheel down preserves pointer tile")
		await click(MOUSE_BUTTON_WHEEL_DOWN, at)
		check(canvas.call("span") == 256 and canvas.call("tile_at", anchor) == zoomed, "widest span preserves pointer tile")
		var max_tile: Vector2i = canvas.call("tile_at", anchor)
		await click(MOUSE_BUTTON_WHEEL_DOWN, at)
		check(canvas.call("span") == 256 and canvas.call("tile_at", anchor) == max_tile, "max zoom clamped without drift")
		var old: Rect2i = canvas.call("bounds")
		await drag(MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MASK_RIGHT, at, Vector2(28, 19))
		check(canvas.call("bounds") != old and world.camera_position() == position, "right drag only pans map")
	if not check(await wait_texture(canvas), "map rendered before click"):
		return
	check(canvas.call("remembered_color", OUTSIDE) == Color.BLACK and not canvas.call("is_jump_allowed", OUTSIDE), "outside always black and non-clickable")
	check((canvas.call("remembered_color", INSIDE) != Color.BLACK) == (not fog_enabled)
		and canvas.call("is_jump_allowed", INSIDE) == (not fog_enabled), "inside unknown hidden with fog, resident visible with fog off")
	await capture(home, "map-anchor-%s-900.png" % ("fog-on" if fog_enabled else "fog-off"))
	await click(MOUSE_BUTTON_LEFT, screen(canvas, cell_pixel(canvas, OUTSIDE)))
	check(hud.world_map_open() and world.camera_position() == position, "click outside keeps map and world camera unchanged")
	var target := INSIDE + Vector2i(3, 0)
	await click(MOUSE_BUTTON_LEFT, screen(canvas, cell_pixel(canvas, target)))
	if fog_enabled:
		check(hud.world_map_open() and world.camera_position() == position, "click unknown inside refused with fog")
	else:
		check(not hud.world_map_open() and world.camera_position().is_equal_approx(Memory.tile_center_world(target)), "click resident inside moves camera and closes map")
	var after: Dictionary = mem.serialize()
	print("MAP MEMORY ", fog_enabled, " ", before.cells.size(), "→", after.cells.size(), " outside=", mem.has_observation(OUTSIDE))
	check(after == before and not mem.has_observation(OUTSIDE), "zoom, pan and visits never write exploration memory")
	if not fog_enabled and not hud.world_map_open():
		var at := Vector2(550, 280)
		var zoom: float = world.camera_zoom()
		await drag(MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_MASK_MIDDLE, at, Vector2(240, 0))
		check(Memory.world_pos_to_tile(world.camera_position()).x == INSIDE.x, "actual world middle drag clamps center at legal tile")
		await click(MOUSE_BUTTON_WHEEL_UP, at)
		check(world.camera_zoom() > zoom and Memory.world_pos_to_tile(world.camera_position()).x >= INSIDE.x, "real world zoom in stays within fixed boundary")
		await click(MOUSE_BUTTON_WHEEL_DOWN, at)
		check(is_equal_approx(world.camera_zoom(), zoom) and Memory.world_pos_to_tile(world.camera_position()).x >= INSIDE.x, "real world wheel restores zoom without leaving boundary")

func run() -> void:
	var home := Guard.exact_home("uf-map-anchor-player.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"] \
			or OS.get_environment("UF_MAP_QA_USER_DIR") != app or not Guard.safe_tree(app) \
			or DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists("user://saves"):
		printerr("MAP-ANCHOR-PLAYER refuses non-disposable rendered profile")
		quit(2)
		return
	await sample(home, true)
	await sample(home, false)
	print("MAP-ANCHOR-PLAYER %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
