extends SceneTree

## Standalone red regression for #957. Never writes an existing profile.
const Save := preload("res://scripts/world/world_save.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const SLOT := "colony_1"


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
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-stale-slot"]) or not isolated_home():
		quit(2)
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


func finish(outcome: String, code: int) -> void:
	print("UF_STALE_SLOT outcome=" + outcome)
	quit(code)
