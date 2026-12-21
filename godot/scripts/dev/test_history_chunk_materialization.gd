extends SceneTree

const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Chunk = preload("res://scripts/world/chunk_data.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Plants = preload("res://scripts/world/plant_types.gd")

class MemoryPage:
	extends "res://scripts/world/plant_history_archive_source.gd"
	var event := {"time": 12.0, "sequence": 1, "kind": 1, "index": 0, "value": 1.0}

	func _load_page(_file_name: String, expected_count: int) -> Array:
		return [event] if expected_count == 1 else []


class DiskReader:
	extends RefCounted
	var record: Object
	var archive: Object
	var loads := 0

	func has_modified_chunk(key: String) -> bool:
		return key == record.key

	func load_modified_chunk(_key: String) -> Object:
		loads += 1
		return record

	func attach_plant_history_source(data: Object) -> void:
		if data.key == record.key:
			data.set_plant_history_archive_source(archive, data.key)


var checks := 0
var failed := 0


func _initialize() -> void:
	run.call_deferred()


func ck(ok: bool, what: String) -> bool:
	checks += 1
	failed += int(not ok)
	print("UF841 ", "PASS " if ok else "FAIL ", what)
	return ok


func await_worker(stream: Stream) -> bool:
	if stream._pending.size() != 1:
		return false
	var task_id: int = stream._pending.keys()[0]
	for _n in 3000:
		if WorkerThreadPool.is_task_completed(task_id):
			break
		await create_timer(0.001).timeout
	if not WorkerThreadPool.is_task_completed(task_id):
		return false
	stream._polled_this_frame = 0
	stream._poll_one_completed()
	return true


func apply_queued(stream: Stream) -> void:
	stream._applied_this_frame = 0
	stream._tile_ops_last_frame = 0
	stream._drain_one_op()


func natural() -> void:
	var stream := Stream.new()
	for y in range(-3, 4):
		for x in range(-3, 4):
			var coord := Vector2i(x, y)
			var key := Coords.chunk_key(coord)
			stream._ensure_chunk(coord, key)
			if not await await_worker(stream):
				ck(false, "worker fixture failed " + key)
				stream.free()
				return
			apply_queued(stream)
	if not ck(stream._active.size() == 49 and stream._cached.is_empty(),
			"real worker loads the initial 49 chunks with no synthetic cache"):
		stream.free()
		return
	var trace := []
	for i in range(1, 55):
		trace.append([stream.update_ecology(i * 0.25), stream.update_fauna(i * 0.25)])
	print("UF841 OPENING TRACE ", JSON.stringify(trace).sha256_text())
	var keys := stream._cached.keys()
	keys.sort()
	var selected: Object
	var fresh: Object
	var ore_idx := -1
	for key in keys:
		var cached: Object = stream._cached[key]
		if stream._active.has(key) or stream._pending_by_key.has(key):
			continue
		var baseline: Object = Generator.generate(cached.coord)
		for i in 1024:
			if baseline.surface_ore_ids[i] != 0:
				ore_idx = i
				break
		if ore_idx >= 0 and baseline.tree_id.count(0) < 1024:
			selected = cached
			fresh = baseline
			break
		ore_idx = -1
	if not ck(selected != null, "normal ecology ticks warm an unseen neighbour with real minerals and trees"):
		stream.free()
		return
	var coord: Vector2i = selected.coord
	var key := Coords.chunk_key(coord)
	var before_events := JSON.stringify(selected.plant_history_events_in_time_order())
	var before_biomass: PackedFloat32Array = selected.plant_biomass.duplicate()
	var before_animals := JSON.stringify(selected.fauna_animals)
	var tile := Coords.chunk_to_world_origin(coord) + Vector2i(ore_idx % 32, int(ore_idx / 32))
	ck(not stream.get_surface_ore_at(tile).available, "unexplored ore is not exposed")
	stream._ensure_chunk(coord, key)
	apply_queued(stream)
	var live: Object = stream._active.get(key)
	var hit := stream.get_surface_ore_at(tile)
	print("UF841 NATURAL ", coord, " expected ore/remaining/trees=",
		[fresh.surface_ore_ids[ore_idx], fresh.surface_ore_remaining[ore_idx], 1024-fresh.tree_id.count(0)],
		" actual=", hit, " trees=", 1024 - live.tree_id.count(0) if live != null else -1)
	ck(live != null and hit.available and hit.ore_id == fresh.surface_ore_ids[ore_idx]
		and hit.remaining == fresh.surface_ore_remaining[ore_idx], "real exploration yields correct ore")
	ck(live != null and live.tree_id == fresh.tree_id, "real exploration yields correct trees")
	ck(is_same(live, selected) and JSON.stringify(live.plant_history_events_in_time_order()) == before_events
		and live.plant_biomass == before_biomass and JSON.stringify(live.fauna_animals) == before_animals,
		"promotion preserves living state and ordered events")
	stream.free()


func disk_priority() -> void:
	var stream := Stream.new()
	var coord := Vector2i(-9, 2)
	var key := Coords.chunk_key(coord)
	var fresh: Object = Generator.generate(coord)
	var ore := -1
	for i in 1024:
		if fresh.surface_ore_ids[i] != 0:
			ore = i
			break
	if not ck(ore >= 0, "saved fixture originally contains real ore"):
		stream.free()
		return
	fresh.surface_ore_ids[ore] = 0
	fresh.surface_ore_remaining[ore] = 0
	fresh.modified = true
	var record := Chunk.new(coord)
	if not ck(record.deserialize(fresh.serialize()), "saved depleted ore survives real chunk codec"):
		stream.free()
		return
	var archive := MemoryPage.new()
	var descriptor := {"count": 1, "pages": [{"file": "memory-page", "count": 1}]}
	ck(archive.configure("", {"version": 4, "chunks": {key: descriptor}}), "valid paged history manifest")
	record.set_plant_history_archive_source(archive, key)
	var reader := DiskReader.new()
	reader.record = record
	reader.archive = archive
	stream.set_disk_provider(reader)
	var history := stream._plant_history_source_for(coord)
	stream._ensure_chunk(coord, key)
	apply_queued(stream)
	var live: Object = stream._active.get(key)
	ck(is_same(history, record) and is_same(live, record) and reader.loads == 1
		and is_same(live.get("_plant_history_archive_source"), archive) and archive.event_at(key, 0) == archive.event,
		"one authoritative saved chunk is restored with its original history page")
	ck(live != null and live.surface_ore_ids[ore] == 0 and live.surface_ore_remaining[ore] == 0,
		"depleted saved vein is not refilled")
	stream.free()


func pending_conflict() -> void:
	var stream := Stream.new()
	var coord := Vector2i(2, 2)
	var key := Coords.chunk_key(coord)
	stream._ensure_chunk(coord, key)
	var stored: Object = stream._plant_history_source_for(coord)
	if not ck(stream._pending_by_key.has(key) and stored != null, "history sees an in-flight neighbour"):
		stream.free()
		return
	var idx := -1
	for i in 1024:
		if stored.plant_type[i] != Plants.NONE and stored.corruption[i] == 0 and stored.plant_biomass[i] >= 2.0:
			idx = i
			break
	if not ck(idx >= 0, "legal cross-border food"):
		stream.free()
		return
	var tile := Coords.chunk_to_world_origin(coord) + Vector2i(idx % 32, int(idx / 32))
	var owner: Object = Generator.generate(coord + Vector2i.LEFT)
	if not ck(stream._fauna_graze_at(tile, 1.0, 0.0, owner), "real grazing records a bite before worker publish"):
		stream.free()
		return
	if not await await_worker(stream):
		ck(false, "pending worker completes")
		stream.free()
		return
	apply_queued(stream)
	var live: Object = stream._active.get(key)
	print("UF841 PENDING stored_events=", stored.plant_history_events_in_time_order().size(),
		" visible_events=", live.plant_history_events_in_time_order().size() if live != null else -1)
	ck(is_same(live, stored) and live.plant_history_events_in_time_order().size() == 1
		and not stream._cached.has(key), "late worker keeps the writable owner and its single event")
	stream.free()


func run() -> void:
	if "--uf-841-pending" in OS.get_cmdline_user_args():
		await pending_conflict()
	else:
		await natural()
		disk_priority()
	print("UF841 RESULT ", checks-failed, "/", checks)
	quit(int(failed != 0))
