extends SceneTree

const Routes := preload("res://scripts/world/work_routes.gd")
const Navigation := preload("res://scripts/world/navigation_service.gd")

var visited: Array[Vector2i] = []
var blocked_target: Variant = null
var refuse := false
var checks := 0
var failures := 0


func _estimate(_start: Vector2i, _target: Vector2i) -> Dictionary:
	return {"cost": 0.0}


func _search(start: Vector2i, target: Vector2i, _budget: int) -> Dictionary:
	visited.append(target)
	if refuse or target == blocked_target:
		return {"ok": false, "status": Navigation.STATUS_NO_PATH}
	return {"ok": true, "cost": start.distance_to(target), "path": [start, target]}


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	var routes := Routes.new(_search, _estimate)
	var start := Vector2i.ZERO
	var pile := Vector2i(3, 0)
	var end := Vector2i(3, 4)
	var shared := {"calls": 0, "limit": 2}
	var worker := {"pass": shared, "left": 1, "calls": 0}
	var plan := routes.pantry_pickup(start, pile, end, worker)
	_check(plan.reason == Routes.BUDGET_EXHAUSTED_REASON and visited.is_empty(), "reserve onward leg")
	worker.left = 2
	plan = routes.ground_delivery(start, pile, end, worker)
	_check(plan.ok and plan.path == [start, pile] and plan.goal == pile, "reverse the pickup path only")
	_check(plan.cost == 7.0 and visited == [start, end], "include delivery in ranking")
	_check(worker.left == 0 and worker.calls == 2 and shared.calls == 2, "charge both budgets")
	var next := {"pass": shared, "left": 3, "calls": 0}
	plan = routes.direct(start, pile, 32, next)
	_check(not plan.ok and next.calls == 0 and visited.size() == 2, "pass limit applies across workers")
	plan = routes.fetch(start, pile, end, {})
	_check(plan.ok and plan.cost == 7.0 and routes.path_calls == 2, "manual route is uncharged")

	visited.clear()
	plan = routes.manual_pickup(start, pile, 2, 32)
	_check(plan.ok and plan.goal == pile and visited == [pile], "walk onto a reachable stack without probing")
	visited.clear()
	blocked_target = pile
	plan = routes.manual_pickup(start, pile, 2, 32)
	_check(plan.ok and visited[0] == pile and plan.goal != pile and visited.size() <= 3,
		"a blocked stack falls back to a bounded adjacent approach")
	visited.clear()
	refuse = true
	plan = routes.manual_pickup(start, pile, 2, 32)
	_check(not plan.ok and visited.size() == 3 and routes.path_calls == 2,
		"no extra retry or automatic charge when all approaches fail")
	visited.clear()
	var blocked := {Vector2i(-1, -1): true}
	plan = routes.adjacent(pile, start, 2, 32, {}, blocked, true)
	_check(visited == [Vector2i.UP, Vector2i(1, -1)], "stable tie order excludes footprint")
	_check(not plan.confirmed_refused, "partial search cannot rule out an approach")
	plan = routes.adjacent(pile, start, 8, 32, {}, blocked, true)
	_check(plan.confirmed_refused and plan.probed == 7, "all remaining approaches refused")
	print("[WORK_ROUTES] passed=%d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
