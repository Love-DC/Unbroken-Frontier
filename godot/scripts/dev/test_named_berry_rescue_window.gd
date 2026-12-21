extends SceneTree

## Controlled hungry resident and mature bush; real safe walking, picked berry and normal eating.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Save := preload("res://scripts/world/world_save.gd")
const RECOVERY_WITNESS := "user://berry-recovery-witness.json"
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var replenish := false
var save_replenished := false
var after_first_night_witness := false
var reserve_only := false
var deposit_target_confirmed := false
var reserve_diagnostic := false
var reserve_before := 0
var reserve_meals := 0
const OVERNIGHT_WITNESS := "user://first-night-bed-witness.json"


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("NAMED_BERRY_RESCUE %s %s" % ["PASS" if value else "FAIL", label])
	if reserve_diagnostic:
		print("UF_PREVENTIVE_DIAG phase=%d result=%s" % [total, "pass" if value else "assertion"])
	return value


func finish() -> void:
	print("UF_NAMED_BERRY_RESCUE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (12 if save_replenished else (10 if replenish else 5)) else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i, expected_building: String = "") -> Array:
	var deposit_check := reserve_only and not expected_building.is_empty()
	if deposit_check:
		deposit_target_confirmed = false
	if reserve_only and bool(hud.call("context_menu_open")):
		await key(KEY_ESCAPE)
		if bool(hud.call("context_menu_open")):
			return []
	game.call("debug_move_camera", World.tile_center_world(tile))
	if deposit_check:
		var stable_count := 0
		var previous := Vector2.INF
		for frame in 40:
			await process_frame
			var current := point(tile)
			var visible: Rect2 = root.get_visible_rect()
			if not bool(hud.call("context_menu_open")) and visible.grow(-4.0).has_point(current) \
					and previous.is_finite() and previous.distance_to(current) <= 0.5:
				stable_count += 1
				if stable_count >= 3:
					break
			else:
				stable_count = 0
			previous = current
		if stable_count < 3:
			return []
	else:
		await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	if reserve_only:
		if not bool(hud.call("context_menu_open")):
			return []
		var target: Dictionary = game.call("context_target")
		if expected_building.is_empty():
			if str(target.get("kind", "")) not in ["plant", "tile"] or target.get("tile") != tile:
				return []
		elif target.get("kind", "") != "building" or str(target.get("id", "")) != expected_building \
				or target.get("tile") != tile or not bool(target.get("visible", false)):
			return []
	if deposit_check:
		deposit_target_confirmed = true
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window(after_first_night: bool = false) -> bool:
	if OS.get_name() != "Windows":
		return not after_first_night and DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-berry-rescue.") != ""
	var home: String = OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested: String = OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app: String = ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != requested.to_lower() \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		return false
	var profile_name: String = home.get_file()
	if not after_first_night:
		return profile_name.begins_with("uf-named-berry-rescue-")
	var first_meal_profile: String = OS.get_environment("UF_CI_FIRST_MEAL_PROFILE").replace("\\", "/").trim_suffix("/")
	var suffix: String = profile_name.trim_prefix("uf-ci-first-meal-")
	return home.to_lower() == first_meal_profile.to_lower() \
		and profile_name.begins_with("uf-ci-first-meal-") and suffix.length() == 32 and suffix.is_valid_hex_number(false)


const Plant := preload("res://scripts/world/plant_types.gd")
const BERRY := "food.berry"
const ACTION := "pick_one_berry_meal"


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--uf-overnight-recovery"]):
		await overnight_recovery()
		return
	if args == PackedStringArray(["--uf-preventive-reserve"]):
		reserve_diagnostic = true
		await overnight_recovery(true)
		return
	if args == PackedStringArray(["--cold-replenishment"]):
		await cold_replenishment()
		return
	replenish = "--replenish" in args
	save_replenished = replenish and "--save-replenished" in args
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var other_id := str(ids[1])
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_emergency_foraging", false)
	game.call("debug_set_food", id, 10.0)
	if not await choose_actor(actor, id):
		finish()
		return
	var chosen := here
	for offset in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4),
			Vector2i(3, 3), Vector2i(-3, -3), Vector2i(3, -3), Vector2i(-3, 3)]:
		var tile: Vector2i = here + offset
		if int(game.call("tile_state", tile)) != World.VISIBLE or bool(game.call("has_ground_items", tile)):
			continue
		var seen: Dictionary = game.call("_forage_info", tile)
		if not bool(seen.get("mature", false)) \
				and (not bool(game.call("_plantable_farm_tile", tile))
					or not bool(game.call("debug_set_plant", tile, Plant.BERRY_BUSH, Plant.max_biomass(Plant.BERRY_BUSH), true))):
			continue
		if not (game.call("_named_berry_meal_offer", tile, true) as Dictionary).is_empty():
			chosen = tile
			break
	if chosen == here:
		finish()
		return
	var pantry := ""
	var pantry_site := here
	if replenish:
		for offset in [Vector2i(0, 4), Vector2i(0, -4), Vector2i(4, 0), Vector2i(-4, 0)]:
			var site: Vector2i = here + offset
			if site == chosen or site + Vector2i.DOWN == chosen \
					or game.call("tile_state", site) != World.VISIBLE \
					or not bool((game.call("find_path", here, site + Vector2i.DOWN, 2048) as Dictionary).get("ok", false)):
				continue
			pantry = str((game.call("place_building", "wood_food_bin", site) as Dictionary).get("id", ""))
			if not pantry.is_empty():
				pantry_site = site
				break
		if not ck(not pantry.is_empty() and bool(game.call("is_building_complete", pantry))
				and int(colony.call("storage_total", pantry)) == 0
				and int(colony.call("storage_total_all", BERRY)) == 0
				and int(colony.call("storage_total_all", "food.meal")) == 0,
				"same pantry exists empty before rescue; no berries or meals in any storage"):
			finish()
			return
	var settings: Object = game.get("work_settings")
	var scheduler: Object = game.get("scheduler")
	var forage_key: String = game.call("_berry_key", chosen)
	var food_key: String = game.call("_food_target_key", chosen)
	var rows: Array = await open_site(chosen)
	var row := row_index(rows, ACTION)
	var hidden: Dictionary = game.call("context_actions_for_target", {"kind": "plant", "tile": chosen, "visible": false})
	if not ck(row >= 0 and not bool(settings.get("emergency_foraging"))
		and bool(game.call("safe_forage_cell", chosen, here, true)) and not bool(game.call("safe_forage_cell", chosen, here))
		and (hidden.get("actions", []) as Array).is_empty(),
		"only the live safe bush offers the named order with automatic first-day rescue disabled"):
		finish()
		return
	await click_row(row)
	if not ck(str(actor.get("work_kind")) == "emergency_forage" and str(actor.get("work_source")) == "manual"
		and str(scheduler.call("owner_of", forage_key)) == id
		and int(game.call("ground_item_count", chosen, BERRY)) == 0
		and is_equal_approx(float(colony.call("food_value", id)), 10.0),
		"native click assigns the hungry named resident without creating a berry or filling hunger instantly"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var walked := false
	for frame in 600:
		if actor.call("world_tile") != here and bool(actor.get("has_move_target")):
			walked = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	game.call("set_emergency_foraging", true)
	game.call("set_emergency_foraging", false)
	if not ck(walked and str(actor.get("work_kind")) == "emergency_forage" and bool(actor.get("has_move_target"))
		and str(actor.get("work_source")) == "manual" and str(scheduler.call("owner_of", forage_key)) == id
		and not bool(settings.get("emergency_foraging")),
		"after real walking, disabling automatic rescue again does not cancel the manual claim"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var saw_physical_berry := false
	for frame in 1400:
		if str(actor.get("work_kind")) == "eat" and str(scheduler.call("owner_of", food_key)) == id \
				and int(game.call("ground_item_count", chosen, BERRY)) == 1:
			saw_physical_berry = true
		if float(colony.call("food_value", id)) > 30.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(saw_physical_berry, "one actual harvested berry briefly exists on the ground under the same resident's normal eating claim")
	ck(float(colony.call("food_value", id)) > 34.0 and float(colony.call("food_value", other_id)) < 91.0
		and int(game.call("ground_item_count", chosen, BERRY)) == 0
		and str(scheduler.call("owner_of", forage_key)).is_empty() and str(scheduler.call("owner_of", food_key)).is_empty()
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and not bool(settings.get("emergency_foraging")),
		"ordinary eating actually consumes just that berry, restores nutrition and leaves the global policy off")
	if replenish and passed == total:
		await replenish_pantry(colony, other_id, chosen, pantry, pantry_site)
	finish()


## Reuse the same bush, but require a new physical berry after the first was eaten.
## The other resident arrives with empty hands and is not forced hungry.
func unchanged_pantry(colony: Object, pantry: String) -> bool:
	if reserve_only:
		return int(colony.call("storage_total", pantry, BERRY)) == reserve_before \
			and int(colony.call("storage_total", pantry, "food.meal")) == reserve_meals
	return int(colony.call("storage_total", pantry)) == 0


func replenish_pantry(colony: Object, id: String, bush: Vector2i, pantry: String, pantry_site: Vector2i) -> void:
	var carrier: Node2D = game.call("_colonist_by_id", id)
	if not (reserve_only and str(game.call("selected_colonist_id")) == id) and not await choose_actor(carrier, id):
		return
	# Carry harvesting is a farm action. Convert the naturally growing source
	# through the same RMB row a player uses; never set farm marks in the test.
	var settings: Object = game.get("work_settings")
	var already_marked: bool = reserve_only and settings.farm_marks.has(bush)
	var zone: int = -1
	if not already_marked:
		zone = row_index(await open_site(bush), "mark_existing_berry_farm")
		if zone >= 0:
			await click_row(zone)
	var ready_for_harvest: bool = already_marked or zone >= 0
	var harvest: int = row_index(await open_site(bush), "carry_berry_harvest") if ready_for_harvest else -1
	var mark_committed: bool = settings.farm_marks.has(bush)
	var ground_clear: bool = int(game.call("ground_item_count", bush, BERRY)) == 0
	var cargo_clear: bool = (colony.call("cargo_of", id) as Dictionary).is_empty()
	var ready: bool = ready_for_harvest and mark_committed and harvest >= 0 and ground_clear and cargo_clear
	if reserve_only and not ready:
		var reason := "harvest_not_offered"
		if not ready_for_harvest:
			reason = "mark_not_offered"
		elif not mark_committed:
			reason = "mark_not_committed"
		elif not ground_clear:
			reason = "unexpected_ground_berries"
		elif not cargo_clear:
			reason = "unexpected_actor_cargo"
		elif str(game.call("selected_colonist_id")) != id:
			reason = "actor_selection_changed"
		elif bool(game.call("_is_busy", id)):
			reason = "actor_still_busy"
		elif not bool(game.call("_berry_harvest_offer", bush).is_empty()):
			reason = "carry_specific_or_pointer"
		else:
			reason = "ordinary_harvest_unavailable"
		print("UF_PREVENTIVE_DIAG phase=5 result=%s" % reason)
	if not ck(ready,
			"existing or player-marked growing zone exposes harvest-to-carry"):
		return
	await click_row(harvest)
	game.call("set_simulation_paused", false)
	var load_count := 0
	for frame in 1400:
		var cargo: Dictionary = colony.call("cargo_of", id)
		if str(cargo.get("item_type_id", "")) == BERRY:
			load_count = int(cargo.get("count", 0))
			if load_count > 0:
				break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(load_count > 0 and unchanged_pantry(colony, pantry),
			"newly harvested berry cargo exists while pantry stock is unchanged"):
		return
	var deposit := row_index(await open_site(pantry_site, pantry), "store_carried_food")
	if deposit < 0:
		if reserve_only:
			print("UF_PREVENTIVE_DIAG phase=7 result=deposit_offer" if deposit_target_confirmed \
				else "UF_PREVENTIVE_DIAG phase=7 result=deposit_target")
		return
	await click_row(deposit)
	var entry: Vector2i = colony.call("building_interact_tile", pantry)
	if not ck(str(carrier.get("work_kind")) == "store_carried_food"
			and carrier.call("world_tile") != entry and unchanged_pantry(colony, pantry),
			"manual deposit dispatches a real walk rather than immediately crediting the pantry"):
		return
	game.call("set_simulation_paused", false)
	for frame in 1400:
		if int(colony.call("storage_total", pantry, BERRY)) == reserve_before + load_count:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(colony.call("storage_total", pantry, BERRY)) == reserve_before + load_count
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and carrier.call("world_tile") == entry \
		and (not reserve_only or int(colony.call("storage_total", pantry, "food.meal")) == reserve_meals),
		"same original pantry receives the exact new berry cargo on arrival")

	if save_replenished and passed == total:
		await write_replenishment(pantry, reserve_before + load_count)


## F5 follows the same player save path as the independent first-meal test.
## The witness only records identity/hash; the actual save is read by Continue.
func write_replenishment(pantry: String, berries: int) -> void:
	var slot: String = str(game.call("session_slot"))
	var save_path: String = Save.new(slot).save_path()
	var old_sha: String = FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	await key(KEY_F5)
	var deadline: int = Time.get_ticks_msec() + 20000
	var saved_sha: String = ""
	while Time.get_ticks_msec() < deadline:
		if bool(game.call("last_save_ok")) and FileAccess.file_exists(save_path):
			saved_sha = FileAccess.get_sha256(save_path)
			if not saved_sha.is_empty() and saved_sha != old_sha:
				break
		await process_frame
	if not ck(slot == "colony_1" and not saved_sha.is_empty() and saved_sha != old_sha
			and saved_berry_count(save_path, pantry) == berries,
			"real F5 writes exact recovered berries into the original slot and pantry"):
		return
	var witness: FileAccess = FileAccess.open(RECOVERY_WITNESS, FileAccess.WRITE)
	if not ck(witness != null and not pantry.is_empty() and berries > 0, "write private witness for clean Continue"):
		return
	var payload: Dictionary = {"slot": slot, "pantry": pantry, "berries": berries, "sha": saved_sha}
	if reserve_only:
		payload["mode"] = "preventive_reserve"
	elif after_first_night_witness:
		payload["verified_first_night"] = true
	witness.store_string(JSON.stringify(payload))
	witness.close()


func cold_replenishment() -> void:
	if (not exact_window() and not exact_window(true)) or not FileAccess.file_exists(RECOVERY_WITNESS):
		quit(2)
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(RECOVERY_WITNESS))
	if not data is Dictionary or str(data.get("slot", "")) != "colony_1" \
			or int(data.get("berries", 0)) <= 0 or str(data.get("pantry", "")).is_empty():
		quit(2)
		return
	var is_after_first_night: bool = data.get("verified_first_night", false) == true or data.get("mode", "") == "preventive_reserve"
	if not exact_window(is_after_first_night) or (is_after_first_night and not FileAccess.file_exists(OVERNIGHT_WITNESS)):
		quit(2)
		return
	var pantry: String = str(data.get("pantry", ""))
	var expected: int = int(data.get("berries", 0))
	var path: String = Save.new("colony_1").save_path()
	var sha: String = str(data.get("sha", ""))
	if not FileAccess.file_exists(path) or sha.is_empty() or FileAccess.get_sha256(path) != sha \
			or saved_berry_count(path, pantry) != expected:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish_cold()
		return
	await frames(30)
	if not ck(await click_node("ColoniesButton", current_scene), "formal colonies list opens"):
		finish_cold()
		return
	await frames(8)
	if not ck(await click_node("Load_colony_1", current_scene), "click Continue for original slot"):
		finish_cold()
		return
	var deadline: int = Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < deadline:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if not ck(game != null and game.has_method("session_slot") and str(game.call("session_slot")) == "colony_1"
			and not bool(game.call("load_failed")), "separate process loads original colony"):
		finish_cold()
		return
	game.call("set_simulation_paused", true)
	var colony: Object = game.call("colony_object")
	var building: Dictionary = game.call("building_record", pantry)
	ck(colony != null and str(building.get("type", "")) == "wood_food_bin"
		and str(building.get("id", "")) == pantry and bool(colony.call("is_complete", pantry))
		and int(colony.call("storage_total", pantry, BERRY)) == expected
		and FileAccess.get_sha256(path) == sha,
		"same original food box still has exact recovered berries; checkpoint untouched")
	finish_cold()


func finish_cold() -> void:
	print("UF_PANTRY_REPLENISHMENT_COLD passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


## Match the same on-disk schema the existing first-meal cold test reads.
func saved_berry_count(path: String, pantry: String) -> int:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not raw is Dictionary:
		return -1
	var colony_payload: Variant = raw.get("colony_state")
	if not colony_payload is Dictionary:
		return -1
	var storage: Variant = colony_payload.get("storage")
	if not storage is Dictionary:
		return -1
	var entries: Variant = storage.get("entries")
	if not entries is Array:
		return -1
	for row: Variant in entries:
		if not row is Array or row.size() != 2 or row[0] != pantry or not row[1] is Array:
			continue
		for stack: Variant in row[1]:
			if stack is Array and stack.size() == 2 and stack[0] == BERRY \
					and (stack[1] is int or stack[1] is float):
				return int(stack[1])
		return 0
	return -1


## Same-day integration only. The predecessor owns this slot and can have a
## successful first night without having a subsequent food crisis.
func overnight_recovery(preventive: bool = false) -> void:
	if not exact_window(true) or not FileAccess.file_exists(OVERNIGHT_WITNESS) \
			or FileAccess.file_exists(RECOVERY_WITNESS):
		if preventive:
			print("UF_PREVENTIVE_DIAG phase=0 result=refused")
		quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(OVERNIGHT_WITNESS))
	if not raw is Dictionary or str(raw.get("slot", "")) != "colony_1":
		quit(2)
		return
	var bin: String = str(raw.get("bin", ""))
	var bed: String = str(raw.get("bed", ""))
	var resident: String = str(raw.get("resident", ""))
	var sha: String = str(raw.get("sha", ""))
	var path: String = Save.new("colony_1").save_path()
	if not ck(not bin.is_empty() and not bed.is_empty() and not resident.is_empty()
			and sha.length() == 64 and sha.is_valid_hex_number(false) and FileAccess.file_exists(path)
			and FileAccess.get_sha256(path) == sha, "accept only the actual first-night checkpoint"):
		finish_overnight()
		return
	if change_scene_to_file(MENU) != OK:
		finish_overnight()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish_overnight()
		return
	await frames(8)
	if not await click_node("Load_colony_1", current_scene):
		finish_overnight()
		return
	var deadline: int = Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < deadline:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if not ck(game != null and game.has_method("session_slot") and str(game.call("session_slot")) == "colony_1" \
			and not bool(game.call("load_failed")), "normal Continue enters the exact first-night slot"):
		finish_overnight()
		return
	game.call("set_simulation_paused", true)
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var building: Dictionary = game.call("building_record", bin)
	if not ck(colony != null and not building.is_empty() and str(building.get("type", "")) == "wood_food_bin"
			and bool(colony.call("is_complete", bin)) and bool(colony.call("is_complete", bed))
			and bool(colony.call("is_alive", resident)) and int(raw.get("meals", -1)) >= 0
			and int(colony.call("storage_total", bin, "food.meal")) == int(raw.meals)
			and FileAccess.get_sha256(path) == sha, "same original pantry, bed, resident and checkpoint"):
		finish_overnight()
		return
	if preventive:
		await preventive_reserve(colony, bin, resident)
		return
	# A bounded observation clarifies the current outcome only. Never change
	# appetite, increase simulation speed, clear inventory or fabricate food.
	var shortage: bool = false
	game.call("set_simulation_paused", false)
	var observe_until: int = Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < observe_until:
		if int(colony.call("storage_total", bin)) == 0 and bool(colony.call("should_seek_food", resident)) \
				and bool(game.call("work_note_contains", resident, "no reachable known food")):
			shortage = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not shortage:
		print("UF_OVERNIGHT_RECOVERY_NOT_OBSERVED")
		quit(3)
		return
	var actor: Node2D = game.call("_colonist_by_id", resident)
	if not is_instance_valid(actor) or not await choose_actor(actor, resident):
		finish_overnight()
		return
	var origin: Vector2i = actor.call("world_tile")
	var found: bool = false
	var bush: Vector2i = origin
	for radius in range(1, 9):
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var tile: Vector2i = origin + Vector2i(dx, dy)
				var info: Dictionary = game.call("_forage_info", tile)
				if bool(info.get("mature", false)) and float(info.get("biomass", 0)) >= 2.0 \
						and int(game.call("ground_item_count", tile, BERRY)) == 0 \
						and not (game.call("_named_berry_meal_offer", tile) as Dictionary).is_empty():
					found = true
					bush = tile
					break
			if found:
				break
		if found:
			break
	var order: int = row_index(await open_site(bush), ACTION) if found else -1
	if not ck(order >= 0, "a real player order is visible on an existing ripe bush"):
		finish_overnight()
		return
	var before: float = float(colony.call("food_value", resident))
	await click_row(order)
	game.call("set_simulation_paused", false)
	var saw_berry: bool = false
	var recovery_until: int = Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < recovery_until:
		if str(actor.get("work_kind")) == "eat" and int(game.call("ground_item_count", bush, BERRY)) == 1:
			saw_berry = true
		if float(colony.call("food_value", resident)) > before:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(saw_berry and float(colony.call("food_value", resident)) > before
			and int(game.call("ground_item_count", bush, BERRY)) == 0,
			"watched an actual serving get eaten and raise the original resident's satiety"):
		finish_overnight()
		return
	var other: String = ""
	for id: Variant in game.call("_living_ids"):
		if str(id) != resident and not bool(colony.call("should_seek_food", str(id))) \
				and (colony.call("cargo_of", str(id)) as Dictionary).is_empty():
			other = str(id)
			break
	if not other.is_empty():
		save_replenished = true
		after_first_night_witness = true
		var bin_tile: Vector2i = colony.call("building_origin", bin)
		await replenish_pantry(colony, other, bush, bin, bin_tile)
	finish_overnight()


func finish_overnight() -> void:
	print("UF_OVERNIGHT_RECOVERY passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 11 else 1)


func preventive_reserve(colony: Object, pantry: String, resident: String) -> void:
	reserve_only = true
	reserve_before = int(colony.call("storage_total", pantry, BERRY))
	reserve_meals = int(colony.call("storage_total", pantry, "food.meal"))
	# The regular carry command needs a free pair of hands and an idle actor.
	# Prefer the original resident, then select another through the real roster.
	var candidates: Array[String] = [resident]
	for id: Variant in game.call("_living_ids"):
		if str(id) != resident:
			candidates.append(str(id))
	var actor: Node2D = null
	var player_selected := false
	var actor_deadline := Time.get_ticks_msec() + 8000
	while true:
		for candidate: String in candidates:
			if bool(colony.call("should_seek_food", candidate)) or bool(game.call("_is_busy", candidate)) \
					or not (colony.call("cargo_of", candidate) as Dictionary).is_empty():
				continue
			var candidate_actor: Node2D = game.call("_colonist_by_id", candidate)
			var card: Rect2 = hud.call("colonist_strip_button_rect", candidate)
			if not is_instance_valid(candidate_actor) or bool(candidate_actor.get("incapacitated")) or not card.has_area():
				continue
			await mouse(card.get_center())
			if str(game.call("selected_colonist_id")) != candidate:
				continue
			resident = candidate
			actor = candidate_actor
			player_selected = true
			break
		if player_selected or Time.get_ticks_msec() >= actor_deadline:
			break
		game.call("set_simulation_paused", false)
		for frame in 12:
			await process_frame
		game.call("set_simulation_paused", true)
		if int(colony.call("storage_total", pantry, BERRY)) != reserve_before \
				or int(colony.call("storage_total", pantry, "food.meal")) != reserve_meals:
			print("UF_PREVENTIVE_DIAG phase=4 result=pantry_changed")
			quit(1)
			return
	if player_selected:
		var scan: Dictionary = await scan_preventive_berries(actor)
		if not bool(scan.found) and int(scan.eligible) == 0:
			var move_result: String = await scout_preventive_frontier(actor, resident)
			if move_result != "arrived":
				print("UF_PREVENTIVE_DIAG phase=4 result=%s" % move_result)
				quit(1)
				return
			scan = await scan_preventive_berries(actor)
		var found: bool = bool(scan.found)
		var eligible_count: int = int(scan.eligible)
		var chosen: Vector2i = scan.tile
		if not found and eligible_count > 0:
			print("UF_PREVENTIVE_DIAG phase=4 result=pointer")
			quit(1)
			return
		if not found:
			print("UF_PREVENTIVE_DIAG phase=4 result=no_site")
			print("UF_PREVENTIVE_RESERVE_NO_SITE_OBSERVED")
			quit(4)
			return
		if ck(found, "player finds a naturally ripe visible berry site for the reserve"):
			save_replenished = true
			var bin_tile: Vector2i = colony.call("building_origin", pantry)
			await replenish_pantry(colony, resident, chosen, pantry, bin_tile)
	else:
		print("UF_PREVENTIVE_DIAG phase=4 result=actor")
	print("UF_PREVENTIVE_RESERVE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 10 else 1)


func scan_preventive_berries(actor: Node2D) -> Dictionary:
	var origin: Vector2i = actor.call("world_tile")
	var chosen: Vector2i = origin
	var found := false
	var eligible_count := 0
	var settings: Object = game.get("work_settings")
	for radius in range(1, 12):
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var tile: Vector2i = origin + Vector2i(dx, dy)
				var info: Dictionary = game.call("_forage_info", tile)
				if bool(info.get("mature", false)) and float(info.get("biomass", 0)) >= 1.0 \
						and int(game.call("ground_item_count", tile, BERRY)) == 0 \
						and int(game.call("tile_state", tile)) == World.VISIBLE \
						and bool(game.call("_plan_adjacent", origin, tile, 8, 1024).get("ok", false)):
					eligible_count += 1
					var rows: Array = await open_site(tile)
					var action := "carry_berry_harvest" if settings.farm_marks.has(tile) else "mark_existing_berry_farm"
					if row_index(rows, action) >= 0:
						chosen = tile
						found = true
						break
			if found:
				break
		if found:
			break
	return {"found": found, "eligible": eligible_count, "tile": chosen}


func scout_preventive_frontier(actor: Node2D, resident: String) -> String:
	if str(game.call("selected_colonist_id")) != resident:
		return "move_no_candidate"
	var origin: Vector2i = actor.call("world_tile")
	var candidates: Array[Dictionary] = []
	for radius in range(3, 9):
		for x in range(-radius, radius + 1):
			for y in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := origin + Vector2i(x, y)
				if int(game.call("tile_state", tile)) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", tile)) \
						or bool(game.call("_ordinary_click_goal_taken", tile)):
					continue
				var unknown_count := 0
				for direction: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					for probe in range(2, 5):
						if int(game.call("tile_state", tile + direction * probe)) == World.UNEXPLORED:
							unknown_count += 1
				candidates.append({"tile": tile, "score": radius * 16 + unknown_count})
	candidates.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left.score) > int(right.score))
	var dispatches := 0
	for index in range(mini(candidates.size(), 16)):
		if bool(hud.call("context_menu_open")):
			await key(KEY_ESCAPE)
			if bool(hud.call("context_menu_open")):
				break
		var tile: Vector2i = candidates[index].tile
		game.call("debug_move_camera", World.tile_center_world(tile))
		await frames(8)
		var screen := point(tile)
		if not root.get_visible_rect().has_point(screen):
			continue
		var payload: Dictionary = game.call("context_actions_at_screen", screen)
		var hit: Dictionary = payload.get("target", {})
		if hit.get("kind", "") != "tile" or hit.get("tile") != tile \
				or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)) \
				or not (payload.get("actions", []) as Array).is_empty():
			continue
		dispatches += 1
		var serial := int(actor.get("move_order_serial"))
		await mouse(screen, MOUSE_BUTTON_RIGHT)
		if str(game.call("selected_colonist_id")) == resident \
				and int(actor.get("move_order_serial")) > serial and actor.get("path_goal_tile") == tile:
			game.call("set_simulation_paused", false)
			var deadline := Time.get_ticks_msec() + 25000
			# Entering the goal tile is earlier than completing movement to its center.
			# Leave simulation running until the real move command releases the actor.
			while Time.get_ticks_msec() < deadline:
				if actor.call("world_tile") == tile and not bool(actor.get("has_move_target")):
					break
				await process_frame
			game.call("set_simulation_paused", true)
			if actor.call("world_tile") != tile or bool(actor.get("has_move_target")):
				return "move_not_arrived"
			return "arrived"
		if dispatches >= 3 or str(game.call("selected_colonist_id")) != resident:
			break
	return "move_no_candidate" if dispatches == 0 else "move_no_dispatch"
