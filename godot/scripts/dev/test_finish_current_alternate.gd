extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const RECIPE := "garden.leaf_meal"
const ACTION := "finish_current_alternate"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_FINISH_CURRENT_BATCH passed=%d total=6" % passed)
	quit(0 if passed == 6 else 1)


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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-finish-current-batch-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {"garden.tableleaf": true, RECIPE: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _i in 100:
		await process_frame
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if stove.is_empty():
		finish()
		return
	var site := str(stove.id)
	var anchor: Vector2i = stove.tile
	var at: Vector2i = colony.call("building_interact_tile", site)
	game.call("debug_split_profiles")
	for resident in ids:
		var owner := str(resident)
		var worker: Node = game.call("_colonist_by_id", owner)
		worker.call("stop")
		game.call("_release_auto", worker)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", owner, job, 0)
		game.call("debug_set_food", owner, 90.0)
	var disabled: Dictionary = game.call("_finish_current_alternate_offer", site, anchor)
	if not bool(colony.call("start_alternate_production", site, RECIPE, 4)) \
			or not bool((game.call("command_set_production", site, false) as Dictionary).get("ok", false)):
		finish()
		return
	var paused: Dictionary = game.call("_finish_current_alternate_offer", site, anchor)
	game.call("command_set_production", site, true)
	var not_started: Dictionary = game.call("_finish_current_alternate_offer", site, anchor)
	if disabled.is_empty() and paused.is_empty() and not_started.is_empty():
		passed += 1
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 4)
	var item := Recipes.input_item(RECIPE)
	var need := Recipes.input_count(RECIPE)
	if not bool((colony.call("add_cargo", id, item, need * 2) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("teleport_colonist", 0, World.tile_center_world(at))
	game.get("fog").call("refresh_visible")
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + site
	if str(scheduler.call("owner_of", key)) != id:
		finish()
		return
	var partial_time := float(colony.call("production_seconds", site)) / 2.0
	var advanced: Dictionary = colony.call("advance_production", site, partial_time)
	if not bool(advanced.get("ok", false)) or bool(advanced.get("completed", false)):
		finish()
		return
	var prior: Dictionary = colony.call("cargo_of", id)
	game.call("debug_move_camera", World.tile_center_world(anchor))
	for _i in 12:
		await process_frame
	var screen := root.get_canvas_transform() * World.tile_center_world(anchor)
	var menu: Dictionary = game.call("context_actions_at_screen", screen)
	var offered := false
	for action: Dictionary in menu.get("actions", []):
		if action.id == ACTION:
			offered = true
			passed += 1
			break
	if not offered:
		finish()
		return
	# Model the bill pausing after the menu was drawn, without discarding its
	# half batch, cargo or actual worker reservation.
	colony.call("set_production_enabled", site, false)
	var outdated: Dictionary = game.call("execute_context_action", ACTION)
	if not bool(outdated.get("ok", false)) and int(colony.call("production_remaining", site)) == 4 \
			and float(colony.call("production_progress", site)) == partial_time \
			and colony.call("cargo_of", id) == prior and str(scheduler.call("owner_of", key)) == id:
		passed += 1
	colony.call("set_production_enabled", site, true)
	var assignments: Dictionary = game.get("_auto_assignments")
	var trip: Dictionary = assignments.get(id, {})
	trip["named_alternate_meal"] = {"site": site}
	var named: Dictionary = game.call("_finish_current_alternate_offer", site, anchor)
	if named.is_empty() and int(colony.call("production_remaining", site)) == 4:
		passed += 1
	trip.erase("named_alternate_meal")
	game.call("context_actions_at_screen", screen)
	var changed: Dictionary = game.call("execute_context_action", ACTION)
	if bool(changed.get("ok", false)) and int(colony.call("production_remaining", site)) == 1 \
			and float(colony.call("production_progress", site)) == partial_time \
			and str(colony.call("production_recipe_of", site)) == RECIPE and colony.call("cargo_of", id) == prior \
			and str(scheduler.call("owner_of", key)) == id:
		passed += 1
	var out_item := Recipes.output_item(RECIPE)
	var out_units := Recipes.output_count(RECIPE)
	var out: Vector2i = game.call("_production_output_tile", site, at, out_item, out_units)
	var floor_before := int(game.call("ground_item_count", out, out_item))
	colony.call("advance_production", site, partial_time)
	game.call("_apply_production_cycle", actor, at)
	var left: Dictionary = colony.call("cargo_of", id)
	if not bool(colony.call("production_enabled", site)) and int(colony.call("production_remaining", site)) == 0 \
			and int(left.get("count", 0)) == need and left.get("cargo_id") == prior.get("cargo_id") \
			and int(game.call("ground_item_count", out, out_item)) == floor_before + out_units:
		passed += 1
	finish()
