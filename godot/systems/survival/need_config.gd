class_name NeedConfig
extends RefCounted

const Food = preload("res://scripts/world/food_config.gd")
const Rest = preload("res://scripts/world/rest_config.gd")
const Health = preload("res://scripts/world/health_config.gd")

const FOOD_SCHEMA_VERSION: int = 4
const ENERGY_SCHEMA_VERSION: int = 5
const HEALTH_SCHEMA_VERSION: int = 8
const MAX_HOLDERS: int = 64


## A fresh registry; callers and tests cannot mutate subsequent instances.
static func channels() -> Array:
	return [
		{
			"id": "food", "payload_key": "food", "min": Food.MIN_FOOD, "max": Food.MAX_FOOD,
			"initial": Food.INITIAL_FOOD, "introduced_schema": FOOD_SCHEMA_VERSION,
			"max_holders": MAX_HOLDERS, "requires_complete_roster": false,
			"decay_per_second": Food.DRAIN_PER_SIMULATED_SECOND,
			"tiers": {"routine_start": Food.SEEK_THRESHOLD, "severe_start": Food.SEEK_THRESHOLD,
				"critical_start": Food.MIN_FOOD, "end": Food.SEEK_THRESHOLD},
			"life_action": "eat", "sustained": false,
		},
		{
			"id": "energy", "payload_key": "energy", "min": Rest.MIN_ENERGY, "max": Rest.MAX_ENERGY,
			"initial": Rest.INITIAL_ENERGY, "introduced_schema": ENERGY_SCHEMA_VERSION,
			"max_holders": MAX_HOLDERS, "requires_complete_roster": false,
			"decay_per_second": Rest.DRAIN_PER_SIMULATED_SECOND,
			"tiers": {"routine_start": Rest.REST_START_THRESHOLD, "severe_start": Rest.REST_START_THRESHOLD,
				"critical_start": null, "end": Rest.REST_END_THRESHOLD},
			"life_action": "rest", "sustained": true,
		},
		{
			"id": "health", "payload_key": "health", "min": Health.MIN_HEALTH, "max": Health.MAX_HEALTH,
			"initial": Health.INITIAL_HEALTH, "introduced_schema": HEALTH_SCHEMA_VERSION,
			"max_holders": MAX_HOLDERS, "requires_complete_roster": true,
			"decay_per_second": 0.0,
			"tiers": {"routine_start": null, "severe_start": null, "critical_start": Health.MIN_HEALTH, "end": null},
			"life_action": "", "sustained": false,
		},
	]
