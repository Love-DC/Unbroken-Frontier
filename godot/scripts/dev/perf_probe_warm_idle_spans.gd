extends SceneTree

## Reuse #530/#534 scopes in the same native game viewport; aggregate only.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAMPLE_FRAMES := 128
var world: Node
var anchor := Vector2.ZERO
var low_zoom := 1.0


var collector := Collector.new()
const SCOPES := ["sim", "fog", "hud", "work", "plants", "animals", "frontier", "render"]


class Collector extends RefCounted:
	var times: Dictionary = {}
	var events: Dictionary = {}
	var units: Dictionary = {}
	var slices: Dictionary = {}
	var history: Dictionary = {}

	func capture(scope: String, us: int, work: int = 0, stepped: int = 0, archived: int = 0) -> void:
		var key := "sim" if scope == "simulation" else scope
		times[key] = int(times.get(key, 0)) + us
		events[key] = int(events.get(key, 0)) + 1
		units[key] = int(units.get(key, 0)) + work
		slices[key] = int(slices.get(key, 0)) + stepped
		history[key] = int(history.get(key, 0)) + archived

	func clear_frame() -> void:
		times.clear()
		events.clear()
		units.clear()
		slices.clear()
		history.clear()


func _initialize() -> void:
	start.call_deferred()


func start() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-warm-idle-spans"]) or not isolated():
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		quit(1)
		return
	await frames(22)
	if not await click_menu("ColoniesButton"):
		quit(1)
		return
	await frames(8)
	if not await click_menu("CreateColony"):
		quit(1)
		return
	var limit := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < limit:
		if current_scene != null and current_scene.has_method("colony_object") and current_scene.call("colony_object") != null:
			world = current_scene
			break
		await process_frame
	if world == null or bool(world.call("load_failed")) or world.call("colonist_ids").size() != 2:
		quit(1)
		return
	var hud := world.get_node("HUD")
	await frames(24)
	var start_button := hud.find_child("GuideStartButton", true, false) as Button
	if start_button == null or not start_button.is_visible_in_tree():
		quit(1)
		return
	await click(start_button.get_global_rect().get_center())
	if bool(hud.call("guide_visible")) or not await wait_for_warm():
		print("UF_IDLE_SPAN_RESULT valid=0 lanes=0 stage=warmup")
		quit(1)
		return
	if not is_equal_approx(float(world.call("player_simulation_speed")), 1.0):
		quit(1)
		return
	anchor = world.call("camera_position")
	low_zoom = float(world.call("camera_zoom"))
	world.set("_private_frame_probe", collector)
	hud.set("_private_frame_probe", collector)
	# CPU setup + the root viewport's measured CPU render duration; not GPU time.
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var valid := 0
	valid += int(await measure("P0", true, rid))
	valid += int(await measure("R0", false, rid))
	valid += int(await measure("R1", false, rid))
	valid += int(await measure("P1", true, rid))
	RenderingServer.viewport_set_measure_render_time(rid, false)
	world.set("_private_frame_probe", null)
	hud.set("_private_frame_probe", null)
	print("UF_IDLE_SPAN_RESULT valid=%d lanes=%d stage=done" % [int(valid == 4), valid])
	quit(0 if valid == 4 else 1)


func isolated() -> bool:
	if DirAccess.dir_exists_absolute("user://saves") or DisplayServer.get_name() == "headless" or DisplayServer.window_get_size() != Vector2i(900, 600):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-warm-idle-span.").is_empty()
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows":
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var token := home.get_file().trim_prefix("uf-ci-warm-idle-span-")
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home == OS.get_environment("UF_CI_WARM_IDLE_SPAN_PROFILE").replace("\\", "/").trim_suffix("/") \
		and home.is_absolute_path() and home == home.simplify_path() and home.get_file().begins_with("uf-ci-warm-idle-span-") \
		and token.length() == 32 and token.is_valid_hex_number(false) \
		and profile.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

func frames(count: int) -> void:
	for _i in count:
		await process_frame


func click(point: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		root.push_input(e, true)
		await process_frame


func click_menu(name: String) -> bool:
	var b := current_scene.find_child(name, true, false) as BaseButton
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	await click(b.get_global_rect().get_center())
	return true


func idle_stream(s: Dictionary) -> bool:
	return int(s.get("pending_chunks", -1)) == 0 and int(s.get("op_queue_size", -1)) == 0 \
		and int(s.get("active_chunks", 0)) > 0


func wait_for_warm() -> bool:
	var until := Time.get_ticks_msec() + 24000
	var settled := 0
	var last_loaded := -1
	while Time.get_ticks_msec() < until:
		await process_frame
		var s: Dictionary = world.call("get_streamer_stats")
		var count: int = int(s.get("loaded", -1))
		settled = settled + 1 if idle_stream(s) and count == last_loaded else 0
		if settled >= 40:
			return true
		last_loaded = count
	return false


func stat_delta(last: Dictionary, first: Dictionary, key: String) -> int:
	return int(last.get(key, 0)) - int(first.get(key, 0))


func percentile(values: Array[int], rank: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return values[clampi(ceili(rank * values.size()) - 1, 0, values.size() - 1)]


func measure(lane: String, paused: bool, rid: RID) -> bool:
	world.call("set_simulation_paused", paused)
	await frames(24)
	var engine_stream: Object = world.get("_streamer")
	var keys_before: Array = engine_stream.call("active_chunk_keys")
	keys_before.sort()
	var first: Dictionary = world.call("get_streamer_stats")
	var tiles_before: Dictionary = world.call("get_tile_ops_stats")
	var fog_before: Dictionary = world.call("get_fog_stats")
	var clock_before: float = float(world.call("simulation_time"))
	var timings: Dictionary = {}
	var events: Dictionary = {}
	var units: Dictionary = {}
	var slices: Dictionary = {}
	var history: Dictionary = {}
	var dominant: Dictionary = {}
	var peaks: Dictionary = {}
	for scope: String in SCOPES:
		var fresh: Array[int] = []
		timings[scope] = fresh
		events[scope] = 0
		units[scope] = 0
		slices[scope] = 0
		history[scope] = 0
		dominant[scope] = 0
		peaks[scope] = 0
	var wall: Array[int] = []
	var sampler: Array[int] = []
	var stream_frames := 0
	var slow100 := 0
	var dispatch_paths := 0
	var unscoped100 := 0
	var previous := first
	var camera_chunk: Vector2i = first.get("camera_chunk", Vector2i.ZERO)
	var valid := idle_stream(first) and bool(world.call("is_simulation_paused")) == paused
	collector.clear_frame()
	var tick := Time.get_ticks_usec()
	for _i in SAMPLE_FRAMES:
		await process_frame
		var now := Time.get_ticks_usec()
		var frame_us := now - tick
		tick = now
		wall.append(frame_us)
		slow100 += int(frame_us >= 100000)
		var renderer_cpu := maxi(0, roundi((RenderingServer.get_frame_setup_time_cpu() \
			+ RenderingServer.viewport_get_measured_render_time_cpu(rid)) * 1000.0))
		# Renderer CPU is the RenderingServer's most recent frame measurement,
		# reported separately; don't prove half-frame dominance from its lag.
		collector.capture("render", renderer_cpu)
		for scope: String in SCOPES:
			var elapsed: int = int(collector.times.get(scope, 0))
			var n: int = int(collector.events.get(scope, 0))
			if n > 0:
				(timings[scope] as Array).append(elapsed)
				events[scope] += n
				units[scope] += int(collector.units.get(scope, 0))
				slices[scope] += int(collector.slices.get(scope, 0))
				history[scope] += int(collector.history.get(scope, 0))
				peaks[scope] = maxi(int(peaks[scope]), elapsed)
				if scope != "render" and frame_us >= 100000 and elapsed * 2 >= frame_us:
					dominant[scope] += 1
		if int(collector.units.get("work", 0)) > 0:
			var dispatch: Dictionary = world.call("work_dispatch_stats")
			dispatch_paths += int(dispatch.get("path_calls", 0))
		# Work/plants/animals/frontier are nested in sim, never add them again.
		var own_us: int = int(collector.times.get("sim", 0)) + int(collector.times.get("fog", 0)) + int(collector.times.get("hud", 0))
		if frame_us >= 100000 and own_us * 2 < frame_us:
			unscoped100 += 1
		collector.clear_frame()
		var current: Dictionary = world.call("get_streamer_stats")
		var observed_chunk: Vector2i = current.get("camera_chunk", Vector2i.ZERO)
		var observed_anchor: Vector2 = world.call("camera_position")
		var streamed: bool = not idle_stream(current) or observed_chunk != camera_chunk \
			or stat_delta(current, previous, "loaded") != 0 or stat_delta(current, previous, "generated") != 0
		stream_frames += int(streamed)
		valid = valid and not streamed and anchor.distance_to(observed_anchor) <= 0.01 \
			and is_equal_approx(float(world.call("camera_zoom")), low_zoom)
		previous = current
		sampler.append(Time.get_ticks_usec() - now)
	var keys_after: Array = engine_stream.call("active_chunk_keys")
	keys_after.sort()
	var tiles_after: Dictionary = world.call("get_tile_ops_stats")
	var fog_after: Dictionary = world.call("get_fog_stats")
	var clock_after: float = float(world.call("simulation_time"))
	var sampling95 := percentile(sampler, 0.95)
	var gen := stat_delta(previous, first, "generated")
	var loaded := stat_delta(previous, first, "loaded")
	var unloaded := stat_delta(previous, first, "unloaded")
	valid = valid and keys_before == keys_after and gen == 0 and loaded == 0 and unloaded == 0 \
		and int(events.sim) == SAMPLE_FRAMES and sampling95 < 3000
	if paused:
		valid = valid and clock_before == clock_after and int(events.plants) == 0 and int(events.animals) == 0 \
			and int(events.frontier) == 0 and int(events.work) == 0
	else:
		valid = valid and clock_after > clock_before and int(events.plants) > 0 and int(events.animals) > 0
	print("UF_IDLE_SPAN_LANE %s valid=%d n=%d p95=%d p99=%d max=%d slow100=%d unscoped100=%d sampler95=%d gen=%d load=%d unload=%d stream=%d refresh=%d fog=%d dispatch_paths=%d" % [
		lane, int(valid), wall.size(), percentile(wall, 0.95), percentile(wall, 0.99), percentile(wall, 1.0), slow100,
		unscoped100, sampling95, gen, loaded, unloaded, stream_frames,
		stat_delta(tiles_after, tiles_before, "view_refreshed"), stat_delta(fog_after, fog_before, "total_newly_revealed"), dispatch_paths])
	for scope: String in SCOPES:
		var span: Array[int] = timings[scope]
		print("UF_IDLE_SPAN_SCOPE %s %s events=%d units=%d slices=%d history=%d p95=%d peak=%d slowhalf=%d" % [
			lane, scope, int(events[scope]), int(units[scope]), int(slices[scope]), int(history[scope]),
			percentile(span, 0.95), int(peaks[scope]), int(dominant[scope])])
	return valid
