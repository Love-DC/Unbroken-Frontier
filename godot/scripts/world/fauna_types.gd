class_name FaunaTypes
extends RefCounted

## Central prototype configuration for the wild herbivore layer (Issue #82).
##
## The design baseline (`docs/game-design/natural-resource-ecology-v1.md` §4)
## fixes the *rules*: real individuals with stable ids, grazing that consumes
## actual plant biomass, pair breeding with a real cycle, starvation that stops
## breeding and ends in death, and no timer that refills a depleted population.
## The numbers below are the prototype defaults; they live here instead of being
## scattered through the update code because the design document asks for
## central configuration.
##
## One species only, in the same table shape the plant layer uses: adding a
## later species is a new entry, not a change to the channels or the save format.
##
## All time values are *world seconds* (the shared SimulationClock). The update
## is stepped in fixed ecological slices, so a parameter that changes per step is
## expressed per slice and converted with `per_slice()` where it matters.

const NONE: int = 0
## The single wild herbivore of the first version.
const HERBIVORE: int = 1
const MAX_SPECIES: int = HERBIVORE

## Sex is a persisted field, because "one male, one female" is the breeding rule
## and it must survive a reload.
const SEX_FEMALE: int = 0
const SEX_MALE: int = 1

## Breeding state. Idle animals graze and wander; a breeding animal stays at the
## birth site for the cycle and does not pair again until its cooldown expires.
const PHASE_IDLE: int = 0
const PHASE_BREEDING: int = 1
const MAX_PHASE: int = PHASE_BREEDING

## Schema limits, used by the strict decoder. They are deliberately wider than
## the prototype table so a future tuning pass does not need a format change.
const AGE_LIMIT: float = 1000000.0
const HUNGER_LIMIT: float = 100.0
const CONDITION_LIMIT: float = 1.0
## Hard population bound per chunk. It is what keeps one ecological slice bounded
## (a slice costs at most this many individuals) and what stops a well-fed
## population from growing without limit -- there is no timer-based cap elsewhere.
const MAX_ANIMALS_PER_CHUNK: int = 24
## The decoder refuses a payload above this; it is the same bound, named
## separately so a format change is visible.
const MAX_ANIMALS_PER_RECORD: int = MAX_ANIMALS_PER_CHUNK

## Terrain ids, duplicated on purpose: importing ChunkGenerator here would create
## a preload cycle (generator -> chunk data -> fauna types -> generator).
const TERRAIN_OCEAN: int = 0
const TERRAIN_BEACH: int = 1
const TERRAIN_GRASS: int = 2
const TERRAIN_FOREST: int = 3
const TERRAIN_STONE: int = 4
const TERRAIN_SNOW: int = 5

const Content := preload("res://scripts/rules/active_content.gd")
const DEFAULT_HUNT_DROP := {"item": "food.raw_meat", "count": 1}

static var _table: Dictionary = {}
static var _bound_source: Array = []
static var _bound_table: Dictionary = {}


static func table() -> Dictionary:
	if _table.is_empty():
		_table = {
			HERBIVORE: {
				"name": "wild herbivore",
				"color": Color(0.66, 0.48, 0.28),
				"male_color": Color(0.47, 0.33, 0.20),
				"young_color": Color(0.78, 0.64, 0.44),
				# A baseline animal is an established adult; born animals need
				# this much simulated age before they can breed.
				"mature_age": 90.0,
				# Habitat: the same terrains that can carry the plant layer, so
				# "there is food here" and "an animal may live here" agree.
				"suitability": {
					TERRAIN_GRASS: 1.0,
					TERRAIN_FOREST: 0.8,
				},
				# Baseline density per suitable, uncorrupted cell. A chunk of
				# 32x32 with roughly 40% suitable ground lands near 12 animals,
				# which is half the population bound.
				"density": 0.03,
				# Chebyshev range for finding plants and for stepping.
				"activity_radius": 6,
				# Hunger rises every slice; a bite removes a fixed amount and
				# relieves a fixed amount of hunger. One biomass unit is one bite,
				# so grazing is measured in the plant layer's own units.
				"hunger_per_slice": 12.0,
				"bite_biomass": 1.0,
				"bite_relief": 30.0,
				# Breeding preconditions.
				"hunger_breed_max": 45.0,
				"condition_breed_min": 0.6,
				"pair_range": 4,
				# A successful cycle takes this long and then yields one offspring.
				"gestation": 120.0,
				# Both parents rest this long before they may pair again.
				"cooldown": 180.0,
				# Food and birth-site checks.
				"birth_radius": 2,
				"birth_food_radius": 4,
				"birth_food_min": 2.0,
				# Starvation: above this hunger the animal loses condition and may
				# not breed; condition reaching zero is death.
				"starve_hunger": 70.0,
				"condition_loss_per_slice": 0.04,
				"condition_gain_per_slice": 0.01,
				"condition_gain_hunger_max": 40.0,
			},
		}
	if Content.fauna.is_empty():
		return _table
	if not is_same(_bound_source, Content.fauna):
		_bound_source = Content.fauna
		_bound_table = _table.duplicate(true)
		for entry in _bound_source:
			var definition: Dictionary = _table[HERBIVORE].duplicate(true)
			definition.name = entry.name
			if entry.has("mature_age_seconds"):
				definition["mature_age"] = float(entry.mature_age_seconds)
			definition["hunt_drop"] = entry.get("drop", {})
			definition.color = Color(0.20, 0.72, 0.69) if entry.appearance == "coat.teal" else Color(0.74, 0.53, 0.25)
			_bound_table[int(entry.species_id)] = definition
	return _bound_table


## Native shape remains one inedible ingredient. Unconfigured MOD species
## stay observation-only rather than falling back to a native drop.
static func hunt_drop(species: int) -> Dictionary:
	if species == HERBIVORE:
		return DEFAULT_HUNT_DROP
	return (table().get(species, {}) as Dictionary).get("hunt_drop", {})


static func extension_species_ids() -> Array[int]:
	var ids: Array[int] = []
	for entry in Content.fauna:
		ids.append(int(entry.species_id))
	return ids


static func bound_species_source() -> Array:
	return Content.fauna


static func config(species: int) -> Dictionary:
	return (table().get(species, {}) as Dictionary)


static func is_valid(species: int) -> bool:
	return table().has(species)


static func name_for(species: int) -> String:
	if species == NONE:
		return "none"
	return str(config(species).get("name", "unknown"))


static func color_for(species: int, sex: int = SEX_FEMALE, young: bool = false) -> Color:
	var entry: Dictionary = config(species)
	if young:
		return entry.get("young_color", Color(0.7, 0.6, 0.45)) as Color
	if sex == SEX_MALE:
		return entry.get("male_color", Color(0.45, 0.32, 0.2)) as Color
	return entry.get("color", Color(0.62, 0.46, 0.28)) as Color


static func mature_age(species: int) -> float:
	return float(config(species).get("mature_age", 0.0))


static func suitability(species: int, terrain: int) -> float:
	var map: Dictionary = config(species).get("suitability", {}) as Dictionary
	return float(map.get(terrain, 0.0))


static func density(species: int) -> float:
	return float(config(species).get("density", 0.0))


static func activity_radius(species: int) -> int:
	return int(config(species).get("activity_radius", 0))


static func hunger_per_slice(species: int) -> float:
	return float(config(species).get("hunger_per_slice", 0.0))


static func bite_biomass(species: int) -> float:
	return float(config(species).get("bite_biomass", 0.0))


static func bite_relief(species: int) -> float:
	return float(config(species).get("bite_relief", 0.0))


static func hunger_breed_max(species: int) -> float:
	return float(config(species).get("hunger_breed_max", 0.0))


static func condition_breed_min(species: int) -> float:
	return float(config(species).get("condition_breed_min", 0.0))


static func pair_range(species: int) -> int:
	return int(config(species).get("pair_range", 0))


static func gestation(species: int) -> float:
	return float(config(species).get("gestation", 0.0))


static func cooldown(species: int) -> float:
	return float(config(species).get("cooldown", 0.0))


static func birth_radius(species: int) -> int:
	return int(config(species).get("birth_radius", 0))


static func birth_food_radius(species: int) -> int:
	return int(config(species).get("birth_food_radius", 0))


static func birth_food_min(species: int) -> float:
	return float(config(species).get("birth_food_min", 0.0))


static func starve_hunger(species: int) -> float:
	return float(config(species).get("starve_hunger", 0.0))


static func condition_loss_per_slice(species: int) -> float:
	return float(config(species).get("condition_loss_per_slice", 0.0))


static func condition_gain_per_slice(species: int) -> float:
	return float(config(species).get("condition_gain_per_slice", 0.0))


static func condition_gain_hunger_max(species: int) -> float:
	return float(config(species).get("condition_gain_hunger_max", 0.0))


## True when the terrain can host the species at all (ocean, beach, stone and
## snow are bare -- the same set the plant layer refuses).
static func terrain_habitable(species: int, terrain: int) -> bool:
	return suitability(species, terrain) > 0.0
