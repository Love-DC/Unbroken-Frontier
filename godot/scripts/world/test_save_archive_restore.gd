extends SceneTree

## #174: exercise WorldSave's real paged archive when restoring a complete
## save unit, not just world.json. Run with an isolated user-data directory:
## godot --headless --path godot --script res://scripts/world/test_save_archive_restore.gd
const Save := preload("res://scripts/world/world_save.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")

var _failed: int = 0
var _checks: int = 0


func _initialize() -> void:
	var token: String = "%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var source := Save.new("archive_test_source_" + token)
	var restored := Save.new("archive_test_restored_" + token)
	var chunk: Object = Generator.generate(Vector2i.ZERO)
	var event: Dictionary = chunk.record_plant_history_event(0.0, 0, 1, 1.0)
	var saved: bool = bool(event.get("ok", false)) and source.save_world(
		Vector2i.ZERO, 12.5, {}, [chunk])
	_check("create_archived_world", saved)
	if not saved:
		_finish()
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(source.save_path()))
	var manifest: Dictionary = data.get("plant_history_archive_manifest", {}) if data is Dictionary else {}
	var chunks: Dictionary = manifest.get("chunks", {})
	var record: Dictionary = chunks.get("0,0", {})
	var pages: Array = record.get("pages", [])
	_check("manifest_references_one_event_page", int(record.get("count", 0)) == 1 and pages.size() == 1)
	if pages.size() != 1:
		_finish()
		return
	var page_name: String = str((pages[0] as Dictionary).get("file", ""))
	var safe_page: bool = page_name.begins_with("plant_history_") \
		and page_name.ends_with(".bin") and page_name == page_name.get_file()
	_check("fixture_page_is_local_to_slot", safe_page)
	if not safe_page:
		_finish()
		return
	var originals := {}
	for name: String in ["world.json", page_name]:
		originals[name] = FileAccess.get_sha256(source.slot_dir().path_join(name))
	var copied: bool = DirAccess.make_dir_recursive_absolute(restored.slot_dir()) == OK
	for name: String in ["world.json", page_name]:
		var target: String = restored.slot_dir().path_join(name)
		var result: Error = DirAccess.copy_absolute(source.slot_dir().path_join(name), target)
		copied = copied and result == OK and not str(originals[name]).is_empty() \
			and FileAccess.get_sha256(target) == originals[name]
	_check("restore_copies_metadata_and_page", copied)
	if copied:
		var reopened: Dictionary = Save.new(restored.slot).load_world()
		_check("complete_copy_is_loadable", bool(reopened.get("ok", false)))
		var removed: Error = DirAccess.remove_absolute(restored.slot_dir().path_join(page_name))
		var broken: Dictionary = Save.new(restored.slot).load_world()
		_check("world_json_alone_rejects_missing_archive_page",
			removed == OK and not bool(broken.get("ok", false))
			and str(broken.get("error", "")).contains("plant history archive"))
		_check("failed_restore_does_not_change_source",
			FileAccess.get_sha256(source.save_path()) == originals["world.json"]
			and FileAccess.get_sha256(source.slot_dir().path_join(page_name)) == originals[page_name]
			and bool(Save.new(source.slot).load_world().get("ok", false)))
	for save in [source, restored]:
		for name: String in ["world.json", page_name]:
			var path: String = save.slot_dir().path_join(name)
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(save.slot_dir())
	_finish()


func _check(label: String, ok: bool) -> void:
	_checks += 1
	if not ok:
		_failed += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])


func _finish() -> void:
	print("[ARCHIVE_RESTORE_RESULT] total=%d failed=%d" % [_checks, _failed])
	quit(0 if _failed == 0 else 1)
