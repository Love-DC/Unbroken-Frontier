extends SceneTree

## Real menu scene and input, with only the final scene transition intercepted.
## Run with a fresh XDG_DATA_HOME / APPDATA ending in uf-entry-data-<unique>.
const Launch := preload("res://scripts/rules/world_launch.gd")
const Menu := preload("res://scenes/menus/main_menu/main_menu.tscn")
const FOG := "uf.fog_of_war"
const SAVES := "user://saves/"
const LEGACY := '{"format":"uf_world","version":1,"generator_version":1,"modified_chunks":[]}'
var _checks := 0
var _failed := 0


class Probe extends "res://scripts/ui/mod_world_entry.gd":
	var transitions := 0
	var failure := false

	func _change_world() -> Error:
		transitions += 1
		return ERR_CANT_OPEN if failure else OK


func _initialize() -> void:
	_run.call_deferred()


func _check(value: bool, label: String) -> void:
	_checks += 1
	if not value:
		_failed += 1
		printerr("FAIL: " + label)


func _write(relative: String, value: String) -> void:
	var file := FileAccess.open(SAVES + relative, FileAccess.WRITE)
	file.store_string(value)
	file.close()


func _press(key: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = down
		root.push_input(event, true)


func _menu() -> Probe:
	var scene := Menu.instantiate()
	scene.set_script(Probe)
	scene.game_scene_path = "res://scenes/game/colony_world.tscn"
	scene.world_launch_version = Launch.VERSION
	root.add_child(scene)
	return scene


func _run() -> void:
	var home := OS.get_environment("APPDATA" if OS.has_feature("windows") else "XDG_DATA_HOME")
	var user := DirAccess.open("user://")
	if not home.get_file().begins_with("uf-entry-data-") or not home.is_absolute_path() \
			or not OS.get_user_data_dir().replace("\\", "/").begins_with(home.replace("\\", "/") + "/") \
			or user == null or user.dir_exists("saves") or user.file_exists("saves") or user.is_link("saves"):
		printerr("Refuse to use anything but a disposable, fresh uf-entry-data-* test directory")
		quit(2)
		return
	root.size = Vector2i(900, 600)
	if "--uf-other-save-only" in OS.get_cmdline_user_args():
		await _other_save_contract(user)
		return
	var original := Menu.instantiate()
	# The integrated scene now ships the consumer. Exercise the supported
	# no-consumer fallback explicitly as well as the live shipped gate.
	_check(original.world_launch_version == Launch.VERSION, "shipped menu enables world launch")
	original.world_launch_version = 0
	root.add_child(original)
	_check(original.find_child("ModsButton", true, false) == null, "legacy menu remains unchanged without consumer")
	_check(original.new_game_button.visible, "legacy primary available")
	original.free()
	_check(Launch.list_existing().slots.is_empty(), "no saves before first start")
	_check(not user.dir_exists("saves"), "listing never creates saves")
	_check(not Launch.stage_new(root, {FOG: 1}).ok and not user.dir_exists("saves"), "invalid mod rejected before reservation")
	var blocked := FileAccess.open("user://saves", FileAccess.WRITE)
	blocked.store_string("occupied")
	blocked.close()
	_check(not Launch.list_existing().ok and not Launch.stage_new(root, {}).ok, "unavailable root fails visibly")
	_check(not root.has_meta(Launch.KEY) and FileAccess.get_file_as_string("user://saves") == "occupied", "blocked root cannot reserve or overwrite")
	user.rename("saves", "blocked-root")
	var main := _menu()
	await process_frame
	await process_frame
	for resolution in [Vector2i(900, 600), Vector2i(1280, 720)]:
		root.size = resolution
		await process_frame
		await process_frame
		_check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(main.exit_button.get_global_rect()), "exit fits %s" % resolution)
		_check(main.new_game_button.global_position.y > 175.0, "primary below title %s" % resolution)
		_check(not main._mods.get_global_rect().intersects(main.options_button.get_global_rect()), "MOD and options separate %s" % resolution)
	main._mods.grab_focus()
	_press(KEY_ENTER)
	await process_frame
	_check(main._panel.visible and not main.menu_buttons_box_container.visible, "Enter opens MOD only")
	var toggle := main._panel.find_child("Mod_uf_fog_of_war", true, false) as BaseButton
	_check(toggle != null and toggle.has_focus() and toggle.button_pressed, "official fog selected")
	_press(KEY_ENTER)
	_check(not toggle.button_pressed and main.transitions == 0, "Enter toggles without world start")
	_press(KEY_ESCAPE)
	await process_frame
	_check(not main._panel.visible and not main.exit_confirmation.visible, "Escape dismisses only MOD")
	_check(main._mods.has_focus() and not root.has_meta(Launch.KEY) and main._enabled.is_empty(), "cancel restores focus without publishing")
	main._mods.pressed.emit()
	_press(KEY_ENTER)
	main._panel.find_child("Apply", true, false).grab_focus()
	_press(KEY_ENTER)
	_check(main._enabled.get(FOG) == false and main._mods.has_focus(), "apply retains off for new worlds only")
	_check(main.transitions == 0 and not root.has_meta(Launch.KEY), "apply is not launch")
	main._colonies.pressed.emit()
	_press(KEY_ESCAPE)
	_check(main._picker == null and not main.exit_confirmation.visible and main._colonies.has_focus(), "picker cancel restores focus")
	main.new_game_button.pressed.emit()
	_check(main.transitions == 1, "primary launch once")
	main.new_game_button.pressed.emit()
	_check(main.transitions == 1, "double dispatch ignored")
	var request := Launch.take(root)
	_check(request == {"ok": true, "intent": "new", "slot": "default", "enabled": {FOG: false, "uf.corruption": true, "uf.finite_world": false}}, "first slot carries explicit off")
	_check(Launch.take(root).is_empty(), "handoff consumed exactly once")
	main.free()
	var dir := DirAccess.open(SAVES)
	# Simulate the first successful save via the picker, without a default world.
	dir.rename("default", "previous-reservation")
	dir.make_dir("colony_1")
	_write("colony_1/world.json", LEGACY)
	main = _menu()
	await process_frame
	_check(main.new_game_button.text == main._t("Continue Colony", "继续殖民地"), "numbered colony labels primary Continue")
	main.new_game_button.grab_focus()
	_press(KEY_ENTER)
	_check(main._picker != null and main.transitions == 0 and not root.has_meta(Launch.KEY),
		"primary shows existing numbered colony rather than starting a new default")
	if main._picker != null:
		_press(KEY_ESCAPE)
		_check(main.new_game_button.has_focus(), "numbered colony picker restores primary focus")
		_press(KEY_ENTER)
		var existing := main._picker.find_child("Load_colony_1", true, false) as Button
		_check(existing != null and existing.has_focus(), "numbered colony picker focuses existing slot")
		_press(KEY_ENTER)
	else:
		_check(false, "numbered colony picker restores primary focus")
		_check(false, "numbered colony picker focuses existing slot")
	_check(Launch.take(root) == {"ok": true, "intent": "continue", "slot": "colony_1"},
		"numbered colony primary route can continue saved slot")
	main.free()
	dir.rename("colony_1", "previous-numbered-fixture")
	if dir.dir_exists("default"):
		dir.rename("default", "unexpected-default")
	dir.rename("previous-reservation", "default")
	_write("default/world.json", "[]")
	main = _menu()
	main.new_game_button.pressed.emit()
	_check(main.transitions == 0 and not root.has_meta(Launch.KEY)
		and main._picker != null and main._picker.find_child("CreateColony", true, false) == null,
		"corrupt default primary remains strict and does not offer implicit creation")
	main.free()
	_write("default/world.json", LEGACY)
	dir.make_dir("colony_1")
	_write("colony_1/world.json.tmp", "partial")
	_write("colony_2", "occupied")
	dir.make_dir("colony_3")
	_write("colony_3/world.json", "[]")
	dir.make_dir("colony_03")
	_write("colony_03/world.json", LEGACY)
	var listed := Launch.list_existing()
	_check(listed.ok and listed.slots == ["default", "colony_3"], "canonical slots only; corrupt slot not recycled")
	for slot in ["", "../default", "colony_03", "colony_-1", "colony_1", "colony_4", "colony_3"]:
		_check(not Launch.stage_continue(root, slot).ok and not root.has_meta(Launch.KEY), "reject unsafe/missing/corrupt " + slot)
	main = _menu()
	main._colonies.pressed.emit()
	main._picker.find_child("Load_colony_3", true, false).pressed.emit()
	_check(main.transitions == 0 and not root.has_meta(Launch.KEY), "invalid continue stays in menu")
	_press(KEY_ESCAPE)
	main._colonies.pressed.emit()
	main._picker.find_child("CreateColony", true, false).pressed.emit()
	request = Launch.take(root)
	_check(request.get("slot") == "colony_4" and request.enabled[FOG], "occupied slots skipped, session defaults restored")
	_check(FileAccess.get_file_as_string(SAVES + "colony_1/world.json.tmp") == "partial" and FileAccess.get_file_as_string(SAVES + "colony_2") == "occupied", "partial and file preserved")
	_check(FileAccess.get_file_as_string(SAVES + "colony_3/world.json") == "[]", "corrupt file preserved")
	main.free()
	_write("colony_4/world.json", LEGACY)
	main = _menu()
	main._enabled = {FOG: false}
	main._colonies.pressed.emit()
	main._picker.find_child("Load_colony_4", true, false).pressed.emit()
	_check(Launch.take(root) == {"ok": true, "intent": "continue", "slot": "colony_4"}, "explicit selection never carries new-world defaults")
	main.free()
	main = _menu()
	main.failure = true
	main.new_game_button.pressed.emit()
	_check(main.transitions == 1 and not root.has_meta(Launch.KEY) and not main._launching, "failed scene change clears handoff")
	_press(KEY_ESCAPE)
	main.failure = false
	main.new_game_button.pressed.emit()
	_check(Launch.take(root) == {"ok": true, "intent": "continue", "slot": "default"}, "primary continue preserved")
	main.free()
	_check(Launch.stage_new(root, {FOG: false}).ok, "second reservation")
	_check(not Launch.stage_new(root, {}).ok, "pending launch cannot be replaced")
	_write("colony_5/world.json.tmp", "arrived")
	_check(not Launch.take(root).ok and Launch.take(root).is_empty(), "late competing save aborts on consumption")
	_check(Launch.stage_continue(root, "colony_4").ok, "existing slot stages")
	dir.rename("colony_4/world.json", "colony_4/moved.json")
	_check(not Launch.take(root).ok, "vanished save does not become new")
	_check(FileAccess.get_file_as_string(SAVES + "default/world.json") == LEGACY, "default untouched")
	main = _menu()
	main.failure = true
	main._enabled = {FOG: false}
	main._colonies.pressed.emit()
	main._picker.find_child("CreateColony", true, false).pressed.emit()
	_check(main.transitions == 1 and main._enabled.get(FOG) == false and not root.has_meta(Launch.KEY), "failed launch retains preferences only")
	_check(dir.dir_exists("colony_6") and not Launch.list_existing().slots.has("colony_6"), "abandoned reservation not offered as Continue")
	main.free()
	_check(Launch.stage_new(root, {}).ok and Launch.take(root).slot == "colony_7", "abandoned reservation skipped")
	_check(Launch.stage_new(root, {}).ok, "reserve for late hidden file")
	_write("colony_8/.temporary", "hidden")
	_check(not Launch.take(root).ok, "late hidden file prevents fresh launch")
	print("WORLD_LAUNCH_MENU %d/%d" % [_checks - _failed, _checks])
	quit(0 if _failed == 0 else 1)


func _finish_other_save_contract() -> void:
	print("UF_OTHER_SAVE_PICKER %d/%d" % [_checks - _failed, _checks])
	quit(0 if _failed == 0 and _checks == 9 else 1)


func _other_save_contract(user: DirAccess) -> void:
	# Use the same valid legacy save exercised by the stock menu contract.
	# No save logic is mocked: only the final scene transition is recorded.
	if user.make_dir_recursive("saves/default") != OK:
		quit(2)
		return
	_write("default/world.json", "[]")
	_write("default/keep.txt", "failure-folder witness")
	var main := _menu()
	await process_frame
	main.new_game_button.pressed.emit()
	var bad_only := main._picker
	_check(bad_only != null and bad_only.find_child("ChooseOtherSave", true, false) == null
		and bad_only.find_child("Back", true, false) != null and main.transitions == 0
		and not root.has_meta(Launch.KEY), "only corrupt save has Back and no alternate action")
	main.free()
	var saved := DirAccess.open(SAVES)
	if saved.make_dir("colony_1") != OK:
		quit(2)
		return
	_write("colony_1/world.json", LEGACY)
	main = _menu()
	await process_frame
	main.new_game_button.pressed.emit()
	var error := main._picker
	var alternative := error.find_child("ChooseOtherSave", true, false) as Button if error != null else null
	_check(alternative != null and main.transitions == 0 and not root.has_meta(Launch.KEY),
		"corrupt save now offers an explicit alternative without starting a world")
	if alternative == null:
		main.free()
		_finish_other_save_contract()
		return
	var held := saved.rename("colony_1/world.json", "colony_1/renamed.json")
	alternative.pressed.emit()
	_check(held == OK and alternative.disabled and main._picker == error
		and error.find_child("Back", true, false) != null and not root.has_meta(Launch.KEY),
		"vanishing alternative keeps the same error and usable Back")
	if saved.rename("colony_1/renamed.json", "colony_1/world.json") != OK:
		main.free()
		quit(2)
		return
	main.free()
	main = _menu()
	await process_frame
	main.new_game_button.pressed.emit()
	var retry := main._picker.find_child("ChooseOtherSave", true, false) as Button if main._picker != null else null
	if retry == null:
		main.free()
		_finish_other_save_contract()
		return
	retry.pressed.emit()
	var chooser := main._picker
	var healthy := chooser.find_child("Load_colony_1", true, false) as Button if chooser != null else null
	_check(healthy != null and chooser.find_child("Load_default", true, false) == null
		and chooser.find_child("CreateColony", true, false) == null, "recovery lists only other existing slots")
	_check(main.transitions == 0 and not root.has_meta(Launch.KEY), "opening recovery does not auto-select")
	var back := chooser.find_child("Back", true, false) as Button if chooser != null else null
	if back != null:
		back.pressed.emit()
	_check(main._picker == null and main.new_game_button.has_focus()
		and main.transitions == 0 and not root.has_meta(Launch.KEY), "Back returns to main without retrying the corrupt slot")
	if saved.make_dir("colony_2") != OK:
		main.free()
		quit(2)
		return
	_write("colony_2/world.json", "{}")
	main.new_game_button.pressed.emit()
	retry = main._picker.find_child("ChooseOtherSave", true, false) as Button if main._picker != null else null
	if retry != null:
		retry.pressed.emit()
	var invalid := main._picker.find_child("Load_colony_2", true, false) as Button if main._picker != null else null
	if invalid != null:
		invalid.pressed.emit()
	var detail := main._picker.find_child("ColonyErrorDetail", true, false) as Label if main._picker != null else null
	_check(invalid != null and detail != null and main.transitions == 0
		and detail.text == main._t("The save is missing or invalid. Nothing was overwritten.", "存档缺失或损坏，未覆盖任何存档。")
		and not root.has_meta(Launch.KEY), "an explicitly chosen corrupt alternative still uses the normal invalid-save route")
	if main._picker != null:
		back = main._picker.find_child("Back", true, false) as Button
		if back != null:
			back.pressed.emit()
	main.new_game_button.pressed.emit()
	retry = main._picker.find_child("ChooseOtherSave", true, false) as Button if main._picker != null else null
	if retry != null:
		retry.pressed.emit()
	healthy = main._picker.find_child("Load_colony_1", true, false) as Button if main._picker != null else null
	if healthy != null:
		healthy.pressed.emit()
	_check(main.transitions == 1 and Launch.take(root) == {"ok": true, "intent": "continue", "slot": "colony_1"},
		"explicit healthy button stages ordinary real save preflight")
	var bad := DirAccess.open(SAVES + "default")
	_check(FileAccess.get_file_as_string(SAVES + "default/world.json") == "[]"
		and FileAccess.get_file_as_string(SAVES + "default/keep.txt") == "failure-folder witness"
		and bad.get_files().size() == 2 and bad.get_directories().is_empty()
		and FileAccess.get_file_as_string(SAVES + "colony_1/world.json") == LEGACY
		and FileAccess.get_file_as_string(SAVES + "colony_2/world.json") == "{}"
		and saved.get_directories().size() == 3 and saved.get_files().is_empty(),
		"failed directory, existing healthy save and slot list remain unchanged")
	main.free()
	_finish_other_save_contract()
