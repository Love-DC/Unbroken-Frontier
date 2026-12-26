extends SceneTree

const Stream := preload("res://scripts/world/chunk_streamer.gd")
const Save := preload("res://scripts/world/world_save.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Plants := preload("res://scripts/world/plant_ecology.gd")
const Types := preload("res://scripts/world/plant_types.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const CENTER := Vector2i(-1, -4)
const CUT := 1280.0
const END := 1320.0
var failures := 0


func check(ok: bool, label: String) -> bool:
	if not ok:
		print("[FAIL] ", label)
		failures += 1
	return ok


func _initialize() -> void:
	run()
	print("failures=", failures)
	quit(int(failures > 0))


func signature(view: Object) -> Array:
	var result := []
	for y in range(-1, 2):
		for x in range(-1, 2):
			var shadow: Object = view.snapshot(CENTER + Vector2i(x, y))
			result.append([Plants.signature(shadow), shadow.plant_updated.duplicate(), shadow.plant_next_slice])
	return result


func run() -> void:
	var slot := "checkpoint_%s_%s" % [OS.get_process_id(), Time.get_ticks_usec()]
	var writer := Save.new(slot)
	var stream := Stream.new()
	stream.set_disk_provider(writer)
	var owner: Object
	for coord in [CENTER, CENTER + Vector2i.RIGHT]:
		var data: Object = Generator.generate(coord)
		if coord == CENTER:
			owner = data
		var cells := []
		for i in 1024:
			if data.plant_type[i] == Types.WILD and data.corruption[i] == 0:
				cells.append(i)
		if not check(not cells.is_empty(), "wild cells %s" % coord):
			stream.free()
			return
		for i in 16384:
			var at := 1.0 + floorf(float(i) / 10.0)
			data.record_plant_history_event(at, cells[(i * 73) % cells.size()],
				Plants.HISTORY_GRAZE, 0.125, false)
		writer.save_modified_chunk(data)
	var view: Object = stream._prepare_ecology_history(owner, CUT)
	view.begin_tick(64)
	check(view.advance_to(CUT, 64) == 64, "reference prefix")
	var expected := signature(view)
	var saving := Time.get_ticks_usec()
	var ok := writer.save_world(CENTER, 1640.0, {})
	print("save_us=", Time.get_ticks_usec() - saving)
	if not check(ok, writer.last_save_error()):
		stream.free()
		return
	var size := 0
	var pages := 0
	for name in DirAccess.get_files_at(writer.slot_dir()):
		var length := FileAccess.open(writer.slot_dir().path_join(name), FileAccess.READ).get_length()
		size += length
		if name.ends_with(".bin"):
			pages += length
	print("slot_bytes=", size, " page_bytes=", pages)
	stream.free()
	var reader := Save.new(slot)
	var loading := Time.get_ticks_usec()
	var result := reader.load_world()
	print("load_us=", Time.get_ticks_usec() - loading)
	if not check(result.get("ok", false), str(result.get("error", ""))):
		return
	var fresh := Stream.new()
	fresh.set_disk_provider(reader)
	var loaded: Object = reader.load_modified_chunk(Coords.chunk_key(CENTER))
	var start := Time.get_ticks_usec()
	var resumed: Object = fresh._prepare_ecology_history(loaded, CUT)
	var origin: float = resumed.clock()
	resumed.begin_tick(64)
	var steps: int = resumed.advance_to(CUT, 64)
	print("resume_us=", Time.get_ticks_usec() - start, " initial_clock=", origin, " slices=", steps)
	check(signature(resumed) == expected, "nine-chunk prefix")
	check(origin == CUT, "checkpoint used")
	resumed.begin_tick(2)
	resumed.advance_to(END, 2)
	var control := Stream.new()
	control.set_disk_provider(reader)
	var full: Object = control._prepare_ecology_history(loaded, 0.0)
	check(full.clock() == 0.0, "earlier query")
	full.begin_tick(66)
	full.advance_to(END, 66)
	check(signature(full) == signature(resumed), "suffix equals full replay")
	var fauna: Object = fresh._prepare_fauna_history(loaded, CUT)
	check(fauna.clock() == CUT and signature(fauna) == expected, "fauna resume")
	# A second disk generation must retain the exact cursor and event order.
	check(reader.save_world(CENTER, 1640.0, {}), "second save")
	var again := Save.new(slot)
	check(again.load_world().get("ok", false), "second load")
	var repeat := Stream.new()
	repeat.set_disk_provider(again)
	var next: Object = repeat._prepare_fauna_history(again.load_modified_chunk(loaded.key), END)
	next.begin_tick(66)
	next.advance_to(END, 66)
	check(signature(next) == signature(full), "second generation replay")
	repeat.free()
	var neighbour: Object = reader.load_modified_chunk(Coords.chunk_key(CENTER + Vector2i.RIGHT))
	neighbour.record_plant_history_event(CUT, 0, Plants.HISTORY_CLEAR)
	var late := Stream.new()
	late.set_disk_provider(reader)
	check(late._prepare_fauna_history(loaded, CUT).clock() == 0.0, "late neighbour invalidates")
	late.free()
	control.free()
	fresh.free()
