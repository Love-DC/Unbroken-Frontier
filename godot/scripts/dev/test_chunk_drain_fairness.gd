extends SceneTree
## Opt-in deterministic fixture of the real budgeted chunk queue, no FPS claims.
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Terrain = preload("res://scripts/world/chunk_view.gd")
const Ore = preload("res://scripts/world/ore_view.gd")
const Plant = preload("res://scripts/world/plant_view.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Grid = preload("res://scripts/world/chunk_coords.gd")
const FIRST_NEW := Vector2i(1, 0)
const FIRST_OLD := Vector2i(5, 0)

var failures: Array[String] = []
var checks := 0

class Slot extends RefCounted:
	var chunks: Dictionary = {}

	func has_modified_chunk(key: String) -> bool:
		return chunks.has(key)

	func load_modified_chunk(key: String) -> Object:
		return chunks.get(key)

	func save_modified_chunk(chunk: Object) -> void:
		chunks[chunk.key] = chunk

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	_test_fairness()
	_test_same_key_and_partial()
	_test_dirty_and_old_apply_fences()
	_test_rebind()
	print("UF_CHUNK_FAIRNESS ", JSON.stringify({
		"checks": checks, "failures": failures, "passed": checks - failures.size(),
	}))
	quit(0 if failures.is_empty() else 1)

func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures.append(label)

func _make() -> Dictionary:
	var root_node := Node2D.new()
	root.add_child(root_node)
	var camera := Camera2D.new()
	root_node.add_child(camera)
	var terrain := Terrain.new()
	terrain.painted_ground = true
	root_node.add_child(terrain)
	var ore := Ore.new()
	root_node.add_child(ore)
	var plants := Plant.new()
	root_node.add_child(plants)
	var memory := Memory.new()
	for view: Object in [terrain, ore, plants]:
		view.set_fog_state(memory)
	var stream := Stream.new()
	stream.set_view(terrain)
	stream.set_ore_view(ore)
	stream.set_plant_view(plants)
	stream.set_camera(camera)
	root_node.add_child(stream)
	stream.set_process(false)
	return {"base": root_node, "stream": stream, "terrain": terrain,
		"ore": ore, "plants": plants, "memory": memory}

func _data(coord: Vector2i, terrain: int) -> Object:
	var chunk := Data.new(coord)
	chunk.tiles.fill(terrain)
	chunk.set_surface_ore(Vector2i.ZERO, 1, 2)
	chunk.plant_type[0] = 2
	chunk.plant_biomass[0] = 10.0
	chunk.modified = false
	return chunk

func _tile(coord: Vector2i) -> Vector2i:
	return Grid.chunk_to_world_origin(coord)

func _enqueue(f: Dictionary, coord: Vector2i, terrain: int) -> void:
	f.memory.mark_visible(_tile(coord), terrain)
	var chunk: Object = _data(coord, terrain)
	f.stream._queue_apply(chunk.key, coord, chunk)

func _tick(f: Dictionary, already_used: int = 0) -> String:
	var stream: Object = f.stream
	var before: Dictionary = stream.get_debug_stats()
	stream._tile_ops_last_frame = already_used
	stream._applied_this_frame = 0
	stream._drain_one_op()
	var after: Dictionary = stream.get_debug_stats()
	_check("1024 terrain ops maximum", int(after.tile_ops_last_frame) <= 1024)
	_check("shared bookkeeping does not overrun tile budget", int(after.budget_exceeded) == 0)
	if int(after.loaded) > int(before.loaded):
		return "A"
	if int(after.unloaded) > int(before.unloaded):
		return "E"
	return "."

func _test_fairness() -> void:
	var f: Dictionary = _make()
	var stream: Object = f.stream
	_enqueue(f, Vector2i.ZERO, 2)
	_tick(f)
	stream.set_simulation_chunks([Vector2i.ZERO])
	stream._queue_erase(Grid.chunk_key(Vector2i.ZERO))
	_check("pinned chunk cannot enter erase queue", stream._ops.is_empty())
	for x in range(3):
		_enqueue(f, FIRST_OLD + Vector2i(x, 0), 3)
		_tick(f)
	for x in range(3):
		stream._queue_erase(Grid.chunk_key(FIRST_OLD + Vector2i(x, 0)))
		_enqueue(f, FIRST_NEW + Vector2i(x, 0), 4)
	var order := _tick(f)
	_check("near apply precedes unrelated erase on first tick", order == "A")
	_check("new terrain and ore painted as one operation",
		f.terrain.rendered_atlas(_tile(FIRST_NEW)) == 4
		and f.ore.rendered_ore_atlas(_tile(FIRST_NEW)) == 1)
	_check("plant layer registers the same applied chunk", f.plants.has_chunk(FIRST_NEW)
		and f.plants.rendered_plant_atlas(_tile(FIRST_NEW)) >= 0)
	_check("outside erase not consumed while first apply bypasses",
		f.terrain.rendered_atlas(_tile(FIRST_OLD)) == 3
		and f.ore.rendered_ore_atlas(_tile(FIRST_OLD)) == 1)
	for i in range(5):
		order += _tick(f)
	_check("outstanding erases get a turn after each first bypass", order == "AEAEAE")
	_check("old terrain and ore cleared after drain",
		f.terrain.rendered_atlas(_tile(FIRST_OLD)) == -1
		and f.ore.rendered_ore_atlas(_tile(FIRST_OLD)) == -1)
	_check("plant layer old registration and sprite are removed", not f.plants.has_chunk(FIRST_OLD)
		and f.plants.rendered_plant_atlas(_tile(FIRST_OLD)) == -1)
	_check("pinned terrain remained resident", stream.get_active_chunk(Vector2i.ZERO) != null)
	f.base.free()

func _test_same_key_and_partial() -> void:
	var f: Dictionary = _make()
	var stream: Object = f.stream
	_enqueue(f, FIRST_OLD, 3)
	_tick(f)
	stream._queue_erase(Grid.chunk_key(FIRST_OLD))
	_enqueue(f, FIRST_NEW, 4)
	_check("insufficient budget performs partial erase, not apply", _tick(f, 1) == "."
		and int(stream._ops[0].state.next) == 1023)
	_check("started partial erase finishes before near apply", _tick(f) == "E")
	_check("near apply resumes on next tick", _tick(f) == "A")
	# Inject a duplicate queue entry only to prove the guard defensively. The
	# normal queue API does not allow apply and erase for one key simultaneously.
	stream._queue_erase(Grid.chunk_key(FIRST_NEW))
	var same: Object = _data(FIRST_NEW, 1)
	stream._ops.append({"kind": "apply", "key": same.key, "coord": same.coord, "data": same})
	_check("same-key apply cannot pass its own older erase", _tick(f) == "E")
	f.base.free()

func _test_dirty_and_old_apply_fences() -> void:
	var f: Dictionary = _make()
	var stream: Object = f.stream
	var provider := Slot.new()
	stream.set_disk_provider(provider)
	_enqueue(f, FIRST_OLD, 3)
	_tick(f)
	var dirty: Object = stream.get_active_chunk(FIRST_OLD)
	dirty.ecology_dirty = true
	stream._queue_erase(Grid.chunk_key(FIRST_OLD))
	_enqueue(f, FIRST_NEW, 4)
	_check("dirty erase must stage outgoing data before any bypass", _tick(f) == "E"
		and provider.chunks.get(dirty.key) == dirty)
	_check("clean near apply resumes after save stage", _tick(f) == "A")
	f.base.free()

	f = _make()
	stream = f.stream
	_enqueue(f, FIRST_OLD, 3)
	_tick(f)
	var far := Vector2i(8, 0)
	stream._queue_erase(Grid.chunk_key(FIRST_OLD))
	_enqueue(f, far, 2)
	_enqueue(f, FIRST_NEW, 4)
	_check("off-camera older apply remains a fence", _tick(f) == "E")
	_check("old apply order not changed to look past far chunk", _tick(f) == "A"
		and stream.get_active_chunk(far) != null and stream.get_active_chunk(FIRST_NEW) == null)
	_check("near apply gets its ordinary FIFO turn next", _tick(f) == "A"
		and stream.get_active_chunk(FIRST_NEW) != null)
	f.base.free()

func _test_rebind() -> void:
	var f: Dictionary = _make()
	var stream: Object = f.stream
	_enqueue(f, FIRST_OLD, 3)
	_tick(f)
	stream._queue_erase(Grid.chunk_key(FIRST_OLD))
	_enqueue(f, FIRST_NEW, 2)
	_check("rebind fixture actually leaves old erase after early apply", _tick(f) == "A"
		and stream.is_chunk_erasing(FIRST_OLD))
	var stale_coord := Vector2i(12, 0)
	stream._enqueue(stale_coord, Grid.chunk_key(stale_coord))
	var ids: Array = stream._pending.keys()
	var deadline: int = Time.get_ticks_msec() + 10000
	for id in ids:
		while not WorkerThreadPool.is_task_completed(int(id)) and Time.get_ticks_msec() < deadline:
			OS.delay_msec(1)
	_check("one old worker ready before switch", ids.size() == 1
		and WorkerThreadPool.is_task_completed(int(ids[0])))
	var target := Slot.new()
	var next: Object = _data(FIRST_NEW, 4)
	target.chunks[next.key] = next
	var switched: Dictionary = stream.rebind_disk_provider(target)
	_check("rebind drops old queue and clears all test layers",
		int(switched.dropped_ops) == 1 and f.terrain.rendered_atlas(_tile(FIRST_OLD)) == -1
		and f.ore.rendered_ore_atlas(_tile(FIRST_NEW)) == -1 and not f.plants.has_chunk(FIRST_NEW))
	stream._polled_this_frame = 0
	stream._poll_one_completed()
	_check("old ready worker discarded by generation epoch",
		int(stream.get_debug_stats().stale_results_dropped) == 1
		and not stream.is_chunk_queued_apply(stale_coord))
	f.memory.mark_visible(_tile(FIRST_NEW), 4)
	_check("new slot alone repaints into all three layers", _tick(f) == "A"
		and f.terrain.rendered_atlas(_tile(FIRST_NEW)) == 4
		and f.ore.rendered_ore_atlas(_tile(FIRST_NEW)) == 1 and f.plants.has_chunk(FIRST_NEW))
	_check("old out-of-view chunk does not reappear", f.terrain.rendered_atlas(_tile(FIRST_OLD)) == -1)
	f.base.free()
