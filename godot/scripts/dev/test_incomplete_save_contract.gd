extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Save := Launch.Save
const FILE := "plant_history_test_missing.bin"
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func _step(ok: bool) -> void:
	if ok:
		passed += 1


func _put(slot: String, data: Dictionary) -> bool:
	var path: String = Save.new(slot).save_path()
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data))
	f.close()
	return true


func _fixture() -> bool:
	var clean := Save.new(Launch.DEFAULT)
	if not clean.save_world(Vector2i.ZERO, 2.0, {}):
		return false
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(clean.save_path()))
	if not raw is Dictionary:
		return false
	var valid: Dictionary = raw
	var v2 := valid.duplicate(true)
	v2["plant_history_archive_version"] = 2
	v2["plant_history_archive_manifest"] = {"version": 2, "chunks": {"0,0": {"count": 1, "pages": [FILE]}}}
	var v3 := valid.duplicate(true)
	v3["plant_history_archive_version"] = 3
	v3["plant_history_archive_manifest"] = {"version": 3, "chunks": {"0,0": {
		"count": 1, "pages": [{"file": FILE, "count": 1}]}}}
	if not _put("colony_1", v2) or not _put("colony_2", v3) or not _put("colony_3", v3) or not _put("colony_4", {}):
		return false
	var f := FileAccess.open_compressed(Save.new("colony_3").slot_dir() + "/" + FILE,
			FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_var("invalid payload, but file exists", false)
	f.close()
	return true


func _reject(slot: String, reason: String) -> bool:
	var result := Launch.stage_continue(root, slot)
	return not result.ok and result.error == reason and not root.has_meta(Launch.KEY)


func _run() -> void:
	var home := OS.get_environment("XDG_DATA_HOME").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	var user := DirAccess.open("user://")
	if (OS.get_cmdline_user_args() != PackedStringArray(["--uf-incomplete-save-contract"])
			or DisplayServer.get_name() != "headless"
			or not home.get_file().begins_with("uf-incomplete-save-")
			or home != home.simplify_path() or not home.is_absolute_path()
			or app != home.path_join("godot/app_userdata/Unbroken Frontier")
			or user == null or user.dir_exists("saves") or user.file_exists("saves") or user.is_link("saves")):
		quit(2)
		return
	if not _fixture():
		quit(2)
		return
	var ready := Launch.stage_continue(root, Launch.DEFAULT)
	var launch_use := Launch.take(root)
	_step(ready.ok and launch_use.get("ok") == true and launch_use.get("slot") == Launch.DEFAULT
			and launch_use.get("intent") == "continue")
	_step(_reject("colony_1", Save.INCOMPLETE_BUNDLE))
	_step(_reject("colony_2", Save.INCOMPLETE_BUNDLE))
	_step(_reject("colony_3", "invalid"))
	_step(_reject("colony_4", "invalid"))
	print("UF_INCOMPLETE_SAVE_CONTRACT passed=%d/5" % passed)
	quit(0 if passed == 5 else 1)
