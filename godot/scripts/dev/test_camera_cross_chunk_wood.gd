extends SceneTree

## Controlled fixture: only the initial buildings/one log and the optional idle rally are staged.
## Use Godot 4.7.2 and a fresh canonical profile for each mode, from the repository root:
## XDG_DATA_HOME=$(mktemp -d /tmp/uf-camera-cross.XXXXXXXX) godot --headless --path godot \
##   --script res://scripts/dev/test_camera_cross_chunk_wood.gd -- --near
## Repeat with --away, and optionally --away-unload for the idle active-set displacement check.

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Fixture := preload("res://scenes/dev/production_test.tscn")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args not in [PackedStringArray(["--near"]), PackedStringArray(["--away"]), PackedStringArray(["--away-unload"])] \
			or Guard.exact_home("uf-camera-cross.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	var driver := CrossingDriver.new()
	driver.away = args[0] != "--near"
	driver.unload = args[0] == "--away-unload"
	fixture.add_child(driver)
	root.add_child(fixture)


class CrossingDriver extends "res://scripts/dev/production_driver.gd":
	const Coords := preload("res://scripts/world/chunk_coords.gd")
	const LOGS := "wood.log"
	const PLANKS := "wood.plank"
	var away := false
	var unload := false

	func _dispatch() -> void:
		await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_CAMERA_CROSS away=%s passed=%d total=%d" % [away, _passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == (14 if unload else 9) else 1)

	func exercise() -> void:
		if not await _prepare_world("camera_cross_fixture"):
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_split_profiles")
		var colony: Object = _controller.call("colony_object")
		var actors: Node = _controller.get_node("Colonists")
		var worker: Node = actors.get_child(0)
		var here: Vector2i = worker.call("world_tile")
		var border := Coords.world_to_chunk(here).x * Coords.CHUNK_SIZE
		var source := Vector2i.ZERO
		var target := Vector2i.ZERO
		var found := false
		for y in range(here.y - 20, here.y + 21):
			var a := Vector2i(border - 5, y)
			var b := Vector2i(border + 4, y)
			if colony.call("can_place", "wood_storage", a).get("ok", false) \
					and colony.call("can_place", "wood_workshop", b).get("ok", false) \
					and _controller.call("find_path", a, b, 4096).get("ok", false):
				source = a
				target = b
				found = true
				break
		_check("legal sites across same boundary", found, "%s %s" % [source, target])
		if not found:
			return
		var storage := _place_finished("wood_storage", [source])
		var workshop := _place_finished("wood_workshop", [target])
		var source_door := _interact_tile(storage)
		var workshop_door := _interact_tile(workshop)
		var start_chunk := Coords.world_to_chunk(source_door)
		var finish_chunk := Coords.world_to_chunk(workshop_door)
		var distinct := not storage.is_empty() and not workshop.is_empty() and start_chunk != finish_chunk
		_check("different source/workshop interaction chunks", distinct, "%s %s" % [source_door, workshop_door])
		if not distinct:
			return
		var id := _colonist_id(0)
		_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(source_door))
		(_controller.get("fog") as Object).call("refresh_visible")
		colony.call("add_storage", storage, LOGS, 1)
		_set_priority(id, WorkSettingsScript.JOB_PRODUCTION, 3)
		_set_priority(id, WorkSettingsScript.JOB_HAULING, 2)
		_check("one finite order starts", _controller.call("command_set_production", workshop, true, 1).get("ok", false))
		_controller.call("set_simulation_paused", false)
		var picked := await _wait_until(func() -> bool: return int(colony.call("cargo_of", id).get("count", 0)) == 1 \
			and colony.call("cargo_of", id).get("item_type_id") == LOGS, 1600)
		_check("genuine log pickup", picked)
		if not picked:
			return
		_controller.call("debug_move_camera", ExplorationScript.tile_center_world(
			source_door + (Vector2i(Coords.CHUNK_SIZE * 15, 0) if away else Vector2i.ZERO)))
		var stream := _controller.get_node("ChunkStreamer")
		var moved := await _wait_until(func() -> bool:
			return Coords.world_to_chunk(worker.call("world_tile")) == finish_chunk, 1600)
		_check("worker genuinely enters different chunk", moved)
		var camera_cell: Vector2i = stream.call("_camera_chunk")
		_check("camera reached intended near/away treatment",
			(absi(camera_cell.x - start_chunk.x) > 5) == away, str(camera_cell))
		var deposit := await _wait_until(func() -> bool:
			return int(colony.call("storage_total", storage, PLANKS)) == 1, 2400)
		_check("order actually produces and stores plank", deposit)
		await _wait_frames(250)
		var closed := not bool(colony.call("production_enabled", workshop)) and int(colony.call("production_remaining", workshop)) == 0
		_check("finite order closed and no duplicate output", closed and int(_plank_total()) == 1)
		_check("single seeded log consumed, cargo and source empty", int(colony.call("storage_total", storage, LOGS)) == 0
			and int(colony.call("cargo_total", LOGS)) == 0)
		if not unload:
			return
		# Isolate the idle-order case only after the real settlement. Relocate
		# actors to a fixture rally point, never mutate residency or order state.
		_check("new idle finite order accepts with empty stock",
			_controller.call("command_set_production", workshop, true, 1).get("ok", false))
		var rally := Vector2i.ZERO
		var found_rally := false
		var rally_base := camera_cell * Coords.CHUNK_SIZE
		for y in range(2, 20):
			for x in range(2, 20):
				var point := rally_base + Vector2i(x, y)
				if _controller.call("is_tile_walkable", point):
					rally = point
					found_rally = true
					break
			if found_rally:
				break
		_check("fixture rally is walkable and outside camp", found_rally)
		if not found_rally:
			return
		for i in actors.get_child_count():
			_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(rally))
		var inactive := await _wait_until(func() -> bool:
			return not stream.is_chunk_active(start_chunk) and not stream.is_chunk_active(finish_chunk), 1500)
		_check("vacated storage and workshop chunks leave active set", inactive,
			"cached=(%s,%s)" % [stream.is_chunk_cached(start_chunk), stream.is_chunk_cached(finish_chunk)])
		_check("idle order and inventory survive displacement", inactive \
			and colony.call("production_enabled", workshop) and int(colony.call("production_remaining", workshop)) == 1 \
			and int(colony.call("storage_total", storage, PLANKS)) == 1)
		_controller.call("debug_move_camera", ExplorationScript.tile_center_world(source_door))
		var active := await _wait_until(func() -> bool:
			return stream.is_chunk_active(start_chunk) and stream.is_chunk_active(finish_chunk), 1500)
		_check("both chunks return; same camp order and inventory without new production", active \
			and colony.call("production_enabled", workshop) and int(colony.call("production_remaining", workshop)) == 1 \
			and int(colony.call("storage_total", storage, PLANKS)) == 1 and int(_plank_total()) == 1)
