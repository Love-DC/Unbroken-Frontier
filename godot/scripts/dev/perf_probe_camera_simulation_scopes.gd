extends SceneTree

## Private real-window same-chunk camera experiment. Identical ground/vision
## and input in A/B/B/A; pause control/time indicator intentionally differ.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-fauna-slice-inner"
const N := 96
const HALF := 48
const STEP := 1.5
const CHUNK_PX := Coords.CHUNK_SIZE * Coords.TILE_SIZE
const PRIMARY: Array[String] = ["work", "plants", "animals", "frontier"]
const NESTED: Array[String] = ["inbound_check", "init_baseline", "init_herd", "history_check", "history_prepare",
	"history_warm", "advance_empty", "advance_slices", "transfer",
	"food_scan", "food_provider", "movement", "graze", "pair_attempt", "breeding_step", "breeding_food"]
const SUBSCOPES: Array[String] = PRIMARY + NESTED


class Collector extends RefCounted:
	var times: Dictionary[String, int] = {}
	var events: Dictionary[String, int] = {}
	var event_us: Dictionary = {}
	var units: Dictionary[String, int] = {}
	var slices: Dictionary[String, int] = {}
	var history: Dictionary[String, int] = {}
	var detach := false

	func reset() -> void:
		times.clear()
		events.clear()
		event_us.clear()
		units.clear()
		slices.clear()
		history.clear()

	func capture(scope: String, us: int, work: int = 0, slices_done: int = 0, history_done: int = 0) -> void:
		if detach:
			return
		times[scope] = int(times.get(scope, 0)) + us
		events[scope] = int(events.get(scope, 0)) + 1
		if not event_us.has(scope):
			event_us[scope] = []
		event_us[scope].append(us)
		units[scope] = int(units.get(scope, 0)) + work
		slices[scope] = int(slices.get(scope, 0)) + slices_done
		history[scope] = int(history.get(scope, 0)) + history_done


var world: Node
var hud: Node
var stream: Object
var collector := Collector.new()
var actors: Array[Node2D] = []
var tiles: Array[Vector2i] = []
var visible: Array = []
var active: Array = []
var start := Vector2.ZERO
var zoom := 1.0
var profile: Dictionary = {}
var slot := ""


func _initialize() -> void:
	_run.call_deferred()


func _isolated() -> bool:
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves"):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-fauna-slice-inner.").is_empty()
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-fauna-slice-inner-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func _refuse(stage: String) -> void:
	collector.detach = true
	print("UF_FAUNA_SLICE denied=", stage)
	quit(1)


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _mouse(which: MouseButton, down: bool, point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = which
	event.button_mask = (MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else MOUSE_BUTTON_MASK_LEFT) if down else 0
	event.pressed = down
	event.position = point
	event.global_position = point
	root.push_input(event, true)


func _click(point: Vector2) -> void:
	for down in [true, false]:
		_mouse(MOUSE_BUTTON_LEFT, down, point)
		await process_frame


func _menu(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if button == null or not button.is_visible_in_tree() or button.disabled:
		return false
	await _click(button.get_global_rect().get_center())
	return true


func _set_paused(paused: bool) -> bool:
	if bool(world.call("is_simulation_paused")) != paused:
		var rect: Rect2 = hud.call("time_control_button_rect", "pause")
		if not rect.has_area() or not root.get_visible_rect().has_point(rect.get_center()):
			return false
		await _click(rect.get_center())
	return bool(world.call("is_simulation_paused")) == paused


func _drag(world_step: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = root.get_visible_rect().get_center()
	event.global_position = event.position
	event.relative = Vector2(-world_step * zoom, 0.0)
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(event, true)


func _actor_tiles() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for actor: Node2D in actors:
		result.append(actor.call("world_tile"))
	return result


func _visible_keys() -> Array:
	var state: Object = world.call("map_memory")
	var keys: Array = state.call("visible_keys")
	keys.sort()
	return keys


func _p95(values: Array[float], bucket_ms: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return clampi(int(floor(values[ceili(0.95 * values.size()) - 1] / bucket_ms)), 0, 400)


func _p99(values: Array[float], bucket_ms: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return clampi(int(floor(values[ceili(0.99 * values.size()) - 1] / bucket_ms)), 0, 400)


func _steady(a: Dictionary, b: Dictionary) -> bool:
	return int(a.generated) == int(b.generated) and int(a.loaded) == int(b.loaded) \
		and int(a.unloaded) == int(b.unloaded) and a.camera_chunk == b.camera_chunk \
		and int(a.pending_chunks) == 0 and int(b.pending_chunks) == 0 \
		and int(a.op_queue_size) == 0 and int(b.op_queue_size) == 0


func _same_state() -> bool:
	var current_profile: Dictionary = world.get("work_settings").call("serialize")
	return _actor_tiles() == tiles and _visible_keys() == visible and stream.call("active_chunk_keys") == active \
		and str(world.call("session_slot")) == slot and current_profile == profile


func _counts() -> Dictionary:
	return {"dispatch": int(world.get("_dispatch_passes")), "plants": int(stream.get("_ecology_ticks")),
		"animals": int(stream.get("_fauna_ticks")), "animal_slices": int(stream.get("_fauna_slices_total"))}


func _lane(label: String, pause: bool, direction: float) -> Dictionary:
	collector.detach = true
	if not await _set_paused(pause):
		return {}
	await _frames(14)
	if not _same_state():
		return {}
	var base: Dictionary = world.call("get_streamer_stats")
	var baseline := _counts()
	var clock_start := float(world.call("simulation_time"))
	var wall: Array[float] = []
	var sim: Array[float] = []
	var fog: Array[float] = []
	var sampler: Array[float] = []
	var stage_dominant: Dictionary = {}
	var stage_summed: Dictionary = {}
	for scope: String in SUBSCOPES:
		stage_dominant[scope] = 0
		stage_summed[scope] = 0.0
	var slow := 0
	var slow_most_unscoped := 0
	var stable := true
	var elapsed_path := 0.0
	collector.reset()
	collector.detach = false
	var last := Time.get_ticks_usec()
	_mouse(MOUSE_BUTTON_MIDDLE, true, root.get_visible_rect().get_center())
	for tick in N:
		var move := direction * STEP if tick < HALF else -direction * STEP
		_drag(move)
		elapsed_path += move
		await process_frame
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		last = now
		var sim_ms := float(collector.times.get("simulation", 0)) / 1000.0
		var fog_ms := float(collector.times.get("fog", 0)) / 1000.0
		stable = stable and collector.times.has("simulation") and collector.times.has("fog")
		for scope: String in SUBSCOPES:
			if collector.times.has(scope):
				var duration := float(collector.times[scope]) / 1000.0
				stage_summed[scope] += duration
				if ms >= 50.0 and duration >= ms * 0.5:
					stage_dominant[scope] += 1
		collector.times.clear()
		var current: Dictionary = world.call("get_streamer_stats")
		var expected := start + Vector2(elapsed_path, 0)
		var at: Vector2 = world.call("camera_position")
		stable = stable and _steady(base, current) and int(current.tile_ops_last_frame) == 0 \
			and _actor_tiles() == tiles and at.distance_to(expected) < 1.0
		wall.append(ms)
		sim.append(sim_ms)
		fog.append(fog_ms)
		if ms >= 50.0:
			slow += 1
			slow_most_unscoped += int(sim_ms + fog_ms < ms * 0.5)
		sampler.append(float(Time.get_ticks_usec() - now) / 1000.0)
	_mouse(MOUSE_BUTTON_MIDDLE, false, root.get_visible_rect().get_center())
	collector.detach = true
	var end := _counts()
	var clock_end := float(world.call("simulation_time"))
	if not stable or not _same_state() or not is_equal_approx(float(world.call("camera_zoom")), zoom) \
			or not is_equal_approx(float(world.call("player_simulation_speed")), 1.0) \
			or bool(world.call("is_simulation_paused")) != pause \
			or (not is_equal_approx(clock_end, clock_start) if pause else clock_end <= clock_start):
		print("UF_FAUNA_SLICE_DETAIL invalid=state")
		return {}
	if int(end.dispatch) - int(baseline.dispatch) != int(collector.units.get("work", 0)) \
			or int(end.plants) - int(baseline.plants) != int(collector.events.get("plants", 0)) \
			or int(end.animals) - int(baseline.animals) != int(collector.events.get("animals", 0)) \
			or int(end.animal_slices) - int(baseline.animal_slices) != int(collector.units.get("advance_slices", 0)) \
			or int(collector.slices.get("animals", 0)) != int(collector.units.get("advance_slices", 0)) \
			or int(collector.units.get("animals", 0)) != int(collector.events.get("inbound_check", 0)) \
			or int(collector.events.get("init_baseline", 0)) != int(collector.events.get("init_herd", 0)) \
			or int(collector.units.get("init_herd", 0)) != int(collector.events.get("init_herd", 0)) \
			or int(collector.units.get("history_check", 0)) != int(collector.events.get("history_prepare", 0)) \
			or int(collector.events.get("food_scan", 0)) != int(collector.events.get("food_provider", 0)) \
			or int(collector.units.get("food_scan", 0)) != int(collector.units.get("food_provider", 0)):
		print("UF_FAUNA_SLICE_DETAIL invalid=counter")
		return {}
	var scopes: Array[Dictionary] = []
	for scope: String in SUBSCOPES:
		var durations: Array[float] = []
		for value: int in (collector.event_us.get(scope, []) as Array):
			durations.append(float(value) / 1000.0)
		var calls := int(collector.events.get(scope, 0))
		if durations.size() != calls or (pause and calls != 0) or (not pause and PRIMARY.has(scope) and calls <= 0):
			print("UF_FAUNA_SLICE_DETAIL invalid=events")
			return {}
		scopes.append({"lane": label, "scope": scope, "events": calls,
			"units": int(collector.units.get(scope, 0)), "slices": int(collector.slices.get(scope, 0)),
			"history": int(collector.history.get(scope, 0)),
			"event_p95_qms": _p95(durations, 0.25), "sum_5ms": clampi(int(float(stage_summed[scope]) / 5.0), 0, 2000),
			"slow_half": int(stage_dominant[scope])})
	return {"lane": {"lane": label, "samples": wall.size(), "wall_p95_5ms": _p95(wall, 5.0),
		"wall_p99_5ms": _p99(wall, 5.0), "sim_p95_qms": _p95(sim, 0.25),
		"fog_p95_qms": _p95(fog, 0.25), "sample_p95_qms": _p95(sampler, 0.25),
		"slow": slow, "slow_most_unscoped": slow_most_unscoped}, "scopes": scopes}


func _run() -> void:
	collector.detach = true
	if not _isolated() or change_scene_to_file(MENU) != OK:
		_refuse("profile_or_menu")
		return
	await _frames(30)
	if not await _menu("ColoniesButton"):
		_refuse("menu")
		return
	await _frames(8)
	if not await _menu("CreateColony"):
		_refuse("new_colony")
		return
	for _i in range(300):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if world == null or not world.has_method("session_slot") or bool(world.call("load_failed")):
		_refuse("world")
		return
	stream = world.get("_streamer")
	hud = world.get_node("HUD")
	hud.call("dismiss_guide")
	var ids: Array = world.call("colonist_ids")
	if ids.size() != 2:
		_refuse("actors")
		return
	for id: String in ids:
		var actor: Node2D = world.call("_colonist_by_id", id)
		for job in Settings.KNOWN_JOBS:
			world.call("set_work_priority", id, job, 0)
		world.call("_release_auto", actor)
		actor.call("stop")
		actors.append(actor)
	for _i in range(600):
		var stats: Dictionary = world.call("get_streamer_stats")
		if int(stats.active_chunks) == 49 and _steady(stats, stats):
			break
		await process_frame
	await _frames(24)
	start = world.call("camera_position")
	zoom = float(world.call("camera_zoom"))
	tiles = _actor_tiles()
	visible = _visible_keys()
	active = stream.call("active_chunk_keys")
	profile = world.get("work_settings").call("serialize")
	slot = str(world.call("session_slot"))
	if slot.is_empty() or active.size() != 49 or visible.is_empty():
		_refuse("initial_state")
		return
	var local_x := fposmod(start.x, float(CHUNK_PX))
	var direction := 1.0 if local_x < float(CHUNK_PX) / 2.0 else -1.0
	world.set("_private_frame_probe", collector)
	stream.set("_private_fauna_probe", collector)
	var a := await _lane("a_running", false, direction)
	var b := await _lane("b_paused", true, direction)
	var c := await _lane("c_paused", true, direction)
	var d := await _lane("d_running", false, direction)
	world.set("_private_frame_probe", null)
	stream.set("_private_fauna_probe", null)
	if a.is_empty() or b.is_empty() or c.is_empty() or d.is_empty():
		_refuse("lane_parity")
		return
	var assisted_queries := 0
	for record: Dictionary in [a, d]:
		for scope: Dictionary in record.scopes:
			if scope.scope == "food_scan":
				assisted_queries += int(scope.units)
	if assisted_queries <= 0:
		_refuse("no_real_food_scan")
		return
	for record: Dictionary in [a, b, c, d]:
		print("UF_FAUNA_SLICE_LANE ", JSON.stringify(record.lane, "", true))
		for scope: Dictionary in record.scopes:
			print("UF_FAUNA_SLICE_SCOPE ", JSON.stringify(scope, "", true))
	print("UF_FAUNA_SLICE matched=1 lanes=4 frames=96 visible=1 camera=1 streaming=0 roster=1 count_match=1 fauna_match=1 food_queries_match=1")
	quit(0)
