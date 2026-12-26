extends "res://scripts/dev/test_official_mod_player_flow.gd"

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const RETRY_SLOT := "colony_4"
const PACK := "fixture.workrate"
const MANIFEST := "user://mods/fixture.workrate.json"
const PARKED := "user://.uf-mod-retry-paused"
const ROOT_SHA := "7dffcb04c9be29787667268cc25c1a2c648c0abc21149af82aca6409c7d629fd"
const MOD_SHA := "1236f790b3ce4e1d275176eb3e1bb3b1914f873d28fceaf9a0c2800f414e1933"
const CONTENT_SHA := "d1bb9d50fa1c93637a298d52f744d579448209ed26af544bfb3346d32ca79e42"


func _run() -> void:
	var home := Guard.exact_home("uf-mod-retry-")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	var marker := app.path_join(".uf-mod-retry-input")
	var saves := app.path_join("saves")
	var mods := app.path_join("mods")
	var path := ProjectSettings.globalize_path(MANIFEST)
	var parked := ProjectSettings.globalize_path(PARKED)
	var session := Save.new(RETRY_SLOT)
	if (home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"]
			or OS.get_cmdline_user_args() != PackedStringArray(["--verify-v5"])
			or OS.get_environment("UF_MOD_RETRY_PROFILE") != app
			or not Guard.no_links(marker) or not Guard.no_links(parked)
			or not Guard.safe_tree(saves) or not Guard.safe_tree(mods)
			or FileAccess.get_file_as_string(marker) != "UF MOD retry QA v1\n" + app + "\n"
			or FileAccess.file_exists(parked) or DirAccess.dir_exists_absolute(parked)):
		quit(2)
		return
	var slot_dir: String = ProjectSettings.globalize_path(session.slot_dir()).trim_suffix("/")
	if (not _only(saves, [], [RETRY_SLOT]) or not _only(slot_dir, ["world.json"], [])
			or not _only(mods, ["fixture.workrate.json"], [])
			or FileAccess.get_sha256(session.save_path()) != ROOT_SHA
			or FileAccess.get_sha256(path) != MOD_SHA):
		quit(2)
		return
	TranslationServer.set_locale("en")
	if not _check(DirAccess.rename_absolute(path, parked) == OK, "hide identical fixture without modifying any file"):
		quit(1)
		return
	var ok := await _reach_missing()
	var restored := _check(DirAccess.rename_absolute(parked, path) == OK and FileAccess.get_sha256(path) == MOD_SHA,
			"restore original package bytes")
	if ok and restored:
		await _finish_retry()
	_check(_only(saves, [], [RETRY_SLOT]) and _only(slot_dir, ["world.json"], [])
			and FileAccess.get_sha256(session.save_path()) == ROOT_SHA,
			"unchanged historical save and no additional files or slots")
	quit(0 if _failures.is_empty() else 1)


func _only(path: String, files: Array, dirs: Array) -> bool:
	var dir := DirAccess.open(path)
	if dir == null:
		return false
	dir.include_hidden = true
	return dir.get_files() == PackedStringArray(files) and dir.get_directories() == PackedStringArray(dirs)


func _deny() -> bool:
	var label := current_scene.find_child("ColonyErrorDetail", true, false) as Label
	var blocked := _check(is_instance_valid(label) and label.is_visible_in_tree() and PACK in label.text
			and "save requires v1" in label.text and not root.has_meta(Launch.KEY),
			"missing v1 keeps the menu open with no staged launch")
	var folder := current_scene.find_child("ModRecoveryFolder", true, false) as LineEdit
	var copy := current_scene.find_child("CopyModRecoveryFolder", true, false) as Button
	var located := _check(is_instance_valid(copy) and copy.is_visible_in_tree() and is_instance_valid(folder) and folder.is_visible_in_tree() and not folder.editable
			and folder.select_all_on_focus and folder.text == ProjectSettings.globalize_path(Catalog.ROOT),
			"retry shows the exact local MOD directory in a read-only copyable field")
	return blocked and located


func _reach_missing() -> bool:
	if not await _menu() or not await _click("ColoniesButton") or not await _click("Load_" + RETRY_SLOT):
		return false
	if not _deny() or not await _click("RetrySave"):
		return false
	return _deny()


func _finish_retry() -> void:
	if not await _click("RetrySave"):
		return
	for i in 480:
		await process_frame
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
			break
	if not _check(is_instance_valid(current_scene) and current_scene.has_method("session_slot")
			and current_scene.call("session_slot") == RETRY_SLOT and not current_scene.call("load_failed"),
			"same process retry enters original slot without enabling the MOD"):
		return
	var session: Object = current_scene.get("_session")
	var rules: Dictionary = session.call("get_bound_rules")
	_check(session.call("world_extent_policy") == null and not rules.enabled.get("uf.fog_of_war", true)
			and rules.digests.get(PACK) == CONTENT_SHA, "original unbounded rules, fog OFF and package digest adopted")
