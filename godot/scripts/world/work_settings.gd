class_name WorkSettings
extends RefCounted

## SDD-01 persistent work settings (Issue #16).
##
## Priority semantics are the product rule confirmed for this task: 0 means
## "this colonist does not take this job", 1 is the highest priority and 4 the
## lowest. A colonist on 1 for mining is dispatched before one on 3 for the same
## job. Both job sources (mining, research) participate in the same comparison,
## so the stored value is real scheduling data, not a UI-only switch.
##
## Colonists are identified by a stable id (scene-authored `colonist_id`, with a
## stable node name as fallback for older scenes), never by their index in the
## scene's child array. Version 1 of this payload (PR #9) stored scene indices in
## `auto_mine`; it is decoded into `legacy_indices` and converted exactly once by
## the controller, which knows the current scene's colonist ids. Saving is
## refused while that conversion is pending, so an un-migrated payload can never
## overwrite the player's settings with an empty object.

const SCHEMA_VERSION: int = 4
## Version 3 added the chopping and hauling job ids to the `jobs` list. Same
## shape as version 4, so it decodes with the current rules; the only difference
## is that an older save lists fewer jobs, which is not an error.
const PREVIOUS_VERSION: int = 3
## Version 2 is the first id-keyed payload: same shape and range as version 3,
## so it decodes with the current rules.
const PRIORITY_VERSION: int = 2
## Version 1 stored scene indices in `auto_mine`.
const LEGACY_VERSION: int = 1

const JOB_MINING: String = "mining"
const JOB_RESEARCH: String = "research"
## Issue #34-A: felling a forest tree, using the same priority/claim machinery.
const JOB_CHOPPING: String = "chopping"
## MVP-03-B: carrying build materials from a ground stack to a blueprint. A
## separate job because a player may want builders hauling while nobody mines.
## Adding a job does not change the payload shape: a save that predates it simply
## decodes it as 0 ("off"), which is the same rule every other job follows.
const JOB_HAULING: String = "hauling"
## MVP-03-C: standing at a supplied blueprint and advancing its construction
## clock. Separate from hauling so a player can staff a builder without ordering
## everybody to carry logs, and so a paused build is just "this job is off".
const JOB_CONSTRUCTION: String = "construction"
const KNOWN_JOBS: Array = [JOB_MINING, JOB_RESEARCH, JOB_CHOPPING, JOB_HAULING,
	JOB_CONSTRUCTION]

const MAX_COLONISTS: int = 64
const MAX_ID_LENGTH: int = 64

## 0 = off, 1 = highest ... 4 = lowest.
const MIN_PRIORITY: int = 1
const MAX_PRIORITY: int = 4
## What enabling a job writes when the caller does not pick a level.
const ENABLED_PRIORITY: int = MIN_PRIORITY

## stable colonist id -> {job id: priority 1..4}. Zero priorities are not kept.
var priorities: Dictionary = {}
## Only populated by a version 1 payload until migrate_legacy_indices() runs.
var legacy_indices: Array = []
var modified: bool = false
var last_error: String = ""


static func is_known_job(job: String) -> bool:
	return KNOWN_JOBS.has(job)


static func _valid_id(v: Variant) -> bool:
	if typeof(v) != TYPE_STRING:
		return false
	var s: String = str(v)
	if s.length() == 0 or s.length() > MAX_ID_LENGTH:
		return false
	return not s.contains("\n")


static func _valid_job(v: Variant) -> bool:
	return typeof(v) == TYPE_STRING and is_known_job(str(v))


static func _valid_priority(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= 0 and int(v) <= MAX_PRIORITY
	if t == TYPE_FLOAT:
		var f: float = float(v)
		return is_finite(f) and f == floor(f) and f >= 0.0 and f <= float(MAX_PRIORITY)
	return false


## 0 when the job is off for this colonist, otherwise 1..4 with 1 the most
## urgent. Unknown ids/jobs answer 0 instead of raising, so a query from the HUD
## for a colonist that just disappeared stays harmless.
func job_priority(colonist_id: String, job: String = JOB_MINING) -> int:
	if not _valid_id(colonist_id) or not is_known_job(job):
		return 0
	var row_v: Variant = priorities.get(colonist_id, null)
	if not (row_v is Dictionary):
		return 0
	return int((row_v as Dictionary).get(job, 0))


func is_enabled(colonist_id: String, job: String = JOB_MINING) -> bool:
	return job_priority(colonist_id, job) > 0


## Returns false for an unknown job, a malformed id or an out-of-range value. A
## legal no-op (writing the value it already had) returns true without marking
## the object dirty.
func set_priority(colonist_id: String, job: String, value: int) -> bool:
	if not _valid_id(colonist_id) or not is_known_job(job):
		last_error = "invalid colonist id or job"
		return false
	if value < 0 or value > MAX_PRIORITY:
		last_error = "priority %d is outside 0..%d" % [value, MAX_PRIORITY]
		return false
	var row: Dictionary = {}
	if priorities.has(colonist_id) and (priorities[colonist_id] is Dictionary):
		row = (priorities[colonist_id] as Dictionary).duplicate()
	var old: int = int(row.get(job, 0))
	if old == value:
		last_error = ""
		return true
	if value == 0:
		row.erase(job)
		if row.is_empty():
			priorities.erase(colonist_id)
		else:
			priorities[colonist_id] = row
	else:
		row[job] = value
		priorities[colonist_id] = row
	modified = true
	last_error = ""
	return true


func set_enabled(colonist_id: String, value: bool, job: String = JOB_MINING) -> bool:
	if value and job_priority(colonist_id, job) > 0:
		return true
	return set_priority(colonist_id, job, ENABLED_PRIORITY if value else 0)


func ids_with_job(job: String = JOB_MINING) -> Array:
	var result: Array = []
	if not is_known_job(job):
		return result
	for id in priorities.keys():
		if int(job_priority(str(id), job)) > 0:
			result.append(str(id))
	result.sort()
	return result


## Colonist ids that would work `job`, highest priority first, ties by id.
## Used by scheduling order tests; the scheduler itself ranks per colonist.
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


func has_any_enabled() -> bool:
	for id in priorities.keys():
		for job in (priorities[id] as Dictionary).keys():
			if int((priorities[id] as Dictionary)[job]) > 0:
				return true
	return false


## Deterministic payload: sorted colonist ids, sorted job ids, no zero rows.
func serialize() -> Dictionary:
	var rows: Dictionary = {}
	var ids: Array = priorities.keys()
	ids.sort()
	for id in ids:
		var source: Dictionary = priorities[id] as Dictionary
		var row: Dictionary = {}
		var jobs: Array = source.keys()
		jobs.sort()
		for job in jobs:
			var value: int = int(source[job])
			if value > 0:
				row[str(job)] = value
		if not row.is_empty():
			rows[str(id)] = row
	var job_list: Array = KNOWN_JOBS.duplicate()
	job_list.sort()
	return {
		"version": SCHEMA_VERSION,
		"jobs": job_list,
		"priorities": rows,
	}


func clear() -> void:
	priorities = {}
	legacy_indices = []
	modified = false
	last_error = ""


## Converts a version 1 `auto_mine` index list with the current scene's stable
## ids, in scene order. Stale indices (an old save with more colonists than the
## current scene) are skipped instead of being guessed onto somebody else.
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


## True while a version 1 payload still waits for conversion. Saving in this
## state would write an empty current-version object over the player's settings,
## so the save path refuses to run.
func migration_pending() -> bool:
	return not legacy_indices.is_empty()


## Absent/null/empty payload means "every job off for everybody", which is the
## documented default for an older save that never had work settings. A present
## payload is decoded into temporaries; nothing is adopted until every field
## passes validation.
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
	var version_type: int = typeof(version_v)
	if version_type != TYPE_INT and version_type != TYPE_FLOAT:
		last_error = "work_settings version is missing"
		return false
	if version_type == TYPE_FLOAT:
		var as_float: float = float(version_v)
		if not is_finite(as_float) or as_float != floor(as_float):
			last_error = "work_settings version is not an integer"
			return false
	var version: int = int(version_v)
	if version != SCHEMA_VERSION and version != PREVIOUS_VERSION \
			and version != PRIORITY_VERSION and version != LEGACY_VERSION:
		last_error = "unsupported work_settings version %d" % version
		return false
	if version == LEGACY_VERSION:
		return _deserialize_legacy(d)

	var jobs_v: Variant = d.get("jobs", null)
	if not (jobs_v is Array):
		last_error = "work_settings.jobs is not an array"
		return false
	var seen_jobs: Dictionary = {}
	for job_v in (jobs_v as Array):
		if not _valid_job(job_v):
			last_error = "work_settings.jobs has an unknown job"
			return false
		if seen_jobs.has(str(job_v)):
			last_error = "work_settings.jobs repeats '%s'" % str(job_v)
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
			if not _valid_job(job_v):
				last_error = "work_settings priority for '%s' has an unknown job" % id
				return false
			if not _valid_priority((row_v as Dictionary)[job_v]):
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
		else:
			last_error = "work_settings.auto_mine has a non-integer entry"
			return false
		if index < 0 or index >= MAX_COLONISTS:
			last_error = "work_settings.auto_mine has an invalid colonist index"
			return false
		if decoded.has(index):
			last_error = "work_settings.auto_mine repeats colonist index %d" % index
			return false
		decoded.append(index)
	priorities = {}
	legacy_indices = decoded
	modified = false
	return true
