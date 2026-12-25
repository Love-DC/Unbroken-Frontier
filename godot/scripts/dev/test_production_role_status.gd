extends SceneTree

## Run under a fresh /tmp/uf-workshop-status-* XDG_DATA_HOME.
## godot --headless --fixed-fps 30 --path godot --script res://scripts/dev/test_production_role_status.gd
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const ROLE_STATUS_SLOT := "uf_production_role_status"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if Guard.exact_home("uf-workshop-status-").is_empty() or Saves.new(ROLE_STATUS_SLOT).has_save_file():
		printerr("Use a fresh isolated uf-workshop-status-* test profile.")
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
		await _verify_workshop_status()
		var total := (_report["checks"] as Dictionary).size()
		print("[WORKSHOP_ROLE_STATUS] passed=%d/%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func _verify_workshop_status() -> void:
		if not await _prepare_world(ROLE_STATUS_SLOT):
			_check("status_world", false)
			return
		_controller.call("debug_split_profiles")
		var bench := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
		var depot := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		var ready := not bench.is_empty() and not depot.is_empty()
		_check("status_workshop_and_storage", ready)
		if not ready:
			return
		var colony: Object = _controller.call("colony_object")
		var item := ItemTypesScript.ID_WOOD_LOG
		var held: Dictionary = colony.call("add_cargo", CARRIER, item, 1)
		var ordered: Dictionary = _controller.call("command_set_production", bench, true, 1)
		_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
		_check("status_no_usable_input_for_the_enabled_worker", held.ok and ordered.ok
			and (_controller.call("_production_candidates", [CARRIER, SECOND]) as Array).is_empty())
		var row: Dictionary = (_controller.call("production_report", bench) as Array)[0]
		var visible: String = Text.production_state_text(row)
		_check("status_explains_missing_usable_input_instead_of_missing_worker",
			row.status == "waiting for input" and visible.contains(Text.waiting_input_text(row)), visible)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		row = (_controller.call("production_report", bench) as Array)[0]
		var offers: Array = _controller.call("_production_candidates", [CARRIER, SECOND])
		_check("status_eligible_cargo_still_supports_the_order", row.status == "waiting for worker"
			and offers.size() == 1 and offers[0].get("carrier") == CARRIER)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
		var stock: Dictionary = colony.call("add_storage", depot, item, 1)
		row = (_controller.call("production_report", bench) as Array)[0]
		_check("status_replenished_storage_removes_input_warning", stock.ok
			and row.status == "waiting for worker" and row.input_stored == 1)
		var produced := await _wait_until(func() -> bool: return int(_plank_total()) == 1, 1300)
		_check("status_enabled_worker_produces_once_without_using_off_duty_cargo", produced
			and int(colony.call("carried_count", CARRIER)) == 1
			and colony.call("production_remaining", bench) == 0)
