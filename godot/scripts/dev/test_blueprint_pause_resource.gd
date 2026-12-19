extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node2D
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_BLUEPRINT_PAUSE_RESOURCE passed=%d total=4" % passed)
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
				var placed: Dictionary = colony.call("place_blueprint", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}



func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-blueprint-pause-resource-") \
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
	var held := nearest_building(colony, Buildings.TYPE_WOOD_DOOR, here, Vector2i.LEFT)
	var urgent := nearest_building(colony, Buildings.TYPE_WOOD_DOOR, here, Vector2i.RIGHT)
	if held.is_empty() or urgent.is_empty():
		finish()
		return
	var paused_id := str(held.id)
	var advance_id := str(urgent.id)
	var log := Items.ID_WOOD_LOG
	game.call("debug_split_profiles")
	for resident in ids:
		var id := str(resident)
		var actor: Node = game.call("_colonist_by_id", id)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		game.call("debug_set_food", id, 90.0)
	if not bool((colony.call("deliver_material", paused_id, log, 1) as Dictionary).get("ok", false)) \
			or not bool((colony.call("add_cargo", a, log, 3) as Dictionary).get("ok", false)) \
			or not choose(held.tile, "toggle_blueprint_auto_dispatch"):
		finish()
		return
	var saved: Dictionary = colony.call("delivered_of", paused_id)
	game.call("set_work_priority", a, Settings.JOB_HAULING, 4)
	var rows: Array = game.call("_haul_candidates", [a])
	if bool(colony.call("blueprint_auto_dispatch_paused", paused_id)) and int(saved.get(log, 0)) == 1 \
			and has_site(rows, advance_id) and not has_site(rows, paused_id):
		passed += 1
	game.call("set_work_priority", a, Settings.JOB_CONSTRUCTION, 2)
	for _i in 2:
		game.call("_dispatch_pass")
		step_work(420)
	if bool(colony.call("is_complete", advance_id)) \
			and not bool(colony.call("is_complete", paused_id)) and colony.call("delivered_of", paused_id) == saved:
		passed += 1
	game.call("select_colonist", 0)
	if not bool((colony.call("add_cargo", a, log, 2) as Dictionary).get("ok", false)) \
			or not choose(held.tile, "deliver_blueprint"):
		finish()
		return
	step_work(420)
	game.call("_dispatch_pass")
	if bool(colony.call("is_supplied", paused_id)) and bool(colony.call("blueprint_auto_dispatch_paused", paused_id)) \
			and not has_site(game.call("_construction_candidates"), paused_id) \
			and not bool(colony.call("is_complete", paused_id)):
		passed += 1
	# Move the delivery worker off the interaction square so the next right
	# click is a real blueprint hit rather than the resident portrait menu.
	if not bool(game.call("command_selected_move", World.tile_center_world(here))):
		finish()
		return
	step_work(420)
	game.call("select_colonist", 1)
	if not choose(held.tile, "toggle_blueprint_auto_dispatch"):
		finish()
		return
	game.call("_dispatch_pass")
	step_work(420)
	if bool(colony.call("is_complete", paused_id)) and bool(colony.call("is_complete", advance_id)) \
			and not bool(colony.call("blueprint_auto_dispatch_paused", paused_id)):
		passed += 1
	finish()


func choose(tile: Vector2i, id: String) -> bool:
	var screen: Vector2 = game.get_global_transform_with_canvas() * World.tile_center_world(tile)
	var data: Dictionary = game.call("context_actions_at_screen", screen)
	for action: Dictionary in data.get("actions", []):
		if str(action.get("id", "")) == id:
			return bool((game.call("execute_context_action", id) as Dictionary).get("ok", false))
	return false


func has_site(rows: Array, site: String) -> bool:
	for row: Dictionary in rows:
		if str(row.get("building", "")) == site:
			return true
	return false


func step_work(ticks: int) -> void:
	for _i in ticks:
		game.call("debug_step_colonists", 0.05)
