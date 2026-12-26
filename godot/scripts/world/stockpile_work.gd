extends RefCounted

## Ground stockpiles reserve a destination and one item kind. Read the
## current settings and physical stacks again on both legs of the haul.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const FoodSearch := preload("res://scripts/world/food_search.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")

var _state: Callable
var _ground: Callable
var _stacks: Callable
var _drop: Callable
var _item_name: Callable


func _init(state: Callable, legal_ground: Callable, stacks: Callable, drop: Callable, item_name: Callable) -> void:
	_state = state
	_ground = legal_ground
	_stacks = stacks
	_drop = drop
	_item_name = item_name


static func allowed(item: String) -> bool:
	return item in [Items.ID_WOOD_LOG, Items.ID_FOOD_RAW_MEAT] \
		or (item != Food.MEAL_ITEM_ID and Food.restore_for(item) > 0.0)


func holds_source(settings: Object, tile: Vector2i) -> bool:
	return settings.stockpile_tiles.has(tile) and (
		_state.call(tile) != Grid.VISIBLE or _ground.call(tile))


func intake(settings: Object, tile: Vector2i) -> Dictionary:
	if not settings.stockpile_tiles.has(tile) or not _ground.call(tile):
		return {}
	var info: Dictionary = _stacks.call(tile)
	if not bool(info.get("available", false)):
		return {}
	var item := Items.ID_WOOD_LOG if settings.stockpile_requires_wood(tile) else ""
	var count := 0
	for stack: Dictionary in info.get("items", []):
		var kind := str(stack.get("item_type_id", ""))
		if not allowed(kind) or (item != "" and item != kind):
			return {}
		item = kind
		count += int(stack.get("count", 0))
	return {"item": item, "room": maxi(0, Items.MAX_STACK_COUNT - count)}


func room(settings: Object, tile: Vector2i, item: String) -> int:
	var capacity := intake(settings, tile)
	if not allowed(item) or capacity.is_empty() or capacity.item not in ["", item]:
		return 0
	return int(capacity.room)


func can_take_source(settings: Object, scheduler: Object, tile: Vector2i, item: String) -> bool:
	return _state.call(tile) == Grid.VISIBLE and not holds_source(settings, tile) \
		and (Food.restore_for(item) <= 0.0 or scheduler.owner_of(FoodSearch.target_key(tile)) == "")


func deliver(cycle: Cycle, settings: Object, assignment: Dictionary) -> void:
	var tile := cycle.tile
	var cargo: Dictionary = cycle.colony.call("cargo_of", cycle.id)
	var count := int(cargo.get("count", 0))
	var carried_item := str(cargo.get("item_type_id", ""))
	if cycle.worker.call("world_tile") != tile or tile != assignment.stockpile_destination \
			or carried_item != str(assignment.get("item", "")) \
			or count <= 0 or room(settings, tile, carried_item) < count:
		cycle.fail("stockpile no longer accepts the carried item", false)
		return
	var dropped: Dictionary = _drop.call(cycle.id)
	if not dropped.get("ok", false):
		cycle.fail("stockpile drop refused", false)
		return
	cycle.worker.call("cancel_work")
	var delivered_note := "wood delivered to stockpile" if carried_item == Items.ID_WOOD_LOG \
		else "berries delivered to stockpile"
	if carried_item == Items.ID_FOOD_RAW_MEAT:
		delivered_note = cycle.tr("Raw meat delivered to stockpile")
	elif carried_item != Items.ID_WOOD_LOG and carried_item != Food.FOOD_ITEM_ID:
		delivered_note = _item_name.call(carried_item)
	cycle.release_auto(delivered_note)
