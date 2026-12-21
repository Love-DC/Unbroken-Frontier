extends SceneTree
## Isolated two-process disk witness; launch with a disposable user-data root only.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Save = preload("res://scripts/world/world_save.gd")
const SLOT := "uf_960_disposable_disk_witness"
const TARGET := Vector2i(1, 0)
const STRIKE := Vector2i(31, 10)
const AFFECTED := Vector2i(0, 10)
const STOCK := Vector2i(2, 12)

func _initialize() -> void:
	run.call_deferred()

func mixed_state(owner: Object) -> bool:
	if owner == null:
		return false
	var corruption: PackedByteArray = owner.get("corruption")
	var idx := AFFECTED.y * Coords.CHUNK_SIZE + AFFECTED.x
	return corruption.size() > idx and corruption[idx] == 1 \
		and int(owner.call("get_ground_item_count", STOCK, "wood.log")) == 2

func write_case(session: Object) -> bool:
	var absolute := ProjectSettings.globalize_path(str(session.call("slot_dir")))
	if DirAccess.dir_exists_absolute(absolute) or FileAccess.file_exists(absolute):
		push_error("Disk witness refuses to use an existing slot")
		return false
	if DirAccess.make_dir_recursive_absolute(absolute.get_base_dir()) != OK:
		return false
	var blocker := FileAccess.open(absolute, FileAccess.WRITE)
	if blocker == null:
		return false
	blocker.store_string("synthetic directory blocker")
	blocker.close()
	var streamer := Streamer.new(false)
	streamer.set_disk_provider(session)
	var key := Coords.chunk_key(TARGET)
	var chunk: Object = Generator.generate(TARGET, Coords.SEED, {}, false)
	var stock: Dictionary = chunk.call("add_ground_items", STOCK, "wood.log", 2)
	var active: Dictionary = streamer.get("_active")
	active[key] = chunk
	streamer.call("_queue_erase", key)
	var impact: Dictionary = streamer.corrupt_area(STRIKE, 1, 10.0)
	streamer.call("_drain_one_op")
	var failed: bool = not bool(session.call("save_world", Vector2i.ZERO, 10.0, {}))
	var failure_reason: String = str(session.call("last_save_error"))
	var expected_error: bool = failure_reason.begins_with("cannot create save directory") \
		or failure_reason.begins_with("cannot open history page for write")
	var retained: bool = is_same(session.call("load_modified_chunk", key), chunk) and mixed_state(chunk)
	var no_commit: bool = not bool(session.call("has_save_file"))
	var removed := DirAccess.remove_absolute(absolute) == OK
	var retry: bool = removed and bool(session.call("save_world", Vector2i.ZERO, 10.0, {}))
	var committed: bool = bool(session.call("has_save_file"))
	streamer.free()
	var ok: bool = bool(stock.get("ok", false)) and bool(impact.get("ok", false)) \
		and not active.has(key) and failed and expected_error and retained and no_commit and retry and committed
	print("UF_960_DISK write=%d failure_retained=%d retry=%d" % [int(ok), int(failed and expected_error and retained and no_commit), int(retry and committed)])
	return ok

func read_case(session: Object) -> bool:
	var report: Dictionary = session.call("load_world")
	var got: Object = session.call("load_modified_chunk", Coords.chunk_key(TARGET))
	var verified: bool = bool(report.get("ok", false)) and mixed_state(got)
	print("UF_960_DISK cold=%d" % int(verified))
	return verified

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0] not in ["--uf-960-disk-write", "--uf-960-disk-read"]:
		quit(2)
		return
	var session := Save.new(SLOT)
	var verified := write_case(session) if args[0] == "--uf-960-disk-write" else read_case(session)
	quit(0 if verified else 1)
