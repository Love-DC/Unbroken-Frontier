extends SceneTree

const ArchitectModeScript = preload("res://scripts/world/architect_mode.gd")
const ArchitectMenuScript = preload("res://scripts/world/architect_menu.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const PowerGridScript = preload("res://scripts/world/power_grid.gd")
const PlayerLocaleScript = preload("res://scripts/ui/player_locale.gd")

var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	PlayerLocaleScript.set_locale(PlayerLocaleScript.EN, false)
	_test_prototype_registry_and_research()
	_test_player_placement_and_power_status()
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
	var deep: Dictionary = colony.call("add_research_seconds", "deep_drilling", 100.0)
	_check("deep_drilling_unlocks_driller", bool(deep.get("completed", false))
		and bool(colony.call("can_place", "deep_driller", Vector2i(0, 0)).get("ok", false)))
	_check("deep_drilling_keeps_scanner_gated",
		not bool(colony.call("can_place", "underground_scanner", Vector2i(0, 0)).get("ok", true)))
	var scanner_research: Dictionary = colony.call("add_research_seconds", "ground_penetrating_scanner", 100.0)
	_check("scanner_research_unlocks_scanner", bool(scanner_research.get("completed", false))
		and bool(colony.call("can_place", "underground_scanner", Vector2i(0, 0)).get("ok", false)))
	_check("all_industrial_types_marked_temporary_free",
		ArchitectMenuScript.cost_text("basic_generator") != ""
		and ArchitectMenuScript.cost_text("power_conduit") != ""
		and ArchitectMenuScript.cost_text("underground_scanner") != ""
		and ArchitectMenuScript.cost_text("deep_driller") != "")
	_check("generator_menu_calls_no_fuel_rule_temporary",
		ArchitectMenuScript.cost_text("basic_generator").contains("no fuel"))


func _test_player_placement_and_power_status() -> void:
	var colony: Object = _unlocked_colony()
	var architect: Object = ArchitectModeScript.new()
	architect.call("set_colony", colony)
	var generator_choice: Dictionary = architect.call("choose_type", "basic_generator")
	architect.call("set_origin", Vector2i(0, 0))
	var generator_placed: Dictionary = architect.call("commit")
	_check("architect_places_generator_immediately", bool(generator_choice.get("ok", false))
		and bool(generator_placed.get("ok", false))
		and bool(colony.call("is_complete", str(generator_placed.get("id", "")))))
	var wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(2, 0))
	var scanner: Dictionary = colony.call("place_building", "underground_scanner", Vector2i(3, 0))
	_check("free_industrial_buildings_are_immediate", bool(wire.get("ok", false))
		and bool(scanner.get("ok", false))
		and bool(colony.call("is_complete", str(scanner.get("id", "")))))
	var summary: Dictionary = PowerGridScript.evaluate_colony(colony)
	var scanner_id: String = str(scanner.get("id", ""))
	var scanner_power: Dictionary = (summary.get("power_by_building", {}) as Dictionary).get(scanner_id, {})
	_check("generator_wire_scanner_connect", int(summary.get("component_count", 0)) == 1
		and int(summary.get("total_supply", 0)) == 12
		and int(summary.get("total_demand", 0)) == 6)
	_check("scanner_receives_power", PowerGridScript.building_is_powered(summary, scanner_id)
		and bool(scanner_power.get("connected", false)))
	_check("inspection_reports_live_power_state", PlayerTextScript._power_line(scanner_power) != "")
	_check("generator_inspection_reports_network_load",
		PlayerTextScript._power_line((summary.get("power_by_building", {}) as Dictionary)
			.get(str(generator_placed.get("id", "")), {})).contains("6"))
	_check("generator_inspection_discloses_no_fuel_prototype",
		PlayerTextScript._power_line((summary.get("power_by_building", {}) as Dictionary)
			.get(str(generator_placed.get("id", "")), {})).contains("no fuel"))


func _test_capacity_and_topology_changes() -> void:
	var colony: Object = _unlocked_colony()
	var generator: Dictionary = colony.call("place_building", "basic_generator", Vector2i(0, 0))
	var wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(2, 0))
	var scanner: Dictionary = colony.call("place_building", "underground_scanner", Vector2i(3, 0))
	var scanner_id: String = str(scanner.get("id", ""))
	var drill_wire: Dictionary = colony.call("place_building", "power_conduit", Vector2i(3, 2))
	var drill: Dictionary = colony.call("place_building", "deep_driller", Vector2i(3, 3))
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


func _unlocked_colony() -> Object:
	var colony: Object = ColonyStateScript.new()
	colony.call("add_research_seconds", "deep_drilling", 100.0)
	colony.call("add_research_seconds", "ground_penetrating_scanner", 100.0)
	return colony
