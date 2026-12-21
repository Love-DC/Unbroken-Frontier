extends SceneTree

const Streamer := preload("res://scripts/world/chunk_streamer.gd")
const Rules := preload("res://scripts/world/plant_ecology.gd")
const History := preload("res://scripts/world/plant_history_view.gd")
const Archive := preload("res://scripts/world/plant_history_archive_source.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const OWNER := Vector2i(-2, 1)
const EAST := Vector2i(-1, 1)
const AT := 16 * 32


class RefStreamer extends Streamer:
	func _fauna_live_plant_projection_is_current(data: Object, idx: int, at_time: float,
			_scan_history_gate: Variant = null) -> bool:
		if data == null or not is_finite(at_time) or at_time < 0.0 \
				or idx < 0 or idx >= Coords.CHUNK_SIZE * Coords.CHUNK_SIZE:
			return false
		if data.has_method("has_unapplied_plant_history_events") \
				and bool(data.call("has_unapplied_plant_history_events")):
			return false
		if data.has_method("has_applied_plant_history_event_after") \
				and bool(data.call("has_applied_plant_history_event_after", at_time)):
			return false
		var expected_cursor: float = floor(at_time / Rules.SPREAD_INTERVAL) * Rules.SPREAD_INTERVAL
		var live_cursor: float = maxf(0.0, float(data.get("plant_next_slice")))
		if live_cursor + 0.0001 < expected_cursor or live_cursor > at_time + 0.0001 \
				or float(data.plant_updated[idx]) > at_time + 0.0001:
			return false
		var checkpoint: float = float(data.get("plant_history_checkpoint_time"))
		return checkpoint < 0.0 or at_time + 0.0001 >= checkpoint


class CountedChunk extends RefCounted:
	var plant_next_slice := 0.0
	var plant_updated := PackedFloat32Array([0.0])
	var plant_history_checkpoint_time := -1.0
	var unapplied := false
	var future := false
	var pending_calls := 0
	var future_calls := 0

	func has_unapplied_plant_history_events() -> bool:
		pending_calls += 1
		return unapplied

	func has_applied_plant_history_event_after(_at_time: float) -> bool:
		future_calls += 1
		return future


var checks := 0
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(test: bool) -> void:
	checks += 1
	passed += int(test)


func _gate_matrix(a: Node, b: Node) -> void:
	var old_checks := 0
	var new_checks := 0
	var valid := true
	for i in 8:
		var x := CountedChunk.new()
		var y := CountedChunk.new()
		for cell: CountedChunk in [x, y]:
			match i:
				1: cell.plant_next_slice = 20.0
				2: cell.plant_updated[0] = 11.0
				3: cell.plant_history_checkpoint_time = 11.0
				4: cell.unapplied = true
				5: cell.future = true
		var time := 25.0 if i == 6 else (-1.0 if i == 7 else 10.0)
		var good_a: bool = a.call("_fauna_live_plant_projection_is_current", x, 0, time)
		var good_b: bool = b.call("_fauna_live_plant_projection_is_current", y, 0, time)
		var calls_a := x.pending_calls + x.future_calls
		var calls_b := y.pending_calls + y.future_calls
		var expect_b := 2 if i == 0 or i == 5 else (1 if i == 4 else 0)
		valid = valid and good_a == good_b and good_b == (i == 0) and calls_b == expect_b
		old_checks += calls_a
		new_checks += calls_b
	_check(valid and old_checks == 13 and new_checks == 5)


func _world() -> Vector2i:
	return Coords.chunk_to_world_origin(EAST) + Vector2i(0, 16)


func _chunks(stream: Node, archive: Object) -> Dictionary:
	var owner := Chunk.new(OWNER)
	var live := Chunk.new(EAST)
	live.plant_type[AT] = Plants.BERRY_BUSH
	live.plant_biomass[AT] = 4.0
	live.plant_history_checkpoint_time = 11.0
	live.set_plant_history_archive_source(archive, live.key)
	var earlier := History.new(Coords.SEED, false)
	earlier.add_chunk(owner)
	earlier.add_chunk(live)
	earlier.begin_tick(2)
	stream.set("_active", {owner.key: owner, live.key: live})
	stream.set("_fauna_history_by_chunk", {owner.key: {"view": earlier}})
	return {"owner": owner, "live": live, "view": earlier}


func _digest(view: Object, coord: Vector2i) -> String:
	var shadow: Object = view.call("snapshot", coord)
	return JSON.stringify(shadow.serialize(), "", true)


func _archive(root: String) -> Dictionary:
	var events: Array = [
		{"time": 6.0, "sequence": 1, "cell": AT, "kind": Rules.HISTORY_GRAZE, "amount": 0.25, "projection_applied": false},
		{"time": 11.0, "sequence": 2, "cell": AT, "kind": Rules.HISTORY_GRAZE, "amount": 0.25, "projection_applied": false},
	]
	var f := FileAccess.open_compressed(root.path_join("events.zstd"), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return {}
	f.store_var(Archive.pack_page(events), false)
	f.close()
	var entries := {}
	entries[Coords.chunk_key(EAST)] = {"count": 2, "pages": [{"file": "events.zstd", "count": 2}]}
	return {"version": 4, "chunks": entries}


func _historical(a: Node, b: Node, root: String) -> void:
	var manifest := _archive(root)
	var ark_a := Archive.new(root)
	var ark_b := Archive.new(root)
	if manifest.is_empty() or not ark_a.replace_manifest(manifest) or not ark_b.replace_manifest(manifest):
		return
	var x := _chunks(a, ark_a)
	var y := _chunks(b, ark_b)
	var pre_live := JSON.stringify(x.live.serialize(), "", true)
	var old_gate: bool = a.call("_fauna_live_plant_projection_is_current", x.live, AT, 10.0)
	var new_gate: bool = b.call("_fauna_live_plant_projection_is_current", y.live, AT, 10.0)
	_check(not old_gate and not new_gate and ark_a.cached_page_count() == 1 and ark_b.cached_page_count() == 0)
	var old_cell: Dictionary = a.call("_fauna_plant_at_at_time", _world(), 10.0, x.owner)
	var new_cell: Dictionary = b.call("_fauna_plant_at_at_time", _world(), 10.0, y.owner)
	var ca: Dictionary = x.view.get("_archive_cursor_by_chunk")
	var cb: Dictionary = y.view.get("_archive_cursor_by_chunk")
	_check(old_cell == new_cell and int(old_cell.get("species", Plants.NONE)) == Plants.BERRY_BUSH
		and int(ca.get(Coords.chunk_key(EAST))) == 1 and ca == cb and ark_b.cached_page_count() == 1)
	old_cell = a.call("_fauna_plant_at_at_time", _world(), 20.0, x.owner)
	new_cell = b.call("_fauna_plant_at_at_time", _world(), 20.0, y.owner)
	_check(old_cell == new_cell and int(old_cell.get("species", Plants.NONE)) == Plants.BERRY_BUSH
		and int(ca.get(Coords.chunk_key(EAST))) == 2 and ca == cb
		and _digest(x.view, EAST) == _digest(y.view, EAST) and _digest(x.view, OWNER) == _digest(y.view, OWNER)
		and float(x.view.call("clock")) == 20.0 and float(y.view.call("clock")) == 20.0)
	_check(pre_live == JSON.stringify(x.live.serialize(), "", true) and pre_live == JSON.stringify(y.live.serialize(), "", true)
		and ark_a.cached_page_count() <= Archive.MAX_CACHED_PAGES and ark_b.cached_page_count() <= Archive.MAX_CACHED_PAGES)


func _run() -> void:
	var isolated := OS.get_environment("UF_CI_ISOLATED_PROFILE")
	if isolated.is_empty() or isolated != OS.get_environment("APPDATA"):
		quit(2)
		return
	var root_dir := isolated.path_join("projection-reject-" + str(Time.get_ticks_usec()))
	if DirAccess.make_dir_recursive_absolute(root_dir) != OK:
		quit(2)
		return
	var a := RefStreamer.new(false)
	var b := Streamer.new(false)
	_gate_matrix(a, b)
	_historical(a, b, root_dir)
	a.free()
	b.free()
	print("UF_PROJECTION_PARITY passed=%d total=%d" % [passed, checks])
	quit(0 if passed == 5 and checks == 5 else 1)
