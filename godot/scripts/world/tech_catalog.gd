extends RefCounted
## Standalone schema-1 catalog. The caller owns all parsed data.

const SCHEMA_VERSION: int = 1
const MAX_ID_LENGTH: int = 48
const MAX_WORK_SECONDS: float = 1_000_000.0
const UNLOCK_KINDS: Array = ["buildings", "recipes", "capabilities"]
const MIN_WORK_SECONDS: float = 2.0 * 0.000001
const REQUIRED: Array = ["id", "name", "prereqs", "work_seconds", "facility", "unlocks"]
const OPTIONAL: Array = ["description", "category", "materials", "manual_only", "reward"]


static func parse(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK:
		return _failed("json line %d: %s" % [json.get_error_line(), json.get_error_message()])
	var root: Variant = json.data
	if typeof(root) != TYPE_DICTIONARY or root.size() != 2:
		return _failed("root: expected schema_version and techs")
	var schema: Variant = root.get("schema_version")
	if typeof(schema) not in [TYPE_INT, TYPE_FLOAT] or schema != SCHEMA_VERSION:
		return _failed("schema_version: expected 1")
	var rows: Variant = root.get("techs")
	if typeof(rows) != TYPE_ARRAY:
		return _failed("techs: expected an array")

	var techs: Dictionary = {}
	var names: Dictionary = {}
	var capabilities: Dictionary = {}
	for index in range(rows.size()):
		var row: Variant = rows[index]
		var location := "techs[%d]" % index
		var error := _row_error(row, location)
		if not error.is_empty():
			return _failed(error)
		var id: String = row.id
		if techs.has(id):
			return _failed("%s.id: duplicate %s" % [location, id])
		if names.has(row.name):
			return _failed("%s.name: duplicate %s" % [location, row.name])
		names[row.name] = true
		var normalized_unlocks := _empty_unlocks()
		for kind in UNLOCK_KINDS:
			var entries: Array = row.unlocks[kind].duplicate()
			entries.sort()
			normalized_unlocks[kind] = entries
		for ability in normalized_unlocks.capabilities:
			if capabilities.has(ability):
				return _failed("%s.unlocks.capabilities: duplicate owner for %s" % [location, ability])
			capabilities[ability] = id
		var requirements: Array = row.prereqs.duplicate()
		requirements.sort()
		techs[id] = {
			"id": id, "name": row.name, "description": row.get("description", ""),
			"category": row.get("category", "general"), "prereqs": requirements,
			"work_seconds": float(row.work_seconds), "facility": row.facility, "materials": {},
			"manual_only": row.get("manual_only", false), "reward": row.get("reward", ""),
			"unlocks": normalized_unlocks,
		}

	var order := all_ids(techs)
	var sorted_techs: Dictionary = {}
	var incoming: Dictionary = {}
	var followers: Dictionary = {}
	for id in order:
		sorted_techs[id] = techs[id]
		incoming[id] = techs[id].prereqs.size()
		followers[id] = []
	for id in order:
		for prerequisite in techs[id].prereqs:
			if not techs.has(prerequisite):
				return _failed("%s.prereqs: unknown tech %s" % [id, prerequisite])
			followers[prerequisite].append(id)
	var queue: Array = []
	for id in order:
		if incoming[id] == 0:
			queue.append(id)
	var visited := 0
	while visited < queue.size():
		var id: String = queue[visited]
		visited += 1
		for follower in followers[id]:
			incoming[follower] -= 1
			if incoming[follower] == 0:
				queue.append(follower)
	if visited != order.size():
		for id in order:
			if incoming[id] > 0:
				return _failed("%s.prereqs: blocked by a dependency cycle" % id)
	return {"ok": true, "error": "", "techs": sorted_techs, "order": order}


static func _row_error(row: Variant, location: String) -> String:
	if typeof(row) != TYPE_DICTIONARY:
		return "%s: expected an object" % location
	for key in row:
		if key not in REQUIRED and key not in OPTIONAL:
			return "%s.%s: unknown field" % [location, key]
	for key in REQUIRED:
		if not row.has(key):
			return "%s.%s: required" % [location, key]
	if not _valid_id(row.id, MAX_ID_LENGTH):
		return "%s.id: expected a technology ID" % location
	if not _text_fits(row.name, MAX_ID_LENGTH) or row.name.is_empty() or row.name.strip_edges() != row.name:
		return "%s.name: expected a trimmed nonempty name" % location
	for index in range(row.name.length()):
		var code: int = row.name.unicode_at(index)
		if code < 32 or (code >= 127 and code <= 159):
			return "%s.name: control character" % location
	if not _text_fits(row.get("description", ""), 280):
		return "%s.description: expected text up to 280 characters" % location
	if not _text_fits(row.get("reward", ""), 120):
		return "%s.reward: expected text up to 120 characters" % location
	if not _valid_id(row.get("category", "general"), 24):
		return "%s.category: expected a category ID" % location
	if not _valid_ids(row.prereqs) or row.id in row.prereqs:
		return "%s.prereqs: expected unique non-self technology IDs" % location
	var seconds: Variant = row.work_seconds
	if typeof(seconds) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(seconds)):
		return "%s.work_seconds: expected a finite number" % location
	if seconds <= MIN_WORK_SECONDS or seconds > MAX_WORK_SECONDS:
		return "%s.work_seconds: outside schema-1 bounds" % location
	if not _valid_id(row.facility, MAX_ID_LENGTH):
		return "%s.facility: expected a facility ID" % location
	var materials: Variant = row.get("materials", {})
	if typeof(materials) != TYPE_DICTIONARY or not materials.is_empty():
		return "%s.materials: schema 1 requires an empty object" % location
	if typeof(row.get("manual_only", false)) != TYPE_BOOL:
		return "%s.manual_only: expected a boolean" % location
	var unlocks: Variant = row.unlocks
	if typeof(unlocks) != TYPE_DICTIONARY or unlocks.size() != UNLOCK_KINDS.size():
		return "%s.unlocks: expected buildings, recipes and capabilities" % location
	for kind in UNLOCK_KINDS:
		if not _valid_ids(unlocks.get(kind)):
			return "%s.unlocks.%s: expected unique IDs" % [location, kind]
	if not unlocks.recipes.is_empty():
		return "%s.unlocks.recipes: schema 1 requires an empty array" % location
	for ability in unlocks.capabilities:
		if ability != "plank_reserve":
			return "%s.unlocks.capabilities: unknown capability %s" % [location, ability]
	return ""


static func _text_fits(value: Variant, max_length: int) -> bool:
	return typeof(value) == TYPE_STRING and value.length() <= max_length


static func _valid_id(value: Variant, max_length: int) -> bool:
	if not _text_fits(value, max_length) or value.is_empty():
		return false
	for index in range(value.length()):
		var code: int = value.unicode_at(index)
		var letter := code >= 97 and code <= 122
		var digit := code >= 48 and code <= 57
		if not letter and not (index > 0 and (digit or code == 95)):
			return false
	return true


static func _valid_ids(values: Variant) -> bool:
	if typeof(values) != TYPE_ARRAY:
		return false
	var seen: Dictionary = {}
	for value in values:
		if not _valid_id(value, MAX_ID_LENGTH) or seen.has(value):
			return false
		seen[value] = true
	return true


static func _failed(error: String) -> Dictionary:
	return {"ok": false, "error": error, "techs": {}, "order": []}


static func _empty_unlocks() -> Dictionary:
	return {"buildings": [], "recipes": [], "capabilities": []}


static func is_known(techs: Dictionary, tech_id: String) -> bool:
	return techs.has(tech_id)


static func all_ids(techs: Dictionary) -> Array:
	var ids := techs.keys()
	ids.sort()
	return ids


static func prereqs(techs: Dictionary, tech_id: String) -> Array:
	var ids: Array = techs.get(tech_id, {}).get("prereqs", []).duplicate()
	ids.sort()
	return ids


static func required_seconds(techs: Dictionary, tech_id: String) -> float:
	return techs.get(tech_id, {}).get("work_seconds", 0.0)


static func display_name(techs: Dictionary, tech_id: String) -> String:
	return techs.get(tech_id, {}).get("name", tech_id)


static func description(techs: Dictionary, tech_id: String) -> String:
	return techs.get(tech_id, {}).get("description", "")


static func is_manual_only(techs: Dictionary, tech_id: String) -> bool:
	return techs.get(tech_id, {}).get("manual_only", false)


static func reward_label(techs: Dictionary, tech_id: String) -> String:
	return techs.get(tech_id, {}).get("reward", "")


static func prereqs_met(techs: Dictionary, tech_id: String, unlocked: Dictionary) -> bool:
	if not is_known(techs, tech_id):
		return false
	for requirement in techs[tech_id].prereqs:
		if not unlocked.has(requirement):
			return false
	return true


static func _is_unlocked(unlocked: Dictionary, tech_id: String) -> bool:
	var value: Variant = unlocked.get(tech_id)
	return typeof(value) == TYPE_BOOL and value


static func unlocks_of(techs: Dictionary, tech_id: String) -> Dictionary:
	var result := _empty_unlocks()
	var source: Dictionary = techs.get(tech_id, {}).get("unlocks", {})
	for kind in UNLOCK_KINDS:
		var ids: Array = source.get(kind, []).duplicate()
		ids.sort()
		result[kind] = ids
	return result


static func technologies_unlocking(techs: Dictionary, kind: String, content_id: String) -> Array:
	var ids: Array = []
	if kind not in UNLOCK_KINDS:
		return ids
	for id in all_ids(techs):
		if content_id in techs[id].unlocks[kind]:
			ids.append(id)
	return ids


static func unlocked_content(techs: Dictionary, unlocked: Dictionary) -> Dictionary:
	var result := _empty_unlocks()
	for kind in UNLOCK_KINDS:
		var unique: Dictionary = {}
		for id in techs:
			if _is_unlocked(unlocked, id):
				for content_id in techs[id].unlocks[kind]:
					unique[content_id] = true
		var ids := unique.keys()
		ids.sort()
		result[kind] = ids
	return result


static func validate_unlock_registry(techs: Dictionary, required_tech_by_building: Dictionary,
		capability_tech: Dictionary, recipe_tech: Dictionary = {}) -> Dictionary:
	var snapshots := {"buildings": required_tech_by_building, "recipes": recipe_tech,
		"capabilities": capability_tech}
	for kind in UNLOCK_KINDS:
		var declared: Dictionary = {}
		for id in all_ids(techs):
			for content_id in techs[id].unlocks[kind]:
				if declared.has(content_id):
					return _registry_error(kind, content_id, "multiple declaring technologies")
				declared[content_id] = id
		var snapshot: Dictionary = snapshots[kind]
		for content_id in snapshot:
			var id: Variant = snapshot[content_id]
			if not _valid_id(content_id, MAX_ID_LENGTH) or typeof(id) != TYPE_STRING or not techs.has(id):
				return _registry_error(kind, content_id, "invalid ID or unknown technology")
			if not declared.has(content_id) or declared[content_id] != id:
				return _registry_error(kind, content_id, "does not match catalog declaration")
		for content_id in declared:
			if not snapshot.has(content_id):
				return _registry_error(kind, content_id, "missing from registry")
	return {"ok": true, "error": ""}


static func _registry_error(kind: String, content_id: Variant, error: String) -> Dictionary:
	return {"ok": false, "error": "%s.%s: %s" % [kind, content_id, error]}
