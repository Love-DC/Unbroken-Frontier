extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Architect := preload("res://scripts/world/architect_mode.gd")
const Menu := preload("res://scripts/world/architect_menu.gd")
const ROOM_WOOD := Vector2i(1, 1)
const ROOM_THATCH := Vector2i(2, 1)

var passed: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _gate(ok: bool) -> void:
	passed += int(ok)
	print("UF_THATCH_GATE pass=%d" % int(ok))


func _run() -> void:
	var colony := Colony.new()
	for y in range(3):
		for x in range(4):
			if y == 1 and x in [1, 2]:
				continue
			var kind: String = Buildings.TYPE_WOOD_DOOR if x == 0 and y == 1 else Buildings.TYPE_WOOD_WALL
			if not bool(colony.place_building(kind, Vector2i(x, y)).get("ok", false)):
				quit(2)
				return
	var wood: Dictionary = colony.place_building(Buildings.TYPE_WOOD_ROOF, ROOM_WOOD)
	var mode := Architect.new()
	mode.set_colony(colony)
	mode.choose_type(Buildings.TYPE_THATCH_ROOF)
	mode.begin_drag(ROOM_WOOD)
	mode.set_origin(ROOM_THATCH)
	var preview: Dictionary = mode.preview()
	_gate(bool(wood.get("ok", false)) and mode.supports_drag()
		and preview.get("allowed_cells", []) == [ROOM_THATCH]
		and Menu.label_for(Buildings.TYPE_THATCH_ROOF) == TranslationServer.translate("Thatch Roof")
		and not bool(colony.can_place(Buildings.TYPE_THATCH_ROOF, Vector2i(2, 4)).get("ok", false)))
	var plan: Dictionary = colony.place_blueprint(Buildings.TYPE_THATCH_ROOF, ROOM_THATCH)
	var id: String = str(plan.get("id", ""))
	var plant: String = Items.harvest_item_id(Plants.WILD)
	var fibre_count: int = Items.harvest_output(Plants.WILD, 4.0)
	_gate(bool(plan.get("ok", false)) and fibre_count == 4
		and colony.missing_materials(id) == {plant: 4}
		and not bool(colony.deliver_material(id, Items.ID_WOOD_LOG, 4).get("ok", false))
		and not bool(colony.advance_construction(id, 10.0).get("completed", false))
		and not bool(colony.room_at(ROOM_WOOD).get("sheltered", false))
		and Buildings.build_materials(Buildings.TYPE_WOOD_ROOF) == {Items.ID_WOOD_LOG: 1})
	var delivery: Dictionary = colony.deliver_material(id, plant, fibre_count)
	var built: Dictionary = colony.advance_construction(id, 10.0)
	_gate(int(delivery.get("accepted", 0)) == 4 and bool(built.get("completed", false))
		and colony.roof_at_tile(ROOM_THATCH).get("id") == id
		and colony.building_at_tile(ROOM_THATCH).is_empty()
		and bool(colony.room_at(ROOM_WOOD).get("sheltered", false)))
	var decoded := Colony.new()
	_gate(decoded.deserialize(colony.serialize())
		and decoded.roof_at_tile(ROOM_THATCH).get("type") == Buildings.TYPE_THATCH_ROOF
		and decoded.roof_at_tile(ROOM_WOOD).get("type") == Buildings.TYPE_WOOD_ROOF
		and bool(decoded.room_at(ROOM_WOOD).get("sheltered", false)))
	print("UF_THATCH_RESULT passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)
