extends RefCounted

## The plot claim spans pickup and planting. The source reservation ends
## when the worker takes the seed and accepts the route back to the plot.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const FoodSearch := preload("res://scripts/world/food_search.gd")
const StorageWork := preload("res://scripts/world/storage_work.gd")
const WorkExecution := preload("res://scripts/world/work_execution.gd")
const WorkLifecycle := preload("res://scripts/world/work_lifecycle.gd")
const WorkRoutes := preload("res://scripts/world/work_routes.gd")
const WorkSettings := preload("res://scripts/world/work_settings.gd")
const SEED := Food.FOOD_ITEM_ID
const UNAVAILABLE := "Seed order unavailable"
const CHANGED := "named_seed_source_changed"
const EMPTY := "No berries available for sowing"

var _routes: WorkRoutes
var _move_budget: int
var _state: Callable
var _refresh: Callable
var _cargo_changed: Callable


func _init(routes: WorkRoutes, move_budget: int, state: Callable, refresh: Callable, cargo_changed: Callable) -> void:
	_routes = routes
	_move_budget = move_budget
	_state = state
	_refresh = refresh
	_cargo_changed = cargo_changed


static func plot_key(tile: Vector2i) -> String:
	return "sow:%d,%d" % [tile.x, tile.y]


static func named_owner(jobs: WorkLifecycle, scheduler: Object, tile: Vector2i) -> String:
	if scheduler == null:
		return ""
	var key := Cycle.pickup_key(tile)
	var owner: String = scheduler.owner_of(key)
	return owner if jobs.manual_farm_seed_fetches.get(owner, {}).get("ground_key", "") == key else ""


func ground_available(jobs: WorkLifecycle, scheduler: Object, tile: Vector2i, owner := "") -> bool:
	if _state.call(tile) != Grid.VISIBLE or scheduler.owner_of(Cycle.pickup_key(tile)) != owner \
			or scheduler.owner_of(FoodSearch.target_key(tile)) != "":
		return false
	for worker: String in jobs.assignments:
		if worker == owner:
			continue
		var trip: Dictionary = jobs.assignments[worker]
		if trip.get("tile") == tile and (str(trip.get("key", "")).begins_with("sow:") \
				or trip.get("item") == Food.FOOD_ITEM_ID):
			return false
	return true


## Recheck the route before touching the source. A remembered plot can
## still be approached. Its soil is checked on arrival, once visible again.
func manual_plan(cycle: Cycle, settings: Object, plantable: Callable) -> Dictionary:
	var tile := cycle.tile
	var trip: Dictionary = cycle.jobs.manual_farm_seed_fetches.get(cycle.id, {})
	var source_key := WorkLifecycle.seed_source_key(trip)
	var here: Vector2i = cycle.worker.call("world_tile")
	var close_enough := here == tile or (not source_key.is_empty() and Cycle.adjacent(here, tile))
	if trip.is_empty() or tile != trip.entry or not close_enough \
			or str(cycle.worker.get("work_building_id")) != trip.storage \
			or str(cycle.jobs.manual_claims.get(cycle.id, "")) != plot_key(trip.plot) \
			or str(cycle.scheduler.call("owner_of", plot_key(trip.plot))) != cycle.id:
		_reject(cycle)
		return {}
	_refresh.call()
	var plot_state: int = _state.call(trip.plot)
	var plot_ok: bool = plot_state == Grid.EXPLORED \
			or (plot_state == Grid.VISIBLE and plantable.call(trip.plot))
	if not settings.farm_marks.has(trip.plot) or not plot_ok \
			or not (cycle.colony.call("cargo_of", cycle.id) as Dictionary).is_empty():
		_reject(cycle)
		return {}
	var plan := _routes.adjacent(here, trip.plot, WorkRoutes.WORK_APPROACH_PROBES, _move_budget)
	if not plan.get("ok", false):
		_reject(cycle)
		return {}
	return plan


func collect_manual(cycle: Cycle, ground: Object, plan: Dictionary, now: Callable,
		ripe: Callable, visible: Callable, pickup: Callable) -> void:
	var trip: Dictionary = cycle.jobs.manual_farm_seed_fetches[cycle.id]
	var source_key := WorkLifecycle.seed_source_key(trip)
	var error: String
	if trip.has("plant_key"):
		error = _take_shrub(cycle, ground, now, ripe)
	elif source_key.is_empty():
		error = _take_stored(cycle, trip.storage, visible, false)
	else:
		error = _take_named_stack(cycle, ground, trip, pickup)
	if not error.is_empty():
		_reject(cycle, error)
		return
	if not source_key.is_empty():
		cycle.scheduler.call("release", source_key, cycle.id)
		trip.erase("plant_key")
		trip.erase("ground_key")
		trip.erase("ground_stacks")
	_cargo_changed.call()
	# Only after the physical transfer: queue sow on the same actor under the
	# existing plot claim and ticket. If that command fails the berry stays held.
	var goal: Vector2i = plan.goal
	if not bool(cycle.worker.call("command_work_path", plan.path, Grid.tile_center_world(goal),
			goal, "sow", trip.plot, "", "", _move_budget, "manual")):
		_reject(cycle)


static func _reject(cycle: Cycle, reason := UNAVAILABLE) -> void:
	cycle.fail(reason, false)
	cycle.release_manual()


static func _take_shrub(cycle: Cycle, ground: Object, now: Callable, ripe: Callable) -> String:
	if not ripe.call(cycle.tile, cycle.id):
		return CHANGED
	# Ecology consumes biomass only if cargo accepts the actual harvest.
	var commit := func(_local: Vector2i, count: int, item: String) -> Dictionary:
		if item != SEED or count != 1:
			return {"ok": false, "reason": "seed output changed"}
		return cycle.colony.call("add_cargo", cycle.id, item, count)
	var harvest: Dictionary = ground.call("harvest_plant", cycle.tile, 1.0, now.call(), commit)
	return "" if harvest.get("items_committed", false) else UNAVAILABLE


func _take_named_stack(cycle: Cycle, ground: Object, trip: Dictionary, pickup: Callable) -> String:
	if _state.call(cycle.tile) != Grid.VISIBLE or named_owner(cycle.jobs, cycle.scheduler, cycle.tile) != cycle.id:
		return UNAVAILABLE
	var captured: Dictionary = ground.call("capture_ground_items_at", cycle.tile, SEED)
	if captured.get("stacks", []) != trip.ground_stacks:
		return CHANGED
	return "" if pickup.call(cycle.id, cycle.tile, 1, SEED).get("ok", false) else UNAVAILABLE


static func _take_stored(cycle: Cycle, storage: String, visible: Callable, automatic: bool) -> String:
	var colony := cycle.colony
	if not bool(colony.call("is_complete", storage)) or colony.call("building_interact_tile", storage) != cycle.tile:
		return UNAVAILABLE
	# Manual harvest checks the building itself. Auto orders also require
	# the interaction tile and exclude the worker's own reserved serving.
	if not visible.call(storage if automatic else colony.call("get_building", storage)):
		return UNAVAILABLE
	if StorageWork.available(colony, cycle.jobs.assignments, storage, SEED, cycle.id if automatic else "") <= 0:
		return UNAVAILABLE
	if not colony.call("remove_storage", storage, SEED, 1).get("ok", false):
		return EMPTY if automatic else UNAVAILABLE
	if not colony.call("add_cargo", cycle.id, SEED, 1).get("ok", false):
		colony.call("add_storage", storage, SEED, 1)
		return UNAVAILABLE
	return ""


func _take_ground(cycle: Cycle, ground: Object) -> String:
	var reserved := str(cycle.assignment().get("ground_pickup", ""))
	if reserved != Cycle.pickup_key(cycle.tile) or not ground_available(
			cycle.jobs, cycle.scheduler, cycle.tile, cycle.id):
		return UNAVAILABLE
	var captured: Dictionary = ground.call("capture_ground_items_at", cycle.tile, SEED)
	if not ground.call("remove_ground_items_at", cycle.tile, SEED, 1).get("ok", false):
		return EMPTY
	if not cycle.colony.call("add_cargo", cycle.id, SEED, 1).get("ok", false):
		ground.call("restore_ground_items_at", cycle.tile, SEED, captured)
		return UNAVAILABLE
	return ""


static func _stop_paused(cycle: Cycle, key: String) -> void:
	cycle.worker.call("stop")
	if key.begins_with("sow:"):
		cycle.jobs.release_auto_by_id(cycle.colony, cycle.scheduler, cycle.id, key)


func collect_auto(cycle: Cycle, settings: Object, ground: Object, visible: Callable,
		plantable: Callable) -> void:
	var trip := cycle.assignment()
	var key := str(trip.get("key", ""))
	if settings.sowing_paused:
		_stop_paused(cycle, key)
		return
	var next := WorkExecution.seed_sow_continuation(trip)
	if next.is_empty() or cycle.scheduler.owner_of(key) != cycle.id \
			or not cycle.colony.call("cargo_of", cycle.id).is_empty() or not cycle.in_reach(cycle.tile):
		cycle.fail(UNAVAILABLE, false)
		return
	_refresh.call()
	var storage := str(cycle.worker.get("work_building_id"))
	var error := _take_ground(cycle, ground) if storage.is_empty() else _take_stored(cycle, storage, visible, true)
	if not error.is_empty():
		cycle.fail(error, false)
		return
	_cargo_changed.call()
	if not _continue_to_plot(cycle, settings, next, plantable):
		# The seed is now real cargo. A rejected route must leave it with
		# this worker and release both claims without charging the plot.
		cycle.fail(UNAVAILABLE, false)
		return
	if storage.is_empty():
		cycle.scheduler.call("release", str(trip.get("ground_pickup", "")), cycle.id)
	cycle.jobs.assignments[cycle.id] = next


func _continue_to_plot(cycle: Cycle, settings: Object, next: Dictionary, plantable: Callable) -> bool:
	var plot: Vector2i = next.tile
	var state: int = _state.call(plot)
	var eligible := state == Grid.EXPLORED or (state == Grid.VISIBLE and bool(plantable.call(plot)))
	if not settings.farm_marks.has(plot) or not eligible \
			or settings.farm_pause_active(plot, WorkSettings.FARM_PAUSE_SOW) \
			or settings.job_priority(cycle.id, WorkSettings.JOB_FORAGING) <= 0:
		return false
	var here: Vector2i = cycle.worker.call("world_tile")
	var plan := _routes.adjacent(here, plot, WorkRoutes.WORK_APPROACH_PROBES, _move_budget)
	if not plan.get("ok", false):
		return false
	var goal: Vector2i = plan.goal
	return bool(cycle.worker.call("command_work_path", plan.path, Grid.tile_center_world(goal),
		goal, next.work_kind, plot, "", "", _move_budget, "auto"))


## Report manual success for scene feedback. Automatic completion leaves
## a work note and releases the dispatcher's assignment.
func sow(cycle: Cycle, settings: Object, ground: Object, now: Callable,
		can_sow: Callable, redraw: Callable) -> bool:
	var tile := cycle.tile
	var automatic := str(cycle.worker.get("work_source")) == "auto"
	if automatic and (settings.sowing_paused or settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_SOW)):
		_stop_paused(cycle, cycle.jobs.key_of(cycle.worker))
		return false
	_refresh.call()
	var key: String = plot_key(tile)
	if not automatic and cycle.jobs.manual_farm_seed_fetches.has(cycle.id) and not settings.farm_marks.has(tile):
		cycle.fail("Planting ground changed", false)
		cycle.release_manual()
		return false
	var permitted: bool
	if automatic:
		permitted = settings.farm_marks.has(tile) and cycle.jobs.key_of(cycle.worker) == key \
			and settings.job_priority(cycle.id, WorkSettings.JOB_FORAGING) > 0
	else:
		permitted = str(cycle.jobs.manual_claims.get(cycle.id, "")) == key
	if not permitted or cycle.scheduler.owner_of(key) != cycle.id or not can_sow.call(cycle.id, tile) \
			or not Cycle.adjacent(cycle.worker.call("world_tile"), tile):
		cycle.fail("Unsuitable planting ground or no carried berries")
		return false
	var removed: Dictionary = cycle.colony.call("remove_cargo", cycle.id, 1)
	if not bool(removed.get("ok", false)):
		cycle.fail("No carried berries")
		return false
	var planted: Dictionary = ground.call("sow_berry", tile, now.call())
	if not bool(planted.get("ok", false)):
		cycle.colony.call("add_cargo", cycle.id, Food.FOOD_ITEM_ID, 1)
		cycle.fail(str(planted.get("reason", "Unsuitable planting ground")))
		return false
	if not automatic:
		settings.berry_marks[tile] = true
	settings.modified = true
	redraw.call()
	_cargo_changed.call()
	_refresh.call()
	cycle.worker.call("cancel_work")
	if automatic:
		cycle.release_auto("Berry bush planted")
	else:
		cycle.release_manual()
	return not automatic
