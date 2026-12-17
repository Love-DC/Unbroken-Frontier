extends SceneTree

## Controlled kitchen fixture on a freshly generated or isolated continued
## colony: finished stoves are staged, but the berries are actually harvested.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var passed := 0
var total := 0
var ids: Array = []
var prior_cargo := false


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
	quit(0 if total == (13 if prior_cargo else 11) and passed == total else 1)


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
	if not ck(natural > 0 and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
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
	var output := 0
	game.call("set_simulation_paused", false)
	for i in 420:
		for tile in game.call("_production_output_cells", interact):
			output = maxi(output, ground(tile, Food.MEAL_ITEM_ID))
		if output > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(output == 1 and ground(source, Food.FOOD_ITEM_ID) == natural - 1
		and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0
		and (colony.call("storage_ids") as Array).is_empty()
		and not bool(colony.call("production_enabled", active_stove)),
		"the ordinary one-batch stove produced one real ground meal from one natural berry without a pantry or hand order")
	if prior_cargo:
		var held: Dictionary = colony.call("cargo_of", ids[0])
		ck(competing[0].id != ids[0] and held.get("item_type_id") == "wood.log"
			and int(held.get("count", 0)) == 1, "the other worker picked berries without replacing the first worker's original log")
	finish()
