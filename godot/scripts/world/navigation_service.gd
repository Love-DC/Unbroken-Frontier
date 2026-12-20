class_name NavigationService
extends RefCounted

## SDD-09 bounded grid A* over absolute world tiles.
##
## A result is always a dictionary with an explicit `status`, so callers can
## distinguish success from target blocked, no path, budget exhausted and
## unavailable dynamic data. The service never touches the view or fog state.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

const STATUS_OK: String = "ok"
const STATUS_TARGET_BLOCKED: String = "target_blocked"
const STATUS_INVALID_START: String = "invalid_start"
const STATUS_INVALID_REQUEST: String = "invalid_request"
const STATUS_NO_PATH: String = "no_path"
const STATUS_BUDGET_EXHAUSTED: String = "budget_exhausted"
const STATUS_DATA_UNAVAILABLE: String = "data_unavailable"

## Fixed order: orthogonal first, then diagonals. Ties are broken by (h, y, x,
## insertion order) in the priority queue, never by Dictionary iteration.
const DIRECTIONS: Array[Vector2i] = [
	Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 1), Vector2i(1, 0),
	Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1),
]

const SQRT2: float = 1.4142135623730951
const EPSILON: float = 0.0000001

var walkability: Object = null
var default_max_expansions: int = 4096
var max_path_length: int = 8192
var last_result: Dictionary = {}


func configure(walk_service: Object, max_expansions: int = 4096) -> void:
	walkability = walk_service
	default_max_expansions = maxi(1, max_expansions)


## Octile distance: admissible for 8-way movement with 1 / sqrt(2) costs.
func heuristic(from_tile: Vector2i, to_tile: Vector2i) -> float:
	var dx: int = absi(to_tile.x - from_tile.x)
	var dy: int = absi(to_tile.y - from_tile.y)
	var lo: int = mini(dx, dy)
	var hi: int = maxi(dx, dy)
	return float(hi - lo) + SQRT2 * float(lo)


## Cheap estimate for work-target ordering. It is a lower bound, not a path.
func estimate_cost(from_tile: Vector2i, to_tile: Vector2i) -> Dictionary:
	return {
		"ok": true,
		"status": STATUS_OK,
		"cost": heuristic(from_tile, to_tile),
	}


func is_reachable(from_tile: Vector2i, to_tile: Vector2i, expansion_budget: int = -1) -> bool:
	return bool(find_path(from_tile, to_tile, expansion_budget).get("ok", false))


## A dispatch probe is only a hint. Check every tile against one fresh
## snapshot, including the two side cells that A* requires on diagonals.
func path_is_clear(path: Array, start: Vector2i, goal: Vector2i) -> bool:
	if path.is_empty() or path.front() != start or path.back() != goal or walkability == null:
		return false
	walkability.call("begin_query")
	var clear := _passable(start)
	var previous := start
	for i in range(1, path.size()):
		if not clear or not path[i] is Vector2i:
			clear = false
			break
		var tile: Vector2i = path[i]
		var delta := (tile - previous).abs()
		clear = maxi(delta.x, delta.y) == 1 and _passable(tile)
		if clear and delta == Vector2i.ONE:
			clear = _passable(Vector2i(previous.x, tile.y)) and _passable(Vector2i(tile.x, previous.y))
		previous = tile
	walkability.call("end_query")
	return clear


func _passable(tile: Vector2i) -> bool:
	var result: Dictionary = walkability.call("check", tile)
	return result.get("available", false) and result.get("walkable", false)


## Optional visibility filter for explicit scouting. Check it before probing
## walkability, including the two side cells on a diagonal.
func find_path(start: Vector2i, goal: Vector2i, expansion_budget: int = -1,
		allowed_tile: Callable = Callable()) -> Dictionary:
	var budget: int = default_max_expansions if expansion_budget <= 0 else expansion_budget
	var started_ms: int = Time.get_ticks_msec()
	last_result = _result(STATUS_INVALID_REQUEST, [], 0.0, 0, started_ms,
		"invalid request", start, goal)
	if walkability == null:
		last_result["status"] = STATUS_DATA_UNAVAILABLE
		last_result["reason"] = "walkability service is not configured"
		return last_result
	if not _valid_tile(start) or not _valid_tile(goal):
		last_result["reason"] = "tile coordinate outside int32 range"
		return last_result
	if budget <= 0:
		last_result["reason"] = "expansion budget must be positive"
		return last_result

	if allowed_tile.is_valid() and (not bool(allowed_tile.call(start)) or not bool(allowed_tile.call(goal))):
		last_result["reason"] = "endpoint excluded by tile filter"
		return last_result

	# Exactly one begin/end pair per search. This bracket owns the lifecycle, so
	# the start == goal fast path and every failure branch below cannot leak an
	# open query the way an inline `return` after begin_query() would.
	walkability.call("begin_query")
	last_result = _search_path(start, goal, budget, started_ms, allowed_tile)
	walkability.call("end_query")
	return last_result


## Runs inside a Walkability query that the caller has already opened and will
## close. Never call begin_query()/end_query() from here.
func _search_path(start: Vector2i, goal: Vector2i, budget: int, started_ms: int,
		allowed_tile: Callable) -> Dictionary:
	var restricted := allowed_tile.is_valid()
	var goal_check: Dictionary = walkability.call("check", goal)
	if not bool(goal_check.get("available", false)):
		return _finish_unavailable(goal_check, started_ms, start, goal, goal)
	if not bool(goal_check.get("walkable", false)):
		return _finish_instant(STATUS_TARGET_BLOCKED, str(goal_check.get("reason", "blocked_goal")),
			started_ms, start, goal)

	var start_check: Dictionary = walkability.call("check", start)
	if not bool(start_check.get("available", false)):
		return _finish_unavailable(start_check, started_ms, start, goal, start)
	if not bool(start_check.get("walkable", false)):
		return _finish_instant(STATUS_INVALID_START, str(start_check.get("reason", "blocked start")),
			started_ms, start, goal)

	if start == goal:
		return _finish_instant(STATUS_OK, "already at goal", started_ms, start, goal,
			[start], 0.0)

	var open: Array = []
	var best_g: Dictionary = {}
	var came_from: Dictionary = {}
	var closed: Dictionary = {}
	var seq: int = 0
	var start_key: String = _tile_key(start)
	var h0: float = heuristic(start, goal)
	best_g[start_key] = 0.0
	_heap_push(open, _entry(start, 0.0, h0, seq))
	seq += 1

	var expanded: int = 0
	while not open.is_empty():
		if expanded >= budget:
			last_result = _result(STATUS_BUDGET_EXHAUSTED, [], 0.0, expanded, started_ms,
				"expansion budget exhausted before a path was found", start, goal)
			return last_result

		var node: Dictionary = _heap_pop(open)
		var tile: Vector2i = node["tile"]
		var key: String = _tile_key(tile)
		if closed.has(key):
			continue
		closed[key] = true
		expanded += 1

		if tile == goal:
			var path: Array[Vector2i] = _reconstruct(start, goal, came_from)
			if path.size() > max_path_length:
				last_result = _result(STATUS_BUDGET_EXHAUSTED, [], 0.0, expanded, started_ms,
					"path longer than configured maximum", start, goal)
			else:
				last_result = _result(STATUS_OK, path, float(best_g.get(key, 0.0)), expanded, started_ms,
					"path found", start, goal)
			return last_result

		var g: float = float(node["g"])
		for direction in DIRECTIONS:
			var delta: Vector2i = direction as Vector2i
			var next_tile: Vector2i = tile + delta
			var next_key: String = _tile_key(next_tile)
			if closed.has(next_key) or not _valid_tile(next_tile) \
					or (restricted and not bool(allowed_tile.call(next_tile))):
				continue

			# No corner cutting: both orthogonal cells beside a diagonal step
			# must be passable as well.
			if delta.x != 0 and delta.y != 0:
				if restricted and (not bool(allowed_tile.call(Vector2i(tile.x + delta.x, tile.y)))
						or not bool(allowed_tile.call(Vector2i(tile.x, tile.y + delta.y)))):
					continue
				var side_a: Dictionary = walkability.call("check", Vector2i(tile.x + delta.x, tile.y))
				var side_b: Dictionary = walkability.call("check", Vector2i(tile.x, tile.y + delta.y))
				if not bool(side_a.get("available", true)):
					return _finish_unavailable(side_a, started_ms, start, goal, Vector2i(tile.x + delta.x, tile.y))
				if not bool(side_b.get("available", true)):
					return _finish_unavailable(side_b, started_ms, start, goal, Vector2i(tile.x, tile.y + delta.y))
				if not bool(side_a.get("walkable", false)) or not bool(side_b.get("walkable", false)):
					continue

			var next_check: Dictionary = walkability.call("check", next_tile)
			if not bool(next_check.get("available", false)):
				return _finish_unavailable(next_check, started_ms, start, goal, next_tile)
			if not bool(next_check.get("walkable", false)):
				continue

			var step_cost: float = SQRT2 if (delta.x != 0 and delta.y != 0) else 1.0
			var tentative: float = g + step_cost
			if tentative >= float(best_g.get(next_key, INF)) - EPSILON:
				continue
			best_g[next_key] = tentative
			came_from[next_key] = tile
			var h: float = heuristic(next_tile, goal)
			_heap_push(open, _entry(next_tile, tentative, h, seq))
			seq += 1

	last_result = _result(STATUS_NO_PATH, [], 0.0, expanded, started_ms,
		"no walkable path to goal", start, goal)
	return last_result


# --- helpers ---------------------------------------------------------------

func _result(status: String, path: Variant, cost: float, expanded: int, started_ms: int,
		reason: String, start: Vector2i, goal: Vector2i) -> Dictionary:
	return {
		"ok": status == STATUS_OK,
		"status": status,
		"path": path,
		"cost": cost,
		"expanded": expanded,
		"elapsed_ms": Time.get_ticks_msec() - started_ms,
		"reason": reason,
		"start": start,
		"goal": goal,
		"path_length": (path as Array).size() if path is Array else 0,
	}


func _finish_instant(status: String, reason: String, started_ms: int,
		start: Vector2i, goal: Vector2i, path: Variant = [], cost: float = 0.0) -> Dictionary:
	last_result = _result(status, path, cost, 0, started_ms, reason, start, goal)
	return last_result


func _finish_unavailable(check: Dictionary, started_ms: int,
		start: Vector2i, goal: Vector2i, tile: Vector2i) -> Dictionary:
	var reason: String = str(check.get("reason", "data_unavailable"))
	if check.get("available", false) and not check.get("walkable", false):
		return _finish_instant(STATUS_TARGET_BLOCKED, reason, started_ms, start, goal)
	last_result = _result(STATUS_DATA_UNAVAILABLE, [], 0.0, 0, started_ms,
		"navigation data unavailable at %s: %s" % [str(tile), reason], start, goal)
	return last_result


func _valid_tile(tile: Vector2i) -> bool:
	return tile.x >= -2147483648 and tile.x <= 2147483647 and tile.y >= -2147483648 and tile.y <= 2147483647


func _tile_key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


func _entry(tile: Vector2i, g: float, h: float, seq: int) -> Dictionary:
	return {"tile": tile, "g": g, "h": h, "f": g + h, "seq": seq}


## Lower f wins; ties prefer lower h, then smaller y, x, then insertion order.
func _better(a: Dictionary, b: Dictionary) -> bool:
	if absf(float(a["f"]) - float(b["f"])) > EPSILON:
		return float(a["f"]) < float(b["f"])
	if absf(float(a["h"]) - float(b["h"])) > EPSILON:
		return float(a["h"]) < float(b["h"])
	var ta: Vector2i = a["tile"]
	var tb: Vector2i = b["tile"]
	if ta.y != tb.y:
		return ta.y < tb.y
	if ta.x != tb.x:
		return ta.x < tb.x
	return int(a["seq"]) < int(b["seq"])


func _heap_push(heap: Array, item: Dictionary) -> void:
	heap.append(item)
	var i: int = heap.size() - 1
	while i > 0:
		var parent: int = (i - 1) / 2
		if not _better(heap[i], heap[parent]):
			break
		var tmp: Dictionary = heap[i]
		heap[i] = heap[parent]
		heap[parent] = tmp
		i = parent


func _heap_pop(heap: Array) -> Dictionary:
	var root: Dictionary = heap[0]
	var last: Dictionary = heap[heap.size() - 1]
	heap.pop_back()
	if heap.is_empty():
		return root
	heap[0] = last
	var i: int = 0
	while true:
		var left: int = i * 2 + 1
		var right: int = left + 1
		var best: int = i
		if left < heap.size() and _better(heap[left], heap[best]):
			best = left
		if right < heap.size() and _better(heap[right], heap[best]):
			best = right
		if best == i:
			break
		var tmp: Dictionary = heap[i]
		heap[i] = heap[best]
		heap[best] = tmp
		i = best
	return root


func _reconstruct(start: Vector2i, goal: Vector2i, came_from: Dictionary) -> Array[Vector2i]:
	var reversed: Array[Vector2i] = []
	var cursor: Vector2i = goal
	var guard: int = 0
	while true:
		reversed.append(cursor)
		guard += 1
		if cursor == start or guard > max_path_length:
			break
		var parent_v: Variant = came_from.get(_tile_key(cursor), null)
		if parent_v == null:
			break
		cursor = parent_v
	var path: Array[Vector2i] = []
	for i in range(reversed.size() - 1, -1, -1):
		path.append(reversed[i])
	return path
