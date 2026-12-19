extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Food := preload("res://scripts/world/food_config.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
var game: Node2D
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_MEAT_MEAL_RESERVE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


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



func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-meat-meal-reserve-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _i in 100:
		await process_frame
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var maker: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = maker.call("world_tile")
	var colony: Object = game.call("colony_object")
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if stove.is_empty():
		finish()
		return
	var bench := str(stove.id)
	var end: Vector2i = colony.call("building_interact_tile", bench)
	var raw := Items.ID_FOOD_RAW_MEAT
	var buffer: Variant = null
	var berry: Variant = null
	for y in range(-3, 4):
		for x in range(-3, 4):
			var at := end + Vector2i(x, y)
			if maxi(absi(x), absi(y)) < 2 or game.call("_colonist_on_tile", at) != null \
					or not bool(game.call("_stockpile_ground", at)) \
					or not bool((game.call("_plan_direct", here, at, 4096) as Dictionary).get("ok", false)) \
					or not bool((game.call("_plan_direct", at, end, 4096) as Dictionary).get("ok", false)):
				continue
			if buffer == null:
				buffer = at
			elif berry == null:
				berry = at
	if not buffer is Vector2i or not berry is Vector2i:
		finish()
		return
	var meat_tile: Vector2i = buffer
	var berry_tile: Vector2i = berry
	game.call("debug_split_profiles")
	for resident in ids:
		var person := str(resident)
		var actor: Node = game.call("_colonist_by_id", person)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", person, job, 0)
		game.call("debug_set_food", person, 90.0)
	var raw_record: Dictionary = game.call("debug_add_ground_items", meat_tile, raw, 1)
	var berry_record: Dictionary = game.call("debug_add_ground_items", berry_tile, Items.ID_FOOD_BERRY, 1)
	var marked_berry := int(game.call("mark_stockpile_rect", berry_tile, berry_tile, false))
	if not bool(raw_record.get("ok", false)) or not bool(berry_record.get("ok", false)) \
			or marked_berry != 1 or not bool(colony.call("start_alternate_production", bench, "meat_meal", 1)):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	if (game.call("_production_candidates", ids) as Array).is_empty() \
			and int(game.call("ground_item_count", meat_tile, raw)) == 1 \
			and Food.restore_for(raw) == 0.0 and Food.restore_for(Food.MEAL_ITEM_ID) > 0.0:
		passed += 1
	var marked_meat := int(game.call("mark_stockpile_rect", meat_tile, meat_tile, false))
	var scheduler: Object = game.get("scheduler")
	var pickup := str(game.call("_ground_pickup_key", meat_tile))
	var owner := str(ids[1])
	if marked_meat != 1 or not bool(scheduler.call("claim", pickup, owner)):
		finish()
		return
	game.call("_dispatch_pass")
	if (game.call("_production_candidates", ids) as Array).is_empty() \
			and str(scheduler.call("owner_of", pickup)) == owner \
			and int(game.call("ground_item_count", meat_tile, raw)) == 1:
		passed += 1
	scheduler.call("release", pickup, owner)
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", pickup)) == id \
			and str(scheduler.call("owner_of", "produce:" + bench)) == id:
		passed += 1
	for _i in 680:
		if not bool(colony.call("production_enabled", bench)):
			break
		game.call("debug_step_colonists", 0.05)
	var output := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			output += int(game.call("ground_item_count", end + Vector2i(x, y), Food.MEAL_ITEM_ID))
	if output == 1 and int(game.call("ground_item_count", meat_tile, raw)) == 0 \
			and int(game.call("ground_item_count", berry_tile, Items.ID_FOOD_BERRY)) == 1 \
			and (colony.call("cargo_of", id) as Dictionary).is_empty() \
			and int(colony.call("production_remaining", bench)) == 0:
		passed += 1
	finish()	var raw_record: Dictionary = game.call("debug_add_ground_items", meat_tile, raw, 4)
	var berry_record: Dictionary = game.call("debug_add_ground_items", berry_tile, Items.ID_FOOD_BERRY, 1)
	if not bool(raw_record.get("ok", false)) or not bool(berry_record.get("ok", false)) \
			or int(game.call("mark_stockpile_rect", meat_tile, meat_tile, false)) != 1 \
			or not choose(stove.tile, "production_reserve_meat"):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	for _i in 3:
		run_jobs(680)
	if count_meals(end) == 2 and ground(meat_tile, raw) == 2 and ground(berry_tile, Items.ID_FOOD_BERRY) == 1 \
			and bool(colony.call("meal_reserve", bench)) and bool(colony.call("production_enabled", bench)) \
			and int(colony.call("production_remaining", bench)) == 0:
		passed += 1
	var eater_id := str(ids[1])
	var eater: Node = game.call("_colonist_by_id", eater_id)
	var selected_meal: Variant = null
	for tile: Vector2i in game.call("_production_output_cells", end):
		if ground(tile, Food.MEAL_ITEM_ID) > 0:
			selected_meal = tile
			break
	if selected_meal is Vector2i:
		game.call("debug_set_food", eater_id, 40.0)
		var from: Vector2i = eater.call("world_tile")
		var target: Vector2i = selected_meal
		var plan: Dictionary = game.call("_plan_direct", from, target, 4096) if from == target \
			else game.call("_plan_adjacent", from, target, Food.FOOD_APPROACH_PROBES, 4096)
		var offered := {"key": str(game.call("_food_target_key", target)), "tile": target, "plan": plan, "food_item": Food.MEAL_ITEM_ID}
		if bool(plan.get("ok", false)) and bool(game.call("_assign_food", eater, eater_id, offered)):
			for _i in 480:
				if count_meals(end) < 2:
					break
				game.call("debug_step_colonists", 0.05)
			if count_meals(end) == 1 and float(colony.call("food_value", eater_id)) > 40.0:
				for _i in 2:
					run_jobs(680)
				if count_meals(end) == 2 and ground(meat_tile, raw) == 1:
					passed += 1
	var restored := Colony.new()
	if restored.deserialize(colony.call("serialize")) and restored.meal_reserve(bench) \
			and restored.production_recipe_of(bench) == Recipes.RECIPE_MEAT_MEAL \
			and restored.production_remaining(bench) == 0:
		passed += 1
	if choose(stove.tile, "production_toggle") and choose(stove.tile, "production_stop_meat_reserve") \
			and not bool(colony.call("meal_reserve", bench)) \
			and str(colony.call("production_recipe_of", bench)) == Recipes.RECIPE_BERRY_MEAL:
		if choose(stove.tile, "production_reserve_two") \
				and bool(colony.call("meal_reserve", bench)) \
				and str(colony.call("production_recipe_of", bench)) == Recipes.RECIPE_BERRY_MEAL \
				and choose(stove.tile, "production_1") \
				and not bool(colony.call("meal_reserve", bench)) and int(colony.call("production_remaining", bench)) == 1:
			passed += 1
	finish()


func choose(tile: Vector2i, id: String) -> bool:
	var screen: Vector2 = game.get_global_transform_with_canvas() * World.tile_center_world(tile)
	var data: Dictionary = game.call("context_actions_at_screen", screen)
	for action: Dictionary in data.get("actions", []):
		if str(action.get("id", "")) == id:
			return bool((game.call("execute_context_action", id) as Dictionary).get("ok", false))
	return false


func run_jobs(ticks: int) -> void:
	game.call("_dispatch_pass")
	for _i in ticks:
		game.call("debug_step_colonists", 0.05)


func count_meals(around: Vector2i) -> int:
	var total := 0
	for tile: Vector2i in game.call("_production_output_cells", around):
		total += ground(tile, Food.MEAL_ITEM_ID)
	return total


func ground(tile: Vector2i, item: String) -> int:
	return maxi(0, int(game.call("ground_item_count", tile, item)))
