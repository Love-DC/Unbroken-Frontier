class_name ItemTypes
extends RefCounted

## SDD-02 Phase 1: the smallest stable item-type registry.
##
## IDs are storage identifiers, never display names. Only the three types that
## this phase actually produces are registered; `plant.material` is a generic
## harvest product and does NOT declare the plant edible, fuel or a building
## material. Adding a fourth type is a schema decision, not a display tweak.
##
## The stack limit is centralised here so every producer uses the same number.

const SCHEMA_VERSION: int = 1

const ID_IRON_ORE: String = "ore.iron"
const ID_COPPER_ORE: String = "ore.copper"
const ID_PLANT_MATERIAL: String = "plant.material"
## Issue #34-A: felled trees produce real logs. This is a distinct storage id;
## `plant.material` remains the generic wild-vegetation harvest product.
const ID_WOOD_LOG: String = "wood.log"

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


static func is_valid_id(item_type_id: Variant) -> bool:
	if not (item_type_id is String):
		return false
	return item_type_id == ID_IRON_ORE or item_type_id == ID_COPPER_ORE \
		or item_type_id == ID_PLANT_MATERIAL or item_type_id == ID_WOOD_LOG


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


## Deterministic integer output for a harvested biomass amount. `taken` has
## already been clamped to the plant's biomass by PlantEcology; a partial unit
## yields zero items and the remainder is left on the plant.
static func plant_output(taken: float) -> int:
	if not is_finite(taken) or taken <= 0.0:
		return 0
	var produced: int = int(floor(taken * PLANT_MATERIAL_PER_BIOMASS))
	return clampi(produced, 0, 1_000_000)


## Issue #34-A: integer logs from a tree's growth byte. A mature tree (growth
## 70..100) yields 4..5 logs; a cut stump regrows before it can be felled again,
## so the same tree cannot be harvested twice in one cycle.
const WOOD_LOG_PER_GROWTH: float = 0.05


static func wood_output(growth: float) -> int:
	if not is_finite(growth) or growth <= 0.0:
		return 0
	var produced: int = int(floor(growth * WOOD_LOG_PER_GROWTH))
	return clampi(produced, 0, 1_000_000)
