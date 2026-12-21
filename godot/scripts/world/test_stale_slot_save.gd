extends SceneTree

## Standalone red regression for #957. Never writes an existing profile.
const Save := preload("res://scripts/world/world_save.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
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
		and Guard.no_links(home)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var fault := args == PackedStringArray(["--uf-staged-save-interruption"])
	if (not fault and args != PackedStringArray(["--uf-stale-slot"])) or not isolated_home():
		quit(2)
		return
	if fault:
		check_pre_rename_interruption()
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
