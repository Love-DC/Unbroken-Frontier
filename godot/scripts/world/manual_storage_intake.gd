extends RefCounted

## Manual intake only. Building IDs, actor/cargo identities, and facts from the
## storage ledger are supplied by the caller. No routing, selection, storage
## mutation or automatic intake policy belongs to this rule.
enum Kind { UNKNOWN, FOOD, WOOD, MINERAL, REINFORCED, AUTHORED }

const FOOD := "store_carried_food"
const WOOD := "store_carried_wood"
const ORE := "store_carried_ore"
const AUTHORED := "store_carried_authored"
const ACTIONS := [FOOD, WOOD, ORE, AUTHORED]


static func is_wood_storage(type_id: String, identifiers: Dictionary) -> bool:
	return type_id in identifiers.wood_kinds


static func kind_for(type_id: String, authored_storage: bool, identifiers: Dictionary) -> int:
	if authored_storage:
		return Kind.AUTHORED
	if is_wood_storage(type_id, identifiers):
		return Kind.WOOD
	if type_id == identifiers.food_kind:
		return Kind.FOOD
	if type_id == identifiers.mineral_kind:
		return Kind.MINERAL
	if type_id == identifiers.reinforced_kind:
		return Kind.REINFORCED
	return Kind.UNKNOWN


static func action_for(kind: int) -> String:
	match kind:
		Kind.FOOD:
			return FOOD
		Kind.WOOD:
			return WOOD
		Kind.MINERAL, Kind.REINFORCED:
			return ORE
		Kind.AUTHORED:
			return AUTHORED
	return ""


## These are manual-only restrictions on normalized type and cargo facts.
## The caller must still obtain can_accept_storage from the real ledger.
static func policy_allows(kind: int, item: String, intake_paused: bool, wood_allowed: bool, identifiers: Dictionary) -> bool:
	match kind:
		Kind.FOOD:
			return not intake_paused and item in identifiers.food_cargo
		Kind.WOOD:
			# This is the player-selected intake mode, not item compatibility.
			# Only the existing storage ledger decides which items this crate accepts.
			return wood_allowed
		Kind.REINFORCED:
			return item in identifiers.direct_ingots
		Kind.MINERAL, Kind.AUTHORED:
			return true
	return false


static func snapshot(action: String, building_id: String, actor_id: String, cargo: Dictionary, gate: Dictionary) -> Dictionary:
	var count := int(gate.get("accepted", 0))
	if not bool(gate.get("ok", false)) or count <= 0:
		return {}
	var identity := _delivery_identity(action, building_id, actor_id, cargo)
	if not identity.is_empty():
		identity["count"] = count
	return identity


static func _delivery_identity(action: String, building_id: String, actor_id: String, cargo: Dictionary) -> Dictionary:
	var cargo_id := str(cargo.get("cargo_id", ""))
	if action.is_empty() or building_id.is_empty() or actor_id.is_empty() or cargo_id.is_empty():
		return {}
	return {"id": action, "building_id": building_id, "actor_id": actor_id,
		"item": str(cargo.get("item_type_id", "")), "cargo_id": cargo_id,
		"carried": int(cargo.get("count", 0))}


static func _same_delivery(order: Dictionary, live: Dictionary) -> bool:
	return not order.is_empty() and not live.is_empty() \
		and order.get("id") == live.get("id") and order.get("building_id") == live.get("building_id") \
		and order.get("actor_id") == live.get("actor_id") and order.get("cargo_id") == live.get("cargo_id") \
		and order.get("item") == live.get("item")


static func matches_click(order: Dictionary, live: Dictionary) -> bool:
	return _same_delivery(order, live) and order.get("carried") == live.get("carried") \
		and order.get("count") == live.get("count")


## Validate the assigned delivery without asking the ledger about capacity.
## The common arrival command applies the current capacity after this limit.
static func arrival_request(order: Dictionary, action: String, building_id: String,
		actor_id: String, cargo: Dictionary) -> int:
	var live := _delivery_identity(action, building_id, actor_id, cargo)
	return mini(_arrival_limit(order, live), int(cargo.get("count", 0)))


static func _arrival_limit(order: Dictionary, live: Dictionary) -> int:
	if not _same_delivery(order, live):
		return 0
	# Existing food deliveries can accept a partial load; other manual delivery
	# kinds require the quantity still carried to match the assigned load.
	if order.get("id") != FOOD and order.get("carried") != live.get("carried"):
		return 0
	return int(order.get("count", 0))
