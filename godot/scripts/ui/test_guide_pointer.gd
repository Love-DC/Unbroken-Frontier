extends SceneTree
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var _failures: Array[String] = []
func _initialize() -> void: _run.call_deferred()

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

func _mouse(point: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	Input.parse_input_event(motion)
	await _frames(2)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = button
		e.pressed = pressed
		Input.parse_input_event(e)
		await _frames(2)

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
	if DisplayServer.get_name() == "headless" or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-guide-pointer-") or not user_root.begins_with(profile + "/") or DirAccess.dir_exists_absolute(user_root.path_join("saves")):
		push_error("Use a real window with blank XDG_DATA_HOME=.../uf-guide-pointer-*")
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
	var panel := hud.find_child("FirstEntryGuide", true, false) as Control
	var actor: Node2D = current_scene.get_node("Colonists").get_child(0)
	_check(hud.call("guide_visible") and hud.call("guide_step_index") == 0, "guide starts with select action")
	var spot: Vector2 = root.get_canvas_transform() * actor.global_position
	_check(panel.get_global_rect().has_point(spot), "visible founder is behind guide backdrop")
	await _mouse(spot)
	_check(hud.call("guide_step_index") == 1, "actual founder click advances under backdrop")
	var remembered: int = hud.call("guide_step_index")
	await _key(KEY_F1)
	_check(hud.call("help_visible") and not hud.call("guide_visible"), "F1 opens help from guide")
	await _key(KEY_ENTER)
	_check(hud.call("guide_visible") and hud.call("guide_step_index") == remembered, "Enter returns from help to same guide step")
	await _key(KEY_ESCAPE)
	_check(not hud.call("guide_visible") and not paused, "Escape closes guide without pausing")
	print("GUIDE_POINTER failures=", _failures)
	quit(0 if _failures.is_empty() else 1)
