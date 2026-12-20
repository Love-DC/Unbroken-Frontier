class_name ChunkGenerator
extends RefCounted

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")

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

## Guaranteed starter ore: first non-ocean anchor per species, in a fixed order.
## Pure function of the world seed; no RNG and no dependence on which chunk is
## generated first. Recomputed per call on purpose (a shared cache would be a
## cross-thread mutable dictionary, and generation runs on worker threads).
static func guarantee_cells(seed: int, noise: FastNoiseLite = null) -> Dictionary:
	var n: FastNoiseLite = noise if noise != null else _new_noise(seed)
	var result: Dictionary = {}
	var species: Array[int] = [SurfaceOreScript.ORE_IRON, SurfaceOreScript.ORE_COPPER]
	var anchor_lists: Array = [SurfaceOreScript.IRON_ANCHORS, SurfaceOreScript.COPPER_ANCHORS]
	for i in species.size():
		var ore_id: int = species[i]
		for anchor in (anchor_lists[i] as Array):
			var t: Vector2i = SurfaceOreScript.INITIAL_CENTER + (anchor as Vector2i)
			if terrain_id_for_noise(n.get_noise_2d(float(t.x), float(t.y))) != TERRAIN_OCEAN:
				result[t] = ore_id
				break
	return result


## Reference lookup for tests and single-tile queries. Same rules as generate().
static func surface_ore_at_world(wx: int, wy: int, seed: int = ChunkCoordsScript.SEED) -> Dictionary:
	var terrain: int = tile_id_at_world(wx, wy, seed)
	return SurfaceOreScript.ore_at_world(wx, wy, terrain, seed, guarantee_cells(seed))


## The single cell that ChunkGenerator + PlantEcology.fill_chunk would produce,
## computed directly instead of generating all 1024 cells of a chunk nobody has
## touched yet. Kept in lockstep with fill_chunk(): same corruption test, same
## species pick, same biomass roll.
static func plant_at_world(world_tile: Vector2i, world_seed: int, generate_corruption: bool) -> Dictionary:
	if generate_corruption and PlantEcologyScript.corruption_at(world_tile.x, world_tile.y, world_seed):
		return {"species": PlantTypesScript.NONE, "biomass": 0.0, "corrupted": true}
	var terrain: int = tile_id_at_world(world_tile.x, world_tile.y, world_seed)
	var species: int = PlantEcologyScript.baseline_species_at(world_tile.x, world_tile.y, terrain, world_seed)
	if species == PlantTypesScript.NONE:
		return {"species": PlantTypesScript.NONE, "biomass": 0.0, "corrupted": false}
	var maximum: float = PlantTypesScript.max_biomass(species)
	return {
		"species": species,
		"biomass": PlantEcologyScript.baseline_biomass(world_tile.x, world_tile.y, world_seed, maximum),
		"corrupted": false,
	}


static func generate(coord: Vector2i, seed: int = ChunkCoordsScript.SEED,
		plant_definitions: Dictionary = {}, generate_corruption: bool = true) -> Object:
	var data: Object = ChunkDataScript.new(coord)
	var noise := _new_noise(seed)
	var origin: Vector2i = ChunkCoordsScript.chunk_to_world_origin(coord)
	var size: int = ChunkCoordsScript.CHUNK_SIZE
	for ly in size:
		for lx in size:
			var wx: int = origin.x + lx
			var wy: int = origin.y + ly
			data.tiles[ly * size + lx] = terrain_id_for_noise(noise.get_noise_2d(float(wx), float(wy)))
	# Resource overlay is filled after terrain so ocean cells can be excluded.
	# Terrain values above are exactly the pre-02B result: ore never rewrites a
	# terrain ID, so the terrain hash is unchanged by this milestone.
	SurfaceOreScript.fill_chunk(data, seed, guarantee_cells(seed, noise))
	# Issue #21 plant layer, filled last because it reads terrain (suitability)
	# and writes only its own channels. Pure per-cell functions of the absolute
	# coordinate and the world seed, so generating the same chunk twice -- or on
	# a worker thread while the player walks -- yields the same vegetation.
	PlantEcologyScript.fill_chunk(data, seed, plant_definitions, generate_corruption)
	# Issue #34-A tree layer: separate channels, same pure per-cell rules. The
	# plant call above has already written the corruption markers that trees
	# must never occupy, so order here is fixed and load-order independent.
	TreeEcologyScript.fill_chunk(data, seed)
	return data
