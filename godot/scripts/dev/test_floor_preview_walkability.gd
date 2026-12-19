extends SceneTree

const Architect := preload("res://scripts/world/architect_mode.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Walk := preload("res://scripts/world/walkability.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const FLOOR := Buildings.TYPE_WOOD_FLOOR
const START := Vector2i(26, 4)
const END := Vector2i(37, 15)
const REPEATS := 3


class TestStream extends RefCounted:
	var active: Dictionary = {}
	var modified: Array = []
	var snapshots: int = 0

	func get_active_chunk(coord: Vector2i) -> Object:
		return active.get(coord)

	func collect_modified_chunks() -> Array:
		snapshots += 1
		return modified


class CountWalk extends Walk:
	var generated := 0
	var opened := 0
	var closed := 0

	func begin_query() -> void:
		opened += 1
		super()

	func end_query() -> void:
		closed += 1
		super()

	func _terrain_id_at(tile: Vector2i) -> int:
		var key := Coords.chunk_key(Coords.world_to_chunk(tile))
		var was := _base_cache.has(key)
		var terrain := super(tile)
		generated += int(not was and _base_cache.has(key))
		return terrain


class LegacyAdapter extends RefCounted:
	var actual: Object
	func can_place(type_id: String, tile: Vector2i) -> Dictionary:
		return actual.call("can_place", type_id, tile)


var passed := 0
var total := 0


func _initialize() -> void:
	_run.call_deferred()


func _mark(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_FLOOR_BATCH_GATE gate=%d passed=%d" % [total, int(ok)])


func _terrain_chunk(coord: Vector2i, terrain: int) -> Object:
	var data := Chunk.new(coord)
	data.tiles.fill(terrain)
	return data


func _mode(colony: Object) -> Object:
	var mode := Architect.new()
	mode.set_colony(colony)
	mode.choose_type(FLOOR)
	mode.begin_drag(START)
	mode.set_origin(END)
	return mode


func _elapsed(mode: Object) -> Vector2i:
	var started := Time.get_ticks_usec()
	var score := 0
	for _i in range(REPEATS):
		var report: Dictionary = mode.call("preview")
		score += (report["allowed_cells"] as Array).size()
	return Vector2i(Time.get_ticks_usec() - started, score)


func _run() -> void:
	var colony := Colony.new()
	var terrain := TestStream.new()
	terrain.active[Vector2i.ZERO] = _terrain_chunk(Vector2i.ZERO, Generator.TERRAIN_GRASS)
	var walker := CountWalk.new()
	walker.configure(terrain, null, colony)
	colony.set_placement_provider(walker)
	var adapter := LegacyAdapter.new()
	adapter.actual = colony
	var old := _mode(adapter)
	var new := _mode(colony)
	var before := JSON.stringify(colony.serialize(), "", true)
	walker.generated = 0
	var reference: Dictionary = old.call("preview")
	var old_generated := walker.generated
	var old_opened := walker.opened
	var old_snapshots := terrain.snapshots
	var candidate: Dictionary = new.call("preview")
	var new_generated := walker.generated - old_generated
	var new_opened := walker.opened - old_opened
	var new_snapshots := terrain.snapshots - old_snapshots
	var allowed: Array = candidate["allowed_cells"]
	_mark(reference == candidate and (candidate["cells"] as Array).size() == 144 and allowed.size() >= 72)
	_mark(old_generated > 64 and new_generated > 0 and new_generated <= 4 and new_opened == 1
		and old_snapshots > new_snapshots and new_snapshots == 1 and walker.opened == walker.closed
		and not walker.query_is_open() and int(walker.query_stats().base) == 0)
	print("UF_FLOOR_BATCH_WORK generated=%d,%d snapshots=%d,%d" % [old_generated, new_generated, old_snapshots, new_snapshots])
	var a := _elapsed(old)
	var b := _elapsed(new)
	var c := _elapsed(new)
	var d := _elapsed(old)
	_mark(a.y == b.y and b.y == c.y and c.y == d.y and a.y == REPEATS * allowed.size()
		and before == JSON.stringify(colony.serialize(), "", true))
	print("UF_FLOOR_BATCH_BENCH tiles=144 iterations=%d times=%d,%d,%d,%d" % [REPEATS, a.x, b.x, c.x, d.x])
	# Already-open scope belongs to its caller and keeps its existing cached data.
	walker.begin_query()
	var far := Vector2i(1000, 1000)
	walker.check(far)
	var cache_key := Coords.chunk_key(Coords.world_to_chunk(far))
	var saved: Object = walker._base_cache.get(cache_key)
	var left_opened := walker.opened
	var left_closed := walker.closed
	var nested: Dictionary = new.call("preview")
	_mark(nested == reference and walker.query_is_open() and walker.opened == left_opened
		and walker.closed == left_closed and saved != null and saved == walker._base_cache.get(cache_key))
	walker.end_query()
	# Same live stream now has an authoritative active water chunk. No temporary
	# generated fallback may survive the preview/update or permit actual commit.
	terrain.active[Vector2i.RIGHT] = _terrain_chunk(Vector2i.RIGHT, Generator.TERRAIN_OCEAN)
	var changed: Dictionary = new.call("preview")
	var expected: Dictionary = old.call("preview")
	_mark(changed == expected and (changed["allowed_cells"] as Array).size() == 72 and not walker.query_is_open())
	var placed: Dictionary = new.call("finish_drag", END)
	_mark(int(placed.get("placed")) == 72 and int(placed.get("skipped")) == 72
		and colony.preview_buildable_floor_tiles([]).is_empty() and not walker.query_is_open()
		and walker.opened == walker.closed)
	for mode in [old, new]:
		mode.call("choose_type", FLOOR)
		mode.call("set_origin", Vector2i(34, 4))
	_mark(old.call("preview") == new.call("preview") and not bool(new.call("preview").get("valid")))
	print("UF_FLOOR_BATCH_PARITY passed=%d total=%d" % [passed, total])
	quit(0 if passed == 7 and total == 7 else 1)
