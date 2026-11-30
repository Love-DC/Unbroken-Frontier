class_name ChunkData
extends RefCounted

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")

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
var modified: bool = false

func _init(coord_: Vector2i = Vector2i.ZERO) -> void:
	coord = coord_
	key = ChunkCoordsScript.chunk_key(coord)
	tiles.resize(CELL_COUNT)
	surface_ore_ids.resize(CELL_COUNT)
	surface_ore_remaining.resize(CELL_COUNT)
	ground_ore_ids.resize(CELL_COUNT)
	ground_ore_counts.resize(CELL_COUNT)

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
		"modified": modified,
	}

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
func deserialize(data: Variant, with_resources: bool = true) -> bool:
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

	coord = Vector2i(int(pair[0]), int(pair[1]))
	key = ChunkCoordsScript.chunk_key(coord)
	tiles = decoded
	surface_ore_ids = ore_ids
	surface_ore_remaining = ore_remaining
	ground_ore_ids = pile_ids
	ground_ore_counts = pile_counts
	modified = bool(record.get("modified", false))
	return true

## A coordinate has to be an exact int32. `int(3.5)` truncates to 3, which would
## silently relocate the record into a different chunk -- and the next save
## would write that wrong coordinate back to disk. So a float is accepted only
## when it is finite, mathematically integral and inside the int32 range;
## `1.0` stays valid because its value is exactly the integer 1.
func _is_coord_component(v: Variant) -> bool:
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
