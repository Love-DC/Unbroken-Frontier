extends "res://scripts/dev/test_sheltered_bed_recovery.gd"

const FLOOR := "wood_floor"


func verify() -> bool:
	if change_scene_to_file(MENU) != OK:
		return false
	await frames(20)
	if not press("ColoniesButton"):
		return false
	await frames(8)
	if not press("CreateColony"):
		return false
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or game.call("load_failed"):
		return false
	game.call("set_simulation_paused", true)
	await frames(40)
	colony = game.call("colony_object")
	var crew := game.get_node("Colonists")
	var left := crew.get_child(0) as Node2D
	var right := crew.get_child(1) as Node2D
	var a := str(left.get("stable_id"))
	var b := str(right.get("stable_id"))
	var home := find_bed(left.call("world_tile"))
	if home == BAD:
		return false
	var first := place("wood_bed", home)
	var boundaries := ring(home)
	for i in boundaries.size():
		if place("wood_door" if i == 0 else "wood_wall", boundaries[i]).is_empty():
			return false
	var outside := find_bed(home, home)
	if outside == BAD:
		return false
	var second := place("wood_bed", outside)
	var first_roof := place("wood_roof", home)
	var second_roof := place("wood_roof", home + Vector2i.DOWN)
	if not check(not first.is_empty() and not second.is_empty() and not first_roof.is_empty()
			and not second_roof.is_empty(), "real covered fixture and outdoor comparison"):
		return false
	game.call("teleport_colonist", 0, World.tile_center_world(home))
	game.call("teleport_colonist", 1, World.tile_center_world(outside))
	left.call("start_rest")
	right.call("start_rest")
	var base := Rest.RESTORE_PER_SIMULATED_SECOND * SAMPLE_TIME * Rest.BED_RESTORE_MULTIPLIER
	var covered := base * Rest.SHELTERED_BED_RESTORE_MULTIPLIER
	var standard := Vector2(covered, base)
	if not check(game.call("energy_state", a).get("in_bed", false) and game.call("energy_state", b).get("in_bed", false)
			and energy_gains(a, b).is_equal_approx(standard), "a bare covered room keeps the old bonus"):
		return false
	game.call("_apply_world_inspection", {"kind": "building", "id": first, "tile": home}, false)
	var hint := tr("%s → %s: +%d%% recovery when fully floored") % [
		tr("Build"), PlayerText.building_name(FLOOR), roundi((Rest.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER - 1.0) * 100.0)]
	if not check(PlayerText.inspection_lines(game.call("inspect_target")).contains(hint), "covered bed shows floor upgrade before construction"):
		return false
	var floor := place(FLOOR, home)
	var draft := str((colony.call("place_blueprint", FLOOR, home + Vector2i.DOWN) as Dictionary).get("id", ""))
	if not check(not floor.is_empty() and not draft.is_empty()
			and energy_gains(a, b).is_equal_approx(standard), "a separate unfinished floor earns nothing"):
		return false
	var bill: Dictionary = colony.call("build_materials", draft)
	var receipt: Dictionary = colony.call("deliver_material", draft, "wood.log", int(bill.get("wood.log", 0)))
	var complete: Dictionary = colony.call("advance_construction", draft, 10.0)
	var comfortable := Vector2(covered * Rest.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER, base)
	if not check(receipt.get("ok", false) and complete.get("completed", false)
			and not PlayerText.inspection_lines(game.call("inspect_target")).contains(hint)
			and energy_gains(a, b).is_equal_approx(comfortable), "finished floor boosts only the real sleeper inside"):
		return false
	if not check(colony.call("remove_building", floor)
			and energy_gains(a, b).is_equal_approx(standard), "removing one floor immediately reverts to shelter only"):
		return false
	return check(not place(FLOOR, home).is_empty()
		and energy_gains(a, b).is_equal_approx(comfortable)
		and colony.call("remove_building", first_roof)
		and energy_gains(a, b).is_equal_approx(Vector2(base, base)), "full floors without full shelter do not count")


func run() -> void:
	var isolated := Guard.exact_native_window("uf-bedroom-floor-recovery") if OS.get_name() == "Windows" \
		else Guard.exact_home("uf-bedroom-floor-recovery-") != ""
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-bedroom-floor-recovery"]) \
			or not isolated or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var ok := await verify()
	print("UF_BEDROOM_FLOOR_RECOVERY passed=%d/7" % checks)
	quit(0 if ok and checks == 7 else 1)
