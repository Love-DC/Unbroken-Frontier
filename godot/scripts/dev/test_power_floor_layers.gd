extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
const Power := preload("res://scripts/world/power_grid.gd")
const Types := preload("res://scripts/world/building_types.gd")
const FLOOR := "wood_floor"
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func _powered(colony: Colony, device: String) -> bool:
	return Power.building_is_powered(Power.evaluate_colony(colony), device)


func _run() -> void:
	var colony := Colony.new()
	colony.add_research_seconds("deep_drilling", 10000.0)
	var generator: Dictionary = colony.place_building(Types.TYPE_BASIC_GENERATOR, Vector2i.ZERO)
	var drill := str(colony.place_building(Types.TYPE_DEEP_DRILLER, Vector2i(4, 0)).get("id", ""))
	var retrofit := Vector2i(2, 0)
	var reverse := Vector2i(3, 0)
	var wire := str(colony.place_building(Types.TYPE_POWER_CONDUIT, retrofit).get("id", ""))
	var reverse_floor := str(colony.place_blueprint(FLOOR, reverse).get("id", ""))
	var reverse_wire := str(colony.place_building(Types.TYPE_POWER_CONDUIT, reverse).get("id", ""))
	if bool(generator.get("ok", false)) and not wire.is_empty() and not reverse_floor.is_empty() \
			and not reverse_wire.is_empty() and _powered(colony, drill):
		passed += 1
	var floor_id := str(colony.place_blueprint(FLOOR, retrofit).get("id", ""))
	if not floor_id.is_empty() and not colony.is_complete(floor_id) and _powered(colony, drill) \
			and not bool(colony.can_place(FLOOR, retrofit).get("ok", false)) \
			and not bool(colony.can_place(Types.TYPE_POWER_CONDUIT, retrofit).get("ok", false)):
		passed += 1
	var restored := Colony.new()
	if restored.deserialize(colony.serialize()) and restored.floor_at_tile(retrofit).get("id") == floor_id \
			and restored.building_at_tile(retrofit).get("id") == wire and _powered(restored, drill):
		passed += 1
	var bill := restored.build_materials(floor_id)
	var delivered := not bill.is_empty()
	for item: String in bill:
		var count := int(bill[item])
		if int(restored.deliver_material(floor_id, item, count).get("accepted", 0)) != count:
			delivered = false
	if delivered and bool(restored.advance_construction(floor_id, 60.0).get("completed", false)) \
			and _powered(restored, drill) and restored.remove_building(floor_id) \
			and restored.floor_at_tile(retrofit).is_empty() and restored.building_at_tile(retrofit).get("id") == wire \
			and _powered(restored, drill):
		passed += 1
	print("UF_POWER_FLOOR passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)
