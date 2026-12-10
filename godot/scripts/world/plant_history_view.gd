class_name PlantHistoryView
extends RefCounted

## Time-aware neighbour lookup for historical dispersal replay.
##
## `PlantEcology.advance_spread()` replays a chunk from the ecological origin
## (t=0) when it is first loaded late in world time. During that replay a
## neighbour must be observed at the *slice time*, never at the wall-clock time
## of the replay. Reading a neighbour that has already advanced to the current
## world time leaks future seedlings and future maturity into earlier slices and
## makes the result depend on chunk load order.
##
## This view rebuilds the deterministic baseline of the chunks around the chunk
## being replayed and advances all of them in lockstep to the requested time.
## It deliberately does NOT call catch_up() on the live neighbour: that would
## grow an already-future state forward and pretend it was a rollback. Terrain
## and corruption from the live/saved chunk are carried over as persistent world
## facts; plant channels come from the deterministic baseline so future natural
## growth cannot leak backwards.
##
## A view belongs to one target chunk's catch-up and is kept by ChunkStreamer
## until that chunk is unloaded. Its clock therefore advances incrementally with
## the target's own bounded slices; it must never be rebuilt from t=0 on every
## ecology tick. The view writes nothing to disk and mutates no live chunk: it
## only answers "what did this neighbour look like at time T?" for the
## historical provider.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const TypesScript = preload("res://scripts/world/plant_types.gd")

var _seed: int = 0
var _chunks: Dictionary = {}
## Generated baselines are immutable. Caching them keeps an outside-view
## neighbour query from generating all 1024 cells on every provider call.
var _baseline_cache: Dictionary = {}
## Hard upper bound per ecology tick for replaying the eight neighbours. This
## is separate from the target chunk's own two-slice budget: a historical
## provider call may advance exactly one neighbour slice, and a tick never
## allows more than MAX_SLICES_PER_TICK such calls.
const MAX_SLICES_PER_TICK: int = 2

var _clock: float = 0.0
var _advancing: bool = false
var _tick_budget: int = 0
var _tick_slices: int = 0
var _tick_budget_exhausted: bool = false


func _init(seed: int = CoordsScript.SEED) -> void:
	_seed = seed


## Register the deterministic origin state of one chunk. `data` may be a
## generated chunk or a test fixture; only its terrain, plant and corruption
## channels are copied, so the view can never mutate live state.
func add_chunk(data: Object) -> void:
	if data == null:
		return
	var coord: Vector2i = data.coord
	var key: String = CoordsScript.chunk_key(coord)
	var shadow: Object = ChunkDataScript.new(coord)
	shadow.tiles = (data.tiles as PackedByteArray).duplicate()
	shadow.plant_type = (data.plant_type as PackedByteArray).duplicate()
	shadow.plant_biomass = (data.plant_biomass as PackedFloat32Array).duplicate()
	shadow.plant_flags = (data.plant_flags as PackedByteArray).duplicate()
	shadow.plant_updated = (data.plant_updated as PackedFloat32Array).duplicate()
	shadow.corruption = (data.corruption as PackedByteArray).duplicate()
	shadow.plant_next_slice = 0.0
	_chunks[key] = shadow


## Start one ecology tick with an explicit replay allowance. The streamer
## hands each historical chunk its own bounded allowance; a fresh budget resets
## the per-tick counters but never rewinds `_clock`.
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


## Advance the shadow chunks in lockstep by at most `budget` slices. Returns the
## number of slices actually executed. Used by the streamer to bring a view that
## belongs to a chunk loaded with an already saved cursor up to that cursor
## before the target's own replay starts; that catch-up is bounded too.
func advance_to(time: float, budget: int = MAX_SLICES_PER_TICK) -> int:
	if not is_finite(time) or time <= _clock + 0.0001 or _chunks.is_empty() or _advancing:
		return 0
	var allowance: int = maxi(0, mini(budget, _tick_budget))
	var advanced: int = 0
	while allowance > 0 and _clock + PlantEcologyScript.SPREAD_INTERVAL <= time + 0.0001:
		_advance_one_slice()
		allowance -= 1
		advanced += 1
	_tick_budget -= advanced
	_tick_slices += advanced
	if _clock + PlantEcologyScript.SPREAD_INTERVAL <= time + 0.0001:
		_tick_budget_exhausted = true
	return advanced


## Historical provider entry point, callable as `provider.call(world_tile, at_time)`.
## Chunks inside the view are replayed in lockstep; chunks outside it are
## answered from their generated baseline grown to `at_time`, which is still
## independent of load order and never reads a future live chunk.
func cell_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	if not is_finite(at_time) or at_time < 0.0:
		return _empty_cell()
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(coord)
	if not _chunks.has(key):
		return _baseline_cell_at(world_tile, at_time)
	if not _advancing and at_time > _clock + 0.0001:
		advance_to(at_time, MAX_SLICES_PER_TICK)
	var data: Object = _chunks.get(key) as Object
	if data == null:
		return _empty_cell()
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	return _cell_of_at_time(data, idx, at_time)


## Snapshot of one replayed chunk, used by determinism tests that compare more
## than the single cell returned to the provider. Does not copy live state.
func snapshot(coord: Vector2i) -> Object:
	return _chunks.get(CoordsScript.chunk_key(coord), null) as Object


func _advance_one_slice() -> void:
	if _advancing or _chunks.is_empty():
		return
	_advancing = true
	var keys: Array = _chunks.keys()
	keys.sort()
	var provider: Callable = Callable(self, "cell_at")
	var slice_time: float = _clock + PlantEcologyScript.SPREAD_INTERVAL
	var slice_index: int = int(floor(_clock / PlantEcologyScript.SPREAD_INTERVAL))
	# Chunk keys are sorted, matching the streamer's sorted tick order. Each
	# chunk is grown and then spread before the next chunk is touched, so a
	# provider call sees earlier chunks at this slice time and later chunks
	# still at the previous one -- exactly what the continuous path sees.
	for key in keys:
		var data: Object = _chunks.get(str(key)) as Object
		if data == null:
			continue
		PlantEcologyScript.catch_up(data, slice_time)
		PlantEcologyScript.run_spread_slice(data, slice_index, slice_time, _seed, provider)
		data.plant_next_slice = slice_time
	_clock = slice_time
	_advancing = false


func _baseline_cell_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(coord)
	var baseline_v: Variant = _baseline_cache.get(key, null)
	if baseline_v == null:
		baseline_v = ChunkGeneratorScript.generate(coord, _seed)
		_baseline_cache[key] = baseline_v
	var baseline: Object = baseline_v as Object
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	var species: int = int(baseline.plant_type[idx])
	if species == TypesScript.NONE or int(baseline.corruption[idx]) != 0:
		return _empty_cell()
	var biomass: float = float(baseline.plant_biomass[idx])
	if (int(baseline.plant_flags[idx]) & TypesScript.FLAG_ROOTS) != 0:
		# The baseline starts at t=0 with plant_updated=0, so closed-form growth
		# equals what catch_up() would have written for this cell.
		biomass = minf(TypesScript.max_biomass(species),
			biomass + TypesScript.regrow_rate(species) * at_time)
	return {"species": species, "biomass": biomass, "corrupted": false}


func _cell_of_at_time(chunk: Object, idx: int, at_time: float) -> Dictionary:
	var species: int = int(chunk.plant_type[idx])
	var corrupted: bool = int(chunk.corruption[idx]) != 0
	if species == TypesScript.NONE or corrupted:
		return _empty_cell()
	var biomass: float = float(chunk.plant_biomass[idx])
	if (int(chunk.plant_flags[idx]) & TypesScript.FLAG_ROOTS) != 0:
		var elapsed: float = at_time - float(chunk.plant_updated[idx])
		if elapsed > 0.0 and biomass < TypesScript.max_biomass(species):
			biomass = minf(TypesScript.max_biomass(species),
				biomass + TypesScript.regrow_rate(species) * elapsed)
	return {"species": species, "biomass": biomass, "corrupted": false}


func _empty_cell() -> Dictionary:
	return {"species": TypesScript.NONE, "biomass": 0.0, "corrupted": false}
