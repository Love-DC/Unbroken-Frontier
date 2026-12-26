class_name ChunkData
extends RefCounted

const PlantHistoryArchiveSourceScript := preload("res://scripts/world/plant_history_archive_source.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const TreeTypesScript = preload("res://scripts/world/tree_types.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")

## Vector2i is int32 on every platform. A value outside this range cannot be
## represented, so it must be rejected rather than wrapped/truncated into a
## different chunk.
const COORD_MIN: int = -2147483648
const COORD_MAX: int = 2147483647

const CELL_COUNT: int = 32 * 32

var key: String = ""
var coord: Vector2i = Vector2i.ZERO
var tiles: PackedByteArray = PackedByteArray()
## MVP-02B resource overlay. Parallel to `tiles`, one byte per cell. Terrain IDs
## are never modified by ore; these arrays are a separate channel so the terrain
## atlas and the terrain generator stay untouched.
var surface_ore_ids: PackedByteArray = PackedByteArray()
var surface_ore_remaining: PackedByteArray = PackedByteArray()
## SDD-02 Phase 1: the ONLY authoritative ground inventory. A cell may hold
## several item types and several stacks of the same type (above the 255 cap).
## All production/consumption goes through add_ground_items()/remove_ground_items().
var item_stacks: Array[Dictionary] = []:
	set(value):
		item_stacks = value
		# Canonicalization (add, drain, rollback) and load replace the array.
		_ground_by_item.clear()
		_indexed_stack_count = -1

# Derived offsets only. Counts and stack identities always come from item_stacks.
var _ground_by_item: Dictionary = {}
var _indexed_stack_count := -1
## Persisted per-chunk allocator state for `s:` runtime stack IDs. It is a pure
## counter (never a Node id or load order), so a restart cannot hand out an ID
## that was used before. Migration IDs live in the separate `m:` namespace.
var item_next_ordinal: int = 0
## Read-only legacy projection of `item_stacks` for the existing ore HUD/tests.
## Never written by gameplay and never serialized into a v4 save: for a cell
## with mixed ore types it reports the first one in canonical stack order.
var ground_ore_ids: PackedByteArray = PackedByteArray()
var ground_ore_counts: PackedByteArray = PackedByteArray()
## Issue #21 plant layer. Also an overlay: terrain IDs stay untouched, and the
## plant channels are a separate state channel from terrain, ore, ground piles
## and exploration memory (design §5).
var plant_type: PackedByteArray = PackedByteArray()
var plant_biomass: PackedFloat32Array = PackedFloat32Array()
var plant_flags: PackedByteArray = PackedByteArray()
var plant_updated: PackedFloat32Array = PackedFloat32Array()
## Ordered external plant mutations. The biomass arrays remain the live projection;
## this journal lets historical ecology replay player/animal changes at their
## original simulation times instead of reading a future live cell.
var plant_history_events: Array[Dictionary] = []:
	set(value):
		plant_history_events = value
		_history_bounds_count = -1
		_plant_history_events_by_time_dirty = true
# Derived only. The journal owns the records. A shared origin observes
# mutations from another owner, so it cannot reuse these local bounds.
var _history_bounds_count: int = 0
var _latest_applied_time: float = -1.0
var _first_pending_index: int = -1
var plant_history_next_sequence: int = 0
## Views share this time-sorted index instead of retaining per-view deep copies.
## Its entries reference the authoritative event dictionaries above.
var _plant_history_events_by_time: Array[Dictionary] = []
var _plant_history_events_by_time_dirty: bool = true
var _plant_history_events_by_time_count: int = -1
var _plant_history_events_by_time_sequence: int = -1
## A t=0 replay origin can share only this sorted array. It must not retain the
## owning live ChunkData object (and its unrelated terrain/resource arrays).
var _plant_history_events_are_shared: bool = false
## The save-slot archive owns immutable chronological pages. Live edits remain in
## the bounded pending journal above until the next successful atomic save.
var _plant_history_archive_source: Object = null
var _plant_history_archive_key: String = ""
## Time through which the saved plant arrays include the mutation journal.
var plant_history_checkpoint_time: float = -1.0
## World time of the next dispersal slice. -1 means "this chunk has never been
## simulated", which is what a freshly generated chunk starts as: the baseline
## distribution is the state at the moment the area is first simulated, and past
## dispersal slices are deliberately not replayed.
var plant_next_slice: float = -1.0
## Corruption marker (0/1). SDD-06 will own the real corruption system; the plant
## layer only reads it, because "corrupted ground has no plants" is a rule that
## has to hold from the first day the plants exist.
var corruption: PackedByteArray = PackedByteArray()
## Issue #82 wild herbivore channel. Sparse individual records that live on the
## chunk that currently owns them (the record's position is always inside this
## chunk -- the strict decoder refuses anything else, so a split ownership bug
## fails loudly instead of drifting). Like the plant layer, it is ambient world
## state: persisted through the sparse ecology record, never through `modified`.
var fauna_animals: Array[Dictionary] = []
## World time of the next fauna slice. -1 means "this chunk has never been
## simulated", which is what a freshly generated chunk starts as. A value >= 0
## with an empty array is a persisted fact -- "the ecology ran here and there
## are no animals" -- and is exactly what stops a reload from respawning a
## population that died out.
var fauna_next_update: float = -1.0
## Issue #34-A tree overlay. Four parallel channels, one entry per cell, same
## determinism/slot-isolation rules as the plant layer. `tree_id == 0` means no
## tree: a felled individual leaves no stump, no roots and no clock behind, so a
## chop can never be "refreshed" by the growth pass.
var tree_id: PackedInt64Array = PackedInt64Array()
var tree_growth: PackedByteArray = PackedByteArray()
var tree_roots: PackedByteArray = PackedByteArray()
var tree_updated: PackedFloat32Array = PackedFloat32Array()
## World time of the next UNPROCESSED tree dispersal slice. -1 means "never
## simulated": the chunk is the t=0 baseline and the first catch-up replays the
## whole history of the area. The cursor is persisted with the chunk, so a reload
## continues the replay instead of skipping every slice that ran while the chunk
## was unloaded.
var tree_next_slice: float = -1.0
var modified: bool = false
## Independent "the ecology channels differ from the deterministic baseline"
## flag. It is deliberately NOT `modified`: `modified` means "this chunk carries a
## terrain/ore edit and must be written as a full record", and using it for
## ambient growth would turn every chunk the player walks past into a save
## candidate (which is what broke slot isolation in MVP-02A). Ecology-only
## changes are persisted through a sparse record instead, so natural growth,
## seedlings and the dispersal cursor survive a reload without duplicating
## terrain.
var ecology_dirty: bool = false
## True once this chunk's ecology has been written to disk as an ecology-only
## (terrain-free) record. It keeps later saves sparse: the terrain still comes
## from the deterministic generator, so there is nothing to re-serialize.
var ecology_only_persisted: bool = false
## True once this chunk's terrain has been written as a full record. `modified`
## is cleared after a successful save, so without this bit the *next* save would
## look at a clean chunk and drop its terrain, turning a real edit into an
## ecology-only record that only regenerates the baseline (that is exactly how
## the rollback test lost its edit). A chunk that has ever been written with
## terrain keeps being written with terrain.
var terrain_persisted: bool = false

func _init(coord_: Vector2i = Vector2i.ZERO) -> void:
	coord = coord_
	key = ChunkCoordsScript.chunk_key(coord)
	tiles.resize(CELL_COUNT)
	surface_ore_ids.resize(CELL_COUNT)
	surface_ore_remaining.resize(CELL_COUNT)
	ground_ore_ids.resize(CELL_COUNT)
	ground_ore_counts.resize(CELL_COUNT)
	plant_type.resize(CELL_COUNT)
	plant_biomass.resize(CELL_COUNT)
	plant_flags.resize(CELL_COUNT)
	plant_updated.resize(CELL_COUNT)
	corruption.resize(CELL_COUNT)
	tree_id.resize(CELL_COUNT)
	tree_growth.resize(CELL_COUNT)
	tree_roots.resize(CELL_COUNT)
	tree_updated.resize(CELL_COUNT)

func hash_tiles() -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(tiles)
	return ctx.finish().hex_encode()

func get_tile(local: Vector2i) -> int:
	if local.x < 0 or local.y < 0 or local.x >= ChunkCoordsScript.CHUNK_SIZE or local.y >= ChunkCoordsScript.CHUNK_SIZE:
		return -1
	return int(tiles[local.y * ChunkCoordsScript.CHUNK_SIZE + local.x])

func set_tile(local: Vector2i, id: int) -> bool:
	if local.x < 0 or local.y < 0 or local.x >= ChunkCoordsScript.CHUNK_SIZE or local.y >= ChunkCoordsScript.CHUNK_SIZE:
		return false
	if id < 0 or id > 255:
		return false
	tiles[local.y * ChunkCoordsScript.CHUNK_SIZE + local.x] = id
	modified = true
	return true

## --- MVP-02B resource overlay ----------------------------------------------

func _cell_index(local: Vector2i) -> int:
	if local.x < 0 or local.y < 0 or local.x >= ChunkCoordsScript.CHUNK_SIZE or local.y >= ChunkCoordsScript.CHUNK_SIZE:
		return -1
	return local.y * ChunkCoordsScript.CHUNK_SIZE + local.x

func get_surface_ore_id(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return -1 if idx < 0 else int(surface_ore_ids[idx])

func get_surface_ore_remaining(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return -1 if idx < 0 else int(surface_ore_remaining[idx])

func get_ground_ore_id(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return -1 if idx < 0 else int(ground_ore_ids[idx])

func get_ground_ore_count(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return -1 if idx < 0 else int(ground_ore_counts[idx])

## --- SDD-02 Phase 1: unified ground item stacks ----------------------------
##
## One cell holds any number of stacks: several item types and several stacks
## of one type once the 255 cap is reached. IDs are derived from the chunk
## coordinate + cell + type + a persisted monotonic ordinal, so neither load
## order nor a Node instance id can change an identity across a restart.

## Runtime IDs carry a numeric ordinal. Sorting them as plain strings would put
## `...:10` before `...:2`, which would make canonical packing depend on how many
## overflow stacks happened to be allocated. Migration IDs have no runtime
## ordinal and sort before runtime IDs: they existed first in a migrated cell.
static func _runtime_ordinal(stack_id: String) -> int:
	var parts: PackedStringArray = stack_id.split(":")
	if parts.size() == 6 and parts[0] == "s" and parts[5].is_valid_int():
		return int(parts[5])
	return -1


static func _stack_sort(a: Dictionary, b: Dictionary) -> bool:
	var aid: String = str(a.get("stack_id", ""))
	var bid: String = str(b.get("stack_id", ""))
	var ao: int = _runtime_ordinal(aid)
	var bo: int = _runtime_ordinal(bid)
	if ao != bo:
		if ao < 0:
			return true
		if bo < 0:
			return false
		return ao < bo
	return aid < bid


## Re-pack each (cell, item type) group into canonical form: every stack except
## the last is exactly 255, and zero-count stacks are removed. Existing IDs are
## kept and counts move between them; no new ID is allocated and total quantity
## is preserved. This keeps every state produced by add/remove loadable by the
## strict `_decode_item_records()` without weakening that decoder.
func _canonicalize_item_stacks() -> void:
	var groups: Dictionary = {}
	for entry in item_stacks:
		if not (entry is Dictionary):
			continue
		var stack: Dictionary = entry as Dictionary
		var group_key: String = "%d|%s" % [int(stack.get("cell_index", -1)), str(stack.get("item_type_id", ""))]
		if not groups.has(group_key):
			groups[group_key] = []
		(groups[group_key] as Array).append(stack)
	for group_key in groups.keys():
		var group: Array = groups[group_key]
		var preferred: Array = []
		var emptied: Array = []
		var total: int = 0
		for entry in group:
			var count: int = int((entry as Dictionary).get("count", 0))
			total += count
			# Keep IDs that still hold items before reusing IDs that this very
			# operation emptied. Draining the primary stack therefore retires
			# the primary ID, not the overflow ID that still has the items.
			if count > 0:
				preferred.append(entry)
			else:
				emptied.append(entry)
		preferred.sort_custom(_stack_sort)
		emptied.sort_custom(_stack_sort)
		var ordered: Array = []
		ordered.append_array(preferred)
		ordered.append_array(emptied)
		var needed: int = 0
		if total > 0:
			needed = (total + ItemTypesScript.MAX_STACK_COUNT - 1) / ItemTypesScript.MAX_STACK_COUNT
		var left: int = total
		for i in ordered.size():
			var stack: Dictionary = ordered[i]
			if i < needed:
				var take: int = mini(ItemTypesScript.MAX_STACK_COUNT, left)
				stack["count"] = take
				left -= take
			else:
				stack["count"] = 0
	var rebuilt: Array[Dictionary] = []
	for entry in item_stacks:
		if not (entry is Dictionary):
			continue
		if int((entry as Dictionary).get("count", 0)) > 0:
			rebuilt.append(entry as Dictionary)
	rebuilt.sort_custom(_stack_sort)
	item_stacks = rebuilt


func _refresh_legacy_view() -> void:
	ground_ore_ids.fill(0)
	ground_ore_counts.fill(0)
	var ordered: Array[Dictionary] = item_stacks.duplicate(true)
	ordered.sort_custom(_stack_sort)
	for stack in ordered:
		var type_id: String = str(stack.get("item_type_id", ""))
		var idx: int = int(stack.get("cell_index", -1))
		if idx < 0 or idx >= CELL_COUNT or int(ground_ore_ids[idx]) != 0:
			continue
		var ore_id: int = SurfaceOreScript.ORE_NONE
		if type_id == ItemTypesScript.ID_IRON_ORE:
			ore_id = SurfaceOreScript.ORE_IRON
		elif type_id == ItemTypesScript.ID_COPPER_ORE:
			ore_id = SurfaceOreScript.ORE_COPPER
		else:
			continue
		ground_ore_ids[idx] = ore_id
		ground_ore_counts[idx] = int(stack.get("count", 0))


## Lazy per resident chunk. Keep canonical order, including overflow stacks.
## A caller may read the offsets only until the next inventory mutation.
func ground_stack_indices(item: String) -> Array:
	if _indexed_stack_count != item_stacks.size():
		_ground_by_item.clear()
		for i in item_stacks.size():
			var id := str(item_stacks[i].get("item_type_id", ""))
			if not _ground_by_item.has(id):
				_ground_by_item[id] = []
			_ground_by_item[id].append(i)
		for offsets: Array in _ground_by_item.values():
			offsets.make_read_only()
		_indexed_stack_count = item_stacks.size()
	return _ground_by_item.get(item, [])


## Defensive copy: callers cannot mutate the authoritative records.
func get_ground_items(local: Vector2i) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var idx: int = _cell_index(local)
	if idx < 0:
		return out
	for stack in item_stacks:
		if int(stack.get("cell_index", -1)) == idx:
			out.append((stack as Dictionary).duplicate(true))
	out.sort_custom(_stack_sort)
	return out


func get_ground_item_count(local: Vector2i, item_type_id: String) -> int:
	var idx: int = _cell_index(local)
	if idx < 0 or not ItemTypesScript.is_valid_id(item_type_id):
		return -1
	var total: int = 0
	for stack in item_stacks:
		if int(stack.get("cell_index", -1)) == idx and str(stack.get("item_type_id", "")) == item_type_id:
			total += int(stack.get("count", 0))
	return total


func _allocate_stack_id(cell_index: int, item_type_id: String) -> String:
	item_next_ordinal += 1
	return "s:%d:%d:%d:%s:%d" % [coord.x, coord.y, cell_index, item_type_id, item_next_ordinal]


## The only write path for ground items. Merges into a non-full stack of the
## same cell/type first, then splits the remainder into capped stacks. Returns
## the created IDs so a caller can roll back exactly what it added if another
## part of its transaction fails.
func add_ground_items(local: Vector2i, item_type_id: String, count: int) -> Dictionary:
	var idx: int = _cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "cell out of range"}
	if not ItemTypesScript.is_valid_id(item_type_id):
		return {"ok": false, "reason": "unknown item type"}
	if count < 1 or count > 1_000_000:
		return {"ok": false, "reason": "illegal item count"}
	var invalid: String = _validate_stacks()
	if invalid != "":
		return {"ok": false, "reason": "corrupt stack data: " + invalid}
	var added: Array[String] = []
	var remaining: int = count
	for stack in item_stacks:
		if remaining <= 0:
			break
		if int(stack.get("cell_index", -1)) == idx and str(stack.get("item_type_id", "")) == item_type_id:
			var space: int = ItemTypesScript.MAX_STACK_COUNT - int(stack.get("count", 0))
			if space > 0:
				var take: int = mini(space, remaining)
				stack["count"] = int(stack.get("count", 0)) + take
				remaining -= take
	while remaining > 0:
		var take: int = mini(remaining, ItemTypesScript.MAX_STACK_COUNT)
		var id: String = _allocate_stack_id(idx, item_type_id)
		item_stacks.append({
			"stack_id": id,
			"item_type_id": item_type_id,
			"count": take,
			"cell_index": idx,
		})
		added.append(id)
		remaining -= take
	_canonicalize_item_stacks()
	modified = true
	_refresh_legacy_view()
	return {
		"ok": true,
		"added": added,
		"count": count,
		"total": get_ground_item_count(local, item_type_id),
	}


## Removal is kept in ChunkData as well, so no caller reimplements stack
## arithmetic. It is not a colonist pickup: that work is explicitly out of
## scope for Phase 1. Refuses a partial removal instead of silently dropping.
func remove_ground_items(local: Vector2i, item_type_id: String, count: int) -> Dictionary:
	var idx: int = _cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "cell out of range"}
	if not ItemTypesScript.is_valid_id(item_type_id):
		return {"ok": false, "reason": "unknown item type"}
	if count < 1 or count > 1_000_000:
		return {"ok": false, "reason": "illegal item count"}
	var invalid: String = _validate_stacks()
	if invalid != "":
		return {"ok": false, "reason": "corrupt stack data: " + invalid}
	var removable: Array[int] = []
	var available: int = 0
	for i in item_stacks.size():
		var stack: Dictionary = item_stacks[i]
		if int(stack.get("cell_index", -1)) == idx and str(stack.get("item_type_id", "")) == item_type_id:
			removable.append(i)
			available += int(stack.get("count", 0))
	if available < count:
		return {"ok": false, "reason": "not enough items"}
	var remaining: int = count
	for i in removable:
		if remaining <= 0:
			break
		var stack: Dictionary = item_stacks[i]
		var take: int = mini(int(stack.get("count", 0)), remaining)
		stack["count"] = int(stack.get("count", 0)) - take
		remaining -= take
	# Do not leave a partially drained overflow stack (e.g. 254+5). Re-pack the
	# group into 255+4 while keeping both original stack IDs; this is the state
	# the strict loader expects and later adds still fill the last stack first.
	_canonicalize_item_stacks()
	modified = true
	_refresh_legacy_view()
	return {"ok": true, "removed": count, "remaining": get_ground_item_count(local, item_type_id)}


## Exact, round-trippable copy of one (cell, item type) group plus the allocator
## counter, for a caller that writes to the ground first and may have to put the
## group back if its own half of the transaction fails.
##
## Re-adding the same *count* through add_ground_items() would keep the total
## right but would hand out a fresh ordinal and could merge into a different
## stack, which is a rewrite, not a rollback. A capture restores the original
## stack ids, the original counts and the original next ordinal -- that is what
## "the failed transfer left the world exactly as it was" has to mean, and what a
## test can actually assert.
func capture_item_group(local: Vector2i, item_type_id: String) -> Dictionary:
	var idx: int = _cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "cell out of range"}
	if not ItemTypesScript.is_valid_id(item_type_id):
		return {"ok": false, "reason": "unknown item type"}
	var captured: Array = []
	for stack in item_stacks:
		if int((stack as Dictionary).get("cell_index", -1)) == idx \
				and str((stack as Dictionary).get("item_type_id", "")) == item_type_id:
			captured.append((stack as Dictionary).duplicate(true))
	return {"ok": true, "stacks": captured, "next_ordinal": item_next_ordinal}


## Identity rule for one captured stack id. `s:` ids are derived from this
## chunk's coordinate, the cell, the item type and a persisted ordinal; `m:` ids
## are rebuilt from the legacy ore channel, so they must resolve back to this
## very cell. Returns "" when the id is legal for (chunk, cell, type).
func _capture_id_error(sid: String, cell_index: int, item_type_id: String) -> String:
	var parts: PackedStringArray = sid.split(":")
	if parts.size() < 2:
		return "illegal stack id"
	if parts[0] == "s":
		if parts.size() != 6:
			return "malformed runtime stack id"
		for field in [1, 2, 3, 5]:
			if not parts[field].is_valid_int():
				return "malformed runtime stack id"
		if int(parts[1]) != coord.x or int(parts[2]) != coord.y:
			return "stack id names another chunk"
		if int(parts[3]) != cell_index:
			return "stack id names another cell"
		if parts[4] != item_type_id:
			return "stack id names another item type"
		if int(parts[5]) < 1:
			return "runtime stack ordinal is not positive"
		return ""
	if parts[0] == "m":
		if parts.size() != 5 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
			return "malformed migration stack id"
		if parts[4] != "0":
			return "malformed migration stack id"
		if parts[3] != item_type_id:
			return "stack id names another item type"
		var world: Vector2i = Vector2i(int(parts[1]), int(parts[2]))
		if ChunkCoordsScript.world_to_chunk(world) != coord:
			return "stack id names another chunk"
		var size: int = ChunkCoordsScript.CHUNK_SIZE
		var expected: Vector2i = Vector2i(cell_index % size, cell_index / size)
		if ChunkCoordsScript.world_to_local_tile(world) != expected:
			return "stack id names another cell"
		return ""
	return "unknown stack_id namespace"


## Put a group captured by capture_item_group() back exactly as it was.
##
## This API exists to undo one half of a transfer transaction, so a snapshot it
## cannot fully trust must leave the chunk byte-identical -- never partially
## applied. Before touching item_stacks it re-checks every invariant the strict
## loader and the runtime write paths enforce: the exact field set, an integer
## count in 1..MAX_STACK_COUNT, a stack_id whose namespace and embedded
## chunk/cell/type identity match this group, uniqueness inside the capture and
## against every other group of the chunk, a canonical 255-split inside the
## group, and an allocator ordinal that is ahead of both the ids it restores and
## every ordinal the chunk still holds.
func restore_item_group(local: Vector2i, item_type_id: String, capture: Dictionary) -> Dictionary:
	var idx: int = _cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "cell out of range"}
	if not ItemTypesScript.is_valid_id(item_type_id):
		return {"ok": false, "reason": "unknown item type"}
	var records: Variant = capture.get("stacks", null)
	var next_ordinal: Variant = _integral(capture.get("next_ordinal", null))
	if not (records is Array):
		return {"ok": false, "reason": "malformed capture: no stack list"}
	if next_ordinal == null or int(next_ordinal) < 0 or int(next_ordinal) > 1_000_000_000:
		return {"ok": false, "reason": "malformed capture: illegal ordinal"}
	# IDs that survive the restore, and the highest ordinal the chunk keeps.
	# A capture may not reuse an id and may not rewind the allocator behind them.
	var used: Dictionary = {}
	var chunk_highest: int = 0
	for stack in item_stacks:
		if int((stack as Dictionary).get("cell_index", -1)) == idx \
				and str((stack as Dictionary).get("item_type_id", "")) == item_type_id:
			continue
		var other_id: String = str((stack as Dictionary).get("stack_id", ""))
		used[other_id] = true
		chunk_highest = maxi(chunk_highest, _runtime_ordinal(other_id))
	var rebuilt: Array[Dictionary] = []
	var counts: Array[int] = []
	var highest: int = 0
	for entry in (records as Array):
		if not (entry is Dictionary):
			return {"ok": false, "reason": "malformed capture: stack is not an object"}
		var rec: Dictionary = entry as Dictionary
		if rec.size() != 4 or not rec.has("stack_id") or not rec.has("item_type_id") \
				or not rec.has("count") or not rec.has("cell_index"):
			return {"ok": false, "reason": "malformed capture: illegal fields"}
		if not (rec.get("stack_id", null) is String):
			return {"ok": false, "reason": "malformed capture: illegal stack id"}
		var sid: String = str(rec.get("stack_id", ""))
		var cell: Variant = _integral(rec.get("cell_index", null))
		var count: Variant = _integral(rec.get("count", null))
		if sid == "" or cell == null or int(cell) != idx \
				or str(rec.get("item_type_id", "")) != item_type_id:
			return {"ok": false, "reason": "capture belongs to another cell or type"}
		if count == null or not ItemTypesScript.is_valid_count(int(count)):
			return {"ok": false, "reason": "malformed capture: illegal count"}
		var id_error: String = _capture_id_error(sid, idx, item_type_id)
		if id_error != "":
			return {"ok": false, "reason": "malformed capture: " + id_error}
		if used.has(sid):
			return {"ok": false, "reason": "capture id collides with another group"}
		used[sid] = true
		counts.append(int(count))
		highest = maxi(highest, _runtime_ordinal(sid))
		rebuilt.append({
			"stack_id": sid,
			"item_type_id": item_type_id,
			"count": int(count),
			"cell_index": idx,
		})
	# The restored records go straight into item_stacks, so they must already be
	# canonical: full stacks first, remainder last. Otherwise the rollback would
	# write a state the strict loader refuses to read back.
	counts.sort()
	counts.reverse()
	for i in range(counts.size() - 1):
		if int(counts[i]) != ItemTypesScript.MAX_STACK_COUNT:
			return {"ok": false, "reason": "capture is not a canonical stack split"}
	if int(next_ordinal) < highest:
		return {"ok": false, "reason": "capture ordinal is behind its own stack ids"}
	if int(next_ordinal) < chunk_highest:
		return {"ok": false, "reason": "capture ordinal would rewind the allocator"}
	var kept: Array[Dictionary] = []
	for stack in item_stacks:
		if int((stack as Dictionary).get("cell_index", -1)) == idx \
				and str((stack as Dictionary).get("item_type_id", "")) == item_type_id:
			continue
		kept.append(stack)
	kept.append_array(rebuilt)
	item_stacks = kept
	_canonicalize_item_stacks()
	item_next_ordinal = int(next_ordinal)
	modified = true
	_refresh_legacy_view()
	return {"ok": true, "count": get_ground_item_count(local, item_type_id)}


## Canonical, sorted output. Old `ground_ore_*_b64` channels are never written.
func _serialize_item_stacks() -> Array:
	var ordered: Array[Dictionary] = item_stacks.duplicate(true)
	ordered.sort_custom(_stack_sort)
	var out: Array = []
	for stack in ordered:
		out.append((stack as Dictionary).duplicate(true))
	return out


## Runtime writes refuse a corrupted stack array instead of trying to merge
## into a half-written record. This is what makes a failed mining/harvest
## injection leave both the vein and the plant untouched.
func _validate_stacks() -> String:
	var seen: Dictionary = {}
	for stack in item_stacks:
		if not (stack is Dictionary):
			return "stack record is not an object"
		var id: Variant = (stack as Dictionary).get("stack_id", null)
		var type_id: Variant = (stack as Dictionary).get("item_type_id", null)
		var count: Variant = _integral((stack as Dictionary).get("count", null))
		var cell: Variant = _integral((stack as Dictionary).get("cell_index", null))
		if not (id is String) or str(id) == "":
			return "illegal stack_id"
		if seen.has(str(id)):
			return "duplicate stack_id"
		seen[str(id)] = true
		if not ItemTypesScript.is_valid_id(type_id):
			return "unknown item type"
		if count == null or not ItemTypesScript.is_valid_count(int(count)):
			return "illegal item count"
		if cell == null or int(cell) < 0 or int(cell) >= CELL_COUNT:
			return "cell_index out of range"
	return ""


static func _migration_stack_id(world_x: int, world_y: int, item_type_id: String) -> String:
	return "m:%d:%d:%s:0" % [world_x, world_y, item_type_id]


## Strict decode into temporaries: a rejected record leaves this instance
## untouched. Canonical stacks are enforced (same cell/type merges up to 255,
## only overflow may create a second stack), and migration IDs are rebuilt from
## the old channel so no load order can influence them.
func _decode_item_records(record: Dictionary) -> Dictionary:
	if not record.has("item_stacks"):
		return {"ok": true, "stacks": [], "next_ordinal": 0, "migrated": false}
	if record.has("item_schema_version"):
		var schema_v: Variant = _integral(record.get("item_schema_version", null))
		if schema_v == null or int(schema_v) != ItemTypesScript.SCHEMA_VERSION:
			return {"ok": false, "error": "unsupported item schema version"}
	var raw: Variant = record.get("item_stacks", null)
	if not (raw is Array):
		return {"ok": false, "error": "item_stacks is not an array"}
	var next_ordinal: Variant = _integral(record.get("item_next_ordinal", 0))
	if next_ordinal == null or int(next_ordinal) < 0 or int(next_ordinal) > 1_000_000_000:
		return {"ok": false, "error": "item_next_ordinal out of range"}
	var decoded: Array[Dictionary] = []
	var seen_ids: Dictionary = {}
	var groups: Dictionary = {}
	var max_runtime_ordinal: int = 0
	for entry in (raw as Array):
		if not (entry is Dictionary):
			return {"ok": false, "error": "item stack is not an object"}
		var stack: Dictionary = entry as Dictionary
		if stack.size() != 4 or not (stack.has("stack_id") and stack.has("item_type_id") and stack.has("count") and stack.has("cell_index")):
			return {"ok": false, "error": "item stack has illegal fields"}
		var id: Variant = stack.get("stack_id", null)
		var type_id: Variant = stack.get("item_type_id", null)
		var count: Variant = _integral(stack.get("count", null))
		var cell: Variant = _integral(stack.get("cell_index", null))
		if not (id is String) or str(id) == "":
			return {"ok": false, "error": "illegal stack_id"}
		if not ItemTypesScript.is_valid_id(type_id):
			return {"ok": false, "error": "unknown item type"}
		if count == null or not ItemTypesScript.is_valid_count(int(count)):
			return {"ok": false, "error": "illegal item count"}
		if cell == null or int(cell) < 0 or int(cell) >= CELL_COUNT:
			return {"ok": false, "error": "cell_index out of range"}
		if seen_ids.has(str(id)):
			return {"ok": false, "error": "duplicate stack_id"}
		seen_ids[str(id)] = true
		var parts: PackedStringArray = str(id).split(":")
		if parts.size() < 2 or (parts[0] != "s" and parts[0] != "m"):
			return {"ok": false, "error": "unknown stack_id namespace"}
		if parts[0] == "s":
			if parts.size() != 6:
				return {"ok": false, "error": "malformed runtime stack_id"}
			if not parts[5].is_valid_int():
				return {"ok": false, "error": "malformed runtime stack ordinal"}
			var ordinal: int = int(parts[5])
			if ordinal < 1 or ordinal > int(next_ordinal):
				return {"ok": false, "error": "runtime stack_id exceeds allocator state"}
			max_runtime_ordinal = maxi(max_runtime_ordinal, ordinal)
		elif parts.size() != 5:
			return {"ok": false, "error": "malformed migration stack_id"}
		var group_key: String = "%d|%s" % [int(cell), str(type_id)]
		if not groups.has(group_key):
			groups[group_key] = []
		(groups[group_key] as Array).append(int(count))
		decoded.append({
			"stack_id": str(id),
			"item_type_id": str(type_id),
			"count": int(count),
			"cell_index": int(cell),
		})
	for group_key in groups.keys():
		var counts: Array = groups[group_key]
		counts.sort()
		counts.reverse()
		# Canonical form: every stack except the last is completely full, so a
		# later add always merges before allocating a new ID.
		for i in range(counts.size() - 1):
			if int(counts[i]) != ItemTypesScript.MAX_STACK_COUNT:
				return {"ok": false, "error": "non-canonical stack split"}
	return {
		"ok": true,
		"stacks": decoded,
		"next_ordinal": maxi(int(next_ordinal), max_runtime_ordinal),
		"migrated": false,
	}


func has_any_resources() -> bool:
	if surface_ore_ids.size() != CELL_COUNT:
		return false
	for i in CELL_COUNT:
		if int(surface_ore_ids[i]) != 0:
			return true
	return not item_stacks.is_empty()

## Direct resource write used by generation/migration and tests. Gameplay goes
## through mine_one_unit() so the depletion and pile invariants stay in one
## place. Returns false (and changes nothing) for an illegal combination.
func set_surface_ore(local: Vector2i, ore_id: int, remaining: int) -> bool:
	var idx: int = _cell_index(local)
	if idx < 0:
		return false
	if SurfaceOreScript.validate_vein(ore_id, remaining) != "":
		return false
	surface_ore_ids[idx] = ore_id
	surface_ore_remaining[idx] = remaining
	modified = true
	return true

## One completed work cycle: remove exactly 1 unit from the vein and add it to
## the ground stack of the same cell. When the last unit is taken the vein is
## cleared (id 0) but the stack keeps its own identity and count -- it must not
## be derived from the vein, which no longer exists.
##
## Atomicity: the item write is attempted first and returns the exact stack IDs
## it created. Only if that succeeds is the vein decremented. A rejected item
## write therefore cannot leave a unit removed with no ground output, and no
## caller has to split this into two commits.
func mine_one_unit(local: Vector2i) -> Dictionary:
	var idx: int = _cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "cell out of range"}
	var ore_id: int = int(surface_ore_ids[idx])
	var remaining: int = int(surface_ore_remaining[idx])
	if ore_id == SurfaceOreScript.ORE_NONE or remaining <= 0:
		return {"ok": false, "reason": "no surface ore"}
	var item_type_id: String = ItemTypesScript.ore_item_id(ore_id)
	if item_type_id == "":
		return {"ok": false, "reason": "unregistered ore id"}
	var added: Dictionary = add_ground_items(local, item_type_id, 1)
	if not bool(added.get("ok", false)):
		return {"ok": false, "reason": "item output rejected: %s" % str(added.get("reason", ""))}
	var new_remaining: int = remaining - 1
	surface_ore_ids[idx] = ore_id if new_remaining > 0 else SurfaceOreScript.ORE_NONE
	surface_ore_remaining[idx] = new_remaining
	modified = true
	return {
		"ok": true,
		"ore_id": ore_id,
		"remaining": new_remaining,
		# Legacy read-only projection for the existing HUD/tests.
		"ground_id": ore_id,
		"ground_count": int(added.get("total", 0)),
		"item_type_id": item_type_id,
		"stack_ids": added.get("added", []),
		"depleted": new_remaining == 0,
	}

func serialize() -> Dictionary:
	return {
		"key": key,
		"coord": [coord.x, coord.y],
		"tiles_b64": Marshalls.raw_to_base64(tiles),
		"surface_ore_ids_b64": Marshalls.raw_to_base64(surface_ore_ids),
		"surface_ore_remaining_b64": Marshalls.raw_to_base64(surface_ore_remaining),
		"item_schema_version": ItemTypesScript.SCHEMA_VERSION,
		"item_stacks": _serialize_item_stacks(),
		"item_next_ordinal": item_next_ordinal,
		"ecology": serialize_ecology(),
		"modified": modified,
	}


## Test fixture writer for a genuine version 1 chunk: terrain only, no surface
## resource channels, no ground ore channels, no ecology payload and no item
## stacks. WorldSave never writes this shape; it is used only to prove that a
## real v1 file (which predates all four resource channels) still migrates.
func serialize_v1_compat() -> Dictionary:
	return {
		"key": key,
		"coord": [coord.x, coord.y],
		"tiles_b64": Marshalls.raw_to_base64(tiles),
		"modified": modified,
	}


## Compatibility fixture writer for v2/v3 chunk shape (old ground ore pair,
## no item stacks). A v1 record with these additive channels is a deliberate
## compatibility fixture, not the historical v1 format; see serialize_v1_compat().
##
## A v2/v3 record predates Issue #34, so it also carries no tree channel: the
## root marker of such a file cannot name trees, and the loader refuses half a
## tree record. Emitting the current tree channel here would make the "old"
## fixture a file the old build could never have written.
func serialize_v3_compat() -> Dictionary:
	var record: Dictionary = serialize()
	record.erase("item_stacks")
	record.erase("item_schema_version")
	record.erase("item_next_ordinal")
	record["ground_ore_ids_b64"] = Marshalls.raw_to_base64(ground_ore_ids)
	record["ground_ore_counts_b64"] = Marshalls.raw_to_base64(ground_ore_counts)
	return FaunaEcologyScript.strip_fauna_channel(TreeEcologyScript.strip_tree_channel(record))


## Sparse record for a chunk that has no terrain edit: only the ecology payload
## is written, the terrain is rebuilt from the deterministic generator on load.
## This is what makes ambient ecology persistable without copying 4 KB of tiles
## for every chunk the player has ever looked at.
func serialize_ecology_only() -> Dictionary:
	return {
		"key": key,
		"coord": [coord.x, coord.y],
		"ecology_only": true,
		"ecology": serialize_ecology(),
		"modified": false,
	}


## The record the save writer should store for this chunk. A terrain/ore edit
## always needs the full record -- also after it was written once, because a
## clean-but-edited chunk must never be downgraded to a terrain-free record.
## Only a chunk that has never carried terrain can be written sparsely.
func serialize_for_save() -> Dictionary:
	# A chunk carrying ground items is never downgraded to an ecology-only
	# record: there is nowhere in that sparse shape for a stack to live.
	if not modified and item_stacks.is_empty() and not terrain_persisted and (ecology_dirty or ecology_only_persisted):
		return serialize_ecology_only()
	return serialize()


## Called by the save writer after the record was written and verified. Keeps the
## "this chunk is already persisted sparsely" bit so the next save does not turn
## it into a full terrain record, and clears both dirty flags.
func mark_persisted() -> void:
	if modified:
		terrain_persisted = true
		ecology_only_persisted = false
	elif ecology_dirty:
		ecology_only_persisted = true
	modified = false
	ecology_dirty = false

## --- Issue #21 plant overlay ----------------------------------------------

func has_plant(local: Vector2i) -> bool:
	var idx: int = _cell_index(local)
	return idx >= 0 and int(plant_type[idx]) != PlantTypesScript.NONE


func get_plant_type(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return PlantTypesScript.NONE if idx < 0 else int(plant_type[idx])


func get_plant_biomass(local: Vector2i) -> float:
	var idx: int = _cell_index(local)
	return 0.0 if idx < 0 else float(plant_biomass[idx])


func get_plant_roots(local: Vector2i) -> bool:
	var idx: int = _cell_index(local)
	if idx < 0:
		return false
	return (int(plant_flags[idx]) & PlantTypesScript.FLAG_ROOTS) != 0


func get_plant_updated(local: Vector2i) -> float:
	var idx: int = _cell_index(local)
	return 0.0 if idx < 0 else float(plant_updated[idx])


func is_plant_mature(local: Vector2i) -> bool:
	var idx: int = _cell_index(local)
	if idx < 0:
		return false
	return PlantEcologyScript.is_mature(self, idx)


func is_corrupted(local: Vector2i) -> bool:
	var idx: int = _cell_index(local)
	return idx >= 0 and int(corruption[idx]) != 0


## --- Issue #34-A tree overlay ----------------------------------------------

func has_tree(local: Vector2i) -> bool:
	var idx: int = _cell_index(local)
	return idx >= 0 and int(tree_id[idx]) != TreeTypesScript.TREE_NONE


func get_tree_id(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return TreeTypesScript.TREE_NONE if idx < 0 else int(tree_id[idx])


func get_tree_growth(local: Vector2i) -> int:
	var idx: int = _cell_index(local)
	return 0 if idx < 0 else int(tree_growth[idx])


func get_tree_roots(local: Vector2i) -> bool:
	var idx: int = _cell_index(local)
	return idx >= 0 and (int(tree_roots[idx]) & TreeTypesScript.FLAG_ROOTS) != 0


func get_tree_updated(local: Vector2i) -> float:
	var idx: int = _cell_index(local)
	return 0.0 if idx < 0 else float(tree_updated[idx])


func tree_stable_key(local: Vector2i) -> String:
	var origin: Vector2i = ChunkCoordsScript.chunk_to_world_origin(coord)
	return TreeTypesScript.stable_key(origin.x + local.x, origin.y + local.y)


## Clear every ecology channel. Used when a version 1 record is migrated: the
## baseline is rebuilt from the generator afterwards, so the chunk is never left
## with a half-populated plant layer.
func reset_ecology() -> void:
	plant_type.fill(0)
	plant_biomass.fill(0.0)
	plant_flags.fill(0)
	plant_updated.fill(0.0)
	corruption.fill(0)
	if _plant_history_events_are_shared:
		plant_history_events = []
		_plant_history_events_by_time = []
	else:
		plant_history_events.clear()
		_plant_history_events_by_time.clear()
	_reset_history_bounds()
	_plant_history_events_are_shared = false
	_plant_history_archive_source = null
	_plant_history_archive_key = ""
	plant_history_next_sequence = 0
	_plant_history_events_by_time_dirty = true
	_plant_history_events_by_time_count = -1
	_plant_history_events_by_time_sequence = -1
	tree_id.fill(0)
	tree_growth.fill(0)
	tree_roots.fill(0)
	tree_updated.fill(0.0)
	tree_next_slice = -1.0
	plant_next_slice = -1.0
	reset_fauna()
	ecology_dirty = false


## --- Issue #82 wild herbivore channel ---------------------------------------

## Clear the fauna channel only. Used when a pre-fauna record is migrated: it
## must end up with "never simulated here" rather than inheriting whatever this
## instance happened to carry, and WorldSave then builds the deterministic
## baseline exactly once.
func reset_fauna() -> void:
	fauna_animals.clear()
	fauna_next_update = -1.0


## Mutate the fauna record through the property, never through a local copy: a
## `var animals: Array = data.get("fauna_animals")` conversion would append to a
## detached array and silently lose the individual.
func fauna_append(animal: Dictionary) -> void:
	fauna_animals.append(animal)


func fauna_clear() -> void:
	fauna_animals.clear()


func fauna_set(animals: Array[Dictionary]) -> void:
	fauna_animals = animals


func fauna_has_id(id: String) -> bool:
	for animal in fauna_animals:
		if str(animal.get("id", "")) == id:
			return true
	return false


func fauna_count() -> int:
	return fauna_animals.size()


## Return one stable, shared array sorted by the history view's (time, sequence)
## comparator. Rebuild in place so every existing view observes an appended
## late event without allocating another journal-sized array.
func plant_history_events_in_time_order() -> Array[Dictionary]:
	if _plant_history_events_are_shared:
		return plant_history_events
	if not _plant_history_events_by_time_dirty \
			and _plant_history_events_by_time_count == plant_history_events.size() \
			and _plant_history_events_by_time.size() == plant_history_events.size() \
			and _plant_history_events_by_time_sequence == plant_history_next_sequence:
		return _plant_history_events_by_time
	_plant_history_events_by_time.clear()
	for event in plant_history_events:
		_plant_history_events_by_time.append(event)
	_plant_history_events_by_time.sort_custom(PlantHistoryArchiveSourceScript.event_before)
	_plant_history_events_by_time_dirty = false
	_plant_history_events_by_time_count = plant_history_events.size()
	_plant_history_events_by_time_sequence = plant_history_next_sequence
	return _plant_history_events_by_time


## Share the owner's stable sorted Array by reference, without holding the owner
## ChunkData object alive. The owner refreshes this Array in place before it
## publishes notifications to history views.
func set_plant_history_archive_source(source: Object, chunk_key: String) -> void:
	_plant_history_archive_source = source
	_plant_history_archive_key = chunk_key


## A history origin shares only the pending sorted array and the slot-level page
## source. It never keeps a reference to the live owner ChunkData.
func set_plant_history_event_source(source: Object) -> void:
	_plant_history_events_are_shared = false
	if source == null or source == self or not source.has_method("plant_history_events_in_time_order"):
		return
	var shared_v: Variant = source.call("plant_history_events_in_time_order")
	if not (shared_v is Array):
		return
	plant_history_events = shared_v as Array[Dictionary]
	_plant_history_events_by_time = plant_history_events
	_plant_history_events_are_shared = true
	plant_history_next_sequence = int(source.get("plant_history_next_sequence"))
	plant_history_checkpoint_time = float(source.get("plant_history_checkpoint_time"))
	_plant_history_archive_source = source.get("_plant_history_archive_source") as Object
	_plant_history_archive_key = str(source.get("_plant_history_archive_key"))
	_plant_history_events_by_time_dirty = false
	_plant_history_events_by_time_count = plant_history_events.size()
	_plant_history_events_by_time_sequence = plant_history_next_sequence


## Called only after the new manifest and world.json have both committed. Views
## sharing the pending sorted Array observe it being emptied; their archive
## cursors remap through the source generation on the next replay step.
func commit_plant_history_archive(source: Object, chunk_key: String) -> void:
	_plant_history_archive_source = source
	_plant_history_archive_key = chunk_key
	if _plant_history_events_are_shared:
		plant_history_events = []
		_plant_history_events_by_time = []
	else:
		plant_history_events.clear()
		_plant_history_events_by_time.clear()
	_reset_history_bounds()
	_plant_history_events_are_shared = false
	_plant_history_events_by_time_dirty = false
	_plant_history_events_by_time_count = 0
	_plant_history_events_by_time_sequence = plant_history_next_sequence


func _reset_history_bounds() -> void:
	_history_bounds_count = 0
	_latest_applied_time = -1.0
	_first_pending_index = -1


func _note_history_event(index: int, event: Dictionary) -> void:
	_history_bounds_count = index + 1
	if bool(event.get("projection_applied", true)):
		_latest_applied_time = maxf(_latest_applied_time, float(event["time"]))
	elif _first_pending_index < 0:
		_first_pending_index = index


func _ensure_history_bounds() -> void:
	# Fixtures can clear the array in place. Shared origins can also observe
	# a checkpoint without a length change, so never cache their answers.
	if _plant_history_events_are_shared or _history_bounds_count != plant_history_events.size():
		_rebuild_history_bounds()


func _rebuild_history_bounds() -> void:
	_reset_history_bounds()
	for i in plant_history_events.size():
		_note_history_event(i, plant_history_events[i])


func has_unapplied_plant_history_events() -> bool:
	if _plant_history_archive_source != null:
		if _plant_history_archive_source.has_method("has_unapplied_events"):
			if bool(_plant_history_archive_source.call("has_unapplied_events",
					_plant_history_archive_key, plant_history_checkpoint_time)):
				return true
	_ensure_history_bounds()
	return _first_pending_index >= 0


## True when the live plant arrays already include an event later than a
## historical fauna query. Such a projection must not answer that earlier slice.
func has_applied_plant_history_event_after(at_time: float) -> bool:
	if not is_finite(at_time) or at_time < 0.0:
		return false
	if _plant_history_archive_source != null:
		if _plant_history_archive_source.has_method("has_applied_event_after"):
			if bool(_plant_history_archive_source.call("has_applied_event_after",
					_plant_history_archive_key, at_time, plant_history_checkpoint_time)):
				return true
	_ensure_history_bounds()
	return _latest_applied_time > at_time + 0.0001


func mark_plant_history_projection_applied(up_to_time: float = INF) -> void:
	if not is_finite(up_to_time) and up_to_time != INF:
		return
	# Entries arrive in sequence order, so a late bite can follow a future
	# one. Recheck the suffix only, without assuming timestamps are sorted.
	_ensure_history_bounds()
	if _first_pending_index >= 0:
		var start := _first_pending_index
		_first_pending_index = -1
		for i in range(start, plant_history_events.size()):
			var event := plant_history_events[i]
			if float(event["time"]) <= up_to_time + 0.0001:
				event["projection_applied"] = true
			_note_history_event(i, event)
	# The default INF argument means "mark all pending events", not a world
	# checkpoint at infinity. Only finite simulation time advances this marker.
	if is_finite(up_to_time):
		plant_history_checkpoint_time = maxf(plant_history_checkpoint_time, up_to_time)
	ecology_dirty = true


## Append one temporal plant mutation. The record describes an operation, not a
## second biomass inventory: history views replay it over the deterministic
## plant baseline. `kind` is PlantEcology's event constant and amount is
## used only by grazing/harvest.
func record_plant_history_event(
		at_time: float, cell_index: int, kind: int, amount: float = 0.0,
		projection_applied: bool = true) -> Dictionary:
	if _plant_history_events_are_shared:
		return {"ok": false, "reason": "history origin is read-only"}
	if not is_finite(at_time) or at_time < 0.0:
		return {"ok": false, "reason": "invalid event time"}
	if cell_index < 0 or cell_index >= CELL_COUNT:
		return {"ok": false, "reason": "cell index out of range"}
	if not PlantEcologyScript.is_history_kind(kind):
		return {"ok": false, "reason": "unknown plant history event"}
	if kind <= 2 and (not is_finite(amount) or amount <= 0.0):
		return {"ok": false, "reason": "plant removal amount must be positive"}
	if kind > 2 and not is_equal_approx(amount, 0.0):
		return {"ok": false, "reason": "non-removal event cannot carry an amount"}
	var event_cache_current: bool = not _plant_history_events_by_time_dirty \
		and _plant_history_events_by_time_count == plant_history_events.size() \
		and _plant_history_events_by_time.size() == plant_history_events.size() \
		and _plant_history_events_by_time_sequence == plant_history_next_sequence
	plant_history_next_sequence += 1
	var event: Dictionary = {
		"time": at_time,
		"sequence": plant_history_next_sequence,
		"cell": cell_index,
		"kind": kind,
		"amount": amount,
		# False means the event is chronologically valid but has not yet been
		# folded into this chunk's future live projection.
		"projection_applied": projection_applied,
	}
	_ensure_history_bounds()
	plant_history_events.append(event)
	_note_history_event(plant_history_events.size() - 1, event)
	if event_cache_current and (_plant_history_events_by_time.is_empty() \
			or not PlantHistoryArchiveSourceScript.event_before(event,
				_plant_history_events_by_time[_plant_history_events_by_time.size() - 1])):
		# Most live mutations arrive in simulation-time order. Keep the shared
		# index hot with an O(1) append instead of sorting the entire journal.
		_plant_history_events_by_time.append(event)
		_plant_history_events_by_time_count = plant_history_events.size()
		_plant_history_events_by_time_sequence = plant_history_next_sequence
	else:
		# A fauna backlog can produce an earlier timestamp. Re-sort once on the
		# next view access so every cursor sees the same chronological order.
		_plant_history_events_by_time_dirty = true
	ecology_dirty = true
	return {"ok": true, "event": event.duplicate(true)}


## True when this chunk has already run the fauna ecology at least once. The
## distinction matters: "simulated, zero animals" is a persisted fact that must
## survive a reload, while "never simulated" is the only state allowed to grow a
## baseline population.
func fauna_simulated() -> bool:
	return fauna_next_update >= 0.0


## Sparse payload: only cells that hold a plant or corruption are written, so a
## mostly empty chunk costs almost nothing. `next_slice` is part of the payload
## on purpose -- a reloaded chunk must not replay dispersal slices that already
## ran, otherwise a cleared cell could germinate from an old attempt.
func serialize_ecology() -> Dictionary:
	var plants: Array = []
	for i in CELL_COUNT:
		var species: int = int(plant_type[i])
		if species == PlantTypesScript.NONE:
			continue
		plants.append([i, species, float(plant_biomass[i]), int(plant_flags[i]), float(plant_updated[i])])
	var corrupted: Array = []
	for i in CELL_COUNT:
		if int(corruption[i]) != 0:
			corrupted.append(i)
	return {
		"version": PlantEcologyScript.SCHEMA_VERSION,
		"plants": plants,
		"corrupted": corrupted,
		"next_slice": plant_next_slice,
		"plant_history_events": plant_history_events.duplicate(true),
		"plant_history_next_sequence": plant_history_next_sequence,
		"plant_history_checkpoint_time": plant_history_checkpoint_time,
		"tree_version": TreeTypesScript.SCHEMA_VERSION,
		"tree_cursor": tree_next_slice,
		"trees": TreeEcologyScript.serialize_trees(self),
		# Issue #82 fauna sub-channel. It rides inside the ecology payload for the
		# same reason trees do: the sparse ecology-only record and the dirty-flag
		# bookkeeping already cover it, so animals are persisted without a second
		# persistence path that could disagree with the plant one.
		"fauna": FaunaEcologyScript.serialize(self),
	}


## Strict decode of one chunk's ecology payload. Validated into temporaries
## first, so a rejected payload never leaves the instance half-written.
##
## The rules that make the save trustworthy: one plant per cell, biomass inside
## the schema limit, roots/updated time inside range, and -- most important --
## no cell that is both corrupted and vegetated. A payload that violates that
## last one is corruption, not a save to salvage.
## `legacy_trees` couples this payload to the ROOT marker, not to whatever this
## particular record happens to contain:
##   true  -> pre-tree save: none of `tree_version`, `tree_cursor`, `trees`.
##   false -> current save: `tree_version` + `trees` required, `tree_cursor`
##            required by version 2 and forbidden by version 1.
##   null  -> standalone/legacy callers auto-detect, but a half-present pair is
##            still rejected. WorldSave always passes an explicit boolean.
##
## `saved_world_time` is the file's own world time. It is the explicit migration
## input for a version 1 tree payload, which recorded trees but no dispersal
## cursor: the replay must restart at the save moment, not at t=0 (that would
## re-derive a history the player already lived through) and not at `now` (that
## would skip every slice between the save and this load).
##
## `root_tree_version` is the root marker (0 = absent). A chunk record must use
## exactly the format its root declares; a mixed file is refused instead of being
## silently reinterpreted.
func deserialize_ecology(record: Variant, legacy_trees: Variant = null,
		saved_world_time: float = -1.0, root_tree_version: int = 0,
		legacy_fauna: Variant = null, origin: Variant = null) -> bool:
	if not (record is Dictionary):
		return false
	var payload: Dictionary = record as Dictionary
	var version: Variant = _integral(payload.get("version", null))
	if version == null or int(version) != PlantEcologyScript.SCHEMA_VERSION:
		return false
	var has_tree_version: bool = payload.has("tree_version")
	var has_trees: bool = payload.has("trees")
	var has_tree_cursor: bool = payload.has("tree_cursor")
	# The tree channel is all-or-nothing, and it is coupled to the root marker.
	# Half a record (a version with no trees, or trees with no version) is
	# corruption under any root, never a legacy shape.
	if has_tree_version != has_trees:
		return false
	if legacy_trees is bool:
		if bool(legacy_trees):
			# A pre-tree root means the file predates trees: its chunks cannot
			# carry a tree channel at all. Accepting one here would let a file
			# with a stripped root marker silently resurrect a felled forest.
			if has_tree_version or has_tree_cursor:
				return false
		elif not has_tree_version:
			# A current root owes every chunk record the tree channel. Missing
			# tree data is a broken save, never an excuse to empty the forest of
			# a world that was saved with trees.
			return false
	var carries_trees: bool = has_tree_version and has_trees
	var tree_cursor: float = -1.0
	if carries_trees:
		var tree_version: Variant = _integral(payload.get("tree_version"))
		if tree_version == null:
			return false
		if int(tree_version) != TreeTypesScript.SCHEMA_VERSION \
				and int(tree_version) != TreeTypesScript.LEGACY_SCHEMA_VERSION:
			return false
		if root_tree_version > 0 and int(tree_version) != root_tree_version:
			return false
		if int(tree_version) == TreeTypesScript.SCHEMA_VERSION:
			# A cursor is mandatory in the current format. Treating a missing
			# one as "a chunk with no history" would replay the world from the
			# origin over a forest that was already simulated -- the save would
			# quietly become a different world.
			if not has_tree_cursor:
				return false
			var raw_cursor: Variant = payload.get("tree_cursor")
			if not (raw_cursor is int or raw_cursor is float):
				return false
			tree_cursor = float(raw_cursor)
			if not is_finite(tree_cursor) or tree_cursor < -1.0:
				return false
			# -1 is the documented "never simulated" sentinel. Anything else has
			# to be a real cursor, and a real cursor has exactly two properties
			# the replay loop depends on:
			#
			#   1. it sits on a slice boundary. catch_up() advances by exactly
			#      one interval, so an off-grid cursor would make the next
			#      `cursor + INTERVAL` miss the grid and shift the salt of every
			#      following slice -- the same world would replant differently.
			#   2. it is not ahead of the moment the file was written. A chunk
			#      saved at t=100 carrying cursor=400 claims to have already
			#      simulated (100, 400]; loading it would skip that history
			#      instead of replaying it, which is exactly the defect the
			#      cursor exists to prevent.
			if tree_cursor != -1.0:
				if tree_cursor < 0.0:
					return false
				if absf(TreeTypesScript.slice_boundary(tree_cursor) - tree_cursor) \
						> TreeEcologyScript.TIME_EPSILON:
					return false
				if is_finite(saved_world_time) and saved_world_time >= 0.0 \
						and tree_cursor > saved_world_time + TreeEcologyScript.TIME_EPSILON:
					return false
		else:
			# Version 1 never carried a cursor. A v1 record that has one is a
			# half-migrated file, not a legal old save.
			if has_tree_cursor:
				return false
			tree_cursor = TreeEcologyScript.legacy_cursor(payload.get("trees"), saved_world_time)
	elif has_tree_cursor:
		return false

	# Issue #82 fauna sub-channel: one key, all-or-nothing, coupled to the root
	# `fauna_version` marker exactly like trees. Stage the decoded population
	# first so a rejected block cannot leave this chunk carrying half a herd.
	var chunk_origin: Vector2i
	if origin is Vector2i:
		chunk_origin = origin as Vector2i
	else:
		chunk_origin = coord
	var has_fauna: bool = payload.has("fauna")
	if legacy_fauna is bool and bool(legacy_fauna) and has_fauna:
		# A pre-fauna root means the file predates the animal channel: its
		# records cannot carry one. Accepting it here would let a file with a
		# stripped root marker silently resurrect a population that died out.
		return false
	var staged_fauna: Variant = null
	var carries_fauna: bool = false
	if has_fauna:
		staged_fauna = FaunaEcologyScript.decode(payload.get("fauna"), chunk_origin, saved_world_time)
		if not (staged_fauna is Dictionary):
			return false
		carries_fauna = true
	elif legacy_fauna is bool and not bool(legacy_fauna):
		# A current root owes every chunk record the fauna block. A missing one
		# is a broken save, never an excuse to re-seed a world that was saved
		# with animals -- that is precisely how a wiped-out valley repopulates.
		return false

	var raw_next: Variant = payload.get("next_slice", -1.0)
	if not (raw_next is int or raw_next is float):
		return false
	var next_slice: float = float(raw_next)
	if not is_finite(next_slice) or next_slice < -1.0:
		return false
	# Older saves omit this field and retain their complete event journal.
	var raw_checkpoint: Variant = payload.get("plant_history_checkpoint_time", -1.0)
	if not (raw_checkpoint is int or raw_checkpoint is float):
		return false
	var checkpoint_time: float = float(raw_checkpoint)
	if not is_finite(checkpoint_time) or checkpoint_time < -1.0:
		return false
	if saved_world_time >= 0.0 and checkpoint_time > saved_world_time + 0.0001:
		return false

	var raw_plants: Variant = payload.get("plants", [])
	if not (raw_plants is Array):
		return false
	var raw_corrupted: Variant = payload.get("corrupted", [])
	if not (raw_corrupted is Array):
		return false
	# Optional on legacy saves written before temporal plant mutations existed.
	# If present, the journal is all-or-nothing and sequence-stable.
	var staged_plant_events: Array[Dictionary] = []
	var staged_plant_event_sequence: int = 0
	if payload.has("plant_history_events") or payload.has("plant_history_next_sequence"):
		if not (payload.get("plant_history_events", null) is Array):
			return false
		var raw_events: Array = payload.get("plant_history_events", []) as Array
		# New saves carry this journal in bounded compressed pages. Keep legacy
		# inline arrays readable without an artificial event-count ceiling; the
		# sequence/time/cell validation below remains strict.
		var raw_event_sequence: Variant = _integral(payload.get("plant_history_next_sequence", null))
		if raw_event_sequence == null or int(raw_event_sequence) < 0:
			return false
		var previous_sequence: int = 0
		for event_v in raw_events:
			if not (event_v is Dictionary):
				return false
			var event: Dictionary = event_v as Dictionary
			var raw_time: Variant = event.get("time", null)
			var raw_sequence: Variant = _integral(event.get("sequence", null))
			var raw_cell: Variant = _integral(event.get("cell", null))
			var raw_kind: Variant = _integral(event.get("kind", null))
			var raw_amount: Variant = event.get("amount", null)
			var raw_projection_applied: Variant = event.get("projection_applied", true)
			if not (raw_time is int or raw_time is float) or raw_sequence == null \
					or raw_cell == null or raw_kind == null or not (raw_amount is int or raw_amount is float) \
					or not (raw_projection_applied is bool):
				return false
			var event_time: float = float(raw_time)
			var sequence: int = int(raw_sequence)
			var cell: int = int(raw_cell)
			var kind: int = int(raw_kind)
			var amount: float = float(raw_amount)
			if not is_finite(event_time) or event_time < 0.0 or sequence <= previous_sequence \
					or sequence > int(raw_event_sequence) or cell < 0 or cell >= CELL_COUNT \
					or not PlantEcologyScript.is_history_kind(kind) or not is_finite(amount):
				return false
			if kind <= 2 and amount <= 0.0:
				return false
			if kind > 2 and not is_equal_approx(amount, 0.0):
				return false
			if is_finite(saved_world_time) and saved_world_time >= 0.0 \
					and event_time > saved_world_time + 0.0001:
				return false
			previous_sequence = sequence
			staged_plant_events.append({
				"time": event_time, "sequence": sequence, "cell": cell,
				"kind": kind, "amount": amount,
				"projection_applied": bool(raw_projection_applied),
			})
		staged_plant_event_sequence = int(raw_event_sequence)
		if previous_sequence > staged_plant_event_sequence:
			return false

	var types := PackedByteArray()
	var biomass := PackedFloat32Array()
	var flags := PackedByteArray()
	var updated := PackedFloat32Array()
	var corrupted := PackedByteArray()
	types.resize(CELL_COUNT)
	biomass.resize(CELL_COUNT)
	flags.resize(CELL_COUNT)
	updated.resize(CELL_COUNT)
	corrupted.resize(CELL_COUNT)

	var seen_corrupted: Dictionary = {}
	for item in (raw_corrupted as Array):
		var cell: Variant = _integral(item)
		if cell == null:
			return false
		var idx: int = int(cell)
		if idx < 0 or idx >= CELL_COUNT:
			return false
		if seen_corrupted.has(idx):
			return false
		seen_corrupted[idx] = true
		corrupted[idx] = 1

	var seen_plants: Dictionary = {}
	for item in (raw_plants as Array):
		if not (item is Array):
			return false
		var entry: Array = item as Array
		if entry.size() != 5:
			return false
		var idx_v: Variant = _integral(entry[0])
		var species_v: Variant = _integral(entry[1])
		var flags_v: Variant = _integral(entry[3])
		if idx_v == null or species_v == null or flags_v == null:
			return false
		var idx: int = int(idx_v)
		var species: int = int(species_v)
		var cell_flags: int = int(flags_v)
		if idx < 0 or idx >= CELL_COUNT or seen_plants.has(idx):
			return false
		if not PlantTypesScript.is_valid(species):
			return false
		if cell_flags < 0 or cell_flags > 255:
			return false
		if not (entry[2] is int or entry[2] is float):
			return false
		if not (entry[4] is int or entry[4] is float):
			return false
		var cell_biomass: float = float(entry[2])
		var cell_updated: float = float(entry[4])
		if not is_finite(cell_biomass) or cell_biomass < 0.0 or cell_biomass > PlantTypesScript.BIOMASS_LIMIT:
			return false
		if not is_finite(cell_updated) or cell_updated < 0.0:
			return false
		if seen_corrupted.has(idx):
			return false
		seen_plants[idx] = true
		types[idx] = species
		biomass[idx] = cell_biomass
		flags[idx] = cell_flags
		updated[idx] = cell_updated

	# Pass the validated corruption array, not this instance's older one, so
	# both channels are checked against the same record before anything is
	# assigned. A pre-tree record is explicitly emptied here; WorldSave then
	# rebuilds exactly the cells its own saved corruption and terrain allow.
	if carries_trees:
		if not TreeEcologyScript.deserialize_trees(self, payload.get("trees"), corrupted):
			return false
		tree_next_slice = tree_cursor
	else:
		for i in CELL_COUNT:
			TreeEcologyScript.clear_tree(self, i)
		tree_next_slice = -1.0
	plant_type = types
	plant_biomass = biomass
	plant_flags = flags
	plant_updated = updated
	corruption = corrupted
	plant_next_slice = next_slice
	var history_index_was_shared: bool = _plant_history_events_are_shared
	plant_history_events = staged_plant_events
	_rebuild_history_bounds()
	plant_history_next_sequence = staged_plant_event_sequence
	_plant_history_events_are_shared = false
	_plant_history_archive_source = null
	_plant_history_archive_key = ""
	if history_index_was_shared:
		_plant_history_events_by_time = []
	else:
		_plant_history_events_by_time.clear()
	_plant_history_events_by_time_dirty = true
	_plant_history_events_by_time_count = -1
	_plant_history_events_by_time_sequence = -1
	plant_history_checkpoint_time = checkpoint_time
	if carries_fauna:
		var staged: Dictionary = staged_fauna as Dictionary
		var rows: Array[Dictionary] = []
		for entry in (staged.get("animals", []) as Array):
			rows.append(entry as Dictionary)
		fauna_animals = rows
		fauna_next_update = float(staged.get("next_update", -1.0))
	else:
		reset_fauna()
	return true


## JSON has one number type, so every integer field comes back as a float. Accept
## an int or an exactly integral float; return null for anything else so the
## caller rejects the record instead of truncating it.
func _integral(v: Variant) -> Variant:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return v
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if is_finite(f) and f == floor(f):
			return int(f)
	return null


## Decode `coord` from a save record into a Vector2i, or null when the record
## does not describe a legal chunk coordinate. Used by the loader for the sparse
## ecology-only records, which carry no terrain bytes and therefore cannot go
## through `deserialize()`.
static func coord_from_record(record: Variant) -> Variant:
	if not (record is Dictionary):
		return null
	var coords: Variant = (record as Dictionary).get("coord", null)
	if not (coords is Array):
		return null
	var pair: Array = coords as Array
	if pair.size() != 2:
		return null
	if not (_is_coord_component(pair[0]) and _is_coord_component(pair[1])):
		return null
	return Vector2i(int(pair[0]), int(pair[1]))


## Strict decode. Every field is validated BEFORE any member is assigned, so a
## rejected record never leaves a half-populated instance behind. Callers must
## treat false as "this record is unusable", not "skip it and carry on": a
## skipped record means that chunk's edits are gone for good.
##
## `with_resources = false` is the explicit MVP-02A (version 1) path. Version 1
## records normally have no resource channels (they did not exist yet); the
## caller rebuilds them deterministically. A version 1 record that *does* carry
## all four channels is accepted and validated, because the arrays are purely
## additive; a partial set is corruption. Version 2 records MUST carry all four.
##
## `with_ecology` follows the same shape for the Issue #21 plant channel: an
## ecology-aware save must carry a decodable `ecology` object for every modified
## chunk, while a file written before the plant layer existed is rebuilt from the
## deterministic baseline by the loader. The root-level `ecology_version` marker
## is what tells the two apart; this flag only carries that decision down.
##
## Ground inventory: a record with `item_stacks` is the v4 authority and must
## NOT carry the old `ground_ore_*_b64` pair; a record with the old pair (v1-v3)
## is migrated into `m:` stacks. Carrying both is refused.
func deserialize(data: Variant, with_resources: bool = true, with_ecology: bool = true,
		legacy_trees: Variant = null, saved_world_time: float = -1.0,
		root_tree_version: int = 0, legacy_fauna: Variant = null) -> bool:
	if not (data is Dictionary):
		return false
	var record: Dictionary = data as Dictionary

	var coords: Variant = record.get("coord", null)
	if not (coords is Array):
		return false
	var pair: Array = coords as Array
	if pair.size() != 2:
		return false
	if not (_is_coord_component(pair[0]) and _is_coord_component(pair[1])):
		return false

	var payload: Variant = record.get("tiles_b64", null)
	if not (payload is String):
		return false
	var decoded: PackedByteArray = Marshalls.base64_to_raw(payload as String)
	if decoded.size() != CELL_COUNT:
		return false

	var ore_ids := PackedByteArray()
	var ore_remaining := PackedByteArray()
	var pile_ids := PackedByteArray()
	var pile_counts := PackedByteArray()
	var surface_keys: Array[String] = ["surface_ore_ids_b64", "surface_ore_remaining_b64"]
	var legacy_keys: Array[String] = ["ground_ore_ids_b64", "ground_ore_counts_b64"]
	var surface_present: int = 0
	var legacy_present: int = 0
	for channel_key in surface_keys:
		if record.has(channel_key):
			surface_present += 1
	for channel_key in legacy_keys:
		if record.has(channel_key):
			legacy_present += 1
	var has_items: bool = record.has("item_stacks")
	# A v4 record has exactly one ground authority. Both channels together, or
	# a v4 record without the surface veins, is corruption, never a merge hint.
	if has_items and (legacy_present != 0 or surface_present != surface_keys.size()):
		return false
	if not has_items and surface_present != 0 and surface_present != surface_keys.size():
		return false
	if not has_items and surface_present != surface_keys.size() and with_resources:
		return false
	if not has_items and legacy_present != 0 and legacy_present != legacy_keys.size():
		return false
	for i in surface_keys.size():
		if surface_present == surface_keys.size():
			var raw: Variant = record.get(surface_keys[i], null)
			if not (raw is String):
				return false
			var channel: PackedByteArray = Marshalls.base64_to_raw(raw as String)
			if channel.size() != CELL_COUNT:
				return false
			if i == 0:
				ore_ids = channel
			else:
				ore_remaining = channel
		else:
			ore_ids.resize(CELL_COUNT)
			ore_remaining.resize(CELL_COUNT)

	pile_ids.resize(CELL_COUNT)
	pile_counts.resize(CELL_COUNT)
	var empty_stacks: Array[Dictionary] = []
	var items: Dictionary = {"ok": true, "stacks": empty_stacks, "next_ordinal": 0}
	if has_items:
		# v4 no longer binds the vein to the ground stack, but the vein still
		# has to be a legal (id, remaining) pair on its own.
		for i in CELL_COUNT:
			if SurfaceOreScript.validate_vein(int(ore_ids[i]), int(ore_remaining[i])) != "":
				return false
		items = _decode_item_records(record)
	elif legacy_present == legacy_keys.size():
		# v1/v2/v3 ground channel: validate with the old cross-channel rule,
		# then migrate each cell into one deterministic `m:` stack. The old
		# arrays are NOT kept as a second authority after this point.
		for i in legacy_keys.size():
			var raw: Variant = record.get(legacy_keys[i], null)
			if not (raw is String):
				return false
			var channel: PackedByteArray = Marshalls.base64_to_raw(raw as String)
			if channel.size() != CELL_COUNT:
				return false
			if i == 0:
				pile_ids = channel
			else:
				pile_counts = channel
		for i in CELL_COUNT:
			if SurfaceOreScript.validate_cell(
				int(ore_ids[i]), int(ore_remaining[i]), int(pile_ids[i]), int(pile_counts[i])
			) != "":
				return false
		var migrated: Array[Dictionary] = []
		var origin_x: int = int(pair[0]) * ChunkCoordsScript.CHUNK_SIZE
		var origin_y: int = int(pair[1]) * ChunkCoordsScript.CHUNK_SIZE
		for i in CELL_COUNT:
			var pile_count: int = int(pile_counts[i])
			if pile_count <= 0:
				continue
			var type_id: String = ItemTypesScript.ore_item_id(int(pile_ids[i]))
			if type_id == "":
				return false
			migrated.append({
				"stack_id": _migration_stack_id(origin_x + i % ChunkCoordsScript.CHUNK_SIZE,
					origin_y + i / ChunkCoordsScript.CHUNK_SIZE, type_id),
				"item_type_id": type_id,
				"count": pile_count,
				"cell_index": i,
			})
		items = {"ok": true, "stacks": migrated, "next_ordinal": 0}
	elif with_resources:
		return false
	if not bool(items.get("ok", false)):
		return false

	# Issue #21 ecology channel. Present -> it must decode as a whole. Absent in
	# an ecology-aware file -> corruption. Absent in a pre-ecology file -> the
	# caller rebuilds the deterministic baseline (version 1/2/3 records written
	# before the plant layer existed).
	if record.has("ecology"):
		if not deserialize_ecology(record.get("ecology"), legacy_trees,
				saved_world_time, root_tree_version, legacy_fauna,
				Vector2i(int(pair[0]), int(pair[1]))):
			return false
	elif with_ecology:
		return false
	else:
		reset_ecology()

	coord = Vector2i(int(pair[0]), int(pair[1]))
	key = ChunkCoordsScript.chunk_key(coord)
	tiles = decoded
	surface_ore_ids = ore_ids
	surface_ore_remaining = ore_remaining
	item_stacks = items.get("stacks", [])
	item_next_ordinal = int(items.get("next_ordinal", 0))
	_refresh_legacy_view()
	modified = bool(record.get("modified", false))
	# A decoded chunk is exactly what is on disk, so nothing is pending for it.
	ecology_dirty = false
	ecology_only_persisted = false
	# The record carried terrain, so later saves must keep carrying it.
	terrain_persisted = true
	return true
## A coordinate has to be an exact int32. `int(3.5)` truncates to 3, which would
## silently relocate the record into a different chunk -- and the next save
## would write that wrong coordinate back to disk. So a float is accepted only
## when it is finite, mathematically integral and inside the int32 range;
## `1.0` stays valid because its value is exactly the integer 1.
static func _is_coord_component(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		var i: int = int(v)
		return i >= COORD_MIN and i <= COORD_MAX
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if not is_finite(f):
			return false
		if f != floor(f):
			return false
		return f >= float(COORD_MIN) and f <= float(COORD_MAX)
	return false
