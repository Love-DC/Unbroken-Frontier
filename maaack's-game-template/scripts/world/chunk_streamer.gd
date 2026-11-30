class_name ChunkStreamer
extends Node

## Main-thread-only chunk streaming. Background tasks return pure ChunkData.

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
var _pending: Dictionary = {}
var _results: Dictionary = {}
var _result_mutex: Mutex = Mutex.new()
var _next_job_id: int = 1

var _view: Object = null
var _camera: Camera2D = null
var _disk_provider: Object = null

var _generated_count: int = 0
var _loaded_count: int = 0
var _unloaded_count: int = 0
var _cache_hits: int = 0
var _disk_hits: int = 0
var _last_gen_ms: float = 0.0
var _tile_ops_last_frame: int = 0
var _applied_this_frame: int = 0

func _ready() -> void:
	if _view == null:
		_view = get_parent().get_node_or_null("TileMapLayer")
	if _camera == null:
		_camera = get_parent().get_node_or_null("Camera2D")

func set_view(view: Object) -> void:
	_view = view

func set_camera(camera: Camera2D) -> void:
	_camera = camera

func set_disk_provider(provider: Object) -> void:
	_disk_provider = provider

func _process(delta: float) -> void:
	_tile_ops_last_frame = 0
	_applied_this_frame = 0
	var center: Vector2i = _camera_chunk()
	_update_ranges(center)
	_poll_one_completed()
	_flush_dirty()

func _camera_chunk() -> Vector2i:
	if _camera == null:
		return Vector2i.ZERO
	var p: Vector2 = _camera.global_position
	var world_tile := Vector2i(int(floor(p.x / float(CoordsScript.TILE_SIZE))), int(floor(p.y / float(CoordsScript.TILE_SIZE))))
	return CoordsScript.world_to_chunk(world_tile)

func _in_radius(c: Vector2i, center: Vector2i, radius: int) -> bool:
	return absi(c.x - center.x) <= radius and absi(c.y - center.y) <= radius

## Shared per-frame budget guard for every chunk-apply path (cached / disk /
## generated). One chunk is 32x32 = 1024 tile operations, so at most one may be
## applied per frame. Without this, returning from a long move can restore many
## cached chunks in a single frame and flood the TileMap with 1024*N writes.
func _can_apply_chunk() -> bool:
	if _applied_this_frame >= MAX_CHUNK_GENERATIONS_PER_FRAME:
		return false
	var ops_per_chunk: int = CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE
	return _tile_ops_last_frame + ops_per_chunk <= MAX_TILE_OPERATIONS_PER_FRAME


func _update_ranges(center: Vector2i) -> void:
	var keep: Dictionary = {}
	var budget_exhausted: bool = false
	for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		if budget_exhausted:
			break
		for dy in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			var c := Vector2i(center.x + dx, center.y + dy)
			var key: String = CoordsScript.chunk_key(c)
			keep[key] = c
			if _active.has(key) or _is_pending_key(key):
				continue
			if _cached.has(key):
				if not _can_apply_chunk():
					budget_exhausted = true
					break
				var data: Object = _take_cached(key)
				_apply_chunk(data, c, key)
				_cache_hits += 1
				continue
			if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") and bool(_disk_provider.call("has_modified_chunk", key)):
				if not _can_apply_chunk():
					budget_exhausted = true
					break
				var disk_data: Object = _disk_provider.call("load_modified_chunk", key)
				if disk_data != null:
					_apply_chunk(disk_data, c, key)
					_disk_hits += 1
					continue
			_enqueue(c, key)

	for key in _active.keys():
		var c: Vector2i = _active[key].coord
		if not _in_radius(c, center, UNLOAD_RADIUS):
			_unload(key)

func _is_pending_key(key: String) -> bool:
	for info in _pending.values():
		if str((info as Dictionary).get("key", "")) == key:
			return true
	return false

func _enqueue(c: Vector2i, key: String) -> void:
	if _pending.size() >= MAX_CHUNK_GENERATIONS_PER_FRAME * 16:
		return
	var job_id: int = _next_job_id
	_next_job_id += 1
	var job: Object = ChunkJobScript.new()
	job.mutex = _result_mutex
	job.results = _results
	var callable := Callable(job, "run").bind(c, CoordsScript.SEED, job_id)
	var task_id: int = WorkerThreadPool.add_task(callable)
	_pending[task_id] = {"coord": c, "key": key, "job": job, "job_id": job_id, "started_ms": Time.get_ticks_msec()}

func _poll_one_completed() -> void:
	if _applied_this_frame >= MAX_CHUNK_GENERATIONS_PER_FRAME:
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
		_last_gen_ms = float(Time.get_ticks_msec() - int(info.get("started_ms", Time.get_ticks_msec())))
		_generated_count += 1
		if result is Object:
			_apply_chunk(result, info.get("coord", Vector2i.ZERO), str(info.get("key", "")))
		return

func _apply_chunk(data: Object, c: Vector2i, key: String) -> void:
	if _view != null and _view.has_method("apply_chunk"):
		var ops: int = int(_view.call("apply_chunk", data))
		var remaining: int = MAX_TILE_OPERATIONS_PER_FRAME - _tile_ops_last_frame
		if ops > remaining:
			push_warning("[ChunkStreamer] tile op budget exceeded: %d > %d" % [ops, remaining])
		_tile_ops_last_frame += ops
		_applied_this_frame += 1
	_active[key] = data
	_loaded_count += 1

func _unload(key: String) -> void:
	var data: Object = _active[key]
	if _view != null and _view.has_method("erase_chunk"):
		_view.call("erase_chunk", data)
	if _disk_provider != null and data.modified and _disk_provider.has_method("save_modified_chunk"):
		_disk_provider.call("save_modified_chunk", data)
	_cache_chunk(key, data)
	_active.erase(key)
	_unloaded_count += 1

func _cache_chunk(key: String, data: Object) -> void:
	if not _cached.has(key):
		_cache_order.append(key)
	_cached[key] = data
	while _cache_order.size() > CACHE_LIMIT:
		var old: String = _cache_order.pop_front()
		_cached.erase(old)

func _take_cached(key: String) -> Object:
	var data: Object = _cached[key]
	_cached.erase(key)
	_cache_order.erase(key)
	return data

func _flush_dirty() -> void:
	if _disk_provider == null or not _disk_provider.has_method("save_modified_chunk"):
		return
	for key in _active.keys():
		var data: Object = _active[key]
		if data.modified:
			_disk_provider.call("save_modified_chunk", data)
			data.modified = false

## Read-only terrain lookup for active chunks (used by fog vision).
## Returns -1 when the chunk is not currently active.
func get_terrain_at(world_tile: Vector2i) -> int:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return -1
	return (data_v as Object).get_tile(CoordsScript.world_to_local_tile(world_tile))


## Read-only state queries for unload/reload regression tests.
func is_chunk_active(c: Vector2i) -> bool:
	return _active.has(CoordsScript.chunk_key(c))


func is_chunk_cached(c: Vector2i) -> bool:
	return _cached.has(CoordsScript.chunk_key(c))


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
	}
