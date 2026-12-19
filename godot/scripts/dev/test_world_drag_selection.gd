extends SceneTree

## Rendered mouse regression; run at 900×600 with a new uf-box-select-* profile.
## --path godot --resolution 900x600 --script res://scripts/dev/test_world_drag_selection.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if DisplayServer.get_name() == "headless" or not home.is_absolute_path() or home != home.simplify_path() \
			or not home.get_file().begins_with("uf-box-select-") \
			or (app.to_lower() != expected.to_lower() if win else app != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	fixture.add_child(Probe.new())
	root.add_child(fixture)

class Probe extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_WORLD_DRAG_SELECTION passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 18 else 1)

	func ids() -> Array:
		if _controller.has_method("selected_colonist_ids"):
			return _controller.call("selected_colonist_ids")
		var primary: String = _controller.call("selected_colonist_id")
		return [primary] if not primary.is_empty() else []

	func button(point: Vector2, pressed: bool, shift: bool = false, mouse := MOUSE_BUTTON_LEFT, twice := false) -> void:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = mouse
		e.pressed = pressed
		e.shift_pressed = shift
		e.double_click = twice
		if pressed:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT if mouse == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(e, true)

	func motion(point: Vector2) -> void:
		var e := InputEventMouseMotion.new()
		e.position = point
		e.global_position = point
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input(e, true)

	func click(point: Vector2, shift: bool = false) -> void:
		button(point, true, shift)
		button(point, false, shift)
		await _wait_frames(3)

	func drag(start: Vector2, end: Vector2, shift: bool = false) -> void:
		button(start, true, shift)
		motion(end)
		await _wait_frames(2)
		button(end, false, shift)
		await _wait_frames(3)

	func box() -> Panel:
		return _controller.get_node_or_null("WorldSelectionLayer/WorldSelectionBox") as Panel

	func exercise() -> void:
		if not await _prepare_world("world_selection_isolated"):
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		await _wait_frames(4)
		var a_tile := Vector2i(-2, 0)
		var b_tile := Vector2i(2, 0)
		for i in 2:
			_controller.call("debug_move_colonist_keep_work", i,
				ExplorationScript.tile_center_world(a_tile if i == 0 else b_tile))
		_controller.get("fog").call("refresh_visible")
		_focus(Vector2i.ZERO)
		_controller.call("debug_set_camera_zoom", 2.0)
		await _wait_frames(8)
		var canvas := get_viewport().get_canvas_transform()
		var a := canvas * ExplorationScript.tile_center_world(a_tile)
		var b := canvas * ExplorationScript.tile_center_world(b_tile)
		var begin := a - Vector2(16, 12)
		var end := b + Vector2(16, 12)
		var first := _colonist_id(0)
		var second := _colonist_id(1)
		TranslationServer.set_locale("en")
		await click(b)
		_check("ordinary single click keeps primary and inspects the actor",
			ids() == [second] and _controller.call("inspect_target").get("id") == second)
		await click(a, true)
		_check("Shift click adds with stable group order", ids() == [first, second])
		await click(a, true)
		_check("Shift click removes only the named actor", ids() == [second])
		var before_double: Vector2 = _controller.call("camera_position")
		button(b, true, false, MOUSE_BUTTON_LEFT, true)
		button(b, false)
		await _wait_frames(3)
		_check("world double-click selects both living visible actors without moving the camera",
			ids() == [first, second] and _controller.call("selected_colonist_id") == second
			and _controller.call("camera_position") == before_double
			and not _controller.get_node("Colonists").get_child(0).get("has_move_target")
			and not _controller.get_node("Colonists").get_child(1).get("has_move_target"))
		await click(a)
		button(end, true)
		motion(begin)
		await _wait_frames(3)
		_check("backwards world drag renders a pointer-transparent screen rectangle",
			box() != null and box().visible and box().mouse_filter == Control.MOUSE_FILTER_IGNORE
			and box().get_global_rect().has_point(a) and box().get_global_rect().has_point(b))
		button(begin, false)
		await _wait_frames(4)
		_check("drag selects both without changing the retained primary",
			ids() == [first, second] and _controller.call("selected_colonist_id") == first)
		_check("localized English group feedback", str(_controller.call("toast_text")).contains("2 selected"))
		await click((a + b) * 0.5 + Vector2(0, 20))
		_check("ordinary ground click still inspects while preserving the group", ids() == [first, second]
			and _controller.call("inspect_target").get("kind") != "colonist")
		await click(a)
		TranslationServer.set_locale("zh_CN")
		await drag(begin, end, true)
		_check("Shift drag adds and does not toggle previous members",
			ids() == [first, second] and str(_controller.call("toast_text")).contains("已选 2 名"))
		await drag(b - Vector2(15, 12), b + Vector2(16, 12))
		_check("ordinary drag around only one replaces the group", ids() == [second])
		var prior_inspect: Dictionary = _controller.call("inspect_target")
		button(begin, true)
		motion(end)
		motion(begin)
		button(begin, false)
		await _wait_frames(3)
		_check("dragging back to the origin never turns into a click",
			ids() == [second] and _controller.call("inspect_target") == prior_inspect)
		button(begin, true)
		motion(end)
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		get_viewport().push_input(esc, true)
		button(end, false)
		await _wait_frames(3)
		_check("Escape cancels the world gesture without changing primary", ids() == [second]
			and (box() == null or not box().visible) and not get_tree().paused)
		button(begin, true)
		motion(end)
		get_window().focus_exited.emit()
		button(end, false)
		await _wait_frames(3)
		_check("focus loss cancels a live box with no delayed selection", ids() == [second]
			and (box() == null or not box().visible))
		var control: Rect2 = hud.call("time_control_button_rect", "3x")
		await drag(control.get_center(), begin)
		_check("real HUD control starting a gesture cannot draw or select in the world",
			control.has_area() and ids() == [second] and (box() == null or not box().visible))
		await drag(begin, control.get_center())
		_check("a release taken by a real HUD control cancels a world-started drag",
			ids() == [second] and (box() == null or not box().visible))
		var copy := ids()
		copy.clear()
		_check("selection getter returns an independent snapshot", ids() == [second])
		hud.call("toggle_world_map")
		await _wait_frames(3)
		await drag(begin, end)
		_check("open world map keeps its own pointer input", hud.call("world_map_open")
			and ids() == [second] and (box() == null or not box().visible))
		hud.call("close_world_map")
		_controller.call("set_architect_category", "structure")
		var chosen: Dictionary = _controller.call("choose_building", "wood_wall")
		button(begin, true, true)
		motion(end)
		var architect: Object = _controller.get("architect")
		var building_drag_won: bool = chosen.get("ok", false) and architect.call("dragging")
		button(end, true, false, MOUSE_BUTTON_RIGHT)
		button(end, false)
		_check("actual Shift wall placement drag belongs to Architect", building_drag_won
			and ids() == [second] and (box() == null or not box().visible))
