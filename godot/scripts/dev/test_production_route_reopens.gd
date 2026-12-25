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
	print("UF_PRODUCTION_REOPENS passed=%d total=4" % passed)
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-production-reopens-") \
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
	var stock := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	var workshop := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	if stock.is_empty() or workshop.is_empty():
		finish()
		return
	var storage := str(stock.id)
	var bench := str(workshop.id)
	var old: Vector2i = colony.call("building_interact_tile", storage)
	var finish_at: Vector2i = colony.call("building_interact_tile", bench)
	game.call("debug_split_profiles")
	for resident in ids:
		var person := str(resident)
		var actor: Node = game.call("_colonist_by_id", person)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", person, job, 0)
		game.call("debug_set_food", person, 90.0)
	game.call("teleport_colonist", 0, World.tile_center_world(old))
	game.get("fog").call("refresh_visible")
	var log_item := Items.ID_WOOD_LOG
	var bill := "produce:" + bench
	var scheduler: Object = game.get("scheduler")
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	if not bool((colony.call("add_storage", storage, log_item, 1) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", bench, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	for attempt in range(2):
		game.call("_dispatch_pass")
		if str(scheduler.call("owner_of", bill)) != id or str(maker.get("work_kind")) != "produce_fetch":
			finish()
			return
		game.call("debug_block_tile", finish_at)
		# At the genuine completed storage interaction cell, execute normal
		# reserved fetch; it must debit the crate and leave the log in cargo.
		game.call("_apply_production_fetch_cycle", maker, old)
		var cargo: Dictionary = colony.call("cargo_of", id)
		if str(scheduler.call("owner_of", bill)).is_empty() and int(game.call("debug_failures_for", bill)) == 0 \
				and str(cargo.get("item_type_id", "")) == log_item and int(cargo.get("count", 0)) == 1 \
				and int(colony.call("storage_total", storage)) == 0 \
				and int(colony.call("production_remaining", bench)) == 1:
			passed += 1
		game.call("debug_unblock_tile", finish_at)
		if attempt == 0:
			# Re-stage the same log in the crate for a second real dispatch +
			# fetch through a separately blocked route. One input in the world.
			if not bool((colony.call("remove_cargo", id, 1) as Dictionary).get("ok", false)) \
					or not bool((colony.call("add_storage", storage, log_item, 1) as Dictionary).get("ok", false)):
				finish()
				return
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", bill)) == id and str(maker.get("work_kind")) == "produce":
		passed += 1
	for _i in 480:
		if not bool(colony.call("production_enabled", bench)):
			break
		game.call("debug_step_colonists", 0.05)
	var produced := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			produced += int(game.call("ground_item_count", finish_at + Vector2i(x, y), Items.ID_WOOD_PLANK))
	if produced == 1 and int(colony.call("production_remaining", bench)) == 0 \
			and (colony.call("cargo_of", id) as Dictionary).is_empty() \
			and int(colony.call("storage_total", storage)) == 0:
		passed += 1
	finish()
