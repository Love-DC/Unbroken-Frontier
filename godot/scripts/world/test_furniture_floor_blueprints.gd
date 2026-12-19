extends SceneTree

const State := preload("res://scripts/world/colony_state.gd")
const BED := "wood_bed"
const CHAIR := "wood_chair"
const FLOOR := "wood_floor"
const WALL := "wood_wall"
var passed := 0


func _observe(ok: bool) -> void:
	if ok:
		passed += 1


func _put(s: State, type_id: String, tile: Vector2i) -> String:
	return str(s.place_blueprint(type_id, tile).get("id", ""))


func _complete(s: State, id: String) -> bool:
	if id.is_empty():
		return false
	var bill := s.build_materials(id)
	for item: String in bill.keys():
		if int(s.deliver_material(id, item, int(bill[item])).get("accepted", 0)) != int(bill[item]):
			return false
	return bool(s.advance_construction(id, 60.0).get("completed", false))


func _initialize() -> void:
	var state := State.new()
	var a := Vector2i.ZERO
	var b := Vector2i(5, 0)
	var c := Vector2i(10, 0)
	var d := Vector2i(15, 0)
	var bed_a := _put(state, BED, a)
	var floor_a := _put(state, FLOOR, a)
	var floor_a_2 := _put(state, FLOOR, a + Vector2i.DOWN)
	_observe(not bed_a.is_empty() and not floor_a.is_empty() and not floor_a_2.is_empty())
	var floor_b := _put(state, FLOOR, b)
	var floor_b_2 := _put(state, FLOOR, b + Vector2i.DOWN)
	var bed_b := _put(state, BED, b)
	_observe(not floor_b.is_empty() and not floor_b_2.is_empty() and not bed_b.is_empty())
	var chair := _put(state, CHAIR, c)
	var chair_floor := _put(state, FLOOR, c)
	var reverse := Vector2i(20, 0)
	var reverse_floor := _put(state, FLOOR, reverse)
	var reverse_chair := _put(state, CHAIR, reverse)
	var unused_floor := _put(state, FLOOR, d)
	_observe(not chair.is_empty() and not chair_floor.is_empty() and not unused_floor.is_empty()
		and not reverse_floor.is_empty() and not reverse_chair.is_empty()
		and not bool(state.can_place(WALL, d).get("ok", false))
		and not bool(state.can_place(FLOOR, a).get("ok", false)))
	var loaded := State.new()
	_observe(loaded.deserialize(state.serialize()) and loaded.floor_at_tile(a).get("id") == floor_a
		and loaded.building_at_tile(a).get("id") == bed_a and loaded.floor_at_tile(b).get("id") == floor_b
		and loaded.building_at_tile(b).get("id") == bed_b)
	_observe(_complete(loaded, floor_a) and _complete(loaded, floor_a_2)
		and not loaded.is_complete(bed_a) and _complete(loaded, bed_a)
		and _complete(loaded, bed_b) and not loaded.is_complete(floor_b)
		and _complete(loaded, floor_b) and _complete(loaded, floor_b_2))
	_observe(loaded.remove_building(chair_floor) and loaded.building_at_tile(c).get("id") == chair
		and loaded.floor_at_tile(c).is_empty() and loaded.floor_at_tile(d).get("id") == unused_floor)
	print("UF_FURNITURE_FLOOR_BLUEPRINTS passed=%d/6" % passed)
	quit(0 if passed == 6 else 1)
