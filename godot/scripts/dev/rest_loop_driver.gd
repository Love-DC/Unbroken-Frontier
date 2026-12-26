extends Node

## Issue #46 / MVP-04B evidence driver.
##
## Exercises the shipped controller, ColonyState, Colonist, HUD text and save
## pipeline rather than a parallel test implementation. Modes (after `--`):
##   (none)                    full in-process suite and fixture writer
##   --uf-rest-mode=rates_only  rate config, energy ledger bounds and awake controller steps only
##   --uf-rest-mode=legacy     read a v4 (pre-energy) colony fixture at real game start
##   --uf-rest-mode=broken     read an invalid energy fixture at real game start
##   --uf-rest-mode=process    read a previous process' save in a new process
##   --uf-rest-mode=gui        leave a live work/rest scene running for screenshots
##
## Every assertion prints [PASS]/[FAIL] and lands in a JSON report next to the
## run logs.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const RestConfigScript = preload("res://scripts/world/rest_config.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const FixturePages = preload("res://scripts/dev/save_fixture_pages.gd")

const REPORT_PATH: String = "user://rest_loop_report.json"
const LEGACY_REPORT_PATH: String = "user://rest_loop_legacy_report.json"
const BROKEN_REPORT_PATH: String = "user://rest_loop_broken_report.json"
const PROCESS_REPORT_PATH: String = "user://rest_loop_process_report.json"

const SLOT_MAIN: String = "rest_main"
const SLOT_LEGACY: String = "rest_legacy"
const SLOT_BROKEN: String = "rest_broken"
const SLOT_PROCESS: String = "rest_process"
const SLOT_GUI: String = "rest_gui"

## Capture speeds. GUI_SCALE is used while waiting for a state the controller
## must reach on its own (energy falling through the start threshold, a rest
## running to the end threshold); GUIDED_SCALE is used for the one hold that has
## to show a work cycle visibly progressing. Screenshot holds that must show a
## readable, non-moving number drop back to 1.0.
const GUI_SCALE: float = 12.0
const GUIDED_SCALE: float = 3.0

## Colonist0 spawns on tile (1,1); a vein on (3,1) is reachable across open
## ground. Colonist1 spawns on (8,4). The pile tile (1,2) is adjacent to the
## spawn tile and holds no ore, so the food and rest fixtures never collide.
const HOME_A: Vector2i = Vector2i(1, 1)
const HOME_B: Vector2i = Vector2i(8, 4)
const ORE: Vector2i = Vector2i(3, 1)
const PILE: Vector2i = Vector2i(1, 2)
const WALK_TARGET: Vector2i = Vector2i(5, 5)
const EVENTUALLY: Vector2i = Vector2i(-1000000, -1000000)

var _mode: String = "full"
var _controller: Node = null
var _checks: Dictionary = {}
var _order: Array = []
var _report: Dictionary = {}
var _shot_prefix: String = ""
var _cycle_count: int = 0
var _gui_log_timer: float = 0.0


func _ready() -> void:
	_controller = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-rest-mode="):
			_mode = arg.trim_prefix("--uf-rest-mode=")
		elif arg.begins_with("--uf-shot-prefix="):
			_shot_prefix = arg.trim_prefix("--uf-shot-prefix=")
	_report = {
		"mode": _mode,
		"engine": Engine.get_version_info().get("string", "unknown"),
		"schema": ColonyStateScript.SCHEMA_VERSION,
		"energy_item_id": "energy",
	}
	if _mode == "legacy":
		await _run_legacy()
	elif _mode == "broken":
		await _run_broken()
	elif _mode == "process":
		await _run_process()
	elif _mode in ["shelter_choice", "shelter_wake", "shelter_wake_read"]:
		await _run_shelter_choice()
	elif _mode == "sealed_room_beds":
		await _run_sealed_room_beds()
	elif _mode == "gui":
		await _run_gui()
	else:
		await _run_full()


func _process(delta: float) -> void:
	if _mode != "gui" or _controller == null:
		return
	_gui_log_timer += delta
	if _gui_log_timer < 1.0:
		return
	_gui_log_timer = 0.0
	var ids: Array = _controller.call("colonist_ids")
	if ids.is_empty():
		return
	print("[REST_GUI_STATE] %s" % JSON.stringify(_controller.call("energy_state", str(ids[0]))))


# ---------------------------------------------------------------------------
# full suite
# ---------------------------------------------------------------------------

func _run_full() -> void:
	await _wait_frames(4)
	# Every assertion below feeds the controller an explicit delta and expects it
	# to be used verbatim, so the capture-only time knob is pinned back to 1.
	_controller.set("simulation_scale", 1.0)
	_check("world_ready", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("new_world_started", bool(_controller.call("start_new_world", SLOT_MAIN)),
		str(_controller.call("last_switch_error")))
	# Chunk activation waits one or more real frames. Freeze the simulation during
	# that fixture setup so the first behavior assertions observe the documented
	# full-energy defaults, independent of device speed or filesystem latency.
	_controller.call("set_simulation_paused", true)
	var active: bool = await _wait_active(Vector2i(0, 0))
	_check("fixture_chunk_active", active, "chunk=(0,0)")
	_controller.call("set_simulation_paused", false)
	# The controller's own per-frame tick is suspended so every simulation frame
	# below is one explicit call from this driver. The streamer keeps running.
	_controller.set_process(false)
	await _clear_fixture_ore()

	await _test_config_and_defaults()
	await _test_energy_ledger_bounds()
	await _test_awake_drain()
	if _mode == "rates_only":
		_finish("user://rest_rates_report.json", "REST_RATES_RESULT")
		return
	await _test_rest_restore()
	_test_bed_rest()
	await _test_interrupt_auto_work()
	await _test_two_resters()
	await _test_resume_work()
	await _test_manual_command()
	await _test_food_outranks_rest()
	await _test_no_food_keeps_resting()
	await _test_no_commit_while_resting()
	await _test_pause()
	await _test_migration()
	await _test_invalid_energy()
	await _test_ui()
	await _test_persistence()

	_write_fixtures()
	_finish(REPORT_PATH, "REST_RESULT")


## The prototype numbers live in exactly one place and must not drift from the
## spec table; the new-colonist default is the same 100 the ledger documents.
func _test_config_and_defaults() -> void:
	var cfg: Dictionary = RestConfigScript.config()
	_check("rest_config_values",
		float(cfg["initial"]) == 100.0 \
			and float(cfg["min"]) == 0.0 \
			and float(cfg["max"]) == 100.0 \
			and is_equal_approx(float(cfg["drain_per_simulated_second"]) * 50.0, 3.75) \
			and is_equal_approx(float(cfg["restore_per_simulated_second"]) * 50.0, 5.0) \
			and float(cfg["rest_start_threshold"]) == 25.0 \
			and float(cfg["rest_end_threshold"]) == 85.0,
		JSON.stringify(cfg))
	_check("rest_thresholds_form_a_hysteresis_band",
		RestConfigScript.REST_START_THRESHOLD < RestConfigScript.REST_END_THRESHOLD,
		"start=%.1f end=%.1f" % [RestConfigScript.REST_START_THRESHOLD,
			RestConfigScript.REST_END_THRESHOLD])
	var report: Array = _controller.call("energy_report")
	_check("new_colonist_energy_is_100", report.size() == 2 \
		and is_equal_approx(float((report[0] as Dictionary).get("energy", -1.0)), 100.0) \
		and is_equal_approx(float((report[1] as Dictionary).get("energy", -1.0)), 100.0),
		JSON.stringify(report))
	var row: Dictionary = _row(_id0())
	_check("work_report_carries_energy_and_rest",
		row.has("energy") and row.has("resting") and row.has("needs_rest") \
			and not bool(row.get("resting", true)) \
			and is_equal_approx(float(row.get("energy", -1.0)), 100.0),
		"energy=%s resting=%s" % [str(row.get("energy", "?")), str(row.get("resting", "?"))])


## Bounds and invalid inputs belong to the authoritative ledger, so they are
## checked directly instead of through 12 simulated hours of gameplay.
func _test_energy_ledger_bounds() -> void:
	var probe: Object = ColonyStateScript.new()
	probe.call("ensure_energy_values", ["probe-a"])
	_check("energy_setter_rejects_out_of_range",
		not bool(probe.call("set_energy_value", "probe-a", -1.0)) \
			and not bool(probe.call("set_energy_value", "probe-a", 101.0)) \
			and not bool(probe.call("set_energy_value", "probe-a", NAN)) \
			and not bool(probe.call("set_energy_value", "probe-a", INF)),
		str(probe.get("last_error")))
	_check("energy_setter_refuses_unknown_holder",
		not bool(probe.call("set_energy_value", "nobody", 50.0)),
		str(probe.get("last_error")))
	probe.call("set_energy_value", "probe-a", 99.0)
	probe.call("advance_energy", 3600.0, ["probe-a"])
	_check("restore_clamps_at_100",
		is_equal_approx(float(probe.call("energy_value", "probe-a")), 100.0),
		"energy=%.4f" % float(probe.call("energy_value", "probe-a")))
	probe.call("set_energy_value", "probe-a", 1.0)
	probe.call("advance_energy", 360000.0, [])
	_check("drain_clamps_at_0",
		is_equal_approx(float(probe.call("energy_value", "probe-a")), 0.0),
		"energy=%.4f" % float(probe.call("energy_value", "probe-a")))
	probe.call("set_energy_value", "probe-a", 50.0)
	var changed_zero: int = int(probe.call("advance_energy", 0.0, ["probe-a"]))
	var changed_negative: int = int(probe.call("advance_energy", -5.0, ["probe-a"]))
	var changed_nan: int = int(probe.call("advance_energy", NAN, ["probe-a"]))
	_check("invalid_delta_is_a_no_op",
		changed_zero == 0 and changed_negative == 0 and changed_nan == 0 \
			and is_equal_approx(float(probe.call("energy_value", "probe-a")), 50.0),
		"energy=%.4f" % float(probe.call("energy_value", "probe-a")))


## One colony hour is 50 simulated seconds; two half steps must drain the same energy.
func _test_awake_drain() -> void:
	_set_energy_all(100.0)
	_hold_food(100.0)
	_advance(1, 50.0)
	var one_hour: float = _energy(_id0())
	_check("awake_drain_matches_config",
		absf(one_hour - 96.25) < 0.001,
		"energy=%.4f expected=96.25 (one colony hour)" % one_hour)
	_set_energy_all(100.0)
	_advance(2, 25.0)
	var two_halves: float = _energy(_id0())
	_check("drain_is_linear_in_simulation_delta",
		absf(two_halves - 96.25) < 0.001,
		"energy=%.4f expected=96.25" % two_halves)
	_check("awake_colonist_does_not_rest", not _resting(_id0()) \
		and not _resting(_id1()))
	# A shipped 60 fps frame must still reach the ledger, not just a coarse test step.
	_set_energy_all(50.0)
	_advance(1, 1.0 / 60.0)
	_check("one_frame_at_sixty_fps_registers",
		_energy(_id0()) < 50.0,
		"energy=%.6f" % _energy(_id0()))


## Sample ground recovery inside the hysteresis band, before waking or saturation.
func _test_rest_restore() -> void:
	_reset_world()
	_hold_food(100.0)
	_controller.call("debug_set_energy", _id0(), 24.0)
	_advance(1, 0.5)
	_check("low_energy_starts_rest", _resting(_id0()),
		"energy=%.3f" % _energy(_id0()))
	_check("rest_holds_no_work_claim", (_controller.call("work_claims") as Dictionary).is_empty(),
		JSON.stringify(_controller.call("work_claims")))
	var before: float = _energy(_id0())
	_advance(100, 0.5)
	var after: float = _energy(_id0())
	_check("rest_restores_matches_config",
		absf((after - before) - 5.0) < 0.01,
		"delta=%.4f expected=5.0 in 50s on ground" % (after - before))
	_check("rest_is_kept_above_start_threshold",
		_resting(_id0()) and after > RestConfigScript.REST_START_THRESHOLD \
			and after < RestConfigScript.REST_END_THRESHOLD,
		"energy=%.2f resting=%s" % [after, str(_resting(_id0()))])


## Real controller + finished building; no test-only rest implementation.
func _test_bed_rest() -> void:
	_reset_world()
	var placed: Dictionary = _controller.call("place_building", "wood_bed", HOME_A)
	_check("bed_fixture_placed", bool(placed.get("ok", false)), str(placed))
	if not bool(placed.get("ok", false)):
		return
	var id: String = str(placed.get("id", ""))
	_controller.call("debug_set_energy", _id0(), 24.0)
	_advance(1, 0.5)
	_check("completed_bed_rest", _resting(_id0()) and bool((_controller.call("energy_state", _id0()) as Dictionary).get("in_bed", false)), _state_line(_id0()))
	var before: float = _energy(_id0())
	_advance(100, 0.5)
	_check("bed_rest_recovers_faster_than_ground", _resting(_id0()) and bool((_controller.call("energy_state", _id0()) as Dictionary).get("in_bed", false)) and absf(_energy(_id0()) - before - 7.5) < 0.01, _state_line(_id0()))
	_reset_world()
	_controller.call("teleport_colonist", 0, _tile_center(ORE))
	_controller.call("debug_set_energy", _id0(), 24.0)
	_controller.call("debug_set_energy", _id1(), 24.0)
	_advance(1, 0.5)
	_check("tired_colonist_walks_to_bed", str(_node(0).get("work_source")) == "rest_travel", _state_line(_id0()))
	_check("second_colonist_falls_back_to_ground", _resting(_id1()) and not bool((_controller.call("energy_state", _id1()) as Dictionary).get("in_bed", false)), _state_line(_id1()))
	var reached: bool = _advance_until(func() -> bool:
		return _resting(_id0()) and bool((_controller.call("energy_state", _id0()) as Dictionary).get("in_bed", false)), 100, 0.5)
	_check("bed_trip_reaches_sleeping_tile", reached, _state_line(_id0()))
	_check("bed_can_be_demolished", bool(_controller.call("demolish_building", id)), id)
	before = _energy(_id0())
	_advance(100, 0.5)
	_check("destroyed_bed_rest_returns_to_ground_rate", _resting(_id0()) and not bool((_controller.call("energy_state", _id0()) as Dictionary).get("in_bed", true)) and absf(_energy(_id0()) - before - 5.0) < 0.01, _state_line(_id0()))


## Low energy must stop ordinary automatic work, release the reservation and
## leave nothing that could still commit.
func _test_interrupt_auto_work() -> void:
	_reset_world()
	_hold_food(100.0)
	var planted: bool = await _plant_ore_observed(ORE, 3)
	_check("ore_fixture_observed", planted, "ore=%d" % _remaining(ORE))
	_set_priority(_id0(), "mining", WorkSettingsScript.ENABLED_PRIORITY)
	_controller.call("debug_dispatch_now")
	_check("auto_work_claimed", _claim(_mine_key(ORE)) == _id0(),
		"claims=%s" % JSON.stringify(_controller.call("work_claims")))
	# A long cycle keeps one big delta from completing (and consuming) a unit of
	# ore while this test is only interested in the interruption.
	_controller.call("set_colonist_work_period", 0, 600.0)
	var started: bool = _advance_until(func() -> bool: return _working(_id0()), 60, 0.5)
	_check("auto_work_started", started, JSON.stringify(_controller.call("colonist_work_state", 0)))
	_controller.call("debug_set_energy", _id0(), 25.6)
	var steps: int = 0
	while _energy(_id0()) > RestConfigScript.REST_START_THRESHOLD and steps < 120:
		_advance(1, 0.5)
		steps += 1
	_check("low_energy_interrupts_auto_work",
		_resting(_id0()) and not bool(_node(0).get("has_work_target")),
		"energy=%.2f steps=%d state=%s" % [_energy(_id0()), steps,
			JSON.stringify(_controller.call("colonist_work_state", 0))])
	_check("interrupt_released_the_claim",
		_claim(_mine_key(ORE)) == "" \
			and (_controller.call("work_claims") as Dictionary).is_empty(),
		JSON.stringify(_controller.call("work_claims")))
	_check("interrupt_cleared_the_unfinished_cycle",
		absf(float((_controller.call("colonist_work_state", 0) as Dictionary).get("progress_seconds", -1.0))) < 0.001,
		JSON.stringify(_controller.call("colonist_work_state", 0)))
	# The dispatch pass keeps running while the colonist rests. It must not hand
	# the same target back and cancel it again ("claim churn").
	_controller.call("debug_dispatch_now")
	_advance(2, 0.5)
	_check("dispatch_skips_a_resting_colonist",
		_resting(_id0()) and not bool(_node(0).get("has_work_target")) \
			and _claim(_mine_key(ORE)) == "",
		"claims=%s" % JSON.stringify(_controller.call("work_claims")))


## Rest is personal: two colonists can do it at once, with no shared target and
## no shared reservation.
func _test_two_resters() -> void:
	_hold_food(100.0)
	_controller.call("debug_set_energy", _id1(), 20.0)
	_advance(1, 0.5)
	_check("two_colonists_rest_at_once", _resting(_id0()) and _resting(_id1()),
		"%s / %s" % [_state_line(_id0()), _state_line(_id1())])
	_check("rest_needs_no_shared_target",
		(_controller.call("work_claims") as Dictionary).is_empty(),
		JSON.stringify(_controller.call("work_claims")))
	var before0: float = _energy(_id0())
	var before1: float = _energy(_id1())
	var rest_pos: Vector2 = _controller.call("colonist_positions")[0] as Vector2
	_advance(100, 0.5)
	_check("resters_recover_independently",
		_resting(_id0()) and _resting(_id1()) \
			and absf(_energy(_id0()) - before0 - 5.0) < 0.01 \
			and absf(_energy(_id1()) - before1 - 5.0) < 0.01 \
			and absf(_energy(_id0()) - _energy(_id1())) > 4.0,
		"%.2f / %.2f" % [_energy(_id0()), _energy(_id1())])
	_check("rest_does_not_move_the_colonist",
		(_controller.call("colonist_positions")[0] as Vector2).distance_to(rest_pos) < 0.001,
		"%s -> %s" % [str(rest_pos), str(_controller.call("colonist_positions")[0])])


## Reaching the upper threshold ends rest and makes the colonist available to the
## ordinary scheduler again.
func _test_resume_work() -> void:
	_hold_food(100.0)
	var steps: int = 0
	while _resting(_id0()) and steps < 1400:
		_advance(1, 0.5)
		steps += 1
	_check("rest_ends_at_the_end_threshold",
		steps > 0 and not _resting(_id0()) and _energy(_id0()) >= RestConfigScript.REST_END_THRESHOLD \
			and _energy(_id0()) <= RestConfigScript.REST_END_THRESHOLD + 0.101,
		"energy=%.2f steps=%d" % [_energy(_id0()), steps])
	_controller.call("debug_dispatch_now")
	_advance(1, 0.5)
	_check("work_resumes_after_rest",
		_claim(_mine_key(ORE)) == _id0() or bool(_node(0).get("has_work_target")),
		"claims=%s state=%s" % [JSON.stringify(_controller.call("work_claims")),
			JSON.stringify(_controller.call("colonist_work_state", 0))])


## A player order outranks rest, drains energy while it runs, and lets the need
## be re-evaluated the moment the order ends.
func _test_manual_command() -> void:
	_reset_world()
	_hold_food(100.0)
	_controller.call("debug_set_energy", _id0(), 12.0)
	_advance(1, 0.5)
	_check("resting_before_manual_order", _resting(_id0()),
		"energy=%.2f" % _energy(_id0()))
	_controller.call("select_colonist", 0)
	var moved: bool = _move_somewhere()
	_check("manual_move_interrupts_rest",
		moved and not _resting(_id0()) \
			and bool(_node(0).get("has_move_target")) \
			and str(_node(0).get("work_source")) == "manual",
		JSON.stringify(_controller.call("colonist_work_state", 0)))
	# One short frame is enough: the order is still running, the energy therefore
	# falls instead of recovering, and rest does not start underneath it. A long
	# frame would finish the walk first and let rest resume, which is what the
	# next assertion is for.
	var before: float = _energy(_id0())
	_advance(1, 0.05)
	_check("energy_keeps_draining_during_manual_order",
		_energy(_id0()) < before and not _resting(_id0()) \
			and bool(_node(0).get("has_move_target")),
		"%.5f -> %.5f" % [before, _energy(_id0())])
	_node(0).call("stop")
	_advance(1, 0.5)
	_check("rest_resumes_when_the_order_ends", _resting(_id0()),
		"energy=%.2f" % _energy(_id0()))


## Food outranks rest, but only when a real, reachable, visible pile exists.
func _test_food_outranks_rest() -> void:
	_reset_world()
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	_refresh_fog()
	_controller.call("debug_set_food", _id0(), 100.0)
	_controller.call("debug_set_energy", _id0(), 18.0)
	_advance(1, 0.5)
	_check("resting_before_food_arrives", _resting(_id0()),
		"energy=%.2f" % _energy(_id0()))
	_controller.call("debug_add_ground_items", PILE, FoodConfigScript.FOOD_ITEM_ID, 3)
	_controller.call("debug_set_food", _id0(), 10.0)
	var left_rest: bool = _advance_until(func() -> bool: return not _resting(_id0()), 8, 0.5)
	_check("reachable_food_interrupts_rest", left_rest,
		"state=%s claims=%s" % [JSON.stringify(_controller.call("colonist_work_state", 0)),
			JSON.stringify(_controller.call("work_claims"))])
	_check("food_target_took_over",
		str(_node(0).get("work_source")) == "auto" and str(_node(0).get("work_kind")) == "eat",
		JSON.stringify(_controller.call("colonist_work_state", 0)))
	var ate: bool = _advance_until(func() -> bool: return _berries(PILE) < 3, 120, 0.5)
	_check("resting_colonist_really_ate",
		ate and _food(_id0()) > 10.0,
		"berries=%d food=%.2f" % [_berries(PILE), _food(_id0())])


## With no reachable food the colonist keeps resting, and the reason stays
## visible instead of the need being silently dropped.
func _test_no_food_keeps_resting() -> void:
	_reset_world()
	_controller.set_emergency_foraging(false)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	_refresh_fog()
	_controller.call("debug_set_food", _id0(), 10.0)
	_controller.call("debug_set_energy", _id0(), 18.0)
	_advance(1, 0.5)
	_advance(3, 0.5)
	_check("hungry_colonist_can_still_rest", _resting(_id0()),
		_json(_controller.call("energy_state", _id0())))
	var row: Dictionary = _row(_id0())
	_check("missing_food_reason_stays_visible",
		str(row.get("reason", "")).contains("no reachable known food"),
		"reason='%s'" % str(row.get("reason", "")))
	_check("no_food_claimed_nothing",
		(_controller.call("work_claims") as Dictionary).is_empty(),
		JSON.stringify(_controller.call("work_claims")))


## Rest must never reach the ordinary work-cycle commit path: no signal, no
## ore, no progress.
func _test_no_commit_while_resting() -> void:
	_controller.set_emergency_foraging(true)
	_reset_world()
	_hold_food(100.0)
	var planted: bool = await _plant_ore_observed(ORE, 3)
	_check("commit_fixture_ore_ready", planted, "ore=%d" % _remaining(ORE))
	_controller.call("debug_set_energy", _id0(), 15.0)
	_advance(1, 0.5)
	_cycle_count = 0
	_node(0).connect("work_cycle_finished", _on_cycle)
	_advance(50, 0.5)
	_node(0).disconnect("work_cycle_finished", _on_cycle)
	_check("rest_never_emits_a_work_cycle",
		_cycle_count == 0 and _resting(_id0()),
		"cycles=%d resting=%s" % [_cycle_count, str(_resting(_id0()))])
	_check("rest_consumes_no_ore", _remaining(ORE) == 3,
		"ore=%d" % _remaining(ORE))
	_check("rest_accumulates_no_progress",
		absf(float((_controller.call("colonist_work_state", 0) as Dictionary).get("progress_seconds", -1.0))) < 0.001,
		JSON.stringify(_controller.call("colonist_work_state", 0)))


func _on_cycle(_colonist: Node, _tile: Vector2i) -> void:
	_cycle_count += 1


func _test_pause() -> void:
	_reset_world()
	_hold_food(100.0)
	_controller.call("debug_set_energy", _id0(), 50.0)
	_controller.call("set_simulation_paused", true)
	var before: float = _energy(_id0())
	_advance(10, 60.0)
	_check("pause_freezes_energy", _resting(_id0()) == false \
		and absf(_energy(_id0()) - before) < 0.0001,
		"%.4f -> %.4f" % [before, _energy(_id0())])
	_controller.call("set_simulation_paused", false)
	_controller.call("debug_set_energy", _id0(), 18.0)
	_advance(1, 0.5)
	_check("paused_world_cannot_start_a_rest", _resting(_id0()),
		_json(_controller.call("energy_state", _id0())))
	_controller.call("set_simulation_paused", true)
	var resting_before: float = _energy(_id0())
	_advance(10, 60.0)
	_check("pause_freezes_rest_recovery",
		absf(_energy(_id0()) - resting_before) < 0.0001 and _resting(_id0()),
		"%.4f -> %.4f" % [resting_before, _energy(_id0())])
	_controller.call("set_simulation_paused", false)


## v4 -> v5 must keep the food it already stored and start energy at 100;
## v1..v3 must keep working and gain energy the same way.
func _test_migration() -> void:
	var colony: Object = _controller.call("colony_object")
	var ids: Array = _controller.call("colonist_ids")
	var payload: Dictionary = (colony.call("serialize") as Dictionary).duplicate(true)
	_check("current_payload_is_current", int(payload.get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION \
		and (payload.get("energy") is Dictionary),
		"schema=%s" % str(payload.get("schema_version", "?")))

	var v4: Dictionary = payload.duplicate(true)
	v4["schema_version"] = 4
	v4.erase("energy")
	v4.erase("storage")
	v4.erase("production")
	v4.erase("health")
	v4.erase("scanner_states")
	v4.erase("frontier_threats")
	var migrated: Object = ColonyStateScript.new()
	_check("v4_payload_decodes", bool(migrated.call("deserialize", v4)),
		str(migrated.get("last_error")))
	var food_kept: bool = is_equal_approx(float(migrated.call("food_value", str(ids[0]))),
		float(colony.call("food_value", str(ids[0]))))
	_check("v4_food_is_preserved", food_kept,
		"migrated=%s source=%s" % [str(migrated.call("food_value", str(ids[0]))),
			str(colony.call("food_value", str(ids[0])))])
	_check("v4_has_no_energy_yet", not bool(migrated.call("has_energy_value", str(ids[0]))))
	migrated.call("ensure_energy_values", ids)
	_check("v4_energy_defaults_to_100",
		is_equal_approx(float(migrated.call("energy_value", str(ids[0]))), 100.0) \
			and is_equal_approx(float(migrated.call("energy_value", str(ids[1]))), 100.0) \
			and bool(migrated.call("has_energy_value", str(ids[1]))),
		JSON.stringify(migrated.call("energy_report")))
	var resaved: Dictionary = migrated.call("serialize")
	_check("migrated_colony_saves_as_v5",
		int(resaved.get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION \
			and (resaved.get("energy", {}) as Dictionary).has("values"),
		"schema=%s" % str(resaved.get("schema_version", "?")))

	# A pre-energy generation may not smuggle the field in.
	var v4_smuggled: Dictionary = v4.duplicate(true)
	v4_smuggled["energy"] = payload["energy"]
	var probe: Object = ColonyStateScript.new()
	_check("v4_with_energy_is_rejected", not bool(probe.call("deserialize", v4_smuggled)),
		str(probe.get("last_error")))
	# A current payload owes the field.
	var v5_missing: Dictionary = payload.duplicate(true)
	v5_missing.erase("energy")
	var probe2: Object = ColonyStateScript.new()
	_check("v5_without_energy_is_rejected", not bool(probe2.call("deserialize", v5_missing)),
		str(probe2.get("last_error")))

	# v1..v3: the same minimal, building-free payload each generation wrote.
	for version in [1, 2, 3]:
		var legacy: Dictionary = _minimal_payload(version)
		var decoded: Object = ColonyStateScript.new()
		var ok: bool = bool(decoded.call("deserialize", legacy))
		decoded.call("ensure_food_values", ids)
		decoded.call("ensure_energy_values", ids)
		_check("v%d_still_migrates" % version,
			ok and is_equal_approx(float(decoded.call("energy_value", str(ids[0]))), 100.0) \
				and is_equal_approx(float(decoded.call("food_value", str(ids[0]))), 100.0),
			"ok=%s error=%s" % [str(ok), str(decoded.get("last_error"))])


## A building-free payload at the given generation: exactly what a save from
## that build looked like once the resource gates are removed.
func _minimal_payload(version: int) -> Dictionary:
	var payload: Dictionary = ColonyStateScript.new().call("serialize") as Dictionary
	payload["schema_version"] = version
	payload.erase("food")
	payload.erase("energy")
	payload.erase("storage")
	payload.erase("production")
	payload.erase("health")
	payload.erase("scanner_states")
	payload.erase("frontier_threats")
	if version < ColonyStateScript.CARGO_SCHEMA_VERSION:
		payload.erase("cargo")
	return payload


## A corrupt energy ledger must be refused instead of being clamped into a
## plausible-looking colonist, and a refused adopt must leave the live world
## untouched.
func _test_invalid_energy() -> void:
	var colony: Object = _controller.call("colony_object")
	var ids: Array = _controller.call("colonist_ids")
	var payload: Dictionary = (colony.call("serialize") as Dictionary).duplicate(true)

	var too_high: Dictionary = payload.duplicate(true)
	((too_high["energy"] as Dictionary)["values"] as Array)[0][1] = 101.0
	var p1: Object = ColonyStateScript.new()
	_check("out_of_range_energy_is_rejected", not bool(p1.call("deserialize", too_high)),
		str(p1.get("last_error")))

	var duplicate: Dictionary = payload.duplicate(true)
	var rows: Array = (duplicate["energy"] as Dictionary)["values"] as Array
	rows.append([str(rows[0][0]), 50.0])
	var p2: Object = ColonyStateScript.new()
	_check("duplicate_energy_holder_is_rejected", not bool(p2.call("deserialize", duplicate)),
		str(p2.get("last_error")))

	var non_numeric: Dictionary = payload.duplicate(true)
	(((non_numeric["energy"] as Dictionary)["values"] as Array)[0])[1] = "high"
	var p3: Object = ColonyStateScript.new()
	_check("non_numeric_energy_is_rejected", not bool(p3.call("deserialize", non_numeric)),
		str(p3.get("last_error")))

	var nan_value: Dictionary = payload.duplicate(true)
	(((nan_value["energy"] as Dictionary)["values"] as Array)[0])[1] = NAN
	var p4: Object = ColonyStateScript.new()
	_check("nan_energy_is_rejected", not bool(p4.call("deserialize", nan_value)),
		str(p4.get("last_error")))

	var unknown: Dictionary = payload.duplicate(true)
	((unknown["energy"] as Dictionary)["values"] as Array).append(["ghost", 40.0])
	var p5: Object = ColonyStateScript.new()
	var decoded_unknown: bool = bool(p5.call("deserialize", unknown))
	var holder_error: String = str(p5.call("validate_energy_holders", ids))
	_check("unknown_energy_holder_is_refused",
		decoded_unknown and holder_error.contains("ghost"), holder_error)

	var before: Dictionary = _controller.call("colony_object").call("energy_report")
	var adopted: bool = bool(_controller.call("debug_adopt_colony", unknown))
	var after: Dictionary = _controller.call("colony_object").call("energy_report")
	_check("refused_adopt_leaves_the_live_ledger_untouched",
		not adopted and JSON.stringify(before) == JSON.stringify(after),
		"adopted=%s before=%s after=%s" % [str(adopted), JSON.stringify(before),
			JSON.stringify(after)])


func _test_ui() -> void:
	var locale_before: String = TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var en_energy: String = str(TranslationServer.translate("Energy %d%%"))
	var en_resting: String = str(TranslationServer.translate("Resting"))
	var en_label: String = PlayerTextScript.job_label({"resting": true, "job": "", "state": "resting"})
	TranslationServer.set_locale("zh_CN")
	var zh_energy: String = str(TranslationServer.translate("Energy %d%%"))
	var zh_resting: String = str(TranslationServer.translate("Resting"))
	var zh_label: String = PlayerTextScript.job_label({"resting": true, "job": "", "state": "resting"})
	TranslationServer.set_locale(locale_before)
	_check("energy_hud_is_bilingual",
		en_energy == "Energy %d%%" and zh_energy == "精力 %d%%",
		"en=%s zh=%s" % [en_energy, zh_energy])
	_check("resting_word_is_bilingual",
		en_resting == "Resting" and zh_resting == "正在休息",
		"en=%s zh=%s" % [en_resting, zh_resting])
	_check("resting_job_label_is_translated",
		en_label == "Resting" and zh_label == "正在休息",
		"en=%s zh=%s" % [en_label, zh_label])

	# A resting row must not advertise a work-cycle percentage; a working row
	# still must, so this is a difference in behaviour, not a blanket mute.
	var resting_row: Dictionary = {"resting": true, "job": "", "state": "resting", "progress": 0.42}
	var working_row: Dictionary = {"resting": false, "job": "mine", "state": "working", "progress": 0.42}
	var resting_detail: String = PlayerTextScript.colonist_detail(resting_row)
	var working_detail: String = PlayerTextScript.colonist_detail(working_row)
	_check("resting_shows_no_work_progress",
		not resting_detail.contains("%") and working_detail.contains("42%"),
		"resting='%s' working='%s'" % [resting_detail, working_detail])
	var missing_food: String = PlayerTextScript.colonist_detail(
		{"resting": true, "state": "resting", "reason": "no reachable known food"})
	_check("resting_keeps_the_missing_food_reason",
		missing_food != "" and not missing_food.contains("%"), missing_food)


func _test_persistence() -> void:
	_reset_world()
	var ids: Array = _controller.call("colonist_ids")
	_controller.call("debug_set_food", str(ids[0]), 63.0)
	_controller.call("debug_set_food", str(ids[1]), 37.0)
	_controller.call("debug_set_energy", str(ids[0]), 63.0)
	_controller.call("debug_set_energy", str(ids[1]), 37.0)
	# A rest that is running must not be persisted: it is runtime state.
	_controller.call("debug_set_energy", str(ids[0]), 24.0)
	_advance(1, 0.5)
	_check("resting_before_save", _resting(str(ids[0])), _state_line(str(ids[0])))
	var expected_energy: Dictionary = {}
	var expected_food: Dictionary = {}
	for id in ids:
		expected_energy[id] = _energy(str(id))
		expected_food[id] = _food(str(id))
	_controller.get_node("HUD").call("dismiss_guide")
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_F5
		event.physical_keycode = KEY_F5
		event.pressed = down
		get_viewport().push_input(event, true)
	_check("save_slot_ok", _controller.call("session_slot") == SLOT_MAIN and bool(_controller.call("last_save_ok")),
		str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(SLOT_MAIN)
	var saved_colony: Dictionary = raw.get("colony_state", {})
	var energy_rows: Array = (saved_colony.get("energy", {}) as Dictionary).get("values", [])
	var food_rows: Array = (saved_colony.get("food", {}) as Dictionary).get("values", [])
	_check("save_carries_the_energy_channel",
		int(saved_colony.get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION \
			and energy_rows.size() == 2 and food_rows.size() == 2,
		"schema=%s energy=%s" % [str(saved_colony.get("schema_version", "?")),
			JSON.stringify(energy_rows)])
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_check("load_slot_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("energy_survives_a_roundtrip", _same_need_by_id(expected_energy, energy_rows, _energy),
		JSON.stringify(_controller.call("energy_report")))
	_check("food_survives_a_roundtrip", _same_need_by_id(expected_food, food_rows, _food),
		JSON.stringify(_controller.call("food_report")))
	# Reading back is not a simulated frame: no offline accrual, and the rest
	# state is gone because the file never stored it.
	var before_wait: Array = _controller.call("energy_report")
	_advance(1, 0.0)
	_check("load_does_not_accrue_offline_energy",
		JSON.stringify(before_wait) == JSON.stringify(_controller.call("energy_report")),
		JSON.stringify(_controller.call("energy_report")))
	_check("rest_is_not_restored_from_a_save", not _resting(str(ids[0])),
		_state_line(str(ids[0])))
	# Leave an exact copy for the separate-process run.
	_check("process_slot_written", _write_raw_slot(SLOT_PROCESS, raw), SLOT_PROCESS)


# ---------------------------------------------------------------------------
# real game-start modes
# ---------------------------------------------------------------------------

func _same_need_by_id(before: Dictionary, disk: Array, read_live: Callable) -> bool:
	if before.size() != 2 or disk.size() != before.size():
		return false
	var seen: Dictionary = {}
	for row in disk:
		if not row is Array or row.size() != 2:
			return false
		var id := str(row[0])
		if seen.has(id) or not before.has(id):
			return false
		var value: float = before[id]
		if value < 0.0 or not is_equal_approx(float(row[1]), value) or not is_equal_approx(float(read_live.call(id)), value):
			return false
		seen[id] = true
	return true


func _pause_before_need_tick() -> void:
	await get_tree().process_frame
	_controller.call("set_simulation_paused", true)
	for frame in 300:
		if not _controller.call("actor_location_restore_pending"):
			break
		await get_tree().process_frame


func _first_five_need_ticks() -> Dictionary:
	var start := float(_controller.call("simulation_time"))
	_controller.call("set_simulation_paused", false)
	await get_tree().process_frame
	var first := float(_controller.call("simulation_time")) - start
	var first_flags := [_resting(_id0()), _resting(_id1())]
	await _wait_frames(4)
	_controller.call("set_simulation_paused", true)
	return {"first": first, "total": float(_controller.call("simulation_time")) - start, "first_flags": first_flags}


func _food_before_cold_tick() -> Dictionary:
	# The writer set 63/37 and used one explicit 0.5s awake tick before F5.
	var loss := 0.5 * FoodConfigScript.DRAIN_PER_SIMULATED_SECOND
	return {_id0(): 63.0 - loss, _id1(): 37.0 - loss}


func _run_legacy() -> void:
	await _pause_before_need_tick()
	if not _autoload_ran(SLOT_LEGACY, "REST_LEGACY", LEGACY_REPORT_PATH):
		return
	var loaded: Dictionary = _controller.get("session_autoload_result")
	_check("legacy_load_ok", bool(loaded.get("ok", false)) and _controller.call("session_slot") == SLOT_LEGACY and not _controller.call("save_blocked"), str(_controller.call("load_failed_error")))
	var raw := _read_raw_slot(SLOT_LEGACY)
	var saved: Dictionary = raw.get("colony_state", {})
	_check("legacy_fixture_is_v4_without_energy", int(saved.get("schema_version", 0)) == 4 and not saved.has("energy"), str(saved.get("schema_version", "?")))
	var a := _id0()
	var b := _id1()
	var f0 := _food_before_cold_tick()
	var food_ok := _same_need_by_id(f0, saved.get("food", {}).get("values", []), _food)
	var clock0 := float(raw.get("world_time", -1.0))
	var migrated: bool = clock0 > 0.0 and absf(float(_controller.call("simulation_time")) - clock0) < 0.000001 and _controller.call("colonist_ids").size() == 2 and is_equal_approx(_energy(a), 100.0) and is_equal_approx(_energy(b), 100.0)
	var obs: Dictionary = await _first_five_need_ticks()
	var total := float(obs.total)
	var timed := float(obs.first) > 0.0 and total > float(obs.first)
	for id in f0:
		migrated = migrated and absf(_energy(str(id)) - (100.0 - total * RestConfigScript.DRAIN_PER_SIMULATED_SECOND)) < 0.000001
		food_ok = food_ok and absf(_food(str(id)) - (float(f0[id]) - total * FoodConfigScript.DRAIN_PER_SIMULATED_SECOND)) < 0.000001
	_check("legacy_energy_migrated_on_start", migrated and timed and obs.first_flags == [false, false], JSON.stringify(_controller.call("energy_report")))
	_check("legacy_food_is_preserved", food_ok and timed, JSON.stringify(_controller.call("food_report")))
	_check("legacy_save_rewrites_schema", bool(_controller.call("save_slot", SLOT_LEGACY)),
		str(_controller.call("last_save_error")))
	var rewritten: Dictionary = _read_raw_slot(SLOT_LEGACY)
	var rewritten_colony: Dictionary = rewritten.get("colony_state", {})
	_check("legacy_resave_has_energy",
		int(rewritten_colony.get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION \
			and rewritten_colony.has("energy") and rewritten_colony.has("food"),
		"schema=%s" % str(rewritten_colony.get("schema_version", "?")))
	_finish(LEGACY_REPORT_PATH, "REST_LEGACY")


func _run_broken() -> void:
	await _wait_frames(5)
	if not _autoload_ran("rest_broken", "REST_BROKEN", BROKEN_REPORT_PATH):
		return
	_check("broken_energy_rejected", bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("broken_error_names_energy",
		str(_controller.call("load_failed_error")).contains("energy"),
		str(_controller.call("load_failed_error")))
	_check("broken_save_blocked", not bool(_controller.call("save_slot", SLOT_BROKEN)),
		"save_blocked=%s" % str(bool(_controller.call("save_blocked"))))
	var raw: Dictionary = _read_raw_slot(SLOT_BROKEN)
	var rows: Array = ((raw.get("colony_state", {}) as Dictionary).get("energy", {}) as Dictionary).get("values", [])
	var still_999: bool = false
	for row_v in rows:
		if absf(float((row_v as Array)[1]) - 999.0) < 0.01:
			still_999 = true
	_check("broken_file_is_not_overwritten", still_999, JSON.stringify(rows))
	_finish(BROKEN_REPORT_PATH, "REST_BROKEN")


func _run_process() -> void:
	await _pause_before_need_tick()
	if not _autoload_ran(SLOT_PROCESS, "REST_PROCESS", PROCESS_REPORT_PATH):
		return
	var loaded: Dictionary = _controller.get("session_autoload_result")
	_check("process_load_ok", bool(loaded.get("ok", false)) and _controller.call("session_slot") == SLOT_PROCESS and not _controller.call("save_blocked"), str(_controller.call("load_failed_error")))
	var raw := _read_raw_slot(SLOT_PROCESS)
	var saved: Dictionary = raw.get("colony_state", {})
	var erows: Array = saved.get("energy", {}).get("values", [])
	var frows: Array = saved.get("food", {}).get("values", [])
	var a := _id0()
	var b := _id1()
	var drain := RestConfigScript.DRAIN_PER_SIMULATED_SECOND
	var food_drain := FoodConfigScript.DRAIN_PER_SIMULATED_SECOND
	var e0 := {a: 24.0 - 0.5 * drain, b: 37.0 - 0.5 * drain}
	var f0 := _food_before_cold_tick()
	var exact_energy := _same_need_by_id(e0, erows, _energy)
	var exact_food := _same_need_by_id(f0, frows, _food)
	var disk_clock := float(raw.get("world_time", -1.0))
	var cold_flags := not _resting(a) and not _resting(b)
	_check("loaded_energy_matches_the_file", disk_clock > 0.0 and absf(float(_controller.call("simulation_time")) - disk_clock) < 0.000001 and exact_energy, JSON.stringify(erows))
	var obs: Dictionary = await _first_five_need_ticks()
	var first := float(obs.first)
	var total := float(obs.total)
	var timed := first > 0.0 and total > first
	var a_end := float(e0[a]) - first * drain + (total - first) * RestConfigScript.RESTORE_PER_SIMULATED_SECOND
	_check("energy_restored_in_new_process", exact_energy and timed and absf(_energy(a) - a_end) < 0.000001 and absf(_energy(b) - (float(e0[b]) - total * drain)) < 0.000001, JSON.stringify(_controller.call("energy_report")))
	var food_ok := exact_food and timed
	for id in f0:
		food_ok = food_ok and absf(_food(str(id)) - (float(f0[id]) - total * food_drain)) < 0.000001
	_check("food_restored_in_new_process", food_ok, JSON.stringify(_controller.call("food_report")))
	_check("rest_state_is_recomputed_not_restored", not saved.has("resting") and not saved.has("is_resting") and cold_flags and obs.first_flags == [true, false] and _resting(a) and not _resting(b), "dt=%.6f/%.6f %s" % [first, total, _state_line(a)])
	_finish(PROCESS_REPORT_PATH, "REST_PROCESS")


func _autoload_ran(tag: String, label: String, path: String) -> bool:
	var result: Variant = _controller.get("session_autoload_result")
	if result is Dictionary and not (result as Dictionary).is_empty():
		return true
	_check("%s_missing_autoload" % tag, false, "run with --uf-autoload-save")
	_finish(path, label)
	return false


## A v4 fixture (food present, energy absent) and an invalid-energy fixture, both
## derived from the save this suite just wrote.
func _write_fixtures() -> void:
	var written: bool = true
	var source: Dictionary = _read_raw_slot(SLOT_MAIN)
	if source.is_empty():
		_check("migration_fixtures_written", false, "no source save")
		return
	var legacy: Dictionary = source.duplicate(true)
	var legacy_colony: Dictionary = (legacy.get("colony_state", {}) as Dictionary).duplicate(true)
	legacy_colony["schema_version"] = 4
	legacy_colony.erase("energy")
	legacy_colony.erase("storage")
	legacy_colony.erase("production")
	legacy_colony.erase("health")
	legacy_colony.erase("scanner_states")
	legacy_colony.erase("frontier_threats")
	legacy["colony_state"] = legacy_colony
	written = _write_raw_slot(SLOT_LEGACY, legacy) and written
	var broken: Dictionary = source.duplicate(true)
	var broken_colony: Dictionary = (broken.get("colony_state", {}) as Dictionary).duplicate(true)
	var values: Array = (broken_colony.get("energy", {}) as Dictionary).get("values", [])
	if not values.is_empty():
		(values[0] as Array)[1] = 999.0
	broken["colony_state"] = broken_colony
	written = _write_raw_slot(SLOT_BROKEN, broken) and written
	_check("migration_fixtures_written", written, "legacy=%s broken=%s" % [SLOT_LEGACY, SLOT_BROKEN])


# ---------------------------------------------------------------------------
# graphical evidence
# ---------------------------------------------------------------------------

## Live scene for graphical evidence: no assertions, no quit. The normal
## controller tick, fog refresh and HUD stay enabled, so the screenshots show the
## world a player sees.
##
## Every state change below is produced by the shipped controller: the work
## assignment comes from the ordinary dispatch pass, the rest starts because the
## clock drained the energy below the configured threshold, and the resume comes
## from the same scheduler once the restore threshold was reached. The driver
## only stages the starting conditions (a vein, a low energy value) and then
## waits for the controller to do the rest — it never sets "resting" or calls a
## "finish rest" helper.
##
## Time is compressed with `--uf-sim-scale`; at the prototype rates one rest
## cycle is 45000 simulated seconds, which no wall-clock capture session can
## watch in real time.
func _run_gui() -> void:
	await _wait_frames(4)
	print("[REST_GUI_SCALE] from_cmdline=%s" % str(_controller.get("simulation_scale")))
	# Leave setup at ordinary speed. Only the controlled work/rest showcase
	# uses the capture rate; a 1000x frame would skip entire colony days.
	_controller.set("simulation_scale", 1.0)
	_controller.call("start_new_world", SLOT_GUI)
	await _wait_active(Vector2i(0, 0))
	await _wait_frames(6)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	await _wait_frames(3)
	_refresh_fog()
	var planted: bool = await _plant_ore_observed(ORE, 200)
	print("[REST_GUI_ORE] planted=%s remaining=%d" % [str(planted), _remaining(ORE)])
	var ids: Array = _controller.call("colonist_ids")
	_controller.call("debug_set_food", str(ids[0]), 85.0)
	_controller.call("debug_set_food", str(ids[1]), 85.0)
	# Isolate the mine fixture: a shared identity would let the second actor
	# take the only ore during the first actor's rest.
	_controller.call("debug_reset_work_state")
	_controller.call("debug_split_profiles")
	for actor_id in ids:
		for job in WorkSettingsScript.KNOWN_JOBS:
			_set_priority(str(actor_id), str(job), 0)
	_set_priority(str(ids[0]), "mining", WorkSettingsScript.ENABLED_PRIORITY)
	# A long cycle keeps the "working" frame showing work in progress instead of
	# a commit per rendered frame, which is what time compression would produce.
	_controller.call("set_colonist_work_period", 0, 600.0)
	_controller.call("select_colonist", 0)
	_controller.call("debug_move_camera", _tile_center(Vector2i(2, 2)))
	_controller.call("debug_set_camera_zoom", 6.0)
	var hud: Node = _controller.get_node_or_null("HUD")
	if hud != null and hud.has_method("dismiss_guide"):
		hud.call("dismiss_guide")
	# Start just above the threshold so the first frame already shows a working
	# colonist whose energy is visibly falling towards the rest line.
	_controller.call("debug_set_energy", str(ids[0]), 34.0)
	_controller.set("simulation_scale", GUI_SCALE)
	print("[REST_GUI_READY] energy=%s" % JSON.stringify(_controller.call("energy_report")))

	var working: bool = await _gui_wait_for(func() -> bool: return _working(str(ids[0])) and _node(0).get("work_kind") == "mine", 20.0)
	await _gui_hold(0.6)
	await _gui_shot("01_working")
	print("[REST_GUI_PHASE] 1 %s" % _gui_line(str(ids[0])))
	_check("gui_working_mine", working and _working(str(ids[0])) and _node(0).get("work_kind") == "mine")

	var resting: bool = await _gui_wait_for(func() -> bool: return _resting(str(ids[0])), 30.0)
	await _gui_hold(0.6)
	await _gui_shot("02_resting")
	print("[REST_GUI_PHASE] 2 %s" % _gui_line(str(ids[0])))
	_check("gui_resting", resting and _resting(str(ids[0])))
	print("[REST_GUI_TRANSITION] work=%s rest=%s" % [str(working), str(resting)])

	var recovered: bool = await _gui_wait_for(
		func() -> bool: return not _resting(str(ids[0])) \
			and _energy(str(ids[0])) >= RestConfigScript.REST_END_THRESHOLD, 90.0)
	# The frame that proves the restored value must be readable, so compression is
	# dropped for the hold: at capture speed the value would drain past the
	# threshold before the screenshot lands.
	_controller.set("simulation_scale", 1.0)
	await _gui_hold(0.4)
	await _gui_shot("03_after_rest")
	print("[REST_GUI_PHASE] 3 %s" % _gui_line(str(ids[0])))
	_check("gui_recovered", recovered and not _resting(str(ids[0])))

	_controller.set("simulation_scale", GUI_SCALE)
	var resumed: bool = await _gui_wait_for(func() -> bool: return _working(str(ids[0])) and _node(0).get("work_kind") == "mine", 30.0)
	# A slower-than-capture hold so the frame shows a cycle that is actually
	# progressing, which is what "rejoined automatic work" looks like.
	_controller.set("simulation_scale", GUIDED_SCALE)
	await _gui_hold(0.8)
	await _gui_shot("04_work_resumed")
	_controller.set("simulation_scale", 1.0)
	print("[REST_GUI_PHASE] 4 %s" % _gui_line(str(ids[0])))
	_check("gui_resumed_mine", resumed and _working(str(ids[0])) and _node(0).get("work_kind") == "mine")
	print("[REST_GUI_TRANSITION] recovered=%s resumed=%s" % [str(recovered), str(resumed)])

	# Manual command interruption. Compression is already off, and the long
	# capture cycle is shortened again so the order can finish inside this run.
	_controller.call("set_colonist_work_period", 0, 3.0)
	_controller.call("debug_set_energy", str(ids[0]), 20.0)
	await _gui_wait_for(func() -> bool: return _resting(str(ids[0])), 20.0)
	var before_order: String = _gui_line(str(ids[0]))
	var ordered: bool = bool(_controller.call("command_selected_mine", ORE))
	print("[REST_GUI_TRANSITION] manual_mine=%s before='%s' resting_after=%s working_after=%s"
		% [str(ordered), before_order, str(_resting(str(ids[0]))),
			str(bool(_node(0).get("has_work_target")))])
	await _gui_hold(0.5)
	await _gui_shot("05_manual_interrupt")
	print("[REST_GUI_PHASE] 5 %s" % _gui_line(str(ids[0])))
	_check("gui_manual_mine", ordered and not _resting(str(ids[0])) and _node(0).get("work_kind") == "mine" and _node(0).get("work_source") == "manual")

	# The player's next order replaces the mine order. Once it ends, the colonist
	# is still at 20% and re-evaluates rest instead of quietly re-entering work.
	_controller.call("debug_set_surface_ore", ORE, SurfaceOreScript.ORE_IRON, 0)
	_move_somewhere()
	await _gui_wait_for(func() -> bool: return not bool(_node(0).get("has_work_target")) \
		and not bool(_node(0).get("has_move_target")), 40.0)
	# No food, still resting: the HUD keeps the unmet need visible while the
	# colonist recovers, which is the "no reachable food" case of the spec.
	_controller.call("set_emergency_foraging", false)
	_controller.call("debug_set_food", str(ids[0]), 8.0)
	_controller.call("debug_set_energy", str(ids[0]), 20.0)
	var hungry_resting: bool = await _gui_wait_for(func() -> bool:
		return _resting(str(ids[0])) and str(_row(str(ids[0])).get("reason", "")).contains("no reachable known food"), 20.0)
	await _gui_hold(1.4)
	await _gui_shot("06_no_food_rest")
	print("[REST_GUI_PHASE] 6 %s" % _gui_line(str(ids[0])))
	_check("gui_no_food_while_resting", hungry_resting and _resting(str(ids[0])) and str(_row(str(ids[0])).get("reason", "")).contains("no reachable known food"))

	print("[REST_GUI_DONE] %s" % JSON.stringify(_controller.call("energy_report")))
	await _gui_hold(3.0)
	_finish("user://rest_gui_behavior_report.json", "REST_GUI_BEHAVIOR")


func _gui_line(id: String) -> String:
	var row: Dictionary = _row(id)
	return "%s energy=%.2f food=%.2f state=%s reason='%s'" % [
		id, float(row.get("energy", -1.0)), float(row.get("food", -1.0)),
		str(row.get("state", "")), str(row.get("reason", ""))]


func _gui_wait_for(predicate: Callable, timeout_seconds: float) -> bool:
	var waited: float = 0.0
	while waited < timeout_seconds:
		if bool(predicate.call()):
			return true
		await get_tree().process_frame
		waited += get_process_delta_time()
	return bool(predicate.call())


func _gui_hold(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _gui_shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		print("[REST_GUI_SHOT] missing %s" % tag)
		return
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	print("[REST_GUI_SHOT] %s err=%d" % [path, err])


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

func _id0() -> String:
	var ids: Array = _controller.call("colonist_ids")
	return str(ids[0]) if not ids.is_empty() else ""


func _id1() -> String:
	var ids: Array = _controller.call("colonist_ids")
	return str(ids[1]) if ids.size() > 1 else ""


func _node(index: int) -> Object:
	var root: Node = _controller.get_node_or_null("Colonists")
	if root == null:
		return null
	return root.get_child(index)


func _energy(id: String) -> float:
	return float((_controller.call("energy_state", id) as Dictionary).get("energy", -1.0))


func _food(id: String) -> float:
	return float((_controller.call("food_state", id) as Dictionary).get("food", -1.0))


func _resting(id: String) -> bool:
	return bool((_controller.call("energy_state", id) as Dictionary).get("resting", false))


func _working(id: String) -> bool:
	var state: Dictionary = _controller.call("colonist_work_state", 0) if id == _id0() \
		else _controller.call("colonist_work_state", 1)
	return bool(state.get("has_target", false)) and not bool(state.get("has_move_target", true))


func _row(id: String) -> Dictionary:
	for row_v in (_controller.call("work_report") as Array):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == id:
			return row
	return {}


func _state_line(id: String) -> String:
	return "%s energy=%.2f resting=%s" % [id, _energy(id), str(_resting(id))]


func _json(value: Variant) -> String:
	return JSON.stringify(value)


func _claims() -> Dictionary:
	return _controller.call("work_claims") as Dictionary


func _claim(key: String) -> String:
	return str(_controller.call("debug_claim_owner", key))


func _mine_key(tile: Vector2i) -> String:
	return "mine:%d,%d" % [tile.x, tile.y]


func _set_priority(id: String, job: String, value: int) -> bool:
	return bool(_controller.call("set_work_priority", id, job, value))


func _berries(tile: Vector2i) -> int:
	return int(_controller.call("ground_item_count", tile, FoodConfigScript.FOOD_ITEM_ID))


func _remaining(tile: Vector2i) -> int:
	var data: Object = _controller.call("chunk_data", CoordsScript.world_to_chunk(tile))
	if data == null:
		return -1
	return int(data.call("get_surface_ore_remaining", CoordsScript.world_to_local_tile(tile)))


func _tile_center(tile: Vector2i) -> Vector2:
	return ExplorationScript.tile_center_world(tile)


## Order a real player move to the first candidate tile the navigation service
## can actually reach. The world is procedurally generated, so a hard-coded goal
## tile would make this assertion depend on which tiles happen to be water.
func _move_somewhere() -> bool:
	for tile_v in [Vector2i(2, 2), Vector2i(3, 2), Vector2i(2, 3), Vector2i(4, 4),
			WALK_TARGET, Vector2i(6, 6)]:
		var tile: Vector2i = tile_v as Vector2i
		if bool(_controller.call("command_selected_move", _tile_center(tile))):
			return true
	return false


func _set_energy_all(value: float) -> void:
	for id_v in _controller.call("colonist_ids"):
		_controller.call("debug_set_energy", str(id_v), value)


func _hold_food(value: float) -> void:
	# Food is a different channel; keeping it full stops the eat provider from
	# competing with the rest assertions.
	for id_v in _controller.call("colonist_ids"):
		_controller.call("debug_set_food", str(id_v), value)


func _refresh_fog() -> void:
	var fog: Object = _controller.get("fog")
	if fog != null and fog.has_method("refresh_visible"):
		fog.call("refresh_visible")


## Every behavioural section starts from the same clean world: no piles, full
## food, full energy, nobody working, nobody resting.
func _reset_world() -> void:
	for i in int(_controller.call("get_colonist_count")):
		var node: Object = _node(i)
		if node != null:
			node.call("stop")
	_controller.call("set_simulation_paused", false)
	_controller.call("debug_reset_work_state")
	# Issue #52: a new world seeds one shared identity, and these sections give the
	# first colonist a job while expecting the second to stay idle. Split the
	# identity so "enable mining for one colonist" still means one colonist.
	_controller.call("debug_split_profiles")
	for tile in [PILE, HOME_A, HOME_B, WALK_TARGET, ORE, ORE + Vector2i(0, -1), ORE + Vector2i(0, 1)]:
		_clear_pile(tile)
	_hold_food(100.0)
	_set_energy_all(100.0)
	# A previous section may have stretched the cycle to keep a commit from
	# landing mid-step; the rest tests want short cycles back.
	for i in int(_controller.call("get_colonist_count")):
		_controller.call("set_colonist_work_period", i, 0.5)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	_refresh_fog()


func _clear_pile(tile: Vector2i) -> void:
	var count: int = _berries(tile)
	if count > 0:
		_controller.call("debug_remove_ground_items", tile, FoodConfigScript.FOOD_ITEM_ID, count)


func _clear_fixture_ore() -> void:
	# The generated world ships its own surface veins near spawn. They are real
	# gameplay, but a fixture test must not depend on which of them the key order
	# prefers, so the fixture region is cleared before any vein is planted.
	for y in range(-8, 14):
		for x in range(-8, 14):
			_controller.call("debug_set_surface_ore", Vector2i(x, y), 0, 0)
	await _wait_frames(4)


## Plant a vein and wait until the exploration memory knows about it, which is
## the only source the mining candidate pass is allowed to use.
func _plant_ore_observed(tile: Vector2i, remaining: int) -> bool:
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	var ok: bool = bool(_controller.call("debug_set_surface_ore", tile, SurfaceOreScript.ORE_IRON, remaining))
	if not ok:
		return false
	for i in 20:
		if int(_observed_ore(tile).get("ore_remaining", 0)) == remaining:
			return true
		_refresh_fog()
		await _wait_frames(1)
	return int(_observed_ore(tile).get("ore_remaining", 0)) == remaining


func _observed_ore(tile: Vector2i) -> Dictionary:
	var fog: Object = _controller.get("fog")
	if fog == null:
		return {}
	return fog.state.call("get_remembered_ore", tile)


func _advance(count: int, delta: float = 0.5) -> void:
	for i in count:
		_controller.call("_advance_simulation", delta)


func _advance_until(predicate: Callable, max_steps: int, delta: float = 0.5) -> bool:
	for i in max_steps:
		if bool(predicate.call()):
			return true
		_controller.call("_advance_simulation", delta)
	return bool(predicate.call())


func _wait_active(chunk: Vector2i, max_frames: int = 200) -> bool:
	for i in max_frames:
		if bool(_controller.call("chunk_active", chunk)):
			return true
		await get_tree().process_frame
	return bool(_controller.call("chunk_active", chunk))


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _read_raw_slot(slot: String) -> Dictionary:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	var dir: String = "user://saves/%s" % slot
	if not DirAccess.dir_exists_absolute(dir):
		if DirAccess.make_dir_recursive_absolute(dir) != OK:
			return false
	if slot not in [SLOT_PROCESS, SLOT_LEGACY, SLOT_BROKEN] or not FixturePages.copy_for(SLOT_MAIN, dir, data):
		return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks[name] = {"ok": ok, "detail": detail}
	_order.append(name)
	print("[%s] %s%s" % ["PASS" if ok else "FAIL", name,
		"" if detail == "" else "  (" + detail + ")"])


func _finish(path: String, tag: String) -> void:
	var failed: int = 0
	for name in _order:
		if not bool((_checks[name] as Dictionary).get("ok", false)):
			failed += 1
	_report["checks"] = _checks
	_report["total"] = _order.size()
	_report["failed"] = failed
	_report["ok"] = failed == 0
	_report["world_time"] = float(_controller.call("simulation_time"))
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	print("[%s] total=%d failed=%d ok=%s" % [tag, _order.size(), failed, str(_report["ok"])])
	get_tree().quit(0 if failed == 0 else 1)


## Controlled geometry for the actual bed assignment, not a player build.
func _run_sealed_room_beds() -> void:
	var profile := OS.get_environment("APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME").replace("\\", "/").simplify_path().trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if OS.get_name() == "Windows":
		profile = profile.to_lower()
		app = app.to_lower()
	if not profile.is_absolute_path() or not profile.get_file().begins_with("uf-bed-sealed-") or not app.begins_with(profile + "/"):
		get_tree().quit(2)
		return
	await _wait_frames(4)
	for mode in ["nearest", "second", "same_room", "all_sealed", "inside"]:
		await _sealed_room_bed_case(mode)
	await _wait_frames(60)
	_finish("user://sealed_room_beds.json", "SEALED_ROOM_BEDS_RESULT")


func _sealed_room_bed_case(mode: String) -> void:
	_controller.set_process(true)
	if not _shelter_check("new_" + mode, bool(_controller.call("start_new_world", "sealed_room_" + mode)), mode):
		return
	if not _shelter_check("active_" + mode, await _wait_active(Vector2i.ZERO), mode):
		return
	_controller.set_process(false)
	_controller.set("simulation_scale", 1.0)
	_reset_world()
	var terrain: Object = _controller.call("chunk_data", Vector2i.ZERO)
	for x in range(5, 28):
		for y in range(6, 29):
			var tile := Vector2i(x, y)
			terrain.call("set_tile", tile, 2)
			_controller.call("debug_set_tree", tile, 0, 0, false)
			_controller.call("debug_set_plant", tile, 0, 0.0, false)
			_controller.call("debug_set_surface_ore", tile, 0, 0)
	var start := Vector2i(16, 16)
	var backup := Vector2i(16, 23)
	var first := Vector2i(14, 16)
	var sealed_beds: Array[Vector2i] = []
	if mode == "second":
		sealed_beds = [Vector2i(19, 14)]
	elif mode in ["same_room", "all_sealed", "inside"]:
		sealed_beds = [Vector2i(19, 14), Vector2i(20, 14), Vector2i(21, 14), Vector2i(22, 14)]
	var placed: Array[Vector2i] = sealed_beds.duplicate()
	if mode == "nearest":
		placed.append(first)
	if mode != "all_sealed":
		placed.append(backup)
	var complete_setup := true
	for tile: Vector2i in placed:
		complete_setup = bool(_controller.call("place_building", "wood_bed", tile).get("ok", false)) and complete_setup
	if not sealed_beds.is_empty():
		for x in range(17, 25):
			for y in range(12, 18):
				if x in [17, 24] or y in [12, 17]:
					complete_setup = bool(_controller.call("place_building", "wood_wall", Vector2i(x, y)).get("ok", false)) and complete_setup
	if not _shelter_check("fixture_built_" + mode, complete_setup):
		return
	if mode == "inside":
		start = Vector2i(18, 16)
	_controller.call("teleport_colonist", 0, _tile_center(start))
	_refresh_fog()
	await _wait_frames(2)
	_controller.call("_sync_navigation_bindings")
	# An occupant may face a temporary local obstruction even though the next
	# bed in the same room is reachable. This cannot blacklist their own room.
	if mode == "inside" and not _shelter_check("inside_nearest_tile_is_temporarily_blocked",
			bool(_controller.call("debug_block_tile", sealed_beds[0]))):
		return
	var ledger: Object = _controller.call("colony_object")
	var layout_valid := true
	for tile: Vector2i in sealed_beds:
		var room: Dictionary = ledger.call("room_at", tile)
		var path: Dictionary = _controller.call("find_path", start, tile, 4096)
		layout_valid = layout_valid and room.get("enclosed", false) and int(room.get("doors", -1)) == 0 \
			and bool(path.get("ok", false)) == (mode == "inside" and tile != sealed_beds[0])
		if mode != "inside":
			layout_valid = layout_valid and start.distance_squared_to(tile) < start.distance_squared_to(backup)
	if mode != "all_sealed":
		var backup_path: Dictionary = _controller.call("find_path", start, backup, 4096)
		layout_valid = layout_valid and bool(backup_path.get("ok", false)) == (mode != "inside")
	if not _shelter_check("real_paths_and_geometry_" + mode, layout_valid):
		return
	_controller.call("debug_set_energy", _id0(), 24.0)
	_advance(1, 0.5)
	var actor: Object = _node(0)
	var travel: bool = str(actor.get("work_source")) == "rest_travel"
	var goal: Vector2i = actor.get("path_goal_tile")
	if mode == "all_sealed":
		_check("all_sealed_floor_rest", not travel and _resting(_id0()) and actor.call("world_tile") == start,
			str(goal))
		return
	var want: Vector2i = first if mode == "nearest" else (sealed_beds[1] if mode == "inside" else backup)
	_check("picked_bed_" + mode, travel and goal == want, str([goal, want]))
	var arrived := _advance_until(func(): return _resting(_id0()) and bool(_controller.call("energy_state", _id0()).get("in_bed", false)), 120, 0.5)
	_check("actually_slept_" + mode, arrived and actor.call("world_tile") == want, str(actor.call("world_tile")))


func _run_shelter_choice() -> void:
	var p := OS.get_environment("XDG_DATA_HOME").simplify_path()
	if not p.is_absolute_path() or not p.get_file().begins_with("uf-bed-shelter-") or not ProjectSettings.globalize_path("user://").simplify_path().begins_with(p + "/"):
		get_tree().quit(2)
		return
	if _mode == "shelter_wake_read":
		await get_tree().process_frame
		_controller.call("set_simulation_paused", true)
		for frame in 300:
			if not _controller.call("actor_location_restore_pending"):
				break
			await get_tree().process_frame
		var slot := "shelter_choice_tie"
		var autoload: Dictionary = _controller.get("session_autoload_result")
		if _shelter_check("wake_slot_loaded", autoload.get("ok", false) and _controller.call("session_slot") == slot and not _controller.call("save_blocked")):
			var raw := _read_raw_slot(slot)
			var saved: Dictionary = raw.get("colony_state", {})
			var ledger: Object = _controller.call("colony_object")
			var tile: Vector2i = _node(0).call("world_tile")
			var status: Dictionary = _controller.call("energy_state", _id0())
			_check("wake_clock_restored", float(raw.get("world_time", -1.0)) > 0.0 and is_equal_approx(float(_controller.call("simulation_time")), float(raw.world_time)))
			_check("wake_needs_restored_by_id", ledger.call("energy_report_as_array") == saved.get("energy", {}).get("values", []) and ledger.call("food_report_as_array") == saved.get("food", {}).get("values", []) and _energy(_id0()) >= RestConfigScript.REST_END_THRESHOLD)
			_check("wake_bed_without_rest", ledger.call("buildings_of_type", "wood_bed").size() == 2 and ledger.call("building_at_tile", tile).get("type", "") == "wood_bed" and ledger.call("room_at", tile).get("sheltered", false) and not status.resting and not status.in_bed)
		_finish("user://shelter_wake_read.json", "SHELTER_WAKE_READ")
		return
	await _wait_frames(4)
	if _mode == "shelter_wake":
		if FileAccess.file_exists("user://saves/shelter_choice_tie/world.json"):
			get_tree().quit(2)
			return
		await _shelter_case("tie")
		_finish("user://shelter_wake.json", "SHELTER_WAKE_RESULT")
		return
	for mode in ["tie", "further", "blocked", "budget"]:
		await _shelter_case(mode)
	_finish("user://shelter_choice.json", "SHELTER_CHOICE_RESULT")

func _shelter_case(mode: String) -> void:
	_controller.set_process(true)
	if not _shelter_check("new_" + mode, bool(_controller.call("start_new_world", "shelter_choice_" + mode)), mode):
		return
	if not _shelter_check("active_" + mode, await _wait_active(Vector2i.ZERO), mode):
		return
	_controller.set_process(false)
	_controller.set("simulation_scale", 1.0)
	_reset_world()
	var terrain: Object = _controller.call("chunk_data", Vector2i.ZERO)
	var start := Vector2i(16,16)
	for x in range(5,28):
		for y in range(6,29):
			var tile := Vector2i(x,y)
			terrain.call("set_tile", tile, 2)
			_controller.call("debug_set_tree", tile, 0, 0, false)
			_controller.call("debug_set_plant", tile, 0, 0.0, false)
			_controller.call("debug_set_surface_ore", tile, 0, 0)
	var ledger: Object = _controller.call("colony_object")
	var beds: Array[Vector2i] = [start+Vector2i(-5,0), start+Vector2i(5,0)]
	if mode == "budget":
		beds.append_array([start+Vector2i(0,-5), start+Vector2i(0,5), start+Vector2i(0,10)])
	for tile in beds:
		if not _shelter_check("bed_" + mode + str(tile), bool(_controller.call("place_building", "wood_bed", tile).get("ok", false)), str(tile)):
			return
	var tiles: Array[Vector2i] = []
	for id in ledger.call("buildings_of_type", "wood_bed"):
		tiles.append(ledger.call("building_origin", id))
	tiles.sort_custom(func(u: Vector2i, v: Vector2i) -> bool: return start.distance_squared_to(u) < start.distance_squared_to(v))
	var outdoor: Vector2i = tiles[0]
	var indoor: Vector2i = tiles[1]
	if mode == "budget":
		for i in 4:
			if not _shelter_build(tiles[i], Vector2i.ZERO, mode):
				return
		outdoor = tiles[4]
	else:
		var door := Vector2i.LEFT if indoor.x > start.x else Vector2i.RIGHT
		if mode == "blocked":
			door = Vector2i.ZERO
		if not _shelter_build(indoor, door, mode):
			return
	var from_tile := start
	if mode == "further":
		from_tile += Vector2i(-1,0) if outdoor.x < start.x else Vector2i.RIGHT
	_controller.call("teleport_colonist", 0, _tile_center(from_tile))
	_refresh_fog()
	await _wait_frames(2)
	_controller.call("_sync_navigation_bindings")
	print("SHELTER_FIXTURE_BOUND ", mode, " wall ", _controller.call("building_at", indoor+Vector2i.LEFT), " walkable=", _controller.call("tile_walkability", indoor+Vector2i.LEFT))
	var a: Dictionary = _controller.call("find_path", from_tile, outdoor, 4096)
	var b: Dictionary = _controller.call("find_path", from_tile, indoor, 4096)
	if not _shelter_check("outdoor_valid_" + mode, bool(a.get("ok", false)) and not bool(ledger.call("room_at", outdoor).get("sheltered", false)), str(a)):
		return
	var costs := false
	match mode:
		"tie":
			costs = bool(b.get("ok", false)) and is_equal_approx(float(a.cost), float(b.cost))
		"further":
			costs = bool(b.get("ok", false)) and float(b.cost)>float(a.cost)
		"blocked":
			costs = not bool(b.get("ok", false))
		_:
			costs = true
			for i in 4:
				var dead: Dictionary = _controller.call("find_path", from_tile, tiles[i], 4096)
				costs = costs and not bool(dead.get("ok", false))
	if not _shelter_check("measured_paths_" + mode, costs and bool(ledger.call("room_at", indoor).get("sheltered", false)), str([a,b,indoor,outdoor])):
		return
	_controller.call("debug_set_energy", _id0(), 24.0)
	_advance(1,0.5)
	var actor: Object = _node(0)
	var goal: Vector2i = actor.get("path_goal_tile")
	var travel := str(actor.get("work_source")) == "rest_travel"
	if mode == "budget":
		_check("no_fifth_bed_probe", not travel and _resting(_id0()), str([goal,outdoor]))
	else:
		var want := indoor if mode == "tie" else outdoor
		_check("actual_sleeper_target_" + mode, travel and goal == want, str([goal,want]))
		var arrived := _advance_until(func(): return _resting(_id0()) and bool(_controller.call("energy_state", _id0()).get("in_bed", false)), 120, 0.5)
		_check("actually_sleeping_at_" + mode, arrived and actor.call("world_tile") == want, str(actor.call("world_tile")))
		if _mode == "shelter_wake" and mode == "tie" and arrived:
			_check("sleeping_bed_occupied_for_other", (_controller.call("_occupied_bed_tiles", _node(1)) as Dictionary).has(want))
			var t: float = _controller.call("simulation_time")
			var energy := _energy(_id0())
			var woke := _advance_until(func(): return not _resting(_id0()), 2400, 0.25)
			var elapsed: float = float(_controller.call("simulation_time")) - t
			var rate := RestConfigScript.RESTORE_PER_SIMULATED_SECOND * RestConfigScript.BED_RESTORE_MULTIPLIER * RestConfigScript.SHELTERED_BED_RESTORE_MULTIPLIER
			var expected := (RestConfigScript.REST_END_THRESHOLD - energy) / rate
			print("SHELTER_WAKE elapsed=", elapsed, " expected=", expected, " energy=", _energy(_id0()))
			_check("sheltered_bed_wakes_at_threshold", woke and energy < RestConfigScript.REST_END_THRESHOLD and _energy(_id0()) >= RestConfigScript.REST_END_THRESHOLD and elapsed >= expected - 0.001 and elapsed <= expected + 0.251)
			var state: Dictionary = _controller.call("energy_state", _id0())
			_check("awake_on_bed_not_recovering", actor.call("world_tile") == want and not state.resting and not state.in_bed)
			_check("wake_checkpoint_saved", _controller.call("session_slot") == "shelter_choice_tie" and _controller.call("save_slot", "shelter_choice_tie"))

func _shelter_build(p: Vector2i, door: Vector2i, mode: String) -> bool:
	for edge: Vector2i in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i(-1,1),Vector2i(1,1),Vector2i(0,2)]:
		if not _shelter_check("ring_" + mode + str(p+edge), bool(_controller.call("place_building", "wood_door" if edge == door else "wood_wall", p+edge).get("ok", false)), str(edge)):
			return false
	for tile: Vector2i in [p,p+Vector2i.DOWN]:
		if not _shelter_check("roof_" + mode + str(tile), bool(_controller.call("place_building", "wood_roof", tile).get("ok", false)), str(tile)):
			return false
	return true

func _shelter_check(name: String, ok: bool, detail: String = "") -> bool:
	_check(name,ok,detail)
	return ok
