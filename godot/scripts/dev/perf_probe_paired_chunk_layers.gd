extends SceneTree

## Private, controlled attribution. NOT ordinary frame timing. See perf docs.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Fog := preload("res://scripts/world/fog_controller.gd")
const Save := preload("res://scripts/world/world_save.gd")
const Terrain := preload("res://scripts/world/chunk_view.gd")
const Plant := preload("res://scripts/world/plant_view.gd")
const TreeLayer := preload("res://scripts/world/tree_view.gd")
const Ore := preload("res://scripts/world/ore_view.gd")
const Fauna := preload("res://scripts/world/fauna_view.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const ROUTE: Array[Vector2i] = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i(2, 0)]
const CLI := "--uf-paired-chunk-layers"

## Synchronous generation removes completion-order drift; camera admission,
## disk restore, ready queue and all product drawing are still real methods.
class ReplayStreamer:
	extends "res://scripts/world/chunk_streamer.gd"
	var admitted: Array[String] = []
	var generated: Array[String] = []
	var applied: Array[String] = []
	var payloads: Array[String] = []
	var generate_usec := 0

	func _ensure_chunk(c: Vector2i, key: String) -> void:
		var already_queued: bool = _queued_keys.has(key)
		super._ensure_chunk(c, key)
		if not already_queued and _queued_keys.has(key):
			admitted.append(key)

	func _enqueue(c: Vector2i, key: String) -> void:
		var start := Time.get_ticks_usec()
		var data: Object = GeneratorScript.generate(c, CoordsScript.SEED, {}, _generate_corruption)
		generate_usec += Time.get_ticks_usec() - start
		generated.append(key)
		_queue_apply(key, c, data)

	func _apply_chunk(data: Object, c: Vector2i, key: String) -> void:
		super._apply_chunk(data, c, key)
		applied.append(key)
		payloads.append(JSON.stringify(data.call("serialize"), "", true).sha256_text())

	func includes(tile: Vector2i) -> bool:
		return has_active_chunk_at(tile)

	func drain() -> bool:
		while not _ops.is_empty():
			if str(_ops[0].get("kind", "")) != "apply":
				return false
			_tile_ops_last_frame = 0
			_applied_this_frame = 0
			var before := _ops.size()
			_drain_one_op()
			if before <= _ops.size():
				return false
		return true


class TimedView extends RefCounted:
	var view: Object
	var enabled := true
	var apply_us := 0
	var apply_n := 0
	var refresh_us := 0
	var refresh_n := 0

	func _init(node: Object, visible: bool = true) -> void:
		view = node
		enabled = visible

	func apply_chunk(chunk: Object) -> int:
		if not enabled:
			return 0
		var start := Time.get_ticks_usec()
		var ops: int = int(view.call("apply_chunk", chunk))
		apply_us += Time.get_ticks_usec() - start
		apply_n += 1
		return ops

	func refresh_tiles(tiles: Array) -> int:
		if not enabled:
			return 0
		var start := Time.get_ticks_usec()
		var ops := int(view.call("refresh_tiles", tiles))
		refresh_us += Time.get_ticks_usec() - start
		refresh_n += 1
		return ops


func _initialize() -> void:
	_run.call_deferred()


func _isolated() -> bool:
	if not OS.get_cmdline_user_args().has(CLI) or DirAccess.dir_exists_absolute("user://saves"):
		return false
	if OS.get_name() == "Linux":
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-paired-chunk-layers.").is_empty()
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-paired-chunk-layers-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _click(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
		event.pressed = held
		event.position = item.get_global_rect().get_center()
		event.global_position = event.position
		root.push_input(event, true)
		await process_frame
	return true


func _stop(stage: String) -> void:
	print("UF_PAIRED_CHUNK_LAYERS declined=", stage)
	quit(1)


func _run() -> void:
	if not _isolated() or change_scene_to_file(MENU) != OK:
		_stop("profile_or_menu")
		return
	await _frames(30)
	if not await _click("ColoniesButton"):
		_stop("menu")
		return
	await _frames(8)
	if not await _click("CreateColony"):
		_stop("new_colony")
		return
	for step in range(300):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("session_slot"):
		_stop("world")
		return
	await _frames(120)
	world.call("set_simulation_paused", true)
	var production_streamer: Object = world.get("_streamer")
	var bounds: Object = production_streamer.get("_world_bounds")
	var vivo_fog: Object = world.get("fog")
	var current_camera: Vector2 = world.call("camera_position")
	var origin := Coords.world_to_chunk(World.world_pos_to_tile(current_camera))
	var vision := int(vivo_fog.get("vision_radius"))
	var shape := str(vivo_fog.get("_shape"))
	var corruption := bool(production_streamer.get("_generate_corruption"))
	var painted_ground := bool(production_streamer.get("_view").get("painted_ground"))
	var painted_trees := bool(production_streamer.get("_tree_view").get("painted_trees"))
	var slot := str(world.call("session_slot"))
	if slot.is_empty() or not bool(world.call("save_slot", slot)):
		_stop("save")
		return
	var path := Save.new(slot).save_path()
	var same_save := FileAccess.get_sha256(path)
	if same_save.is_empty():
		_stop("save_digest")
		return
	# Remove the live scene from processing before replay. Both runs load the
	# same persisted file independently and never save, tick ecology or age.
	world.process_mode = Node.PROCESS_MODE_DISABLED
	for delta: Vector2i in ROUTE:
		for x in [-ReplayStreamer.LOAD_RADIUS, ReplayStreamer.LOAD_RADIUS]:
			for y in [-ReplayStreamer.LOAD_RADIUS, ReplayStreamer.LOAD_RADIUS]:
				if bounds != null and not bool(bounds.call("contains_chunk", origin + delta + Vector2i(x, y))):
					_stop("route_outside_world")
					return
	var first := _replay(slot, origin, vision, shape, corruption, bounds, painted_ground, painted_trees, true)
	var second := _replay(slot, origin, vision, shape, corruption, bounds, painted_ground, painted_trees, false)
	if first.is_empty() or second.is_empty() or FileAccess.get_sha256(path) != same_save:
		_stop("lane_or_save")
		return
	# Fail closed on exact order/keys, generation/memory/payload and terrain.
	var work_match: bool = first.parity == second.parity
	var full := first.metrics as Dictionary
	var hidden := second.metrics as Dictionary
	if not work_match or int(full.applies) != 63 or int(full.generated) <= 0 \
			or int(full.plant_calls) != int(full.applies) or int(full.tree_calls) != int(full.applies) \
			or int(hidden.plant_calls) != 0 or int(hidden.tree_calls) != 0 \
			or int(full.fog_dirty_cells) <= 0 or int(full.plant_cells) + int(full.tree_cells) <= 0:
		_stop("work_mismatch")
		return
	print("UF_PAIRED_CHUNK_LAYERS matched=1 applies=63 fog_steps=3")
	# Private diagnostic summary only. Don't print keys, digests or file paths.
	print("UF_PAIRED_CHUNK_LAYER_CPU full=", JSON.stringify(full),
		" no_vegetation_paint=", JSON.stringify(hidden))
	quit(0)


func _terrain_signature(view: TileMapLayer) -> String:
	var cells := view.get_used_cells()
	cells.sort()
	var records: Array = []
	for c: Vector2i in cells:
		records.append([c, view.get_cell_source_id(c), view.get_cell_atlas_coords(c), view.get_cell_alternative_tile(c)])
	return JSON.stringify(records).sha256_text()


func _replay(slot: String, origin: Vector2i, vision: int, shape: String, corruption: bool,
		bounds: Object, painted_ground: bool, painted_trees: bool, vegetation: bool) -> Dictionary:
	var reader := Save.new(slot)
	var snapshot: Dictionary = reader.load_world()
	if not bool(snapshot.get("ok", false)):
		return {}
	var scenario := Node2D.new()
	root.add_child(scenario)
	var camera := Camera2D.new()
	var observer := Node2D.new()
	var stream := ReplayStreamer.new()
	var ground := Terrain.new()
	var plants := Plant.new()
	var trees := TreeLayer.new()
	var ore := Ore.new()
	var fauna := Fauna.new()
	ground.painted_ground = painted_ground
	trees.painted_trees = painted_trees
	plants.set_occupancy_source(snapshot.colony_state)
	trees.set_occupancy_source(snapshot.colony_state)
	for node: Node in [camera, observer, ground, plants, trees, ore, fauna]:
		scenario.add_child(node)
	stream.set_process(false)
	scenario.add_child(stream)
	stream.set_process(false)
	stream.set_camera(camera)
	stream.call("rebind_disk_provider", reader, corruption, bounds)
	var ground_timer := TimedView.new(ground)
	var plant_timer := TimedView.new(plants, vegetation)
	var tree_timer := TimedView.new(trees, vegetation)
	var ore_timer := TimedView.new(ore)
	var fauna_timer := TimedView.new(fauna)
	stream.set_view(ground_timer)
	stream.set_plant_view(plant_timer)
	stream.set_tree_view(tree_timer)
	stream.set_ore_view(ore_timer)
	stream.set_fauna_view(fauna_timer)
	var fog := Fog.new()
	fog.set_world_bounds(bounds)
	if not fog.state.deserialize(snapshot.exploration):
		scenario.free()
		return {}
	fog.configure(ground_timer, stream, stream)
	fog.bind_rule({"radius": vision, "shape": shape}, vision, stream)
	fog.set_plant_view(plant_timer)
	fog.set_tree_view(tree_timer)
	fog.set_resource_view(ore_timer)
	fog.set_fauna_view(fauna_timer)
	fog.set_colonists([observer])
	for node: Object in [ground, plants, trees, ore, fauna]:
		node.call("set_fog_state", fog.state)
	var checkpoints: Array = []
	var fog_us := 0
	var dirty_n := 0
	for delta: Vector2i in ROUTE:
		var center := origin + delta
		# Justify camera-admission key parity rather than sample arbitrary
		# elapsed frames: lock each waypoint until its exact queue is drained.
		var sight := Coords.chunk_to_world_origin(center) + Vector2i(16, 16)
		camera.position = World.tile_center_world(sight)
		stream._update_ranges(stream._camera_chunk())
		if not stream.drain():
			scenario.free()
			return {}
		observer.position = camera.position
		var start := Time.get_ticks_usec()
		var dirty: Array = fog.refresh_visible()
		fog_us += Time.get_ticks_usec() - start
		dirty_n += dirty.size()
		checkpoints.append([center, stream.active_chunk_keys(), dirty, _terrain_signature(ground)])
	var metrics := {
		"applies": stream.applied.size(), "generated": stream.generated.size(), "generation_us": stream.generate_usec,
		"terrain_apply_us": ground_timer.apply_us, "terrain_fog_repaint_us": ground_timer.refresh_us,
		"plant_apply_us": plant_timer.apply_us, "plant_fog_repaint_us": plant_timer.refresh_us, "plant_calls": plant_timer.apply_n,
		"tree_apply_us": tree_timer.apply_us, "tree_fog_repaint_us": tree_timer.refresh_us, "tree_calls": tree_timer.apply_n,
		"other_apply_us": ore_timer.apply_us + fauna_timer.apply_us,
		"other_fog_repaint_us": ore_timer.refresh_us + fauna_timer.refresh_us,
		"fog_elapsed_us": fog_us, "fog_dirty_cells": dirty_n,
		"plant_cells": plants.get_used_cells().size(), "tree_cells": trees.get_used_cells().size(),
		"fog_non_paint_us": maxi(0, fog_us - ground_timer.refresh_us - plant_timer.refresh_us - tree_timer.refresh_us
			- ore_timer.refresh_us - fauna_timer.refresh_us),
	}
	var parity: Array = [stream.admitted.duplicate(), stream.generated.duplicate(), stream.applied.duplicate(),
		stream.payloads.duplicate(), checkpoints, JSON.stringify(fog.state.serialize(), "", true).sha256_text()]
	scenario.free()
	return {"metrics": metrics, "parity": parity}
