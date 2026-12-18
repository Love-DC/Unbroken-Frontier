class_name TreeHistoryView
extends RefCounted

## Time-aware neighbour lookup for historical tree dispersal replay.
##
## `TreeEcology.catch_up()` replays a chunk from its persistent dispersal cursor.
## When a chunk is loaded late (or reloaded after being unloaded while the world
## kept running) that replay covers slices in the past. During those slices a
## neighbour must be observed AT THE SLICE TIME, never at the wall-clock moment of
## the replay: reading a neighbour that has already advanced into the future
## would leak future trees, future maturity and future chops into earlier slices
## and make the outcome depend on chunk load order.
##
## This view rebuilds the deterministic forest baseline of the 3x3 neighbourhood
## and advances every shadow chunk in lockstep, one slice at a time, using the
## same TreeEcology rule the live world uses. Terrain and corruption are carried
## over from the live/saved chunk because they are persistent world facts; tree
## channels come from the generated baseline. It writes nothing to disk and
## mutates no live chunk.
##
## Documented boundary: a *player harvest* inside a neighbour is not replayed
## into that neighbour's past. Reconstructing "which tree existed next door at
## t=40" would need a per-tree edit log, which this issue deliberately does not
## add. The target chunk itself IS live data, so its own chops are respected; a
## neighbour contributes only its deterministic natural history. The result is
## still a pure function of (seed, terrain, corruption, saved target state), so
## load order cannot change it.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const BoundsScript := preload("res://scripts/world/world_chunk_bounds.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const TreeTypesScript = preload("res://scripts/world/tree_types.gd")

## Hard upper bound per ecology tick for replaying the eight neighbours. This is
## separate from the target chunk's own slice budget: a provider call may advance
## exactly one neighbour slice, so the whole tick stays bounded.
const MAX_SLICES_PER_TICK: int = 2

var _seed: int = 0
## Pinned at construction for absent chunks. Registered data stays authoritative.
var _generate_corruption: bool = true
var _world_bounds: BoundsScript.Finite = null
var _chunks: Dictionary = {}
## Generated baselines are immutable. Caching them keeps an outside-view
## neighbour query from generating all 1024 cells on every provider call.
var _baseline_cache: Dictionary = {}

var _clock: float = 0.0
var _advancing: bool = false
var _tick_budget: int = 0
var _tick_slices: int = 0
var _tick_budget_exhausted: bool = false


func _init(seed: int = CoordsScript.SEED, generate_corruption: bool = true,
		world_bounds: BoundsScript.Finite = null) -> void:
	_seed = seed
	_generate_corruption = generate_corruption
	_world_bounds = world_bounds


## Register the deterministic origin state of one chunk. `data` may be a
## generated chunk or a test fixture; terrain, corruption and tree channels are
## copied so the view can never mutate live state. The shadow starts at the
## ecological origin (cursor 0), exactly like a chunk that is simulated from t=0.
func add_chunk(data: Object) -> void:
	if data == null:
		return
	var coord: Vector2i = data.coord
	if _world_bounds != null and not _world_bounds.contains_chunk(coord):
		return
	var key: String = CoordsScript.chunk_key(coord)
	var shadow: Object = ChunkDataScript.new(coord)
	shadow.tiles = (data.tiles as PackedByteArray).duplicate()
	shadow.corruption = (data.corruption as PackedByteArray).duplicate()
	shadow.tree_id = (data.tree_id as PackedInt64Array).duplicate()
	shadow.tree_growth = (data.tree_growth as PackedByteArray).duplicate()
	shadow.tree_roots = (data.tree_roots as PackedByteArray).duplicate()
	shadow.tree_updated = (data.tree_updated as PackedFloat32Array).duplicate()
	shadow.tree_next_slice = 0.0
	_chunks[key] = shadow


## Start one ecology tick with an explicit replay allowance. A fresh budget
## resets the per-tick counters but never rewinds `_clock`.
func begin_tick(budget: int = MAX_SLICES_PER_TICK) -> void:
	_tick_budget = maxi(0, budget)
	_tick_slices = 0
	_tick_budget_exhausted = false


func clock() -> float:
	return _clock


func last_tick_slices() -> int:
	return _tick_slices


func last_tick_budget_exhausted() -> bool:
	return _tick_budget_exhausted


func remaining_tick_budget() -> int:
	return _tick_budget


## Advance the shadow chunks in lockstep by at most `budget` slices. Used by the
## streamer to bring a view that belongs to a chunk loaded with an already saved
## cursor up to that cursor before the target's own replay starts.
func advance_to(time: float, budget: int = MAX_SLICES_PER_TICK) -> int:
	if not is_finite(time) or time <= _clock + TreeEcologyScript.TIME_EPSILON \
			or _chunks.is_empty() or _advancing:
		return 0
	var allowance: int = maxi(0, mini(budget, _tick_budget))
	var advanced: int = 0
	while allowance > 0 \
			and _clock + TreeTypesScript.ESTABLISHMENT_INTERVAL <= time + TreeEcologyScript.TIME_EPSILON:
		_advance_one_slice()
		allowance -= 1
		advanced += 1
	_tick_budget -= advanced
	_tick_slices += advanced
	if _clock + TreeTypesScript.ESTABLISHMENT_INTERVAL <= time + TreeEcologyScript.TIME_EPSILON:
		_tick_budget_exhausted = true
	return advanced


## Historical provider entry point, callable as `provider.call(world_tile, at_time)`.
## Chunks inside the view are replayed in lockstep; chunks outside it are answered
## from their generated baseline grown to `at_time`, which is still independent of
## load order and never reads a future live chunk.
##
## `available=false` means "this view cannot answer for that time", never "no
## tree": the caller must leave the cell alone instead of treating a neighbour it
## could not observe as empty ground.
func cell_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	if not is_finite(at_time) or at_time < 0.0:
		return _unknown_cell()
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	if _world_bounds != null and not _world_bounds.contains_chunk(coord):
		var outside := _unknown_cell()
		outside["reason"] = "world_boundary"
		return outside
	var key: String = CoordsScript.chunk_key(coord)
	if not _chunks.has(key):
		return _baseline_cell_at(world_tile, at_time)
	if not _advancing and at_time > _clock + TreeEcologyScript.TIME_EPSILON:
		# The per-tick budget is the only ceiling: production hands the view one
		# or two slices per tick, while a verification harness may grant a large
		# budget and let a whole replay finish in one call.
		advance_to(at_time, _tick_budget)
	if not _advancing and _clock + TreeEcologyScript.TIME_EPSILON < at_time:
		# The view is behind the requested slice and has no budget left this
		# tick. Reporting the older state would silently change the result.
		return _unknown_cell()
	var data: Object = _chunks.get(key) as Object
	if data == null:
		return _unknown_cell()
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	return _cell_of(data, idx)


## Snapshot of one replayed chunk, used by determinism tests that compare more
## than the single cell returned to the provider.
func snapshot(coord: Vector2i) -> Object:
	return _chunks.get(CoordsScript.chunk_key(coord), null) as Object


func _advance_one_slice() -> void:
	if _advancing or _chunks.is_empty():
		return
	_advancing = true
	var keys: Array = _chunks.keys()
	keys.sort()
	var provider: Callable = Callable(self, "cell_at" if _world_bounds == null else "_dispersal_cell_at")
	var slice_time: float = _clock + TreeTypesScript.ESTABLISHMENT_INTERVAL
	var slice_index: int = int(round(slice_time / TreeTypesScript.ESTABLISHMENT_INTERVAL)) - 1
	# Two phases, in this order for every chunk:
	#
	#   1. grow every shadow to `slice_time`
	#   2. run the establishment rule of this slice for every shadow
	#
	# Doing grow+disperse per chunk would let the result depend on the sorted
	# key order: a chunk that happened to be visited early would ask a later
	# chunk for a seed source and read its PREVIOUS slice growth, missing a tree
	# that matured exactly at `slice_time`. Growing all shadows first makes every
	# provider answer describe the same moment regardless of which chunk is
	# being simulated, which is the whole point of a lockstep view.
	#
	# Seedlings established in phase 2 are still growth == GROWTH_SEEDLING, far
	# below maturity, so no chunk can use another chunk's new seedling as a
	# source in this same slice. That is the "a new individual cannot seed in the
	# slice that created it" invariant, and it holds without any extra guard.
	for key in keys:
		var data: Object = _chunks.get(str(key)) as Object
		if data == null:
			continue
		TreeEcologyScript.grow_to(data, slice_time)
	for key in keys:
		var data: Object = _chunks.get(str(key)) as Object
		if data == null:
			continue
		TreeEcologyScript.run_establishment_slice(data, slice_index, slice_time,
			_seed, provider)
		data.tree_next_slice = slice_time
		data.ecology_dirty = true
	_clock = slice_time
	_advancing = false


## A finite edge is a permanently empty source, not an observation that could
## become available on a later slice. Keep the query API explicit while giving
## TreeEcology its existing known-empty shape for this one case.
func _dispersal_cell_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	var cell := cell_at(world_tile, at_time)
	if cell.get("reason") == "world_boundary":
		cell["available"] = true
	return cell


func _baseline_cell_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(coord)
	var baseline_v: Variant = _baseline_cache.get(key, null)
	if baseline_v == null:
		baseline_v = ChunkGeneratorScript.generate(coord, _seed, {}, _generate_corruption)
		_baseline_cache[key] = baseline_v
	var baseline: Object = baseline_v as Object
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	if int(baseline.corruption[idx]) != 0:
		return {"available": true, "tree_id": TreeTypesScript.TREE_NONE,
			"growth": 0, "mature": false, "corrupted": true}
	var id: int = int(baseline.tree_id[idx])
	if id == TreeTypesScript.TREE_NONE:
		return {"available": true, "tree_id": TreeTypesScript.TREE_NONE,
			"growth": 0, "mature": false, "corrupted": false}
	# The baseline starts at t=0 with tree_updated=0, so closed-form growth
	# equals what grow_to() would have written for this cell.
	var growth: int = mini(TreeTypesScript.GROWTH_MAX,
		int(baseline.tree_growth[idx])
		+ int(floor(at_time * TreeTypesScript.GROWTH_PER_SECOND)))
	return {
		"available": true,
		"tree_id": id,
		"growth": growth,
		"mature": growth >= TreeTypesScript.GROWTH_MATURE,
		"corrupted": false,
	}


func _cell_of(chunk: Object, idx: int) -> Dictionary:
	var id: int = int(chunk.tree_id[idx])
	var growth: int = int(chunk.tree_growth[idx])
	return {
		"available": true,
		"tree_id": id,
		"growth": growth,
		"mature": id != TreeTypesScript.TREE_NONE and growth >= TreeTypesScript.GROWTH_MATURE,
		"corrupted": int(chunk.corruption[idx]) != 0,
	}


func _unknown_cell() -> Dictionary:
	return {"available": false, "tree_id": TreeTypesScript.TREE_NONE,
		"growth": 0, "mature": false, "corrupted": false}
