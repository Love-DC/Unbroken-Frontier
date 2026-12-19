extends SceneTree

## Godot 4.7.2 rendered 900×600, disposable /tmp/uf-industrial-operator-* XDG profile.
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const SLOT := "uf_industrial_operator"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if not _exact_window() or Saves.new(SLOT).has_save_file():
		printerr("Use a rendered 900x600 window and a fresh isolated uf-industrial-operator-* profile.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var driver := controller.get_node("ProductionDriver")
	controller.remove_child(driver)
	driver.free()
	controller.add_child(OperatorDriver.new())
	root.add_child(controller)


func _exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-industrial-operator-") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-industrial-operator-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


class OperatorDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await _verify_operator()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_INDUSTRIAL_OPERATOR passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if total == 5 and _all_checks_ok() else 1)

	func _verify_operator() -> void:
		if not await _prepare_world(SLOT):
			return
		_controller.call("debug_credit_research", "deep_drilling", 3.0)
		_controller.call("debug_credit_research", "ground_penetrating_scanner", 4.0)
		var scanner := _place_finished("underground_scanner", WORKSHOP_ORIGINS)
		var bench := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
		var depot := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		if scanner.is_empty() or bench.is_empty() or depot.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		var hud := _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var actor_a := _colonist_id(0)
		var actor_b := _colonist_id(1)
		var scanner_tile := _origin_tile(scanner)
		_controller.call("set_simulation_paused", true)
		_controller.call("select_colonist", 0)
		await _open(scanner_tile)
		var row := _row(hud, "industrial_operate")
		if row < 0:
			return
		await _click_at((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		var assigned := str(_controller.call("_industrial_manual_operator", scanner)) == actor_a
		_check("operator_assigned_with_actual_menu", assigned)
		if not assigned:
			return
		var resource: Dictionary = colony.call("add_storage", depot, ItemTypesScript.ID_WOOD_LOG, 1)
		var order: Dictionary = _controller.call("command_set_production", bench, true, 1)
		if not resource.get("ok", false) or not order.get("ok", false):
			return
		_controller.call("debug_split_profiles")
		_set_priority(actor_b, WorkSettingsScript.JOB_PRODUCTION, 1)
		_controller.call("set_simulation_paused", false)
		var assignments_before := await _wait_until(func() -> bool:
			return (_controller.get("_auto_assignments") as Dictionary).has(actor_b), 220)
		_controller.call("set_simulation_paused", true)
		if not assignments_before:
			return
		var assignment: Dictionary = _controller.get("_auto_assignments").get(actor_b, {}).duplicate(true)
		var powered_before := bool(_controller.call("_industrial_powered", scanner))
		var deposits_before := int(colony.call("deposit_count"))
		var disabled_before := bool((colony.call("get_building", scanner) as Dictionary).get("power_disabled", false))
		_controller.call("select_colonist", 1)
		await _open(scanner_tile)
		_check("other_resident_cannot_take_or_cancel_occupied_device",
			_row(hud, "industrial_operate") < 0 and _row(hud, "industrial_cancel_operation") < 0)
		await _press_key(KEY_ESCAPE)
		var disputed: Dictionary = _controller.call("command_selected_industrial", scanner)
		_check("refused_command_keeps_existing_real_automatic_work",
			not disputed.get("ok", false) and disputed.get("error", "") == "Device already has an operator"
			and (_controller.get("_auto_assignments") as Dictionary).get(actor_b, {}) == assignment)
		_controller.call("select_colonist", 0)
		await _open(scanner_tile)
		row = _row(hud, "industrial_cancel_operation")
		if row < 0:
			return
		await _click_at((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		var operator_a: Node = _controller.call("_colonist_by_id", actor_a)
		_check("real_menu_releases_only_device_operator",
			str(_controller.call("_industrial_manual_operator", scanner)).is_empty()
			and not bool(operator_a.get("has_work_target")) and not bool(operator_a.get("has_move_target"))
			and (_controller.get("_auto_assignments") as Dictionary).get(actor_b, {}) == assignment)
		_controller.call("select_colonist", 1)
		await _open(scanner_tile)
		_check("device_reopens_and_power_and_deposits_unchanged", _row(hud, "industrial_operate") >= 0
			and powered_before == bool(_controller.call("_industrial_powered", scanner))
			and deposits_before == int(colony.call("deposit_count"))
			and disabled_before == bool((colony.call("get_building", scanner) as Dictionary).get("power_disabled", false)))

	func _open(tile: Vector2i) -> void:
		_focus(tile)
		await _wait_frames(5)
		await _click_world_tile(tile, MOUSE_BUTTON_RIGHT)

	func _row(hud: Node, action: String) -> int:
		var actions: Array = hud.call("context_menu_actions")
		for i in actions.size():
			if str(actions[i].get("id", "")) == action:
				return i
		return -1
