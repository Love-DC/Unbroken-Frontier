class_name WorldSave
extends RefCounted

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")

const SAVE_ROOT: String = "user://saves/"
const FORMAT: String = "uf_world"
const VERSION: int = 1
const GENERATOR_VERSION: int = 1

var slot: String = "default"
var _modified: Dictionary = {}

func _init(slot_: String = "default") -> void:
	slot = slot_

func _path() -> String:
	return "%s%s/world.json" % [SAVE_ROOT, slot]

## exploration_data is optional. VERSION stays 1 so legacy saves remain valid:
## the new field is additive and absent on old saves.
func save_world(camera_chunk: Vector2i, world_time: float, ecs_snapshot: Dictionary, modified_chunks: Array, exploration_data: Dictionary = {}) -> bool:
	var dir_ok: bool = DirAccess.make_dir_recursive_absolute("%s%s" % [SAVE_ROOT, slot]) == OK
	if not dir_ok:
		push_error("[WorldSave] cannot create save directory for slot " + slot)
		return false
	for item in modified_chunks:
		if item is Object:
			_modified[str(item.key)] = item
	var data: Dictionary = {
		"format": FORMAT,
		"version": VERSION,
		"generator_version": GENERATOR_VERSION,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"ecs_backend": str(ProjectSettings.get_setting("uf/ecs/backend", "vecs")),
		"camera_chunk": [camera_chunk.x, camera_chunk.y],
		"world_time": world_time,
		"ecs_snapshot": ecs_snapshot,
		"modified_chunks": _serialize_modified(),
		"exploration": exploration_data,
	}
	var f: FileAccess = FileAccess.open(_path(), FileAccess.WRITE)
	if f == null:
		push_error("[WorldSave] cannot open %s, error=%d" % [_path(), FileAccess.get_open_error()])
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true

func load_world() -> Dictionary:
	if not FileAccess.file_exists(_path()):
		return {"ok": false, "error": "save file missing: " + _path()}
	var f: FileAccess = FileAccess.open(_path(), FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "cannot open save file"}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "save file is not valid JSON"}
	var data: Dictionary = parsed as Dictionary
	if str(data.get("format", "")) != FORMAT:
		return {"ok": false, "error": "unknown save format"}
	var version: int = int(data.get("version", -1))
	if version != VERSION:
		return {"ok": false, "error": "version mismatch: %d (expected %d)" % [version, VERSION]}
	_modified.clear()
	for item in (data.get("modified_chunks", []) as Array):
		var chunk: Object = ChunkDataScript.new()
		if chunk.call("deserialize", item):
			_modified[str(chunk.key)] = chunk
	# Legacy saves have no exploration field; default to empty so callers can
	# deserialize without a special case. Missing/invalid values never crash.
	var legacy_exploration: bool = not data.has("exploration")
	var exploration_v: Variant = data.get("exploration", null)
	if not (exploration_v is Dictionary):
		exploration_v = {}
	data["exploration"] = exploration_v
	data["legacy_exploration"] = legacy_exploration
	data["ok"] = true
	return data

func has_modified_chunk(key: String) -> bool:
	return _modified.has(key)

func load_modified_chunk(key: String) -> Object:
	return _modified.get(key, null)

func save_modified_chunk(data: Object) -> bool:
	if data == null:
		return false
	_modified[str(data.key)] = data
	return true

func modified_chunk_count() -> int:
	return _modified.size()

func _serialize_modified() -> Array:
	var result: Array = []
	var keys: Array = _modified.keys()
	keys.sort()
	for key in keys:
		result.append(_modified[key].call("serialize"))
	return result
