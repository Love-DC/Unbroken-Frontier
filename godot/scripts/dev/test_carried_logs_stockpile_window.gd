extends "res://scripts/dev/test_authored_cabinet_window.gd"

const Settings := preload("res://scripts/world/work_settings.gd")


func finish() -> void:
	print("UF_CARRIED_LOGS_STOCKPILE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


func choose_stockpile_near(from: Vector2i, excluded: Variant = null) -> Dictionary:
	game.call("debug_move_camera", World.tile_center_world(from))
	await frames(8)
	for offset: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3),
			Vector2i(2, 2), Vector2i(-2, 2), Vector2i(2, -2), Vector2i(-2, -2)]:
		var tile := from + offset
		if tile == excluded or not bool(game.call("_stockpile_ground", tile)):
			continue
		var target: Dictionary = (game.call("context_actions_at_screen", point(tile)) as Dictionary).get("target", {})
		var path: Dictionary = game.call("_plan_direct", from, tile, 4096)
		if target.get("kind", "") == "tile" and bool(path.get("ok", false)) \
				and int(game.call("mark_stockpile_rect", tile, tile, false)) == 1:
			return {"tile": tile}
	return {}


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--carried-logs-stockpile"]) \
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
	var id := str(ids[0])
	var a: Node2D = game.call("_colonist_by_id", id)
	var colony: Object = game.call("colony_object")
	var first := await choose_stockpile_near(a.call("world_tile"))
	if first.is_empty() or not await choose_actor(a, id):
		finish()
		return
	var first_tile: Vector2i = first.tile
	var log_id := ItemTypes.ID_WOOD_LOG
	var rows := await open_site(first_tile)
	if not ck(row_index(rows, "store_carried_logs_on_stockpile") < 0,
			"marked stockpile does not offer deposit when the selected resident is empty-handed"):
		finish()
		return
	hud.call("close_context_menu")
	var cargo: Dictionary = colony.call("add_cargo", id, log_id, 3)
	if not cargo.get("ok", false):
		finish()
		return
	rows = await open_site(first_tile)
	var order := row_index(rows, "store_carried_logs_on_stockpile")
	if order < 0 or row_index(rows, "move_to_tile") < 0:
		finish()
		return
	hud.call("close_context_menu")
	await mouse(point(first_tile), MOUSE_BUTTON_RIGHT, true)
	var pending: Dictionary = game.get("_walk_waypoints")
	if not ck((pending.get(id, []) as Array).has(first_tile) \
			or (bool(a.get("has_move_target")) and a.get("path_goal_tile") == first_tile),
			"Shift-click still queues the original ordinary move instead of a deposit"):
		finish()
		return
	a.call("stop")
	game.call("_clear_walk_waypoints", id, false)
	var scheduler: Object = game.get("scheduler")
	var claim := "stockpile:carried:%d,%d" % [first_tile.x, first_tile.y]
	if not bool(scheduler.call("claim", claim, str(ids[1]))):
		finish()
		return
	rows = await open_site(first_tile)
	if not ck(row_index(rows, "store_carried_logs_on_stockpile") < 0
			and str(scheduler.call("owner_of", claim)) == str(ids[1]),
			"an existing stockpile destination claim suppresses a competing order"):
		finish()
		return
	hud.call("close_context_menu")
	scheduler.call("release", claim, str(ids[1]))
	rows = await open_site(first_tile)
	order = row_index(rows, "store_carried_logs_on_stockpile")
	if order < 0:
		finish()
		return
	await click_row(order)
	if str(a.get("work_kind")) != "haul" or int(colony.call("carried_count", id)) != 3:
		finish()
		return
	# Another fixture delivery fills the destination before the selected carrier reaches it.
	if not bool(game.call("debug_add_ground_items", first_tile, log_id, ItemTypes.MAX_STACK_COUNT).get("ok", false)):
		finish()
		return
	var deadline := Time.get_ticks_msec() + 19000
	game.call("set_simulation_paused", false)
	while str(a.get("work_kind")) == "haul" and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(a.call("world_tile") == first_tile and str(a.get("work_kind")) != "haul"
			and int(game.call("ground_item_count", first_tile, log_id)) == ItemTypes.MAX_STACK_COUNT
			and int(colony.call("carried_count", id)) == 3
			and (colony.call("cargo_of", id) as Dictionary).get("cargo_id") == cargo.cargo_id,
			"a once-eligible destination fills en route; the resident keeps the same three logs"):
		finish()
		return
	var second := await choose_stockpile_near(a.call("world_tile"), first_tile)
	if second.is_empty():
		finish()
		return
	var second_tile: Vector2i = second.tile
	rows = await open_site(second_tile)
	order = row_index(rows, "store_carried_logs_on_stockpile")
	if order < 0:
		finish()
		return
	await click_row(order)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 19000
	while int(game.call("ground_item_count", second_tile, log_id)) < 3 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(a.call("world_tile") == second_tile and int(colony.call("carried_count", id)) == 0
		and int(game.call("ground_item_count", second_tile, log_id)) == 3
		and int(game.call("ground_item_count", first_tile, log_id)) == ItemTypes.MAX_STACK_COUNT,
		"the resident walks to the newly selected mark and physically deposits the whole stack there")
	finish()
