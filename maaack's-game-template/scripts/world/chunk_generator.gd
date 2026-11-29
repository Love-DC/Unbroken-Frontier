class_name ChunkGenerator
extends RefCounted

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")

# 0=ocean, 1=beach, 2=grass, 3=forest, 4=stone, 5=snow
const TERRAIN_OCEAN: int = 0
const TERRAIN_BEACH: int = 1
const TERRAIN_GRASS: int = 2
const TERRAIN_FOREST: int = 3
const TERRAIN_STONE: int = 4
const TERRAIN_SNOW: int = 5

static func _new_noise(seed: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.frequency = 0.012
	return noise

static func terrain_id_for_noise(n: float) -> int:
	if n < -0.35:
		return TERRAIN_OCEAN
	if n < -0.10:
		return TERRAIN_BEACH
	if n < 0.25:
		return TERRAIN_GRASS
	if n < 0.50:
		return TERRAIN_FOREST
	if n < 0.75:
		return TERRAIN_STONE
	return TERRAIN_SNOW

## Absolute-world-coordinate reference. Each call creates its own noise instance,
## so it is independent of load order, global RNG, and neighbouring chunks.
static func tile_id_at_world(wx: int, wy: int, seed: int) -> int:
	return terrain_id_for_noise(_new_noise(seed).get_noise_2d(float(wx), float(wy)))

static func generate(coord: Vector2i, seed: int = ChunkCoordsScript.SEED) -> Object:
	var data: Object = ChunkDataScript.new(coord)
	var noise := _new_noise(seed)
	var origin: Vector2i = ChunkCoordsScript.chunk_to_world_origin(coord)
	var size: int = ChunkCoordsScript.CHUNK_SIZE
	for ly in size:
		for lx in size:
			var wx: int = origin.x + lx
			var wy: int = origin.y + ly
			data.tiles[ly * size + lx] = terrain_id_for_noise(noise.get_noise_2d(float(wx), float(wy)))
	return data
