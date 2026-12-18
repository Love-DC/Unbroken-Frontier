extends SceneTree

const Architect := preload("res://scripts/world/architect_mode.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const WALL := Buildings.TYPE_WOOD_WALL
const ROOF := Buildings.TYPE_WOOD_ROOF
const DOOR := Buildings.TYPE_WOOD_DOOR
const FINISH := Vector2i(10, 10)
const ITERATIONS := 5


class LegacyAdapter extends RefCounted:
	var actual: Object
	func can_place(type_id: String, tile: Vector2i) -> Dictionary:
		return actual.call("can_place", type_id, tile)


var passed := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _mark(ok: bool) -> void:
	checks += 1
	passed += int(ok)
	print("UF_ROOF_BATCH_GATE gate=%d passed=%d" % [checks, int(ok)])


func _shell(colony: Object, origin: Vector2i, side: int, door: bool) -> String:
	var door_id := "no-door"
	for y in range(side):
		for x in range(side):
			if x != 0 and y != 0 and x != side - 1 and y != side - 1:
				continue
			var kind := DOOR if door and x == 0 and y == 4 else WALL
			var result: Dictionary = colony.call("place_building", kind, origin + Vector2i(x, y))
			if not bool(result.get("ok", false)):
				return ""
			if kind == DOOR:
				door_id = str(result.get("id", ""))
	return door_id


func _mode(owner: Object) -> Object:
	var mode := Architect.new()
	mode.set_colony(owner)
	mode.choose_type(ROOF)
	mode.begin_drag(Vector2i(-1, -1))
	mode.set_origin(FINISH)
	return mode


func _elapsed(mode: Object) -> Vector2i:
	var tick := Time.get_ticks_usec()
	var checksum := 0
	for _i in range(ITERATIONS):
		var preview: Dictionary = mode.call("preview")
		checksum += (preview["allowed_cells"] as Array).size()
	return Vector2i(Time.get_ticks_usec() - tick, checksum)


func _run() -> void:
	var colony := Colony.new()
	var door_id := _shell(colony, Vector2i.ZERO, 10, true)
	var existing := colony.place_blueprint(ROOF, Vector2i(3, 3))
	var before := JSON.stringify(colony.serialize(), "", true)
	var adapter := LegacyAdapter.new()
	adapter.actual = colony
	var old := _mode(adapter)
	var new := _mode(colony)
	var x: Dictionary = old.call("preview")
	var y: Dictionary = new.call("preview")
	var allowed: Array = y["allowed_cells"]
	_mark(not door_id.is_empty() and bool(existing.get("ok")) and x == y
		and (y["cells"] as Array).size() == 144 and allowed.size() == 63
		and allowed.has(Vector2i(1, 4)) and not allowed.has(Vector2i(3, 3))
		and not allowed.has(Vector2i(0, 4)) and not allowed.has(Vector2i(-1, 4)))
	var a := _elapsed(old)
	var b := _elapsed(new)
	var c := _elapsed(new)
	var d := _elapsed(old)
	_mark(a.y == b.y and b.y == c.y and c.y == d.y and a.y == 63 * ITERATIONS
		and before == JSON.stringify(colony.serialize(), "", true))
	print("UF_ROOF_BATCH_BENCH tiles=144 allowed=63 iterations=%d times=%d,%d,%d,%d" % [ITERATIONS, a.x, b.x, c.x, d.x])
	# A completed door is a valid boundary; removing it and adding only its
	# blueprint must immediately alter identical previews during the same drag.
	var removed := colony.remove_building(door_id)
	var unfinished := colony.place_blueprint(DOOR, Vector2i(0, 4))
	x = old.call("preview")
	y = new.call("preview")
	_mark(removed and bool(unfinished.get("ok")) and x == y and (y["allowed_cells"] as Array).is_empty())
	var blocked: Dictionary = new.call("finish_drag", FINISH)
	_mark(int(blocked.get("placed")) == 0 and int(blocked.get("skipped")) == 144)
	var restored := colony.remove_building(str(unfinished.get("id", "")))
	var completed := colony.place_building(DOOR, Vector2i(0, 4))
	new = _mode(colony)
	var commit: Dictionary = new.call("finish_drag", FINISH)
	_mark(restored and bool(completed.get("ok")) and int(commit.get("placed")) == 63
		and int(commit.get("skipped")) == 81 and colony.preview_buildable_roof_tiles([]).is_empty())
	# Physically sealed but over the game's topology budget still cannot roof.
	var large := _shell(colony, Vector2i(32, 0), 19, false)
	var denied: Array = [Vector2i(33, 1), Vector2i(41, 8), Vector2i(49, 16), Vector2i(2147483647, 0)]
	var direct: Array = []
	for tile: Vector2i in denied:
		if bool(colony.can_place(ROOF, tile).get("ok", false)):
			direct.append(tile)
	_mark(not large.is_empty() and direct.is_empty() and colony.preview_buildable_roof_tiles(denied) == direct)
	old.call("choose_type", ROOF)
	new.call("choose_type", ROOF)
	old.call("set_origin", Vector2i(1, 1))
	new.call("set_origin", Vector2i(1, 1))
	_mark(old.call("preview") == new.call("preview"))
	print("UF_ROOF_BATCH_PARITY passed=%d total=%d" % [passed, checks])
	quit(0 if passed == 7 and checks == 7 else 1)
