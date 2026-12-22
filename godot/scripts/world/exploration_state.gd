class_name ExplorationState
extends RefCounted

## Persistent per-world-tile exploration memory.
## Persistent records are independent from the optional live visibility projection.
## Key is a world-tile coordinate string ("x,y"), so negative coordinates work.
##
## MVP-02B state version 2 added four resource-memory fields. They are refreshed
## ONLY while the tile is VISIBLE (FogController passes the live values from the
## active ChunkData). EXPLORED tiles keep the last observed values and are never
## refreshed from a hidden chunk, so a dim marker cannot leak current data.
##
## Issue #21 state version 3 adds one *plant* memory field per cell: what the
## player last saw growing there (or that the ground was corrupted). It follows
## the exact same VISIBLE-only refresh rule and lives in this channel rather than
## in the plant view, so it is persisted with the save, follows a save-slot
## switch, and survives a process restart. A version 2 payload still loads:
## its cells are kept and the plant field defaults to "nothing remembered", which
## is the honest answer -- that save never recorded plant observations.
##
## Issue #82 state version 4 adds one *fauna* memory field per cell: the last
## animal the player actually saw standing there. It is the only legal source for
## drawing an EXPLORED tile -- the live herd is never read while the chunk is
## hidden -- and it is written only on a VISIBLE tile, so a dim marker cannot
## leak the current position of a wandering animal. Versions 2 and 3 still load;
## their fauna field defaults to "nothing remembered".

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")

const UNEXPLORED: int = 0
const EXPLORED: int = 1
const VISIBLE: int = 2

## 1 = MVP-01/02A triples [x, y, terrain]; 2 = seven-field records with surface
## resources; 3 = eight-field records that add the plant snapshot; 4 = nine-field
## records that add the fauna snapshot; 5 = same record shape with unambiguous
## extended plant species codes. Codes for species 0..15 stay byte-identical.
const STATE_VERSION: int = 5
const V4_STATE_VERSION: int = 4
const V3_STATE_VERSION: int = 3
const V2_STATE_VERSION: int = 2
const LEGACY_STATE_VERSION: int = 1
## Oldest payload a current save may contain and still be migrated in memory.
const MIN_STATE_VERSION: int = 2

const TERRAIN_COUNT: int = 6

## Plant memory is one small integer per cell instead of a dictionary:
##   bits 0..3  species id (0 = no plant)
##   bit 4      mature
##   bit 5      corrupted ground
## One int keeps the persisted record narrow and makes "corrupted AND vegetated"
## a single bit test instead of a nested structure to validate.
const PLANT_SPECIES_MASK: int = 0x0F
const PLANT_MATURE_BIT: int = 0x10
const PLANT_CORRUPT_BIT: int = 0x20
const LEGACY_PLANT_CODE_MAX: int = PLANT_SPECIES_MASK | PLANT_MATURE_BIT | PLANT_CORRUPT_BIT
## v5 extended codes set bit 6 and store the live uint8 species in bits 8..15.
## Bit 7, bits 0..3, and the corruption bit are reserved in an extended code.
const PLANT_EXTENDED_BIT: int = 0x40
const PLANT_EXTENDED_SHIFT: int = 8
const PLANT_MAX_SPECIES: int = 255
const PLANT_CODE_MAX: int = (PLANT_MAX_SPECIES << PLANT_EXTENDED_SHIFT) | PLANT_EXTENDED_BIT | PLANT_MATURE_BIT

## Fauna memory follows the same "one narrow integer" rule:
##   bits 0..3  species id (0 = no animal remembered)
##   bit 4      mature individual
##   bit 5      male (meaningful only together with a species)
const FAUNA_SPECIES_MASK: int = 0x0F
const FAUNA_MATURE_BIT: int = 0x10
const FAUNA_MALE_BIT: int = 0x20
const FAUNA_CODE_MAX: int = FAUNA_SPECIES_MASK | FAUNA_MATURE_BIT | FAUNA_MALE_BIT

# key "x,y" -> {"terrain", "ore_id", "ore_remaining", "ground_id", "ground_count",
#               "plant", "fauna"}
var _cells: Dictionary = {}
# Coarse transient index of saved observations. An ordinary fog-visible tile
# always creates a record; an alternate live provider may bypass this table.
var _observed_chunks: Dictionary[Vector2i, bool] = {}
# key "x,y" -> true -- current visible set, recomputed every frame, not persisted
var _visible: Dictionary = {}
# key "x,y" -> true -- remembered cells whose last observation still holds ore.
# Derived from `_cells` on every write; never serialized separately. It exists
# so the work scheduler can enumerate remembered ore without scanning every
# explored cell, and it is memory-only on purpose: the authoritative memory is
# still the persisted cell record.
var _ore_tiles: Dictionary = {}
# Lazily built for ordinary fog. Batch observations until a consumer asks.
var _ordered_ore: Array = []
var _ore_index_ready := false
var _ore_changes: Dictionary = {}
var _visibility_provider: Object = null
const BoundsScript := preload("res://scripts/world/world_chunk_bounds.gd")
var _world_bounds: BoundsScript.Finite = null


## Policy is transient and owned by the active slot. Never crop persisted
## observations here: a malformed bounded save must be refused, not cleaned.
func set_world_bounds(bounds: BoundsScript.Finite) -> void:
	_world_bounds = bounds
	_reset_ore_index()


func _allows_observation(tile: Vector2i) -> bool:
	return _world_bounds == null or _world_bounds.contains_tile(tile)


func _bounded_projection(keys: Array) -> Array:
	if _world_bounds == null:
		return keys
	var kept: Array = []
	for k in keys:
		if not k is String:
			continue
		var tile := tile_from_key(k)
		if key(tile) == k and _allows_observation(tile):
			kept.append(k)
	return kept



## Optional rule providers are injected by world setup. Core exploration memory
## knows only this small interface and never imports or constructs a MOD.
func bind_visibility_provider(provider: Object) -> void:
	_visibility_provider = provider
	_reset_ore_index()


func _has_visibility_provider() -> bool:
	return _visibility_provider != null and is_instance_valid(_visibility_provider)


func _provider_includes(tile: Vector2i) -> bool:
	return _allows_observation(tile) and _has_visibility_provider() and _visibility_provider.has_method("includes") \
		and bool(_visibility_provider.call("includes", tile))


func can_observe(tile: Vector2i) -> bool:
	return _allows_observation(tile) and (not _has_visibility_provider() or _provider_includes(tile))


func has_observation(tile: Vector2i) -> bool:
	return _allows_observation(tile) and _cells.has(key(tile))


static func key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


static func tile_from_key(k: String) -> Vector2i:
	var parts: PackedStringArray = k.split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


static func world_pos_to_tile(pos: Vector2) -> Vector2i:
	return Vector2i(
		int(floor(pos.x / float(ChunkCoordsScript.TILE_SIZE))),
		int(floor(pos.y / float(ChunkCoordsScript.TILE_SIZE)))
	)


static func tile_center_world(tile: Vector2i) -> Vector2:
	var s: float = float(ChunkCoordsScript.TILE_SIZE)
	return Vector2(float(tile.x) * s + s * 0.5, float(tile.y) * s + s * 0.5)


func _empty_cell() -> Dictionary:
	return {
		"terrain": -1, "ore_id": 0, "ore_remaining": 0, "ground_id": 0,
		"ground_count": 0, "plant": 0, "fauna": 0,
	}


## Encode a plant observation into the single per-cell integer.
static func encode_plant(species: int, mature: bool, corrupted: bool) -> int:
	if corrupted:
		return PLANT_CORRUPT_BIT
	if species < PlantTypesScript.NONE or species > PLANT_MAX_SPECIES:
		return -1 # Unknown live value: preserve any existing observation.
	var code: int = species
	if species > PLANT_SPECIES_MASK:
		code = (species << PLANT_EXTENDED_SHIFT) | PLANT_EXTENDED_BIT
	if mature and species != PlantTypesScript.NONE:
		code |= PLANT_MATURE_BIT
	return code


## Decode a stored plant observation. Keeps the raw `code` so callers can copy it
## without re-encoding.
static func decode_plant(code: int) -> Dictionary:
	var species: int = _plant_species(code)
	return {
		"known": true,
		"code": code,
		"species": species,
		"mature": (code & PLANT_MATURE_BIT) != 0,
		"corrupted": (code & PLANT_CORRUPT_BIT) != 0,
	}


static func _plant_species(code: int) -> int:
	if (code & PLANT_EXTENDED_BIT) != 0:
		return code >> PLANT_EXTENDED_SHIFT
	return code & PLANT_SPECIES_MASK


func clear_visible() -> void:
	_visible.clear()


## Encode an animal observation into the single per-cell integer. `species == 0`
## means "no animal here", which is the only code allowed to carry no bits.
static func encode_fauna(species: int, mature: bool, male: bool) -> int:
	if species == FaunaTypesScript.NONE:
		return 0
	var code: int = species & FAUNA_SPECIES_MASK
	if mature:
		code |= FAUNA_MATURE_BIT
	if male:
		code |= FAUNA_MALE_BIT
	return code


## Decode a stored animal observation. `known=false` only appears for a tile the
## player never explored (or explored with a save that predates the fauna
## channel), so the view draws nothing instead of guessing.
static func decode_fauna(code: int) -> Dictionary:
	var species: int = code & FAUNA_SPECIES_MASK
	return {
		"known": code != 0 and species != FaunaTypesScript.NONE,
		"code": code,
		"species": species,
		"mature": (code & FAUNA_MATURE_BIT) != 0,
		"male": (code & FAUNA_MALE_BIT) != 0,
	}


## Remember a tile as explored and mark it currently visible.
## `terrain < 0` keeps any previously remembered value.
## `ore` is the live resource snapshot ({"ore_id","remaining","ground_id",
## "ground_count"}); null keeps the previous memory. FogController passes it only
## while the tile is inside the vision radius, which is exactly the "VISIBLE
## only" rule for refreshing resource memory.
## `plant_code` is the live plant observation (see encode_plant()); -1 keeps the
## previous memory, which is what happens when the chunk is not loaded and
## therefore cannot be observed at all.
## `fauna_code` is the live animal observation (see encode_fauna()); -1 keeps the
## previous memory for exactly the same reason. FogController never passes a
## live code for a tile outside the vision radius.
func mark_visible(tile: Vector2i, terrain: int, ore: Variant = null, plant_code: int = -1,
		fauna_code: int = -1) -> void:
	if not _allows_observation(tile):
		return
	var k: String = key(tile)
	_visible[k] = true
	var previous: Variant = _cells.get(k)
	var cell: Dictionary
	if previous == null:
		_observed_chunks[ChunkCoordsScript.world_to_chunk(tile)] = true
		cell = _empty_cell()
		_cells[k] = cell
	else:
		# These records belong only to this state. Getters and serialize()
		# construct their own values, so a repeated observation can update in place.
		cell = previous as Dictionary
	if terrain >= 0:
		cell["terrain"] = terrain
	if plant_code >= 0 and plant_code <= PLANT_CODE_MAX:
		cell["plant"] = plant_code
	if fauna_code >= 0:
		cell["fauna"] = fauna_code & FAUNA_CODE_MAX
	if ore is Dictionary and not (ore as Dictionary).is_empty():
		var info: Dictionary = ore as Dictionary
		cell["ore_id"] = int(info.get("ore_id", 0))
		cell["ore_remaining"] = int(info.get("remaining", 0))
		cell["ground_id"] = int(info.get("ground_id", 0))
		cell["ground_count"] = int(info.get("ground_count", 0))
		var present := int(cell["ore_id"]) > 0
		if present != _ore_tiles.has(k):
			if present:
				_ore_tiles[k] = true
			else:
				_ore_tiles.erase(k)
			if _ore_index_ready:
				_ore_changes[tile] = present
				if _ore_changes.size() > 32:
					_reset_ore_index()


func is_visible(tile: Vector2i) -> bool:
	return _provider_includes(tile) if _has_visibility_provider() else (_allows_observation(tile) and _visible.has(key(tile)))


func is_explored(tile: Vector2i) -> bool:
	return has_observation(tile) or is_visible(tile)


## A false result is conservative, not a claim that the whole chunk is seen.
## Alternate visibility providers preserve the per-tile drawing path.
func can_skip_unobserved_chunk(coord: Vector2i) -> bool:
	return not _has_visibility_provider() and not _observed_chunks.has(coord)


func get_state(tile: Vector2i) -> int:
	# Chunk terrain and overlays request this for each tile. The ordinary fog
	# path shares one bounds check and key between visibility and memory.
	if not _has_visibility_provider():
		if not _allows_observation(tile):
			return UNEXPLORED
		var k := key(tile)
		if _visible.has(k):
			return VISIBLE
		return EXPLORED if _cells.has(k) else UNEXPLORED
	if is_visible(tile):
		return VISIBLE
	if has_observation(tile):
		return EXPLORED
	return UNEXPLORED


func get_remembered_terrain(tile: Vector2i) -> int:
	if _provider_includes(tile):
		if _visibility_provider.has_method("terrain_at"):
			return int(_visibility_provider.call("terrain_at", tile))
		return -1
	var cell: Variant = _cells.get(key(tile), null) if _allows_observation(tile) else null
	if cell == null:
		return -1
	return int((cell as Dictionary).get("terrain", -1))


## Last observed surface resources. All zeros when nothing was ever observed.
func get_remembered_ore(tile: Vector2i) -> Dictionary:
	if _provider_includes(tile):
		if _visibility_provider.has_method("ore_at"):
			var info_v: Variant = _visibility_provider.call("ore_at", tile)
			if info_v is Dictionary and bool((info_v as Dictionary).get("available", false)):
				var info: Dictionary = info_v as Dictionary
				return {
					"ore_id": int(info.get("ore_id", 0)),
					"ore_remaining": int(info.get("remaining", 0)),
					"ground_id": int(info.get("ground_id", 0)),
					"ground_count": int(info.get("ground_count", 0)),
				}
		return {"ore_id": 0, "ore_remaining": 0, "ground_id": 0, "ground_count": 0}
	var cell: Variant = _cells.get(key(tile), null) if _allows_observation(tile) else null
	if cell == null:
		return {"ore_id": 0, "ore_remaining": 0, "ground_id": 0, "ground_count": 0}
	var d: Dictionary = cell as Dictionary
	return {
		"ore_id": int(d.get("ore_id", 0)),
		"ore_remaining": int(d.get("ore_remaining", 0)),
		"ground_id": int(d.get("ground_id", 0)),
		"ground_count": int(d.get("ground_count", 0)),
	}


func has_visible_key(k: String) -> bool:
	return is_visible(tile_from_key(k))


## Last observed plant on this tile. `known=false` means the tile was never
## explored (or was explored by a save that predates the plant channel), so the
## caller must draw nothing rather than guess.
func get_remembered_plant(tile: Vector2i) -> Dictionary:
	if _provider_includes(tile):
		if _visibility_provider.has_method("plant_code_at"):
			var code: int = int(_visibility_provider.call("plant_code_at", tile))
			if code >= 0:
				return decode_plant(code)
		return {"known": false, "code": 0, "species": 0, "mature": false, "corrupted": false}
	var cell: Variant = _cells.get(key(tile), null) if _allows_observation(tile) else null
	if cell == null:
		return {"known": false, "code": 0, "species": 0, "mature": false, "corrupted": false}
	return decode_plant(int((cell as Dictionary).get("plant", 0)))


func remembered_plant_cells() -> int:
	var n: int = 0
	for k in _cells.keys():
		if int((_cells[k] as Dictionary).get("plant", 0)) != 0:
			n += 1
	return n


## Last observation under fog; a resident open tile is currently observable.
func get_remembered_fauna(tile: Vector2i) -> Dictionary:
	if _provider_includes(tile):
		if _visibility_provider.has_method("fauna_code_at"):
			var code: int = int(_visibility_provider.call("fauna_code_at", tile))
			if code >= 0:
				return decode_fauna(code)
		return {"known": false, "code": 0, "species": 0, "mature": false, "male": false}
	var cell: Variant = _cells.get(key(tile), null) if _allows_observation(tile) else null
	if cell == null:
		return {"known": false, "code": 0, "species": 0, "mature": false, "male": false}
	return decode_fauna(int((cell as Dictionary).get("fauna", 0)))


func remembered_fauna_cells() -> int:
	var n: int = 0
	for k in _cells.keys():
		if int((_cells[k] as Dictionary).get("fauna", 0)) != 0:
			n += 1
	return n


func _reset_ore_index() -> void:
	_ordered_ore.clear()
	_ore_changes.clear()
	_ore_index_ready = false


static func _ore_before(a: Vector2i, b: Vector2i) -> bool:
	return a.y < b.y or (a.y == b.y and a.x < b.x)


func _sorted_ore(keys: Array) -> Array:
	var tiles: Array = []
	for k in _bounded_projection(keys):
		tiles.append(tile_from_key(str(k)))
	tiles.sort_custom(_ore_before)
	return tiles


## Known ore cells, ordered by (y, x). Under fog these are memory only.
## Callers must re-validate against the live world before acting.
func remembered_ore_tiles() -> Array:
	# A provider may replace resident evidence without a fog observation.
	if _has_visibility_provider() and _visibility_provider.has_method("ore_keys"):
		var evidence := _ore_tiles
		if _world_bounds != null:
			evidence = {}
			for k in _bounded_projection(_ore_tiles.keys()):
				evidence[k] = _ore_tiles[k]
		var keys: Variant = _visibility_provider.call("ore_keys", evidence)
		return _sorted_ore(keys if keys is Array else _ore_tiles.keys())
	# Avoid quadratic insertion on bulk discovery and save restoration.
	if not _ore_index_ready:
		_ordered_ore = _sorted_ore(_ore_tiles.keys())
		_ore_index_ready = true
	else:
		for tile in _ore_changes:
			var pos := _ordered_ore.bsearch_custom(tile, _ore_before)
			var indexed: bool = pos < _ordered_ore.size() and _ordered_ore[pos] == tile
			if _ore_changes[tile] and not indexed:
				_ordered_ore.insert(pos, tile)
			elif not _ore_changes[tile] and indexed:
				_ordered_ore.remove_at(pos)
	_ore_changes.clear()
	return _ordered_ore.duplicate()


func remembered_ore_count() -> int:
	if _world_bounds != null or (_has_visibility_provider() and _visibility_provider.has_method("ore_keys")):
		return remembered_ore_tiles().size()
	return _ore_tiles.size()


## Number of persisted observations, excluding temporary open tiles.
func cell_count() -> int:
	return _cells.size()


func visible_count() -> int:
	if _world_bounds != null:
		return visible_keys().size()
	if _has_visibility_provider() and _visibility_provider.has_method("visible_count"):
		return int(_visibility_provider.call("visible_count"))
	return _visible.size()


func visible_keys() -> Array:
	if _has_visibility_provider() and _visibility_provider.has_method("visible_keys"):
		var keys_v: Variant = _visibility_provider.call("visible_keys")
		if keys_v is Array:
			return _bounded_projection(keys_v)
	return _bounded_projection(_visible.keys())


func explored_keys() -> Array:
	var known := _bounded_projection(_cells.keys())
	if not _has_visibility_provider():
		return known
	for k in visible_keys():
		if not _cells.has(k):
			known.append(k)
	return known


func serialize() -> Dictionary:
	var keys: Array = _cells.keys()
	keys.sort()
	var arr: Array = []
	var version: int = V4_STATE_VERSION
	for k in keys:
		var t: Vector2i = tile_from_key(str(k))
		var cell: Dictionary = _cells[k]
		var plant_code: int = int(cell.get("plant", 0))
		if (plant_code & PLANT_EXTENDED_BIT) != 0:
			version = STATE_VERSION
		arr.append([
			t.x, t.y, int(cell.get("terrain", -1)),
			int(cell.get("ore_id", 0)), int(cell.get("ore_remaining", 0)),
			int(cell.get("ground_id", 0)), int(cell.get("ground_count", 0)),
			plant_code, int(cell.get("fauna", 0)),
		])
	return {"version": version, "cells": arr}


static func _is_exact_int32(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= -2147483648 and int(v) <= 2147483647
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if not is_finite(f) or f != floor(f):
			return false
		return f >= -2147483648.0 and f <= 2147483647.0
	return false


## JSON has a single number type, so `2` and `2.0` both arrive as floats. An
## integer-valued field therefore accepts an int or a float that is exactly
## integral and inside the int32 range; `1.5`, `"2"` and `NAN` stay rejected
## instead of being truncated into a plausible-looking value.
static func _is_int(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if not is_finite(f) or f != floor(f):
			return false
		return f >= -2147483648.0 and f <= 2147483647.0
	return false


static func _valid_terrain(v: Variant) -> bool:
	if not _is_int(v):
		return false
	var t: int = int(v)
	return t == -1 or (t >= 0 and t < TERRAIN_COUNT)


## A plant snapshot is legal when the species id exists, and when the bits agree
## with the world rule "corrupted ground has no vegetation". A record that claims
## both is rejected instead of being drawn as a contradictory tile.
static func _valid_plant_code(v: Variant, version: int) -> bool:
	if not _is_int(v):
		return false
	var code: int = int(v)
	if code < 0 or code > PLANT_CODE_MAX:
		return false
	if version < STATE_VERSION and code > LEGACY_PLANT_CODE_MAX:
		return false
	var species: int = _plant_species(code)
	var mature: bool = (code & PLANT_MATURE_BIT) != 0
	var corrupted: bool = (code & PLANT_CORRUPT_BIT) != 0
	return (species == PlantTypesScript.NONE or PlantTypesScript.is_valid(species)) \
		and code == encode_plant(species, mature, corrupted)


## A fauna snapshot is legal when the species id exists and the mature/male bits
## are only set for a real animal. A record claiming "mature nothing" is rejected
## instead of being drawn as a phantom.
static func _valid_fauna_code(v: Variant) -> bool:
	if not _is_int(v):
		return false
	var code: int = int(v)
	if code < 0 or code > FAUNA_CODE_MAX:
		return false
	var species: int = code & FAUNA_SPECIES_MASK
	if not (species == FaunaTypesScript.NONE or FaunaTypesScript.is_valid(species)):
		return false
	if species == FaunaTypesScript.NONE:
		return code == 0
	return true


## Strict, whole-payload decode. Every record is validated into a temporary
## dictionary first; `_cells` and `_visible` are replaced only when the entire
## payload is valid. A rejected payload must not clear existing exploration.
##
## Versions 1 and 2 are migrated in memory: the fields that did not exist yet
## default to "nothing remembered", which never invents an observation.
##
## Empty dictionary == "no exploration recorded" (legacy save).
func deserialize(data: Dictionary) -> bool:
	if data.is_empty():
		_cells = {}
		_observed_chunks.clear()
		_visible.clear()
		_ore_tiles.clear()
		_reset_ore_index()
		return true
	if not _is_int(data.get("version", null)):
		return false
	var version: int = int(data.get("version"))
	if version < LEGACY_STATE_VERSION or version > STATE_VERSION:
		return false
	var cells_v: Variant = data.get("cells", null)
	if not (cells_v is Array):
		return false
	var expected_fields: int = 3
	if version == V2_STATE_VERSION:
		expected_fields = 7
	elif version == V3_STATE_VERSION:
		expected_fields = 8
	elif version >= V4_STATE_VERSION:
		expected_fields = 9
	var decoded: Dictionary = {}
	var decoded_chunks: Dictionary[Vector2i, bool] = {}
	for item in (cells_v as Array):
		if not (item is Array):
			return false
		var rec: Array = item as Array
		if rec.size() != expected_fields:
			return false
		if not (_is_exact_int32(rec[0]) and _is_exact_int32(rec[1])):
			return false
		if not _valid_terrain(rec[2]):
			return false
		var tile := Vector2i(int(rec[0]), int(rec[1]))
		var k: String = key(tile)
		if decoded.has(k):
			return false
		var cell: Dictionary = {
			"terrain": int(rec[2]), "ore_id": 0, "ore_remaining": 0,
			"ground_id": 0, "ground_count": 0, "plant": 0, "fauna": 0,
		}
		if version >= V2_STATE_VERSION:
			for i in range(3, 7):
				if not _is_int(rec[i]):
					return false
			var cell_error: String = SurfaceOreScript.validate_cell(
				int(rec[3]), int(rec[4]), int(rec[5]), int(rec[6])
			)
			if cell_error != "":
				return false
			cell["ore_id"] = int(rec[3])
			cell["ore_remaining"] = int(rec[4])
			cell["ground_id"] = int(rec[5])
			cell["ground_count"] = int(rec[6])
		if version >= V3_STATE_VERSION:
			if not _valid_plant_code(rec[7], version):
				return false
			cell["plant"] = int(rec[7])
		if version >= V4_STATE_VERSION:
			if not _valid_fauna_code(rec[8]):
				return false
			cell["fauna"] = int(rec[8])
		decoded[k] = cell
		decoded_chunks[ChunkCoordsScript.world_to_chunk(tile)] = true
	_cells = decoded
	_observed_chunks = decoded_chunks
	_visible.clear()
	_ore_tiles.clear()
	_reset_ore_index()
	for k in _cells.keys():
		if int((_cells[k] as Dictionary).get("ore_id", 0)) > 0:
			_ore_tiles[k] = true
	return true
