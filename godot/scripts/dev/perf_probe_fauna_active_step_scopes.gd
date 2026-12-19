extends SceneTree

## Diagnostic-only real fauna scopes; reuse the matched deterministic timeline.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Fauna = preload("res://scripts/world/fauna_ecology.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const TICKS := 120
const STEP_SECONDS := 0.25
const MIN_SLICES := 40
const WITNESS := "user://uf_fauna_scope.json"
const SCOPES := ["chunk1", "chunk2", "history_gate", "history_prepare", "advance", "seek", "local", "bite", "pair", "move", "wander", "maint", "landing"]
var world: Node
var streamer: Object
var stage := 0
var collector := ScopeCollector.new()


class ScopeCollector extends RefCounted:
	var time_by_scope: Dictionary = {}
	var events: Dictionary = {}
	var units: Dictionary = {}

	func capture(label: String, us: int, n: int) -> void:
		time_by_scope[label] = int(time_by_scope.get(label, 0)) + us
		events[label] = int(events.get(label, 0)) + 1
		units[label] = int(units.get(label, 0)) + n

	func clear() -> void:
		time_by_scope.clear()
		events.clear()
		units.clear()


func _initialize() -> void:
	run.call_deferred()


func reject() -> void:
	print("UF_FAUNA_SCOPE_REJECT stage=%d" % stage)
	quit(1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-fauna-scope"]) or not isolated():
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		reject()
		return
	await frames(24)
	if not await click_menu("ColoniesButton"):
		reject()
		return
	await frames(8)
	if not await click_menu("CreateColony"):
		reject()
		return
	var deadline := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < deadline:
		if current_scene != null and current_scene.has_method("colony_object") and current_scene.call("colony_object") != null:
			world = current_scene
			break
		await process_frame
	if world == null or bool(world.call("load_failed")):
		reject()
		return
	# Freeze before the first timer fires; elapsed wall time in menus is not a
	# parameter to the actual ecology update schedule below.
	world.call("set_simulation_paused", true)
	streamer = world.get("_streamer") as Object
	stage = 1
	await frames(24)
	var hud := world.get_node("HUD")
	var start := hud.find_child("GuideStartButton", true, false) as Button
	if start == null or not start.is_visible_in_tree():
		reject()
		return
	await click(start.get_global_rect().get_center())
	if not await warm():
		reject()
		return
	stage = 2
	var initial: Dictionary = world.call("get_streamer_stats")
	var fauna_before: Dictionary = streamer.call("fauna_stats")
	var plants_before: Dictionary = streamer.call("ecology_stats")
	var keys: Array = streamer.call("active_chunk_keys")
	if initial.get("seed", -1) != Coords.SEED or keys.size() < 41 \
		or int(fauna_before.get("ticks", -1)) != 0 or int(plants_before.get("ticks", -1)) != 0:
		reject()
		return
	var checkpoints: Array[String] = []
	checkpoints.append(sign_world(keys))
	var all_us: Array[int] = []
	var busy_us: Array[int] = []
	var total_slices := 0
	var active_ticks := 0
	var bite_count := 0
	var transfer_requests := 0
	var timeline: Array[Array] = []
	stage = 3
	Fauna._private_fauna_scope_probe = collector
	streamer.set("_private_fauna_scope_probe", collector)
	var timing: Dictionary = {}
	var totals: Dictionary = {}
	var calls: Dictionary = {}
	var units: Dictionary = {}
	var dominates: Dictionary = {}
	for scope: String in SCOPES:
		var times: Array[int] = []
		timing[scope] = times
		totals[scope] = 0
		calls[scope] = 0
		units[scope] = 0
		dominates[scope] = 0
	for i in TICKS:
		collector.clear()
		var sim_time: float = float(i + 1) * STEP_SECONDS
		streamer.call("update_ecology", sim_time)
		var begun := Time.get_ticks_usec()
		var fa: Dictionary = streamer.call("update_fauna", sim_time)
		var elapsed := Time.get_ticks_usec() - begun
		var slices: int = int(fa.get("slices", 0))
		all_us.append(elapsed)
		if slices > 0:
			active_ticks += 1
			busy_us.append(elapsed)
			for scope: String in SCOPES:
				var measured: int = int(collector.time_by_scope.get(scope, 0))
				(timing[scope] as Array).append(measured)
				totals[scope] += measured
				calls[scope] += int(collector.events.get(scope, 0))
				units[scope] += int(collector.units.get(scope, 0))
				if elapsed >= 100000 and measured * 2 >= elapsed:
					dominates[scope] += 1
		total_slices += slices
		bite_count += int(fa.get("fed", 0))
		transfer_requests += int(fa.get("transfers", 0))
		timeline.append([int(fa.get("chunks", 0)), slices, int(fa.get("fed", 0)), int(fa.get("moved", 0)),
			int(fa.get("born", 0)), int(fa.get("died", 0)), int(fa.get("paired", 0)),
			int(fa.get("aborted", 0)), int(fa.get("transfers", 0)), int(fa.get("backlog", 0))])
		if (i + 1) % 40 == 0:
			checkpoints.append(sign_world(keys))
		await process_frame
	stage = 4
	Fauna._private_fauna_scope_probe = null
	streamer.set("_private_fauna_scope_probe", null)
	var end: Dictionary = world.call("get_streamer_stats")
	var fauna_after: Dictionary = streamer.call("fauna_stats")
	var plants_after: Dictionary = streamer.call("ecology_stats")
	if total_slices < MIN_SLICES or total_slices != int(fauna_after.get("slices_total", -1)) \
		or bite_count < 1 or active_ticks < 16 or keys != streamer.call("active_chunk_keys") \
		or int(end.get("generated", -1)) != int(initial.get("generated", -2)) \
		or int(end.get("loaded", -1)) != int(initial.get("loaded", -2)) \
		or int(end.get("unloaded", -1)) != int(initial.get("unloaded", -2)) \
		or int(fauna_after.get("ticks", -1)) != TICKS or int(plants_after.get("ticks", -1)) != TICKS \
		or not bool(world.call("is_simulation_paused")):
		reject()
		return
	for signature: String in checkpoints:
		if signature.length() != 64:
			reject()
			return
	var witness := FileAccess.open(WITNESS, FileAccess.WRITE)
	if witness == null:
		reject()
		return
	# Private result stays inside the execution job. Only bounded counts and
	# performance summaries are printed; the signatures are never published.
	witness.store_string(JSON.stringify({
		"ticks": TICKS, "slice_count": total_slices, "active_ticks": active_ticks,
		"bites": bite_count, "transfers": transfer_requests, "checkpoints": checkpoints,
		"timeline": JSON.stringify(timeline, "", true, true).sha256_text(),
		"all95_us": percentile(all_us, 0.95), "busy95_us": percentile(busy_us, 0.95),
		"busy50_us": percentile(busy_us, 0.50), "busy99_us": percentile(busy_us, 0.99),
	}))
	witness.close()
	print("UF_FAUNA_SCOPE_DONE ticks=%d slices=%d active_ticks=%d bites=%d transfers=%d" % [
		TICKS, total_slices, active_ticks, bite_count, transfer_requests])
	for scope: String in SCOPES:
		var values: Array[int] = timing[scope]
		print("UF_FAUNA_SCOPE_PHASE %s calls=%d units=%d total=%d p95=%d peak=%d heavy_half=%d" % [
			scope, int(calls[scope]), int(units[scope]), int(totals[scope]), percentile(values, 0.95),
			percentile(values, 1.0), int(dominates[scope])])
	quit(0)


func sign_world(keys: Array) -> String:
	var rows: Array = []
	var active: Dictionary = streamer.get("_active")
	for key: String in keys:
		var chunk: Object = active.get(key, null)
		if chunk == null:
			return ""
		# This is the real save record shape, including fauna identities, age,
		# pairing and clocks, plant/ground data and historical event records.
		rows.append([key, chunk.call("serialize_for_save")])
	rows.append(streamer.get("_fauna_inbound_waiters"))
	return JSON.stringify(rows, "", true, true).sha256_text()


func warm() -> bool:
	var deadline := Time.get_ticks_msec() + 26000
	var steady := 0
	var prev := -1
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var sg: Dictionary = world.call("get_streamer_stats")
		var count: int = int(sg.get("loaded", -1))
		var warm_now: bool = int(sg.get("pending_chunks", -1)) == 0 and int(sg.get("op_queue_size", -1)) == 0 \
			and int(sg.get("active_chunks", 0)) >= 41
		steady = steady + 1 if warm_now and count == prev else 0
		if steady >= 36:
			return true
		prev = count
	return false


func percentile(values: Array[int], rank: float) -> int:
	if values.is_empty():
		return 0
	values.sort()
	return values[clampi(ceili(rank * values.size()) - 1, 0, values.size() - 1)]


func isolated() -> bool:
	if DirAccess.dir_exists_absolute("user://saves") or DisplayServer.get_name() == "headless" or DisplayServer.window_get_size() != Vector2i(900, 600):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-fauna-scope.").is_empty()
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows":
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var token := home.get_file().trim_prefix("uf-ci-fauna-scope-")
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home == OS.get_environment("UF_CI_FAUNA_SCOPE_PROFILE").replace("\\", "/").trim_suffix("/") \
		and home.is_absolute_path() and home == home.simplify_path() and home.get_file().begins_with("uf-ci-fauna-scope-") \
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


