extends "res://scripts/dev/test_fresh_first_meal.gd"

## Headless Linux integration fixture, one fresh profile per mode:
## XDG_DATA_HOME=$(mktemp -d /tmp/uf-seed-sow.XXXXXXXX) godot --headless --path godot \
##   --script res://scripts/dev/test_seed_sow_continuation.gd -- storage
## Modes: storage, ground, pause, manual, unmark, save-reload, sleep, reject-sow, blocked-route.
## For a cold reload, run prepare-cold then verify-cold as separate Godot
## processes in the same fresh profile. Each exact SHA gets its own profile.
## Only initial stock (and energy in sleep mode) is a fixture, not routes, work tickets, cargo at handoff,
## or crop results. Auto hauling remains eligible on the observed worker.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Chunk = preload("res://scripts/world/chunk_data.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Rest = preload("res://scripts/world/rest_config.gd")
const COLD_WITNESS := "user://seed-sow-cold-witness.json"
const NO_TILE := Vector2i(32767, 32767)
var mode := ""


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var reading: bool = args == PackedStringArray(["verify-cold"])
	if args.size() != 1 or args[0] not in [
			"storage", "ground", "pause", "manual", "unmark", "save-reload", "sleep", "prepare-cold", "verify-cold", "reject-sow", "blocked-route"] \
			or OS.get_name() != "Linux" or DisplayServer.get_name() not in ["headless", "X11"] \
			or Guard.exact_home("uf-seed-sow.") == "" or reading != FileAccess.file_exists(COLD_WITNESS) \
			or (not reading and DirAccess.dir_exists_absolute("user://saves")):
		printerr("[SEED_SOW_REFUSED] use an isolated Linux profile and select one test mode")
		quit(2)
		return
	mode = args[0]
	var witness := {}
	if reading:
		witness = _read_cold_witness()
		if not _check(not witness.is_empty(), "separately launched reader and unchanged one-slot save"):
			_finish()
			return
	root.size = Vector2i(1280, 720)
	if not _check(change_scene_to_file(MENU) == OK, "official menu"):
		_finish()
		return
	for _frame in 18:
		await process_frame
	var button: String = "Load_" + str(witness.slot) if reading else "CreateColony"
	if not await _click_new_colony_button("ColoniesButton") or not await _click_new_colony_button(button):
		_finish()
		return
	if not _check(await _wait(_fresh_world_ready, 45), "colony initialized"):
		_finish()
		return
	var world := current_scene
	if reading:
		await _verify_cold(world, witness)
	elif _check(not bool(world.call("load_failed")) and world.call("building_ids").is_empty(),
			"unmodified fresh slot"):
		await _exercise(world)
	_finish()


func _fresh_world_ready() -> bool:
	return current_scene != null and current_scene.name == "ColonyWorld" \
		and current_scene.call("colony_object") != null and current_scene.call("colonist_ids").size() == 2


func _exercise(world: Node) -> void:
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	var worker := world.get_node("Colonists").get_child(0)
	var worker_id: String = str(worker.get("stable_id"))
	var scheduler: Object = world.get("scheduler")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	world.call("set_player_simulation_speed", 3.0)
	world.call("debug_split_profiles")
	for id: String in world.call("colonist_ids"):
		world.call("set_work_priority", id, "foraging", 1 if id == worker_id else 0)
		world.call("set_work_priority", id, "hauling", 1 if id == worker_id else 0)
		for job: String in ["chopping", "mining", "construction", "production"]:
			world.call("set_work_priority", id, job, 0)
	world.call("select_colonist", 0)
	for point: Vector2i in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		if not _check(bool(world.call("command_selected_move", Memory.tile_center_world(point)))
				and await _wait(func(): return worker.call("world_tile") == point, 35),
				"player scouts a walkable grove", str(point)):
			return
	var here: Vector2i = worker.call("world_tile")
	# Wait for the same terrain window the real drop and placement paths use.
	if not _check(await _wait(func(): return world.call("chunk_data", Coords.world_to_chunk(here)) != null, 20),
			"scouted source chunk is active", str(here)):
		return
	world.call("set_simulation_paused", true)
	world.get("fog").call("refresh_visible")
	var source := here
	var bin := ""
	if mode == "ground":
		# Seed fixture still uses ordinary ground accounting via real Drop.
		var add: Dictionary = colony.call("add_cargo", worker_id, BERRY, 1)
		if not _check(bool(add.get("ok", false)), "place one starting berry"):
			return
		var streamer: Object = world.get("_streamer")
		var drop_tiles: Array[Vector2i] = [here]
		for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			drop_tiles.append(here + offset)
		var drop := {}
		for tile: Vector2i in drop_tiles:
			if not bool(world.call("is_tile_walkable", tile)) or not world.call("building_at", tile).is_empty():
				continue
			var capture: Dictionary = streamer.call("capture_ground_items_at", tile, BERRY)
			if bool(capture.get("ok", false)):
				drop = world.call("drop_cargo_for", worker_id, tile, true, 1)
				if bool(drop.get("ok", false)):
					break
			else:
				drop = capture
		if not _check(bool(drop.get("ok", false)), "start with an actual ground stack",
				"actor=%s origin=%s result=%s" % [worker_id, here, drop]):
			return
		source = drop.get("tile", source)
	else:
		var origin := _pick_origin(colony, BIN, source)
		var placed: Dictionary = world.call("place_building", BIN, origin)
		bin = str(placed.get("id", ""))
		if not _check(not bin.is_empty() and bool(colony.call("is_complete", bin)), "controlled completed food bin"):
			return
		var add: Dictionary = colony.call("add_storage", bin, BERRY, 1)
		if not _check(bool(add.get("ok", false)), "start with one real pantry berry"):
			return
		source = colony.call("building_interact_tile", bin)
	world.get("fog").call("refresh_visible")
	var plot := _pick_plot(world, here, source)
	var marked: int = int(world.call("mark_farm_rect", plot, plot, false)) if plot != NO_TILE else 0
	if not _check(marked == 1, "one legal visible plot, separate from source",
			"actor=%s source=%s plot=%s returned=%d" % [here, source, plot, marked]):
		return
	if not _check(_source_count(world, colony, bin, source) == 1 and _cargo(colony, worker_id) == 0
			and _sow_count(world, plot) == 0, "isolated input and no completed planting"):
		return
	var key: String = world.call("_sow_key", plot)
	var pickup_key: String = world.call("_ground_pickup_key", source)
	world.call("set_simulation_paused", false)
	var saw_fetch := false
	var deadline := Time.get_ticks_msec() + 80000
	while Time.get_ticks_msec() < deadline:
		var phase := str(worker.get("work_kind"))
		if not saw_fetch and phase == "sow_fetch" and scheduler.call("owner_of", key) == worker_id:
			saw_fetch = true
			if mode == "blocked-route":
				if not _check(_cargo(colony, worker_id) == 0, "owned first leg has not taken the seed"):
					return
				if not _block_plot_approach(world, plot, worker.call("world_tile")):
					return
		if _cargo(colony, worker_id) == 1:
			break
		await process_frame
	if not _check(saw_fetch and _cargo(colony, worker_id) == 1
			and _source_count(world, colony, bin, source) == 0, "automatic first leg physically transfers one berry"):
		return
	var assignment: Dictionary = world.get("_auto_assignments").get(worker_id, {})
	if mode == "blocked-route":
		world.call("set_simulation_paused", true)
		var failed_route: Dictionary = world.call("_plan_adjacent", worker.call("world_tile"), plot, 8, 4096, {}, {}, true)
		_check(bool(failed_route.get("confirmed_refused", false)) and scheduler.call("owner_of", key) == ""
				and not str(assignment.get("key", "")).begins_with("sow:") and _sow_count(world, plot) == 0
				and int(colony.call("cargo_total", BERRY)) == 1
				and bool(world.call("work_note_contains", worker_id, "Seed order unavailable")),
				"confirmed second-leg path refusal preserves picked seed and releases the first claim",
				str(failed_route))
		return
	if not _check(str(worker.get("work_kind")) == "sow" and str(worker.get("work_source")) == "auto"
			and worker.get("work_tile") == plot and str(worker.get("work_building_id")).is_empty()
			and scheduler.call("owner_of", key) == worker_id and str(assignment.get("key", "")) == key
			and assignment.get("tile") == plot and not assignment.has("ground_pickup")
			and (mode != "ground" or scheduler.call("owner_of", pickup_key) == ""),
			"same plot owner at first cargo frame; pickup claim is no longer needed",
			"mode=%s owner=%s active=%s" % [mode, scheduler.call("owner_of", key), assignment]):
		return
	if mode == "reject-sow":
		await _reject_sow_commit(world, colony, worker, worker_id, scheduler, key, bin, source, plot)
		return
	if mode == "prepare-cold":
		_write_cold_witness(world, worker_id, bin, plot)
		return
	if mode == "sleep":
		await _interrupt_for_sleep(world, colony, worker, worker_id, scheduler, key, bin, source, plot)
		return
	if mode in ["pause", "manual", "unmark"]:
		if mode == "pause":
			world.call("set_sowing_paused", true)
		elif mode == "manual":
			world.call("select_colonist", 0)
			if not _check(bool(world.call("command_selected_move", Memory.tile_center_world(plot))),
					"legal manual move preempts automatic sowing"):
				return
		else:
			if not _check(world.call("mark_farm_rect", plot, plot, true) == 1, "player cancels plot"):
				return
		_check(scheduler.call("owner_of", key) == "" and _cargo(colony, worker_id) == 1
				and _source_count(world, colony, bin, source) == 0 and _sow_count(world, plot) == 0,
				"interruption releases plot without restoring/consuming/duplicating seed")
		if mode != "pause":
			return
		world.call("set_sowing_paused", false)
	elif mode == "save-reload":
		# Same-process real disk adoption; external cold Continue is a separate check.
		world.call("set_simulation_paused", true)
		var slot: String = world.call("session_slot")
		if not _check(bool(world.call("save_slot", slot)), "save while physically carrying seed"):
			return
		var adopted: Dictionary = world.call("load_slot", slot)
		if not _check(bool(adopted.get("ok", false)), "reload captured slot from disk"):
			return
		colony = world.call("colony_object")
		scheduler = world.get("scheduler")
		if not _check(_cargo(colony, worker_id) == 1 and _source_count(world, colony, bin, source) == 0
				and _sow_count(world, plot) == 0, "disk recovery preserves exactly one in-flight berry"):
			return
		world.call("set_simulation_paused", false)
	if not _check(await _wait(func(): return _sow_count(world, plot) == 1, 90),
			"ordinary worker reaches field and commits one real sow event"):
		return
	var plant: Dictionary = world.call("plant_info", plot)
	_check(bool(plant.get("roots", false)) and _cargo(colony, worker_id) == 0
			and _source_count(world, colony, bin, source) == 0 and scheduler.call("owner_of", key) == "",
			"one rooted plant, zero extra berries and released claim")


func _reject_sow_commit(world: Node, colony: Object, worker: Node, resident: String,
		scheduler: Object, key: String, bin: String, source: Vector2i, plot: Vector2i) -> void:
	# Test-only, unsaved projection of the live chunk's existing history.
	# The real streamer can still answer can_sow_berry from the live plot.
	# Its actual commit must refuse adding an event to a read-only view.
	var coord := Coords.world_to_chunk(plot)
	var live: Object = world.call("chunk_data", coord)
	var streamer: Object = world.get("_streamer")
	if not _check(live != null and bool(streamer.call("can_sow_berry", plot))
			and not bool(world.call("work_note_contains", resident, "history origin is read-only")),
			"active plot starts eligible with no prior history-write failure"):
		return
	var read_source := Chunk.new(coord)
	read_source.plant_history_events = live.get("plant_history_events").duplicate(true)
	read_source.plant_history_next_sequence = int(live.get("plant_history_next_sequence"))
	read_source.plant_history_checkpoint_time = float(live.get("plant_history_checkpoint_time"))
	live.call("set_plant_history_event_source", read_source)
	if not _check(bool(streamer.call("can_sow_berry", plot)) and _sow_count(world, plot) == 0,
			"shared history does not make the soil fail the preflight"):
		return
	var failed_before: int = int(world.call("debug_failures_for", key))
	if not _check(await _wait(func(): return bool(world.call("work_note_contains", resident, "history origin is read-only")), 90),
			"resident reaches the live plot and the real history commit rejects the event"):
		return
	world.call("set_simulation_paused", true)
	var plant: Dictionary = world.call("plant_info", plot)
	_check(bool(world.call("_is_adjacent_to", worker.call("world_tile"), plot))
			and int(world.call("debug_failures_for", key)) == failed_before + 1
			and scheduler.call("owner_of", key) == "" and _sow_count(world, plot) == 0
			and not bool(plant.get("roots", false)) and _cargo(colony, resident) == 1
			and int(colony.call("cargo_total", BERRY)) == 1 and _source_count(world, colony, bin, source) == 0,
			"rejected commit restores the sole carried seed and releases the plot without planting")


func _write_cold_witness(world: Node, resident: String, bin: String, plot: Vector2i) -> void:
	world.call("set_simulation_paused", true)
	var slot := str(world.call("session_slot"))
	if not _check(slot == "colony_1" and bool(world.call("save_slot", slot)), "save while seed is in transit"):
		return
	var path: String = WorldSave.new(slot).save_path()
	var digest := FileAccess.get_sha256(path)
	if not _check(digest.length() == 64, "on-disk world snapshot has a digest"):
		return
	var out := FileAccess.open(COLD_WITNESS, FileAccess.WRITE)
	if not _check(out != null, "write independent-process descriptor"):
		return
	out.store_string(JSON.stringify({
		"slot": slot, "pid": OS.get_process_id(), "digest": digest, "worker": resident,
		"bin": bin, "plot": [plot.x, plot.y]
	}))
	out.close()


func _read_cold_witness() -> Dictionary:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(COLD_WITNESS))
	if not raw is Dictionary or str(raw.get("slot", "")) != "colony_1":
		return {}
	var pid: int = int(raw.get("pid", 0))
	if pid <= 0 or pid == OS.get_process_id() or str(raw.get("worker", "")).is_empty() \
			or str(raw.get("bin", "")).is_empty():
		return {}
	var plot: Variant = raw.get("plot")
	if not plot is Array or plot.size() != 2:
		return {}
	var path: String = WorldSave.new("colony_1").save_path()
	var digest := str(raw.get("digest", ""))
	if digest.length() != 64 or FileAccess.get_sha256(path) != digest:
		return {}
	return raw


func _verify_cold(world: Node, witness: Dictionary) -> void:
	world.call("set_simulation_paused", true)
	if not _check(str(world.call("session_slot")) == witness.slot and not bool(world.call("load_failed")),
			"official menu Continue opened the checkpoint"):
		return
	var resident := str(witness.worker)
	var bin := str(witness.bin)
	var plot := Vector2i(int(witness.plot[0]), int(witness.plot[1]))
	var colony: Object = world.call("colony_object")
	var scheduler: Object = world.get("scheduler")
	var settings: Object = world.get("work_settings")
	var key: String = world.call("_sow_key", plot)
	if not _check(resident in world.call("colonist_ids") and bool(colony.call("is_complete", bin))
			and settings.get("farm_marks").has(plot) and _cargo(colony, resident) == 1
			and int(colony.call("cargo_total", BERRY)) == 1 and int(colony.call("storage_total_all", BERRY)) == 0
			and _sow_count(world, plot) == 0, "one carried berry, real field and no duplicate at adoption"):
		return
	if not _check(scheduler.call("owner_of", key) == "" and world.get("_auto_assignments").is_empty(),
			"cold adoption did not deserialize an old runtime ticket"):
		return
	world.call("set_player_simulation_speed", 3.0)
	world.call("set_simulation_paused", false)
	if not _check(await _wait(func(): return _sow_count(world, plot) == 1, 90),
			"fresh automatic dispatch continues from the carried berry"):
		return
	for _frame in 30:
		await process_frame
	var plant: Dictionary = world.call("plant_info", plot)
	_check(bool(plant.get("roots", false)) and _sow_count(world, plot) == 1
			and scheduler.call("owner_of", key) == "" and int(colony.call("cargo_total", BERRY)) == 0
			and int(colony.call("storage_total_all", BERRY)) == 0,
			"one real sow commit after Continue, no phantom stock or leftover claim")


func _interrupt_for_sleep(world: Node, colony: Object, worker: Node, resident: String,
		scheduler: Object, key: String, bin: String, source: Vector2i, plot: Vector2i) -> void:
	# Controlled need input only. The live clock must cross the threshold;
	# the fixture does not call stop, release, rest, or a game tick directly.
	var just_above: float = Rest.REST_START_THRESHOLD + Rest.DRAIN_PER_SIMULATED_SECOND * 0.05
	colony.call("set_energy_value", resident, just_above)
	if not _check(not bool(colony.call("should_rest", resident)) and not bool(worker.get("is_resting")),
			"resident at work just above normal rest threshold"):
		return
	if not _check(await _wait(func(): return bool(worker.get("is_resting")), 10),
			"live needs update triggers ordinary sleep"):
		return
	_check(scheduler.call("owner_of", key) == "" and _cargo(colony, resident) == 1
			and _source_count(world, colony, bin, source) == 0 and _sow_count(world, plot) == 0,
			"sleep releases the plot ticket without consuming the carried seed")


func _pick_plot(world: Node, here: Vector2i, source: Vector2i) -> Vector2i:
	# Same visible-tile iterator as the #1132 acceptance. Requiring an
	# approach from a blocked building's interaction tile rejects good soil.
	var fog: Object = world.get("fog")
	var legal: Array[Vector2i] = []
	var visible_count := 0
	var allowed_count := 0
	for key in fog.state.visible_keys():
		var pos := Memory.tile_from_key(key)
		if (pos - here).length_squared() > 100:
			continue
		visible_count += 1
		if (pos - source).length_squared() < 9 or not bool(world.call("_plantable_farm_tile", pos)):
			continue
		if mode == "blocked-route" and not _can_block_plot_approach(world, here, pos):
			continue
		allowed_count += 1
		legal.append(pos)
	legal.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := (a - here).length_squared()
		var db := (b - here).length_squared()
		return da < db if da != db else (a.y < b.y or (a.y == b.y and a.x < b.x)))
	for pos: Vector2i in legal:
		var from_actor: Dictionary = world.call("_plan_adjacent", here, pos, 8, 1000)
		if bool(from_actor.get("ok", false)):
			return pos
	print("[SEED_SOW_PLOT_DIAG] visible_near=", visible_count, " plantable_apart=", allowed_count,
		" actor=", here, " source=", source)
	return NO_TILE

func _can_block_plot_approach(world: Node, here: Vector2i, plot: Vector2i) -> bool:
	if maxi(absi(here.x - plot.x), absi(here.y - plot.y)) < 3:
		return false
	var colony: Object = world.call("colony_object")
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var tile := plot + Vector2i(dx, dy)
			if bool(world.call("is_tile_walkable", tile)) and not bool(
					colony.call("can_place", BuildingTypes.TYPE_WOOD_WALL, tile).get("ok", false)):
				return false
	return true


func _block_plot_approach(world: Node, plot: Vector2i, from_tile: Vector2i) -> bool:
	world.call("set_simulation_paused", true)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var tile := plot + Vector2i(dx, dy)
			if bool(world.call("is_tile_walkable", tile)):
				var wall: Dictionary = world.call("place_building", BuildingTypes.TYPE_WOOD_WALL, tile)
				if not bool(wall.get("ok", false)):
					return _check(false, "controlled closure of the approach ring", "%s: %s" % [tile, wall])
			if bool(world.call("is_tile_walkable", tile)):
				return _check(false, "approach cell remains blocked in actual navigation", str(tile))
	var refusal: Dictionary = world.call("_plan_adjacent", from_tile, plot, 8, 4096, {}, {}, true)
	var streamer: Object = world.get("_streamer")
	var plot_state: int = int(world.call("tile_state", plot))
	var still_eligible: bool = plot_state == Memory.EXPLORED \
		or (plot_state == Memory.VISIBLE and bool(world.call("_plantable_farm_tile", plot)))
	if not _check(bool(refusal.get("confirmed_refused", false)) and still_eligible
			and bool(streamer.call("can_sow_berry", plot)),
			"soil remains valid but all eight real approach cells refuse entry", str(refusal)):
		return false
	world.call("set_simulation_paused", false)
	return true


func _cargo(colony: Object, id: String) -> int:
	var held: Dictionary = colony.call("cargo_of", id)
	return int(held.get("count", 0)) if held.get("item_type_id") == BERRY else 0


func _source_count(world: Node, colony: Object, bin: String, source: Vector2i) -> int:
	return int(world.call("ground_item_count", source, BERRY)) if bin.is_empty() \
		else int(colony.call("storage_total", bin, BERRY))


func _sow_count(world: Node, tile: Vector2i) -> int:
	var data: Object = world.call("chunk_data", Coords.world_to_chunk(tile))
	if data == null:
		return 0
	var local := Coords.world_to_local_tile(tile)
	var index: int = local.y * Coords.CHUNK_SIZE + local.x
	var total := 0
	for event: Dictionary in data.get("plant_history_events"):
		if int(event.get("kind", 0)) == Ecology.HISTORY_SOW_BERRY and int(event.get("cell", -1)) == index:
			total += 1
	return total


func _finish() -> void:
	print("[SEED_SOW_CONTINUATION_RESULT] mode=%s total=%d failed=%d ok=%s" % [
		mode, checks, failures, "true" if checks > 0 and failures == 0 else "false"])
	quit(0 if checks > 0 and failures == 0 else 1)
