extends RefCounted

## Resolve one arrival at a ground stack. Reservation and intake checks run
## against the current ledgers immediately before the physical transfer.
const Grid := preload("res://scripts/world/exploration_state.gd")
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const StorageWork := preload("res://scripts/world/storage_work.gd")
const StockpileWork := preload("res://scripts/world/stockpile_work.gd")
const TimberPickup := preload("res://scripts/world/timber_pickup.gd")

var _stores: StorageWork
var _piles: StockpileWork
var _timber: TimberPickup
var _pickup: Callable
var _ingredient_valid: Callable
var _stacks: Callable


func _init(stores: StorageWork, piles: StockpileWork, timber: TimberPickup,
		pickup: Callable, ingredient_valid: Callable, stacks: Callable) -> void:
	_stores = stores
	_piles = piles
	_timber = timber
	_pickup = pickup
	_ingredient_valid = ingredient_valid
	_stacks = stacks


## A precise pickup must still fit a single selected worker. Ingot orders
## historically check the accepted quantity. Meals also require an OK gate.
func exact_refusal(colony: Object, id: String, selected: Array, item: String, available: int) -> Dictionary:
	var meal := item == Food.MEAL_ITEM_ID
	if colony == null or selected != [id] or available <= 0 or (not meal and not colony.call("is_alive", id)):
		return {"ok": false, "error": tr("Cooked meal is no longer available") if meal
			else tr("Pickup order changed. Open the menu again.")}
	var capacity: Dictionary = colony.call("can_accept_cargo", id, item, 1)
	if int(capacity.get("accepted", 0)) < 1 or (meal and not capacity.get("ok", false)):
		return {"ok": false, "error": str(capacity.get("error", "cargo refused"))}
	return {}


## The scene has validated the offer and route and detached automatic work.
## Never retain a pickup claim if the worker refuses the path.
static func start_manual(cycle: Cycle, plan: Dictionary, budget: int, meal: bool, ingots: bool,
		ingredient: Dictionary) -> Dictionary:
	var goal: Vector2i = plan.get("goal", cycle.tile)
	if not cycle.jobs.claim_manual(cycle.colony, cycle.scheduler, cycle.id, Cycle.pickup_key(cycle.tile)):
		cycle.note("target already ordered by another colonist")
		return {"ok": false, "error": "another colonist already claimed this stack"}
	if not cycle.worker.call("command_work_path", plan.get("path", []), Grid.tile_center_world(goal),
			goal, "pickup", cycle.tile, "", Items.ID_IRON_INGOT if ingots else "", budget, "manual"):
		cycle.release_manual()
		return {"ok": false, "error": "pickup path was refused"}
	if meal:
		cycle.jobs.manual_meal_pickups[cycle.id] = cycle.tile
	if not ingredient.is_empty():
		cycle.jobs.manual_ingredient_pickups[cycle.id] = ingredient.duplicate(true)
	return {"ok": true, "error": ""}


func arrive(cycle: Cycle, settings: Object, batch_enabled: bool) -> void:
	var here: Vector2i = cycle.worker.call("world_tile")
	if here != cycle.tile and not Cycle.adjacent(here, cycle.tile):
		cycle.fail("not standing at the item stack")
		return
	if str(cycle.worker.get("work_source")) == "auto":
		_auto(cycle, settings, here, batch_enabled)
		return
	if cycle.manual():
		if str(cycle.worker.get("work_tech")) == Items.ID_IRON_INGOT:
			if not _owns_source(cycle):
				cycle.fail("pickup reservation changed", false)
				return
			_take_reserved(cycle, Items.ID_IRON_INGOT, Items.CARRY_CAPACITY)
			return
		if cycle.jobs.manual_ingredient_pickups.has(cycle.id):
			_ingredient(cycle, cycle.jobs.manual_ingredient_pickups[cycle.id])
			return
		if cycle.jobs.manual_meal_pickups.has(cycle.id):
			if cycle.jobs.manual_meal_pickups[cycle.id] != cycle.tile or not _owns_source(cycle):
				cycle.fail("pickup reservation changed", false)
				cycle.release_manual()
				return
			_take_reserved(cycle, Food.MEAL_ITEM_ID, 1, true)
			return
	_transfer(cycle, Items.CARRY_CAPACITY, "", false, false, batch_enabled)


static func _owns_source(cycle: Cycle) -> bool:
	var key := Cycle.pickup_key(cycle.tile)
	return cycle.scheduler != null and str(cycle.jobs.manual_claims.get(cycle.id, "")) == key \
		and cycle.scheduler.owner_of(key) == cycle.id


func _ingredient(cycle: Cycle, offer: Dictionary) -> void:
	var item: String = offer.item
	var count: int = offer.count
	if offer.tile != cycle.tile or not _owns_source(cycle) \
			or not _ingredient_valid.call(cycle.tile, cycle.id, item, count, bool(offer.get("material", false))) \
			or _stacks.call(cycle.tile, item) != offer.stacks:
		cycle.fail("pickup reservation changed", false)
		cycle.release_manual()
		return
	_take_reserved(cycle, item, count)


func _take_reserved(cycle: Cycle, item: String, count: int, meal := false) -> void:
	var taken: Dictionary = _pickup.call(cycle.id, cycle.tile, count, item)
	if bool(taken.get("ok", false)):
		cycle.worker.call("cancel_work")
	elif meal and bool(taken.get("source_missing", false)):
		cycle.fail(cycle.tr("Cooked meal is no longer available"), false)
	else:
		cycle.fail(str(taken.get("error", "cargo refused")), false)
	cycle.release_manual()


func _auto(cycle: Cycle, settings: Object, here: Vector2i, batch_enabled: bool) -> void:
	var tile := cycle.tile
	var assignment := cycle.assignment()
	var item := str(assignment.get("item", ""))
	if not Items.is_valid_id(item):
		cycle.fail("pickup reservation has no item type", false)
		return
	if batch_enabled and item == Items.ID_WOOD_LOG:
		if assignment.has("wood_batch_source"):
			_timber.finish(cycle, assignment, _pickup)
			return
		if TimberPickup.reserved_by_other(cycle.scheduler, cycle.jobs.assignments, tile, cycle.id):
			cycle.fail("timber pile reserved for another worker", false)
			return
	# A blueprint needs only the remainder of its bill. The surplus can
	# block subsequent work if there is no compatible stockpile.
	var key: String = str(assignment.get("key", ""))
	var max_pickup: int = Items.CARRY_CAPACITY
	var stockpile_request := assignment.has("stockpile_destination")
	if stockpile_request:
		max_pickup = mini(max_pickup, _piles.room(settings, assignment.stockpile_destination, item))
		if max_pickup <= 0 or not _piles.can_take_source(settings, cycle.scheduler, tile, item) \
				or (item != Items.ID_WOOD_LOG and cycle.scheduler.owner_of(Cycle.pickup_key(tile)) != cycle.id):
			cycle.fail("stockpile no longer accepts this pickup", false)
			return
	if key.begins_with("haulstore:") and StockpileWork.allowed(item) and _piles.holds_source(settings, tile):
		cycle.fail("item is already stocked", false)
		return
	var site_request := key.begins_with("haul:")
	var food_store_request := false
	if key.begins_with("haulstore:"):
		max_pickup = _stores.pickup_limit(cycle, here, item, max_pickup)
		if max_pickup <= 0:
			return
		food_store_request = Food.restore_for(item) > 0.0
	if site_request:
		max_pickup = _blueprint_limit(cycle, assignment, max_pickup)
		if max_pickup <= 0:
			return
	_transfer(cycle, max_pickup, item, site_request, stockpile_request or food_store_request, batch_enabled)


static func _blueprint_limit(cycle: Cycle, assignment: Dictionary, max_pickup: int) -> int:
	var tile := cycle.tile
	var key := str(assignment.get("key", ""))
	var item := str(assignment.item)
	if assignment.has("ground_pickup") and str(cycle.scheduler.call("owner_of", Cycle.pickup_key(tile))) != cycle.id:
		cycle.fail("blueprint pickup reservation changed", false)
		return 0
	var site: String = str(cycle.worker.get("work_building_id"))
	if (cycle.colony == null or key != "haul:%s:pickup:%s" % [site, item]
			or str(cycle.colony.call("building_state", site)) != Colony.STATE_BLUEPRINT):
		cycle.fail("construction pickup no longer matches a blueprint", false)
		return 0
	var missing: Dictionary = cycle.colony.call("missing_materials", site)
	max_pickup = mini(max_pickup, int(missing.get(item, 0)))
	if max_pickup <= 0:
		cycle.fail("construction no longer needs this item", false)
		return 0
	return max_pickup


func _transfer(cycle: Cycle, max_pickup: int, item: String, site_request: bool,
		release_auto: bool, batch_enabled: bool) -> void:
	var tile := cycle.tile
	var result: Dictionary = _pickup.call(cycle.id, tile, max_pickup, item)
	if not bool(result.get("ok", false)):
		# A picked-over tile is transient. Let the same order try another source.
		cycle.fail("pickup failed: " + str(result.get("error", "")),
			not bool(result.get("source_missing", false)))
		return
	# One pickup for the room we checked. Repeating this same work cycle
	# against the original free capacity could overfill our carried load.
	if release_auto:
		cycle.worker.call("cancel_work")
		cycle.release_auto()
		return
	if batch_enabled and item == Items.ID_WOOD_LOG and int(result.get("remaining", 0)) == 0 \
			and str(cycle.worker.get("work_source")) == "auto" and _timber.start(cycle):
		return
	if site_request or int(result.get("remaining", 0)) <= 0:
		cycle.worker.call("cancel_work")
		cycle.release_manual()
		return
	var gate: Dictionary = cycle.colony.call("can_accept_cargo", cycle.id, str(result.get("type_id", "")), 1)
	if not bool(gate.get("ok", false)):
		cycle.worker.call("cancel_work")
		cycle.release_manual()
		cycle.note("carrying capacity full")
