extends SceneTree

## Disposable 900×600 rendered scenario; right-clicks and row presses take the normal HUD path.
## Set a fresh /tmp/uf-pantry-menu-* XDG_DATA_HOME; launch with --resolution 900x600.
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const PANTRY_SLOT := "uf_pantry_retrieve_context"
const REASON := "Drop carried items before retrieving more"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless" or root.size != Vector2i(900, 600) \
			or Guard.exact_home("uf-pantry-menu-").is_empty() or Saves.new(PANTRY_SLOT).has_save_file():
		printerr("Use a rendered 900x600 window and a fresh isolated uf-pantry-menu-* profile.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var driver := controller.get_node("ProductionDriver")
	controller.remove_child(driver)
	driver.free()
	controller.add_child(MenuDriver.new())
	root.add_child(controller)


class MenuDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await _verify_pantry_menu()
		var total := (_report["checks"] as Dictionary).size()
		print("[PANTRY_RETRIEVE_MENU] passed=%d/%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func _verify_pantry_menu() -> void:
		TranslationServer.set_locale("zh_CN")
		if not await _prepare_world(PANTRY_SLOT):
			_check("pantry_world", false)
			return
		var pantry := _place_finished(BuildingTypesScript.TYPE_WOOD_FOOD_BIN, STORAGE_ORIGINS)
		_check("pantry_exists", not pantry.is_empty())
		if pantry.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		var berries := ItemTypesScript.ID_FOOD_BERRY
		var stock: Dictionary = colony.call("add_storage", pantry, berries, 2)
		var carried: Dictionary = colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 1)
		_check("pantry_has_stock_and_actor_has_cargo", stock.ok and carried.ok)
		var tile := _origin_tile(pantry)
		_focus(tile)
		await _wait_frames(5)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var point := _world_to_screen(tile)
		await _click_pantry(point, MOUSE_BUTTON_RIGHT)
		var blocked: Array = hud.call("context_menu_actions")
		var notes: Array = hud.call("context_menu_notes")
		_check("pantry_right_click_opens_visible_menu", hud.call("context_menu_open")
			and (hud.call("context_menu_rect") as Rect2).size.x > 0.0)
		_check("pantry_full_hands_do_not_offer_impossible_retrieval",
			not blocked.any(func(row: Dictionary) -> bool: return row.id == "retrieve")
			and REASON in notes and str(hud.call("visible_text")).contains("请先放下携带的物品再取货"),
			str(blocked) + " " + str(notes))
		var refusal: Dictionary = _controller.call("command_retrieve_from_storage", pantry)
		_check("pantry_command_keeps_stock_when_actor_already_carries", not refusal.ok
			and colony.call("storage_total", pantry, berries) == 2, str(refusal))
		hud.call("close_context_menu")
		_controller.call("select_colonist", 1)
		await _click_pantry(point, MOUSE_BUTTON_RIGHT)
		var rows: Array = hud.call("context_menu_actions")
		var retrieve := rows.find_custom(func(row: Dictionary) -> bool: return row.id == "retrieve")
		_check("pantry_empty_hands_can_retrieve_from_same_building", retrieve >= 0)
		if retrieve < 0:
			return
		await _click_pantry((hud.call("context_menu_row_rect", retrieve) as Rect2).get_center(), MOUSE_BUTTON_LEFT)
		var took_one := await _wait_until(func() -> bool:
			return int(colony.call("storage_total", pantry, berries)) == 1, 1200)
		_check("pantry_real_click_removes_one_and_preserves_total", took_one
			and int(_totals(berries).total) == 2 and int(colony.call("carried_count", CARRIER)) == 1)

	func _click_pantry(point: Vector2, button: MouseButton) -> void:
		var root_window := get_tree().root
		var motion := InputEventMouseMotion.new()
		motion.position = point
		motion.global_position = point
		root_window.push_input(motion, true)
		await get_tree().process_frame
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = point
			event.global_position = point
			event.button_index = button
			event.pressed = pressed
			root_window.push_input(event, true)
			await get_tree().process_frame
