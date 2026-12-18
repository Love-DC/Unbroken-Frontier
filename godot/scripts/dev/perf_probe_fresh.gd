extends SceneTree

## Isolated real-window timing; no save, actor changes, speed overrides, perf frame forcing or camera teleport.
## Uses fixed default seed and actual middle mouse movement. Retains VSync/frame-cap defaults.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WORKLOAD := "fresh-colony-two-founders-v1"
var world: Node

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	var mode: PackedStringArray = OS.get_cmdline_user_args()
	var cpu_buckets: bool = mode == PackedStringArray(["--uf-fresh-cpu-buckets"])
	if (not cpu_buckets and mode != PackedStringArray(["--uf-fresh-perf"])) or not isolated():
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
	if cpu_buckets:
		await measure_cpu_buckets()
		quit(0)
		return
	var origin: Vector2 = world.call("camera_position")
	var scene_seed := int((world.call("get_streamer_stats") as Dictionary).get("seed", -1))
	if scene_seed != Coords.SEED:
		quit(1)
		return
	print("UF_FRESH_PERF_CONFIG ", JSON.stringify({"workload": WORKLOAD, "seed": scene_seed,
		"display": DisplayServer.get_name(), "gpu": RenderingServer.get_video_adapter_name(),
		"resolution": DisplayServer.window_get_size(), "speed": 1, "max_fps": Engine.max_fps,
		"vsync": DisplayServer.window_get_vsync_mode()}))
	await measure("idle_1x", 6500, origin)
	await measure("drag_1x", 6500, origin)
	await measure("six_chunk_boundaries_1x", 11000, origin)
	quit(0)

## One stationary, normal 1x fresh-colony phase; no camera input or fixed FPS.
## Performance monitors supply the most recent idle/physics samples (not script-
## only exclusive slices). Rendering CPU fields are separate engine reports;
## do not add these percentiles or interpret zero timestamps as zero work.
func measure_cpu_buckets() -> void:
	var viewport: RID = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(viewport, true)
	for i in 3:
		await process_frame
	var process_us: Array[float] = []
	var physics_us: Array[float] = []
	var setup_us: Array[float] = []
	var viewport_us: Array[float] = []
	var end: int = Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < end and process_us.size() < 4096:
		await process_frame
		process_us.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000000.0)
		physics_us.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000000.0)
		var setup_cpu_ms: float = RenderingServer.get_frame_setup_time_cpu()
		if is_finite(setup_cpu_ms) and setup_cpu_ms > 0.0:
			setup_us.append(setup_cpu_ms * 1000.0)
		var viewport_cpu_ms: float = RenderingServer.viewport_get_measured_render_time_cpu(viewport)
		if is_finite(viewport_cpu_ms) and viewport_cpu_ms > 0.0:
			viewport_us.append(viewport_cpu_ms * 1000.0)
	RenderingServer.viewport_set_measure_render_time(viewport, false)
	# The render-positive fields distinguish an unavailable report from zero CPU
	# work. Viewport refers only to the root viewport, not all windows/targets.
	print("UF_FRESH_CPU_BUCKETS samples=%d process_p95_us=%d physics_p95_us=%d render_setup_positive=%d render_setup_p95_us=%d root_render_positive=%d root_render_p95_us=%d" % [
		process_us.size(), roundi(percentile(process_us, 0.95)), roundi(percentile(physics_us, 0.95)),
		setup_us.size(), roundi(percentile(setup_us, 0.95)), viewport_us.size(), roundi(percentile(viewport_us, 0.95)),
	])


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

func measure(phase: String, duration_ms: int, origin: Vector2) -> void:
	var start := Time.get_ticks_usec()
	var last := start
	var base: Dictionary = world.call("get_streamer_stats")
	var prev := base
	var prev_fog: Dictionary = world.call("get_fog_stats")
	var stats: Array[float] = []
	var cpu: Array[float] = []
	var read_cost: Array[float] = []
	var worst: Array[Dictionary] = []
	var cross := 0
	var apply_hitches := 0
	var completed_hitches := 0
	var fog_hitches := 0
	var over_50 := 0
	var over_100 := 0
	var gen_max := 0.0
	var tile_max := 0
	var travel := Vector2.ZERO
	var destination := Vector2.ZERO
	var current_chunk: Vector2i = base.get("camera_chunk", Vector2i.ZERO)
	var initial_chunk := current_chunk
	var chunk_px := float(Coords.CHUNK_SIZE * Coords.TILE_SIZE)
	var six_edge_distance := (float(initial_chunk.x + 6) * chunk_px) + chunk_px * 0.5 - origin.x
	if phase != "idle_1x":
		mouse_button(MOUSE_BUTTON_MIDDLE, true)
	while Time.get_ticks_usec() < start + duration_ms * 1000:
		await process_frame
		var now := Time.get_ticks_usec()
		var elapsed := float(now - start) / 1000000.0
		var frame := float(now - last) / 1000.0
		last = now
		stats.append(frame)
		var process_cpu := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		cpu.append(process_cpu)
		var sg: Dictionary = world.call("get_streamer_stats")
		var fg: Dictionary = world.call("get_fog_stats")
		var ack := int(sg.get("generated", 0)) - int(prev.get("generated", 0))
		var loaded := int(sg.get("loaded", 0)) - int(prev.get("loaded", 0))
		var tile_ops := int(sg.get("tile_ops_last_frame", 0))
		var reveal := int(fg.get("total_newly_revealed", 0)) - int(prev_fog.get("total_newly_revealed", 0))
		var gen_latency := float(sg.get("last_gen_ms", 0.0))
		if ack > 0:
			gen_max = maxf(gen_max, gen_latency)
		tile_max = maxi(tile_max, tile_ops)
		var chunk: Vector2i = sg.get("camera_chunk", current_chunk)
		if chunk != current_chunk:
			cross += absi(chunk.x - current_chunk.x) + absi(chunk.y - current_chunk.y)
			current_chunk = chunk
		if frame > 50.0:
			over_50 += 1
			apply_hitches += int(loaded > 0 or tile_ops > 0)
			completed_hitches += int(ack > 0)
			fog_hitches += int(reveal > 0)
		if frame > 100.0:
			over_100 += 1
		worst.append({"ms": frame, "cpu_ms": process_cpu, "loaded": loaded, "generated_seen": ack,
			"tile_ops": tile_ops, "fog_revealed_delta": reveal, "worker_completion_latency_ms": gen_latency if ack > 0 else 0.0})
		worst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.ms) > float(b.ms))
		if worst.size() > 5:
			worst.pop_back()
		prev = sg
		prev_fog = fg
		if phase == "drag_1x":
			destination = Vector2(96.0 * (0.5 - 0.5 * cos(elapsed * TAU / 6.0)), 0.0)
		elif phase == "six_chunk_boundaries_1x":
			# Traverse exact eastward distance over nine seconds; allow two seconds to settle.
			destination = Vector2(six_edge_distance * clampf(elapsed / 9.0, 0.0, 1.0), 0.0)
		if phase != "idle_1x":
			camera_motion(-(destination - travel) * float(world.call("camera_zoom")))
			travel = destination
		read_cost.append(float(Time.get_ticks_usec() - now) / 1000.0)
	if phase != "idle_1x":
		mouse_button(MOUSE_BUTTON_MIDDLE, false)
	print("UF_FRESH_PERF_PHASE ", JSON.stringify({"phase": phase, "frames":stats.size(),
		"p95": percentile(stats, 0.95), "p99":percentile(stats, 0.99), "max":percentile(stats, 1.0),
		"wall_over_50":over_50, "wall_over_100":over_100, "process_p95":percentile(cpu, 0.95),
		"sample_cost_p95":percentile(read_cost, 0.95), "boundary_crossings":cross,
		"generated":int(prev.get("generated", 0))-int(base.get("generated", 0)),
		"loaded":int(prev.get("loaded", 0))-int(base.get("loaded", 0)), "max_tile_ops_seen":tile_max,
		"observed_worker_completion_max_ms":gen_max, "hitches_with_apply_or_tile_ops":apply_hitches,
		"hitches_with_worker_completion":completed_hitches, "hitches_with_new_fog_reveal":fog_hitches,
		"worst_frames":worst}))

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

func camera_motion(relative: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = root.get_visible_rect().get_center()
	e.global_position = e.position
	e.relative = relative
	e.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(e, true)
