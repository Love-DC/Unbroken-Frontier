extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Mods := preload("res://scripts/rules/official_mod_save.gd")
const Bounds := preload("res://scripts/world/world_bounds_save.gd")
const Menu := preload("res://scenes/menus/main_menu/main_menu.tscn")
const FOG := "uf.fog_of_war"
const C := Mods.CORRUPTION
const F := Mods.Mods.FINITE_WORLD
var total := 0
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool) -> void:
	total += 1
	if ok:
		passed += 1
	print("MIRA_RULES_PROGRESS ", passed, "/", total)


func _write(slot: String, data: Dictionary) -> String:
	var path: String = Launch.Save.new(slot).save_path()
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return ""
	var writer := FileAccess.open(path, FileAccess.WRITE)
	if writer == null:
		return ""
	writer.store_string(JSON.stringify(data))
	writer.close()
	return FileAccess.get_sha256(path)


func _press(key: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = down
		root.push_input(event, true)


func _see(menu: Node, slot: String, expected: PackedStringArray) -> bool:
	var button := menu.find_child("Load_" + slot, true, false) as Button
	var summary := menu.find_child("SaveRuleSummary", true, false) as Label
	if button == null or summary == null:
		return false
	button.grab_focus()
	if not button.has_focus():
		return false
	for _tick in 180:
		var ok := true
		for fragment in expected:
			if not fragment in summary.text:
				ok = false
		if ok:
			return true
		await create_timer(0.01).timeout
	return false


func _run() -> void:
	var home := OS.get_environment("APPDATA" if OS.has_feature("windows") else "XDG_DATA_HOME").replace("\\", "/")
	var user := DirAccess.open("user://")
	if not home.get_file().begins_with("uf-entry-data-") or not home.is_absolute_path() \
			or not OS.get_user_data_dir().replace("\\", "/").begins_with(home + "/") \
			or user == null or user.dir_exists("saves") or user.file_exists("saves") or user.is_link("saves") \
			or DisplayServer.get_name() == "headless":
		quit(2)
		return
	root.size = Vector2i(900, 600)
	TranslationServer.set_locale("zh_CN")
	var selected := Mods.for_new_world({FOG: false, C: false, F: true})
	if not selected.ok:
		quit(2)
		return
	var finite := {
		"format": Launch.Save.FORMAT, "version": Mods.FINITE_WORLD_VERSION, "camera_chunk": [0, 0],
		"world_bounds": Bounds.encode_finite(Launch.Save.FINITE_FIRST, Launch.Save.FINITE_STOP).payload,
		"modified_chunks": [], "plant_history_archive_manifest": {"chunks": {}},
		"exploration": {"cells": []}, Mods.FIELD: selected.payload,
	}
	var legacy := {"format": Launch.Save.FORMAT, "version": 5,
		Mods.FIELD: {"version": 1, "enabled": {FOG: false}, "versions": {}},
	}
	var wrong := finite.duplicate(true)
	wrong.world_bounds.max_chunk_exclusive = [4, 5]
	var initial := {"default": _write("default", finite), "colony_1": _write("colony_1", legacy),
		"colony_2": _write("colony_2", wrong)}
	if "" in initial.values():
		quit(2)
		return
	var menu := Menu.instantiate()
	root.add_child(menu)
	current_scene = menu
	await process_frame
	await process_frame
	var enter := menu.find_child("ColoniesButton", true, false) as Button
	if enter == null:
		quit(2)
		return
	enter.grab_focus()
	_press(KEY_ENTER)
	await process_frame
	await process_frame
	_check(await _see(menu, "default", ["默认殖民地", "战争迷雾：关闭", "腐化：关闭", "世界范围：有限（288 × 288）"]))
	_check(await _see(menu, "colony_1", ["殖民地 1", "战争迷雾：关闭", "腐化：开启", "世界范围：无限"]))
	_check(await _see(menu, "colony_2", ["殖民地 2", "战争迷雾：无法读取", "腐化：无法读取", "世界范围：无法读取"]))
	var untouched := true
	for slot in initial:
		untouched = untouched and FileAccess.get_sha256(Launch.Save.new(slot).save_path()) == initial[slot]
	_check(untouched)
	quit(0 if passed == total else 1)
