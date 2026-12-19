extends SceneTree

## Run: godot --headless --path godot --script res://scripts/dev/test_work_scheduler_cap.gd
const Scheduler := preload("res://scripts/world/work_scheduler.gd")
const Settings := preload("res://scripts/world/work_settings.gd")

var _checks := 0
var _failures := 0


func _initialize() -> void:
	var scheduler := Scheduler.new()
	# The live controller can emit 32 visible tree and 32 remembered ore
	# candidates before it even considers a stocked workshop.
	var backlog: Array = []
	for i in 32:
		backlog.append(_candidate("chop:%02d,0" % i, Settings.JOB_CHOPPING))
		backlog.append(_candidate("mine:%02d,0" % i, Settings.JOB_MINING))
	backlog.append(_candidate("produce:building:8", Settings.JOB_PRODUCTION))
	var priorities := {
		Settings.JOB_CHOPPING: 3, Settings.JOB_MINING: 4, Settings.JOB_PRODUCTION: 1,
	}
	var ranked := scheduler.rank_candidates(backlog, priorities)
	_check(ranked.size() == Scheduler.MAX_CANDIDATES
		and scheduler.last_ranked == Scheduler.MAX_CANDIDATES, "64-candidate cap stays in force")
	_check(not ranked.is_empty() and ranked[0].key == "produce:building:8",
		"priority-1 workshop enters the measured queue despite 64 lower priority targets")
	_check(not backlog[0].has("priority"), "ranking does not edit provider candidates")
	backlog.reverse()
	_check(scheduler.rank_candidates(backlog, priorities) == ranked,
		"input order cannot change the retained window")

	# Equal-priority rotation is also part of the order before truncation.
	# With a full lower-key backlog, the lexically last build id has been given
	# the first probe key by its provider.
	var rotation: Array = []
	for i in 64:
		var ordinary := _candidate("build:%02d" % i, Settings.JOB_CONSTRUCTION)
		ordinary.probe_key = "build:%08d" % (i + 1)
		rotation.append(ordinary)
	var rotating := _candidate("build:99", Settings.JOB_CONSTRUCTION)
	rotating.probe_key = "build:00000000"
	rotation.append(rotating)
	var same_priority := scheduler.rank_candidates(rotation, {Settings.JOB_CONSTRUCTION: 1})
	_check(same_priority.size() == Scheduler.MAX_CANDIDATES,
		"same-priority dispatch remains capped")
	_check(not same_priority.is_empty() and same_priority[0].key == rotating.key,
		"provider rotation gets first probe irrespective of stable target id")
	priorities[Settings.JOB_PRODUCTION] = 0
	var disabled := scheduler.rank_candidates(backlog, priorities)
	_check(disabled.size() == Scheduler.MAX_CANDIDATES and not disabled.any(
		func(row): return row.job == Settings.JOB_PRODUCTION), "disabled production still emits no work")
	var ties := scheduler.rank_candidates([
		_candidate("mine:2,0", Settings.JOB_MINING),
		_candidate("mine:1,0", Settings.JOB_MINING),
	], {Settings.JOB_MINING: 1})
	_check(ties.size() == 2 and ties[0].key == "mine:1,0", "stable fallback orders ties below cap")
	print("[WORK_CAP_RESULT] passed=%d/%d" % [_checks - _failures, _checks])
	quit(0 if _failures == 0 else 1)


func _candidate(key: String, job: String) -> Dictionary:
	return {"key": key, "job": job, "tile": Vector2i.ZERO}


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
	print("[PASS] " if ok else "[FAIL] ", label)

