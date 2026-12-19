extends SceneTree

## Real native game loop (1x) and draw boundaries with no map input or save.
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-fauna-frame-attribution"
var world: Node
var streamer: Object

func _initialize() -> void:
	_run.call_deferred()


func _refuse(stage: int) -> void:
	print("UF_FAUNA_ATTR_REJECT stage=%d" % stage)
	quit(1)


func _isolated() -> bool:
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves"):
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-fauna-frame-attribution-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func _stats() -> Dictionary:
	return world.call("get_streamer_stats")


func _keys() -> Array:
	return streamer.call("active_chunk_keys")


func _is_settled(s: Dictionary) -> bool:
	return int(s.pending_chunks) == 0 and int(s.op_queue_size) == 0


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _mouse_button(which: MouseButton, down: bool, target: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = which
	event.button_mask = (MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else MOUSE_BUTTON_MASK_LEFT) if down else 0
	event.pressed = down
	event.position = target
	event.global_position = target
	root.push_input(event, true)


func _click_menu(name: String) -> bool:
	var control := current_scene.find_child(name, true, false) as BaseButton
	if control == null or not control.is_visible_in_tree() or control.disabled:
		return false
	for down in [true, false]:
		_mouse_button(MOUSE_BUTTON_LEFT, down, control.get_global_rect().get_center())
		await process_frame
	return true



func _freeze_at_start() -> void:
	if current_scene != null and current_scene.has_method("session_slot"):
		current_scene.call("set_simulation_paused", true)


func _percentile(values: Array[int], rank: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return values[clampi(ceili(values.size() * rank) - 1, 0, values.size() - 1)]



func _run() -> void:
	if not _isolated() or change_scene_to_file(MENU) != OK:
		_refuse(0)
		return
	await _frames(30)
	if not await _click_menu("ColoniesButton"):
		_refuse(0)
		return
	await _frames(8)
	scene_changed.connect(_freeze_at_start)
	if not await _click_menu("CreateColony"):
		_refuse(0)
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if world == null or not world.has_method("session_slot") or bool(world.call("load_failed")):
		_refuse(1)
		return
	world.get_node("HUD").call("dismiss_guide")
	world.call("set_simulation_paused", true)
	streamer = world.get("_streamer")
	for _i in 680:
		if int(_stats().active_chunks) >= 49 and _is_settled(_stats()):
			break
		await process_frame
	await _frames(26)
	var stream_before := _stats()
	var initial_keys := _keys()
	initial_keys.sort()
	if not _is_settled(stream_before) or int(stream_before.active_chunks) < 49 \
			or not is_zero_approx(float(world.call("simulation_time"))):
		_refuse(2)
		return
	var frames_us: Array[int] = []
	var ticks_us: Array[int] = []
	var slice_ticks_us: Array[int] = []
	var slow50 := 0
	var slow100 := 0
	var attached50 := 0
	var attached100 := 0
	var dominated50 := 0
	var dominated100 := 0
	var lost := 0
	var slices := 0
	var last_seq := 0
	var start_zoom: float = world.call("camera_zoom")
	var start_center: Vector2 = world.call("camera_position")
	await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	var last_draw := start
	streamer.set("_attr_enabled", true)
	world.call("set_simulation_paused", false)
	while float(world.call("simulation_time")) < 43.0 and last_draw - start < 145000000:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var gap := now - last_draw
		var seq := int(streamer.get("_attr_tick_seq"))
		var spent := 0
		if seq > last_seq:
			var born := int(streamer.get("_attr_tick_begin"))
			var ended := int(streamer.get("_attr_tick_end"))
			if seq != last_seq + 1 or born < last_draw or ended > now:
				lost += 1
			else:
				spent = ended - born
				ticks_us.append(spent)
				var ns := int(streamer.get("_attr_tick_slices"))
				if ns > 0:
					slices += ns
					slice_ticks_us.append(spent)
			last_seq = seq
		frames_us.append(gap)
		if gap >= 50000:
			slow50 += 1
			attached50 += int(spent > 0)
			dominated50 += int(spent * 2 >= gap)
		if gap >= 100000:
			slow100 += 1
			attached100 += int(spent > 0)
			dominated100 += int(spent * 2 >= gap)
		last_draw = now
	var end_time: float = world.call("simulation_time")
	var end_speed: float = world.call("player_simulation_speed")
	world.call("set_simulation_paused", true)
	streamer.set("_attr_enabled", false)
	var stream_after := _stats()
	var final_keys := _keys()
	final_keys.sort()
	var sim_ms := roundi(end_time * 1000.0)
	var gen := int(stream_after.generated) - int(stream_before.generated)
	var loads := int(stream_after.loaded) - int(stream_before.loaded)
	var evicts := int(stream_after.unloaded) - int(stream_before.unloaded)
	var end_center: Vector2 = world.call("camera_position")
	var end_zoom: float = world.call("camera_zoom")
	var valid: bool = sim_ms >= 43000 and is_equal_approx(end_speed, 1.0) and gen == 0 and loads == 0 and evicts == 0 \
		and final_keys == initial_keys and end_center == start_center \
		and is_equal_approx(end_zoom, start_zoom) \
		and not slice_ticks_us.is_empty() and int(streamer.get("_attr_calls")) >= 127 and lost == 0
	print("UF_FAUNA_ATTR_FRAME valid=%d sim_ms=%d n=%d p95=%d p99=%d max=%d slow50=%d attached50=%d dominated50=%d slow100=%d attached100=%d dominated100=%d gen=%d load=%d evict=%d lost=%d" % [
		int(valid), sim_ms, frames_us.size(), _percentile(frames_us, 0.95), _percentile(frames_us, 0.99),
		_percentile(frames_us, 1.0), slow50, attached50, dominated50, slow100, attached100, dominated100, gen, loads, evicts, lost])
	print("UF_FAUNA_ATTR_TICK n=%d p95=%d peak=%d slice_n=%d slices=%d slice_p95=%d slice_peak=%d callbacks=%d" % [
		ticks_us.size(), _percentile(ticks_us, 0.95), _percentile(ticks_us, 1.0), slice_ticks_us.size(), slices,
		_percentile(slice_ticks_us, 0.95), _percentile(slice_ticks_us, 1.0), int(streamer.get("_attr_calls"))])
	var sample: Array = streamer.get("_attr_samples")
	var prepared: Array = streamer.get("_attr_prepare_us")
	var provider: Array = streamer.get("_attr_provider_us")
	for bucket in range(sample.size()):
		print("UF_FAUNA_ATTR_SAMPLE bucket=%d n=%d prep_us=%d provider_us=%d" % [
			bucket, int(sample[bucket]), int(prepared[bucket]), int(provider[bucket])])
	quit(0 if valid else 1)
