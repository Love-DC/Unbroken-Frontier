extends "res://scripts/dev/test_direct_ground_plank_haul.gd"

## The last plank of a wood storehouse, taken directly from a real floor stack.
const Buildings := preload("res://scripts/world/building_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const PLANK := "wood.plank"
const Text := preload("res://scripts/ui/player_text.gd")


func finish() -> void:
	print("UF_GROUND_PLANK_BLUEPRINT_WINDOW passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


func run() -> void:
	if not Guard.exact_native_window("uf-ground-plank-blueprint") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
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
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var worker: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = worker.call("world_tile")
	var colony: Object = game.call("colony_object")
	game.call("debug_split_profiles")
	for resident: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", pawn)
		pawn.call("stop")
		game.call("debug_set_food", resident, 90.0)
	var site := ""
	var anchor := Vector2i.ZERO
	for offset: Vector2i in [Vector2i(3, -2), Vector2i(-3, -2), Vector2i(1, 3), Vector2i(-4, 0)]:
		var at := here + offset
		if int(game.call("tile_state", at)) != World.VISIBLE \
				or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE:
			continue
		var placed: Dictionary = colony.call("place_blueprint", Buildings.TYPE_WOOD_STOREHOUSE, at)
		if placed.get("ok", false):
			site = str(placed.id)
			anchor = at
			break
	if site.is_empty() or not bool(colony.call("deliver_material", site, PLANK, 3).get("ok", false)):
		finish()
		return
	var goal: Vector2i = colony.call("building_interact_tile", site)
	var source := Vector2i.ZERO
	var found := false
	for offset: Vector2i in [Vector2i(2, 1), Vector2i(-2, 1), Vector2i(1, 2), Vector2i(-1, 2)]:
		var at := goal + offset
		if not bool(game.call("_stockpile_ground", at)) or bool(game.call("has_ground_items", at)) \
				or game.call("_colonist_on_tile", at) != null:
			continue
		if not bool(game.call("_blueprint_log_visible_plan", here, at).get("ok", false)) \
				or not bool(game.call("_blueprint_log_visible_plan", at, goal).get("ok", false)):
			continue
		source = at
		found = true
		break
	if not found or not bool(game.call("debug_add_ground_items", source, PLANK, 2).get("ok", false)):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_HAULING, 1)
	game.call("debug_move_camera", worker.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * worker.global_position)
	if not bool(colony.call("add_cargo", id, "wood.log", 1).get("ok", false)):
		finish()
		return
	var mismatched := await open_pile(anchor)
	var notes: Array = hud.call("context_menu_notes")
	var reason := tr("Carrying %s — this blueprint does not need it.") % Text.item_name("wood.log")
	if not ck(notes.has(reason) and row_index(mismatched, "fetch_blueprint_planks") < 0
			and row_index(mismatched, "deliver_blueprint") < 0,
			"the right-click menu names mismatched cargo instead of silently withholding delivery"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool(colony.call("remove_cargo", id, 1).get("ok", false)):
		finish()
		return
	var rows := await open_pile(anchor)
	var choice := row_index(rows, "fetch_blueprint_planks")
	var context: Dictionary = game.call("context_target")
	var offer: Dictionary = context.get("offered_blueprint_plank_fetch", {})
	if not ck(str(game.call("selected_colonist_id")) == id and choice >= 0 and offer.get("ground_tile") == source,
			"the real blueprint menu offers the nearby ground plank"):
		finish()
		return
	await click_row(choice)
	var pickup := str(game.call("_ground_pickup_key", source))
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", pickup)) == id \
			and int(game.call("ground_item_count", source, PLANK)) == 2 \
			and int(colony.call("delivered_of", site).get(PLANK, 0)) == 3,
			"click reserves the stack without premature transfer"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 25000
	while int(colony.call("delivered_of", site).get(PLANK, 0)) < 4 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(colony.call("delivered_of", site).get(PLANK, 0)) == 4 \
			and int(game.call("ground_item_count", source, PLANK)) == 1 \
			and str(scheduler.call("owner_of", pickup)).is_empty(),
			"the resident moves one physical plank into the construction bill"):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 1)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 30000
	while not bool(colony.call("is_complete", site)) and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(colony.call("is_complete", site)) and int(colony.call("storage_remaining", site)) > 0,
			"ordinary construction completes the usable storehouse")
	finish()
