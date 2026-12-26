extends RefCounted

## Emergency routes use the resident's own sight and a restricted navigator
## for the whole path. Both explicit and automatic orders skip blocked sides
## before spending the shared approach budget.
const Food := preload("res://scripts/world/food_config.gd")
const Navigation := preload("res://scripts/world/navigation_service.gd")
const Routes := preload("res://scripts/world/work_routes.gd")

var _routes: Routes
var _info: Callable
var _restricted: Callable
var _cursor: Dictionary = {}


func _init(routes: Routes, info: Callable, restricted: Callable) -> void:
	_routes = routes
	_info = info
	_restricted = restricted


func clear() -> void:
	_cursor.clear()


static func target_key(tile: Vector2i) -> String:
	return "forage:%d,%d" % [tile.x, tile.y]


static func _blocked(walk: Object, tile: Vector2i) -> Dictionary:
	var blocked: Dictionary = {}
	for offset: Vector2i in Routes.APPROACH_ORDER:
		var approach := tile + offset
		var stand: Dictionary = walk.check(approach)
		if not bool(stand.get("available", false)) or not bool(stand.get("walkable", false)):
			blocked[approach] = true
	return blocked


func named_plan(here: Vector2i, tile: Vector2i) -> Dictionary:
	var walk: Object = _restricted.call(here, true)
	var nav := Navigation.new()
	nav.configure(walk)
	var limit := Food.FOOD_APPROACH_PROBES
	var ctx := {"pass": {"calls": 0, "limit": limit}, "left": limit, "calls": 0, "nav": nav}
	return _routes.adjacent(here, tile, limit, Food.FOOD_PATH_BUDGET, ctx, _blocked(walk, tile))


func _targets(scheduler: Object, origin: Vector2i, radius: int) -> Array[Vector2i]:
	var targets: Array[Vector2i] = []
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			if x * x + y * y > radius * radius:
				continue
			var tile := origin + Vector2i(x, y)
			if _info.call(tile).get("biomass", 0.0) >= 1.0 and scheduler.owner_of(target_key(tile)) == "":
				targets.append(tile)
	targets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := origin.distance_squared_to(a)
		var db := origin.distance_squared_to(b)
		return da < db or (da == db and a < b))
	return targets


func best_for(scheduler: Object, id: String, origin: Vector2i, radius: int,
		pass_budget: Dictionary, remaining: int) -> Dictionary:
	var targets := _targets(scheduler, origin, radius)
	if targets.is_empty():
		return {}
	var restricted: Object = _restricted.call(origin, false)
	var nav := Navigation.new()
	nav.configure(restricted)
	var ctx := {"pass": pass_budget, "left": remaining, "calls": 0, "nav": nav}
	var best: Dictionary = {}
	# Rotate past unreachable bushes instead of testing the same prefix forever.
	var start: int = int(_cursor.get(id, 0)) % targets.size()
	for i in targets.size():
		if ctx.left <= 0 or pass_budget.calls >= pass_budget.limit:
			_cursor[id] = start + i
			break
		var tile := targets[(start + i) % targets.size()]
		var blocked := _blocked(restricted, tile)
		if blocked.size() == Routes.APPROACH_ORDER.size():
			continue
		var plan := _routes.adjacent(origin, tile, Food.FOOD_APPROACH_PROBES,
			Food.FOOD_PATH_BUDGET, ctx, blocked)
		if plan.ok and (best.is_empty() or plan.cost < best.cost):
			best = {"key": target_key(tile), "job": "emergency_forage", "tile": tile,
				"cost": plan.cost, "plan": plan}
	if not best.is_empty():
		_cursor.erase(id)
	return best
