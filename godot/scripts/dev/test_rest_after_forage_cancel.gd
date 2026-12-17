extends SceneTree
## Normal-menu survival with no need, resource, map, or position injection.
## Accelerates only the natural setup and returns to true player 3× before
## the emergency trip or the cancellation. Use a disposable rendered profile.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	root.warp_mouse(point)
	await frames(3)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.position = point
		e.global_position = point
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func click_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await click(button.get_global_rect().get_center())
	return true

func isolated_rendered_profile() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-rest-forage.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_REST_FORAGE_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-rest-forage-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-rest-forage-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func toggle_forage(hud: Node, enabled: bool) -> bool:
	var policy: Object = current_scene.get("work_settings")
	if bool(policy.get("emergency_foraging")) == enabled:
		return true
	hud.call("toggle_roster")
	hud.call("press_roster_key", KEY_Y, false)
	hud.call("toggle_roster")
	return bool(policy.get("emergency_foraging")) == enabled

func run() -> void:
	if not isolated_rendered_profile() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	change_scene_to_file(MENU)
	await frames(18)
	if not await click_button("ColoniesButton") or not await click_button("CreateColony"):
		finish()
		return
	for _i in 200:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "official menu loads an isolated colony"):
		finish()
		return
	var actors: Array = world.colonist_ids()
	ck(actors.size() == 2 and world.building_ids().is_empty() and world.simulation_time() < 60.0,
		"fresh colony with two founders and no injected buildings")
	var colony: Object = world.colony_object()
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	ck(world.set_player_simulation_speed(3.0), "uses player 3x setting")
	ck(is_equal_approx(world.player_simulation_speed(), 3.0), "uses player 3x after diagnostic waiting")
	ck(toggle_forage(hud, true), "ordinary starter emergency gathering remains enabled")
	var initial_time: float = world.simulation_time()
	var deadline := Time.get_ticks_msec() + 145000
	var turned_off := false
	var target := ""
	var stamped := -1
	# Accelerate only the natural precondition. Keep all game rules, supplies,
	# yields, injuries, energy and positions untouched.
	world.set_simulation_paused(false)
	world.set("simulation_scale", 7200.0)
	RenderingServer.set_render_loop_enabled(false)
	while Time.get_ticks_msec() < deadline:
		var elapsed: float = world.simulation_time() - initial_time
		var hour := int(elapsed / 3600.0)
		if hour != stamped:
			stamped = hour
			var metrics := []
			for id: String in actors:
				var e: Dictionary = world.energy_state(id)
				metrics.append([id, snappedf(float(colony.call("food_value", id)), 0.01), snappedf(float(e.energy), 0.01), e.resting, e.work_kind])
			print("REST_FORAGE_WAIT hour=", hour, " state=", metrics)
		if not turned_off and elapsed >= 39600.0:
			turned_off = toggle_forage(hud, false)
			if not turned_off:
				break
		if turned_off:
			for id: String in actors:
				var energy: Dictionary = world.energy_state(id)
				if bool(energy.resting) and float(energy.energy) > 30.0 and float(energy.energy) < 70.0 \
						and bool(colony.call("should_seek_food", id)) and bool(colony.call("is_alive", id)):
					target = id
					break
		if target != "" or elapsed > 60000.0:
			break
		await process_frame
	world.set_simulation_paused(true)
	world.set("simulation_scale", 1.0)
	Engine.time_scale = 1.0
	RenderingServer.set_render_loop_enabled(true)
	if not ck(turned_off and target != "", "natural hunger arrives while a real rest is already above its start threshold"):
		finish()
		return
	ck(toggle_forage(hud, true), "player turns emergency gathering back on")
	world.set_simulation_paused(false)
	deadline = Time.get_ticks_msec() + 16000
	var key := ""
	while Time.get_ticks_msec() < deadline:
		var assignments: Dictionary = world.get("_auto_assignments")
		var order: Dictionary = assignments.get(target, {})
		if order.get("job") == "emergency_forage" and order.get("resume_rest", false):
			key = str(order.get("key", ""))
			break
		await process_frame
	world.set_simulation_paused(true)
	if not ck(key != "" and not world.energy_state(target).resting, "a naturally sourced rescue trip interrupts the existing rest"):
		finish()
		return
	var before_energy: float = world.energy_state(target).energy
	ck(before_energy > 25.0 and before_energy < 85.0, "cancellation occurs inside the real rest hysteresis")
	ck(toggle_forage(hud, false), "player cancels in-flight emergency gathering in roster")
	ck(world.debug_claim_owner(key) == "" and world.energy_state(target).work_kind != "emergency_forage",
		"the canceled emergency releases the real bush reservation")
	ck(world.energy_state(target).resting and is_equal_approx(world.energy_state(target).energy, before_energy),
		"canceling the temporary trip resumes the interrupted rest without changing energy")
	finish()

func finish() -> void:
	Engine.time_scale = 1.0
	RenderingServer.set_render_loop_enabled(true)
	await frames(60)
	print("UF_REST_FORAGE_CANCEL %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
