extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-hud-center-view"
const Memory := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0
var total := 0
var space_pause := false

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT)
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false, middle := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if middle else (MOUSE_BUTTON_MASK_LEFT if dragging else 0)
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true


func _refuse(code: String) -> void:
	print("UF_HUD_CENTER denied=", code)
	finish()


func finish() -> void:
	print("UF_HUD_CENTER space=%d passed=%d total=%d" % [int(space_pause), passed, total])
	quit(0 if passed == 8 and total == 8 else 1)


func _gate(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_HUD_CENTER_GATE gate=%d passed=%d" % [total, int(ok)])


func _paused() -> bool:
	return bool(game.call("is_simulation_paused"))


func _camera() -> Vector2:
	return game.call("camera_position")


func _selection() -> Array:
	return game.call("selected_colonist_ids")


func _on_screen(at: Vector2) -> bool:
	return Rect2(305, 150, 455, 260).has_point(at)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-hud-center-view-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		_refuse("profile")
		return
	if change_scene_to_file(MENU) != OK:
		_refuse("menu")
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_refuse("menu")
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_refuse("new_colony")
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_refuse("world")
		return


	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	await frames(82)
	await key(KEY_SPACE)
	space_pause = _paused()
	if not space_pause:
		var pause_rect: Rect2 = hud.call("time_control_button_rect", "pause")
		if not pause_rect.has_area():
			_refuse("pause")
			return
		await click(pause_rect.get_center())
	_gate(_paused())
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		_refuse("actors")
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var group_center := (a.global_position + b.global_position) * 0.5
	game.call("debug_move_camera", group_center)
	await frames(8)
	var first := root.get_canvas_transform() * a.global_position
	var second := root.get_canvas_transform() * b.global_position
	if not _on_screen(first) or not _on_screen(second):
		_refuse("actor_point")
		return
	await click(first)
	await click(second, MOUSE_BUTTON_LEFT, true)
	var expected_group := _selection()
	_gate(expected_group.has(str(a.get("stable_id"))) and expected_group.has(str(b.get("stable_id"))) and expected_group.size() == 2)
	var center := hud.find_child("CenterViewButton", true, false) as Button
	var map_button := hud.find_child("MapButton", true, false) as Button
	var box: Control = game.get("_world_selection_box")
	if center == null or map_button == null or box == null:
		_refuse("button")
		return
	var center_rect := center.get_global_rect()
	var map_rect := map_button.get_global_rect()
	_gate(center.is_visible_in_tree() and not center.disabled and _paused() and root.get_visible_rect().encloses(center_rect)
		and not center_rect.intersects(map_rect) and center.text == tr("Center view"))
	game.call("pan_camera", Vector2(88, 61))
	await frames(5)
	var before := _camera()
	var zoom := float(game.call("camera_zoom"))
	await click(center_rect.get_center())
	_gate(before.distance_to(group_center) > 55.0 and _camera().distance_to(group_center) < 0.5 and _paused()
		and _selection() == expected_group and is_equal_approx(float(game.call("camera_zoom")), zoom)
		and not bool(hud.call("world_map_open")))
	# After using the time/management HUD, Esc still cancels a real map
	# selection gesture, without changing which residents are selected.
	var a0 := Vector2(530, 273)
	var a1 := Vector2(635, 357)
	await motion(a0, a0)
	await button(a0, MOUSE_BUTTON_LEFT, true)
	await motion(a1, a0, true)
	await frames(3)
	var drew := box.visible and bool(game.get("_world_selection_pending"))
	await key(KEY_ESCAPE)
	await button(a1, MOUSE_BUTTON_LEFT, false)
	_gate(drew and not box.visible and not bool(game.get("_world_selection_pending")) and _selection() == expected_group and _paused())
	game.call("pan_camera", Vector2(190, 75))
	await frames(5)
	# Single click inspects independently and intentionally does not clear a
	# group. A normal non-additive rectangle with no residents clears it.
	await motion(a0, a0)
	await button(a0, MOUSE_BUTTON_LEFT, true)
	await motion(a1, a0, true)
	await button(a1, MOUSE_BUTTON_LEFT, false)
	await frames(3)
	_gate(_selection().is_empty() and _paused())
	var mem: Object = game.call("map_memory")
	var start := Memory.tile_center_world(Vector2i.ZERO)
	before = _camera()
	await click(center.get_global_rect().get_center())
	_gate(mem != null and bool(mem.call("is_explored", Vector2i.ZERO)) and before.distance_to(start) > 50.0
		and _camera().distance_to(start) < 0.5 and _selection().is_empty() and _paused() and not bool(hud.call("world_map_open")))
	# Existing F retains its real group/single-selection behavior independently.
	game.call("debug_move_camera", b.global_position)
	await frames(4)
	await click(root.get_canvas_transform() * b.global_position)
	game.call("pan_camera", Vector2(84, 21))
	await key(KEY_F)
	_gate(_selection() == [str(b.get("stable_id"))] and _camera().distance_to(b.global_position) < 0.5 and _paused())
	finish()
