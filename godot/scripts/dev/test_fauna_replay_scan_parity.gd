extends SceneTree

## Exact shadow-cell and event equivalence; headless with a fresh user://.
const History := preload("res://scripts/world/plant_history_view.gd")
const Archive := preload("res://scripts/world/plant_history_archive_source.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Plant := preload("res://scripts/world/plant_ecology.gd")
const PlantType := preload("res://scripts/world/plant_types.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const COORD := Vector2i(1, -2)
const PAGE := "history-negative-fixture.zst"
var passed := 0
var total := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_REPLAY_SCAN_CASE gate=%d pass=%d" % [total, int(ok)])


func _source(archive: Object) -> Object:
	var data: Object = Chunk.new(COORD)
	for idx in [1, 2, 35]:
		data.plant_type[idx] = PlantType.WILD
		data.plant_biomass[idx] = 10.0
		data.plant_flags[idx] = PlantType.FLAG_ROOTS
	data.call("set_plant_history_archive_source", archive, Coords.chunk_key(COORD))
	return data


func _view(data: Object) -> Object:
	var view := History.new()
	view.add_chunk(data)
	return view


func _cell(idx: int) -> Vector2i:
	return Coords.chunk_to_world_origin(COORD) + Vector2i(idx % Coords.CHUNK_SIZE, floori(float(idx) / float(Coords.CHUNK_SIZE)))


func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_cmdline_user_args() != PackedStringArray(["--uf-replay-scan-witness"]) \
			or not OS.get_environment("APPDATA").replace("\\", "/").get_file().begins_with("uf-replay-witness-") \
			or DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists("user://" + PAGE):
		quit(2)
		return
	var clean := Archive.new(ProjectSettings.globalize_path("user://"))
	var data := _source(clean)
	var reference := _view(data)
	var candidate := _view(data)
	var scan: Dictionary = {}
	var unchanged: Dictionary = data.call("serialize_for_save")
	var same := true
	for idx in [1, 35, 2, 12, 1, 2]:
		same = same and reference.call("cell_at", _cell(idx), 10.0) == candidate.call("cell_at", _cell(idx), 10.0, scan)
	var key := Coords.chunk_key(COORD)
	_check(same and int(scan.get("drained", {}).get(key, -1)) == 1)
	_check(data.call("serialize_for_save") == unchanged \
			and reference.call("snapshot", COORD).call("serialize_for_save") \
			== candidate.call("snapshot", COORD).call("serialize_for_save"))
	var prior: Dictionary = reference.call("cell_at", _cell(1), 10.0)
	var bite := {"sequence": 1, "time": 10.0, "cell": 1, "amount": 2.0, "kind": Plant.HISTORY_GRAZE}
	var notified := bool(reference.call("record_event", COORD, bite)) and bool(candidate.call("record_event", COORD, bite))
	var fresh_scan: Dictionary = {}
	var expected: Dictionary = reference.call("cell_at", _cell(1), 10.0)
	var next: Dictionary = candidate.call("cell_at", _cell(1), 10.0, fresh_scan)
	_check(notified and next == expected and float(next.get("biomass", 0.0)) < float(prior.get("biomass", 0.0)) \
			and reference.call("snapshot", COORD).call("serialize_for_save") \
			== candidate.call("snapshot", COORD).call("serialize_for_save"))
	var archived := Archive.new(ProjectSettings.globalize_path("user://"))
	var file := FileAccess.open_compressed("user://" + PAGE, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		quit(2)
		return
	file.store_var([{"sequence": 1, "time": 8.0, "cell": 1, "amount": 2.5, "kind": Plant.HISTORY_GRAZE}])
	file.close()
	var manifest_ok := archived.replace_manifest({"version": 3, "chunks": {key: {
		"count": 1, "pages": [{"file": PAGE, "count": 1, "first_time": 8.0, "last_time": 8.0,
			"first_sequence": 1, "last_sequence": 1}]}}})
	var data_with_page := _source(archived)
	var page_ref := _view(data_with_page)
	var page_candidate := _view(data_with_page)
	var page_expected: Dictionary = page_ref.call("cell_at", _cell(1), 10.0)
	# Deliberately reuse the previous dictionary with the same chunk/time but
	# a different view. An archive-backed read must not inherit a zero page.
	var page_actual: Dictionary = page_candidate.call("cell_at", _cell(1), 10.0, scan)
	_check(manifest_ok and archived.event_count(key) == 1 and page_actual == page_expected \
			and float(page_actual.get("biomass", 0.0)) < float(prior.get("biomass", 0.0)) \
			and int(scan.get("drained", {}).get(key, -1)) == 0 \
			and page_ref.call("snapshot", COORD).call("serialize_for_save") \
			== page_candidate.call("snapshot", COORD).call("serialize_for_save"))
	print("UF_REPLAY_SCAN_RESULT passed=%d total=%d" % [passed, total])
	quit(0 if passed == 4 and total == 4 else 1)
