extends RefCounted

## Resolve the actual destination on arrival. A storage blueprint accepts
## construction materials until it is finished. A stockpile is a tile.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const StockpileWork := preload("res://scripts/world/stockpile_work.gd")
const StorageWork := preload("res://scripts/world/storage_work.gd")
const SiteWork := preload("res://scripts/world/site_work.gd")

var _stores: StorageWork
var _piles: StockpileWork
var _refresh: Callable
var _visible: Callable
var _cargo_changed: Callable


func _init(stores: StorageWork, piles: StockpileWork, refresh: Callable,
		visible: Callable, cargo_changed: Callable) -> void:
	_stores = stores
	_piles = piles
	_refresh = refresh
	_visible = visible
	_cargo_changed = cargo_changed


func hand_delivery(colony: Object, building_id: String, actor_id: String) -> Dictionary:
	if colony == null or actor_id.is_empty() or not bool(colony.call("is_alive", actor_id)):
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if str(record.get("state", "")) != "blueprint" or not _visible.call(record):
		return {}
	var cargo: Dictionary = colony.call("cargo_of", actor_id)
	var item := str(cargo.get("item_type_id", ""))
	var cargo_id := str(cargo.get("cargo_id", ""))
	var missing: Dictionary = colony.call("missing_materials", building_id)
	var count := mini(int(cargo.get("count", 0)), int(missing.get(item, 0)))
	if count <= 0 or cargo_id.is_empty():
		return {}
	return {"building_id": building_id, "actor_id": actor_id, "item": item,
		"cargo_id": cargo_id, "count": count}


func deliver(cycle: Cycle, settings: Object, paused: Callable) -> void:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return
	var assignment := cycle.assignment()
	if str(cycle.worker.get("work_source")) == "auto" and assignment.has("stockpile_destination"):
		_piles.deliver(cycle, settings, assignment)
		return
	var building_id: String = str(cycle.worker.get("work_building_id"))
	if building_id == "":
		cycle.fail("haul target lost its site")
		return
	var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	if cargo.is_empty():
		cycle.fail("nothing to deliver")
		return
	var item: String = str(cargo.get("item_type_id", ""))
	var carried: int = int(cargo.get("count", 0))
	var manual := str(cycle.worker.get("work_source")) == "manual"
	if manual:
		var order: Dictionary = cycle.jobs.manual_blueprint_deliveries.get(cycle.id, {})
		_refresh.call()
		var live := hand_delivery(cycle.colony, building_id, cycle.id)
		if str(order.get("building_id", "")) != building_id or live.is_empty() \
				or str(order.get("cargo_id", "")) != str(live.get("cargo_id", "")):
			cycle.fail(cycle.tr("Materials or blueprint changed. Open the menu again."), false)
			return
		carried = mini(carried, int(order.get("count", 0)))
	if not _confirmed(cycle, assignment, building_id, cargo, item, carried):
		cycle.fail(cycle.tr("Materials or blueprint changed. Open the menu again."), false)
		return
	if cycle.colony.call("is_storage_building", building_id) and cycle.colony.call("is_complete", building_id):
		_stores.deposit(cycle, building_id, item, carried)
		return
	SiteWork.deliver(cycle, building_id, item, carried, manual, paused, _cargo_changed)


func _confirmed(cycle: Cycle, assignment: Dictionary, site: String, cargo: Dictionary,
		item: String, carried: int) -> bool:
	var fixed: Dictionary = assignment.get("fixed_blueprint_logs", {})
	if fixed.is_empty():
		return true
	if str(fixed.actor_id) != cycle.id or str(fixed.building) != site \
			or str(cycle.colony.call("building_state", site)) != "blueprint" \
			or item != str(fixed.item) or carried != int(fixed.count):
		return false
	if fixed.has("ground_tile") and (str(fixed.get("cargo_id", "")) != str(cargo.get("cargo_id", "")) \
			or not _visible.call(cycle.colony.call("get_building", site))):
		return false
	return str(cycle.scheduler.call("owner_of", str(assignment.get("key", "")))) == cycle.id \
		and int((cycle.colony.call("missing_materials", site) as Dictionary).get(item, 0)) >= carried


func fetch_named(cycle: Cycle, source: Object, sight: Callable, count_at: Callable,
		route: Callable, pickup: Callable, move_budget: int) -> void:
	var tile := cycle.tile
	var trip := cycle.assignment()
	var site := str(cycle.worker.get("work_building_id"))
	var fixed: Dictionary = trip.get("fixed_blueprint_logs", {})
	var item := str(fixed.get("item", ""))
	var key := str(trip.get("key", ""))
	var ground := Cycle.pickup_key(tile)
	var count := int(fixed.get("count", 0))
	var failed := cycle.tr("Materials or blueprint changed. Open the menu again.")
	if item not in [Items.ID_WOOD_LOG, Items.ID_WOOD_PLANK] \
			or cycle.scheduler == null or cycle.colony == null or source == null or not sight.is_valid() or count <= 0:
		cycle.fail(failed, false)
		return
	_refresh.call()
	var record: Dictionary = cycle.colony.call("get_building", site)
	var missing: Dictionary = cycle.colony.call("missing_materials", site)
	if cycle.worker.call("world_tile") != tile or sight.call(tile) != Grid.VISIBLE \
			or fixed.get("ground_tile") != tile or str(fixed.get("actor_id", "")) != cycle.id \
			or str(fixed.get("building", "")) != site or str(record.get("state", "")) != "blueprint" \
			or not _visible.call(record) or int(missing.get(item, 0)) < count \
			or key != "haul:%s:pickup:%s" % [site, item] or cycle.scheduler.owner_of(key) != cycle.id \
			or cycle.scheduler.owner_of(ground) != cycle.id or not (cycle.colony.call("cargo_of", cycle.id) as Dictionary).is_empty():
		cycle.fail(failed, false)
		return
	var captured: Dictionary = source.call("capture_ground_items_at", tile, item)
	var goal: Vector2i = cycle.colony.call("building_interact_tile", site)
	if not bool(captured.get("ok", false)) or captured.get("stacks", []) != fixed.get("ground_stacks", []) \
			or count_at.call(tile, item) < count or sight.call(goal) != Grid.VISIBLE:
		cycle.fail(failed, false)
		return
	var plan: Dictionary = route.call(tile, goal)
	if not bool(plan.get("ok", false)):
		cycle.fail("site no longer reachable", false)
		return
	var picked: Dictionary = pickup.call(cycle.id, tile, count, item)
	if not bool(picked.get("ok", false)) or int(picked.get("taken", 0)) != count:
		cycle.fail(failed, false)
		return
	fixed["cargo_id"] = str(cycle.colony.call("cargo_id_of", cycle.id))
	cycle.scheduler.call("release", ground, cycle.id)
	if not bool(cycle.worker.call("command_work_path", plan.path, Grid.tile_center_world(goal),
			goal, "haul", goal, site, "", move_budget, "auto")):
		cycle.fail("delivery interrupted", false)
