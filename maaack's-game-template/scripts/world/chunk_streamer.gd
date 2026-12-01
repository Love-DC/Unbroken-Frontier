class_name ChunkStreamer
extends Node

## Main-thread-only chunk streaming. Background tasks return pure ChunkData.
##
## TileMap writes from chunk apply (generated / cached / disk) and chunk erase
## (unload) share ONE per-frame budget of MAX_TILE_OPERATIONS_PER_FRAME.
## Apply and erase requests enter the same FIFO queue so neither loading nor
## unloading can starve the other. The scheduler services exactly one queue
## entry per frame, and one chunk is 32x32 = 1024 cells, so a whole chunk erase
## (1024 operations) completes within a single frame under the current budget.
## If an erase request is still queued and not yet executed, a chunk that
## re-enters the load radius cancels that request and is re-applied from its
## preserved ChunkData, so no cell is left blank or applied twice.
##
## Not covered here: ChunkView.refresh_tiles() writes issued by FogController
## for fog repaint do not go through this budget.
## Not exercised: an interrupted (half-done) erase. ChunkView keeps a resumable
## erase cursor, but the erase always runs with the full 1024 budget and
## finishes in one call, so "erase to half, then cancel" is not tested.
##
## Persistence (MVP-02A): every modified ChunkData stays reachable for the save
## session. A chunk in _active, _cached, a queued apply or a queued erase is
## collected by collect_modified_chunks(); a modified chunk evicted by the LRU
## is handed to the disk provider *before* the last reference is dropped. Data
## is never discarded because a dirty flag was cleared early: flags are cleared
## by WorldSave only after the file was written and verified.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkJobScript = preload("res://scripts/world/chunk_job.gd")

const LOAD_RADIUS: int = 3
const UNLOAD_RADIUS: int = 5
const CACHE_LIMIT: int = 256
const MAX_CHUNK_GENERATIONS_PER_FRAME: int = 1
const MAX_TILE_OPERATIONS_PER_FRAME: int = 1024

var _active: Dictionary = {}
var _cached: Dictionary = {}
var _cache_order: Array[String] = []
## chunk key -> Vector2i. Chunks the world simulation is standing on (a
## colonist's own chunk and the chunk of its current work target). They are kept
## loaded while the order lives, independently of the camera, so work does not
## fail just because the player looked elsewhere. The set is replaced wholesale
## by the controller every frame and is bounded by the colonist count, never by
## the size of the world.
var _sim_chunks: Dictionary = {}
var _pending: Dictionary = {}
var _results: Dictionary = {}
var _result_mutex: Mutex = Mutex.new()
var _next_job_id: int = 1

## Unified FIFO queue of TileMap operations. Entries are either
## {"kind":"apply","key":String,"coord":Vector2i,"data":Object} or
## {"kind":"erase","key":String,"coord":Vector2i,"data":Object,"state":Dictionary}.
var _ops: Array[Dictionary] = []
var _queued_keys: Dictionary = {}

var _view: Object = null
var _camera: Camera2D = null
var _disk_provider: Object = null
## MVP-02B surface resource overlay (OreView). Optional: a scene without the
## overlay still generates, mines and saves resources.
var _ore_view: Object = null
var _ore_set_ops: int = 0
var _ore_erased_ops: int = 0
var _ore_set_ops_this_frame: int = 0
var _ore_erased_ops_this_frame: int = 0
var _ore_last_set_snapshot: int = 0
var _ore_last_erased_snapshot: int = 0

var _generated_count: int = 0
var _loaded_count: int = 0
var _unloaded_count: int = 0
var _cache_hits: int = 0
var _disk_hits: int = 0
var _last_gen_ms: float = 0.0
var _tile_ops_last_frame: int = 0
var _applied_this_frame: int = 0
var _polled_this_frame: int = 0
var _max_frame_ops: int = 0
var _budget_exceeded_count: int = 0
var _frame_ops_log: Array[int] = []
var _queued_apply_this_frame: int = 0
var _queued_erase_this_frame: int = 0
var _requested_load_this_frame: int = 0

## Persistence bookkeeping / test hooks.
var _evicted_modified_staged: int = 0
var _evicted_modified_unstaged: int = 0
var _evicted_unmodified: int = 0
var _drain_enabled: bool = true
## Bumped on every provider rebind. Generation results that started before the
## rebind belong to the previous world and are discarded instead of applied.
var _generation_epoch: int = 0
var _stale_results_dropped: int = 0

func _ready() -> void:
	if _view == null:
		_view = get_parent().get_node_or_null("TileMapLayer")
	if _camera == null:
		_camera = get_parent().get_node_or_null("Camera2D")

func set_view(view: Object) -> void:
	_view = view

func set_camera(camera: Camera2D) -> void:
	_camera = camera

func set_ore_view(view: Object) -> void:
	_ore_view = view

## Bind the save session used to restore modified chunks. Chunks that are
## already live keep their current data; call rebind_disk_provider() when the
## session changes (save-slot switch) and stale data must be replaced.
func set_disk_provider(provider: Object) -> void:
	_disk_provider = provider


## Replace the save session and rebuild live chunk state from it.
##
## Required when the active save slot changes: ChunkData held for slot A must
## never be staged into slot B. Steps:
##   1. hand every modified chunk that only exists in the cache or in a queued
##      op to the OLD session, so nothing is lost when those containers drop;
##   2. drop the queue and the LRU cache (they belong to the previous world);
##   3. replace every active chunk with the new session's version when it has
##      one, otherwise with a freshly generated chunk. The replacement happens
##      in place, so get_terrain_at() never returns -1 mid-transition;
##   4. re-queue those chunks for repaint through the normal per-frame budget.
func rebind_disk_provider(provider: Object) -> Dictionary:
	var previous: Object = _disk_provider
	var preserved: int = 0
	if previous != null and previous.has_method("save_modified_chunk"):
		for key in _cached.keys():
			var cached_data: Object = _cached[key]
			if cached_data != null and cached_data.modified:
				previous.call("save_modified_chunk", cached_data)
				preserved += 1
		for op in _ops:
			var op_data: Object = op.get("data", null)
			if op_data != null and op_data.modified:
				previous.call("save_modified_chunk", op_data)
				preserved += 1
		for key in _active.keys():
			var active_data: Object = _active[key]
			if active_data != null and active_data.modified:
				previous.call("save_modified_chunk", active_data)
				preserved += 1

	var dropped_ops: int = _ops.size()
	var dropped_cached: int = _cached.size()
	_ops.clear()
	_queued_keys.clear()
	_cached.clear()
	_cache_order.clear()
	_generation_epoch += 1
	_disk_provider = provider

	var restored: int = 0
	var regenerated: int = 0
	for key in _active.keys():
		var current: Object = _active[key]
		if current == null:
			continue
		var coord: Vector2i = current.coord
		var next_data: Object = null
		if provider != null and provider.has_method("has_modified_chunk") and bool(provider.call("has_modified_chunk", key)):
			next_data = provider.call("load_modified_chunk", key)
			if next_data != null:
				restored += 1
		if next_data == null:
			next_data = GeneratorScript.generate(coord)
			regenerated += 1
		_active[key] = next_data
		_queue_apply(key, coord, next_data)

	return {
		"preserved_to_previous_session": preserved,
		"dropped_ops": dropped_ops,
		"dropped_cached": dropped_cached,
		"restored_from_session": restored,
		"regenerated": regenerated,
	}

func _process(_delta: float) -> void:
	_tile_ops_last_frame = 0
	_applied_this_frame = 0
	_polled_this_frame = 0
	_queued_apply_this_frame = 0
	_queued_erase_this_frame = 0
	_requested_load_this_frame = 0
	_ore_set_ops_this_frame = 0
	_ore_erased_ops_this_frame = 0
	# FogController runs before this child node and may repaint OreLayer from
	# refresh_visible(). Sample before queue work so those writes are included.
	_record_ore_view_ops()
	var center: Vector2i = _camera_chunk()
	_update_ranges(center)
	_poll_one_completed()
	_drain_one_op()
	# Apply/erase and mining can also write the overlay during this call.
	_record_ore_view_ops()
	_max_frame_ops = maxi(_max_frame_ops, _tile_ops_last_frame)
	_frame_ops_log.append(_tile_ops_last_frame)
	if _frame_ops_log.size() > 8192:
		_frame_ops_log.pop_front()

func _camera_chunk() -> Vector2i:
	if _camera == null:
		return Vector2i.ZERO
	var p: Vector2 = _camera.global_position
	var world_tile := Vector2i(int(floor(p.x / float(CoordsScript.TILE_SIZE))), int(floor(p.y / float(CoordsScript.TILE_SIZE))))
	return CoordsScript.world_to_chunk(world_tile)

func _in_radius(c: Vector2i, center: Vector2i, radius: int) -> bool:
	return absi(c.x - center.x) <= radius and absi(c.y - center.y) <= radius

## Shared per-frame budget guard. One chunk is 32x32 = 1024 tile operations.
## Used by the apply branch of the unified queue; the erase branch spends only
## the remaining budget and resumes on later frames.
func _can_apply_chunk() -> bool:
	if _applied_this_frame >= MAX_CHUNK_GENERATIONS_PER_FRAME:
		return false
	var ops_per_chunk: int = CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE
	return _tile_ops_last_frame + ops_per_chunk <= MAX_TILE_OPERATIONS_PER_FRAME


func _update_ranges(center: Vector2i) -> void:
	for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		for dy in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			_ensure_chunk_loaded(Vector2i(center.x + dx, center.y + dy))

	# Simulation chunks are loaded even when far outside the camera radius, and
	# are exempt from the unload pass below. Everything else still follows the
	# camera, so departing far away does not accumulate the whole world in RAM.
	for key in _sim_chunks.keys():
		_ensure_chunk_loaded(_sim_chunks[key] as Vector2i)

	for key in _active.keys():
		if _sim_chunks.has(str(key)):
			continue
		var c: Vector2i = (_active[key] as Object).coord
		if not _in_radius(c, center, UNLOAD_RADIUS):
			_queue_erase(key)


## Make `c` active, reusing an in-flight erase, the LRU cache or the save's
## modified chunk before falling back to a generation job. Budgeted by the
## normal per-frame limits; an entry that cannot start yet is retried next frame.
func _ensure_chunk_loaded(c: Vector2i) -> void:
	var key: String = CoordsScript.chunk_key(c)
	if _active.has(key) or _is_pending_key(key):
		return
	# The erase request is still sitting in the queue (not executed yet):
	# cancel it and reuse the preserved data instead of regenerating.
	var erasing_data: Object = _cancel_erase(key)
	if erasing_data != null:
		_queue_apply(key, c, erasing_data)
		return
	if _queued_keys.has(key):
		return
	if _cached.has(key):
		_queue_apply(key, c, _take_cached(key))
		_cache_hits += 1
		return
	if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") and bool(_disk_provider.call("has_modified_chunk", key)):
		var disk_data: Object = _disk_provider.call("load_modified_chunk", key)
		if disk_data != null:
			_queue_apply(key, c, disk_data)
			_disk_hits += 1
			return
	_enqueue(c, key)


## Replace the set of chunks the simulation needs alive. Called every frame by
## the controller with a small, already-deduplicated list.
func set_simulation_chunks(chunks: Array) -> void:
	var next: Dictionary = {}
	for entry in chunks:
		if typeof(entry) != TYPE_VECTOR2I:
			continue
		next[CoordsScript.chunk_key(entry as Vector2i)] = entry
	_sim_chunks = next


func is_chunk_pinned(c: Vector2i) -> bool:
	return _sim_chunks.has(CoordsScript.chunk_key(c))


func simulation_chunk_count() -> int:
	return _sim_chunks.size()


## Chunk keys currently pinned, sorted for deterministic test assertions.
func simulation_chunk_keys() -> Array:
	var keys: Array = _sim_chunks.keys()
	keys.sort()
	return keys

func _is_pending_key(key: String) -> bool:
	for info in _pending.values():
		if str((info as Dictionary).get("key", "")) == key:
			return true
	return false

func _enqueue(c: Vector2i, key: String) -> void:
	if _pending.size() >= MAX_CHUNK_GENERATIONS_PER_FRAME * 16:
		return
	_requested_load_this_frame += 1
	var job_id: int = _next_job_id
	_next_job_id += 1
	var job: Object = ChunkJobScript.new()
	job.mutex = _result_mutex
	job.results = _results
	var callable := Callable(job, "run").bind(c, CoordsScript.SEED, job_id)
	var task_id: int = WorkerThreadPool.add_task(callable)
	_pending[task_id] = {"coord": c, "key": key, "job": job, "job_id": job_id, "started_ms": Time.get_ticks_msec(), "epoch": _generation_epoch}

func _poll_one_completed() -> void:
	if _polled_this_frame >= MAX_CHUNK_GENERATIONS_PER_FRAME:
		return
	for task_id in _pending.keys():
		if not WorkerThreadPool.is_task_completed(int(task_id)):
			continue
		var info: Dictionary = _pending[int(task_id)]
		WorkerThreadPool.wait_for_task_completion(int(task_id))
		var job_id: int = int(info.get("job_id", -1))
		_result_mutex.lock()
		var result: Variant = _results.get(job_id, null)
		_results.erase(job_id)
		_result_mutex.unlock()
		_pending.erase(int(task_id))
		_polled_this_frame += 1
		_last_gen_ms = float(Time.get_ticks_msec() - int(info.get("started_ms", Time.get_ticks_msec())))
		_generated_count += 1
		if int(info.get("epoch", 0)) != _generation_epoch:
			# Generated for a different save slot; never apply it over restored data.
			_stale_results_dropped += 1
			return
		if result is Object:
			_queue_apply(str(info.get("key", "")), info.get("coord", Vector2i.ZERO), result)
		return

## --- Unified FIFO TileMap operation queue ---------------------------------

func _queue_apply(key: String, c: Vector2i, data: Object) -> void:
	if data == null or _queued_keys.has(key):
		return
	_queued_keys[key] = true
	_requested_load_this_frame += 1
	_queued_apply_this_frame += 1
	_ops.append({"kind": "apply", "key": key, "coord": c, "data": data})


func _queue_erase(key: String) -> void:
	if not _active.has(key) or _queued_keys.has(key):
		return
	# Second line of defence: a pinned chunk is never erased, whoever asks.
	if _sim_chunks.has(key):
		return
	var data: Object = _active[key]
	var state: Dictionary = {"key": key, "coord": data.coord, "next": 0, "total": 0}
	if _view != null and _view.has_method("begin_erase"):
		state = _view.call("begin_erase", data)
	_queued_keys[key] = true
	_queued_erase_this_frame += 1
	_ops.append({"kind": "erase", "key": key, "coord": data.coord, "data": data, "state": state})
	# It is no longer an active chunk, but it is not cached/finished until the
	# queued erase executes and reaches _finish_erase().
	_active.erase(key)


## Cancel a queued erase when its chunk re-enters the load radius. Returns the
## preserved ChunkData so callers can repaint it instead of regenerating.
func _cancel_erase(key: String) -> Object:
	for i in range(_ops.size()):
		var op: Dictionary = _ops[i]
		if str(op.get("kind", "")) == "erase" and str(op.get("key", "")) == key:
			var data: Object = op.get("data", null)
			_ops.remove_at(i)
			_queued_keys.erase(key)
			return data
	return null


## Process at most one queued operation per frame under the shared budget.
func _drain_one_op() -> void:
	if not _drain_enabled:
		return
	if _ops.is_empty():
		return
	var op: Dictionary = _ops[0]
	var key: String = str(op.get("key", ""))
	var remaining: int = MAX_TILE_OPERATIONS_PER_FRAME - _tile_ops_last_frame
	if remaining <= 0:
		return
	var kind: String = str(op.get("kind", ""))
	if kind == "apply":
		if not _can_apply_chunk():
			return
		_apply_chunk(op.get("data", null), op.get("coord", Vector2i.ZERO), key)
		_ops.remove_at(0)
		_queued_keys.erase(key)
		return
	if kind == "erase":
		var state: Dictionary = op.get("state", {})
		var used: int = 0
		if _view != null and _view.has_method("erase_chunk_partial"):
			used = int(_view.call("erase_chunk_partial", state, remaining))
		_tile_ops_last_frame += used
		if _view == null or int(state.get("next", 0)) >= int(state.get("total", 0)):
			_finish_erase(op)
			_ops.remove_at(0)
			_queued_keys.erase(key)
		return
	# Unknown entry: drop it so a malformed op cannot stall the whole queue.
	_ops.remove_at(0)
	_queued_keys.erase(key)


func _finish_erase(op: Dictionary) -> void:
	var key: String = str(op.get("key", ""))
	var data: Object = op.get("data", null)
	if data == null:
		return
	if _disk_provider != null and data.modified and _disk_provider.has_method("save_modified_chunk"):
		_disk_provider.call("save_modified_chunk", data)
	if _ore_view != null and _ore_view.has_method("erase_chunk"):
		_ore_view.call("erase_chunk", data)
	_cache_chunk(key, data)
	_unloaded_count += 1


func _apply_chunk(data: Object, c: Vector2i, key: String) -> void:
	if data == null:
		return
	if _view != null and _view.has_method("apply_chunk"):
		var ops: int = int(_view.call("apply_chunk", data))
		var remaining: int = MAX_TILE_OPERATIONS_PER_FRAME - _tile_ops_last_frame
		if ops > remaining:
			_budget_exceeded_count += 1
			push_warning("[ChunkStreamer] tile op budget exceeded: %d > %d" % [ops, remaining])
		_tile_ops_last_frame += ops
		_applied_this_frame += 1
	_active[key] = data
	_loaded_count += 1
	# The resource overlay paints only cells that actually hold ore or a pile,
	# so its ops are counted separately from the terrain budget above.
	if _ore_view != null and _ore_view.has_method("apply_chunk"):
		_ore_view.call("apply_chunk", data)


func _cache_chunk(key: String, data: Object) -> void:
	if not _cached.has(key):
		_cache_order.append(key)
	_cached[key] = data
	while _cache_order.size() > CACHE_LIMIT:
		var old: String = _cache_order.pop_front()
		var evicted: Object = _cached.get(old, null)
		_cached.erase(old)
		# Last reference about to be dropped: a modified chunk must be handed to
		# the save session first, otherwise the eviction silently loses the edits.
		if evicted != null:
			if not evicted.modified:
				_evicted_unmodified += 1
			elif _disk_provider != null and _disk_provider.has_method("save_modified_chunk"):
				_disk_provider.call("save_modified_chunk", evicted)
				_evicted_modified_staged += 1
			else:
				# No session bound (e.g. a scene without save wiring): nothing can
				# receive the data, so record it instead of pretending it was clean.
				_evicted_modified_unstaged += 1

func _take_cached(key: String) -> Object:
	var data: Object = _cached[key]
	_cached.erase(key)
	_cache_order.erase(key)
	return data

## --- Persistence collection ------------------------------------------------

## Every modified ChunkData still owned by the streamer, deduplicated by chunk
## key. Covers _active, _cached, queued apply and queued erase. _pending holds
## generation jobs only (no data yet) and _results holds pure generated data, so
## neither can hide an edit.
func collect_modified_chunks() -> Array:
	var seen: Dictionary = {}
	var result: Array = []
	for bucket in [_active, _cached]:
		for key in (bucket as Dictionary).keys():
			var data: Object = (bucket as Dictionary)[key]
			if data == null or not data.modified:
				continue
			var key_s: String = str(key)
			if seen.has(key_s):
				continue
			seen[key_s] = true
			result.append(data)
	for op in _ops:
		var op_data: Object = (op as Dictionary).get("data", null)
		if op_data == null or not op_data.modified:
			continue
		var op_key: String = str((op as Dictionary).get("key", ""))
		if op_key == "" or seen.has(op_key):
			continue
		seen[op_key] = true
		result.append(op_data)
	return result


## Phase 1 of a save: hand every modified chunk to the current session's
## in-memory dictionary. Nothing is written to disk and no dirty flag is
## cleared here, so a failed save_world() can simply be retried.
func stage_modified_chunks() -> Dictionary:
	var items: Array = collect_modified_chunks()
	var keys: Array = []
	var staged: int = 0
	for data in items:
		keys.append(str((data as Object).key))
		if _disk_provider != null and _disk_provider.has_method("save_modified_chunk"):
			if bool(_disk_provider.call("save_modified_chunk", data)):
				staged += 1
	return {"collected": items.size(), "staged": staged, "keys": keys}

## Read-only terrain lookup for active chunks (used by fog vision).
## Returns -1 when the chunk is not currently active.
func get_terrain_at(world_tile: Vector2i) -> int:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return -1
	return (data_v as Object).get_tile(CoordsScript.world_to_local_tile(world_tile))


## --- MVP-02B surface resources ---------------------------------------------
##
## Queries are scoped to ACTIVE chunks. "available=false" means "this chunk is
## not loaded here", not "no ore": callers must not treat it as a zero result,
## otherwise hidden chunks would look empty instead of unknown.

func get_surface_ore_at(world_tile: Vector2i) -> Dictionary:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return {"available": false}
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	return {
		"available": true,
		"ore_id": int((data_v as Object).call("get_surface_ore_id", local)),
		"remaining": int((data_v as Object).call("get_surface_ore_remaining", local)),
		"ground_id": int((data_v as Object).call("get_ground_ore_id", local)),
		"ground_count": int((data_v as Object).call("get_ground_ore_count", local)),
	}


## The only gameplay write path for surface resources. The chunk stays in
## _active, so its `modified` flag is collected by the normal save pipeline;
## the overlay cell is repainted immediately.
func mine_surface_ore(world_tile: Vector2i) -> Dictionary:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(chunk)
	var data_v: Variant = _active.get(key, null)
	if data_v == null:
		return {"ok": false, "reason": "chunk not active"}
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var result: Dictionary = (data_v as Object).call("mine_one_unit", local)
	if bool(result.get("ok", false)) and _ore_view != null and _ore_view.has_method("refresh_tile"):
		_ore_view.call("refresh_tile", world_tile)
	return result


## Repaint one overlay cell after an external change (tests / fog refresh).
func refresh_ore_tile(world_tile: Vector2i) -> void:
	if _ore_view != null and _ore_view.has_method("refresh_tile"):
		_ore_view.call("refresh_tile", world_tile)


func has_active_chunk_at(world_tile: Vector2i) -> bool:
	return _active.has(CoordsScript.chunk_key(CoordsScript.world_to_chunk(world_tile)))


## Read-only state queries for unload/reload and budget regression tests.
func is_chunk_active(c: Vector2i) -> bool:
	return _active.has(CoordsScript.chunk_key(c))


func is_chunk_cached(c: Vector2i) -> bool:
	return _cached.has(CoordsScript.chunk_key(c))


func is_chunk_queued_apply(c: Vector2i) -> bool:
	var key: String = CoordsScript.chunk_key(c)
	for op in _ops:
		var d: Dictionary = op
		if str(d.get("kind", "")) == "apply" and str(d.get("key", "")) == key:
			return true
	return false


func get_active_chunk(c: Vector2i) -> Object:
	return _active.get(CoordsScript.chunk_key(c), null)


func cache_size() -> int:
	return _cached.size()


func pending_generation_count() -> int:
	return _pending.size()


func eviction_stats() -> Dictionary:
	return {
		"cache_size": _cached.size(),
		"cache_limit": CACHE_LIMIT,
		"evicted_modified_staged": _evicted_modified_staged,
		"evicted_modified_unstaged": _evicted_modified_unstaged,
		"evicted_unmodified": _evicted_unmodified,
	}


## Test-only control: freeze/resume the unified queue so a queued erase or
## queued apply can be observed deterministically. Default is enabled and normal
## gameplay never calls this.
func set_drain_enabled(enabled: bool) -> void:
	_drain_enabled = enabled


func is_drain_enabled() -> bool:
	return _drain_enabled


func is_chunk_erasing(c: Vector2i) -> bool:
	var key: String = CoordsScript.chunk_key(c)
	for op in _ops:
		var d: Dictionary = op
		if str(d.get("kind", "")) == "erase" and str(d.get("key", "")) == key:
			return true
	return false


## Snapshot OreView's lifetime counters and accumulate their deltas. This
## includes writes caused by FogController.refresh_tiles(), single-tile mining
## refreshes, chunk apply, and chunk erase rather than only streamer-owned calls.
## Overlay work remains separately accounted from the terrain 1024-op budget.
func _record_ore_view_ops() -> void:
	if _ore_view == null or not _ore_view.has_method("ops_since_start"):
		return
	var stats: Dictionary = _ore_view.call("ops_since_start")
	var set_now: int = int(stats.get("ore_set", 0))
	var erased_now: int = int(stats.get("ore_erased", 0))
	var set_delta: int = maxi(0, set_now - _ore_last_set_snapshot)
	var erased_delta: int = maxi(0, erased_now - _ore_last_erased_snapshot)
	_ore_last_set_snapshot = set_now
	_ore_last_erased_snapshot = erased_now
	_ore_set_ops += set_delta
	_ore_erased_ops += erased_delta
	_ore_set_ops_this_frame += set_delta
	_ore_erased_ops_this_frame += erased_delta


func reset_tile_ops_stats() -> void:
	_max_frame_ops = 0
	_budget_exceeded_count = 0
	_frame_ops_log.clear()


func _count_kind(kind: String) -> int:
	var n: int = 0
	for op in _ops:
		if str((op as Dictionary).get("kind", "")) == kind:
			n += 1
	return n


## Per-frame TileMap budget evidence: every recorded frame is one real frame
## of _process(), with apply + erase operations counted together.
func get_tile_ops_stats() -> Dictionary:
	var view_ops: Dictionary = {}
	if _view != null and _view.has_method("ops_since_start"):
		view_ops = _view.call("ops_since_start")
	return {
		"budget": MAX_TILE_OPERATIONS_PER_FRAME,
		"frames_recorded": _frame_ops_log.size(),
		"max_frame_ops": _max_frame_ops,
		"last_frame_ops": _tile_ops_last_frame,
		"budget_exceeded": _budget_exceeded_count,
		"queue_remaining": _ops.size(),
		"queued_apply": _count_kind("apply"),
		"queued_erase": _count_kind("erase"),
		"queued_apply_this_frame": _queued_apply_this_frame,
		"queued_erase_this_frame": _queued_erase_this_frame,
		"requested_load_this_frame": _requested_load_this_frame,
		"view_applied": int(view_ops.get("applied", 0)),
		"view_erased": int(view_ops.get("erased", 0)),
		"view_refreshed": int(view_ops.get("refreshed", 0)),
		"ore_set_this_frame": _ore_set_ops_this_frame,
		"ore_erased_this_frame": _ore_erased_ops_this_frame,
		"ore_set_total": _ore_set_ops,
		"ore_erased_total": _ore_erased_ops,
		"per_frame": _frame_ops_log.duplicate(),
	}


func get_debug_stats() -> Dictionary:
	return {
		"seed": CoordsScript.SEED,
		"camera_chunk": _camera_chunk(),
		"active_chunks": _active.size(),
		"cached_chunks": _cached.size(),
		"pending_chunks": _pending.size(),
		"generated": _generated_count,
		"loaded": _loaded_count,
		"unloaded": _unloaded_count,
		"cache_hits": _cache_hits,
		"disk_hits": _disk_hits,
		"last_gen_ms": _last_gen_ms,
		"tile_ops_last_frame": _tile_ops_last_frame,
		"tile_ops_max_frame": _max_frame_ops,
		"budget_exceeded": _budget_exceeded_count,
		"op_queue_size": _ops.size(),
		"queued_apply": _count_kind("apply"),
		"queued_erase": _count_kind("erase"),
		"evicted_modified_staged": _evicted_modified_staged,
		"evicted_modified_unstaged": _evicted_modified_unstaged,
		"evicted_unmodified": _evicted_unmodified,
		"ore_overlay_attached": _ore_view != null,
		"ore_set_ops": _ore_set_ops,
		"ore_erased_ops": _ore_erased_ops,
		"ore_set_ops_last_frame": _ore_set_ops_this_frame,
		"ore_erased_ops_last_frame": _ore_erased_ops_this_frame,
		"drain_enabled": _drain_enabled,
		"generation_epoch": _generation_epoch,
		"stale_results_dropped": _stale_results_dropped,
	}
