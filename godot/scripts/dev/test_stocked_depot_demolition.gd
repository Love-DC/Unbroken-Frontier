extends SceneTree

## Opt-in rendered regression. Use a disposable uf-prod-split-* XDG profile:
## godot --path godot --script res://scripts/dev/test_stocked_depot_demolition.gd
const Scene := preload("res://scenes/dev/production_test.tscn")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var isolated := OS.get_environment("XDG_DATA_HOME").simplify_path().trim_suffix("/")
	var profile := ProjectSettings.globalize_path("user://").simplify_path().trim_suffix("/")
	if DisplayServer.get_name() == "headless" or not isolated.is_absolute_path() \
			or not isolated.get_file().begins_with("uf-prod-split-") or not profile.begins_with(isolated + "/"):
		printerr("Use a rendered window and a dedicated uf-prod-split-* profile.")
		quit(2)
		return
	var scene := Scene.instantiate()
	var stock_driver := scene.get_node("ProductionDriver")
	scene.remove_child(stock_driver)
	stock_driver.free()
	scene.add_child(Driver.new())
	root.add_child(scene)


class Driver extends "res://scripts/dev/production_driver.gd":
	const MESSAGE := "Empty this storage before demolishing it"

	func _dispatch() -> void:
		DisplayServer.window_set_size(Vector2i(1280, 720))
		await _verify()
		await _wait_frames(60)
		var total := (_report.checks as Dictionary).size()
		print("[DEMOLITION_FEEDBACK] passed=%d/%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() else 1)


	func _verify() -> void:
		var ok := await _prepare_world("uf_stocked_demolition_feedback")
		_check("world_started", ok)
		if not ok:
			return
		var hud: Object = _controller.get_node_or_null("HUD")
		if hud.call("guide_visible"):
			hud.call("dismiss_guide")
		var depot := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var empty := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var colony: Object = _controller.call("colony_object")
		var ore := ItemTypesScript.ID_IRON_ORE
		var facilities: bool = depot != "" and empty != "" and colony.call("add_storage", depot, ore, 1).ok
		_check("two_depots_one_stocked", facilities)
		if not facilities:
			return
		_controller.call("set_simulation_paused", true)
		TranslationServer.set_locale("en")
		await _check_stocked_demolition_menu(hud, depot, MESSAGE)
		TranslationServer.set_locale("zh_CN")
		await _check_stocked_demolition_menu(hud, depot, "请先取空该仓库，再拆除。")
		TranslationServer.set_locale("en")
		var hovered := _origin_tile(depot)
		await _hover(hovered)
		_controller.call("show_toast", "old toast")
		await _shortcut(KEY_X)
		_check("default_shortcut_stocked_denial", _controller.call("toast_text") == MESSAGE,
			str(_controller.call("toast_text")))
		TranslationServer.set_locale("zh_CN")
		var remapped := InputEventKey.new()
		remapped.physical_keycode = KEY_A
		InputMap.action_erase_events("demolish_building")
		InputMap.action_add_event("demolish_building", remapped)
		await _shortcut(KEY_A)
		_check("remapped_shortcut_localized_stocked_denial",
			_controller.call("toast_text") == "请先取空该仓库，再拆除。",
			str(_controller.call("toast_text")))
		_check("stocked_depot_and_its_ore_remain", colony.call("storage_total", depot, ore) == 1)
		var hover_empty := _origin_tile(empty)
		await _hover(hover_empty)
		hud.call("toggle_world_map")
		await _wait_frames(3)
		await _shortcut(KEY_A)
		_check("map_keeps_demolition_blocked", hud.call("world_map_open") and colony.call("is_storage_building", empty))
		hud.call("close_world_map")
		TranslationServer.set_locale("en")
		await _hover(hover_empty)
		await _shortcut(KEY_A)
		_check("empty_depot_demolished", not colony.call("is_storage_building", empty))
		await _hover(hover_empty)
		_controller.call("show_toast", "old toast")
		await _shortcut(KEY_A)
		_check("empty_tile_retains_existing_denial", _controller.call("toast_text") == "No building under the cursor",
			"%s at %s" % [_controller.call("toast_text"), str(_controller.call("hover_tile"))])


	func _check_stocked_demolition_menu(hud: Object, building: String, message: String) -> void:
		var tile := _origin_tile(building)
		await _hover(tile)
		await _click_world_tile(tile, MOUSE_BUTTON_RIGHT)
		await _wait_frames(3)
		var actions: Array = hud.call("context_menu_actions")
		var hit: Dictionary = _controller.call("world_hit_at_screen", _world_to_screen(tile))
		var payload: Dictionary = _controller.call("context_actions_for_target", hit)
		_check("mouse_menu_stocked_hint_" + TranslationServer.get_locale(),
			bool(hud.call("context_menu_open")) and str(hit.get("id", "")) == building
			and not actions.any(func(action): return str(action.get("id", "")) == "demolish")
			and message in (payload.get("notes", []) as Array))
		await _shortcut(KEY_ESCAPE)


	func _hover(tile: Vector2i) -> void:
		await _focus(tile)
		await _wait_frames(2)
		var point := _world_to_screen(tile)
		var motion := InputEventMouseMotion.new()
		motion.position = point
		motion.global_position = point
		get_viewport().push_input(motion, true)
		await _wait_frames(2)



	func _shortcut(key: Key) -> void:
		for pressed in [true, false]:
			var event := InputEventKey.new()
			event.keycode = key
			event.physical_keycode = key
			event.pressed = pressed
			get_viewport().push_input(event, true)
			await _wait_frames(2)
