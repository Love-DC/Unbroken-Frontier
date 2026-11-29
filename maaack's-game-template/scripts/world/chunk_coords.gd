class_name ChunkCoords
extends RefCounted

const CHUNK_SIZE: int = 32
const TILE_SIZE: int = 16
const SEED: int = 20261130

static func chunk_key(c: Vector2i) -> String:
	return "%d,%d" % [c.x, c.y]

static func world_to_chunk(world_tile: Vector2i) -> Vector2i:
	# floori() semantics: negative coordinates must map to negative chunks.
	return Vector2i(
		int(floor(float(world_tile.x) / float(CHUNK_SIZE))),
		int(floor(float(world_tile.y) / float(CHUNK_SIZE)))
	)

static func world_to_local_tile(world_tile: Vector2i) -> Vector2i:
	var c: Vector2i = world_to_chunk(world_tile)
	return Vector2i(world_tile.x - c.x * CHUNK_SIZE, world_tile.y - c.y * CHUNK_SIZE)

static func chunk_to_world_origin(c: Vector2i) -> Vector2i:
	return Vector2i(c.x * CHUNK_SIZE, c.y * CHUNK_SIZE)

static func chunk_center_world(c: Vector2i) -> Vector2:
	var origin: Vector2i = chunk_to_world_origin(c)
	return Vector2(origin.x + CHUNK_SIZE * TILE_SIZE * 0.5, origin.y + CHUNK_SIZE * TILE_SIZE * 0.5)
