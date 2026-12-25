extends "res://scripts/dev/test_fresh_first_meal.gd"

## Continue the same isolated post-ingest checkpoint from the four-phase
## first-meal workflow; no authored stock, prebuilt bed or save edits.
## Controlled fixture appetite/energy is used ONLY after actual construction.
const EAT_WITNESS := "user://first-meal-eaten-witness.json"
const NIGHT_WITNESS := "user://first-night-bed-witness.json"
const BED := "wood_bed"
const RestRules := preload("res://scripts/world/rest_config.gd")


func _run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-first-night-after-meal"]) \
			or not isolated_rendered_profile() or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not FileAccess.file_exists(EAT_WITNESS) or FileAccess.file_exists(NIGHT_WITNESS):
		printerr("UF_FIRST_NIGHT_DIAG phase=0 result=refused")
		quit(2)
		return
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(EAT_WITNESS))
	if not source is Dictionary or str(source.get("slot", "")) != "colony_1":
		printerr("UF_FIRST_NIGHT_DIAG phase=0 result=invalid_witness")
		quit(2)
		return
	var slot := str(source.get("slot", ""))
	var bin := str(source.get("bin", ""))
	var meals := int(source.get("meals", -1))
	var path := WorldSave.new(slot).save_path()
	var baseline := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	if not _night_check(1, not bin.is_empty() and meals >= 0 and not baseline.is_empty() \
			and baseline == str(source.get("sha", "")) and _saved_item_count(path, bin, FOOD) == meals,
			"exact earlier phase saved this pantry after eating"):
		quit(1)
		return
	if not _night_check(2, change_scene_to_file(MENU) == OK, "formal menu opens"):
		quit(1)
		return
	for frame in 18:
		await process_frame
	if not await _click_new_colony_button("ColoniesButton") or not await _click_new_colony_button("Load_" + slot):
		quit(1)
		return
	if not _night_check(3, await _wait(func(): return current_scene != null and current_scene.has_method("session_slot"), 45),
			"normal Continue enters the earlier session"):
		quit(1)
		return
	var world := current_scene
	var colony: Object = world.call("colony_object")
	if not _night_check(4, str(world.call("session_slot")) == slot and not bool(world.call("load_failed")) \
			and colony != null and bool(colony.call("is_complete", bin)) \
			and int(colony.call("storage_total", bin, FOOD)) == meals and FileAccess.get_sha256(path) == baseline,
			"same real pantry and its exact starting stock survive Continue"):
		quit(1)
		return
	if not await _bed(world, colony, slot, bin, path, baseline):
		quit(1)
		return
	# Allow remaining chunk-generation workers to settle before closing.
	for frame in 60:
		await process_frame
	print("UF_FIRST_NIGHT_AFTER_MEAL_PASSED")
	quit(0)


func _bed(world: Node, colony: Object, slot: String, bin: String, path: String, baseline: String) -> bool:
	world.call("set_simulation_paused", true)
	var hud := world.get_node("HUD")
	hud.call("dismiss_guide")
	var ids: Array = world.call("_living_ids")
	if not _night_check(5, ids.size() == 2, "two original living founders"):
		return false
	var resident := str(ids[0])
	var actor: Node2D = world.call("_colonist_by_id", resident)
	if not _night_check(6, is_instance_valid(actor), "original founder can be addressed"):
		return false
	var here: Vector2i = actor.call("world_tile")
	var origin := Vector2i(32767, 32767)
	for radius in range(2, 7):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var cell := here + Vector2i(x, y)
				if _footprint_visible(world, BuildingTypes.footprint_cells(BED, cell)) \
						and bool(colony.call("can_place", BED, cell).get("ok", false)):
					origin = cell
					break
			if origin.x != 32767:
				break
		if origin.x != 32767:
			break
	if not _night_check(7, origin.x != 32767, "visible legal bed footprint on the older save"):
		return false
	var status: Dictionary = world.call("architect_status")
	_night_arch_diag(1, status, hud, "BuildButton")
	if not _night_arch_menu_active(world):
		await _click_visible_hud_button(hud, "BuildButton")
		if not await _wait(func(): return _night_arch_menu_active(world), 2):
			await _key(KEY_B)
			await _wait(func(): return _night_arch_menu_active(world), 2)
	status = world.call("architect_status")
	_night_arch_diag(2, status, hud, "Category_function")
	if _night_arch_menu_active(world) and str(status.get("category", "")) != "function":
		await _click_visible_hud_button(hud, "Category_function")
		await _wait(func(): return str((world.call("architect_status") as Dictionary).get("category", "")) == "function", 2)
	status = world.call("architect_status")
	_night_arch_diag(3, status, hud, "Building_" + BED)
	var row := -1
	var rows: Array = status.get("rows", [])
	for i in rows.size():
		if str(rows[i].get("type_id", "")) == BED:
			row = i
			break
	if not _night_check(8, _night_arch_menu_active(world) and row >= 0, "existing Architect bed entry"):
		return false
	if not await _click_visible_hud_button(hud, "Building_" + BED):
		await ArchitectInput.choose(world, row, _key)
	await _center(world, origin)
	await _click(_point(origin))
	var state: Dictionary = world.call("architect_status")
	var bed := str(state.get("last_placed_id", ""))
	if not _night_check(9, not bed.is_empty() and world.call("building_record", bed).get("type") == BED \
			and world.call("building_state_of", bed) == "blueprint", "actual pointer places a bed blueprint"):
		return false
	var bill: Dictionary = world.call("building_bill", bed)
	var logs := int(bill.get("wood.log", 0))
	if not _night_check(10, logs > 0 and int((colony.call("delivered_of", bed) as Dictionary).get("wood.log", 0)) == 0,
			"new blueprint starts with a real unsupplied wood bill"):
		return false
	await _key(KEY_B)
	# These are ordinary player-selectable work assignments; inputs and
	# workers remain the original colony's own items and actors.
	for id: Variant in ids:
		for job: String in ["construction", "hauling", "chopping"]:
			world.call("set_work_priority", str(id), job, 3 if job == "chopping" else 1)
	var fast: Rect2 = hud.call("time_control_button_rect", "3x")
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not _night_check(11, fast.has_area() and pause.has_area(), "normal speed and pause controls"):
		return false
	await _click(fast.get_center())
	if bool(world.call("is_simulation_paused")):
		await _click(pause.get_center())
	if not _night_check(12, not bool(world.call("is_simulation_paused")) \
			and is_equal_approx(float(world.call("player_simulation_speed")), 3.0),
			"player 3x only during actual chopping, hauling and construction"):
		return false
	if not _night_check(13, await _wait(func(): return bool(world.call("is_building_complete", bed)), 180) \
			and int((colony.call("delivered_of", bed) as Dictionary).get("wood.log", 0)) == logs,
			"real timber delivery builds the exact bed"):
		return false

	world.call("set_simulation_paused", true)
	# Bounded controlled appetite/energy for the sleep phase only: no food,
	# path, occupancy, building or wear changes are made by the test.
	world.call("_release_auto", actor)
	actor.call("stop")
	colony.call("set_food_value", resident, 90.0)
	colony.call("set_energy_value", resident, 60.0)
	var card: Rect2 = hud.call("colonist_strip_button_rect", resident)
	if not _night_check(14, card.has_area(), "actual founder card in the HUD"):
		return false
	await _click(card.get_center())
	if not _night_check(15, str(world.call("selected_colonist_id")) == resident, "real pointer selects the resting founder"):
		return false
	await _center(world, origin)
	var offer: Dictionary = {}
	var rest_row := -1
	# Either painted bed cell may take the click if a standing sprite covers
	# the other cell. Always require the exact bed/actor offer below.
	for cell: Vector2i in BuildingTypes.footprint_cells(BED, origin):
		await _click(_point(cell), MOUSE_BUTTON_RIGHT)
		offer = world.call("context_target")
		var actions: Array = hud.call("context_menu_actions")
		for i in actions.size():
			if str(actions[i].get("id", "")) == "rest_at_bed":
				rest_row = i
				break
		if rest_row >= 0:
			break
		hud.call("close_context_menu")
	if not _night_check(16, rest_row >= 0 and str(offer.get("offered_bed", "")) == bed \
			and str(offer.get("offered_bed_actor", "")) == resident, "pointer offers this completed bed to this founder"):
		return false
	await _click((hud.call("context_menu_row_rect", rest_row) as Rect2).get_center())
	world.call("set_simulation_paused", false)
	if not _night_check(17, await _wait(func(): return bool(actor.get("is_resting")) and actor.call("world_tile") == origin, 75),
			"founder walks normally and sleeps on the newly built bed"):
		return false
	var at_bed := float(colony.call("energy_value", resident))
	if not _night_check(18, await _wait(func(): return float(colony.call("energy_value", resident)) > at_bed \
			and bool(actor.get("is_resting")) and actor.call("world_tile") == origin, 12),
			"real resting in the built bed restores energy"):
		return false

	world.call("set_simulation_paused", true)
	# As with the independent rest fixture, start just below the threshold
	# but let normal timed simulation make the actual final wake decision.
	colony.call("set_energy_value", resident, RestRules.REST_END_THRESHOLD - 0.1)
	world.call("set_simulation_paused", false)
	if not _night_check(19, await _wait(func(): return not bool(actor.get("is_resting")) \
			and bool(colony.call("should_end_rest", resident)), 20),
			"ordinary simulation wakes the same founder at the true threshold"):
		return false
	world.call("set_simulation_paused", true)
	await _key(KEY_F5)
	if not _night_check(20, await _wait(func(): return _same_slot_saved(world, slot, path, baseline), 20),
			"real F5 writes the same slot after natural wake"):
		return false
	var after_meals := int(colony.call("storage_total", bin, FOOD))
	var checkpoint := FileAccess.open(NIGHT_WITNESS, FileAccess.WRITE)
	if checkpoint == null:
		printerr("UF_FIRST_NIGHT_DIAG phase=21 result=write_failed")
		return false
	checkpoint.store_string(JSON.stringify({"slot": slot, "bin": bin, "meals": after_meals, "bed": bed, \
		"resident": resident, "sha": FileAccess.get_sha256(path)}))
	checkpoint.close()
	return true


func _night_check(phase: int, ok: bool, label: String) -> bool:
	print("UF_FIRST_NIGHT_DIAG phase=", phase, " result=", "pass" if ok else "assertion")
	return _check(ok, label)


func _click_visible_hud_button(hud: Node, name: String) -> bool:
	# Dismissing the guide and pausing can move the toolbar on the next
	# layout frame. Do not click from a single stale geometry sample.
	var previous := Rect2()
	for frame in range(12):
		await process_frame
		var rect := _night_visible_hud_rect(hud, name)
		if rect.has_area() and previous.has_area() and rect.position.is_equal_approx(previous.position) \
				and rect.size.is_equal_approx(previous.size):
			await _click(rect.get_center())
			return true
		previous = rect
	return false


func _night_visible_hud_rect(hud: Node, name: String) -> Rect2:
	var button := hud.find_child(name, true, false) as Button
	if button == null or not button.is_visible_in_tree() or button.disabled:
		return Rect2()
	var rect := button.get_global_rect()
	var parent := button.get_parent()
	while parent is Control:
		if parent.clip_contents:
			rect = rect.intersection(parent.get_global_rect())
		parent = parent.get_parent()
	return rect.intersection(root.get_visible_rect())


func _night_arch_diag(stage: int, status: Dictionary, hud: Node, name: String) -> void:
	var flags := 0
	flags |= 1 if bool(status.get("active", false)) else 0
	flags |= 2 if str(status.get("state", "")) == "menu" else 0
	flags |= 4 if str(status.get("state", "")) == "placing" else 0
	flags |= 8 if str(status.get("category", "")) == "function" else 0
	flags |= 16 if str(status.get("type_id", "")) == BED else 0
	var button := hud.find_child(name, true, false) as Button
	flags |= 32 if button != null and button.is_visible_in_tree() and not button.disabled else 0
	for row: Dictionary in status.get("rows", []):
		if str(row.get("type_id", "")) == BED:
			flags |= 64
			break
	print("UF_FIRST_NIGHT_ARCH stage=", stage, " flags=", flags)


func _night_arch_menu_active(world: Node) -> bool:
	var status: Dictionary = world.call("architect_status")
	return bool(status.get("active", false)) and str(status.get("state", "")) == "menu"
