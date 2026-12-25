extends "res://scripts/dev/test_ground_logs_blueprint_window.gd"

## Keep the ordinary first-house harness; only the extra layout and order are new.
func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("SECOND_LOG_SOURCE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok


func finish() -> void:
	print("SECOND_LOG_SETUP menu=%d world=%d eligible=%d layout=%d placed=%d" % [int(menu_ok), int(world_ok), int(eligible), int(witness_step >= 2), int(witness_step >= 6)])
	print("UF_SECOND_LOG_SOURCE passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-second-log-source")


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	menu_ok = true
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	world_ok = true
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	if actor == null:
		finish()
		return
	var id := str(actor.get("stable_id"))
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var other := str(ids[1]) if str(ids[0]) == id else str(ids[0])
	var colony: Object = game.call("colony_object")
	var member: Dictionary = colony.call("population_member", id)
	var expected_chop := tr("Assign %s to chop this tree") % str(member.get("name", id))
	var scheduler: Object = game.get("scheduler")
	for resident in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("debug_move_camera", actor.global_position)
	await frames(10)
	await click(screen(actor.global_position))
	if str(game.call("selected_colonist_id")) != id:
		finish()
		return
	var trees: Array[Vector2i] = await natural_visible_timber(actor)
	eligible = not trees.is_empty()
	if not eligible:
		finish()
		return
	var source: Vector2i = trees[0]
	await open_tile(source)
	if not await click_option("chop_tree", expected_chop, true):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 1300:
		if int(game.call("ground_item_count", source, LOG)) >= 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var count := int(game.call("ground_item_count", source, LOG))
	if not check(count >= 2 and (colony.call("storage_ids") as Array).is_empty()
		and (colony.call("cargo_of", id) as Dictionary).is_empty(),
		"an ordinary named axe job produces real natural ground logs before there is any storage"):
		finish()
		return
	witness_step = 1
	var worker: Node2D = game.call("_colonist_by_id", other)
	var layout := find_layout(colony, source, actor.call("world_tile"), worker.call("world_tile"))
	if layout.is_empty():
		finish()
		return
	var site_tile: Vector2i = layout.site
	var near: Vector2i = layout.near
	for wall: Vector2i in layout.walls:
		if not bool(colony.call("place_building", Buildings.TYPE_WOOD_WALL, wall).get("ok", false)):
			finish()
			return
	if not bool(game.call("debug_add_ground_items", near, LOG, 2).get("ok", false)):
		finish()
		return
	await frames(16)
	witness_step = 2
	await press_key(KEY_B)
	var pick := await ArchitectInput.find_row(game, Buildings.TYPE_WOOD_WALL, press_key)
	if pick < 0:
		finish()
		return
	await ArchitectInput.choose(game, pick, press_key)
	var choosing: Dictionary = game.call("architect_status")
	if str(choosing.get("type_id", "")) != Buildings.TYPE_WOOD_WALL or str(choosing.get("state", "")) != "placing":
		finish()
		return
	witness_step = 5
	await aim_world(World.tile_center_world(site_tile))
	await click(screen(World.tile_center_world(site_tile)))
	var site := str((game.call("architect_status") as Dictionary).get("last_placed_id", ""))
	var found: Dictionary = game.call("building_at", site_tile)
	if site.is_empty() or str(found.get("id", "")) != site or str(found.get("state", "")) != "blueprint":
		finish()
		return
	witness_step = 6
	await press_key(KEY_B)
	game.call("set_work_priority", other, "hauling", 4)
	await aim_world(worker.global_position)
	await click(screen(worker.global_position))
	var here: Vector2i = worker.call("world_tile")
	var dest: Vector2i = colony.call("building_interact_tile", site)
	var isolated := not bool(game.call("_blueprint_log_visible_plan", here, near).get("ok", false))
	if not check(str(game.call("selected_colonist_id")) == other and (colony.call("cargo_of", other) as Dictionary).is_empty()
			and not bool(game.call("_is_busy", other)) and game.call("tile_state", near) == World.VISIBLE
			and game.call("tile_state", source) == World.VISIBLE and game.call("is_tile_walkable", near)
			and dest.distance_squared_to(near) < dest.distance_squared_to(source) and isolated
			and bool(game.call("_blueprint_log_visible_plan", here, source).get("ok", false))
			and bool(game.call("_blueprint_log_visible_plan", source, dest).get("ok", false)),
			"B is actually selected and available; closer visible control pile is isolated and both real far legs work"):
		finish()
		return
	var key := "haul:%s:pickup:%s" % [site, LOG]
	var ground: String = game.call("_ground_pickup_key", source)
	await open_tile(site_tile)
	if not check(await click_option("fetch_blueprint_logs", "Fetch 2 logs from the ground")
			and str(worker.get("work_kind")) == "haul_fetch" and worker.get("work_tile") == source
			and str(scheduler.call("owner_of", key)) == other and str(scheduler.call("owner_of", ground)) == other
			and str(scheduler.call("owner_of", game.call("_ground_pickup_key", near))).is_empty(),
			"normal menu assigns and locks only the reachable natural stack to B"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 2000:
		if int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == 2
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and (colony.call("cargo_of", other) as Dictionary).is_empty()
		and int(game.call("ground_item_count", source, LOG)) == count - 2
		and int(game.call("ground_item_count", near, LOG)) == 2 and str(scheduler.call("owner_of", key)).is_empty(),
		"B actually delivers both logs to the exact player blueprint without using the near pile or A")
	finish()


func find_layout(colony: Object, source: Vector2i, first: Vector2i, second: Vector2i) -> Dictionary:
	for dy in range(-5, 6):
		for dx in range(-5, 6):
			var site := source + Vector2i(dx, dy)
			if maxi(absi(dx), absi(dy)) not in [4, 5] or site in [first, second] \
					or int(game.call("tile_state", site)) != World.VISIBLE \
					or not bool(colony.call("can_place", Buildings.TYPE_WOOD_WALL, site).get("ok", false)) \
					or not bool(game.call("_blueprint_log_visible_plan", second, source).get("ok", false)) \
					or not bool(game.call("_blueprint_log_visible_plan", source, site).get("ok", false)):
				continue
			for side: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
				var near := site + 2 * side
				if near.distance_squared_to(site) >= source.distance_squared_to(site) \
						or near in [source, first, second] or int(game.call("tile_state", near)) != World.VISIBLE \
						or not bool(colony.call("can_place", Buildings.TYPE_WOOD_WALL, near).get("ok", false)):
					continue
				var walls: Array[Vector2i] = []
				for wy in range(-1, 2):
					for wx in range(-1, 2):
						var wall := near + Vector2i(wx, wy)
						if wall != near and wall not in [site, site + Vector2i.DOWN, source, first, second] \
								and bool(colony.call("can_place", Buildings.TYPE_WOOD_WALL, wall).get("ok", false)):
							walls.append(wall)
				if walls.size() == 8:
					return {"site": site, "near": near, "walls": walls}
	return {}

