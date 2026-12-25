extends "res://scripts/dev/test_seed_reservation_window.gd"

const Work := preload("res://scripts/world/work_settings.gd")
const BERRY := "food.berry"
const Plant := preload("res://scripts/world/plant_types.gd")


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("GROUND_SEED_RESERVATION %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUND_SEED_RESERVATION passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


func exact_window() -> bool:
	return Guard.exact_native_window("uf-ground-seed-reservation")


func source_for(a: Vector2i, b: Vector2i, plot: Vector2i) -> Dictionary:
	for d in range(2, 7):
		for y in range(-d, d + 1):
			for x in range(-d, d + 1):
				if maxi(absi(x), absi(y)) != d:
					continue
				var tile := a + Vector2i(x, y)
				if tile == plot or tile == b or game.call("tile_state", tile) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", tile)) or bool(game.call("has_ground_items", tile)):
					continue
				var plan: Dictionary = game.call("_plan_adjacent", b, tile, 4, 4096)
				if bool(plan.get("ok", false)) and bool(game.call("_plan_adjacent", a, tile, 4, 4096).get("ok", false)) \
						and bool(game.call("_plan_adjacent", plan.goal, plot, 4, 4096).get("ok", false)):
					return {"tile": tile, "plan": plan}
	return {}


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	var a: Node2D = game.call("_colonist_by_id", aid)
	var b: Node2D = game.call("_colonist_by_id", bid)
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("set_work_priority", bid, Work.JOB_FORAGING, 4)
	var plot := find_plot(b.call("world_tile"))
	if plot.is_empty():
		finish()
		return
	var farm: Vector2i = plot.tile
	var located := source_for(a.call("world_tile"), b.call("world_tile"), farm)
	if located.is_empty():
		finish()
		return
	var source: Vector2i = located.tile
	if not bool(game.call("_add_ground_items", source, BERRY, 1).get("ok", false)):
		finish()
		return
	var before: Array = game.call("_farm_candidates", [bid])
	if before.size() != 1 or before[0].get("tile") != source or before[0].get("work_kind") != "sow_fetch":
		finish()
		return
	var stale: Dictionary = before[0]
	stale["plan"] = located.plan
	game.call("debug_set_food", aid, 55.0)
	game.call("debug_set_food", bid, 100.0)
	var chosen: bool = await choose_actor(a, aid)
	var rows: Array = await open_site(source)
	var row := row_index(rows, "eat_ground_berry")
	if not chosen or row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var eat_key: String = game.call("_food_target_key", source)
	var sow_key: String = game.call("_sow_key", farm)
	if not ck(str(scheduler.call("owner_of", eat_key)) == aid and str(a.get("work_kind")) == "eat" \
			and int(game.call("ground_item_count", source, BERRY)) == 1 \
			and str(scheduler.call("owner_of", sow_key)).is_empty() and (game.call("_farm_candidates", [bid]) as Array).is_empty(),
			"the real player order first reserves the final raw berry, then no automatic seed candidate takes it"):
		finish()
		return
	# Recheck a stale previously planned auto job through the genuine arrival handler.
	# Only B's position is controlled; the saved plant plot and ground inventory stay real.
	if not bool(game.call("_assign_work", b, bid, stale)):
		finish()
		return
	var original_pos := b.global_position
	b.global_position = World.tile_center_world(source)
	game.call("_apply_seed_fetch_cycle", b, source)
	if not ck(int(game.call("ground_item_count", source, BERRY)) == 1 \
			and (colony.call("cargo_of", bid) as Dictionary).is_empty() \
			and str(scheduler.call("owner_of", sow_key)).is_empty() \
			and str(scheduler.call("owner_of", eat_key)) == aid,
			"B's stale pickup callback frees exactly its sowing claim and cannot take A's berry"):
		finish()
		return
	b.global_position = original_pos
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 28000
	while Time.get_ticks_msec() < deadline and int(game.call("ground_item_count", source, BERRY)) != 0:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(game.call("ground_item_count", source, BERRY)) == 0 and float(colony.call("food_value", aid)) > 77.0 \
			and str(scheduler.call("owner_of", eat_key)).is_empty() \
			and (colony.call("cargo_of", bid) as Dictionary).is_empty(),
			"the exact named A finishes eating the existing berry and releases the reservation"):
		finish()
		return
	if not bool(game.call("_add_ground_items", source, BERRY, 1).get("ok", false)):
		finish()
		return
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 34000
	while Time.get_ticks_msec() < deadline and int(game.call("plant_cell_anywhere", farm).get("species", 0)) != Plant.BERRY_BUSH:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(game.call("plant_cell_anywhere", farm).get("species", 0)) == Plant.BERRY_BUSH \
		and int(game.call("ground_item_count", source, BERRY)) == 0 \
		and str(scheduler.call("owner_of", sow_key)).is_empty() and (colony.call("cargo_of", bid) as Dictionary).is_empty(),
		"with the reservation gone the normal farmer uses a fresh released seed and genuinely plants it")
	finish()
