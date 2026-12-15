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
	_fast_nav = walk_service != null and walk_service.has_method("nav_state")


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


func find_path(start: Vector2i, goal: Vector2i, expansion_budget: int = -1) -> Dictionary:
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

	_fast_nav = walkability.has_method("nav_state")
	# Exactly one begin/end pair per search. This bracket owns the lifecycle, so
	# the start == goal fast path and every failure branch below cannot leak an
	# open query the way an inline `return` after begin_query() would.
	walkability.begin_query()
	last_result = _search_path(start, goal, budget, started_ms)
	walkability.end_query()
	return last_result


## Runs inside a Walkability query that the caller has already opened and will
## close. Never call begin_query()/end_query() from here.
func _search_path(start: Vector2i, goal: Vector2i, budget: int, started_ms: int) -> Dictionary:
	var fast: bool = walkability.has_method("nav_state")
	var goal_state: int = _tile_state(goal)
	if goal_state < 0:
		return _finish_unavailable_tile(goal, started_ms, start, goal)
	if goal_state == 0:
		return _finish_instant(STATUS_TARGET_BLOCKED, _last_reason, started_ms, start, goal)

	var start_state: int = _tile_state(start)
	if start_state < 0:
		return _finish_unavailable_tile(start, started_ms, start, goal)
	if start_state == 0:
		return _finish_instant(STATUS_INVALID_START, _last_reason, started_ms, start, goal)

	if start == goal:
		return _finish_instant(STATUS_OK, "already at goal", started_ms, start, goal,
			[start], 0.0)

	# Parallel typed arrays form the binary heap. Keeping tile/g/f/h/seq out of
	# per-node dictionaries is what makes the inner loop affordable in GDScript:
	# a far path used to allocate one Dictionary per pushed neighbour.
	var heap_key: Array[int] = []
	var heap_tile: Array[Vector2i] = []
	var heap_g: Array[float] = []
	var heap_h: Array[float] = []
	var heap_seq: Array[int] = []
	var best_g: Dictionary = {}
	var came_from: Dictionary = {}
	var closed: Dictionary = {}
	var seq: int = 0
	var start_key: int = _pack(start)
	var h0: float = heuristic(start, goal)
	best_g[start_key] = 0.0
	heap_key.append(start_key)
	heap_tile.append(start)
	heap_g.append(0.0)
	heap_h.append(h0)
	heap_seq.append(0)
	seq = 1

	var expanded: int = 0
	var eps: float = EPSILON
	while not heap_key.is_empty():
		if expanded >= budget:
			last_result = _result(STATUS_BUDGET_EXHAUSTED, [], 0.0, expanded, started_ms,
				"expansion budget exhausted before a path was found", start, goal)
			return last_result

		# Pop the best node: move the last entry to the root and sift down.
		var node_tile: Vector2i = heap_tile[0]
		var node_g: float = heap_g[0]
		var last_index: int = heap_key.size() - 1
		if last_index > 0:
			var mk: int = heap_key[last_index]
			var mt: Vector2i = heap_tile[last_index]
			var mg: float = heap_g[last_index]
			var mh: float = heap_h[last_index]
			var ms: int = heap_seq[last_index]
			var mf: float = mg + mh
			var i: int = 0
			while true:
				var left: int = i * 2 + 1
				if left > last_index - 1:
					break
				var best: int = left
				var right: int = left + 1
				if right <= last_index - 1 and _less(heap_g[right] + heap_h[right], heap_h[right],
						heap_tile[right].x, heap_tile[right].y, heap_seq[right],
						heap_g[left] + heap_h[left], heap_h[left],
						heap_tile[left].x, heap_tile[left].y, heap_seq[left]):
					best = right
				if not _less(heap_g[best] + heap_h[best], heap_h[best],
						heap_tile[best].x, heap_tile[best].y, heap_seq[best],
						mf, mh, mt.x, mt.y, ms):
					break
				heap_key[i] = heap_key[best]
				heap_tile[i] = heap_tile[best]
				heap_g[i] = heap_g[best]
				heap_h[i] = heap_h[best]
				heap_seq[i] = heap_seq[best]
				i = best
			heap_key[i] = mk
			heap_tile[i] = mt
			heap_g[i] = mg
			heap_h[i] = mh
			heap_seq[i] = ms
		heap_key.pop_back()
		heap_tile.pop_back()
		heap_g.pop_back()
		heap_h.pop_back()
		heap_seq.pop_back()

		var key: int = _pack(node_tile)
		if closed.has(key):
			continue
		closed[key] = true
		expanded += 1

		if node_tile == goal:
			var path: Array[Vector2i] = _reconstruct(start, goal, came_from)
			if path.size() > max_path_length:
				last_result = _result(STATUS_BUDGET_EXHAUSTED, [], 0.0, expanded, started_ms,
					"path longer than configured maximum", start, goal)
			else:
				last_result = _result(STATUS_OK, path, float(best_g.get(key, 0.0)), expanded, started_ms,
					"path found", start, goal)
			return last_result

		for direction in DIRECTIONS:
			var delta: Vector2i = direction as Vector2i
			var next_tile: Vector2i = node_tile + delta
			if not _valid_tile(next_tile):
				continue
			var next_key: int = _pack(next_tile)
			if closed.has(next_key):
				continue

			# No corner cutting: both orthogonal cells beside a diagonal step
			# must be passable as well.
			if delta.x != 0 and delta.y != 0:
				var side_a: int = _tile_state(Vector2i(node_tile.x + delta.x, node_tile.y))
				if side_a < 0:
					return _finish_unavailable_tile(Vector2i(node_tile.x + delta.x, node_tile.y), started_ms, start, goal)
				if side_a == 0:
					continue
				var side_b: int = _tile_state(Vector2i(node_tile.x, node_tile.y + delta.y))
				if side_b < 0:
					return _finish_unavailable_tile(Vector2i(node_tile.x, node_tile.y + delta.y), started_ms, start, goal)
				if side_b == 0:
					continue

			var next_state: int = _tile_state(next_tile)
			if next_state < 0:
				return _finish_unavailable_tile(next_tile, started_ms, start, goal)
			if next_state == 0:
				continue

			var step_cost: float = SQRT2 if (delta.x != 0 and delta.y != 0) else 1.0
			var tentative: float = node_g + step_cost
			if tentative >= float(best_g.get(next_key, INF)) - eps:
				continue
			best_g[next_key] = tentative
			came_from[next_key] = node_tile
			var hx: int = absi(goal.x - next_tile.x)
			var hy: int = absi(goal.y - next_tile.y)
			var lo: int = mini(hx, hy)
			var next_h: float = float(maxi(hx, hy) - lo) + SQRT2 * float(lo)
			var next_f: float = tentative + next_h
			# Sift up.
			var idx: int = heap_key.size()
			heap_key.append(next_key)
			heap_tile.append(next_tile)
			heap_g.append(tentative)
			heap_h.append(next_h)
			heap_seq.append(seq)
			while idx > 0:
				var parent: int = (idx - 1) >> 1
				if not _less(next_f, next_h, next_tile.x, next_tile.y, seq,
						heap_g[parent] + heap_h[parent], heap_h[parent],
						heap_tile[parent].x, heap_tile[parent].y, heap_seq[parent]):
					break
				heap_key[idx] = heap_key[parent]
				heap_tile[idx] = heap_tile[parent]
				heap_g[idx] = heap_g[parent]
				heap_h[idx] = heap_h[parent]
				heap_seq[idx] = heap_seq[parent]
				idx = parent
			heap_key[idx] = next_key
			heap_tile[idx] = next_tile
			heap_g[idx] = tentative
			heap_h[idx] = next_h
			heap_seq[idx] = seq
			seq += 1

	last_result = _result(STATUS_NO_PATH, [], 0.0, expanded, started_ms,
		"no walkable path to goal", start, goal)
	return last_result


func _less(f1: float, h1: float, x1: int, y1: int, s1: int,
		f2: float, h2: float, x2: int, y2: int, s2: int) -> bool:
	if absf(f1 - f2) > EPSILON:
		return f1 < f2
	if absf(h1 - h2) > EPSILON:
		return h1 < h2
	if y1 != y2:
		return y1 < y2
	if x1 != x2:
		return x1 < x2
	return s1 < s2


func _pack(tile: Vector2i) -> int:
	return (tile.x << 32) | (tile.y & 0xffffffff)


var _last_reason: String = ""
var _fast_nav: bool = false


## Scalar walkability used by the inner loop: -1 unavailable, 0 blocked,
## 1 walkable. Falls back to the original Dictionary-based contract for test
## doubles that only implement begin_query/check/end_query.
func _tile_state(tile: Vector2i) -> int:
	if _fast_nav:
		return int(walkability.nav_state(tile))
	var c: Dictionary = walkability.check(tile)
	_last_reason = str(c.get("reason", "blocked_goal"))
	if not bool(c.get("available", false)):
		return -1
	return 1 if bool(c.get("walkable", false)) else 0


func _finish_unavailable_tile(tile: Vector2i, started_ms: int,
		start: Vector2i, goal: Vector2i) -> Dictionary:
	if not _fast_nav:
		var c: Dictionary = walkability.call("check", tile)
		return _finish_unavailable(c, started_ms, start, goal, tile)
	last_result = _result(STATUS_DATA_UNAVAILABLE, [], 0.0, 0, started_ms,
		"navigation data unavailable at %s: terrain" % str(tile), start, goal)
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
		var parent_v: Variant = came_from.get(_pack(cursor), null)
		if parent_v == null:
			break
		cursor = parent_v
	var path: Array[Vector2i] = []
	for i in range(reversed.size() - 1, -1, -1):
		path.append(reversed[i])
	return path
