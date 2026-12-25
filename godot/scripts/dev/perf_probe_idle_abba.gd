extends SceneTree

## Isolated real-window timing; no save, actor changes, speed overrides, perf frame forcing or camera teleport.
## Uses fixed default seed and actual middle mouse movement. Retains VSync/frame-cap defaults.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WORKLOAD := "fresh-colony-two-founders-idle-pause-abba-v1"
var world: Node

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-fresh-perf"]) or not isolated():
		print("UF_FRESH_PERF_REFUSED")
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		quit(1)
		return
	for _i in 18:
		await process_frame
	if not await click_menu("ColoniesButton") or not await click_menu("CreateColony"):
		quit(1)
		return
	var until := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < until:
		if current_scene != null and current_scene.has_method("colony_object") and current_scene.call("colony_object") != null:
			world = current_scene
			break
		await process_frame
	if world == null or bool(world.call("load_failed")) or world.call("colonist_ids").size() != 2 \
			or not is_equal_approx(float(world.call("player_simulation_speed")), 1.0):
		quit(1)
		return
	var hud := world.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	await until_ms(Time.get_ticks_msec() + 6000)
	var origin: Vector2 = world.call("camera_position")
	var scene_seed := int((world.call("get_streamer_stats") as Dictionary).get("seed", -1))
	if scene_seed != Coords.SEED:
		quit(1)
		return
	print("UF_FRESH_PERF_CONFIG ", JSON.stringify({"workload": WORKLOAD, "seed": scene_seed,
		"display": DisplayServer.get_name(), "gpu": RenderingServer.get_video_adapter_name(),
		"resolution": DisplayServer.window_get_size(), "speed": 1, "max_fps": Engine.max_fps,
		"vsync": DisplayServer.window_get_vsync_mode()}))
	var zoom := float(world.call("camera_zoom"))
	var ok := true
	ok = await measure_idle("running_A", false, hud, origin, zoom) and ok
	ok = await measure_idle("paused_A", true, hud, origin, zoom) and ok
	ok = await measure_idle("paused_B", true, hud, origin, zoom) and ok
	ok = await measure_idle("running_B", false, hud, origin, zoom) and ok
	print("UF_IDLE_PERF_RESULT ok=", ok)
	quit(0 if ok else 1)

func isolated() -> bool:
	if DirAccess.dir_exists_absolute("user://saves") or DisplayServer.get_name() == "headless":
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-fresh-perf.").is_empty()
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows":
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var token := home.get_file().trim_prefix("uf-ci-fresh-perf-")
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home == OS.get_environment("UF_CI_FRESH_PERF_PROFILE").replace("\\", "/").trim_suffix("/") \
		and home.is_absolute_path() and home == home.simplify_path() and home.get_file().begins_with("uf-ci-fresh-perf-") \
		and token.length() == 32 and token.is_valid_hex_number(false) \
		and profile.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

## ABBA on one naturally allocated colony. No process/task/visual systems are disabled.
func measure_idle(phase: String, paused: bool, hud: Node, origin: Vector2, zoom: float) -> bool:
	if bool(world.call("is_simulation_paused")) != paused:
		var pause: Rect2 = hud.call("time_control_button_rect", "pause")
		if not pause.has_area() or not root.get_visible_rect().has_point(pause.get_center()):
			return false
		mouse_button(MOUSE_BUTTON_LEFT, true, pause.get_center())
		await process_frame
		mouse_button(MOUSE_BUTTON_LEFT, false, pause.get_center())
		await process_frame
	if bool(world.call("is_simulation_paused")) != paused:
		return false
	await until_ms(Time.get_ticks_msec() + 1000)
	var start := Time.get_ticks_usec()
	var last := start
	var start_time := float(world.call("simulation_time"))
	var start_stats: Dictionary = world.call("get_streamer_stats")
	var wall: Array[float] = []
	var cpu: Array[float] = []
	var physics: Array[float] = []
	var draws: Array[float] = []
	var objects: Array[float] = []
	var hud_wall: Array[float] = []
	var no_hud_wall: Array[float] = []
	var hud_cpu: Array[float] = []
	var no_hud_cpu: Array[float] = []
	var over50_hud := 0
	var over50_other := 0
	var over100 := 0
	while Time.get_ticks_usec() < start + 5800000:
		await process_frame
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		last = now
		# Existing HUD _process resets _elapsed to exactly zero only when it calls
		# its periodic _refresh. Observe the previous frame; do not invoke it.
		var refresh_observed: bool = float(hud.get("_elapsed")) == 0.0
		var process_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		wall.append(ms)
		cpu.append(process_ms)
		physics.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		draws.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		objects.append(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		if refresh_observed:
			hud_wall.append(ms)
			hud_cpu.append(process_ms)
			over50_hud += int(ms > 50.0)
		else:
			no_hud_wall.append(ms)
			no_hud_cpu.append(process_ms)
			over50_other += int(ms > 50.0)
		over100 += int(ms > 100.0)
	var end_time := float(world.call("simulation_time"))
	var end_stats: Dictionary = world.call("get_streamer_stats")
	var no_camera_change: bool = (world.call("camera_position") as Vector2).distance_to(origin) < 0.01 \
		and is_equal_approx(float(world.call("camera_zoom")), zoom)
	var valid := no_camera_change and (bool(world.call("is_simulation_paused")) == paused) \
		and (is_equal_approx(end_time, start_time) if paused else end_time > start_time) \
		and is_equal_approx(float(world.call("player_simulation_speed")), 1.0)
	print("UF_IDLE_PERF_PHASE ", JSON.stringify({"phase": phase, "valid":valid, "paused":paused,
		"clock_delta":end_time-start_time, "frames":wall.size(), "wall_p50":percentile(wall,0.5),
		"wall_p95":percentile(wall,0.95),"wall_p99":percentile(wall,0.99), "max":percentile(wall,1.0),
		"over_50":over50_hud+over50_other,"over_100":over100,
		"process_p50":percentile(cpu,0.5),"process_p95":percentile(cpu,0.95),
		"physics_p95":percentile(physics,0.95),"draw_calls_median":percentile(draws,0.5),
		"render_objects_median":percentile(objects,0.5),"hud_n":hud_wall.size(),
		"hud_wall_p50":percentile(hud_wall,0.5),"other_wall_p50":percentile(no_hud_wall,0.5),
		"hud_wall_p95":percentile(hud_wall,0.95),"other_wall_p95":percentile(no_hud_wall,0.95),
		"hud_process_p50":percentile(hud_cpu,0.5),"other_process_p50":percentile(no_hud_cpu,0.5),
		"over50_hud":over50_hud,"over50_other":over50_other,
		"generated":int(end_stats.get("generated",0))-int(start_stats.get("generated",0)),
		"loaded":int(end_stats.get("loaded",0))-int(start_stats.get("loaded",0))}))
	return valid


func percentile(values: Array[float], quantile: float) -> float:
	if values.is_empty():
		return 0.0
	values.sort()
	return values[clampi(ceili(quantile * values.size()) - 1, 0, values.size() - 1)]

func until_ms(end: int) -> void:
	while Time.get_ticks_msec() < end:
		await process_frame

func click_menu(name: String) -> bool:
	var b := current_scene.find_child(name, true, false) as BaseButton
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	var point := b.get_global_rect().get_center()
	for down in [true, false]:
		mouse_button(MOUSE_BUTTON_LEFT, down, point)
		await process_frame
	return true

func mouse_button(button: MouseButton, down: bool, point: Vector2 = Vector2(-1, -1)) -> void:
	var e := InputEventMouseButton.new()
	e.position = root.get_visible_rect().get_center() if point.x < 0 else point
	e.global_position = e.position
	e.button_index = button
	e.pressed = down
	if down:
		e.button_mask = MOUSE_BUTTON_MASK_MIDDLE if button == MOUSE_BUTTON_MIDDLE else MOUSE_BUTTON_MASK_LEFT
	root.push_input(e, true)

