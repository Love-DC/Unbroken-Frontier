extends SceneTree

## Probe the real save-provider fallback after the streamer's bounded LRU
## evicts a modified, nonactive chunk. Use only an isolated Linux profile:
## P=$(mktemp -d /tmp/uf-evicted-ground.XXXXXXXX)
## HOME="$P" XDG_DATA_HOME="$P" godot --headless --path godot --script res://scripts/dev/test_evicted_ground_save.gd
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Generate = preload("res://scripts/world/chunk_generator.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Save = preload("res://scripts/world/world_save.gd")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const LOG := preload("res://scripts/world/item_types.gd").ID_WOOD_LOG
const SLOT := "evicted_ground_probe"
const COORD := Vector2i(-11, 13)
const CELL := Vector2i(7, 9)
const NEIGHBOR := Vector2i(8, 9)
var passed: int = 0
var total: int = 0

func _initialize() -> void:
	run.call_deferred()

func check(name: String, ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("%s %s" % ["PASS" if ok else "FAIL", name])

func run() -> void:
	if OS.get_name() != "Linux" or DisplayServer.get_name() != "headless" \
			or Guard.exact_home("uf-evicted-ground.").is_empty() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var source: ChunkData = Generate.generate(COORD)
	var saved_id := str(source.add_ground_items(CELL, LOG, 7).get("added", [""])[0])
	var side := bool(source.add_ground_items(NEIGHBOR, LOG, 4).get("ok", false))
	var writer := Save.new(SLOT)
	var written := writer.save_world(Vector2i.ZERO, 0.0, {}, [source])
	check("initial modified chunk committed to disk", not saved_id.is_empty() and side and written)
	if not written:
		quit(1)
		return

	var key := Coords.chunk_key(COORD)
	var tile := COORD * Coords.CHUNK_SIZE + CELL
	var reader := Save.new(SLOT)
	var loaded: Dictionary = reader.load_world()
	var from_disk: Object = reader.load_modified_chunk(key)
	check("real disk reload creates a fresh modified chunk owner", loaded.get("ok", false)
		and from_disk != null and not is_same(source, from_disk))
	if not loaded.get("ok", false) or from_disk == null:
		quit(1)
		return

	var streamer := Streamer.new()
	streamer.set_disk_provider(reader)
	var initial_counts: Array[int] = []
	var first := streamer.edit_ground_cell(tile, func(owner: Object, local: Vector2i) -> bool:
		initial_counts.append(int(owner.call("get_ground_item_count", local, LOG)))
		return is_same(owner, from_disk) and bool(owner.call("add_ground_items", local, LOG, 1).get("ok", false)), true)
	check("nonresident edit starts from disk-backed owner and caches it",
		first and initial_counts == [7] and streamer.is_chunk_cached(COORD) and not streamer.is_chunk_active(COORD))

	# Fresh placeholder chunks occupy the real LRU; no world streaming or
	# generation is run. The first dirty owner must be staged before eviction.
	var filled := true
	for index in Streamer.CACHE_LIMIT:
		var filler := Data.new(COORD + Vector2i(index + 1, 0))
		filled = streamer._cache_chunk(filler.key, filler) and filled
	check("ordinary bounded LRU evicts and stages the exact dirty chunk", filled
		and streamer.cache_size() == Streamer.CACHE_LIMIT and not streamer.is_chunk_active(COORD)
		and not streamer.is_chunk_cached(COORD) and streamer._streamed_ecology_owner(key) == null
		and int(streamer.eviction_stats().get("evicted_modified_staged", 0)) == 1
		and not bool(streamer.edit_ground_cell(tile, func(_owner: Object, _local: Vector2i) -> bool: return true)))

	var recovered_counts: Array[int] = []
	var recovered_ids: Array[String] = []
	var refilled := streamer.edit_ground_cell(tile, func(owner: Object, local: Vector2i) -> bool:
		recovered_counts.append(int(owner.call("get_ground_item_count", local, LOG)))
		var entries: Array = owner.call("get_ground_items", local)
		for entry: Dictionary in entries:
			if entry.get("item_type_id", "") == LOG:
				recovered_ids.append(str(entry.get("stack_id", "")))
		return is_same(owner, reader.load_modified_chunk(key)) \
			and bool(owner.call("add_ground_items", local, LOG, 2).get("ok", false)), true)
	check("evicted edit reuses stage owner with original stable ID, not generation",
		refilled and recovered_counts == [8] and recovered_ids == [saved_id]
		and streamer.is_chunk_cached(COORD) and not streamer.is_chunk_active(COORD))
	check("normal dirty chunk collection commits the recovered edit", reader.save_world(Vector2i.ZERO, 0.0,
		{}, streamer.collect_modified_chunks()))
	streamer.free()

	var reread := Save.new(SLOT)
	var result: Dictionary = reread.load_world()
	var committed: Object = reread.load_modified_chunk(key)
	check("fresh reload keeps exact edited quantity and existing neighbor untouched", result.get("ok", false)
		and committed != null and not is_same(committed, from_disk)
		and int(committed.call("get_ground_item_count", CELL, LOG)) == 10
		and int(committed.call("get_ground_item_count", NEIGHBOR, LOG)) == 4)
	print("UF_EVICTED_GROUND passed=%d total=%d" % [passed, total])
	quit(0 if total == 7 and passed == total else 1)
