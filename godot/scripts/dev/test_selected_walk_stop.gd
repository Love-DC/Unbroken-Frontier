extends SceneTree

## Native stop-menu actions with isolated movement and manual-work fixtures.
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
	print("SELECTED_WALK_STOP %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SELECTED_WALK_STOP passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-selected-walk-stop.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-selected-walk-stop-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func stage_formation(ids: Array[String], origin: Vector2i) -> bool:
	for offset: Vector2i in [Vector2i(4, 1), Vector2i(1, 4), Vector2i(-4, 1), Vector2i(0, -4), Vector2i(4, 3)]:
		var planned: Dictionary = game.call("command_formation_move", ids, origin + offset)
		if (planned.get("destinations", {}) as Dictionary).size() == 2:
			return true
	return false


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
	var home: Vector2i = first.call("world_tile")
	for actor in [first, second]:
		game.call("_release_auto", actor)
		actor.call("stop")
	game.call("_set_world_selection", both, first_id)
	if not stage_formation(both, home):
		finish()
		return
	var rows: Array = await open_actor(first)
	var row := row_index(rows, "stop_selected_walk")
	if not ck(row >= 0 and str(rows[row].get("label", "")).contains("2 人")
			and row_index(rows, "stop_selected_tactical_move") < 0,
			"right-click a selected resident offers a civilian stop for both walking residents, not tactical hold"):
		finish()
		return
	var leg: Array = (first.get("path_tiles") as Array).duplicate()
	var goal: Vector2i = first.get("path_goal_tile")
	var end: Vector2 = first.get("path_goal_world")
	var reissued := bool(first.call("command_path", leg, end, goal))
	var stale: Dictionary = game.call("execute_context_action", "stop_selected_walk")
	if not ck(reissued and not bool(stale.get("ok", false))
			and bool(first.get("has_move_target")) and bool(second.get("has_move_target"))
			and first.get("path_goal_tile") == goal,
			"a freshly issued walk to the exact same destination cannot be stopped by the old menu"):
		finish()
		return
	await key(KEY_ESCAPE)
	game.call("select_colonist", 0)
	var queued := false
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(-2, 0), Vector2i(3, 3)]:
		game.call("_enqueue_walk_waypoint", home + offset)
		var queue: Dictionary = game.get("_walk_waypoints")
		if queue.has(first_id):
			queued = true
			break
	rows = await open_actor(first)
	row = row_index(rows, "stop_selected_walk")
	if row < 0 or not queued:
		finish()
		return
	var second_goal: Vector2i = second.get("path_goal_tile")
	await click_row(row)
	var after_queue: Dictionary = game.get("_walk_waypoints")
	if not ck(not bool(first.get("has_move_target")) and not after_queue.has(first_id)
			and bool(second.get("has_move_target")) and second.get("path_goal_tile") == second_goal,
			"single selection stops its real active walk and discards its queue without touching the unselected resident"):
		finish()
		return
	game.call("_set_world_selection", both, first_id)
	if not stage_formation(both, home):
		finish()
		return
	rows = await open_actor(first)
	row = row_index(rows, "stop_selected_walk")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(not bool(first.get("has_move_target")) and not bool(second.get("has_move_target"))
			and str(game.call("combat_mode", first_id)).is_empty() and str(game.call("combat_mode", second_id)).is_empty(),
			"one actual group action stops both ordinary walks without leaving either resident in combat mode"):
		finish()
		return
	if not stage_formation(both, home):
		finish()
		return
	leg = (first.get("path_tiles") as Array).duplicate()
	goal = first.get("path_goal_tile")
	end = first.get("path_goal_world")
	const WORK_CLAIM := "chop:pause-control-fixture"
	var work_set := bool(first.call("command_work_path", leg, end, goal, "chop",
		goal + Vector2i.RIGHT, "", "", 4096, "manual"))
	if not work_set or not bool(game.call("_claim_manual", first_id, WORK_CLAIM)):
		finish()
		return
	rows = await open_actor(first)
	row = row_index(rows, "stop_selected_walk")
	if row < 0:
		finish()
		return
	var shows_one := str(rows[row].get("label", "")).contains("1 人")
	await click_row(row)
	var claims: Dictionary = game.get("_manual_claims")
	ck(shows_one and not bool(second.get("has_move_target"))
		and bool(first.get("has_work_target")) and bool(first.get("has_move_target"))
		and str(first.get("work_kind")) == "chop" and first.get("path_goal_tile") == goal
		and claims.get(first_id) == WORK_CLAIM,
		"mixed group stops only the civilian walker, preserving a named work approach and reservation")
	finish()
