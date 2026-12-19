extends "res://scripts/dev/test_official_mod_player_flow.gd"

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const HEALTHY := "colony_1"
var passed := 0


func _shown(id: String) -> bool:
	var node := current_scene.find_child(id, true, false) as Control
	return is_instance_valid(node) and node.is_visible_in_tree()


func _step(ok: bool) -> bool:
	if ok:
		passed += 1
	return ok


func _snapshot(path: String) -> Dictionary:
	var dir := DirAccess.open(path)
	if dir == null:
		return {}
	dir.include_hidden = true
	var result := {}
	for file in dir.get_files():
		result[file] = FileAccess.get_sha256(path.path_join(file))
	for folder in dir.get_directories():
		result[folder] = _snapshot(path.path_join(folder))
	return result


func _enter_world() -> bool:
	for i in 480:
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
			return current_scene.call("session_slot") == HEALTHY and not current_scene.call("load_failed")
		await process_frame
	return false


func _broken_message() -> bool:
	var detail := current_scene.find_child("ColonyErrorDetail", true, false) as Label
	return (is_instance_valid(detail) and detail.is_visible_in_tree() and "未覆盖任何存档" in detail.text
			and not root.has_meta(Launch.KEY))


func _fixture() -> bool:
	var path := str(Save.new(Launch.DEFAULT).save_path())
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var writer := FileAccess.open(path, FileAccess.WRITE)
	if writer == null:
		return false
	# Valid JSON with an invalid save format, not a parser error.
	writer.store_string("{}")
	writer.close()
	return true


func _verify() -> void:
	if not await _menu() or not await _click("ColoniesButton") or not await _click("Load_" + Launch.DEFAULT):
		return
	if not _step(_broken_message() and not _shown("ChooseOtherSave")):
		return
	if not await _click("Back") or not await _click("ColoniesButton") or not await _click("CreateColony"):
		return
	if not await _enter_world():
		return
	if not _step(bool((current_scene.call("player_save") as Dictionary).get("ok", false))):
		return
	var snapshot := _snapshot(Save.SAVE_ROOT)
	if not snapshot.has(Launch.DEFAULT) or not snapshot.has(HEALTHY):
		return
	if not await _menu() or not await _click("ColoniesButton") or not await _click("Load_" + Launch.DEFAULT):
		return
	if not _step(_broken_message() and _shown("ChooseOtherSave") and _snapshot(Save.SAVE_ROOT) == snapshot):
		return
	if not await _click("ChooseOtherSave"):
		return
	if not _step(_shown("Load_" + HEALTHY) and not _shown("Load_" + Launch.DEFAULT)
			and not _shown("CreateColony") and not _shown("ColonyErrorDetail")
			and not root.has_meta(Launch.KEY) and _snapshot(Save.SAVE_ROOT) == snapshot):
		return
	if not await _click("Load_" + HEALTHY) or not await _enter_world():
		return
	_step(_snapshot(Save.SAVE_ROOT) == snapshot)


func _run() -> void:
	var profile := DirAccess.open("user://")
	if (not Guard.exact_native_window("uf-bad-colony-picker")
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-bad-colony-picker"])
			or profile == null or profile.file_exists("saves") or profile.dir_exists("saves")
			or profile.is_link("saves")):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	if not _fixture():
		quit(2)
		return
	await _verify()
	print("UF_BAD_COLONY_PICKER passed=%d/5" % passed)
	quit(0 if passed == 5 and _failures.is_empty() else 1)
