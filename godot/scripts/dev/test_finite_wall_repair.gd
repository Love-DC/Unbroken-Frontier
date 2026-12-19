extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Threats := preload("res://scripts/world/frontier_threats.gd")
const ACTION := "repair_wall_repeat"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_FINITE_WALL_REPAIR passed=%d total=4" % passed)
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-finite-wall-repair-") \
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
	var door := nearest_building(colony, Buildings.TYPE_REINFORCED_WALL, here, Vector2i.RIGHT)
	if door.is_empty():
		finish()
		return
	var site := str(door.id)
	var tile: Vector2i = door.tile
	var adjacent := tile + Vector2i.DOWN
	game.call("debug_split_profiles")
	game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 4)
	game.call("teleport_colonist", 0, World.tile_center_world(adjacent))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	game.call("debug_move_camera", World.tile_center_world(tile))
	for _i in 12:
		await process_frame
	var log_item := Items.ID_WOOD_LOG
	if not bool((colony.call("add_cargo", id, log_item, 3) as Dictionary).get("ok", false)):
		finish()
		return
	var full := int(colony.call("building_health", site))
	game.call("apply_structure_damage", site, 100)
	var initial := int(colony.call("building_health", site))
	if initial <= 0 or not offers_repair(menu(tile)):
		finish()
		return
	var assigned: Dictionary = game.call("execute_context_action", ACTION)
	var scheduler: Object = game.get("scheduler")
	var key := "repair:" + site
	if not assigned.ok or str(scheduler.call("owner_of", key)) != id:
		finish()
		return
	if initial == full - 100 and int(colony.call("carried_count", id)) == 3:
		passed += 1
	game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(adjacent))
	for _i in 64:
		if int(colony.call("building_health", site)) > initial:
			break
		game.call("_apply_wall_repair_cycle", actor, tile)
	var after_one := int(colony.call("building_health", site))
	if after_one == initial + 60 and int(colony.call("carried_count", id)) == 2 \
			and str(scheduler.call("owner_of", key)) == id:
		passed += 1
	var monster: Dictionary = {}
	for y in range(-12, 13):
		for x in range(-12, 13):
			monster = Threats.candidate(Vector2i(x, y))
			if not monster.is_empty():
				break
		if not monster.is_empty():
			break
	if monster.is_empty() or not bool(colony.call("introduce_monster", monster)) \
			or not bool(colony.call("move_monster", str(monster.id), adjacent + Vector2i.DOWN)):
		finish()
		return
	game.call("_apply_wall_repair_cycle", actor, tile)
	if str(scheduler.call("owner_of", key)).is_empty() and int(colony.call("building_health", site)) == after_one \
			and int(colony.call("carried_count", id)) == 2:
		passed += 1
	if not bool(colony.call("move_monster", str(monster.id), tile + Vector2i(25, 0))):
		finish()
		return
	game.call("apply_structure_damage", site, 61)
	if not offers_repair(menu(tile)) or not bool((game.call("execute_context_action", ACTION) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(adjacent))
	for _i in 128:
		if str(scheduler.call("owner_of", key)).is_empty():
			break
		game.call("_apply_wall_repair_cycle", actor, tile)
	if int(colony.call("building_health", site)) == full and int(colony.call("carried_count", id)) == 0 \
			and str(scheduler.call("owner_of", key)).is_empty():
		passed += 1
	finish()
