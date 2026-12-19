extends SceneTree

## Independent cold Continue of a checkpoint produced by the fresh first-meal process.
## This verifies the same pantry and persisted meal count only, not eating.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Save := preload("res://scripts/world/world_save.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WITNESS := "user://first-meal-witness.json"
const M := "food.meal"
const EXPECTED_RESTORE_CHECKS: int = 7
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func isolated_rendered_profile() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-first-meal.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_FIRST_MEAL_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-first-meal-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-first-meal-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-first-meal-cold-restore-only"]) \
			or not isolated_rendered_profile() or not FileAccess.file_exists(WITNESS):
		print("UF_FIRST_MEAL_COLD_REFUSED")
		quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not raw is Dictionary or str(raw.get("slot", "")) != "colony_1" or not raw.get("buildings") is Dictionary:
		quit(2)
		return
	var slot := str(raw.slot)
	var buildings: Dictionary = raw.buildings
	var bin := str(buildings.get("wood_food_bin", ""))
	var stove := str(buildings.get("wood_cookstove", ""))
	var meals := int(raw.get("meals", 0))
	var session := Save.new(slot)
	var path := session.save_path()
	var original := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	if not check(not bin.is_empty() and not stove.is_empty() and meals > 0 and not original.is_empty() \
			and _saved_item_count(path, bin, M) == meals, "original pantry has checkpoint meal on disk"):
		finish()
		return
	if not check(change_scene_to_file(MENU) == OK, "formal menu opens"):
		finish()
		return
	for _i in 18:
		await process_frame
	if not await click_button("ColoniesButton") or not await click_button("Load_" + slot):
		finish()
		return
	var expires := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < expires:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not check(world != null and world.has_method("session_slot") and str(world.call("session_slot")) == slot \
			and not bool(world.call("load_failed")), "normal Continue enters original slot"):
		finish()
		return
	var colony: Object = world.call("colony_object")
	var live_bin: Dictionary = world.call("building_record", bin)
	var live_stove: Dictionary = world.call("building_record", stove)
	if not check(colony != null and bool(colony.call("is_complete", bin)) and bool(colony.call("is_complete", stove)) \
			and live_bin.get("id") == bin and live_bin.get("type") == "wood_food_bin" \
			and live_stove.get("id") == stove and live_stove.get("type") == "wood_cookstove" \
			and int(colony.call("storage_total", bin, M)) == meals, "restored original pantry stock and both buildings"):
		finish()
		return
	if not check(FileAccess.get_sha256(path) == original, "opening does not rewrite the original checkpoint"):
		finish()
		return
	print("UF_FIRST_MEAL_COLD_RESTORED")
	finish()


func click_button(id: String) -> bool:
	var button := current_scene.find_child(id, true, false) as BaseButton
	if not check(button != null and button.is_visible_in_tree() and not button.disabled, "normal menu button " + id):
		return false
	await _click(button.get_global_rect().get_center())
	return true

func _click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await process_frame
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.pressed = pressed
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(event, true)
		await process_frame

func _saved_item_count(path: String, building_id: String, item_id: String) -> int:
	var root_save: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not root_save is Dictionary:
		return -1
	var payload: Variant = root_save.get("colony_state")
	if not payload is Dictionary:
		return -1
	var storage: Variant = payload.get("storage")
	if not storage is Dictionary:
		return -1
	var entries: Variant = storage.get("entries")
	if not entries is Array:
		return -1
	for row: Variant in entries:
		if not row is Array or row.size() != 2 or row[0] != building_id or not row[1] is Array:
			continue
		for stack: Variant in row[1]:
			if stack is Array and stack.size() == 2 and stack[0] == item_id \
					and (stack[1] is int or stack[1] is float):
				return int(stack[1])
		return 0
	return -1



func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)
	return ok

func finish() -> void:
	print("UF_FIRST_MEAL_COLD_RESTORE_RESULT passed=%d total=%d failed=%d" % [checks - failures, checks, failures])
	quit(0 if failures == 0 and checks == EXPECTED_RESTORE_CHECKS else 1)
