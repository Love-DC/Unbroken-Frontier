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
## Issue #21 shipped **one** generic wild vegetation type. MVP-04A adds a second,
## independent berry species without changing the existing WILD id or meaning.
## The table shape (id -> parameters, usability weights per terrain, one shared
## rule set) is kept on purpose: a new species is a new entry plus, at most, a
## render kind -- no change to the channels, the dispersal rules or the save
## format.
##
## Biomass is a per-cell float. "Mature" is derived from biomass, never stored, so
## a patch that is harvested below the maturity threshold stops being a seed
## source without any extra bookkeeping.

const Content := preload("res://scripts/rules/active_content.gd")
const NONE: int = 0
## The original generic wild vegetation type. Still inedible; still produces
## `plant.material`. Its numeric id and meaning are unchanged.
const WILD: int = 1
## MVP-04A: a distinct edible species. It shares every ecological rule and data
## channel with WILD, but its harvest output is `food.berry`.
const BERRY_BUSH: int = 2
## Last built-in id. Additional species are sparse and validated by lookup.
const MAX_SPECIES: int = BERRY_BUSH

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
## growth use the table maximum; this is the schema limit.
const BIOMASS_LIMIT: float = 100.0

static var _table: Dictionary = {}
static var _source: Array = []


## Species table. `suitability` maps a terrain id to a 0..1 growth factor; a
## terrain that is absent cannot host that species at all (ocean, beach, stone,
## snow stay bare -- Issue #21 acceptance 3).
static func table() -> Dictionary:
	# Never mutate a published table. Pending generation jobs hold the one
	# captured at dispatch even during a temporary save validation scope.
	if _table.is_empty() or not is_same(_source, Content.plants):
		_source = Content.plants
		_table = {
			WILD: {
				"name": "wild vegetation",
				"color": Color(0.34, 0.58, 0.30),
				"max_biomass": 24.0,
				"mature_biomass": 14.0,
				"regrow_rate": 0.25,
				"seed_range": 3,
				"seed_chance": 0.13,
				"seedling_biomass": 3.0,
				"harvestable": true,
				"clearable": true,
				"suitability": {
					TERRAIN_GRASS: 1.0,
					TERRAIN_FOREST: 0.9,
				},
			},
			BERRY_BUSH: {
				"name": "wild berry bush",
				"color": Color(0.44, 0.28, 0.40),
				"max_biomass": 20.0,
				"mature_biomass": 12.0,
				"regrow_rate": 0.25,
				"seed_range": 3,
				"seed_chance": 0.13,
				"seedling_biomass": 3.0,
				"harvestable": true,
				"clearable": true,
				"suitability": {
					TERRAIN_GRASS: 1.0,
					TERRAIN_FOREST: 0.9,
				},
			},
		}
		for entry: Dictionary in _source:
			var definition: Dictionary = _table[WILD].duplicate(true)
			definition.name = entry.name.strip_edges()
			definition.color = Color.html(entry.color)
			definition.harvest = entry.get("harvest", "plant.material")
			definition.weight = float(entry.weight)
			definition.max_biomass = float(entry.get("max_biomass", definition.max_biomass))
			definition.mature_biomass = definition.max_biomass * 0.6
			definition.regrow_rate = float(entry.get("regrow_rate", definition.regrow_rate))
			_table[int(entry.id)] = definition
	return _table


static func config(species: int) -> Dictionary:
	return (table().get(species, {}) as Dictionary)


static func is_valid(species: int) -> bool:
	return table().has(species)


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


## Planting density per terrain. Only grass and forest can host the plant
## layer: ocean, beach, stone and snow stay bare (Issue #21, acceptance #3).
## Total coverage is unchanged by MVP-04A; only the species mix changes.
static func density_for(terrain: int) -> float:
	match terrain:
		TERRAIN_FOREST:
			return 0.62
		TERRAIN_GRASS:
			return 0.32
	return 0.0


## Prototype species mix: 80% generic vegetation, 20% berry shrubs of the
## suitable cells. These are tuning defaults, not a promise that a local area
## contains berries; total plant coverage is decided by density_for().
const BERRY_SHRUB_SHARE: float = 0.20

## Usability weights for one terrain, used with a 0..1 roll. A terrain that
## cannot host anything gets no weights, so this table alone decides where the
## baseline distribution may put vegetation.
static func weights_for(terrain: int, definitions: Dictionary = {}) -> Dictionary:
	if density_for(terrain) <= 0.0:
		return {}
	if definitions.is_empty():
		definitions = table()
	var weights := {WILD: 1.0 - BERRY_SHRUB_SHARE, BERRY_BUSH: BERRY_SHRUB_SHARE}
	for id in definitions:
		if id > MAX_SPECIES:
			weights[id] = definitions[id].weight
	return weights


## Deterministic weighted pick. `roll` is the caller's 0..1 hash value, so this
## function itself has no randomness and no state.
static func pick_species(terrain: int, roll: float, definitions: Dictionary = {}) -> int:
	var weights: Dictionary = weights_for(terrain, definitions)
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
