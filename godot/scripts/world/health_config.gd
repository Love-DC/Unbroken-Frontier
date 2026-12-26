class_name HealthConfig
extends RefCounted

## Prototype health and survival tuning. Only explicit threats and starvation
## damage living colonists; recovery requires food and rest.
const MIN_HEALTH: float = 0.0
const MAX_HEALTH: float = 100.0
const INITIAL_HEALTH: float = 100.0
## Prototype recovery gate; zero still means death.
const DOWNED_HEALTH: float = 20.0

## Prototype balance per visible colony day; the existing health ledger takes raw hours.
const Clock = preload("res://scripts/world/simulation_clock.gd")
const STARVATION_DAMAGE_PER_COLONY_DAY: float = 25.0
const REST_RECOVERY_PER_COLONY_DAY: float = 12.0
const STARVATION_DAMAGE_PER_HOUR: float = STARVATION_DAMAGE_PER_COLONY_DAY * 3600.0 / Clock.SECONDS_PER_COLONY_DAY
const REST_RECOVERY_PER_HOUR: float = REST_RECOVERY_PER_COLONY_DAY * 3600.0 / Clock.SECONDS_PER_COLONY_DAY
const RECOVERY_MIN_FOOD: float = 50.0
