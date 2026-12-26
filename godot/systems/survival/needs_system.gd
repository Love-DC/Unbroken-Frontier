class_name NeedsSystem
extends RefCounted

const Config = preload("res://systems/survival/need_config.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const RestConfigScript = preload("res://scripts/world/rest_config.gd")
const HealthConfigScript = preload("res://scripts/world/health_config.gd")
const INTERFACE_VERSION: int = 2

var last_error: String = ""
var _defs: Dictionary = {}
var _values: Dictionary = {}
var _complete_roster_pending: Dictionary = {}
# Result of the latest synchronous scalar mutation, not persistent dirty state.
var _last_write_changed: bool = false


func _init(channel_defs: Array = []) -> void:
	var defs: Array = Config.channels() if channel_defs.is_empty() else channel_defs
	for def: Dictionary in defs:
		_defs[str(def["id"])] = def.duplicate(true)
	clear()


func get_interface_version() -> int:
	return INTERFACE_VERSION


func clear() -> void:
	_values.clear()
	for ch in _defs:
		_values[ch] = {}
	_complete_roster_pending.clear()
	_begin_write()


func last_write_changed() -> bool:
	return _last_write_changed


func _begin_write() -> void:
	last_error = ""
	_last_write_changed = false


static func _valid_holder_id(holder: Variant) -> bool:
	if not (holder is String):
		return false
	var id: String = holder
	return id.length() > 0 and id.length() <= 64 and not id.contains("\n") and not id.contains(",")


func value(id: String, ch: String) -> float:
	if not _defs.has(ch):
		return 0.0
	var def: Dictionary = _defs[ch]
	var ledger: Dictionary = _values[ch]
	return clampf(float(ledger.get(id, def["initial"])), float(def["min"]), float(def["max"]))


func has_value(id: String, ch: String) -> bool:
	return _values.has(ch) and (_values[ch] as Dictionary).has(id)


func holder_ids(ch: String) -> Array:
	var ids: Array = (_values[ch] as Dictionary).keys() if _values.has(ch) else []
	ids.sort()
	return ids


func report_rows(ch: String) -> Array:
	var rows: Array = []
	for id: String in holder_ids(ch):
		rows.append([id, value(id, ch)])
	return rows


func report_dict(ch: String) -> Dictionary:
	var report: Dictionary = {}
	for id: String in holder_ids(ch):
		report[id] = value(id, ch)
	return report


func is_alive(id: String) -> bool:
	return value(id, "health") > HealthConfigScript.MIN_HEALTH


func should_seek_food(id: String) -> bool:
	return value(id, "food") <= FoodConfigScript.SEEK_THRESHOLD


func should_rest(id: String) -> bool:
	return value(id, "energy") <= RestConfigScript.REST_START_THRESHOLD


func should_end_rest(id: String) -> bool:
	return value(id, "energy") >= RestConfigScript.REST_END_THRESHOLD


func ensure_food_values(ids: Array) -> int:
	return _ensure_values(ids, "food")


func ensure_energy_values(ids: Array) -> int:
	return _ensure_values(ids, "energy")


func ensure_health_values(ids: Array) -> int:
	return _ensure_values(ids, "health")


func _ensure_values(ids: Array, ch: String) -> int:
	if not _defs.has(ch):
		return 0
	var ledger: Dictionary = _values[ch]
	var initial: float = float(_defs[ch]["initial"])
	var added: int = 0
	for id_v in ids:
		var id: String = str(id_v)
		if _valid_holder_id(id) and not ledger.has(id):
			ledger[id] = initial
			added += 1
	return added


func validate_holders(known_ids: Array, ch: String) -> String:
	# The existing health adoption path stringifies roster IDs, unlike food
	# and energy. Preserve that distinction along with the first error.
	var known: Dictionary = {}
	if ch == "health":
		for id_v in known_ids:
			known[str(id_v)] = true
	for holder: String in holder_ids(ch):
		var recognized := known.has(holder) if ch == "health" else known_ids.has(holder)
		if not recognized:
			return "%s is recorded for unknown colonist '%s'" % [ch, holder]
	if _complete_roster_pending.has(ch):
		for id_v in known_ids:
			var id: String = str(id_v)
			if not has_value(id, ch):
				return "%s is missing colonist '%s'" % [ch, id]
		_complete_roster_pending.erase(ch)
	return ""


func set_value(id: String, ch: String, raw: float) -> bool:
	_begin_write()
	if not _defs.has(ch):
		return _reject("unknown need channel '%s'" % ch)
	if not _valid_holder_id(id):
		return _reject("%s holder id is invalid" % ch)
	if not has_value(id, ch):
		return _reject("unknown %s holder '%s'" % [ch, id])
	var def: Dictionary = _defs[ch]
	if not _in_bounds(raw, def):
		return _reject("%s value must be a finite number in %s" % [ch, _bounds_label(def)])
	var ledger: Dictionary = _values[ch]
	var before: float = float(ledger[id])
	# Food setters historically ignored approximate no-ops. Energy setters
	# and time-driven steps deliberately use exact equality (issue #49).
	if (ch == "food" and is_equal_approx(before, raw)) or before == raw:
		return true
	ledger[id] = raw
	_last_write_changed = true
	return true


func eat_food(id: String, item: String) -> bool:
	_begin_write()
	var amount: float = FoodConfigScript.restore_for(item)
	if not has_value(id, "food") or amount <= 0.0:
		return false
	return set_value(id, "food", minf(value(id, "food") + amount, FoodConfigScript.MAX_FOOD))


func advance_food(delta: float, living_ids: Variant = null) -> int:
	return advance_decay("food", delta, living_ids)


func advance_decay(ch: String, delta: float, living_ids: Variant = null) -> int:
	if not is_finite(delta) or delta <= 0.0 or not _defs.has(ch):
		return 0
	var living: Dictionary = {}
	if living_ids is Array:
		for id_v in living_ids:
			living[str(id_v)] = true
	var def: Dictionary = _defs[ch]
	var ledger: Dictionary = _values[ch]
	var drain: float = float(def["decay_per_second"]) * delta
	var minimum: float = float(def["min"])
	var maximum: float = float(def["max"])
	var changed: int = 0
	for id in ledger.keys():
		if living_ids is Array and not living.has(str(id)):
			continue
		var before: float = float(ledger[id])
		var after: float = clampf(before - drain, minimum, maximum)
		if after == before:
			continue
		ledger[id] = after
		changed += 1
	return changed


func advance_energy(delta: float, resting_ids: Array = [], living_ids: Variant = null, bed_resting_ids: Array = [],
		sheltered_bed_resting_ids: Array = [], floored_sheltered_bed_resting_ids: Array = []) -> int:
	if not is_finite(delta) or delta <= 0.0:
		return 0
	var resting: Dictionary = {}
	var living: Dictionary = {}
	for id_v in resting_ids:
		resting[str(id_v)] = true
	if living_ids is Array:
		for id_v in living_ids:
			living[str(id_v)] = true
	var ledger: Dictionary = _values["energy"]
	var changed: int = 0
	var drain: float = float(_defs["energy"]["decay_per_second"]) * delta
	var restore: float = RestConfigScript.RESTORE_PER_SIMULATED_SECOND * delta
	for id in ledger.keys():
		if living_ids is Array and not living.has(str(id)):
			continue
		var before: float = float(ledger[id])
		var step: float = restore if resting.has(str(id)) else -drain
		if resting.has(str(id)) and bed_resting_ids.has(str(id)):
			step *= RestConfigScript.BED_RESTORE_MULTIPLIER
			if sheltered_bed_resting_ids.has(str(id)):
				step *= RestConfigScript.SHELTERED_BED_RESTORE_MULTIPLIER
				if floored_sheltered_bed_resting_ids.has(str(id)):
					step *= RestConfigScript.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER
		var after: float = clampf(before + step, RestConfigScript.MIN_ENERGY,
			RestConfigScript.MAX_ENERGY)
		# Exact comparison, deliberately: a 60 fps frame moves energy by ~3e-5,
		# which is_equal_approx() would treat as "no change" and silently drop,
		# leaving the value frozen at whatever a test last assigned.
		if after == before:
			continue
		ledger[id] = after
		changed += 1
	return changed


func apply_damage(id: String, amount: float) -> float:
	_begin_write()
	if not _valid_holder_id(id) or not has_value(id, "health"):
		last_error = "unknown health holder '%s'" % id
		return 0.0
	if not is_finite(amount) or amount <= 0.0:
		last_error = "damage must be a finite positive number"
		return 0.0
	var before: float = value(id, "health")
	if before <= HealthConfigScript.MIN_HEALTH:
		return 0.0
	var after: float = maxf(HealthConfigScript.MIN_HEALTH, before - amount)
	_values["health"][id] = after
	# A valid positive damage event on a living holder writes even if the
	# delta rounds to zero. The caller must not infer dirty from the return.
	_last_write_changed = true
	return before - after


func recover_health(id: String, amount: float) -> float:
	_begin_write()
	if not has_value(id, "health") or not is_alive(id) or not is_finite(amount) or amount <= 0.0:
		return 0.0
	var before: float = value(id, "health")
	var after: float = minf(HealthConfigScript.MAX_HEALTH, before + amount)
	if after > before:
		_values["health"][id] = after
		_last_write_changed = true
	return after - before


## Called before food drains. Credit only the portion of the step spent
## starving or with sufficient food to recover.
func advance_survival_health(colonist_id: String, delta: float, resting: bool) -> float:
	_begin_write()
	if not is_finite(delta) or delta <= 0.0 or not has_value(colonist_id, "health") or not is_alive(colonist_id):
		return 0.0
	var food: float = value(colonist_id, "food")
	var drain: float = float(_defs["food"]["decay_per_second"])
	var starved: float = maxf(0.0, delta - food / drain)
	if starved > 0.0:
		return -apply_damage(colonist_id, starved * HealthConfigScript.STARVATION_DAMAGE_PER_HOUR / 3600.0)
	if resting and food > HealthConfigScript.RECOVERY_MIN_FOOD:
		var fed_seconds: float = minf(delta, (food - HealthConfigScript.RECOVERY_MIN_FOOD) / drain)
		return recover_health(colonist_id, fed_seconds * HealthConfigScript.REST_RECOVERY_PER_HOUR / 3600.0)
	return 0.0


func serialize() -> Dictionary:
	var payload: Dictionary = {}
	for ch: String in _defs:
		payload[str(_defs[ch]["payload_key"])] = {"values": report_rows(ch)}
	return payload


func decode(payload: Dictionary, schema_version: int) -> bool:
	_begin_write()
	var decoded: Dictionary = {}
	var pending: Dictionary = {}
	for ch: String in _defs:
		var def: Dictionary = _defs[ch]
		var field: String = str(def["payload_key"])
		var ledger: Dictionary = {}
		decoded[ch] = ledger
		if schema_version < int(def["introduced_schema"]):
			if payload.has(field):
				return _reject("schema_version %d must not carry %s" % [schema_version, field])
			continue
		var obj: Variant = payload.get(field)
		if not (obj is Dictionary):
			return _reject("%s is not an object" % field)
		var rows: Variant = obj.get("values")
		if not (rows is Array):
			return _reject("%s.values is not an array" % field)
		if rows.size() > int(def["max_holders"]):
			return _reject("%s.values count %d exceeds the limit" % [field, rows.size()])
		for i in rows.size():
			var row: Variant = rows[i]
			if not (row is Array):
				return _reject("%s.values[%d] is not an array" % [field, i])
			if ch == "health" and (row.size() != 2 or not _valid_holder_id(row[0])):
				return _reject("%s.values[%d] has an invalid holder row" % [field, i])
			if row.size() != 2:
				return _reject("%s.values[%d] must have two fields" % [field, i])
			if not _valid_holder_id(row[0]):
				return _reject("%s.values[%d] has an invalid holder id" % [field, i])
			var holder: String = row[0]
			if ledger.has(holder):
				return _reject("%s.values repeats holder '%s'" % [field, holder])
			if typeof(row[1]) != TYPE_INT and typeof(row[1]) != TYPE_FLOAT:
				return _reject("%s.values[%d] has a non-numeric value" % [field, i])
			var amount: float = float(row[1])
			if not _in_bounds(amount, def):
				return _reject("%s.values[%d] is outside %s" % [field, i, _bounds_label(def)])
			ledger[holder] = amount
		if bool(def["requires_complete_roster"]):
			pending[ch] = true
	_values = decoded
	_complete_roster_pending = pending
	return true


static func _in_bounds(amount: float, def: Dictionary) -> bool:
	return is_finite(amount) and amount >= float(def["min"]) and amount <= float(def["max"])


static func _bounds_label(def: Dictionary) -> String:
	return "%s..%s" % [str(def["min"]).trim_suffix(".0"), str(def["max"]).trim_suffix(".0")]


func _reject(reason: String) -> bool:
	last_error = reason
	return false
