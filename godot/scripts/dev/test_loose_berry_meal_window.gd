extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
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
	print("GROUND_SEED_AND_SOW %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUND_SEED_AND_SOW passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-loose-berry-meal.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-loose-berry-meal-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const BERRY := "food.berry"
const Plant := preload("res://scripts/world/plant_types.gd")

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
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var source := here + Vector2i(2, 0)
	for shift in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 2)]:
		var proposed: Vector2i = here + shift
		if int(game.call("tile_state", proposed)) == World.VISIBLE \
				and bool(game.call("is_tile_walkable", proposed)) \
				and not bool(game.call("has_ground_items", proposed)) \
				and other.call("world_tile") != proposed \
				and bool(game.call("_plan_adjacent", here, proposed, 4, 1024).get("ok", false)):
			source = proposed
			break
	var plots: Array[Vector2i] = []
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := here + Vector2i(dx, dy)
			if tile != here and tile != source and tile.distance_squared_to(source) <= 16 \
					and bool(game.call("_plantable_farm_tile", tile)) \
					and bool(game.call("_plan_adjacent", source, tile, 4, 1024).get("ok", false)):
				plots.append(tile)
	if plots.size() < 2:
		finish()
		return
	var first: Vector2i = plots[0]
	var second: Vector2i = plots[1]
	if int(game.call("mark_farm_rect", first, first, false)) != 1 \
			or int(game.call("mark_farm_rect", second, second, false)) != 1 \
			or not bool(game.call("_add_ground_items", source, BERRY, 2).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("set_sowing_paused", true)
	game.call("set_emergency_foraging", false)
	game.call("debug_set_food", id, 90.0)
	game.call("debug_set_food", other_id, 55.0)
	if not await choose_actor(actor, id):
		finish()
		return
	var rows: Array = await open_site(first)
	var row := row_index(rows, "fetch_seed_and_sow")
	if row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var seed_key: String = game.call("_ground_pickup_key", source)
	var food_key: String = game.call("_food_target_key", source)
	if not await choose_actor(other, other_id):
		finish()
		return
	rows = await open_site(source)
	if not ck(str(actor.get("work_kind")) == "sow_fetch" and str(scheduler.call("owner_of", seed_key)) == id
		and row_index(rows, "eat_ground_berry") < 0 and int(game.call("ground_item_count", source, BERRY)) == 2,
		"the named seed fetch keeps its physical ground berries out of the second resident's menu"):
		finish()
		return
	hud.call("close_context_menu")
	if not await choose_actor(actor, id):
		finish()
		return
	rows = await open_site(first)
	row = row_index(rows, "cancel_named_sow")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not await choose_actor(other, other_id):
		finish()
		return
	if not bool((game.call("_add_ground_items", source, "food.meal", 1) as Dictionary).get("ok", false)):
		finish()
		return
	rows = await open_site(source)
	row = row_index(rows, "eat_ground_berry")
	if not ck(row >= 0 and row_index(rows, "eat_ground_meal") >= 0 and str(scheduler.call("owner_of", seed_key)).is_empty(),
		"the same nearby pile offers separate raw berry and cooked meal actions after seed cancellation"):
		finish()
		return
	await click_row(row)
	if not ck(str(other.get("work_kind")) == "eat" and str(scheduler.call("owner_of", food_key)) == other_id
		and int(game.call("ground_item_count", source, BERRY)) == 2 and is_equal_approx(float(colony.call("food_value", other_id)), 55.0),
		"one visible right-click orders the selected resident; it neither grants nutrition nor deducts berries instantly"):
		finish()
		return
	var blocked: Dictionary = game.call("pickup_from_tile", id, source, 1, BERRY)
	var cooked: Dictionary = game.call("pickup_from_tile", id, source, 1, "food.meal")
	if not ck(not bool(blocked.get("ok", false)) and bool(cooked.get("ok", false))
		and int(game.call("ground_item_count", source, BERRY)) == 2 and str(scheduler.call("owner_of", food_key)) == other_id,
		"the reservation blocks a competing raw pickup but not the separate cooked food"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1100:
		if not bool(other.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(float(colony.call("food_value", other_id)) > 77.0 and float(colony.call("food_value", id)) < 91.0
		and int(game.call("ground_item_count", source, BERRY)) == 1
		and str(scheduler.call("owner_of", food_key)).is_empty(),
		"the selected resident really eats one berry without changing the other resident's nutrition")
	finish()
