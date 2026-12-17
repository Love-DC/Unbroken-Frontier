extends SceneTree
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const Exploration := preload("res://scripts/world/exploration_state.gd")
var _failures: Array[String] = []
var _passed := 0
var _attempted := 0
func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> bool:
	_attempted += 1
	if not ok:
		_failures.append(label)
		push_error(label)
	else:
		_passed += 1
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
	await _mouse(item.get_global_rect().get_center())
	return true

func _mouse(point: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await _frames(2)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = button
		e.pressed = pressed
		if pressed:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(e, true)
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
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var user_root := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows" \
			or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != requested.to_lower() or not home.get_file().begins_with("uf-guide-enter-") \
			or user_root.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower() \
			or DirAccess.dir_exists_absolute(user_root.path_join("saves")):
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
	var pan_started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - pan_started < 3500:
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
	var initial_rows: Array = status.get("rows", [])
	if not _check(not initial_rows.is_empty(), "Architect offers an initial build row"):
		quit(1)
		return
	var row_name := "Building_" + str(initial_rows[0].get("type_id", ""))
	if not await _click(row_name):
		quit(1)
		return
	status = current_scene.call("architect_status")
	_check(status.get("state") == "placing" and hud.call("guide_visible"), "actual left click selects first Architect row")
	var events: Array[String] = []
	current_scene.player_action.connect(func(event: String): events.append(event))
	await _key(KEY_ESCAPE)
	_check(current_scene.call("architect_status").get("state") == "menu" and not events.has("blueprint"),
		"cancelled preview emits no placement event")
	if not await _click(row_name):
		quit(1)
		return
	status = current_scene.call("architect_status")
	var colony: Object = current_scene.call("colony_object")
	var type_id: String = str(status.get("type_id", ""))
	var initial: int = (current_scene.call("building_ids") as Array).size()
	var placement: Variant = null
	for key in fog.state.visible_keys():
		var tile := Exploration.tile_from_key(str(key))
		var screen := root.get_canvas_transform() * Exploration.tile_center_world(tile)
		if Rect2(Vector2(432, 452), Vector2(423, 116)).has_point(screen) and not panel.get_global_rect().has_point(screen) and bool((colony.call("can_place", type_id, tile) as Dictionary).get("ok", false)):
			placement = screen
			break
	if not _check(placement != null, "actual selected Architect item has natural legal site"):
		quit(1)
		return
	await _mouse(placement)
	await _frames(5)
	_check((current_scene.call("building_ids") as Array).size() == initial + 1,
		"real left click places selected building")
	_check(hud.call("guide_visible") and hud.call("guide_step_index") == 5,
		"actual placement advances build guide, not dismisses it")
	_check(events.count("blueprint") == 1, "actual successful placement emits exactly one blueprint event")
	var before_repeat := events.count("blueprint")
	await _mouse(placement)
	_check(events.count("blueprint") == before_repeat and (current_scene.call("building_ids") as Array).size() == initial + 1,
		"repeated click on occupied site emits no duplicate event")
	# Independent direct API compatibility check, not the player onboarding path above.
	var direct: Variant = null
	for key in fog.state.visible_keys():
		var tile := Exploration.tile_from_key(str(key))
		if bool((colony.call("can_place", type_id, tile) as Dictionary).get("ok", false)):
			direct = tile
			break
	if _check(direct != null, "independent API fixture has another legal site"):
		var before_direct := events.count("blueprint")
		var direct_result: Dictionary = current_scene.call("place_building", type_id, direct)
		_check(bool(direct_result.get("ok", false)) and events.count("blueprint") == before_direct + 1,
			"legacy direct placement still emits exactly one single event")

	print("UF_GUIDE_PLACEMENT passed=%d total=%d" % [_passed, _attempted])
	quit(0 if _failures.is_empty() and _passed == 23 and _attempted == 23 else 1)

func _settle_footer() -> void:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 450:
		await process_frame
