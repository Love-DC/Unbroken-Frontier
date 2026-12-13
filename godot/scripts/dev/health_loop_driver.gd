extends Node

## Runtime integration checks for explicit damage, death, scheduler refusal and
## the player-facing report. Uses the real colony controller and colonist nodes.
var _checks: int = 0
var _failed: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	for i in 4:
		await get_tree().process_frame
	var controller: Node = get_parent()
	controller.set("simulation_scale", 1.0)
	_check("new_world_starts", bool(controller.call("start_new_world", "health_loop")))
	var active: bool = false
	for i in 200:
		if bool(controller.call("chunk_active", Vector2i.ZERO)):
			active = true
			break
		await get_tree().process_frame
	_check("home_chunk_activated", active)
	controller.set_process(false)
	var ids: Array = controller.call("colonist_ids")
	_check("colonist_roster_exists", not ids.is_empty())
	if ids.is_empty():
		_finish()
		return
	var id: String = str(ids[0])
	var colonist: Object = get_node("../Colonists/Colonist0")
	_check("initial_health_is_full", float(controller.call("health_state", id).get("health", -1.0)) == 100.0)
	colonist.call("command_move", Vector2(240.0, 240.0))
	var before: Vector2 = colonist.get("global_position")
	_check("explicit_damage_applied", float(controller.call("apply_colonist_damage", id, 100.0)) == 100.0)
	var report: Dictionary = {}
	for row_v in controller.call("work_report"):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == id:
			report = row
			break
	_check("death_is_visible_in_work_report", str(report.get("state", "")) == "dead"
		and float(report.get("health", -1.0)) == 0.0)
	_check("death_interrupts_motion_and_work", bool(colonist.get("incapacitated"))
		and not bool(colonist.get("has_move_target")) and not bool(colonist.get("has_work_target")))
	colonist.call("command_move", Vector2(320.0, 320.0))
	controller.call("_advance_simulation", 5.0)
	_check("dead_colonist_remains_stationary", colonist.get("global_position") == before)
	_check("dead_state_saves", bool(controller.call("save_slot", "health_loop")))
	var loaded: Dictionary = controller.call("load_slot", "health_loop")
	_check("dead_state_reloads", bool(loaded.get("ok", false))
		and not bool(controller.call("health_state", id).get("alive", true))
		and bool(colonist.get("incapacitated")))
	_finish()


func _check(name: String, passed: bool) -> void:
	_checks += 1
	if not passed:
		_failed += 1
	print("[%s] %s" % ["PASS" if passed else "FAIL", name])


func _finish() -> void:
	print("[HEALTH_LOOP_RESULT] total=%d failed=%d ok=%s" % [_checks, _failed, str(_failed == 0)])
	get_tree().quit(0 if _failed == 0 else 1)
