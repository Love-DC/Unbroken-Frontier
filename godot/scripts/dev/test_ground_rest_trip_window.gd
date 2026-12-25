extends SceneTree

## Native player-selected camping spot with ordinary walk, arrival, cancel and hunger.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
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
	print("GROUND_REST_TRIP %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUND_REST_TRIP passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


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


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-ground-rest-trip.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-ground-rest-trip-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Food := preload("res://scripts/world/food_config.gd")


func open_resident(actor: Node2D) -> Array:
	hud.call("close_context_menu")
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func choose_rest(actor: Node2D) -> bool:
	var row := row_index(await open_resident(actor), "choose_ground_rest")
	if row < 0:
		return false
	await click_row(row)
	return not str(game.get("_ground_rest_tool_actor")).is_empty()


func map_click(tile: Vector2i, button: MouseButton) -> void:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), button)


func next_ground(actor: Node2D, skip: Vector2i) -> Vector2i:
	var start: Vector2i = actor.call("world_tile")
	for distance in [3, 4, 2]:
		for offset in [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]:
			var tile: Vector2i = start + offset * distance
			if tile == skip:
				continue
			var id := str(actor.get("stable_id"))
			var plan: Dictionary = game.call("_ground_rest_trip_plan", id, tile)
			if plan.is_empty():
				continue
			game.call("debug_move_camera", World.tile_center_world(tile))
			await frames(8)
			var hit: Dictionary = game.call("world_hit_at_screen", point(tile))
			if hit.get("kind") == "tile" and hit.get("tile") == tile:
				return tile
	return Vector2i(999, 999)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-ground-rest-trip"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	for _frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", str(ids[1]))
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	if not bool(colony.call("set_energy_value", id, 50.0)):
		finish()
		return
	game.call("set_emergency_foraging", false)
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var missing := Vector2i(999, 999)
	var first := await next_ground(actor, missing)
	if first == missing:
		finish()
		return
	await map_click(first, MOUSE_BUTTON_RIGHT)
	if not ck(bool(actor.get("has_move_target")) and actor.get("path_goal_tile") == first \
			and str(actor.get("work_source")) != "chosen_ground_rest_travel" and not bool(hud.call("context_menu_open")),
			"ordinary right click still moves a tired worker directly without opening a camping choice"):
		finish()
		return
	actor.call("stop")
	if not await choose_rest(actor):
		finish()
		return
	await map_click(first, MOUSE_BUTTON_RIGHT)
	var right_cancelled := str(game.get("_ground_rest_tool_actor")).is_empty() and not bool(actor.get("has_move_target"))
	if not await choose_rest(actor):
		finish()
		return
	await key(KEY_ESCAPE)
	if not ck(right_cancelled and str(game.get("_ground_rest_tool_actor")).is_empty() \
			and not bool(actor.get("has_move_target")) and not bool(actor.get("is_resting")),
			"right click and Escape each cancel the explicit target mode without moving or resting"):
		finish()
		return
	if not await choose_rest(actor):
		finish()
		return
	await map_click(first, MOUSE_BUTTON_LEFT)
	if not ck(str(actor.get("work_source")) == "chosen_ground_rest_travel" and bool(actor.get("has_move_target")) \
			and actor.get("path_goal_tile") == first and not bool(actor.get("is_resting")) \
			and not bool(game.call("_visible_threat_near_rest", first)) \
			and not bool(other.get("is_resting")),
			"actual target click assigns exactly one path and gives no advance recovery"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for _frame in 800:
		if bool(actor.get("is_resting")):
			break
		await process_frame
	var arrived_energy: float = colony.call("energy_value", id)
	await frames(60)
	game.call("set_simulation_paused", true)
	if not ck(actor.call("world_tile") == first and bool(actor.get("is_resting")) \
			and float(colony.call("energy_value", id)) > arrived_energy and not bool(other.get("is_resting")),
			"the worker really walks to the selected square and only there recovers energy"):
		finish()
		return
	actor.call("stop_rest")
	var second := await next_ground(actor, first)
	if second == missing or not await choose_rest(actor):
		finish()
		return
	await map_click(second, MOUSE_BUTTON_LEFT)
	var row := row_index(await open_resident(actor), "cancel_ground_rest")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(not bool(actor.get("has_move_target")) and not bool(actor.get("is_resting")) \
			and actor.call("world_tile") == first and str(actor.get("work_source")) != "chosen_ground_rest_travel",
			"the actual cancel action stops the selected trip before reaching the camp"):
		finish()
		return
	if not await choose_rest(actor):
		finish()
		return
	await map_click(second, MOUSE_BUTTON_LEFT)
	var launched: bool = str(actor.get("work_source")) == "chosen_ground_rest_travel"
	colony.call("set_food_value", id, Food.SEEK_THRESHOLD - 1.0)
	game.call("set_simulation_paused", false)
	await frames(30)
	game.call("set_simulation_paused", true)
	ck(launched and not bool(actor.get("is_resting")) and not bool(actor.get("has_move_target")) \
		and actor.call("world_tile") != second and str(actor.get("work_source")) != "chosen_ground_rest_travel",
		"new urgent hunger aborts the actual camp trip instead of restoring energy or switching to a bed")
	finish()
