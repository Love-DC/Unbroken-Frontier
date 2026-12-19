class_name HealthConfig
extends RefCounted

## Prototype health and survival tuning. Only explicit threats and starvation
## damage living colonists; recovery requires food and rest.
const MIN_HEALTH: float = 0.0
const MAX_HEALTH: float = 100.0
const INITIAL_HEALTH: float = 100.0
## Prototype recovery gate; zero still means death.
const DOWNED_HEALTH: float = 20.0

## Prototype rates per simulated hour, not final balance.
const STARVATION_DAMAGE_PER_HOUR: float = 8.0
const REST_RECOVERY_PER_HOUR: float = 4.0
const RECOVERY_MIN_FOOD: float = 50.0
