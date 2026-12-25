extends "res://scripts/dev/test_official_mod_player_flow.gd"

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const FLOOR := "wood_floor"
const ACTION := "SaveReturnButton"
var passed := 0


func _step(ok: bool) -> bool:
	if ok:
		passed += 1
	return ok


func _game() -> Node:
	for i in 420:
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
			while bool(current_scene.call("actor_location_restore_pending")) and i < 420:
				await process_frame
				i += 1
			return current_scene
		await process_frame
	return null


func _main() -> bool:
	for i in 420:
		if is_instance_valid(current_scene) and current_scene.find_child("ColoniesButton", true, false) != null:
			return true
		await process_frame
	return false


func _open_pause(scene: Node, dismiss_guide := true, button_name := ACTION) -> bool:
	if dismiss_guide:
		scene.get_node("HUD").call("dismiss_guide")
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	for i in 75:
		if paused:
			var row := scene.find_child(button_name, true, false) as Button
			if is_instance_valid(row) and row.is_visible_in_tree() and not row.disabled:
				await _frames(5)
				return true
		await process_frame
	return false


func _verify() -> void:
	if not await _menu() or not await _click("ColoniesButton") or not await _click("CreateColony"):
		return
	var initial := await _game()
	if initial == null or initial.call("load_failed"):
		return
	initial.call("set_simulation_paused", true)
	await _frames(35)
	var initial_instance := initial.get_instance_id()
	var state: Object = initial.call("colony_object")
	var slot := str(initial.call("session_slot"))
	var path: String = Save.new(slot).save_path()
	var actor := initial.get_node("Colonists").get_child(0)
	var base: Vector2i = actor.call("world_tile")
	var fixture := ""
	for y in range(-4, 5):
		for x in range(-4, 5):
			var tile := base + Vector2i(x, y)
			if initial.call("tile_state", tile) == Exploration.VISIBLE:
				var result: Dictionary = state.call("place_blueprint", FLOOR, tile)
				fixture = str(result.get("id", ""))
				if not fixture.is_empty():
					break
		if not fixture.is_empty():
			break
	if not _step(not fixture.is_empty() and not FileAccess.file_exists(path)):
		return
	if not await _open_pause(initial) or not await _click(ACTION) or not await _main():
		return
	var stored := FileAccess.get_sha256(path)
	if not _step(not stored.is_empty() and not paused):
		return
	if not await _click("ColoniesButton") or not await _click("Load_" + slot):
		return
	var loaded := await _game()
	if not _step(loaded != null and loaded.get_instance_id() != initial_instance and not loaded.call("load_failed")
			and str(loaded.call("session_slot")) == slot and (loaded.call("blueprint_ids") as Array).has(fixture)):
		return
	loaded.set("_actor_location_restore_failed", true)
	var prior_toast := "UF_TEST_PRIOR_TOAST"
	loaded.set("_toast_text", prior_toast)
	if not await _open_pause(loaded) or not await _click(ACTION):
		return
	await _frames(12)
	var error := loaded.find_child("SaveReturnStatus", true, false) as Label
	var button := loaded.find_child(ACTION, true, false) as Button
	var modal: Node = error.owner if is_instance_valid(error) else null
	var fallback_ok := is_instance_valid(modal) and modal.has_method("save_return_failure_message") \
		and str(modal.call("save_return_failure_message", "unrecognized")) == "保存失败，当前殖民地没有关闭。"
	_step(current_scene == loaded and paused and is_instance_valid(error) and error.is_visible_in_tree()
		and error.text == "居民位置恢复失败，殖民地仍开着。请重新读档后再保存。"
		and root.get_visible_rect().encloses(error.get_global_rect()) and fallback_ok
		and str(loaded.get("_toast_text")) == prior_toast and not error.text.contains(prior_toast)
		and is_instance_valid(button) and not button.disabled and FileAccess.get_sha256(path) == stored)


# Exercises the accepted world-entry seam with a now-absent slot; the
# ordinary main menu intentionally will not offer a missing file.
func _verify_load_failure_return() -> void:
	var launch := preload("res://scripts/rules/world_launch.gd")
	var slot := "colony_1"
	root.set_meta(launch.KEY, {"intent": "continue", "slot": slot})
	if not _check(change_scene_to_file("res://scenes/game/colony_world.tscn") == OK, "world entry"):
		return
	var failed := await _game()
	if not _check(is_instance_valid(failed) and bool(failed.call("load_failed")), "missing slot refused"):
		return
	var hint := failed.find_child("HintLine", true, false) as Label
	if not _check(is_instance_valid(hint) and hint.is_visible_in_tree()
			and hint.text == "殖民地未载入。Esc → 返回主菜单（不保存）。"
			and root.get_visible_rect().encloses(hint.get_global_rect()), "persistent Chinese hint fits"):
		return
	if not _check(await _open_pause(failed, false, "MainMenuButton"), "Esc opens pause without dismissing guide"):
		return
	if not await _click("MainMenuButton"):
		return
	var confirmation := failed.find_child("MainMenuConfirmation", true, false)
	var confirm := confirmation.find_child("ConfirmButton", true, false) as BaseButton if is_instance_valid(confirmation) else null
	if not _check(is_instance_valid(confirm) and confirm.is_visible_in_tree(), "visible return confirmation"):
		return
	var cancel := confirmation.find_child("CloseButton", true, false) as BaseButton
	if not _check(is_instance_valid(cancel) and cancel.is_visible_in_tree() and not cancel.disabled, "visible cancel on exact no-save confirmation"):
		return
	var at := cancel.get_global_rect().get_center()
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = down
		Input.parse_input_event(e)
		await _frames(1)
	await _frames(40)
	if not _check(current_scene == failed and bool(failed.call("load_failed")) and paused and not confirmation.is_visible_in_tree() and not FileAccess.file_exists(Save.new(slot).save_path()), "cancel preserves failed world and pause without making a save"):
		return
	if not await _click("MainMenuButton"):
		return
	if not _check(is_instance_valid(confirm) and confirm.is_visible_in_tree(), "a second explicit request reopens confirmation"):
		return
	var point := confirm.get_global_rect().get_center()
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = point
		click.global_position = point
		click.pressed = down
		Input.parse_input_event(click)
		await _frames(1)
	if not _check(await _main() and current_scene.scene_file_path == MENU, "main menu opens without saving"):
		return
	var profile := DirAccess.open("user://")
	_step(profile != null and not profile.dir_exists("saves") and not profile.file_exists("saves")
		and not profile.is_link("saves") and not FileAccess.file_exists(Save.new(slot).save_path()))


func _run() -> void:
	var failure_mode := OS.get_cmdline_user_args() == PackedStringArray(["--uf-load-failure-return"])
	if failure_mode:
		var clean := DirAccess.open("user://")
		if (not Guard.exact_native_window("uf-load-failure-return")
				or DisplayServer.window_get_size() != Vector2i(900, 600) or clean == null
				or clean.dir_exists("saves") or clean.file_exists("saves") or clean.is_link("saves")):
			quit(2)
			return
		TranslationServer.set_locale("zh_CN")
		await _verify_load_failure_return()
		print("UF_LOAD_FAILURE_RETURN no_save=%d/1" % passed)
		quit(0 if passed == 1 and _failures.is_empty() else 1)
		return
	var profile := DirAccess.open("user://")
	if (not Guard.exact_native_window("uf-save-return")
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-save-return"])
			or profile == null or profile.dir_exists("saves") or profile.file_exists("saves")
			or profile.is_link("saves")):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	await _verify()
	print("UF_SAVE_RETURN passed=%d/4" % passed)
	quit(0 if passed == 4 and _failures.is_empty() else 1)
