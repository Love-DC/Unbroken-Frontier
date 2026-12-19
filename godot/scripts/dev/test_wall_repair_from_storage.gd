extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "repair_wall_from_storage"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_WALL_REPAIR_FROM_STORAGE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func menu(tile: Vector2i) -> Dictionary:
	return game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(tile))


func offers_repair(context: Dictionary) -> bool:
	for action: Dictionary in context.get("actions", []):
		if action.id == ACTION:
			return true
	return false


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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-wall-repair-from-storage-") \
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
	if ids.is_empty():
		finish()
		return
	var id := str(ids[0])
	var actor: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var primary := nearest_building(colony, Buildings.TYPE_WOOD_WALL, here, Vector2i.LEFT)
	var secondary := nearest_building(colony, Buildings.TYPE_WOOD_WALL, here, Vector2i.RIGHT)
	var supply := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.DOWN)
	if primary.is_empty() or secondary.is_empty() or supply.is_empty() or ids.size() != 2:
		finish()
		return
	var first := str(primary.id)
	var second := str(secondary.id)
	var crate := str(supply.id)
	var helper := str(ids[1])
	game.call("debug_split_profiles")
	for resident in ids:
		var who := str(resident)
		var worker: Node = game.call("_colonist_by_id", who)
		worker.call("stop")
		game.call("_release_auto", worker)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", who, job, 0)
		game.call("set_work_priority", who, Settings.JOB_CONSTRUCTION, 2)
		game.call("debug_set_food", who, 90.0)
	var live := int(colony.call("building_health", first))
	var max_gain := int(Buildings.repair_profile(Buildings.TYPE_WOOD_WALL).get("max_hp", 0))
	var log := Items.ID_WOOD_LOG
	if int((colony.call("add_storage", crate, log, 2) as Dictionary).get("accepted", 0)) != 2 \
			or not bool((colony.call("add_cargo", helper, log, 1) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("apply_structure_damage", first, 20)
	game.call("apply_structure_damage", second, 20)
	game.call("select_colonist", 1)
	menu(secondary.tile)
	if not bool((game.call("execute_context_action", "repair_wood_wall") as Dictionary).get("ok", false)):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	game.call("select_colonist", 0)
	if not offers_repair(menu(secondary.tile)) and offers_repair(menu(primary.tile)) \
			and bool((game.call("execute_context_action", ACTION) as Dictionary).get("ok", false)) \
			and str(scheduler.call("owner_of", "repair:" + first)) == id \
			and str(scheduler.call("owner_of", "repair:" + second)) == helper \
			and int(game.call("_free_stock", crate, log)) == 1:
		passed += 1
	for _i in 650:
		if str(scheduler.call("owner_of", "repair:" + first)).is_empty():
			break
		game.call("debug_step_colonists", 0.05)
	if int(colony.call("building_health", first)) == mini(live, live - 20 + max_gain) \
			and int(colony.call("storage_total", crate, log)) == 1 \
			and (colony.call("cargo_of", id) as Dictionary).is_empty():
		passed += 1
	for _i in 480:
		if str(scheduler.call("owner_of", "repair:" + second)).is_empty():
			break
		game.call("debug_step_colonists", 0.05)
	if not str(scheduler.call("owner_of", "repair:" + second)).is_empty():
		finish()
		return
	game.call("apply_structure_damage", second, 18)
	if not offers_repair(menu(secondary.tile)) or not bool((game.call("execute_context_action", ACTION) as Dictionary).get("ok", false)):
		finish()
		return
	for _i in 420:
		if str(actor.get("work_kind")) == "repair_wall":
			break
		game.call("debug_step_colonists", 0.05)
	var cargo: Dictionary = colony.call("cargo_of", id)
	if str(actor.get("work_kind")) == "repair_wall" and str(cargo.get("item_type_id", "")) == log \
			and int(cargo.get("count", 0)) == 1 and int(colony.call("storage_total", crate, log)) == 0:
		passed += 1
	game.call("apply_structure_damage", second, live)
	for _i in 80:
		game.call("debug_step_colonists", 0.05)
	if not bool(colony.call("has_building", second)) \
			and str(scheduler.call("owner_of", "repair:" + second)).is_empty() \
			and colony.call("cargo_of", id) == cargo and not cargo.is_empty():
		passed += 1
	finish()
