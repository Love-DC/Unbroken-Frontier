extends SceneTree

## Controlled kitchen fixture on a freshly generated or isolated continued
## colony: finished stoves are staged, but the berries are actually harvested.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var passed := 0
var total := 0
var ids: Array = []
var berry_batch := Recipes.input_count(Recipes.RECIPE_BERRY_MEAL)
var prior_cargo := false
var blocked_source_probe := false
var both_blocked := false


func _initialize() -> void:
	run.call_deferred()


func ck(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("STOCKPILE_STOVE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok


func finish() -> void:
	print("UF_STOCKPILE_STOVE passed=%d total=%d" % [passed, total])
	quit(0 if total == (17 if "--selected-meal-lifecycle" in OS.get_cmdline_user_args() else (9 if "--selected-meal-preflight" in OS.get_cmdline_user_args() else (7 if blocked_source_probe else (13 if prior_cargo else 11)))) and passed == total else 1)


func wait_frames(n: int) -> void:
	for i in n:
		await process_frame


func click(name: String) -> bool:
	var target := current_scene.find_child(name, true, false) as BaseButton
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	var mouse := InputEventMouseMotion.new()
	mouse.position = pos
	mouse.global_position = pos
	root.push_input(mouse, true)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func ground(tile: Vector2i, item: String) -> int:
	return int(game.call("ground_item_count", tile, item))


func open_trips() -> Array:
	var result: Array = []
	var assignments: Dictionary = game.get("_auto_assignments")
	for id in ids:
		var trip: Dictionary = assignments.get(id, {})
		if trip.has("ground_pickup"):
			result.append({"id": id, "trip": trip.duplicate()})
	return result


func wait_trips() -> Array:
	game.call("set_simulation_paused", false)
	var trips: Array = []
	for i in 220:
		trips = open_trips()
		if not trips.is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return trips


func run() -> void:
	prior_cargo = "--prior-cargo" in OS.get_cmdline_user_args()
	both_blocked = "--both-blocked" in OS.get_cmdline_user_args()
	blocked_source_probe = both_blocked or "--blocked-source" in OS.get_cmdline_user_args()
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-stockpile-zone.") == "" \
			or not DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await wait_frames(20)
	if not await click("NewGameButton"):
		finish()
		return
	await wait_frames(8)
	if not await click("Load_colony_1"):
		finish()
		return
	for i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	for i in 150:
		if not bool(game.call("actor_location_restore_pending")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	game.call("set_player_simulation_speed", 3.0)
	ids = game.call("_living_ids")
	var colony: Object = game.call("colony_object")
	for id in ids:
		for job in preload("res://scripts/world/work_settings.gd").KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
	if not ck(ids.size() == 2 and (colony.call("storage_ids") as Array).is_empty(), "continued an actual colony without any storage building"):
		finish()
		return
	if blocked_source_probe:
		await test_blocked_source(colony)
		finish()
		return
	var fog: Object = game.get("fog")
	var source := Vector2i(32767, 32767)
	var actor: Object = game.call("_colonist_by_id", ids[0])
	var here: Vector2i = actor.call("world_tile")
	for key in fog.state.visible_keys():
		var tile := World.tile_from_key(key)
		if not bool(game.call("_stockpile_ground", tile)) or ground(tile, Food.FOOD_ITEM_ID) != 0:
			continue
		var info: Dictionary = game.call("_forage_info", tile, true)
		if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0:
			continue
		if not bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)):
			continue
		source = tile
		break
	if not ck(source.x != 32767 and game.call("mark_berry_rect", source, source, false) == 1,
			"marked a naturally generated visible mature bush, without adding berries"):
		finish()
		return
	game.call("set_work_priority", ids[0], "foraging", 1)
	game.call("set_simulation_paused", false)
	for i in 300:
		if ground(source, Food.FOOD_ITEM_ID) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var natural := ground(source, Food.FOOD_ITEM_ID)
	if not ck(berry_batch > 0 and natural >= berry_batch and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
			"ordinary marked harvest yielded real ground berries, with empty hands"):
		finish()
		return
	game.call("set_work_priority", ids[0], "foraging", 0)
	game.call("mark_berry_rect", source, source, true)
	var stoves: Array[String] = []
	for dx in range(-5, 6):
		for dy in range(-4, 5):
			var point := source + Vector2i(dx, dy)
			if point.distance_squared_to(source) < 4 or not bool(game.call("_stockpile_ground", point)):
				continue
			var proposal: Dictionary = colony.call("can_place", "wood_cookstove", point)
			if not proposal.get("ok", false):
				continue
			var building: Dictionary = game.call("place_building", "wood_cookstove", point)
			if not building.get("ok", false):
				continue
			var id := str(building.id)
			var interact: Vector2i = colony.call("building_interact_tile", id)
			if not bool((game.call("_plan_direct", source, interact, 2000) as Dictionary).get("ok", false)):
				game.call("demolish_building", id)
				continue
			stoves.append(id)
			if stoves.size() == 2:
				break
		if stoves.size() == 2:
			break
	if not ck(stoves.size() == 2, "staged two finished reachable default-recipe stoves"):
		finish()
		return
	for id in ids:
		game.call("set_work_priority", id, "production", 1)
	if "--selected-meal-preflight" in OS.get_cmdline_user_args() or "--selected-meal-lifecycle" in OS.get_cmdline_user_args():
		await test_selected_meal_preflight(colony, stoves, source, natural)
		finish()
		return
	for stove in stoves:
		game.call("command_set_production", stove, true, 1)
	if not ck((game.call("_production_candidates", ids) as Array).is_empty(),
			"without a zone, the old ground stack is not a production offer"):
		finish()
		return
	if not ck(game.call("mark_stockpile_rect", source, source, false) == 1,
			"the same unchanged berry stack is now in a valid visible zone"):
		finish()
		return
	if prior_cargo:
		var carry: Dictionary = colony.call("add_cargo", ids[0], "wood.log", 1)
		if not ck(carry.get("ok", false), "fixture: one worker starts with unrelated existing cargo"):
			finish()
			return
	var competing: Array = await wait_trips()
	if not ck(competing.size() == 1 and ground(source, Food.FOOD_ITEM_ID) == natural,
			"one actual worker reserves the physical pile across two competing stove orders"):
		finish()
		return
	var active_stove := str(competing[0].trip.key).trim_prefix("produce:")
	for stove in stoves:
		game.call("command_set_production", stove, false)
	var scheduler: Object = game.get("scheduler")
	var pile_key := "pickup:%d,%d" % [source.x, source.y]
	if not ck(active_stove in stoves and scheduler.call("owner_of", pile_key) == ""
			and ground(source, Food.FOOD_ITEM_ID) == natural and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
			"pausing orders releases the physical claim without moving the stock"):
		finish()
		return
	game.call("command_set_production", active_stove, true, 1)
	var travelling := await wait_trips()
	if travelling.size() != 1:
		finish()
		return
	game.call("mark_stockpile_rect", source, source, true)
	game.call("set_simulation_paused", false)
	for i in 220:
		if open_trips().is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(open_trips().is_empty() and scheduler.call("owner_of", pile_key) == ""
			and ground(source, Food.FOOD_ITEM_ID) == natural,
			"erasing the zone during the fetch refuses debit and frees the claim"):
		finish()
		return
	if not ck(game.call("mark_stockpile_rect", source, source, false) == 1,
			"re-marking the same natural stack makes the unchanged order eligible"):
		finish()
		return
	var interact: Vector2i = colony.call("building_interact_tile", active_stove)
	var output_cells: Array = game.call("_production_output_cells", interact)
	var output := 0
	game.call("set_simulation_paused", false)
	for i in 420:
		output = _meals_at_stove(output_cells)
		if output > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(output == 1 and ground(source, Food.FOOD_ITEM_ID) == natural - berry_batch
		and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0
		and (colony.call("storage_ids") as Array).is_empty()
		and not bool(colony.call("production_enabled", active_stove)),
		"the ordinary one-batch stove produced one real ground meal from one full batch of natural berries without a pantry or hand order")
	if prior_cargo:
		var held: Dictionary = colony.call("cargo_of", ids[0])
		ck(competing[0].id != ids[0] and held.get("item_type_id") == "wood.log"
			and int(held.get("count", 0)) == 1, "the other worker picked berries without replacing the first worker's original log")
	finish()

## A real natural two-source enclosure reproduced against the initial candidate.
## Test walls and stove are fixtures; both stacks arise by ordinary harvest.
func test_blocked_source(colony: Object) -> void:
	var fog: Object = game.get("fog")
	var sources: Array[Vector2i] = []
	var ring_by_source: Dictionary = {}
	var actor: Object = game.call("_colonist_by_id", ids[0])
	var here: Vector2i = actor.call("world_tile")
	for key in fog.state.visible_keys():
		var tile := World.tile_from_key(key)
		if not bool(game.call("_stockpile_ground", tile)) or ground(tile, Food.FOOD_ITEM_ID) != 0 \
				or (not sources.is_empty() and tile.distance_squared_to(sources[0]) < 16):
			continue
		var info: Dictionary = game.call("_forage_info", tile, true)
		if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0:
			continue
		if not bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)):
			continue
		var ring: Array[Vector2i] = []
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				var wall := tile + Vector2i(dx, dy)
				if wall != tile and bool((colony.call("can_place", "wood_wall", wall) as Dictionary).get("ok", false)):
					ring.append(wall)
		if ring.size() != 8:
			continue
		sources.append(tile)
		ring_by_source[tile] = ring
		if sources.size() == 2:
			break
	if not ck(sources.size() == 2, "two naturally ripe visible sources with legal future enclosing walls"):
		return
	for tile in sources:
		game.call("mark_berry_rect", tile, tile, false)
	for id in ids:
		game.call("set_work_priority", id, "foraging", 1)
	game.call("set_simulation_paused", false)
	for i in 350:
		if ground(sources[0], Food.FOOD_ITEM_ID) > 0 and ground(sources[1], Food.FOOD_ITEM_ID) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var stock := {}
	for tile in sources:
		game.call("mark_berry_rect", tile, tile, true)
		game.call("mark_stockpile_rect", tile, tile, false)
		stock[tile] = ground(tile, Food.FOOD_ITEM_ID)
	for id in ids:
		game.call("set_work_priority", id, "foraging", 0)
		game.call("set_work_priority", id, "production", 1)
	if not ck(stock[sources[0]] >= berry_batch and stock[sources[1]] >= berry_batch, "both designated ground stacks came from ordinary natural harvest"):
		return
	var stove := ""
	var interact := Vector2i.ZERO
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var origin := sources[0] + Vector2i(dx, dy)
			if sources.any(func(tile): return (tile as Vector2i).distance_squared_to(origin) < 9):
				continue
			if not bool(game.call("_stockpile_ground", origin)):
				continue
			var placement: Dictionary = game.call("place_building", "wood_cookstove", origin)
			if not placement.get("ok", false):
				continue
			stove = str(placement.id)
			interact = colony.call("building_interact_tile", stove)
			if sources.all(func(tile): return (tile as Vector2i).distance_squared_to(interact) >= 9 \
					and (tile as Vector2i).distance_squared_to(interact) <= 49 and bool((game.call("_plan_direct", tile, interact, 2000) as Dictionary).get("ok", false))):
				break
			game.call("demolish_building", stove)
			stove = ""
		if stove != "":
			break
	if not ck(stove != "" and bool((game.call("command_set_production", stove, true, 1) as Dictionary).get("ok", false)),
			"both sources initially connect to one actual ordered stove"):
		return
	var original: Array = game.call("_production_candidates", ids)
	if original.size() != 1:
		return
	var blocked: Vector2i = original[0].tile
	var reachable: Vector2i = sources[1] if blocked == sources[0] else sources[0]
	# Move both actors to the already-routable stove side, so neither is
	# standing inside or on the wall fixture after harvesting.
	game.call("command_set_production", stove, false)
	game.call("set_simulation_paused", false)
	for id in ids:
		for i in ids.size():
			if ids[i] == id:
				game.call("select_colonist", i)
		game.call("command_selected_move", World.tile_center_world(interact))
	for i in 250:
		if ids.all(func(id): return game.call("_colonist_by_id", id).call("world_tile") == interact):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	# Stop any production that started during movement setup before it could
	# consume a pile. The no-order movement below normally makes this moot.
	game.call("command_set_production", stove, false)
	var walls := true
	for tile in ring_by_source[blocked]:
		walls = bool((game.call("place_building", "wood_wall", tile) as Dictionary).get("ok", false)) and walls
	game.get("walkability").call("invalidate")
	if not ck(walls and game.call("tile_state", blocked) == World.VISIBLE
			and game.call("tile_state", reachable) == World.VISIBLE and not bool((game.call("_plan_direct", interact, blocked, 2000) as Dictionary).get("ok", false))
			and bool((game.call("_plan_direct", interact, reachable, 2000) as Dictionary).get("ok", false))
			and ground(blocked, Food.FOOD_ITEM_ID) == stock[blocked]
			and ground(reachable, Food.FOOD_ITEM_ID) == stock[reachable],
			"nearest originally selected pile is now actually sealed, visible and stocked; other pile still has both legs"):
		return
	if both_blocked:
		var more_walls := true
		for tile in ring_by_source[reachable]:
			more_walls = bool((game.call("place_building", "wood_wall", tile) as Dictionary).get("ok", false)) and more_walls
		game.get("walkability").call("invalidate")
		var left: Dictionary = game.call("_plan_direct", blocked, interact, 1024)
		var right: Dictionary = game.call("_plan_direct", reachable, interact, 1024)
		if not ck(more_walls and str(left.get("reason", "")).begins_with("no_path:")
				and str(right.get("reason", "")).begins_with("no_path:"),
				"both visible untraversable piles prove no path within the original search budget"):
			return
		game.call("command_set_production", stove, true, 1)
		game.call("set_simulation_paused", false)
		await wait_frames(150)
		game.call("set_simulation_paused", true)
		var no_meal := true
		for tile in game.call("_production_output_cells", interact):
			no_meal = no_meal and ground(tile, Food.MEAL_ITEM_ID) == 0
		ck(no_meal and ground(blocked, Food.FOOD_ITEM_ID) == stock[blocked]
			and ground(reachable, Food.FOOD_ITEM_ID) == stock[reachable]
			and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
			"alternating two failed routes consumes neither pile and delivers nothing")
		return
	# A normal manual pickup that arrives after a plausible observed offer
	# owns the physical reservation. Cancel it before movement so both
	# natural quantities remain an exact control for the subsequent job.
	game.call("select_colonist", 0)
	game.call("mark_stockpile_rect", blocked, blocked, true)
	game.call("command_set_production", stove, true, 1)
	var observed: Array = game.call("_production_candidates", ids)
	var manual_id := str(game.call("selected_colonist_id"))
	var visitor_id := str(ids[0]) if ids[1] == manual_id else str(ids[1])
	var manual: Dictionary = game.call("command_selected_pickup", reachable)
	var scheduler: Object = game.get("scheduler")
	var pickup_key := "pickup:%d,%d" % [reachable.x, reachable.y]
	var visitor: Object = game.call("_colonist_by_id", visitor_id)
	var refused := false
	if observed.size() == 1:
		var candidate: Dictionary = observed[0]
		candidate.plan = game.call("_plan_direct", interact, reachable, 2000)
		refused = not bool(game.call("_assign_work", visitor, visitor_id, candidate))
	if not manual.get("ok", false) or not refused or scheduler.call("owner_of", pickup_key) != manual_id:
		print("STOCKPILE_LATE_CLAIM_DIAG ", [manual, observed.size(), manual_id, visitor_id,
			scheduler.call("owner_of", pickup_key), refused])
	ck(manual.get("ok", false) and refused and scheduler.call("owner_of", pickup_key) == manual_id
		and ground(reachable, Food.FOOD_ITEM_ID) == stock[reachable],
		"the real late manual reservation overrides the stale automatic offer without removing any berries")
	game.call("_colonist_by_id", manual_id).call("stop")
	game.call("_release_finished_manual_claims")
	game.call("mark_stockpile_rect", blocked, blocked, false)
	var output_cells: Array = game.call("_production_output_cells", interact)
	var output := 0
	game.call("set_simulation_paused", false)
	for i in 350:
		output = _meals_at_stove(output_cells)
		if output > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(output == 1 and ground(blocked, Food.FOOD_ITEM_ID) == stock[blocked]
		and ground(reachable, Food.FOOD_ITEM_ID) == int(stock[reachable]) - berry_batch,
		"real stove falls through to the reachable natural pile; sealed pile untouched")


func test_selected_meal_preflight(colony: Object, stoves: Array[String], source: Vector2i, natural: int) -> void:
	var selected: String = str(ids[0])
	var other: String = str(ids[1])
	var target: String = stoves[0]
	var rival: String = stoves[1]
	game.call("command_set_production", rival, true, 1)
	game.call("mark_stockpile_rect", source, source, false)
	var zone: Dictionary = game.call("preview_selected_meal_trip", target, selected)
	ck(zone.get("actor_id") == selected and zone.get("building_id") == target
		and not str(zone.get("ground_pickup", "")).is_empty() and zone.get("tile") == source,
		"targeted preview keeps exact actor and dormant stove even with another enabled stove")
	var scheduler: Object = game.get("scheduler")
	ck(not bool(colony.call("production_enabled", target)) and bool(colony.call("production_enabled", rival))
		and scheduler.call("owner_of", "produce:" + target) == ""
		and scheduler.call("owner_of", "pickup:%d,%d" % [source.x, source.y]) == ""
		and ground(source, Food.FOOD_ITEM_ID) == natural,
		"zone preview neither enables target nor moves or claims a berry")
	# New settlers deliberately share a work profile. Split only the chosen actor
	# before toggling its priority, so the other resident is a real eligible control.
	var selected_profile: String = str(game.call("work_profile_of", selected))
	var copy: Dictionary = game.call("duplicate_work_profile", selected_profile, "Test selected meal")
	var split: Dictionary = game.call("assign_work_profile", [selected], str(copy.get("id", ""))) if bool(copy.get("ok", false)) else {}
	var disabled: bool = bool(split.get("ok", false)) and bool(game.call("set_work_priority", selected, "production", 0))
	ck(disabled and int(game.call("work_priority_of", selected, "production")) == 0
		and int(game.call("work_priority_of", other, "production")) > 0
		and (game.call("preview_selected_meal_trip", target, selected) as Dictionary).is_empty()
		and not (game.call("preview_selected_meal_trip", target, other) as Dictionary).is_empty(),
		"an ineligible chosen worker is not replaced by an eligible colleague")
	game.call("set_work_priority", selected, "production", 1)
	game.call("command_set_production", rival, false)
	game.call("mark_stockpile_rect", source, source, true)
	var pantry := ""
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var candidate := source + Vector2i(dx, dy)
			if not bool(game.call("_stockpile_ground", candidate)):
				continue
			var made: Dictionary = game.call("place_building", "wood_food_bin", candidate)
			if not made.get("ok", false):
				continue
			var id := str(made.id)
			var tile: Vector2i = colony.call("building_interact_tile", id)
			var worker: Object = game.call("_colonist_by_id", selected)
			if not bool((game.call("_plan_direct", worker.call("world_tile"), tile, 2000) as Dictionary).get("ok", false)) \
					or not bool((game.call("_plan_direct", tile, colony.call("building_interact_tile", target), 2000) as Dictionary).get("ok", false)):
				game.call("demolish_building", id)
				continue
			pantry = id
			break
		if not pantry.is_empty():
			break
	if pantry.is_empty() or not bool((colony.call("add_storage", pantry, Food.FOOD_ITEM_ID, berry_batch) as Dictionary).get("ok", false)):
		ck(false, "controlled pantry fixture has a reachable stocked source")
		return
	var crate: Dictionary = game.call("preview_selected_meal_trip", target, selected)
	ck(crate.get("actor_id") == selected and crate.get("building_id") == target
		and crate.get("storage") == pantry and str(crate.get("ground_pickup", "")).is_empty(),
		"the same exact actor can preflight a real pantry fetch")
	ck(int(colony.call("storage_total", pantry, Food.FOOD_ITEM_ID)) == berry_batch
		and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0
		and not bool(colony.call("production_enabled", target)),
		"pantry preflight leaves stock, cargo and the shared order untouched")
	if "--selected-meal-lifecycle" in OS.get_cmdline_user_args():
		await _test_selected_meal_lifecycle(colony, target, pantry, selected, other)


func _wait_selected_meal_condition(predicate: Callable, limit: int) -> bool:
	game.call("set_simulation_paused", false)
	for frame in range(limit):
		if bool(predicate.call()):
			game.call("set_simulation_paused", true)
			return true
		await process_frame
	game.call("set_simulation_paused", true)
	return bool(predicate.call())


## The worker can occupy the interaction tile between preview and output.
## Count the whole footprint so a duplicate on a different cell also fails.
func _meals_at_stove(cells: Array) -> int:
	var count := 0
	for tile: Vector2i in cells:
		count += ground(tile, Food.MEAL_ITEM_ID)
	return count


func _test_selected_meal_lifecycle(colony: Object, target: String, pantry: String, selected: String, other: String) -> void:
	var scheduler: Object = game.get("scheduler")
	var ledger: Array = colony.call("production_report_as_array")
	var output: Array = game.call("_production_output_cells", colony.call("building_interact_tile", target))
	var before := _meals_at_stove(output)
	var start: bool = game.call("_begin_selected_meal_trip", target, selected)
	ck(start and not bool(game.call("_begin_selected_meal_trip", target, other))
		and not bool((game.call("command_set_production", target, true, 1) as Dictionary).get("ok", false))
		and not bool((game.call("_command_set_meal_reserve", target) as Dictionary).get("ok", false))
		and not bool(colony.call("meal_reserve", target))
		and scheduler.call("owner_of", "produce:" + target) == selected
		and colony.call("production_report_as_array") == ledger,
		"only chosen worker holds the stove; both shared bill and reserve are refused")
	if not start:
		return
	var fetched := await _wait_selected_meal_condition(func() -> bool:
		var picked: Dictionary = colony.call("cargo_of", selected)
		return picked.get("item_type_id") == Food.FOOD_ITEM_ID and int(picked.get("count", 0)) == berry_batch, 480)
	ck(fetched and int(colony.call("storage_total", pantry, Food.FOOD_ITEM_ID)) == 0
		and (colony.call("cargo_of", other) as Dictionary).is_empty(),
		"real pantry transfer puts the entire batch on the chosen worker")
	if not fetched:
		return
	var actor: Node = game.call("_colonist_by_id", selected)
	actor.call("stop")
	game.call("_detach_auto", actor, "test interruption after fetch")
	var held: Dictionary = colony.call("cargo_of", selected)
	ck(scheduler.call("owner_of", "produce:" + target) == "" and game.call("_selected_meal_at", target) == ""
		and held.get("item_type_id") == Food.FOOD_ITEM_ID and int(held.get("count", 0)) == berry_batch
		and int(colony.call("storage_total", pantry, Food.FOOD_ITEM_ID)) == 0
		and _meals_at_stove(output) == before and colony.call("production_report_as_array") == ledger,
		"interruption releases the stove, keeps the batch on the chosen worker, and neither shared bill nor meal appears")
	var retry: bool = game.call("_begin_selected_meal_trip", target, selected)
	var finished := false
	if retry:
		finished = await _wait_selected_meal_condition(func() -> bool: return _meals_at_stove(output) == before + 1, 580)
	ck(finished and (colony.call("cargo_of", selected) as Dictionary).is_empty()
		and scheduler.call("owner_of", "produce:" + target) == ""
		and colony.call("production_report_as_array") == ledger,
		"new explicit request cooks exactly one meal and never writes a shared order")
	if not finished:
		return
	var supplied: Dictionary = colony.call("add_storage", pantry, Food.FOOD_ITEM_ID, berry_batch)
	var began_before_save: bool = supplied.get("ok", false) and game.call("_begin_selected_meal_trip", target, selected)
	var slot: String = game.call("session_slot")
	var saved: bool = began_before_save and game.call("save_slot", slot)
	var loaded: Dictionary = game.call("load_slot", slot) if saved else {}
	ck(loaded.get("ok", false), "reload an isolated slot with a transient request in flight")
	if not loaded.get("ok", false):
		return
	var restored: Object = game.call("colony_object")
	ck(game.call("_selected_meal_at", target) == "" and (game.get("_auto_assignments") as Dictionary).is_empty()
		and restored.call("production_report_as_array") == ledger,
		"load clears the transient request and never turns it into an active general bill")
	var transferred := await _wait_selected_meal_condition(func() -> bool:
		return (_meals_at_stove(output) != before + 1
			or not str(game.call("_selected_meal_at", target)).is_empty()
			or int(restored.call("storage_total", pantry, Food.FOOD_ITEM_ID)) != berry_batch), 95)
	ck(not transferred and int(restored.call("cargo_total", Food.FOOD_ITEM_ID)) == 0
		and (restored.call("cargo_of", other) as Dictionary).is_empty(),
		"even with eligible workers, reload cannot transfer the order or consume another ingredient")
	var reserve: Dictionary = game.call("_command_set_meal_reserve", target)
	ck(bool(reserve.get("ok", false)) and bool(restored.call("meal_reserve", target)),
		"ordinary reserve remains available when no named worker owns the stove")
