extends RefCounted

## Ground inputs keep two claims until an exact pickup succeeds. The workshop
## claim then follows the cargo. A refused pickup must never start the next leg.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Routes := preload("res://scripts/world/work_routes.gd")
const ProductionExecution := preload("res://scripts/world/production_execution.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Buildings := preload("res://scripts/world/building_types.gd")

var _routes: Routes
var _budget: int
var _refresh: Callable
var _log_available: Callable
var _ore_matches: Callable
var _ingredient_available: Callable
var _ground_count: Callable
var _pickup: Callable
var _meal_block: Callable


func _init(routes: Routes, budget: int, refresh: Callable, log_available: Callable,
		ore_matches: Callable, ingredient_available: Callable, ground_count: Callable,
		pickup: Callable, meal_block: Callable) -> void:
	_routes = routes
	_budget = budget
	_refresh = refresh
	_log_available = log_available
	_ore_matches = ore_matches
	_ingredient_available = ingredient_available
	_ground_count = ground_count
	_pickup = pickup
	_meal_block = meal_block


## Deliberately only the existing one-batch berry stove. A player's cargo or
## the usual warehouse offer has already had its chance before this fallback.
static func berry_recipe(colony: Object, workshop: String, item: String, count: int) -> bool:
	return item == Food.FOOD_ITEM_ID and count > 0 \
		and count == Recipes.input_count(Recipes.RECIPE_BERRY_MEAL) \
		and colony.call("production_recipe_of", workshop) == Recipes.RECIPE_BERRY_MEAL \
		and colony.call("get_building", workshop).get("type") == Buildings.TYPE_WOOD_COOKSTOVE


## A finite alternate recipe or the explicit meat reserve may use its declared
## marked buffer; finite edible authored crops keep their existing path. This does not grant
## the ingredient itself nutrition or changes the ordinary berry recipe.
func alternate_recipe(colony: Object, workshop: String, item: String, count: int) -> bool:
	if count != 1 or not Items.is_valid_id(item) or not bool(colony.call("production_enabled", workshop)) \
			or colony.call("get_building", workshop).get("type") != Buildings.TYPE_WOOD_COOKSTOVE:
		return false
	var recipe := str(colony.call("production_recipe_of", workshop))
	if int(colony.call("production_remaining", workshop)) <= 0 and not (
			recipe == Recipes.RECIPE_MEAT_MEAL and bool(colony.call("meal_reserve", workshop))
			and str(_meal_block.call(workshop)).is_empty()):
		return false
	var edible_crop := item.begins_with("crop.") and Food.restore_for(item) > 0.0
	return (edible_crop or Recipes.accepts_marked_stockpile_input(recipe)) \
		and Recipes.is_alternate_for(recipe, Buildings.TYPE_WOOD_COOKSTOVE) \
		and Recipes.input_item(recipe) == item and Recipes.input_count(recipe) == count \
		and Recipes.output_item(recipe) == Food.MEAL_ITEM_ID


## Ore permission comes from the same recipe flag as other marked inputs.
## Only a whole finite batch on the existing smelter may use this fallback.
static func smelting_recipe(colony: Object, workshop: String, item: String, count: int) -> bool:
	if count != 2 or item not in [Items.ID_IRON_ORE, Items.ID_COPPER_ORE] \
			or not bool(colony.call("production_enabled", workshop)) or int(colony.call("production_remaining", workshop)) <= 0 \
			or str(colony.call("get_building", workshop).get("type", "")) != Buildings.TYPE_IRON_SMELTER:
		return false
	var recipe := str(colony.call("production_recipe_of", workshop))
	return Recipes.accepts_marked_stockpile_input(recipe) and Recipes.input_item(recipe) == item \
		and Recipes.input_count(recipe) == count


func take(cycle: Cycle, workshop: String, here: Vector2i, trip: Dictionary,
		order_active: Callable, retry_tiles: Dictionary) -> Dictionary:
	var key := Cycle.pickup_key(cycle.tile)
	var cargo: Dictionary
	if bool(trip.get("stockpile_plank_source", false)):
		cargo = _plank(cycle, workshop, here, key, trip)
	elif bool(trip.get("smelter_stockpile", false)):
		cargo = _ore(cycle, workshop, here, key, trip)
	else:
		cargo = _marked(cycle, workshop, here, key, trip, order_active)
	if cargo.is_empty():
		return {}
	cycle.scheduler.call("release", key, cycle.id)
	if cargo.get("forget_retry", false):
		retry_tiles.erase(workshop)
	trip.erase("ground_pickup")
	trip.erase("reserved")
	return cargo


static func _at_source(cycle: Cycle, here: Vector2i, key: String, trip: Dictionary) -> bool:
	return here == cycle.tile and trip.get("tile") == cycle.tile and trip.get("ground_pickup") == key


func _plank(cycle: Cycle, workshop: String, here: Vector2i, key: String, trip: Dictionary) -> Dictionary:
	var loose := bool(trip.get("loose_plank_source", false))
	var destination: Vector2i = cycle.colony.call("building_interact_tile", workshop)
	var valid_source: bool = _log_available.call(workshop, destination, cycle.tile, loose)
	if not _at_source(cycle, here, key, trip) or int(trip.get("reserved", 0)) != 1 \
			or (int(trip.get("selected_plank_ticket", 0)) <= 0 and (not bool(trip.get("shared_stockpile_plank", false)) \
				or int(cycle.colony.call("production_remaining", workshop)) <= 0)) \
			or cycle.scheduler.owner_of(key) != cycle.id or cycle.scheduler.owner_of("produce:" + workshop) != cycle.id \
			or not cycle.colony.call("is_complete", workshop) or not cycle.colony.call("production_enabled", workshop) \
			or str(cycle.colony.call("production_recipe_of", workshop)) != Recipes.RECIPE_PLANK \
			or not valid_source \
			or not (cycle.colony.call("cargo_of", cycle.id) as Dictionary).is_empty():
		var reason := cycle.tr("Nearby workshop log is no longer available") if loose else "stockpile log pickup is no longer available"
		cycle.fail(reason, false)
		return {}
	var result: Dictionary = _pickup.call(cycle.id, cycle.tile, 1, Items.ID_WOOD_LOG)
	if not bool(result.get("ok", false)):
		cycle.fail("stockpile log pickup was refused", false)
		return {}
	return {"item": Items.ID_WOOD_LOG, "count": 1}


func _ore(cycle: Cycle, workshop: String, here: Vector2i, key: String, trip: Dictionary) -> Dictionary:
	var fixed: Dictionary = trip.get("named_iron", {})
	var item := str(trip.get("item", ""))
	var count := int(trip.get("reserved", 0))
	var refused := cycle.tr("The stockpile or smelting order changed. Open the menu again.")
	_refresh.call()
	var recipe := str(fixed.get("recipe", ""))
	if not _at_source(cycle, here, key, trip) or cycle.scheduler.owner_of(key) != cycle.id \
			or not ProductionExecution.iron_input_valid(cycle.colony, cycle.scheduler, fixed, cycle.id, workshop) \
			or item != Recipes.input_item(recipe) or count <= 0 or count != Recipes.input_count(recipe) \
			or not _ore_matches.call(cycle.tile, item, trip.get("ground_stacks", [])) \
			or _ground_count.call(cycle.tile, item) < count:
		cycle.fail(refused, false)
		return {}
	var goal: Vector2i = cycle.colony.call("building_interact_tile", workshop)
	if not bool(_routes.direct(here, goal, _budget).get("ok", false)):
		cycle.fail("site no longer reachable", false)
		return {}
	var taken: Dictionary = _pickup.call(cycle.id, cycle.tile, count, item)
	if not bool(taken.get("ok", false)) or int(taken.get("taken", 0)) != count:
		cycle.fail(refused, false)
		return {}
	var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	fixed["carried"] = int(cargo.get("count", 0))
	fixed["cargo_id"] = str(cargo.get("cargo_id", ""))
	return {"item": item, "count": count}


func _marked(cycle: Cycle, workshop: String, here: Vector2i, key: String, trip: Dictionary,
		order_active: Callable) -> Dictionary:
	var count := int(trip.get("reserved", 0))
	var authored := str(trip.get("marked_input_recipe", ""))
	var item := str(trip.get("marked_input_item", Food.FOOD_ITEM_ID))
	var named_farm := bool(trip.get("named_farm_berries", false))
	if named_farm or not authored.is_empty():
		_refresh.call()
	var allowed: bool = _ingredient_available.call(cycle.tile, cycle.id, named_farm, item, not authored.is_empty())
	var recipe_ok := berry_recipe(cycle.colony, workshop, item, count) if authored.is_empty() else (
		str(cycle.colony.call("production_recipe_of", workshop)) == authored
		and (alternate_recipe(cycle.colony, workshop, item, count) or smelting_recipe(cycle.colony, workshop, item, count)))
	if not _at_source(cycle, here, key, trip) or trip.get("key") != "produce:%s" % workshop \
			or cycle.scheduler.owner_of(key) != cycle.id or not cycle.colony.call("is_complete", workshop) \
			or not order_active.call(workshop, cycle.id) or not recipe_ok or _meal_block.call(workshop) != "" \
			or not (cycle.colony.call("cargo_of", cycle.id) as Dictionary).is_empty() \
			or not allowed or _ground_count.call(cycle.tile, item) < count:
		cycle.fail("marked workshop ingredient is no longer available", false)
		return {}
	var result: Dictionary = _pickup.call(cycle.id, cycle.tile, count, item)
	if not result.get("ok", false) or int(result.get("taken", 0)) != count:
		cycle.fail("marked workshop input pickup was refused", false)
		return {}
	return {"item": item, "count": count, "forget_retry": not named_farm and not bool(trip.get("selected_meal", false))}
