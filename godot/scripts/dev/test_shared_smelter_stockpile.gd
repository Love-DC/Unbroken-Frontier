extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_SHARED_SMELTER passed=%d total=5" % passed)
	quit(0 if passed == 5 else 1)


const Buildings := preload("res://scripts/world/building_types.gd")
const IRON := "ore.iron"
const INGOT := "metal.copper"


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


func ingots(tile: Vector2i) -> int:
	var result := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			result += int(game.call("ground_item_count", tile + Vector2i(x, y), INGOT))
	return result



func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-shared-smelter-") \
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
	for _frame in 100:
		await process_frame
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
	var depot := nearest_building(colony, Buildings.TYPE_MINERAL_DEPOT, here, Vector2i.LEFT)
	var smelter := nearest_building(colony, Buildings.TYPE_IRON_SMELTER, here, Vector2i.RIGHT)
	if depot.is_empty() or smelter.is_empty():
		finish()
		return
	var store_id := str(depot.id)
	var smelter_id := str(smelter.id)
	var interaction: Vector2i = colony.call("building_interact_tile", smelter_id)
	var ground_tile := here
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2),
		Vector2i(3, 1), Vector2i(-3, 1)]:
		var cell := here + offset
		if not bool(game.call("_stockpile_ground", cell)) or bool(game.call("has_ground_items", cell)):
			continue
		if not bool((game.call("_plan_direct", cell, interaction, 2000) as Dictionary).get("ok", false)):
			continue
		ground_tile = cell
		break
	if ground_tile == here:
		finish()
		return
	var ore := Items.ID_COPPER_ORE
	var iron := Items.ID_IRON_ORE
	if not bool((game.call("_add_ground_items", ground_tile, ore, 3) as Dictionary).get("ok", false)) \
			or not bool((game.call("_add_ground_items", ground_tile, iron, 2) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("debug_split_profiles")
	game.call("set_work_priority", id, "production", 4)
	if not bool(colony.call("start_alternate_production", smelter_id, "copper_ingot", 4)):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + smelter_id
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", key)) == "":
		passed += 1
	if int(game.call("mark_stockpile_rect", ground_tile, ground_tile, false)) != 1 \
			or not bool((colony.call("add_storage", store_id, ore, 2) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("_dispatch_pass")
	var schedule: Dictionary = (game.get("_auto_assignments") as Dictionary).get(id, {})
	if str(schedule.get("storage", "")) == store_id and not schedule.has("ground_pickup"):
		passed += 1
	actor.call("cancel_work")
	game.call("_release_auto", actor)
	if not bool((colony.call("remove_storage", store_id, ore, 2) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("_dispatch_pass")
	var claim := str(game.call("_ground_pickup_key", ground_tile))
	game.call("select_colonist", 1)
	var denied: Dictionary = game.call("command_selected_pickup", ground_tile)
	if not denied.get("ok", false) and str(scheduler.call("owner_of", claim)) == id:
		passed += 1
	game.call("set_simulation_paused", false)
	for _frame in 1500:
		if str(actor.get("work_kind")) == "produce":
			break
		await process_frame
	var cargo: Dictionary = colony.call("cargo_of", id)
	if str(cargo.get("item_type_id", "")) == ore and int(cargo.get("count", 0)) == 2 \
			and int(game.call("ground_item_count", ground_tile, ore)) == 1 \
			and int(game.call("ground_item_count", ground_tile, iron)) == 2:
		passed += 1
	for _frame in 1800:
		if ingots(interaction) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if ingots(interaction) == 1 and int(colony.call("production_remaining", smelter_id)) == 3 \
			and bool(colony.call("production_enabled", smelter_id)) \
			and int(game.call("ground_item_count", ground_tile, iron)) == 2:
		passed += 1
	finish()
