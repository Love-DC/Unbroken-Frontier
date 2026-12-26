extends RefCounted

## One priority snapshot per worker and pass. Only the scheduler ranks jobs,
## and the caller still owns the shared path-probe budget.
const WorkSettings := preload("res://scripts/world/work_settings.gd")


var _worker: Callable
var _busy: Callable
var _note: Callable
var _measure: Callable
var _assign: Callable


func _init(worker: Callable, busy: Callable, note: Callable, measure: Callable, assign: Callable) -> void:
	_worker = worker
	_busy = busy
	_note = note
	_measure = measure
	_assign = assign


## Recheck availability immediately before ranking. Earlier workers may have
## claimed a target or changed another worker's assignment during this pass.
func run(ids: Array, candidates: Array, work_settings: WorkSettings, scheduler: Object,
		colony: Object, notes: Dictionary, pass_budget: Dictionary) -> void:
	if candidates.is_empty():
		# A colonist that is already working has no reason to be told there is
		# nothing to do: the candidate list only holds *free* targets, so the
		# targets its own reservation hides are exactly the ones it is busy with.
		for id: String in ids:
			if _busy.call(id):
				continue
			if not notes.has(id):
				_note.call(id, str(scheduler.REASON_NO_TARGET))
		return

	var policies := {}
	for id: String in ids:
		if _busy.call(id) or colony.call("should_seek_food", id):
			continue
		var policy := priorities(work_settings, id)
		if policy.is_empty():
			_note.call(id, "all jobs off")
			continue
		policies[id] = policy
	for id: String in ordered_workers(policies.keys(), work_settings, policies):
		var colonist: Object = _worker.call(id)
		if colonist == null or _busy.call(id):
			continue
		var ranked: Array = scheduler.call("rank_candidates", candidates, policies[id])
		ranked = prefer_marked_timber(ranked, not work_settings.timber_marks.is_empty())
		if ranked.is_empty():
			_note.call(id, str(scheduler.REASON_NO_TARGET))
			continue
		# Issue #18: rank by priority first, then by the cost the navigation
		# service actually returned. The measurement is charged to this pass's
		# shared path budget, so comparing candidates can never fan out.
		var measured: Array = _measure.call(colonist, id, ranked, pass_budget)
		for sample in measured:
			if _assign.call(colonist, id, sample as Dictionary):
				_note.call(id, "")
				break


## Keep candidates for any enabled role, including those of busy residents.
## Eligibility to start an assignment is checked separately by the caller.
static func enabled_jobs(settings: Object, ids: Array) -> Dictionary:
	var enabled := {}
	for job: String in WorkSettings.KNOWN_JOBS:
		for id in ids:
			if settings.job_priority(str(id), job) > 0:
				enabled[job] = true
				break
	return enabled


static func priorities(settings: Object, worker: String) -> Dictionary:
	var result := {}
	for job: String in WorkSettings.KNOWN_JOBS:
		var priority: int = settings.job_priority(worker, job)
		if priority > 0:
			result[job] = priority
	return result


static func ordered_workers(ids: Array, settings: Object, policies: Dictionary = {}) -> Array:
	var entries := []
	for id: String in ids:
		var policy: Dictionary = policies[id] if policies.has(id) else priorities(settings, id)
		var best := 99
		for priority: int in policy.values():
			best = mini(best, priority)
		entries.append({"id": id, "best": best})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.best < b.best if a.best != b.best else a.id < b.id)
	var ordered := []
	for entry in entries:
		ordered.append(entry.id)
	return ordered


static func measured_order(rows: Array, worker: String, marked: bool, preferred_site: String) -> Array:
	var ordered := prefer_marked_timber(rows, marked)
	ordered = _prefer_construction_site(ordered, preferred_site)
	return _production_continuation_order(ordered, worker)


## Keep every other job in its original slot. Only rearrange chopping entries
## for an actor, both before spending the existing probe budget and when picking
## among measured (reachable) paths. With no marks the original order is exact.
static func prefer_marked_timber(rows: Array, marked: bool) -> Array:
	if not marked:
		return rows
	var slots: Array[int] = []
	var preferred: Array = []
	var ordinary: Array = []
	for index in rows.size():
		var row: Dictionary = rows[index]
		if not str(row.get("key", "")).begins_with("chop:"):
			continue
		slots.append(index)
		if bool(row.get("timber_priority", false)):
			preferred.append(row)
		else:
			ordinary.append(row)
	if preferred.is_empty() or ordinary.is_empty():
		return rows
	preferred.append_array(ordinary)
	var result := rows.duplicate()
	for i in slots.size():
		result[slots[i]] = preferred[i]
	return result


## The one visible mark reorders only existing, path-measured blueprint work.
## Storage, other jobs, and the player's priority tier stay in their own slots.
static func _prefer_construction_site(rows: Array, preferred: String) -> Array:
	if preferred.is_empty():
		return rows
	return _prefer_blueprint_work_slot(_prefer_blueprint_work_slot(rows, preferred, false), preferred, true)


static func _prefer_blueprint_work_slot(rows: Array, preferred: String, delivery: bool) -> Array:
	var slots: Array[int] = []
	var chosen := -1
	for i in rows.size():
		var row: Dictionary = rows[i]
		var eligible := str(row.get("job", "")) == WorkSettings.JOB_CONSTRUCTION
		if delivery:
			eligible = str(row.get("job", "")) == WorkSettings.JOB_HAULING \
				and str(row.get("key", "")).begins_with("haul:")
		if not eligible:
			continue
		slots.append(i)
		if str(row.get("building", "")) == preferred:
			chosen = slots.size() - 1
			break
	if chosen <= 0:
		return rows
	var result := rows.duplicate()
	for i in range(chosen, 0, -1):
		result[slots[i]] = rows[slots[i - 1]]
	result[slots[0]] = rows[slots[chosen]]
	return result


## A real, reachable continuation of this worker's partial input should not
## repeatedly lose to putting that very stack back into the nearest crate.
## Keep ordinary deposits as fallback, preserve all other measured cost order,
## and never prefer production to a higher player priority.
static func _production_continuation_order(ordered: Array, colonist_id: String) -> Array:
	var continuation: Dictionary = {}
	for row: Dictionary in ordered:
		# Both a measured direct batch from this worker's carried ingredient and
		# a measured top-up are continuations. A nearby same-priority depot
		# must not make the resident unload the ingredient before doing either.
		if row.get("work_kind") in ["produce", "produce_fetch"] and row.get("carrier") == colonist_id:
			continuation = row
			break
	if continuation.is_empty():
		return ordered
	var priority: int = continuation.priority
	var result: Array = []
	var deposits: Array = []
	for row: Dictionary in ordered:
		if int(row.priority) > priority and not deposits.is_empty():
			result.append_array(deposits)
			deposits.clear()
		if int(row.priority) == priority and str(row.key).begins_with("haulstore:") \
				and row.get("carrier") == colonist_id and row.get("item") == continuation.item:
			deposits.append(row)
		else:
			result.append(row)
	result.append_array(deposits)
	return result
