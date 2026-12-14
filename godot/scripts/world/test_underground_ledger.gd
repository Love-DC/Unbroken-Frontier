extends SceneTree

const Ledger = preload("res://scripts/world/underground_ledger.gd")
const Geology = preload("res://scripts/world/underground_geology.gd")
const SEED: int = 20261130
var checks: int = 0
var failures: int = 0
var produced: int = 0

func _initialize() -> void:
	var ledger := Ledger.new()
	var same := Ledger.new()
	var origin := Vector2i(-2, 3)
	_check("unknown_deposits_are_invisible", ledger.nearest(origin).is_empty())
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
	_check("failed_output_does_not_debit", ledger.extract_one(drill, func(_item: String, _count: int) -> bool: return false).is_empty() and ledger.serialize() == before)
	var remaining_before: int = _remaining(ledger)
	var result: Dictionary = ledger.extract_one(drill, _write)
	_check("successful_output_debits_once", not result.is_empty() and produced == 1 and _remaining(ledger) == remaining_before - 1)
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
	_finish()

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
