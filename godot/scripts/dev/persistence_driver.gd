extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## MVP-02A chunk persistence regression driver.
##
## Runs inside the real dev scene (real ChunkStreamer + ChunkView + controller)
## and proves that a modified ChunkData survives every lifecycle transition:
## active -> cached -> LRU eviction -> erase queue -> apply queue -> disk.
##
## Every disk assertion reads the real world.json through a NEW WorldSave
## instance; the live session's in-memory dictionary is never used as proof.
##
## Modes (--uf-persist-mode=):
##   full    (default) run the thirteen persistence tests
##   prepare write a modified chunk to the restart slot, then quit
##   verify  (with --uf-autoload-save) prove the modification survived a real
##           process restart, then quit
##   broken-start
##           (with --uf-autoload-save --uf-save-slot=mvp02a_broken_start and
##           --uf-broken-kind=chunk|version|json) prove that a save which cannot
##           be read does not start a world and cannot be overwritten
##
## Test-only hook: controller.set_drain_enabled(false) freezes the unified FIFO
## so a queued erase / queued apply can be observed deterministically. Normal
## gameplay never calls it.

const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")

const REPORT_PATH: String = "user://mvp02a_persistence_report.json"
const RESTART_REPORT_PATH: String = "user://mvp02a_restart_report.json"
const BROKEN_REPORT_PREFIX: String = "user://mvp02a_broken_report_"

const BROKEN_SLOT: String = "mvp02a_broken_start"
const RECOVERED_SLOT: String = "mvp02a_recovered"

const RESTART_SLOT: String = "mvp02a_restart"
const RESTART_CHUNK := Vector2i(0, 0)
const RESTART_LOCAL := Vector2i(10, 10)
const RESTART_TILE_ID: int = 5

const LOAD_FAILED: int = -999
const CHUNK_MISSING: int = -998

var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "os": "", "mode": "", "notes": []}
var _controller: Object = null
var _mode: String = "full"
var _broken_kind: String = "chunk"
var _broken_hash: String = ""
var _broken_size: int = -1


func _ready() -> void:
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-persist-mode="):
			_mode = str(arg.substr(18))
		elif arg.begins_with("--uf-broken-kind="):
			_broken_kind = str(arg.substr(17))
	_report["mode"] = _mode
	_report["broken_kind"] = _broken_kind
	# Child _ready() runs before the root controller's _ready(), so the broken
	# slot can be planted before the autoload path reads it.
	if _mode == "broken-start":
		_prepare_broken_slot()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"prepare":
			await _run_prepare()
		"verify":
			await _run_verify()
		"broken-start":
			await _run_broken_start()
		_:
			await _run_full()


## --- infrastructure -------------------------------------------------------

func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _note(text: String) -> void:
	(_report["notes"] as Array).append(text)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int) -> int:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return i + 1
	return 0


func _world_tile(c: Vector2i, local: Vector2i) -> Vector2i:
	return ChunkCoordsScript.chunk_to_world_origin(c) + local


func _generated_tile(c: Vector2i, local: Vector2i) -> int:
	var t: Vector2i = _world_tile(c, local)
	return ChunkGeneratorScript.tile_id_at_world(t.x, t.y, ChunkCoordsScript.SEED)


func _move_camera_to_chunk(c: Vector2i) -> void:
	var half: int = int(ChunkCoordsScript.CHUNK_SIZE * 0.5)
	var tile := Vector2i(c.x * ChunkCoordsScript.CHUNK_SIZE + half, c.y * ChunkCoordsScript.CHUNK_SIZE + half)
	var cam: Camera2D = _controller.get_node("Camera2D") as Camera2D
	if cam != null:
		cam.global_position = Vector2(
			float(tile.x * ChunkCoordsScript.TILE_SIZE),
			float(tile.y * ChunkCoordsScript.TILE_SIZE)
		)


func _modify(c: Vector2i, local: Vector2i, id: int) -> bool:
	var data: Object = _controller.call("chunk_data", c)
	if data == null:
		return false
	return bool(data.call("set_tile", local, id))


func _chunk_active(c: Vector2i) -> bool:
	return bool(_controller.call("chunk_active", c))


func _chunk_cached(c: Vector2i) -> bool:
	return bool(_controller.call("chunk_cached", c))


func _chunk_erasing(c: Vector2i) -> bool:
	return bool(_controller.call("chunk_erasing", c))


func _chunk_queued_apply(c: Vector2i) -> bool:
	return bool(_controller.call("chunk_queued_apply", c))


func _streams_idle() -> bool:
	var s: Dictionary = _controller.call("get_streamer_stats")
	return int(s.get("op_queue_size", 1)) == 0 and int(s.get("pending_chunks", 1)) == 0


## Read one tile out of the real save file through a brand new WorldSave.
## `last_file_error` keeps the load error for the assertion message: a silent
## LOAD_FAILED tells a reviewer nothing about *why* an untouched slot refused to
## open.
var last_file_error: String = ""

func _file_tile(slot: String, c: Vector2i, local: Vector2i) -> int:
	var ws: Object = WorldSaveScript.new(slot)
	var result: Dictionary = ws.call("load_world")
	if not bool(result.get("ok", false)):
		last_file_error = str(result.get("error", ""))
		return LOAD_FAILED
	last_file_error = ""
	var key: String = ChunkCoordsScript.chunk_key(c)
	if not bool(ws.call("has_modified_chunk", key)):
		return CHUNK_MISSING
	var data: Object = ws.call("load_modified_chunk", key)
	if data == null:
		last_file_error = "chunk %s could not be rebuilt" % key
		return CHUNK_MISSING
	return int(data.call("get_tile", local))


## Chunk keys present in the save file, read through a new WorldSave instance.
func _file_chunk_keys(slot: String) -> Array:
	var ws: Object = WorldSaveScript.new(slot)
	var result: Dictionary = ws.call("load_world")
	if not bool(result.get("ok", false)):
		return []
	return ws.call("modified_keys")


## Raw chunk records of a save file keyed by chunk key. _file_chunk_keys() cannot
## tell a terrain record from an ecology-only (terrain-free) one, and the plant
## layer writes the latter for chunks the player only walked past.
func _file_records(slot: String) -> Dictionary:
	var records: Dictionary = {}
	var f: FileAccess = FileAccess.open("user://saves/%s/world.json" % slot, FileAccess.READ)
	if f == null:
		return records
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return records
	for item in ((parsed as Dictionary).get("modified_chunks", []) as Array):
		if typeof(item) == TYPE_DICTIONARY:
			records[str((item as Dictionary).get("key", ""))] = item
	return records


## A record that carries terrain, i.e. a chunk a player actually edited, as
## opposed to a sparse ecology record whose terrain is regenerated on load.
func _record_has_terrain(record: Variant) -> bool:
	if typeof(record) != TYPE_DICTIONARY:
		return false
	return (record as Dictionary).has("tiles_b64") and not bool((record as Dictionary).get("ecology_only", false))


## Sorted keys of the records that carry terrain.
func _terrain_keys(records: Dictionary) -> Array:
	var keys: Array = []
	for key in records.keys():
		if _record_has_terrain(records[key]):
			keys.append(str(key))
	keys.sort()
	return keys


## True when every record except `keep` is a sparse, terrain-free ecology record.
func _sparse_only_except(records: Dictionary, keep: String) -> bool:
	for key in records.keys():
		if str(key) == keep:
			continue
		if _record_has_terrain(records[key]):
			return false
		if not bool((records[key] as Dictionary).get("ecology_only", false)):
			return false
	return true


func _remove_path(path: String) -> void:
	if DirAccess.dir_exists_absolute(path):
		var dir: DirAccess = DirAccess.open(path)
		if dir != null:
			var names: Array = []
			dir.list_dir_begin()
			var entry: String = dir.get_next()
			while entry != "":
				names.append(entry)
				entry = dir.get_next()
			dir.list_dir_end()
			for name in names:
				_remove_path("%s/%s" % [path, name])
		DirAccess.remove_absolute(path)
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func _clear_slot(slot: String) -> void:
	_remove_path("user://saves/%s" % slot)


## Replace world.json with a directory so the atomic replace cannot succeed.
## DirAccess.make_dir_recursive_absolute() silently returns OK when the target
## already exists as a file (confirmed on Godot 4.7.2), so the file is removed
## and the directory is created with make_dir_absolute() instead.
func _block_save_path(slot: String) -> bool:
	var world_json: String = "user://saves/%s/world.json" % slot
	# make_dir_absolute() needs the parent to exist, and a slot that was never
	# written does not have one yet.
	DirAccess.make_dir_recursive_absolute("user://saves/%s" % slot)
	if FileAccess.file_exists(world_json):
		DirAccess.remove_absolute(world_json)
	if DirAccess.dir_exists_absolute(world_json):
		DirAccess.remove_absolute(world_json)
	if not FileAccess.file_exists(world_json):
		DirAccess.make_dir_absolute(world_json)
	return DirAccess.dir_exists_absolute(world_json) and not FileAccess.file_exists(world_json)


func _unblock_save_path(slot: String) -> void:
	var world_json: String = "user://saves/%s/world.json" % slot
	if DirAccess.dir_exists_absolute(world_json):
		DirAccess.remove_absolute(world_json)


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	return _write_raw_text(slot, JSON.stringify(data, "  "))


func _write_raw_text(slot: String, text: String) -> bool:
	_clear_slot(slot)
	if DirAccess.make_dir_recursive_absolute("user://saves/%s" % slot) != OK:
		return false
	var f: FileAccess = FileAccess.open("user://saves/%s/world.json" % slot, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


## A valid save header, so a failure can only come from the chunk payload.
func _raw_world(chunks: Array) -> Dictionary:
	# A version 1 file predates Issue #34 and Issue #82, so its chunk records
	# cannot carry the tree or fauna channels. Strip both instead of hand-editing
	# every call site: the fixture then looks exactly like something the old
	# build could have written.
	var pre_tree: Array = []
	for item in chunks:
		pre_tree.append(FaunaEcologyScript.strip_fauna_channel(
			TreeEcologyScript.strip_tree_channel(item as Dictionary)))
	return {
		"format": "uf_world",
		"version": 1,
		"generator_version": 1,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"camera_chunk": [0, 0],
		"world_time": 0.0,
		"ecs_snapshot": {},
		"modified_chunks": pre_tree,
	}


func _chunk_record(c: Vector2i, local: Vector2i, id: int) -> Dictionary:
	var data: Object = ChunkDataScript.new(c)
	data.call("set_tile", local, id)
	return data.call("serialize")


## Same payload as _chunk_record(), with the coordinate pair swapped for an
## arbitrary Variant. Used to probe deserialize() without a disk round trip, so
## NaN/INF and out-of-int32 values can be exercised too.
func _deserialize_with_coord(coord_pair: Array) -> bool:
	var record: Dictionary = _chunk_record(Vector2i.ZERO, Vector2i(0, 0), 1)
	record["coord"] = coord_pair
	# The fauna block (Issue #82) repeats the owning chunk coordinate and is
	# checked against `coord` on load. A probe that rewrites `coord` must rewrite
	# that echo too, otherwise it would be measuring the fauna integrity rule
	# instead of the coordinate parsing it exists to exercise.
	var ecology: Variant = record.get("ecology")
	if ecology is Dictionary and (ecology as Dictionary).get("fauna") is Dictionary:
		((ecology as Dictionary)["fauna"] as Dictionary)["origin"] = coord_pair.duplicate()
	var probe: Object = ChunkDataScript.new()
	return bool(probe.call("deserialize", record))


## SHA-256 of the slot's world.json, or a marker when the file is gone. Used to
## prove a refused save really left the original bytes alone.
func _slot_hash(slot: String) -> String:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return "MISSING"
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


## Plant an unreadable save before the controller's _ready() runs the autoload.
func _prepare_broken_slot() -> void:
	_clear_slot(RECOVERED_SLOT)
	var good: Dictionary = _chunk_record(Vector2i(4, 4), Vector2i(1, 1), 6)
	match _broken_kind:
		"version":
			var stale: Dictionary = _raw_world([])
			stale["generator_version"] = 999
			_write_raw_slot(BROKEN_SLOT, stale)
		"json":
			_write_raw_text(BROKEN_SLOT, "{ this file was never valid json")
		_:
			var mixed: Dictionary = _raw_world([
				good,
				{"coord": [5, 4], "tiles_b64": "AAAA", "modified": true},
			])
			_write_raw_slot(BROKEN_SLOT, mixed)
	_broken_hash = _slot_hash(BROKEN_SLOT)
	_broken_size = -1
	var path: String = "user://saves/%s/world.json" % BROKEN_SLOT
	if FileAccess.file_exists(path):
		_broken_size = FileAccess.get_file_as_bytes(path).size()
	_report["broken_slot"] = BROKEN_SLOT
	_report["broken_hash"] = _broken_hash
	_report["broken_size"] = _broken_size


## Bootstrap the slot's session and let the rebind re-apply queue settle.
## After this call a later save_slot(same slot) reuses the same session, so the
## measured save is a pure stage+commit without a slot switch.
func _ensure_session(slot: String) -> bool:
	var ok: bool = bool(_controller.call("save_slot", slot))
	_note("session bootstrap %s ok=%s slot=%s" % [slot, str(ok), str(_controller.call("session_slot"))])
	await _wait_frames(90)
	return ok


## --- full run -------------------------------------------------------------

func _run_full() -> void:
	await _wait_frames(240)
	var initial: Dictionary = _controller.call("get_streamer_stats")
	_check("initial_chunks_loaded", int(initial.get("active_chunks", 0)) > 0, "active=%d" % int(initial.get("active_chunks", 0)))

	await _t1_active_save()
	await _t2_unload_reload()
	await _t3_lru_eviction()
	await _t4_queued_erase_save()
	await _t5_queued_apply_save()
	await _t6_negative_coordinates()
	await _t7_repeated_session()
	await _t8_save_failure()
	_t9_generator_version()
	_t10_legacy_exploration()
	await _t11_slot_isolation()
	await _t12_target_commit_rollback()
	await _t13_strict_load()

	_report["ok"] = _all_checks_ok()
	_write_report(REPORT_PATH)
	_print_summary("MVP02A_PERSISTENCE")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


## 1. Active immediate save: no movement, just edit then save.
func _t1_active_save() -> void:
	const SLOT: String = "mvp02a_active"
	_clear_slot(SLOT)
	var c := Vector2i(1, 1)
	var local := Vector2i(3, 4)
	_move_camera_to_chunk(c)
	await _wait_frames(120)
	await _ensure_session(SLOT)
	_check("t1_chunk_active", _chunk_active(c), "chunk=%s" % str(c))
	var generated: int = _generated_tile(c, local)
	var before: int = int(_controller.call("chunk_tile", c, local))
	_check("t1_tile_edit_applied", _modify(c, local, 5), "before=%d generated=%d" % [before, generated])
	_check("t1_edit_differs_from_generation", before != 5 and generated != 5, "before=%d generated=%d" % [before, generated])
	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("t1_save_ok", saved, str(_controller.call("last_save_error")))
	_check("t1_saved_chunk_count", int(_controller.call("last_saved_chunks")) >= 1, "count=%d" % int(_controller.call("last_saved_chunks")))
	var file_tile: int = _file_tile(SLOT, c, local)
	_check("t1_file_tile_from_new_instance", file_tile == 5, "file_tile=%d expected=5" % file_tile)
	_check("t1_session_holds_chunk", bool(_controller.call("session_has_chunk", c)), "slot=%s" % SLOT)


## 2. Unload then reload: the value must come back from the save file, not from
##    the noise generator.
func _t2_unload_reload() -> void:
	const SLOT: String = "mvp02a_unload"
	_clear_slot(SLOT)
	var c := Vector2i(0, 0)
	var local := Vector2i(6, 7)
	_move_camera_to_chunk(c)
	await _wait_frames(120)
	await _ensure_session(SLOT)
	var generated: int = _generated_tile(c, local)
	_check("t2_chunk_active_before", _chunk_active(c), "chunk=%s" % str(c))
	_check("t2_tile_edit_applied", _modify(c, local, 5), "generated=%d" % generated)
	var unloaded_before: int = int((_controller.call("get_streamer_stats") as Dictionary).get("unloaded", 0))
	_move_camera_to_chunk(Vector2i(40, 40))
	var left_frames: int = await _wait_until(Callable(self, "_t2_left_active_and_cached"), 400)
	var unloaded_after: int = int((_controller.call("get_streamer_stats") as Dictionary).get("unloaded", 0))
	_check("t2_chunk_left_active", not _chunk_active(c), "frames=%d" % left_frames)
	_check("t2_chunk_reached_cache", _chunk_cached(c), "chunk=%s" % str(c))
	_check("t2_unload_counter_increased", unloaded_after > unloaded_before, "before=%d after=%d" % [unloaded_before, unloaded_after])

	_check("t2_save_ok", bool(_controller.call("save_slot", SLOT)), str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("t2_load_world_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("t2_cache_cleared_by_rebind", int(_controller.call("cache_size")) == 0, "cache=%d" % int(_controller.call("cache_size")))
	_check("t2_file_tile_from_new_instance", _file_tile(SLOT, c, local) == 5, "file_tile=%d" % _file_tile(SLOT, c, local))

	_move_camera_to_chunk(c)
	var back_frames: int = await _wait_until(Callable(self, "_t2_back_active"), 400)
	_check("t2_chunk_active_again", _chunk_active(c), "frames=%d" % back_frames)
	var restored: int = int(_controller.call("chunk_tile", c, local))
	_check("t2_active_tile_restored", restored == 5, "restored=%d" % restored)
	_check("t2_value_is_not_regenerated", restored != generated, "restored=%d generated=%d" % [restored, generated])


func _t2_left_active_and_cached() -> bool:
	return not _chunk_active(Vector2i(0, 0)) and _chunk_cached(Vector2i(0, 0))


func _t2_back_active() -> bool:
	return _chunk_active(Vector2i(0, 0))


## 3. LRU eviction: a modified chunk pushed out of the 256-entry cache must
##    still reach the save file.
func _t3_lru_eviction() -> void:
	const SLOT: String = "mvp02a_lru"
	_clear_slot(SLOT)
	var c := Vector2i(0, 0)
	var local := Vector2i(1, 1)
	_move_camera_to_chunk(c)
	await _wait_frames(120)
	await _ensure_session(SLOT)
	var generated: int = _generated_tile(c, local)
	_check("t3_tile_edit_applied", _modify(c, local, 5), "generated=%d" % generated)

	var cached_seen: bool = false
	var steps: int = 0
	for i in range(1, 14):
		_move_camera_to_chunk(Vector2i(i * 4, 0))
		await _wait_until(Callable(self, "_streams_idle"), 240)
		steps = i
		if _chunk_cached(c):
			cached_seen = true
	_check("t3_chunk_was_cached_after_unload", cached_seen, "steps=%d" % steps)
	_check("t3_chunk_evicted_from_cache", not _chunk_cached(c), "cache_size=%d limit=256" % int(_controller.call("cache_size")))
	var eviction: Dictionary = _controller.call("eviction_stats")
	_check("t3_eviction_counter", int(eviction.get("evicted_modified_staged", 0)) >= 1, str(eviction))

	_check("t3_save_ok", bool(_controller.call("save_slot", SLOT)), str(_controller.call("last_save_error")))
	var file_tile: int = _file_tile(SLOT, c, local)
	_check("t3_file_tile_from_new_instance", file_tile == 5, "file_tile=%d expected=5" % file_tile)


## 4. Save while the chunk's erase request is still sitting in the queue.
##    The queue is frozen on purpose so the state is deterministic.
func _t4_queued_erase_save() -> void:
	const SLOT: String = "mvp02a_erase"
	_clear_slot(SLOT)
	var c := Vector2i(2, 2)
	var local := Vector2i(4, 5)
	_move_camera_to_chunk(c)
	await _wait_frames(120)
	await _ensure_session(SLOT)
	_check("t4_chunk_active_before", _chunk_active(c), "chunk=%s" % str(c))
	_check("t4_tile_edit_applied", _modify(c, local, 5), "chunk=%s" % str(c))

	_controller.call("set_drain_enabled", false)
	_move_camera_to_chunk(Vector2i(9, 2))
	await _wait_frames(2)
	_check("t4_erase_queued_before_save", _chunk_erasing(c), "chunk=%s queue=%d" % [str(c), int(_controller.call("queue_size"))])
	_check("t4_chunk_not_active_while_queued", not _chunk_active(c), "chunk=%s" % str(c))

	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_controller.call("set_drain_enabled", true)
	_check("t4_save_ok", saved, str(_controller.call("last_save_error")))
	var file_tile: int = _file_tile(SLOT, c, local)
	_check("t4_file_tile_from_new_instance", file_tile == 5, "file_tile=%d expected=5" % file_tile)
	await _wait_until(Callable(self, "_streams_idle"), 400)


## 5. Save while the chunk's apply request is still queued.
func _t5_queued_apply_save() -> void:
	const SLOT: String = "mvp02a_apply"
	_clear_slot(SLOT)
	var c := Vector2i(3, 3)
	var local := Vector2i(7, 8)
	_move_camera_to_chunk(c)
	await _wait_frames(120)
	await _ensure_session(SLOT)
	_check("t5_tile_edit_applied", _modify(c, local, 5), "chunk=%s" % str(c))

	_move_camera_to_chunk(Vector2i(12, 3))
	await _wait_until(Callable(self, "_t5_cached"), 400)
	_check("t5_chunk_unloaded_to_cache", _chunk_cached(c), "chunk=%s" % str(c))

	_controller.call("set_drain_enabled", false)
	_move_camera_to_chunk(c)
	await _wait_frames(2)
	_check("t5_apply_queued_before_save", _chunk_queued_apply(c), "chunk=%s queue=%d" % [str(c), int(_controller.call("queue_size"))])
	_check("t5_chunk_not_active_yet", not _chunk_active(c), "chunk=%s" % str(c))

	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_controller.call("set_drain_enabled", true)
	_check("t5_save_ok", saved, str(_controller.call("last_save_error")))
	var file_tile: int = _file_tile(SLOT, c, local)
	_check("t5_file_tile_from_new_instance", file_tile == 5, "file_tile=%d expected=5" % file_tile)
	await _wait_until(Callable(self, "_streams_idle"), 400)


func _t5_cached() -> bool:
	return _chunk_cached(Vector2i(3, 3))


## 6. Negative chunk coordinates, end to end.
func _t6_negative_coordinates() -> void:
	const SLOT: String = "mvp02a_negative"
	_clear_slot(SLOT)
	var c := Vector2i(-6, -7)
	var local := Vector2i(5, 6)
	_move_camera_to_chunk(c)
	await _wait_frames(150)
	await _ensure_session(SLOT)
	_check("t6_chunk_is_negative", c.x < 0 and c.y < 0, "chunk=%s" % str(c))
	_check("t6_world_to_chunk_roundtrip", ChunkCoordsScript.world_to_chunk(_world_tile(c, local)) == c, "chunk=%s" % str(c))
	_check("t6_chunk_active", _chunk_active(c), "chunk=%s" % str(c))
	_check("t6_tile_edit_applied", _modify(c, local, 5), "chunk=%s" % str(c))

	_check("t6_save_ok", bool(_controller.call("save_slot", SLOT)), str(_controller.call("last_save_error")))
	_check("t6_file_key_present", _file_chunk_keys(SLOT).has("-6,-7"), str(_file_chunk_keys(SLOT)))
	_check("t6_file_tile_from_new_instance", _file_tile(SLOT, c, local) == 5, "file_tile=%d" % _file_tile(SLOT, c, local))

	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("t6_load_world_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("t6_in_memory_tile_restored", int(_controller.call("chunk_tile", c, local)) == 5, "tile=%d" % int(_controller.call("chunk_tile", c, local)))


## 7. Repeated save / load on one slot must not drop earlier batches.
func _t7_repeated_session() -> void:
	const SLOT: String = "mvp02a_repeat"
	_clear_slot(SLOT)
	_move_camera_to_chunk(Vector2i(1, 1))
	await _wait_frames(120)
	await _ensure_session(SLOT)

	_check("t7_round1_edit", _modify(Vector2i(1, 1), Vector2i(2, 2), 4), "chunk=1,1")
	_check("t7_round1_save", bool(_controller.call("save_slot", SLOT)), str(_controller.call("last_save_error")))
	_check("t7_round2_edit", _modify(Vector2i(2, 1), Vector2i(3, 3), 3), "chunk=2,1")
	_check("t7_round2_save", bool(_controller.call("save_slot", SLOT)), str(_controller.call("last_save_error")))
	var keys_round2: Array = _file_chunk_keys(SLOT)
	_check("t7_round2_file_has_both", keys_round2.has("1,1") and keys_round2.has("2,1"), str(keys_round2))

	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("t7_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("t7_restored_a", int(_controller.call("chunk_tile", Vector2i(1, 1), Vector2i(2, 2))) == 4, "tile")
	_check("t7_restored_b", int(_controller.call("chunk_tile", Vector2i(2, 1), Vector2i(3, 3))) == 3, "tile")

	_check("t7_round3_edit", _modify(Vector2i(3, 1), Vector2i(4, 4), 2), "chunk=3,1")
	_check("t7_round3_save", bool(_controller.call("save_slot", SLOT)), str(_controller.call("last_save_error")))
	var keys_round3: Array = _file_chunk_keys(SLOT)
	_check("t7_round3_file_has_all", keys_round3.has("1,1") and keys_round3.has("2,1") and keys_round3.has("3,1"), str(keys_round3))
	_check("t7_round3_file_tile_a", _file_tile(SLOT, Vector2i(1, 1), Vector2i(2, 2)) == 4, "tile")
	_check("t7_round3_file_tile_c", _file_tile(SLOT, Vector2i(3, 1), Vector2i(4, 4)) == 2, "tile")


## 8. A failing disk write must not drop the pending modification.
func _t8_save_failure() -> void:
	const SLOT: String = "mvp02a_fail"
	_clear_slot(SLOT)
	# Start with no committed digest. Replacing an already committed world.json
	# would exercise stale-writer protection, not the atomic rename failure.
	if not _controller.call("start_new_world", SLOT):
		_check("t8_tile_edit_applied", false, "could not initialize unsaved failure fixture")
		return
	var c := Vector2i(1, 2)
	var local := Vector2i(5, 5)
	_move_camera_to_chunk(c)
	await _wait_frames(120)
	_check("t8_tile_edit_applied", _modify(c, local, 3), "chunk=1,2")

	# Make world.json a directory: the temp file writes fine but the atomic
	# replace cannot succeed, which is a genuine filesystem failure.
	var blocked: bool = _block_save_path(SLOT)
	_check("t8_failure_target_created", blocked, "world.json is a directory")
	print("[EXPECTED_FAILURE_INJECTION] world.json replaced by a directory; the next WorldSave error is deliberate")

	var saved: bool = bool(_controller.call("save_slot", SLOT))
	var error_text: String = str(_controller.call("last_save_error"))
	_check("t8_save_reports_failure", not saved, error_text)
	_check("t8_error_is_diagnostic", error_text.contains("rename error"), error_text)
	_check("t8_dirty_flag_preserved", (_controller.call("collect_modified_keys") as Array).has("1,2"), str(_controller.call("collect_modified_keys")))
	_check("t8_session_keeps_chunk", bool(_controller.call("session_has_chunk", c)), "chunk=1,2")
	var tmp_files := DirAccess.get_files_at("user://saves/%s" % SLOT)
	var tmp_left := false
	for name: String in tmp_files:
		if name.begins_with("world.json.tmp"):
			tmp_left = true
			break
	_check("t8_no_tmp_file_left", not tmp_left, "tmp cleaned")

	DirAccess.remove_absolute("user://saves/%s/world.json" % SLOT)
	_unblock_save_path(SLOT)
	var retried: bool = bool(_controller.call("save_slot", SLOT))
	_check("t8_retry_succeeds", retried, str(_controller.call("last_save_error")))
	_check("t8_file_tile_after_retry", _file_tile(SLOT, c, local) == 3, "file_tile=%d" % _file_tile(SLOT, c, local))


## 9. generator_version compatibility.
func _t9_generator_version() -> void:
	var base: Dictionary = {
		"format": "uf_world",
		"version": 1,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"camera_chunk": [0, 0],
		"world_time": 0.0,
		"ecs_snapshot": {},
		"modified_chunks": [],
	}
	var matching: Dictionary = base.duplicate(true)
	matching["generator_version"] = 1
	var missing: Dictionary = base.duplicate(true)
	var stale: Dictionary = base.duplicate(true)
	stale["generator_version"] = 999

	_check("t9_files_written", _write_raw_slot("mvp02a_gen_ok", matching) and _write_raw_slot("mvp02a_gen_missing", missing) and _write_raw_slot("mvp02a_gen_stale", stale))
	print("[EXPECTED_FAILURE_INJECTION] slots without/with a wrong generator_version are loaded on purpose; their errors are deliberate")

	var ok_result: Dictionary = WorldSaveScript.new("mvp02a_gen_ok").call("load_world")
	_check("t9_matching_version_loads", bool(ok_result.get("ok", false)), str(ok_result.get("error", "")))
	_check("t9_matching_marks_compatible", bool(ok_result.get("generator_compatible", false)), "flag")

	var missing_result: Dictionary = WorldSaveScript.new("mvp02a_gen_missing").call("load_world")
	_check("t9_missing_version_fails", not bool(missing_result.get("ok", false)), str(missing_result.get("error", "")))
	_check("t9_missing_version_reason", str(missing_result.get("error", "")).contains("missing generator_version"), str(missing_result.get("error", "")))

	var stale_result: Dictionary = WorldSaveScript.new("mvp02a_gen_stale").call("load_world")
	_check("t9_mismatched_version_fails", not bool(stale_result.get("ok", false)), str(stale_result.get("error", "")))
	_check("t9_mismatched_version_reason", str(stale_result.get("error", "")).contains("generator version mismatch"), str(stale_result.get("error", "")))


## 10. Legacy exploration handling (MVP-01 compatibility).
func _t10_legacy_exploration() -> void:
	var base: Dictionary = {
		"format": "uf_world",
		"version": 1,
		"generator_version": 1,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"camera_chunk": [0, 0],
		"world_time": 0.0,
		"ecs_snapshot": {},
		"modified_chunks": [],
	}
	var without: Dictionary = base.duplicate(true)
	var with_exploration: Dictionary = base.duplicate(true)
	with_exploration["exploration"] = {"version": 1, "cells": [[1, 2, 3], [-4, -5, 0]]}

	_check("t10_files_written", _write_raw_slot("mvp02a_legacy_old", without) and _write_raw_slot("mvp02a_legacy_new", with_exploration))

	var old_result: Dictionary = WorldSaveScript.new("mvp02a_legacy_old").call("load_world")
	_check("t10_missing_exploration_loads", bool(old_result.get("ok", false)), str(old_result.get("error", "")))
	_check("t10_missing_exploration_flagged", bool(old_result.get("legacy_exploration", false)), "legacy flag")
	_check("t10_missing_exploration_empty", (old_result.get("exploration", {}) as Dictionary).is_empty(), "empty dict")

	var new_result: Dictionary = WorldSaveScript.new("mvp02a_legacy_new").call("load_world")
	var cells: Array = (new_result.get("exploration", {}) as Dictionary).get("cells", [])
	_check("t10_present_exploration_loads", bool(new_result.get("ok", false)), str(new_result.get("error", "")))
	_check("t10_present_exploration_not_legacy", not bool(new_result.get("legacy_exploration", true)), "legacy flag")
	_check("t10_present_exploration_preserved", cells.size() == 2, "cells=%d" % cells.size())


## 11. Slot isolation: edits must never leak from one save slot into another.
##
## Every disk assertion reads a NEW WorldSave instance, never the live session.
func _t11_slot_isolation() -> void:
	const SLOT_A: String = "mvp02a_iso_a"
	const SLOT_B: String = "mvp02a_iso_b"
	const SLOT_C: String = "mvp02a_iso_c"
	const SLOT_BAD: String = "mvp02a_iso_bad"
	const VALUE_A: int = 5
	const VALUE_A_UNSAVED: int = 2
	const VALUE_B: int = 3

	for s in [SLOT_A, SLOT_B, SLOT_C, SLOT_BAD]:
		_clear_slot(s)

	var chunk_a := Vector2i(1, 1)
	var tile_a := Vector2i(2, 2)
	var tile_a_unsaved := Vector2i(4, 4)
	var chunk_b := Vector2i(2, 2)
	var tile_b := Vector2i(3, 3)
	var key_a: String = ChunkCoordsScript.chunk_key(chunk_a)
	var key_b: String = ChunkCoordsScript.chunk_key(chunk_b)

	# 1-2. Initialise slot A and modify one chunk in it.
	_move_camera_to_chunk(chunk_a)
	await _wait_frames(120)
	await _ensure_session(SLOT_A)
	_check("t11_a_session_ready", str(_controller.call("session_slot")) == SLOT_A, "slot=%s" % str(_controller.call("session_slot")))
	_check("t11_a_edit", _modify(chunk_a, tile_a, VALUE_A), "chunk=1,1")

	# 3. Save A.
	_check("t11_a_save", bool(_controller.call("save_slot", SLOT_A)), str(_controller.call("last_save_error")))
	var a_file_first: int = _file_tile(SLOT_A, chunk_a, tile_a)
	_check("t11_a_file_value", a_file_first == VALUE_A, "file_tile=%d" % a_file_first)

	# Unsaved edit that must survive the switch: the flush-before-switch rule has
	# to put it in A's own file, never in B.
	_check("t11_a_edit_unsaved", _modify(chunk_a, tile_a_unsaved, VALUE_A_UNSAVED), "chunk=1,1 local=4,4")

	# 4. Switch to a brand-new slot B.
	var switched_b: bool = bool(_controller.call("save_slot", SLOT_B))
	_check("t11_switch_to_new_slot", switched_b, str(_controller.call("last_switch_error")))
	_check("t11_switch_to_new_slot_adopted", str(_controller.call("session_slot")) == SLOT_B, "slot=%s" % str(_controller.call("session_slot")))
	var a_file_unsaved: int = _file_tile(SLOT_A, chunk_a, tile_a_unsaved)
	_check("t11_unsaved_edit_flushed_to_a", a_file_unsaved == VALUE_A_UNSAVED, "file_tile=%d" % a_file_unsaved)

	# 5. B must not contain A's modified chunk, in memory or on disk.
	await _wait_frames(90)
	_move_camera_to_chunk(chunk_a)
	await _wait_frames(120)
	_check("t11_b_session_has_no_a_chunk", not bool(_controller.call("session_has_chunk", chunk_a)), "session")
	var b_tile_a: int = int(_controller.call("chunk_tile", chunk_a, tile_a))
	var a_generated: int = _generated_tile(chunk_a, tile_a)
	_check("t11_b_regenerates_a_tile", b_tile_a == a_generated, "tile=%d generated=%d (A wrote %d)" % [b_tile_a, a_generated, VALUE_A])
	var b_keys_before: Array = _file_chunk_keys(SLOT_B)
	_check("t11_b_file_has_no_a_chunk", not b_keys_before.has(key_a), str(b_keys_before))

	# 6. Modify a different chunk in B and save it.
	_move_camera_to_chunk(chunk_b)
	await _wait_frames(120)
	_check("t11_b_edit", _modify(chunk_b, tile_b, VALUE_B), "chunk=2,2")
	_check("t11_b_save", bool(_controller.call("save_slot", SLOT_B)), str(_controller.call("last_save_error")))

	# 7. A new WorldSave(A) reads the real file: A keeps its own edits only.
	#
	# Since Issue #21 the plant layer persists ambient ecology through sparse
	# terrain-free records, so A's file legitimately lists chunks that A merely
	# simulated -- what must never travel between slots is an *edit*. The
	# assertion therefore moved from "no other key at all" to the invariant it
	# was standing in for: exactly one chunk carries terrain (A's own), every
	# other record is sparse, and reading B's chunk out of A gives A's
	# deterministic baseline instead of B's edit.
	var a_keys: Array = _file_chunk_keys(SLOT_A)
	var a_records: Dictionary = _file_records(SLOT_A)
	_check("t11_a_file_keeps_first_edit", _file_tile(SLOT_A, chunk_a, tile_a) == VALUE_A, "tile")
	_check("t11_a_file_keeps_unsaved_edit", _file_tile(SLOT_A, chunk_a, tile_a_unsaved) == VALUE_A_UNSAVED, "tile")
	_check("t11_a_file_only_own_chunk", _terrain_keys(a_records) == [key_a], str(_terrain_keys(a_records)))
	_check("t11_a_file_other_records_sparse", _sparse_only_except(a_records, key_a), "%d records, %d with terrain" % [a_records.size(), _terrain_keys(a_records).size()])
	# Whether A's simulation happened to stage B's chunk is timing dependent, so
	# "absent" is as legal as "present but baseline": what must never appear is
	# B's edited value.
	var a_sees_b_tile: int = _file_tile(SLOT_A, chunk_b, tile_b)
	var a_b_tile_error: String = last_file_error
	var a_b_baseline: int = _generated_tile(chunk_b, tile_b)
	_check("t11_a_file_has_no_b_terrain",
		a_sees_b_tile == CHUNK_MISSING or a_sees_b_tile == a_b_baseline,
		"tile=%d (B wrote %d, A's baseline %d) %s" % [a_sees_b_tile, VALUE_B, a_b_baseline, a_b_tile_error])
	_check("t11_a_keys_contain_own_chunk", a_keys.has(key_a), str(a_keys))

	# 8. A new WorldSave(B) reads the real file: B only has its own edit.
	var b_keys: Array = _file_chunk_keys(SLOT_B)
	var b_records: Dictionary = _file_records(SLOT_B)
	_check("t11_b_file_keeps_own_edit", _file_tile(SLOT_B, chunk_b, tile_b) == VALUE_B, "tile")
	_check("t11_b_file_only_own_chunk", _terrain_keys(b_records) == [key_b], str(_terrain_keys(b_records)))
	_check("t11_b_file_other_records_sparse", _sparse_only_except(b_records, key_b), "%d records, %d with terrain" % [b_records.size(), _terrain_keys(b_records).size()])
	var b_sees_a_tile: int = _file_tile(SLOT_B, chunk_a, tile_a)
	var a_baseline: int = _generated_tile(chunk_a, tile_a)
	_check("t11_b_file_has_no_a_tile", b_sees_a_tile == CHUNK_MISSING or b_sees_a_tile == a_baseline, "tile=%d (A wrote %d, baseline %d)" % [b_sees_a_tile, VALUE_A, a_baseline])

	# 9. Switch back and forth: in-memory chunks follow the slot too.
	_check("t11_switch_back_to_a", bool(_controller.call("save_slot", SLOT_A)), str(_controller.call("last_switch_error")))
	await _wait_frames(120)
	_move_camera_to_chunk(chunk_a)
	await _wait_frames(120)
	var a_mem: int = int(_controller.call("chunk_tile", chunk_a, tile_a))
	_check("t11_a_memory_keeps_edit", a_mem == VALUE_A, "tile=%d" % a_mem)
	var a_mem_b: int = int(_controller.call("chunk_tile", chunk_b, tile_b))
	_check("t11_a_memory_has_no_b_edit", a_mem_b == _generated_tile(chunk_b, tile_b), "tile=%d (B wrote %d)" % [a_mem_b, VALUE_B])

	# Existing save target: B already exists on disk and must be read, not created.
	_check("t11_switch_to_existing_b", bool(_controller.call("save_slot", SLOT_B)), str(_controller.call("last_switch_error")))
	await _wait_frames(120)
	var b_mem: int = int(_controller.call("chunk_tile", chunk_b, tile_b))
	_check("t11_existing_b_keeps_own_edit", b_mem == VALUE_B, "tile=%d" % b_mem)
	var b_mem_a: int = int(_controller.call("chunk_tile", chunk_a, tile_a))
	_check("t11_existing_b_has_no_a_edit", b_mem_a == _generated_tile(chunk_a, tile_a), "tile=%d (A wrote %d)" % [b_mem_a, VALUE_A])

	# Fresh slot C: new-world initialisation, nothing inherited.
	_check("t11_switch_to_fresh_c", bool(_controller.call("save_slot", SLOT_C)), str(_controller.call("last_switch_error")))
	await _wait_frames(120)
	_check("t11_c_session_empty", int(_controller.call("session_modified_count")) == 0, "count=%d" % int(_controller.call("session_modified_count")))
	_check("t11_c_file_empty", _file_chunk_keys(SLOT_C).is_empty(), str(_file_chunk_keys(SLOT_C)))
	var c_tile: int = int(_controller.call("chunk_tile", chunk_a, tile_a))
	_check("t11_c_regenerates_tile", c_tile == _generated_tile(chunk_a, tile_a), "tile=%d" % c_tile)

	# Failure path 1: the target slot exists but cannot be read.
	_check("t11_unreadable_target_written", _write_raw_slot(SLOT_BAD, {"format": "uf_world", "version": 99}), "version=99")
	print("[EXPECTED_FAILURE_INJECTION] target slot " + SLOT_BAD + " has version=99; the load error during the switch is deliberate")
	var slot_before_bad: String = str(_controller.call("session_slot"))
	_check("t11_unreadable_target_fails", not bool(_controller.call("save_slot", SLOT_BAD)), str(_controller.call("last_switch_error")))
	_check("t11_unreadable_target_keeps_slot", str(_controller.call("session_slot")) == slot_before_bad, "slot=%s" % str(_controller.call("session_slot")))
	_check("t11_unreadable_target_error", str(_controller.call("last_switch_error")).contains("unsupported save version: 99"), str(_controller.call("last_switch_error")))
	_check("t11_unreadable_target_world_usable", int(_controller.call("chunk_tile", chunk_a, tile_a)) == _generated_tile(chunk_a, tile_a), "world still readable")

	# Failure path 2: the current slot cannot be flushed, so the switch must abort
	# before the provider is touched.
	var path := "user://saves/%s/world.json" % SLOT_C
	var backup := path + ".test-backup"
	# Disturb the committed path without discarding its exact bytes. Otherwise
	# the stale-write guard correctly blocks unrelated cases later in the suite.
	var archived := DirAccess.rename_absolute(path, backup) == OK
	var blocked: bool = archived and _block_save_path(SLOT_C)
	_check("t11_blocked_current_slot_created", blocked, "world.json is a directory")
	print("[EXPECTED_FAILURE_INJECTION] current slot world.json replaced by a directory; the next WorldSave error is deliberate")
	var slot_before_blocked: String = str(_controller.call("session_slot"))
	_check("t11_blocked_current_slot_aborts", not bool(_controller.call("save_slot", SLOT_B)), str(_controller.call("last_switch_error")))
	_check("t11_blocked_current_slot_keeps_slot", str(_controller.call("session_slot")) == slot_before_blocked, "slot=%s" % str(_controller.call("session_slot")))
	var blocked_error := str(_controller.call("last_switch_error"))
	_unblock_save_path(SLOT_C)
	var restored := archived and DirAccess.rename_absolute(backup, path) == OK
	_check("t11_blocked_current_slot_error", blocked_error.contains("could not be saved")
		and blocked_error.contains("the save changed on disk") and restored, blocked_error)


## 12. Cross-slot save: the target slot's commit fails AFTER the provider has
##     already been rebound. Everything must roll back to the previous slot:
##     session, provider, live chunk data and fog state.
func _t12_target_commit_rollback() -> void:
	const SLOT_X: String = "mvp02a_rb_x"
	const SLOT_Y: String = "mvp02a_rb_y"
	const VALUE: int = 4
	for s in [SLOT_X, SLOT_Y]:
		_clear_slot(s)

	var chunk_x := Vector2i(3, 1)
	var local := Vector2i(6, 7)
	_move_camera_to_chunk(chunk_x)
	await _wait_frames(120)
	await _ensure_session(SLOT_X)
	_check("t12_edit", _modify(chunk_x, local, VALUE), "chunk=3,1 local=6,7")
	_check("t12_save_x", bool(_controller.call("save_slot", SLOT_X)), str(_controller.call("last_save_error")))
	_check("t12_x_file_value", _file_tile(SLOT_X, chunk_x, local) == VALUE, "file_tile=%d" % _file_tile(SLOT_X, chunk_x, local))

	var fog_before: String = JSON.stringify(_controller.call("get_fog_stats"))
	var slot_before: String = str(_controller.call("session_slot"))
	_check("t12_precondition_tile", int(_controller.call("chunk_tile", chunk_x, local)) == VALUE, "tile=%d" % int(_controller.call("chunk_tile", chunk_x, local)))

	# world.json of the target becomes a directory: it still looks like a fresh
	# slot (has_save_file()==false), so the switch gets all the way through the
	# rebind and only then fails on the commit.
	_check("t12_target_blocked", _block_save_path(SLOT_Y), "world.json is a directory")
	_check("t12_target_looks_fresh", not bool(WorldSaveScript.new(SLOT_Y).call("has_save_file")), "has_save_file=false")
	print("[EXPECTED_FAILURE_INJECTION] target slot world.json replaced by a directory; the commit after rebind is deliberate")

	var switched: bool = bool(_controller.call("save_slot", SLOT_Y))
	var error_text: String = str(_controller.call("last_switch_error"))
	_check("t12_switch_fails", not switched, error_text)
	_check("t12_error_names_target_save", error_text.contains("could not be saved"), error_text)
	_check("t12_session_slot_rolled_back", str(_controller.call("session_slot")) == slot_before, "slot=%s" % str(_controller.call("session_slot")))
	_check("t12_session_keeps_chunk", bool(_controller.call("session_has_chunk", chunk_x)), "session")

	# The provider must be the old one again: the edited chunk has to come back
	# from slot X's session, not from procedural generation.
	await _wait_frames(120)
	var tile_after: int = int(_controller.call("chunk_tile", chunk_x, local))
	var generated: int = _generated_tile(chunk_x, local)
	_check("t12_chunk_data_restored", tile_after == VALUE, "tile=%d expected=%d" % [tile_after, VALUE])
	_check("t12_chunk_not_regenerated", tile_after != generated, "tile=%d generated=%d" % [tile_after, generated])
	_check("t12_fog_state_preserved", JSON.stringify(_controller.call("get_fog_stats")) == fog_before, "fog unchanged")
	_check("t12_target_file_not_written", not FileAccess.file_exists("user://saves/%s/world.json" % SLOT_Y), "still a directory")

	# The old slot stays usable: it can be saved again and reloaded from disk.
	_unblock_save_path(SLOT_Y)
	_check("t12_old_slot_still_saves", bool(_controller.call("save_slot", SLOT_X)), str(_controller.call("last_save_error")))
	_check("t12_old_slot_reloads", _file_tile(SLOT_X, chunk_x, local) == VALUE, "file_tile=%d" % _file_tile(SLOT_X, chunk_x, local))


## 13. load_world() must reject a save with any undecodable chunk record instead
##     of adopting a smaller session, and must not clear state it already holds.
func _t13_strict_load() -> void:
	const SLOT_OK: String = "mvp02a_strict_ok"
	const SLOT_BAD: String = "mvp02a_strict_bad"
	const SLOT_DUP: String = "mvp02a_strict_dup"
	const SLOT_FRAC: String = "mvp02a_strict_frac"
	const SLOT_INT_FLOAT: String = "mvp02a_strict_int_float"
	for s in [SLOT_OK, SLOT_BAD, SLOT_DUP, SLOT_FRAC, SLOT_INT_FLOAT]:
		_clear_slot(s)

	var record_a: Dictionary = _chunk_record(Vector2i(1, 1), Vector2i(2, 2), 7)
	var record_b: Dictionary = _chunk_record(Vector2i(2, 1), Vector2i(3, 3), 8)

	# Coordinate validation itself: a coordinate must be an exact int32. Floats
	# are only acceptable when their mathematical value is that integer (1.0 is
	# fine, 3.5 is not -- int(3.5) would relocate the chunk to a different one).
	_check("t13_probe_int_coords_accepted", _deserialize_with_coord([1, -2]), "[1, -2] accepted")
	_check("t13_probe_float_integral_accepted", _deserialize_with_coord([1.0, -2.0]), "[1.0, -2.0] accepted")
	_check("t13_probe_int32_bounds_accepted", _deserialize_with_coord([2147483647, -2147483648]), "int32 bounds accepted")
	_check("t13_probe_fractional_rejected", not _deserialize_with_coord([3.5, -1]), "[3.5, -1] rejected")
	_check("t13_probe_nan_rejected", not _deserialize_with_coord([NAN, 0]), "NaN rejected")
	_check("t13_probe_inf_rejected", not _deserialize_with_coord([INF, 0]), "INF rejected")
	_check("t13_probe_above_int32_rejected", not _deserialize_with_coord([2147483648, 0]), "2147483648 rejected")
	_check("t13_probe_below_int32_rejected", not _deserialize_with_coord([-2147483649, 0]), "-2147483649 rejected")
	_check("t13_probe_huge_float_rejected", not _deserialize_with_coord([1e30, 0]), "1e30 rejected")

	# A mathematically integral float coordinate is still a valid coordinate:
	# rejecting it would break saves that only differ in numeric representation.
	var int_float_record: Dictionary = _chunk_record(Vector2i(1, 2), Vector2i(4, 4), 6)
	int_float_record["coord"] = [1.0, 2.0]
	_check("t13_int_float_written", _write_raw_slot(SLOT_INT_FLOAT, _raw_world([int_float_record])), "[1.0, 2.0]")
	var int_float_ws: Object = WorldSaveScript.new(SLOT_INT_FLOAT)
	var int_float_result: Dictionary = int_float_ws.call("load_world")
	_check("t13_int_float_loads", bool(int_float_result.get("ok", false)), str(int_float_result.get("error", "")))
	_check("t13_int_float_key", int_float_ws.call("has_modified_chunk", "1,2"), "key=1,2")
	var int_float_chunk: Object = int_float_ws.call("load_modified_chunk", "1,2")
	_check("t13_int_float_tile", int_float_chunk != null and int(int_float_chunk.call("get_tile", Vector2i(4, 4))) == 6, "tile=6")

	_check("t13_ok_written", _write_raw_slot(SLOT_OK, _raw_world([record_a, record_b])), "two good records")
	var ok_ws: Object = WorldSaveScript.new(SLOT_OK)
	var ok_result: Dictionary = ok_ws.call("load_world")
	_check("t13_valid_save_loads", bool(ok_result.get("ok", false)), str(ok_result.get("error", "")))
	_check("t13_valid_save_restores_all", int(ok_ws.call("modified_chunk_count")) == 2, "count=%d" % int(ok_ws.call("modified_chunk_count")))
	_check("t13_valid_save_tile", int((ok_ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(Vector2i(1, 1))) as Object).call("get_tile", Vector2i(2, 2))) == 7, "tile=7")

	# One bad record among good ones: the whole load is rejected.
	var malformed: Dictionary = _raw_world([
		record_a,
		{"coord": [7, 7], "tiles_b64": "AAAA", "modified": true},
	])
	_check("t13_bad_written", _write_raw_slot(SLOT_BAD, malformed), "one malformed record")
	print("[EXPECTED_FAILURE_INJECTION] slot " + SLOT_BAD + " holds one malformed chunk record; the next load error is deliberate")
	var bad_ws: Object = WorldSaveScript.new(SLOT_BAD)
	var bad_result: Dictionary = bad_ws.call("load_world")
	_check("t13_malformed_chunk_rejected", not bool(bad_result.get("ok", false)), str(bad_result.get("error", "")))
	_check("t13_error_names_the_entry", str(bad_result.get("error", "")).contains("modified_chunks[1]"), str(bad_result.get("error", "")))
	_check("t13_no_partial_adoption", int(bad_ws.call("modified_chunk_count")) == 0, "count=%d" % int(bad_ws.call("modified_chunk_count")))

	# A rejected load must leave already-staged state alone: clearing first and
	# validating later would drop chunks the session legitimately holds.
	bad_ws.call("save_modified_chunk", ChunkDataScript.new(Vector2i(9, 9)))
	var before_count: int = int(bad_ws.call("modified_chunk_count"))
	var rejected_again: Dictionary = bad_ws.call("load_world")
	_check("t13_rejected_load_fails", not bool(rejected_again.get("ok", false)), str(rejected_again.get("error", "")))
	_check("t13_rejected_load_keeps_state", int(bad_ws.call("modified_chunk_count")) == before_count and before_count == 1, "count=%d" % int(bad_ws.call("modified_chunk_count")))

	# Duplicate records are corruption too: they would silently collapse.
	_check("t13_dup_written", _write_raw_slot(SLOT_DUP, _raw_world([record_a, record_b.duplicate(true), record_a.duplicate(true)])), "duplicate key")
	var dup_ws: Object = WorldSaveScript.new(SLOT_DUP)
	var dup_result: Dictionary = dup_ws.call("load_world")
	_check("t13_duplicate_rejected", not bool(dup_result.get("ok", false)), str(dup_result.get("error", "")))
	_check("t13_duplicate_error", str(dup_result.get("error", "")).contains("duplicate chunk record"), str(dup_result.get("error", "")))
	_check("t13_duplicate_no_adoption", int(dup_ws.call("modified_chunk_count")) == 0, "count=%d" % int(dup_ws.call("modified_chunk_count")))

	# Fractional coordinate on disk: `int(1.5)` would quietly land the record in
	# chunk 1,-2 instead of failing. The whole load has to fail and the session's
	# existing state must survive untouched.
	var frac_record: Dictionary = record_b.duplicate(true)
	frac_record["coord"] = [1.5, -2]
	_check("t13_frac_written", _write_raw_slot(SLOT_FRAC, _raw_world([record_a, frac_record])), "coord=[1.5, -2]")
	print("[EXPECTED_FAILURE_INJECTION] slot " + SLOT_FRAC + " holds a fractional chunk coordinate; the next load error is deliberate")
	var frac_ws: Object = WorldSaveScript.new(SLOT_FRAC)
	var held: Object = ChunkDataScript.new(Vector2i(5, 5))
	_check("t13_frac_held_tile_set", held.call("set_tile", Vector2i(0, 0), 9), "held chunk 5,5 tile 9")
	_check("t13_frac_held_saved", bool(frac_ws.call("save_modified_chunk", held)), "staged before the load")
	var held_keys: Array = frac_ws.call("modified_keys")
	var frac_result: Dictionary = frac_ws.call("load_world")
	_check("t13_fractional_rejected", not bool(frac_result.get("ok", false)), str(frac_result.get("error", "")))
	_check("t13_fractional_error_names_the_entry", str(frac_result.get("error", "")).contains("modified_chunks[1]"), str(frac_result.get("error", "")))
	_check("t13_fractional_no_partial_adoption", int(frac_ws.call("modified_chunk_count")) == 1, "count=%d" % int(frac_ws.call("modified_chunk_count")))
	_check("t13_fractional_no_truncated_chunk", not bool(frac_ws.call("has_modified_chunk", "1,-2")), "no chunk 1,-2")
	_check("t13_fractional_keeps_state", JSON.stringify(frac_ws.call("modified_keys")) == JSON.stringify(held_keys), str(frac_ws.call("modified_keys")))
	_check("t13_fractional_keeps_chunk_object", frac_ws.call("load_modified_chunk", "5,5") == held, "same object")
	_check("t13_fractional_keeps_tile", int(held.call("get_tile", Vector2i(0, 0))) == 9, "tile=%d" % int(held.call("get_tile", Vector2i(0, 0))))


## --- startup with an unreadable save -------------------------------------

## A save that cannot be read must not be silently replaced by a generated
## world. This runs as a separate process with --uf-autoload-save so the real
## startup path is exercised, not a test-only shortcut.
func _run_broken_start() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("b_autoload_requested", not autoload_result.is_empty(), "session_autoload_result set")
	_check("b_autoload_failed", not bool(autoload_result.get("ok", true)), str(autoload_result.get("error", "")))
	_check("b_load_failed_flag", bool(_controller.call("load_failed")), str(_controller.call("load_failed_error")))
	_check("b_error_is_diagnostic", str(_controller.call("load_failed_error")).length() > 0, str(_controller.call("load_failed_error")))
	_check("b_save_blocked", bool(_controller.call("save_blocked")), "blocked")

	var refused: bool = bool(_controller.call("save_slot", BROKEN_SLOT))
	_check("b_save_refused", not refused, str(_controller.call("last_switch_error")))
	_check("b_refusal_explains", str(_controller.call("last_switch_error")).contains("save blocked"), str(_controller.call("last_switch_error")))

	# Streaming has to stay stopped, otherwise a generated world would look like
	# a successful load and could be saved over the real file.
	await _wait_frames(180)
	var stats: Dictionary = _controller.call("get_streamer_stats")
	_check("b_no_world_streamed", int(stats.get("active_chunks", 0)) == 0, "active=%d" % int(stats.get("active_chunks", 0)))
	_check("b_no_chunks_generated", int(stats.get("generated", 0)) == 0, "generated=%d" % int(stats.get("generated", 0)))

	_check("b_original_bytes_intact", _slot_hash(BROKEN_SLOT) == _broken_hash, "sha256 unchanged")

	# Explicit recovery is the only way out.
	_check("b_recovery_available", bool(_controller.call("start_new_world", RECOVERED_SLOT)), str(_controller.call("last_switch_error")))
	_check("b_recovery_unblocks", not bool(_controller.call("save_blocked")), "unblocked")
	_check("b_recovery_session", str(_controller.call("session_slot")) == RECOVERED_SLOT, "slot=%s" % str(_controller.call("session_slot")))
	await _wait_frames(200)
	var after: Dictionary = _controller.call("get_streamer_stats")
	_check("b_world_streams_after_recovery", int(after.get("active_chunks", 0)) > 0, "active=%d" % int(after.get("active_chunks", 0)))
	_check("b_recovered_save", bool(_controller.call("save_slot", RECOVERED_SLOT)), str(_controller.call("last_save_error")))
	_check("b_recovered_file_written", FileAccess.file_exists("user://saves/%s/world.json" % RECOVERED_SLOT), "recovered slot written")
	_check("b_original_still_intact", _slot_hash(BROKEN_SLOT) == _broken_hash, "sha256 unchanged after recovery")

	_report["ok"] = _all_checks_ok()
	_write_report(BROKEN_REPORT_PREFIX + _broken_kind + ".json")
	_print_summary("MVP02A_BROKEN_START")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


## --- real process-restart mode -------------------------------------------

func _run_prepare() -> void:
	_clear_slot(RESTART_SLOT)
	_move_camera_to_chunk(RESTART_CHUNK)
	await _wait_frames(200)
	await _ensure_session(RESTART_SLOT)
	var generated: int = _generated_tile(RESTART_CHUNK, RESTART_LOCAL)
	var before: int = int(_controller.call("chunk_tile", RESTART_CHUNK, RESTART_LOCAL))
	var changed: bool = _modify(RESTART_CHUNK, RESTART_LOCAL, RESTART_TILE_ID)
	var saved: bool = bool(_controller.call("save_slot", RESTART_SLOT))
	var file_tile: int = _file_tile(RESTART_SLOT, RESTART_CHUNK, RESTART_LOCAL)
	_report["restart_slot"] = RESTART_SLOT
	_report["restart_chunk"] = ChunkCoordsScript.chunk_key(RESTART_CHUNK)
	_report["restart_local"] = [RESTART_LOCAL.x, RESTART_LOCAL.y]
	_report["generated_tile"] = generated
	_report["before_tile"] = before
	_report["written_tile"] = RESTART_TILE_ID
	_report["file_tile"] = file_tile
	_report["save_ok"] = saved
	_check("p_edit_applied", changed, "chunk=%s local=%s" % [str(RESTART_CHUNK), str(RESTART_LOCAL)])
	_check("p_edit_differs_from_generation", generated != RESTART_TILE_ID, "generated=%d" % generated)
	_check("p_save_ok", saved, str(_controller.call("last_save_error")))
	_check("p_file_tile", file_tile == RESTART_TILE_ID, "file_tile=%d" % file_tile)
	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH)
	_print_summary("MVP02A_PREPARE")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


func _run_verify() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("v_autoload_session_loaded", bool(autoload_result.get("ok", false)), str(autoload_result.get("error", "")))
	_check("v_autoload_restored_chunks", int(autoload_result.get("restored_chunks", 0)) >= 1, "restored=%d" % int(autoload_result.get("restored_chunks", 0)))
	_check("v_autoload_generator_compatible", bool(autoload_result.get("generator_compatible", false)), "flag")

	await _wait_frames(240)
	var stats: Dictionary = _controller.call("get_streamer_stats")
	_check("v_disk_provider_used", int(stats.get("disk_hits", 0)) >= 1, "disk_hits=%d" % int(stats.get("disk_hits", 0)))
	_check("v_chunk_active_after_restart", _chunk_active(RESTART_CHUNK), "chunk=%s" % str(RESTART_CHUNK))
	var tile: int = int(_controller.call("chunk_tile", RESTART_CHUNK, RESTART_LOCAL))
	var generated: int = _generated_tile(RESTART_CHUNK, RESTART_LOCAL)
	_report["tile_after_restart"] = tile
	_report["generated_tile"] = generated
	_check("v_tile_restored_from_disk", tile == RESTART_TILE_ID, "tile=%d expected=%d" % [tile, RESTART_TILE_ID])
	_check("v_tile_not_regenerated", tile != generated, "tile=%d generated=%d" % [tile, generated])
	_check("v_session_modified_count", int(_controller.call("session_modified_count")) >= 1, "count=%d" % int(_controller.call("session_modified_count")))
	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".verify")
	_print_summary("MVP02A_VERIFY")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


## --- reporting ------------------------------------------------------------

func _all_checks_ok() -> bool:
	for key in (_report["checks"] as Dictionary).keys():
		if not bool(((_report["checks"] as Dictionary)[key] as Dictionary).get("ok", false)):
			return false
	return true


func _write_report(path: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
		print("[PERSIST_REPORT] " + path)


func _print_summary(tag: String) -> void:
	var summary: String = ""
	var total: int = 0
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		var entry: Dictionary = _report["checks"][key]
		total += 1
		if bool(entry.get("ok", false)):
			passed += 1
		summary += ("[PASS] " if bool(entry.get("ok", false)) else "[FAIL] ") + str(key) + " " + str(entry.get("detail", "")) + "\n"
	print("[PERSIST_CHECKS]\n" + summary)
	print("[%s_RESULT] ok=%s passed=%d/%d mode=%s" % [tag, str(_report["ok"]), passed, total, _mode])
	_report["_runner_exit_code"] = RegressionResultScript.finish(
		total, passed, total - passed, bool(_report["ok"]))
