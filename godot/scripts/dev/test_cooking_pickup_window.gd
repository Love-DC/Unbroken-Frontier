extends SceneTree

## Real mixed-pile pickup and cooking at one controlled stove, using actual mouse actions.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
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
	print("COOKING_PICKUP %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_COOKING_PICKUP passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cooking-pickup.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-cooking-pickup-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Meat := preload("res://scripts/world/item_types.gd").ID_FOOD_RAW_MEAT
const Food := preload("res://scripts/world/food_config.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MOD := "garden.leaf_meal"
const CROP := "crop.tableleaf"
const MEAT_RECIPE := "meat_meal"
const MOD_ACTION := "alternate_recipe:" + MOD
const MEAT_ACTION := "alternate_recipe:" + MEAT_RECIPE
const Launch := preload("res://scripts/rules/world_launch.gd")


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


const Logs := preload("res://scripts/world/item_types.gd").ID_WOOD_LOG
const PICK := "pickup_cooking_ingredient"


func find_pile(here: Vector2i) -> Vector2i:
	for delta: Vector2i in [Vector2i(-2, 0), Vector2i(0, -2), Vector2i(-1, -2),
			Vector2i(-3, 0), Vector2i(-2, -2), Vector2i(0, 3)]:
		var tile := here + delta
		if int(game.call("tile_state", tile)) == World.VISIBLE and game.call("_colonist_on_tile", tile) == null \
				and not bool(game.call("has_ground_items", tile)) \
				and bool((game.call("_plan_direct", here, tile, 300) as Dictionary).get("ok", false)) \
				and game.call("building_at", tile).is_empty() and game.call("_painted_item_types", tile).is_empty():
			return tile
	return Vector2i(100000, 100000)


func _place_ground_stock(tile: Vector2i, item: String, count: int) -> bool:
	return bool(game.call("debug_add_ground_items", tile, item, count).get("ok", false))


func wait_cargo(colony: Object, id: String, item: String) -> bool:
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		var bag: Dictionary = colony.call("cargo_of", id)
		if bag.get("item_type_id") == item and int(bag.get("count", 0)) == 1:
			game.call("set_simulation_paused", true)
			return true
		await process_frame
	game.call("set_simulation_paused", true)
	return false


func close_menu() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = true
	root.push_input(key, true)
	await process_frame
	key.pressed = false
	root.push_input(key, true)
	await process_frame


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {"garden.tableleaf": true, MOD: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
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
	var other := str(ids[1])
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
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	var tile := find_pile(here)
	if stove.is_empty() or tile.x == 100000:
		finish()
		return
	var selected: bool = await choose_actor(actor, id)
	if not selected or not _place_ground_stock(tile, Logs, 4) or not _place_ground_stock(tile, Meat, 1):
		finish()
		return
	var stove_id := str(stove.id)
	var interaction: Vector2i = colony.call("building_interact_tile", stove_id)
	var initial := meals(interaction)
	var rows: Array = await open_site(tile)
	var row := row_index(rows, PICK)
	if not ck(row >= 0 and row_index(rows, "pickup") >= 0 \
			and game.call("pickup_item_type_at", tile) == Logs and Food.restore_for(Meat) == 0.0,
			"mixed pile offers an explicit cooking pickup beside ordinary logs; meat is not edible"):
		finish()
		return
	if not _place_ground_stock(tile, CROP, 1):
		finish()
		return
	await click_row(row)
	if not ck(not bool(actor.get("has_work_target")) and int(game.call("ground_item_count", tile, Meat)) == 1,
			"stale offer cannot take either candidate after a different eligible ingredient appears"):
		finish()
		return
	rows = await open_site(tile)
	if not ck(row_index(rows, PICK) < 0 and row_index(rows, "pickup") >= 0,
			"no extra action when two candidates qualify; ordinary pickup remains"):
		finish()
		return
	await close_menu()
	game.call("debug_remove_ground_items", tile, CROP, 1)
	rows = await open_site(tile)
	row = row_index(rows, PICK)
	if row < 0:
		finish()
		return
	await click_row(row)
	var carried_meat: bool = await wait_cargo(colony, id, Meat)
	if not ck(carried_meat and (colony.call("cargo_of", other) as Dictionary).is_empty() \
			and int(game.call("ground_item_count", tile, Logs)) == 4 \
			and int(game.call("ground_item_count", tile, Meat)) == 0,
			"one meat moves to the selected resident; logs and the other resident are unaffected"):
		finish()
		return
	game.call("set_work_priority", id, "production", 4)
	rows = await open_site(stove.tile)
	row = row_index(rows, MEAT_ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var worked := false
	var deadline := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < deadline:
		worked = worked or str(actor.get("work_kind")) == "produce"
		if meals(interaction) == initial + 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(worked and meals(interaction) == initial + 1 \
			and (colony.call("cargo_of", id) as Dictionary).is_empty() \
			and not bool(colony.call("production_enabled", stove_id)),
			"same resident uses the meat in one chosen cooking order and finishes a normal cooked meal"):
		finish()
		return
	if not _place_ground_stock(tile, CROP, 1):
		finish()
		return
	rows = await open_site(tile)
	row = row_index(rows, PICK)
	if row < 0:
		finish()
		return
	await click_row(row)
	var carried_crop: bool = await wait_cargo(colony, id, CROP)
	ck(carried_crop and int(game.call("ground_item_count", tile, Logs)) == 4 \
		and Recipes.input_of(MOD).has(CROP),
		"the authored recipe ingredient uses the same explicit pickup, not a meat special case")
	finish()
