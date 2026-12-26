extends RefCounted

## One serving can come from the ground, a pantry or the resident's cargo.
## A successful chair trip defers consumption to the next arrival. The caller
## refreshes cargo visuals and resumes rest only after the relevant commit.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const FoodSearch := preload("res://scripts/world/food_search.gd")
const WorkRoutes := preload("res://scripts/world/work_routes.gd")

var _routes: WorkRoutes
var _state: Callable
var _occupant: Callable
var _seed_owner: Callable
var _assign: Callable


func _init(routes: WorkRoutes, tile_state: Callable, living_occupant: Callable,
		seed_owner: Callable, assign_meal: Callable) -> void:
	_routes = routes
	_state = tile_state
	_occupant = living_occupant
	_seed_owner = seed_owner
	_assign = assign_meal


func eat(cycle: Cycle, ground: Object, sight: Callable) -> Dictionary:
	var tile := cycle.tile
	var target_v: Variant = cycle.jobs.food_targets.get(cycle.id, null)
	if target_v == null or not (target_v is Dictionary):
		cycle.fail("berry target was cancelled")
		return {}
	var target: Dictionary = target_v as Dictionary
	if bool(target.get("carried", false)):
		return _carried(cycle, target)
	var storage: String = str(target.get("storage", ""))
	var expected_key: String = FoodSearch.target_key(tile) if storage == "" else "eat:storage:" + storage
	if str(target.get("key", "")) != expected_key \
			or str(cycle.worker.get("work_kind")) != "eat" \
			or (cycle.worker.get("work_tile") as Vector2i) != tile:
		cycle.fail("berry target is invalid")
		return {}
	var food_id: String = str(target.get("food_item", Food.FOOD_ITEM_ID))
	if Food.restore_for(food_id) <= 0.0:
		cycle.fail("food state invalid")
		return {}
	if storage != "":
		return _stored(cycle, storage, food_id, sight)
	return _on_ground(cycle, ground, sight, target, food_id, expected_key)


func _carried(cycle: Cycle, target: Dictionary) -> Dictionary:
	var tile := cycle.tile
	var item: String = str(target.get("food_item", ""))
	var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	var exact_stack := str(target.get("cargo_identity", ""))
	if not exact_stack.is_empty() and str(cycle.colony.call("cargo_id_of", cycle.id)) != exact_stack:
		cycle.fail("food state invalid", false)
		return {}
	if cycle.worker.call("world_tile") != tile or str(cargo.get("item_type_id", "")) != item or Food.restore_for(item) <= 0.0:
		cycle.fail("food state invalid", false)
		return {}
	var removed: Dictionary = cycle.colony.call("remove_cargo", cycle.id, 1)
	if not bool(removed.get("ok", false)):
		cycle.fail("food state invalid", false)
		return {}
	if not bool(cycle.colony.call("eat_food", cycle.id, item)):
		cycle.colony.call("add_cargo", cycle.id, item, 1)
		cycle.fail("food state invalid", false)
		return {}
	var at_table: bool = bool(target.get("dining", false)) and bool(cycle.colony.call("is_dining_seat", tile))
	return {"cargo_changed": true, "reason": "ate at table" if at_table else "meal eaten"}


func _stored(cycle: Cycle, storage: String, item: String, sight: Callable) -> Dictionary:
	var tile := cycle.tile
	if cycle.colony == null or not sight.is_valid() or not bool(cycle.colony.call("is_alive", cycle.id)) \
			or not bool(cycle.colony.call("is_complete", storage)) \
			or not bool(cycle.colony.call("is_storage_building", storage)) \
			or cycle.colony.call("building_interact_tile", storage) != tile \
			or cycle.worker.call("world_tile") != tile:
		cycle.fail("Food storage unavailable")
		return {}
	var origin: Vector2i = cycle.colony.call("building_origin", storage)
	if int(sight.call(origin)) != Grid.VISIBLE:
		cycle.fail("Food storage unavailable")
		return {}
	var target: Dictionary = cycle.jobs.food_targets.get(cycle.id, {})
	if target.has("personal_pantry_amount") and (item != str(target.get("personal_pantry_item", "")) \
			or storage != str(target.get("storage", "")) or cycle.scheduler == null \
			or str(cycle.scheduler.call("owner_of", "eat:storage:" + storage)) != cycle.id \
			or int(cycle.colony.call("storage_total", storage, item)) != int(target.personal_pantry_amount) \
			or float(cycle.colony.call("food_value", cycle.id)) >= Food.MAX_FOOD):
		cycle.fail(cycle.tr("This meal order changed. Open the pantry menu again."), false)
		return {}
	var removed: Dictionary = cycle.colony.call("remove_storage", storage, item, 1)
	if not bool(removed.get("ok", false)) or int(removed.get("removed", 0)) != 1:
		cycle.fail("Food storage unavailable")
		return {}
	if _begin_dining_trip(cycle, item):
		return {"cargo_changed": true}
	if not bool(cycle.colony.call("eat_food", cycle.id, item)):
		cycle.colony.call("add_storage", storage, item, 1)
		cycle.fail("food state invalid")
		return {}
	if item not in [Food.FOOD_ITEM_ID, Food.MEAL_ITEM_ID]:
		return {"item": item}
	return _ate(item)


func _on_ground(cycle: Cycle, ground: Object, sight: Callable, target: Dictionary,
		food_id: String, expected_key: String) -> Dictionary:
	var tile := cycle.tile
	if not cycle.in_reach(tile):
		cycle.fail("not close enough to berries")
		return {}
	if not sight.is_valid() or int(sight.call(tile)) != Grid.VISIBLE:
		cycle.fail("berry stack out of sight")
		return {}
	if cycle.colony == null or ground == null:
		cycle.fail("world unavailable")
		return {}
	if food_id == Food.FOOD_ITEM_ID and not _seed_owner.call(tile).is_empty():
		cycle.fail("berry stack reserved for sowing", false)
		return {}
	var captured: Dictionary = ground.call("capture_ground_items_at", tile, food_id)
	const ORDERED_KEY := "ordered_ground_food"
	if target.has(ORDERED_KEY) and (cycle.scheduler == null or cycle.scheduler.owner_of(expected_key) != cycle.id \
			or not bool(cycle.colony.call("is_alive", cycle.id)) \
			or float(cycle.colony.call("food_value", cycle.id)) >= Food.MAX_FOOD \
			or captured.get("stacks", []) != target[ORDERED_KEY]):
		cycle.fail(cycle.tr("The resident or meal on the ground changed. Open the menu again."), false)
		return {}
	if not bool(captured.get("ok", false)):
		cycle.fail("berry stack is empty")
		return {}
	var removed: Dictionary = ground.call("remove_ground_items_at", tile, food_id, 1)
	if not bool(removed.get("ok", false)):
		cycle.fail("berry stack is empty")
		return {}
	if _begin_dining_trip(cycle, food_id):
		return {"cargo_changed": true}
	if not bool(cycle.colony.call("eat_food", cycle.id, food_id)):
		# Undo the exact stack ids/counts, not an equivalent re-add.
		ground.call("restore_ground_items_at", tile, food_id, captured)
		cycle.fail("food state invalid")
		return {}
	return _ate(food_id)


static func _ate(item: String) -> Dictionary:
	return {"reason": "berry eaten" if item == Food.FOOD_ITEM_ID else "meal eaten"}


func _seats(cycle: Cycle, here: Vector2i) -> Array:
	var candidates: Array = []
	for chair_v in cycle.colony.call("buildings_of_type", Buildings.TYPE_WOOD_CHAIR):
		var chair_id: String = str(chair_v)
		var seat: Vector2i = cycle.colony.call("building_origin", chair_id)
		if here.distance_squared_to(seat) > 144 or not bool(cycle.colony.call("is_dining_seat", seat)):
			continue
		if _state.call(seat) != Grid.VISIBLE:
			continue
		var occupant: Object = _occupant.call(seat)
		if occupant != null and occupant != cycle.worker:
			continue
		var key: String = "eat:chair:" + chair_id
		if bool(cycle.scheduler.call("is_claimed_by_other", key, cycle.id)):
			continue
		candidates.append({"key": key, "tile": seat, "distance": here.distance_squared_to(seat)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["distance"] < b["distance"])
	return candidates


## Reserve a table only after taking a serving. Failure to find a chair
## falls back to eating in place, with no extra serving in cargo.
func _begin_dining_trip(cycle: Cycle, item: String) -> bool:
	if not bool(cycle.colony.call("can_accept_cargo", cycle.id, item, 1).get("ok", false)):
		return false
	var here: Vector2i = cycle.worker.call("world_tile")
	var candidates := _seats(cycle, here)
	var inaccessible_room_cells: Dictionary = {}
	var attempts := 0
	for seat_info: Dictionary in candidates:
		var seat: Vector2i = seat_info["tile"]
		if inaccessible_room_cells.has(seat):
			continue
		if attempts >= 4:
			break
		attempts += 1
		var plan: Dictionary = _routes.direct(here, seat, Food.FOOD_PATH_BUDGET)
		if not bool(plan.get("ok", false)):
			# An unsuccessful path does not prove a sealed room. Reuse only
			# independently confirmed doorless membership, for this meal.
			if attempts < 4:
				var room: Dictionary = cycle.colony.call("room_at", seat, true)
				var cells: Array = room.get("closed_cells", [])
				if not cells.has(here):
					for cell: Vector2i in cells:
						inaccessible_room_cells[cell] = true
			continue
		return _take_to_seat(cycle, item, seat, str(seat_info["key"]), plan)
	return false


func _take_to_seat(cycle: Cycle, item: String, seat: Vector2i, key: String, plan: Dictionary) -> bool:
	var old_key: String = cycle.jobs.key_of(cycle.worker)
	var resume_rest := bool(cycle.jobs.food_targets.get(cycle.id, {}).get("resume_rest", false))
	var rest_bed := str(cycle.jobs.food_targets.get(cycle.id, {}).get("rest_bed", ""))
	var added: Dictionary = cycle.colony.call("add_cargo", cycle.id, item, 1)
	if not bool(added.get("ok", false)):
		return false
	if not _assign.call(cycle.worker, cycle.id, {"key": key, "tile": seat, "plan": plan, "food_item": item,
			"carried": true, "rest_bed": rest_bed}):
		cycle.colony.call("remove_cargo", cycle.id, 1)
		return false
	cycle.scheduler.call("release", old_key, cycle.id)
	cycle.jobs.food_targets[cycle.id]["dining"] = true
	cycle.jobs.food_targets[cycle.id]["resume_rest"] = resume_rest
	return true
