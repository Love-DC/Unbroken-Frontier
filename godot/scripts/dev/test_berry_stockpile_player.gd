extends SceneTree

## Official new colony; only the finished stove is staged. Fruit and all
## transfers follow ordinary orders and automatic work. No pantry is staged.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var cold := false
var food_claim := false
var mixed_race := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BERRY_ZONE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BERRY_ZONE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (7 if food_claim or mixed_race else (3 if cold else 8)) else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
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


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func mark_ground(tile: Vector2i) -> bool:
	game.call("debug_move_camera", World.tile_center_world(tile) - Vector2(130, 40))
	await frames(10)
	await key(KEY_B)
	await frames(20)
	if not await click_node("Category_zones", hud):
		return false
	await frames(20)
	if not await click_node("MarkStockpile", hud):
		return false
	await frames(20)
	var p := point(tile)
	var motion := InputEventMouseMotion.new()
	motion.position = p
	motion.global_position = p
	root.push_input(motion, true)
	await process_frame
	if game.call("_world_pointer_blocks_selection", p):
		return false
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = p
		event.global_position = p
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
		event.pressed = held
		if held:
			Input.parse_input_event(event)
			Input.flush_buffered_events()
		root.push_input(event, true)
		if not held:
			Input.parse_input_event(event)
			Input.flush_buffered_events()
		await frames(3)
	return game.get("work_settings").stockpile_tiles.has(tile)


func count(tile: Vector2i, item: String) -> int:
	return int(game.call("ground_item_count", tile, item))


func find_source(actor: Object) -> Vector2i:
	var fog: Object = game.get("fog")
	var here: Vector2i = actor.call("world_tile")
	for key_v in fog.state.visible_keys():
		var tile := World.tile_from_key(key_v)
		var info: Dictionary = game.call("_forage_info", tile, true)
		if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0:
			continue
		if bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)) \
				and bool((game.call("_plan_direct", here, tile, 2000) as Dictionary).get("ok", false)):
			return tile
	return Vector2i(32767, 32767)


func run() -> void:
	food_claim = "--food-claim" in OS.get_cmdline_user_args()
	mixed_race = "--mixed-race" in OS.get_cmdline_user_args()
	cold = food_claim or mixed_race or "--read" in OS.get_cmdline_user_args()
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-stockpile-zone.") == "" \
			or DirAccess.dir_exists_absolute("user://saves") != cold:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	for _i in 30:
		await process_frame
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not ck(await click_node("Load_colony_1" if cold else "CreateColony", current_scene),
			"formal Continue in a new process" if cold else "formal menu creates a clean colony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	if cold:
		var f := FileAccess.open("user://berry-zone-witness.json", FileAccess.READ)
		var witness: Dictionary = JSON.parse_string(f.get_as_text()) if f != null else {}
		var zone := Vector2i(int(witness.get("x", 0)), int(witness.get("y", 0)))
		var meal := Vector2i(int(witness.get("meal_x", 0)), int(witness.get("meal_y", 0)))
		ck(settings.stockpile_tiles.has(zone) and count(zone, Food.FOOD_ITEM_ID) == int(witness.get("remaining", -1)),
			"same zone and exact remaining berries restore")
		ck(count(meal, Food.MEAL_ITEM_ID) == 1 and (colony.call("storage_ids") as Array).is_empty()
			and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
			"same meal restores on the ground, without copied warehouse or cargo items")
		if food_claim:
			await test_food_claim(colony, zone, meal)
		if mixed_race:
			await test_mixed_race(colony, zone)
		finish()
		return
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	for id in ids:
		for job in preload("res://scripts/world/work_settings.gd").KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
	var actor: Object = game.call("_colonist_by_id", ids[0])
	var source := find_source(actor)
	for step in 4:
		if source.x != 32767:
			break
		var here: Vector2i = actor.call("world_tile")
		var natural: Dictionary = game.call("debug_find_plant", here - Vector2i(35, 35), here + Vector2i(35, 35), "mature")
		if not natural.get("found", false):
			break
		var bound: Vector2i = natural.tile
		var best := here
		var distance := here.distance_squared_to(bound)
		for dx in range(-5, 6):
			for dy in range(-5, 6):
				var spot := here + Vector2i(dx, dy)
				if game.call("tile_state", spot) != World.VISIBLE or spot.distance_squared_to(bound) >= distance:
					continue
				if bool((game.call("_plan_direct", here, spot, 2000) as Dictionary).get("ok", false)):
					best = spot
					distance = spot.distance_squared_to(bound)
		if best == here:
			break
		game.call("select_colonist", 0)
		game.call("command_selected_move", World.tile_center_world(best))
		game.call("set_simulation_paused", false)
		for _i in 240:
			if actor.call("world_tile") == best:
				break
			await process_frame
		game.call("set_simulation_paused", true)
		source = find_source(actor)
	if not ck(source.x != 32767 and game.call("mark_berry_rect", source, source, false) == 1,
			"ordinary harvest mark targets a visible naturally generated ripe berry plant"):
		finish()
		return
	game.call("set_work_priority", ids[0], "foraging", 1)
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 300:
		if count(source, Food.FOOD_ITEM_ID) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var natural := count(source, Food.FOOD_ITEM_ID)
	game.call("mark_berry_rect", source, source, true)
	game.call("set_work_priority", ids[0], "foraging", 0)
	if not ck(natural > 0 and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
			"ordinary automated harvest deposited natural berries outside the future zone"):
		finish()
		return
	var zone := Vector2i(32767, 32767)
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var spot := source + Vector2i(dx, dy)
			if spot.distance_squared_to(source) < 9 or not bool(game.call("_stockpile_ground", spot)) \
					or count(spot, Food.FOOD_ITEM_ID) != 0:
				continue
			if bool((game.call("_plan_direct", source, spot, 2000) as Dictionary).get("ok", false)):
				zone = spot
				break
		if zone.x != 32767:
			break
	if not ck(zone.x != 32767 and await mark_ground(zone), "Architect > Zones marks a different reachable ground tile"):
		finish()
		return
	for id in ids:
		game.call("set_work_priority", id, "hauling", 1)
	game.call("set_simulation_paused", false)
	for _i in 350:
		if count(zone, Food.FOOD_ITEM_ID) == natural:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(count(zone, Food.FOOD_ITEM_ID) == natural and count(source, Food.FOOD_ITEM_ID) == 0
			and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0
			and (colony.call("storage_ids") as Array).is_empty(),
			"automatic work moved the same raw berries from outside to marked ground without a pantry or duplicate cargo"):
		finish()
		return
	var stove := ""
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var spot := zone + Vector2i(dx, dy)
			if spot.distance_squared_to(zone) < 9 or spot.distance_squared_to(zone) > 36 \
					or not bool(game.call("_stockpile_ground", spot)):
				continue
			var result: Dictionary = game.call("place_building", "wood_cookstove", spot)
			if not result.get("ok", false):
				continue
			var id := str(result.id)
			var interact: Vector2i = colony.call("building_interact_tile", id)
			if bool((game.call("_plan_direct", zone, interact, 2000) as Dictionary).get("ok", false)):
				stove = id
				break
			game.call("demolish_building", id)
		if stove != "":
			break
	if not ck(stove != "" and bool((game.call("command_set_production", stove, true, 1) as Dictionary).get("ok", false)),
			"staged and normally ordered one batch at a reachable finished standard stove"):
		finish()
		return
	for id in ids:
		game.call("set_work_priority", id, "production", 1)
	var output := Vector2i(32767, 32767)
	var interact: Vector2i = colony.call("building_interact_tile", stove)
	game.call("set_simulation_paused", false)
	for _i in 430:
		for spot in game.call("_production_output_cells", interact):
			if count(spot, Food.MEAL_ITEM_ID) == 1:
				output = spot
				break
		if output.x != 32767:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(output.x != 32767 and count(source, Food.FOOD_ITEM_ID) == 0
			and count(zone, Food.FOOD_ITEM_ID) == natural - 1
			and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == 0,
			"stove consumed exactly one zoned berry and placed exactly one meal on the floor"):
		finish()
		return
	await key(KEY_F5)
	await frames(18)
	var f := FileAccess.open("user://berry-zone-witness.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"x": zone.x, "y": zone.y, "remaining": natural - 1,
			"meal_x": output.x, "meal_y": output.y}))
		f.close()
	ck(f != null and FileAccess.file_exists("user://saves/colony_1/world.json"), "normal F5 persisted the actual colony slot")
	finish()

## Controlled hunger and mixed cargo cases run on different copies of the
## verified save. They intentionally stage loads; unrelated to natural yield.
func nearby_empty(origin: Vector2i) -> Vector2i:
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := origin + Vector2i(dx, dy)
			if tile.distance_squared_to(origin) < 4 or tile.distance_squared_to(origin) > 25:
				continue
			if not bool(game.call("_stockpile_ground", tile)):
				continue
			var ground: Dictionary = game.call("ground_items_at", tile)
			if (ground.get("items", []) as Array).is_empty() \
					and bool((game.call("_plan_direct", origin, tile, 2000) as Dictionary).get("ok", false)):
				return tile
	return Vector2i(32767, 32767)


func marked_trip(id: String, source: Vector2i, target: Vector2i, item: String, kind: String) -> Dictionary:
	var candidates: Array = game.call("_haul_candidates", game.call("_living_ids"))
	for c: Dictionary in candidates:
		if c.get("stockpile_destination") != target or c.get("work_kind") != kind or c.get("item") != item:
			continue
		if (kind == "pickup" and c.get("tile") != source) or (kind == "haul" and c.get("carrier") != id):
			continue
		var actor: Object = game.call("_colonist_by_id", id)
		c.plan = game.call("_plan_direct", actor.call("world_tile"), c.tile, 2000)
		return c
	return {}


func test_food_claim(colony: Object, zone: Vector2i, meal: Vector2i) -> void:
	var ids: Array = game.call("_living_ids")
	var source := nearby_empty(zone)
	if ids.size() != 2 or source.x == 32767:
		return
	var eater: String = str(ids[0])
	var hauler: String = str(ids[1])
	for id in ids:
		game.call("set_work_priority", id, "production", 0)
		game.call("set_work_priority", id, "hauling", 1)
	game.call("debug_remove_ground_items", meal, Food.MEAL_ITEM_ID, 1)
	var remainder := count(zone, Food.FOOD_ITEM_ID)
	if remainder > 0:
		game.call("debug_remove_ground_items", zone, Food.FOOD_ITEM_ID, remainder)
	var staged: Dictionary = game.call("debug_add_ground_items", source, Food.FOOD_ITEM_ID, 2)
	var truck: Node2D = game.call("_colonist_by_id", hauler)
	var trip := marked_trip(hauler, source, zone, Food.FOOD_ITEM_ID, "pickup")
	if not ck(staged.get("ok", false) and not trip.is_empty()
			and bool(game.call("_assign_work", truck, hauler, trip)),
			"fixture: actual berry haul claim and route begin before the second actor seeks food"):
		return
	var hungry := Food.SEEK_THRESHOLD - 1.0
	var drained := (float(colony.call("food_value", eater)) - hungry) / Food.DRAIN_PER_SIMULATED_SECOND
	colony.call("advance_food", drained, [eater])
	game.call("_dispatch_food")
	var scheduler: Object = game.get("scheduler")
	var food_key: String = game.call("_food_target_key", source)
	if not ck(scheduler.call("owner_of", food_key) == eater and count(source, Food.FOOD_ITEM_ID) == 2,
			"ordinary food seeking took an actual claim on that same physical ripe stack"):
		return
	# At the already assigned hauler's commit position, before either agent
	# gets a tick to consume. Run the actual handler, not a ledger imitation.
	truck.global_position = World.tile_center_world(source)
	game.call("_apply_pickup_cycle", truck, source)
	if not ck(count(source, Food.FOOD_ITEM_ID) == 2 and int(colony.call("carried_count", hauler)) == 0
			and scheduler.call("owner_of", food_key) == eater,
			"late hungry reservation prevents automatic debit; no berry changed hands"):
		return
	for id in ids:
		game.call("set_work_priority", id, "hauling", 0)
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 225:
		if count(source, Food.FOOD_ITEM_ID) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(count(source, Food.FOOD_ITEM_ID) == 1 and float(colony.call("food_value", eater)) > Food.SEEK_THRESHOLD
			and int(colony.call("carried_count", hauler)) == 0,
			"the hungry resident really ate one first; the other berry remains at its source")


func test_mixed_race(colony: Object, zone: Vector2i) -> void:
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		return
	var other := nearby_empty(zone)
	if other.x == 32767:
		return
	var fruit := Food.FOOD_ITEM_ID
	var wood := "wood.log"
	var remainder := count(zone, fruit)
	if remainder > 0:
		game.call("debug_remove_ground_items", zone, fruit, remainder)
	for id in ids:
		game.call("set_work_priority", id, "production", 0)
		game.call("set_work_priority", id, "hauling", 1)
	var types := [fruit, wood]
	var staged := true
	for i in ids.size():
		staged = staged and bool((colony.call("add_cargo", ids[i], types[i], 1) as Dictionary).get("ok", false))
	if not ck(staged and count(zone, fruit) == 0 and count(zone, wood) == 0,
			"fixture: one empty zone cell; one worker carries berries, the other carries wood"):
		return
	var accepted := 0
	for i in ids.size():
		var row := marked_trip(str(ids[i]), zone, zone, types[i], "haul")
		if row.is_empty():
			break
		var actor: Object = game.call("_colonist_by_id", ids[i])
		if bool(game.call("_assign_work", actor, str(ids[i]), row)):
			accepted += 1
	if not ck(accepted == 2, "both original haul paths were assigned to the same still-empty destination"):
		return
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 210:
		if ids.all(func(id): return not bool(game.call("_colonist_by_id", id).get("has_work_target"))):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var landed_one := count(zone, fruit) + count(zone, wood) == 1
	var carried_one := int(colony.call("cargo_total", fruit)) + int(colony.call("cargo_total", wood)) == 1
	if not ck(landed_one and carried_one, "the actual second delivery refuses to mix and preserves the other load"):
		return
	game.call("mark_stockpile_rect", other, other, false)
	game.call("set_simulation_paused", false)
	for _i in 220:
		if count(other, fruit) + count(other, wood) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(count(zone, fruit) + count(other, fruit) == 1 and count(zone, wood) + count(other, wood) == 1
			and count(other, fruit) + count(other, wood) == 1
			and int(colony.call("cargo_total", fruit)) + int(colony.call("cargo_total", wood)) == 0,
			"the retained cargo is physically delivered on another valid cell; both real items are counted once")
