extends SceneTree
## No resource or need injection. The diagnostic mode accelerates engine time
## only while waiting for starvation, then returns to the real player speed.
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAVE := "user://saves/default/world.json"
const WITNESS := "user://natural-emergency-witness.json"
var world: Node

func _initialize() -> void:
	run.call_deferred()

func fail(reason: String) -> void:
	Engine.time_scale = 1.0
	RenderingServer.set_render_loop_enabled(true)
	printerr("[NATURAL_EMERGENCY_FAIL] ", reason, " rows=", rows())
	quit(1)

func rows() -> Dictionary:
	var out := {}
	if world == null or not is_instance_valid(world):
		return out
	var c: Object = world.call("colony_object")
	if c == null:
		return out
	for id in world.call("colonist_ids"):
		out[id] = {"food": c.call("food_value", id), "hp": c.call("health_value", id),
			"energy": c.call("energy_value", id), "state": world.call("food_state", id)}
	return out

func wait_until(predicate: Callable, seconds: int) -> bool:
	var end := Time.get_ticks_msec() + seconds * 1000
	while Time.get_ticks_msec() < end:
		if predicate.call():
			return true
		await process_frame
	return false

func click(pos: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = pos
		e.global_position = pos
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		root.push_input(e, true)
		await process_frame

func key(code: int) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		Input.parse_input_event(e)
		await process_frame

func run() -> void:
	var host := OS.get_name()
	var home := OS.get_environment("APPDATA" if host == "Windows" else "XDG_DATA_HOME").replace("\\", "/").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if host == "Windows":
		home = home.to_lower()
		actual = actual.to_lower()
	var args := OS.get_cmdline_user_args()
	var diagnostic := args == PackedStringArray(["--uf-natural-diagnostic"])
	var reload := args == PackedStringArray(["--uf-natural-reload"])
	if host not in ["Linux", "Windows"] or DisplayServer.get_name() == "headless" \
			or (not diagnostic and not reload and args != PackedStringArray(["--uf-natural-3x"])) \
			or not home.is_absolute_path() or not home.get_file().begins_with("uf-natural-emergency-") \
			or not actual.begins_with(home + "/") or FileAccess.file_exists(SAVE) != reload \
			or FileAccess.file_exists(WITNESS) != reload \
			or (not reload and DirAccess.dir_exists_absolute(actual.path_join("saves"))):
		printerr("[NATURAL_EMERGENCY_REFUSED] requires isolated rendered fresh profile")
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		fail("official menu not loadable")
		return
	for frame in 8:
		await process_frame
	var start := current_scene.get_node_or_null("%NewGameButton") as Button
	if start == null or not start.is_visible_in_tree():
		fail("New Colony control missing")
		return
	await click(start.get_global_rect().get_center())
	if not await wait_until(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45):
		fail("New Colony did not open")
		return
	world = current_scene
	if not await wait_until(func(): return world.call("colony_object") != null and rows().size() == 2, 30):
		fail("normal colony failed to initialize")
		return
	if reload:
		var evidence: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
		var current := rows()
		if not evidence is Dictionary or int(evidence.get("pid", 0)) == OS.get_process_id() \
				or str(evidence.get("sha", "")) != FileAccess.get_sha256(SAVE) \
				or not current.has(str(evidence.get("id", ""))):
			fail("independent Continue witness failed")
			return
		var actor: Dictionary = current[str(evidence.id)]
		if float(actor.hp) >= 100.0 or absf(float(actor.hp) - float(evidence.hp)) > 0.1 \
				or absf(float(actor.food) - float(evidence.food)) > 0.5:
			fail("continued survival state differs from F5")
			return
		print("[NATURAL_EMERGENCY_CONTINUE] independent process retained fed injured colonist ", actor)
		quit(0)
		return
	var initial := rows()
	if not world.call("building_ids").is_empty() or str(world.call("session_slot")) != "default" or FileAccess.file_exists(SAVE):
		fail("not a fresh normal colony")
		return
	for id in initial:
		if float(initial[id].hp) < 99.9 or float(initial[id].food) < 99.0:
			fail("not normal starting needs")
			return
	print("[NATURAL_EMERGENCY_START] ", initial)
	var hud := world.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	await RenderingServer.frame_post_draw
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	if not speed.has_area():
		fail("real time control missing")
		return
	await click(speed.get_center())
	if not is_equal_approx(float(world.call("player_simulation_speed")), 3.0):
		fail("3x not selected")
		return
	var policy: Object = world.get("work_settings")
	hud.call("toggle_roster")
	hud.call("press_roster_key", KEY_Y, false)
	if bool(policy.get("emergency_foraging")):
		fail("could not use roster to disable emergency gathering")
		return
	hud.call("toggle_roster")
	if diagnostic:
		Engine.time_scale = 960.0
		RenderingServer.set_render_loop_enabled(false)
	print("[NATURAL_EMERGENCY_WAIT] speed=", world.call("player_simulation_speed"), " engine_scale=", Engine.time_scale)
	var progress_at := Time.get_ticks_msec() + 10000
	var injured := ""
	var deadline := Time.get_ticks_msec() + (150000 if diagnostic else 12000000)
	while Time.get_ticks_msec() < deadline:
		var now := rows()
		if Time.get_ticks_msec() >= progress_at:
			print("[NATURAL_EMERGENCY_PROGRESS] world_s=", world.call("simulation_time"), " rows=", now)
			progress_at = Time.get_ticks_msec() + 10000
		for id in now:
			if float(now[id].food) <= 0.01 and float(now[id].hp) < 99.7:
				injured = str(id)
				break
		if injured != "":
			break
		await process_frame
	Engine.time_scale = 1.0
	RenderingServer.set_render_loop_enabled(true)
	if injured == "":
		fail("natural shortage not reached within budget at world time " + str(world.call("simulation_time")))
		return
	var injury := rows()
	print("[NATURAL_EMERGENCY_SHORTAGE] diagnostic_wait=", diagnostic, " world_s=", world.call("simulation_time"), " rows=", injury)
	hud.call("toggle_roster")
	hud.call("press_roster_key", KEY_Y, false)
	if not bool(policy.get("emergency_foraging")):
		fail("could not reenable emergency gathering")
		return
	hud.call("toggle_roster")
	var saw_emergency := false
	deadline = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline:
		var now := rows()
		saw_emergency = saw_emergency or str(now[injured].state.get("work_kind", "")) == "emergency_forage"
		if saw_emergency and float(now[injured].food) > 10.0 and bool(world.call("work_note_contains", injured, "berry eaten")):
			print("[NATURAL_EMERGENCY_FED] ", now, " world_s=", world.call("simulation_time"))
			await key(KEY_F5)
			if not await wait_until(func(): return FileAccess.file_exists(SAVE), 10):
				fail("normal F5 did not produce save")
				return
			var f := FileAccess.open(WITNESS, FileAccess.WRITE)
			if f == null:
				fail("could not write independent Continue witness")
				return
			f.store_string(JSON.stringify({"pid": OS.get_process_id(), "id": injured,
				"hp": now[injured].hp, "food": now[injured].food, "sha": FileAccess.get_sha256(SAVE)}))
			f.close()
			print("[NATURAL_EMERGENCY_RESULT] natural injury→real emergency harvest→real meal→F5; no HP healing asserted; diagnostic_wait=", diagnostic)
			quit(0)
			return
		await process_frame
	fail("no natural emergency feeding. saw_emergency=" + str(saw_emergency)
		+ " work=" + str(world.call("work_report")) + " history=" + str(world.call("work_note_history", injured)))
