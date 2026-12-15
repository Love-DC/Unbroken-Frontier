extends SceneTree

## Manual pacing diagnostic (not a game scene or a CI gate).
## godot --headless --path godot --script res://scripts/dev/first_hour_pacing_probe.gd
## Drives the production clock and awake need ledgers without a controller,
## movement, dispatch, meals, or rest. "Active seconds" are simulated input to
## the clock, not wall time measured by this run; pauses would add wall time.

const Colony = preload("res://scripts/world/colony_state.gd")
const Clock = preload("res://scripts/world/simulation_clock.gd")
# Verified normal HUD presets in colony_exploration.gd. No capture multiplier.
const PLAYER_SPEEDS: Array[float] = [1.0, 2.0, 3.0]
const FOUNDER: String = "pacing-probe"
const ONE_HOUR: int = 3600
const ACTIVE_SECONDS_LIMIT: int = 24 * ONE_HOUR


func _initialize() -> void:
	for speed: float in PLAYER_SPEEDS:
		print("[UF_PACING] " + JSON.stringify(_sample(speed)))
	quit()


func _sample(speed: float) -> Dictionary:
	var clock := Clock.new()
	var colony := Colony.new()
	colony.ensure_food_values([FOUNDER])
	colony.ensure_energy_values([FOUNDER])
	var first_seek: Variant = 0 if colony.should_seek_food(FOUNDER) else null
	var first_rest: Variant = 0 if colony.should_rest(FOUNDER) else null
	var row: Dictionary = {"speed": speed}
	for active_second in range(1, ACTIVE_SECONDS_LIMIT + 1):
		var sim_delta: float = clock.advance(speed) # One unpaused second at this speed.
		colony.advance_food(sim_delta)
		colony.advance_energy(sim_delta)
		if first_seek == null and colony.should_seek_food(FOUNDER):
			first_seek = active_second
		if first_rest == null and colony.should_rest(FOUNDER):
			first_rest = active_second
		if active_second == ONE_HOUR:
			row["simulation_seconds_at_one_hour"] = clock.world_time
			row["food_at_one_hour_without_meals"] = snappedf(colony.food_value(FOUNDER), 0.001)
			row["energy_at_one_hour_without_rest"] = snappedf(colony.energy_value(FOUNDER), 0.001)
		if active_second >= ONE_HOUR and first_seek != null and first_rest != null:
			break
	# Null signals not reached within the bound, not a failed test.
	row["active_seconds_until_seek_threshold"] = first_seek
	row["active_seconds_until_rest_threshold"] = first_rest
	return row
