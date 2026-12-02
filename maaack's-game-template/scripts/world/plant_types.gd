class_name PlantTypes
extends RefCounted

## Central prototype configuration for the plant layer (Issue #21).
##
## The design baseline (`docs/game-design/natural-resource-ecology-v1.md`) fixes
## the *rules*: roots recover biomass, mature plants spread seeds into suitable
## empty ground, corrupted ground has no plants at all. The numbers below are the
## prototype defaults that the ecology tests run with; they are collected here
## instead of being scattered through the generation and update code, because the
## design document explicitly asks for central configuration.
##
## Biomass is a per-cell float. "Mature" is derived from biomass, never stored, so
## a patch that is harvested below the maturity threshold stops being a seed
## source without any extra bookkeeping.

const NONE: int = 0
const GRASS: int = 1
const SHRUB: int = 2
const TREE: int = 3
const MAX_SPECIES: int = 3

## Bit 0 of the per-cell plant flags. A patch with roots keeps regrowing after a
## harvest; clearing the patch removes the roots, and with them the local ability
## to recover (design §2.2/§2.4).
const FLAG_ROOTS: int = 1

## Terrain ids, duplicated on purpose: importing ChunkGenerator here would create
## a preload cycle (generator -> chunk data -> plant types -> generator).
const TERRAIN_OCEAN: int = 0
const TERRAIN_BEACH: int = 1
const TERRAIN_GRASS: int = 2
const TERRAIN_FOREST: int = 3
const TERRAIN_STONE: int = 4
const TERRAIN_SNOW: int = 5

## Upper bound for one cell's biomass, used by the save decoder. Generation and
## growth use the per-species maximum; this is the schema limit.
const BIOMASS_LIMIT: float = 100.0

static var _table: Dictionary = {}


## Species table. `suitability` maps a terrain id to a 0..1 growth factor; a
## terrain that is absent cannot host that species at all (ocean, stone, snow).
static func table() -> Dictionary:
	if _table.is_empty():
		_table = {
			GRASS: {
				"name": "grass",
				"color": Color(0.46, 0.74, 0.36),
				"max_biomass": 8.0,
				"mature_biomass": 5.0,
				"regrow_rate": 0.27,
				"seed_range": 2,
				"seed_chance": 0.20,
				"seedling_biomass": 1.0,
				"harvestable": true,
				"clearable": true,
				"suitability": {
					TERRAIN_GRASS: 1.0,
					TERRAIN_FOREST: 0.6,
				},
			},
			SHRUB: {
				"name": "shrub",
				"color": Color(0.32, 0.55, 0.28),
				"max_biomass": 14.0,
				"mature_biomass": 9.0,
				"regrow_rate": 0.24,
				"seed_range": 3,
				"seed_chance": 0.13,
				"seedling_biomass": 2.0,
				"harvestable": true,
				"clearable": true,
				"suitability": {
					TERRAIN_GRASS: 0.75,
					TERRAIN_FOREST: 1.0,
				},
			},
			TREE: {
				"name": "tree",
				"color": Color(0.22, 0.42, 0.24),
				"max_biomass": 40.0,
				"mature_biomass": 26.0,
				"regrow_rate": 0.22,
				"seed_range": 3,
				"seed_chance": 0.07,
				"seedling_biomass": 4.0,
				"harvestable": true,
				"clearable": true,
				"suitability": {
					TERRAIN_GRASS: 0.35,
					TERRAIN_FOREST: 1.0,
				},
			},
		}
	return _table


static func config(species: int) -> Dictionary:
	return (table().get(species, {}) as Dictionary)


static func is_valid(species: int) -> bool:
	return species >= GRASS and species <= MAX_SPECIES


static func name_for(species: int) -> String:
	if species == NONE:
		return "none"
	return str(config(species).get("name", "unknown"))


static func color_for(species: int) -> Color:
	return config(species).get("color", Color(0.5, 0.5, 0.5)) as Color


static func max_biomass(species: int) -> float:
	return float(config(species).get("max_biomass", 0.0))


static func mature_biomass(species: int) -> float:
	return float(config(species).get("mature_biomass", 0.0))


static func regrow_rate(species: int) -> float:
	return float(config(species).get("regrow_rate", 0.0))


static func seed_range(species: int) -> int:
	return int(config(species).get("seed_range", 0))


## 0 means "this terrain cannot host the species". Used for both germination and
## generation, so a species can never appear on ground it cannot grow on.
static func suitability(species: int, terrain: int) -> float:
	var map: Dictionary = config(species).get("suitability", {}) as Dictionary
	return float(map.get(terrain, 0.0))


static func seed_chance(species: int) -> float:
	return float(config(species).get("seed_chance", 0.0))


static func seedling_biomass(species: int) -> float:
	return float(config(species).get("seedling_biomass", 0.0))


static func is_harvestable(species: int) -> bool:
	return bool(config(species).get("harvestable", false))


static func is_clearable(species: int) -> bool:
	return bool(config(species).get("clearable", false))


## Generation density per terrain: how much of a cell's neighbours this terrain
## carries in the baseline distribution. Vegetation-free terrains return 0.
## Planting density per terrain. Only grass and forest can host the first plant
## layer: ocean, beach, stone and snow stay bare (Issue #21, acceptance #3).
static func density_for(terrain: int) -> float:
	match terrain:
		TERRAIN_FOREST:
			return 0.62
		TERRAIN_GRASS:
			return 0.32
	return 0.0


## Species weights for one terrain, used with a 0..1 roll. A terrain that cannot
## host a species gets no weight for it, so the weights alone decide what the
## baseline distribution may contain.
static func weights_for(terrain: int) -> Dictionary:
	match terrain:
		TERRAIN_FOREST:
			return {TREE: 0.45, SHRUB: 0.33, GRASS: 0.22}
		TERRAIN_GRASS:
			return {GRASS: 0.68, SHRUB: 0.28, TREE: 0.04}
	return {}


## Deterministic weighted pick. `roll` is the caller's 0..1 hash value, so this
## function itself has no randomness and no state.
static func pick_species(terrain: int, roll: float) -> int:
	var weights: Dictionary = weights_for(terrain)
	if weights.is_empty():
		return NONE
	var ids: Array = weights.keys()
	ids.sort()
	var total: float = 0.0
	for id in ids:
		total += float(weights[id])
	if total <= 0.0:
		return NONE
	var target: float = clampf(roll, 0.0, 0.999999) * total
	var acc: float = 0.0
	for id in ids:
		acc += float(weights[id])
		if target < acc:
			return int(id)
	return int(ids[ids.size() - 1])


## True when the terrain can host at least one species.
static func terrain_supports_plants(terrain: int) -> bool:
	return not weights_for(terrain).is_empty()
