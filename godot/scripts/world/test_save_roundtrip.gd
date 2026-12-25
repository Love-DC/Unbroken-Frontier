extends SceneTree

const REPORT_PATH: String = "user://save_roundtrip_report.json"
const ECSWorldScript = preload("res://scripts/ecs/ecs_world.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")

var _report: Dictionary = {"checks": {}, "ok": false}

func _initialize() -> void:
	var backend: String = "native"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--backend="):
			backend = str(arg.substr(10))
	_report["backend"] = backend

	var world: Object = ECSWorldScript.new(backend)
	var ids: Array[int] = []
	for i in 64:
		var id: int = world.create_entity()
		ids.append(id)
		world.set_component(id, "SPAwn", "pos", Vector2i(i, -i))
		world.set_component(id, "SPFlag", "on", i % 2 == 0)
		world.set_component(id, "SPChunk", "coord", Vector2i(i % 7, i / 7))
		world.set_component(id, "SPTint", "color", Color(float(i) / 64.0, 0.2, 0.3, 1.0))

	var snap1: Dictionary = world.snapshot()
	var restored_world: Object = ECSWorldScript.new(backend)
	var restored_ok: bool = restored_world.restore(snap1)
	var snap2: Dictionary = restored_world.snapshot()
	var normalized_equal: bool = world.call("normalize_snapshot", snap1) == restored_world.call("normalize_snapshot", snap2)
	_check("a4_restore", restored_ok)
	_check("a4_diff_zero", normalized_equal)

	var chunk: Object = ChunkGeneratorScript.generate(Vector2i(-3, 5))
	var before_hash: String = chunk.hash_tiles()
	chunk.set_tile(Vector2i(4, 7), 5)
	var after_hash: String = chunk.hash_tiles()

	var save: Object = WorldSaveScript.new("roundtrip")
	# MVP-02C-A: the colony state travels in the same file, so the roundtrip test
	# covers a placed building and partial research instead of an empty default.
	var colony: Object = ColonyStateScript.new()
	var placed: Dictionary = colony.call("place_building", "research_bench", Vector2i(10, 4))
	var placed_id: String = str(placed.get("id", ""))
	colony.call("add_research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING, 1.5)
	var saved: bool = save.save_world(Vector2i(-3, 5), 12.5, snap1, [chunk], {}, colony)
	_check("save_world", saved)
	var loaded: Dictionary = save.load_world()
	_check("load_world_ok", bool(loaded.get("ok", false)))
	_check("load_version", int(loaded.get("version", -1)) == WorldSaveScript.VERSION)
	_check("load_surface_version", int(loaded.get("surface_resource_generator_version", -1)) == WorldSaveScript.SURFACE_RESOURCE_GENERATOR_VERSION)
	_check("load_seed", int(loaded.get("seed", -1)) == ChunkCoordsScript.SEED)
	var cc: Array = loaded.get("camera_chunk", [])
	_check("load_camera_chunk", cc.size() == 2 and int(cc[0]) == -3 and int(cc[1]) == 5)
	_check("load_modified_count", int((loaded.get("modified_chunks", []) as Array).size()) == 1)
	_check("has_modified_chunk", bool(save.has_modified_chunk("-3,5")))
	var loaded_chunk: Object = save.load_modified_chunk("-3,5")
	_check("load_modified_hash", loaded_chunk != null and loaded_chunk.hash_tiles() == after_hash)
	_check("chunk_was_modified", before_hash != after_hash)
	var record: Dictionary = loaded_chunk.call("serialize") if loaded_chunk != null else {}
	_check("chunk_has_surface_and_items", record.has("surface_ore_ids_b64") and record.has("surface_ore_remaining_b64")
		and record.has("item_stacks") and not record.has("ground_ore_ids_b64") and not record.has("ground_ore_counts_b64"))

	var loaded_colony: Variant = loaded.get("colony_state", null)
	var colony_ok: bool = loaded_colony is Object and int((loaded_colony as Object).call("building_count")) == 1
	_check("load_colony_buildings", colony_ok)
	if colony_ok:
		_check("load_colony_building_id", str((loaded_colony as Object).call("building_ids")[0]) == placed_id and placed_id != "")
		_check("load_colony_next_id", int((loaded_colony as Object).get("next_building_id")) == 2)
		_check("load_colony_research_progress", absf(float((loaded_colony as Object).call("progress_of", ResearchTreeScript.TECH_DEEP_DRILLING)) - 1.5) < 0.0001)
		_check("load_colony_research_locked", not bool((loaded_colony as Object).call("is_unlocked", ResearchTreeScript.TECH_DEEP_DRILLING)))

	_check_save_time_guard("negative", -1.0)
	_check_save_time_guard("nan", NAN)
	_check_save_time_guard("positive_inf", INF)
	_check_save_time_guard("negative_inf", -INF)

	_check_chunk_batch()
	var mismatch := WorldSaveScript.new("version_mismatch")
	var dir_ok: bool = DirAccess.make_dir_recursive_absolute("user://saves/version_mismatch") == OK
	var f: FileAccess = FileAccess.open("user://saves/version_mismatch/world.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"format": "uf_world", "version": 999}))
		f.close()
	print("[EXPECTED_FAILURE_INJECTION] slot version_mismatch holds version=999; the load error below is deliberate")
	var mismatch_result: Dictionary = mismatch.load_world()
	_check("version_guard", not bool(mismatch_result.get("ok", false)) and str(mismatch_result.get("error", "")).contains("unsupported save version"))

	var all_ok: bool = true
	for key in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[key]):
			all_ok = false
	_report["ok"] = all_ok
	var out: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if out != null:
		out.store_string(JSON.stringify(_report, "  "))
		out.close()
	print("[SAVE_RESULT] backend=%s ok=%s checks=%s" % [backend, str(all_ok), str(_report["checks"])])
	print("[SAVE_REPORT] " + REPORT_PATH)
	quit(0 if all_ok else 1)

func _check_chunk_batch() -> void:
	var writer := WorldSaveScript.new("roundtrip_batch")
	var old := ChunkGeneratorScript.generate(Vector2i.ZERO)
	old.set_tile(Vector2i.ZERO, 5)
	if not writer.save_world(Vector2i.ZERO, 1.0, {}, [old]):
		_check("batch_setup", false)
		return
	var digest := FileAccess.get_sha256(writer.save_path())
	var good := ChunkGeneratorScript.generate(Vector2i.LEFT)
	var other := ChunkGeneratorScript.generate(Vector2i.RIGHT)
	good.set_tile(Vector2i.ZERO, 5)
	other.set_tile(Vector2i.ZERO, 5)
	var key: String = other.key
	other.key = ""
	var written := writer.save_world(Vector2i.ZERO, 2.0, {}, [good, other])
	_check("reject_partial_batch", not written and not writer.last_save_error().is_empty())
	_check("batch_unchanged", FileAccess.get_sha256(writer.save_path()) == digest
		and writer.modified_keys() == [old.key] and good.modified and other.modified)
	other.key = good.key
	_check("reject_wrong_coordinate", not writer.save_world(Vector2i.ZERO, 2.0, {}, [other]))
	other.key = key
	var duplicate := ChunkGeneratorScript.generate(good.coord)
	_check("reject_duplicate", not writer.save_world(Vector2i.ZERO, 2.0, {}, [good, duplicate]))
	old.key = other.key
	_check("reject_changed_staged_key", not writer.save_world(Vector2i.ZERO, 2.0, {}))
	old.key = ChunkCoordsScript.chunk_key(old.coord)
	_check("bad_keys_leave_slot_intact", FileAccess.get_sha256(writer.save_path()) == digest
		and writer.modified_keys() == [old.key])
	var retry := writer.save_world(Vector2i.ZERO, 2.0, {}, [good, other])
	var reader := WorldSaveScript.new("roundtrip_batch")
	_check("batch_retry", retry and reader.load_world().get("ok", false)
		and reader.modified_chunk_count() == 3 and not good.modified and not other.modified)
	var finite := WorldSaveScript.new("roundtrip_finite_batch")
	var configured := finite.configure_new_world_mods({"uf.finite_world": true})
	var outside := ChunkGeneratorScript.generate(WorldSaveScript.FINITE_STOP)
	var inside := ChunkGeneratorScript.generate(Vector2i.ZERO)
	inside.modified = true
	_check("finite_batch_refused", configured.ok and not finite.save_world(Vector2i.ZERO, 1.0, {}, [inside, outside])
		and not finite.has_save_file() and finite.modified_chunk_count() == 0 and inside.modified)
	_check("finite_batch_retry", finite.save_world(Vector2i.ZERO, 1.0, {}, [inside])
		and not inside.modified and WorldSaveScript.new("roundtrip_finite_batch").load_world().ok)


func _check_save_time_guard(label: String, invalid_time: float) -> void:
	var slot := "roundtrip_clock_" + label
	var writer := WorldSaveScript.new(slot)
	var seeded := writer.save_world(Vector2i.ZERO, 12.5, {})
	_check(label + "_seed", seeded)
	if not seeded:
		return
	var original := FileAccess.get_sha256(writer.save_path())
	print("[EXPECTED_FAILURE_INJECTION] invalid world_time: " + label)
	var written := writer.save_world(Vector2i.ONE, invalid_time, {})
	_check(label + "_rejected", not written and not writer.last_save_ok()
		and writer.last_save_error().contains("world_time"))
	_check(label + "_unchanged", not original.is_empty()
		and FileAccess.get_sha256(writer.save_path()) == original)
	var restored := WorldSaveScript.new(slot).load_world()
	_check(label + "_still_readable", bool(restored.get("ok", false))
		and float(restored.get("world_time", -1.0)) == 12.5)
	var retried := writer.save_world(Vector2i.ONE, 0.0, {})
	var fresh := WorldSaveScript.new(slot).load_world()
	_check(label + "_zero_retry", retried and writer.last_save_error().is_empty()
		and bool(fresh.get("ok", false)) and float(fresh.get("world_time", -1.0)) == 0.0)


func _check(key: String, ok: bool) -> void:
	(_report["checks"] as Dictionary)[key] = ok
	print("[SAVE_CHECK] %s=%s" % [key, str(ok)])
