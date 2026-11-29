class_name VECSBackend
extends RefCounted

## VECSBackend uses ONLY APIs verified by Commit 1 runtime probe.
## Every unverified method is guarded with has_method() and returns a clear failure.

var _world: Object = null
var _entities: Dictionary = {}
var _values: Dictionary = {}
var _registered: Dictionary = {}
var _warnings: Array[String] = []

func _init() -> void:
	if Engine.has_singleton("VECS"):
		_world = Engine.get_singleton("VECS")

func is_available() -> bool:
	return _world != null

func backend_name() -> String:
	return "vecs"

func _has(method: String) -> bool:
	return _world != null and _world.has_method(method)

func _warn(text: String) -> void:
	_warnings.append(text)
	push_warning("[VECSBackend] " + text)

func _infer_type(value: Variant) -> String:
	if value is bool:
		return "Bool"
	if value is Vector2:
		return "Vector2"
	if value is Vector2i:
		return "Vector2i"
	if value is Vector3:
		return "Vector3"
	if value is Vector3i:
		return "Vector3i"
	if value is Vector4:
		return "Vector4"
	if value is Vector4i:
		return "Vector4i"
	if value is Color:
		return "Color"
	if value is Quaternion:
		return "Quaternion"
	if value is Basis:
		return "Basis"
	if value is Transform2D:
		return "Transform2D"
	if value is Transform3D:
		return "Transform3D"
	if value is AABB:
		return "AABB"
	if value is Rect2:
		return "Rect2"
	return ""

func _ensure_component(comp: String, field: String, value: Variant) -> bool:
	if _registered.has(comp):
		return true
	if not _has("register_component"):
		_warn("register_component unavailable for " + comp)
		return false
	var type_name: String = _infer_type(value)
	if type_name.is_empty():
		_warn("unsupported field value type for %s.%s: %s" % [comp, field, typeof(value)])
		return false
	var fields: Array = [{"name": field, "type": type_name}]
	var result: Variant = _world.call("register_component", comp, fields)
	if result is bool and bool(result):
		_registered[comp] = true
		return true
	if _has("get_snapshot_data"):
		var snap: Variant = _world.call("get_snapshot_data")
		if snap is Dictionary and (snap as Dictionary).get("components", {}) is Dictionary:
			if ((snap as Dictionary)["components"] as Dictionary).has(comp):
				_registered[comp] = true
				return true
	_warn("register_component failed for %s with type %s" % [comp, type_name])
	return false

func _entity_for(id: int) -> Object:
	if _entities.has(id):
		return _entities[id]
	if _has("entity"):
		var ent: Variant = _world.call("entity", id)
		if ent is Object:
			_entities[id] = ent
			return ent
	return null

func _id_for(ent: Object) -> int:
	if ent != null and ent.has_method("get_id"):
		return int(ent.call("get_id"))
	return -1

func create_entity() -> int:
	if not _has("create_entity"):
		_warn("create_entity unavailable")
		return -1
	var ent: Variant = _world.call("create_entity")
	if not (ent is Object):
		return -1
	var id: int = _id_for(ent as Object)
	if id < 0:
		_warn("VECSEntity.get_id unavailable")
		return -1
	_entities[id] = ent
	_values[id] = {}
	return id

func destroy_entity(id: int) -> bool:
	var ent: Object = _entity_for(id)
	if ent == null:
		return false
	if _has("destroy_entity"):
		_world.call("destroy_entity", ent)
	_entities.erase(id)
	_values.erase(id)
	return true

func set_component(id: int, comp: String, field: String, value: Variant) -> bool:
	if not _ensure_component(comp, field, value):
		return false
	var ent: Object = _entity_for(id)
	if ent == null:
		return false
	if ent.has_method("has_component") and not bool(ent.call("has_component", comp)):
		if ent.has_method("add_component"):
			ent.call("add_component", comp, {})
	if _has("set_field"):
		_world.call("set_field", ent, comp, field, value)
	elif ent.has_method("setf"):
		ent.call("setf", comp, field, value)
	else:
		_warn("no verified field setter")
		return false
	if JSON.stringify(get_component(id, comp, field)) != JSON.stringify(value):
		return false
	if not _values.has(id):
		_values[id] = {}
	if not (_values[id] as Dictionary).has(comp):
		(_values[id] as Dictionary)[comp] = {}
	((_values[id] as Dictionary)[comp] as Dictionary)[field] = value
	return true

func get_component(id: int, comp: String, field: String) -> Variant:
	var ent: Object = _entity_for(id)
	if ent == null:
		return null
	if _has("get_field"):
		var value: Variant = _world.call("get_field", ent, comp, field, null)
		if value != null:
			return value
	if ent.has_method("getf"):
		var value2: Variant = ent.call("getf", comp, field)
		if value2 != null:
			return value2
	if _has("entities_to_data"):
		for item in (_world.call("entities_to_data") as Array):
			var entry: Dictionary = item as Dictionary
			if int(entry.get("id", -1)) != id:
				continue
			var comps: Dictionary = entry.get("components", {})
			if comps.has(comp):
				return (comps[comp] as Dictionary).get(field, null)
	return null

func query_all_component(comp: String) -> Array:
	if not _has("entities_to_data"):
		_warn("entities_to_data unavailable")
		return []
	var result: Array = []
	for item in (_world.call("entities_to_data") as Array):
		var entry: Dictionary = item as Dictionary
		var comps: Dictionary = entry.get("components", {})
		if comps.has(comp):
			result.append(int(entry.get("id", 0)))
	return result

func snapshot() -> Dictionary:
	var entities: Array = []
	var ids: Array = _values.keys()
	ids.sort()
	for id in ids:
		entities.append({"id": int(id), "components": (_values[id] as Dictionary).duplicate(true)})
	var raw_entities: Array = []
	if _has("entities_to_data"):
		raw_entities = _world.call("entities_to_data")
	var payload: Variant = raw_entities
	if _has("serialize_snapshot_json_string"):
		var text: String = str(_world.call("serialize_snapshot_json_string"))
		var parsed: Variant = JSON.parse_string(text) if text != "" else null
		if parsed != null:
			payload = parsed
	return {
		"format": "uf_ecs_snapshot",
		"version": 1,
		"backend": "vecs",
		"entities": entities,
		"backend_payload": payload,
	}

func restore(data: Dictionary) -> bool:
	for id in _entities.keys():
		destroy_entity(int(id))
	if not _has("deserialize_snapshot_json"):
		_warn("deserialize_snapshot_json unavailable")
		return false
	var payload: Variant = data.get("backend_payload", data.get("entities", []))
	var ok: Variant = _world.call("deserialize_snapshot_json", JSON.stringify(payload))
	if not (ok is bool and bool(ok)):
		_warn("deserialize_snapshot_json returned false")
		return false
	if _has("query"):
		var q: Variant = _world.call("query")
		if q is Object and (q as Object).has_method("with_all") and (q as Object).has_method("execute"):
			var builder: Variant = (q as Object).call("with_all", [])
			var entities: Variant = (builder as Object).call("execute") if builder is Object else null
			if entities is Array:
				for ent in (entities as Array):
					if ent is Object:
						var id: int = _id_for(ent as Object)
						if id >= 0:
							_entities[id] = ent
	# VECS JSON deserialization does not restore typed field values; re-apply them
	# through the verified set_field path so the facade snapshot roundtrip is exact.
	for item in (data.get("entities", []) as Array):
		var entry: Dictionary = item as Dictionary
		var id: int = int(entry.get("id", -1))
		var comps: Dictionary = entry.get("components", {})
		for c in comps.keys():
			var fields: Dictionary = comps[c]
			for f in fields.keys():
				set_component(id, str(c), str(f), fields[f])
	return true

func stats() -> Dictionary:
	var result: Dictionary = {}
	if _has("get_debug_stats"):
		result = _world.call("get_debug_stats")
	result["facade_entity_count"] = _entities.size()
	result["warnings"] = _warnings.duplicate()
	return result
