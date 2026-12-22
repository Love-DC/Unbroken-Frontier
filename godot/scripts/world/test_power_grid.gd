extends SceneTree

const PowerGridScript = preload("res://scripts/world/power_grid.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	_check_empty_input()
	_check_metadata_defaults()
	_check_invalid_records()
	_check_strict_record_validation()
	_check_four_direction_network()
	_check_isolated_network()
	_check_capacity_boundary()
	_check_overlap_rejected()
	_check_deterministic_result()
	print("[POWER_GRID_RESULT] checks=%d failures=%d ok=%s" % [_checks, _failures, str(_failures == 0)])
	quit(0 if _failures == 0 else 1)


func _check(name: String, passed: bool) -> void:
	_checks += 1
	if not passed:
		_failures += 1
	print("[POWER_GRID_CHECK] %s=%s" % [name, str(passed)])


func _record(building_id: String, type_id: String, x: int, y: int, supply: int = 0, demand: int = 0, conduit: bool = false) -> Dictionary:
	return {
		"id": building_id,
		"type": type_id,
		"x": x,
		"y": y,
		"power_supply": supply,
		"power_demand": demand,
		"conduit": conduit,
		"footprint_width": 1,
		"footprint_height": 1,
	}


func _check_empty_input() -> void:
	var result: Dictionary = PowerGridScript.evaluate_records([])
	_check("empty_input_valid", bool(result.get("ok", false)))
	_check("empty_input_has_no_components", int(result.get("component_count", -1)) == 0)
	_check("empty_input_has_no_load", int(result.get("total_demand", -1)) == 0)


func _check_metadata_defaults() -> void:
	_check("generator_capacity_comes_from_type_metadata", BuildingTypesScript.power_supply("basic_generator") == 12)
	_check("scanner_load_comes_from_type_metadata", BuildingTypesScript.power_demand("underground_scanner") == 6)
	_check("conduit_metadata_recognized", BuildingTypesScript.is_power_conduit("power_conduit"))
	_check("generator_is_placeable", BuildingTypesScript.is_placeable("basic_generator"))
	_check("non_operational_equipment_has_no_fake_workstation_marker",
		not BuildingTypesScript.has_interaction_marker("basic_generator")
		and not BuildingTypesScript.has_interaction_marker("underground_scanner")
		and not BuildingTypesScript.has_interaction_marker("deep_driller"))
	_check("only_wire_free_among_grid_devices", BuildingTypesScript.is_prototype_free("power_conduit")
		and not BuildingTypesScript.is_prototype_free("basic_generator")
		and not BuildingTypesScript.is_prototype_free("underground_scanner")
		and not BuildingTypesScript.is_prototype_free("deep_driller"))
	var ordinary_record: Dictionary = PowerGridScript.evaluate_records([{"id": "wall", "type": "wood_wall", "x": 0, "y": 0}])
	_check("ordinary_building_metadata_fallback_is_valid", bool(ordinary_record.get("ok", false)))
	_check("ordinary_unpowered_building_does_not_join_grid", int(ordinary_record.get("component_count", -1)) == 0)
	var blueprint_result: Dictionary = PowerGridScript.evaluate_records([{
		"id": "unfinished-generator", "type": "basic_generator", "x": 0, "y": 0,
		"state": "blueprint",
	}])
	_check("blueprint_generator_does_not_supply", int(blueprint_result.get("total_supply", -1)) == 0
		and int(blueprint_result.get("component_count", -1)) == 0)


func _check_invalid_records() -> void:
	_check("non_object_record_rejected", not bool(PowerGridScript.evaluate_records(["bad record"]).get("ok", true)))
	_check("unknown_type_rejected", not bool(PowerGridScript.evaluate_records([_record("unknown", "made_up", 0, 0)]).get("ok", true)))
	_check("duplicate_id_rejected", not bool(PowerGridScript.evaluate_records([
		_record("same", "basic_generator", 0, 0, 4),
		_record("same", "power_conduit", 1, 0, 0, 0, true),
	]).get("ok", true)))
	_check("negative_supply_rejected", not bool(PowerGridScript.evaluate_records([_record("negative", "basic_generator", 0, 0, -1)]).get("ok", true)))
	_check("negative_demand_rejected", not bool(PowerGridScript.evaluate_records([_record("negative", "underground_scanner", 0, 0, 0, -1)]).get("ok", true)))
	var invalid_footprint: Dictionary = _record("invalid-footprint", "basic_generator", 0, 0, 2)
	invalid_footprint["footprint_width"] = 0
	_check("invalid_footprint_rejected", not bool(PowerGridScript.evaluate_records([invalid_footprint]).get("ok", true)))


func _check_strict_record_validation() -> void:
	_check("non_string_building_id_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": 123, "type": "wood_door", "x": 0, "y": 0},
	]).get("ok", true)))
	_check("non_string_building_type_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "bad-type", "type": 123, "x": 0, "y": 0},
	]).get("ok", true)))
	_check("missing_x_coordinate_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "missing-x", "type": "wood_door", "y": 0},
	]).get("ok", true)))
	_check("missing_y_coordinate_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "missing-y", "type": "wood_door", "x": 0},
	]).get("ok", true)))
	_check("fractional_coordinate_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "fractional", "type": "wood_door", "x": 0.5, "y": 0},
	]).get("ok", true)))
	_check("boolean_coordinate_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "boolean-coordinate", "type": "wood_door", "x": 0, "y": true},
	]).get("ok", true)))
	_check("string_power_supply_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "string-supply", "type": "basic_generator", "x": 0, "y": 0, "power_supply": "12"},
	]).get("ok", true)))
	_check("fractional_power_demand_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "fractional-demand", "type": "underground_scanner", "x": 0, "y": 0, "power_demand": 1.5},
	]).get("ok", true)))
	_check("string_conduit_flag_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "string-conduit", "type": "power_conduit", "x": 0, "y": 0, "conduit": "true"},
	]).get("ok", true)))
	_check("partial_footprint_width_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "partial-width", "type": "power_conduit", "x": 0, "y": 0, "footprint_width": 1},
	]).get("ok", true)))
	_check("partial_footprint_height_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "partial-height", "type": "power_conduit", "x": 0, "y": 0, "footprint_height": 1},
	]).get("ok", true)))
	_check("non_integer_footprint_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "fractional-footprint", "type": "power_conduit", "x": 0, "y": 0,
			"footprint_width": 1.5, "footprint_height": 1},
	]).get("ok", true)))
	_check("blueprint_duplicate_id_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "duplicate-blueprint", "type": "power_conduit", "x": 0, "y": 0,
			"state": "blueprint", "footprint_width": 1, "footprint_height": 1},
		{"id": "duplicate-blueprint", "type": "basic_generator", "x": 5, "y": 0,
			"footprint_width": 1, "footprint_height": 1},
	]).get("ok", true)))
	_check("blueprint_with_invalid_coordinates_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "bad-blueprint", "type": "power_conduit", "x": "0", "y": 0,
			"state": "blueprint", "footprint_width": 1, "footprint_height": 1},
	]).get("ok", true)))
	_check("non_string_building_state_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "boolean-state", "type": "basic_generator", "x": 0, "y": 0,
			"state": true},
	]).get("ok", true)))
	_check("unknown_building_state_rejected", not bool(PowerGridScript.evaluate_records([
		{"id": "unknown-state", "type": "basic_generator", "x": 0, "y": 0,
			"state": "finished"},
	]).get("ok", true)))


func _check_four_direction_network() -> void:
	var records: Array = [
		_record("generator", "basic_generator", 1, 0, 12),
		_record("hub", "power_conduit", 1, 1, 0, 0, true),
		_record("east", "underground_scanner", 2, 1, 0, 4),
		_record("west", "underground_scanner", 0, 1, 0, 4),
		_record("south", "deep_driller", 1, 2, 0, 4),
	]
	var result: Dictionary = PowerGridScript.evaluate_records(records)
	_check("four_direction_network_valid", bool(result.get("ok", false)))
	_check("four_direction_network_is_one_component", int(result.get("component_count", 0)) == 1)
	_check("four_direction_network_exact_supply", int(result.get("total_supply", -1)) == int(result.get("total_demand", -2)))
	_check("four_direction_network_powers_all_devices", int(result.get("powered_devices", 0)) == 3 and int(result.get("unpowered_devices", -1)) == 0)
	_check("four_direction_east_powered", PowerGridScript.building_is_powered(result, "east"))
	_check("four_direction_west_powered", PowerGridScript.building_is_powered(result, "west"))
	_check("four_direction_south_powered", PowerGridScript.building_is_powered(result, "south"))


func _check_isolated_network() -> void:
	var result: Dictionary = PowerGridScript.evaluate_records([
		_record("generator", "basic_generator", 0, 0, 8),
		_record("isolated", "underground_scanner", 10, 10, 0, 1),
	])
	_check("isolated_network_splits_components", int(result.get("component_count", 0)) == 2)
	_check("isolated_consumer_unpowered", not PowerGridScript.building_is_powered(result, "isolated"))
	_check("isolated_network_counts_unpowered_device", int(result.get("unpowered_devices", 0)) == 1)


func _check_capacity_boundary() -> void:
	var equal_capacity: Dictionary = PowerGridScript.evaluate_records([
		_record("generator", "basic_generator", 0, 0, 5),
		_record("consumer", "underground_scanner", 1, 0, 0, 5),
	])
	var insufficient: Dictionary = PowerGridScript.evaluate_records([
		_record("generator", "basic_generator", 0, 0, 4),
		_record("consumer", "underground_scanner", 1, 0, 0, 5),
	])
	_check("exact_supply_demand_boundary_powers", PowerGridScript.building_is_powered(equal_capacity, "consumer"))
	_check("insufficient_capacity_does_not_power", not PowerGridScript.building_is_powered(insufficient, "consumer"))


func _check_overlap_rejected() -> void:
	var result: Dictionary = PowerGridScript.evaluate_records([
		_record("one", "basic_generator", 0, 0, 4),
		_record("two", "power_conduit", 0, 0, 0, 0, true),
	])
	_check("overlapping_footprints_rejected", not bool(result.get("ok", true)))
	_check("overlap_has_clear_error", str(result.get("error", "")).contains("overlap"))


func _check_deterministic_result() -> void:
	var records: Array = [
		_record("z_generator", "basic_generator", -2, 0, 7),
		_record("a_conduit", "power_conduit", -1, 0, 0, 0, true),
		_record("m_scanner", "underground_scanner", 0, 0, 0, 6),
	]
	var first: Dictionary = PowerGridScript.evaluate_records(records)
	var second: Dictionary = PowerGridScript.evaluate_records(records)
	_check("repeated_evaluation_is_deterministic", JSON.stringify(first) == JSON.stringify(second))
