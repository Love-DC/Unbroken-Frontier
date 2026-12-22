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
	if "--uf-auto-haul-removal" in OS.get_cmdline_user_args():
		test_storage_removal(colony, ids)
		return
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


## Unlike the workshop test, a finished empty store can disappear while a real
## load and a walk are in flight. Keep the second resident on an unrelated route.
func test_storage_removal(colony: Object, ids: Array) -> void:
	var a := str(ids[0])
	var b := str(ids[1])
	var worker: Node = game.call("_colonist_by_id", a)
	var other: Node = game.call("_colonist_by_id", b)
	var here: Vector2i = worker.call("world_tile")
	var old := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	var next := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.RIGHT)
	if old.is_empty() or next.is_empty():
		finish_storage(false, "storage setup")
		return
	game.call("debug_split_profiles")
	for resident in ids:
		var actor: Node = game.call("_colonist_by_id", str(resident))
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_work_priority", a, Settings.JOB_HAULING, 4)
	if not bool(colony.call("add_cargo", a, Items.ID_WOOD_LOG, 2).get("ok", false)):
		finish_storage(false, "fixture cargo")
		return
	var old_id := str(old.id)
	var before: Dictionary = (colony.call("cargo_of", a) as Dictionary).duplicate(true)
	var goal: Vector2i = colony.call("building_interact_tile", old_id)
	var plan: Dictionary = game.call("_plan_direct", here, goal, 2000)
	var key := "haulstore:%s:deliver:%s" % [old_id, a]
	if not bool(plan.get("ok", false)) or not bool(game.call("_assign_work", worker, a, {
			"key": key, "job": Settings.JOB_HAULING, "work_kind": "haul",
			"tile": goal, "building": old_id, "item": Items.ID_WOOD_LOG, "carrier": a, "plan": plan})):
		finish_storage(false, "initial real assignment")
		return
	game.call("select_colonist", 1)
	var other_here: Vector2i = other.call("world_tile")
	for offset: Vector2i in [Vector2i.DOWN, Vector2i.UP, Vector2i.RIGHT, Vector2i.LEFT]:
		if bool(game.call("command_selected_move", World.tile_center_world(other_here + offset))) and bool(other.get("has_move_target")):
			break
	var other_serial := int(other.get("move_order_serial"))
	var other_goal: Vector2 = other.get("move_target")
	if not bool(other.get("has_move_target")) or not bool(worker.get("has_move_target")) or not bool(game.call("demolish_building", old_id)):
		finish_storage(false, "two walking residents and empty warehouse removed")
		return
	var scheduler: Object = game.get("scheduler")
	if bool(worker.get("has_work_target")) or bool(worker.get("has_move_target")) or bool(worker.get("path_active")) \
			or not str(scheduler.call("owner_of", key)).is_empty() or colony.call("cargo_of", a) != before \
			or not bool(other.get("has_move_target")) or int(other.get("move_order_serial")) != other_serial or other.get("move_target") != other_goal:
		finish_storage(false, "immediate bound stop / same cargo / unrelated route")
		return
	var pos: Vector2 = worker.get("global_position")
	worker.call("simulate", 1.0 / 30.0)
	if worker.get("global_position") != pos:
		finish_storage(false, "first unpaused worker step")
		return
	game.call("_dispatch_pass")
	var replacement := str(worker.get("work_building_id"))
	if replacement.is_empty() or replacement == old_id or not bool(colony.call("is_storage_building", replacement)) \
			or str(scheduler.call("owner_of", "haulstore:%s:deliver:%s" % [replacement, a])) != a:
		finish_storage(false, "automatic reassignment")
		return
	var prior := int(colony.call("storage_total", replacement, Items.ID_WOOD_LOG))
	for _step in 600:
		worker.call("simulate", 1.0 / 30.0)
		if (colony.call("cargo_of", a) as Dictionary).is_empty():
			break
	finish_storage((colony.call("cargo_of", a) as Dictionary).is_empty() \
			and int(colony.call("storage_total", replacement, Items.ID_WOOD_LOG)) == prior + int(before.count), "delivery exactly once")


func finish_storage(ok: bool, stage: String) -> void:
	print("UF_AUTO_HAUL_REMOVAL ", "PASS" if ok else "FAIL", ": ", stage)
	quit(0 if ok else 1)
