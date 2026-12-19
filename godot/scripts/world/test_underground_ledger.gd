extends SceneTree

const Ledger = preload("res://scripts/world/underground_ledger.gd")
const Geology = preload("res://scripts/world/underground_geology.gd")
const Architect = preload("res://scripts/world/architect_mode.gd")

class DrillPreviewColony extends RefCounted:
	var ledger := Ledger.new()

	func can_place(_type: String, _origin: Vector2i) -> Dictionary:
		return {"ok": true}

	func deposit_count() -> int:
		return ledger.count()

	func underground_target(origin: Vector2i) -> Dictionary:
		return ledger.nearest(origin)
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const SEED: int = 20261130
var checks: int = 0
var failures: int = 0
var produced: int = 0

func _initialize() -> void:
	var ledger := Ledger.new()
	var same := Ledger.new()
	var origin := Vector2i(-2, 3)
	_check("unknown_deposits_are_invisible", ledger.nearest(origin).is_empty())
	_check("unknown_ground_has_no_discovered_cell", ledger.discovered_cell_at(origin).is_empty())
	var a: Dictionary = ledger.discover(SEED, "building:1", origin)
	_check("first_discovery", not a.is_empty() and ledger.count() == 1)
	if a.is_empty():
		_finish()
		return
	_check("deterministic_candidate", a == same.discover(SEED, "building:1", origin))
	var b: Dictionary = ledger.discover(SEED, "building:1", origin)
	var c: Dictionary = ledger.discover(SEED, "building:2", origin)
	_check("fixed_scanner_repeats", not b.is_empty() and b.get("id") != a.get("id"))
	_check("separate_scanner_sequence", not c.is_empty() and ledger.next_index("building:1") == 2 and ledger.next_index("building:2") == 1)
	var tiles: Dictionary = {}
	var unique: bool = true
	for row in ledger.deposits():
		for cell in row["cells"]:
			var tile := Vector2i(int(cell["x"]), int(cell["y"]))
			if tiles.has(tile):
				unique = false
			tiles[tile] = true
	_check("historical_footprints_do_not_overlap", unique)
	var cell: Dictionary = a["cells"][0]
	var drill := Vector2i(int(cell["x"]), int(cell["y"]))
	var before: Dictionary = ledger.serialize()
	var known := ledger.discovered_cell_at(drill)
	_check("discovered_cell_reports_type_and_exact_tile_reserve",
		known == {"ore_id": int(a["ore_id"]), "remaining": int(cell["remaining"])}
		and ledger.serialize() == before)
	known["remaining"] = -25
	_check("editing_discovered_cell_observation_cannot_change_ledger",
		ledger.discovered_cell_at(drill).remaining == int(cell["remaining"]))
	_check("failed_output_does_not_debit", ledger.extract_one(drill, func(_item: String, _count: int) -> bool: return false).is_empty() and ledger.serialize() == before)
	var remaining_before: int = _remaining(ledger)
	var result: Dictionary = ledger.extract_one(drill, _write)
	_check("successful_output_debits_once", not result.is_empty() and produced == 1 and _remaining(ledger) == remaining_before - 1)
	_check("discovered_cell_observes_current_reserve",
		ledger.discovered_cell_at(drill).remaining == int(cell["remaining"]) - 1)
	var restored := Ledger.new()
	var wire: Variant = JSON.parse_string(JSON.stringify(ledger.serialize()))
	_check("json_roundtrip", restored.deserialize(wire) and restored.serialize() == ledger.serialize())
	var fractional: Dictionary = wire.duplicate(true)
	fractional.deposits[0].cells[0].remaining = 0.5
	_check("fractional_reserve_rejected", not restored.deserialize(fractional)
		and restored.serialize() == ledger.serialize())
	var next_before: int = restored.next_index("building:1")
	var next_row: Dictionary = restored.discover(SEED, "building:1", origin)
	_check("restored_scanner_continues", not next_row.is_empty() and int(next_row.get("index", -1)) == next_before)
	var isolated := Ledger.new()
	var one: Dictionary = isolated.discover(SEED, "building:3", origin)
	if not one.is_empty():
		var first: Dictionary = one["cells"][0]
		var at := Vector2i(int(first["x"]), int(first["y"]))
		var n: int = 4 * Geology.CELL_RESERVE
		for i in range(n):
			isolated.extract_one(at, _write)
		_check("finite_reserve_exhausted", _remaining(isolated) == 0 and isolated.nearest(at).is_empty())
		_check("depleted_discovered_cell_reports_zero_without_becoming_mineable",
			isolated.discovered_cell_at(at).remaining == 0 and isolated.nearest(at).is_empty())
		var exhausted := Ledger.new()
		_check("exhausted_save_remains_empty", exhausted.deserialize(JSON.parse_string(JSON.stringify(isolated.serialize()))) and exhausted.nearest(at).is_empty() and exhausted.count() == 1)
		var old_tiles: Dictionary = {}
		for old_cell in one["cells"]:
			old_tiles[Vector2i(int(old_cell["x"]), int(old_cell["y"]))] = true
		var new_row: Dictionary = exhausted.discover(SEED, "building:3", origin)
		var distinct: bool = not new_row.is_empty()
		for new_cell in new_row.get("cells", []):
			distinct = distinct and not old_tiles.has(Vector2i(int(new_cell["x"]), int(new_cell["y"])))
		_check("exhausted_footprint_cannot_respawn", distinct)
	else:
		_check("isolated_discovery", false)
	var corrupt: Dictionary = ledger.serialize()
	corrupt["deposits"][0]["cells"][0]["remaining"] = -1
	var snapshot: Dictionary = restored.serialize()
	_check("invalid_save_keeps_live_ledger", not restored.deserialize(corrupt) and restored.serialize() == snapshot)
	_test_targeted_discovery()
	_test_observation_inspector()
	_test_drill_target()
	_finish()

class NoScanCandidate extends RefCounted:
	func contains_tile(_tile: Vector2i) -> bool:
		return false


func _test_targeted_discovery() -> void:
	var origin := Vector2i(-2, 3)
	var scanner := "building:31"
	var plain := Ledger.new()
	var first := plain.discover(SEED, scanner, origin)
	if first.is_empty():
		_check("valid_test_candidate", false)
		return
	var known_ore := int(first.ore_id)
	var actual := Ledger.new()
	var targeted := actual.discover(SEED, scanner, origin, null, known_ore)
	_check("targeted_deposit_keeps_first_matching_identity_and_terrain", targeted == first)
	var snapshot := actual.serialize()
	_check("no_matching_scan_keeps_existing_deposit_and_counter",
		actual.discover(SEED, scanner, origin, NoScanCandidate.new(), known_ore).is_empty()
		and actual.serialize() == snapshot)
	var following := actual.discover(SEED, scanner, origin)
	_check("general_search_resumes_same_sequence", not following.is_empty()
		and following == plain.discover(SEED, scanner, origin))


func _test_observation_inspector() -> void:
	var previous_locale := TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var ore := {"kind": "ore", "visible": true, "ore_id": 2, "remaining": 3,
		"underground": {"ore_id": 1, "remaining": 6}}
	var both: String = PlayerTextScript.inspection_lines(ore)
	_check("underlying_ore_does_not_replace_surface_ore_inspection",
		both.contains("Copper vein   3 left") and both.contains("Underground deposit: iron ore (6 left in this tile)"))
	_check("hidden_inspection_does_not_show_discovered_ore_type_or_remaining",
		not PlayerTextScript.inspection_lines(ore.merged({"visible": false}, true)).contains("Underground deposit:"))
	_check("no_underground_payload_leaves_surface_only",
		not PlayerTextScript.inspection_lines(ore.merged({"underground": {}}, true)).contains("Underground deposit:"))
	TranslationServer.set_locale(previous_locale)


func _test_drill_target() -> void:
	var previous_locale := TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var colony := DrillPreviewColony.new()
	var architect := Architect.new()
	architect.set_colony(colony)
	var visible := {"target": true, "origin": true}
	if architect.has_method("set_tile_visibility"):
		architect.call("set_tile_visibility", func(tile: Vector2i) -> bool:
			return bool(visible["target"]) if tile.y < 0 else bool(visible["origin"]))
	architect.open_menu()
	architect.choose_type("deep_driller")
	architect.set_origin(Vector2i(-1, 0))
	var empty := architect.status_text()
	_check("unscanned_ground_only_prompts_scanner",
		empty.contains("No deposits discovered") and not empty.contains("Next ore:"))

	# Valid recorded discoveries, two non-overlapping four-cell deposits
	# straddling both candidate positions, with no unscanned geology.
	var rows: Array = []
	for index: int in range(2):
		var cells: Array = []
		var x := -4 if index == 0 else 3
		for i: int in range(4):
			cells.append({"x": x + (i % 2), "y": -2 - int(i / 2.0),
				"initial": Geology.CELL_RESERVE, "remaining": Geology.CELL_RESERVE})
		rows.append({"id": Geology.deposit_id(SEED, "building:1", index),
			"scanner_id": "building:1", "index": index, "seed": SEED,
			"version": Geology.VERSION, "ore_id": 2 - index, "cells": cells})
	_check("two_discovered_ores_load", colony.ledger.deserialize({"deposits": rows, "next": {"building:1": 2}}))
	var before := colony.ledger.serialize()
	_check("left_spot_names_actual_copper_target", architect.status_text().contains("Next ore: copper ore")
		and colony.ledger.nearest(Vector2i(-1, 0)).get("ore_id") == 2)
	architect.set_origin(Vector2i(1, 0))
	_check("right_spot_names_actual_iron_target", architect.status_text().contains("Next ore: iron ore")
		and colony.ledger.nearest(Vector2i(1, 0)).get("ore_id") == 1)
	visible["target"] = false
	_check("fogged_target_keeps_generic_preview", architect.status_text().contains("Discovered ore in range")
		and not architect.status_text().contains("Next ore:"))
	visible["target"] = true
	visible["origin"] = false
	_check("fogged_origin_keeps_generic_preview", not architect.status_text().contains("Next ore:"))
	_check("preview_does_not_debit_or_discover_ore", colony.ledger.serialize() == before)

	var drill := {"kind": "building", "type": "deep_driller", "state": "complete", "visible": true,
		"drill_target_item": "ore.iron", "drill_out_of_ore": false}
	_check("finished_drill_names_current_target", PlayerTextScript.inspection_lines(drill).contains("Next ore: iron ore"))
	_check("hidden_drill_hides_target", not PlayerTextScript.inspection_lines(
		drill.merged({"visible": false}, true)).contains("Next ore:"))
	drill.erase("drill_target_item")
	_check("hidden_target_is_not_reported_as_exhausted", not PlayerTextScript.inspection_lines(drill).contains("No discovered ore"))
	drill["drill_out_of_ore"] = true
	_check("exhausted_still_explains_scan_or_relocate", PlayerTextScript.inspection_lines(drill).contains("Scan or relocate"))

	var extracted := colony.ledger.extract_one(Vector2i(1, 0), _write)
	_check("selected_iron_is_the_real_output", extracted.get("item_id") == "ore.iron")
	TranslationServer.set_locale(previous_locale)


func _remaining(ledger: Object) -> int:
	var total: int = 0
	for row in ledger.deposits():
		for cell in row["cells"]:
			total += int(cell["remaining"])
	return total

func _write(item: String, count: int) -> bool:
	if item not in ["ore.iron", "ore.copper"] or count != 1:
		return false
	produced += count
	return true

func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("[UNDERGROUND_CHECK] %s=%s" % [label, str(ok)])

func _finish() -> void:
	print("[UNDERGROUND_RESULT] checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
