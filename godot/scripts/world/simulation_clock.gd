class_name SimulationClock
extends RefCounted

## Single authoritative simulation-time service for the world (SDD-00 §5.4).
##
## One frame produces exactly one `simulation_delta`, which is then handed to
## every time-driven system (today: colonist movement and work cycles). No
## system reads its own node delta for game state.
##
## `world_time` is the accumulated simulated seconds of the *current save slot*.
## It advances only while the simulation is running. There is deliberately no
## wall-clock/offline catch-up: a process that is not running simulates nothing.
##
## This is a plain RefCounted service, not a Node, so it does not depend on
## scene-tree order: the controller ticks it first, then passes the resulting
## delta to the colonists in the same frame.

const SECONDS_PER_COLONY_DAY: float = 1200.0
const SECONDS_PER_COLONY_HOUR: float = SECONDS_PER_COLONY_DAY / 24.0

var world_time: float = 0.0
## Delta produced by the most recent advance() call. Zero while paused.
var simulation_delta: float = 0.0
var paused: bool = false
var advanced_frames: int = 0
var last_error: String = ""


## Advance one simulation frame and return the delta every system must use.
## Paused frames and invalid/negative deltas produce exactly 0 and never touch
## world_time, so no time is banked for a later catch-up.
func advance(delta: float) -> float:
	last_error = ""
	if paused:
		simulation_delta = 0.0
		return 0.0
	if not is_finite(delta) or delta <= 0.0:
		simulation_delta = 0.0
		return 0.0
	simulation_delta = delta
	world_time += delta
	advanced_frames += 1
	return simulation_delta


func set_paused(value: bool) -> void:
	paused = value
	if paused:
		simulation_delta = 0.0


func is_paused() -> bool:
	return paused


## New worlds start at zero with no banked frame, and are never left paused by
## a previous slot. An explicit control call (set_paused) is still required to
## pause the new world.
func reset() -> void:
	world_time = 0.0
	simulation_delta = 0.0
	advanced_frames = 0
	paused = false
	last_error = ""


## Apply the world_time decoded from a save. Missing/null means an older save
## without the field and is treated as a new-world zero. Invalid values are
## refused: silently turning a corrupt time into 0 would be a data loss.
func restore_time(value: Variant) -> bool:
	last_error = ""
	if value == null:
		world_time = 0.0
		simulation_delta = 0.0
		return true
	var t: int = typeof(value)
	var restored: float = 0.0
	if t == TYPE_INT or t == TYPE_FLOAT:
		restored = float(value)
	else:
		last_error = "world_time is not a number"
		return false
	if not is_finite(restored) or restored < 0.0:
		last_error = "world_time is not a finite non-negative number"
		return false
	world_time = restored
	simulation_delta = 0.0
	advanced_frames = 0
	return true
