extends RefCounted

## A workshop trip can span several dispatches. Only the ledger and the
## accepted assignment carry state across those dispatches.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const ProductionExecution := preload("res://scripts/world/production_execution.gd")
const ProductionInput := preload("res://scripts/world/production_input.gd")
const WorkshopPickup := preload("res://scripts/world/workshop_pickup.gd")
const StorageWork := preload("res://scripts/world/storage_work.gd")
const WorkRoutes := preload("res://scripts/world/work_routes.gd")

var _stores: StorageWork
var _routes: WorkRoutes
var _move_budget: int
var _order_active: Callable
var _reserve_block: Callable


func _init(stores: StorageWork, routes: WorkRoutes, move_budget: int,
		active_order: Callable, reserve_block: Callable) -> void:
	_stores = stores
	_routes = routes
	_move_budget = move_budget
	_order_active = active_order
	_reserve_block = reserve_block


func _reserve_allows(cycle: Cycle, workshop: String) -> bool:
	var block: String = _reserve_block.call(workshop)
	if block.is_empty():
		return true
	cycle.fail(block, false)
	return false


## Only start the return trip once the full input is in cargo. A partial
## withdrawal re-enters dispatch with only the remaining deficit to reserve.
func fetch(cycle: Cycle, inputs: WorkshopPickup, retry_tiles: Dictionary, ingredient_visible: Callable) -> void:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return
	var workshop := str(cycle.worker.get("work_building_id"))
	var here: Vector2i = cycle.worker.call("world_tile")
	var trip := cycle.assignment()
	if not _order_active.call(workshop, cycle.id):
		cycle.fail("the workshop order changed", false)
		return
	if not trip.has("ground_pickup"):
		_fetch_from_storage(cycle, workshop, here, trip, ingredient_visible)
		return
	var input := inputs.take(cycle, workshop, here, trip, _order_active, retry_tiles)
	if not input.is_empty():
		_continue_trip(cycle, workshop, here, input.count, input.item)


func _fetch_from_storage(cycle: Cycle, workshop: String, here: Vector2i,
		trip: Dictionary, ingredient_visible: Callable) -> void:
	var tile := cycle.tile
	if here != tile and not Cycle.adjacent(here, tile):
		cycle.fail("not standing at the storage building")
		return
	var storage := StorageWork.reserved_at(cycle, trip)
	if storage == "":
		cycle.fail("the storage building is no longer usable", false)
		return
	var named_iron: Dictionary = trip.get("named_iron", {})
	if not named_iron.is_empty():
		if storage != str(named_iron.get("source", "")) \
				or not ProductionExecution.iron_input_valid(cycle.colony, cycle.scheduler, named_iron, cycle.id, workshop):
			cycle.fail(cycle.tr("Iron ingot order or available ore changed. Open the menu again."), false)
			return
	var named_batch: Dictionary = trip.get("named_alternate_meal", {})
	var named_source := str(trip.get("named_ingredient_source", ""))
	if not named_source.is_empty() and storage != named_source:
		cycle.fail((cycle.tr("No reachable berries for personal cooking") if named_batch.is_empty()
			else cycle.tr("Personal cooking target changed. Open the menu again.")), false)
		return
	if not named_batch.is_empty() and not ingredient_visible.call(storage):
		cycle.fail(cycle.tr("Personal cooking target changed. Open the menu again."), false)
		return
	if not bool(cycle.colony.call("is_production_building", workshop)) \
			or not bool(cycle.colony.call("is_complete", workshop)):
		cycle.fail("the workshop is no longer usable")
		return
	if _reserve_allows(cycle, workshop):
		_collect_input(cycle, workshop, here, storage, trip, named_batch, named_iron)


func _collect_input(cycle: Cycle, workshop: String, here: Vector2i, storage: String,
		trip: Dictionary, named_batch: Dictionary, named_iron: Dictionary) -> void:
	var recipe: String = str(cycle.colony.call("production_recipe_of", workshop))
	var item: String = Recipes.input_item(recipe)
	var need: int = Recipes.input_count(recipe)
	if item == "" or need <= 0:
		cycle.fail("the workshop has no usable recipe")
		return
	var held: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	var held_count: int = int(held.get("count", 0))
	var pickup := ProductionInput.confirmed_pickup(trip, workshop, storage, item, need, held_count)
	if pickup == 0:
		cycle.fail("production reservation or input changed", false)
		return
	if not named_batch.is_empty() and (not named_batch.has("source") \
			or storage != named_batch.source or cycle.tile != named_batch.source_tile \
			or item != named_batch.item or recipe != named_batch.recipe \
			or int(cycle.colony.call("production_remaining", workshop)) != int(named_batch.remaining) \
			or float(cycle.colony.call("production_progress", workshop)) != float(named_batch.progress) \
			or not held.is_empty() or pickup != int(named_batch.amount) or pickup != need \
			or str(cycle.scheduler.call("owner_of", "produce:" + workshop)) != cycle.id \
			or StorageWork.available(cycle.colony, cycle.jobs.assignments, storage, item, cycle.id) < pickup):
		cycle.fail(cycle.tr("Personal cooking target changed. Open the menu again."), false)
		return
	if not _stores.take(cycle, storage, item, pickup, "produce", true):
		return
	if not named_batch.is_empty():
		named_batch["cargo_id"] = str(cycle.colony.call("cargo_of", cycle.id).get("cargo_id", ""))
	if not named_iron.is_empty():
		var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
		named_iron["carried"] = int(cargo.get("count", 0))
		named_iron["cargo_id"] = str(cargo.get("cargo_id", ""))
	if held_count + pickup < need:
		cycle.worker.call("cancel_work")
		cycle.release_auto()
		return
	_continue_trip(cycle, workshop, here, need, item)


func _continue_trip(cycle: Cycle, workshop: String, here: Vector2i, need: int, item: String) -> void:
	var interact: Vector2i = cycle.colony.call("building_interact_tile", workshop)
	var plan: Dictionary = _routes.direct(here, interact, _move_budget)
	if not bool(plan.get("ok", false)):
		# This assignment already brought the input into cargo. The ordinary
		# dispatch interval and path budget govern the next carried-input
		# candidate; a closed route is not a permanently stale workshop.
		cycle.fail(
			"carrying %d %s but the workshop cannot be reached" % [need, item], false)
		return
	if not bool(cycle.worker.call("command_work_path", plan.get("path", []),
			Grid.tile_center_world(interact), interact, "produce",
			interact, workshop, "", _move_budget, "auto")):
		cycle.fail(
			"carrying %d %s but the workshop cannot be reached" % [need, item])
		return
	cycle.note("carrying %d %s to %s" % [need, item, workshop])


## Only a committed batch produces completion feedback. A running batch
## keeps the current route and claim. A rejected batch releases them.
func produce(cycle: Cycle, ground: Object, output_tile: Callable,
		reject_output: Callable) -> ProductionExecution:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return null
	var workshop: String = str(cycle.worker.get("work_building_id"))
	if workshop == "":
		cycle.fail("production target lost its workshop")
		return null
	var here: Vector2i = cycle.worker.call("world_tile")
	var interact: Vector2i = cycle.colony.call("building_interact_tile", workshop)
	if here != interact and not Cycle.adjacent(here, interact):
		cycle.fail("not standing at the workshop")
		return null
	if not bool(cycle.colony.call("is_production_building", workshop)) \
			or not bool(cycle.colony.call("is_complete", workshop)):
		cycle.fail("the workshop is no longer usable")
		return null
	if not _order_active.call(workshop, cycle.id):
		cycle.fail("the workshop order changed", false)
		return null
	if not _reserve_allows(cycle, workshop):
		return null
	var trip := cycle.assignment()
	var batch := ProductionExecution.new(cycle.colony, workshop, cycle.id, trip)
	if not batch.valid():
		cycle.fail(batch.error, batch.charge)
		return null
	if not batch.confirm_named_order(cycle.scheduler):
		cycle.fail(cycle.tr(batch.error), batch.charge)
		return null
	if not batch.advance(float(cycle.worker.get("work_period"))):
		if not batch.error.is_empty():
			cycle.fail(batch.error, batch.charge)
		return null
	var output_item := batch.output_item
	var output_count := batch.output_count
	var out_tile: Vector2i = output_tile.call(workshop, interact, output_item, output_count)
	if reject_output.call(out_tile, output_item):
		cycle.fail("the workshop output could not be placed: stockpile reserved for wood", false)
		return null
	if not batch.commit(ground, out_tile, cycle.fault):
		cycle.fail(batch.error, false)
		return null
	return batch
