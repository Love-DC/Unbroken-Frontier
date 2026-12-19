extends "res://scripts/dev/test_standalone_item_window.gd"

const CAKE_ACTION := "eat_registered_from_ground:" + CAKE
const RAW_MEAT_ACTION := "eat_registered_from_ground:" + Meat
const Work := preload("res://scripts/world/work_settings.gd")


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("DATA_GROUND_EAT %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_DATA_GROUND_EAT passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 3 else 1)


func exact_window() -> bool:
	return Guard.exact_native_window("uf-data-ground-eat")


func find_food_tile(here: Vector2i) -> Vector2i:
	for radius in range(2, 5):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := here + Vector2i(x, y)
				if game.call("tile_state", tile) == World.VISIBLE and not bool(game.call("has_ground_items", tile)) \
						and bool(game.call("is_tile_walkable", tile)) and game.call("_colonist_on_tile", tile) == null \
						and bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
					return tile
	return Vector2i(32767, 32767)


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var aid := str(ids[0])
	var bid := str(ids[1])
	var b: Node2D = game.call("_colonist_by_id", bid)
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var at := find_food_tile(b.call("world_tile"))
	if at.x == 32767 or not bool(game.call("_add_ground_items", at, CAKE, 2).get("ok", false)) \
			or not bool(game.call("_add_ground_items", at, Food.FOOD_ITEM_ID, 1).get("ok", false)) \
			or not bool(game.call("_add_ground_items", at, Meat, 1).get("ok", false)):
		finish()
		return
	game.call("debug_set_food", aid, 90.0)
	game.call("debug_set_food", bid, 55.0)
	var chosen: bool = await choose_actor(b, bid)
	var rows: Array = await open_site(at)
	var cake_row := row_index(rows, CAKE_ACTION)
	var berry_row := row_index(rows, "eat_ground_berry")
	if not ck(chosen and cake_row >= 0 and berry_row >= 0 and berry_row < cake_row \
			and str(rows[cake_row].get("label", "")).contains(ItemTypes.display_key(CAKE)) \
			and row_index(rows, RAW_MEAT_ACTION) < 0 and Food.restore_for(Meat) == 0.0,
			"native mixed-pile menu offers an exact registered snack and legacy berry separately, not inedible meat"):
		finish()
		return
	await click_row(cake_row)
	var scheduler: Object = game.get("scheduler")
	var key: String = game.call("_food_target_key", at)
	var denied_a: Dictionary = game.call("pickup_from_tile", aid, at, 1, CAKE)
	var denied_b: Dictionary = game.call("pickup_from_tile", bid, at, 1, CAKE)
	if not ck(str(scheduler.call("owner_of", key)) == bid and not denied_a.get("ok", false) \
			and not denied_b.get("ok", false) and int(game.call("ground_item_count", at, CAKE)) == 2,
			"real click reserves the specific snack for B; ordinary pickup by either resident cannot bypass it"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < deadline and float(colony.call("food_value", bid)) < 85.0:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(float(colony.call("food_value", bid)) >= 85.0 and float(colony.call("food_value", bid)) <= 87.0 \
		and float(colony.call("food_value", aid)) <= 90.0 and int(game.call("ground_item_count", at, CAKE)) == 1 \
		and int(game.call("ground_item_count", at, Food.FOOD_ITEM_ID)) == 1 \
		and int(game.call("ground_item_count", at, Meat)) == 1 and str(scheduler.call("owner_of", key)).is_empty(),
		"B receives the registered snack's nutrition; only that physical item is consumed, not the berry or meat")
	finish()
