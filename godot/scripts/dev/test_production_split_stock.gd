extends SceneTree

## Opt-in full-scene regression for split same-item workshop stock.
## Never run this probe in a real profile. Example (Linux):
##   export XDG_DATA_HOME="$(mktemp -d /tmp/uf-prod-split-XXXXXX)"
##   export UF_PROD_SPLIT_PROFILE="$XDG_DATA_HOME/godot/app_userdata/Unbroken Frontier"
##   godot --headless --fixed-fps 30 --path godot --script res://scripts/dev/test_production_split_stock.gd
## Optional modes: -- --split-contention, -- --split-three-depots,
## -- --split-fallback, -- --split-whole-blocked, -- --split-whole-open, -- --split-whole-fair, or two launches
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
		elif "--split-whole-blocked" in args:
			await _verify_whole_or_fragments(true)
		elif "--split-whole-fair" in args:
			await _verify_whole_fair_setup()
		elif "--split-whole-open" in args:
			await _verify_whole_or_fragments(false)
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
		var order_ok: bool = _controller.call("command_set_production", smelter, true, 1).ok
		_check("split_stock_one_unit_order_accepted", order_ok)
		colony.call("remove_storage", right, ore, 1)
		var short: Dictionary = (_controller.call("production_report", smelter) as Array)[0]
		_check("split_stock_true_shortage", short.status == "waiting for input" and short.input_stored == 1, str(short))
		colony.call("add_storage", right, ore, 1)
		var before_report: Dictionary = _controller.call("work_dispatch_stats")
		var idle: Dictionary = (_controller.call("production_report", smelter) as Array)[0]
		_check("split_stock_reports_waiting_worker_without_probes", idle.status == "waiting for worker"
			and idle.input_stored == 2 and before_report == _controller.call("work_dispatch_stats"), str(idle))
		_controller.call("command_set_production", smelter, false)
		var paused: Dictionary = (_controller.call("production_report", smelter) as Array)[0]
		_check("split_stock_paused_stays_order_off", paused.status == "order off", str(paused))
		_controller.call("command_set_production", smelter, true)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var tile: Vector2i = colony.call("building_interact_tile", smelter)
		_controller.call("debug_block_tile", tile)
		_controller.call("debug_dispatch_now")
		var blocked: Dictionary = (_controller.call("production_report", smelter) as Array)[0]
		_check("split_stock_blocked_does_not_claim_work_in_progress", blocked.status == "waiting for worker"
			and blocked.fetching == "" and (_controller.call("work_claims") as Dictionary).is_empty(), str(blocked))
		_controller.call("debug_unblock_tile", tile)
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
		var colony: Object = f.colony
		# Even with two enabled producers only one resident can finish a batch.
		for i in 2:
			colony.call("remove_storage", f.depots[i], ORE, 1)
			colony.call("add_cargo", [CARRIER, SECOND][i], ORE, 1)
		var divided: Dictionary = _controller.call("production_report", f.smelter)[0]
		_check("split_never_pools_two_residents", divided.status == "waiting for input" and divided.input_free == 0
			and colony.call("cargo_total", ORE) == 2 and _controller.call("_production_candidates", [CARRIER, SECOND]).is_empty())
		for i in 2:
			colony.call("remove_cargo", [CARRIER, SECOND][i], 1)
			colony.call("add_storage", f.depots[i], ORE, 1)
		var offers: Array = _controller.call("_production_candidates", [CARRIER, SECOND])
		_check("split_shared_depot_pool_offered_to_only_one_workshop", offers.size() == 1
			and int(offers[0].get("count", 0)) == 1, str(offers))
		_controller.call("debug_dispatch_now")
		var first_claims: Dictionary = _controller.call("work_claims")
		_check("split_two_workers_only_one_initial_claim", first_claims.size() == 1 and _budget_within(12),
			str(first_claims))
		var fetching_id := ""
		var waiting_id := ""
		for id: String in [f.smelter, f.rival]:
			if first_claims.has("produce:%s" % id):
				fetching_id = id
			else:
				waiting_id = id
		if not fetching_id.is_empty() and not waiting_id.is_empty():
			var fetching: Dictionary = (_controller.call("production_report", fetching_id) as Array)[0]
			var waiting: Dictionary = (_controller.call("production_report", waiting_id) as Array)[0]
			_check("split_stock_rival_cannot_count_other_workshops_fetch_claim",
				fetching.status == "fetching input" and waiting.status == "waiting for input"
				and waiting.input_stored == 2, str([fetching, waiting]))
		else:
			_check("split_stock_rival_cannot_count_other_workshops_fetch_claim", false, str(first_claims))
		var held_input := {"seen": false, "exclusive": true}
		var observed := {"safe": true, "max_calls": 0}
		var first_batch := func() -> bool:
			_observe_production_reservations(observed)
			if colony.call("cargo_total", ORE) == 2 and not waiting_id.is_empty():
				held_input.seen = true
				var rival: Dictionary = _controller.call("production_report", waiting_id)[0]
				held_input.exclusive = held_input.exclusive and rival.status == "waiting for input" \
					and rival.input_stored == 0 and rival.input_free == 0
			return _ground_total(INGOT) == 1
		var one := await _wait_until(first_batch, 2400)
		_check("split_claimed_cargo_is_not_another_bench_input", held_input.seen and held_input.exclusive)
		await _wait_frames(120)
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
		var before: Dictionary = _controller.call("work_dispatch_stats")
		var ready: Dictionary = _controller.call("production_report", workshop)[0]
		var label := Text.production_state_text(ready)
		_check("split_resume_reports_enough_input_before_dispatch", ready.status == "waiting for worker"
			and not label.contains(Text.waiting_input_text(ready)) and ready.input_free == 1
			and ready.input_stored == 1 and ready.carrier == "" and ready.fetching == "", str(ready))
		_check("split_report_does_not_dispatch_or_take_stock", before == _controller.call("work_dispatch_stats")
			and _controller.call("work_claims").is_empty() and colony.call("cargo_of", CARRIER) == cargo
			and colony.call("storage_total_all", ORE) == 1)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
		var off: Dictionary = _controller.call("production_report", workshop)[0]
		_check("split_off_duty_cargo_does_not_fund_batch", off.status == "waiting for input"
			and Text.production_state_text(off).contains(Text.waiting_input_text(off)))
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		_controller.call("clear_resident_selection")
		_controller.call("toggle_selected_colonist", CARRIER)
		var guard: Object = _controller.call("_colonist_by_id", CARRIER)
		var issued: int = _controller.call("issue_combat_position", "hold", guard.call("world_tile"))
		var stationed: Dictionary = _controller.call("production_report", workshop)[0]
		_check("split_stationed_worker_keeps_cargo_out_of_the_batch", issued == 1
			and stationed.status == "waiting for input" and _controller.call("combat_mode", CARRIER) == "hold"
			and colony.call("cargo_of", CARRIER) == cargo)
		_controller.call("release_combat_orders")
		_check("split_released_worker_can_supply_the_batch", _controller.call("production_report", workshop)[0].status == "waiting for worker")
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		var key := "produce:%s" % workshop
		_check("split_reachable_equal_priority_continuation_keeps_partial_cargo",
			_controller.call("debug_claim_owner", key) == CARRIER and _budget_within(6),
			str(_controller.call("work_claims")))
		var fetching: Dictionary = _controller.call("production_report", workshop)[0]
		_check("split_active_trip_takes_precedence", fetching.status == "fetching input" and fetching.fetching == CARRIER)
		var recovered := await _wait_until(func() -> bool:
			return _count_all(colony, INGOT) == 1 and not colony.call("production_enabled", workshop), 2400)
		_check("split_fresh_process_completes_exactly_once", recovered
			and _count_all(colony, ORE) == 0 and _count_all(colony, INGOT) == 1)



	func _verify_whole_or_fragments(block_whole: bool) -> void:
		var f := await _prepare_split("uf_split_whole_alternative")
		if f.is_empty():
			return
		var colony: Object = f.colony
		var whole := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
		var seeded: bool = not whole.is_empty() and colony.call("add_storage", whole, ORE, 2).ok
		_check("split_whole_extra_depot_has_complete_input", seeded and colony.call("storage_total_all", ORE) == 4)
		if not seeded:
			return
		var depot_tile := _interact_tile(whole)
		var blocked: Array = []
		if block_whole:
			for tile: Vector2i in _site_tiles(depot_tile):
				if tile != depot_tile:
					blocked.append(tile)
			_block_site(blocked)
		var actor := _controller.get_node("Colonists").get_child(0)
		var from: Vector2i = actor.call("world_tile")
		var navigation: Object = _controller.call("navigation_service")
		var whole_path: Dictionary = navigation.call("find_path", from, depot_tile, 1024)
		var routes_ok: bool = _controller.call("is_tile_walkable", depot_tile) and whole_path.ok != block_whole
		for depot: String in f.depots:
			var tile := _interact_tile(depot)
			var first: Dictionary = navigation.call("find_path", from, tile, 1024)
			var second: Dictionary = navigation.call("find_path", tile, _interact_tile(f.smelter), 1024)
			routes_ok = routes_ok and first.ok and second.ok
		_check("split_whole_real_path_fixture", routes_ok, "whole=" + str(whole_path.get("status", "")))
		if not routes_ok:
			_unblock_site(blocked)
			return
		var offers: Array = _controller.call("_production_candidates", [CARRIER])
		var whole_first: bool = offers.size() == 1 and offers[0].storage == whole and offers[0].count == 2
		_check("split_whole_candidate_stays_first", whole_first, str(offers))
		if not whole_first:
			_unblock_site(blocked)
			return
		if block_whole:
			var worker_budget: Dictionary = _controller.call("_probe_candidate", actor, offers[0], {"calls": 0, "limit": 12}, 2)
			var pass_budget := {"calls": 11, "limit": 12}
			var limited: Dictionary = _controller.call("_probe_candidate", actor, offers[0], pass_budget, 6)
			_check("split_whole_alternate_respects_remaining_work_and_shared_budgets",
				not worker_budget.ok and worker_budget.calls == 1 and not limited.ok and limited.calls == 1
				and worker_budget.reason == "path call budget exhausted" and limited.reason == "path call budget exhausted"
				and pass_budget.calls == 12)
		_controller.call("debug_dispatch_now")
		var assignments: Dictionary = _controller.get("_auto_assignments")
		var assigned: Dictionary = assignments.get(CARRIER, {})
		var source: String = assigned.get("storage", "")
		var paid_path: Dictionary = _controller.call("work_dispatch_stats")
		var expected_source: bool = (source in f.depots and assigned.get("reserved") == 1) if block_whole \
			else (source == whole and assigned.get("reserved") == 2)
		_check("split_whole_expected_route_claim", expected_source and _budget_within(6)
			and paid_path.path_calls == (3 if block_whole else 2),
			"source=%s probes=%d" % [source, paid_path.path_calls])
		if not expected_source:
			_unblock_site(blocked)
			return
		var done := await _wait_until(func() -> bool:
			return _count_all(colony, INGOT) == 1 and not colony.call("production_enabled", f.smelter), 2400)
		var fragment_total := 0
		for depot: String in f.depots:
			fragment_total += int(colony.call("storage_total", depot, ORE))
		_check("split_whole_exactly_one_unit_and_correct_depots_paid", done and _count_all(colony, ORE) == 2
			and _count_all(colony, INGOT) == 1 and colony.call("storage_total", whole, ORE) == (2 if block_whole else 0)
			and fragment_total == (0 if block_whole else 2) and colony.call("cargo_total", ORE) == 0)
		_unblock_site(blocked)



	## Two material pools ensure each workshop has independent fallback stock.
	## A uses four calls on two routes to its blocked bench. B's failed whole
	## depot leaves only one call on round one, so its alternate moves first
	## in the next round rather than repeating the same unaffordable ranking.
	func _verify_whole_fair_setup() -> void:
		var started := await _prepare_world("uf_split_whole_fair")
		_check("split_whole_fair_world", started)
		if not started:
			return
		var previous := ActiveContent.swap({"recipes": [{"id": "split.fair", "name": "Test Saw",
			"input": {"wood.log": 2}, "output": {"wood.plank": 1}, "seconds": 3.0}]})
		await _verify_whole_fair()
		ActiveContent.swap(previous)


	func _verify_whole_fair() -> void:
		var colony: Object = _controller.call("colony_object")
		var a := _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
		var b := _place_finished("split.fair", [Vector2i(20, 14), Vector2i(20, 15),
			Vector2i(21, 14), Vector2i(22, 16), Vector2i(19, 18)])
		var ores: Array[String] = []
		var logs: Array[String] = []
		for i in 3:
			var depot := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
			if not depot.is_empty():
				ores.append(depot)
			var crate := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE,
				[Vector2i(20, 8), Vector2i(16, 10), Vector2i(19, 11), Vector2i(23, 11),
				Vector2i(16, 16), Vector2i(21, 21), Vector2i(18, 22)])
			if not crate.is_empty():
				logs.append(crate)
		var setup_ok := not a.is_empty() and not b.is_empty() and ores.size() == 3 and logs.size() == 3
		_check("split_whole_fair_two_material_pools", setup_ok, "%s %s %s %s" % [a, b, ores, logs])
		if not setup_ok:
			return

		var funded := true
		for i in 3:
			var ore: Dictionary = colony.call("add_storage", ores[i], ORE, 2 if i == 0 else 1)
			var log: Dictionary = colony.call("add_storage", logs[i], "wood.log", 2 if i == 0 else 1)
			funded = funded and ore.ok and log.ok
		_controller.call("debug_split_profiles")
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		funded = funded and bool(_controller.call("command_set_production", a, true, 1).ok) \
			and bool(_controller.call("command_set_production", b, true, 1).ok)
		_check("split_whole_fair_two_funded_orders", funded)
		if not funded:
			return

		var b_whole := _interact_tile(logs[0])
		var blocked: Array = [_interact_tile(a)]
		for tile: Vector2i in _site_tiles(b_whole):
			if tile != b_whole:
				blocked.append(tile)
		_block_site(blocked)
		_controller.set("_dispatch_passes", 0)
		var offers: Array = _controller.call("_production_candidates", [CARRIER])
		var ready: bool = offers.size() == 2 and offers[0].building == a and offers[1].building == b \
			and offers[0].has("alternate_fetch") and offers[1].has("alternate_fetch")
		_check("split_whole_fair_both_orders_have_bounded_alternate", ready, str(offers))
		if not ready:
			_unblock_site(blocked)
			return
		var actor := _controller.get_node("Colonists").get_child(0)
		var probe_a: Dictionary = _controller.call("_probe_candidate", actor, offers[0], {"calls": 0, "limit": 12}, 6)
		var probe_b: Dictionary = _controller.call("_probe_candidate", actor, offers[1], {"calls": 0, "limit": 12}, 6)
		var proved: bool = not probe_a.ok and probe_a.calls == 4 and probe_b.ok and probe_b.calls == 3
		_check("split_whole_fair_a_costs_four_b_can_finish_with_three", proved,
			"first=%s/%d second=%s/%d" % [probe_a.ok, probe_a.calls, probe_b.ok, probe_b.calls])
		if not proved:
			_unblock_site(blocked)
			return

		_controller.set("_dispatch_passes", -1)
		_controller.call("debug_dispatch_now")
		var first: Dictionary = _controller.call("work_dispatch_stats")
		_check("split_whole_fair_round_one_cannot_afford_b_alternate",
			first.path_calls == 5 and first.unmeasured > 0 and first.claims == 0 and _budget_within(6),
			"probes=%d unmeasured=%d claims=%d" % [first.path_calls, first.unmeasured, first.claims])
		_controller.call("debug_dispatch_now")
		var selected: Dictionary = (_controller.get("_auto_assignments") as Dictionary).get(CARRIER, {})
		var takes_fragment: bool = selected.get("key") == "produce:%s" % b \
			and selected.get("storage") in logs.slice(1) and selected.get("reserved") == 1
		_check("split_whole_fair_round_two_rotates_b_first",
			takes_fragment and _budget_within(6), str(selected))
		if not takes_fragment:
			_unblock_site(blocked)
			return
		var done := await _wait_until(func() -> bool:
			return _count_all(colony, "wood.plank") == 1 and not colony.call("production_enabled", b), 3000)
		_check("split_whole_fair_reachable_order_only_pays_fragments",
			done and colony.call("storage_total", logs[0], "wood.log") == 2
			and _count_all(colony, "wood.log") == 2 and _count_all(colony, ORE) == 4
			and _count_all(colony, INGOT) == 0 and _controller.call("debug_failures_for", "produce:%s" % a) == 0)
		_unblock_site(blocked)

