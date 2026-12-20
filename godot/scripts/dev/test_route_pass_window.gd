extends "res://scripts/dev/test_loose_log_to_storehouse_window.gd"

## Use a fresh uf-route-pass-* profile and a native 900x600 window.
class CountedNavigation extends "res://scripts/world/navigation_service.gd":
	var calls := 0
	var original: Array = []
	var source: Vector2i
	var destination: Vector2i

	func find_path(start: Vector2i, goal: Vector2i, budget: int = -1,
			allowed: Callable = Callable()) -> Dictionary:
		calls += 1
		var result := super.find_path(start, goal, budget, allowed)
		if start == source and goal == destination and original.is_empty() and result.ok:
			original = result.path.duplicate()
		return result


func finish() -> void:
	print("UF_ROUTE_PASS passed=%d total=%d" % [passed, total])
	quit(0 if passed == 4 and total == 4 else 1)


func run() -> void:
	if not Guard.exact_native_window("uf-route-pass") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	await frames(100)
	game.call("set_simulation_paused", true)
	game.get_node("HUD").call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	ids.sort()
	if ids.size() != 2:
		finish()
		return
	var colony: Object = game.call("colony_object")
	var actors: Array[Node2D] = []
	for id: String in ids:
		var actor: Node2D = game.call("_colonist_by_id", id)
		actors.append(actor)
		game.work_settings.assign(id, game.work_settings.create_profile(id))
		game.call("_release_auto", actor)
		actor.call("stop")
		game.call("debug_set_food", id, 90.0)
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
	var here: Vector2i = actors[0].call("world_tile")
	var bench := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	var store := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	const LOG := ItemTypes.ID_WOOD_LOG
	if bench.is_empty() or store.is_empty() or colony.call("add_storage", store.id, LOG, 1).accepted != 1:
		finish()
		return
	game.call("_sync_navigation_bindings")
	var id: String = ids[0]
	var actor := actors[0]
	var key := "produce:" + str(bench.id)
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)
	game.call("command_set_production", bench.id, true, 1)
	var nav := CountedNavigation.new()
	nav.configure(game.get("walkability"))
	nav.source = colony.call("building_interact_tile", store.id)
	nav.destination = colony.call("building_interact_tile", bench.id)
	game.set("navigation", nav)
	game.call("_dispatch_pass")
	var blocked := "--block" in OS.get_cmdline_user_args()
	ck(actor.get("work_kind") == "produce_fetch" and nav.calls == 2 and nav.original.size() > 2,
		"ranked both legs and reserved the warehouse log")
	if nav.original.size() <= 2:
		finish()
		return
	var middle: Vector2i = nav.original[1]
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 25000
	while actor.get("has_move_target") and Time.get_ticks_msec() < deadline:
		await process_frame
	if blocked:
		game.call("debug_block_tile", middle)
	while actor.get("work_kind") == "produce_fetch" and Time.get_ticks_msec() < deadline:
		await process_frame
	var path: Array = actor.get("path_tiles")
	print("ROUTE blocked=", blocked, " calls=", nav.calls, " original=", nav.original, " actual=", path)
	ck(nav.calls == (3 if blocked else 2), "search again only when the onward path is invalid")
	ck(actor.get("work_kind") == "produce" and game.call("debug_claim_owner", key) == id
		and (not path.has(middle) if blocked else path == nav.original), "valid continuation keeps the order")
	while game.call("production_order_enabled", bench.id) and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(at_output(nav.destination, ItemTypes.ID_WOOD_PLANK) == 1 and colony.call("cargo_of", id).is_empty()
		and colony.call("storage_total", store.id, LOG) == 0 and game.call("debug_claim_owner", key) == "",
		"exactly one log became one plank, no claim left")
	finish()
