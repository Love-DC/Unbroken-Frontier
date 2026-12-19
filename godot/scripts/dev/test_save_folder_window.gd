extends "res://scripts/dev/test_official_mod_player_flow.gd"

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const OTHER := "colony_1"
var checks := 0


func _step(ok: bool) -> bool:
	if ok:
		checks += 1
	return ok


func _peek() -> Array[String]:
	return [FileAccess.get_sha256(Save.new(Launch.DEFAULT).save_path()),
		FileAccess.get_sha256(Save.new(OTHER).save_path())]


func _verify() -> void:
	if not _step(Save.new(Launch.DEFAULT).save_world(Vector2i.ZERO, 2.0, {}) and
			Save.new(OTHER).save_world(Vector2i.ONE, 3.0, {})):
		return
	var before := _peek()
	var expected := ProjectSettings.globalize_path(Save.SAVE_ROOT).replace("\\", "/").trim_suffix("/")
	if not _step(not "" in before and Launch.local_save_folder().to_lower() == expected.to_lower()):
		return
	if not await _menu() or not await _click("ColoniesButton"):
		return
	var open := current_scene.find_child("OpenSaveFolder", true, false) as Button
	if not _step(is_instance_valid(open) and open.is_visible_in_tree()
			and "entire colony subfolder" in open.tooltip_text):
		return
	if not await _click("OpenSaveFolder"):
		return
	await _frames(12)
	_step(_peek() == before and not root.has_meta(Launch.KEY))


func _run() -> void:
	var profile := DirAccess.open("user://")
	if (not Guard.exact_native_window("uf-save-folder-window")
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-save-folder-window"])
			or profile == null or profile.dir_exists("saves") or profile.file_exists("saves")
			or profile.is_link("saves")):
		quit(2)
		return
	TranslationServer.set_locale("en")
	await _verify()
	print("UF_SAVE_FOLDER_WINDOW passed=%d/4" % checks)
	quit(0 if checks == 4 and _failures.is_empty() else 1)
