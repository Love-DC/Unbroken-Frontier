extends "res://scripts/dev/test_ripe_seed_trip_window.gd"

## Opt-in Windows continuation of the real recovered pantry checkpoint.
## Uses the player Work panel, its H growing-zone tool, and native game input
## for field drags, named collection, harvest, sowing and F5. No granted resources.
const SAVE_DATA := preload("res://scripts/world/world_save.gd")
const IN_WITNESS := "user://berry-recovery-witness.json"
const OUT_WITNESS := "user://berry-farm-replant-witness.json"
const INVALID_TILE := Vector2i(32767, 32767)

var _farm_stage := "guard"

func finish() -> void:
	if passed != 7 or total != 7:
		print("UF_FARM_REPLANT_DIAG stage=%s last_pass=%d" % [_farm_stage, passed])
	print("UF_FARM_REPLANT_SAME_SAVE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 7 and total == 7 else 1)

func isolated_windows() -> bool:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var approved_prefix := home.get_file().begins_with("uf-named-berry-rescue-") \
		or home.get_file().begins_with("uf-ci-first-meal-")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) and approved_prefix \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

func choose_plot(here: Vector2i, blocked: Vector2i) -> Vector2i:
	var settings: Object = game.call("work_settings_object")
	var marks: Dictionary = settings.get("farm_marks")
	for y in range(-3, 4):
		for x in range(-3, 4):
			var tile := here + Vector2i(x, y)
			if absi(x) + absi(y) < 2 or tile == blocked or marks.has(tile) \
					or bool(game.call("has_ground_items", tile)) \
					or not bool(game.call("_plantable_farm_tile", tile)):
				continue
			if bool(game.call("_plan_adjacent", here, tile, 8, 1024).get("ok", false)):
				return tile
	return INVALID_TILE

func draw_one_plot(tile: Vector2i) -> bool:
	var settings: Object = game.call("work_settings_object")
	var before: Dictionary = (settings.get("farm_marks") as Dictionary).duplicate()
	hud.call("close_context_menu")
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	if not await click_node("ColonistsWorkButton", hud):
		return false
	await key_input(KEY_H)
	var overlay: Node = game.get("_berry_overlay")
	if overlay == null or not bool(overlay.get("active")):
		return false
	var at := point(tile)
	var end := at + Vector2(1, 1)
	var press := InputEventMouseButton.new()
	press.position = at
	press.global_position = at
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(press)
	Input.flush_buffered_events()
	root.push_input(press, true)
	await frames(3)
	var drag := InputEventMouseMotion.new()
	drag.position = end
	drag.global_position = end
	drag.relative = end - at
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(drag, true)
	await process_frame
	var release := press.duplicate() as InputEventMouseButton
	release.position = end
	release.global_position = end
	release.pressed = false
	release.button_mask = 0
	root.push_input(release, true)
	Input.parse_input_event(release)
	Input.flush_buffered_events()
	await frames(3)
	before[tile] = true
	return settings.get("farm_marks") == before and not bool(overlay.get("active"))

func order_at(tile: Vector2i, action: String) -> bool:
	var index := row_index(await open_site(tile), action)
	if index < 0:
		return false
	await click_row(index)
	return true

func planted(tile: Vector2i) -> bool:
	var plant: Dictionary = game.call("plant_cell_anywhere", tile)
	return int(plant.get("species", -1)) == Plant.BERRY_BUSH

func wait_predicate(test: Callable, seconds: int) -> bool:
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + seconds * 1000
	while Time.get_ticks_msec() < deadline:
		if bool(test.call()):
			game.call("set_simulation_paused", true)
			return true
		await process_frame
	game.call("set_simulation_paused", true)
	return false

func key_input(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-farm-replant-same-save"]) \
			or not isolated_windows() or not FileAccess.file_exists(IN_WITNESS) \
			or FileAccess.file_exists(OUT_WITNESS):
		print("UF_FARM_REPLANT_DIAG stage=guard last_pass=0")
		quit(2)
		return
	var prior: Variant = JSON.parse_string(FileAccess.get_file_as_string(IN_WITNESS))
	if not prior is Dictionary or prior.get("slot") != "colony_1" \
			or not prior.get("pantry") is String or str(prior.get("pantry")).is_empty() \
			or int(prior.get("berries", 0)) <= 0:
		print("UF_FARM_REPLANT_DIAG stage=guard last_pass=0")
		quit(2)
		return
	var path: String = SAVE_DATA.new("colony_1").save_path()
	var previous_sha := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	if previous_sha.is_empty() or previous_sha != str(prior.get("sha", "")):
		print("UF_FARM_REPLANT_DIAG stage=guard last_pass=0")
		quit(2)
		return
	_farm_stage = "continue"
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("Load_colony_1", current_scene):
		finish()
		return
	var start_deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < start_deadline:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		finish()
		return
	game.call("set_simulation_paused", true)
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var pantry := str(prior.pantry)
	var initial_count := int(prior.berries)
	var building: Dictionary = game.call("building_record", pantry)
	_farm_stage = "pantry"
	if not ck(str(game.call("session_slot")) == "colony_1" and not building.is_empty() \
			and str(building.get("type", "")) == "wood_food_bin" \
			and int(colony.call("storage_total", pantry, Food.FOOD_ITEM_ID)) == initial_count,
			"Continue retains the exact harvested berry stock in the same pantry"):
		finish()
		return
	_farm_stage = "chunk_readiness"
	var ready_deadline := Time.get_ticks_msec() + 10000
	while bool(game.call("actor_location_restore_pending")) and Time.get_ticks_msec() < ready_deadline:
		await process_frame
	if bool(game.call("actor_location_restore_pending")):
		finish()
		return
	_farm_stage = "select_resident"
	var chosen := ""
	var resident: Node2D
	for value in game.call("_living_ids"):
		var id := str(value)
		var actor: Node2D = game.call("_colonist_by_id", id)
		if is_instance_valid(actor) and not bool(actor.get("incapacitated")) \
				and not bool(game.call("_is_busy", id)) and not bool(colony.call("should_seek_food", id)) \
				and (colony.call("cargo_of", id) as Dictionary).is_empty():
			chosen = id
			resident = actor
			break
	if chosen.is_empty():
		finish()
		return
	var card: Rect2 = hud.call("colonist_strip_button_rect", chosen)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var here: Vector2i = resident.call("world_tile")
	_farm_stage = "chunk_readiness"
	var stream: Object = game.get("_streamer")
	if stream == null:
		finish()
		return
	ready_deadline = Time.get_ticks_msec() + 10000
	while not bool(stream.call("has_active_chunk_at", here)) and Time.get_ticks_msec() < ready_deadline:
		await process_frame
	if not bool(stream.call("has_active_chunk_at", here)):
		finish()
		return
	_farm_stage = "first_plot"
	var first := choose_plot(here, INVALID_TILE)
	if first == INVALID_TILE or not await draw_one_plot(first):
		finish()
		return
	_farm_stage = "seed_order"
	await order_at(first, "farm_pause_harvest_tile")
	var trip: Dictionary = game.call("_farm_seed_trip_offer", chosen, first)
	if not ck(str(trip.get("storage", "")) == pantry and await order_at(first, "fetch_seed_and_sow"),
			"real named seed order selects the original pantry for the first growing square"):
		finish()
		return
	_farm_stage = "seed_delivery"
	var first_ok := await wait_predicate(func() -> bool: return planted(first), 55)
	if not ck(first_ok and berry_cargo(colony, chosen) == 0 \
			and int(colony.call("storage_total", pantry, Food.FOOD_ITEM_ID)) == initial_count - 1,
			"planting consumes exactly one recovered pantry berry"):
		finish()
		return
	_farm_stage = "mature"
	var matured := await wait_predicate(
		func() -> bool: return bool(game.call("_forage_info", first).get("mature", false)), 150)
	if not ck(matured and planted(first), "that same bush naturally ripens at ordinary simulation speed"):
		finish()
		return
	_farm_stage = "harvest_order"
	var ripe: Dictionary = game.call("_forage_info", first)
	if not await order_at(first, "carry_berry_harvest"):
		finish()
		return
	_farm_stage = "harvest"
	var obtained := await wait_predicate(func() -> bool: return berry_cargo(colony, chosen) > 0, 50)
	var harvested := berry_cargo(colony, chosen)
	var after_harvest: Dictionary = game.call("plant_cell_anywhere", first)
	if not ck(obtained and harvested > 0 \
			and float(after_harvest.get("biomass", INF)) < float(ripe.get("biomass", 0.0)),
			"the same resident physically harvests and carries berries from that planted bush"):
		finish()
		return
	here = resident.call("world_tile")
	_farm_stage = "second_plot_order"
	var second := choose_plot(here, first)
	if second == INVALID_TILE or not await draw_one_plot(second) \
			or not await order_at(second, "sow_berry"):
		finish()
		return
	_farm_stage = "replant"
	var second_ok := await wait_predicate(func() -> bool: return planted(second), 50)
	if not ck(second_ok and planted(first) and berry_cargo(colony, chosen) == harvested - 1 \
			and int(colony.call("storage_total", pantry, Food.FOOD_ITEM_ID)) == initial_count - 1,
			"second bush consumes one carried harvest berry without taking another from storage"):
		finish()
		return
	_farm_stage = "save"
	await key_input(KEY_F5)
	var next_sha := ""
	var save_deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < save_deadline:
		next_sha = FileAccess.get_sha256(path)
		if bool(game.call("last_save_ok")) and not next_sha.is_empty() and next_sha != previous_sha:
			break
		await process_frame
	var witness: FileAccess
	if not next_sha.is_empty() and next_sha != previous_sha and bool(game.call("last_save_ok")):
		witness = FileAccess.open(OUT_WITNESS, FileAccess.WRITE)
	if ck(witness != null, "real F5 writes the new checkpoint without editing the incoming save data"):
		witness.store_string(JSON.stringify({"slot": "colony_1", "pantry": pantry,
			"first": [first.x, first.y], "second": [second.x, second.y], "sha": next_sha}))
		witness.close()
	finish()
