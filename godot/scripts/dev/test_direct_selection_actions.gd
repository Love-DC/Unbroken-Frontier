extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(point: Vector2, twice: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.position = point
		ev.global_position = point
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		ev.double_click = twice and down
		ev.pressed = down
		root.push_input(ev, true)
		await process_frame

func tap_f2() -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = KEY_F2
		ev.physical_keycode = KEY_F2
		ev.pressed = down
		root.push_input(ev, true)
		await process_frame
	await frames(2)

func menu_button(button_id: String) -> bool:
	var item := current_scene.find_child(button_id, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool) -> void:
	total += 1
	if ok:
		passed += 1
	print("DIRECT_SELECTION " + ("PASS" if ok else "FAIL"))

func finish() -> void:
	print("UF_DIRECT_SELECTION passed=%d total=%d" % [passed, total])
	quit(0 if total == 2 and passed == total else 1)

func run() -> void:
	if not Guard.exact_native_window("uf-direct-selection") or DirAccess.dir_exists_absolute("user://saves"):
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
	if not await menu_button("CreateColony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var game: Node = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	var hud: Node = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	var a_tile := Vector2i(-2, 0)
	var b_tile := Vector2i(2, 0)
	game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(a_tile))
	game.call("debug_move_colonist_keep_work", 1, World.tile_center_world(b_tile))
	(game.get("fog") as Object).call("refresh_visible")
	game.call("debug_move_camera", World.tile_center_world(Vector2i.ZERO))
	game.call("debug_set_camera_zoom", 2.0)
	await frames(12)
	# Exact known natural menu/scene; only positions and pause are controlled.
	var ids: Array = game.call("colonist_ids")
	var camera_before: Vector2 = game.call("camera_position")
	var canvas: Transform2D = root.get_canvas_transform()
	var a: Vector2 = canvas * World.tile_center_world(a_tile)
	var b: Vector2 = canvas * World.tile_center_world(b_tile)
	await click(b)
	await click(b, true)
	var actors: Node = game.get_node("Colonists")
	check(game.call("selected_colonist_ids") == ids and game.call("selected_colonist_id") == ids[1]
		and game.call("camera_position") == camera_before
		and not actors.get_child(0).get("has_move_target") and not actors.get_child(1).get("has_move_target"))
	await click(a)
	await tap_f2()
	var cycled: bool = game.call("selected_colonist_ids") == [ids[1]]
	hud.call("toggle_help")
	await tap_f2()
	check(cycled and hud.call("help_visible") and game.call("selected_colonist_ids") == [ids[1]]
		and game.call("camera_position") == camera_before)
	finish()
