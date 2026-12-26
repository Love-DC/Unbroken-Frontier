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
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const BoundsScript := preload("res://scripts/world/world_chunk_bounds.gd")
const ChunkJobScript = preload("res://scripts/world/chunk_job.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const PlantHistoryViewScript = preload("res://scripts/world/plant_history_view.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const TreeTypesScript = preload("res://scripts/world/tree_types.gd")
const TreeHistoryViewScript = preload("res://scripts/world/tree_history_view.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const LOAD_RADIUS: int = 3
const UNLOAD_RADIUS: int = 5
const CACHE_LIMIT: int = 256
## Historical replay reads the 3x3 neighbourhood of one target chunk, so the
## working set is bounded by the loaded area rather than by how far the player
## has explored. Reuse the chunk cache limit instead of inventing a second
## policy; 256 baselines cover the whole 9x9 neighbourhood span an active area
## can touch, so normal play never thrashes it.
const ECOLOGY_BASELINE_CACHE_LIMIT: int = CACHE_LIMIT
const MAX_CHUNK_GENERATIONS_PER_FRAME: int = 1
const MAX_TILE_OPERATIONS_PER_FRAME: int = 1024

var _active: Dictionary = {}
# Resident only. Store packed copies, never aliases to in-place ecology writes.
var _chop_index: Dictionary = {}
var _cached: Dictionary = {}
var _cache_order: Array[String] = []
var _cache_retry_index := 0
var _cache_refused_frame := -1
var _pending: Dictionary = {}
# Main-thread index; count all outstanding tasks, including previous epochs.
var _pending_by_key: Dictionary = {}
var _results: Dictionary = {}
var _result_mutex: Mutex = Mutex.new()
var _next_job_id: int = 1

## Simulation pins: chunks that must stay loadable/active even when the camera is
## far away, because a colonist is walking there or working there. Replaced
## wholesale by set_simulation_chunks() every controller frame; a pinned chunk is
## both force-loaded and never unloaded. The set stays tiny on purpose (worker
## chunk + target chunk), so the world is not pinned as a whole.
var _pinned: Dictionary = {}

# Strings depend only on the camera chunk, not its pixel position or zoom.
var _camera_key_center := Vector2i.ZERO
var _camera_keys: Dictionary[Vector2i, String] = {}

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

## Issue #21 plant overlay (PlantView). Optional, like the ore overlay: a scene
## without it still generates, harvests, corrupts and saves the plant layer.
var _plant_view: Object = null
var _plant_set_ops: int = 0
var _plant_erased_ops: int = 0
var _plant_last_set_snapshot: int = 0
var _plant_last_erased_snapshot: int = 0

## Issue #34-A tree overlay. Optional: logic never depends on a view being
## present, but the real-window screenshot scene uses it to draw a single
## TileMapLayer for all trees (never one Node per tree).
var _tree_view: Object = null

## Issue #82 fauna bookkeeping. The cursor is separate from the plant one for the
## same reason the tree cursor is: each channel owns its own bounded budget.
var _fauna_cursor: int = 0
var _fauna_ticks: int = 0
var _fauna_last_stats: Dictionary = {}
var _fauna_slices_total: int = 0
var _fauna_born_total: int = 0
var _fauna_died_total: int = 0
var _fauna_transfer_landed: int = 0
var _fauna_biomass_eaten_total: float = 0.0
## Per-tick terrain projection (chunk key -> tiles). Cleared at the start of every
## fauna tick so a terrain edit is visible to the next tick, never inside one.
var _fauna_terrain_cache: Dictionary = {}
## Transfer-landing failures by reason. A border that silently refuses an animal
## is the exact defect the issue calls out, so the counters are part of the
## evidence rather than a hidden drop.
var _fauna_land_failures: Dictionary = {}
## A destination with fauna history ahead of an inbound source waits for that
## source to catch up before accepting the transfer. This is transient scheduling
## state, not another persisted population or ecology channel.
var _fauna_inbound_waiters: Dictionary = {}

## Issue #82 fauna overlay. Optional, like the other overlays: the ecology runs
## and persists without a view, and the layer is a pure projection of world
## state (one TileMapLayer, never one Node per animal).
var _fauna_view: Object = null

## Shared Walkability/ColonyState query for fauna movement. Injected by the
## controller because the streamer must not own a second building rule: a
## finished building blocks, a blueprint does not, and a corner cut needs both
## side cells clear. An absent query only affects standalone ecology callers.
var _fauna_blocked_query: Callable = Callable()


func set_fauna_blocked_query(query: Callable) -> void:
	_fauna_blocked_query = query

## Ecology ticking is bounded in chunks per call, not in cells per frame. The
## cursor walks the active set round-robin, so a large loaded area is caught up
## over several ticks instead of in one long frame.
const ECOLOGY_CHUNKS_PER_TICK: int = 2
## Explicit per-tick ceiling for historical neighbour replay. Each historical
## chunk may use at most PlantHistoryView.MAX_SLICES_PER_TICK (2) slices; the
## shipped round-robin touches at most ECOLOGY_CHUNKS_PER_TICK chunks, so the
## whole tick is hard-bounded at four neighbour slices no matter how large the
## world-time backlog is.
const MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK: int = 2
const MAX_HISTORY_VIEW_SLICES_PER_TICK: int = ECOLOGY_CHUNKS_PER_TICK * MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK

## Tree dispersal is replayed on the same bounded budget as plants: at most two
## slices per ticked chunk, and the 3x3 neighbour view advances one slice per
## target slice, so a tick can never turn into an unbounded catch-up.
const TREE_SLICES_PER_CHUNK_TICK: int = 2
const TREE_SLICES_PER_TICK: int = ECOLOGY_CHUNKS_PER_TICK * TREE_SLICES_PER_CHUNK_TICK
var _ecology_cursor: int = 0
var _ecology_ticks: int = 0
var _ecology_grown_total: int = 0
var _ecology_spread_total: int = 0
var _ecology_corruption_cleared: int = 0
var _ecology_last_stats: Dictionary = {}
## Current tick's time-aware neighbour view. It is selected from the per-chunk
## cache below, never rebuilt unconditionally: a target with a multi-tick
## backlog must keep the same view so its clock advances with the target.
var _ecology_history: Object = null
## key -> {"view": PlantHistoryView, "owner": ChunkData}. One persistent view
## per target chunk, dropped when that chunk is unloaded or replaced.
var _ecology_history_by_chunk: Dictionary = {}
## Fauna (10s slices) reads a plant history that can lag independently from the
## live 20s plant spread channel. This view is derived/read-only, never a second
## authoritative plant inventory.
var _fauna_history_by_chunk: Dictionary = {}
var _ecology_history_created_total: int = 0
var _ecology_history_budget_deferred_total: int = 0
## Tree equivalents. A tree replay view is time-aware for the same reason the
## plant one is: a historical slice must observe a neighbour at that slice's
## simulated time, never at the replay's wall-clock time.
var _tree_history_by_chunk: Dictionary = {}
var _tree_history_created_total: int = 0
var _tree_history_budget_deferred_total: int = 0
var _tree_history: Object = null
var _tree_grown_total: int = 0
var _tree_established_total: int = 0
var _tree_unresolved_total: int = 0
## Lazily built noise field for the single-cell baseline lookup. Rebuilding a
## FastNoiseLite per query would make the live seed check the slowest part of a
## tick; the field itself is immutable.
var _baseline_tree_noise: FastNoiseLite = null
## Deterministic baselines are immutable and expensive to regenerate, so the
## replay view copies from this cache instead of running generate() for every
## neighbour on every ecology tick. It is a bounded LRU: exploring an unlimited
## map must not keep every baseline ever visited alive. `_ecology_baseline_order`
## is oldest-first, matching `_cache_order` for the chunk cache.
var _ecology_baseline_cache: Dictionary = {}
var _ecology_baseline_order: Array[String] = []
var _ecology_baseline_evicted: int = 0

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
const FRAME_OPS_HISTORY_LIMIT: int = 8192
var _frame_ops_log: Array[int] = []
var _frame_ops_head: int = 0
var _queued_apply_this_frame: int = 0
var _queued_erase_this_frame: int = 0
var _requested_load_this_frame: int = 0

## Persistence bookkeeping / test hooks.
var _evicted_modified_staged: int = 0
var _evicted_modified_unstaged: int = 0
var _evicted_ecology_staged: int = 0
var _evicted_unmodified: int = 0
var _drain_enabled: bool = true
## Bumped on every provider rebind. Generation results that started before the
## rebind belong to the previous world and are discarded instead of applied.
var _generation_epoch: int = 0
var _outdated_generated_cached: int = 0
# Metadata-only bypasses are bounded separately from actual paint operations.
const MAX_OUTDATED_GENERATED_BYPASSES_PER_FRAME: int = 4
var _stale_results_dropped: int = 0
## Fixed for this stream. Rebinding a provider refreshes world data, not policy.
var _generate_corruption: bool = true
var _world_bounds: BoundsScript.Finite = null

func _init(generate_corruption: bool = true) -> void:
	_generate_corruption = generate_corruption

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


func set_plant_view(view: Object) -> void:
	_plant_view = view


func set_tree_view(view: Object) -> void:
	_tree_view = view


func set_fauna_view(view: Object) -> void:
	_fauna_view = view


## Replace the simulation pin set. `cells` holds chunk coordinates (Vector2i).
## Called by the controller with the chunks of every colonist that currently has
## a move or work target. Passing an empty array releases everything.
func set_simulation_chunks(cells: Array) -> void:
	var next: Dictionary = {}
	for cell in cells:
		if cell is Vector2i:
			var coord: Vector2i = cell as Vector2i
			if _allows_chunk(coord):
				next[CoordsScript.chunk_key(coord)] = coord
	_pinned = next


func pinned_chunk_count() -> int:
	return _pinned.size()


func is_pinned_chunk(c: Vector2i) -> bool:
	return _pinned.has(CoordsScript.chunk_key(c))


func pinned_chunk_keys() -> Array:
	var keys: Array = _pinned.keys()
	keys.sort()
	return keys

## Bind the save session used to restore modified chunks. Chunks that are
## already live keep their current data; call rebind_disk_provider() when the
## session changes (save-slot switch) and stale data must be replaced.
func set_disk_provider(provider: Object) -> void:
	_disk_provider = provider
	for key_v in _active.keys():
		_attach_plant_history_source(_active[key_v] as Object)
	for key_v in _cached.keys():
		_attach_plant_history_source(_cached[key_v] as Object)
	for op_v in _ops:
		var op: Dictionary = op_v as Dictionary
		_attach_plant_history_source(op.get("data", null) as Object)


func _attach_plant_history_source(data: Object) -> void:
	if data == null or _disk_provider == null:
		return
	if _disk_provider.has_method("attach_plant_history_source"):
		_disk_provider.call("attach_plant_history_source", data)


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
## The optional policy is installed only after staging the previous world's
## modifications and invalidating its queued workers, before any target generation.
## A null extent selects the legacy unbounded policy.
func rebind_disk_provider(provider: Object, generate_corruption: Variant = null,
		world_bounds: BoundsScript.Finite = null) -> Dictionary:
	var previous: Object = _disk_provider
	var preserved: int = 0
	if previous != null and previous.has_method("save_modified_chunk"):
		for key in _cached.keys():
			var cached_data: Object = _cached[key]
			if _is_dirty(cached_data):
				previous.call("save_modified_chunk", cached_data)
				preserved += 1
		for op in _ops:
			var op_data: Object = op.get("data", null)
			if _is_dirty(op_data):
				previous.call("save_modified_chunk", op_data)
				preserved += 1
		for key in _active.keys():
			var active_data: Object = _active[key]
			if _is_dirty(active_data):
				previous.call("save_modified_chunk", active_data)
				preserved += 1

	# Reset old-slot visuals even when their pending erases no longer have active chunks.
	for layer in [_view, _ore_view, _plant_view, _tree_view, _fauna_view]:
		if layer != null and layer.has_method("reset_view"):
			layer.call("reset_view")

	var dropped_ops: int = _ops.size()
	var dropped_cached: int = _cached.size()
	_ops.clear()
	_queued_keys.clear()
	_cached.clear()
	_cache_order.clear()
	# The same seed and coordinates can have different species in the next
	# slot. Drop derived baselines and replay views along with their owners.
	_ecology_baseline_cache.clear()
	_ecology_baseline_order.clear()
	_ecology_history_by_chunk.clear()
	_ecology_history = null
	_tree_history_by_chunk.clear()
	_tree_history = null
	_fauna_history_by_chunk.clear()
	_generation_epoch += 1
	if generate_corruption is bool:
		_generate_corruption = generate_corruption
	_disk_provider = provider
	_world_bounds = world_bounds
	for pinned_key in _pinned.keys():
		if not _allows_chunk(_pinned[pinned_key]):
			_pinned.erase(pinned_key)

	var restored: int = 0
	var regenerated: int = 0
	var dropped_outside: int = 0
	_chop_index.clear()
	for key in _active.keys():
		var current: Object = _active[key]
		if current == null:
			continue
		var coord: Vector2i = current.coord
		if not _allows_chunk(coord):
			_active.erase(key)
			dropped_outside += 1
			continue
		var next_data: Object = null
		if provider != null and provider.has_method("has_modified_chunk") and bool(provider.call("has_modified_chunk", key)):
			next_data = provider.call("load_modified_chunk", key)
			if next_data != null:
				restored += 1
		if next_data == null:
			next_data = GeneratorScript.generate(coord, CoordsScript.SEED, {}, _generate_corruption)
			regenerated += 1
		_active[key] = next_data
		_queue_apply(key, coord, next_data)

	return {
		"preserved_to_previous_session": preserved,
		"dropped_ops": dropped_ops,
		"dropped_cached": dropped_cached,
		"dropped_outside_bounds": dropped_outside,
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
	_record_plant_view_ops()
	var center: Vector2i = _camera_chunk()
	# A refused erase still owns its data at the FIFO head. Do not grow the
	# queue while it waits. A camera return or a new pin may reclaim that op.
	if not _ops.is_empty() and bool(_ops[0].get("cache_blocked", false)):
		var coord: Vector2i = _ops[0].coord
		var key: String = _ops[0].key
		if _pinned.has(key) or _in_radius(coord, center, LOAD_RADIUS):
			_ensure_chunk(coord, key)
	else:
		_update_ranges(center)
	_poll_one_completed()
	_drain_one_op()
	# Apply/erase and mining can also write the overlay during this call.
	_record_ore_view_ops()
	_record_plant_view_ops()
	_max_frame_ops = maxi(_max_frame_ops, _tile_ops_last_frame)
	_record_frame_ops(_tile_ops_last_frame)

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


func _camera_load_keys(center: Vector2i) -> Dictionary[Vector2i, String]:
	if _camera_keys.is_empty() or _camera_key_center != center:
		var keys: Dictionary[Vector2i, String] = {}
		for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			for dy in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
				var coord := center + Vector2i(dx, dy)
				keys[coord] = CoordsScript.chunk_key(coord)
		_camera_key_center = center
		_camera_keys = keys
	return _camera_keys


func _update_ranges(center: Vector2i) -> void:
	# Keep every eligibility/retry check and the existing insertion order. The
	# cache holds only static keys, never whether a chunk is active or legal.
	var camera_keys := _camera_load_keys(center)
	for coord: Vector2i in camera_keys:
		_ensure_chunk(coord, camera_keys[coord])
	# Pinned chunks are loaded even when the camera is elsewhere. Without this a
	# colonist working off-screen would stand in an unloaded chunk, and mining
	# (which needs the live ChunkData) could never commit.
	for key in _pinned.keys():
		_ensure_chunk(_pinned[key] as Vector2i, str(key))

	for key in _active.keys():
		if _pinned.has(key):
			continue
		var c: Vector2i = (_active[key] as Object).coord
		if not _in_radius(c, center, UNLOAD_RADIUS):
			_queue_erase(key)


func _allows_chunk(coord: Vector2i) -> bool:
	return _world_bounds == null or _world_bounds.contains_chunk(coord)


## Bring one chunk into (or closer to) the active set: cancel a pending erase,
## reuse the LRU cache, read the save session, or queue a background generation.
func _ensure_chunk(c: Vector2i, key: String) -> void:
	if not _allows_chunk(c):
		return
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

func _is_pending_key(key: String) -> bool:
	return _pending_by_key.has(key)

func _enqueue(c: Vector2i, key: String) -> void:
	if _pending.size() >= MAX_CHUNK_GENERATIONS_PER_FRAME * 16:
		return
	_requested_load_this_frame += 1
	var job_id: int = _next_job_id
	_next_job_id += 1
	var job: Object = ChunkJobScript.new(_generate_corruption)
	job.mutex = _result_mutex
	job.results = _results
	var callable := Callable(job, "run").bind(c, CoordsScript.SEED, job_id)
	var task_id: int = WorkerThreadPool.add_task(callable)
	_pending[task_id] = {"coord": c, "key": key, "job": job, "job_id": job_id, "started_ms": Time.get_ticks_msec(), "epoch": _generation_epoch}
	_pending_by_key[key] = int(_pending_by_key.get(key, 0)) + 1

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
		var key := str(info.get("key", ""))
		var outstanding := int(_pending_by_key.get(key, 0)) - 1
		if outstanding > 0:
			_pending_by_key[key] = outstanding
		else:
			_pending_by_key.erase(key)
		_polled_this_frame += 1
		_last_gen_ms = float(Time.get_ticks_msec() - int(info.get("started_ms", Time.get_ticks_msec())))
		_generated_count += 1
		if int(info.get("epoch", 0)) != _generation_epoch:
			# Generated for a different save slot; never apply it over restored data.
			_stale_results_dropped += 1
			return
		if result is Object and not _active.has(key) and not _queued_keys.has(key):
			var coord: Vector2i = info.get("coord", Vector2i.ZERO)
			# Re-use the current epoch's writable owner. While generation was
			# pending, a cross-chunk write could have staged a nonresident chunk.
			if _cached.has(key):
				_queue_apply(key, coord, _take_cached(key))
			elif _disk_provider != null and _disk_provider.has_method("has_modified_chunk") \
					and bool(_disk_provider.call("has_modified_chunk", key)):
				var staged: Object = _disk_provider.call("load_modified_chunk", key)
				if staged != null:
					_queue_apply(key, coord, staged)
				else:
					_queue_apply(key, coord, result, int(info.get("epoch", -1)))
			else:
				_queue_apply(key, coord, result, int(info.get("epoch", -1)))
		return

## --- Unified FIFO TileMap operation queue ---------------------------------

func _queue_apply(key: String, c: Vector2i, data: Object,
		generated_epoch: int = -1) -> void:
	if data == null or _queued_keys.has(key):
		return
	_queued_keys[key] = true
	_requested_load_this_frame += 1
	_queued_apply_this_frame += 1
	var op: Dictionary = {"kind": "apply", "key": key, "coord": c, "data": data}
	if generated_epoch >= 0:
		op["generated_epoch"] = generated_epoch
	_ops.append(op)


func _queue_erase(key: String) -> void:
	if not _active.has(key) or _queued_keys.has(key):
		return
	# A pinned chunk is being simulated; unloading it would silently break the
	# colonist working there. It is unloaded by the next unpinned pass.
	if _pinned.has(key):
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
	_chop_index.erase(key)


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


## Only pure worker results can bypass paint. Cached/rebound/dirty chunks
## and any coordinates the player still needs follow the unmodified queue.
func _cache_obsolete_generated_apply(op: Dictionary) -> bool:
	if str(op.get("kind", "")) != "apply" or int(op.get("generated_epoch", -1)) != _generation_epoch:
		return false
	var key: String = str(op.get("key", ""))
	var coord: Vector2i = op.get("coord", Vector2i.ZERO)
	if key.is_empty() or _pinned.has(key) or _active.has(key) or _cached.has(key) \
			or _in_radius(coord, _camera_chunk(), UNLOAD_RADIUS) or not _allows_chunk(coord):
		return false
	var data: Object = op.get("data", null) as Object
	if data == null or _is_dirty(data):
		return false
	if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") \
			and bool(_disk_provider.call("has_modified_chunk", key)):
		return false
	# It was never active/painted, so an erase is not needed. A later return
	# uses existing _ensure_chunk -> _take_cached -> FIFO and paints once.
	# A pure, obsolete worker result has no edits: discard it if cache is full.
	if _cache_chunk(key, data):
		_outdated_generated_cached += 1
	return true


## Process at most one actual queued paint/erase operation per frame. A few
## obsolete pure-generation records may be moved to cache, without using
## terrain budget or overtaking an operation that still needs to be painted.
func _drain_one_op() -> void:
	if not _drain_enabled or _ops.is_empty():
		return
	var remaining: int = MAX_TILE_OPERATIONS_PER_FRAME - _tile_ops_last_frame
	if remaining <= 0:
		return
	for _bypass in MAX_OUTDATED_GENERATED_BYPASSES_PER_FRAME:
		if _ops.is_empty() or not _cache_obsolete_generated_apply(_ops[0]):
			break
		var cached_op: Dictionary = _ops.pop_front()
		_queued_keys.erase(str(cached_op.get("key", "")))
	if _ops.is_empty():
		return
	var op: Dictionary = _ops[0]
	var key: String = str(op.get("key", ""))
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
		if not op.get("cache_blocked", false) and _view != null and _view.has_method("erase_chunk_partial"):
			used = int(_view.call("erase_chunk_partial", state, remaining))
		_tile_ops_last_frame += used
		if _view == null or int(state.get("next", 0)) >= int(state.get("total", 0)):
			if not _finish_erase(op):
				op["cache_blocked"] = true
				return
			_ops.remove_at(0)
			_queued_keys.erase(key)
		return
	# Unknown entry: drop it so a malformed op cannot stall the whole queue.
	_ops.remove_at(0)
	_queued_keys.erase(key)


func _finish_erase(op: Dictionary) -> bool:
	var key: String = str(op.get("key", ""))
	var data: Object = op.get("data", null)
	if data == null:
		return true
	if not _cache_chunk(key, data):
		return false
	if _disk_provider != null and _is_dirty(data) and _disk_provider.has_method("save_modified_chunk"):
		_disk_provider.call("save_modified_chunk", data)
	if _ore_view != null and _ore_view.has_method("erase_chunk"):
		_ore_view.call("erase_chunk", data)
	if _plant_view != null and _plant_view.has_method("erase_chunk"):
		_plant_view.call("erase_chunk", data)
	if _tree_view != null and _tree_view.has_method("erase_chunk"):
		_tree_view.call("erase_chunk", data)
	if _fauna_view != null and _fauna_view.has_method("erase_chunk"):
		_fauna_view.call("erase_chunk", data)
	_unloaded_count += 1
	return true


func _apply_chunk(data: Object, c: Vector2i, key: String) -> void:
	if data == null:
		return
	_attach_plant_history_source(data)
	# Terrain and overlays must see the same resident chunk on their first paint.
	_active[key] = data
	if _view != null and _view.has_method("apply_chunk"):
		var ops: int = int(_view.call("apply_chunk", data))
		var remaining: int = MAX_TILE_OPERATIONS_PER_FRAME - _tile_ops_last_frame
		if ops > remaining:
			_budget_exceeded_count += 1
			push_warning("[ChunkStreamer] tile op budget exceeded: %d > %d" % [ops, remaining])
		_tile_ops_last_frame += ops
		_applied_this_frame += 1
	_loaded_count += 1
	# The resource overlay paints only cells that actually hold ore or a pile,
	# so its ops are counted separately from the terrain budget above.
	if _ore_view != null and _ore_view.has_method("apply_chunk"):
		_ore_view.call("apply_chunk", data)
	if _plant_view != null and _plant_view.has_method("apply_chunk"):
		_plant_view.call("apply_chunk", data)
	if _tree_view != null and _tree_view.has_method("apply_chunk"):
		_tree_view.call("apply_chunk", data)
	if _fauna_view != null and _fauna_view.has_method("apply_chunk"):
		_fauna_view.call("apply_chunk", data)


## Acquire a slot before publishing a new mutable owner. At most one refused
## provider call per frame; rotate the candidate so one bad chunk cannot pin
## other stageable ones. Clean alternatives need no provider or disk work.
func _make_cache_room(keep_center: Variant = null) -> bool:
	var n := _cache_order.size()
	if n < CACHE_LIMIT:
		return true
	var start := _cache_retry_index % n
	var frame := Engine.get_process_frames()
	for offset: int in n:
		var i: int = (start + offset) % n
		var old: String = _cache_order[i]
		var victim: Object = _cached[old]
		# Preserve the ordinary LRU exactly; protect this neighbourhood only on
		# a refused handoff's alternative-victim path.
		if (_cache_refused_frame == frame or start != 0) and keep_center is Vector2i \
				and _in_radius(victim.coord, keep_center, 1):
			continue
		if _is_dirty(victim):
			if _cache_refused_frame == frame:
				continue
			if _disk_provider == null or not _disk_provider.has_method("save_modified_chunk") \
					or not bool(_disk_provider.call("save_modified_chunk", victim)):
				_cache_refused_frame = frame
				_cache_retry_index = (i + 1) % n
				continue
			if victim.modified:
				_evicted_modified_staged += 1
			else:
				_evicted_ecology_staged += 1
		else:
			_evicted_unmodified += 1
		_cache_order.remove_at(i)
		_cached.erase(old)
		_cache_retry_index = 0
		return true
	return false


func _cache_chunk(key: String, data: Object) -> bool:
	if _cached.has(key):
		return is_same(_cached[key], data)
	if not _make_cache_room():
		return false
	_cache_order.append(key)
	_cached[key] = data
	return true


func _take_cached(key: String) -> Object:
	var data: Object = _cached[key]
	_cached.erase(key)
	_cache_order.erase(key)
	return data

## --- Persistence collection ------------------------------------------------

## Every chunk with unsaved state that the streamer still owns, deduplicated by
## chunk key. "Unsaved" means either a terrain/ore edit (`modified`) or an
## ecology change (`ecology_dirty`: growth, a new seedling, the dispersal
## cursor). Covers _active, _cached, queued apply and queued erase. _pending
## holds generation jobs only (no data yet) and _results holds pure generated
## data, so neither can hide a change.
func collect_modified_chunks() -> Array:
	var seen: Dictionary = {}
	var result: Array = []
	for bucket in [_active, _cached]:
		for key in (bucket as Dictionary).keys():
			var data: Object = (bucket as Dictionary)[key]
			if not _is_dirty(data):
				continue
			var key_s: String = str(key)
			if seen.has(key_s):
				continue
			seen[key_s] = true
			result.append(data)
	for op in _ops:
		var op_data: Object = (op as Dictionary).get("data", null)
		if not _is_dirty(op_data):
			continue
		var op_key: String = str((op as Dictionary).get("key", ""))
		if op_key == "" or seen.has(op_key):
			continue
		seen[op_key] = true
		result.append(op_data)
	return result


## One predicate for "this chunk has something the save must receive". Terrain
## edits and ecology changes are collected together but stay separate flags, so
## the writer can still choose the sparse ecology-only record.
func _is_dirty(data: Object) -> bool:
	if data == null:
		return false
	return bool(data.modified) or bool(data.ecology_dirty)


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
	return _surface_ore_from_chunk(data_v as Object, CoordsScript.world_to_local_tile(world_tile))


func _surface_ore_from_chunk(data: Object, local: Vector2i) -> Dictionary:
	return {
		"available": true,
		"ore_id": int(data.call("get_surface_ore_id", local)),
		"remaining": int(data.call("get_surface_ore_remaining", local)),
		"ground_id": int(data.call("get_ground_ore_id", local)),
		"ground_count": int(data.call("get_ground_ore_count", local)),
	}


## Fog has already checked bounds and live visibility. Sample the same
## current active chunk once for all observed fields, without reusing this
## snapshot across tiles or frames. Empty means unavailable, not empty terrain.
func read_visible_fog_cell(world_tile: Vector2i, herds: Dictionary) -> Array:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data: Object = _active.get(CoordsScript.chunk_key(chunk), null) as Object
	if data == null:
		return []
	var local := world_tile - CoordsScript.chunk_to_world_origin(chunk)
	if not herds.has(data):
		herds[data] = FaunaEcologyScript.index_herd(data)
	var animal: Dictionary = herds[data].get(world_tile, {})
	return [data.get_tile(local), _surface_ore_from_chunk(data, local),
		_plant_memory_from_chunk(data, local), _fauna_memory_code(animal)]


## Read-only ground item stacks for the HUD/verification path. `available=false`
## means the chunk is not active, never "no items".
## --- MVP-03-B haul search ---------------------------------------------------
##
## The nearest ACTIVE ground stack of one item type, for build-material hauling.
##
## Only loaded chunks inside `max_chunk_radius` are scanned, and that is a rule,
## not an optimisation: ordering a colonist to items in a chunk nobody has loaded
## would walk it towards terrain that does not exist yet, and the pickup would
## then fail with "chunk not active". Returning {} means "nothing reachable",
## never "nothing exists". `excluded_tiles` removes specific reserved piles
## without excluding every other pile of the same item type.
func find_ground_stack(item_type_id: String, center: Vector2i,
		max_chunk_radius: int = 3, excluded_tiles: Array = [],
		accept: Callable = Callable()) -> Dictionary:
	if not ItemTypesScript.is_valid_id(item_type_id):
		return {}
	var center_chunk: Vector2i = CoordsScript.world_to_chunk(center)
	var best: Dictionary = {}
	var best_distance: int = 0x7fffffff
	for key in _active.keys():
		var data: ChunkDataScript = _active[key]
		if data == null:
			continue
		var chunk: Vector2i = data.coord
		if maxi(absi(chunk.x - center_chunk.x), absi(chunk.y - center_chunk.y)) > max_chunk_radius:
			continue
		var origin: Vector2i = CoordsScript.chunk_to_world_origin(chunk)
		for offset in data.ground_stack_indices(item_type_id):
			var entry: Dictionary = data.item_stacks[offset]
			var count: int = int(entry.get("count", 0))
			if count <= 0:
				continue
			var cell: int = int(entry.get("cell_index", -1))
			if cell < 0:
				continue
			var tile: Vector2i = origin + Vector2i(
				cell % CoordsScript.CHUNK_SIZE, cell / CoordsScript.CHUNK_SIZE)
			if excluded_tiles.has(tile) or (accept.is_valid() and not bool(accept.call(tile))):
				continue
			var distance: int = maxi(absi(tile.x - center.x), absi(tile.y - center.y))
			# Ties break on the tile, so two identical piles always resolve the
			# same way instead of following hash order.
			if distance < best_distance or (distance == best_distance and not best.is_empty()
					and tile < (best.get("tile") as Vector2i)):
				best_distance = distance
				best = {"tile": tile, "item_type_id": item_type_id, "count": count}
	return best


## Every ground stack in every RESIDENT chunk, as `{tile, item_type_id, count}`.
##
## Issue #31 added this for `ItemView`: before it, a wood pile was real data with
## no pixel, so "chop a tree, carry the logs to the blueprint" asked the player to
## right-click a tile that looked empty. The list is read-only and bounded, and
## it only walks `_active` -- an unloaded chunk has no items to show yet, exactly
## like `find_ground_stack` and `active_tree_tiles`.
##
## Order is by tile, not by dictionary iteration, so two consecutive frames (and
## two different runs) list the same piles in the same order.
##
## `accept` (when given) receives `(tile, item_type_id)` and is called BEFORE a
## stack is admitted to the bounded result. A caller with a fog gate therefore
## never lets an invisible pile consume one of its `limit` slots; the limit also
## caps how much sorting/allocation the walk performs, since only the current
## best `limit` entries are retained (insertion into a bounded sorted array).
func active_ground_stacks(limit: int = 2048, accept: Callable = Callable()) -> Array:
	var out: Array = []
	if limit <= 0:
		return out
	for key in _active.keys():
		var data_v: Variant = _active[key]
		if data_v == null:
			continue
		var origin: Vector2i = CoordsScript.chunk_to_world_origin((data_v as Object).get("coord"))
		for stack in ((data_v as Object).get("item_stacks") as Array):
			var entry: Dictionary = stack as Dictionary
			var count: int = int(entry.get("count", 0))
			if count <= 0:
				continue
			var cell: int = int(entry.get("cell_index", -1))
			if cell < 0 or cell >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
				continue
			var item: String = str(entry.get("item_type_id", ""))
			if item.is_empty():
				continue
			var tile: Vector2i = origin + Vector2i(
				cell % CoordsScript.CHUNK_SIZE, cell / CoordsScript.CHUNK_SIZE)
			if accept.is_valid() and not bool(accept.call(tile, item)):
				continue
			_insert_bounded_stack(out, {
				"tile": tile,
				"item_type_id": item,
				"count": count,
			}, limit)
	return out


## Same ordering as the previous full sort -- tile row, tile column, item id --
## but the array never grows past `limit` entries.
func _insert_bounded_stack(out: Array, entry: Dictionary, limit: int) -> void:
	var low: int = 0
	var high: int = out.size()
	while low < high:
		var mid: int = (low + high) / 2
		if _stack_order_less(entry, out[mid] as Dictionary):
			high = mid
		else:
			low = mid + 1
	if low >= limit:
		return
	out.insert(low, entry)
	if out.size() > limit:
		out.remove_at(limit)


func _stack_order_less(a: Dictionary, b: Dictionary) -> bool:
	var ta: Vector2i = a["tile"]
	var tb: Vector2i = b["tile"]
	if ta.y != tb.y:
		return ta.y < tb.y
	if ta.x != tb.x:
		return ta.x < tb.x
	return str(a["item_type_id"]) < str(b["item_type_id"])


func get_ground_items_at(world_tile: Vector2i) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"available": false, "items": []}
	return {
		"available": true,
		"items": (ctx["data"] as Object).call("get_ground_items", ctx["local"]),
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


## --- Issue #30 ground-item writes ------------------------------------------
##
## Pickup and drop both need to move real items into and out of an *active*
## chunk. Neither may allocate a chunk (a colonist standing in an unloaded area
## would otherwise materialise terrain), so both refuse when the chunk is not
## active and the caller has to treat that as a failed transaction.
##
## ChunkData stays the only place that knows how stacks merge and split; these
## wrappers only resolve world -> local and refresh the overlay.

## Run one synchronous ground edit against the canonical writable owner.
## Claim bounded cache ownership before changing nonresident data so ordinary
## save collection and queued generation cannot lose the edit.
func edit_ground_cell(world_tile: Vector2i, edit: Callable, allow_nonresident: bool = false) -> bool:
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(coord)
	var data: Object = _active.get(key, null)
	if data == null and allow_nonresident:
		data = _streamed_ecology_owner(key)
		if data == null:
			data = _resolve_chunk_data(coord, true)
			if data == null or not _cache_chunk(key, data):
				return false
	if data == null:
		return false
	var edited := bool(edit.call(data, CoordsScript.world_to_local_tile(world_tile)))
	if edited and _active.has(key) and _ore_view != null and _ore_view.has_method("refresh_tile"):
		_ore_view.call("refresh_tile", world_tile)
	return edited


func add_ground_items_at(world_tile: Vector2i, item_type_id: String, count: int) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	var result: Dictionary = (ctx["data"] as Object).call(
		"add_ground_items", ctx["local"], item_type_id, count)
	if bool(result.get("ok", false)) and _ore_view != null and _ore_view.has_method("refresh_tile"):
		_ore_view.call("refresh_tile", world_tile)
	return result


func remove_ground_items_at(world_tile: Vector2i, item_type_id: String, count: int) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	var result: Dictionary = (ctx["data"] as Object).call(
		"remove_ground_items", ctx["local"], item_type_id, count)
	if bool(result.get("ok", false)) and _ore_view != null and _ore_view.has_method("refresh_tile"):
		_ore_view.call("refresh_tile", world_tile)
	return result


## Exact snapshot of one cell/type group, so a caller that has to undo its own
## ground write restores the original stack ids and allocator counter instead of
## re-adding an amount. Both directions require an active chunk for the same
## reason the writes do: an inactive chunk must never be materialised by a
## rollback.
func capture_ground_items_at(world_tile: Vector2i, item_type_id: String) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	return (ctx["data"] as Object).call("capture_item_group", ctx["local"], item_type_id)


func restore_ground_items_at(world_tile: Vector2i, item_type_id: String, capture: Dictionary) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	var result: Dictionary = (ctx["data"] as Object).call(
		"restore_item_group", ctx["local"], item_type_id, capture)
	if bool(result.get("ok", false)) and _ore_view != null and _ore_view.has_method("refresh_tile"):
		_ore_view.call("refresh_tile", world_tile)
	return result


## --- Issue #21 plant layer ------------------------------------------------
##
## Same availability contract as the ore queries: `available=false` means "this
## chunk is not loaded here", never "no plant". A hidden chunk must not look like
## empty ground, otherwise the fog would leak a zero result.

func get_plant_at(world_tile: Vector2i) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"available": false}
	var data: Object = ctx["data"]
	var local: Vector2i = ctx["local"]
	var species: int = int(data.call("get_plant_type", local))
	return {
		"available": true,
		"species": species,
		"name": PlantTypesScript.name_for(species),
		"biomass": float(data.call("get_plant_biomass", local)),
		"max_biomass": PlantTypesScript.max_biomass(species),
		"mature_biomass": PlantTypesScript.mature_biomass(species),
		"mature": bool(data.call("is_plant_mature", local)),
		"roots": bool(data.call("get_plant_roots", local)),
		"corrupted": bool(data.call("is_corrupted", local)),
	}


## Cut biomass, keep roots, and commit the species-derived integer output in the
## same work cycle. ChunkData.add_ground_items is the item_commit callback, with
## its item id supplied by the harvest plan, so a rejected stack write leaves
## the plant (and the world time) untouched. WILD still creates plant.material;
## BERRY_BUSH creates real food.berry stacks.
func harvest_plant(world_tile: Vector2i, amount: float, now: float,
		output_commit: Callable = Callable()) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	var data: Object = ctx["data"]
	var event_start: int = (data.get("plant_history_events") as Array).size()
	var commit: Callable = func(local: Vector2i, count: int, item_id: String) -> Dictionary:
		return data.call("add_ground_items", local, item_id, count)
	var result: Dictionary = PlantEcologyScript.harvest(
		data, ctx["local"], amount, now, output_commit if output_commit.is_valid() else commit
	)
	if bool(result.get("ok", false)):
		_notify_new_plant_history_events(data, event_start)
		_refresh_plant_tile(world_tile)
	return result


func can_sow_berry(world_tile: Vector2i) -> bool:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	return not ctx.is_empty() and PlantEcologyScript.can_sow_berry(ctx["data"], ctx["local"])


func sow_berry(world_tile: Vector2i, now: float) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "Unsuitable planting ground"}
	var data: Object = ctx["data"]
	var event_start: int = (data.get("plant_history_events") as Array).size()
	var result: Dictionary = PlantEcologyScript.sow_berry(data, ctx["local"], now)
	if bool(result.get("ok", false)):
		_notify_new_plant_history_events(data, event_start)
		_refresh_plant_tile(world_tile)
	return result


## Uproot a patch: no roots, no local recovery, no automatic respawn later.
func clear_plant(world_tile: Vector2i, now: float = -1.0) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	var data: Object = ctx["data"]
	var event_start: int = (data.get("plant_history_events") as Array).size()
	var result: Dictionary = PlantEcologyScript.clear_patch(data, ctx["local"], now)
	if bool(result.get("ok", false)):
		_notify_new_plant_history_events(data, event_start)
		_refresh_plant_tile(world_tile)
	return result


## --- Issue #34-A tree layer ------------------------------------------------

## Same availability contract as ore/plants: `available=false` means the chunk
## is not resident here, never "no tree".
func get_tree_at(world_tile: Vector2i) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"available": false}
	var data: Object = ctx["data"]
	var local: Vector2i = ctx["local"]
	var idx: int = TreeEcologyScript.cell_index(local)
	return {
		"available": true,
		"tree_id": TreeEcologyScript.tree_id_at(data, idx),
		"growth": TreeEcologyScript.growth_at(data, idx),
		"mature": TreeEcologyScript.is_mature(data, idx),
		"stable_key": str(data.call("tree_stable_key", local)),
		"corrupted": bool(data.call("is_corrupted", local)),
	}


## One atomic chop cycle. The wood stack write wins: a rejected
## add_ground_items() leaves the tree and its growth clock untouched.
func chop_tree(world_tile: Vector2i, now: float) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false, "reason": "chunk not active"}
	var data: Object = ctx["data"]
	var commit: Callable = func(local: Vector2i, count: int) -> Dictionary:
		return data.call("add_ground_items", local, ItemTypesScript.ID_WOOD_LOG, count)
	var result: Dictionary = TreeEcologyScript.chop(data, ctx["local"], now, commit)
	if bool(result.get("ok", false)):
		_refresh_tree_tile(world_tile)
	return result


func refresh_tree_tile(world_tile: Vector2i) -> void:
	_refresh_tree_tile(world_tile)


func _refresh_tree_tile(world_tile: Vector2i) -> void:
	if _tree_view != null and _tree_view.has_method("refresh_tile"):
		_tree_view.call("refresh_tile", world_tile)


## Bounded, sorted candidate source for automatic chopping. Only resident
## chunks are scanned, and the caller still gates each tile through fog.
func active_tree_tiles(limit: int = 4096) -> Array:
	var out: Array = []
	if limit <= 0:
		return out
	var keys: Array = _active.keys()
	keys.sort()
	for key in keys:
		var data: Object = _active.get(str(key), null)
		if data == null:
			continue
		var tiles := _chop_tiles(key, data)
		var left := limit - out.size()
		if tiles.size() >= left:
			out.append_array(tiles.slice(0, left))
			break
		out.append_array(tiles)
	return out


## Trees can change during simulation, direct orders or chunk restoration.
## Compare packed fields in native code before enumerating any cells. Fog,
## claims and player preferences are still evaluated live by the scheduler.
func _chop_tiles(key: String, data: Object) -> Array:
	var ids: PackedInt64Array = data.tree_id
	var growth: PackedByteArray = data.tree_growth
	var corruption: PackedByteArray = data.corruption
	var entry: Dictionary = _chop_index.get(key, {})
	if not entry.is_empty() and entry.ids == ids and entry.growth == growth and entry.corruption == corruption:
		return entry.tiles
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var tiles: Array = []
	for idx in TreeEcologyScript.CELL_COUNT:
		if ids[idx] == TreeTypesScript.TREE_NONE or growth[idx] < TreeTypesScript.GROWTH_MATURE or corruption[idx] != 0:
			continue
		@warning_ignore("integer_division")
		tiles.append(origin + Vector2i(idx % CoordsScript.CHUNK_SIZE, idx / CoordsScript.CHUNK_SIZE))
	_chop_index[key] = {"ids": ids.duplicate(), "growth": growth.duplicate(),
		"corruption": corruption.duplicate(), "tiles": tiles}
	return tiles


## Apply corruption around an absolute world tile and clear the plants in the
## same transaction.
##
## The area is a world-space square, so a centre near a chunk border touches
## every chunk it overlaps. The previous version refused such a call outright
## ("crosses a chunk boundary"), which meant a corruption event near a border
## silently did nothing to the neighbour -- not what "corruption centred on the
## death site, limited radius" means (design §3).
##
## Two phases keep the change atomic: every affected chunk is resolved first
## (active -> LRU cache -> save session -> deterministic generation), and only
## when all of them are available is the corruption applied. Every touched chunk
## then reports the same event, is marked dirty and is handed to the session, so
## the result survives unload, reload and a save-slot switch.
##
## The caller gets `plants_cleared` and `dropped` so the atomicity is checkable:
## corruption never yields a harvest drop (design §3.2).
func corrupt_area(world_tile: Vector2i, radius: int = 0, now: float = -1.0) -> Dictionary:
	var r: int = maxi(0, radius)
	var min_tile := Vector2i(world_tile.x - r, world_tile.y - r)
	var max_tile := Vector2i(world_tile.x + r, world_tile.y + r)
	var first_chunk: Vector2i = CoordsScript.world_to_chunk(min_tile)
	var last_chunk: Vector2i = CoordsScript.world_to_chunk(max_tile)
	if not _allows_chunk(first_chunk) or not _allows_chunk(last_chunk):
		return {"ok": false, "reason": "world_boundary"}

	# Phase 1: resolve every affected chunk. Nothing is mutated yet.
	var chunks: Array = []
	for cy in range(first_chunk.y, last_chunk.y + 1):
		for cx in range(first_chunk.x, last_chunk.x + 1):
			var coord := Vector2i(cx, cy)
			var data: Object = _resolve_chunk_data(coord)
			if data == null:
				return {"ok": false, "reason": "chunk %s could not be resolved" % CoordsScript.chunk_key(coord)}
			chunks.append(data)

	# Phase 2: apply. Every chunk is changed, marked dirty and repainted.
	var total_cells: int = 0
	var total_plants: int = 0
	var total_trees: int = 0
	var total_biomass: float = 0.0
	var touched: Array = []
	var per_chunk: Array = []
	for data in chunks:
		var origin: Vector2i = CoordsScript.chunk_to_world_origin((data as Object).coord)
		var local_center := Vector2i(world_tile.x - origin.x, world_tile.y - origin.y)
		var event_start: int = ((data as Object).get("plant_history_events") as Array).size()
		var result: Dictionary = PlantEcologyScript.apply_corruption(data, local_center, r, now)
		if not bool(result.get("ok", false)):
			return {"ok": false, "reason": str(result.get("reason", "corruption failed"))}
		if int(result.get("cells", 0)) <= 0:
			# This chunk does not overlap the area (possible only for a malformed
			# radius); leave it untouched and out of the report.
			continue
		total_cells += int(result.get("cells", 0))
		total_plants += int(result.get("plants_cleared", 0))
		total_trees += int(result.get("trees_cleared", 0))
		total_biomass += float(result.get("biomass_lost", 0.0))
		touched.append(data)
		_notify_new_plant_history_events(data, event_start)
		per_chunk.append({
			"key": str((data as Object).key),
			"coord": [(data as Object).coord.x, (data as Object).coord.y],
			"cells": int(result.get("cells", 0)),
			"plants_cleared": int(result.get("plants_cleared", 0)),
			"trees_cleared": int(result.get("trees_cleared", 0)),
		})

	# Phase 3: persist + repaint only what actually changed.
	for data in touched:
		_persist_ecology_chunk(data)
		var origin: Vector2i = CoordsScript.chunk_to_world_origin((data as Object).coord)
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var touched_tile := Vector2i(world_tile.x + dx, world_tile.y + dy)
				_refresh_plant_tile(touched_tile)
				_refresh_tree_tile(touched_tile)
	_ecology_corruption_cleared += total_plants
	return {
		"ok": true,
		"cells": total_cells,
		"plants_cleared": total_plants,
		"trees_cleared": total_trees,
		"biomass_lost": total_biomass,
		"dropped": 0,
		"chunks": per_chunk,
		"chunk_count": touched.size(),
	}


## Resolve a chunk for a write that is not scoped to the active set: live data
## if we hold it, the saved record if the slot has one, and otherwise the
## deterministic generated chunk (which the caller must then persist).
func _resolve_chunk_data(coord: Vector2i, keep_invalid_record: bool = false) -> Object:
	if not _allows_chunk(coord):
		return null
	var key: String = CoordsScript.chunk_key(coord)
	# A queued apply or erase still owns a writable chunk even when it is
	# not active. Resolving a second object lets a later paint/erase undo us.
	var owner := _streamed_ecology_owner(key)
	if owner != null:
		return owner
	if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") \
			and bool(_disk_provider.call("has_modified_chunk", key)):
		var saved: Object = _disk_provider.call("load_modified_chunk", key)
		if saved != null or keep_invalid_record:
			return saved
	return GeneratorScript.generate(coord, CoordsScript.SEED, {}, _generate_corruption)


## Hand a chunk that is not resident (not active, not cached) to the save
## session, so a world-space write to an unloaded area is not lost. Resident
## chunks are collected by the normal save pipeline instead.
func _persist_ecology_chunk(data: Object) -> void:
	if data == null or not _is_dirty(data):
		return
	var key: String = CoordsScript.chunk_key((data as Object).coord)
	if _active.has(key) or _cached.has(key):
		return
	if _disk_provider != null and _disk_provider.has_method("save_modified_chunk"):
		_disk_provider.call("save_modified_chunk", data)


var _simulation_key_order: Array = []

## Membership rather than count alone: unload/apply can swap a key without
## changing the active count. A new array also leaves in-flight readers alone.
func _stable_simulation_keys() -> Array:
	if _simulation_key_order.size() != _active.size() or not _active.has_all(_simulation_key_order):
		var next: Array = _active.keys()
		next.sort()
		_simulation_key_order = next
	return _simulation_key_order


## Advance the ecology of at most ECOLOGY_CHUNKS_PER_TICK active chunks to
## `world_time`. Only active chunks are simulated: growth is closed-form, so a
## chunk that was unloaded and comes back catches up from its own stored
## timestamps instead of from a global "last frame".
func update_ecology(world_time: float) -> Dictionary:
	_ecology_ticks += 1
	var stats: Dictionary = {
		"chunks": 0,
		"grown": 0,
		"spreads": 0,
		"slices": 0,
		"backlog": 0,
		"initialized": 0,
		"active_chunks": _active.size(),
		"trees_grown": 0,
		"trees_established": 0,
		"trees_cleared": 0,
		"tree_slices": 0,
		"tree_backlog": 0,
		"tree_unresolved": 0,
		"tree_initialized": 0,
		"tree_history_slices": 0,
		"tree_history_created": 0,
		"tree_history_budget_deferred": 0,
		"history_slices": 0,
		"history_budget": MAX_HISTORY_VIEW_SLICES_PER_TICK,
		"history_view_created": 0,
		"history_budget_deferred": 0,
	}
	if _active.is_empty() or not is_finite(world_time):
		_ecology_last_stats = stats
		return stats
	var keys: Array = _stable_simulation_keys()
	var processed: int = 0
	var scanned: int = 0
	var history_budget: int = MAX_HISTORY_VIEW_SLICES_PER_TICK
	var tree_budget: int = TREE_SLICES_PER_TICK
	while processed < ECOLOGY_CHUNKS_PER_TICK and scanned < keys.size():
		var key: String = str(keys[_ecology_cursor % keys.size()])
		_ecology_cursor = (_ecology_cursor + 1) % keys.size()
		scanned += 1
		var data_v: Variant = _active.get(key, null)
		if data_v == null:
			continue
		processed += 1
		var used: int = _tick_ecology_chunk(data_v as Object, world_time, stats, history_budget)
		var tree_used: int = _tick_tree_chunk(data_v as Object, world_time, stats, tree_budget)
		history_budget = maxi(0, history_budget - used)
		tree_budget = maxi(0, tree_budget - tree_used)
	_prune_ecology_history()
	_ecology_last_stats = stats
	return stats


## Test/evidence path: run the same per-chunk rules over EVERY active chunk once
## instead of the round-robin budget. The shipped loop above never does this; the
## helper exists so a check can observe one specific chunk without spinning
## dozens of frames and waiting for the cursor to reach it.
func update_ecology_all(world_time: float) -> Dictionary:
	_ecology_ticks += 1
	var stats: Dictionary = {
		"chunks": 0,
		"grown": 0,
		"spreads": 0,
		"slices": 0,
		"backlog": 0,
		"initialized": 0,
		"active_chunks": _active.size(),
		"trees_grown": 0,
		"trees_established": 0,
		"trees_cleared": 0,
		"tree_slices": 0,
		"tree_backlog": 0,
		"tree_unresolved": 0,
		"tree_initialized": 0,
		"tree_history_slices": 0,
		"tree_history_created": 0,
		"tree_history_budget_deferred": 0,
		"all_chunks": true,
		"history_slices": 0,
		"history_budget": MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK * _active.size(),
		"history_view_created": 0,
		"history_budget_deferred": 0,
	}
	if _active.is_empty() or not is_finite(world_time):
		_ecology_last_stats = stats
		return stats
	var keys: Array = _active.keys()
	keys.sort()
	for key in keys:
		var data_v: Variant = _active.get(str(key), null)
		if data_v == null:
			continue
		_tick_ecology_chunk(data_v as Object, world_time, stats, MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK)
		_tick_tree_chunk(data_v as Object, world_time, stats, TREE_SLICES_PER_CHUNK_TICK)
	_prune_ecology_history()
	_ecology_last_stats = stats
	return stats


func _prune_ecology_history() -> void:
	for key in _fauna_inbound_waiters.keys():
		if not _active.has(str(key)) and not _cached.has(str(key)):
			_fauna_inbound_waiters.erase(str(key))
	for key in _ecology_history_by_chunk.keys():
		if not _active.has(str(key)):
			_ecology_history_by_chunk.erase(str(key))
	for key in _fauna_history_by_chunk.keys():
		if not _active.has(str(key)):
			_fauna_history_by_chunk.erase(str(key))
	# A tree replay view belongs to the chunk object that owned it; once that
	# chunk is no longer resident the view must go too, otherwise the shadow
	# baselines of a whole explored map would stay alive.
	for key in _tree_history_by_chunk.keys():
		if not _active.has(str(key)):
			_tree_history_by_chunk.erase(str(key))


## Returns how many historical neighbour slices this chunk consumed. The
## shipped round-robin subtracts the result from a whole-tick budget.
## Rebuild the live plant projection after a late historical event. The
## history view owns the same deterministic plant rules as normal catch-up,
## including neighbour seed sources. It advances with the existing per-tick
## budget; while the replay is incomplete the stale live projection is not used
## for further plant growth/spread.
func _rebase_plant_projection(data: Object, world_time: float,
		stats: Dictionary, history_budget: int) -> int:
	if data == null or not is_finite(world_time) or world_time < 0.0:
		return 0
	var cursor: float = maxf(0.0, float(data.get("plant_next_slice")))
	var budget: int = mini(maxi(0, history_budget), MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK)
	var created_before: int = _ecology_history_created_total
	var view: Object = _prepare_ecology_history(data, cursor, world_time, true)
	if view == null:
		stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
		return 0
	var created: int = _ecology_history_created_total - created_before
	view.call("begin_tick", budget)
	if float(view.call("clock")) < world_time - PlantEcologyScript.TIME_EPSILON:
		view.call("advance_to", world_time, budget)
	var used: int = int(view.call("last_tick_slices"))
	stats["history_slices"] = int(stats.get("history_slices", 0)) + used
	stats["history_view_created"] = int(stats.get("history_view_created", 0)) + created
	var view_time: float = float(view.call("clock"))
	if view_time + PlantEcologyScript.SPREAD_INTERVAL <= world_time + PlantEcologyScript.TIME_EPSILON:
		stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
		_ecology_history_budget_deferred_total += 1
		return used
	# Events may fall between 20-second dispersal boundaries. Flush them after
	# the last boundary, in timestamp/sequence order, before copying the current
	# projection back to its one live owner.
	if not bool(view.call("apply_events_to", data.coord, world_time)):
		stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
		_ecology_history_budget_deferred_total += 1
		return used
	var projected: Object = view.call("snapshot", data.coord) as Object
	if projected == null:
		stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
		_ecology_history_budget_deferred_total += 1
		return used
	data.plant_type = (projected.plant_type as PackedByteArray).duplicate()
	data.plant_biomass = (projected.plant_biomass as PackedFloat32Array).duplicate()
	data.plant_flags = (projected.plant_flags as PackedByteArray).duplicate()
	data.plant_updated = (projected.plant_updated as PackedFloat32Array).duplicate()
	data.corruption = (projected.corruption as PackedByteArray).duplicate()
	data.plant_next_slice = float(projected.get("plant_next_slice"))
	PlantEcologyScript.catch_up(data, world_time)
	data.call("mark_plant_history_projection_applied", world_time)
	data.set("plant_history_checkpoint_time", maxf(
		float(data.get("plant_history_checkpoint_time")), world_time))
	data.set("ecology_dirty", true)
	if _plant_view != null and _plant_view.has_method("apply_chunk"):
		_plant_view.call("apply_chunk", data)
	stats["chunks"] = int(stats.get("chunks", 0)) + 1
	stats["history_rebased"] = int(stats.get("history_rebased", 0)) + 1
	return used


func _tick_ecology_chunk(data: Object, world_time: float, stats: Dictionary, history_budget: int = MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK) -> int:
	# A historical fauna bite can arrive after this plant chunk has already
	# advanced. Rebuild its live projection from baseline + the ordered event
	# journal before allowing any more plant work to run on the old future state.
	if data.has_method("has_unapplied_plant_history_events") \
			and bool(data.call("has_unapplied_plant_history_events")):
		return _rebase_plant_projection(data, world_time, stats, history_budget)

	# Growth is owned by advance_spread(): a chunk with a dispersal backlog must
	# stay at its historical cursor until the backlog drains, otherwise later
	# replayed slices would see plants grown to `now` instead of to their own
	# slice time. advance_spread reports the growth it performed so the HUD and
	# the repainting loop keep the same information as before.
	#
	# The source provider is time-aware. For a historical slice it replays the
	# deterministic baseline of the neighbouring chunks in lockstep to that
	# slice time; it never reads their current/future plant state. This matters
	# when the target chunk is first loaded long after a neighbour already
	# reached `world_time` -- otherwise load order would decide which seeds are
	# visible in the past.
	var cursor: float = float(data.plant_next_slice)
	if cursor < 0.0:
		# An uninitialized chunk is still at t=0. Its first update must use the
		# same bounded historical path as every later backlog, not skip ecology
		# just because the area was first loaded long after world creation.
		cursor = 0.0
	var historical: bool = cursor + PlantEcologyScript.SPREAD_INTERVAL <= world_time + 0.0001
	var source_provider: Callable
	var history: Object = null
	var history_created: int = 0
	var history_slices: int = 0
	if historical:
		# Reuse this target's view across the whole backlog. Rebuilding here was
		# the reviewed bug: the view clock reset to 0 and every later tick
		# replayed an ever longer prefix of history.
		var budget: int = mini(history_budget, MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK)
		var created_before: int = _ecology_history_created_total
		history = _prepare_ecology_history(data, cursor, world_time)
		if history == null:
			stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
			return history_slices
		history_created = _ecology_history_created_total - created_before
		history.call("begin_tick", budget)
		# A reloaded chunk can already carry a nonzero cursor while its new view
		# starts from the t=0 baseline. Bring the view to that cursor in bounded
		# slices first and do not touch the target until the clocks match;
		# otherwise the first provider call would need an unbounded replay.
		if float(history.call("clock")) < cursor - 0.0001:
			history.call("advance_to", cursor, budget)
		source_provider = _plant_source_provider()
	else:
		# Normal live tick: neighbours cannot be ahead of this chunk, so the
		# cheap current-state lookup is both correct and much cheaper.
		_ecology_history = null
		source_provider = Callable(self, "plant_cell_anywhere")
	# If the neighbour view cannot reach the target's cursor (or has already
	# spent this tick's allowance), skip the target rather than let a provider
	# answer with stale neighbour state. The target will be revisited next tick.
	if history != null \
			and (float(history.call("clock")) < cursor - 0.0001 \
			or int(history.call("remaining_tick_budget")) <= 0):
		history_slices = int(history.call("last_tick_slices"))
		stats["history_slices"] = int(stats["history_slices"]) + history_slices
		stats["history_view_created"] = int(stats["history_view_created"]) + history_created
		if bool(history.call("last_tick_budget_exhausted")):
			stats["history_budget_deferred"] = int(stats["history_budget_deferred"]) + 1
			_ecology_history_budget_deferred_total += 1
		return history_slices
	var spread: Dictionary = PlantEcologyScript.advance_spread(data, world_time, CoordsScript.SEED, source_provider)
	if history != null:
		history_slices = int(history.call("last_tick_slices"))
		stats["history_slices"] = int(stats["history_slices"]) + history_slices
		stats["history_view_created"] = int(stats["history_view_created"]) + history_created
		if bool(history.call("last_tick_budget_exhausted")):
			stats["history_budget_deferred"] = int(stats["history_budget_deferred"]) + 1
			_ecology_history_budget_deferred_total += 1
	var grown: int = int(spread.get("grown", 0))
	stats["grown"] = int(stats["grown"]) + grown
	_ecology_grown_total += grown
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for idx_v in (spread.get("matured", []) as Array):
		var idx: int = int(idx_v)
		_refresh_plant_tile(Vector2i(origin.x + idx % CoordsScript.CHUNK_SIZE, origin.y + int(idx / CoordsScript.CHUNK_SIZE)))
	if bool(spread.get("initialized", false)):
		stats["initialized"] = int(stats["initialized"]) + 1
	var created: Array = spread.get("created", [])
	stats["spreads"] = int(stats["spreads"]) + created.size()
	stats["slices"] = int(stats.get("slices", 0)) + int(spread.get("slices", 0))
	_ecology_spread_total += created.size()
	stats["backlog"] = int(stats["backlog"]) + int(spread.get("backlog", 0))
	for idx_v in created:
		var idx: int = int(idx_v)
		_refresh_plant_tile(Vector2i(origin.x + idx % CoordsScript.CHUNK_SIZE, origin.y + int(idx / CoordsScript.CHUNK_SIZE)))
	stats["chunks"] = int(stats["chunks"]) + 1

	return history_slices


## Advance one chunk's tree layer to `world_time`, replaying the dispersal slices
## it still owes. Returns how many slices it used from the tick's tree budget.
##
## The chunk's own `tree_next_slice` decides whether this is a live tick or a
## replay. A live tick reads neighbours from their current state, which is safe
## because no resident chunk can be ahead of `world_time`. A replay must observe
## neighbours at each slice's own simulated time, so it runs through the
## TreeHistoryView in lockstep; if that view cannot reach the chunk's cursor this
## tick, the chunk is left alone instead of being advanced against stale
## neighbour state.
func _tick_tree_chunk(data: Object, world_time: float, stats: Dictionary,
		history_budget: int = TREE_SLICES_PER_CHUNK_TICK) -> int:
	var cursor: float = float(data.tree_next_slice)
	if cursor < 0.0:
		cursor = 0.0
	var historical: bool = cursor + TreeTypesScript.ESTABLISHMENT_INTERVAL \
		<= world_time + TreeEcologyScript.TIME_EPSILON
	var provider: Callable
	var history: Object = null
	var history_created: int = 0
	if historical:
		var budget: int = mini(history_budget, TREE_SLICES_PER_CHUNK_TICK)
		var created_before: int = _tree_history_created_total
		history = _prepare_tree_history(data)
		history_created = _tree_history_created_total - created_before
		history.call("begin_tick", budget)
		# A reloaded chunk can carry a nonzero cursor while its fresh view still
		# sits at t=0. Bring the view to that cursor in bounded slices first and
		# do not touch the target until the two clocks agree.
		if float(history.call("clock")) < cursor - TreeEcologyScript.TIME_EPSILON:
			history.call("advance_to", cursor, budget)
		provider = Callable(self, "tree_cell_anywhere_at")
	else:
		_tree_history = null
		provider = Callable(self, "tree_cell_anywhere")
	if history != null and (float(history.call("clock")) < cursor - TreeEcologyScript.TIME_EPSILON \
			or int(history.call("remaining_tick_budget")) <= 0):
		stats["tree_history_slices"] = int(stats["tree_history_slices"]) \
			+ int(history.call("last_tick_slices"))
		stats["tree_history_created"] = int(stats["tree_history_created"]) + history_created
		if bool(history.call("last_tick_budget_exhausted")):
			stats["tree_history_budget_deferred"] = int(stats["tree_history_budget_deferred"]) + 1
			_tree_history_budget_deferred_total += 1
		return 0
	var allowance: int = TREE_SLICES_PER_CHUNK_TICK
	if history != null:
		allowance = mini(allowance, int(history.call("remaining_tick_budget")))
	var step: Dictionary = TreeEcologyScript.catch_up(data, world_time,
		CoordsScript.SEED, provider, allowance)
	if history != null:
		stats["tree_history_slices"] = int(stats["tree_history_slices"]) \
			+ int(history.call("last_tick_slices"))
		stats["tree_history_created"] = int(stats["tree_history_created"]) + history_created
		if bool(history.call("last_tick_budget_exhausted")):
			stats["tree_history_budget_deferred"] = int(stats["tree_history_budget_deferred"]) + 1
			_tree_history_budget_deferred_total += 1
	var grown: int = int(step.get("grown", 0))
	var established: int = int(step.get("established", 0))
	stats["trees_grown"] = int(stats["trees_grown"]) + grown
	stats["trees_established"] = int(stats["trees_established"]) + established
	stats["trees_cleared"] = int(stats["trees_cleared"]) + int(step.get("cleared", 0))
	stats["tree_slices"] = int(stats["tree_slices"]) + int(step.get("slices", 0))
	stats["tree_backlog"] = int(stats["tree_backlog"]) + int(step.get("backlog", 0))
	stats["tree_unresolved"] = int(stats["tree_unresolved"]) + int(step.get("unresolved", 0))
	if bool(step.get("initialized", false)):
		stats["tree_initialized"] = int(stats["tree_initialized"]) + 1
	_tree_grown_total += grown
	_tree_established_total += established
	_tree_unresolved_total += int(step.get("unresolved", 0))
	if established > 0 or int(step.get("cleared", 0)) > 0 or int(step.get("stage_changes", 0)) > 0:
		# Only repoll the chunk when a visible growth stage can have changed.
		# TreeView still writes just the cells whose atlas kind actually changed.
		if _tree_view != null and _tree_view.has_method("apply_chunk"):
			_tree_view.call("apply_chunk", data)
	return int(step.get("slices", 0))


## Current-state tree lookup. Used on live ticks, by the HUD and by tests. Seed
## dispersal is a world-space neighbourhood, so a source may sit one tile outside
## the chunk being simulated; this resolves it without letting load order change
## the answer: live data if we have it, the saved record if the chunk was
## modified, and otherwise the deterministic baseline that generate() would have
## written for that single cell.
func tree_cell_anywhere(world_tile: Vector2i) -> Dictionary:
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	if not _allows_chunk(coord):
		return {"available": true, "tree_id": TreeTypesScript.TREE_NONE, "growth": 0, "mature": false, "corrupted": false}
	var key: String = CoordsScript.chunk_key(coord)
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	var data_v: Variant = _active.get(key, null)
	if data_v == null:
		data_v = _cached.get(key, null)
	if data_v != null:
		return _tree_cell_of(data_v as Object, idx)
	if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") \
			and bool(_disk_provider.call("has_modified_chunk", key)):
		var saved: Object = _disk_provider.call("load_modified_chunk", key)
		if saved != null:
			return _tree_cell_of(saved, idx)
	return _baseline_tree_cell(world_tile)


## Time-aware neighbour lookup used by historical dispersal slices. The view is
## prepared for the chunk currently being ticked, so replayed slices see the
## neighbour at their own simulated time rather than at the replay's clock.
func tree_cell_anywhere_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	if not _allows_chunk(CoordsScript.world_to_chunk(world_tile)):
		return {"available": true, "tree_id": TreeTypesScript.TREE_NONE, "growth": 0, "mature": false, "corrupted": false}
	if _tree_history == null:
		return tree_cell_anywhere(world_tile)
	return (_tree_history as Object).call("cell_at", world_tile, at_time) as Dictionary


func _tree_cell_of(chunk: Object, idx: int) -> Dictionary:
	var id: int = int(chunk.tree_id[idx])
	var growth: int = int(chunk.tree_growth[idx])
	return {
		"available": true,
		"tree_id": id,
		"growth": growth,
		"mature": id != TreeTypesScript.TREE_NONE and growth >= TreeTypesScript.GROWTH_MATURE,
		"corrupted": int(chunk.corruption[idx]) != 0,
	}


func _baseline_tree_cell(world_tile: Vector2i) -> Dictionary:
	if _baseline_tree_noise == null:
		_baseline_tree_noise = TreeEcologyScript.distribution_noise(CoordsScript.SEED)
	return GeneratorScript.tree_at_world(world_tile, CoordsScript.SEED, _generate_corruption, _baseline_tree_noise)


## Return the persistent deterministic replay view for one target chunk.
## Terrain and corruption come from live/saved chunks because they are persistent
## world facts; tree channels come from the generated baseline, so a neighbour
## cannot leak future trees into the past. The view is reused across every tick
## of this target's backlog and dropped on unload/replacement.
func _prepare_tree_history(data: Object) -> Object:
	var key: String = CoordsScript.chunk_key(data.coord)
	var entry_v: Variant = _tree_history_by_chunk.get(key, null)
	if entry_v != null:
		var entry: Dictionary = entry_v as Dictionary
		if entry.get("owner", null) == data and entry.get("view", null) != null:
			_tree_history = entry.get("view", null) as Object
			return _tree_history
		_tree_history_by_chunk.erase(key)
	var view: Object = TreeHistoryViewScript.new(CoordsScript.SEED, _generate_corruption, _world_bounds)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			view.call("add_chunk", _tree_origin_for(data.coord + Vector2i(dx, dy)))
	_tree_history_by_chunk[key] = {"view": view, "owner": data}
	_tree_history_created_total += 1
	_tree_history = view
	return view


func _tree_origin_for(coord: Vector2i) -> Object:
	var key: String = CoordsScript.chunk_key(coord)
	var origin: Object = _ecology_origin_for(coord)
	var baseline_v: Variant = _ecology_baseline_cache.get(key, null)
	if not (baseline_v is Object):
		return origin
	var baseline: Object = baseline_v as Object
	origin.tree_id = (baseline.tree_id as PackedInt64Array).duplicate()
	origin.tree_growth = (baseline.tree_growth as PackedByteArray).duplicate()
	origin.tree_roots = (baseline.tree_roots as PackedByteArray).duplicate()
	origin.tree_updated = (baseline.tree_updated as PackedFloat32Array).duplicate()
	origin.tree_next_slice = 0.0
	# Live/saved corruption is a persistent fact: a cell that was corrupted must
	# not start the replay holding a template tree.
	for idx in TreeEcologyScript.CELL_COUNT:
		if int(origin.corruption[idx]) != 0:
			TreeEcologyScript.clear_tree(origin, idx)
	return origin


## Drain the tree catch-up for every active chunk at `world_time`, exactly the
## bounded shipped path repeated until nothing is owed. Verification uses this to
## observe "the forest caught up deterministically" without a second, unbounded
## implementation.
func drain_trees_at(world_time: float, max_rounds: int = 4096) -> Dictionary:
	var rounds: int = 0
	var established: int = 0
	var slices: int = 0
	var backlog: int = 0
	var unresolved: int = 0
	while rounds < max_rounds:
		var before: int = _tree_established_total + _tree_grown_total
		var stats: Dictionary = update_ecology_all(world_time)
		rounds += 1
		established += int(stats.get("trees_established", 0))
		slices += int(stats.get("tree_slices", 0))
		backlog = int(stats.get("tree_backlog", 0))
		unresolved += int(stats.get("tree_unresolved", 0))
		if backlog == 0 and int(stats.get("tree_slices", 0)) == 0 \
				and _tree_established_total + _tree_grown_total == before:
			break
	return {"rounds": rounds, "established": established, "slices": slices,
		"backlog": backlog, "unresolved": unresolved}


## Current-state lookup for the live game, HUD and tests. Seed dispersal is a
## world-space neighbourhood, so a mature source may sit one tile outside the
## chunk being simulated. This resolves such a cell without letting load order
## change the answer: live chunk data if we have it, the saved record if the
## chunk was modified, and otherwise the deterministic baseline that generate()
## would have written for that single cell.
##
## Historical dispersal MUST NOT use this method: it has no time parameter and
## would read a neighbour that has already advanced into the future. The
## time-aware path is plant_cell_anywhere_at()/PlantHistoryView.
func plant_cell_anywhere(world_tile: Vector2i) -> Dictionary:
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	if not _allows_chunk(coord):
		return {"species": PlantTypesScript.NONE, "biomass": 0.0, "corrupted": false}
	var key: String = CoordsScript.chunk_key(coord)
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	var data_v: Variant = _active.get(key, null)
	if data_v == null:
		data_v = _cached.get(key, null)
	if data_v != null:
		return _plant_cell_of(data_v as Object, idx)
	if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") \
			and bool(_disk_provider.call("has_modified_chunk", key)):
		var saved: Object = _disk_provider.call("load_modified_chunk", key)
		if saved != null:
			return _plant_cell_of(saved, idx)
	return _baseline_plant_cell(world_tile)


func _plant_cell_of(chunk: Object, idx: int) -> Dictionary:
	return {
		"species": int(chunk.plant_type[idx]),
		"biomass": float(chunk.plant_biomass[idx]),
		"corrupted": int(chunk.corruption[idx]) != 0,
	}


func _baseline_plant_cell(world_tile: Vector2i) -> Dictionary:
	return GeneratorScript.plant_at_world(world_tile, CoordsScript.SEED, _generate_corruption)


## Time-aware neighbour lookup used by historical dispersal slices. The view is
## prepared for the chunk currently being ticked, so replayed slices see the
## neighbour at their own simulated time rather than at the replay's wall clock.
func plant_cell_anywhere_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	if not _allows_chunk(CoordsScript.world_to_chunk(world_tile)):
		return {"species": PlantTypesScript.NONE, "biomass": 0.0, "corrupted": false}
	if _ecology_history == null:
		return plant_cell_anywhere(world_tile)
	return (_ecology_history as Object).call("cell_at", world_tile, at_time) as Dictionary


func _plant_source_provider() -> Callable:
	return Callable(self, "plant_cell_anywhere_at")


## Return the persistent deterministic replay view for one target chunk.
## Terrain and corruption are carried over from live/saved chunks because they
## are persistent world facts; plant channels come from the generated baseline,
## so a neighbour cannot leak future plants into the past. The view is reused
## for every tick of this target's backlog and dropped on unload/replacement.
## Publish newly committed plant mutations to every 3x3 history view that
## can read this owner chunk. A view already beyond the event time is discarded
## and rebuilt from the persisted journal on its next use.
func _notify_new_plant_history_events(data: Object, start_index: int) -> void:
	if data == null:
		return
	# Refresh a late-timestamp batch once, in place, before any shared view reads
	# the owner buffer. Origins retain only this Array, not the full ChunkData.
	if data.has_method("plant_history_events_in_time_order"):
		data.call("plant_history_events_in_time_order")
	var events: Array = data.get("plant_history_events") as Array
	if start_index < 0 or start_index > events.size():
		return
	# Both view types register exactly a 3x3 neighbourhood. Only these
	# owners can contain the changed chunk, even when the active map grows.
	var owners: Array[String] = []
	for y in range(-1, 2):
		for x in range(-1, 2):
			owners.append(CoordsScript.chunk_key(data.coord + Vector2i(x, y)))
	for event_index in range(start_index, events.size()):
		var event: Dictionary = (events[event_index] as Dictionary).duplicate(true)
		for history_map in [_fauna_history_by_chunk, _ecology_history_by_chunk]:
			for owner_key in owners:
				var entry_v: Variant = (history_map as Dictionary).get(owner_key, null)
				if not (entry_v is Dictionary):
					continue
				var entry: Dictionary = entry_v as Dictionary
				var view: Object = entry.get("view", null) as Object
				if view == null or not view.has_method("has_chunk") \
						or not bool(view.call("has_chunk", data.coord)):
					continue
				if not bool(view.call("record_event", data.coord, event)):
					(history_map as Dictionary).erase(owner_key)


## Ecology can read or mutate an off-camera owner. During apply/erase the
## queue owns that same record; materializing another cache entry here would
## split its edits between two chunks with the same key. Do not move the record
## or give it to visibility queries; the queued operation still owns the handoff.
func _streamed_ecology_owner(key: String) -> Object:
	var active: Object = _active.get(key, null) as Object
	if active != null:
		return active
	if _queued_keys.has(key):
		for op: Dictionary in _ops:
			if str(op.get("key", "")) == key:
				var data: Object = op.get("data", null) as Object
				if data != null:
					return data
	return _cached.get(key, null) as Object


## Current saved chunk state for ecology checkpoints. Unloaded modified data is
## held in the ordinary bounded cache, so a checkpoint is not transient.
func _plant_history_source_for(coord: Vector2i, keep_center: Variant = null) -> Object:
	if not _allows_chunk(coord):
		return null
	var key: String = CoordsScript.chunk_key(coord)
	var data_v: Variant = _streamed_ecology_owner(key)
	if data_v != null:
		return data_v as Object
	if not _make_cache_room(keep_center):
		return null
	if _disk_provider != null and _disk_provider.has_method("has_modified_chunk") \
			and bool(_disk_provider.call("has_modified_chunk", key)):
		data_v = _disk_provider.call("load_modified_chunk", key)
		if data_v != null:
			return data_v as Object if _cache_chunk(key, data_v as Object) else null
	var generated := _get_ecology_baseline(key, coord)
	var baseline: Object = ChunkDataScript.new(coord)
	baseline.tiles = (generated.tiles as PackedByteArray).duplicate()
	baseline.plant_type = (generated.plant_type as PackedByteArray).duplicate()
	baseline.plant_biomass = (generated.plant_biomass as PackedFloat32Array).duplicate()
	baseline.plant_flags = (generated.plant_flags as PackedByteArray).duplicate()
	baseline.plant_updated = (generated.plant_updated as PackedFloat32Array).duplicate()
	baseline.corruption = (generated.corruption as PackedByteArray).duplicate()
	# The ordinary cache is a mutable world owner: animals can graze here,
	# and streaming can later use it without launching a generator. Never
	# put the read-only ecology projection (with no resource layer) there.
	baseline.tree_id = (generated.tree_id as PackedInt64Array).duplicate()
	baseline.tree_growth = (generated.tree_growth as PackedByteArray).duplicate()
	baseline.tree_roots = (generated.tree_roots as PackedByteArray).duplicate()
	baseline.tree_updated = (generated.tree_updated as PackedFloat32Array).duplicate()
	GeneratorScript.fill_surface_ore(baseline, CoordsScript.SEED)
	return baseline if _cache_chunk(key, baseline) else null


func _prepare_ecology_history(data: Object, target_cursor: float,
		_world_time: float = -1.0, allow_ahead: bool = false) -> Object:
	if data == null:
		return null
	var key: String = CoordsScript.chunk_key(data.coord)
	var entry_v: Variant = _ecology_history_by_chunk.get(key, null)
	if entry_v is Dictionary:
		var entry: Dictionary = entry_v as Dictionary
		var old_view: Object = entry.get("view", null) as Object
		if entry.get("owner", null) == data and old_view != null \
				and (allow_ahead or float(old_view.call("clock")) <= target_cursor + 0.0001):
			_ecology_history = old_view
			return old_view
	_ecology_history_by_chunk.erase(key)

	# Full temporal journals remain available for late wildlife observations.
	# Replay deterministic origins with the existing bounded history budget;
	# do not force neighbouring live cursors to a synthetic common checkpoint.
	var view: Object = PlantHistoryViewScript.new(CoordsScript.SEED, _generate_corruption, _world_bounds)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			view.call("add_chunk", _ecology_origin_for(data.coord + Vector2i(dx, dy)))
	_ecology_history_by_chunk[key] = {"view": view, "owner": data}
	_ecology_history_created_total += 1
	_ecology_history = view
	return view

enum FaunaHistory { NOT_REQUIRED, REQUIRED, OWNER_UNAVAILABLE }


func _fauna_chunk_needs_history(data: Object, first_fauna_slice: float,
		last_fauna_slice: float) -> int:
	# Plant and fauna have independent round-robin cursors. Include disk-backed
	# neighbours as well as resident chunks so an unloaded saved projection can
	# never be mistaken for a fresh generated baseline.
	var required_plant_cursor: float = floor(
		last_fauna_slice / PlantEcologyScript.SPREAD_INTERVAL) * PlantEcologyScript.SPREAD_INTERVAL
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var coord: Vector2i = data.coord + Vector2i(dx, dy)
			if not _allows_chunk(coord):
				continue
			var candidate: Object = _plant_history_source_for(coord, data.coord)
			if candidate == null:
				return FaunaHistory.OWNER_UNAVAILABLE
			if candidate.has_method("has_unapplied_plant_history_events") \
					and bool(candidate.call("has_unapplied_plant_history_events")):
				return FaunaHistory.REQUIRED
			if candidate.has_method("has_applied_plant_history_event_after") \
					and bool(candidate.call("has_applied_plant_history_event_after", first_fauna_slice)):
				return FaunaHistory.REQUIRED
			var plant_cursor: float = maxf(0.0, float(candidate.get("plant_next_slice")))
			if plant_cursor > first_fauna_slice + 0.0001 \
					or plant_cursor + 0.0001 < required_plant_cursor:
				return FaunaHistory.REQUIRED
			for updated_v in (candidate.get("plant_updated") as PackedFloat32Array):
				if float(updated_v) > first_fauna_slice + 0.0001:
					return FaunaHistory.REQUIRED
	return FaunaHistory.NOT_REQUIRED

func _prepare_fauna_history(data: Object, target_cursor: float,
		_world_time: float = -1.0) -> Object:
	if data == null:
		return null
	var key: String = CoordsScript.chunk_key(data.coord)
	var entry_v: Variant = _fauna_history_by_chunk.get(key, null)
	if entry_v is Dictionary:
		var entry: Dictionary = entry_v as Dictionary
		var old_view: Object = entry.get("view", null) as Object
		if entry.get("owner", null) == data and old_view != null \
				and float(old_view.call("clock")) <= target_cursor + 0.0001:
			return old_view
	_fauna_history_by_chunk.erase(key)

	# A mixed neighbourhood (checkpointed, behind, or never observed) remains
	# replayable from deterministic origins and complete event journals. Building
	# the view does not alter any live plant or fauna cursor.
	var view: Object = PlantHistoryViewScript.new(CoordsScript.SEED, _generate_corruption)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			view.call("add_chunk", _ecology_origin_for(data.coord + Vector2i(dx, dy)))
	_fauna_history_by_chunk[key] = {"view": view, "owner": data}
	return view

## This reader exists for one animal's synchronous, single-time scan. It
## resolves each touched chunk once. Cells are still observed in world order.
class FoodRegion:
	var live: ChunkDataScript
	var shadow: ChunkDataScript
	var key: String
	var current := false
	var paged := false
	var baseline := false


func _prepare_fauna_food_scan(owner_data: Object, owner_key: String, owner_coord: Vector2i) -> Callable:
	return _food_row.bind(owner_data, owner_key, owner_coord, {})


func _food_region(coord: Vector2i, at_time: float, owner: Object, owner_key: String,
		owner_coord: Vector2i, regions: Dictionary) -> FoodRegion:
	var region: FoodRegion = regions.get(coord)
	if region == null:
		region = FoodRegion.new()
		regions[coord] = region
		region.key = CoordsScript.chunk_key(coord)
		if coord == owner_coord and not owner_key.is_empty():
			region.live = owner
		else:
			region.live = _streamed_ecology_owner(region.key)
		if region.live == null:
			region.baseline = true
			if _allows_chunk(coord):
				region.live = _get_ecology_baseline(region.key, coord)
		else:
			var data := region.live
			var archive: Object = data.get("_plant_history_archive_source")
			region.paged = archive != null and (not archive is PlantHistoryArchiveSource \
				or archive.event_count(data.get("_plant_history_archive_key")) != 0)
			if not region.paged:
				region.current = _fauna_chunk_time_matches(data, at_time) and _fauna_history_gate_allows_live(data, at_time)
	return region


## Read contiguous spans in the original row order. Only reject a cell on
## raw biomass when no growth is possible. Otherwise use the exact projection.
func _food_row(start: Vector2i, width: int, at_time: float, bite: float, owner: Object,
		owner_key: String, owner_coord: Vector2i, regions: Dictionary) -> PackedByteArray:
	var edible := PackedByteArray()
	edible.resize(width)
	var offset := 0
	while offset < width:
		var coord := CoordsScript.world_to_chunk(start + Vector2i(offset, 0))
		var region := _food_region(coord, at_time, owner, owner_key, owner_coord, regions)
		var local := start - CoordsScript.chunk_to_world_origin(coord)
		var end := mini(width, CoordsScript.CHUNK_SIZE - local.x)
		var row := local.y * CoordsScript.CHUNK_SIZE + local.x
		for x in range(offset, end):
			var idx := row + x
			var data := region.live
			if data == null:
				continue
			if region.paged or (not region.baseline and (not region.current or data.plant_updated[idx] > at_time + 0.0001)):
				if region.shadow == null:
					var tile := start + Vector2i(x, 0)
					var cell := _fauna_plant_at_at_time(tile, at_time, owner, owner_key, owner_coord)
					edible[x] = int(not cell.is_empty() and not cell.corrupted and cell.species != PlantTypesScript.NONE and cell.biomass >= bite)
					if not region.paged:
						var key := owner_key if not owner_key.is_empty() else CoordsScript.chunk_key(owner_coord)
						var entry: Dictionary = _fauna_history_by_chunk.get(key, {})
						var view: PlantHistoryViewScript = entry.get("view")
						if view != null:
							region.shadow = view.settled_food_chunk(region.key, at_time)
					continue
				data = region.shadow
			if data.plant_type[idx] == PlantTypesScript.NONE or data.corruption[idx] != 0:
				continue
			if data.plant_biomass[idx] >= bite:
				edible[x] = 1
			elif not region.baseline:
				edible[x] = int(PlantHistoryViewScript.project_cell(data, idx, at_time).biomass >= bite)
		offset = end
	return edible


func _fauna_plant_at_at_time(world_tile: Vector2i, at_time: float,
		owner_data: Object, resident_owner_key: String = "",
		resident_owner_coord: Vector2i = Vector2i.ZERO,
		scan_history_gate: Variant = null) -> Dictionary:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant
	var key := resident_owner_key
	if not resident_owner_key.is_empty() and chunk == resident_owner_coord:
		# A synchronous fauna advance cannot unload its resident owner. Reuse the
		# record lookup, never a cell result: each timed read still sees earlier bites.
		data_v = owner_data
	else:
		key = CoordsScript.chunk_key(chunk)
		data_v = _streamed_ecology_owner(key)
	if data_v == null:
		return _fauna_plant_at(world_tile)
	var live: Object = data_v as Object
	var local: Vector2i = world_tile - CoordsScript.chunk_to_world_origin(chunk)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	if idx < 0 or idx >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
		return {}
	if _fauna_live_plant_projection_is_current(live, idx, at_time, scan_history_gate):
		return PlantHistoryViewScript.project_cell(live, idx, at_time)
	var owner_key: String = resident_owner_key if not resident_owner_key.is_empty() \
		else CoordsScript.chunk_key(owner_data.coord)
	var entry_v: Variant = _fauna_history_by_chunk.get(owner_key, null)
	if entry_v is Dictionary:
		var view := (entry_v as Dictionary).get("view", null) as PlantHistoryViewScript
		if view != null:
			return view.cell_at_index(world_tile, at_time, chunk, key, idx)
	return {}


func _fauna_chunk_time_matches(data: Object, at_time: float) -> bool:
	var expected: float = floor(at_time / PlantEcologyScript.SPREAD_INTERVAL) * PlantEcologyScript.SPREAD_INTERVAL
	var cursor := maxf(0.0, float(data.plant_next_slice))
	var checkpoint := float(data.plant_history_checkpoint_time)
	return cursor + 0.0001 >= expected and cursor <= at_time + 0.0001 \
		and (checkpoint < 0.0 or at_time + 0.0001 >= checkpoint)


## A live plant cell may only answer a fauna query when the authoritative
## projection covers the requested time. A checkpoint does not make later live
## growth/spread valid for an earlier fauna slice.
func _fauna_live_plant_projection_is_current(data: Object, idx: int,
		at_time: float, scan_history_gate: Variant = null) -> bool:
	if data == null or not is_finite(at_time) or at_time < 0.0 \
			or idx < 0 or idx >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
		return false
	# Scalar rejection cannot certify a live cell, but can make the read-only
	# pending/archive queries unnecessary. Historical cell_at still runs in
	# the caller for every rejected live projection, in the same scan order.
	if not _fauna_chunk_time_matches(data, at_time) or float(data.plant_updated[idx]) > at_time + 0.0001:
		return false
	if scan_history_gate == null:
		return _fauna_history_gate_allows_live(data, at_time)
	var gates: Dictionary = scan_history_gate as Dictionary
	var key: int = data.get_instance_id()
	# 0/1: rejected/allowed. -1: actual archive pages (or an unfamiliar
	# provider), for which the normal history gate still runs on every cell.
	var known: int = int(gates.get(key, -2))
	if known >= 0:
		return known == 1
	if known == -2:
		var archive: Object = data.get("_plant_history_archive_source") as Object
		if archive == null or (archive.has_method("event_count") and int(
				archive.call("event_count", str(data.get("_plant_history_archive_key")))) == 0):
			var allowed: bool = _fauna_history_gate_allows_live(data, at_time)
			gates[key] = int(allowed)
			return allowed
		gates[key] = -1
	return _fauna_history_gate_allows_live(data, at_time)


# A scan can alter its replay shadows and archive LRU, but not the live
# in-memory journal. Archive-backed gates remain per-cell.
func _fauna_history_gate_allows_live(data: Object, at_time: float) -> bool:
	if data.has_method("has_unapplied_plant_history_events") \
			and bool(data.call("has_unapplied_plant_history_events")):
		return false
	if data.has_method("has_applied_plant_history_event_after") \
			and bool(data.call("has_applied_plant_history_event_after", at_time)):
		return false
	return true


func _ecology_origin_for(coord: Vector2i) -> Object:
	if not _allows_chunk(coord):
		return null
	var key: String = CoordsScript.chunk_key(coord)
	var baseline := _get_ecology_baseline(key, coord)
	# Build a t=0 origin from the deterministic generator. Later corruption
	# and plant edits are replayed from the chunk's timestamped mutation journal;
	# copying the current corruption array here would leak future events backward.
	var origin: Object = ChunkDataScript.new(coord)
	origin.tiles = (baseline.tiles as PackedByteArray).duplicate()
	origin.plant_type = (baseline.plant_type as PackedByteArray).duplicate()
	origin.plant_biomass = (baseline.plant_biomass as PackedFloat32Array).duplicate()
	origin.plant_flags = (baseline.plant_flags as PackedByteArray).duplicate()
	origin.plant_updated = (baseline.plant_updated as PackedFloat32Array).duplicate()
	origin.corruption = (baseline.corruption as PackedByteArray).duplicate()

	var live_v: Variant = _streamed_ecology_owner(key)
	if live_v == null and _disk_provider != null \
			and _disk_provider.has_method("has_modified_chunk") \
			and bool(_disk_provider.call("has_modified_chunk", key)):
		live_v = _disk_provider.call("load_modified_chunk", key)
	if live_v != null:
		var live: Object = live_v as Object
		origin.tiles = (live.tiles as PackedByteArray).duplicate()
		origin.call("set_plant_history_event_source", live)
		origin.plant_history_next_sequence = int(live.get("plant_history_next_sequence"))
	return origin


## A deterministic origin and a projected history source use the same
## read-only baseline. Do not generate it again if only the mutable projection
## is missing; a hit also keeps the LRU order canonical.
func _get_ecology_baseline(key: String, coord: Vector2i) -> Object:
	var baseline: Object = _ecology_baseline_cache.get(key, null)
	if baseline == null:
		return _cache_ecology_baseline(key, coord)
	if _ecology_baseline_cache.size() > 1:
		_touch_ecology_baseline(key)
	return baseline


## Store a freshly generated baseline and evict oldest-first once the bounded
## cache is full. The stored object is read-only: callers duplicate every array
## out of it, so regeneration is always identical to the generated original.
func _cache_ecology_baseline(key: String, coord: Vector2i) -> Object:
	var baseline: Object = GeneratorScript.generate_ecology_baseline(coord, CoordsScript.SEED, {}, _generate_corruption)
	_ecology_baseline_cache[key] = baseline
	_ecology_baseline_order.append(key)
	while _ecology_baseline_order.size() > ECOLOGY_BASELINE_CACHE_LIMIT:
		var old: String = _ecology_baseline_order.pop_front()
		_ecology_baseline_cache.erase(old)
		_ecology_baseline_evicted += 1
	return baseline


## Move a hit to the newest end so the next eviction drops the least recently
## used baseline instead of an actively replayed neighbourhood.
func _touch_ecology_baseline(key: String) -> void:
	var at: int = _ecology_baseline_order.find(key)
	if at >= 0:
		_ecology_baseline_order.remove_at(at)
	_ecology_baseline_order.append(key)


## Test-only: expose the historical baseline path so a regression can prove the
## bounded cache evicts and still regenerates identical terrain and plants.
func debug_ecology_origin(coord: Vector2i) -> Object:
	return _ecology_origin_for(coord)


## Live plant observation for one world tile, encoded as the single integer
## ExplorationState stores. Returns -1 when
## the chunk is not active: "not loaded" must not be recorded as "nothing there",
## otherwise a chunk streaming out would erase what the player just saw.
func plant_memory_code(world_tile: Vector2i) -> int:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return -1
	return _plant_memory_from_chunk(ctx["data"], ctx["local"])


func _plant_memory_from_chunk(data: Object, local: Vector2i) -> int:
	var species: int = int(data.call("get_plant_type", local))
	var corrupted: bool = bool(data.call("is_corrupted", local))
	var mature: bool = bool(data.call("is_plant_mature", local))
	return ExplorationScript.encode_plant(species, mature, corrupted)


## Drain the ecological catch-up for every active chunk at `world_time`.
##
## The shipped loop is bounded on purpose (a couple of slices per tick) and can
## therefore lag behind after a large world-time jump, e.g. loading a save at
## world_time 5000 or teleporting into fresh territory. This helper runs that
## same bounded path repeatedly until nothing is owed, which is what the
## regression tests use to observe "the world caught up deterministically"
## without inventing a second, unbounded implementation.
func drain_ecology_at(world_time: float, max_rounds: int = 4096) -> Dictionary:
	var rounds: int = 0
	var grown: int = 0
	var slices: int = 0
	var backlog: int = 0
	while rounds < max_rounds:
		var before: int = _ecology_spread_total + _ecology_grown_total
		var stats: Dictionary = update_ecology_all(world_time)
		rounds += 1
		grown += int(stats.get("grown", 0))
		slices += int(stats.get("slices", 0))
		backlog = int(stats.get("backlog", 0))
		if backlog == 0 and int(stats.get("slices", 0)) == 0 and _ecology_spread_total + _ecology_grown_total == before:
			break
	return {"rounds": rounds, "grown": grown, "slices": slices, "backlog": backlog}


## --- Issue #82 wild herbivore ecology --------------------------------------
##
## Animals are world state, not nodes: one record per individual inside the
## ChunkData that currently owns it. This block only drives the bounded slice
## loop and lands the atomic cross-chunk transfers; every rule lives in
## FaunaEcology as a pure function of (state, world time, seed).

## Fauna is ticked with the same round-robin budget as plants/trees, on its own
## cursor: a herd and a meadow have nothing to do with each other's backlog.
const FAUNA_CHUNKS_PER_TICK: int = 2


## Advance the fauna of at most FAUNA_CHUNKS_PER_TICK active chunks.
func update_fauna(world_time: float) -> Dictionary:
	_fauna_ticks += 1
	_fauna_terrain_cache.clear()
	var stats: Dictionary = _empty_fauna_stats(_active.size())
	if _active.is_empty() or not is_finite(world_time):
		_fauna_last_stats = stats
		return stats
	var keys: Array = _stable_simulation_keys()
	var processed: int = 0
	var scanned: int = 0
	while processed < FAUNA_CHUNKS_PER_TICK and scanned < keys.size():
		var key: String = str(keys[_fauna_cursor % keys.size()])
		_fauna_cursor = (_fauna_cursor + 1) % keys.size()
		scanned += 1
		var data_v: Variant = _active.get(key, null)
		if data_v == null:
			continue
		processed += 1
		_tick_fauna_chunk(data_v as Object, world_time, stats)
	_fauna_last_stats = stats
	return stats


## Test/evidence path: one bounded pass over every active chunk. Same rules, no
## second implementation.
func update_fauna_all(world_time: float) -> Dictionary:
	_fauna_ticks += 1
	_fauna_terrain_cache.clear()
	var stats: Dictionary = _empty_fauna_stats(_active.size())
	stats["all_chunks"] = true
	if _active.is_empty() or not is_finite(world_time):
		_fauna_last_stats = stats
		return stats
	var keys: Array = _active.keys()
	keys.sort()
	for key in keys:
		var data_v: Variant = _active.get(str(key), null)
		if data_v == null:
			continue
		_tick_fauna_chunk(data_v as Object, world_time, stats)
	_fauna_last_stats = stats
	return stats


func _empty_fauna_stats(active_chunks: int) -> Dictionary:
	return {
		"chunks": 0, "slices": 0, "backlog": 0, "coarse_slices": 0,
		"initialized": 0, "fed": 0, "biomass_eaten": 0.0, "born": 0,
		"died": 0, "moved": 0, "paired": 0, "aborted": 0, "transfers": 0,
		"capped": 0, "active_chunks": active_chunks,
		"animals": 0, "history_budget_deferred": 0,
	}


func _tick_fauna_chunk(data: Object, world_time: float, stats: Dictionary) -> void:
	if data == null:
		return
	if _fauna_chunk_waiting_on_inbound_source(data):
		# Preserve this destination's already-simulated history while an active
		# source catches up. Its cursor remains authoritative: do not roll back or
		# process native animals twice.
		var held_cursor: float = float(data.get("fauna_next_update"))
		stats["chunks"] = int(stats.get("chunks", 0)) + 1
		stats["animals"] = int(stats.get("animals", 0)) + FaunaEcologyScript.count(data)
		if held_cursor >= 0.0 and held_cursor + FaunaEcologyScript.SLICE_SECONDS <= world_time + 0.0001:
			stats["backlog"] = int(stats.get("backlog", 0)) + int(floor(
				(world_time - held_cursor) / FaunaEcologyScript.SLICE_SECONDS))
		return
	var raw_fauna_cursor: float = float(data.get("fauna_next_update"))
	if raw_fauna_cursor < 0.0:
		var initial_context: Dictionary = {
			"baseline_data": _ecology_origin_for(data.coord),
		}
		var initial: Dictionary = FaunaEcologyScript.advance(
			data, world_time, CoordsScript.SEED, initial_context,
			FaunaEcologyScript.MAX_SLICES_PER_TICK)
		stats["chunks"] = int(stats.get("chunks", 0)) + 1
		stats["initialized"] = int(stats.get("initialized", 0)) + int(initial.get("initialized", 0))
		stats["animals"] = int(stats.get("animals", 0)) + FaunaEcologyScript.count(data)
		return
	var fauna_cursor: float = maxf(0.0, raw_fauna_cursor)
	var history_cursor: float = floor(
		fauna_cursor / PlantEcologyScript.SPREAD_INTERVAL) * PlantEcologyScript.SPREAD_INTERVAL
	var fauna_history: Object = null
	if FaunaEcologyScript.count(data) > 0 or raw_fauna_cursor < 0.0:
		var first_fauna_slice: float = fauna_cursor + FaunaEcologyScript.SLICE_SECONDS
		var available_slices: int = maxi(1, mini(
			FaunaEcologyScript.MAX_SLICES_PER_TICK,
			int(floor(maxf(0.0, world_time - fauna_cursor + 0.0001)
				/ FaunaEcologyScript.SLICE_SECONDS))))
		var last_fauna_slice: float = fauna_cursor \
			+ FaunaEcologyScript.SLICE_SECONDS * float(available_slices)
		var history_need := _fauna_chunk_needs_history(data, first_fauna_slice, last_fauna_slice)
		if history_need == FaunaHistory.REQUIRED or (history_need == FaunaHistory.OWNER_UNAVAILABLE \
				and first_fauna_slice <= world_time + 0.0001):
			if history_need == FaunaHistory.REQUIRED:
				fauna_history = _prepare_fauna_history(data, history_cursor, world_time)
			if fauna_history == null:
				# Keep the animal cursor unchanged if history setup ever fails;
				# never fall back to a future live plant projection.
				stats["chunks"] = int(stats.get("chunks", 0)) + 1
				stats["animals"] = int(stats.get("animals", 0)) + FaunaEcologyScript.count(data)
				stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
				stats["backlog"] = int(stats.get("backlog", 0)) + 1
				return
			# Two fauna slices can cross at most one new 20s plant boundary.
			# Reserve one extra replay slice after any bounded cursor warm-up.
			fauna_history.call("begin_tick", MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK + 1)
			if float(fauna_history.call("clock")) + 0.0001 < history_cursor:
				fauna_history.call("advance_to", history_cursor, MAX_HISTORY_VIEW_SLICES_PER_CHUNK_TICK)
				if float(fauna_history.call("clock")) + 0.0001 < history_cursor:
					stats["chunks"] = int(stats.get("chunks", 0)) + 1
					stats["animals"] = int(stats.get("animals", 0)) + FaunaEcologyScript.count(data)
					stats["history_budget_deferred"] = int(stats.get("history_budget_deferred", 0)) + 1
					stats["backlog"] = int(stats.get("backlog", 0)) + 1
					return
	var owner_coord: Vector2i = data.coord
	var owner_key: String = CoordsScript.chunk_key(owner_coord)
	if _active.get(owner_key, null) != data:
		owner_key = ""
	var ctx: Dictionary = {
		"seed": CoordsScript.SEED,
		"terrain_at": _fauna_terrain_at,
		"blocked": _fauna_blocked,
		"can_enter": _fauna_can_enter,
		"can_enter_at_time": _fauna_can_enter_at_time,
		"plant_at": _fauna_plant_at,
		"plant_at_at_time": Callable(self, "_fauna_plant_at_at_time").bind(data, owner_key, owner_coord),
		# A fresh bound reader per animal, discarded before any bite.
		"_prepare_fixed_timed_food_scan": Callable(self, "_prepare_fauna_food_scan").bind(data, owner_key, owner_coord),
		"graze_at": Callable(self, "_fauna_graze_at").bind(data),
	}
	var result: Dictionary = FaunaEcologyScript.advance(
		data, world_time, CoordsScript.SEED, ctx, FaunaEcologyScript.MAX_SLICES_PER_TICK)
	# Land the transfers in the same synchronous call that produced them: the
	# destination is proven to have room (that is why the step was allowed at
	# all), so an individual is never duplicated and never lost.
	for animal_v in (result.get("transfers", []) as Array):
		if not _land_fauna_transfer(animal_v as Dictionary, data, world_time):
			_return_fauna_transfer(animal_v as Dictionary, data)
	stats["chunks"] = int(stats["chunks"]) + 1
	for field in ["slices", "backlog", "coarse_slices", "initialized", "fed",
			"born", "died", "moved", "paired", "aborted", "capped"]:
		stats[field] = int(stats.get(field, 0)) + int(result.get(field, 0))
	# `transfers` in the ecology result is the list of individuals, not a count.
	stats["transfers"] = int(stats.get("transfers", 0)) \
		+ (result.get("transfers", []) as Array).size()
	stats["biomass_eaten"] = float(stats.get("biomass_eaten", 0.0)) + float(result.get("biomass_eaten", 0.0))
	stats["animals"] = int(stats.get("animals", 0)) + FaunaEcologyScript.count(data)
	_fauna_slices_total += int(result.get("slices", 0))
	_fauna_born_total += int(result.get("born", 0))
	_fauna_died_total += int(result.get("died", 0))
	_fauna_biomass_eaten_total += float(result.get("biomass_eaten", 0.0))

## Building/dynamic obstruction for fauna, delegated to the project's shared
## Walkability service. Terrain is still checked separately by FaunaEcology,
## so a missing/standalone query cannot make an ocean tile walkable.
func _fauna_blocked(world_tile: Vector2i) -> bool:
	if not (_fauna_blocked_query is Callable) or not (_fauna_blocked_query as Callable).is_valid():
		return false
	return bool((_fauna_blocked_query as Callable).call(world_tile))


## Standing terrain for one world tile: the resident chunk when there is one
## (it may have been edited), otherwise the deterministic baseline. Reading a
## neighbour's tiles is what lets an animal graze across a border without ever
## holding a reference to another chunk's mutable state. The per-tick tile cache
## keeps that affordable: a herd of two dozen does not regenerate a neighbour.
func _fauna_terrain_at(world_tile: Vector2i) -> int:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(chunk)
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var tiles_v: Variant = _fauna_terrain_cache.get(key, null)
	if tiles_v == null:
		var data_v: Variant = _streamed_ecology_owner(key)
		if data_v == null:
			data_v = _ecology_origin_for(chunk)
		if data_v == null:
			return -1
		var tiles: PackedByteArray = (data_v as Object).get("tiles")
		if tiles.size() != CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
			return -1
		_fauna_terrain_cache[key] = tiles
		tiles_v = tiles
	var cached: PackedByteArray = tiles_v as PackedByteArray
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	if idx < 0 or idx >= cached.size():
		return -1
	return int(cached[idx])


## What the plant layer holds on one world tile, for an animal looking for food.
## Resident chunks answer from their live record; an unloaded neighbour answers
## from its deterministic baseline, exactly like the tree/plant replay does. It is
## a READ: the writer is always the chunk that owns the cell.
func _fauna_plant_at(world_tile: Vector2i) -> Dictionary:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(chunk)
	var data_v: Variant = _streamed_ecology_owner(key)
	if data_v == null:
		# _ecology_origin_for copies these same t=0 plant channels, then
		# attaches terrain and a journal that this untimed read never uses.
		if not _allows_chunk(chunk):
			return {}
		data_v = _get_ecology_baseline(key, chunk)
	if data_v == null:
		return {}
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var data: Object = data_v
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	if idx < 0 or idx >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
		return {}
	return {
		"species": int(data.plant_type[idx]),
		"biomass": float(data.plant_biomass[idx]),
		"corrupted": int(data.corruption[idx]) != 0,
	}


## Atomic cross-border bite. The owner of the cell is the only writer, so there
## is still exactly one biomass number per cell and it only ever goes down by a
## real bite. Returns false when that cell cannot feed the animal right now.
func _fauna_graze_at(world_tile: Vector2i, bite: float, slice_time: float,
		owner_data: Object) -> bool:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(chunk)
	var data_v: Variant = _streamed_ecology_owner(key)
	if data_v == null:
		# An unloaded neighbour cannot be committed atomically, so it cannot be
		# eaten. The animal simply does not find food there.
		return false
	var data: Object = data_v
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	if idx < 0 or idx >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
		return false
	if not is_finite(bite) or bite <= 0.0:
		return false
	# Validate against the same time-aware read used by food selection. Never
	# compare against a live cell that may already represent a later time.
	var historical: Dictionary = _fauna_plant_at_at_time(world_tile, slice_time, owner_data)
	if historical.is_empty() or bool(historical.get("corrupted", false)) \
			or int(historical.get("species", PlantTypesScript.NONE)) == PlantTypesScript.NONE \
			or float(historical.get("biomass", 0.0)) + 0.0001 < bite:
		return false
	var projection_is_current: bool = _fauna_live_plant_projection_is_current(
		data, idx, slice_time)
	var event_result: Dictionary = data.call(
		"record_plant_history_event", slice_time, idx,
		PlantEcologyScript.HISTORY_GRAZE, bite, projection_is_current)
	if not bool(event_result.get("ok", false)):
		return false
	var event: Dictionary = event_result.get("event", {}) as Dictionary
	_notify_new_plant_history_events(data, (data.get("plant_history_events") as Array).size() - 1)

	# Only write into the live projection when it is current at this fauna slice.
	# Otherwise the timestamped event remains unapplied until bounded rebase folds
	# it into the same authoritative plant arrays in chronological order.
	if projection_is_current:
		PlantEcologyScript.catch_up_cell(data, idx, slice_time)
		PlantEcologyScript.apply_history_event(data, event)
	if _plant_view != null and _plant_view.has_method("refresh_tile"):
		_plant_view.call("refresh_tile", world_tile)
	return true


## Transfer gate: the destination must be a resident chunk with room. A chunk the
## world has not loaded cannot receive an individual and persist it atomically, so
## the step is refused there and the animal simply stays home -- it will be able
## to cross once the neighbouring chunk is resident, which it is whenever its own
## chunk is being simulated.
func _fauna_can_enter(world_tile: Vector2i) -> bool:
	return _fauna_can_enter_at_time(world_tile, INF, Vector2i.ZERO)


## Explicit required parameters make the Callable's three-argument contract
## unambiguous; the direct query wrapper above preserves the original API.
func _fauna_can_enter_at_time(world_tile: Vector2i, arrival_time: float,
		source_coord: Vector2i) -> bool:
	var key: String = CoordsScript.chunk_key(CoordsScript.world_to_chunk(world_tile))
	var destination_active := _active.has(key)
	var data_v: Variant = _streamed_ecology_owner(key)
	if data_v == null:
		return false
	var target: Object = data_v as Object
	# A first attempted border entry is also the destination's first ecological
	# observation. Establish its t=0 native baseline before checking occupancy
	# and capacity, so a tile occupied by deterministic wildlife is refused at
	# the movement gate rather than only after the source has marked a transfer.
	if not FaunaEcologyScript.is_simulated(target):
		FaunaEcologyScript.ensure_initialized(
			target, arrival_time, CoordsScript.SEED, _ecology_origin_for(target.coord))
	if FaunaEcologyScript.count(target) >= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK:
		return false
	var target_cursor: float = float(target.get("fauna_next_update"))
	if is_finite(arrival_time) and target_cursor > arrival_time + 0.0001:
		var source_key: String = CoordsScript.chunk_key(source_coord)
		if destination_active and source_key != key and _active.has(source_key):
			var waiters_v: Variant = _fauna_inbound_waiters.get(key, {})
			var waiters: Dictionary = waiters_v as Dictionary
			waiters[source_key] = true
			_fauna_inbound_waiters[key] = waiters
		return false
	if _fauna_destination_occupied(target, world_tile, arrival_time):
		return false
	return true


## Check the destination owner's own occupants before a border transfer. A
## just-landed animal has an update timestamp 0.001s beyond its arrival slice:
## it must not be simulated twice, but it already owns that world tile.
func _fauna_destination_occupied(target: Object, world_tile: Vector2i,
		arrival_time: float) -> bool:
	for animal_v in (target.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		if bool(animal.get("_dead", false)):
			continue
		if is_finite(arrival_time) and float(animal.get("updated", 0.0)) \
				> arrival_time + FaunaEcologyScript.TRANSFER_ARRIVAL_OFFSET + 0.0001:
			continue
		var pos: Array = animal.get("pos", [])
		if pos.size() == 2 and int(pos[0]) == world_tile.x and int(pos[1]) == world_tile.y:
			return true
	return false


## True while an active source still owes history up to this destination's cursor.
## If a source unloads before arrival, its animal remains in its persisted source
## record; removing the transient wait lets the destination resume normally.
func _fauna_chunk_waiting_on_inbound_source(destination: Object) -> bool:
	var target_key: String = CoordsScript.chunk_key(destination.coord)
	var waiters_v: Variant = _fauna_inbound_waiters.get(target_key, null)
	if not (waiters_v is Dictionary):
		return false
	var waiters: Dictionary = waiters_v as Dictionary
	var target_cursor: float = float(destination.get("fauna_next_update"))
	var waiting: bool = false
	for source_key_v in waiters.keys():
		var source_key: String = str(source_key_v)
		var source_v: Variant = _active.get(source_key, null)
		if source_v == null:
			waiters.erase(source_key)
			continue
		var source_cursor: float = float((source_v as Object).get("fauna_next_update"))
		# Keep the destination at its authoritative cursor until the source
		# has processed one slice beyond it. At equality the source still needs
		# one movement attempt at the destination's current time; releasing here
		# would let the destination jump ahead again before that attempt runs.
		if source_cursor + 0.0001 >= target_cursor + FaunaEcologyScript.SLICE_SECONDS:
			waiters.erase(source_key)
		else:
			waiting = true
	if waiters.is_empty():
		_fauna_inbound_waiters.erase(target_key)
	else:
		_fauna_inbound_waiters[target_key] = waiters
	return waiting


## Append the SAME dictionary (same stable id) to the destination record and mark
## it dirty so the next save collects it. Returns false when the destination is
## no longer able to take it.
##
## A resident destination is not necessarily a simulated one: a cached neighbour
## can receive an individual before its first tick. Appending first would make
## that chunk "simulated with one animal" forever -- `advance()` only builds the
## deterministic baseline into an empty record -- so the baseline and the clock
## are established here, in the same call, before the newcomer is added. The gate
## proved there was room before the baseline existed, not after, so the cap is
## checked again afterwards.
func _land_fauna_transfer(animal: Dictionary, source: Object, world_time: float) -> bool:
	var pos: Array = animal.get("pos", [])
	if pos.size() != 2:
		return _note_land_failure("bad_position")
	var key: String = CoordsScript.chunk_key(
		CoordsScript.world_to_chunk(Vector2i(int(pos[0]), int(pos[1]))))
	var target_v: Variant = _streamed_ecology_owner(key)
	if target_v == null:
		return _note_land_failure("destination_not_resident")
	var target: Object = target_v
	if target == source:
		return _note_land_failure("destination_is_source")
	if not FaunaEcologyScript.is_simulated(target):
		# Same first-observation rule `advance()` uses, so the destination ends up
		# owning exactly the population it would have had if it had ticked first.
		FaunaEcologyScript.ensure_initialized(
			target, world_time, CoordsScript.SEED, _ecology_origin_for(target.coord))
	var arrival_time: float = float(animal.get("updated", world_time))
	var destination_cursor: float = float(target.get("fauna_next_update"))
	if is_finite(arrival_time) and destination_cursor > arrival_time + 0.0001:
		# A landing must not bypass the time-aware movement gate. Retain the
		# source record until the destination reaches the departure slice; a
		# single append would otherwise skip its elapsed destination history.
		return _note_land_failure("destination_ahead_of_arrival")
	# Recheck after first-observation initialization: a previously empty record
	# now contains its deterministic native baseline, which may occupy this tile.
	if _fauna_destination_occupied(target, Vector2i(int(pos[0]), int(pos[1])), arrival_time):
		return _note_land_failure("destination_occupied")
	if FaunaEcologyScript.count(target) >= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK:
		return _note_land_failure("destination_full")
	animal.erase("_leaving")
	var from: Array = animal.get("_from", [])
	animal.erase("_from")
	# The source processed this animal at its departure slice. Keep it just
	# beyond that boundary so destination replay skips the arrival slice while
	# still counting native individuals already processed in that slice.
	animal["updated"] = float(animal.get("updated", world_time)) \
		+ FaunaEcologyScript.TRANSFER_ARRIVAL_OFFSET
	# Same dictionary, same stable id: the destination record grows by exactly one
	# identity and the source already removed it in the same call.
	target.call("fauna_append", animal)
	target.set("ecology_dirty", true)
	_fauna_transfer_landed += 1
	_refresh_fauna_tile(Vector2i(int(pos[0]), int(pos[1])))
	if from.size() == 2:
		_refresh_fauna_tile(Vector2i(int(from[0]), int(from[1])))
	return true


## Restore an individual that could not be landed: it goes back to the exact cell
## it left, in the record that still owns its identity. Losing an animal on a
## border is never an acceptable outcome.
func _note_land_failure(reason: String) -> bool:
	_fauna_land_failures[reason] = int(_fauna_land_failures.get(reason, 0)) + 1
	return false


func _return_fauna_transfer(animal: Dictionary, source: Object) -> void:
	var from: Array = animal.get("_from", [])
	if source == null or from.size() != 2:
		return
	animal["pos"] = [int(from[0]), int(from[1])]
	animal.erase("_leaving")
	animal.erase("_from")
	source.call("fauna_append", animal)
	source.set("ecology_dirty", true)


## Live animal observation for one world tile, encoded as the single integer
## ExplorationState stores (species | mature<<4 | male<<5). Returns -1 when the
## chunk is not active: "not loaded" must never be recorded as "no animal here",
## otherwise a chunk streaming out would erase what the player just saw.
func fauna_memory_code(world_tile: Vector2i) -> int:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return -1
	return _fauna_memory_code(FaunaEcologyScript.animal_at(ctx["data"], world_tile))


func _fauna_memory_code(animal: Dictionary) -> int:
	if animal.is_empty():
		return 0
	var species: int = int(animal.get("species", 0))
	if species == FaunaTypesScript.NONE:
		return 0
	var code: int = species & 0x0F
	if FaunaEcologyScript.is_mature(animal):
		code |= 0x10
	if int(animal.get("sex", 0)) == FaunaTypesScript.SEX_MALE:
		code |= 0x20
	return code


## The individual standing on one world tile, or {} when the chunk is not active
## or the cell is empty. Read-only world state; the fog controller is the only
## caller allowed to use it, and only inside the vision radius.
## The player-facing controller owns visibility and arrival. The streamer
## only changes active world state and refreshes both affected overlays.
func harvest_wild_game_at(world_tile: Vector2i, expected_id: String) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"ok": false}
	var result := FaunaEcologyScript.harvest_wild_game(ctx["data"], world_tile, expected_id)
	if bool(result.get("ok", false)):
		_refresh_fauna_tile(world_tile)
		if _ore_view != null and _ore_view.has_method("refresh_tile"):
			_ore_view.call("refresh_tile", world_tile)
	return result


## A deliberate one-cell retreat inside the live owner's chunk. Use the same
## terrain, finished buildings, and animal occupancy as an ordinary step.
## The controller filters destinations by current vision and resident location.
func drive_wildlife_step(origin: Vector2i, expected_id: String, candidates: Array[Vector2i], world_time: float) -> String:
	var owner: Dictionary = _active_chunk_context(origin)
	if owner.is_empty():
		return "changed"
	var data: Object = owner["data"]
	var animal: Dictionary = FaunaEcologyScript.animal_at(data, origin)
	if animal.is_empty() or str(animal.get("id", "")) != expected_id or bool(animal.get("_dead", false)) \
			or bool(animal.get("_leaving", false)):
		return "changed"
	if int(animal.get("phase", FaunaTypesScript.PHASE_IDLE)) == FaunaTypesScript.PHASE_BREEDING:
		return "breeding"
	var live_terrain: Callable = func(tile: Vector2i) -> int:
		return int(data.call("get_tile", CoordsScript.world_to_local_tile(tile)))
	var ctx: Dictionary = {"terrain_at": live_terrain, "blocked": Callable(self, "_fauna_blocked")}
	var stats: Dictionary = {"moved": 0}
	var coord: Vector2i = data.get("coord")
	for i: int in range(mini(4, candidates.size())):
		var dest: Vector2i = candidates[i]
		var delta: Vector2i = dest - origin
		if absi(delta.x) + absi(delta.y) != 1 or CoordsScript.world_to_chunk(dest) != coord:
			continue
		if FaunaEcologyScript._try_step(data, animal, dest, world_time, ctx, stats):
			data.set("ecology_dirty", true)
			_refresh_fauna_tile(origin)
			_refresh_fauna_tile(dest)
			return "moved"
	return "blocked"


func fauna_at(world_tile: Vector2i) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {}
	return FaunaEcologyScript.animal_at(ctx["data"], world_tile)


## Same question as `fauna_at()`, but keeps "this chunk is not loaded" and "this
## cell holds nothing" apart. The fog rule depends on exactly that difference --
## an unloaded area has no live read at all, an empty cell has a real, empty one
## -- so it must be reported, never inferred from an empty dictionary.
func fauna_tile(world_tile: Vector2i) -> Dictionary:
	var ctx: Dictionary = _active_chunk_context(world_tile)
	if ctx.is_empty():
		return {"available": false, "animal": {}}
	return {
		"available": true,
		"animal": FaunaEcologyScript.animal_at(ctx["data"], world_tile),
	}


## Test/evidence hook: the exact inputs the movement gate sees for one world
## tile. A border check must be able to say *why* a step was refused, instead of
## only observing that the individual stayed home.
func fauna_probe(world_tile: Vector2i) -> Dictionary:
	_fauna_terrain_cache.clear()
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(chunk)
	var data_v: Variant = _active.get(key, null)
	if data_v == null:
		data_v = _cached.get(key, null)
	return {
		"chunk": chunk,
		"active": _active.has(key),
		"cached": _cached.has(key),
		"terrain": _fauna_terrain_at(world_tile),
		"can_enter": _fauna_can_enter(world_tile),
		"plant": _fauna_plant_at(world_tile),
		"animals": 0 if data_v == null else FaunaEcologyScript.count(data_v as Object),
		# "never simulated" is a state a check must be able to see from outside,
		# not something it infers from an animal count of zero.
		"simulated": data_v != null and FaunaEcologyScript.is_simulated(data_v as Object),
		"cursor": -1.0 if data_v == null else float((data_v as Object).get("fauna_next_update")),
	}


## Every animal within `radius` tiles of `world_tile`, ordered by stable id.
## Only resident chunks are inspected; an unloaded area has no live population to
## report, and inventing one from the baseline would leak hidden state.
func animals_near(world_tile: Vector2i, radius: int) -> Array:
	var out: Array = []
	var r: int = maxi(0, radius)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var tile := Vector2i(world_tile.x + dx, world_tile.y + dy)
			var ctx: Dictionary = _active_chunk_context(tile)
			if ctx.is_empty():
				continue
			var animal: Dictionary = FaunaEcologyScript.animal_at(ctx["data"], tile)
			if not animal.is_empty():
				out.append(animal.duplicate())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("id", "")) < str(b.get("id", "")))
	return out


func fauna_stats() -> Dictionary:
	var out: Dictionary = _fauna_last_stats.duplicate()
	out["ticks"] = _fauna_ticks
	out["slices_total"] = _fauna_slices_total
	out["born_total"] = _fauna_born_total
	out["died_total"] = _fauna_died_total
	out["transferred_total"] = _fauna_transfer_landed
	out["biomass_eaten_total"] = _fauna_biomass_eaten_total
	out["overlay_attached"] = _fauna_view != null
	out["land_failures"] = _fauna_land_failures.duplicate()
	return out


func _refresh_fauna_tile(world_tile: Vector2i) -> void:
	if _fauna_view != null and _fauna_view.has_method("refresh_tile"):
		_fauna_view.call("refresh_tile", world_tile)


func refresh_fauna_tile(world_tile: Vector2i) -> void:
	_refresh_fauna_tile(world_tile)


func _active_chunk_context(world_tile: Vector2i) -> Dictionary:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return {}
	return {"data": data_v, "local": CoordsScript.world_to_local_tile(world_tile)}


func _refresh_plant_tile(world_tile: Vector2i) -> void:
	if _plant_view != null and _plant_view.has_method("refresh_tile"):
		_plant_view.call("refresh_tile", world_tile)


func refresh_plant_tile(world_tile: Vector2i) -> void:
	_refresh_plant_tile(world_tile)


func ecology_stats() -> Dictionary:
	var out: Dictionary = _ecology_last_stats.duplicate()
	out["ticks"] = _ecology_ticks
	out["grown_total"] = _ecology_grown_total
	out["spreads_total"] = _ecology_spread_total
	out["corruption_cleared_total"] = _ecology_corruption_cleared
	out["plant_overlay_attached"] = _plant_view != null
	out["plant_set_ops"] = _plant_set_ops
	out["plant_erased_ops"] = _plant_erased_ops
	out["history_views"] = _ecology_history_by_chunk.size()
	out["history_view_created_total"] = _ecology_history_created_total
	out["history_budget_deferred_total"] = _ecology_history_budget_deferred_total
	out["tree_grown_total"] = _tree_grown_total
	out["tree_established_total"] = _tree_established_total
	out["tree_unresolved_total"] = _tree_unresolved_total
	out["tree_history_views"] = _tree_history_by_chunk.size()
	out["tree_history_view_created_total"] = _tree_history_created_total
	out["tree_history_budget_deferred_total"] = _tree_history_budget_deferred_total
	out["tree_overlay_attached"] = _tree_view != null
	out["baseline_cache_size"] = _ecology_baseline_cache.size()
	out["baseline_cache_limit"] = ECOLOGY_BASELINE_CACHE_LIMIT
	out["baseline_evicted_total"] = _ecology_baseline_evicted
	return out


func has_active_chunk_at(world_tile: Vector2i) -> bool:
	return _active.has(CoordsScript.chunk_key(CoordsScript.world_to_chunk(world_tile)))


## Read-only state queries for unload/reload and budget regression tests.
## Sorted chunk keys of the currently active set: a deterministic enumeration for
## evidence code, never used by the shipped update loop.
func active_chunk_keys() -> Array:
	var keys: Array = _active.keys()
	keys.sort()
	return keys


func is_chunk_active(c: Vector2i) -> bool:	return _active.has(CoordsScript.chunk_key(c))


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
		"evicted_ecology_staged": _evicted_ecology_staged,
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


## Plant overlay ops, counted the same way as the ore overlay: every write the
## layer performed since the last sample, wherever it came from (chunk apply,
## fog repaint, harvest, corruption, a seedling maturing).
func _record_plant_view_ops() -> void:
	if _plant_view == null or not _plant_view.has_method("ops_since_start"):
		return
	var stats: Dictionary = _plant_view.call("ops_since_start")
	var set_now: int = int(stats.get("plant_set", 0))
	var erased_now: int = int(stats.get("plant_erased", 0))
	_plant_set_ops += maxi(0, set_now - _plant_last_set_snapshot)
	_plant_erased_ops += maxi(0, erased_now - _plant_last_erased_snapshot)
	_plant_last_set_snapshot = set_now
	_plant_last_erased_snapshot = erased_now


## Keep append/update bounded even after a long idle camera session.
func _record_frame_ops(tile_ops: int) -> void:
	if _frame_ops_log.size() < FRAME_OPS_HISTORY_LIMIT:
		_frame_ops_log.append(tile_ops)
		return
	_frame_ops_log[_frame_ops_head] = tile_ops
	_frame_ops_head = (_frame_ops_head + 1) % FRAME_OPS_HISTORY_LIMIT


func _frame_ops_in_order() -> Array[int]:
	if _frame_ops_head == 0:
		return _frame_ops_log.duplicate()
	var ordered: Array[int] = []
	ordered.resize(_frame_ops_log.size())
	for i in ordered.size():
		ordered[i] = _frame_ops_log[(_frame_ops_head + i) % FRAME_OPS_HISTORY_LIMIT]
	return ordered


func reset_tile_ops_stats() -> void:
	_max_frame_ops = 0
	_budget_exceeded_count = 0
	_frame_ops_log.clear()
	_frame_ops_head = 0


func _count_kind(kind: String) -> int:
	var n: int = 0
	for op in _ops:
		if str((op as Dictionary).get("kind", "")) == kind:
			n += 1
	return n


## Per-frame terrain budget evidence, excluding overlay writes.
## Tree/fauna values below are lifetime writes of the attached view, not frame deltas.
## Resetting these streamer statistics does not reset view-lifetime counters.
func get_tile_ops_stats() -> Dictionary:
	var view_ops: Dictionary = {}
	if _view != null and _view.has_method("ops_since_start"):
		view_ops = _view.call("ops_since_start")
	var tree_ops: Dictionary = {}
	var fauna_ops: Dictionary = {}
	var tree_ops_available: bool = _tree_view != null and _tree_view.has_method("ops_since_start")
	var fauna_ops_available: bool = _fauna_view != null and _fauna_view.has_method("ops_since_start")
	if tree_ops_available:
		tree_ops = _tree_view.call("ops_since_start")
	if fauna_ops_available:
		fauna_ops = _fauna_view.call("ops_since_start")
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
		"tree_view_ops_available": tree_ops_available,
		"tree_view_lifetime_set": int(tree_ops.get("set", 0)),
		"tree_view_lifetime_erased": int(tree_ops.get("erased", 0)),
		"fauna_view_ops_available": fauna_ops_available,
		"fauna_view_lifetime_set": int(fauna_ops.get("fauna_set", 0)),
		"fauna_view_lifetime_erased": int(fauna_ops.get("fauna_erased", 0)),
		"per_frame": _frame_ops_in_order(),
	}


func get_debug_stats() -> Dictionary:
	return {
		"seed": CoordsScript.SEED,
		"camera_chunk": _camera_chunk(),
		"active_chunks": _active.size(),
		"trees_grown": 0,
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
		"outdated_generated_cached": _outdated_generated_cached,
		"stale_results_dropped": _stale_results_dropped,
		"pinned_chunks": _pinned.size(),
		"plant_overlay_attached": _plant_view != null,
		"plant_set_ops": _plant_set_ops,
		"plant_erased_ops": _plant_erased_ops,
		"ecology_ticks": _ecology_ticks,
		"ecology_grown_total": _ecology_grown_total,
		"ecology_spreads_total": _ecology_spread_total,
	}
