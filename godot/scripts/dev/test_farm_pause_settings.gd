extends SceneTree

## Issue #1023: one farm square's pause flags must survive the real JSON save
## read-back. JSON turns every number into a float, so a legal integer flag in
## a three-column paused_farms row must be validated as a finite integer before
## it is compared with the legal masks. Two-column rows keep meaning sow-only.
const Settings := preload("res://scripts/world/work_settings.gd")
var total := 0
var passed := 0


func _initialize() -> void:
	run()


func ck(value: bool, label: String, detail: String = "") -> void:
	total += 1
	if value:
		passed += 1
	print("FARM_PAUSE_SETTINGS %s %s%s" % ["PASS" if value else "FAIL", label, (" " + detail) if detail != "" else ""])


func base_settings(tiles: Array) -> Object:
	var settings := Settings.new()
	var profile_id: String = settings.seed_shared_profile("Farmers", ["c1"], {})
	if profile_id.is_empty():
		return null
	for tile: Vector2i in tiles:
		settings.farm_marks[tile] = true
	return settings


func json_roundtrip(value: Variant) -> Variant:
	return JSON.parse_string(JSON.stringify(value))


func accepts_json(payload: Dictionary, tile: Vector2i, other: Vector2i,
		sow: bool, harvest: bool, label: String, canonical: Dictionary = {}) -> bool:
	var parsed: Variant = json_roundtrip(payload)
	var restored := Settings.new()
	var ok: bool = restored.deserialize(parsed)
	var active_sow: bool = restored.farm_pause_active(tile, Settings.FARM_PAUSE_SOW)
	var active_harvest: bool = restored.farm_pause_active(tile, Settings.FARM_PAUSE_HARVEST)
	var expected: Dictionary = payload if canonical.is_empty() else canonical
	var exact: bool = ok and active_sow == sow and active_harvest == harvest \
		and restored.farm_marks.has(tile) and restored.farm_marks.has(other) \
		and not restored.farm_pause_active(other, Settings.FARM_PAUSE_SOW) \
		and not restored.farm_pause_active(other, Settings.FARM_PAUSE_HARVEST) \
		and restored.serialize() == expected
	ck(exact, label, str(restored.last_error) if not ok else str([active_sow, active_harvest]))
	return exact


func rejects(payload: Dictionary, label: String, json_too: bool = true) -> bool:
	var all_rejected := true
	var error := ""
	for candidate in ([payload, json_roundtrip(payload)] if json_too else [payload]):
		var parser := Settings.new()
		var ok: bool = parser.deserialize(candidate)
		error = str(parser.last_error)
		if ok or error != "invalid work_settings.berries.paused_farms: invalid paused farm flags":
			all_rejected = false
	if not all_rejected:
		ck(false, label, error)
	return all_rejected


func run() -> void:
	var tile := Vector2i(12, 10)
	var other := Vector2i(12, 11)
	var base: Object = base_settings([tile, other])
	if base == null:
		ck(false, "fixture profiles seeded")
		finish()
		return

	var clear_payload: Dictionary = base.call("serialize")
	ck(not (clear_payload.berries as Dictionary).has("paused_farms"),
		"no pause omits paused_farms instead of writing a zero flag")
	accepts_json(clear_payload, tile, other, false, false, "no pause survives JSON read-back")

	base.call("set_farm_pause", tile, Settings.FARM_PAUSE_SOW, true)
	var sow_payload: Dictionary = base.call("serialize")
	ck((sow_payload.berries as Dictionary).get("paused_farms") == [[tile.x, tile.y]],
		"sow-only writes the two-coordinate legacy row")
	accepts_json(sow_payload, tile, other, true, false, "sow-only pause survives JSON read-back")

	base.call("set_farm_pause", tile, Settings.FARM_PAUSE_SOW, false)
	base.call("set_farm_pause", tile, Settings.FARM_PAUSE_HARVEST, true)
	var harvest_payload: Dictionary = base.call("serialize")
	var harvest_rows: Array = (harvest_payload.berries as Dictionary).get("paused_farms", [])
	var harvest_json: Variant = json_roundtrip(harvest_payload)
	var harvest_flag: Variant = harvest_json.berries.paused_farms[0][2]
	ck(harvest_rows == [[tile.x, tile.y, Settings.FARM_PAUSE_HARVEST]]
			and typeof(harvest_flag) == TYPE_FLOAT and float(harvest_flag) == 2.0,
		"harvest-only writes flag 2 and JSON reads it back as float 2.0")
	accepts_json(harvest_payload, tile, other, false, true, "harvest-only pause survives JSON read-back")

	base.call("set_farm_pause", tile, Settings.FARM_PAUSE_SOW, true)
	var both_payload: Dictionary = base.call("serialize")
	var both_rows: Array = (both_payload.berries as Dictionary).get("paused_farms", [])
	var both_json: Variant = json_roundtrip(both_payload)
	var both_flag: Variant = both_json.berries.paused_farms[0][2]
	ck(both_rows == [[tile.x, tile.y, Settings.FARM_PAUSE_SOW | Settings.FARM_PAUSE_HARVEST]]
			and typeof(both_flag) == TYPE_FLOAT and float(both_flag) == 3.0,
		"both pauses write flag 3 and JSON reads it back as float 3.0")
	accepts_json(both_payload, tile, other, true, true, "both pauses survive JSON read-back")

	var legacy_row: Dictionary = clear_payload.duplicate(true)
	(legacy_row.berries as Dictionary)["paused_farms"] = [[tile.x, tile.y]]
	accepts_json(legacy_row, tile, other, true, false,
		"two-coordinate row still decodes as sow-only after JSON")

	var explicit_sow: Dictionary = clear_payload.duplicate(true)
	(explicit_sow.berries as Dictionary)["paused_farms"] = [[tile.x, tile.y, 1]]
	accepts_json(explicit_sow, tile, other, true, false,
		"explicit flag 1 normalizes back to the two-coordinate row", sow_payload)

	# Bool/string/float/int illegal values are checked directly and after the
	# actual JSON read-back (which makes every JSON number a float).
	var rejected := 0
	var illegal: Array = [0, -1, 4, 2.5, "2", true, 1.5, 3.000001, 2147483648]
	for value in illegal:
		var bad: Dictionary = clear_payload.duplicate(true)
		(bad.berries as Dictionary)["paused_farms"] = [[tile.x, tile.y, value]]
		rejected += 1 if rejects(bad, "rejects illegal flag %s after JSON" % JSON.stringify(value)) else 0
	for value in [NAN, INF, -INF]:
		var bad: Dictionary = clear_payload.duplicate(true)
		(bad.berries as Dictionary)["paused_farms"] = [[tile.x, tile.y, value]]
		rejected += 1 if rejects(bad, "rejects non-finite flag %s" % str(value), false) else 0
	ck(rejected == illegal.size() + 3,
		"all illegal, fractional, non-finite and unknown flags remain refused", "rejected=%d/%d" % [rejected, illegal.size() + 3])

	var parser := Settings.new()
	var valid_ok: bool = parser.deserialize(sow_payload)
	var bad_payload: Dictionary = clear_payload.duplicate(true)
	(bad_payload.berries as Dictionary)["paused_farms"] = [[tile.x, tile.y, 4]]
	ck(valid_ok and not parser.deserialize(bad_payload)
			and parser.farm_pause_active(tile, Settings.FARM_PAUSE_SOW)
			and not parser.farm_pause_active(tile, Settings.FARM_PAUSE_HARVEST),
		"refused flags do not overwrite previously adopted pause settings", str(parser.last_error))
	finish()


func finish() -> void:
	print("UF_FARM_PAUSE_SETTINGS passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total > 0 else 1)
