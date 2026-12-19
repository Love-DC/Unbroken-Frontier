class_name PopulationRoster
extends RefCounted

## Persistent identity records, not scene instances. No tick, event spawner or
## population-growth rate lives here. Membership changes must be initiated by
## an explicit accepted world event (a later runtime integration).
var _members: Dictionary = {}
var last_error: String = ""
const MAX_RESIDENT_NAME_LENGTH := 40


static func _valid_text(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty() \
		and value.length() <= 128 and not value.contains("\n") and not value.contains("\r")


func ids() -> Array:
	var result: Array = _members.keys()
	result.sort()
	return result


func member(id: String) -> Dictionary:
	return (_members.get(id, {}) as Dictionary).duplicate(true)


func contains(id: String) -> bool:
	return _members.has(id)


## Explicit, unique identity. Repeated acceptance of the same identity must
## never create a second resident. Founders use their existing stable scene id.
func add_member(id: String, name: String, origin: String, joined_at: float) -> bool:
	if not _valid_text(id) or not _valid_text(name) or not _valid_text(origin) \
		or not is_finite(joined_at) or joined_at < 0.0 or _members.has(id):
		return false
	_members[id] = {"id": id, "name": name, "origin": origin, "joined_at": joined_at}
	return true


## Changing the public name does not replace the identity record.
func rename_member(id: String, value: String) -> bool:
	var name := value.strip_edges()
	if not _members.has(id) or not _valid_text(name) or name.length() > MAX_RESIDENT_NAME_LENGTH:
		return false
	var record: Dictionary = _members[id]
	record["name"] = name
	return true


func serialize() -> Array:
	var rows: Array = []
	for id in ids():
		rows.append(member(str(id)))
	return rows


## Old saves have no registry. The controller migrates their actual scene
## identities after decoding. Malformed explicit registries are not repaired.
func deserialize(rows: Variant) -> bool:
	last_error = ""
	if not rows is Array:
		last_error = "population roster is not an array"
		return false
	var decoded: Dictionary = {}
	for raw in rows:
		if not raw is Dictionary:
			last_error = "invalid population record"
			return false
		var id: Variant = raw.get("id")
		var name: Variant = raw.get("name")
		var origin: Variant = raw.get("origin")
		var joined: Variant = raw.get("joined_at")
		if not _valid_text(id) or not _valid_text(name) or not _valid_text(origin) \
			or typeof(joined) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(joined)) \
			or float(joined) < 0.0 or decoded.has(id):
			last_error = "invalid or repeated population identity"
			return false
		decoded[id] = {"id": id, "name": name, "origin": origin, "joined_at": float(joined)}
	_members = decoded
	return true
