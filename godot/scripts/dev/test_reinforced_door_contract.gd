extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
const Types := preload("res://scripts/world/building_types.gd")
const Menu := preload("res://scripts/world/architect_menu.gd")
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var state := Colony.new()
	var old_tile := Vector2i(5, 0)
	var tile := Vector2i.UP
	var old := str(state.place_building(Types.TYPE_WOOD_DOOR, old_tile).get("id", ""))
	if not old.is_empty() and not state.blocks_movement_at(old_tile) \
			and state.blocks_wildlife_movement_at(old_tile) \
			and not bool(state.place_blueprint(Types.TYPE_REINFORCED_DOOR, tile).get("ok", false)):
		passed += 1
	state.add_research_seconds("deep_drilling", 10000.0)
	var door := str(state.place_blueprint(Types.TYPE_REINFORCED_DOOR, tile).get("id", ""))
	if door.is_empty():
		_finish()
		return
	var plan := state.build_materials(door)
	var logs := state.deliver_material(door, "wood.log", 3)
	var before_iron := state.advance_construction(door, 20.0)
	var iron := state.deliver_material(door, "metal.iron", 1)
	var built := state.advance_construction(door, 7.0)
	if int(plan.get("metal.iron", 0)) == 1 and int(logs.get("accepted", 0)) == 3 \
			and not bool(before_iron.get("completed", false)) and int(iron.get("accepted", 0)) == 1 \
			and bool(built.get("completed", false)) \
			and Types.types_unlocked_by("deep_drilling").has(Types.TYPE_REINFORCED_DOOR) \
			and Menu.label_for(Types.TYPE_REINFORCED_DOOR) != Types.TYPE_REINFORCED_DOOR:
		passed += 1
	for wall in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		state.place_building(Types.TYPE_WOOD_WALL, wall)
	var room := state.room_at(Vector2i.ZERO)
	if bool(room.get("enclosed", false)) and int(room.get("doors", 0)) == 1 \
			and not state.blocks_movement_at(tile) and state.blocks_wildlife_movement_at(tile) \
			and state.set_wildlife_door_open(door, true) and not state.blocks_wildlife_movement_at(tile):
		passed += 1
	var damage := Types.structure_max_health(Types.TYPE_WOOD_DOOR)
	var old_damage := state.damage_building(old, damage)
	var reinforced_damage := state.damage_building(door, damage)
	var reopened := Colony.new()
	if bool(old_damage.get("destroyed", false)) and not state.has_building(old) \
			and not bool(reinforced_damage.get("destroyed", true)) and int(reinforced_damage.get("hp", 0)) > 0 \
			and reopened.deserialize(state.serialize()) and reopened.has_building(door) \
			and reopened.building_health(door) == int(reinforced_damage.hp) \
			and not reopened.blocks_wildlife_movement_at(tile) \
			and reopened.set_wildlife_door_open(door, false) and reopened.blocks_wildlife_movement_at(tile):
		passed += 1
	_finish()


func _finish() -> void:
	print("UF_REINFORCED_DOOR passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)
