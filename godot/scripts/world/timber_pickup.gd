extends RefCounted

## Optional second log pickup on the way to a storage building. Only the
## existing haul assignment and scheduler own reservations between arrivals.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Routes := preload("res://scripts/world/work_routes.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")

var _routes: Routes
var _move_budget: int
var _actor: Callable
var _stocked: Callable
var _space: Callable
var _count: Callable


func _init(routes: Routes, move_budget: int, actor: Callable, stocked: Callable,
		space: Callable, count: Callable) -> void:
	_routes = routes
	_move_budget = move_budget
	_actor = actor
	_stocked = stocked
	_space = space
	_count = count


static func reserved_by_other(scheduler: Object, assignments: Dictionary, tile: Vector2i, id: String) -> bool:
	var owner := str(scheduler.call("owner_of", Cycle.pickup_key(tile)))
	return owner != "" and owner != id and assignments.get(owner, {}).get("wood_batch_source") == tile


func _nearby(cycle: Cycle, here: Vector2i, room: int) -> Array[Vector2i]:
	var first := cycle.tile
	# A single nearby candidate, deterministically ordered by walking estimate,
	# then by ground tile. An unusable candidate does not trigger another search.
	var excluded: Dictionary = {}
	for other_id: String in cycle.jobs.assignments:
		if other_id == cycle.id:
			continue
		var other: Object = _actor.call(other_id)
		if is_instance_valid(other) and str(other.get("work_kind")) == "pickup":
			excluded[other.get("work_tile")] = true
	var options: Array[Vector2i] = []
	const RADIUS := 3
	for y in range(-RADIUS, RADIUS + 1):
		for x in range(-RADIUS, RADIUS + 1):
			var next := here + Vector2i(x, y)
			if next == first or next == here or excluded.has(next) or _stocked.call(next) \
					or cycle.scheduler.call("owner_of", Cycle.pickup_key(next)) != "":
				continue
			var count: int = _count.call(next)
			if count > 0 and count <= room:
				options.append(next)
	options.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := here.distance_squared_to(a)
		var db := here.distance_squared_to(b)
		return a < b if da == db else da < db)
	return options


func start(cycle: Cycle) -> bool:
	var item := Items.ID_WOOD_LOG
	var storage := str(cycle.worker.get("work_building_id"))
	var trip: Dictionary = cycle.jobs.assignments.get(cycle.id, {})
	if trip.get("key") != "haulstore:%s:pickup:%s" % [storage, item] or trip.has("wood_batch_source"):
		return false
	var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	var held := int(cargo.get("count", 0))
	var room := mini(Items.CARRY_CAPACITY, _space.call(storage)) - held
	if cargo.get("item_type_id") != item or held <= 0 or room <= 0:
		return false
	var goal: Vector2i = cycle.colony.call("building_interact_tile", storage)
	var here: Vector2i = cycle.worker.call("world_tile")
	var options := _nearby(cycle, here, room)
	if options.is_empty():
		return false
	var source := options[0]
	var direct := _routes.direct(here, goal, Routes.WORK_PATH_BUDGET)
	var pickup := _routes.direct(here, source, Routes.WORK_PATH_BUDGET)
	var onward := _routes.direct(source, goal, Routes.WORK_PATH_BUDGET) if pickup.get("ok", false) else {}
	if not direct.get("ok", false) or not pickup.get("ok", false) or not onward.get("ok", false) \
			or float(pickup.cost) + float(onward.cost) > float(direct.cost) + 4.0:
		return false
	var key := Cycle.pickup_key(source)
	if not bool(cycle.scheduler.call("claim", key, cycle.id)):
		return false
	if not bool(cycle.worker.call("command_work_path", pickup.path, Grid.tile_center_world(source),
			source, "pickup", source, storage, "", Routes.WORK_PATH_BUDGET, "auto")):
		cycle.scheduler.call("release", key, cycle.id)
		return false
	trip["wood_batch_source"] = source
	trip["wood_batch_count"] = _count.call(source)
	trip["wood_batch_cargo"] = cargo.get("cargo_id", "")
	return true


func finish(cycle: Cycle, trip: Dictionary, pickup: Callable) -> void:
	var tile := cycle.tile
	var source: Vector2i = trip.wood_batch_source
	var storage := str(cycle.worker.get("work_building_id"))
	var key := Cycle.pickup_key(source)
	var item := Items.ID_WOOD_LOG
	var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	var held := int(cargo.get("count", 0))
	var count := int(trip.wood_batch_count)
	var here: Vector2i = cycle.worker.call("world_tile")
	var cargo_ok: bool = held > 0 and cargo.get("item_type_id") == item \
		and cargo.get("cargo_id") == trip.wood_batch_cargo
	var space: int = _space.call(storage)
	var goal: Vector2i = cycle.colony.call("building_interact_tile", storage)
	var route := _routes.direct(here, goal, _move_budget) if cargo_ok and space >= held else {}
	if tile == source and here == source and count > 0 and cargo_ok and space >= held + count \
			and held + count <= Items.CARRY_CAPACITY and cycle.scheduler.call("owner_of", key) == cycle.id \
			and not _stocked.call(tile) and _count.call(tile) == count \
			and route.get("ok", false):
		pickup.call(cycle.id, tile, count, item)
	cycle.scheduler.call("release", key, cycle.id)
	trip.erase("wood_batch_source")
	trip.erase("wood_batch_count")
	trip.erase("wood_batch_cargo")
	if route.get("ok", false) and bool(cycle.worker.call("command_work_path", route.path,
			Grid.tile_center_world(goal), goal, "haul", goal, storage, "", _move_budget, "auto")):
		return
	cycle.worker.call("cancel_work")
	cycle.release_auto()
