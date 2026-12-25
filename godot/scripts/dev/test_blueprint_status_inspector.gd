extends SceneTree

## Godot 4.7.2 rendered 900×600, disposable /tmp/uf-blueprint-status-* XDG profile.
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const SLOT := "uf_blueprint_status"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless" or root.size != Vector2i(900, 600) \
			or Guard.exact_home("uf-blueprint-status-").is_empty() or Saves.new(SLOT).has_save_file():
		printerr("Use a rendered 900x600 window and a fresh isolated uf-blueprint-status-* profile.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var driver := controller.get_node("ProductionDriver")
	controller.remove_child(driver)
	driver.free()
	controller.add_child(StatusDriver.new())
	root.add_child(controller)


class StatusDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await _verify_context()
		print("[BLUEPRINT_STATUS] passed=%d/%d" % [_passed_count(), (_report["checks"] as Dictionary).size()])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func _verify_context() -> void:
		TranslationServer.set_locale("zh_CN")
		if not await _prepare_world(SLOT):
			_check("world_started", false)
			return
		var site := _place_blueprint(BuildingTypesScript.TYPE_IRON_SMELTER)
		_check("iron_smelter_blueprint_exists", bool(site.get("ok", false)))
		if not bool(site.get("ok", false)):
			return
		var id := str(site.id)
		var tile := Vector2i(int(site.x), int(site.y))
		var hud := _controller.get_node("HUD")
		hud.call("dismiss_guide")
		_controller.call("set_simulation_paused", true)
		_focus(tile)
		await _wait_frames(5)
		await _click_world_tile(tile)
		await _wait_frames(3)
		var target: Dictionary = _controller.call("inspect_target")
		_check("actual_mouse_selects_unfinished_smelter", target.get("id", "") == id and target.get("state", "") == "blueprint")
		_check("authoritative_site_is_waiting_for_materials",
			str(_controller.call("building_construction_status", id)) == "waiting for materials")
		var displayed: String = hud.call("inspect_text")
		_check("inspector_agrees_with_authoritative_site_status", displayed.contains("等待材料") and not displayed.contains("施工中"), displayed)
		_check("real_required_iron_remains_visible", displayed.contains("0/4") and displayed.contains("铁矿"), displayed)
