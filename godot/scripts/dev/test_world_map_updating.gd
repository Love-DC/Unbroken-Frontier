extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("MAP_UPDATING %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_MAP_UPDATING passed=%d total=%d" % [passed, total])
	quit(0 if total == 7 and passed == total else 1)

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-map-updating.") == "" \
			or DisplayServer.window_get_size() != Vector2i(900, 600) or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "official menu creates a clean colony"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	await frames(75)
	await key(KEY_M)
	var canvas := hud.find_child("MapCanvas", true, false) as Control
	if canvas == null:
		finish()
		return
	var label := canvas.find_child("MapUpdatingStatus", true, false) as Label
	if not check(canvas.is_visible_in_tree() and label != null, "normal map has the paint-status label"):
		finish()
		return
	# Freeze only the canvas renderer. Explicitly run its existing budget to distinguish
	# pending and complete states, independent of renderer speed or dropped frames.
	canvas.set_process(false)
	for i in 20:
		canvas.call("step_render")
	check(not label.is_visible_in_tree(), "completed texture hides the temporary label")
	var memory: Object = game.call("map_memory")
	var near := Vector2i(32767, 32767)
	var start: Vector2 = game.call("camera_position")
	var center := World.world_pos_to_tile(start)
	for offset in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)]:
		if bool(memory.call("is_explored", center + offset)):
			near = center + offset
			break
	if near.x == 32767:
		finish()
		return
	var area: Rect2 = canvas.call("map_rect")
	var bounds: Rect2i = canvas.call("bounds")
	var old_span: int = int(canvas.call("span"))
	var point := canvas.get_global_rect().position + area.position \
		+ (Vector2(near - bounds.position) + Vector2(0.5, 0.5)) * area.size / float(old_span)
	await click(point, MOUSE_BUTTON_WHEEL_DOWN)
	check(int(canvas.call("span")) > old_span and label.is_visible_in_tree() and label.text == "Updating map...",
		"real wheel zoom shows temporary status while the new view is pending")
	await click(point)
	check(canvas.is_visible_in_tree() and game.call("camera_position") == start,
		"clicking researched land while pending never moves the camera")
	for i in 20:
		canvas.call("step_render")
	check(not label.is_visible_in_tree(), "new texture completion hides the status")
	await click(point)
	check(not hud.call("world_map_open") and World.world_pos_to_tile(game.call("camera_position")) == near,
		"same click after completion still visits known land")
	finish()
