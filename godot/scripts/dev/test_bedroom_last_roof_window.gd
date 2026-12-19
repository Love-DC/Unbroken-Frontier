extends "res://scripts/dev/test_exact_roof_repair_menu.gd"

const Work := preload("res://scripts/world/work_settings.gd")
const ACTION := "plan_last_bedroom_roof"


func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("BEDROOM_LAST_ROOF %s %s" % ["PASS" if ok else "FAIL", label])
	return ok


func finish() -> void:
	print("UF_BEDROOM_LAST_ROOF passed=%d total=%d" % [passed, total])
	quit(0 if total == 3 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-bedroom-last-roof")


func escape_menu() -> void:
	for state in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.pressed = state
		root.push_input(e, true)
		await process_frame


func wood_store(colony: Object, here: Vector2i, bedroom: Vector2i) -> String:
	for d in range(2, 5):
		for y in range(-d, d + 1):
			for x in range(-d, d + 1):
				if maxi(absi(x), absi(y)) != d:
					continue
				var tile := here + Vector2i(x, y)
				if tile.distance_squared_to(bedroom) < 9 or game.call("tile_state", tile) != World.VISIBLE \
						or game.call("_colonist_on_tile", tile) != null:
					continue
				if not bool(colony.call("can_place", "wood_storage", tile).get("ok", false)):
					continue
				var id := place(colony, "wood_storage", tile)
				if not id.is_empty():
					return id
	return ""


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
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	game.call("set_simulation_paused", true)
	await frames(45)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var actor: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var bed_tile := find_room(colony, here)
	if bed_tile == BAD:
		finish()
		return
	var gap := bed_tile + Vector2i.DOWN
	var bed := place(colony, "wood_bed", bed_tile)
	var sides := ring(bed_tile)
	for i in sides.size():
		if place(colony, "wood_door" if i == 0 else "wood_wall", sides[i]).is_empty():
			finish()
			return
	var previous_roof := place(colony, "wood_roof", bed_tile)
	var storage := wood_store(colony, here, bed_tile)
	if bed.is_empty() or previous_roof.is_empty() or storage.is_empty() \
			or int(colony.call("add_storage", storage, "wood.log", 1).get("accepted", 0)) != 1:
		finish()
		return
	for resident: String in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("set_work_priority", str(ids[0]), Work.JOB_HAULING, 1)
	game.call("set_work_priority", str(ids[0]), Work.JOB_CONSTRUCTION, 1)
	await open_tile(bed_tile)
	if not check(not bool(colony.call("bed_is_sheltered", bed)) and has_action(ACTION) \
			and await click_option(ACTION, "规划卧室最后一格屋顶（休息恢复更快）"),
			"actual right-click on the bed plans the unique uncovered square, not the already covered anchor"):
		finish()
		return
	var roof: Dictionary = colony.call("roof_at_tile", gap)
	var id := str(roof.get("id", ""))
	await open_tile(bed_tile)
	var notes: Array = hud.call("context_menu_notes")
	if not check(not id.is_empty() and roof.get("state") == "blueprint"
			and colony.call("missing_materials", id) == {"wood.log": 1}
			and int(colony.call("storage_total", storage, "wood.log")) == 1
			and not has_action(ACTION) and notes.has(tr("The final bedroom roof square is already planned. Finish it to improve rest."))
			and not bool(colony.call("bed_is_sheltered", bed)),
			"ordinary blueprint costs one real log, is not already sheltered and clearly disallows duplicate roof orders"):
		finish()
		return
	await escape_menu()
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 46000
	while Time.get_ticks_msec() < deadline and not bool(colony.call("is_complete", id)):
		await process_frame
	game.call("set_simulation_paused", true)
	check(bool(colony.call("is_complete", id)) and int(colony.call("storage_total", storage, "wood.log")) == 0 \
		and colony.call("delivered_of", id) == {"wood.log": 1}
		and str((colony.call("roof_at_tile", bed_tile) as Dictionary).get("id", "")) == previous_roof
		and bool(colony.call("bed_is_sheltered", bed)),
		"normal hauling and building complete the same blueprint and turn on existing shelter for the same bed")
	finish()
