extends "res://scripts/dev/test_loose_log_to_storehouse_window.gd"

## Use a fresh uf-material-dispatch-* profile and a native 900x600 window.
func finish() -> void:
	print("UF_DISPATCH passed=%d total=%d" % [passed, total])
	quit(0 if passed == 8 and total == 8 else 1)


func run() -> void:
	if not Guard.exact_native_window("uf-material-dispatch") or DirAccess.dir_exists_absolute("user://saves"):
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
		game.call("set_work_priority", id, Settings.JOB_HAULING, 1)
	var here: Vector2i = actors[0].call("world_tile")
	var left := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	var right := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.RIGHT)
	const LOG := ItemTypes.ID_WOOD_LOG
	if left.is_empty() or right.is_empty() or not game.call("debug_add_ground_items", here, LOG, 1).ok:
		finish()
		return
	game.call("_sync_navigation_bindings")
	var key: String = game.call("_ground_pickup_key", here)
	game.call("_dispatch_pass")
	var jobs := 0
	for actor in actors:
		if actor.get("work_kind") == "pickup" and actor.get("work_tile") == here:
			jobs += 1
	print("DISPATCH workers=", jobs, " paths=", game.get("_last_pass_path_calls"))
	ck(jobs == 1 and game.call("debug_claim_owner", key) == ids[0], "two depots share one source claim")
	var contested: Dictionary = game.call("pickup_from_tile", ids[1], here, 1, LOG)
	ck(not contested.ok and colony.call("cargo_of", ids[1]).is_empty(), "stale pickup cannot consume another trip's log")
	game.call("_fail_work_target", actors[0], "injected failure", false)
	ck(game.call("debug_claim_owner", key) == "" and game.call("ground_item_count", here, LOG) == 1
		and not actors[0].get("has_move_target") and not game.get("_auto_assignments").has(ids[0]), "failed trip releases the pile without taking it")
	game.call("set_work_priority", ids[0], Settings.JOB_HAULING, 0)
	game.call("_dispatch_pass")
	ck(game.call("debug_claim_owner", key) == ids[1], "second resident can claim immediately")
	game.call("_fail_work_target", actors[1], "injected failure", false)
	game.call("select_colonist", 0)
	var ordered: Dictionary = game.call("command_selected_pickup", here)
	game.call("_fail_work_target", actors[0], "manual failure", false)
	ck(ordered.ok and game.call("debug_claim_owner", key) == "", "manual failure releases before the next tick")
	game.call("_dispatch_pass")
	ck(actors[1].get("work_kind") == "pickup" and game.call("debug_claim_owner", key) == ids[1],
		"automatic pickup resumes")
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		if colony.call("storage_total", left.id, LOG) + colony.call("storage_total", right.id, LOG) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(colony.call("storage_total", left.id, LOG) + colony.call("storage_total", right.id, LOG) == 1
		and game.call("ground_item_count", here, LOG) == 0 and game.call("debug_claim_owner", key) == ""
		and colony.call("cargo_of", ids[1]).is_empty(), "one physical log deposited, no claim left")
	var scheduler: Object = game.get("scheduler")
	var acquired: Array[String] = []
	scheduler.claim(key, ids[0])
	var rejected: bool = not scheduler.claim_trip("produce:test", key, ids[1], acquired)
	ck(rejected and acquired.is_empty() and scheduler.owner_of("produce:test") == ""
		and scheduler.owner_of(key) == ids[0], "source conflict rolls back only the new workshop claim")
	scheduler.release(key, ids[0])
	finish()
