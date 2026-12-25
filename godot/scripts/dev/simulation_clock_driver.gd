extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## Issue #13 acceptance driver: one authoritative SimulationClock.
##
## Modes (--uf-clock-mode=):
##   full   pause/resume, shared delta, real world_time, slots, malformed saves
##   verify separate process: --uf-autoload-save restores a saved world_time
##
## Runs inside the real colony scene (controller + colonists + streamer +
## WorldSave). Every assertion prints [PASS]/[FAIL] and lands in a JSON report.

const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

const REPORT_PATH: String = "user://simulation_clock_report.json"
const VERIFY_REPORT_PATH: String = "user://simulation_clock_verify_report.json"
const SLOT_A: String = "clock_a"
const SLOT_B: String = "clock_b"
const SLOT_LEGACY: String = "clock_legacy"
const SLOT_BAD: String = "clock_bad"
const ORE_TILE: Vector2i = Vector2i(3, 1)
const HOME_TILE: Vector2i = Vector2i(1, 1)

var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "os": "", "mode": ""}
var _controller: Object = null
var _mode: String = "full"
## Captured in _ready(), before the first simulation frame, so a cold-start
## assertion can distinguish "restored from disk" from "advanced afterwards".
var _restored_time: float = -1.0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-clock-mode="):
			_mode = str(arg.trim_prefix("--uf-clock-mode="))
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	_report["mode"] = _mode
	call_deferred("_dispatch")


func _dispatch() -> void:
	if _mode == "verify":
		# Deferred: all _ready() calls have finished, but no frame has been
		# simulated yet, so this is the clock value restored from disk.
		_restored_time = float(_controller.call("simulation_time"))
		await _run_verify()
	else:
		await _run_full()


func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _note(text: String) -> void:
	(_report["notes"] as Array).append(text)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 300) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _time() -> float:
	return float(_controller.call("simulation_time"))


func _work_state() -> Dictionary:
	return _controller.call("colonist_work_state", 0) as Dictionary


func _slot_time(slot: String) -> float:
	var raw: Dictionary = _read_raw_slot(slot)
	return float(raw.get("world_time", -1.0))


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
	return parsed if parsed is Dictionary else {}


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	var dir: String = "user://saves/%s" % slot
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _ore_remaining() -> int:
	var data: Object = _controller.call("chunk_data", ChunkCoordsScript.world_to_chunk(ORE_TILE))
	if data == null:
		return -1
	return int(data.call("get_surface_ore_remaining", ChunkCoordsScript.world_to_local_tile(ORE_TILE)))


func _finish(path: String, tag: String) -> void:
	_report["notes"] = _report.get("notes", [])
	_report["ok"] = _all_checks_ok()
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	var summary: String = ""
	for k in (_report["checks"] as Dictionary).keys():
		var c: Dictionary = _report["checks"][k]
		summary += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[%s_CHECKS]\n%s" % [tag, summary])
	print("[CLOCK_RESULT] ok=%s passed=%d/%d mode=%s" % [
		str(_report["ok"]), _ok_count(), (_report["checks"] as Dictionary).size(), _mode])
	print("[CLOCK_REPORT] " + path)
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = _ok_count()
	var failed: int = total - passed
	var exit_code: int = RegressionResultScript.finish(total, passed, failed, bool(_report["ok"]))
	get_tree().quit(exit_code)


func _ok_count() -> int:
	var n: int = 0
	for c in (_report["checks"] as Dictionary).values():
		if bool((c as Dictionary).get("ok", false)):
			n += 1
	return n


func _all_checks_ok() -> bool:
	return _ok_count() == (_report["checks"] as Dictionary).size()


# ------------------------------------------------------------------ full

func _run_full() -> void:
	await _wait_frames(30)
	_check("clock_service_exists", _controller.has_method("simulation_time")
		and _controller.call("simulation_clock_service") != null)

	# New world: clock is exactly zero at the moment of creation.
	_check("new_world_starts_at_zero", bool(_controller.call("start_new_world", SLOT_A))
		and is_equal_approx(_time(), 0.0), "t=%.6f" % _time())
	_check("new_world_unpaused", not bool(_controller.call("is_simulation_paused")))

	# Every frame contributes exactly one delta to world_time.
	var before: float = _time()
	var delta_sum: float = 0.0
	for i in 30:
		await get_tree().process_frame
		delta_sum += _controller.call("simulation_delta")
	var after: float = _time()
	_check("time_accumulates", after > before, "before=%.6f after=%.6f" % [before, after])
	_check("delta_is_shared_value", _controller.call("simulation_delta") > 0.0
		and absf((after - before) - delta_sum) < 0.0001,
		"sum=%.6f time=%.6f" % [delta_sum, after - before])

	# Pause freezes time, delta, movement and work progress simultaneously.
	_controller.call("set_colonist_speed", 0, 600.0)
	var start_pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_controller.call("select_colonist", 0)
	_controller.call("command_selected_move", start_pos + Vector2(160.0, 0.0))
	await _wait_frames(3)
	_controller.call("set_simulation_paused", true)
	var paused_time: float = _time()
	var paused_pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var paused_delta: float = float(_controller.call("simulation_delta"))
	await _wait_frames(25)
	var still_time: float = _time()
	var still_pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("pause_freezes_world_time", is_equal_approx(still_time, paused_time),
		"before=%.6f after=%.6f" % [paused_time, still_time])
	_check("pause_zero_delta", is_equal_approx(float(_controller.call("simulation_delta")), 0.0)
		and is_equal_approx(paused_delta, 0.0), "delta=%f" % float(_controller.call("simulation_delta")))
	_check("pause_freezes_movement", still_pos.distance_to(paused_pos) < 0.001,
		"from=%s to=%s" % [str(paused_pos), str(still_pos)])

	# Resume must not bank the paused wall time.
	_controller.call("set_simulation_paused", false)
	await _wait_frames(2)
	var resumed_time: float = _time()
	_check("resume_continues", resumed_time > paused_time
		and (resumed_time - paused_time) < 0.2,
		"paused=%.6f resumed=%.6f" % [paused_time, resumed_time])
	var moved: bool = await _wait_until(func():
		var p: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
		return p.distance_to(start_pos) > 32.0, 200)
	_check("movement_uses_clock_delta", moved,
		"from=%s now=%s" % [str(start_pos), str(_controller.call("colonist_positions")[0])])

	# Sub-pixel target: the exact case where simulate(0) used to snap and clear
	# the move command during a paused frame.
	var near_start: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var near_target: Vector2 = near_start + Vector2(0.5, 0.0)
	_controller.call("select_colonist", 0)
	_controller.call("command_selected_move", near_target)
	var near_before: Dictionary = _work_state()
	var near_pos_before: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_controller.call("set_simulation_paused", true)
	await _wait_frames(20)
	var near_after: Dictionary = _work_state()
	var near_pos_after: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var near_target_before: Vector2 = near_before.get("move_target", Vector2.ZERO)
	var near_target_after: Vector2 = near_after.get("move_target", Vector2.ZERO)
	_check("pause_near_target_keeps_state",
		near_pos_after.distance_to(near_pos_before) < 0.0001
		and bool(near_after.get("has_move_target", false))
		and near_target_after.distance_to(near_target_before) < 0.0001
		and not bool(near_after.get("has_target", true))
		and is_equal_approx(float(near_after.get("progress_seconds", -1.0)),
			float(near_before.get("progress_seconds", -2.0))),
		"pos %s -> %s, move_target %s -> %s, has_move=%s, work_target=%s, progress=%.6f -> %.6f" % [
			str(near_pos_before), str(near_pos_after), str(near_target_before), str(near_target_after),
			str(near_after.get("has_move_target", false)), str(near_after.get("has_target", true)),
			float(near_before.get("progress_seconds", -1.0)), float(near_after.get("progress_seconds", -1.0))])
	_controller.call("set_simulation_paused", false)
	var near_done: bool = await _wait_until(func():
		var st: Dictionary = _work_state()
		var p: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
		return p.distance_to(near_target) < 0.01 and not bool(st.get("has_move_target", true)), 30)
	_check("resume_finishes_near_move", near_done,
		"target=%s now=%s has_move=%s" % [str(near_target),
			str(_controller.call("colonist_positions")[0]), str(_work_state().get("has_move_target", true))])

	# Work cycle: reach a genuinely running cycle (0 < seconds < period) before
	# pausing. An immediate pause after the command would only prove an idle
	# colonist stays idle, which is not what the clock guarantees.
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(HOME_TILE))
	_controller.call("set_colonist_work_period", 0, 1.0)
	await _wait_frames(5)
	var ore_ready: bool = bool(_controller.call("debug_set_surface_ore", ORE_TILE, SurfaceOreScript.ORE_IRON, 5))
	_check("work_fixture_ready", ore_ready and _ore_remaining() == 5, "ore=%d" % _ore_remaining())
	_controller.call("select_colonist", 0)
	_check("mine_command_accepted", bool(_controller.call("command_selected_mine", ORE_TILE)))
	var work_started: bool = await _wait_until(func():
		var st: Dictionary = _work_state()
		if not bool(st.get("working", false)):
			return false
		var seconds: float = float(st.get("progress_seconds", -1.0))
		var period: float = float(st.get("period_seconds", 0.0))
		return seconds > 0.0001 and seconds < period - 0.0001, 240)
	if not work_started:
		_check("work_cycle_reached_active_state", false,
			"never reached 0<progress<period within 240 frames: %s" % str(_work_state()))
		_finish(REPORT_PATH, "CLOCK_FULL")
		return
	var work_before_state: Dictionary = _work_state()
	var work_before: float = float(work_before_state.get("progress_seconds", -1.0))
	var work_period: float = float(work_before_state.get("period_seconds", -1.0))
	var work_pos_before: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("work_cycle_reached_active_state", work_before > 0.0 and work_before < work_period
		and bool(work_before_state.get("working", false))
		and str(work_before_state.get("work_kind", "")) == "mine",
		"progress=%.6f period=%.3f kind=%s" % [work_before, work_period,
			str(work_before_state.get("work_kind", ""))])

	_controller.call("set_simulation_paused", true)
	var work_time: float = _time()
	var ore_at_pause: int = _ore_remaining()
	await _wait_frames(20)
	var work_after_state: Dictionary = _work_state()
	var work_after: float = float(work_after_state.get("progress_seconds", -1.0))
	var work_pos_after: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("pause_freezes_work",
		is_equal_approx(work_after, work_before)
		and is_equal_approx(_time(), work_time)
		and _ore_remaining() == ore_at_pause and ore_at_pause == 5
		and work_pos_after.distance_to(work_pos_before) < 0.0001
		and bool(work_after_state.get("working", false))
		and str(work_after_state.get("work_kind", "")) == str(work_before_state.get("work_kind", ""))
		and bool(work_after_state.get("has_target", false)) == bool(work_before_state.get("has_target", false)),
		"progress=%.6f/%.3f -> %.6f/%.3f ore=%d time=%.6f->%.6f pos=%s->%s" % [
			work_before, work_period, work_after, work_period, _ore_remaining(),
			work_time, _time(), str(work_pos_before), str(work_pos_after)])
	_controller.call("set_simulation_paused", false)
	var mined: bool = await _wait_until(func(): return _ore_remaining() == 4, 300)
	_check("work_cycle_uses_clock_delta", mined and _time() > work_time,
		"ore=%d t=%.6f" % [_ore_remaining(), _time()])

	# Real accumulated time must reach the file, not the old constant 0.0.
	var live_a: float = _time()
	var saved_a: bool = bool(_controller.call("save_slot", SLOT_A))
	var raw_a: Dictionary = _read_raw_slot(SLOT_A)
	_check("save_writes_real_world_time", saved_a and _slot_time(SLOT_A) > 0.0
		and absf(_slot_time(SLOT_A) - live_a) < 0.01,
		"live=%.6f file=%.6f" % [live_a, _slot_time(SLOT_A)])

	# Slot B is a genuinely new world: zero, then an independently advanced time.
	_check("slot_b_new_world_zero", bool(_controller.call("start_new_world", SLOT_B))
		and is_equal_approx(_time(), 0.0), "t=%.6f" % _time())
	await _wait_frames(25)
	var live_b: float = _time()
	_controller.call("save_slot", SLOT_B)
	var file_b: float = _slot_time(SLOT_B)
	_check("slot_b_independent_time", file_b > 0.0 and absf(file_b - live_b) < 0.01
		and absf(file_b - _slot_time(SLOT_A)) > 0.01,
		"A=%.6f B=%.6f" % [_slot_time(SLOT_A), file_b])

	# Loading either slot restores its own time, in both directions.
	var loaded_a: Dictionary = _controller.call("load_slot", SLOT_A)
	_check("load_slot_a_restores_time", bool(loaded_a.get("ok", false))
		and absf(_time() - _slot_time(SLOT_A)) < 0.01, "t=%.6f" % _time())
	var loaded_b: Dictionary = _controller.call("load_slot", SLOT_B)
	_check("load_slot_b_restores_time", bool(loaded_b.get("ok", false))
		and absf(_time() - file_b) < 0.01, "t=%.6f" % _time())

	# An accepted load can still be placing residents in streamed chunks.
	# Prove the premature switch is refused, then wait for actual save readiness.
	var pending_guard_ok := true
	if bool(_controller.call("save_blocked")):
		var premature := bool(_controller.call("save_slot", SLOT_A))
		pending_guard_ok = not premature \
			and str(_controller.call("last_switch_error")) == "save waiting for actor locations" \
			and str(_controller.call("session_slot")) == SLOT_B \
			and absf(_slot_time(SLOT_A) - live_a) < 0.01
		print("[CLOCK_RESTORE_BARRIER] premature=%s error=%s" % [premature, _controller.call("last_switch_error")])
	var save_ready := await _wait_until(func(): return not bool(_controller.call("save_blocked")), 300)

	# Cross-slot save from B back into A: A must keep its own stored time.
	var switched: bool = save_ready and bool(_controller.call("save_slot", SLOT_A))
	_check("switch_slot_does_not_bleed_time", pending_guard_ok and save_ready and switched
		and absf(_slot_time(SLOT_A) - file_b) > 0.01
		and absf(_time() - _slot_time(SLOT_A)) < 0.01
		and str(_controller.call("session_slot")) == SLOT_A,
		"ready=%s A=%.6f B=%.6f live=%.6f error=%s" % [
			save_ready, _slot_time(SLOT_A), file_b, _time(), _controller.call("last_switch_error")])

	# Older saves without world_time remain loadable and start from zero.
	var legacy: Dictionary = raw_a.duplicate(true)
	legacy.erase("world_time")
	_check("legacy_slot_written", _write_raw_slot(SLOT_LEGACY, legacy))
	var legacy_result: Dictionary = _controller.call("load_slot", SLOT_LEGACY)
	_check("missing_world_time_defaults_zero", bool(legacy_result.get("ok", false))
		and is_equal_approx(_time(), 0.0), "t=%.6f" % _time())

	# A malformed value must be refused instead of quietly becoming zero.
	var bad: Dictionary = raw_a.duplicate(true)
	bad["world_time"] = "not-a-number"
	_check("bad_slot_written", _write_raw_slot(SLOT_BAD, bad))
	var bad_result: Dictionary = _controller.call("load_slot", SLOT_BAD)
	_check("bad_world_time_rejected", not bool(bad_result.get("ok", false))
		and str(bad_result.get("error", "")).contains("world_time"),
		str(bad_result.get("error", "")))

	_finish(REPORT_PATH, "CLOCK_FULL")


# ---------------------------------------------------------------- verify

## Cold start in a separate process: the slot is auto-loaded exactly like a
## real game start. The saved value is read straight from disk by this process.
func _run_verify() -> void:
	await _wait_frames(60)
	var expected: float = _slot_time(SLOT_A)
	_check("cold_start_slot_bound", str(_controller.call("session_slot")) == SLOT_A,
		str(_controller.call("session_slot")))
	_check("cold_start_load_ok", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("cold_start_saved_time_positive", expected > 0.0, "file=%.6f" % expected)
	_check("cold_start_restores_world_time", _restored_time >= 0.0
		and absf(_restored_time - expected) < 0.0001,
		"at_start=%.6f file=%.6f" % [_restored_time, expected])
	_check("cold_start_continues_from_saved", _time() > expected and _time() < expected + 2.0,
		"live=%.6f file=%.6f" % [_time(), expected])
	_check("cold_start_no_offline_catchup", _time() < expected + 2.0,
		"live=%.6f file=%.6f" % [_time(), expected])
	_controller.call("set_simulation_paused", true)
	var frozen: float = _time()
	await _wait_frames(20)
	_check("cold_start_pause_freezes", is_equal_approx(_time(), frozen),
		"before=%.6f after=%.6f" % [frozen, _time()])
	_controller.call("set_simulation_paused", false)
	await _wait_frames(10)
	_check("cold_start_resumes_from_saved", _time() > frozen,
		"frozen=%.6f now=%.6f" % [frozen, _time()])
	_finish(VERIFY_REPORT_PATH, "CLOCK_VERIFY")
