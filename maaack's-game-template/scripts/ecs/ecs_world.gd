class_name ECSWorld
extends RefCounted

## Single facade for all ECS access. Game systems must never call VECS directly.

const SETTING_BACKEND: String = "uf/ecs/backend"
const SNAPSHOT_FORMAT: String = "uf_ecs_snapshot"
const SNAPSHOT_VERSION: int = 1

var _backend: Object = null

func _init(backend_name: String = "") -> void:
	var chosen: String = backend_name
	if chosen.is_empty():
		chosen = str(ProjectSettings.get_setting(SETTING_BACKEND, "vecs"))
	if chosen == "native":
		_backend = load("res://scripts/ecs/native_backend.gd").new()
	else:
		_backend = load("res://scripts/ecs/vecs_backend.gd").new()
		if _backend == null or not _backend.is_available():
			_backend = load("res://scripts/ecs/native_backend.gd").new()

func backend_name() -> String:
	return _backend.backend_name()

func create_entity() -> int:
	return int(_backend.create_entity())

func destroy_entity(id: int) -> bool:
	return bool(_backend.destroy_entity(id))

func set_component(id: int, comp: String, field: String, value: Variant) -> bool:
	return bool(_backend.set_component(id, comp, field, value))

func get_component(id: int, comp: String, field: String) -> Variant:
	return _backend.get_component(id, comp, field)

func query_all_component(comp: String) -> Array:
	return _backend.query_all_component(comp)

func snapshot() -> Dictionary:
	var data: Dictionary = _backend.snapshot()
	data["format"] = SNAPSHOT_FORMAT
	data["version"] = SNAPSHOT_VERSION
	data["backend"] = backend_name()
	return data

func restore(data: Dictionary) -> bool:
	return bool(_backend.restore(data))

func stats() -> Dictionary:
	var result: Dictionary = _backend.stats()
	result["backend"] = backend_name()
	return result

func normalize_snapshot(data: Dictionary) -> String:
	var entities: Array = data.get("entities", [])
	var normalized: Array = []
	for item in entities:
		var entry: Dictionary = item as Dictionary
		var comps: Dictionary = entry.get("components", {})
		var comp_keys: Array = comps.keys()
		comp_keys.sort()
		var fixed: Dictionary = {}
		for key in comp_keys:
			var fields: Dictionary = comps[key]
			var field_keys: Array = fields.keys()
			field_keys.sort()
			var f: Dictionary = {}
			for fk in field_keys:
				f[str(fk)] = JSON.stringify(fields[fk])
			fixed[str(key)] = f
		normalized.append({"id": int(entry.get("id", 0)), "components": fixed})
	normalized.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("id", 0)) < int(b.get("id", 0)))
	return JSON.stringify(normalized)
