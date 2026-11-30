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
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const SAVE_ROOT: String = "user://saves/"
const FORMAT: String = "uf_world"
## Root save version 2 adds the surface resource channels (MVP-02B).
const VERSION: int = 2
const LEGACY_VERSION: int = 1
## Terrain version is intentionally unchanged by MVP-02B.
const GENERATOR_VERSION: int = 1
const SURFACE_RESOURCE_GENERATOR_VERSION: int = 1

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

	var exploration_payload: Dictionary = _normalize_exploration_for_save(exploration_data)
	if exploration_payload.is_empty():
		return _fail("exploration payload is not a valid %d-version payload" % ExplorationScript.STATE_VERSION)

	if DirAccess.make_dir_recursive_absolute(slot_dir()) != OK:
		return _fail("cannot create save directory: " + slot_dir())

	var data: Dictionary = {
		"format": FORMAT,
		"version": VERSION,
		"generator_version": GENERATOR_VERSION,
		"surface_resource_generator_version": SURFACE_RESOURCE_GENERATOR_VERSION,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"ecs_backend": str(ProjectSettings.get_setting("uf/ecs/backend", "vecs")),
		"camera_chunk": [camera_chunk.x, camera_chunk.y],
		"world_time": world_time,
		"ecs_snapshot": ecs_snapshot,
		"modified_chunks": _serialize_modified(),
		"exploration": exploration_payload,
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
	if int(d.get("surface_resource_generator_version", -1)) != SURFACE_RESOURCE_GENERATOR_VERSION:
		return {"ok": false, "error": "saved file lost its surface resource generator version"}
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


## JSON has one number type, so a version read back from disk is a float even
## when it was written as `2`. Accept an int or an exactly integral float and
## reject everything else: `2.5` must not be truncated into version 2, and a
## string "2" must not sneak past the version gate.
func _is_version_number(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= 0
	if t == TYPE_FLOAT:
		var f: float = float(v)
		return is_finite(f) and f == floor(f) and f >= 0.0 and f <= 4294967296.0
	return false

## Version 2 is the current format. Version 1 (MVP-01/02A) is migrated once, in
## memory: terrain tiles and their edits are preserved, the four resource
## channels are rebuilt from the deterministic generator, and the next save
## writes version 2. Any other version is rejected outright -- no guessing, no
## downgrade, and no "missing array" heuristics.
##
## The exploration payload is validated with a temporary ExplorationState
## BEFORE `_modified` is replaced, so a bad payload fails the whole load while
## the session still holds its previous data.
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
	if not data.has("version"):
		return _load_fail("missing save version")
	if not _is_version_number(data.get("version")):
		return _load_fail("save version is not an integer")
	var version: int = int(data.get("version"))
	if version != LEGACY_VERSION and version != VERSION:
		return _load_fail("unsupported save version: %d (supported: %d, %d)" % [version, LEGACY_VERSION, VERSION])

	if not data.has("generator_version"):
		var missing: Dictionary = _load_fail("missing generator_version: cannot verify terrain compatibility")
		missing["generator_compatible"] = false
		return missing
	if not _is_version_number(data.get("generator_version")):
		var bad_generator: Dictionary = _load_fail("generator_version is not an integer: cannot verify terrain compatibility")
		bad_generator["generator_compatible"] = false
		return bad_generator
	var generator_version: int = int(data.get("generator_version", -1))
	if generator_version != GENERATOR_VERSION:
		var stale: Dictionary = _load_fail("generator version mismatch: %d (expected %d)" % [generator_version, GENERATOR_VERSION])
		stale["generator_compatible"] = false
		return stale

	# Version 2 has its own mandatory surface-resource version, separate from
	# the terrain version. A version 2 file without it is corruption, never a
	# legacy file: silently rebuilding would resurrect depleted veins.
	if version == VERSION:
		if not data.has("surface_resource_generator_version"):
			return _load_fail("missing surface_resource_generator_version in a version %d save" % VERSION)
		if not _is_version_number(data.get("surface_resource_generator_version")):
			return _load_fail("surface_resource_generator_version is not an integer")
		var surface_version: int = int(data.get("surface_resource_generator_version"))
		if surface_version != SURFACE_RESOURCE_GENERATOR_VERSION:
			return _load_fail("surface resource generator version mismatch: %d (expected %d)" % [surface_version, SURFACE_RESOURCE_GENERATOR_VERSION])

	var exploration_check: Dictionary = _validate_exploration_payload(data, version)
	if not bool(exploration_check.get("ok", false)):
		return _load_fail(str(exploration_check.get("error", "invalid exploration payload")))
	var exploration_payload: Dictionary = exploration_check.get("payload", {})

	# Every chunk record has to decode. A record that is merely skipped would be
	# regenerated procedurally by the streamer and then dropped from the next
	# save's payload -- the player's edit would disappear without a single error.
	var raw_chunks: Variant = data.get("modified_chunks", null)
	if not (raw_chunks is Array):
		return _load_fail("modified_chunks is not an array (type %d)" % typeof(raw_chunks))
	var decoded: Dictionary = {}
	var entries: Array = raw_chunks as Array
	var migrating: bool = version == LEGACY_VERSION
	for i in entries.size():
		var item: Variant = entries[i]
		if not (item is Dictionary):
			return _load_fail("modified_chunks[%d] is not an object (type %d)" % [i, typeof(item)])
		var chunk: Object = ChunkDataScript.new()
		if not bool(chunk.call("deserialize", item, not migrating)):
			if migrating:
				return _load_fail("modified_chunks[%d] does not decode as a version %d record" % [i, LEGACY_VERSION])
			return _load_fail("modified_chunks[%d] does not decode into a %dx%d chunk with resources" % [i, ChunkCoordsScript.CHUNK_SIZE, ChunkCoordsScript.CHUNK_SIZE])
		if migrating:
			# Rebuild only the resource channels that the old record really lacks;
			# the saved terrain tiles and the saved `modified` flag are kept
			# exactly as they were.
			if not (item as Dictionary).has("surface_ore_ids_b64"):
				var generated: Object = ChunkGeneratorScript.generate(chunk.coord)
				chunk.surface_ore_ids = generated.surface_ore_ids
				chunk.surface_ore_remaining = generated.surface_ore_remaining
				chunk.ground_ore_ids = generated.ground_ore_ids
				chunk.ground_ore_counts = generated.ground_ore_counts
		var key: String = str(chunk.key)
		if key == "":
			return _load_fail("modified_chunks[%d] has an empty key" % i)
		if decoded.has(key):
			return _load_fail("duplicate chunk record: " + key)
		decoded[key] = chunk

	# Validation finished: only now replace the session's in-memory state.
	_modified = decoded
	var restored_chunks: int = decoded.size()

	data["exploration"] = exploration_payload
	data["legacy_exploration"] = bool(exploration_check.get("legacy", false))
	data["migrated_from_version"] = LEGACY_VERSION if migrating else 0
	data["surface_resource_generator_version"] = SURFACE_RESOURCE_GENERATOR_VERSION
	data["generator_compatible"] = true
	data["restored_chunks"] = restored_chunks
	data["ok"] = true
	return data


## Strict exploration payload gate.
##
## version 1: the field may be absent (old saves had no exploration at all) or
## an empty object, or a legal version 1 payload of 3-field triples.
## version 2: the field is mandatory and must be a legal version 2 payload.
func _validate_exploration_payload(data: Dictionary, version: int) -> Dictionary:
	var has_payload: bool = data.has("exploration")
	if version == LEGACY_VERSION:
		if not has_payload:
			return {"ok": true, "legacy": true, "payload": {}}
		var raw_legacy: Variant = data.get("exploration")
		if not (raw_legacy is Dictionary):
			return {"ok": false, "error": "exploration is not an object in a version 1 save"}
		var legacy_dict: Dictionary = raw_legacy as Dictionary
		if legacy_dict.is_empty():
			return {"ok": true, "legacy": false, "payload": {}}
		if not _is_version_number(legacy_dict.get("version")) or int(legacy_dict.get("version")) != ExplorationScript.LEGACY_STATE_VERSION:
			return {"ok": false, "error": "version 1 save carries an exploration payload that is not version %d" % ExplorationScript.LEGACY_STATE_VERSION}
		var legacy_probe: Object = ExplorationScript.new()
		if not bool(legacy_probe.call("deserialize", legacy_dict)):
			return {"ok": false, "error": "version 1 exploration payload is invalid"}
		return {"ok": true, "legacy": false, "payload": legacy_dict}

	if not has_payload:
		return {"ok": false, "error": "missing exploration payload in a version %d save" % VERSION}
	var raw: Variant = data.get("exploration")
	if not (raw is Dictionary):
		return {"ok": false, "error": "exploration is not an object"}
	var payload: Dictionary = raw as Dictionary
	if payload.is_empty():
		return {"ok": false, "error": "empty exploration payload in a version %d save" % VERSION}
	if not _is_version_number(payload.get("version")) or int(payload.get("version")) != ExplorationScript.STATE_VERSION:
		return {"ok": false, "error": "exploration version %s != %d" % [str(payload.get("version")), ExplorationScript.STATE_VERSION]}
	var probe: Object = ExplorationScript.new()
	if not bool(probe.call("deserialize", payload)):
		return {"ok": false, "error": "exploration payload is invalid"}
	return {"ok": true, "legacy": false, "payload": payload}


## v2 saves always carry a legal exploration object. A caller without fog data
## gets an empty version 2 payload, and a legacy version 1 payload is migrated
## through ExplorationState so the file never mixes versions.
func _normalize_exploration_for_save(exploration_data: Dictionary) -> Dictionary:
	if exploration_data.is_empty():
		return {"version": ExplorationScript.STATE_VERSION, "cells": []}
	var probe: Object = ExplorationScript.new()
	if not bool(probe.call("deserialize", exploration_data)):
		return {}
	return probe.call("serialize")

func _serialize_modified() -> Array:
	var result: Array = []
	var keys: Array = _modified.keys()
	keys.sort()
	for key in keys:
		result.append(_modified[key].call("serialize"))
	return result
