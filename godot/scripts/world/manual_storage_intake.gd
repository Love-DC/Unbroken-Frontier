extends RefCounted

## Manual intake only. Building IDs, actor/cargo identities, and facts from the
## storage ledger are supplied by the caller. No routing, selection, storage
## mutation or automatic intake policy belongs to this rule.
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const FoodConfig := preload("res://scripts/world/food_config.gd")

const FOOD := "store_carried_food"
const WOOD := "store_carried_wood"
const ORE := "store_carried_ore"
const AUTHORED := "store_carried_authored"
const ACTIONS := [FOOD, WOOD, ORE, AUTHORED]


static func is_builtin_wood_storage(type_id: String) -> bool:
	return type_id in [Buildings.TYPE_WOOD_STORAGE, Buildings.TYPE_WOOD_STOREHOUSE]


static func action_for(type_id: String, authored_storage: bool) -> String:
	if authored_storage:
		return AUTHORED
	if is_builtin_wood_storage(type_id):
		return WOOD
	match type_id:
		Buildings.TYPE_MINERAL_DEPOT, Buildings.TYPE_REINFORCED_STOREHOUSE:
			return ORE
		Buildings.TYPE_WOOD_FOOD_BIN:
			return FOOD
	return ""


## This is not a second acceptance table. These are existing manual-only
## restrictions; the caller must still obtain can_accept_storage from the ledger.
static func policy_allows(action: String, type_id: String, item: String, intake_paused: bool, wood_allowed: bool) -> bool:
	match action:
		FOOD:
			return not intake_paused and item in [FoodConfig.FOOD_ITEM_ID, FoodConfig.MEAL_ITEM_ID, Items.ID_FOOD_RAW_MEAT]
		WOOD:
			return wood_allowed and item in [Items.ID_WOOD_LOG, Items.ID_WOOD_PLANK]
		ORE:
			return type_id != Buildings.TYPE_REINFORCED_STOREHOUSE or item == Items.ID_IRON_INGOT
		AUTHORED:
			return true
	return false


static func snapshot(action: String, building_id: String, actor_id: String, cargo: Dictionary, gate: Dictionary) -> Dictionary:
	var cargo_id := str(cargo.get("cargo_id", ""))
	var count := int(gate.get("accepted", 0))
	if action.is_empty() or building_id.is_empty() or actor_id.is_empty() or cargo_id.is_empty() \
			or not bool(gate.get("ok", false)) or count <= 0:
		return {}
	return {"id": action, "building_id": building_id, "actor_id": actor_id,
		"item": str(cargo.get("item_type_id", "")), "cargo_id": cargo_id,
		"carried": int(cargo.get("count", 0)), "count": count}


static func _same_delivery(order: Dictionary, live: Dictionary) -> bool:
	return not order.is_empty() and not live.is_empty() \
		and order.get("id") == live.get("id") and order.get("building_id") == live.get("building_id") \
		and order.get("actor_id") == live.get("actor_id") and order.get("cargo_id") == live.get("cargo_id") \
		and order.get("item") == live.get("item")


static func matches_click(order: Dictionary, live: Dictionary) -> bool:
	return _same_delivery(order, live) and order.get("carried") == live.get("carried") \
		and order.get("count") == live.get("count")


static func arrival_count(order: Dictionary, live: Dictionary) -> int:
	if not _same_delivery(order, live):
		return 0
	# Existing food deliveries can accept a partial load; other manual delivery
	# kinds require the quantity still carried to match the assigned load.
	if order.get("id") != FOOD and order.get("carried") != live.get("carried"):
		return 0
	return mini(int(order.get("count", 0)), int(live.get("count", 0)))
