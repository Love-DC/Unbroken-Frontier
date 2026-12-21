extends SceneTree

## Standalone red regression for #957. Never writes an existing profile.
const Save := preload("res://scripts/world/world_save.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Plants := preload("res://scripts/world/plant_ecology.gd")
const SLOT := "colony_1"


class InterruptBeforeRename extends Save:
	var interrupted_stage := ""
	var staged_sha := ""

	func _verify_written(path: String, expected_chunks: int, expected_buildings: int,
			expected_settings: Dictionary, expected_history_manifest: Dictionary,
			write_version: int, expected_mods: Dictionary) -> Dictionary:
		var verified := super._verify_written(path, expected_chunks, expected_buildings,
			expected_settings, expected_history_manifest, write_version, expected_mods)
		if not verified.get("ok", false):
			return verified
		# Emulate a complete temp file orphaned just before root replacement.
		# The injected normal failure disposes its owned temp; the orphan copy
		# remains to exercise the same on-disk input a stopped writer leaves.
		interrupted_stage = path + ".interrupted"
		staged_sha = FileAccess.get_sha256(path)
		if staged_sha.is_empty() or DirAccess.copy_absolute(path, interrupted_stage) != OK:
			return {"ok": false, "error": "test setup could not retain staged bytes"}
		return {"ok": false, "error": "test interruption immediately before root replacement"}


func windows_profile_has_no_links(home: String, user_path: String) -> bool:
	if home.length() <= 3 or home.substr(1, 2) != ":/" \
			or not "ABCDEFGHIJKLMNOPQRSTUVWXYZ".contains(home[0].to_upper()):
		return false
	var directory := DirAccess.open(home.left(3))
	if directory == null:
		return false
	for part in home.substr(3).split("/", false):
		if directory.is_link(part) or directory.change_dir(part) != OK:
			return false
	for part in user_path.substr(home.length() + 1).split("/", false):
		if directory.is_link(part) or directory.file_exists(part):
			return false
		if not directory.dir_exists(part):
			return true # Remaining components do not exist beneath this real parent.
		if directory.change_dir(part) != OK:
			return false
	return true


func isolated_home() -> bool:
	if DirAccess.dir_exists_absolute("user://saves"):
		return false
	if OS.get_name() != "Windows":
		return not Guard.exact_home("uf-stale-slot.").is_empty()
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var user_path := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-stale-slot-") and home.to_lower() == expected.to_lower() \
		and user_path.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower() \
		and windows_profile_has_no_links(home, user_path)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var fault := args == PackedStringArray(["--uf-staged-save-interruption"])
	var history := args == PackedStringArray(["--uf-stale-slot-history"])
	if (not fault and not history and args != PackedStringArray(["--uf-stale-slot"])) or not isolated_home():
		quit(2)
		return
	if fault:
		check_pre_rename_interruption()
		return
	if history:
		check_history_pages()
		return
	var seed := Save.new(SLOT)
	if not seed.save_world(Vector2i.ZERO, 10.0, {}):
		finish("setup_failed", 2)
		return
	var a := Save.new(SLOT)
	var b := Save.new(SLOT)
	var opened_a := a.load_world()
	var opened_b := b.load_world()
	if not opened_a.get("ok", false) or not opened_b.get("ok", false) \
		or float(opened_a.get("world_time", -1.0)) != 10.0 or float(opened_b.get("world_time", -1.0)) != 10.0 \
		or not a.save_world(Vector2i.ONE, 20.0, {}):
		finish("setup_failed", 2)
		return
	var a_hash := FileAccess.get_sha256(a.save_path())
	var wrote_stale := b.save_world(Vector2i.ZERO, 11.0, {})
	var readback := Save.new(SLOT).load_world()
	var after_hash := FileAccess.get_sha256(a.save_path())
	var after_time := float(readback.get("world_time", -1.0))
	if wrote_stale and readback.get("ok", false) and after_time == 11.0 and a_hash != after_hash:
		finish("stale_overwrite_reproduced", 1)
	elif not wrote_stale and readback.get("ok", false) and after_time == 20.0 \
		and not a_hash.is_empty() and a_hash == after_hash:
		if not b.last_save_error().contains("changed on disk"):
			finish("unexpected_result", 2)
			return
		var fresh := b.load_world()
		if not fresh.get("ok", false) or float(fresh.get("world_time", -1.0)) != 20.0 \
				or not b.save_world(Vector2i.ONE, 21.0, {}):
			finish("reload_retry_failed", 2)
			return
		var retry := Save.new(SLOT).load_world()
		if not retry.get("ok", false) or float(retry.get("world_time", -1.0)) != 21.0:
			finish("reload_retry_failed", 2)
			return
		finish("stale_write_rejected", 0)
	else:
		finish("unexpected_result", 2)


func history_page_revisions(session: Save) -> Dictionary:
	var root: Variant = JSON.parse_string(FileAccess.get_file_as_string(session.save_path()))
	if not root is Dictionary:
		return {}
	var manifest: Dictionary = root.get("plant_history_archive_manifest", {})
	var revisions := {}
	for entry: Dictionary in (manifest.get("chunks", {}) as Dictionary).values():
		for page: Dictionary in (entry.get("pages", []) as Array):
			var name := str(page.get("file", ""))
			if name.is_empty() or name.contains("/") or name.contains("\\") or revisions.has(name):
				return {}
			var hash := FileAccess.get_sha256(session.save_path().get_base_dir().path_join(name))
			if hash.is_empty():
				return {}
			revisions[name] = hash
	return revisions


func check_history_pages() -> void:
	var seed := Save.new(SLOT)
	var chunk: Object = Generator.generate(Vector2i.ZERO)
	if chunk == null:
		finish("history_setup_failed", 2)
		return
	var event: Dictionary = chunk.call("record_plant_history_event", 2.0, 0, Plants.HISTORY_CLEAR, 0.0, false)
	if not event.get("ok", false) or not seed.save_world(Vector2i.ZERO, 10.0, {}, [chunk]):
		finish("history_setup_failed", 2)
		return
	var original_pages := history_page_revisions(seed)
	var a := Save.new(SLOT)
	var b := Save.new(SLOT)
	var load_a := a.load_world()
	var load_b := b.load_world()
	if original_pages.is_empty() or not load_a.get("ok", false) or not load_b.get("ok", false) \
			or not a.save_world(Vector2i.ONE, 20.0, {}):
		finish("history_setup_failed", 2)
		return
	var newer_root := FileAccess.get_sha256(a.save_path())
	var newer_pages := history_page_revisions(a)
	if newer_root.is_empty() or newer_pages.is_empty() or newer_pages == original_pages:
		finish("history_setup_failed", 2)
		return
	print("UF_STALE_SLOT_EXPECTED_FAILURE old_history_writer")
	if b.save_world(Vector2i.ZERO, 11.0, {}) or not b.last_save_error().contains("changed on disk"):
		finish("stale_history_write_not_rejected", 1)
		return
	for old_page in original_pages:
		if FileAccess.get_sha256(a.save_path().get_base_dir().path_join(old_page)) != original_pages[old_page]:
			finish("earlier_page_not_retained", 1)
			return
	var loaded := Save.new(SLOT).load_world()
	if FileAccess.get_sha256(a.save_path()) != newer_root or history_page_revisions(a) != newer_pages \
			or not loaded.get("ok", false) or float(loaded.get("world_time", -1.0)) != 20.0:
		finish("latest_history_not_retained", 1)
		return
	finish("stale_history_write_rejected", 0)


func check_pre_rename_interruption() -> void:
	var seed := Save.new(SLOT)
	if not seed.save_world(Vector2i.ZERO, 10.0, {}):
		finish("interruption_setup_failed", 2)
		return
	var initial_sha := FileAccess.get_sha256(seed.save_path())
	var writer := InterruptBeforeRename.new(SLOT)
	var before := writer.load_world()
	if initial_sha.is_empty() or not before.get("ok", false):
		finish("interruption_setup_failed", 2)
		return
	print("UF_STALE_SLOT_EXPECTED_FAILURE pre_rename")
	var wrote := writer.save_world(Vector2i.ONE, 20.0, {})
	var exact_orphan := not writer.interrupted_stage.is_empty() and not writer.staged_sha.is_empty() \
		and writer.staged_sha != initial_sha \
		and FileAccess.get_sha256(writer.interrupted_stage) == writer.staged_sha
	var reloaded := Save.new(SLOT)
	var kept := reloaded.load_world()
	if wrote or not writer.last_save_error().contains("test interruption immediately before root replacement") \
		or not exact_orphan or FileAccess.get_sha256(seed.save_path()) != initial_sha \
		or not kept.get("ok", false) or float(kept.get("world_time", -1.0)) != 10.0:
		finish("interruption_not_preserved", 1)
		return
	if not reloaded.save_world(Vector2i.ONE, 30.0, {}):
		finish("interruption_retry_failed", 1)
		return
	var result := Save.new(SLOT).load_world()
	if not result.get("ok", false) or float(result.get("world_time", -1.0)) != 30.0 \
		or FileAccess.get_sha256(writer.interrupted_stage) != writer.staged_sha:
		finish("interruption_retry_failed", 1)
		return
	finish("pre_rename_interruption_preserved", 0)


func finish(outcome: String, code: int) -> void:
	print("UF_STALE_SLOT outcome=" + outcome)
	quit(code)
