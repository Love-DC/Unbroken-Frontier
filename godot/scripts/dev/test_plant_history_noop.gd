extends SceneTree

const SOURCE := "res://scripts/world/plant_history_view.gd"
const History := preload(SOURCE)
const Archive := preload("res://scripts/world/plant_history_archive_source.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Rules := preload("res://scripts/world/plant_ecology.gd")
const REPEATS := 40000
const LEFT := Vector2i(-2, 1)
const RIGHT := Vector2i(-1, 1)
const INDEX_A := 16 * 32 + 31
const INDEX_B := 16 * 32

func _initialize() -> void:
	_run.call_deferred()

func _old_script() -> GDScript:
	var source := FileAccess.get_file_as_string(SOURCE)
	var first := source.find("\t# Every registered chunk already owns both cursor entries.")
	var last := source.find("\twhile true:", first)
	if first < 0 or last <= first or not source.begins_with("class_name PlantHistoryView\n"):
		return null
	var replacement := "\tvar archive_key: String = str(data.get(\"_plant_history_archive_key\"))\n"
	var code := (source.substr(0, first) + replacement + source.substr(last)).trim_prefix("class_name PlantHistoryView\n")
	var script := GDScript.new()
	script.source_code = code
	return script if script.reload() == OK else null

func _pair(view: Object, archive: Object = null) -> Dictionary:
	var left := Chunk.new(LEFT)
	var right := Chunk.new(RIGHT)
	left.plant_type[INDEX_A] = Plants.BERRY_BUSH
	left.plant_biomass[INDEX_A] = 4.0
	right.plant_type[INDEX_B] = Plants.BERRY_BUSH
	right.plant_biomass[INDEX_B] = 4.0
	if archive != null:
		left.set_plant_history_archive_source(archive, left.key)
		right.set_plant_history_archive_source(archive, right.key)
	view.call("add_chunk", left)
	view.call("add_chunk", right)
	view.call("begin_tick", 2)
	return {"view": view, "left": left, "right": right}

func _world(coord: Vector2i, i: int) -> Vector2i:
	return Coords.chunk_to_world_origin(coord) + Vector2i(i % 32, i / 32)

func _state(lane: Dictionary) -> String:
	var view: Object = lane.view
	var left: Object = view.call("snapshot", LEFT)
	var right: Object = view.call("snapshot", RIGHT)
	return JSON.stringify([left.serialize(), right.serialize(), view.call("clock"), view.call("last_tick_slices"),
		view.call("remaining_tick_budget"), view.call("last_tick_budget_exhausted"),
		view.get("_event_cursor_by_chunk"), view.get("_archive_cursor_by_chunk"),
		view.get("_latest_applied_event_time"), view.get("_archive_generation_by_chunk")], "", true)

func _page(root: String, name: String, events: Array) -> bool:
	var f := FileAccess.open_compressed(root.path_join(name), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_var(events, false)
	f.close()
	return true

func _regrow(biomass: float, seconds: float) -> float:
	return minf(Plants.max_biomass(Plants.BERRY_BUSH),
		biomass + Plants.regrow_rate(Plants.BERRY_BUSH) * seconds)

func _projection(old: GDScript, root: String) -> bool:
	var archive_a := Archive.new(root)
	var archive_b := Archive.new(root)
	var a := _pair(old.new(Coords.SEED, false), archive_a)
	var b := _pair(History.new(Coords.SEED, false), archive_b)
	var x := _world(LEFT, INDEX_A)
	var y := _world(RIGHT, INDEX_B)
	var left_new := {}
	var right_new := {}
	var final_cells: Array[Dictionary] = []
	var clocks: Array[float] = []
	for lane in [a, b]:
		var view: Object = lane.view
		var pre: Dictionary = view.call("cell_at", x, 2.0)
		if float(pre.get("biomass", -1.0)) != 4.0:
			print("UF_HISTORY_NOOP projection_stage=1")
			return false
		var left: Object = lane.left
		var right: Object = lane.right
		var l: Dictionary = left.call("record_plant_history_event", 5.0, INDEX_A, Rules.HISTORY_GRAZE, 0.25, false)
		var r: Dictionary = right.call("record_plant_history_event", 10.0, INDEX_B, Rules.HISTORY_GRAZE, 0.5, false)
		if not bool(l.get("ok")) or not bool(r.get("ok")):
			print("UF_HISTORY_NOOP projection_stage=2")
			return false
		var left_cell: Dictionary = view.call("cell_at", x, 10.0)
		var right_cell: Dictionary = view.call("cell_at", y, 10.0)
		if not is_equal_approx(float(left_cell.get("biomass", -1.0)), _regrow(3.75, 5.0)) \
				or not is_equal_approx(float(right_cell.get("biomass", -1.0)), 3.5):
			print("UF_HISTORY_NOOP projection_stage=3")
			return false
		left_new = l.event
		right_new = r.event
	if _state(a) != _state(b):
		print("UF_HISTORY_NOOP projection_stage=4")
		return false
	var next_event := {"time": 12.0, "sequence": 2, "cell": INDEX_A,
		"kind": Rules.HISTORY_GRAZE, "amount": 0.25, "projection_applied": false}
	if not _page(root, "page.zstd", [left_new, next_event]) \
			or not _page(root, "right.zstd", [right_new]):
		print("UF_HISTORY_NOOP projection_stage=5")
		return false
	var key := Coords.chunk_key(LEFT)
	var entries := {}
	entries[key] = {"count": 2, "pages": [{"file": "page.zstd", "count": 2}]}
	entries[Coords.chunk_key(RIGHT)] = {"count": 1, "pages": [{"file": "right.zstd", "count": 1}]}
	var manifest := {"version": 3, "chunks": entries}
	if not archive_a.replace_manifest(manifest) or not archive_b.replace_manifest(manifest):
		print("UF_HISTORY_NOOP projection_stage=6")
		return false
	for lane in [a, b]:
		var view: Object = lane.view
		var left: Object = lane.left
		# Production save moves the already consumed pending event into archive.
		# Clear the same shared buffer previously supplied to the view.
		var right: Object = lane.right
		var shared: Array = left.call("plant_history_events_in_time_order")
		var right_shared: Array = right.call("plant_history_events_in_time_order")
		shared.clear()
		right_shared.clear()
		var next: Dictionary = view.call("cell_at", x, 12.0)
		if not is_equal_approx(float(next.get("biomass", -1.0)), _regrow(3.75, 7.0) - 0.25):
			print("UF_HISTORY_NOOP projection_stage=7")
			return false
		var next_y: Dictionary = view.call("cell_at", y, 20.0)
		final_cells.append(next_y)
		clocks.append(float(view.call("clock")))
	var equal := _state(a) == _state(b) and final_cells[0] == final_cells[1]
	var valid_bucket := int(final_cells[0].get("species", Plants.NONE)) == Plants.BERRY_BUSH \
		and is_equal_approx(float(final_cells[0].get("biomass", -1.0)), _regrow(3.5, 10.0))
	var ready := clocks[0] == 20.0 and clocks[1] == 20.0
	print("UF_HISTORY_NOOP rollover=%d%d%d" % [int(equal), int(valid_bucket), int(ready)])
	print("UF_HISTORY_NOOP projection_stage=%d" % (0 if equal and valid_bucket and ready else 8))
	return equal and valid_bucket and ready


func _timed(view: Object) -> Vector2i:
	var x := _world(LEFT, INDEX_A)
	var y := _world(RIGHT, INDEX_B)
	var total := 0
	var start := Time.get_ticks_usec()
	for i in range(REPEATS):
		var got: Dictionary = view.call("cell_at", x if i % 2 == 0 else y, 10.0)
		total += int(got.get("biomass", 0.0))
	return Vector2i(Time.get_ticks_usec() - start, total)

func _compare(old: GDScript, root: String, attached: bool) -> bool:
	var a := _pair(old.new(Coords.SEED, false), Archive.new(root) if attached else null)
	var b := _pair(History.new(Coords.SEED, false), Archive.new(root) if attached else null)
	_timed(a.view)
	_timed(b.view)
	var a1 := _timed(a.view)
	var b1 := _timed(b.view)
	var b2 := _timed(b.view)
	var a2 := _timed(a.view)
	var equal := a1.y == REPEATS * 4 and a1.y == b1.y and b1.y == b2.y and b2.y == a2.y and _state(a) == _state(b)
	print("UF_HISTORY_NOOP path=%s parity=%d calls=%d times=%d,%d,%d,%d" %
		["attached" if attached else "bare", int(equal), REPEATS, a1.x / 1000, b1.x / 1000, b2.x / 1000, a2.x / 1000])
	return equal

func _run() -> void:
	var old := _old_script()
	var isolated := OS.get_environment("UF_CI_ISOLATED_PROFILE")
	if old == null or isolated.is_empty() or isolated != OS.get_environment("APPDATA"):
		quit(2)
		return
	var root := isolated.path_join("history-noop-fixture-" + str(Time.get_ticks_usec()))
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		quit(2)
		return
	var projection := _projection(old, root)
	var attached := _compare(old, root, true)
	var bare := _compare(old, root, false)
	print("UF_HISTORY_NOOP gates=%d%d%d" % [int(projection), int(attached), int(bare)])
	quit(0 if projection and attached and bare else 1)
