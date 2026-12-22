extends SceneTree

const ArchitectModeScript = preload("res://scripts/world/architect_mode.gd")
const ArchitectMenuScript = preload("res://scripts/world/architect_menu.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const PowerGridScript = preload("res://scripts/world/power_grid.gd")
const PlayerLocaleScript = preload("res://scripts/ui/player_locale.gd")
const Research = preload("res://scripts/world/research_tree.gd")

var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	PlayerLocaleScript.set_locale(PlayerLocaleScript.EN, false)
	_test_prototype_registry_and_research()
	_test_player_placement_and_power_status()
	_test_drill_placement_range_feedback()
	_test_drill_inspection_exhaustion_feedback()
	_test_capacity_and_topology_changes()
	_test_blueprints_and_reload()
	print("[POWER_GRID_INTEGRATION_RESULT] checks=%d failures=%d ok=%s" % [
		_checks, _failures, str(_failures == 0)])
	quit(0 if _failures == 0 else 1)


func _check(name: String, passed: bool) -> void:
	_checks += 1
	if not passed:
		_failures += 1
	print("[POWER_GRID_INTEGRATION_CHECK] %s=%s" % [name, str(passed)])


func _test_prototype_registry_and_research() -> void:
	var colony: Object = ColonyStateScript.new()
	_check("generator_available_without_research",
		bool(colony.call("can_place", "basic_generator", Vector2i(0, 0)).get("ok", false)))
	_check("deep_driller_research_gated",
		not bool(colony.call("can_place", "deep_driller", Vector2i(0, 0)).get("ok", true)))
	_check("scanner_research_gated",
		not bool(colony.call("can_place", "underground_scanner", Vector2i(0, 0)).get("ok", true)))
	var partial: Dictionary = colony.call("add_research_seconds", "deep_drilling", 50.0)
	_check("half_research_does_not_unlock_driller", bool(partial.get("ok", false))
		and not bool(partial.get("completed", true)) and not bool(colony.call("is_unlocked", "deep_drilling")))
	var restored: Object = ColonyStateScript.new()
	_check("new_version_partial_research_restores", bool(restored.call("deserialize", colony.call("serialize")))
		and is_equal_approx(float(restored.call("progress_of", "deep_drilling")), 50.0))
	colony = restored
	var deep: Dictionary = colony.call("add_research_seconds", "deep_drilling", 50.0)
	_check("deep_drilling_unlocks_driller", bool(deep.get("completed", false))
		and bool(colony.call("can_place", "deep_driller", Vector2i(0, 0)).get("ok", false)))
	_check("deep_drilling_keeps_scanner_gated",
		not bool(colony.call("can_place", "underground_scanner", Vector2i(0, 0)).get("ok", true)))
	var scanner_research: Dictionary = colony.call("add_research_seconds", "ground_penetrating_scanner", Research.required_seconds("ground_penetrating_scanner"))
	_check("scanner_research_unlocks_scanner", bool(scanner_research.get("completed", false))
		and bool(colony.call("can_place", "underground_scanner", Vector2i(0, 0)).get("ok", false)))
	_check("industrial_research_work", Research.required_seconds("stock_planning") == 50.0 and Research.required_seconds("deep_drilling") == 100.0 and Research.required_seconds("ground_penetrating_scanner") == 150.0)
	_check("generator_cost_and_free_wire_displayed", ArchitectMenuScript.cost_text("basic_generator").contains("4 " + PlayerTextScript.item_name("wood.plank")) and ArchitectMenuScript.cost_text("basic_generator").contains("8s") and ArchitectMenuScript.cost_text("power_conduit") == PlayerTextScript._t(BuildingTypesScript.prototype_free_label("power_conduit")))



func _test_player_placement_and_power_status() -> void:
	var colony: Object = _unlocked_colony()
	var architect: Object = ArchitectModeScript.new()
	architect.call("set_colony", colony)
	var generator_choice: Dictionary = architect.call("choose_type", "basic_generator")
	architect.call("set_origin", Vector2i(0, 0))
	var generator_placed: Dictionary = architect.call("commit")
	var generator_id := str(generator_placed.get("id", ""))
	var empty_grid := PowerGridScript.evaluate_colony(colony)
	_check("architect_places_generator_blueprint", bool(generator_choice.get("ok", false))
		and bool(generator_placed.get("ok", false)) and not colony.call("is_complete", generator_id)
		and int(empty_grid.get("total_supply", -1)) == 0)
	var partial: Dictionary = colony.call("deliver_material", generator_id, "wood.plank", 3)
	var incomplete: Dictionary = colony.call("advance_construction", generator_id, 8.0)
	_check("generator_requires_all_four_planks", int(partial.get("accepted", 0)) == 3
		and not bool(incomplete.get("completed", false)) and int(PowerGridScript.evaluate_colony(colony).get("total_supply", -1)) == 0)
	var last: Dictionary = colony.call("deliver_material", generator_id, "wood.plank", 1)
	var half: Dictionary = colony.call("advance_construction", generator_id, 4.0)
	_check("supplied_generator_still_needs_completion", int(last.get("accepted", 0)) == 1
		and not bool(half.get("completed", false)) and int(PowerGridScript.evaluate_colony(colony).get("total_supply", -1)) == 0)
	var generator_done: Dictionary = colony.call("advance_construction", generator_id, 4.0)
	_check("generator_supplies_only_when_complete", bool(generator_done.get("completed", false))
		and int(PowerGridScript.evaluate_colony(colony).get("total_supply", 0)) == 12)
	var wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(2, 0))
	architect.call("choose_type", "underground_scanner")
	architect.call("set_origin", Vector2i(3, 0))
	var scanner: Dictionary = architect.call("commit")
	var scanner_built_id := str(scanner.get("id", ""))
	_check("wire_free_but_scanner_needs_construction", bool(wire.get("ok", false))
		and bool(scanner.get("ok", false))
		and not bool(colony.call("is_complete", scanner_built_id))
		and int(PowerGridScript.evaluate_colony(colony).get("total_demand", -1)) == 0)
	var scanner_log: Dictionary = colony.call("deliver_material", scanner_built_id, "wood.log", 2)
	var scanner_plank: Dictionary = colony.call("deliver_material", scanner_built_id, "wood.plank", 2)
	var scanner_done: Dictionary = colony.call("advance_construction", scanner_built_id, 10.0)
	_check("scanner_completed_after_materials_and_work", int(scanner_log.get("accepted", 0)) == 2
		and int(scanner_plank.get("accepted", 0)) == 2 and bool(scanner_done.get("completed", false)))
	var summary: Dictionary = PowerGridScript.evaluate_colony(colony)
	var scanner_id: String = str(scanner.get("id", ""))
	var scanner_power: Dictionary = (summary.get("power_by_building", {}) as Dictionary).get(scanner_id, {})
	_check("generator_wire_scanner_connect", int(summary.get("component_count", 0)) == 1
		and int(summary.get("total_supply", 0)) == 12
		and int(summary.get("total_demand", 0)) == 6)
	_check("scanner_receives_power", PowerGridScript.building_is_powered(summary, scanner_id)
		and bool(scanner_power.get("connected", false)))
	_check("inspection_reports_live_power_state", PlayerTextScript.power_line(scanner_power) != "")
	_check("generator_inspection_reports_network_load",
		PlayerTextScript.power_line((summary.get("power_by_building", {}) as Dictionary)
			.get(str(generator_placed.get("id", "")), {})).contains("6"))
	_check("generator_inspection_discloses_no_fuel_prototype",
		PlayerTextScript.power_line((summary.get("power_by_building", {}) as Dictionary)
			.get(str(generator_placed.get("id", "")), {})).contains("no fuel"))


func _test_drill_placement_range_feedback() -> void:
	const UNDISCOVERED := "No deposits discovered. Operate a scanner first."
	const OUT_OF_RANGE := "No discovered ore in range. Try a deposit with ore left."
	const IN_RANGE := "Discovered ore in range. Power and operate the drill."
	var colony: Object = _unlocked_colony()
	var architect = ArchitectModeScript.new()
	architect.set_colony(colony)
	architect.choose_type("deep_driller")
	architect.set_origin(Vector2i(64, 64))
	var before: Dictionary = colony.call("serialize")
	_check("drill_preview_before_scanning_explains_next_step",
		bool(architect.preview().get("valid")) and architect.status_text().contains(UNDISCOVERED))
	_check("undiscovered_drill_preview_is_read_only", colony.call("serialize") == before)
	var scanner: Dictionary = colony.call("place_building", "underground_scanner", Vector2i(2, 0))
	var found: Dictionary = colony.call("discover_underground", str(scanner.get("id", "")))
	_check("drill_preview_fixture_records_discovery", not found.is_empty())
	if found.is_empty():
		return
	var cell: Dictionary = found["cells"][0]
	var marked := Vector2i(int(cell["x"]), int(cell["y"]))
	var legal_near := marked
	for offset in [Vector2i.ZERO, Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		legal_near = marked + offset
		if bool(colony.call("can_place", "deep_driller", legal_near).get("ok", false)):
			break
	architect.set_origin(legal_near)
	before = colony.call("serialize")
	_check("legal_near_drill_preview_confirms_discovered_ore",
		bool(architect.preview().get("valid")) and architect.status_text().contains(IN_RANGE))
	_check("near_ore_preview_does_not_build_or_extract", colony.call("serialize") == before)
	architect.set_origin(Vector2i(64, 64))
	_check("legal_far_drill_preview_warns_without_blocking",
		bool(architect.preview().get("valid")) and architect.status_text().contains(OUT_OF_RANGE))
	_check("far_ore_preview_does_not_build_or_extract", colony.call("serialize") == before)
	_check("can_build_drill_before_ore_is_in_range", bool(architect.commit().get("ok", false)))
	architect.set_origin(Vector2i(2, 0))
	var blocked: String = architect.status_text()
	_check("blocked_drill_shows_only_existing_placement_feedback",
		not bool(architect.preview().get("valid")) and blocked.contains("blocked:")
		and not (blocked.contains(UNDISCOVERED) or blocked.contains(OUT_OF_RANGE) or blocked.contains(IN_RANGE)))
	architect.choose_type("power_conduit")
	architect.set_origin(Vector2i(10, 10))
	var other: String = architect.status_text()
	_check("other_buildings_do_not_show_drill_range",
		not (other.contains(UNDISCOVERED) or other.contains(OUT_OF_RANGE) or other.contains(IN_RANGE)))


func _test_drill_inspection_exhaustion_feedback() -> void:
	const NOTE := "No discovered ore remains in range. Scan or relocate the drill."
	var drill := {"kind": "building", "visible": true, "type": BuildingTypesScript.TYPE_DEEP_DRILLER,
		"state": "complete", "power": {"demand": 8, "component_supply": 12, "powered": true, "connected": true}}
	var ready: String = PlayerTextScript.inspection_lines(drill)
	_check("drill_inspection_does_not_mislabel_ore_still_in_range",
		not ready.contains(NOTE) and ready.contains("Power: powered"))
	drill["drill_out_of_ore"] = true
	var exhausted: String = PlayerTextScript.inspection_lines(drill)
	_check("drill_inspection_reports_exhaustion_independently_of_power",
		exhausted.contains(NOTE) and exhausted.contains("Power: powered"))
	_check("unseen_or_unfinished_drill_has_no_exhaustion_feedback",
		not PlayerTextScript.inspection_lines(drill.merged({"visible": false}, true)).contains(NOTE)
		and not PlayerTextScript.inspection_lines(drill.merged({"state": "blueprint"}, true)).contains(NOTE))
	_check("scanner_does_not_show_drill_exhaustion_feedback",
		not PlayerTextScript.inspection_lines(drill.merged({"type": BuildingTypesScript.TYPE_UNDERGROUND_SCANNER}, true)).contains(NOTE))
	PlayerLocaleScript.set_locale(PlayerLocaleScript.ZH, false)
	_check("exhausted_drill_feedback_localizes",
		PlayerTextScript.inspection_lines(drill).contains("范围内已无可开采的已知矿石。请扫描新矿床，或把深钻机搬到其他矿床附近。"))
	PlayerLocaleScript.set_locale(PlayerLocaleScript.EN, false)


func _test_capacity_and_topology_changes() -> void:
	var colony: Object = _unlocked_colony()
	var generator: Dictionary = colony.call("place_building", "basic_generator", Vector2i(0, 0))
	var wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(2, 0))
	var scanner: Dictionary = colony.call("place_building", "underground_scanner", Vector2i(3, 0))
	var scanner_id: String = str(scanner.get("id", ""))
	var drill_wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(3, 2))
	var drill: Dictionary = colony.call("place_blueprint", "deep_driller", Vector2i(3, 3))
	var drill_id := str(drill.get("id", ""))
	var drill_planks: Dictionary = colony.call("deliver_material", drill_id, "wood.plank", 3)
	var drill_iron: Dictionary = colony.call("deliver_material", drill_id, "metal.iron", 1)
	var drill_done: Dictionary = colony.call("advance_construction", drill_id, 12.0)
	_check("drill_uses_existing_iron_and_planks", int(drill_planks.get("accepted", 0)) == 3
		and int(drill_iron.get("accepted", 0)) == 1 and bool(drill_done.get("completed", false)))
	var isolated_wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(20, 0))
	var overloaded: Dictionary = PowerGridScript.evaluate_colony(colony)
	_check("insufficient_capacity_shuts_entire_component",
		int(overloaded.get("total_supply", 0)) == 12 and int(overloaded.get("total_demand", 0)) == 14
		and not PowerGridScript.building_is_powered(overloaded, scanner_id)
		and not PowerGridScript.building_is_powered(overloaded, str(drill.get("id", ""))))
	_check("separate_conduit_network_isolated", bool(isolated_wire.get("ok", false))
		and int(overloaded.get("component_count", 0)) == 2)
	_check("demolishing_drill_restores_remaining_load", bool(colony.call("remove_building", str(drill.get("id", ""))))
		and bool(colony.call("remove_building", str(drill_wire.get("id", ""))))
		and PowerGridScript.building_is_powered(PowerGridScript.evaluate_colony(colony), scanner_id))
	_check("disconnecting_wire_unpowers_scanner", bool(colony.call("remove_building", str(wire.get("id", ""))))
		and not PowerGridScript.building_is_powered(PowerGridScript.evaluate_colony(colony), scanner_id))
	var restored_wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(2, 0))
	_check("reconnecting_wire_restores_scanner_power", bool(restored_wire.get("ok", false))
		and PowerGridScript.building_is_powered(PowerGridScript.evaluate_colony(colony), scanner_id))
	_check("generator_remains_after_consumer_disconnect",
		bool(colony.call("get_building", str(generator.get("id", ""))).size() > 0))


func _test_blueprints_and_reload() -> void:
	var colony: Object = _unlocked_colony()
	var generator: Dictionary = colony.call("place_blueprint", "basic_generator", Vector2i(0, 0))
	var wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(2, 0))
	var scanner: Dictionary = colony.call("place_building", "underground_scanner", Vector2i(3, 0))
	var before: Dictionary = PowerGridScript.evaluate_colony(colony)
	_check("unfinished_generator_does_not_supply", int(before.get("total_supply", -1)) == 0
		and not PowerGridScript.building_is_powered(before, str(scanner.get("id", ""))))
	_check("conduit_places_without_generator", bool(wire.get("ok", false)))
	var restored: Object = ColonyStateScript.new()
	var restored_ok: bool = bool(restored.call("deserialize", colony.call("serialize")))
	var after: Dictionary = PowerGridScript.evaluate_colony(restored)
	_check("colony_reload_rebuilds_grid_from_buildings", restored_ok
		and int(after.get("component_count", -1)) == int(before.get("component_count", -2))
		and int(after.get("total_supply", -1)) == 0
		and not PowerGridScript.building_is_powered(after, str(scanner.get("id", ""))))
	_check("blueprint_identity_survives_reload", bool(restored.call("has_building", str(generator.get("id", ""))))
		and not bool(restored.call("is_complete", str(generator.get("id", "")))))
	var id := str(generator.get("id", ""))
	var delivery: Dictionary = restored.call("deliver_material", id, "wood.plank", 4)
	var finished: Dictionary = restored.call("advance_construction", id, 8.0)
	var newer: Object = ColonyStateScript.new()
	_check("new_version_completed_device_and_research_survive_roundtrip", int(delivery.get("accepted", 0)) == 4
		and bool(finished.get("completed", false)) and bool(newer.call("deserialize", restored.call("serialize")))
		and bool(newer.call("is_complete", id))
		and bool(newer.call("is_unlocked", "deep_drilling")) and bool(newer.call("is_unlocked", "ground_penetrating_scanner"))
		and int(PowerGridScript.evaluate_colony(newer).get("total_supply", 0)) == 12)


func _unlocked_colony() -> Object:
	var colony: Object = ColonyStateScript.new()
	colony.call("add_research_seconds", "deep_drilling", Research.required_seconds("deep_drilling"))
	colony.call("add_research_seconds", "ground_penetrating_scanner", Research.required_seconds("ground_penetrating_scanner"))
	return colony
