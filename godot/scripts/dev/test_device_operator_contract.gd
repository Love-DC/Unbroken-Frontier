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
	print("UF_DEVICE_OPERATOR passed=%d total=5" % passed)
	quit(0 if passed == 5 else 1)


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func menu(tile: Vector2i) -> Dictionary:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(12)
	return game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(tile))


func offers(context: Dictionary, action_id: String) -> bool:
	for action: Dictionary in context.get("actions", []):
		if action.id == action_id:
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-device-operator-") \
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
	await frames(100)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var a := str(ids[0])
	var b := str(ids[1])
	var actor_a: Node = game.call("_colonist_by_id", a)
	var actor_b: Node = game.call("_colonist_by_id", b)
	var here: Vector2i = actor_a.call("world_tile")
	var colony: Object = game.call("colony_object")
	game.call("debug_credit_research", "ground_penetrating_scanner", 4.0)
	var scanner := nearest_building(colony, Buildings.TYPE_UNDERGROUND_SCANNER, here, Vector2i.LEFT)
	var workshop := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	if scanner.is_empty() or workshop.is_empty():
		finish()
		return
	var device := str(scanner.id)
	var tile: Vector2i = scanner.tile
	var bench := str(workshop.id)
	game.call("debug_split_profiles")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_work_priority", b, Settings.JOB_PRODUCTION, 4)
	var b_tile: Vector2i = actor_b.call("world_tile")
	if not bool((game.call("_add_ground_items", b_tile, Items.ID_WOOD_LOG, 1) as Dictionary).get("ok", false)) \
			or not bool((game.call("pickup_from_tile", b, b_tile, 1, Items.ID_WOOD_LOG) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", bench, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	var other_job := "produce:" + bench
	var operation := "industrial:" + device
	if str(scheduler.call("owner_of", other_job)) != b:
		finish()
		return
	game.call("select_colonist", 0)
	var assigned: Dictionary = game.call("command_selected_industrial", device)
	if assigned.ok and str(scheduler.call("owner_of", operation)) == a:
		passed += 1
	game.call("select_colonist", 1)
	var denied: Dictionary = game.call("command_selected_industrial", device)
	if not denied.ok and str(scheduler.call("owner_of", operation)) == a \
			and str(scheduler.call("owner_of", other_job)) == b and str(actor_b.get("work_building_id")) == bench:
		passed += 1
	var before: Array = colony.call("underground_deposits")
	if not bool(colony.call("set_industrial_power_disabled", device, true)):
		finish()
		return
	if not offers(await menu(tile), "industrial_cancel_operation"):
		passed += 1
	game.call("select_colonist", 0)
	var owned := await menu(tile)
	if offers(owned, "industrial_cancel_operation"):
		var stopped: Dictionary = game.call("execute_context_action", "industrial_cancel_operation")
		var current: Dictionary = colony.call("get_building", device)
		if stopped.ok and str(scheduler.call("owner_of", operation)).is_empty() \
				and str(scheduler.call("owner_of", other_job)) == b and bool(current.power_disabled) \
				and str(actor_a.get("work_building_id")) != device and colony.call("underground_deposits") == before:
			passed += 1
	if bool(colony.call("set_industrial_power_disabled", device, false)):
		game.call("select_colonist", 1)
		var takeover: Dictionary = game.call("command_selected_industrial", device)
		if takeover.ok and str(scheduler.call("owner_of", operation)) == b:
			passed += 1
	finish()
