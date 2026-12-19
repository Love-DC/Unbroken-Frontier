extends SceneTree

const Architect := preload("res://scripts/world/architect_mode.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const WALL := Buildings.TYPE_WOOD_WALL
const STORAGE := Buildings.TYPE_WOOD_STORAGE
const FLOOR := Buildings.TYPE_WOOD_FLOOR
const START := Vector2i(-10, 0)
const END := Vector2i(53, 0)
const BLOCKED_ENTRY := Vector2i(19, 0)
const LATE_ENTRY := Vector2i(28, 0)
const OCCUPIED := Vector2i(34, 0)
const ITERATIONS := 10

class LegacyAdapter extends RefCounted:
	var actual: Object
	func can_place(type_id: String, tile: Vector2i) -> Dictionary:
		return actual.call("can_place", type_id, tile)


var passed := 0
var total := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_WALL_BATCH_GATE gate=%d passed=%d" % [total, int(ok)])


func _storage_at_entry(colony: Object, entry: Vector2i) -> bool:
	var from := entry - Buildings.interact_tile(STORAGE, Vector2i.ZERO)
	var result: Dictionary = colony.call("place_blueprint", STORAGE, from)
	return bool(result.get("ok", false))


func _timed(mode: Object) -> Vector2i:
	var checksum := 0
	var started := Time.get_ticks_usec()
	for _i in range(ITERATIONS):
		var preview: Dictionary = mode.call("preview")
		checksum += (preview["allowed_cells"] as Array).size()
	return Vector2i(Time.get_ticks_usec() - started, checksum)


func _run() -> void:
	var colony := Colony.new()
	var before_ok := true
	for i in 96:
		var built: Dictionary = colony.place_building(STORAGE, Vector2i((i % 24) * 4, 16 + (i / 24) * 4))
		before_ok = before_ok and bool(built.get("ok", false))
	var wall: Dictionary = colony.place_building(WALL, OCCUPIED)
	var entrance_ok := _storage_at_entry(colony, BLOCKED_ENTRY)
	_check(before_ok and entrance_ok and bool(wall.get("ok", false)))
	var old := Architect.new()
	var new := Architect.new()
	var adapter := LegacyAdapter.new()
	adapter.actual = colony
	old.set_colony(adapter)
	new.set_colony(colony)
	_check(old.preview() == new.preview() and colony.preview_buildable_wall_tiles([]).is_empty())
	for mode in [old, new]:
		mode.choose_type(WALL)
		mode.set_origin(BLOCKED_ENTRY)
	_check(old.preview() == new.preview() and not bool(new.preview().get("valid"))
		and not bool(colony.can_place(WALL, BLOCKED_ENTRY).get("ok")))
	for mode in [old, new]:
		mode.begin_drag(START)
		mode.set_origin(END)
	var pre := JSON.stringify(colony.serialize(), "", true)
	var left: Dictionary = old.preview()
	var right: Dictionary = new.preview()
	var accepted: Array = right["allowed_cells"]
	_check(left == right and (right["cells"] as Array).size() == 64 and accepted.size() == 62
		and not accepted.has(BLOCKED_ENTRY) and not accepted.has(OCCUPIED) and accepted.has(LATE_ENTRY))
	var a1 := _timed(old)
	var b1 := _timed(new)
	var b2 := _timed(new)
	var a2 := _timed(old)
	_check(a1.y == ITERATIONS * accepted.size() and a1.y == b1.y and b1.y == b2.y and b2.y == a2.y
		and pre == JSON.stringify(colony.serialize(), "", true))
	print("UF_WALL_BATCH_BENCH tiles=64 buildings=98 iterations=%d times=%d,%d,%d,%d" %
		[ITERATIONS, a1.x, b1.x, b2.x, a2.x])
	var late_ok := _storage_at_entry(colony, LATE_ENTRY)
	var late_old := old.preview()
	var late_new := new.preview()
	var placed := new.finish_drag(END)
	var late_after: Dictionary = colony.can_place(WALL, LATE_ENTRY)
	_check(late_ok and late_old == late_new and not (late_new["allowed_cells"] as Array).has(LATE_ENTRY)
		and int(placed.placed) == 61 and int(placed.skipped) == 3
		and not bool(late_after.get("ok")) and str(late_after.get("error")).contains("interaction tile"))
	for mode in [old, new]:
		mode.choose_type(FLOOR)
		mode.begin_drag(Vector2i(101, 10))
		mode.set_origin(Vector2i(104, 12))
	_check(old.preview() == new.preview() and (new.preview()["allowed_cells"] as Array).size() == 12)
	print("UF_WALL_BATCH_PARITY passed=%d total=%d" % [passed, total])
	quit(0 if passed == 7 and total == 7 else 1)
