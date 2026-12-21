extends SceneTree
const Controller = preload("res://scripts/dev/colony_exploration.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const SLOT := "uf_986_disposable_joint"

class ObservedSave:
	extends "res://scripts/world/world_save.gd"
	var nonempty_stages := 0
	func _init(slot_name: String = "default") -> void:
		super(slot_name)
	func stage_chunks(chunks: Array) -> int:
		if not chunks.is_empty():
			nonempty_stages += 1
		return super.stage_chunks(chunks)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-986-real-joint"]):
		quit(2)
		return
	var session := ObservedSave.new(SLOT)
	if session.has_save_file():
		quit(3)
		return
	var world := Controller.new()
	var streamer := Streamer.new(false)
	world.set("_session", session)
	world.set("_session_slot", SLOT)
	world.set("_streamer", streamer)
	streamer.set_disk_provider(session)
	var at := Vector2i(1, 0)
	var local := Vector2i(2, 12)
	var data: Object = Generator.generate(at, Coords.SEED, {}, false)
	var result: Dictionary = data.call("add_ground_items", local, "wood.log", 2)
	var active: Dictionary = streamer.get("_active")
	var key := Coords.chunk_key(at)
	active[key] = data
	var saved: Dictionary = world.call("player_save", false)
	var written: bool = bool(result.get("ok", false)) and bool(saved.get("ok", false)) and session.has_save_file()
	var new_session := ObservedSave.new(SLOT)
	var loaded: Dictionary = new_session.load_world()
	var read: Object = new_session.load_modified_chunk(key)
	var recovered := bool(loaded.get("ok", false)) and read != null \
		and int(read.call("get_ground_item_count", local, "wood.log")) == 2
	var one: bool = session.nonempty_stages == 1
	print("UF_986_JOINT write=%d one_nonempty_stage=%d read=%d" % [int(written), int(one), int(recovered)])
	for key_name in ["_frontier_view", "_underground_view", "_frontier_runtime"]:
		var loose: Variant = world.get(key_name)
		if loose is Node and loose.get_parent() == null:
			loose.free()
	world.free()
	streamer.free()
	quit(0 if written and one and recovered else 1)
