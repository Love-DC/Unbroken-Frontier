class_name ChunkData
extends RefCounted

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")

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
var ground_ore_ids: PackedByteArray = PackedByteArray()
var ground_ore_counts: PackedByteArray = PackedByteArray()
## Issue #21 plant layer. Also an overlay: terrain IDs stay untouched, and the
## plant channels are a separate state channel from terrain, ore, ground piles
## and exploration memory (design §5).
var plant_type: PackedByteArray = PackedByteArray()
var plant_biomass: PackedFloat32Array = PackedFloat32Array()
var plant_flags: PackedByteArray = PackedByteArray()
var plant_updated: PackedFloat32Array = PackedFloat32Array()
## World time of the next dispersal slice. -1 means "this chunk has never been
## simulated", which is what a freshly generated chunk starts as: the baseline
## distribution is the state at the moment the area is first simulated, and past
## dispersal slices are deliberately not replayed.
var plant_next_slice: float = -1.0
## Corruption marker (0/1). SDD-06 will own the real corruption system; the plant
## layer only reads it, because "corrupted ground has no plants" is a rule that
## has to hold from the first day the plants exist.
var corruption: PackedByteArray = PackedByteArray()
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

func has_any_resources() -> bool:
	if surface_ore_ids.size() != CELL_COUNT or ground_ore_ids.size() != CELL_COUNT:
		return false
	for i in CELL_COUNT:
		if int(surface_ore_ids[i]) != 0 or int(ground_ore_ids[i]) != 0:
			return true
	return false

## Direct resource write used by generation/migration and tests. Gameplay goes
## through mine_one_unit() so the depletion and pile invariants stay in one
## place. Returns false (and changes nothing) for an illegal combination.
func set_surface_ore(local: Vector2i, ore_id: int, remaining: int) -> bool:
	var idx: int = _cell_index(local)
	if idx < 0:
		return false
	if SurfaceOreScript.validate_cell(ore_id, remaining, int(ground_ore_ids[idx]), int(ground_ore_counts[idx])) != "":
		return false
	surface_ore_ids[idx] = ore_id
	surface_ore_remaining[idx] = remaining
	modified = true
	return true

## One completed work cycle: remove exactly 1 unit from the vein and add it to
## the ground pile of the same cell. When the last unit is taken the vein is
## cleared (id 0) but the pile keeps its own identity and count -- the pile must
## not be derived from the vein, which no longer exists.
func mine_one_unit(local: Vector2i) -> Dictionary:
	var idx: int = _cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "cell out of range"}
	var ore_id: int = int(surface_ore_ids[idx])
	var remaining: int = int(surface_ore_remaining[idx])
	if ore_id == SurfaceOreScript.ORE_NONE or remaining <= 0:
		return {"ok": false, "reason": "no surface ore"}
	var pile_id: int = int(ground_ore_ids[idx])
	var pile_count: int = int(ground_ore_counts[idx])
	if pile_id != SurfaceOreScript.ORE_NONE and pile_id != ore_id:
		return {"ok": false, "reason": "mixed ore species"}
	if pile_count + 1 > SurfaceOreScript.MAX_REMAINING:
		return {"ok": false, "reason": "ground pile full"}
	var new_remaining: int = remaining - 1
	surface_ore_ids[idx] = ore_id if new_remaining > 0 else SurfaceOreScript.ORE_NONE
	surface_ore_remaining[idx] = new_remaining
	ground_ore_ids[idx] = ore_id
	ground_ore_counts[idx] = pile_count + 1
	modified = true
	return {
		"ok": true,
		"ore_id": ore_id,
		"remaining": new_remaining,
		"ground_id": ore_id,
		"ground_count": pile_count + 1,
		"depleted": new_remaining == 0,
	}

func serialize() -> Dictionary:
	return {
		"key": key,
		"coord": [coord.x, coord.y],
		"tiles_b64": Marshalls.raw_to_base64(tiles),
		"surface_ore_ids_b64": Marshalls.raw_to_base64(surface_ore_ids),
		"surface_ore_remaining_b64": Marshalls.raw_to_base64(surface_ore_remaining),
		"ground_ore_ids_b64": Marshalls.raw_to_base64(ground_ore_ids),
		"ground_ore_counts_b64": Marshalls.raw_to_base64(ground_ore_counts),
		"ecology": serialize_ecology(),
		"modified": modified,
	}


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
	if not modified and not terrain_persisted and (ecology_dirty or ecology_only_persisted):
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


## Clear every ecology channel. Used when a version 1 record is migrated: the
## baseline is rebuilt from the generator afterwards, so the chunk is never left
## with a half-populated plant layer.
func reset_ecology() -> void:
	plant_type.fill(0)
	plant_biomass.fill(0.0)
	plant_flags.fill(0)
	plant_updated.fill(0.0)
	corruption.fill(0)
	plant_next_slice = -1.0
	ecology_dirty = false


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
	}


## Strict decode of one chunk's ecology payload. Validated into temporaries
## first, so a rejected payload never leaves the instance half-written.
##
## The rules that make the save trustworthy: one plant per cell, biomass inside
## the schema limit, roots/updated time inside range, and -- most important --
## no cell that is both corrupted and vegetated. A payload that violates that
## last one is corruption, not a save to salvage.
func deserialize_ecology(record: Variant) -> bool:
	if not (record is Dictionary):
		return false
	var payload: Dictionary = record as Dictionary
	var version: Variant = _integral(payload.get("version", null))
	if version == null or int(version) != PlantEcologyScript.SCHEMA_VERSION:
		return false

	var raw_next: Variant = payload.get("next_slice", -1.0)
	if not (raw_next is int or raw_next is float):
		return false
	var next_slice: float = float(raw_next)
	if not is_finite(next_slice) or next_slice < -1.0:
		return false

	var raw_plants: Variant = payload.get("plants", [])
	if not (raw_plants is Array):
		return false
	var raw_corrupted: Variant = payload.get("corrupted", [])
	if not (raw_corrupted is Array):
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
		if species < PlantTypesScript.WILD or species > PlantTypesScript.MAX_SPECIES:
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

	plant_type = types
	plant_biomass = biomass
	plant_flags = flags
	plant_updated = updated
	corruption = corrupted
	plant_next_slice = next_slice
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
func deserialize(data: Variant, with_resources: bool = true, with_ecology: bool = true) -> bool:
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
	var channel_keys: Array[String] = [
		"surface_ore_ids_b64", "surface_ore_remaining_b64",
		"ground_ore_ids_b64", "ground_ore_counts_b64",
	]
	var present: int = 0
	for channel_key in channel_keys:
		if record.has(channel_key):
			present += 1
	if present == channel_keys.size():
		var channels: Array[PackedByteArray] = []
		for channel_key in channel_keys:
			var raw: Variant = record.get(channel_key, null)
			if not (raw is String):
				return false
			var channel: PackedByteArray = Marshalls.base64_to_raw(raw as String)
			if channel.size() != CELL_COUNT:
				return false
			channels.append(channel)
		ore_ids = channels[0]
		ore_remaining = channels[1]
		pile_ids = channels[2]
		pile_counts = channels[3]
		for i in CELL_COUNT:
			var cell_error: String = SurfaceOreScript.validate_cell(
				int(ore_ids[i]), int(ore_remaining[i]), int(pile_ids[i]), int(pile_counts[i])
			)
			if cell_error != "":
				return false
	elif present != 0:
		return false
	elif with_resources:
		return false
	else:
		# Version 1 record without channels: keep the "every channel is
		# CELL_COUNT long" invariant so the instance is never in a ragged
		# state. The caller rebuilds the real values from the generator.
		ore_ids.resize(CELL_COUNT)
		ore_remaining.resize(CELL_COUNT)
		pile_ids.resize(CELL_COUNT)
		pile_counts.resize(CELL_COUNT)

	# Issue #21 ecology channel. Present -> it must decode as a whole. Absent in
	# an ecology-aware file -> corruption. Absent in a pre-ecology file -> the
	# caller rebuilds the deterministic baseline (version 1/2/3 records written
	# before the plant layer existed).
	if record.has("ecology"):
		if not deserialize_ecology(record.get("ecology")):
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
	ground_ore_ids = pile_ids
	ground_ore_counts = pile_counts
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
