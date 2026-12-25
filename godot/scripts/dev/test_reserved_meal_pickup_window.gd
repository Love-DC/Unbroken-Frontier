extends SceneTree

## Controlled two-resident food fixture; uses the real ground menu and eating clock.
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
	print("RESERVED_MEAL_PICKUP %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RESERVED_MEAL_PICKUP passed=%d total=%d" % [passed, total])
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


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-reserved-meal-pickup.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-reserved-meal-pickup-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const MEAL := "food.meal"
const ACTION := "eat_ground_meal"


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
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var other := str(ids[1])
	var other_actor: Node2D = game.call("_colonist_by_id", other)
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
	game.call("debug_set_food", id, 70.0)
	game.call("debug_set_food", other, 90.0)
	var scheduler: Object = game.get("scheduler")
	var streamer: Object = game.get("_streamer")
	var food_tile := here
	for offset in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3), Vector2i(2, -2)]:
		var tile: Vector2i = here + offset
		if int(game.call("tile_state", tile)) != World.VISIBLE or not bool(game.call("is_tile_walkable", tile)) \
				or not (game.call("building_at", tile) as Dictionary).is_empty() \
				or not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
			continue
		if (other_actor.call("world_tile") as Vector2i) == tile or bool(game.call("has_ground_items", tile)):
			continue
		food_tile = tile
		break
	if food_tile == here or not bool(game.call("_add_ground_items", food_tile, MEAL, 2).get("ok", false)) \
			or not await choose_actor(actor, id):
		finish()
		return
	var claim_key: String = game.call("_food_target_key", food_tile)
	var rows: Array = await open_site(food_tile)
	var row := row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(actor.get("work_kind")) == "eat" and str(scheduler.call("owner_of", claim_key)) == id
		and int(game.call("ground_item_count", food_tile, MEAL)) == 2,
		"native right-click reserves the physical meal for the named resident"):
		finish()
		return
	if not await choose_actor(other_actor, other):
		finish()
		return
	rows = await open_site(food_tile)
	var refused: Dictionary = game.call("command_selected_pickup", food_tile)
	if not ck(row_index(rows, "pickup") < 0 and row_index(rows, "pickup_cooked_meal") < 0
		and not bool(refused.get("ok", false)) and not bool(other_actor.get("has_work_target"))
		and str(scheduler.call("owner_of", claim_key)) == id,
		"the second resident receives no false pickup offer or wasted trip"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool((game.call("_add_ground_items", food_tile, "wood.log", 3) as Dictionary).get("ok", false)):
		finish()
		return
	rows = await open_site(food_tile)
	if not ck(str(game.call("pickup_item_type_at", food_tile)) == "wood.log"
		and row_index(rows, "pickup") >= 0 and row_index(rows, "pickup_cooked_meal") < 0,
		"other goods in a mixed pile remain eligible but the reserved meal is not offered"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool((streamer.call("remove_ground_items_at", food_tile, "wood.log", 3) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1000:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(game.call("ground_item_count", food_tile, MEAL)) == 1
		and float(colony.call("food_value", id)) > 95.0
		and (colony.call("cargo_of", other) as Dictionary).is_empty()
		and str(scheduler.call("owner_of", claim_key)).is_empty(),
		"the original owner actually eats one meal and releases the pile"):
		finish()
		return
	# Clear the original worker's sprite off the source after the real meal.
	game.call("teleport_colonist", 0, World.tile_center_world(here))
	rows = await open_site(food_tile)
	row = row_index(rows, "pickup")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if not bool(other_actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var cargo: Dictionary = colony.call("cargo_of", other)
	ck(str(cargo.get("item_type_id", "")) == MEAL and int(cargo.get("count", 0)) == 1
		and int(game.call("ground_item_count", food_tile, MEAL)) == 0,
		"the same second resident now picks up the actual remaining meal with a native click")
	finish()
