extends "res://scripts/dev/test_first_meal_cold_restore.gd"

## Controlled continuation of the fresh opening witness. No added items,
## direct eating calls, edited save, injected cargo, or accelerated wait.
## Run in the same disposable profile after the stocked-meal and cold probes:
## --script res://scripts/dev/test_fresh_meal_ingestion.gd -- --uf-first-meal-eat
## Then start a fourth process with --uf-first-meal-eat-cold.
const World := preload("res://scripts/world/exploration_state.gd")
const EAT_WITNESS := "user://first-meal-eaten-witness.json"

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var after := args == PackedStringArray(["--uf-first-meal-eat-cold"])
	if not after and args != PackedStringArray(["--uf-first-meal-eat"]):
		quit(2)
		return
	if not isolated_rendered_profile() or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not FileAccess.file_exists(WITNESS) or FileAccess.file_exists(EAT_WITNESS) != after:
		quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not raw is Dictionary or str(raw.get("slot", "")) != "colony_1" \
			or not raw.get("buildings") is Dictionary:
		quit(2)
		return
	var slot := str(raw.slot)
	var bin := str(raw.buildings.get("wood_food_bin", ""))
	var stove := str(raw.buildings.get("wood_cookstove", ""))
	var original_count := int(raw.get("meals", 0))
	if bin.is_empty() or stove.is_empty() or original_count <= 0:
		quit(2)
		return
	var target := original_count - 1 if after else original_count
	var path := Save.new(slot).save_path()
	if not check(FileAccess.file_exists(path) and _saved_item_count(path, bin, M) == target,
			"exact checkpoint pantry count on disk"):
		quit(1)
		return
	var before_hash := FileAccess.get_sha256(path)
	if after:
		var eaten: Variant = JSON.parse_string(FileAccess.get_file_as_string(EAT_WITNESS))
		if not eaten is Dictionary or not check(str(eaten.get("slot", "")) == slot \
				and str(eaten.get("bin", "")) == bin and int(eaten.get("meals", -1)) == target \
				and str(eaten.get("sha", "")) == before_hash, "exact post-eat checkpoint identity"):
			quit(1)
			return
	if not check(change_scene_to_file(MENU) == OK, "formal menu opens"):
		quit(1)
		return
	for frame in range(18):
		await process_frame
	if not await click_button("ColoniesButton") or not await click_button("Load_" + slot):
		quit(1)
		return
	var expires := Time.get_ticks_msec() + 45000
	while Time.get_ticks_msec() < expires:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var game := current_scene
	if not check(game != null and game.has_method("session_slot") \
			and str(game.call("session_slot")) == slot and not bool(game.call("load_failed")),
			"formal Continue opens the same save"):
		quit(1)
		return
	game.call("set_simulation_paused", true)
	var colony: Object = game.call("colony_object")
	var pantry: Dictionary = game.call("building_record", bin)
	var cookstove: Dictionary = game.call("building_record", stove)
	if not check(colony != null and pantry.get("type") == "wood_food_bin" \
			and cookstove.get("type") == "wood_cookstove" and bool(colony.call("is_complete", bin)) \
			and bool(colony.call("is_complete", stove)) and int(colony.call("storage_total", bin, M)) == target \
			and FileAccess.get_sha256(path) == before_hash, "restored exact pantry and stove, no checkpoint rewrite"):
		quit(1)
		return
	if after:
		print("UF_FIRST_MEAL_EAT_COLD_PASSED")
		quit(0)
		return

	var hud := game.get_node("HUD")
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	var tile: Vector2i = colony.call("building_origin", bin)
	var chosen: Node2D
	var resident_id := ""
	var nearest := INF
	for raw_id: Variant in ids:
		var id := str(raw_id)
		var actor := game.call("_colonist_by_id", id) as Node2D
		if actor == null or not (colony.call("cargo_of", id) as Dictionary).is_empty():
			continue
		var distance := actor.global_position.distance_squared_to(World.tile_center_world(tile))
		if distance < nearest:
			chosen = actor
			resident_id = id
			nearest = distance
	if not check(chosen != null, "an empty-handed living resident exists in the actual save"):
		quit(1)
		return
	# The real eating action requires some appetite. This is fixture setup
	# only; the recovery delta and stock withdrawal must arise from play.
	game.call("_release_auto", chosen)
	chosen.call("stop")
	colony.call("set_food_value", resident_id, 75.0)
	game.call("debug_move_camera", chosen.global_position)
	for frame in range(8):
		await process_frame
	await _click(root.get_canvas_transform() * chosen.global_position)
	if not check(str(game.call("selected_colonist_id")) == resident_id, "pointer selected the actual resident"):
		quit(1)
		return
	game.call("debug_move_camera", World.tile_center_world(tile))
	for frame in range(8):
		await process_frame
	await _click(root.get_canvas_transform() * World.tile_center_world(tile), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	var row := -1
	for i in rows.size():
		if str(rows[i].get("id", "")) == "eat_from_pantry":
			row = i
			break
	if not check(row >= 0, "right-click menu exposes eating from the exact pantry"):
		quit(1)
		return
	var rect: Rect2 = hud.call("context_menu_row_rect", row)
	if not check(rect.has_area(), "real context menu row has a hit area"):
		quit(1)
		return
	await _click(rect.get_center())
	var claim := "eat:storage:" + bin
	var scheduler: Object = game.get("scheduler")
	if not check(str(scheduler.call("owner_of", claim)) == resident_id \
			and str(chosen.get("work_kind")) == "eat" and int(colony.call("storage_total", bin, M)) == original_count,
			"real pointer click assigned this pantry to this resident"):
		quit(1)
		return
	var before_food := float(colony.call("food_value", resident_id))
	game.call("set_simulation_paused", false)
	expires = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < expires:
		if float(colony.call("food_value", resident_id)) > before_food:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(float(colony.call("food_value", resident_id)) > before_food \
			and int(colony.call("storage_total", bin, M)) == original_count - 1 \
			and (colony.call("cargo_of", resident_id) as Dictionary).is_empty() \
			and str(scheduler.call("owner_of", claim)).is_empty(),
			"same resident consumed exactly one cooked meal and released the reservation"):
		quit(1)
		return
	for pressed in [true, false]:
		var input := InputEventKey.new()
		input.keycode = KEY_F5
		input.physical_keycode = KEY_F5
		input.pressed = pressed
		root.push_input(input, true)
		await process_frame
	expires = Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < expires:
		if _saved_item_count(path, bin, M) == original_count - 1 \
				and FileAccess.get_sha256(path) != before_hash:
			break
		await process_frame
	var saved_hash := FileAccess.get_sha256(path)
	if not check(bool(game.call("last_save_ok")) and saved_hash != before_hash \
			and _saved_item_count(path, bin, M) == original_count - 1,
			"actual F5 saved the exact consumed count"):
		quit(1)
		return
	var witness := FileAccess.open(EAT_WITNESS, FileAccess.WRITE)
	if witness == null:
		quit(1)
		return
	witness.store_string(JSON.stringify({"slot": slot, "bin": bin, "meals": original_count - 1, "sha": saved_hash}))
	witness.close()
	print("UF_FIRST_MEAL_EAT_PASSED")
	quit(0)
