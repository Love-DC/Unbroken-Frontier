extends RefCounted

## Interaction with storage always uses the live ledgers in the current cycle.
## The only long-lived dependencies are routing and scene callbacks.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Routes := preload("res://scripts/world/work_routes.gd")
const StockWithdrawal := preload("res://scripts/world/stock_withdrawal.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const RETRIEVE_UNITS := 1

var _routes: Routes
var _move_budget: int
var _cargo_changed: Callable
var _drop: Callable
var _allows: Callable
var _space: Callable


func _init(routes: Routes, move_budget: int, cargo_changed: Callable, drop: Callable,
		automatic_intake: Callable, automatic_space: Callable) -> void:
	_routes = routes
	_move_budget = move_budget
	_cargo_changed = cargo_changed
	_drop = drop
	_allows = automatic_intake
	_space = automatic_space


## Stock on an active fetch leg is physically in storage until pickup.
static func available(colony: Object, assignments: Dictionary, storage: String,
		item: String, excluding_worker := "") -> int:
	var count: int = colony.call("storage_total", storage, item)
	for worker: String in assignments:
		if worker == excluding_worker:
			continue
		var assignment: Dictionary = assignments[worker]
		if assignment.get("storage", "") == storage and assignment.get("item", "") == item:
			count -= int(assignment.get("reserved", 0))
	return maxi(0, count)


## A replacement storage on the same tile cannot inherit a trip.
static func reserved_at(cycle: Cycle, trip: Dictionary) -> String:
	var storage := str(trip.get("storage", ""))
	if storage.is_empty() or int(trip.get("reserved", 0)) <= 0 \
			or cycle.scheduler.owner_of(str(trip.get("key", ""))) != cycle.id \
			or not cycle.colony.is_storage_building(storage) or not cycle.colony.is_complete(storage) \
			or cycle.colony.building_interact_tile(storage) != cycle.tile:
		return ""
	return storage


func take(cycle: Cycle, storage: String, item: String, need: int, purpose: String,
		merge_same_item: bool = false) -> bool:
	if available(cycle.colony, cycle.jobs.assignments, storage, item, cycle.id) < need:
		cycle.fail(cycle.tr("Storage contents changed. Open the menu again."), false)
		return false
	var result := StockWithdrawal.transfer(cycle.colony, cycle.id, storage, item, need,
		merge_same_item, cycle.fault == purpose + "_storage",
		cycle.fault == purpose + "_cargo")
	if not result.ok:
		if result.get("restore_failed", false):
			cycle.note("cargo refused AND the storage could not be restored")
		cycle.fail(result.error, result.get("charge", false))
		return false
	_cargo_changed.call()
	if cycle.jobs.assignments.has(cycle.id):
		cycle.jobs.assignments[cycle.id]["reserved"] = 0
	return true


## A full destination can be a race. Preserve cargo and allow a later
## dispatch to choose a different destination without charging a failure.
func pickup_limit(cycle: Cycle, here: Vector2i, item: String, max_pickup: int) -> int:
	var storage := str(cycle.worker.get("work_building_id"))
	if not _allows.call(storage, item):
		cycle.fail("pantry intake changed", false)
		return 0
	# The entrance can change after dispatch. Recheck once, immediately
	# before removing a physical food item, without blacklisting the crate.
	if Food.restore_for(item) > 0.0:
		# Read actual accepted units now, after any intervening deposit.
		# This also retains the existing policy for a reserved meal slot.
		max_pickup = mini(max_pickup, _space.call(storage, item))
		if max_pickup <= 0:
			cycle.fail("pantry no longer has room for this food", false)
			return 0
		var destination: Vector2i = cycle.colony.call("building_interact_tile", storage)
		if not _routes.direct(here, destination, Routes.WORK_PATH_BUDGET).get("ok", false):
			cycle.fail("pantry entrance cannot be reached", false)
			return 0
	return max_pickup


func deposit(cycle: Cycle, building_id: String, item: String, carried: int) -> void:
	var site: Vector2i = cycle.colony.call("building_interact_tile", building_id)
	if not cycle.in_reach(site):
		cycle.fail("not standing at the storage building")
		return
	if not bool(cycle.colony.call("is_complete", building_id)) \
			or not bool(cycle.colony.call("is_storage_building", building_id)):
		cycle.fail("storage is no longer usable")
		return
	if not bool(cycle.colony.call("wood_intake_allows", building_id, item)):
		cycle.fail(cycle.tr("Wood intake changed. The load was kept."), false)
		return
	if str(cycle.worker.get("work_source")) == "auto" and not _allows.call(building_id, item):
		cycle.fail("pantry intake changed", false)
		return
	# Another worker can fill the destination after dispatch. Do not charge
	# a permanent failed target while the cargo is still intact. The scheduler
	# already excludes full destinations until storage_remaining becomes positive.
	if carried > 0 and item in (cycle.colony.call("storage_accepted_items", building_id) as Array) \
			and int(cycle.colony.call("storage_remaining", building_id)) <= 0:
		cycle.fail("no storage capacity left", false)
		return
	var gate: Dictionary = cycle.colony.call("can_accept_storage", building_id, item, carried)
	if not bool(gate.get("ok", false)):
		cycle.fail("storage refused: " + str(gate.get("error", "")))
		return
	var take: int = int(gate.get("accepted", 0))
	if str(cycle.worker.get("work_source")) == "auto" and item == Food.FOOD_ITEM_ID \
			and take == int(cycle.colony.call("storage_remaining", building_id)):
		take = mini(take, _space.call(building_id, item))
		if take <= 0:
			cycle.fail("pantry space kept for a cooked meal", false)
			return
	if take <= 0:
		cycle.fail("no storage capacity left")
		return
	_store(cycle, building_id, item, take)


func _store(cycle: Cycle, building_id: String, item: String, take: int) -> void:
	var removed: Dictionary = {"ok": false, "error": "injected cargo remove failure"}
	if cycle.fault != "cargo_remove":
		removed = cycle.colony.call("remove_cargo", cycle.id, take)
	if not bool(removed.get("ok", false)):
		cycle.fail("cannot release the carried stack")
		return
	var stored: Dictionary = {"ok": false, "error": "injected storage add failure"}
	if cycle.fault != "storage_add":
		stored = cycle.colony.call("add_storage", building_id, item, take)
	if not bool(stored.get("ok", false)) or int(stored.get("accepted", 0)) != take:
		var restored: Dictionary = cycle.colony.call("add_cargo", cycle.id, item, take)
		if not bool(restored.get("ok", false)):
			cycle.note("storage refused AND the load could not be restored")
		cycle.fail("storage refused: " + str(stored.get("error", "")))
		return
	_cargo_changed.call()
	cycle.worker.call("cancel_work")
	cycle.release_auto("items stored")
	cycle.note("stored %d %s in %s" % [take, item, building_id])


func retrieve(cycle: Cycle, ration_source: Callable, ingot_source: Callable) -> void:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return
	var building_id: String = str(cycle.worker.get("work_building_id"))
	var item: String = str(cycle.worker.get("work_tech"))
	var here: Vector2i = cycle.worker.call("world_tile")
	if here != cycle.tile and not Cycle.adjacent(here, cycle.tile):
		cycle.fail("not standing at the storage building")
		return
	var record: Dictionary = cycle.colony.call("get_building", building_id)
	if record.is_empty() or not bool(cycle.colony.call("is_complete", building_id)) \
			or not bool(cycle.colony.call("is_storage_building", building_id)):
		cycle.fail("storage is no longer usable")
		return
	if not (cycle.colony.call("cargo_of", cycle.id) as Dictionary).is_empty():
		cycle.fail("colonist is already carrying items")
		return
	var order: Dictionary = cycle.jobs.retrieve_orders.get(cycle.id, {})
	var requested := clampi(int(order.get("count", RETRIEVE_UNITS)), RETRIEVE_UNITS, Items.CARRY_CAPACITY)
	var ration := bool(order.get("retain_ration", false))
	if bool(order.get("retain_ingot", false)) or ration:
		_retrieve_to_cargo(cycle, building_id, record, item, requested, ration, ration_source, ingot_source)
		return
	_retrieve_for_drop(cycle, building_id, item, requested, here, order.get("tile", here))


func _retrieve_to_cargo(cycle: Cycle, building_id: String, record: Dictionary,
		item: String, requested: int, ration: bool, ration_source: Callable, ingot_source: Callable) -> void:
	# Keep the original storage-to-cargo commit and rollback for both.
	var allowed: bool = (item == Food.MEAL_ITEM_ID and requested == 1 \
			and ration_source.call(building_id, record)) if ration else \
		(item in [Items.ID_IRON_INGOT, Items.ID_COPPER_INGOT] \
			and requested <= 2 and ingot_source.call(record, building_id) \
			and available(cycle.colony, cycle.jobs.assignments, building_id, item, cycle.id) >= requested)
	if not allowed:
		cycle.fail(cycle.tr("Storage contents changed. Open the menu again."), false)
		return
	var purpose := "retrieve_ration" if ration else \
		("retrieve_copper" if item == Items.ID_COPPER_INGOT else "retrieve_iron")
	if take(cycle, building_id, item, requested, purpose, true):
		cycle.worker.call("cancel_work")
		cycle.release_manual()


func _retrieve_for_drop(cycle: Cycle, building_id: String, item: String, requested: int,
		here: Vector2i, drop_tile: Vector2i) -> void:
	var gate: Dictionary = cycle.colony.call("can_remove_storage", building_id, item, requested)
	if not bool(gate.get("ok", false)):
		cycle.fail("storage refused: " + str(gate.get("error", "")))
		return
	var amount: int = int(gate.get("available", 0))
	var removed: Dictionary = cycle.colony.call("remove_storage", building_id, item, amount)
	if not bool(removed.get("ok", false)) or int(removed.get("removed", 0)) != amount:
		cycle.fail("storage could not release the items")
		return
	var added: Dictionary = {"ok": false, "error": "injected cargo add failure"}
	if cycle.fault != "cargo_add":
		added = cycle.colony.call("add_cargo", cycle.id, item, amount)
	if not bool(added.get("ok", false)) or int(added.get("count", 0)) != amount:
		var restored: Dictionary = cycle.colony.call("add_storage", building_id, item, amount)
		if not bool(restored.get("ok", false)):
			cycle.note("cargo refused AND the storage could not be restored")
		cycle.fail("cargo refused: " + str(added.get("error", "")))
		return
	_cargo_changed.call()
	_start_drop(cycle, building_id, item, amount, here, drop_tile)


func _start_drop(cycle: Cycle, building_id: String, item: String, amount: int,
		here: Vector2i, drop_tile: Vector2i) -> void:
	var drop_plan: Dictionary = _routes.direct(here, drop_tile, _move_budget)
	if not bool(drop_plan.get("ok", false)):
		drop_tile = here
		drop_plan = _routes.direct(here, here, _move_budget)
	if not bool(drop_plan.get("ok", false)) \
			or not bool(cycle.worker.call("command_work_path", drop_plan.get("path", []),
					Grid.tile_center_world(drop_tile), drop_tile,
					"retrieve_drop", drop_tile, building_id, item,
					_move_budget, "manual")):
		# No second leg can be planned: the items are still in cargo, so the
		# existing G drop path remains the safe fallback instead of a loss.
		var dropped: Dictionary = _drop.call(cycle.id)
		cycle.release_manual()
		if bool(dropped.get("ok", false)):
			cycle.worker.call("cancel_work")
			cycle.note("retrieved %d %s (dropped at current tile)" % [amount, item])
		else:
			cycle.fail("retrieved items are still in cargo: " + str(dropped.get("error", "")))
		return
	cycle.note("carrying %d %s out of %s" % [amount, item, building_id])


func finish_retrieval(cycle: Cycle) -> void:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return
	if not cycle.in_reach(cycle.tile):
		cycle.fail("not standing at the drop tile")
		return
	var result: Dictionary = _drop.call(cycle.id, cycle.tile, true)
	if not bool(result.get("ok", false)):
		cycle.fail("retrieval drop failed: " + str(result.get("error", "")))
		return
	cycle.worker.call("cancel_work")
	cycle.release_manual()
	cycle.note("placed %d %s on the ground" % [
		int(result.get("dropped", 0)), str(result.get("type_id", ""))])


func fetch_for_site(cycle: Cycle, trip: Dictionary, site: String, wood_storage: Callable) -> void:
	var worker := cycle.id
	var tile := cycle.tile
	var item: String = trip.get("item", "")
	var here: Vector2i = cycle.worker.call("world_tile")
	var storage := reserved_at(cycle, trip)
	if here != tile or storage == "" or cycle.colony.call("building_state", site) != "blueprint":
		cycle.fail("storage or build site changed", false)
		return
	var missing: Dictionary = cycle.colony.call("missing_materials", site)
	var fixed: Dictionary = trip.get("fixed_blueprint_logs", {})
	if not fixed.is_empty() and (str(fixed.actor_id) != worker or str(fixed.building) != site \
			or str(fixed.storage) != storage or item != str(fixed.item) \
			or (item == Items.ID_WOOD_PLANK
				and not wood_storage.call(cycle.colony.call("get_building", storage) as Dictionary)) \
			or int(missing.get(item, 0)) < int(fixed.count) \
			or available(cycle.colony, cycle.jobs.assignments, storage, item, worker) < int(fixed.count) \
			or int(trip.get("reserved", 0)) != int(fixed.count)):
		cycle.fail(cycle.tr("Materials or blueprint changed. Open the menu again."), false)
		return
	var need: int = mini(int(trip.reserved), int(missing.get(item, 0)))
	need = mini(need, int(cycle.colony.call("storage_total", storage, item)))
	if need <= 0:
		cycle.fail("materials or bill changed", false)
		return
	var goal: Vector2i = cycle.colony.call("building_interact_tile", site)
	var plan := _routes.direct(here, goal, _move_budget)
	if not plan.get("ok", false):
		cycle.fail("site no longer reachable", false)
		return
	if not take(cycle, storage, item, need, "haul"):
		return
	if not cycle.worker.call("command_work_path", plan.path, Grid.tile_center_world(goal),
			goal, "haul", goal, site, "", _move_budget, "auto"):
		# The durable cargo will be picked up by the normal delivery provider.
		cycle.fail("delivery interrupted", false)
