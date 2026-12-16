extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

const Contract := preload("res://scripts/world/world_bounds_save.gd")
const Save := preload("res://scripts/world/world_save.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Origin := Vector2i(-17, -24)

var checks := 0
var failed := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL: ", label)
	return ok


func write(path: String, raw: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var fp := FileAccess.open(path, FileAccess.WRITE)
	if fp == null:
		return false
	fp.store_string(raw)
	fp.close()
	return true


func round_trip(raw: Dictionary) -> Dictionary:
	return Contract.from_world(JSON.parse_string(JSON.stringify(raw, "  ")))


func rejected(raw: Dictionary, reason: String) -> void:
	var decoded := Contract.from_world(raw)
	check(not decoded.ok and str(decoded.error).contains(reason) and not decoded.has("bounds"),
		"rejects " + reason)


func run() -> void:
	if Guard.exact_home("uf-world-bounds-save-test.").is_empty() \
			or not Guard.safe_tree(ProjectSettings.globalize_path("user://").trim_suffix("/")) \
			or FileAccess.file_exists("user://saves") or DirAccess.dir_exists_absolute("user://saves") \
			or FileAccess.file_exists("user://mods") or DirAccess.dir_exists_absolute("user://mods"):
		quit(2)
		return
	for version in range(1, 6):
		var result := Contract.from_world({"format": "uf_world", "version": version})
		check(result.ok and result.bounds == null, "legacy root %d remains unlimited" % version)

	var source := Save.new("original_unlimited")
	var chunk: Object = Generator.generate(Origin)
	chunk.modified = true
	if not check(source.save_world(Origin, 12.0, {}, [chunk]), "real default WorldSave writes v4"):
		quit(1)
		return
	var path: String = source.save_path()
	var source_hash := FileAccess.get_sha256(path)
	var original: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var real := Save.new("original_unlimited")
	var original_result := real.load_world()
	check(original.version == 4 and original_result.ok and real.has_modified_chunk("-17,-24")
		and Contract.from_world(original).bounds == null, "real old disk slot keeps far outside negative chunk in unlimited world")
	var new_unlimited := Save.new("modern_unlimited")
	var selected := new_unlimited.configure_new_world_mods({"uf.fog_of_war": false})
	check(selected.ok and new_unlimited.save_world(Origin, 12.0, {}, [chunk]), "real explicitly configured unlimited writer still uses v5")
	var modern: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(new_unlimited.save_path()))
	check(modern.version == 5 and Contract.from_world(modern).bounds == null, "real modern v5 remains unlimited without metadata")

	var archive_dir := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--legacy-fixture="):
			archive_dir = arg.trim_prefix("--legacy-fixture=")
	var old := Save.new("old_pinned_v5")
	if check(not archive_dir.is_empty(), "real prior v5 from old menu provided"):
		var old_json := FileAccess.get_file_as_string(archive_dir.path_join("world.json"))
		var package := FileAccess.get_file_as_string(archive_dir.path_join("fixture.workrate.json"))
		check(not old_json.is_empty() and not package.is_empty() and write(old.save_path(), old_json)
			and write("user://mods/fixture.workrate.json", package), "copy prior v5 and pinned package into expendable slots")
		var old_sha := FileAccess.get_sha256(old.save_path())
		var legacy: Variant = JSON.parse_string(old_json)
		var loaded := old.load_world()
		check(legacy.version == 5 and legacy.official_mods.version == 2 and loaded.ok
			and Contract.from_world(legacy).bounds == null and not loaded.official_mod_rules.enabled["uf.fog_of_war"]
			and loaded.official_mod_rules.digests == legacy.official_mods.digests
			and old_sha == FileAccess.get_sha256(old.save_path()), "actual v5 legacy menu save remains infinite, pinned and unchanged")

	var finite := modern.duplicate(true)
	var payload := Contract.encode_finite(Origin, Origin + Vector2i(2, 2)).payload as Dictionary
	finite["version"] = 6
	finite["world_bounds"] = payload
	var in_tile := Origin * 32
	var end_tile := in_tile + Vector2i(64, 64)
	finite.exploration.cells = [[in_tile.x, in_tile.y, 2, 0, 0, 0, 0, 0, 0],
		[end_tile.x - 1, end_tile.y - 1, 2, 0, 0, 0, 0, 0, 0]]
	var original_data_hash := JSON.stringify(finite, "", true, true).sha256_text()
	var decoded := round_trip(finite)
	check(decoded.ok and decoded.payload == payload and decoded.bounds.contains_chunk(Origin)
		and decoded.bounds.contains_tile(end_tile - Vector2i.ONE) and not decoded.bounds.contains_tile(end_tile),
		"future finite payload round-trips exact half-open negative chunk rectangle")
	decoded.payload.min_chunk[0] = 0
	check(round_trip(finite).payload == payload and JSON.stringify(finite, "", true, true).sha256_text() == original_data_hash,
		"canonical output detached; reader never rewrites source")

	var v5_with_bounds := finite.duplicate(true)
	v5_with_bounds.version = 5
	rejected(v5_with_bounds, "unlimited root")
	var v6_without_bounds := finite.duplicate(true)
	v6_without_bounds.erase("world_bounds")
	rejected(v6_without_bounds, "supported world_bounds snapshot")
	var unsupported := finite.duplicate(true)
	unsupported.version = 7
	rejected(unsupported, "Unsupported world version")
	for pair in [[-17], [-17, -24, 0], [-17.5, -24], ["-17", -24],
			[true, -24], [INF, -24], [NAN, -24], [-2147483649, -24]]:
		var bad := finite.duplicate(true)
		bad.world_bounds.min_chunk = pair
		rejected(bad, "exact integer chunk corner")
	for end in [[-17, -24], [-18, -20]]:
		var bad := finite.duplicate(true)
		bad.world_bounds.max_chunk_exclusive = end
		rejected(bad, "empty or inverted")
	var huge := finite.duplicate(true)
	huge.world_bounds.max_chunk_exclusive = [32768, 0]
	rejected(huge, "safe world-pixel extent")
	var extra := finite.duplicate(true)
	extra.world_bounds["crop_map"] = true
	rejected(extra, "supported world_bounds snapshot")
	var unknown := finite.duplicate(true)
	unknown.world_bounds.schema = 2
	rejected(unknown, "supported world_bounds snapshot")
	var camera_out := finite.duplicate(true)
	camera_out.camera_chunk = [end_tile.x / 32.0, Origin.y]
	rejected(camera_out, "camera chunk")
	var chunk_out := finite.duplicate(true)
	chunk_out.modified_chunks[0].coord = [Origin.x - 1, Origin.y]
	rejected(chunk_out, "is outside finite bounds")
	var key_bad := finite.duplicate(true)
	key_bad.modified_chunks[0].key = "-017,-24"
	rejected(key_bad, "noncanonical")
	var duplicate := finite.duplicate(true)
	duplicate.modified_chunks.append(duplicate.modified_chunks[0].duplicate(true))
	rejected(duplicate, "duplicate key")
	var archive_out := finite.duplicate(true)
	archive_out.plant_history_archive_manifest.chunks["-18,-24"] = {"pages": [], "count": 0}
	rejected(archive_out, "no matching finite chunk")
	var fog_out := finite.duplicate(true)
	fog_out.exploration.cells[1][0] = end_tile.x
	rejected(fog_out, "Exploration cell 1 is outside")

	var future := finite.duplicate(true)
	future.version = 7
	var candidate := Save.new("prototype_future_finite")
	check(write(candidate.save_path(), JSON.stringify(future, "  ")), "write future sample only in disposable profile")
	var finite_hash := FileAccess.get_sha256(candidate.save_path())
	var unsupported_reader := candidate.load_world()
	check(not unsupported_reader.ok and "unsupported save version" in unsupported_reader.error and finite_hash != ""
		and finite_hash == FileAccess.get_sha256(candidate.save_path()), "current supported WorldSave explicitly rejects future finite root without rewriting it")
	check(not candidate.save_world(Vector2i.ZERO, 12.0, {}) and finite_hash == FileAccess.get_sha256(candidate.save_path()),
		"failed finite read cannot be overwritten by current writer")
	var bad_slot := Save.new("prototype_invalid_extent")
	check(write(bad_slot.save_path(), JSON.stringify(chunk_out, "  ")), "write disposable exterior record")
	var outside_hash := FileAccess.get_sha256(bad_slot.save_path())
	var disk_bad: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(bad_slot.save_path()))
	rejected(disk_bad, "is outside finite bounds")
	check(source_hash == FileAccess.get_sha256(path) and outside_hash == FileAccess.get_sha256(bad_slot.save_path()),
		"both prior unlimited and rejected future world bytes unchanged")
	print("World bounds save contract: %d/%d" % [checks - failed, checks])
	quit(0 if failed == 0 else 1)
