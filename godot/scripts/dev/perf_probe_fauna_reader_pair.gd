extends SceneTree

## Controlled authoritative ecology timeline; one real native game window per variant.
## Never compare different world times or apply both variants to the same journal.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Fauna = preload("res://scripts/world/fauna_ecology.gd")
const FaunaTypes = preload("res://scripts/world/fauna_types.gd")
const PlantTypes = preload("res://scripts/world/plant_types.gd")
const ChunkData = preload("res://scripts/world/chunk_data.gd")
const Plant = preload("res://scripts/world/plant_ecology.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const TICKS := 160
const STEP_SECONDS := 0.25
const MIN_SLICES := 40
const WITNESS := "user://uf_fauna_reader.json"
var world: Node
var streamer: Object
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func reject() -> void:
	print("UF_FAUNA_READER_REJECT stage=%d" % stage)
	quit(1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-fauna-reader"]) or not isolated():
		quit(2)
		return
	if not scan_witness():
		reject()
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
	if not verify_history_gate_boundary():
		reject()
		return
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
	for i in TICKS:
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
	print("UF_FAUNA_READER_DONE ticks=%d slices=%d active_ticks=%d bites=%d transfers=%d" % [
		TICKS, total_slices, active_ticks, bite_count, transfer_requests])
	quit(0)



class ScanWitness extends RefCounted:
	var center: Vector2i
	var radius: int
	var mode: int
	var visits: Array[Vector2i] = []
	var pending := 1
	var time_ok := true
	var fallback_calls := 0
	var dynamic_ctx: Dictionary = {}
	var replacements := 0

	func at_time(tile: Vector2i, time: float) -> Variant:
		visits.append(tile)
		time_ok = time_ok and time == 10.0
		if tile == center + Vector2i(radius, radius):
			# The final read applies an event even after the best candidate is
			# already known. Choosing correctly alone cannot pass this witness.
			pending -= 1
			return {"species": 1, "biomass": 100.0, "corrupted": true}
		var allowed := ((mode == 0 and tile == center)
			or (mode == 1 and tile in [center + Vector2i(0, -1), center + Vector2i(-1, 0)]))
		if allowed:
			return {"species": PlantTypes.NONE + 1, "biomass": 100.0, "corrupted": false}
		return null

	func swap_on_first_read(tile: Vector2i, time: float) -> Variant:
		replacements += 1
		dynamic_ctx["plant_at_at_time"] = at_time
		return at_time(tile, time)


	func fallback(_tile: Vector2i) -> Dictionary:
		fallback_calls += 1
		return {"species": 1, "biomass": 100.0}


func scan_witness() -> bool:
	var species: int = FaunaTypes.HERBIVORE
	var radius: int = FaunaTypes.activity_radius(species)
	var center := Vector2i(-64, -31)
	var expected: Array[Vector2i] = []
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			expected.append(center + Vector2i(dx, dy))
	var matched := 0
	for mode in 3:
		var probe := ScanWitness.new()
		probe.center = center
		probe.radius = radius
		probe.mode = mode
		var result: Dictionary = Fauna._find_food(null, center, species,
			{"plant_at_at_time": probe.at_time, "plant_at": probe.fallback, "_fixed_timed_food_scan": true}, 10.0)
		var best: Dictionary = {"world": center, "distance": 0} if mode == 0 else (
			{"world": center + Vector2i(0, -1), "distance": 1} if mode == 1 else {})
		if probe.visits == expected and probe.pending == 0 and probe.time_ok \
			and probe.fallback_calls == 0 and result == best:
			matched += 1

	# Untagged non-production providers may change their own context. That
	# dynamic contract remains on the original lookup path for all exact reads.
	var detachable := ScanWitness.new()
	detachable.center = center
	detachable.radius = radius
	detachable.mode = 1
	detachable.dynamic_ctx = {"plant_at_at_time": detachable.swap_on_first_read, "plant_at": detachable.fallback}
	var changed: Dictionary = Fauna._find_food(null, center, species, detachable.dynamic_ctx, 10.0)
	if detachable.replacements == 1 and detachable.visits == expected and detachable.pending == 0 \
		and detachable.time_ok and detachable.fallback_calls == 0 \
		and changed == {"world": center + Vector2i(0, -1), "distance": 1}:
		matched += 1

	# A tagged context still cannot use an invalid timed provider. Preserve the
	# original fallback, even though production always passes a live Callable.
	var invalid := ScanWitness.new()
	var untimed: Dictionary = Fauna._find_food(null, center, species,
		{"plant_at_at_time": Callable(), "plant_at": invalid.fallback, "_fixed_timed_food_scan": true}, 10.0)
	if invalid.fallback_calls == expected.size() and untimed == {"world": center, "distance": 0}:
		matched += 1
	print("UF_FAUNA_READER_SCAN matched=%d expected=5 reads=%d" % [matched, expected.size()])
	return matched == 5


class ArchiveWitness extends RefCounted:
	var pending := false
	func event_count(_key: String) -> int:
		return 1
	func has_unapplied_events(_key: String, _checkpoint: float) -> bool:
		return pending
	func has_applied_event_after(_key: String, _time: float, _checkpoint: float) -> bool:
		return false


func verify_history_gate_boundary() -> bool:
	var data: Object = ChunkData.new(Vector2i(-90, -91))
	data.plant_next_slice = 0.0
	data.plant_updated[1] = 12.0
	var checks := 0
	var scoped_gate: Dictionary = {}
	var candidate := streamer.has_method("_prepare_fauna_food_scan")
	var first: Array = [data, 0, 10.0]
	var future_cell: Array = [data, 1, 10.0]
	if candidate:
		first.append(scoped_gate)
		future_cell.append(scoped_gate)
	if bool(streamer.callv("_fauna_live_plant_projection_is_current", first)) \
			and (not candidate or scoped_gate.size() == 1):
		checks += 1
	if not bool(streamer.callv("_fauna_live_plant_projection_is_current", future_cell)):
		checks += 1
	var event: Dictionary = data.call("record_plant_history_event", 8.0, 0,
		Plant.HISTORY_GRAZE, 1.0, false)
	var next_scan: Array = [data, 0, 10.0]
	if candidate:
		next_scan.append({})
	if bool(event.get("ok", false)) and not bool(streamer.callv(
			"_fauna_live_plant_projection_is_current", next_scan)):
		checks += 1
	# A populated archive must take the original gate path on both calls.
	# Toggle our stand-in response only to witness the second archive query.
	var archived_data: Object = ChunkData.new(Vector2i(-90, -92))
	var archive := ArchiveWitness.new()
	archived_data.call("set_plant_history_archive_source", archive, "-90,-92")
	var archived_args: Array = [archived_data, 0, 10.0]
	if candidate:
		archived_args.append({})
	var archived_first: bool = bool(streamer.callv("_fauna_live_plant_projection_is_current", archived_args))
	archive.pending = true
	if archived_first and not bool(streamer.callv("_fauna_live_plant_projection_is_current", archived_args)):
		checks += 1
	print("UF_HISTORY_GATE_BOUNDARY matches=%d expected=4" % checks)
	return checks == 4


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
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-fauna-reader.").is_empty()
	if OS.get_name() != "Windows" or DisplayServer.get_name() != "Windows":
		return false
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var token := home.get_file().trim_prefix("uf-ci-fauna-reader-")
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home == OS.get_environment("UF_CI_FAUNA_READER_PROFILE").replace("\\", "/").trim_suffix("/") \
		and home.is_absolute_path() and home == home.simplify_path() and home.get_file().begins_with("uf-ci-fauna-reader-") \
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


