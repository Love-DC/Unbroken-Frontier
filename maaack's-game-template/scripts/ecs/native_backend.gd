class_name NativeBackend
extends RefCounted

## Godot-native fallback. Implements the same interface as VECSBackend.

var _next_id: int = 1
var _entities: Dictionary = {}

func backend_name() -> String:
	return "native"

func create_entity() -> int:
	var id: int = _next_id
	_next_id += 1
	_entities[id] = {}
	return id

func destroy_entity(id: int) -> bool:
	if not _entities.has(id):
		return false
	_entities.erase(id)
	return true

func set_component(id: int, comp: String, field: String, value: Variant) -> bool:
	if not _entities.has(id):
		return false
	if not (_entities[id] as Dictionary).has(comp):
		(_entities[id] as Dictionary)[comp] = {}
	((_entities[id] as Dictionary)[comp] as Dictionary)[field] = value
	return true

func get_component(id: int, comp: String, field: String) -> Variant:
	if not _entities.has(id):
		return null
	var comps: Dictionary = _entities[id]
	if not comps.has(comp):
		return null
	return (comps[comp] as Dictionary).get(field, null)

func query_all_component(comp: String) -> Array:
	var result: Array = []
	for id in _entities.keys():
		if (_entities[id] as Dictionary).has(comp):
			result.append(int(id))
	return result

func snapshot() -> Dictionary:
	var entities: Array = []
	var ids: Array = _entities.keys()
	ids.sort()
	for id in ids:
		entities.append({"id": int(id), "components": (_entities[id] as Dictionary).duplicate(true)})
	return {
		"format": "uf_ecs_snapshot",
		"version": 1,
		"backend": "native",
		"entities": entities,
		"backend_payload": entities,
	}

func restore(data: Dictionary) -> bool:
	_entities.clear()
	var payload: Array = data.get("backend_payload", data.get("entities", []))
	for item in payload:
		var entry: Dictionary = item as Dictionary
		var id: int = int(entry.get("id", 0))
		_entities[id] = (entry.get("components", {}) as Dictionary).duplicate(true)
		if id >= _next_id:
			_next_id = id + 1
	return true

func stats() -> Dictionary:
	var component_count: int = 0
	for id in _entities.keys():
		component_count += (_entities[id] as Dictionary).size()
	return {"entity_count": _entities.size(), "component_count": component_count}
