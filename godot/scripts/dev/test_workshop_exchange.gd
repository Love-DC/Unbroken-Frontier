extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_WORKSHOP_EXCHANGE passed=%d total=4" % passed)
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-workshop-exchange-") \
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
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var bench := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	if bench.is_empty():
		finish()
		return
	var site := str(bench.id)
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
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 4)
	var ingredient := Items.ID_WOOD_LOG
	var plank := Items.ID_WOOD_PLANK
	if not bool((game.call("_add_ground_items", here, ingredient, 1) as Dictionary).get("ok", false)) \
			or not bool((game.call("pickup_from_tile", id, here, 1, ingredient) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", site, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	var original: Dictionary = colony.call("cargo_of", id)
	game.call("teleport_colonist", 0, World.tile_center_world(at))
	game.get("fog").call("refresh_visible")
	game.call("_dispatch_pass")
	if str(actor.get("work_building_id")) != site:
		finish()
		return
	var out: Vector2i = game.call("_production_output_tile", site, at, plank, 1)
	if not bool((game.call("_add_ground_items", out, plank, 3) as Dictionary).get("ok", false)):
		finish()
		return
	var streamer: Object = game.get("_streamer")
	var old_ground: Dictionary = streamer.call("capture_ground_items_at", out, plank)
	var progressed: Dictionary = colony.call("advance_production", site, 4.0)
	if actual_ready(colony, site, progressed, old_ground):
		passed += 1
	else:
		finish()
		return
	# Disallow any replacement cargo ID in this isolated session. A failed
	# output must not depend on allocating a new backpack identity to undo it.
	var old_counter := int(colony.get("next_cargo_id"))
	colony.set("next_cargo_id", Colony.MAX_NEXT_ID + 1)
	game.call("debug_inject_transfer_fault", "produce_output")
	game.call("_apply_production_cycle", actor, at)
	if colony.call("cargo_of", id) == original and int(colony.call("production_remaining", site)) == 1 \
			and streamer.call("capture_ground_items_at", out, plank) == old_ground:
		passed += 1
	colony.set("next_cargo_id", old_counter)
	game.call("debug_clear_transfer_fault")
	game.call("_dispatch_pass")
	game.call("debug_inject_transfer_fault", "produce_input")
	game.call("_apply_production_cycle", actor, at)
	if colony.call("cargo_of", id) == original and int(colony.call("production_remaining", site)) == 1 \
			and streamer.call("capture_ground_items_at", out, plank) == old_ground:
		passed += 1
	game.call("debug_clear_transfer_fault")
	game.call("_dispatch_pass")
	game.call("_apply_production_cycle", actor, at)
	if (colony.call("cargo_of", id) as Dictionary).is_empty() \
			and int(game.call("ground_item_count", out, plank)) == 4 \
			and int(colony.call("production_remaining", site)) == 0 \
			and not bool(colony.call("production_enabled", site)):
		passed += 1
	finish()


func actual_ready(colony: Object, site: String, advanced: Dictionary, floor: Dictionary) -> bool:
	return bool(advanced.get("completed", false)) and bool(floor.get("ok", false)) \
		and int(colony.call("production_remaining", site)) == 1
