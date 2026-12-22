class_name RestConfig
extends RefCounted

## MVP-04B: the single place for prototype rest/energy numbers (SDD-07 §3).
##
## These are GPT-recommended tuning defaults, NOT confirmed balance decisions.
## A playtest may change them here; no gameplay script should carry its own copy.
##
## The two thresholds are deliberately far apart. A single threshold would make
## a colonist flip between resting and working on consecutive frames; with a
## start at 25 and an end at 85 one rest cycle always lasts long enough to be
## worth watching.

const Clock = preload("res://scripts/world/simulation_clock.gd")

const INITIAL_ENERGY: float = 100.0
const MIN_ENERGY: float = 0.0
const MAX_ENERGY: float = 100.0

## Prototype: a completed bed restores energy 50% faster than ground rest.
const BED_RESTORE_MULTIPLIER: float = 1.5
## Completed beds in fully enclosed, completely roofed rooms recover a
## modest additional 10% over the normal completed bed.
const SHELTERED_BED_RESTORE_MULTIPLIER: float = 1.10
## Prototype comfort tuning, not a temperature model or an external game's value.
const FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER: float = 1.05
const BED_SEARCH_RADIUS: int = 18
const BED_PATH_ATTEMPTS: int = 4

## At or below this value a colonist interrupts ordinary work and rests where
## it stands.
const REST_START_THRESHOLD: float = 25.0
## A rest that started is kept until this value, so the two thresholds form the
## hysteresis band described in the spec.
const REST_END_THRESHOLD: float = 85.0

## 16 colony hours awake, 8 hours in a normal bed; other surfaces keep their factors.
const DRAIN_PER_SIMULATED_SECOND: float = (REST_END_THRESHOLD - REST_START_THRESHOLD) / (16.0 * Clock.SECONDS_PER_COLONY_HOUR)
const RESTORE_PER_SIMULATED_SECOND: float = (REST_END_THRESHOLD - REST_START_THRESHOLD) / (8.0 * Clock.SECONDS_PER_COLONY_HOUR * BED_RESTORE_MULTIPLIER)
const DRAIN_PER_SIMULATED_HOUR: float = 3600.0 * DRAIN_PER_SIMULATED_SECOND
const RESTORE_PER_SIMULATED_HOUR: float = 3600.0 * RESTORE_PER_SIMULATED_SECOND


static func config() -> Dictionary:
	return {
		"initial": INITIAL_ENERGY,
		"min": MIN_ENERGY,
		"max": MAX_ENERGY,
		"drain_per_simulated_hour": DRAIN_PER_SIMULATED_HOUR,
		"drain_per_simulated_second": DRAIN_PER_SIMULATED_SECOND,
		"restore_per_simulated_hour": RESTORE_PER_SIMULATED_HOUR,
		"restore_per_simulated_second": RESTORE_PER_SIMULATED_SECOND,
		"rest_start_threshold": REST_START_THRESHOLD,
		"rest_end_threshold": REST_END_THRESHOLD,
	}
