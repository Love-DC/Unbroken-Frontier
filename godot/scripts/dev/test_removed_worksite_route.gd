extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_WORKSITE_REMOVAL passed=%d total=4" % passed)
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-worksite-removal-") \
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
	var a := str(ids[0])
	var b := str(ids[1])
	var maker: Node = game.call("_colonist_by_id", a)
	var other: Node = game.call("_colonist_by_id", b)
	var here: Vector2i = maker.call("world_tile")
	var colony: Object = game.call("colony_object")
	var retired := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.LEFT)
	var retained := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	if retired.is_empty() or retained.is_empty():
		finish()
		return
	var old_id := str(retired.id)
	var next_id := str(retained.id)
	game.call("debug_split_profiles")
	for resident in ids:
		var id := str(resident)
		var actor: Node = game.call("_colonist_by_id", id)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		game.call("debug_set_food", id, 90.0)
	game.call("set_work_priority", a, Settings.JOB_PRODUCTION, 4)
	if not bool((game.call("_add_ground_items", here, Items.ID_WOOD_LOG, 1) as Dictionary).get("ok", false)) \
			or not bool((game.call("pickup_from_tile", a, here, 1, Items.ID_WOOD_LOG) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", old_id, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	var before: Dictionary = colony.call("cargo_of", a)
	var scheduler: Object = game.get("scheduler")
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", "produce:" + old_id)) != a or not bool(maker.get("has_move_target")):
		finish()
		return
	passed += 1
	game.call("select_colonist", 1)
	var start: Vector2i = other.call("world_tile")
	var walking := false
	for offset: Vector2i in [Vector2i.DOWN, Vector2i.UP, Vector2i.RIGHT, Vector2i.LEFT]:
		if bool(game.call("command_selected_move", World.tile_center_world(start + offset))):
			walking = bool(other.get("has_move_target"))
			if walking:
				break
	var prior_goal: Vector2 = other.get("move_target")
	if not bool(game.call("demolish_building", old_id)):
		finish()
		return
	if not bool(maker.get("has_move_target")) and not bool(maker.get("has_work_target")) \
			and str(scheduler.call("owner_of", "produce:" + old_id)).is_empty() and colony.call("cargo_of", a) == before:
		passed += 1
	if walking and bool(other.get("has_move_target")) and other.get("move_target") == prior_goal:
		passed += 1
	if bool((game.call("command_set_production", next_id, true, 1) as Dictionary).get("ok", false)):
		game.call("_dispatch_pass")
		if str(scheduler.call("owner_of", "produce:" + next_id)) == a \
				and str(maker.get("work_building_id")) == next_id and colony.call("cargo_of", a) == before:
			passed += 1
	finish()
