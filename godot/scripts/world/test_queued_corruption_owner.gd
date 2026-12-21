extends SceneTree
## In-memory #960 regression: no scene, player profile, or disk save.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Save = preload("res://scripts/world/world_save.gd")
const TARGET := Vector2i(1, 0)
const STRIKE := Vector2i(31, 10)
const AFFECTED := Vector2i(0, 10)
const STOCK := Vector2i(2, 12)
const TIMEOUT_MS := 5000

func _initialize() -> void:
	run.call_deferred()

func mixed_state(owner: Object) -> bool:
	if owner == null:
		return false
	var corruption: PackedByteArray = owner.get("corruption")
	var idx := AFFECTED.y * Coords.CHUNK_SIZE + AFFECTED.x
	return corruption[idx] == 1 and int(owner.call("get_ground_item_count", STOCK, "wood.log")) == 2

func check_queued(erase: bool) -> bool:
	var streamer := Streamer.new(false)
	var session := Save.new("uf_960_memory_owner")
	streamer.set_disk_provider(session)
	var key := Coords.chunk_key(TARGET)
	var origin: Object = Generator.generate(TARGET, Coords.SEED, {}, false)
	var stock: Dictionary = origin.call("add_ground_items", STOCK, "wood.log", 2)
	var active: Dictionary = streamer.get("_active")
	if erase:
		active[key] = origin
		streamer.call("_queue_erase", key)
	else:
		streamer.call("_queue_apply", key, TARGET, origin)
	var hidden := not active.has(key) and not session.has_modified_chunk(key)
	var queued := streamer.is_chunk_erasing(TARGET) if erase else streamer.is_chunk_queued_apply(TARGET)
	var impact := streamer.corrupt_area(STRIKE, 1, 10.0)
	var correct_at_write := mixed_state(origin)
	streamer.call("_drain_one_op")
	# No disk; after erase this stages the remaining residents, and after apply
	# this stages the chunk that just became active.
	streamer.stage_modified_chunks()
	var staged: Object = session.load_modified_chunk(key)
	var ok: bool = bool(stock.get("ok", false)) and hidden and queued \
			and bool(impact.get("ok", false)) and int(impact.get("chunk_count", 0)) == 2 \
			and correct_at_write and is_same(staged, origin) and mixed_state(staged)
	streamer.free()
	return ok

func check_worker(switch_slot: bool) -> bool:
	var streamer := Streamer.new(false)
	var session := Save.new("uf_960_memory_worker")
	streamer.set_disk_provider(session)
	var key := Coords.chunk_key(TARGET)
	streamer.call("_enqueue", TARGET, key)
	var impact := streamer.corrupt_area(STRIKE, 1, 10.0)
	var original: Object = session.load_modified_chunk(key)
	if switch_slot:
		var next := Save.new("uf_960_memory_new")
		streamer.rebind_disk_provider(next)
		session = next
	var until := Time.get_ticks_msec() + TIMEOUT_MS
	while streamer.pending_generation_count() > 0 and Time.get_ticks_msec() < until:
		streamer.call("_poll_one_completed")
		if streamer.pending_generation_count() > 0:
			await process_frame
	var finished := streamer.pending_generation_count() == 0
	var ok := false
	if switch_slot:
		ok = not session.has_modified_chunk(key) and not streamer.is_chunk_queued_apply(TARGET)
	else:
		streamer.call("_drain_one_op")
		ok = original != null and is_same(streamer.get_active_chunk(TARGET), original)
	streamer.free()
	return finished and bool(impact.get("ok", false)) and ok

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-960-in-memory"]):
		quit(2)
		return
	var erase := check_queued(true)
	var apply := check_queued(false)
	var pending := await check_worker(false)
	var epoch := await check_worker(true)
	print("UF_960 erase=%d apply=%d pending=%d epoch=%d" % [int(erase), int(apply), int(pending), int(epoch)])
	quit(0 if erase and apply and pending and epoch else 1)
