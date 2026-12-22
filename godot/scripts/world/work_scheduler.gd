class_name WorkScheduler
extends RefCounted

## SDD-01 central work assignment bookkeeping (Issue #16).
##
## This object owns exactly two things:
##   1. the reservation table: stable work-target key -> stable colonist id;
##   2. the deterministic ordering of candidate work for one colonist:
##      work priority, then the path cost the controller measured, then the
##      stable target key (Issue #18).
##
## It deliberately does NOT know about terrain, ore, research trees, pathfinding
## or nodes. The controller builds bounded candidate dictionaries from the real
## work providers and validates reachability with the shared NavigationService;
## the scheduler only decides the order and who owns what. That keeps the two
## job sources comparable without inventing a generic task framework.
##
## Reservation keys are never array indices:
##   mining   -> "mine:<x>,<y>"        (the ore world tile)
##   research -> "research:<tech id>"  (the research node, not the bench)
## A key is owned by at most one colonist id at a time.

## Candidate list cap per dispatch pass. A dispatch pass is already gated by an
## interval and per-colonist path attempt budget. Providers bound the input;
## this caps the ranked list passed on for path measurement.
const MAX_CANDIDATES: int = 64
## How many ranked candidates one colonist may spend an A* query on before it
## gives up until the next pass. Keeps a blocked map from costing O(candidates)
## path searches every interval.
const MAX_PATH_ATTEMPTS: int = 6

## Always present in a report, so the HUD/tests never show "unknown" for the
## common "nothing to do" case.
const REASON_NO_TARGET: String = "no work available"
const REASON_ALL_CLAIMED: String = "every candidate is claimed"
const REASON_UNREACHABLE: String = "no reachable candidate"

## target key -> colonist id
var _claims: Dictionary = {}
var last_error: String = ""
## Diagnostics for the most recent dispatch pass (evidence + HUD).
var last_ranked: int = 0
var last_attempts: int = 0


func reset() -> void:
	_claims.clear()
	last_error = ""
	last_ranked = 0
	last_attempts = 0


## Reserve `key` for `colonist_id`. Returns true when this colonist owns it
## afterwards, false when somebody else already does. Re-claiming your own key
## is a legal no-op.
func claim(key: String, colonist_id: String) -> bool:
	if key == "" or colonist_id == "":
		last_error = "claim needs a target key and a colonist id"
		return false
	var owner: String = str(_claims.get(key, ""))
	if owner == colonist_id:
		last_error = ""
		return true
	if owner != "":
		last_error = "target '%s' is already reserved by '%s'" % [key, owner]
		return false
	_claims[key] = colonist_id
	last_error = ""
	return true


## Acquire the task and physical source together. Only newly acquired keys
## belong to this attempt, so rejecting a command cannot undo an earlier order.
func claim_trip(target: String, source: String, actor: String, acquired: Array[String]) -> bool:
	if not acquired.is_empty() or target.is_empty() or actor.is_empty():
		return false
	for key: String in [target, source]:
		if key.is_empty() or owner_of(key) == actor:
			continue
		if not claim(key, actor):
			rollback_trip(acquired, actor)
			return false
		acquired.append(key)
	return true


func rollback_trip(acquired: Array[String], actor: String) -> void:
	for key in acquired:
		release(key, actor)
	acquired.clear()


## Release a key. With an explicit colonist id only the owner may release it, so
## a stale colonist cannot steal or drop somebody else's reservation.
func release(key: String, colonist_id: String = "") -> bool:
	if key == "" or not _claims.has(key):
		return false
	if colonist_id != "" and str(_claims[key]) != colonist_id:
		return false
	_claims.erase(key)
	return true


func release_all_for(colonist_id: String) -> int:
	if colonist_id == "":
		return 0
	var dropped: Array = []
	for key in _claims.keys():
		if str(_claims[key]) == colonist_id:
			dropped.append(key)
	for key in dropped:
		_claims.erase(key)
	return dropped.size()


## Drops a reservation no matter who owns it. Only for targets that provably
## ceased to exist (depleted tile, demolished bench), never for a live target
## another colonist is working on.
func release_target(key: String) -> bool:
	if key == "" or not _claims.has(key):
		return false
	_claims.erase(key)
	return true


func owner_of(key: String) -> String:
	return str(_claims.get(key, ""))


func is_claimed_by_other(key: String, colonist_id: String) -> bool:
	var owner: String = str(_claims.get(key, ""))
	return owner != "" and owner != colonist_id


func claim_count() -> int:
	return _claims.size()


## Sorted copy for the HUD, tests and save diagnostics. Hash order must never
## leak into an assertion.
func claims_snapshot() -> Dictionary:
	var keys: Array = _claims.keys()
	keys.sort()
	var out: Dictionary = {}
	for key in keys:
		out[str(key)] = str(_claims[key])
	return out


func keys_for(colonist_id: String) -> Array:
	var out: Array = []
	for key in _claims.keys():
		if str(_claims[key]) == colonist_id:
			out.append(str(key))
	out.sort()
	return out


## Rank candidates for one colonist, in *evaluation* order.
##
## `candidates` entries are dictionaries with at least:
##   {"key": String, "job": String, "tile": Vector2i, ...}
## `priorities` is {"mining": 0..4, "research": 0..4}.
##
## Ordering, applied in this sequence:
##   1. a job at priority 0 is dropped entirely (the player switched it off);
##   2. lower priority number first (1 is the most urgent, 4 the least);
##   3. equal priority: optional provider probe order, then stable target key.
##
## Since Issue #18 this order is the order the controller *measures* candidates
## in; the winner among equally ranked candidates is decided by
## `sort_by_path_cost()` on the measured costs, with the key as the final
## tie-break. Priority stays absolute either way.
func rank_candidates(candidates: Array, priorities: Dictionary) -> Array:
	var ranked: Array = []
	for item in candidates:
		if not (item is Dictionary):
			continue
		var candidate: Dictionary = item as Dictionary
		var key: String = str(candidate.get("key", ""))
		var job: String = str(candidate.get("job", ""))
		if key == "" or not WorkSettings.is_known_job(job):
			continue
		var priority: int = int(priorities.get(job, 0))
		if priority <= 0:
			continue
		var entry: Dictionary = candidate.duplicate()
		entry["priority"] = priority
		ranked.append(entry)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["priority"]) != int(b["priority"]):
			return int(a["priority"]) < int(b["priority"])
		var first: String = a.get("probe_key", a.key)
		var second: String = b.get("probe_key", b.key)
		return first < second if first != second else str(a.key) < str(b.key))
	# Drop the worst-ranked candidates, not arbitrary stable ids. Taking the
	# lexical prefix first can discard a priority-1 workshop or the next site
	# chosen by a provider's rotation before either can receive a path probe.
	if ranked.size() > MAX_CANDIDATES:
		ranked.resize(MAX_CANDIDATES)
	last_ranked = ranked.size()
	return ranked


## Order candidates whose real path cost the controller already measured.
##
## `samples` entries must carry at least:
##   {"key": String, "priority": int, "cost": float, ...}
## Ordering:
##   1. lower priority number first — a cheaper job the player ranked lower can
##      never outrank the job they ranked higher;
##   2. lower measured path cost first (mining and research arrive in the same
##      metric, so the two sources are compared directly);
##   3. lower stable target key first, so two candidates that cost the same
##      resolve exactly as they did before path cost was considered.
##
## The scheduler still never runs a path search: it only orders numbers the
## controller measured, which keeps the "no terrain knowledge here" split.
func sort_by_path_cost(samples: Array) -> Array:
	var ranked: Array = []
	for item in samples:
		if item is Dictionary:
			ranked.append((item as Dictionary).duplicate())
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: int = int(a.get("priority", 0))
		var pb: int = int(b.get("priority", 0))
		if pa != pb:
			return pa < pb
		var ca: float = float(a.get("cost", 0.0))
		var cb: float = float(b.get("cost", 0.0))
		if absf(ca - cb) > 0.0001:
			return ca < cb
		return str(a.get("key", "")) < str(b.get("key", "")))
	return ranked


## True when `job` is one of the two implemented providers.
static func is_supported_job(job: String) -> bool:
	return WorkSettings.is_known_job(job)

