class_name WorldSave
extends RefCounted

## Slot-scoped world save session (MVP-02A).
##
## Persistence is deliberately split into two phases:
##   1. stage  -- ChunkStreamer hands a modified ChunkData into the in-memory
##                `_modified` dictionary via save_modified_chunk(). No I/O, no
##                dirty-flag change. This is what keeps edits alive while a
##                chunk is queued, cached or evicted.
##   2. commit -- save_world() serialises `_modified` into world.json.
##
## A dirty flag is cleared ONLY after world.json has been written, read back and
## parsed with the expected chunk count. Any failure (directory, open, write,
## rename, verification) keeps `_modified` and every `modified` flag untouched,
## so a later retry writes the same batch again.
##
## One instance == one save slot. Switching slots means switching instances; a
## ChunkStreamer must never keep staging slot A data into a slot B session.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")

const SAVE_ROOT: String = "user://saves/"
const FORMAT: String = "uf_world"
const VERSION: int = 1
const GENERATOR_VERSION: int = 1

var slot: String = "default"
var _modified: Dictionary = {}
var _last_save_ok: bool = false
var _last_save_error: String = ""
var _last_save_path: String = ""
var _last_saved_chunks: int = 0

func _init(slot_: String = "default") -> void:
	slot = slot_

func slot_dir() -> String:
	return "%s%s" % [SAVE_ROOT, slot]

func save_path() -> String:
	return "%s/world.json" % slot_dir()

func has_save_file() -> bool:
	return FileAccess.file_exists(save_path())

## --- Phase 1: staging (memory only) --------------------------------------

## Hand a modified chunk to this session's in-memory dictionary. Returns false
## only for a null/keyless object; staging never touches the disk and never
## clears the dirty flag.
func save_modified_chunk(data: Object) -> bool:
	if data == null:
		return false
	var key: String = str(data.key)
	if key == "":
		return false
	_modified[key] = data
	return true

func stage_chunks(chunks: Array) -> int:
	var staged: int = 0
	for item in chunks:
		if item is Object and save_modified_chunk(item):
			staged += 1
	return staged

func has_modified_chunk(key: String) -> bool:
	return _modified.has(key)

func load_modified_chunk(key: String) -> Object:
	return _modified.get(key, null)

func modified_chunk_count() -> int:
	return _modified.size()

func modified_keys() -> Array:
	var keys: Array = _modified.keys()
	keys.sort()
	return keys

## --- Phase 2: commit to disk ---------------------------------------------

## merge_modified_chunks is optional and only used for callers that already
## hold the objects; staging through save_modified_chunk() before calling is the
## normal path. Returns true only after the file was verified on disk.
func save_world(camera_chunk: Vector2i, world_time: float, ecs_snapshot: Dictionary, merge_modified_chunks: Array = [], exploration_data: Dictionary = {}) -> bool:
	_last_save_ok = false
	_last_save_error = ""
	_last_saved_chunks = 0
	stage_chunks(merge_modified_chunks)

	if DirAccess.make_dir_recursive_absolute(slot_dir()) != OK:
		return _fail("cannot create save directory: " + slot_dir())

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
	var expected_chunks: int = (data["modified_chunks"] as Array).size()
	var text: String = JSON.stringify(data, "  ")
	var final_path: String = save_path()
	var tmp_path: String = final_path + ".tmp"

	var f: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		return _fail("cannot open temp save file (%s), error=%d" % [tmp_path, FileAccess.get_open_error()])
	f.store_string(text)
	f.flush()
	var write_error: int = f.get_error()
	f.close()
	if write_error != OK:
		DirAccess.remove_absolute(tmp_path)
		return _fail("write error %d for %s" % [write_error, tmp_path])

	# Replace atomically so a crash mid-write cannot truncate a good save.
	var rename_error: int = DirAccess.rename_absolute(tmp_path, final_path)
	if rename_error != OK:
		DirAccess.remove_absolute(tmp_path)
		return _fail("cannot replace %s (rename error %d)" % [final_path, rename_error])

	var verified: Dictionary = _verify_written(final_path, expected_chunks)
	if not bool(verified.get("ok", false)):
		return _fail(str(verified.get("error", "write verification failed")))

	# Disk state confirmed: only now is it safe to drop the dirty flags. The
	# objects stay in _modified, so repeated saves still include them.
	for key in _modified.keys():
		(_modified[key] as Object).modified = false

	_last_save_ok = true
	_last_save_path = final_path
	_last_saved_chunks = expected_chunks
	return true

func last_save_ok() -> bool:
	return _last_save_ok

func last_save_error() -> String:
	return _last_save_error

func last_save_path() -> String:
	return _last_save_path

func last_saved_chunks() -> int:
	return _last_saved_chunks

func _fail(message: String) -> bool:
	_last_save_ok = false
	_last_save_error = message
	push_error("[WorldSave:" + slot + "] " + message)
	return false

## Re-open the file we just wrote and check it parses with the expected shape.
## "save_world() was called" is not treated as "the save succeeded".
func _verify_written(path: String, expected_chunks: int) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "saved file cannot be reopened (%s), error=%d" % [path, FileAccess.get_open_error()]}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "saved file is not valid JSON: " + path}
	var d: Dictionary = parsed as Dictionary
	if str(d.get("format", "")) != FORMAT:
		return {"ok": false, "error": "saved file lost its format marker"}
	if int(d.get("version", -1)) != VERSION:
		return {"ok": false, "error": "saved file has an unexpected version"}
	var chunks: Array = d.get("modified_chunks", [])
	if chunks.size() != expected_chunks:
		return {"ok": false, "error": "saved chunk count %d != expected %d" % [chunks.size(), expected_chunks]}
	return {"ok": true}

## --- Load -----------------------------------------------------------------

## Shared failure shape for load_world(). Load failures are loud on purpose: a
## caller that ignores `ok` is exactly how a broken save gets overwritten.
func _load_fail(message: String) -> Dictionary:
	push_error("[WorldSave:%s] load failed: %s" % [slot, message])
	return {"ok": false, "error": message}

## VERSION stays 1 and exploration stays optional so MVP-01 saves keep loading.
## generator_version is now mandatory: a missing or mismatching value means the
## terrain algorithm cannot be assumed compatible, so the load fails loudly
## instead of silently producing a wrong world.
func load_world() -> Dictionary:
	if not FileAccess.file_exists(save_path()):
		return _load_fail("save file missing: " + save_path())
	var f: FileAccess = FileAccess.open(save_path(), FileAccess.READ)
	if f == null:
		return _load_fail("cannot open save file, error=%d" % FileAccess.get_open_error())
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return _load_fail("save file is not valid JSON")
	var data: Dictionary = parsed as Dictionary
	if str(data.get("format", "")) != FORMAT:
		return _load_fail("unknown save format")
	var version: int = int(data.get("version", -1))
	if version != VERSION:
		return _load_fail("version mismatch: %d (expected %d)" % [version, VERSION])

	if not data.has("generator_version"):
		var missing: Dictionary = _load_fail("missing generator_version: cannot verify terrain compatibility")
		missing["generator_compatible"] = false
		return missing
	var generator_version: int = int(data.get("generator_version", -1))
	if generator_version != GENERATOR_VERSION:
		var stale: Dictionary = _load_fail("generator version mismatch: %d (expected %d)" % [generator_version, GENERATOR_VERSION])
		stale["generator_compatible"] = false
		return stale

	# Every chunk record has to decode. A record that is merely skipped would be
	# regenerated procedurally by the streamer and then dropped from the next
	# save's payload -- the player's edit would disappear without a single error.
	# So: validate into a temporary dictionary and reject the WHOLE load on the
	# first malformed or duplicated record, leaving `_modified` untouched.
	var raw_chunks: Variant = data.get("modified_chunks", null)
	if not (raw_chunks is Array):
		return _load_fail("modified_chunks is not an array (type %d)" % typeof(raw_chunks))
	var decoded: Dictionary = {}
	var entries: Array = raw_chunks as Array
	for i in entries.size():
		var item: Variant = entries[i]
		if not (item is Dictionary):
			return _load_fail("modified_chunks[%d] is not an object (type %d)" % [i, typeof(item)])
		var chunk: Object = ChunkDataScript.new()
		if not bool(chunk.call("deserialize", item)):
			return _load_fail("modified_chunks[%d] does not decode into a %dx%d chunk" % [i, ChunkCoordsScript.CHUNK_SIZE, ChunkCoordsScript.CHUNK_SIZE])
		var key: String = str(chunk.key)
		if key == "":
			return _load_fail("modified_chunks[%d] has an empty key" % i)
		if decoded.has(key):
			return _load_fail("duplicate chunk record: " + key)
		decoded[key] = chunk

	# Validation finished: only now replace the session's in-memory state.
	_modified = decoded
	var restored_chunks: int = decoded.size()

	# Legacy saves have no exploration field; default to empty so callers can
	# deserialize without a special case. Missing/invalid values never crash.
	var legacy_exploration: bool = not data.has("exploration")
	var exploration_v: Variant = data.get("exploration", null)
	if not (exploration_v is Dictionary):
		exploration_v = {}
	data["exploration"] = exploration_v
	data["legacy_exploration"] = legacy_exploration
	data["generator_compatible"] = true
	data["restored_chunks"] = restored_chunks
	data["ok"] = true
	return data

func _serialize_modified() -> Array:
	var result: Array = []
	var keys: Array = _modified.keys()
	keys.sort()
	for key in keys:
		result.append(_modified[key].call("serialize"))
	return result
