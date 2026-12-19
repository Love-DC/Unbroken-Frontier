extends SceneTree

const Save = preload("res://scripts/world/world_save.gd")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var checks := 0
var failures := 0
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-time-input.").is_empty():
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var creating := args == PackedStringArray(["--create"])
	if not creating and args != PackedStringArray(["--continue"]):
		quit(2)
		return
	var path := Save.new("colony_1").save_path()
	if not check(FileAccess.file_exists(path) != creating
			and (not creating or not DirAccess.dir_exists_absolute("user://saves")), "profile_input"):
		finish()
		return
	if not check(change_scene_to_file(MENU) == OK, "title"):
		finish()
		return
	await frames(18)
	if not await click_button("ColoniesButton") or not await click_button("CreateColony" if creating else "Load_colony_1"):
		finish()
		return
	for i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not check(world != null and world.has_method("session_slot") and str(world.call("session_slot")) == "colony_1"
			and not bool(world.call("load_failed")), "world_open"):
		finish()
		return
	if creating:
		await frames(20)
		await key(KEY_F5)
		check(FileAccess.file_exists(path), "normal_f5")
		finish()
		return
	var saved_sha := FileAccess.get_sha256(path)
	var hud := world.get_node("HUD")
	var guide_before := bool(hud.call("guide_visible"))
	if guide_before:
		# Match the research probe's normal dismiss handler, not a speed call.
		hud.call("dismiss_guide")
	check(bool(world.call("actor_location_restore_pending")), "real_actor_restore_pending")
	check(_time_controls_disabled(hud, true), "all_time_controls_start_disabled")
	var immediate: Rect2 = hud.call("time_control_button_rect", "3x")
	var before_paused := bool(world.call("is_simulation_paused"))
	print("UF_TIME_PRE speed=", world.call("player_simulation_speed"), " paused=", before_paused,
		" guide_was_open=", guide_before, " immediate=", immediate.has_area(), " focus=", root.has_focus())
	check(is_equal_approx(float(world.call("player_simulation_speed")), 1.0) and not before_paused, "cold_neutral")
	if immediate.has_area() and root.get_visible_rect().has_point(immediate.get_center()):
		await click(immediate.get_center())
	var immediate_pass := is_equal_approx(float(world.call("player_simulation_speed")), 3.0) and not bool(world.call("is_simulation_paused"))
	print("UF_TIME_IMMEDIATE success=", immediate_pass, " speed=", world.call("player_simulation_speed"),
		" paused=", world.call("is_simulation_paused"))
	print("UF_TIME_BEFORE_READY pending=", world.call("actor_location_restore_pending"))
	var start_ready := Time.get_ticks_msec()
	while bool(world.call("actor_location_restore_pending")) and Time.get_ticks_msec() - start_ready < 10000:
		await process_frame
	var start_sim := float(world.call("simulation_time"))
	await frames(8)
	if not check(not bool(world.call("actor_location_restore_pending")) and float(world.call("simulation_time")) > start_sim, "world_input_ready"):
		finish()
		return
	print("UF_TIME_READY elapsed_ms=", Time.get_ticks_msec() - start_ready)
	# Validate a genuine visible HUD sequence after restore and rendered layout.
	check(_time_controls_disabled(hud, false), "all_time_controls_enable_after_restore")
	await RenderingServer.frame_post_draw
	await frames(6)
	var one: Rect2 = hud.call("time_control_button_rect", "1x")
	var three: Rect2 = hud.call("time_control_button_rect", "3x")
	if not check(one.has_area() and three.has_area() and root.get_visible_rect().has_point(one.get_center())
			and root.get_visible_rect().has_point(three.get_center()), "buttons_in_root_viewport"):
		finish()
		return
	await click(one.get_center())
	check(is_equal_approx(float(world.call("player_simulation_speed")), 1.0), "visible_1x")
	await click(three.get_center())
	var synthetic := is_equal_approx(float(world.call("player_simulation_speed")), 3.0) and not bool(world.call("is_simulation_paused"))
	print("UF_TIME_READY_SYNTHETIC success=", synthetic)
	check(is_equal_approx(float(world.call("player_simulation_speed")), 3.0)
		and not bool(world.call("is_simulation_paused")), "visible_3x_running")
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not check(pause.has_area() and root.get_visible_rect().has_point(pause.get_center()), "visible_pause"):
		finish()
		return
	await click(pause.get_center())
	var paused_at := float(world.call("simulation_time"))
	await frames(8)
	check(bool(world.call("is_simulation_paused")) and is_equal_approx(float(world.call("simulation_time")), paused_at), "actual_pause_holds_clock")
	var resume: Rect2 = hud.call("time_control_button_rect", "pause")
	if not check(resume.has_area(), "visible_resume"):
		finish()
		return
	await click(resume.get_center())
	check(not bool(world.call("is_simulation_paused")) and is_equal_approx(float(world.call("player_simulation_speed")), 3.0), "actual_resume_keeps_3x")
	var at := float(world.call("simulation_time"))
	await frames(8)
	check(float(world.call("simulation_time")) > at, "clock_advances")
	check(FileAccess.get_sha256(path) == saved_sha, "save_unchanged")
	finish()

func _time_controls_disabled(hud: Node, disabled: bool) -> bool:
	var pause := hud.get("_time_pause_button") as Button
	var speeds: Dictionary = hud.get("_time_speed_buttons")
	if pause == null or pause.disabled != disabled or speeds.size() != 3:
		return false
	for label in ["1x", "2x", "3x"]:
		var button := speeds.get(label) as Button
		if button == null or button.disabled != disabled:
			return false
	return true

func check(ok: bool, code: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
	print("UF_TIME_CHECK ", code, "=", ok)
	return ok

func finish() -> void:
	print("UF_TIME_RESULT checks=", checks, " failed=", failures)
	quit(0 if checks > 0 and failures == 0 else 1)

func frames(n: int) -> void:
	for i in n:
		await process_frame

func click_button(name: String) -> bool:
	var b := current_scene.find_child(name, true, false) as BaseButton
	if not check(b != null and b.is_visible_in_tree() and not b.disabled, name):
		return false
	await click(b.get_global_rect().get_center())
	return true

func click(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await process_frame
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = point
		e.global_position = point
		e.pressed = down
		if down:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(e, true)
		await process_frame

func key(code: int) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame
