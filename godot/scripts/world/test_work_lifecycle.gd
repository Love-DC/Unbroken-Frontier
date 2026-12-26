extends SceneTree

const Lifecycle := preload("res://scripts/world/work_lifecycle.gd")
const Scheduler := preload("res://scripts/world/work_scheduler.gd")


class Actor extends RefCounted:
	var stable_id: String
	var work_source := "auto"
	var has_work_target := true
	var auto_note := ""
	var abort_reason := ""
	var stopped := false

	func _init(id: String) -> void:
		stable_id = id

	func stop() -> void:
		stopped = true
		has_work_target = false

	func take_abort_reason() -> String:
		var current := abort_reason
		abort_reason = ""
		return current


var workers := {"A": Actor.new("A"), "B": Actor.new("B")}
var scheduler := Scheduler.new()
var orders := Lifecycle.new(_worker, _now, _refresh)
var refreshes := 0
var total := 0
var failures := 0


func _worker(id: String) -> Object:
	return workers.get(id)


func _now() -> float:
	return 42.0


func _refresh() -> void:
	refreshes += 1


func _check(ok: bool, label: String) -> void:
	total += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	_manual_preemption()
	_automatic_failure()
	_production_release()
	_reset_world()
	print("[WORK_LIFECYCLE] passed=%d/%d" % [total - failures, total])
	quit(1 if failures else 0)


func _manual_preemption() -> void:
	scheduler.claim("mine:1,2", "A")
	orders.assignments.A = {"key": "mine:1,2"}
	_check(orders.claim_manual(null, scheduler, "B", "mine:1,2"), "manual order takes an auto claim")
	_check(workers.A.stopped and not orders.assignments.has("A"), "stop the previous walk")
	_check(not orders.claim_manual(null, scheduler, "A", "mine:1,2"), "manual holder cannot be displaced")
	_check(scheduler.owner_of("mine:1,2") == "B", "keep the first manual owner")
	_check(orders.claim_manual(null, scheduler, "B", "sow:3,4"), "replace own manual claim")
	_check(scheduler.owner_of("mine:1,2").is_empty(), "release the previous key")
	scheduler.claim("pickup:5,6", "B")
	orders.manual_farm_seed_fetches.B = {"ground_key": "pickup:5,6"}
	workers.B.work_source = "manual"
	workers.B.has_work_target = false
	workers.B.abort_reason = "path blocked"
	orders.reconcile(null, scheduler, Callable())
	_check(scheduler.claims_snapshot().is_empty() and orders.manual_farm_seed_fetches.is_empty(),
		"an interrupted sow releases both targets")
	_check(orders.notes.B == "work stopped: path blocked" and workers.B.abort_reason.is_empty(),
		"preserve and consume the navigation reason")
	var history := orders.history("B")
	history[0].text = "changed"
	_check(orders.history("B")[0].text != "changed", "history is a read-only snapshot")


func _automatic_failure() -> void:
	var key := "mine:2,-3"
	workers.A.has_work_target = true
	scheduler.claim(key, "A")
	orders.assignments.A = {"key": key}
	orders.reconcile(null, scheduler, func(_tile: Vector2i): return {"ore_id": 1, "ore_remaining": 1})
	_check(scheduler.owner_of(key) == "A", "keep a remembered live target")
	orders.reconcile(null, scheduler, func(_tile: Vector2i): return {})
	_check(orders.failed_targets.get(key) == 1 and scheduler.owner_of(key).is_empty(),
		"stale ore charges a single failure")
	_check(refreshes == 1 and orders.assignments.is_empty(), "refresh memory and drop stale assignment")
	orders.assignments.A = {"key": key}
	orders.fail(null, scheduler, workers.A, "transient", false)
	_check(orders.failed_targets[key] == 1, "transient failure is retryable")
	orders.assignments.A = {"key": "eat:0,0", "selected_meal": true}
	orders.food_targets.A = {"tile": Vector2i.ZERO}
	orders.fail(null, scheduler, workers.A, "meal changed")
	_check(not orders.failed_targets.has("eat:0,0") and orders.food_targets.is_empty(),
		"selected meal leaves no failed key or eating target")


func _production_release() -> void:
	orders.assignments.A = {"key": "produce:mill", "ground_pickup": "pickup:9,9"}
	for key in ["produce:mill", "pickup:9,9", "unrelated"]:
		scheduler.claim(key, "A")
	_check(not orders.release_auto_by_id(null, scheduler, "A", "produce:other"), "stale key rejected")
	_check(scheduler.claims_snapshot().size() == 3 and orders.assignments.has("A"), "retain active trip")
	_check(orders.release_auto(null, scheduler, workers.A), "release both workshop keys")
	_check(scheduler.claims_snapshot() == {"unrelated": "A"}, "retain unrelated claims")


func _reset_world() -> void:
	orders.manual_next_chop.A = {"ticket": 1}
	orders.manual_ingredient_pickups.B = {"count": 1}
	orders.retrieve_orders.B = {"tile": Vector2i.ONE}
	orders.reset(scheduler)
	_check(orders.history().is_empty() and orders.failed_targets.is_empty() and orders.notes.is_empty(),
		"new session has no old failures")
	_check(scheduler.claims_snapshot().is_empty() and orders.manual_next_chop.is_empty()
		and orders.manual_ingredient_pickups.is_empty() and orders.retrieve_orders.is_empty(),
		"clear queued actions and claims")
