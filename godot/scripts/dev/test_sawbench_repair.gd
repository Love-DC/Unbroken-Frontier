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
	print("UF_SAWBENCH_REPAIR passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-sawbench-repair-") \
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
	var kind := Buildings.TYPE_COPPER_SAWBENCH
	var site: Dictionary = {}
	colony.call("add_research_seconds", "deep_drilling", 10000.0)
	colony.call("add_research_seconds", "ground_penetrating_scanner", 10000.0)
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if not site.is_empty() or maxi(absi(x), absi(y)) != radius:
					continue
				var at := here + Vector2i(x, y)
				var generator_at := at + Vector2i(2, 0)
				if int(game.call("tile_state", generator_at + Vector2i(1, 2))) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE \
						or game.call("_colonist_on_tile", at + Vector2i.DOWN) != null:
					continue
				var occupied := false
				for cell: Vector2i in Buildings.footprint_cells(kind, at) + Buildings.footprint_cells(Buildings.TYPE_BASIC_GENERATOR, generator_at):
					if game.call("_colonist_on_tile", cell) != null \
							or int(game.call("tile_state", cell)) != World.VISIBLE:
						occupied = true
						break
				if occupied or not bool((colony.call("can_place", kind, at) as Dictionary).get("ok", false)) \
						or not bool((colony.call("can_place", Buildings.TYPE_BASIC_GENERATOR, generator_at) as Dictionary).get("ok", false)) \
						or not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				site = {"at": at, "generator_at": generator_at}
	if site.is_empty():
		finish()
		return
	var plan: Dictionary = colony.call("place_blueprint", kind, site.at)
	var generator: Dictionary = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, site.generator_at)
	if not bool(plan.get("ok", false)) or not bool(generator.get("ok", false)):
		finish()
		return
	var saw := str(plan.id)
	var finish_at: Vector2i = colony.call("building_interact_tile", saw)
	var green: Dictionary = colony.call("deliver_material", saw, Items.ID_WOOD_PLANK, 3)
	var short: Dictionary = colony.call("advance_construction", saw, 60.0)
	var copper: Dictionary = colony.call("deliver_material", saw, Items.ID_COPPER_INGOT, 2)
	var built: Dictionary = colony.call("advance_construction", saw, 60.0)
	if int(green.get("accepted", 0)) != 3 or bool(short.get("completed", false)) \
			or int(copper.get("accepted", 0)) != 2 or not bool(built.get("completed", false)):
		finish()
		return
	game.call("debug_split_profiles")
	for resident in ids:
		var person := str(resident)
		var actor: Node = game.call("_colonist_by_id", person)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", person, job, 0)
		game.call("debug_set_food", person, 90.0)
	game.call("teleport_colonist", 0, World.tile_center_world(finish_at))
	game.get("fog").call("refresh_visible")
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	var carried: Dictionary = colony.call("add_cargo", id, Items.ID_WOOD_LOG, 1)
	var bill: Dictionary = game.call("command_set_production", saw, true, 1)
	if not bool(carried.get("ok", false)) or not bool(bill.get("ok", false)):
		finish()
		return
	var repairer := str(ids[1])
	var worker: Node = game.call("_colonist_by_id", repairer)
	var target: Vector2i = site.at
	game.call("select_colonist", 1)
	game.call("set_work_priority", repairer, Settings.JOB_CONSTRUCTION, 2)
	var repair_tiles: Array[Vector2i] = [
		target + Vector2i.LEFT, target + Vector2i(-1, 1),
		target + Vector2i.UP, finish_at + Vector2i.RIGHT,
	]
	for tile: Vector2i in repair_tiles:
		if bool(game.call("is_tile_walkable", tile)) and tile != finish_at:
			game.call("teleport_colonist", 1, World.tile_center_world(tile))
			break
	game.get("fog").call("refresh_visible")
	game.call("debug_move_camera", World.tile_center_world(target))
	for _frame in 14:
		await process_frame
	var log_material: Dictionary = colony.call("add_cargo", repairer, Items.ID_WOOD_LOG, 1)
	if not bool(log_material.get("ok", false)):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var production_key := "produce:" + saw
	game.call("_dispatch_pass")
	for _i in 180:
		if float(colony.call("production_progress", saw)) > 0.0:
			break
		game.call("debug_step_colonists", 0.05)
	var partial := float(colony.call("production_progress", saw))
	var full_hp: int = colony.call("building_health", saw)
	game.call("apply_structure_damage", saw, 30)
	var damaged_hp: int = colony.call("building_health", saw)
	var paused: Dictionary = game.call("command_set_production", saw, false)
	var how := "repair_wood_wall"
	if bool(paused.get("ok", false)) and damaged_hp == full_hp - 30 \
			and partial > 0.0 and partial < 4.0 and not _menu_has(target, how) \
			and int((colony.call("cargo_of", repairer) as Dictionary).get("count", 0)) == 1:
		passed += 1
	var wrong: Dictionary = colony.call("remove_cargo", repairer, 1)
	var repair_metal: Dictionary = colony.call("add_cargo", repairer, Items.ID_COPPER_INGOT, 2)
	if not bool(wrong.get("ok", false)) or not bool(repair_metal.get("ok", false)):
		finish()
		return
	# Resuming creates a real production claim again. Copper does not steal it.
	game.call("command_set_production", saw, true)
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", production_key)) == id and not _menu_has(target, how) \
			and str(scheduler.call("owner_of", production_key)) == id \
			and int((colony.call("cargo_of", repairer) as Dictionary).get("count", 0)) == 2:
		passed += 1
	game.call("command_set_production", saw, false)
	var cargo_id := str(colony.call("cargo_id_of", repairer))
	if not _menu_has(target, how) or not bool((game.call("execute_context_action", how) as Dictionary).get("ok", false)):
		finish()
		return
	for _i in 240:
		if int(colony.call("building_health", saw)) == full_hp:
			break
		worker.call("simulate", 0.05)
	var remaining: Dictionary = colony.call("cargo_of", repairer)
	if game.call("is_building_complete", saw) and int(colony.call("building_health", saw)) == full_hp \
			and bool(game.call("_industrial_powered", saw)) and float(colony.call("production_progress", saw)) == partial \
			and int(colony.call("production_remaining", saw)) == 1 and _output(finish_at) == 0 \
			and str(remaining.get("cargo_id", "")) == cargo_id and int(remaining.get("count", 0)) == 1:
		passed += 1
	game.call("command_set_production", saw, true)
	game.call("_dispatch_pass")
	for _i in 480:
		if not bool(colony.call("production_enabled", saw)):
			break
		game.call("debug_step_colonists", 0.05)
	if not bool(colony.call("production_enabled", saw)) and int(colony.call("production_remaining", saw)) == 0 \
			and _output(finish_at) == 2 and (colony.call("cargo_of", id) as Dictionary).is_empty():
		passed += 1
	finish()


func _menu_has(tile: Vector2i, action_id: String) -> bool:
	var menu: Dictionary = game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(tile))
	for action: Dictionary in menu.get("actions", []):
		if str(action.get("id", "")) == action_id:
			return true
	return false


func _output(finish_at: Vector2i) -> int:
	var count := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			count += int(game.call("ground_item_count", finish_at + Vector2i(x, y), Items.ID_WOOD_PLANK))
	return count
