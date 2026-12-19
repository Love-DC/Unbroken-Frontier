extends "res://scripts/dev/test_authored_cabinet_window.gd"

const Settings := preload("res://scripts/world/work_settings.gd")


func finish() -> void:
	print("UF_NAMED_AUTHORED_BATCH passed=%d total=%d" % [passed, total])
	quit(0 if passed == 3 and total == 3 else 1)


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--named-authored-batch"]) \
			or DirAccess.dir_exists_absolute("user://saves") \
			or not FileAccess.file_exists("user://mods/" + MOD + ".json"):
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
	for resident: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", pawn)
		pawn.call("stop")
		game.call("debug_set_food", resident, 90.0)
	var id := str(ids[0])
	var a: Node2D = game.call("_colonist_by_id", id)
	var colony: Object = game.call("colony_object")
	var workshop := nearest_building(colony, JOIN, a.call("world_tile"), Vector2i.DOWN)
	if workshop.is_empty() or not await choose_actor(a, id):
		finish()
		return
	var bench := str(workshop.id)
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)
	var stock: Dictionary = colony.call("add_cargo", id, PEG, 1)
	if not stock.get("ok", false):
		finish()
		return
	var rows := await open_site(workshop.tile)
	var queue := row_index(rows, "production_4")
	if not ck(queue >= 0 and row_index(rows, "selected_authored_batch") == -1,
			"a carrier cannot use this option to open a new bill"):
		finish()
		return
	await click_row(queue)
	rows = await open_site(workshop.tile)
	var named := row_index(rows, "selected_authored_batch")
	if named < 0 or not str(rows[named].label).contains("Joinery kit"):
		finish()
		return
	await click_row(named)
	if not ck(str(a.get("work_kind")) == "produce" and str(a.get("work_building_id")) == bench
			and int(colony.call("production_remaining", bench)) == 4 and int(colony.call("carried_count", id)) == 1,
			"real menu assigns this carrier and does not pre-consume input or reset the four-batch order"):
		finish()
		return
	var at: Vector2i = colony.call("building_interact_tile", bench)
	var deadline := Time.get_ticks_msec() + 30000
	game.call("set_simulation_paused", false)
	while at_output(at, KIT) < 1 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(at_output(at, KIT) == 1 and int(colony.call("production_remaining", bench)) == 3
		and int(colony.call("carried_count", id)) == 0 and game.call("production_order_enabled", bench),
		"the selected carrier makes exactly one kit and leaves three batches in the original order")
	finish()
