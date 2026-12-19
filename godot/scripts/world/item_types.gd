class_name ItemTypes
extends RefCounted

## SDD-02 Phase 1: the smallest stable item-type registry.
##
## Stable storage identifiers map to display keys. Only the active world's
## validated crops and items extend the bundled definitions.
##
## The stack limit is centralised here so every producer uses the same number.

const SCHEMA_VERSION: int = 1

const ID_IRON_ORE: String = "ore.iron"
const ID_COPPER_ORE: String = "ore.copper"
const ID_PLANT_MATERIAL: String = "plant.material"
## Issue #34-A: felled trees produce real logs. This is a distinct storage id;
## `plant.material` remains the generic wild-vegetation harvest product.
const ID_WOOD_LOG: String = "wood.log"
## MVP-04A: the one edible item of the first food slice. It is a real ground-item
## id with the same stack/persistence rules as every other id here; it is NOT an
## alias for plant.material, which remains inedible.
const ID_FOOD_BERRY: String = "food.berry"
const ID_FOOD_MEAL: String = "food.meal"
## A transportable ingredient, not a meal or a raw emergency food.
const ID_FOOD_RAW_MEAT: String = "food.raw_meat"
## MVP-05-B: the first manufactured item. One log becomes one plank at a
## wood_workshop; planks are a real ground stack / storage / cargo id like any
## other, which is what lets existing hauling carry them back into storage.
## Nothing consumes planks yet -- that is a later slice of Issue #55.
const ID_WOOD_PLANK: String = "wood.plank"
const ID_IRON_INGOT: String = "metal.iron"
const ID_COPPER_INGOT: String = "metal.copper"
const Active := preload("res://scripts/rules/active_content.gd")
const Builtin := preload("res://scripts/rules/builtin_items.gd")

const MAX_STACK_COUNT: int = 255

## Prototype carry capacity per colonist (Issue #30). One active cargo stack per
## colonist, so this must stay <= MAX_STACK_COUNT: a carried stack is the same
## kind of record as a ground stack and is refused if it cannot be represented.
## This is a prototype parameter, NOT a balance value.
const CARRY_CAPACITY: int = 60

## Prototype conversion, not a final balance value. Biomass is a float, items
## are integers: the remainder stays on the plant instead of being rounded up.
const PLANT_MATERIAL_PER_BIOMASS: float = 1.0

const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")


static func is_valid_id(item_type_id: Variant) -> bool:
	return item_type_id is String and (is_builtin(item_type_id) or Active.crops.has(item_type_id) \
		or Active.registered_items.has(item_type_id))


static func is_builtin(id: String) -> bool:
	return Builtin.definitions().has(id)


static func all_ids() -> Array:
	var ids := Builtin.definitions().keys() + Active.crops.keys() + Active.registered_items.keys()
	ids.sort()
	return ids


static func display_key(id: String) -> String:
	var definitions := Builtin.definitions()
	if definitions.has(id):
		return definitions[id].name
	return Active.crops.get(id, Active.registered_items.get(id, id))


static func food_restore(id: String) -> float:
	var definitions := Builtin.definitions()
	if definitions.has(id):
		return float(definitions[id].profile.get("restore", 0.0))
	var profile: Dictionary = Active.food_profiles.get(id, {})
	return float(profile.get("restore", 0.0))


static func is_valid_count(count: Variant) -> bool:
	if typeof(count) != TYPE_INT:
		return false
	return int(count) >= 1 and int(count) <= MAX_STACK_COUNT


static func ore_item_id(ore_id: int) -> String:
	match ore_id:
		SurfaceOreScript.ORE_IRON:
			return ID_IRON_ORE
		SurfaceOreScript.ORE_COPPER:
			return ID_COPPER_ORE
	return ""


## Prototype conversion for berries: one integer item per unit of harvested
## biomass, with any fractional remainder left on the plant. Same rule and same
## central style as plant.material; neither id is derived from the other.
const FOOD_BERRY_PER_BIOMASS: float = 1.0

## Deterministic integer output for a harvested biomass amount. `taken` has
## already been clamped to the plant's biomass by PlantEcology; a partial unit
## yields zero items and the remainder is left on the plant.
static func plant_output(taken: float, per_biomass: float = PLANT_MATERIAL_PER_BIOMASS) -> int:
	if not is_finite(taken) or taken <= 0.0 or not is_finite(per_biomass) or per_biomass <= 0.0:
		return 0
	var produced: int = int(floor(taken * per_biomass))
	return clampi(produced, 0, 1_000_000)


## The item a plant species produces. This is the single place where the two
## species map to two different storage ids; WILD stays plant.material.
static func harvest_item_id(species: int) -> String:
	if species == PlantTypesScript.BERRY_BUSH:
		return ID_FOOD_BERRY
	if species > PlantTypesScript.MAX_SPECIES:
		return PlantTypesScript.config(species).get("harvest", ID_PLANT_MATERIAL)
	return ID_PLANT_MATERIAL


## Integer output for one harvested species, using that species' conversion.
static func harvest_output(species: int, taken: float) -> int:
	if species == PlantTypesScript.BERRY_BUSH:
		return plant_output(taken, FOOD_BERRY_PER_BIOMASS)
	return plant_output(taken)


## Issue #34-A: integer logs from a tree's growth byte. A mature tree (growth
## 70..100) yields 4..5 logs; a cut stump regrows before it can be felled again,
## so the same tree cannot be harvested twice in one cycle.
const WOOD_LOG_PER_GROWTH: float = 0.05


static func wood_output(growth: float) -> int:
	if not is_finite(growth) or growth <= 0.0:
		return 0
	var produced: int = int(floor(growth * WOOD_LOG_PER_GROWTH))
	return clampi(produced, 0, 1_000_000)
