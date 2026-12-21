extends SceneTree
## Isolated in-memory regression for #960. Never reads/writes world files.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Save = preload("res://scripts/world/world_save.gd")
const TARGET := Vector2i(1, 0)
const STRIKE := Vector2i(31, 10)
const AFFECTED := Vector2i(0, 10)
const STOCK := Vector2i(2, 12)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-960-in-memory"]):
		quit(2)
		return
	var streamer := Streamer.new(false)
	var session := Save.new("uf_960_in_memory_only")
	streamer.set_disk_provider(session)
	var key := Coords.chunk_key(TARGET)
	var origin := Generator.generate(TARGET, Coords.SEED, {}, false)
	var stock := origin.add_ground_items(STOCK, "wood.log", 2)
	var idx := AFFECTED.y * Coords.CHUNK_SIZE + AFFECTED.x
	if not bool(stock.get("ok", false)) or not origin.modified or origin.corruption[idx] != 0:
		streamer.free()
		print("UF_960 setup=stock")
		quit(2)
		return
	# Use the production transition and FIFO, but do not enter the scene tree
	# or yield: _process would allow generation/paint to race the test.
	var active: Dictionary = streamer.get("_active")
	active[key] = origin
	streamer.call("_queue_erase", key)
	if active.has(key) or not streamer.is_chunk_erasing(TARGET) or session.has_modified_chunk(key):
		streamer.free()
		print("UF_960 setup=erase")
		quit(2)
		return
	var result := streamer.corrupt_area(STRIKE, 1, 10.0)
	if not bool(result.get("ok", false)) or int(result.get("chunk_count", 0)) != 2:
		streamer.free()
		print("UF_960 setup=strike")
		quit(2)
		return
	var mutated_original: bool = origin.corruption[idx] == 1
	streamer.call("_drain_one_op")
	var restored: Object = session.load_modified_chunk(key)
	var stored_rows: Array = restored.call("get_ground_items", STOCK) if restored != null else []
	var saved_stock := false
	for row in stored_rows:
		if str(row.get("item_type_id", "")) == "wood.log" and int(row.get("count", 0)) == 2:
			saved_stock = true
	var saved_corruption: bool = restored != null and restored.get("corruption")[idx] == 1
	var ok := is_same(restored, origin) and mutated_original and saved_stock and saved_corruption
	print("UF_960 original=%d stock=%d corruption=%d" % [int(mutated_original), int(saved_stock), int(saved_corruption)])
	streamer.free()
	quit(0 if ok else 1)
