extends SceneTree

## Controlled raw meat and stove, actual menu order, work, and meal output.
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
	print("COOK_RAW_MEAT %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_COOK_RAW_MEAT passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cook-raw-meat.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-cook-raw-meat-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Meat := preload("res://scripts/world/item_types.gd").ID_FOOD_RAW_MEAT
const Food := preload("res://scripts/world/food_config.gd")
const State := preload("res://scripts/world/colony_state.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const ACTION := "cook_raw_meat_once"


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}


func meals(tile: Vector2i) -> int:
	var result := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			result += int(game.call("ground_item_count", tile + Vector2i(x, y), Food.MEAL_ITEM_ID))
	return result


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
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	var bin := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if bin.is_empty() or stove.is_empty():
		finish()
		return
	var store_id := str(bin.id)
	var stove_id := str(stove.id)
	var stove_tile: Vector2i = stove.tile
	var interaction: Vector2i = colony.call("building_interact_tile", stove_id)
	var meat_stock: Dictionary = colony.call("add_storage", store_id, Meat, 1)
	var berry_stock: Dictionary = colony.call("add_storage", store_id, Food.FOOD_ITEM_ID, 2)
	var before: Dictionary = colony.call("serialize")
	var legacy := State.new()
	if not ck(int(meat_stock.get("accepted", 0)) == 1 and int(berry_stock.get("accepted", 0)) == 2
		and Food.restore_for(Meat) == 0.0 and Food.restore_for(Food.MEAL_ITEM_ID) > 0.0
		and legacy.deserialize(before) and legacy.production_recipe_of(stove_id) == Recipes.RECIPE_BERRY_MEAL
		and await choose_actor(actor, id), "ordinary unmarked save retains berry recipe; raw meat is not edible"):
		finish()
		return
	game.call("set_work_priority", id, "production", 4)
	var rows := await open_site(stove_tile)
	var row := row_index(rows, "production_4")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(stove_tile)
	row = row_index(rows, "production_toggle")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(stove_tile)
	if not ck(row_index(rows, ACTION) < 0 and int(colony.call("production_remaining", stove_id)) == 4
		and not bool(colony.call("production_enabled", stove_id))
		and str(colony.call("production_recipe_of", stove_id)) == Recipes.RECIPE_BERRY_MEAL,
		"existing paused berry order is not rebound"):
		finish()
		return
	row = row_index(rows, "discard_paused_batch")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(stove_tile)
	row = row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	var initial_meals := meals(interaction)
	await click_row(row)
	if not ck(str(colony.call("production_recipe_of", stove_id)) == Recipes.RECIPE_MEAT_MEAL
		and int(colony.call("production_remaining", stove_id)) == 1
		and bool(colony.call("production_enabled", stove_id))
		and int(colony.call("storage_total", store_id, Meat)) == 1, "actual click selects a finite meat order"):
		finish()
		return
	rows = await open_site(stove_tile)
	row = row_index(rows, "production_toggle")
	if row < 0:
		finish()
		return
	await click_row(row)
	var saved: Dictionary = colony.call("serialize")
	var resumed := State.new()
	if not ck(resumed.deserialize(saved) and resumed.production_recipe_of(stove_id) == Recipes.RECIPE_MEAT_MEAL
		and resumed.production_remaining(stove_id) == 1 and not resumed.production_enabled(stove_id)
		and not resumed.set_production_enabled(stove_id, true, 4).ok,
		"paused meat order round-trips without becoming a berry order or a larger bill"):
		finish()
		return
	rows = await open_site(stove_tile)
	row = row_index(rows, "production_toggle")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var really_carried := false
	for frame in 1500:
		var bag: Dictionary = colony.call("cargo_of", id)
		if str(actor.get("work_kind")) == "produce" and str(bag.get("item_type_id", "")) == Meat \
				and int(bag.get("count", 0)) == 1:
			really_carried = true
			break
		await process_frame
	if not ck(really_carried and int(colony.call("storage_total", store_id, Meat)) == 0
		and int(colony.call("storage_total", store_id, Food.FOOD_ITEM_ID)) == 2,
		"worker actually carries meat from pantry to stove without consuming berries"):
		finish()
		return
	for frame in 1800:
		if meals(interaction) == initial_meals + 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(meals(interaction) == initial_meals + 1 and not bool(colony.call("production_enabled", stove_id))
		and int(colony.call("production_remaining", stove_id)) == 0
		and str(colony.call("production_recipe_of", stove_id)) == Recipes.RECIPE_BERRY_MEAL
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and int(colony.call("storage_total", store_id, Food.FOOD_ITEM_ID)) == 2,
		"one edible cooked meal lands and future stove bills default to berries again")
	finish()
