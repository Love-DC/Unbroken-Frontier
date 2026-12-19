extends SceneTree

## Native resident selection, bed preference, cold Continue and auto-bed travel.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var cold := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BLUEPRINT_LOCATOR %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BLUEPRINT_LOCATOR phase=%s passed=%d total=%d" % ["cold" if cold else "new", passed, total])
	quit(0 if passed == total and total == 4 else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args not in [PackedStringArray(["--blueprint-locator"]), PackedStringArray(["--bed-pref-cold"])]:
		quit(2)
		return
	cold = args[0] == "--bed-pref-cold"
	if not Guard.exact_native_window("uf-blueprint-locator") or DirAccess.dir_exists_absolute("user://saves") != cold:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("NewGameButton" if cold else "ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("Load_colony_1" if cold else "CreateColony", current_scene):
		finish()
		return
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(110)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")

	var button := hud.find_child("FocusVisibleBlueprint", true, false) as Button
	hud.call("refresh_now")
	if not ck(button != null and not button.is_visible_in_tree(), "no blueprint means no locator"):
		finish()
		return
	var tile := here
	for delta: Vector2i in [Vector2i(2, 1), Vector2i(-2, 1), Vector2i(1, 2), Vector2i(-1, -2)]:
		var candidate := here + delta
		if int(game.call("tile_state", candidate)) != World.VISIBLE:
			continue
		var built: Dictionary = colony.call("place_blueprint", "wood_wall", candidate)
		if bool(built.get("ok", false)):
			tile = candidate
			break
	if tile == here:
		finish()
		return
	await mouse(await screen_site(here))
	var selected: Array = game.call("selected_colonist_ids")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", World.tile_center_world(tile + Vector2i(8, 5)))
	hud.call("refresh_now")
	await frames(5)
	var position := button.get_global_rect().get_center()
	if not ck(not selected.is_empty() and button.is_visible_in_tree() and root.get_visible_rect().has_point(position)
			and (game.call("camera_position") as Vector2).distance_to(World.tile_center_world(tile)) > 8.0,
			"visible blueprint exposes an on-screen button while the viewport is elsewhere"):
		finish()
		return
	await mouse(position)
	await frames(8)
	if not ck((game.call("camera_position") as Vector2).distance_to(World.tile_center_world(tile)) < 1.0
			and game.call("selected_colonist_ids") == selected and is_equal_approx(game.call("camera_zoom"), zoom),
			"actual button hit centers the scene on the visible blueprint without changing selection or zoom"):
		finish()
		return
	var fog: Object = game.get("fog")
	var state: Object = fog.get("state")
	state.call("clear_visible")
	hud.call("refresh_now")
	ck(int(game.call("tile_state", tile)) != World.VISIBLE and not button.is_visible_in_tree()
			and not bool(game.call("focus_first_visible_blueprint")),
			"remembered blueprint exposes no focus action and cannot move the camera")
	finish()
