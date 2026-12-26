extends "res://scripts/dev/test_fresh_first_meal.gd"

## Headless Linux integration fixture, one fresh profile per mode:
## XDG_DATA_HOME=$(mktemp -d /tmp/uf-seed-sow.XXXXXXXX) godot --headless --path godot \
##   --script res://scripts/dev/test_seed_sow_continuation.gd -- storage
## Modes: storage, ground, pause, manual, unmark, save-reload.
## Only initial stock is a fixture, not routes, work tickets, cargo at handoff,
## or crop results. Auto hauling remains eligible on the observed worker.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const NO_TILE := Vector2i(32767, 32767)
var mode := ""


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0] not in ["storage", "ground", "pause", "manual", "unmark", "save-reload"] \
			or OS.get_name() != "Linux" or DisplayServer.get_name() not in ["headless", "X11"] \
			or Guard.exact_home("uf-seed-sow.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		printerr("[SEED_SOW_REFUSED] use a fresh Linux profile and select one test mode")
		quit(2)
		return
	mode = args[0]
	root.size = Vector2i(1280, 720)
	if not _check(change_scene_to_file(MENU) == OK, "official menu"):
		_finish()
		return
	for _frame in 18:
		await process_frame
	if not await _click_new_colony_button("ColoniesButton") or not await _click_new_colony_button("CreateColony"):
		_finish()
		return
	if not _check(await _wait(_fresh_world_ready, 45), "new colony initialized"):
		_finish()
		return
	var world := current_scene
	if _check(not bool(world.call("load_failed")) and world.call("building_ids").is_empty(),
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
		if phase == "sow_fetch" and scheduler.call("owner_of", key) == worker_id:
			saw_fetch = true
		if _cargo(colony, worker_id) == 1:
			break
		await process_frame
	if not _check(saw_fetch and _cargo(colony, worker_id) == 1
			and _source_count(world, colony, bin, source) == 0, "automatic first leg physically transfers one berry"):
		return
	var assignment: Dictionary = world.get("_auto_assignments").get(worker_id, {})
	if not _check(str(worker.get("work_kind")) == "sow" and str(worker.get("work_source")) == "auto"
			and worker.get("work_tile") == plot and str(worker.get("work_building_id")).is_empty()
			and scheduler.call("owner_of", key) == worker_id and str(assignment.get("key", "")) == key
			and assignment.get("tile") == plot and not assignment.has("ground_pickup")
			and (mode != "ground" or scheduler.call("owner_of", pickup_key) == ""),
			"same plot owner at first cargo frame; pickup claim is no longer needed",
			"mode=%s owner=%s active=%s" % [mode, scheduler.call("owner_of", key), assignment]):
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
