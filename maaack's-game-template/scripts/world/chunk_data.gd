class_name ChunkData
extends RefCounted

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

var key: String = ""
var coord: Vector2i = Vector2i.ZERO
var tiles: PackedByteArray = PackedByteArray()
var modified: bool = false

func _init(coord_: Vector2i = Vector2i.ZERO) -> void:
	coord = coord_
	key = ChunkCoordsScript.chunk_key(coord)
	tiles.resize(ChunkCoordsScript.CHUNK_SIZE * ChunkCoordsScript.CHUNK_SIZE)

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

func serialize() -> Dictionary:
	return {
		"key": key,
		"coord": [coord.x, coord.y],
		"tiles_b64": Marshalls.raw_to_base64(tiles),
		"modified": modified,
	}

## Strict decode. Every field is validated BEFORE any member is assigned, so a
## rejected record never leaves a half-populated instance behind. Callers must
## treat false as "this record is unusable", not "skip it and carry on": a
## skipped record means that chunk's edits are gone for good.
func deserialize(data: Variant) -> bool:
	if not (data is Dictionary):
		return false
	var record: Dictionary = data as Dictionary

	var coords: Variant = record.get("coord", null)
	if not (coords is Array):
		return false
	var pair: Array = coords as Array
	if pair.size() != 2:
		return false
	if not (_is_number(pair[0]) and _is_number(pair[1])):
		return false

	var payload: Variant = record.get("tiles_b64", null)
	if not (payload is String):
		return false
	var decoded: PackedByteArray = Marshalls.base64_to_raw(payload as String)
	if decoded.size() != ChunkCoordsScript.CHUNK_SIZE * ChunkCoordsScript.CHUNK_SIZE:
		return false

	coord = Vector2i(int(pair[0]), int(pair[1]))
	key = ChunkCoordsScript.chunk_key(coord)
	tiles = decoded
	modified = bool(record.get("modified", false))
	return true

func _is_number(v: Variant) -> bool:
	var t: int = typeof(v)
	return t == TYPE_INT or t == TYPE_FLOAT
