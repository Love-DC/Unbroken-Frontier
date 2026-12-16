extends SceneTree

## Opt-in regression for split workshop stock. Deliberately red before the fix.
## Never run this probe in a real profile. Example (Linux):
##   export XDG_DATA_HOME="$(mktemp -d /tmp/uf-prod-split-XXXXXX)"
##   export UF_PROD_SPLIT_PROFILE="$XDG_DATA_HOME/godot/app_userdata/Unbroken Frontier"
##   godot --headless --fixed-fps 30 --path godot --script res://scripts/dev/test_production_split_stock.gd
const ProductionScene := preload("res://scenes/dev/production_test.tscn")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var project := ProjectSettings.globalize_path("res://").replace("\\", "/").simplify_path().trim_suffix("/")
	var wanted := OS.get_environment("UF_PROD_SPLIT_PROFILE").replace("\\", "/").simplify_path().trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path().trim_suffix("/")
	var isolated_base := OS.get_environment("XDG_DATA_HOME").simplify_path().trim_suffix("/")
	if wanted.is_empty() or wanted != actual or not isolated_base.is_absolute_path() \
			or not isolated_base.get_file().begins_with("uf-prod-split-") \
			or not actual.begins_with(isolated_base + "/") or actual.begins_with(project + "/"):
		printerr("[SPLIT_STOCK] Refusing to run without a dedicated uf-prod-split-* profile.")
		quit(2)
		return
	var controller := ProductionScene.instantiate()
	var default_driver := controller.get_node("ProductionDriver")
	controller.remove_child(default_driver)
	default_driver.free()
	controller.add_child(SplitDriver.new())
	root.add_child(controller)


class SplitDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await _verify_split_stock()
		await _wait_frames(60)
		var total := (_report["checks"] as Dictionary).size()
		var passed := _passed_count()
		print("[SPLIT_STOCK_RESULT] passed=%d/%d" % [passed, total])
		get_tree().quit(0 if _all_checks_ok() else 1)


	func _verify_split_stock() -> void:
		var slot := "uf_split_stock_%d" % OS.get_process_id()
		var started := await _prepare_world(slot)
		_check("split_stock_world_started", started)
		if not started:
			return
		var smelter := _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
		var left := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var right := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var facilities := not smelter.is_empty() and not left.is_empty() and not right.is_empty() and left != right
		_check("split_stock_facilities", facilities)
		if not facilities:
			return
		var colony: Object = _controller.call("colony_object")
		var ore := ItemTypesScript.ID_IRON_ORE
		var ingot := ItemTypesScript.ID_IRON_INGOT
		var seed_ok: bool = colony.call("add_storage", left, ore, 1).ok \
			and colony.call("add_storage", right, ore, 1).ok
		_check("split_stock_two_depots_one_each", seed_ok and colony.call("storage_total_all", ore) == 2)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var order_ok: bool = _controller.call("command_set_production", smelter, true, 1).ok
		_check("split_stock_one_unit_order_accepted", order_ok)
		var produced := await _wait_until(func() -> bool:
			return _ground_total(ingot) == 1 and not colony.call("production_enabled", smelter), 900)
		var report: Array = _controller.call("production_report", smelter)
		_check("split_stock_one_ingot_from_two_depots", produced, str(report))
		var accounted: int = int(colony.call("storage_total_all", ore)) + int(colony.call("cargo_total", ore)) \
			+ _ground_total(ore) + 2 * _ground_total(ingot)
		_check("split_stock_material_conservation", accounted == 2,
			"stored + carried + ground ore plus 2 per ingot remains exactly 2")
		if not produced and int(colony.call("storage_total", left, ore)) == 1 \
				and int(colony.call("storage_total", right, ore)) == 1:
			colony.call("remove_storage", right, ore, 1)
			colony.call("add_storage", left, ore, 1)
			_check("split_stock_diagnostic_same_ore_in_one_depot_works", await _wait_until(func() -> bool:
				return _ground_total(ingot) == 1 and not colony.call("production_enabled", smelter), 2400))

