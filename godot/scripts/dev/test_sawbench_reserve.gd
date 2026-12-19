extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const ColonyState := preload("res://scripts/world/colony_state.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_SAWBENCH_RESERVE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-sawbench-reserve-") \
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
	var source := str(generator.id)
	var destination: Vector2i = site.at
	var finish_at: Vector2i = colony.call("building_interact_tile", saw)
	var ordinary := _place_nearby(colony, Buildings.TYPE_WOOD_WORKSHOP, destination)
	var store := _place_nearby(colony, Buildings.TYPE_WOOD_STORAGE, destination)
	var completed := bool((colony.call("deliver_material", saw, Items.ID_WOOD_PLANK, 3) as Dictionary).get("ok", false))
	completed = completed and bool((colony.call("deliver_material", saw, Items.ID_COPPER_INGOT, 2) as Dictionary).get("ok", false))
	completed = completed and bool((colony.call("advance_construction", saw, 60.0) as Dictionary).get("completed", false))
	if not completed or ordinary.is_empty() or store.is_empty():
		finish()
		return
	var early := bool(colony.call("can_start_plank_reserve", saw))
	colony.call("add_research_seconds", "stock_planning", 6.0)
	var ordinary_allowed := bool(colony.call("can_start_plank_reserve", ordinary))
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
	game.call("debug_move_camera", World.tile_center_world(destination))
	for _i in 14:
		await process_frame
	var start_id := "plank_reserve_start"
	var menu: Dictionary = game.call("context_actions_at_screen",
		root.get_canvas_transform() * World.tile_center_world(destination))
	var offered := false
	for action: Dictionary in menu.get("actions", []):
		if str(action.get("id", "")) == start_id:
			offered = true
	var start: Dictionary = game.call("execute_context_action", start_id)
	if not early and ordinary_allowed and offered and bool(start.get("ok", false)) \
			and bool(colony.call("has_output_reserve", saw)) and not bool(colony.call("set_plank_reserve", ordinary)):
		passed += 1
	var held: Dictionary = colony.call("add_cargo", id, Items.ID_WOOD_LOG, 3)
	var seed: Dictionary = colony.call("add_storage", store, Items.ID_WOOD_PLANK, 3)
	if not bool(held.get("ok", false)) or not bool(seed.get("ok", false)):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	game.call("_dispatch_pass")
	_produce_until(finish_at, 2)
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + saw
	if _output(finish_at) == 2 and int(colony.call("storage_total", store, Items.ID_WOOD_PLANK)) == 3 \
			and int(colony.call("carried_count", id)) == 2 and str(scheduler.call("owner_of", key)).is_empty():
		passed += 1
	var taken: Dictionary = colony.call("remove_storage", store, Items.ID_WOOD_PLANK, 3)
	colony.call("set_industrial_power_disabled", source, true)
	game.call("_dispatch_pass")
	var outage := str(scheduler.call("owner_of", key)).is_empty() and _output(finish_at) == 2
	colony.call("set_industrial_power_disabled", source, false)
	game.call("_dispatch_pass")
	_produce_until(finish_at, 4)
	game.call("_dispatch_pass")
	if bool(taken.get("ok", false)) and outage and _output(finish_at) == 4 \
			and int(colony.call("carried_count", id)) == 1 and str(scheduler.call("owner_of", key)).is_empty():
		passed += 1
	var adjusted := bool(colony.call("change_plank_reserve_target", saw, 8))
	var restored := ColonyState.new()
	if adjusted and restored.deserialize(colony.call("serialize")) and restored.has_output_reserve(saw) \
			and restored.plank_reserve_target(saw) == 8 and restored.production_enabled(saw) \
			and not restored.can_start_plank_reserve(ordinary):
		passed += 1
	finish()


func _place_nearby(colony: Object, type_id: String, origin: Vector2i) -> String:
	for radius in range(3, 7):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var at := origin + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE:
					continue
				var result: Dictionary = colony.call("place_building", type_id, at)
				if bool(result.get("ok", false)):
					return str(result.get("id", ""))
	return ""


func _produce_until(finish_at: Vector2i, wanted: int) -> void:
	for _i in 480:
		if _output(finish_at) >= wanted:
			return
		game.call("debug_step_colonists", 0.05)


func _output(finish_at: Vector2i) -> int:
	var count := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			count += int(game.call("ground_item_count", finish_at + Vector2i(x, y), Items.ID_WOOD_PLANK))
	return count
