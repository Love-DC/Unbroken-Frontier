extends SceneTree

const InputPlan := preload("res://scripts/world/production_input.gd")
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
	print("UF_SHARED_SMELTER_BUFFER passed=%d total=4" % passed)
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



func check_source_order() -> bool:
	var supply := InputPlan.GroundSupply.new()
	supply.consider(Vector2i.ZERO, 0, false)
	supply.consider(Vector2i(-2, 0), 4, true)
	supply.consider(Vector2i.UP, 1, true)
	supply.consider(Vector2i.LEFT, 1, true)
	supply.consider(Vector2i.RIGHT, 1, true)
	var row := {"status": "waiting for input"}
	supply.describe(row)
	return supply.candidates.size() == 2 and supply.candidates[1].tile == Vector2i.LEFT \
		and row.ground_input_tile == Vector2i.UP and not row.ground_input_reserved


func run() -> void:
	if not check_source_order():
		printerr("Ground ore priority or tie order changed")
		quit(1)
		return
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-shared-smelter-buffer-") \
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
	var stove := nearest_building(colony, Buildings.TYPE_IRON_SMELTER, here, Vector2i.RIGHT)
	if stove.is_empty():
		finish()
		return
	var bench := str(stove.id)
	var end: Vector2i = colony.call("building_interact_tile", bench)
	var raw := Items.ID_IRON_ORE
	var buffer: Variant = null
	var decoy: Variant = null
	for y in range(-3, 4):
		for x in range(-3, 4):
			var at := end + Vector2i(x, y)
			if maxi(absi(x), absi(y)) < 2 or game.call("_colonist_on_tile", at) != null \
					or not bool(game.call("_stockpile_ground", at)) \
					or not bool((game.call("_plan_direct", here, at, 4096) as Dictionary).get("ok", false)) \
					or not bool((game.call("_plan_direct", at, end, 4096) as Dictionary).get("ok", false)):
				continue
			if buffer == null:
				buffer = at
			elif decoy == null:
				decoy = at
	if not buffer is Vector2i or not decoy is Vector2i:
		finish()
		return
	var ore_tile: Vector2i = buffer
	var copper_tile: Vector2i = decoy
	game.call("debug_split_profiles")
	for resident in ids:
		var person := str(resident)
		var actor: Node = game.call("_colonist_by_id", person)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", person, job, 0)
		game.call("debug_set_food", person, 90.0)
	var raw_record: Dictionary = game.call("debug_add_ground_items", ore_tile, raw, 2)
	var copper_record: Dictionary = game.call("debug_add_ground_items", copper_tile, Items.ID_COPPER_ORE, 1)
	var marked_copper := int(game.call("mark_stockpile_rect", copper_tile, copper_tile, false))
	if not bool(raw_record.get("ok", false)) or not bool(copper_record.get("ok", false)) \
			or marked_copper != 1 or not bool((game.call("command_set_production", bench, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	if (game.call("_production_candidates", ids) as Array).is_empty() \
			and game.call("production_report", bench)[0].status == "waiting for input" \
			and int(game.call("ground_item_count", ore_tile, raw)) == 2:
		passed += 1
	var marked_ore := int(game.call("mark_stockpile_rect", ore_tile, ore_tile, false))
	var scheduler: Object = game.get("scheduler")
	var pickup := str(game.call("_ground_pickup_key", ore_tile))
	var owner := str(ids[1])
	if marked_ore != 1 or not bool(scheduler.call("claim", pickup, owner)):
		finish()
		return
	game.call("_dispatch_pass")
	var held: Dictionary = game.call("production_report", bench)[0]
	if held.get("ground_input_tile") == ore_tile and held.get("ground_input_reserved") == true \
			and (game.call("_production_candidates", ids) as Array).is_empty() \
			and str(scheduler.call("owner_of", pickup)) == owner \
			and game.call("production_report", bench)[0].status == "waiting for input" \
			and int(game.call("ground_item_count", ore_tile, raw)) == 2:
		passed += 1
	scheduler.call("release", pickup, owner)
	# Check material availability before dispatch, without consuming or claiming it.
	var before: Dictionary = game.call("work_dispatch_stats")
	var claims: Dictionary = game.call("work_claims")
	var readiness: Dictionary = game.call("production_report", bench)[0]
	if readiness.get("ground_input_tile") != ore_tile or readiness.get("ground_input_reserved") != false \
			or readiness.status != "waiting for worker" or readiness.input_stored != 0 or readiness.input_free != 0 \
			or before != game.call("work_dispatch_stats") or claims != game.call("work_claims") \
			or int(game.call("ground_item_count", ore_tile, raw)) != 2:
		print("UF_SHARED_SMELTER_BUFFER focused report disagrees with unreserved marked ground: %s" % str(readiness))
		finish()
		return
	if int(game.call("mark_stockpile_rect", ore_tile, ore_tile, true)) != 1 \
			or game.call("production_report", bench)[0].has("ground_input_tile") \
			or int(game.call("mark_stockpile_rect", ore_tile, ore_tile, false)) != 1 \
			or game.call("production_report", bench)[0].get("ground_input_tile") != ore_tile:
		finish()
		return
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", pickup)) == id \
			and str(scheduler.call("owner_of", "produce:" + bench)) == id:
		passed += 1
	for _i in 900:
		if not bool(colony.call("production_enabled", bench)):
			break
		game.call("debug_step_colonists", 0.05)
	var output := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			output += int(game.call("ground_item_count", end + Vector2i(x, y), Items.ID_IRON_INGOT))
	if output == 1 and int(game.call("ground_item_count", ore_tile, raw)) == 0 \
			and int(game.call("ground_item_count", copper_tile, Items.ID_COPPER_ORE)) == 1 \
			and (colony.call("cargo_of", id) as Dictionary).is_empty() \
			and int(colony.call("production_remaining", bench)) == 0:
		passed += 1
	finish()
