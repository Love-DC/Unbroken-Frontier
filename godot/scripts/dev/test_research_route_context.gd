extends SceneTree

## Godot 4.7.2 rendered 900×600, disposable /tmp/uf-research-route-* XDG profile.
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const SLOT := "uf_research_route_context"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless" or root.size != Vector2i(900, 600) \
			or Guard.exact_home("uf-research-route-").is_empty() or Saves.new(SLOT).has_save_file():
		printerr("Use a rendered 900x600 window and a fresh isolated uf-research-route-* profile.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var driver := controller.get_node("ProductionDriver")
	controller.remove_child(driver)
	driver.free()
	controller.add_child(RouteDriver.new())
	root.add_child(controller)


class RouteDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await _verify_context()
		print("[RESEARCH_ROUTE_CONTEXT] passed=%d/%d" % [_passed_count(), (_report["checks"] as Dictionary).size()])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func _verify_context() -> void:
		TranslationServer.set_locale("zh_CN")
		if not await _prepare_world(SLOT):
			_check("world_started", false)
			return
		var bench := _place_finished(BuildingTypesScript.TYPE_RESEARCH_BENCH, WORKSHOP_ORIGINS)
		_check("finished_bench_exists", not bench.is_empty())
		if bench.is_empty():
			return
		var hud := _controller.get_node("HUD")
		hud.call("dismiss_guide")
		_controller.call("set_simulation_paused", true)
		var record: Dictionary = _controller.call("building_record", bench)
		var origin := Vector2i(int(record.x), int(record.y))
		var colony: Object = _controller.call("colony_object")
		var interact: Vector2i = colony.call("building_interact_tile", bench)
		var techs: Array = _controller.call("research_available")
		_check("valid_research_remains_available", not techs.is_empty())
		if techs.is_empty():
			return
		var tech := str(techs[0])
		var key := "research:" + tech
		var ring := _site_tiles(interact)
		_block_site(ring)
		_focus(origin)
		await _wait_frames(5)
		await _click_world_tile(origin, MOUSE_BUTTON_RIGHT)
		_check("actual_research_context_open", bool(hud.call("context_menu_open")))
		_check("blocked_bench_does_not_offer_research", _research_row(hud) == -1)
		var visible: String = hud.call("visible_text")
		_check("blocked_bench_explains_no_route_in_chinese", visible.contains("没有通往该目标的路线"), visible)
		_check("offering_menu_did_not_claim_research", str(_controller.call("debug_claim_owner", key)).is_empty())
		await _press_key(KEY_ESCAPE)
		_unblock_site(ring)
		await _click_world_tile(origin, MOUSE_BUTTON_RIGHT)
		var row := _research_row(hud)
		_check("reopened_route_offers_named_research", row >= 0 and str(hud.call("visible_text")).contains("深层钻探"))
		if row < 0:
			return
		await _click_at((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		_check("actual_row_click_reserves_technology", str(_controller.call("debug_claim_owner", key)) == _colonist_id(0))
		_controller.call("set_simulation_paused", false)
		_check("reopened_route_allows_actual_bench_work", await _wait_until(func() -> bool:
			return tech in (_controller.call("research_unlocked") as Array), 360))

	func _research_row(hud: Node) -> int:
		var actions: Array = hud.call("context_menu_actions")
		for i in actions.size():
			if str(actions[i].get("id", "")) == "research":
				return i
		return -1
