extends SceneTree

const Measurement := preload("res://scripts/world/work_measurement.gd")
const Dispatch := preload("res://scripts/world/work_dispatch.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func is_claimed_by_other(key: String, _worker: String) -> bool:
	return key == "claimed"


func probe(_actor: Object, entry: Dictionary, budget: Dictionary, _left: int) -> Dictionary:
	budget.calls += 1
	match entry.key:
		"blocked":
			return {"ok": false, "reason": "blocked"}
		"refused":
			return {"ok": false, "reason": Measurement.BUDGET_EXHAUSTED_REASON}
	return {"ok": true, "calls": 1, "cost": 4.0, "exhausted": entry.key == "partial",
		"selected_fetch": {"storage": "alternate"}}


func measure(entries: Array, budget: Dictionary, limit := 6) -> Measurement:
	return Measurement.new(null, "a", entries, budget, limit, self,
		func(_worker): return 1, func(_store, _item): return 1, probe)


func _initialize() -> void:
	var settings := Jobs.new()
	settings.assign("a", settings.create_profile("Haul"))
	settings.set_enabled("a", true, Jobs.JOB_HAULING)
	settings.assign("b", settings.create_profile("Build"))
	settings.set_enabled("b", true, Jobs.JOB_CONSTRUCTION)
	var jobs := Dispatch.enabled_jobs(settings, ["a", "b"])
	check(jobs.has(Jobs.JOB_HAULING) and jobs.has(Jobs.JOB_CONSTRUCTION), "union of roles")
	check(Dispatch.enabled_jobs(settings, []).is_empty(), "no workers")
	var budget := {"calls": 0, "limit": 20}
	var skip := [{"key": "claimed"}, {"key": "wrong", "carrier": "b"},
		{"key": "full", "needs_empty_cargo": true},
		{"key": "short", "storage": "crate", "item": "wood", "count": 2, "work_kind": "produce_fetch"}]
	check(measure(skip, budget).measured.is_empty() and budget.calls == 0, "filter before probing")
	var one := {"key": "one", "priority": 1}
	var two := {"key": "two", "priority": 2}
	var result := measure([one, two], budget)
	check(result.measured.size() == 1 and budget.calls == 1 and not result.budget_cut, "first tier")
	check(result.measured[0].storage == "alternate" and not one.has("storage"), "copy probe choice")
	result = measure([one, one, {"key": "claimed"}, two], budget, 1)
	check(result.budget_cut and result.unmeasured == 1 and result.measured.size() == 1, "worker limit")
	result = measure([{"key": "partial", "priority": 1}, one], budget)
	check(result.budget_cut and result.measured.size() == 1 and result.unmeasured == 1, "partial route")
	result = measure([{"key": "blocked"}], budget)
	check(result.last_failure == "blocked" and not result.budget_cut, "unreachable")
	result = measure([{"key": "refused"}], budget)
	check(result.last_failure.is_empty() and result.budget_cut and result.unmeasured == 1, "budget refusal")
	budget.limit = budget.calls
	result = measure([one, one], budget)
	check(budget.calls == budget.limit and result.unmeasured == 2 and result.measured.is_empty(), "pass limit")
	print("MEASUREMENT %d/%d" % [checks - failures, checks])
	quit(int(failures > 0))
