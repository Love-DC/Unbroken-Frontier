extends SceneTree
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const Exploration := preload("res://scripts/world/exploration_state.gd")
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
	if DisplayServer.get_name() != "X11" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or Guard.exact_home("uf-guide-enter.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		push_error("Use an X11 900x600 window with blank XDG_DATA_HOME=/tmp/uf-guide-enter.XXXXXXXX")
		quit(2)
		return
	TranslationServer.set_locale("en")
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
	var founder: Node2D = current_scene.get_node("Colonists").get_child(0)
	_check(hud.call("guide_visible") and hud.call("guide_step_index") == 0, "guide starts at select")
	# The old centered panel can consume a click. Use the player's W pan
	# to expose the founder without dismissing the actual guide.
	var pan := InputEventKey.new()
	pan.keycode = KEY_W
	pan.physical_keycode = KEY_W
	pan.pressed = true
	Input.parse_input_event(pan)
	var home := Time.get_ticks_msec()
	while Time.get_ticks_msec()-home < 3500:
		var now := root.get_canvas_transform() * founder.global_position
		if now.y > panel.get_global_rect().end.y + 45.0:
			break
		await process_frame
	pan = pan.duplicate() as InputEventKey
	pan.pressed = false
	Input.parse_input_event(pan)
	await _frames(3)
	var point := root.get_canvas_transform() * founder.global_position
	print("ENTER_FOUNDER ", point, " guide=", panel.get_global_rect())
	await _mouse(point)
	if not _check(hud.call("guide_step_index") == 1, "select actual founder outside guide"):
		quit(2)
		return
	var fog: Object = current_scene.get("fog")
	var clear_points: Array[Vector2] = []
	for key in fog.state.visible_keys():
		var tile := Exploration.tile_from_key(str(key))
		var point_on_screen := root.get_canvas_transform() * Exploration.tile_center_world(tile)
		var hit: Dictionary = current_scene.call("world_hit_at_screen", point_on_screen)
		if Rect2(Vector2(432, 452), Vector2(423, 116)).has_point(point_on_screen) and not panel.get_global_rect().has_point(point_on_screen) and str(hit.get("kind")) == "tile" and bool(hit.get("walkable", false)) and current_scene.call("is_tile_walkable", tile) and not current_scene.call("is_mineable_ore", tile) and not current_scene.call("has_ground_items", tile) and tile != founder.call("world_tile"):
			clear_points.append(point_on_screen)
	if not _check(not clear_points.is_empty(), "natural open move tile outside guide"):
		quit(2)
		return
	for open_point in clear_points.slice(0, 14):
		await _mouse(open_point, MOUSE_BUTTON_RIGHT)
		print("ENTER_MOVE ", open_point, " step=", hud.call("guide_step_index"), " hover=", root.gui_get_hovered_control())
		if hud.call("guide_step_index") == 2:
			break
		if hud.call("context_menu_open"):
			await _key(KEY_ESCAPE)

	if not _check(hud.call("guide_step_index") == 2, "right-click move reaches ore step"):
		quit(2)
		return
	await _key(KEY_N)
	await _key(KEY_3)
	if not _check(hud.call("guide_visible") and hud.call("guide_step_index") == 4, "real guide actions reach blueprint step"):
		quit(2)
		return
	await _key(KEY_B)
	var status: Dictionary = current_scene.call("architect_status")
	_check(status.get("state") == "menu", "B opens actual Architect inside guide")
	await _settle_footer()
	var label := (panel.get_node("Body") as Label)
	var build := panel.find_child("GuideBuildButton", true, false) as Button
	var start := panel.find_child("GuideStartButton", true, false) as Button
	if start != null:
		start.grab_focus()
	_check(not label.text.contains("Enter: close") and not label.text.contains("Esc: close")
		and build != null and build.is_visible_in_tree() and start != null and start.has_focus(),
		"shown footer leaves Enter for Architect and the guide build button remains visible")
	await _key(KEY_ENTER)
	status = current_scene.call("architect_status")
	print("ENTER_AFTER state=", status.get("state"), " guide=", hud.call("guide_visible"), " step=", hud.call("guide_step_index"))
	_check(status.get("state") == "placing" and hud.call("guide_visible") and hud.call("guide_step_index") == 4,
		"Enter chooses Architect row without dismissing guide")
	await _key(KEY_ESCAPE)
	_check(current_scene.call("architect_status").get("state") == "menu" and hud.call("guide_visible"),
		"Escape backs from placing to Architect menu, not guide")
	await _key(KEY_KP_ENTER)
	_check(current_scene.call("architect_status").get("state") == "placing" and hud.call("guide_visible"),
		"keypad Enter also chooses actual row while guide stays open")
	await _key(KEY_ESCAPE)
	await _key(KEY_ESCAPE)
	await _settle_footer()
	_check(not current_scene.call("architect_status").get("active") and hud.call("guide_visible") and label.text.contains("Enter: close"),
		"closing Architect restores the original visible guide hint")
	await _key(KEY_ENTER)
	_check(not hud.call("guide_visible") and not paused, "Enter outside Architect still dismisses guide")
	print("GUIDE_ENTER failures=", _failures)
	quit(0 if _failures.is_empty() else 1)

func _settle_footer() -> void:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 450:
		await process_frame
