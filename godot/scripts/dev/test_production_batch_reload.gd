extends SceneTree

## Run two processes in the same disposable /tmp/uf-batch-reload-* XDG_DATA_HOME:
## godot --headless --fixed-fps 30 --path godot --script res://scripts/dev/test_production_batch_reload.gd -- --prepare
## godot --headless --fixed-fps 30 --path godot --script res://scripts/dev/test_production_batch_reload.gd -- --restore
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if Guard.exact_home("uf-batch-reload-").is_empty() or args.size() != 1 or args[0] not in ["--prepare", "--restore"]:
		printerr("Use an isolated uf-batch-reload-* profile and choose --prepare or --restore.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var default_driver := controller.get_node("ProductionDriver")
	controller.remove_child(default_driver)
	default_driver.free()
	controller.add_child(BatchDriver.new())
	root.add_child(controller)


class BatchDriver extends "res://scripts/dev/production_driver.gd":
	const SAVE := "uf_production_batch_reload"
	const ORE := "ore.iron"
	const INGOT := "metal.iron"
	const Saves := preload("res://scripts/world/world_save.gd")

	func _dispatch() -> void:
		if "--prepare" in OS.get_cmdline_user_args():
			await _prepare_batch()
		else:
			await _restore_batch()
		var total := (_report["checks"] as Dictionary).size()
		print("[BATCH_RELOAD] passed=%d/%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func _prepare_batch() -> void:
		if Saves.new(SAVE).has_save_file() or not await _prepare_world(SAVE):
			_check("batch_fresh_world", false)
			return
		var shop := _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
		var depot := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var placed := not shop.is_empty() and not depot.is_empty()
		_check("batch_finished_workshop_and_depot", placed)
		if not placed:
			return
		var colony: Object = _controller.call("colony_object")
		var stock: Dictionary = colony.call("add_storage", depot, ORE, 8)
		var order: Dictionary = _controller.call("command_set_production", shop, true, 4)
		_check("batch_order_four_and_eight_ore", stock.ok and order.ok
			and colony.call("production_remaining", shop) == 4)
		if not stock.ok or not order.ok:
			return
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var halfway := await _wait_until(func() -> bool:
			return int(_totals(INGOT).total) == 2 and colony.call("production_remaining", shop) == 2 \
				and float(colony.call("production_fraction", shop)) > 0.0, 5000)
		_check("batch_two_produced_third_in_progress", halfway
			and int(_totals(ORE).total) == 4 and colony.call("carried_count", CARRIER) == 2)
		if not halfway:
			return
		var paused: Dictionary = _controller.call("command_set_production", shop, false)
		_check("batch_pause_and_save", paused.ok and _controller.call("save_slot", SAVE))

	func _restore_batch() -> void:
		_controller.call("set_simulation_paused", true)
		var loaded: Dictionary = _controller.call("load_slot", SAVE)
		_check("batch_fresh_process_load", loaded.ok, str(loaded.get("error", "")))
		if not loaded.ok:
			return
		await _wait_until(func() -> bool: return int(_totals(INGOT).total) == 2, 180)
		var colony: Object = _controller.call("colony_object")
		var shops: Array = colony.call("production_ids")
		if shops.size() != 1:
			_check("batch_one_restored_workshop", false, str(shops))
			return
		var shop: String = shops[0]
		var progress: float = colony.call("production_progress", shop)
		var restored: bool = colony.call("production_remaining", shop) == 2 and progress > 0.0
		_check("batch_two_remaining_partial_progress_and_ledger_restored", restored
			and int(_totals(INGOT).total) == 2 and int(_totals(ORE).total) == 4
			and colony.call("carried_count", CARRIER) == 2
			and not colony.call("production_enabled", shop),
			"progress=%f ore=%s ingot=%s cargo=%s" % [progress, _totals(ORE), _totals(INGOT), colony.call("cargo_of", CARRIER)])
		if not restored:
			return
		var invalid: Dictionary = _controller.call("command_set_production", shop, true, 2)
		_check("batch_illegal_new_two_order_leaves_old_order_untouched",
			not invalid.ok and colony.call("production_remaining", shop) == 2
			and not colony.call("production_enabled", shop)
			and is_equal_approx(float(colony.call("production_progress", shop)), progress))
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var resumed: Dictionary = _controller.call("command_set_production", shop, true)
		_controller.call("set_simulation_paused", false)
		var done := await _wait_until(func() -> bool:
			return int(_totals(INGOT).total) == 4 and not colony.call("production_enabled", shop), 5000)
		await _wait_frames(120)
		_check("batch_resumes_and_stops_exactly_at_four", resumed.ok and done
			and colony.call("production_remaining", shop) == 0
			and int(_totals(INGOT).total) == 4 and int(_totals(ORE).total) == 0)
