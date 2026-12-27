extends RefCounted

## One planner per world. The caller supplies live navigation access, so a
## slot change never leaves a cached navigation service pointing at old terrain.
const NavigationServiceScript := preload("res://scripts/world/navigation_service.gd")
const WorkMeasurement := preload("res://scripts/world/work_measurement.gd")
const BUDGET_EXHAUSTED_REASON := WorkMeasurement.BUDGET_EXHAUSTED_REASON
const WORK_PATH_BUDGET := 1024
const WORK_APPROACH_PROBES := 4
const APPROACH_ORDER: Array[Vector2i] = [
	Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
	Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1),
]

var path_calls := 0
var _find: Callable
var _estimate: Callable


func _init(search: Callable, estimate: Callable) -> void:
	_find = search
	_estimate = estimate


## Path to a cell adjacent to `target` (mining: never stand on the ore tile).
## The eight neighbours are ordered by the navigation service's octile estimate,
## then by (y, x); only the first `probes` are actually path-searched, which is
## the bounded part of "use real path cost, not straight-line distance".
##
## `ctx` is the dispatch cost budget ({"pass": {calls, limit}, "left", "calls"}).
## It is empty for player commands, where one explicit order may probe freely;
## for automatic dispatch every probe is charged, so a mining candidate that
## needs four interaction cells costs four calls, not one.
##
## Issue #18: a successful probe no longer ends the search. Every reachable
## interaction cell in the window is compared by the cost A* actually returned,
## and the cheapest one wins — the octile order only decides which cells are
## probed first, never which one is chosen. The loop stops early only when it can
## be *proved* that nothing left can win: the remaining cells are sorted by an
## admissible octile estimate, so once that estimate is >= the best cost found,
## no unprobed cell can be cheaper.
##
## `exhausted` means the budget ran out before the comparison finished. The user
## of this plan must not present the returned cell as the cheapest one: it is
## only the cheapest of the cells that could still be measured.
##
## `blocked` names cells that may not be stood in at all. A builder passes its
## own site's footprint: finishing the last second of a two-cell bench while
## standing on the bench's other cell would walk the colonist into a wall it just
## built.
func adjacent(from_tile: Vector2i, target: Vector2i, probes: int, budget: int,
		ctx: Dictionary = {}, blocked: Dictionary = {}, confirm_all_refusals := false) -> Dictionary:
	var ordered: Array = []
	for offset in APPROACH_ORDER:
		var tile: Vector2i = target + offset
		if blocked.has(tile):
			continue
		var estimate: Dictionary = _estimate.call(from_tile, tile)
		ordered.append({"tile": tile, "estimate": float(estimate.get("cost", 0.0))})
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca: float = float(a["estimate"])
		var cb: float = float(b["estimate"])
		if absf(ca - cb) > 0.0001:
			return ca < cb
		var ta: Vector2i = a["tile"]
		var tb: Vector2i = b["tile"]
		if ta.y != tb.y:
			return ta.y < tb.y
		return ta.x < tb.x)
	var limit: int = clampi(probes, 1, ordered.size())
	var best: Dictionary = {}
	var last_reason: String = "no candidate approach cell"
	var probed: int = 0
	var exhausted: bool = false
	var exact_refusals := true
	for i in limit:
		# Nothing unprobed can be cheaper than its own lower bound.
		if not best.is_empty() \
				and float(ordered[i]["estimate"]) >= float(best["cost"]) - 0.0001:
			break
		var candidate: Dictionary = ordered[i]
		var result: Dictionary = _budgeted_find_path(from_tile, candidate["tile"] as Vector2i, budget, ctx)
		if result.is_empty():
			exhausted = true
			last_reason = BUDGET_EXHAUSTED_REASON
			break
		probed += 1
		if bool(result.get("ok", false)):
			var cost: float = float(result.get("cost", 0.0))
			if best.is_empty() or cost < float(best["cost"]):
				best = {"tile": candidate["tile"], "path": result.get("path", []), "cost": cost}
			continue
		var status := str(result.get("status", "no_path"))
		if confirm_all_refusals and status not in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]:
			exact_refusals = false
		last_reason = status + ": " + str(result.get("reason", ""))
	if best.is_empty():
		var refusal := {"ok": false, "reason": last_reason, "exhausted": exhausted, "probed": probed}
		if confirm_all_refusals:
			refusal["confirmed_refused"] = not exhausted and exact_refusals and probed == ordered.size()
		return refusal
	return {
		"ok": true,
		"path": best["path"],
		"goal": best["tile"],
		"cost": best["cost"],
		"exhausted": exhausted,
		"probed": probed,
		"reason": BUDGET_EXHAUSTED_REASON if exhausted else "",
	}


## Path straight to a walkable interaction cell (research: the bench's interact
## tile is a normal floor cell the colonist stands on). Costs exactly one call
## when a dispatch budget is passed, which is why research and mining are
## comparable in the same ranking.
func direct(from_tile: Vector2i, target: Vector2i, budget: int,
		ctx: Dictionary = {}) -> Dictionary:
	var result: Dictionary = _budgeted_find_path(from_tile, target, budget, ctx)
	if result.is_empty():
		return {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}
	if bool(result.get("ok", false)):
		return {"ok": true, "path": result.get("path", []), "goal": target, "cost": float(result.get("cost", 0.0))}
	return {"ok": false, "reason": str(result.get("status", "no_path")) + ": " + str(result.get("reason", ""))}


## Prefer standing on the stack. Ore on a blocked cell can be picked up
## from a neighbour. Preview and manual execution use the same probe limit.
func manual_pickup(from_tile: Vector2i, target: Vector2i, probes: int, budget: int) -> Dictionary:
	var plan := direct(from_tile, target, budget)
	if plan.ok:
		return plan
	return adjacent(from_tile, target, probes, budget)


## Single place where a dispatch-time search is charged. An empty `ctx` means the
## caller is a player command (not budgeted); otherwise the call is refused once
## the colonist's remaining calls or the pass-wide budget is used up, and the
## caller must treat the empty result as "stop measuring".
func _budgeted_find_path(from_tile: Vector2i, goal_tile: Vector2i, budget: int,
		ctx: Dictionary) -> Dictionary:
	if ctx.is_empty():
		return _find.call(from_tile, goal_tile, budget)
	var pass_budget: Dictionary = ctx.get("pass", {}) as Dictionary
	if int(ctx.get("left", 0)) <= 0 or int(pass_budget.get("calls", 0)) >= int(pass_budget.get("limit", 0)):
		return {}
	ctx["left"] = int(ctx["left"]) - 1
	ctx["calls"] = int(ctx["calls"]) + 1
	pass_budget["calls"] = int(pass_budget["calls"]) + 1
	path_calls += 1
	if ctx.has("nav"):
		return ctx.nav.find_path(from_tile, goal_tile, budget)
	return _find.call(from_tile, goal_tile, budget)


## Preflight both fetch legs in the same context, then keep only the path to
## the crate. The fetch cycle still reacquires a path after the actual pickup.
func fetch(from_tile: Vector2i, storage: Vector2i, destination: Vector2i,
		ctx: Dictionary) -> Dictionary:
	var first := direct(from_tile, storage, WORK_PATH_BUDGET, ctx)
	if not first.get("ok", false):
		return first
	var onward := direct(storage, destination, WORK_PATH_BUDGET, ctx)
	if not onward.get("ok", false):
		return onward
	first.cost += onward.cost
	return first


func ground_delivery(from_tile: Vector2i, target_tile: Vector2i,
		destination: Vector2i, ctx: Dictionary) -> Dictionary:
	var plan: Dictionary
	# This walkability graph has symmetric edges and costs. Searching
	# out of the pickup cell detects an actual sealed source without
	# exhausting the worker's outside region; reverse the same valid
	# route for movement. The separate onward leg still spends one probe.
	plan = direct(target_tile, from_tile, WORK_PATH_BUDGET, ctx)
	if plan.get("ok", false):
		var onward := direct(target_tile, destination, WORK_PATH_BUDGET, ctx)
		if onward.get("ok", false):
			plan.path.reverse()
			plan.goal = target_tile
			plan.cost += onward.cost
		else:
			plan = onward
	return plan


func pantry_pickup(from_tile: Vector2i, target_tile: Vector2i,
		destination: Vector2i, ctx: Dictionary) -> Dictionary:
	var plan: Dictionary
	var pass_budget: Dictionary = ctx["pass"]
	# Reserve one search for the onward leg under the same shared budget.
	# An incomplete measure must retry on a later pass, never cost a failure.
	var available := mini(int(ctx.left), int(pass_budget.limit) - int(pass_budget.calls))
	if available < 2:
		plan = {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}
	else:
		plan = adjacent(from_tile, target_tile, mini(WORK_APPROACH_PROBES, available - 1), WORK_PATH_BUDGET, ctx)
		if plan.get("ok", false):
			var onward := direct(plan.goal, destination, WORK_PATH_BUDGET, ctx)
			if not onward.get("ok", false):
				plan = onward
	return plan
