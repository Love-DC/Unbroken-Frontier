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
## is taken from the stored chunk; corruption starts at the deterministic t=0
## baseline and later changes are replayed from timestamped events. The current
## live corruption array is never copied backward into an earlier slice.
##
## A view belongs to one target chunk's catch-up and is kept by ChunkStreamer
## until that chunk is unloaded. Its clock therefore advances incrementally with
## the target's own bounded slices; it must never be rebuilt from t=0 on every
## ecology tick. The view writes nothing to disk and mutates no live chunk: it
## only answers "what did this neighbour look like at time T?" for the
## historical provider.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const BoundsScript := preload("res://scripts/world/world_chunk_bounds.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const Checkpoints := preload("res://scripts/world/plant_replay_checkpoints.gd")
const TypesScript = preload("res://scripts/world/plant_types.gd")

var _seed: int = 0
## Pinned at construction for absent chunks. Registered data stays authoritative.
var _generate_corruption: bool = true
var _world_bounds: BoundsScript.Finite = null
var _chunks: Dictionary = {}
var _events_by_chunk: Dictionary = {}
## Default production views point at the ChunkData-owned sorted event array.
## Non-default filtered views retain their private filtered suffix instead.
var _event_source_by_chunk: Dictionary = {}
## Archived history is fetched lazily from the slot-level source. Each view keeps
## only one integer cursor per chunk; decoded pages live in the shared bounded LRU.
var _archive_source_by_chunk: Dictionary = {}
var _chunk_archive_key_by_chunk: Dictionary = {}
var _archive_cursor_by_chunk: Dictionary = {}
var _archive_generation_by_chunk: Dictionary = {}
var _archive_min_index_by_chunk: Dictionary = {}
var _last_event_key_by_chunk: Dictionary = {}
var _include_applied_events_by_chunk: Dictionary = {}
var _applied_event_sequences: Dictionary = {}
## Sequence membership and replay cursors keep history ingestion/replay linear in
## newly reached events instead of rescanning the full journal on every query.
var _event_sequence_max_by_chunk: Dictionary = {}
var _event_cursor_by_chunk: Dictionary = {}
var _latest_applied_event_time: Dictionary = {}
## Only sampled tiles outside the replay window, never live neighbours.
var _border_fields: ChunkGeneratorScript.BorderNoise
var _baseline_cache: Dictionary[Vector2i, Dictionary] = {}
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


func _init(seed: int = CoordsScript.SEED, generate_corruption: bool = true,
		world_bounds: BoundsScript.Finite = null) -> void:
	_seed = seed
	_generate_corruption = generate_corruption
	_world_bounds = world_bounds


## Register the deterministic origin state of one chunk. `data` may be a
## generated chunk or a test fixture; only its terrain, plant and corruption
## channels are copied, so the view can never mutate live state.
func add_chunk(data: Object, start_time: float = 0.0,
		include_applied_events: bool = true) -> void:
	if data == null or not is_finite(start_time) or start_time < 0.0:
		return
	var coord: Vector2i = data.coord
	if _world_bounds != null and not _world_bounds.contains_chunk(coord):
		return
	var key: String = CoordsScript.chunk_key(coord)
	if _chunks.is_empty():
		_clock = start_time
	var shadow: Object = ChunkDataScript.new(coord)
	shadow.tiles = (data.tiles as PackedByteArray).duplicate()
	shadow.plant_type = (data.plant_type as PackedByteArray).duplicate()
	shadow.plant_biomass = (data.plant_biomass as PackedFloat32Array).duplicate()
	shadow.plant_flags = (data.plant_flags as PackedByteArray).duplicate()
	shadow.plant_updated = (data.plant_updated as PackedFloat32Array).duplicate()
	shadow.corruption = (data.corruption as PackedByteArray).duplicate()
	shadow.plant_next_slice = floor(start_time / PlantEcologyScript.SPREAD_INTERVAL) * PlantEcologyScript.SPREAD_INTERVAL
	_chunks[key] = shadow
	var events: Array[Dictionary] = []
	var maximum_sequence: int = int(data.get("plant_history_next_sequence"))
	var ordered_source_v: Variant = null
	if data.has_method("plant_history_events_in_time_order"):
		ordered_source_v = data.call("plant_history_events_in_time_order")
	var archive_source: Object = data.get("_plant_history_archive_source") as Object
	shadow.plant_history_checkpoint_time = float(data.get("plant_history_checkpoint_time"))
	if archive_source != null and archive_source.has_method("event_count"):
		shadow.call("set_plant_history_archive_source", archive_source,
			str(data.get("_plant_history_archive_key")))
		_archive_source_by_chunk[key] = archive_source
		_chunk_archive_key_by_chunk[key] = str(data.get("_plant_history_archive_key"))
		var minimum_index: int = 0
		if start_time > 0.0001 and include_applied_events:
			if archive_source.has_method("lower_bound_time"):
				minimum_index = int(archive_source.call(
					"lower_bound_time", str(data.get("_plant_history_archive_key")), start_time))
		_archive_cursor_by_chunk[key] = minimum_index
		_archive_min_index_by_chunk[key] = minimum_index
		_archive_generation_by_chunk[key] = int(archive_source.call("generation"))
		_last_event_key_by_chunk[key] = {}
		_include_applied_events_by_chunk[key] = include_applied_events
	else:
		_archive_source_by_chunk.erase(key)
		_chunk_archive_key_by_chunk.erase(key)
		_archive_cursor_by_chunk[key] = 0
		_archive_min_index_by_chunk[key] = 0
		_archive_generation_by_chunk[key] = -1
		_last_event_key_by_chunk[key] = {}
		_include_applied_events_by_chunk[key] = include_applied_events
	if ordered_source_v is Array and start_time <= 0.0001 and include_applied_events:
		# Only post-save pending events are shared. Older history is in the
		# source's paged archive and never becomes a per-view event Array.
		events = ordered_source_v as Array[Dictionary]
		_event_source_by_chunk[key] = data
	else:
		var source_events: Array = (ordered_source_v as Array) if ordered_source_v is Array \
			else (data.get("plant_history_events") as Array)
		for event_v in source_events:
			if event_v is Dictionary:
				var event: Dictionary = (event_v as Dictionary).duplicate(true)
				var is_applied: bool = bool(event.get("projection_applied", true))
				var event_time: float = float(event.get("time", -1.0))
				if event_time >= start_time - 0.0001 \
						or (not is_applied and event_time >= 0.0):
					if include_applied_events or not is_applied:
						events.append(event)
				maximum_sequence = maxi(maximum_sequence, int(event.get("sequence", 0)))
		events.sort_custom(_event_before)
		_event_source_by_chunk.erase(key)
	_events_by_chunk[key] = events
	_event_sequence_max_by_chunk[key] = maximum_sequence
	_event_cursor_by_chunk[key] = 0
	_latest_applied_event_time[key] = -1.0
	_applied_event_sequences[key] = {}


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
	while allowance > 0 and _next_spread_boundary() <= time + 0.0001:
		_advance_one_slice()
		allowance -= 1
		advanced += 1
	_tick_budget -= advanced
	_tick_slices += advanced
	if _next_spread_boundary() <= time + 0.0001:
		_tick_budget_exhausted = true
	return advanced


func _next_spread_boundary() -> float:
	return (floor(_clock / PlantEcologyScript.SPREAD_INTERVAL) + 1.0) * PlantEcologyScript.SPREAD_INTERVAL


## Historical provider entry point, callable as `provider.call(world_tile, at_time)`.
## Chunks inside the view are replayed in lockstep; chunks outside it are
## answered from their unmodified generated baseline, which is still
## independent of load order and never reads a future live chunk.
func cell_at(world_tile: Vector2i, at_time: float) -> Dictionary:
	var coord := CoordsScript.world_to_chunk(world_tile)
	var local := world_tile - CoordsScript.chunk_to_world_origin(coord)
	return cell_at_index(world_tile, at_time, coord, CoordsScript.chunk_key(coord),
		local.y * CoordsScript.CHUNK_SIZE + local.x)


## Fauna already resolved the tile while checking the live projection.
## Reuse only its address. Every query still replays the journal in order.
func cell_at_index(world_tile: Vector2i, at_time: float, coord: Vector2i, key: String, idx: int) -> Dictionary:
	if not is_finite(at_time) or at_time < 0.0:
		return _empty_cell()
	if _world_bounds != null and not _world_bounds.contains_chunk(coord):
		var outside := _empty_cell()
		outside["available"] = false
		outside["reason"] = "world_boundary"
		return outside
	if not _chunks.has(key):
		return _baseline_cell_at(world_tile)
	if not _advancing and _next_spread_boundary() <= at_time + 0.0001:
		advance_to(at_time, MAX_SLICES_PER_TICK)
	var data: Object = _chunks.get(key) as Object
	if data == null:
		return _empty_cell()
	# A historical query may be at most one plant interval beyond the replay
	# frontier. The owner chunk's preflight budget guarantees this for fauna;
	# returning empty is safer than exposing an unreplayed future.
	if at_time > _clock + PlantEcologyScript.SPREAD_INTERVAL + 0.0001:
		return _empty_cell()
	var include_equal: bool = not _advancing
	_apply_events_up_to(key, data, at_time, include_equal)
	return project_cell(data, idx, at_time)


## A single synchronous food scan may read this projection after its first
## timed query has settled the entire chunk. Never share a projection across
## animals, mutations, archive pages or spread boundaries.
func settled_food_chunk(key: String, at_time: float) -> ChunkDataScript:
	if _advancing or not _chunks.has(key) or _next_spread_boundary() <= at_time + 0.0001:
		return null
	var events: Array = _events_by_chunk[key]
	if _event_cursor_by_chunk[key] != events.size():
		return null
	var archive: Object = _archive_source_by_chunk.get(key)
	if archive != null:
		if not archive is PlantHistoryArchiveSource or archive.event_count(_chunk_archive_key_by_chunk[key]) != 0:
			return null
	return _chunks[key]


## Snapshot of one replayed chunk, used by determinism tests that compare more
## than the single cell returned to the provider. Does not copy live state.
func snapshot(coord: Vector2i) -> Object:
	return _chunks.get(CoordsScript.chunk_key(coord), null) as Object


func has_chunk(coord: Vector2i) -> bool:
	return _chunks.has(CoordsScript.chunk_key(coord))


## Apply every journal event for this chunk through `time`.
## Used after the bounded dispersal replay when the last event is between slice
## boundaries and therefore would not otherwise be applied by _advance_one_slice.
func apply_events_to(coord: Vector2i, time: float) -> bool:
	if not is_finite(time) or time < 0.0:
		return false
	var key: String = CoordsScript.chunk_key(coord)
	var data: Object = _chunks.get(key, null) as Object
	if data == null:
		return false
	_apply_events_up_to(key, data, time, true)
	return true


func _advance_one_slice() -> void:
	if _advancing or _chunks.is_empty():
		return
	_advancing = true
	var keys: Array = _chunks.keys()
	keys.sort()
	var provider: Callable = Callable(self, "cell_at")
	var slice_time: float = _next_spread_boundary()
	var slice_index: int = int(floor(_clock / PlantEcologyScript.SPREAD_INTERVAL))
	# Chunk keys are sorted, matching the streamer's sorted tick order. Each
	# chunk is grown and then spread before the next chunk is touched, so a
	# provider call sees earlier chunks at this slice time and later chunks
	# still at the previous one -- exactly what the continuous path sees.
	for key_v in keys:
		var key: String = str(key_v)
		var data: Object = _chunks.get(key) as Object
		if data == null:
			continue
		# Events strictly before this boundary happen after growth to their exact
		# timestamp but before the dispersal slice. Same-time events are applied
		# after the slice below, matching the live plant-then-fauna tick order.
		_apply_events_up_to(key, data, slice_time, false)
		PlantEcologyScript.catch_up(data, slice_time)
		PlantEcologyScript.run_spread_slice(data, slice_index, slice_time, _seed, provider)
		data.plant_next_slice = slice_time
		_apply_events_up_to(key, data, slice_time, true)
	_clock = slice_time
	_advancing = false


## Accept a new event when its timestamp is not behind this view's replay
## frontier. An older event invalidates the view and must be replayed from t=0.
func record_event(coord: Vector2i, event: Dictionary) -> bool:
	var key: String = CoordsScript.chunk_key(coord)
	if not _chunks.has(key):
		return false
	var time: float = float(event.get("time", -1.0))
	var sequence: int = int(event.get("sequence", -1))
	if not is_finite(time) or time < 0.0 or sequence <= 0 or time < _clock - 0.0001:
		return false
	# A view can have applied an event inside its current 20s interval before its
	# clock reaches the next spread boundary. A newly arriving event earlier than
	# that already-applied timestamp cannot be safely folded into the live shadow;
	# the owner must discard this view and rebuild the ordered journal from origin.
	var latest_applied: float = float(_latest_applied_event_time.get(key, -1.0))
	if time < latest_applied - 0.0001:
		return false
	var events: Array = _events_by_chunk.get(key, []) as Array
	# The owner appends in sequence order, while replay is ordered by (time,
	# sequence). Refreshing the shared cache moves a late-timestamp event into its
	# chronological slot for every view that references this same Array object.
	var shared_event_index: int = -1
	var source_v: Variant = _event_source_by_chunk.get(key, null)
	if source_v != null and (source_v as Object).has_method("plant_history_events_in_time_order"):
		var refreshed_v: Variant = (source_v as Object).call("plant_history_events_in_time_order")
		if refreshed_v is Array:
			events = refreshed_v as Array
			_events_by_chunk[key] = events
			shared_event_index = _event_insert_index(events, event, 0)
			if shared_event_index >= events.size() \
					or int((events[shared_event_index] as Dictionary).get("sequence", -1)) != sequence:
				shared_event_index = -1
	var maximum_sequence: int = int(_event_sequence_max_by_chunk.get(key, 0))
	if shared_event_index >= 0 and sequence <= maximum_sequence:
		# Duplicate notification for an already-known event is idempotent.
		return true
	if shared_event_index < 0 and sequence <= maximum_sequence:
		return true
	if shared_event_index < 0 and source_v != null:
		# A direct test/legacy caller may notify a view without first appending
		# to the authoritative ChunkData journal. Keep that event view-local;
		# production owner notifications are present in the shared source already.
		_event_source_by_chunk.erase(key)
		events = events.duplicate(true)
		_events_by_chunk[key] = events
	var cursor: int = int(_event_cursor_by_chunk.get(key, 0))
	var insert_at: int = events.size()
	if shared_event_index >= 0:
		# The owner cache already contains this event; do not insert a duplicate.
		insert_at = shared_event_index
		if insert_at < cursor:
			return false
	elif not events.is_empty() and _event_before(event, events[events.size() - 1] as Dictionary):
		insert_at = _event_insert_index(events, event, cursor)
		# Entries before cursor have already been replayed. Never splice a new
		# event into that prefix; the caller will rebuild the view instead.
		if insert_at < cursor:
			return false
		events.insert(insert_at, event.duplicate(true))
	else:
		events.append(event.duplicate(true))
	_events_by_chunk[key] = events
	_event_sequence_max_by_chunk[key] = maxi(maximum_sequence, sequence)
	var next_boundary: float = _clock + PlantEcologyScript.SPREAD_INTERVAL
	# Events inside the current interval can be applied immediately, preventing
	# two animals at the same slice time from consuming the same historical bite.
	# An event exactly on the next boundary is deferred until after that spread.
	var data: Object = _chunks.get(key) as Object
	var archived_event_precedes: bool = false
	var archive_source: Object = _archive_source_by_chunk.get(key, null) as Object
	var archive_cursor: int = int(_archive_cursor_by_chunk.get(key, 0))
	if data != null and archive_source != null:
		var archive_key: String = str(_chunk_archive_key_by_chunk.get(key, ""))
		if archive_cursor < int(archive_source.call("event_count", archive_key)):
			var next_archived: Dictionary = archive_source.call(
				"event_at", archive_key, archive_cursor,
				float(data.get("plant_history_checkpoint_time"))) as Dictionary
			archived_event_precedes = not next_archived.is_empty() and _event_before(next_archived, event)
	if (time <= _clock + 0.0001 or time < next_boundary - 0.0001) \
			and insert_at == cursor and not archived_event_precedes:
		# Remember an event already projected into this view before a save swaps
		# the page generation; otherwise the same event would replay a second time.
		if data == null or not _apply_one_event(data, event):
			return false
		_last_event_key_by_chunk[key] = {"time": time, "sequence": sequence}
	return true


## Insert into the not-yet-replayed suffix. Most events arrive in time order and
## take the O(1) append path; late-but-still-valid events use binary search.
func _event_insert_index(events: Array, event: Dictionary, start_index: int) -> int:
	var low: int = clampi(start_index, 0, events.size())
	var high: int = events.size()
	while low < high:
		var middle: int = (low + high) / 2
		if _event_before(events[middle] as Dictionary, event):
			low = middle + 1
		else:
			high = middle
	return low


func _event_before(a: Dictionary, b: Dictionary) -> bool:
	var at: float = float(a.get("time", 0.0))
	var bt: float = float(b.get("time", 0.0))
	if not is_equal_approx(at, bt):
		return at < bt
	return int(a.get("sequence", 0)) < int(b.get("sequence", 0))


func _apply_one_event(data: Object, event: Dictionary) -> bool:
	var key: String = CoordsScript.chunk_key(data.coord)
	var sequence: int = int(event.get("sequence", -1))
	var applied: Dictionary = _applied_event_sequences.get(key, {}) as Dictionary
	if applied.has(sequence):
		return true
	var idx: int = int(event.get("cell", -1))
	var time: float = float(event.get("time", -1.0))
	if idx < 0 or idx >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
		return false
	if not PlantEcologyScript.catch_up_cell(data, idx, time):
		return false
	if not PlantEcologyScript.apply_history_event(data, event):
		return false
	applied[sequence] = true
	_applied_event_sequences[key] = applied
	_latest_applied_event_time[key] = maxf(
		float(_latest_applied_event_time.get(key, -1.0)), time)
	return true


func _sync_archive_generation(key: String) -> void:
	var source: Object = _archive_source_by_chunk.get(key, null) as Object
	if source == null or not source.has_method("generation"):
		return
	var generation: int = int(source.call("generation"))
	if generation == int(_archive_generation_by_chunk.get(key, generation)):
		return
	var minimum_index: int = int(_archive_min_index_by_chunk.get(key, 0))
	var last_key: Dictionary = _last_event_key_by_chunk.get(key, {}) as Dictionary
	var next_index: int = minimum_index
	if not last_key.is_empty() and source.has_method("upper_bound"):
		var consumed_sequence: int = int(last_key.get("sequence", 0))
		var after_last: int = int(source.call(
			"upper_bound",
			str(_chunk_archive_key_by_chunk.get(key, "")),
			float(last_key.get("time", 0.0)),
			consumed_sequence))
		next_index = maxi(minimum_index, after_last)
	_archive_cursor_by_chunk[key] = next_index
	_event_cursor_by_chunk[key] = 0
	_archive_generation_by_chunk[key] = generation
	_applied_event_sequences[key] = {}


func _apply_events_up_to(key: String, data: Object, time: float, include_equal: bool) -> void:
	_sync_archive_generation(key)
	var events: Array = _events_by_chunk[key]
	var pending_cursor: int = int(_event_cursor_by_chunk.get(key, 0))
	var archive_source: Object = _archive_source_by_chunk.get(key, null) as Object
	var archive_cursor: int = int(_archive_cursor_by_chunk.get(key, 0))
	# Generation changes were synchronized above. Check the pending
	# cursor every time, including for live additions at the same timestamp.
	if pending_cursor == events.size() and archive_source == null:
		return
	var archive_key: String = str(data.get("_plant_history_archive_key"))
	while true:
		var pending_event: Dictionary = {}
		if pending_cursor < events.size():
			pending_event = events[pending_cursor] as Dictionary
		var archived_event: Dictionary = {}
		if archive_source != null and archive_source.has_method("event_at") \
				and archive_cursor < int(archive_source.call("event_count", archive_key)):
			archived_event = archive_source.call("event_at", archive_key, archive_cursor,
				float(data.get("plant_history_checkpoint_time"))) as Dictionary
		var use_archive: bool = not archived_event.is_empty() and (
			pending_event.is_empty() or _event_before(archived_event, pending_event))
		var event: Dictionary = archived_event if use_archive else pending_event
		if event.is_empty():
			break
		var event_time: float = float(event.get("time", 0.0))
		if event_time > time + 0.0001:
			break
		if not include_equal and event_time >= time - 0.0001:
			# Events at this exact spread boundary belong after the spread.
			break
		if not bool(_include_applied_events_by_chunk.get(key, true)) \
				and bool(event.get("projection_applied", true)):
			if use_archive:
				archive_cursor += 1
			else:
				pending_cursor += 1
			_last_event_key_by_chunk[key] = {
				"time": event_time, "sequence": int(event.get("sequence", 0))}
			continue
		if not _apply_one_event(data, event):
			break
		var applied: Dictionary = _applied_event_sequences.get(key, {}) as Dictionary
		applied.erase(int(event.get("sequence", -1)))
		if use_archive:
			archive_cursor += 1
		else:
			pending_cursor += 1
		_last_event_key_by_chunk[key] = {
			"time": event_time, "sequence": int(event.get("sequence", 0))}
	_event_cursor_by_chunk[key] = pending_cursor
	_archive_cursor_by_chunk[key] = archive_cursor


func _baseline_cell_at(world_tile: Vector2i) -> Dictionary:
	if not _baseline_cache.has(world_tile):
		# An external seed source needs one plant, not a generated chunk
		# with ores, trees and 1023 unrelated cells. Match the Float32
		# storage boundary in ChunkData before testing maturity.
		if _border_fields == null:
			_border_fields = ChunkGeneratorScript.BorderNoise.new(_seed)
		var cell := ChunkGeneratorScript.plant_at_world(world_tile, _seed, _generate_corruption, _border_fields)
		cell.biomass = PackedFloat32Array([cell.biomass])[0]
		# Keep long-lived views bounded even if their donors keep changing.
		if _baseline_cache.size() >= CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
			_baseline_cache.clear()
		_baseline_cache[world_tile] = cell
	return _baseline_cache[world_tile].duplicate()


static func project_cell(chunk: ChunkDataScript, idx: int, at_time: float) -> Dictionary:
	var species: int = int(chunk.plant_type[idx])
	var corrupted: bool = int(chunk.corruption[idx]) != 0
	if species == TypesScript.NONE or corrupted:
		return {"species": TypesScript.NONE, "biomass": 0.0, "corrupted": corrupted}
	var biomass: float = float(chunk.plant_biomass[idx])
	if (int(chunk.plant_flags[idx]) & TypesScript.FLAG_ROOTS) != 0:
		var elapsed: float = at_time - float(chunk.plant_updated[idx])
		if elapsed > 0.0:
			var definition := TypesScript.config(species)
			var maximum := float(definition.get("max_biomass", 0.0))
			if biomass < maximum:
				biomass = minf(maximum, biomass + float(definition.get("regrow_rate", 0.0)) * elapsed)
	return {"species": species, "biomass": biomass, "corrupted": false}


func _empty_cell() -> Dictionary:
	return {"species": TypesScript.NONE, "biomass": 0.0, "corrupted": false}


# A replay checkpoint belongs to a complete neighbourhood. Individual live
# chunks can have different clocks and cannot be substituted for these shadows.
func _checkpoint_identity() -> String:
	var inputs := [_seed, _generate_corruption, TypesScript.table()]
	if _world_bounds != null:
		inputs.append([_world_bounds._first, _world_bounds._stop])
	var keys := _chunks.keys()
	keys.sort()
	for key in keys:
		var origin: Object = _event_source_by_chunk[key]
		inputs.append([key, origin.tiles, origin.plant_type, origin.plant_biomass,
			origin.plant_updated, origin.plant_flags, origin.corruption])
	return Checkpoints.digest(var_to_bytes(inputs))


func export_checkpoint(manifest: Dictionary) -> Array:
	if _advancing or _clock < 16 * PlantEcologyScript.SPREAD_INTERVAL or _chunks.is_empty():
		return []
	var rows := {}
	for key in _chunks:
		# A fauna read can settle a bite past the last spread boundary. Never
		# publish that future state under the earlier boundary's clock.
		if not _event_source_by_chunk.has(key) or _latest_applied_event_time[key] > _clock + 0.0001:
			return []
		_sync_archive_generation(key)
		var total := int(manifest.get(key, {}).get("count", 0))
		var events: Array = _events_by_chunk[key]
		var cursor := int(_event_cursor_by_chunk[key])
		var archive: Object = _archive_source_by_chunk.get(key)
		var archived: int = archive.event_count(key) if archive != null else 0
		var consumed := int(_archive_cursor_by_chunk[key])
		if total != _event_sequence_max_by_chunk[key] or total != archived + events.size():
			return []
		if cursor < events.size() and events[cursor].time <= _clock + 0.0001:
			return []
		if consumed < archived and archive.event_at(key, consumed).get("time", -1.0) <= _clock + 0.0001:
			return []
		var data: Object = _chunks[key]
		rows[key] = [total, consumed + cursor, _last_event_key_by_chunk[key],
			data.plant_type, data.plant_biomass, data.plant_updated, data.plant_flags, data.corruption]
	return [_clock, _checkpoint_identity(), rows]


func restore_checkpoint(state: Variant, target: float) -> bool:
	if _clock != 0.0:
		return false
	if not state is Array or state.size() != 3 or not state[0] is float or not state[2] is Dictionary:
		return false
	var at: float = state[0]
	var rows: Dictionary = state[2]
	if not is_finite(at) or at <= 0.0 or at > target or fmod(at, PlantEcologyScript.SPREAD_INTERVAL) != 0.0 \
			or rows.size() != _chunks.size() \
			or _event_source_by_chunk.size() != _chunks.size() or state[1] != _checkpoint_identity():
		return false
	# Check all neighbours before changing even one channel. A new event at
	# or before the boundary may change seed sources across the whole window.
	for key in _chunks:
		var row: Variant = rows.get(key)
		if not row is Array or row.size() != 8 or not row[0] is int or not row[1] is int \
				or not row[2] is Dictionary or not row[3] is PackedByteArray \
				or not row[4] is PackedFloat32Array or not row[5] is PackedFloat32Array \
				or not row[6] is PackedByteArray or not row[7] is PackedByteArray:
			return false
		for i in range(3, 8):
			if row[i].size() != CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE:
				return false
		var archive: Object = _archive_source_by_chunk.get(key)
		var archived: int = archive.event_count(key) if archive != null else 0
		var events: Array = _events_by_chunk[key]
		if archived != row[0] or row[1] < 0 or row[1] > archived \
				or (not events.is_empty() and events[0].time <= at + 0.0001):
			return false
	for key in _chunks:
		var row: Array = rows[key]
		var data: Object = _chunks[key]
		_archive_cursor_by_chunk[key] = row[1]
		_last_event_key_by_chunk[key] = row[2]
		_latest_applied_event_time[key] = row[2].get("time", -1.0)
		data.plant_type = row[3]
		data.plant_biomass = row[4]
		data.plant_updated = row[5]
		data.plant_flags = row[6]
		data.corruption = row[7]
		data.plant_next_slice = at
	_clock = at
	return true
