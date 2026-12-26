extends SceneTree
## Rendered normal-menu Escape regression, isolated data directory required.
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var _failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failures.append(label)
		push_error(label)
	else:
		print("PASS: ", label)
	return ok

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _menu() -> bool:
	if not _check(change_scene_to_file(MENU) == OK, "real main menu scene loads"):
		return false
	await _frames(5)
	return _check(is_instance_valid(current_scene) and current_scene.find_child("ModsButton", true, false) != null, "MOD manager gate enabled")

func _click(id: String) -> bool:
	var item := current_scene.find_child(id, true, false) as BaseButton
	if not _check(is_instance_valid(item) and item.is_visible_in_tree(), "visible button: " + id):
		return false
	var pos := item.get_global_rect().get_center()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = pos
	ev.global_position = pos
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(1)
	ev = ev.duplicate() as InputEventMouseButton
	ev.pressed = false
	Input.parse_input_event(ev)
	await _frames(3)
	return true

func _key(code: Key, shift := false) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.shift_pressed = shift
		e.pressed = pressed
		Input.parse_input_event(e)
		await _frames(3)

func _run() -> void:
	var profile := OS.get_environment("XDG_DATA_HOME").simplify_path()
	var user_root := ProjectSettings.globalize_path("user://").simplify_path()
	if DisplayServer.get_name() == "headless" or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-harvest-escape-") or not user_root.begins_with(profile + "/"):
		push_error("Set XDG_DATA_HOME to a new uf-harvest-escape-* directory and use a real window.")
		quit(2)
		return
	if DirAccess.dir_exists_absolute(user_root.path_join("saves")):
		push_error("Refusing test in existing saves.")
		quit(2)
		return
	if not await _menu() or not await _click("ColoniesButton") or not await _click("CreateColony"):
		quit(2)
		return
	for i in range(480):
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
			break
		await process_frame
	if not _check(is_instance_valid(current_scene) and current_scene.has_method("session_slot"), "normal new colony"):
		quit(2)
		return
	var hud := current_scene.get_node("HUD")
	if hud.call("guide_visible"):
		await _key(KEY_ESCAPE)
	var overlay: Object = current_scene.get("_berry_overlay")
	var settings: Object = current_scene.get("work_settings")
	var berry_before: Dictionary = settings.berry_marks.duplicate()
	var farm_before: Dictionary = settings.farm_marks.duplicate()
	for farm in [false, true]:
		for erase in [false, true]:
			await _key(KEY_P)
			await _key(KEY_H if farm else KEY_G, erase)
			_check(overlay.active and overlay.erase == erase and overlay.farming == farm, "correct pending standing-order mode %s/%s" % [farm, erase])
			await _key(KEY_ESCAPE)
			_check(not overlay.active and not paused and berry_before == settings.berry_marks and farm_before == settings.farm_marks,
				"Escape cancels only tool %s/%s" % [farm, erase])
			if paused:
				await _key(KEY_ESCAPE)
	await _key(KEY_ESCAPE)
	_check(paused and not overlay.active, "Escape outside a tool still opens pause")
	for _i in range(5):
		await process_frame
	_check(paused and berry_before == settings.berry_marks, "already paused mode remains stable")
	await _key(KEY_ESCAPE)
	_check(not paused, "Escape in pause menu still resumes")
	print("HARVEST_ESCAPE failures=", _failures)
	quit(0 if _failures.is_empty() else 1)
