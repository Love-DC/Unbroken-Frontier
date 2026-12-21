extends "res://scripts/dev/test_loose_log_to_storehouse_window.gd"

## Use a fresh uf-material-demand-* profile and a native 900x600 window.
func finish() -> void:
	print("UF_DEMAND passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func run() -> void:
	if not Guard.exact_native_window("uf-material-demand") or DirAccess.dir_exists_absolute("user://saves"):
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
		game.call("_release_auto", actor)
		actor.call("stop")
		game.call("debug_set_food", id, 90.0)
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		game.call("set_work_priority", id, Settings.JOB_HAULING, 1)
	var here: Vector2i = actors[0].call("world_tile")
	var saw := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	var site := place_near_blueprint(colony, Buildings.TYPE_WOOD_WALL, here, Vector2i.UP)
	const LOG := ItemTypes.ID_WOOD_LOG
	if site.is_empty() or saw.is_empty() or not colony.call("add_cargo", ids[0], LOG, 1).ok \
			or not colony.call("add_cargo", ids[1], LOG, 1).ok:
		finish()
		return
	game.call("_sync_navigation_bindings")
	game.call("_dispatch_pass")
	ck(actors[0].get("work_kind") == "haul" and actors[1].get("work_kind") == "haul",
		"two missing units allow two one-unit deliveries")
	for actor in actors:
		actor.call("stop")
		game.call("_release_auto", actor)
	colony.call("deliver_material", site, LOG, 1)
	game.call("_dispatch_pass")
	ck(actors[0].get("work_kind") == "haul" and not actors[1].get("has_work_target"),
		"only one trip for the final unit")
	game.call("_dispatch_pass")
	ck(not actors[1].get("has_work_target") and game.call("_construction_candidates").is_empty(),
		"incoming material suppresses another trip but does not start construction")
	for actor in actors:
		actor.call("stop")
		game.call("_release_auto", actor)
	for id: String in ids:
		game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
		game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 3)
	game.call("command_set_production", saw.id, true, 1)
	var output: Vector2i = colony.call("building_interact_tile", saw.id)
	var before := at_output(output, ItemTypes.ID_WOOD_PLANK)
	game.call("_dispatch_pass")
	print("DEMAND jobs=", actors[0].get("work_kind"), "/", actors[1].get("work_kind"),
		" paths=", game.get("_last_pass_path_calls"))
	ck(actors[0].get("work_kind") == "haul" and actors[1].get("work_kind") == "produce",
		"cancelled delivery reopens immediately and spare carrier takes workshop in same pass")
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if colony.call("is_complete", site) and at_output(output, ItemTypes.ID_WOOD_PLANK) == before + 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(colony.call("is_complete", site), "worker builds the wall after physical delivery")
	ck(at_output(output, ItemTypes.ID_WOOD_PLANK) == before + 1 and not game.call("production_order_enabled", saw.id)
		and colony.call("cargo_of", ids[0]).is_empty() and colony.call("cargo_of", ids[1]).is_empty(),
		"one plank produced and neither resident retains a duplicate log")
	finish()
