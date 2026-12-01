class_name WorkSettings
extends RefCounted

## Persistent work settings for a colony (MVP-03).
##
## Priority semantics follow RimWorld: 0 means "do not do this job", 1 is the
## highest priority and 4 the lowest. A colonist given 1 for mining is attended
## to before one given 3 for the same job. Ties are broken by stable colonist id
## so the order is deterministic.
##
## Only "mining" exists today and the work loop merely asks "is this job on?",
## so the UI deliberately exposes a plain on/off switch instead of fake P1..P4
## buttons that would behave identically. The payload is still keyed by
## (colonist id -> job id -> priority), so hauling/building/research can join the
## same panel and the same save format once a scheduler can actually compare
## them; no scheduling framework is built ahead of that need.
##
## Colonists are identified by a stable id (scene-authored, with the node name
## as fallback), never by their position in the scene's child array. Version 1
## payloads stored scene indices; they are accepted and converted to stable ids
## exactly once, by the controller, before anything is written back to disk.

const SCHEMA_VERSION: int = 3
## Version 2 is this branch's first id-keyed payload: same shape, same 1..4
## range, so it is read with the current decoder.
const PRIORITY_VERSION: int = 2
## Version 1 stored scene indices in `auto_mine`.
const LEGACY_VERSION: int = 1

const JOB_MINING: String = "mining"
const KNOWN_JOBS: Array = ["mining"]
const MAX_COLONISTS: int = 64
const MAX_ID_LENGTH: int = 64

## 0 = off, 1 = highest ... 4 = lowest (RimWorld convention).
const MIN_PRIORITY: int = 1
const MAX_PRIORITY: int = 4
## What set_enabled(true) writes: the strongest priority for that job.
const ENABLED_PRIORITY: int = MIN_PRIORITY

## stable colonist id -> {job id: priority 1..4}. Zero priorities are not kept.
var priorities: Dictionary = {}
## Only populated by a version 1 payload until migrate_legacy_indices() runs.
var legacy_indices: Array = []
var modified: bool = false
var last_error: String = ""


static func _valid_id(v: Variant) -> bool:
	if typeof(v) != TYPE_STRING:
		return false
	var s: String = str(v)
	return s.length() > 0 and s.length() <= MAX_ID_LENGTH


static func _valid_job(v: Variant) -> bool:
	return typeof(v) == TYPE_STRING and KNOWN_JOBS.has(str(v))


static func _valid_priority(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= 0 and int(v) <= MAX_PRIORITY
	if t == TYPE_FLOAT:
		var f: float = float(v)
		return is_finite(f) and f == floor(f) and f >= 0.0 and f <= float(MAX_PRIORITY)
	return false


## 0 when the job is off, otherwise 1..4 with 1 the most urgent.
func job_priority(colonist_id: String, job: String = JOB_MINING) -> int:
	if not _valid_id(colonist_id) or not _valid_job(job):
		return 0
	var row_v: Variant = priorities.get(colonist_id, null)
	if not (row_v is Dictionary):
		return 0
	return int((row_v as Dictionary).get(job, 0))


func is_enabled(colonist_id: String, job: String = JOB_MINING) -> bool:
	return job_priority(colonist_id, job) > 0


## Returns false for an unknown job, bad id or out-of-range priority; a legal
## no-op (setting the value it already had) returns true without marking dirty.
func set_priority(colonist_id: String, job: String, value: int) -> bool:
	if not _valid_id(colonist_id) or not _valid_job(job) or value < 0 or value > MAX_PRIORITY:
		return false
	var row: Dictionary = {}
	if priorities.has(colonist_id) and (priorities[colonist_id] is Dictionary):
		row = (priorities[colonist_id] as Dictionary).duplicate()
	var old: int = int(row.get(job, 0))
	if old == value:
		return true
	if value == 0:
		row.erase(job)
		if row.is_empty():
			priorities.erase(colonist_id)
		else:
			priorities[colonist_id] = row
		modified = true
	else:
		row[job] = value
		priorities[colonist_id] = row
	modified = true
	return true


## On/off helper for the current single-job UI. "On" is the highest priority;
## switching a job on must never make it look less urgent than a job switched on
## earlier.
func set_enabled(colonist_id: String, value: bool, job: String = JOB_MINING) -> bool:
	if value and job_priority(colonist_id, job) > 0:
		return true
	return set_priority(colonist_id, job, ENABLED_PRIORITY if value else 0)


func ids_with_job(job: String = JOB_MINING) -> Array:
	var result: Array = []
	if not _valid_job(job):
		return result
	for id in priorities.keys():
		if int(job_priority(str(id), job)) > 0:
			result.append(str(id))
	result.sort()
	return result


## Job ids this payload was written with, in ascending priority order (1 first).
## Not used by the loop yet: with one job type there is nothing to order.
func ids_sorted_for_job(job: String = JOB_MINING) -> Array:
	var entries: Array = []
	for id in ids_with_job(job):
		entries.append({"id": str(id), "priority": int(job_priority(str(id), job))})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["priority"]) != int(b["priority"]):
			return int(a["priority"]) < int(b["priority"])
		return str(a["id"]) < str(b["id"]))
	var ordered: Array = []
	for entry in entries:
		ordered.append(str((entry as Dictionary)["id"]))
	return ordered


func serialize() -> Dictionary:
	var rows: Dictionary = {}
	for id in priorities.keys():
		var source: Dictionary = priorities[id] as Dictionary
		var row: Dictionary = {}
		for job in source.keys():
			var value: int = int(source[job])
			if value > 0:
				row[str(job)] = value
		if not row.is_empty():
			rows[str(id)] = row
	return {
		"version": SCHEMA_VERSION,
		"jobs": KNOWN_JOBS.duplicate(),
		"priorities": rows,
	}


func clear() -> void:
	priorities = {}
	legacy_indices = []
	modified = false
	last_error = ""


## v1's `auto_mine` list holds scene indices. The controller supplies the stable
## ids in the same order so the conversion happens exactly once, before any save
## writes this object back to disk. Stale indices (an old save with more
## colonists than the current scene) are skipped instead of being guessed onto
## somebody else.
func migrate_legacy_indices(ids: Array) -> bool:
	if legacy_indices.is_empty():
		return true
	var converted: Dictionary = {}
	for item in legacy_indices:
		var index: int = int(item)
		if index < 0 or index >= ids.size():
			continue
		var id: String = str(ids[index])
		if not _valid_id(id):
			last_error = "work_settings legacy index %d has no stable colonist id" % index
			return false
		converted[id] = {JOB_MINING: ENABLED_PRIORITY}
	priorities = converted
	legacy_indices = []
	modified = true
	last_error = ""
	return true


## True while a v1 payload is still waiting to be converted. Saving in this
## state would write an empty version 3 object over the player's settings, so
## the save path refuses to run until migration succeeded.
func migration_pending() -> bool:
	return not legacy_indices.is_empty()


## Absent/null payload means "all jobs off". A present payload is decoded into
## temporaries; nothing is adopted until every field passes validation.
func deserialize(data: Variant) -> bool:
	last_error = ""
	if data == null:
		clear()
		return true
	if not (data is Dictionary):
		last_error = "work_settings is not an object"
		return false
	var d: Dictionary = data as Dictionary
	if d.is_empty():
		clear()
		return true
	var version_v: Variant = d.get("version", null)
	if typeof(version_v) != TYPE_INT and typeof(version_v) != TYPE_FLOAT:
		last_error = "work_settings version is missing"
		return false
	var version: int = int(version_v)
	if version != SCHEMA_VERSION and version != PRIORITY_VERSION and version != LEGACY_VERSION:
		last_error = "work_settings version is not %d" % SCHEMA_VERSION
		return false
	if version == LEGACY_VERSION:
		return _deserialize_legacy(d)

	var jobs_v: Variant = d.get("jobs", null)
	if not (jobs_v is Array):
		last_error = "work_settings.jobs is not an array"
		return false
	var seen_jobs: Dictionary = {}
	for job_v in (jobs_v as Array):
		if not _valid_job(job_v) or seen_jobs.has(str(job_v)):
			last_error = "work_settings.jobs has an unknown or duplicate job"
			return false
		seen_jobs[str(job_v)] = true

	var raw_priorities: Variant = d.get("priorities", null)
	if not (raw_priorities is Dictionary):
		last_error = "work_settings.priorities is not an object"
		return false
	if (raw_priorities as Dictionary).size() > MAX_COLONISTS:
		last_error = "work_settings.priorities has too many colonists"
		return false
	var decoded: Dictionary = {}
	for id_v in (raw_priorities as Dictionary).keys():
		if not _valid_id(id_v):
			last_error = "work_settings.priorities has an invalid colonist id"
			return false
		var id: String = str(id_v)
		var row_v: Variant = (raw_priorities as Dictionary)[id_v]
		if not (row_v is Dictionary):
			last_error = "work_settings priorities for '%s' is not an object" % id
			return false
		var decoded_row: Dictionary = {}
		for job_v in (row_v as Dictionary).keys():
			if not _valid_job(job_v) or not _valid_priority((row_v as Dictionary)[job_v]):
				last_error = "work_settings priority for '%s/%s' is invalid" % [id, str(job_v)]
				return false
			var value: int = int((row_v as Dictionary)[job_v])
			if value > 0:
				decoded_row[str(job_v)] = value
		if not decoded_row.is_empty():
			decoded[id] = decoded_row

	priorities = decoded
	legacy_indices = []
	modified = false
	return true


func _deserialize_legacy(d: Dictionary) -> bool:
	var raw: Variant = d.get("auto_mine", null)
	if not (raw is Array):
		last_error = "work_settings.auto_mine is not an array"
		return false
	var decoded: Array = []
	for item in (raw as Array):
		# A legacy entry is a scene index (0..MAX_COLONISTS-1), not a priority.
		var t: int = typeof(item)
		var index: int = -1
		if t == TYPE_INT:
			index = int(item)
		elif t == TYPE_FLOAT and is_finite(float(item)) and float(item) == floor(float(item)):
			index = int(item)
		if index < 0 or index >= MAX_COLONISTS:
			last_error = "work_settings.auto_mine has an invalid colonist index"
			return false
		if decoded.has(index):
			last_error = "work_settings.auto_mine has a duplicate colonist index"
			return false
		decoded.append(index)
	priorities = {}
	legacy_indices = decoded
	modified = false
	return true
