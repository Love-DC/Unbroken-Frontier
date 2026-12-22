class_name WorkSettings
extends RefCounted

## SDD-01 persistent work settings (Issue #16, extended by Issue #52).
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
##
## Issue #52 / schema v5: a work policy is no longer stored per colonist. It is
## stored once per **work identity** (`profiles`, keyed by a stable profile id)
## and colonists point at one with `assignments` (stable colonist id -> profile
## id). Several colonists may share one identity, which is the whole point: the
## player edits one policy and every member follows. The scheduler still asks
## `job_priority(colonist_id, job)` and never learns that an indirection exists.
##
## The display name is data, not a key: renaming a profile changes nothing about
## who belongs to it, and duplicating one produces a new id with its own copy of
## the policy.

const SCHEMA_VERSION: int = 5
## Version 4 stored one priority table per colonist. Same shape as version 3, so
## it decodes with the same rules; v5 migrates it into one identity per colonist.
const PRIORITY_SCHEMA_VERSION: int = 4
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
## MVP-05-B: fetching a workshop's input from storage and working the recipe.
## Like every job added before it this changes no payload shape: a v5 save that
## predates it has no priority for it, and a missing priority reads as 0, so an
## old colony never starts producing by itself after the upgrade.
const JOB_PRODUCTION: String = "production"
const JOB_FORAGING: String = "foraging"
const KNOWN_JOBS: Array = [JOB_MINING, JOB_RESEARCH, JOB_CHOPPING, JOB_HAULING,
	JOB_CONSTRUCTION, JOB_PRODUCTION, JOB_FORAGING]

## Standing orders belong to the save slot, independent of shared identities.
## Missing on pre-foraging saves. Never persist paths, reservations or workers.
var berry_marks: Dictionary = {}
var farm_marks: Dictionary = {}
## One sparse farm policy map. Each mask belongs to an existing marked tile.
const FARM_PAUSE_SOW := 1
const FARM_PAUSE_HARVEST := 2
var paused_farm_tiles: Dictionary = {}
## Optional resident-specific preference. Missing IDs keep ordinary food selection.
var cooked_meal_preferences: Dictionary = {}
## Marked coordinates are the sole runtime source. Ordinary cells use true;
## explicitly wood-only cells use the private intake-mode string.
var stockpile_tiles: Dictionary = {}
const STOCKPILE_WOOD_ONLY := "wood_only"
var timber_marks: Dictionary = {}
var _stockpile_tile_order: Array = []


func farm_pause_active(tile: Vector2i, flag: int) -> bool:
	return (int(paused_farm_tiles.get(tile, 0)) & flag) != 0


func set_farm_pause(tile: Vector2i, flag: int, paused: bool) -> void:
	if not farm_marks.has(tile) or flag not in [FARM_PAUSE_SOW, FARM_PAUSE_HARVEST]:
		return
	var old := int(paused_farm_tiles.get(tile, 0))
	var next := (old | flag) if paused else (old & ~flag)
	if next == 0:
		paused_farm_tiles.erase(tile)
	else:
		paused_farm_tiles[tile] = next
	modified = true


## Rebuild only at the designation/load boundary. Dispatch gets the same
## immutable tile order without copying every historical cell each pass.
func refresh_stockpile_tile_order() -> void:
	_stockpile_tile_order = stockpile_tiles.keys()
	_stockpile_tile_order.sort()
	_stockpile_tile_order.make_read_only()


func stockpile_tile_order() -> Array:
	return _stockpile_tile_order


func stockpile_requires_wood(tile: Vector2i) -> bool:
	var mode: Variant = stockpile_tiles.get(tile, false)
	return mode is String and mode == STOCKPILE_WOOD_ONLY


func set_stockpile_wood_only(tile: Vector2i, enabled: bool) -> bool:
	if not stockpile_tiles.has(tile) or stockpile_requires_wood(tile) == enabled:
		return false
	stockpile_tiles[tile] = STOCKPILE_WOOD_ONLY if enabled else true
	modified = true
	return true

var emergency_foraging: bool = true
var sowing_paused: bool = false

const MAX_COLONISTS: int = 64
const MAX_PROFILES: int = 64
const MAX_ID_LENGTH: int = 64

## 0 = off, 1 = highest ... 4 = lowest.
const MIN_PRIORITY: int = 1
const MAX_PRIORITY: int = 4
## What enabling a job writes when the caller does not pick a level.
const ENABLED_PRIORITY: int = MIN_PRIORITY

## Prefix of generated profile ids. Ids are opaque: nothing derives from a name,
## so a rename can never move a colonist. A loaded id that does not follow this
## shape is still legal (it just came from another writer); only the generator is
## constrained.
const PROFILE_ID_PREFIX: String = "work_profile_"

## profile id -> {"name": String, "priorities": {job id: 1..4}}.
var profiles: Dictionary = {}
## stable colonist id -> profile id.
var assignments: Dictionary = {}

## Only populated by the version 1/2/3/4 decoders until the controller calls
## finalize_migration() with the scene's stable ids. `pending_personal` holds
## what each colonist used to have; an empty dictionary means "this save had no
## settings at all", which still has to produce one identity per colonist.
var legacy_indices: Array = []
var pending_personal: Variant = {}
var next_profile_serial: int = 1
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


## A display name is player-facing text: non-empty, bounded and single-line. It
## is never used as a key, so no other constraint applies.
static func _valid_name(v: Variant) -> bool:
	if typeof(v) != TYPE_STRING:
		return false
	var s: String = str(v)
	if s.length() == 0 or s.length() > MAX_ID_LENGTH:
		return false
	if s.contains("\n") or s.contains("\r"):
		return false
	return s.strip_edges() != ""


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
##
## This is the scheduler's only entry point, and it resolves the colonist's
## shared identity first: two colonists pointing at the same profile therefore
## answer identically without the scheduler knowing.
func job_priority(colonist_id: String, job: String = JOB_MINING) -> int:
	if not _valid_id(colonist_id) or not is_known_job(job):
		return 0
	var profile_id: String = str(assignments.get(colonist_id, ""))
	if profile_id == "":
		return 0
	return profile_priority(profile_id, job)


func is_enabled(colonist_id: String, job: String = JOB_MINING) -> bool:
	return job_priority(colonist_id, job) > 0


## Same rule as job_priority() but keyed by identity, for the identity editor.
func profile_priority(profile_id: String, job: String) -> int:
	if not _valid_id(profile_id) or not is_known_job(job):
		return 0
	if not profiles.has(profile_id):
		return 0
	var entry: Dictionary = profiles[profile_id] as Dictionary
	var row_v: Variant = entry.get("priorities", {})
	if not (row_v is Dictionary):
		return 0
	return int((row_v as Dictionary).get(job, 0))


func profile_name(profile_id: String) -> String:
	if not profiles.has(profile_id):
		return ""
	return str((profiles[profile_id] as Dictionary).get("name", ""))


func profile_of(colonist_id: String) -> String:
	return str(assignments.get(colonist_id, ""))


func profile_ids() -> Array:
	var ids: Array = profiles.keys()
	ids.sort()
	return ids


func member_ids(profile_id: String) -> Array:
	var out: Array = []
	for id in assignments.keys():
		if str(assignments[id]) == profile_id:
			out.append(str(id))
	out.sort()
	return out


func member_count(profile_id: String) -> int:
	var n: int = 0
	for id in assignments.keys():
		if str(assignments[id]) == profile_id:
			n += 1
	return n


## Only enabled jobs, sorted: the shape a caller needs to show "what this
## identity actually does". Missing jobs are 0 by definition.
func profile_policy(profile_id: String) -> Dictionary:
	var out: Dictionary = {}
	if not profiles.has(profile_id):
		return out
	var row: Dictionary = (profiles[profile_id] as Dictionary).get("priorities", {}) as Dictionary
	var jobs: Array = row.keys()
	jobs.sort()
	for job in jobs:
		var value: int = int(row[job])
		if value > 0:
			out[str(job)] = value
	return out


## (colonist, job) pairs that are actually enabled. Used by the save verifier to
## compare a written payload against what was read back without touching the
## internal layout.
func enabled_pair_count() -> int:
	var n: int = 0
	for id in assignments.keys():
		var profile_id: String = str(assignments[id])
		if not profiles.has(profile_id):
			continue
		var row: Dictionary = (profiles[profile_id] as Dictionary).get("priorities", {}) as Dictionary
		for job in row.keys():
			if int(row[job]) > 0:
				n += 1
	return n


## Returns false for an unknown job, a malformed id or an out-of-range value. A
## legal no-op (writing the value it already had) returns true without marking
## the object dirty.
##
## Keyed by colonist for backwards compatibility: every existing caller (the
## priority hotkeys, the HUD, the test drivers) means "change this colonist's
## policy", and in v5 that policy lives in the identity the colonist belongs to.
## Sharing is therefore automatic and deliberate.
func set_priority(colonist_id: String, job: String, value: int) -> bool:
	if not _valid_id(colonist_id) or not is_known_job(job):
		last_error = "invalid colonist id or job"
		return false
	if value < 0 or value > MAX_PRIORITY:
		last_error = "priority %d is outside 0..%d" % [value, MAX_PRIORITY]
		return false
	var profile_id: String = profile_of(colonist_id)
	if profile_id == "" or not profiles.has(profile_id):
		last_error = "colonist '%s' has no work identity" % colonist_id
		return false
	return set_profile_priority(profile_id, job, value)


func set_profile_priority(profile_id: String, job: String, value: int) -> bool:
	last_error = ""
	if not _valid_id(profile_id) or not is_known_job(job):
		last_error = "invalid profile id or job"
		return false
	if value < 0 or value > MAX_PRIORITY:
		last_error = "priority %d is outside 0..%d" % [value, MAX_PRIORITY]
		return false
	if not profiles.has(profile_id):
		last_error = "unknown work identity '%s'" % profile_id
		return false
	var entry: Dictionary = (profiles[profile_id] as Dictionary).duplicate(true)
	var row: Dictionary = (entry.get("priorities", {}) as Dictionary).duplicate()
	var old: int = int(row.get(job, 0))
	if old == value:
		last_error = ""
		return true
	if value == 0:
		row.erase(job)
	else:
		row[job] = value
	entry["priorities"] = row
	profiles[profile_id] = entry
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
	for id in assignments.keys():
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
	return enabled_pair_count() > 0


# ------------------------------------------------------------- identity admin

## Creates an identity with the given policy. Returns the new id, or "" when the
## request is invalid (bad name, too many identities).
func create_profile(display_name: String, policy: Dictionary = {}) -> String:
	last_error = ""
	if not _valid_name(display_name):
		last_error = "work identity name is invalid"
		return ""
	if profiles.size() >= MAX_PROFILES:
		last_error = "too many work identities"
		return ""
	var decoded: Dictionary = _decode_policy(policy)
	if last_error != "":
		return ""
	var new_id: String = _allocate_profile_id()
	profiles[new_id] = {"name": str(display_name), "priorities": decoded}
	modified = true
	last_error = ""
	return new_id


## A copy with a new id and its own policy: editing one never touches the other.
func duplicate_profile(profile_id: String, display_name: String = "") -> String:
	last_error = ""
	if not profiles.has(profile_id):
		last_error = "unknown work identity '%s'" % profile_id
		return ""
	var name: String = display_name if display_name != "" else profile_name(profile_id)
	var copy: String = create_profile(name, profile_policy(profile_id))
	if copy == "":
		return ""
	# Give the copy a distinguishable default name instead of two identical rows
	# in the list; the player can rename it immediately.
	if display_name == "":
		rename_profile(copy, "%s 2" % name)
	return copy


## Renaming touches the name only: the id, the policy and every member stay put.
func rename_profile(profile_id: String, display_name: String) -> bool:
	last_error = ""
	if not profiles.has(profile_id):
		last_error = "unknown work identity '%s'" % profile_id
		return false
	if not _valid_name(display_name):
		last_error = "work identity name is invalid"
		return false
	if profile_name(profile_id) == str(display_name):
		last_error = ""
		return true
	var entry: Dictionary = (profiles[profile_id] as Dictionary).duplicate(true)
	entry["name"] = str(display_name)
	profiles[profile_id] = entry
	modified = true
	last_error = ""
	return true


## An identity with members is refused: the player must move them first, so no
## colonist is ever left without a policy.
func delete_profile(profile_id: String) -> bool:
	last_error = ""
	if not profiles.has(profile_id):
		last_error = "unknown work identity '%s'" % profile_id
		return false
	var members: int = member_count(profile_id)
	if members > 0:
		last_error = "work identity '%s' still has %d member(s)" % [profile_name(profile_id), members]
		return false
	if profiles.size() <= 1:
		last_error = "the last work identity cannot be deleted"
		return false
	profiles.erase(profile_id)
	modified = true
	last_error = ""
	return true


func assign(colonist_id: String, profile_id: String) -> bool:
	last_error = ""
	if not _valid_id(colonist_id):
		last_error = "invalid colonist id"
		return false
	if not profiles.has(profile_id):
		last_error = "unknown work identity '%s'" % profile_id
		return false
	if str(assignments.get(colonist_id, "")) == profile_id:
		last_error = ""
		return true
	assignments[colonist_id] = profile_id
	modified = true
	last_error = ""
	return true


## Bulk assignment for the roster's multi-select. Returns how many colonists
## actually moved; a single invalid id fails the whole call so the player never
## ends up with a half-applied order.
func assign_many(ids: Array, profile_id: String) -> int:
	last_error = ""
	if not profiles.has(profile_id):
		last_error = "unknown work identity '%s'" % profile_id
		return -1
	for id_v in ids:
		if not _valid_id(id_v):
			last_error = "invalid colonist id in assignment"
			return -1
	var moved: int = 0
	for id_v in ids:
		var id: String = str(id_v)
		if str(assignments.get(id, "")) == profile_id:
			continue
		assignments[id] = profile_id
		moved += 1
	if moved > 0:
		modified = true
	last_error = ""
	return moved


## Colonists the scene has but the payload does not: a v5 save that cannot
## describe everybody is corruption, not a default.
func missing_assignments(ids: Array) -> Array:
	var missing: Array = []
	for id_v in ids:
		var id: String = str(id_v)
		if not assignments.has(id):
			missing.append(id)
			continue
		if not profiles.has(str(assignments[id])):
			missing.append(id)
	missing.sort()
	return missing


## Scene-side invariant check used by the loader: every current colonist owns
## exactly one assignment and that identity exists.
func validate_against(ids: Array) -> bool:
	var missing: Array = missing_assignments(ids)
	if not missing.is_empty():
		last_error = "work settings have no identity for %s" % ", ".join(missing)
		return false
	last_error = ""
	return true


# ---------------------------------------------------------------- migration

## Converts a version 1 `auto_mine` index list with the current scene's stable
## ids, in scene order. Stale indices (an old save with more colonists than the
## current scene) are skipped instead of being guessed onto somebody else.
func migrate_legacy_indices(ids: Array) -> bool:
	last_error = ""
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
	legacy_indices = []
	pending_personal = converted
	modified = true
	last_error = ""
	return true


## True while decoded per-colonist data still waits for the scene's stable ids.
## Saving in this state would write an empty object over the player's settings,
## so the save path refuses to run.
func migration_pending() -> bool:
	return not legacy_indices.is_empty() or pending_personal != null


## Turns decoded v2/v3/v4 data (or an absent payload) into identities, one per
## current colonist, preserving exactly what that colonist had. Old colonists are
## never merged into a shared identity and never replaced by a preset: the
## player, not the migration, decides who shares a policy.
func finalize_migration(ids: Array) -> bool:
	last_error = ""
	if not migration_pending():
		return true
	if not legacy_indices.is_empty():
		if not migrate_legacy_indices(ids):
			return false
	var personal: Dictionary = pending_personal if pending_personal is Dictionary else {}
	profiles = {}
	assignments = {}
	next_profile_serial = 1
	for id_v in ids:
		var id: String = str(id_v)
		if not _valid_id(id):
			last_error = "cannot create a work identity for invalid colonist id '%s'" % id
			return false
		var policy: Dictionary = _decode_policy(personal.get(id, {}))
		if last_error != "":
			return false
		var new_id: String = _allocate_profile_id()
		profiles[new_id] = {"name": id, "priorities": policy}
		assignments[id] = new_id
	# A colonist the old payload recorded but this scene no longer has must not
	# lose its settings to the migration. It becomes an identity nobody staffs:
	# visible in the roster and deletable there, instead of disappearing silently.
	var leftovers: Array = []
	var known: Array = []
	for id_v in ids:
		known.append(str(id_v))
	for id_v in personal.keys():
		if not known.has(str(id_v)):
			leftovers.append(str(id_v))
	leftovers.sort()
	for id in leftovers:
		if profiles.size() >= MAX_PROFILES:
			last_error = "cannot migrate every recorded colonist into a work identity"
			profiles = {}
			assignments = {}
			return false
		var kept: Dictionary = _decode_policy(personal.get(id, {}))
		if last_error != "":
			return false
		profiles[_allocate_profile_id()] = {"name": id, "priorities": kept}
	pending_personal = null
	legacy_indices = []
	modified = true
	last_error = ""
	return true


## New-world seeding: one identity shared by every initial colonist, policy from
## the scene's documented defaults. Returns "" when the request is unusable.
func seed_shared_profile(display_name: String, ids: Array, policy: Dictionary) -> String:
	last_error = ""
	if not _valid_name(display_name):
		last_error = "work identity name is invalid"
		return ""
	var decoded: Dictionary = _decode_policy(policy)
	if last_error != "":
		return ""
	profiles = {}
	assignments = {}
	next_profile_serial = 1
	pending_personal = null
	legacy_indices = []
	var profile_id: String = _allocate_profile_id()
	profiles[profile_id] = {"name": str(display_name), "priorities": decoded}
	for id_v in ids:
		var id: String = str(id_v)
		if not _valid_id(id):
			last_error = "cannot assign invalid colonist id '%s'" % id
			return ""
		assignments[id] = profile_id
	modified = true
	last_error = ""
	return profile_id


func _allocate_profile_id() -> String:
	while true:
		var candidate: String = "%s%d" % [PROFILE_ID_PREFIX, next_profile_serial]
		next_profile_serial += 1
		if not profiles.has(candidate):
			return candidate
	return ""


## Keeps only enabled, known jobs with a legal 0..4 level. Returns {} and sets
## last_error when a value is not usable, so callers can tell "invalid" from
## "everything is off".
func _decode_policy(policy: Variant) -> Dictionary:
	var out: Dictionary = {}
	if policy == null:
		return out
	if not (policy is Dictionary):
		last_error = "work identity policy is not an object"
		return {}
	for job_v in (policy as Dictionary).keys():
		if not _valid_job(job_v):
			last_error = "work identity policy has an unknown job"
			return {}
		if not _valid_priority((policy as Dictionary)[job_v]):
			last_error = "work identity policy for '%s' is invalid" % str(job_v)
			return {}
		var value: int = int((policy as Dictionary)[job_v])
		if value > 0:
			out[str(job_v)] = value
	return out


# ------------------------------------------------------------ serialization

## Deterministic payload: sorted identity ids, sorted colonist ids, sorted job
## ids and no zero rows, so two saves of the same state are byte-identical.
func _berry_rows(marks: Dictionary) -> Array:
	var tiles := marks.keys()
	tiles.sort()
	var rows: Array = []
	for tile in tiles:
		rows.append([tile.x, tile.y])
	return rows


func _decode_berry_orders(value: Variant) -> Dictionary:
	if not value is Dictionary or not value.get("emergency") is bool or not value.get("marks") is Array:
		last_error = "work_settings.berries requires emergency and marks"
		return {}
	var marks: Dictionary = {}
	for row in value.marks:
		if not row is Array or row.size() != 2:
			last_error = "invalid berry mark"
			return {}
		for axis in row:
			if typeof(axis) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(axis)) \
					or float(axis) != floorf(float(axis)) or axis < -2147483648 or axis > 2147483647:
				last_error = "invalid berry coordinate"
				return {}
		var tile := Vector2i(int(row[0]), int(row[1]))
		if marks.has(tile):
			last_error = "duplicate berry mark"
			return {}
		marks[tile] = true
	return marks


func _farm_pause_rows() -> Array:
	var tiles := paused_farm_tiles.keys()
	tiles.sort()
	var rows: Array = []
	for tile in tiles:
		var flags := int(paused_farm_tiles[tile])
		# Keep a sow-only row identical to the two-coordinate designation.
		rows.append([tile.x, tile.y] if flags == FARM_PAUSE_SOW else [tile.x, tile.y, flags])
	return rows


func _decode_farm_pause_rows(value: Variant, farms: Dictionary) -> Dictionary:
	if not value is Array:
		last_error = "invalid paused farm rows"
		return {}
	var coordinates: Array = []
	var masks: Array[int] = []
	for row in value:
		if not row is Array or row.size() not in [2, 3]:
			last_error = "invalid paused farm row"
			return {}
		var flag: Variant = row[2] if row.size() == 3 else FARM_PAUSE_SOW
		# JSON reads every saved number back as float; validate a finite integer
		# at the decode boundary before comparing the legal pause masks.
		var flag_value: int = 0
		var flag_ok: bool = typeof(flag) == TYPE_INT
		if typeof(flag) == TYPE_FLOAT:
			var flag_float: float = float(flag)
			flag_ok = is_finite(flag_float) and flag_float == floorf(flag_float) \
				and flag_float >= -2147483648.0 and flag_float <= 2147483647.0
			if flag_ok:
				flag_value = int(flag_float)
		elif flag_ok:
			flag_value = int(flag)
		if not flag_ok or flag_value not in [FARM_PAUSE_SOW, FARM_PAUSE_HARVEST, FARM_PAUSE_SOW | FARM_PAUSE_HARVEST]:
			last_error = "invalid paused farm flags"
			return {}
		coordinates.append([row[0], row[1]])
		masks.append(flag_value)
	var decoded := _decode_berry_orders({"marks": coordinates, "emergency": true})
	if last_error != "":
		return {}
	for i in coordinates.size():
		var tile := Vector2i(int(coordinates[i][0]), int(coordinates[i][1]))
		if not farms.has(tile):
			last_error = "paused farm square has no growing designation"
			return {}
		decoded[tile] = masks[i]
	return decoded


func serialize() -> Dictionary:
	var rows: Dictionary = {}
	for profile_id in profile_ids():
		var entry: Dictionary = profiles[profile_id] as Dictionary
		var policy: Dictionary = {}
		var source: Dictionary = entry.get("priorities", {}) as Dictionary
		var jobs: Array = source.keys()
		jobs.sort()
		for job in jobs:
			var value: int = int(source[job])
			if value > 0:
				policy[str(job)] = value
		rows[str(profile_id)] = {"name": str(entry.get("name", "")), "priorities": policy}
	var links: Dictionary = {}
	var ids: Array = assignments.keys()
	ids.sort()
	for id in ids:
		links[str(id)] = str(assignments[id])
	var job_list: Array = KNOWN_JOBS.duplicate()
	job_list.sort()
	var berry_orders := {"marks": _berry_rows(berry_marks), "emergency": emergency_foraging, "farms": _berry_rows(farm_marks)}
	if sowing_paused:
		berry_orders["sowing_paused"] = true
	if not paused_farm_tiles.is_empty():
		berry_orders["paused_farms"] = _farm_pause_rows()
	var result := {
		"version": SCHEMA_VERSION,
		"jobs": job_list,
		"berries": berry_orders,
		"profiles": rows,
		"assignments": links,
	}
	if not cooked_meal_preferences.is_empty():
		var meal_ids := cooked_meal_preferences.keys()
		meal_ids.sort()
		result["prefer_cooked_meals"] = meal_ids
	if not stockpile_tiles.is_empty():
		result["stockpile_tiles"] = _berry_rows(stockpile_tiles)
		var restricted: Dictionary = {}
		for tile: Vector2i in stockpile_tiles:
			if stockpile_requires_wood(tile):
				restricted[tile] = true
		if not restricted.is_empty():
			result["wood_only_stockpile_tiles"] = _berry_rows(restricted)
	if not timber_marks.is_empty():
		result["timber_marks"] = _berry_rows(timber_marks)
	return result


## Back to the "nothing recorded yet" state: the scene must seed identities
## before anything can be saved, which is what an absent payload means.
func clear() -> void:
	berry_marks = {}
	farm_marks = {}
	paused_farm_tiles = {}
	cooked_meal_preferences = {}
	stockpile_tiles = {}
	timber_marks = {}
	refresh_stockpile_tile_order()
	emergency_foraging = true
	sowing_paused = false
	profiles = {}
	assignments = {}
	legacy_indices = []
	pending_personal = {}
	next_profile_serial = 1
	modified = false
	last_error = ""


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
	if version != SCHEMA_VERSION and version != PRIORITY_SCHEMA_VERSION \
			and version != PREVIOUS_VERSION and version != PRIORITY_VERSION \
			and version != LEGACY_VERSION:
		last_error = "unsupported work_settings version %d" % version
		return false
	var preference_rows: Variant = d.get("prefer_cooked_meals", [])
	if not preference_rows is Array or (preference_rows as Array).size() > MAX_COLONISTS:
		last_error = "work_settings.prefer_cooked_meals must be an array of resident IDs"
		return false
	var meal_preferences: Dictionary = {}
	for entry in preference_rows:
		if not entry is String or entry.is_empty() or entry.length() > MAX_ID_LENGTH or meal_preferences.has(entry):
			last_error = "invalid or duplicate resident meal preference"
			return false
		meal_preferences[entry] = true
	var orders: Variant = d.get("berries", {"marks": [], "emergency": true})
	var marks := _decode_berry_orders(orders)
	if last_error != "":
		return false
	var farms := _decode_berry_orders({"marks": orders.get("farms", []), "emergency": true})
	if last_error != "":
		return false
	var paused_farms := _decode_farm_pause_rows(orders.get("paused_farms", []), farms)
	if last_error != "":
		last_error = "invalid work_settings.berries.paused_farms: " + last_error
		return false
	var stockpile := _decode_berry_orders({"marks": d.get("stockpile_tiles", []), "emergency": true})
	if last_error != "":
		last_error = "invalid work_settings.stockpile_tiles: " + last_error
		return false
	var restricted := _decode_berry_orders({"marks": d.get("wood_only_stockpile_tiles", []), "emergency": true})
	if last_error != "":
		last_error = "invalid work_settings.wood_only_stockpile_tiles: " + last_error
		return false
	for tile: Vector2i in restricted:
		if not stockpile.has(tile):
			last_error = "wood-only stockpile setting needs a marked cell"
			return false
		stockpile[tile] = STOCKPILE_WOOD_ONLY
	var timber := _decode_berry_orders({"marks": d.get("timber_marks", []), "emergency": true})
	if last_error != "":
		last_error = "invalid work_settings.timber_marks: " + last_error
		return false
	var paused: Variant = orders.get("sowing_paused", false)
	if typeof(paused) != TYPE_BOOL:
		last_error = "work_settings.berries.sowing_paused must be a boolean"
		return false
	var ok: bool
	if version == LEGACY_VERSION:
		ok = _deserialize_legacy(d)
	elif version == SCHEMA_VERSION:
		ok = _deserialize_identities(d)
	else:
		ok = _deserialize_per_colonist(d, version)
	if ok:
		berry_marks = marks
		farm_marks = farms
		paused_farm_tiles = paused_farms
		cooked_meal_preferences = meal_preferences
		stockpile_tiles = stockpile
		timber_marks = timber
		refresh_stockpile_tile_order()
		emergency_foraging = orders.emergency
		sowing_paused = bool(paused)
	return ok


## v5. Strict on purpose: a payload that cannot describe every current colonist
## must fail the load instead of being repaired into something the player never
## chose.
func _deserialize_identities(d: Dictionary) -> bool:
	if not _validate_job_list(d):
		return false
	var raw_profiles: Variant = d.get("profiles", null)
	if not (raw_profiles is Dictionary):
		last_error = "work_settings.profiles is not an object"
		return false
	if (raw_profiles as Dictionary).size() > MAX_PROFILES:
		last_error = "work_settings.profiles has too many identities"
		return false
	# Both required keys must be present. Deriving "no assignments" from a missing
	# key would let a truncated v5 payload through and then have the controller
	# mint all-off identities for a save the player never wrote that way.
	var raw_links: Variant = d.get("assignments", null)
	if not (raw_links is Dictionary):
		last_error = "work_settings.assignments is not an object"
		return false
	if (raw_links as Dictionary).size() > MAX_COLONISTS:
		last_error = "work_settings.assignments has too many colonists"
		return false
	# Only when the key is really there and really empty: a settings object that
	# was serialized before it was ever seeded describes nobody, which is what an
	# absent payload says too. A payload that merely *omits* the key is corrupt.
	if (raw_profiles as Dictionary).is_empty() and (raw_links as Dictionary).is_empty():
		clear()
		return true
	var decoded_profiles: Dictionary = {}
	for profile_v in (raw_profiles as Dictionary).keys():
		if not _valid_id(profile_v):
			last_error = "work_settings.profiles has an invalid identity id"
			return false
		var profile_id: String = str(profile_v)
		var entry_v: Variant = (raw_profiles as Dictionary)[profile_v]
		if not (entry_v is Dictionary):
			last_error = "work_settings identity '%s' is not an object" % profile_id
			return false
		var entry: Dictionary = entry_v as Dictionary
		for key in entry.keys():
			if str(key) != "name" and str(key) != "priorities":
				last_error = "work_settings identity '%s' has an unknown field" % profile_id
				return false
		if not _valid_name(entry.get("name", null)):
			last_error = "work_settings identity '%s' has an invalid name" % profile_id
			return false
		var policy_v: Variant = entry.get("priorities", null)
		if not (policy_v is Dictionary):
			last_error = "work_settings identity '%s' priorities is not an object" % profile_id
			return false
		var policy: Dictionary = _decode_policy_strict(policy_v, profile_id)
		if last_error != "":
			return false
		decoded_profiles[profile_id] = {"name": str(entry["name"]), "priorities": policy}

	var decoded_links: Dictionary = {}
	for id_v in (raw_links as Dictionary).keys():
		if not _valid_id(id_v):
			last_error = "work_settings.assignments has an invalid colonist id"
			return false
		var id: String = str(id_v)
		var target_v: Variant = (raw_links as Dictionary)[id_v]
		if not _valid_id(target_v):
			last_error = "work_settings assignment for '%s' is not a profile id" % id
			return false
		var target: String = str(target_v)
		if not decoded_profiles.has(target):
			last_error = "work_settings assignment for '%s' points at a missing identity" % id
			return false
		decoded_links[id] = target

	profiles = decoded_profiles
	assignments = decoded_links
	pending_personal = null
	legacy_indices = []
	next_profile_serial = _next_serial_after(decoded_profiles)
	modified = false
	return true


## Same validation as _decode_policy(), but reports through last_error so the
## loader can say which identity was wrong.
func _decode_policy_strict(policy: Variant, profile_id: String) -> Dictionary:
	var out: Dictionary = {}
	if not (policy is Dictionary):
		return out
	for job_v in (policy as Dictionary).keys():
		if not _valid_job(job_v):
			last_error = "work_settings identity '%s' has an unknown job" % profile_id
			return {}
		if not _valid_priority((policy as Dictionary)[job_v]):
			last_error = "work_settings identity '%s/%s' has an invalid priority" % [profile_id, str(job_v)]
			return {}
		var value: int = int((policy as Dictionary)[job_v])
		if value > 0:
			out[str(job_v)] = value
	return out


func _next_serial_after(existing: Dictionary) -> int:
	var highest: int = 0
	for profile_id in existing.keys():
		var text: String = str(profile_id)
		if not text.begins_with(PROFILE_ID_PREFIX):
			continue
		var suffix: String = text.substr(PROFILE_ID_PREFIX.length())
		if suffix.is_valid_int():
			highest = maxi(highest, int(suffix))
	return highest + 1


func _validate_job_list(d: Dictionary) -> bool:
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
	return true


## v2/v3/v4: one priority table per colonist. Decoded into pending_personal and
## turned into one identity per colonist by finalize_migration().
func _deserialize_per_colonist(d: Dictionary, version: int) -> bool:
	if not _validate_job_list(d):
		return false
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
		decoded[id] = decoded_row
	profiles = {}
	assignments = {}
	legacy_indices = []
	pending_personal = decoded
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
	profiles = {}
	assignments = {}
	legacy_indices = decoded
	pending_personal = null
	modified = false
	return true
