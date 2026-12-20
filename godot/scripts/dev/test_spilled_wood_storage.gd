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
	print("UF_SPILLED_WOOD_STORAGE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i, avoid: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if at.distance_squared_to(avoid) < 16:
					continue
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-spilled-wood-storage-") \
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
	var crate_site: Vector2i = here
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var tile := here + Vector2i(x, y)
				if x > 0 or maxi(absi(x), absi(y)) != radius or not _fits(colony, tile):
					continue
				crate_site = tile
				break
			if crate_site != here:
				break
		if crate_site != here:
			break
	if crate_site == here:
		finish()
		return
	var stored: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_STORAGE, crate_site)
	var machine := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT, crate_site)
	if not bool(stored.get("ok", false)) or machine.is_empty():
		finish()
		return
	var depot := str(stored.id)
	var bench := str(machine.id)
	var work: Vector2i = colony.call("building_interact_tile", bench)
	var spill_exit := crate_site + Vector2i.DOWN
	var log := Items.ID_WOOD_LOG
	var plank := Items.ID_WOOD_PLANK
	for offset: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT]:
		if not bool((colony.call("place_building", Buildings.TYPE_WOOD_WALL, crate_site + offset) as Dictionary).get("ok", false)):
			finish()
			return
	for entry: Array in [[log, 3], [plank, 2]]:
		var deposit: Dictionary = colony.call("add_storage", depot, str(entry[0]), int(entry[1]))
		if int(deposit.get("accepted", 0)) != int(entry[1]):
			finish()
			return
	var origin_fill: Dictionary = game.call("debug_add_ground_items", crate_site, Items.ID_COPPER_ORE, Items.MAX_STACK_COUNT - 1)
	var fallback_fill: Dictionary = game.call("debug_add_ground_items", spill_exit, Items.ID_COPPER_ORE, Items.MAX_STACK_COUNT - 3)
	if not bool(origin_fill.get("ok", false)) or not bool(fallback_fill.get("ok", false)):
		finish()
		return
	var hp := int(colony.call("building_health", depot))
	var ordinary := bool(game.call("demolish_building", depot))
	game.call("apply_structure_damage", depot, 1)
	if not ordinary and int(colony.call("building_health", depot)) == hp - 1 \
			and int(colony.call("storage_total", depot)) == 5 and _amount(crate_site, log) + _amount(spill_exit, plank) == 0:
		passed += 1
	game.call("apply_structure_damage", depot, hp)
	if not bool(colony.call("has_building", depot)) and int(colony.call("storage_total", depot)) == 0 \
			and _amount(crate_site, log) == 1 and _amount(spill_exit, log) == 2 \
			and _amount(crate_site, plank) == 0 and _amount(spill_exit, plank) == 1:
		passed += 1
	game.call("apply_structure_damage", depot, hp)
	if _amount(crate_site, log) == 1 and _amount(spill_exit, log) == 2 and _amount(spill_exit, plank) == 1 \
			and _amount(crate_site, Items.ID_COPPER_ORE) == Items.MAX_STACK_COUNT - 1 \
			and _amount(spill_exit, Items.ID_COPPER_ORE) == Items.MAX_STACK_COUNT - 3:
		passed += 1
	game.call("debug_split_profiles")
	for resident in ids:
		var person := str(resident)
		var actor: Node = game.call("_colonist_by_id", person)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", person, job, 0)
		game.call("debug_set_food", person, 90.0)
	game.call("teleport_colonist", 0, World.tile_center_world(spill_exit))
	game.get("fog").call("refresh_visible")
	var pickup: Dictionary = game.call("pickup_from_tile", id, spill_exit, 1, log)
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	var bill: Dictionary = game.call("command_set_production", bench, true, 1)
	game.call("_dispatch_pass")
	for _i in 520:
		if not bool(colony.call("production_enabled", bench)):
			break
		game.call("debug_step_colonists", 0.05)
	var planks := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			planks += _amount(work + Vector2i(x, y), plank)
	if int(pickup.get("taken", 0)) == 1 and bool(bill.get("ok", false)) \
			and _amount(spill_exit, log) == 1 and int(colony.call("carried_count", id)) == 0 \
			and planks == 1 and int(colony.call("production_remaining", bench)) == 0:
		passed += 1
	finish()


func _fits(colony: Object, tile: Vector2i) -> bool:
	if not bool((colony.call("can_place", Buildings.TYPE_WOOD_STORAGE, tile) as Dictionary).get("ok", false)):
		return false
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		var at := tile + offset
		if int(game.call("tile_state", at)) != World.VISIBLE or not bool(game.call("is_tile_walkable", at)) \
				or game.call("_colonist_on_tile", at) != null or bool(game.call("has_ground_items", at)):
			return false
	return true


func _amount(tile: Vector2i, item: String) -> int:
	return int(game.call("ground_item_count", tile, item))
