extends RefCounted

## One priority snapshot per worker and pass. Only the scheduler ranks jobs,
## and the caller still owns the shared path-probe budget.
const WorkSettings := preload("res://scripts/world/work_settings.gd")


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
