extends "res://scripts/dev/test_authored_cabinet_window.gd"

const Settings := preload("res://scripts/world/work_settings.gd")


func finish() -> void:
	print("UF_LOOSE_LOG_TO_STOREHOUSE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 4 and total == 4 else 1)


func place_near_blueprint(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> String:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or x * aside.x + y * aside.y <= 0:
					continue
				var tile := here + Vector2i(x, y)
				if int(game.call("tile_state", tile)) != World.VISIBLE \
						or int(game.call("tile_state", tile + Vector2i.RIGHT)) != World.VISIBLE:
					continue
				var access: Dictionary = game.call("_plan_direct", here, tile + Vector2i.DOWN, 4096)
				if not access.get("ok", false):
					continue
				var placement: Dictionary = colony.call("place_blueprint", type_id, tile)
				if placement.get("ok", false):
					return str(placement.id)
	return ""


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--loose-log-to-storehouse"]) \
			or DirAccess.dir_exists_absolute("user://saves"):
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
	for resident: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", pawn)
		pawn.call("stop")
		game.call("debug_set_food", resident, 90.0)
	var a: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var here: Vector2i = a.call("world_tile")
	var colony: Object = game.call("colony_object")
	var saw := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	var outbox := place_near_blueprint(colony, Buildings.TYPE_WOOD_STOREHOUSE, here, Vector2i.LEFT)
	var wall := place_near_blueprint(colony, Buildings.TYPE_WOOD_WALL, here, Vector2i.UP)
	var logs := ItemTypes.ID_WOOD_LOG
	var plank := ItemTypes.ID_WOOD_PLANK
	if saw.is_empty() or outbox.is_empty() or wall.is_empty() \
			or not bool(colony.call("deliver_material", outbox, plank, 3).get("ok", false)):
		finish()
		return
	var bench := str(saw.id)
	var at: Vector2i = colony.call("building_interact_tile", bench)
	var source: Variant = null
	for offset: Vector2i in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN * 2]:
		var cell := at + offset
		if bool(game.call("_stockpile_ground", cell)) and bool(game.call("_loose_log_on_workshop_path", at, cell)):
			source = cell
			break
	if not source is Vector2i or not bool(game.call("debug_add_ground_items", source, logs, 1).get("ok", false)):
		finish()
		return
	var setting: Object = game.get("work_settings")
	# The storehouse blueprint is already registered, but cannot supply logs.
	if not ck((colony.call("storage_ids") as Array) == [outbox] and not colony.call("is_complete", outbox)
			and int(colony.call("storage_total_all", logs)) == 0
			and (setting.get("stockpile_tiles") as Dictionary).is_empty()
			and int(game.call("ground_item_count", source, logs)) == 1,
			"one real loose log lies at the workshop, with no completed warehouse or zone"):
		finish()
		return
	var rows := await open_site(saw.tile)
	var produce := row_index(rows, "production_1")
	if produce < 0:
		finish()
		return
	await click_row(produce)
	game.call("set_work_priority", str(ids[0]), Settings.JOB_PRODUCTION, 1)
	colony.call("set_preferred_construction_site", wall)
	var candidates: Array = game.call("_production_candidates", ids)
	if not ck(game.call("production_order_enabled", bench) and candidates.is_empty()
			and int(game.call("ground_item_count", source, logs)) == 1,
			"the real finite order waits while a player-prioritized wall still needs the log"):
		finish()
		return
	colony.call("set_preferred_construction_site", "")
	var readiness: Dictionary = game.call("production_report", bench)[0]
	if readiness.status != "waiting for worker" or readiness.input_free != 0 or readiness.input_stored != 0:
		print("UF_LOOSE_LOG_TO_STOREHOUSE focused readiness disagrees with the available loose log")
		finish()
		return
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 28000
	while at_output(at, plank) < 1 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(game.call("ground_item_count", source, logs)) == 0 and at_output(at, plank) == 1
			and not game.call("production_order_enabled", bench),
			"worker fetches and consumes the exact loose log and produces the ordered physical plank"):
		finish()
		return
	game.call("set_work_priority", str(ids[0]), Settings.JOB_CONSTRUCTION, 1)
	game.call("set_work_priority", str(ids[1]), Settings.JOB_HAULING, 1)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 33000
	while not bool(colony.call("is_complete", outbox)) and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(colony.call("is_complete", outbox)) and at_output(at, plank) == 0
		and int(colony.call("storage_remaining", outbox)) > 0,
		"ordinary hauling and building use that plank to finish the partially supplied storehouse")
	finish()
