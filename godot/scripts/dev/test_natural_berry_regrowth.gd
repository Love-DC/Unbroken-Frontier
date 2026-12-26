extends "res://scripts/dev/test_fresh_first_meal.gd"

## Reuse the normal-menu, isolated-profile and real input helpers.
## No fixture writes, forced ecology steps, or injected resources.
const CropCoords = preload("res://scripts/world/chunk_coords.gd")
const CropEcology = preload("res://scripts/world/plant_ecology.gd")
const CropPlants = preload("res://scripts/world/plant_types.gd")
const CropItems = preload("res://scripts/world/item_types.gd")
const NO_TILE := Vector2i(32767, 32767)


func _cook(world: Node, _slot: String) -> void:
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	var actor: Node = world.get_node("Colonists").get_child(0)
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	for _frame in 3:
		await process_frame
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	if not _check(speed.has_area(), "visible 3x playback control"):
		return
	await _click(speed.get_center())
	if not _check(is_equal_approx(float(world.call("player_simulation_speed")), 3.0)
			and world.call("building_ids").is_empty(), "normal new colony, no prebuilt storage"):
		return
	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else
				(0 if job in ["mining", "production"] else 1))
	var timber := _visible_timber(world)
	if int(timber.trees) < 2 and int(timber.logs) < 6:
		world.call("select_colonist", 0)
		for point: Vector2i in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
			if not _check(bool(world.call("command_selected_move", Memory.tile_center_world(point)))
					and await _wait(func(): return actor.call("world_tile") == point, 35), "ordinary scout reaches " + str(point)):
				return
	await _key(KEY_B)
	var row := await ArchitectInput.find_row(world, BIN, _key)
	if not _check(row >= 0, "normal Architect lists the food bin"):
		return
	await ArchitectInput.choose(world, row, _key)
	var origin := _pick_origin(colony, BIN, actor.call("world_tile"))
	if not _check(origin != NO_TILE and bool(world.call("blueprint_preview_at", origin).get("valid", false)), "legal food-bin site"):
		return
	await _center(world, origin)
	await _click(_point(origin))
	var bin := str(world.call("architect_status").get("last_placed_id", ""))
	await _key(KEY_B)
	if not _check(not bin.is_empty() and world.call("building_record", bin).get("type") == BIN
			and await _wait(func(): return world.call("is_building_complete", bin), 140), "residents build the actual food bin"):
		return
	if not _check(int(colony.call("storage_total_all", BERRY)) == 0 and int(colony.call("cargo_total", BERRY)) == 0,
			"no pre-existing stored or carried berries"):
		return
	# Only farming and hauling are needed after storage construction.
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "chopping", 0)
	var tiles := _nearby_visible(world, origin)
	var wild := NO_TILE
	for tile in tiles:
		if bool(world.call("_forage_info", tile).get("mature", false)) and world.call("mark_berry_rect", tile, tile, false) == 1:
			wild = tile
			break
	if not _check(wild != NO_TILE and await _wait(func(): return int(colony.call("storage_total", bin, BERRY)) >= 2, 120),
			"wild berries harvested and hauled to seed pantry"):
		return
	world.call("mark_berry_rect", wild, wild, true)
	if not _check(await _wait(func(): return _no_loose_berries(world, colony, wild), 45), "wild source settled before field is designated"):
		return
	var planted := NO_TILE
	var seed_stock := int(colony.call("storage_total", bin, BERRY))
	for tile in _nearby_visible(world, origin):
		if bool(world.call("_plantable_farm_tile", tile)) and world.call("mark_farm_rect", tile, tile, false) == 1:
			planted = tile
			break
	if not _check(planted != NO_TILE, "normal designation creates one empty field"):
		return
	var sow_key := str(world.call("_sow_key", planted))
	var designated_at := float(world.call("simulation_time"))
	var offer_seen := _report_sow_stage(world, colony, planted, sow_key, "after_designation")
	if not _check(offer_seen, "automatic farm provider offers a candidate for the designated plot", str(planted)):
		_report_sow_timeout(world, colony, bin, planted, designated_at)
		return
	if not _check(await _wait(func(): return _events(world, planted, CropEcology.HISTORY_SOW_BERRY).size() == 1, 90),
			"resident really collects and sows one seed"):
		_report_sow_timeout(world, colony, bin, planted, designated_at)
		return
	world.call("set_sowing_paused", true)
	var expected := seed_stock - 1
	if not _check(int(colony.call("storage_total", bin, BERRY)) == expected
			and _roots(world, planted) and _events(world, planted, CropEcology.HISTORY_HARVEST).is_empty(),
			"seed consumed once; live rooted plant has not been harvested"):
		return
	for cycle in range(1, 3):
		if not _check(await _wait(func(): return _events(world, planted, CropEcology.HISTORY_HARVEST).size() >= cycle, 180),
				"natural growth reaches harvest " + str(cycle)):
			return
		var records := _events(world, planted, CropEcology.HISTORY_HARVEST)
		var output := CropItems.harvest_output(CropPlants.BERRY_BUSH, float(records[cycle - 1].get("amount", 0.0)))
		expected += output
		if not _check(output > 0 and await _wait(func():
			return int(colony.call("storage_total", bin, BERRY)) == expected and _no_loose_berries(world, colony, planted), 100),
				"actual harvest reaches food bin with exact output", str(output)):
			return
		if not _check(_roots(world, planted) and _events(world, planted, CropEcology.HISTORY_SOW_BERRY).size() == 1
				and _events(world, planted, CropEcology.HISTORY_HARVEST).size() == cycle,
				"rooted plant survives; no reseed or extra harvest", str(planted)):
			return


func _report_sow_stage(world: Node, colony: Object, planted: Vector2i, key: String, stage: String) -> bool:
	var settings: Object = world.get("work_settings")
	var ids: Array = world.call("colonist_ids")
	var offers: Array = world.call("_farm_candidates", ids)
	var actual: Array = world.call("_work_candidates", ids)
	var exact_offer := false
	for candidate: Dictionary in actual:
		if str(candidate.get("key", "")) == key:
			exact_offer = true
			break
	print("UF_BERRY_SOW_STAGE phase=", stage, " plot=", planted, " key=", key,
		" marked=", settings.get("farm_marks").has(planted), " sowing_paused=", settings.get("sowing_paused"),
		" farm_pause_mask=", settings.get("paused_farm_tiles").get(planted, 0),
		" visible_food_storages=", world.call("_storages_holding", BERRY, true),
		" farm_offers=", offers, " exact_work_offer=", exact_offer, " total_work_offers=", actual.size())
	for id: String in ids:
		print("UF_BERRY_SOW_STAGE actor=", id, " forage_priority=", settings.call("job_priority", id, "foraging"),
			" food=", colony.call("food_value", id), " seeks_food=", colony.call("should_seek_food", id),
			" busy=", world.call("_is_busy", id), " ordinary_work=", world.call("_accepts_ordinary_automatic_work", id, false))
	return exact_offer


func _report_sow_timeout(world: Node, colony: Object, bin: String, planted: Vector2i, designated_at: float) -> void:
	_report_sow_stage(world, colony, planted, str(world.call("_sow_key", planted)), "failure")
	var fog: Object = world.get("fog")
	print("UF_BERRY_SOW_DIAG plot=", planted, " visible=", fog.state.is_visible(planted),
		" plantable=", world.call("_plantable_farm_tile", planted), " plant=", world.call("plant_info", planted),
		" bin_visible=", world.call("_named_ingredient_storage_visible", bin),
		" seed_total=", colony.call("storage_total", bin, BERRY),
		" seed_available=", world.call("_free_stock", bin, BERRY), " dispatch=", world.call("work_dispatch_stats"))
	for worker: Node in world.get_node("Colonists").get_children():
		var id := str(worker.get("stable_id"))
		print("UF_BERRY_SOW_DIAG actor=", id, " tile=", worker.call("world_tile"),
			" job=", worker.get("work_kind"), " source=", worker.get("work_source"),
			" target=", worker.get("work_tile"), " cargo=", colony.call("cargo_of", id))
		var since_designation: Array = []
		for note: Dictionary in world.call("work_note_history", id):
			if float(note.get("t", -1.0)) >= designated_at:
				since_designation.append(note)
		var sample_from := maxi(0, since_designation.size() - 12)
		print("UF_BERRY_SOW_NOTE actor=", id, " latest=", world.call("debug_work_note", id),
			" notes_since_designation=", since_designation.size(), " recent=", since_designation.slice(sample_from))
	print("UF_BERRY_SOW_NOTE target_failures=", world.call("debug_failures_for", str(world.call("_sow_key", planted))))


func _nearby_visible(world: Node, around: Vector2i) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	var fog: Object = world.get("fog")
	for key in fog.state.visible_keys():
		var tile := Memory.tile_from_key(key)
		if (tile - around).length_squared() <= 100:
			tiles.append(tile)
	tiles.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := (a - around).length_squared()
		var db := (b - around).length_squared()
		return da < db if da != db else (a.y < b.y or (a.y == b.y and a.x < b.x)))
	return tiles


func _roots(world: Node, tile: Vector2i) -> bool:
	var info: Dictionary = world.call("plant_info", tile)
	return bool(info.get("roots", false)) and int(info.get("species", 0)) == CropPlants.BERRY_BUSH


func _no_loose_berries(world: Node, colony: Object, tile: Vector2i) -> bool:
	return int(world.call("ground_item_count", tile, BERRY)) == 0 and int(colony.call("cargo_total", BERRY)) == 0


func _events(world: Node, tile: Vector2i, kind: int) -> Array[Dictionary]:
	var data: Object = world.call("chunk_data", CropCoords.world_to_chunk(tile))
	var matches: Array[Dictionary] = []
	if data == null:
		return matches
	var local := CropCoords.world_to_local_tile(tile)
	var index := local.y * CropCoords.CHUNK_SIZE + local.x
	for event: Dictionary in data.get("plant_history_events"):
		if int(event.get("kind", 0)) == kind and int(event.get("cell", -1)) == index:
			matches.append(event)
	return matches


func _finish() -> void:
	print("UF_NATURAL_BERRY_REGROWTH passed=", checks - failures, " total=", checks, " failed=", failures)
	quit(0 if checks > 0 and failures == 0 else 1)
