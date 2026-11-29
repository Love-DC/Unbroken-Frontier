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

func deserialize(data: Dictionary) -> bool:
	var c: Array = data.get("coord", [])
	if c.size() != 2:
		return false
	coord = Vector2i(int(c[0]), int(c[1]))
	key = ChunkCoordsScript.chunk_key(coord)
	tiles = Marshalls.base64_to_raw(str(data.get("tiles_b64", "")))
	modified = bool(data.get("modified", false))
	return tiles.size() == ChunkCoordsScript.CHUNK_SIZE * ChunkCoordsScript.CHUNK_SIZE
