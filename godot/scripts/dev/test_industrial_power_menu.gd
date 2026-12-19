extends SceneTree

## Godot 4.7.2 rendered 900×600, disposable /tmp/uf-industrial-power-menu-* XDG profile.
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const SLOT := "uf_industrial_power_menu"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless" or root.size != Vector2i(900, 600) \
			or Guard.exact_home("uf-industrial-power-menu-").is_empty() or Saves.new(SLOT).has_save_file():
		printerr("Use a rendered 900x600 window and a fresh isolated uf-industrial-power-menu-* profile.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var driver := controller.get_node("ProductionDriver")
	controller.remove_child(driver)
	driver.free()
	controller.add_child(PowerMenuDriver.new())
	root.add_child(controller)


class PowerMenuDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await _verify_context()
		print("[INDUSTRIAL_POWER_MENU] passed=%d/%d" % [_passed_count(), (_report["checks"] as Dictionary).size()])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func _verify_context() -> void:
		TranslationServer.set_locale("zh_CN")
		if not await _prepare_world(SLOT):
			_check("world_started", false)
			return
		_controller.call("debug_credit_research", "deep_drilling", 3.0)
		_controller.call("debug_credit_research", "ground_penetrating_scanner", 4.0)
		var scanner := _place_finished("underground_scanner", WORKSHOP_ORIGINS)
		_check("completed_scanner_available", not scanner.is_empty())
		if scanner.is_empty():
			return
		var hud := _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var origin := _origin_tile(scanner)
		_controller.call("set_simulation_paused", true)
		await _open(origin)
		_check("disconnected_device_remains_orderable", _operate_row(hud) >= 0)
		_check("unconnected_menu_explains_power", _notes_text(hud).contains("电网未连接"), _notes_text(hud))
		await _press_key(KEY_ESCAPE)
		var gen := _place_next_to("basic_generator", origin)
		_check("natural_topology_powers_scanner", not gen.is_empty() and bool(_controller.call("_industrial_powered", scanner)))
		if gen.is_empty():
			return
		await _open(origin)
		var row := _operate_row(hud)
		_check("powered_menu_has_no_power_error", row >= 0 and not _notes_text(hud).contains("电网未连接") and not _notes_text(hud).contains("供电不足"), _notes_text(hud))
		if row < 0:
			return
		await _click_at((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		_controller.call("set_simulation_paused", false)
		var colony: Object = _controller.call("colony_object")
		_check("actual_powered_menu_operation_finds_ore", await _wait_until(func() -> bool:
			return int(colony.call("deposit_count")) > 0, 450))
		_controller.call("set_simulation_paused", true)
		var drill := _place_next_to("deep_driller", origin)
		if drill.is_empty():
			drill = _place_next_to("deep_driller", _origin_tile(gen))
		_check("same_grid_drill_overloads_generator", not drill.is_empty() and not bool(_controller.call("_industrial_powered", scanner)) and not bool(_controller.call("_industrial_powered", drill)))
		if drill.is_empty():
			return
		_focus(origin)
		await _wait_frames(4)
		await _click_world_tile(origin)
		await _wait_frames(3)
		var inspect: String = hud.call("inspect_text")
		_check("scanner_inspection_reports_grid_load_14_not_device_6", inspect.contains("供电不足（负载 14 / 供给 12）"), inspect)
		await _open(origin)
		_check("scanner_context_reports_grid_load_14_not_device_6", _notes_text(hud).contains("供电不足（负载 14 / 供给 12）"), _notes_text(hud))
		await _press_key(KEY_ESCAPE)
		await _open(_origin_tile(drill))
		_check("drill_context_reports_same_grid_shortage", _notes_text(hud).contains("供电不足（负载 14 / 供给 12）"), _notes_text(hud))
		await _press_key(KEY_ESCAPE)
		_check("removing_second_device_restores_power", bool(_controller.call("demolish_building",drill)) and bool(_controller.call("_industrial_powered", scanner)))
		await _open(origin)
		_check("restored_menu_does_not_show_stale_shortage", _operate_row(hud) >= 0 and not _notes_text(hud).contains("供电不足"), _notes_text(hud))

	func _open(origin: Vector2i) -> void:
		_focus(origin)
		await _wait_frames(5)
		await _click_world_tile(origin, MOUSE_BUTTON_RIGHT)

	func _place_next_to(type: String, origin: Vector2i) -> String:
		var cells: Array[Vector2i] = []
		for delta in [Vector2i(2,0),Vector2i(-2,0),Vector2i(0,2),Vector2i(0,-2),Vector2i(2,1),Vector2i(2,-1),Vector2i(-2,1),Vector2i(-2,-1)]:
			cells.append(origin + delta)
		return _place_finished(type,cells)

	func _operate_row(hud: Node) -> int:
		var actions: Array = hud.call("context_menu_actions")
		for i in actions.size():
			if str(actions[i].get("id", "")) == "industrial_operate":
				return i
		return -1

	func _notes_text(hud: Node) -> String:
		var lines: Array[String] = []
		for control in hud.get("_context_rows").get_children():
			if control is Label and control.is_visible_in_tree():
				lines.append(control.text)
		return "\n".join(lines)
