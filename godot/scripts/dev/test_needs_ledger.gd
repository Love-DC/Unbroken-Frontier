extends SceneTree
## Validate P0-S1 without a world or controller. --legacy runs the same
## ColonyState assertions against the pre-S1 baseline (3377de5d).

const Colony = preload("res://scripts/world/colony_state.gd")
const Food = preload("res://scripts/world/food_config.gd")
const Rest = preload("res://scripts/world/rest_config.gd")
const Health = preload("res://scripts/world/health_config.gd")
const CHANNELS := ["food", "energy", "health"]
const INTRO := {"food": 4, "energy": 5, "health": 8}
const WIRE := '{"energy":{"values":[["a",61.125],["z",100.0]]},"food":{"values":[["a",37.25],["z",100.0]]},"health":{"values":[["a",77.5],["z",0.0]]}}'

var total := 0
var failed := 0


class RefusingColony extends Colony:
	func eat_food(_colonist_id: String, _item: String) -> bool:
		return false


func _initialize() -> void:
	_ensure_and_set()
	_health_writes()
	_feed()
	_steps()
	_payload_checks()
	if not OS.get_cmdline_user_args().has("--legacy"):
		_system_checks()
	print("[NEEDS_LEDGER_RESULT] total=%d failed=%d ok=%s" % [total, failed, str(failed == 0)])
	quit(0 if failed == 0 else 1)


func _check(ok: bool, label: String) -> void:
	total += 1
	if not ok:
		failed += 1
		print("[NEEDS_LEDGER_FAIL] ", label)


func _ensure_and_set() -> void:
	var c := Colony.new()
	_check(c.food_value("a") == Food.INITIAL_FOOD and c.energy_value("a") == Rest.INITIAL_ENERGY \
		and c.health_value("a") == Health.INITIAL_HEALTH and c.is_alive("a") \
		and c.food_holder_ids().is_empty() and c.energy_holder_ids().is_empty() \
		and c.health_holder_ids().is_empty() and not c.modified, "read defaults do not create rows")
	_check(c.ensure_food_values(["a", "z", "a", "", "a,b", "a\nb", "x".repeat(65)]) == 2 \
		and c.modified and c.energy_holder_ids().is_empty() and c.health_holder_ids().is_empty(),
		"ensure food count and isolation")
	c.modified = false
	_check(c.ensure_food_values(["z", "a"]) == 0 and not c.modified, "ensure food no-op")
	_check(c.ensure_energy_values(["a"]) == 1 and c.modified and c.health_holder_ids().is_empty(),
		"ensure energy while food full")
	c.modified = false
	_check(c.ensure_energy_values(["a", ""]) == 0 and not c.modified, "ensure energy no-op")
	_check(c.ensure_health_values(["a", "z"]) == 2 and c.modified \
		and c.energy_holder_ids() == ["a"], "ensure health count and isolation")
	c.modified = false
	_check(c.ensure_health_values(["z", ""]) == 0 and not c.modified, "ensure health no-op")
	c.set_food_value("a", 50.0)
	c.set_energy_value("a", 50.0)
	c.modified = false
	_check(c.set_food_value("a", 50.000001) and c.food_value("a") == 50.0 and not c.modified,
		"food approximate equality does not dirty")
	_check(c.set_energy_value("a", 50.0) and not c.modified, "energy exact equality does not dirty")
	_check(c.set_energy_value("a", 50.000001) and c.energy_value("a") == 50.000001 \
		and c.modified, "energy sub-epsilon change does dirty")
	for ch in ["food", "energy"]:
		var setter := "set_%s_value" % ch
		c.modified = false
		_check(not c.call(setter, "", 2.0) and c.last_error == "%s holder id is invalid" % ch \
			and not c.modified, ch + " invalid ID")
		_check(not c.call(setter, "ghost", 2.0) and c.last_error == "unknown %s holder 'ghost'" % ch \
			and not c.modified, ch + " unknown holder")
		_check(not c.call(setter, "a", INF) and c.last_error == "%s value must be a finite number in 0..100" % ch \
			and not c.modified, ch + " non-finite")
	c.set_food_value("a", 100.0)
	c.modified = false
	_check(c.eat_one_berry("a") and c.food_value("a") == 100.0 and not c.modified, "full eating success no dirty")


func _health_writes() -> void:
	var c := Colony.new()
	c.ensure_health_values(["live", "dead"])
	c.apply_damage("dead", 100.0)
	c.modified = false
	_check(c.apply_damage("absent", 1.0) == 0.0 and c.last_error == "unknown health holder 'absent'" \
		and not c.modified, "unknown damage")
	_check(c.apply_damage("dead", INF) == 0.0 and c.last_error == "damage must be a finite positive number" \
		and not c.modified, "invalid amount check precedes dead check")
	c.last_error = "sentinel"
	_check(c.apply_damage("dead", 1.0) == 0.0 and c.last_error == "sentinel" and not c.modified \
		and not c.is_alive("dead"), "valid damage to dead does not dirty or clear error")
	for pair in [["absent", 1.0], ["dead", 1.0], ["live", -1.0], ["live", NAN], ["live", 1.0]]:
		_check(c.recover_health(pair[0], pair[1]) == 0.0 and c.last_error == "sentinel" \
			and not c.modified, "recover no-op for %s/%s" % [pair[0], pair[1]])
	_check(c.apply_damage("live", 8.0) == 8.0 and c.modified and c.last_error == "sentinel",
		"damage live dirties and preserves error")
	c.modified = false
	_check(c.apply_damage("live", 1e-20) == 0.0 and c.modified and c.last_error == "sentinel",
		"valid live damage dirties even when rounded to zero")
	c.modified = false
	_check(c.recover_health("live", 1.25) == 1.25 and c.modified and c.last_error == "sentinel",
		"recovery dirties only when applied")


func _feed() -> void:
	var c := RefusingColony.new()
	c.ensure_food_values(["r"])
	c.set_food_value("r", 10.0)
	var cargo_id: String = c.add_cargo("d", Food.FOOD_ITEM_ID, 2)["cargo_id"]
	c.modified = false
	_check(not cargo_id.is_empty() and not c.feed_one_carried_food("d", "r", Food.FOOD_ITEM_ID, cargo_id) \
		and c.carried_count("d") == 2 and c.cargo_id_of("d") == cargo_id \
		and c.food_value("r") == 10.0 and not c.modified,
		"forced eat_food refusal leaves donor stack intact")
	var good := Colony.new()
	good.ensure_food_values(["r"])
	good.set_food_value("r", 10.0)
	cargo_id = good.add_cargo("d", Food.FOOD_ITEM_ID, 2)["cargo_id"]
	good.modified = false
	_check(not good.feed_one_carried_food("d", "r", Food.FOOD_ITEM_ID, "stale") \
		and good.carried_count("d") == 2 and not good.modified, "stale cargo token cannot debit")
	_check(good.feed_one_carried_food("d", "r", Food.FOOD_ITEM_ID, cargo_id) and good.modified \
		and good.carried_count("d") == 1 and good.cargo_id_of("d") == cargo_id \
		and good.food_value("r") == 10.0 + Food.restore_for(Food.FOOD_ITEM_ID), "feed commits one item")
	good.modified = false
	_check(good.feed_one_carried_food("d", "r", Food.FOOD_ITEM_ID, cargo_id) and good.modified \
		and good.carried_count("d") == 0 and good.cargo_id_of("d").is_empty(), "final feed retires stack")


func _steps() -> void:
	var c := Colony.new()
	var ids := ["awake", "ground", "bed", "roof", "floor", "excluded"]
	c.ensure_energy_values(ids)
	c.ensure_food_values(ids)
	for id: String in ids:
		c.set_food_value(id, 80.0)
		c.set_energy_value(id, 80.0)
	c.modified = false
	_check(c.advance_food(1.0 / 60.0, "all") == 6 and c.food_value("awake") < 80.0 \
		and c.modified, "food 60fps precision and non-array selects all")
	c.modified = false
	_check(c.advance_energy(1.0 / 60.0, [], "all") == 6 and c.energy_value("awake") < 80.0 \
		and c.modified, "energy 60fps precision and non-array selects all")
	for id: String in ids:
		c.set_energy_value(id, 50.0)
	c.modified = false
	_check(c.advance_energy(1.0, ["ground", "bed", "roof", "floor"], ids.slice(0, 5), \
		["bed", "roof", "floor", "awake"], ["roof", "floor", "ground"], ["floor", "bed"]) == 5 \
		and c.energy_value("excluded") == 50.0 and c.modified, "rest gate and living set")
	var increments := [-Rest.DRAIN_PER_SIMULATED_SECOND, Rest.RESTORE_PER_SIMULATED_SECOND,
		Rest.RESTORE_PER_SIMULATED_SECOND * Rest.BED_RESTORE_MULTIPLIER,
		Rest.RESTORE_PER_SIMULATED_SECOND * Rest.BED_RESTORE_MULTIPLIER * Rest.SHELTERED_BED_RESTORE_MULTIPLIER,
		Rest.RESTORE_PER_SIMULATED_SECOND * Rest.BED_RESTORE_MULTIPLIER * Rest.SHELTERED_BED_RESTORE_MULTIPLIER \
			* Rest.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER]
	for i in increments.size():
		_check(is_equal_approx(c.energy_value(ids[i]), 50.0 + increments[i]), "rest multiplier " + ids[i])
	c.modified = false
	_check(c.advance_food(NAN) == 0 and c.advance_energy(INF) == 0 and c.advance_energy(-1.0) == 0 \
		and c.advance_food(0.0) == 0 and not c.modified, "invalid deltas no-op")
	c.ensure_health_values(["awake"])
	c.set_food_value("awake", 2.0 * Food.DRAIN_PER_SIMULATED_SECOND)
	_check(is_equal_approx(c.advance_survival_health("awake", 5.0, true),
		-3.0 * Health.STARVATION_DAMAGE_PER_HOUR / 3600.0), "health counts only time below zero")
	c.apply_damage("awake", 10.0)
	c.set_food_value("awake", Health.RECOVERY_MIN_FOOD + 2.0 * Food.DRAIN_PER_SIMULATED_SECOND)
	_check(is_equal_approx(c.advance_survival_health("awake", 5.0, true),
		2.0 * Health.REST_RECOVERY_PER_HOUR / 3600.0), "healing counts only time above threshold")


func _wire(payload: Dictionary) -> String:
	return JSON.stringify({"food": payload["food"], "energy": payload["energy"], "health": payload["health"]})


func _rejects(c: Colony, payload: Dictionary, reason: String, original: String) -> void:
	var accepted := c.deserialize(payload)
	_check(not accepted and c.last_error == reason and JSON.stringify(c.serialize()) == original,
		"reject and retain previous state: %s (actual: %s)" % [reason, c.last_error])


func _payload_checks() -> void:
	var c := Colony.new()
	c.ensure_food_values(["z", "a"])
	c.ensure_energy_values(["z", "a"])
	c.ensure_health_values(["z", "a"])
	c.set_food_value("a", 37.25)
	c.set_energy_value("a", 61.125)
	c.apply_damage("a", 22.5)
	c.apply_damage("z", 100.0)
	var payload := c.serialize()
	var wire := _wire(payload)
	print("[NEEDS_LEDGER_WIRE] ", wire)
	_check(wire == WIRE and payload["schema_version"] == 10, "schema10 byte fixture")
	var adopted := Colony.new()
	_check(adopted.deserialize(JSON.parse_string(JSON.stringify(payload))) \
		and _wire(adopted.serialize()) == wire and not adopted.modified, "schema10 JSON round trip")
	var original := JSON.stringify(c.serialize())
	for ch: String in CHANNELS:
		var rows: Array = c.call("%s_report_as_array" % ch)
		rows[0][1] = -42.0
		var report: Dictionary = c.call("%s_report" % ch)
		report["a"] = -43.0
		var holders: Array = c.call("%s_holder_ids" % ch)
		holders.clear()
	var detached := c.serialize()
	detached["energy"]["values"][0][1] = -100.0
	_check(JSON.stringify(c.serialize()) == original, "facade reports/holder lists/serialization are detached")
	for ch: String in CHANNELS:
		var bad := payload.duplicate(true)
		# Previous successful channel decodes should be observably different if
		# the candidate mistakenly installs them before the later rejection.
		bad["food"]["values"][0][1] = 99.0
		bad["energy"]["values"][0][1] = 98.0
		bad.erase(ch)
		_rejects(c, bad, ch + " is not an object", original)
		for variant in [
			[{"values": false}, ch + ".values is not an array"],
			[{"values": [false]}, ch + ".values[0] is not an array"],
			[{"values": [["a"]]}, ch + (".values[0] has an invalid holder row" if ch == "health" else ".values[0] must have two fields")],
			[{"values": [[10, 6]]}, ch + (".values[0] has an invalid holder row" if ch == "health" else ".values[0] has an invalid holder id")],
			[{"values": [["a", 2.0], ["a", 3.0]]}, ch + ".values repeats holder 'a'"],
			[{"values": [["a", false]]}, ch + ".values[0] has a non-numeric value"],
			[{"values": [["a", NAN]]}, ch + ".values[0] is outside 0..100"],
			[{"values": [["a", 100.01]]}, ch + ".values[0] is outside 0..100"],
		]:
			bad[ch] = variant[0]
			_rejects(c, bad, variant[1], original)
		var oversized: Array = []
		for i in range(65):
			oversized.append(["id%d" % i, 0.0])
		bad[ch] = {"values": oversized}
		_rejects(c, bad, ch + ".values count 65 exceeds the limit", original)
	var late := payload.duplicate(true)
	late["food"]["values"][0][1] = 1.0
	late["energy"]["values"][0][1] = 2.0
	late["health"]["values"][0][1] = 3.0
	late["frontier_threats"] = []
	_rejects(c, late, "invalid frontier threat ledger", original)
	late["frontier_threats"] = payload["frontier_threats"]
	late["population"] = [false]
	c.modified = true
	_rejects(c, late, "invalid population record", original)
	_check(c.modified, "late population rejection preserves existing dirty bit")
	for schema in range(1, 10):
		var legacy := payload.duplicate(true)
		legacy["schema_version"] = schema
		legacy.erase("frontier_threats")
		if schema < 2:
			legacy.erase("cargo")
		if schema < 9:
			legacy.erase("scanner_states")
		if schema < 7:
			legacy.erase("production")
		if schema < 6:
			legacy.erase("storage")
		for ch: String in CHANNELS:
			if schema < INTRO[ch]:
				legacy.erase(ch)
		var migrated := Colony.new()
		_check(migrated.deserialize(legacy), "legacy schema %d decodes: %s" % [schema, migrated.last_error])
		for ch: String in CHANNELS:
			_check(migrated.call("%s_holder_ids" % ch) == ([] if schema < INTRO[ch] else ["a", "z"]),
				"%s existing rows at schema %d" % [ch, schema])
			_check(migrated.call("ensure_%s_values" % ch, ["a", "z"]) == (2 if schema < INTRO[ch] else 0),
				"%s migration count at schema %d" % [ch, schema])
			if schema < INTRO[ch]:
				var smuggled := legacy.duplicate(true)
				smuggled[ch] = payload[ch]
				_rejects(c, smuggled, "schema_version %d must not carry %s" % [schema, ch], original)
		_check(migrated.validate_health_holders(["a", "z", "late"]) == (
			"" if schema < 8 else "health is missing colonist 'late'"), "legacy/current roster at schema %d" % schema)
	var missing := payload.duplicate(true)
	missing["health"]["values"] = [["a", 77.5]]
	_check(adopted.deserialize(missing), "health second pass is deferred")
	_check(adopted.validate_health_holders(["b"]) == "health is recorded for unknown colonist 'a'",
		"unknown health holder precedes missing")
	_check(adopted.validate_health_holders(["a", "b"]) == "health is missing colonist 'b'",
		"schema10 missing health row (failure does not clear latch)")
	adopted.ensure_health_values(["b"])
	_check(adopted.validate_health_holders(["a", "b", "c"]) == "health is missing colonist 'c'",
		"ensure does not clear latch")
	_check(adopted.validate_health_holders(["a", "b"]) == "" \
		and adopted.validate_health_holders(["a", "b", "c"]) == "", "only success clears latch")


func _system_checks() -> void:
	# Runtime lookup keeps this exact harness runnable on pre-S1 main via --legacy.
	var system = load("res://systems/survival/needs_system.gd")
	var config = load("res://systems/survival/need_config.gd")
	if system == null or config == null:
		_check(false, "NeedsSystem/NeedConfig missing")
		return
	var defs: Array = config.channels()
	var n = system.new()
	_check(defs.size() == 3 and n.serialize().size() == 3, "exactly three default channels")
	for ch: String in CHANNELS:
		var expected: float = {"food": Food.INITIAL_FOOD, "energy": Rest.INITIAL_ENERGY, \
			"health": Health.INITIAL_HEALTH}[ch]
		_check(n.value("absent", ch) == expected and not n.has_value("absent", ch) \
			and n.holder_ids(ch).is_empty(), ch + " system missing read is not a row")
	_check(n.decode({"food":{"values":[["z", 40.0], ["a", 70.0]]},
		"energy":{"values":[]},"health":{"values":[]}}, 10), "system decode accepts unsorted rows")
	var before := JSON.stringify(n.serialize())
	var ids: Array = n.holder_ids("food")
	ids.reverse()
	var rows: Array = n.report_rows("food")
	rows[0][1] = 111.0
	var report: Dictionary = n.report_dict("food")
	report.erase("a")
	var detached: Dictionary = n.serialize()
	detached["food"]["values"][0].clear()
	_check(JSON.stringify(n.serialize()) == before and n.holder_ids("food") == ["a", "z"],
		"system reports/holder lists/serialization are detached")
	_check(not n.decode({"food":{"values":[["a", 3.0]]},"energy":{"values":[]}}, 10) \
		and n.last_error == "health is not an object" and JSON.stringify(n.serialize()) == before,
		"system decode transactional on late health error")
	defs.append({
		"id":"test", "payload_key":"test_channel", "min":0.0, "max":10.0, "initial":7.0,
		"introduced_schema":10, "max_holders":64, "requires_complete_roster":false,
		"decay_per_second":0.25, "tiers":{}, "life_action":"", "sustained":false,
	})
	var extra = system.new(defs)
	var source: Dictionary = n.serialize()
	source["test_channel"] = {"values":[["a", 4.0]]}
	_check(extra.decode(source, 10) and extra.value("a", "test") == 4.0 \
		and extra.value("absent", "test") == 7.0 and not extra.has_value("absent", "test"),
		"fourth channel decode/get/default")
	_check(extra.validate_holders([], "test") == "test_channel is recorded for unknown colonist 'a'" \
		or extra.validate_holders([], "test") == "test is recorded for unknown colonist 'a'",
		"fourth channel refuses an unknown roster holder")
	_check(extra.validate_holders(["a"], "test") == "" and extra.set_value("a", "test", 8.5) \
		and not extra.set_value("a", "test", 11.0) and extra.value("a", "test") == 8.5 \
		and not extra.set_value("ghost", "test", 5.0), "fourth channel roster and set boundaries")
	_check(extra.advance_decay("test", 2.0, ["a"]) == 1 and extra.value("a", "test") == 8.0 \
		and extra.value("a", "food") == 70.0, "fourth channel decay isolated from built-ins")
	var restored = system.new(defs)
	_check(restored.decode(extra.serialize(), 10) and restored.value("a", "test") == 8.0 \
		and JSON.stringify(restored.serialize()) == JSON.stringify(extra.serialize()) \
		and not n.serialize().has("test_channel") and not Colony.new().serialize().has("test_channel"),
		"fourth channel round trip does not alter production defaults")
