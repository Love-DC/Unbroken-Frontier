extends RefCounted

## One resident, one ranking attempt. The navigation callback charges actual
## path calls against the shared pass budget. Only completed probes can rank.
const BUDGET_EXHAUSTED_REASON := "path call budget exhausted"

var measured: Array = []
var unmeasured := 0
var budget_cut := false
var last_failure := ""


func _init(colonist: Object, colonist_id: String, ranked: Array, pass_budget: Dictionary,
		calls_left: int, scheduler: Object, carried_count: Callable, free_stock: Callable,
		probe_candidate: Callable) -> void:
	var best_priority: int = -1
	var stopped_at: int = ranked.size()
	for i in ranked.size():
		var item: Variant = ranked[i]
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item as Dictionary
		var key: String = str(entry.get("key", ""))
		if bool(scheduler.call("is_claimed_by_other", key, colonist_id)):
			continue
		# MVP-03-B: a deliver target only exists for the colonist carrying the
		# item, and a pickup target is useless to one whose hands are full. Both
		# are filtered here, before any path search is charged.
		if str(entry.get("carrier", "")) != "" and str(entry.get("carrier", "")) != colonist_id:
			continue
		if bool(entry.get("needs_empty_cargo", false)) and int(carried_count.call(colonist_id)) > 0:
			continue
		# Another worker may have taken the last unit earlier in this pass.
		if entry.has("storage"):
			var free: int = free_stock.call(entry.storage, entry.item)
			if free < (int(entry.count) if entry.work_kind == "produce_fetch" else 1):
				continue
			entry.count = mini(int(entry.count), free)
		var priority: int = int(entry.get("priority", 0))
		if best_priority < 0:
			best_priority = priority
		elif priority != best_priority and not measured.is_empty():
			break
		if calls_left <= 0 or int(pass_budget["calls"]) >= int(pass_budget["limit"]):
			budget_cut = true
			stopped_at = i
			break
		var probe: Dictionary = probe_candidate.call(colonist, entry, pass_budget, calls_left)
		calls_left -= int(probe.get("calls", 0))
		if not bool(probe.get("ok", false)):
			# A refused call is not an unreachable target: the candidate was
			# never measured, so it must not be reported as "unreachable" and it
			# must not end up in the sort with a placeholder cost.
			if str(probe.get("reason", "")) == BUDGET_EXHAUSTED_REASON:
				budget_cut = true
				stopped_at = i
				break
			last_failure = str(probe.get("reason", ""))
			continue
		var sample: Dictionary = entry.duplicate()
		# An alternate keeps this candidate's stable key and priority, but its
		# measured route must reserve and walk to the actual alternate source.
		sample.merge(probe.get("selected_fetch", {}), true)
		sample.merge(probe.get("selected_research", {}), true)
		sample["cost"] = float(probe.get("cost", 0.0))
		sample["plan"] = probe.get("plan", {})
		measured.append(sample)
		if bool(probe.get("exhausted", false)):
			# The candidate itself is measured, but its own approach cells were
			# only partly compared: the ranking cannot claim completeness.
			budget_cut = true
			stopped_at = i + 1
			break
	if budget_cut:
		unmeasured = _count_unmeasured(scheduler, ranked, stopped_at, colonist_id, best_priority)


## How many candidates of the tier being measured never got a probe because the
## budget ran out. Reported in the dispatch stats, so "this order was partial"
## is a number, not a guess.
static func _count_unmeasured(scheduler: Object, ranked: Array, start: int, colonist_id: String,
		best_priority: int) -> int:
	var count: int = 0
	for i in range(maxi(start, 0), ranked.size()):
		var item: Variant = ranked[i]
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item as Dictionary
		if bool(scheduler.call("is_claimed_by_other", str(entry.get("key", "")), colonist_id)):
			continue
		if best_priority >= 0 and int(entry.get("priority", 0)) != best_priority:
			break
		count += 1
	return count
