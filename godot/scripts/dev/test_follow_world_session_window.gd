extends "res://scripts/dev/test_portrait_camera_follow_window.gd"

## Reuse only the existing input helpers. No manual unfollow or pan cases.
const FOLLOW_LOAD_CLI := "--uf-follow-session-reset"

func finish() -> void:
	print("UF_FOLLOW_SESSION passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_FOLLOW_SESSION_GATE gate=%d passed=%d" % [total, int(ok)])


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([FOLLOW_LOAD_CLI]) \
			or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-follow-session-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		print("UF_FOLLOW_SESSION_SETUP stage=1")
		finish()
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		print("UF_FOLLOW_SESSION_SETUP stage=2")
		finish()
		return
	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(90)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		finish()
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var id := str(a.get("stable_id"))
	var saved_tile: Vector2i = a.call("world_tile")
	var saved_pos: Vector2 = Tiles.tile_center_world(saved_tile)
	game.call("debug_move_camera", (a.global_position + b.global_position) * 0.5)
	await frames(10)
	await click(root.get_canvas_transform() * a.global_position)
	var portrait: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not portrait.has_area() or game.call("selected_colonist_ids") != [id]:
		print("UF_FOLLOW_SESSION_SETUP stage=3")
		finish()
		return
	await key(KEY_2, true)
	await click(portrait.get_center(), MOUSE_BUTTON_RIGHT)
	var follow := row(hud, "portrait_camera_follow", "跟随此居民")
	if follow < 0:
		print("UF_FOLLOW_SESSION_SETUP stage=4")
		finish()
		return
	await click((hud.call("context_menu_row_rect", follow) as Rect2).get_center())
	var groups: Array = game.call("session_control_group_options")
	var slot: String = game.call("session_slot")
	var old_session: Object = game.get("_session") as Object
	var focused: Vector2 = game.call("camera_position")
	var active: bool = bool(game.call("camera_follow_enabled"))
	check(active and old_session != null and groups == [{"slot": 2, "living": 1}] \
		and game.call("selected_colonist_ids") == [id] and focused.is_equal_approx(a.global_position))
	if not active or old_session == null or passed != total:
		finish()
		return
	await key(KEY_F5)
	var saved_path: String = str(old_session.call("last_save_path"))
	check(bool(old_session.call("last_save_ok")) and FileAccess.file_exists(saved_path) \
		and game.get("_session") == old_session and bool(game.call("camera_follow_enabled")))
	if passed != total:
		finish()
		return
	var fail: Dictionary = game.call("load_slot", "uf_camera_follow_deliberately_missing")
	check(not bool(fail.get("ok", false)) and game.get("_session") == old_session and game.call("session_slot") == slot \
		and bool(game.call("camera_follow_enabled")) and game.call("session_control_group_options") == groups \
		and game.call("selected_colonist_ids") == [id] and focused.is_equal_approx(game.call("camera_position")))
	if passed != total:
		finish()
		return
	var goal: Vector2i = _target(a, b, Vector2i(-999, -999))
	if goal == Vector2i(-999, -999):
		finish()
		return
	await click(_screen(goal), MOUSE_BUTTON_RIGHT)
	var own_move: bool = bool(a.get("has_move_target")) and a.get("path_goal_tile") == goal
	game.call("set_simulation_paused", false)
	for _tick in 240:
		if a.global_position.distance_to(saved_pos) > 26.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	await frames(3)
	var before_reload: Vector2 = game.call("camera_position")
	check(own_move and before_reload.distance_to(saved_pos) > 25.0 \
		and before_reload.is_equal_approx(a.global_position) and bool(game.call("camera_follow_enabled")))
	if passed != total:
		finish()
		return
	await key(KEY_F9)
	for _tick in 340:
		if game.get("_session") != old_session and not bool(game.call("actor_location_restore_pending")):
			break
		await process_frame
	await frames(10)
	check(game.get("_session") != old_session and game.call("session_slot") == slot \
		and not bool(game.call("load_failed")) and not bool(game.call("actor_location_restore_pending")) \
		and a.call("world_tile") == saved_tile and game.call("selected_colonist_ids") == [id] \
		and not bool(game.call("camera_follow_enabled")) \
		and (game.call("session_control_group_options") as Array).is_empty() \
		and before_reload.is_equal_approx(game.call("camera_position")))
	finish()
