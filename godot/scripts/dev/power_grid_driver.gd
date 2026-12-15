extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const PowerGridScript = preload("res://scripts/world/power_grid.gd")


class PowerGridColonyStub:
	extends RefCounted

	var _buildings: Dictionary = {}

	func set_records(records: Array) -> void:
		_buildings.clear()
		for record_v in records:
			var record: Dictionary = record_v as Dictionary
			_buildings[str(record.get("id", ""))] = record.duplicate()

	func building_ids() -> Array:
		var ids: Array = _buildings.keys()
		ids.sort()
		return ids

	func get_building(building_id: String) -> Dictionary:
		return (_buildings.get(building_id, {}) as Dictionary).duplicate()


var _passed: int = 0
var _failed: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_check("empty_records_are_valid",
		PowerGridScript.evaluate_records([]).get("ok", false)
		and int(PowerGridScript.evaluate_records([]).get("component_count", -1)) == 0,
		"empty network has no components")

	_check("current_placeables_have_neutral_power_defaults",
		BuildingTypesScript.power_supply("wood_storage") == 0
		and BuildingTypesScript.power_demand("wood_storage") == 0
		and not BuildingTypesScript.is_power_conduit("wood_storage"),
		"current buildings do not acquire unapproved power values")

	# Adapted from PR #92 to current main: these four prototypes are now
	# registered and placeable with temporary-free rules and fixed prototype
	# metadata, instead of being reserved non-placeable ids.
	_check("prototype_power_devices_match_current_metadata",
		BuildingTypesScript.is_known("basic_generator")
		and BuildingTypesScript.is_known("power_conduit")
		and BuildingTypesScript.is_known("underground_scanner")
		and BuildingTypesScript.is_known("deep_driller")
		and BuildingTypesScript.is_placeable("basic_generator")
		and BuildingTypesScript.is_placeable("power_conduit")
		and BuildingTypesScript.is_placeable("underground_scanner")
		and BuildingTypesScript.is_placeable("deep_driller")
		and BuildingTypesScript.power_supply("basic_generator") == 12
		and BuildingTypesScript.power_demand("underground_scanner") == 6
		and BuildingTypesScript.power_demand("deep_driller") == 8
		and BuildingTypesScript.is_power_conduit("power_conduit"),
		"prototype devices placeable with declared prototype metadata")

	var current_buildings: Dictionary = PowerGridScript.evaluate_records([
		{"id": "building:1", "type": "wood_storage", "x": 0, "y": 0},
		{"id": "building:2", "type": "wood_workshop", "x": 4, "y": 0},
	])
	_check("ordinary_building_records_do_not_need_power_overrides",
		bool(current_buildings.get("ok", false))
		and int(current_buildings.get("component_count", -1)) == 0,
		str(current_buildings))

	var default_conduit: Dictionary = PowerGridScript.evaluate_records([
		{
			"id": "building:default_wire",
			"type": "power_conduit",
			"x": 8,
			"y": 0,
			"footprint_width": 1,
			"footprint_height": 1,
		},
	])
	_check("reserved_conduit_metadata_is_used_without_overrides",
		bool(default_conduit.get("ok", false))
		and int(default_conduit.get("component_count", -1)) == 1
		and int(default_conduit.get("total_supply", -1)) == 0
		and int(default_conduit.get("total_demand", -1)) == 0,
		str(default_conduit))

	var colony_stub := PowerGridColonyStub.new()
	colony_stub.set_records([
		{
			"id": "building:blueprint_wire",
			"type": "power_conduit",
			"x": 0,
			"y": 0,
			"state": "blueprint",
			"footprint_width": 1,
			"footprint_height": 1,
		},
		{
			"id": "building:complete_wire",
			"type": "power_conduit",
			"x": 4,
			"y": 0,
			"state": "complete",
			"footprint_width": 1,
			"footprint_height": 1,
		},
		{
			"id": "building:legacy_complete_wire",
			"type": "power_conduit",
			"x": 8,
			"y": 0,
			"footprint_width": 1,
			"footprint_height": 1,
		},
	])
	var colony_grid: Dictionary = PowerGridScript.evaluate_colony(colony_stub)
	var colony_members: Dictionary = colony_grid.get("building_component", {})
	_check("evaluate_colony_excludes_incomplete_blueprints",
		bool(colony_grid.get("ok", false))
		and int(colony_grid.get("component_count", -1)) == 2
		and not colony_members.has("building:blueprint_wire")
		and colony_members.has("building:complete_wire")
		and colony_members.has("building:legacy_complete_wire"),
		str(colony_grid))

	_check("non_dictionary_record_is_rejected",
		not bool(PowerGridScript.evaluate_records(["not a building"]).get("ok", true)),
		"invalid record type")

	_check("missing_building_id_is_rejected",
		not bool(PowerGridScript.evaluate_records([
			{"type": "wood_storage", "x": 0, "y": 0},
		]).get("ok", true)),
		"empty stable id")

	_check("missing_building_coordinates_are_rejected",
		not bool(PowerGridScript.evaluate_records([
			{"id": "building:no_position", "type": "wood_door"},
		]).get("ok", true)),
		"missing x and y must not silently become origin (0,0)")
	_check("non_integer_building_coordinates_are_rejected",
		not bool(PowerGridScript.evaluate_records([
			{"id": "building:fractional_position", "type": "wood_door", "x": 0.5, "y": 0},
		]).get("ok", true)),
		"world tile coordinates must be integers")
	_check("partial_footprint_override_is_rejected",
		not bool(PowerGridScript.evaluate_records([
			{"id": "building:partial_footprint", "type": "power_conduit",
				"x": 0, "y": 0, "footprint_width": 1},
		]).get("ok", true)),
		"width without height is malformed")
	_check("non_integer_power_override_is_rejected",
		not bool(PowerGridScript.evaluate_records([
			{"id": "building:string_supply", "type": "basic_generator",
				"x": 0, "y": 0, "power_supply": "10"},
		]).get("ok", true)),
		"power values must be numeric integers, not coercible text")

	_check("duplicate_ids_are_rejected_even_without_power",
		not bool(PowerGridScript.evaluate_records([
			{"id": "duplicate", "type": "wood_storage", "x": 0, "y": 0},
			{"id": "duplicate", "type": "wood_door", "x": 4, "y": 0},
		]).get("ok", true)),
		"zero-load records are still validated")

	_check("unknown_building_type_is_rejected",
		not bool(PowerGridScript.evaluate_records([
			{"id": "building:unknown", "type": "castle", "x": 0, "y": 0},
		]).get("ok", true)),
		"unknown type")

	_check("negative_power_value_is_rejected",
		not bool(PowerGridScript.evaluate_records([
			_record("building:negative", "basic_generator", 0, 0, -1, 0, false),
		]).get("ok", true)),
		"negative supply")

	_check("negative_power_demand_is_rejected",
		not bool(PowerGridScript.evaluate_records([
			_record("building:negative_demand", "wood_door", 4, 0, 0, -1, false),
		]).get("ok", true)),
		"negative demand")

	var connected: Dictionary = PowerGridScript.evaluate_records([
		_record("building:generator", "basic_generator", 0, 0, 10, 0, false),
		_record("building:wire", "power_conduit", 1, 0, 0, 0, true),
		_record("building:consumer_a", "wood_door", 2, 0, 0, 4, false),
		_record("building:consumer_b", "wood_door", 3, 0, 0, 6, false),
	])
	_check("four_direction_network_connects_generator_wire_and_devices",
		bool(connected.get("ok", false))
		and int(connected.get("component_count", -1)) == 1
		and int(connected.get("total_supply", -1)) == 10
		and int(connected.get("total_demand", -1)) == 10
		and PowerGridScript.building_is_powered(connected, "building:consumer_a")
		and PowerGridScript.building_is_powered(connected, "building:consumer_b"),
		str(connected))

	var isolated: Dictionary = PowerGridScript.evaluate_records([
		_record("building:g1", "basic_generator", 10, 0, 4, 0, false),
		_record("building:c1", "wood_door", 11, 0, 0, 4, false),
		_record("building:g2", "basic_generator", 30, 0, 3, 0, false),
		_record("building:c2", "wood_door", 31, 0, 0, 3, false),
	])
	_check("isolated_networks_keep_separate_power_budgets",
		bool(isolated.get("ok", false))
		and int(isolated.get("component_count", -1)) == 2
		and int((isolated.get("building_component", {}) as Dictionary).get("building:g1", -1))
			!= int((isolated.get("building_component", {}) as Dictionary).get("building:g2", -1))
		and PowerGridScript.building_is_powered(isolated, "building:c1")
		and PowerGridScript.building_is_powered(isolated, "building:c2"),
		str(isolated))

	var diagonal_only: Dictionary = PowerGridScript.evaluate_records([
		_record("building:diagonal_generator", "basic_generator", 20, 0, 5, 0, false),
		_record("building:diagonal_wire", "power_conduit", 21, 0, 0, 0, true),
		_record("building:diagonal_consumer", "wood_door", 22, 1, 0, 4, false),
	])
	_check("diagonal_touch_does_not_connect",
		bool(diagonal_only.get("ok", false))
		and int(diagonal_only.get("component_count", -1)) == 2
		and not PowerGridScript.building_is_powered(diagonal_only, "building:diagonal_consumer"),
		str(diagonal_only))

	var insufficient: Dictionary = PowerGridScript.evaluate_records([
		_record("building:low_generator", "basic_generator", 40, 0, 5, 0, false),
		_record("building:low_wire", "power_conduit", 41, 0, 0, 0, true),
		_record("building:load_a", "wood_door", 42, 0, 0, 3, false),
		_record("building:load_b", "wood_door", 43, 0, 0, 3, false),
	])
	_check("insufficient_capacity_turns_off_the_whole_component",
		bool(insufficient.get("ok", false))
		and int(insufficient.get("total_supply", -1)) == 5
		and int(insufficient.get("total_demand", -1)) == 6
		and int(insufficient.get("powered_devices", -1)) == 0
		and int(insufficient.get("unpowered_devices", -1)) == 2
		and not PowerGridScript.building_is_powered(insufficient, "building:load_a")
		and not PowerGridScript.building_is_powered(insufficient, "building:load_b"),
		str(insufficient))

	var overlap: Dictionary = PowerGridScript.evaluate_records([
		_record("building:wide", "research_bench", 50, 0, 0, 1, false),
		_record("building:overlap", "wood_door", 51, 0, 0, 1, false),
	])
	_check("overlapping_power_footprints_are_rejected",
		not bool(overlap.get("ok", true))
		and str(overlap.get("error", "")).contains("power footprints overlap"),
		str(overlap))

	var deterministic_rows: Array = [
		_record("building:stable_g", "basic_generator", 60, 0, 8, 0, false),
		_record("building:stable_wire", "power_conduit", 61, 0, 0, 0, true),
		_record("building:stable_c", "wood_door", 62, 0, 0, 8, false),
	]
	var forward: Dictionary = PowerGridScript.evaluate_records(deterministic_rows)
	var reverse: Dictionary = PowerGridScript.evaluate_records([
		deterministic_rows[2], deterministic_rows[1], deterministic_rows[0],
	])
	_check("result_is_independent_of_record_order",
		JSON.stringify(forward) == JSON.stringify(reverse),
		"forward=%s reverse=%s" % [JSON.stringify(forward), JSON.stringify(reverse)])

	var total: int = _passed + _failed
	var ok: bool = total > 0 and _failed == 0
	var exit_code: int = RegressionResultScript.finish(total, _passed, _failed, ok)
	get_tree().quit(exit_code)


func _record(
	building_id: String,
	type_id: String,
	x: int,
	y: int,
	supply: int = 0,
	demand: int = 0,
	conduit: bool = false
) -> Dictionary:
	var record: Dictionary = {
		"id": building_id,
		"type": type_id,
		"x": x,
		"y": y,
		"power_supply": supply,
		"power_demand": demand,
		"conduit": conduit,
	}
	if type_id == "basic_generator" or type_id == "power_conduit":
		record["footprint_width"] = 1
		record["footprint_height"] = 1
	return record


func _check(check_id: String, condition: bool, detail: String) -> void:
	if condition:
		_passed += 1
		print("[PASS] %s %s" % [check_id, detail])
	else:
		_failed += 1
		push_error("[FAIL] %s %s" % [check_id, detail])
