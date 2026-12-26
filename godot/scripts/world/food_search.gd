extends RefCounted

## Search progress belongs to the current session. Live storage, fog and
## scheduler references are passed per search and never retained on reload.
const FoodConfigScript := preload("res://scripts/world/food_config.gd")
const ExplorationScript := preload("res://scripts/world/exploration_state.gd")
const WorkRoutes := preload("res://scripts/world/work_routes.gd")

const TARGET_KEY_PREFIX := "eat:"

var _routes: WorkRoutes
var _accept_food_stack: Callable
var _food_cursor := {}
var ground_after := {}
var _food_storage_cursor := {}


func _init(routes: WorkRoutes, accept_stack: Callable) -> void:
	_routes = routes
	_accept_food_stack = accept_stack


func clear() -> void:
	_food_cursor.clear()
	ground_after.clear()
	_food_storage_cursor.clear()


func reset(id: String) -> void:
	_food_cursor.erase(id)
	ground_after.erase(id)
	_food_storage_cursor.erase(id)


func restart_ground_window(id: String) -> void:
	ground_after.erase(id)


func scanning(id: String) -> bool:
	return _food_cursor.has(id)


func pending(id: String) -> bool:
	return scanning(id) or ground_after.has(id)


func _accept_ground_food_after(tile: Vector2i, item: String, lower_bound: Dictionary) -> bool:
	if not lower_bound.is_empty():
		# Same row/column/item order as ChunkStreamer.active_ground_stacks.
		var previous: Vector2i = lower_bound.tile
		if tile.y < previous.y or (tile.y == previous.y and (tile.x < previous.x \
				or (tile.x == previous.x and item <= str(lower_bound.item_type_id)))):
			return false
	return _accept_food_stack.call(tile, item)


static func target_key(tile: Vector2i) -> String:
	return "%s%d,%d" % [TARGET_KEY_PREFIX, tile.x, tile.y]


func candidates(colonist: Object, colonist_id: String, colony: Object, scheduler: Object,
		fog: Object, streamer: Object, attempts: int,
		pass_budget: Dictionary, stock_sight: Dictionary) -> Array:
	var out: Array = []
	if streamer == null or not streamer.has_method("active_ground_stacks"):
		return out
	var lower_bound: Dictionary = ground_after.get(colonist_id, {})
	var raw: Array = streamer.call("active_ground_stacks", FoodConfigScript.MAX_FOOD_CANDIDATES,
		_accept_ground_food_after.bind(lower_bound)) as Array
	var from_tile: Vector2i = colonist.call("world_tile")
	var ctx: Dictionary = {"pass": pass_budget, "left": attempts, "calls": 0}
	var storages := _visible_food_stores(colony, scheduler, fog, colonist_id, from_tile, stock_sight)
	_probe_food_stores(colonist_id, from_tile, storages, ctx, out)
	_probe_ground_food(scheduler, colonist_id, from_tile, raw, ctx, out)
	return scheduler.call("sort_by_path_cost", out) as Array


func _visible_food_stores(colony: Object, scheduler: Object, fog: Object,
		colonist_id: String, from_tile: Vector2i, stock_sight: Dictionary) -> Array:
	# Stored meals use the same claim and work cycle as ground meals.
	# Limit storage probes so a blocked pantry cannot starve ground searches.
	var storages: Array = []
	var pantry_order := FoodConfigScript.pantry_order()
	for storage_v in colony.call("storage_ids"):
		var storage: String = str(storage_v)
		if not bool(colony.call("is_complete", storage)):
			continue
		var food_item := ""
		for item: String in pantry_order:
			if int(colony.call("storage_total", storage, item)) > 0:
				food_item = item
				break
		if food_item.is_empty():
			continue
		var origin: Vector2i = colony.call("building_origin", storage)
		if fog == null or int(fog.state.call("get_state", origin)) != ExplorationScript.VISIBLE:
			stock_sight["hidden"] = true
			continue
		stock_sight["visible"] = true
		var key: String = "eat:storage:" + storage
		if bool(scheduler.call("is_claimed_by_other", key, colonist_id)):
			continue
		var tile: Vector2i = colony.call("building_interact_tile", storage)
		storages.append({"id": storage, "tile": tile, "key": key, "food_item": food_item})
	storages.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: int = from_tile.distance_squared_to(a["tile"])
		var db: int = from_tile.distance_squared_to(b["tile"])
		return da < db or (da == db and str(a["id"]) < str(b["id"])))
	return storages


func _probe_food_stores(colonist_id: String, from_tile: Vector2i, storages: Array, ctx: Dictionary, out: Array) -> void:
	var pass_budget: Dictionary = ctx["pass"]
	# Keep the four-probe window, but continue from the next pantry when all
	# attempted entrances were blocked. A hungry colonist must not starve
	# beside reachable food merely because four closer bins are inaccessible.
	if storages.is_empty():
		_food_storage_cursor.erase(colonist_id)
	else:
		var storage_start: int = int(_food_storage_cursor.get(colonist_id, 0)) % storages.size()
		var storage_probes: int = 0
		for i in mini(storages.size(), 4):
			if ctx.left <= 0 or pass_budget.calls >= pass_budget.limit:
				break
			var entry: Dictionary = storages[(storage_start + i) % storages.size()]
			var tile: Vector2i = entry["tile"]
			var plan: Dictionary = _routes.direct(from_tile, tile, FoodConfigScript.FOOD_PATH_BUDGET, ctx)
			storage_probes += 1
			if bool(plan.get("ok", false)):
				out.append({"key": entry["key"], "job": "eat", "tile": tile,
					"storage": entry["id"], "food_item": entry["food_item"], "cost": float(plan.get("cost", 0.0)), "plan": plan})
		if out.is_empty():
			_food_storage_cursor[colonist_id] = (storage_start + storage_probes) % storages.size()
		else:
			_food_storage_cursor.erase(colonist_id)


func _probe_ground_food(scheduler: Object, colonist_id: String, from_tile: Vector2i, raw: Array, ctx: Dictionary, out: Array) -> void:
	var pass_budget: Dictionary = ctx["pass"]
	# A blocked prefix cannot monopolize every meal search. Resume an
	# unfinished scan before spending any remaining probes on wild bushes.
	var start: int = mini(int(_food_cursor.get(colonist_id, 0)), maxi(0, raw.size() - 1))
	for i in range(start, raw.size()):
		if ctx.left <= 0 or pass_budget.calls >= pass_budget.limit:
			_food_cursor[colonist_id] = i
			return
		var entry: Dictionary = raw[i]
		var tile: Vector2i = entry.get("tile", Vector2i.ZERO)
		if int(entry.get("count", 0)) < 1:
			continue
		var key: String = target_key(tile)
		if bool(scheduler.call("is_claimed_by_other", key, colonist_id)):
			continue
		# The ground-food commit already permits eating on the food tile.
		# A resident standing on it does not need a neighboring route.
		var plan: Dictionary = _routes.direct(from_tile, tile, FoodConfigScript.FOOD_PATH_BUDGET, ctx) \
			if from_tile == tile else _routes.adjacent(from_tile, tile,
				FoodConfigScript.FOOD_APPROACH_PROBES, FoodConfigScript.FOOD_PATH_BUDGET, ctx)
		if not bool(plan.get("ok", false)):
			if plan.get("exhausted", false) and i > start:
				# Retry this partially probed pile with a fresh per-worker budget.
				_food_cursor[colonist_id] = i
				return
			continue
		out.append({
			"key": key,
			"job": "eat",
			"tile": tile,
			"food_item": str(entry.get("item_type_id", FoodConfigScript.FOOD_ITEM_ID)),
			"cost": float(plan.get("cost", 0.0)),
			"plan": plan,
		})
	_food_cursor.erase(colonist_id)
	if out.is_empty() and raw.size() == FoodConfigScript.MAX_FOOD_CANDIDATES:
		# The whole current window was considered. Search after it on the next
		# dispatch tick, without visiting a second window or spending more A* now.
		var last: Dictionary = raw.back()
		ground_after[colonist_id] = {"tile": last.tile, "item_type_id": last.item_type_id}
	else:
		# A short or empty tail (including stacks disappearing) wraps to the
		# current first window. Always reapply live fog and resource checks.
		ground_after.erase(colonist_id)


static func prefer_meals(candidates: Array, held_fallback: Dictionary) -> Array:
	var cooked: Array = []
	var other: Array = []
	for candidate: Dictionary in candidates:
		if candidate.get("food_item") == FoodConfigScript.MEAL_ITEM_ID:
			cooked.append(candidate)
		else:
			other.append(candidate)
	if not held_fallback.is_empty():
		cooked.append(held_fallback)
	cooked.append_array(other)
	return cooked
