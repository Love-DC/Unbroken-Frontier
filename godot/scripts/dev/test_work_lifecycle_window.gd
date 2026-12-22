extends "res://scripts/dev/test_loose_log_to_storehouse_window.gd"

## Use a fresh uf-work-lifecycle-* profile and a native 900x600 window.
func finish() -> void:
	print("UF_WORK_LIFECYCLE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 8 and total == 8 else 1)


func run() -> void:
	if not Guard.exact_native_window("uf-work-lifecycle") or DirAccess.dir_exists_absolute("user://saves"):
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
	game.call("_dispatch_pass")
	ck(actor.get("work_kind") == "produce_fetch" and game.call("_free_stock", store.id, LOG) == 0,
		"production fetch holds the only log")
	var door: Vector2i = actor.get("work_tile")
	game.call("command_set_production", bench.id, false)
	game.call("_on_work_cycle_finished", actor, door)
	ck(not actor.get("has_move_target") and game.call("debug_claim_owner", key) == ""
		and game.call("_free_stock", store.id, LOG) == 1, "pause releases route and stock before a late callback")
	game.call("command_set_production", bench.id, true)
	game.call("_dispatch_pass")
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < deadline and actor.get("work_kind") != "produce":
		await process_frame
	game.call("set_simulation_paused", true)
	var held: Dictionary = colony.call("cargo_of", id)
	ck(held.get("count") == 1 and colony.call("storage_total", store.id, LOG) == 0,
		"one real pickup after resuming")
	game.call("_start_rest", actor)
	game.call("_dispatch_pass")
	ck(actor.get("is_resting") and game.call("debug_claim_owner", key) == ""
		and colony.call("cargo_of", id) == held, "rest releases bench but preserves cargo")
	game.call("_end_rest", actor)
	game.call("_dispatch_pass")
	ck(actor.get("work_kind") == "produce" and game.call("debug_claim_owner", key) == id,
		"resume from backpack without a second fetch")
	var scheduler: Object = game.get("scheduler")
	scheduler.release(key, id)
	scheduler.claim(key, ids[1])
	game.call("_on_work_cycle_finished", actor, actor.get("work_tile"))
	ck(not actor.get("has_work_target") and scheduler.owner_of(key) == ids[1]
		and colony.call("cargo_of", id) == held and colony.call("production_progress", bench.id) == 0,
		"stale completion cannot spend cargo or release the new owner")
	scheduler.release(key, ids[1])
	game.call("_dispatch_pass")
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 0)
	game.call("_dispatch_pass")
	ck(not actor.get("has_move_target") and not actor.get("has_work_target") and scheduler.owner_of(key) == ""
		and colony.call("cargo_of", id) == held, "job disabled during travel stays stopped")
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < deadline and game.call("production_order_enabled", bench.id):
		await process_frame
	game.call("set_simulation_paused", true)
	var outbox: Vector2i = colony.call("building_interact_tile", bench.id)
	ck(at_output(outbox, ItemTypes.ID_WOOD_PLANK) == 1 and colony.call("cargo_of", id).is_empty()
		and scheduler.owner_of(key) == "" and not game.call("production_order_enabled", bench.id),
		"normal dispatch finishes exactly one batch with no lingering claim")
	finish()
