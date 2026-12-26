extends SceneTree

## Isolated data pack and controlled stock, real production food dispatcher/work cycles.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Plants := preload("res://scripts/rules/plant_extension.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const MOD := "garden.tableleaf"
const CROP := "crop.tableleaf"
var game: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func ck(ok: bool) -> bool:
	total += 1
	passed += int(ok)
	print("EDIBLE_CROP %s gate=%d" % ["PASS" if ok else "FAIL", total])
	return ok


func finish() -> void:
	print("UF_EDIBLE_CROP passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-edible-crop.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-edible-crop-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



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



func settle() -> void:
	for _i in 100:
		await process_frame
	game.call("set_simulation_paused", true)


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves") \
			or not FileAccess.file_exists("user://mods/" + MOD + ".json"):
		quit(2)
		return
	var resolve := Mods.resolve({MOD: true})
	if not ck(resolve.ok and resolve.content.get("item_definitions", {}).get(CROP, {}).get("profile", {}).get("restore", 0.0) == 18.0
		and Food.restore_for(CROP) == 0.0
		and not Plants.validate([{"id": 12, "name": "Tableleaf", "color": "#81af50", "weight": 0.35, "nutrition": 18}]).is_empty()):
		finish()
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	await settle()
	if not ck(not bool(game.call("load_failed")) and Food.restore_for(CROP) == 18.0
		and Food.restore_for(Food.FOOD_ITEM_ID) == 25.0 and Food.restore_for(Food.MEAL_ITEM_ID) == 40.0
		and Food.restore_for("food.raw_meat") == 0.0
		and CROP in Buildings.storage_accepted_items(Buildings.TYPE_WOOD_FOOD_BIN)):
		finish()
		return
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", pawn)
		pawn.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	var bin := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	if bin.is_empty():
		finish()
		return
	var storage := str(bin.id)
	var crop : Dictionary = colony.call("add_storage", storage, CROP, 1)
	colony.call("add_storage", storage, Food.FOOD_ITEM_ID, 1)
	colony.call("add_storage", storage, Food.MEAL_ITEM_ID, 1)
	var first: Array = game.call("_food_candidates", actor, id, {"calls": 0, "limit": 32}, {"visible": false, "hidden": false})
	colony.call("remove_storage", storage, Food.MEAL_ITEM_ID, 1)
	var second: Array = game.call("_food_candidates", actor, id, {"calls": 0, "limit": 32}, {"visible": false, "hidden": false})
	if not ck(int(crop.get("accepted", 0)) == 1
		and first.any(func(c): return c.get("storage") == storage and c.get("food_item") == Food.MEAL_ITEM_ID)
		and second.any(func(c): return c.get("storage") == storage and c.get("food_item") == Food.FOOD_ITEM_ID)):
		finish()
		return
	colony.call("remove_storage", storage, Food.FOOD_ITEM_ID, 1)
	var rows: Array = game.call("storage_report")
	var stock := Food.stored_food(rows)
	var summary := Text.stored_food_summary(rows)
	if stock.get(CROP) != {"stored": 1, "reserved": 0} or not summary.contains(Text.item_name(CROP)):
		push_error("Missing registered crop in the warehouse summary")
		finish()
		return
	game.call("debug_set_food", id, 20.0)
	game.call("set_simulation_paused", false)
	for frame in 1800:
		if int(colony.call("storage_total", storage, CROP)) == 0 and float(colony.call("food_value", id)) > 34.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var after: Array = game.call("storage_report")
	if not ck(Food.stored_food(after).get(CROP) == {"stored": 0, "reserved": 0}
		and not Text.stored_food_summary(after).contains(Text.item_name(CROP))
		and int(colony.call("storage_total", storage, CROP)) == 0 and float(colony.call("food_value", id)) > 34.0):
		finish()
		return
	var floor_cell: Vector2i = actor.call("world_tile")
	var placed: Dictionary = game.call("debug_add_ground_items", floor_cell, CROP, 1)
	game.call("debug_set_food", id, 20.0)
	game.call("set_simulation_paused", false)
	for frame in 1200:
		if int(game.call("ground_item_count", floor_cell, CROP)) == 0 and float(colony.call("food_value", id)) > 34.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(placed.ok and int(game.call("ground_item_count", floor_cell, CROP)) == 0
		and float(colony.call("food_value", id)) > 34.0):
		finish()
		return
	Mods.release_world()
	ck(not Food.stored_food(rows).has(CROP) and Food.restore_for(CROP) == 0.0 and CROP not in Buildings.storage_accepted_items(Buildings.TYPE_WOOD_FOOD_BIN)
		and Food.pantry_order() == [Food.MEAL_ITEM_ID, Food.FOOD_ITEM_ID])
	finish()
