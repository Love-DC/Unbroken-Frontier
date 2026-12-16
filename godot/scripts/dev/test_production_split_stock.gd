extends SceneTree

## Opt-in full-scene regression for split same-item workshop stock.
## Never run this probe in a real profile. Example (Linux):
##   export XDG_DATA_HOME="$(mktemp -d /tmp/uf-prod-split-XXXXXX)"
##   export UF_PROD_SPLIT_PROFILE="$XDG_DATA_HOME/godot/app_userdata/Unbroken Frontier"
##   godot --headless --fixed-fps 30 --path godot --script res://scripts/dev/test_production_split_stock.gd
## Optional modes: -- --split-contention, -- --split-three-depots,
## -- --split-fallback, or two launches
## with -- --split-save then -- --split-restore in the same disposable profile.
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
	const Saves := preload("res://scripts/world/world_save.gd")
	const SAVE_SLOT := "uf_partial_production_save"
	const ORE := "ore.iron"
	const INGOT := "metal.iron"
	const ActiveContent := preload("res://scripts/rules/active_content.gd")

	func _dispatch() -> void:
		var args := OS.get_cmdline_user_args()
		if "--split-contention" in args:
			await _verify_contention()
		elif "--split-three-depots" in args:
			await _verify_three_depots()
		elif "--split-fallback" in args:
			await _verify_fallback()
		elif "--split-save" in args:
			await _verify_pause_and_save()
		elif "--split-restore" in args:
			await _verify_restore()
		else:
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




	func _prepare_split(slot: String, competitors: bool = false) -> Dictionary:
		if not await _prepare_world(slot):
			_check("split_fixture_world", false)
			return {}
		_controller.call("debug_split_profiles")
		var smelter := _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
		var rival := ""
		if competitors:
			rival = _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
		var left := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var right := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var valid := not smelter.is_empty() and not left.is_empty() and not right.is_empty() \
			and (not competitors or not rival.is_empty())
		_check("split_fixture_real_facilities", valid)
		if not valid:
			return {}
		var colony: Object = _controller.call("colony_object")
		var seeded: bool = colony.call("add_storage", left, ORE, 1).ok \
			and colony.call("add_storage", right, ORE, 1).ok
		_check("split_fixture_material_per_depot", seeded and colony.call("storage_total_all", ORE) == 2)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var enabled: bool = _controller.call("command_set_production", smelter, true, 1).ok
		if competitors:
			_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
			enabled = enabled and _controller.call("command_set_production", rival, true, 1).ok
		_check("split_fixture_orders_accepted", enabled)
		return {"colony": colony, "smelter": smelter, "rival": rival, "depots": [left, right]} if seeded and enabled else {}


	func _one_partial(colony: Object) -> bool:
		return await _wait_until(func() -> bool:
			return colony.call("carried_count", CARRIER) == 1 and colony.call("storage_total_all", ORE) == 1, 1200)


	func _count_all(colony: Object, item: String) -> int:
		return int(colony.call("storage_total_all", item)) + int(colony.call("cargo_total", item)) + _ground_total(item)


	func _budget_within(maximum: int) -> bool:
		var stats: Dictionary = _controller.call("work_dispatch_stats")
		return stats.path_calls <= maximum and stats.max_path_attempts == 6 and stats.path_budget == 12


	func _verify_contention() -> void:
		var f := await _prepare_split("uf_split_competition", true)
		if f.is_empty():
			return
		var offers: Array = _controller.call("_production_candidates", [CARRIER, SECOND])
		_check("split_shared_depot_pool_offered_to_only_one_workshop", offers.size() == 1
			and int(offers[0].get("count", 0)) == 1, str(offers))
		_controller.call("debug_dispatch_now")
		var first_claims: Dictionary = _controller.call("work_claims")
		_check("split_two_workers_only_one_initial_claim", first_claims.size() == 1 and _budget_within(12),
			str(first_claims))
		var observed := {"safe": true, "max_calls": 0}
		var first_batch := func() -> bool:
			_observe_production_reservations(observed)
			return _ground_total(INGOT) == 1
		var one := await _wait_until(first_batch, 2400)
		await _wait_frames(120)
		var colony: Object = f.colony
		_check("split_two_orders_cannot_double_spend_the_pair", one and _count_all(colony, INGOT) == 1
			and _count_all(colony, ORE) == 0 and colony.call("production_remaining", f.smelter)
				+ colony.call("production_remaining", f.rival) == 1)
		_check("split_contention_leaves_no_claims", (_controller.call("work_claims") as Dictionary).is_empty())
		for id: String in f.depots:
			colony.call("add_storage", id, ORE, 1)
		var second_batch := func() -> bool:
			_observe_production_reservations(observed)
			return _ground_total(INGOT) == 2
		var two := await _wait_until(second_batch, 2400)
		_check("split_another_pair_funds_only_the_remaining_order", two and _count_all(colony, INGOT) == 2
			and _count_all(colony, ORE) == 0 and colony.call("production_remaining", f.smelter)
				+ colony.call("production_remaining", f.rival) == 0)

		_check("split_shared_partial_crate_not_concurrently_reserved", observed.safe and observed.max_calls <= 12,
			str(observed))


	func _observe_production_reservations(observed: Dictionary) -> void:
		var active: Dictionary = _controller.get("_auto_assignments")
		var sources: Dictionary = {}
		for assignment: Dictionary in active.values():
			if not str(assignment.key).begins_with("produce:") or int(assignment.get("reserved", 0)) <= 0:
				continue
			var depot: String = str(assignment.get("storage", ""))
			if depot.is_empty() or sources.has(depot):
				observed.safe = false
			sources[depot] = true
		var stats: Dictionary = _controller.call("work_dispatch_stats")
		observed.max_calls = maxi(observed.max_calls, stats.path_calls)


	func _verify_three_depots() -> void:
		var started := await _prepare_world("uf_split_three_depots")
		_check("split_three_depots_world", started)
		if not started:
			return
		var recipe_id := "split.three"
		var previous := ActiveContent.swap({"recipes": [{"id": recipe_id, "name": "Three Ore",
			"input": {ORE: 3}, "output": {INGOT: 1}, "seconds": 3.0}]})
		await _run_three_depots(recipe_id)
		ActiveContent.swap(previous)


	func _run_three_depots(recipe_id: String) -> void:
		var workshop := _place_finished(recipe_id, WORKSHOP_ORIGINS)
		var depots: Array[String] = []
		for i in 3:
			var id := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
			if not id.is_empty():
				depots.append(id)
		var valid := not workshop.is_empty() and depots.size() == 3
		_check("split_three_depots_real_three_input_workshop", valid)
		if not valid:
			return
		var colony: Object = _controller.call("colony_object")
		var seeded := true
		for depot in depots:
			var stock: Dictionary = colony.call("add_storage", depot, ORE, 1)
			seeded = seeded and stock.ok
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var order: Dictionary = _controller.call("command_set_production", workshop, true, 1)
		_check("split_three_depots_one_ore_each", seeded and order.ok and colony.call("storage_total_all", ORE) == 3)
		var seen := {}
		var done := func() -> bool:
			var carried: int = colony.call("carried_count", CARRIER)
			if carried > 0:
				seen[carried] = true
			return _ground_total(INGOT) == 1 and not colony.call("production_enabled", workshop)
		var produced := await _wait_until(done, 3000)
		_check("split_three_depots_accumulate_one_then_two_then_three", produced and seen.has_all([1, 2, 3])
			and _count_all(colony, ORE) == 0 and _count_all(colony, INGOT) == 1, str(seen))


	func _verify_fallback() -> void:
		var f := await _prepare_split("uf_split_haul_fallback")
		if f.is_empty():
			return
		var colony: Object = f.colony
		var partial := await _one_partial(colony)
		_check("split_fallback_initial_partial", partial)
		if not partial:
			return
		var offers: Array = _controller.call("_production_candidates", [CARRIER])
		_check("split_fallback_has_bound_continuation", offers.size() == 1 and offers[0].carrier == CARRIER)
		if offers.size() != 1:
			return
		var depot_tile: Vector2i = offers[0].tile
		var workshop_tile: Vector2i = offers[0].destination
		var actor := _controller.get_node("Colonists").get_child(0)
		_controller.call("debug_block_tile", depot_tile)
		var probe: Dictionary = _controller.call("_probe_candidate", actor, offers[0], {"calls": 0, "limit": 12}, 6)
		_check("split_unreachable_remaining_depot_fails_real_probe", not probe.ok and probe.calls == 1)
		_controller.call("debug_unblock_tile", depot_tile)

		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 2)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
		_controller.call("debug_dispatch_now")
		var higher: Dictionary = _controller.call("work_claims")
		_check("split_explicit_higher_hauling_priority_wins", higher.keys().any(
			func(key): return str(key).begins_with("haulstore:")) and _budget_within(6), str(higher))
		# Stop the claimed storage job before advancing a frame.
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
		_controller.call("debug_block_tile", workshop_tile)
		_controller.call("debug_dispatch_now")
		var fallback: Dictionary = _controller.call("work_claims")
		_check("split_blocked_onward_leg_keeps_equal_priority_haul_available", fallback.keys().any(
			func(key): return str(key).begins_with("haulstore:")) and _budget_within(6), str(fallback))
		var stored := await _wait_until(func() -> bool:
			return colony.call("storage_total_all", ORE) == 2 and colony.call("cargo_total", ORE) == 0, 1200)
		_check("split_ordinary_deposit_keeps_two_ore_when_workshop_blocked",
			stored and _count_all(colony, INGOT) == 0 and _count_all(colony, ORE) == 2)
		_controller.call("debug_unblock_tile", workshop_tile)
		var recovered := await _wait_until(func() -> bool: return _count_all(colony, INGOT) == 1, 2400)
		_check("split_recovery_after_open_route_consumes_ore_once", recovered and _count_all(colony, ORE) == 0)


	func _verify_pause_and_save() -> void:
		if Saves.new(SAVE_SLOT).has_save_file():
			_check("split_fresh_save_slot", false, "refusing to overwrite test slot")
			return
		var f := await _prepare_split(SAVE_SLOT)
		if f.is_empty():
			return
		var colony: Object = f.colony
		var partial := await _one_partial(colony)
		_check("split_save_first_ore_is_in_cargo", partial)
		if not partial:
			return
		_controller.call("debug_dispatch_now")
		var key := "produce:%s" % f.smelter
		_check("split_second_pickup_claimed_before_pause", _controller.call("debug_claim_owner", key) == CARRIER
			and _budget_within(6))
		var paused: Dictionary = _controller.call("command_set_production", f.smelter, false)
		_check("split_pause_unclaims_without_debit_or_loss", paused.ok
			and str(_controller.call("debug_claim_owner", key)).is_empty()
			and colony.call("carried_count", CARRIER) == 1 and colony.call("storage_total_all", ORE) == 1)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
		_controller.call("debug_dispatch_now")
		var available: Dictionary = _controller.call("work_claims")
		_check("split_pause_exposes_cargo_to_ordinary_hauling", available.keys().any(
			func(claim): return str(claim).begins_with("haulstore:")), str(available))
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
		_check("split_partial_order_and_cargo_written", _controller.call("save_slot", SAVE_SLOT))


	func _verify_restore() -> void:
		_controller.call("set_simulation_paused", true)
		var loaded: Dictionary = _controller.call("load_slot", SAVE_SLOT)
		_check("split_fresh_process_load_ok", loaded.ok, str(loaded.get("error", "")))
		if not loaded.ok:
			return
		await _wait_frames(24)
		var colony: Object = _controller.call("colony_object")
		var benches: Array = colony.call("production_ids")
		_check("split_restored_workshop", benches.size() == 1)
		if benches.size() != 1:
			return
		var workshop: String = benches[0]
		var cargo: Dictionary = colony.call("cargo_of", CARRIER)
		_check("split_restored_partial_stock_and_order_but_not_claim", cargo.get("item_type_id") == ORE
			and cargo.get("count", 0) == 1 and colony.call("storage_total_all", ORE) == 1
			and colony.call("production_remaining", workshop) == 1 and not colony.call("production_enabled", workshop)
			and (_controller.call("work_claims") as Dictionary).is_empty(), str(cargo))
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		_controller.call("command_set_production", workshop, true)
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		var key := "produce:%s" % workshop
		_check("split_reachable_equal_priority_continuation_keeps_partial_cargo",
			_controller.call("debug_claim_owner", key) == CARRIER and _budget_within(6),
			str(_controller.call("work_claims")))
		var recovered := await _wait_until(func() -> bool:
			return _count_all(colony, INGOT) == 1 and not colony.call("production_enabled", workshop), 2400)
		_check("split_fresh_process_completes_exactly_once", recovered
			and _count_all(colony, ORE) == 0 and _count_all(colony, INGOT) == 1)

