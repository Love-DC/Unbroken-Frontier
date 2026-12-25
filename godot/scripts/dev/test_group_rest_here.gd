extends SceneTree

## Actual context-menu clicks, with controlled tired and injured residents.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("GROUP_REST_HERE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUP_REST_HERE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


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


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-group-rest-here.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-group-rest-here-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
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
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var second_id := str(ids[1])
	var both: Array[String] = [first_id, second_id]
	var first: Node2D = game.call("_colonist_by_id", first_id)
	var second: Node2D = game.call("_colonist_by_id", second_id)
	var colony: Object = game.call("colony_object")
	for actor in [first, second]:
		game.call("_release_auto", actor)
		actor.call("stop")
		var id := str(actor.get("stable_id"))
		game.call("debug_set_energy", id, 60.0)
		game.call("debug_set_food", id, 100.0)
		colony.call("apply_damage", id, 10.0)
	var first_tile: Vector2i = first.call("world_tile")
	var second_tile: Vector2i = second.call("world_tile")
	game.call("_set_world_selection", both, first_id)
	var rows: Array = await open_actor(first)
	var row := row_index(rows, "group_rest_here")
	if not ck(row >= 0 and str(rows[row].get("label", "")).contains("2 人"),
			"right-click selected resident shows both eligible members, not a hidden primary action"):
		finish()
		return
	game.call("select_colonist", 0)
	var stale: Dictionary = game.call("execute_context_action", "group_rest_here")
	if not ck(not bool(stale.get("ok", false))
			and not bool(first.get("is_resting")) and not bool(second.get("is_resting")),
			"changing group membership rejects the stale offer"):
		finish()
		return
	await key(KEY_ESCAPE)
	game.call("_set_world_selection", both, first_id)
	rows = await open_actor(first)
	row = row_index(rows, "group_rest_here")
	game.call("debug_set_energy", second_id, 100.0)
	stale = game.call("execute_context_action", "group_rest_here")
	if not ck(row >= 0 and not bool(stale.get("ok", false))
			and not bool(first.get("is_resting")) and not bool(second.get("is_resting")),
			"changing eligibility with the same selected group also rejects the stale offer"):
		finish()
		return
	await key(KEY_ESCAPE)
	game.call("_set_world_selection", both, first_id)
	rows = await open_actor(first)
	row = row_index(rows, "group_rest_here")
	if row < 0:
		finish()
		return
	var label_ok := str(rows[row].get("label", "")).contains("1 人")
	await click_row(row)
	if not ck(label_ok and bool(first.get("is_resting")) and not bool(second.get("is_resting"))
			and first.call("world_tile") == first_tile and second.call("world_tile") == second_tile,
			"one eligible resident rests in place and the fully rested resident is untouched"):
		finish()
		return
	game.call("debug_set_energy", second_id, 60.0)
	rows = await open_actor(first)
	row = row_index(rows, "group_rest_here")
	if row < 0:
		finish()
		return
	await click_row(row)
	var first_health := float(colony.call("health_value", first_id))
	var second_health := float(colony.call("health_value", second_id))
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for frame in range(120):
		if float(colony.call("health_value", first_id)) > first_health \
				and float(colony.call("health_value", second_id)) > second_health:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(first.get("is_resting")) and bool(second.get("is_resting"))
		and float(colony.call("health_value", first_id)) > first_health
		and float(colony.call("health_value", second_id)) > second_health
		and first.call("world_tile") == first_tile and second.call("world_tile") == second_tile,
		"both selected wounded residents actually regain health without travel using the existing recovery rules")
	finish()
