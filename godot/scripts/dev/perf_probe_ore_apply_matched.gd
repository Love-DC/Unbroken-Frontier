extends SceneTree

## Private, controlled attribution. NOT ordinary frame timing. See perf docs.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Fog := preload("res://scripts/world/fog_controller.gd")
const Save := preload("res://scripts/world/world_save.gd")
const ChunkDataModel := preload("res://scripts/world/chunk_data.gd")
const Surface := preload("res://scripts/world/surface_ore.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Terrain := preload("res://scripts/world/chunk_view.gd")
const Plant := preload("res://scripts/world/plant_view.gd")
const TreeLayer := preload("res://scripts/world/tree_view.gd")
const Ore := preload("res://scripts/world/ore_view.gd")
const Fauna := preload("res://scripts/world/fauna_view.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const ROUTE: Array[Vector2i] = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i(2, 0)]
const CLI := "--uf-ore-apply-match"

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


## Exact pre-change implementation used only inside this private comparison.
class ReferenceOre:
	extends "res://scripts/world/ore_view.gd"

	func apply_chunk(data: Object) -> int:
		var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
		var size: int = CoordsScript.CHUNK_SIZE
		_active_data[str(data.key)] = data
		var before: int = _set_ops + _erased_ops
		for ly in size:
			for lx in size:
				var world_tile := Vector2i(origin.x + lx, origin.y + ly)
				_paint(world_tile, _desired_atlas(world_tile))
		return (_set_ops + _erased_ops) - before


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
		return DisplayServer.get_name() == "X11" and not Guard.exact_home("uf-ore-apply-match.").is_empty()
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return OS.get_name() == "Windows" and DisplayServer.get_name() == "Windows" \
		and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == expected.to_lower() and home.get_file().begins_with("uf-ore-apply-match-") \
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
	print("UF_MATCHED_ORE_APPLY declined=", stage)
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
	if bool(vivo_fog.get("state").call("_has_visibility_provider")):
		_stop("alternate_visibility")
		return
	var current_camera: Vector2 = world.call("camera_position")
	var origin := Coords.world_to_chunk(World.world_pos_to_tile(current_camera))
	var vision := int(vivo_fog.get("vision_radius"))
	var shape := str(vivo_fog.get("_shape"))
	var corruption := bool(production_streamer.get("_generate_corruption"))
	var painted_ground := bool(production_streamer.get("_view").get("painted_ground"))
	var painted_trees := bool(production_streamer.get("_tree_view").get("painted_trees"))
	var painted_ore := bool(production_streamer.get("_ore_view").get("painted_ore"))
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
	if not _ore_memory_edges():
		_stop("ore_edges")
		return
	for reveal_all in [false, true]:
		var reference_a := _replay(slot, origin, vision, shape, corruption, bounds, painted_ground, painted_trees, painted_ore, reveal_all, true)
		var fast_a := _replay(slot, origin, vision, shape, corruption, bounds, painted_ground, painted_trees, painted_ore, reveal_all, false)
		var fast_b := _replay(slot, origin, vision, shape, corruption, bounds, painted_ground, painted_trees, painted_ore, reveal_all, false)
		var reference_b := _replay(slot, origin, vision, shape, corruption, bounds, painted_ground, painted_trees, painted_ore, reveal_all, true)
		if FileAccess.get_sha256(path) != same_save:
			_stop("lane_or_save")
			return
		var buckets: Array[int] = []
		for lane: Dictionary in [reference_a, fast_a, fast_b, reference_b]:
			if lane.is_empty() or lane.parity != reference_a.parity:
				_stop("work_mismatch")
				return
			var m: Dictionary = lane.metrics
			if int(m.applies) != 63 or int(m.generated) <= 0 or int(m.ore_calls) != 63 \
					or int(m.fog_dirty_cells) <= 0 or int(m.ore_cells) <= 0:
				_stop("work_mismatch")
				return
			buckets.append(clampi(int(float(m.ore_apply_us) / 10000.0), 0, 200))
		var mode := "all_visible" if reveal_all else "ordinary_fog"
		print("UF_MATCHED_ORE_BUCKETS %s reference_a=%d fast_a=%d fast_b=%d reference_b=%d" %
			[mode, buckets[0], buckets[1], buckets[2], buckets[3]])
	print("UF_MATCHED_ORE_APPLY matched=1 applies=63 fog_steps=3 render_parity=1 ore_edges=1")
	quit(0)


func _ore_memory_edges() -> bool:
	var original := ReferenceOre.new()
	var candidate := Ore.new()
	original.painted_ore = true
	candidate.painted_ore = true
	root.add_child(original)
	root.add_child(candidate)
	var data := ChunkDataModel.new(Vector2i(-1, -1))
	var fog_state := World.new()
	var base := Coords.chunk_to_world_origin(data.coord)
	var mixed_local := Vector2i(1, 0)
	var mixed := base + mixed_local
	var hidden_local := Vector2i(2, 0)
	var hidden := base + hidden_local
	var unknown_local := Vector2i(3, 0)
	var unknown := base + unknown_local
	var staged: bool = data.set_surface_ore(mixed_local, Surface.ORE_IRON, 4) \
		and data.set_surface_ore(hidden_local, Surface.ORE_COPPER, 4) \
		and data.set_surface_ore(unknown_local, Surface.ORE_COPPER, 4)
	staged = staged and bool(data.add_ground_items(mixed_local, Items.ID_COPPER_ORE, 3).get("ok"))
	var saved := World.new()
	saved.mark_visible(hidden, 0, {"ore_id": Surface.ORE_IRON, "remaining": 3})
	var restored := fog_state.deserialize(saved.serialize())
	fog_state.mark_visible(mixed, 0)
	for layer: Object in [original, candidate]:
		layer.call("set_fog_state", fog_state)
		layer.call("apply_chunk", data)
	var same_first := _terrain_signature(original) == _terrain_signature(candidate) \
		and candidate.get_cell_atlas_coords(mixed).y == 1 \
		and candidate.ore_kind(candidate.rendered_ore_atlas(hidden)) == "dim_iron_vein" \
		and candidate.rendered_ore_atlas(unknown) == -1
	var cleared: bool = data.set_surface_ore(mixed_local, Surface.ORE_NONE, 0) \
		and bool(data.remove_ground_items(mixed_local, Items.ID_COPPER_ORE, 3).get("ok"))
	for layer: Object in [original, candidate]:
		layer.call("apply_chunk", data)
	var same_depleted := _terrain_signature(original) == _terrain_signature(candidate) \
		and candidate.rendered_ore_atlas(mixed) == -1 and int(candidate.ops_since_start().ore_erased) == 1
	var reset_ok := fog_state.deserialize({}) and fog_state.can_skip_unobserved_chunk(data.coord)
	for layer: Object in [original, candidate]:
		layer.call("apply_chunk", data)
	var same_reset := _terrain_signature(original) == _terrain_signature(candidate) \
		and candidate.get_used_cells().is_empty() and int(candidate.ops_since_start().ore_erased) == 2 \
		and original.ops_since_start() == candidate.ops_since_start()
	original.free()
	candidate.free()
	return staged and restored and same_first and cleared and same_depleted and reset_ok and same_reset


func _terrain_signature(view: TileMapLayer) -> String:
	var cells := view.get_used_cells()
	cells.sort()
	var records: Array = []
	for c: Vector2i in cells:
		records.append([c, view.get_cell_source_id(c), view.get_cell_atlas_coords(c), view.get_cell_alternative_tile(c)])
	return JSON.stringify(records).sha256_text()


func _replay(slot: String, origin: Vector2i, vision: int, shape: String, corruption: bool,
		bounds: Object, painted_ground: bool, painted_trees: bool, painted_ore: bool,
		reveal_all: bool, reference: bool) -> Dictionary:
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
	var ore: TileMapLayer = ReferenceOre.new() if reference else Ore.new()
	ore.set("painted_ore", painted_ore)
	var fauna := Fauna.new()
	ground.painted_ground = painted_ground
	trees.set("painted_trees", painted_trees)
	plants.call("set_occupancy_source", snapshot.colony_state)
	trees.call("set_occupancy_source", snapshot.colony_state)
	for node: Node in [camera, observer, ground, plants, trees, ore, fauna]:
		scenario.add_child(node)
	stream.set_process(false)
	scenario.add_child(stream)
	stream.set_process(false)
	stream.set_camera(camera)
	stream.call("rebind_disk_provider", reader, corruption, bounds)
	var ground_timer := TimedView.new(ground)
	var plant_timer := TimedView.new(plants)
	var tree_timer := TimedView.new(trees)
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
	var provider: Object = stream if reveal_all else null
	fog.configure(ground_timer, stream, provider)
	fog.bind_rule({"radius": vision, "shape": shape}, vision, provider)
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
		checkpoints.append([center, stream.active_chunk_keys(), dirty, _terrain_signature(ground),
			_terrain_signature(trees), _terrain_signature(ore), ore.call("ops_since_start")])
	var metrics := {
		"applies": stream.applied.size(), "generated": stream.generated.size(), "generation_us": stream.generate_usec,
		"terrain_apply_us": ground_timer.apply_us, "terrain_fog_repaint_us": ground_timer.refresh_us,
		"plant_apply_us": plant_timer.apply_us, "plant_fog_repaint_us": plant_timer.refresh_us, "plant_calls": plant_timer.apply_n,
		"tree_apply_us": tree_timer.apply_us, "tree_fog_repaint_us": tree_timer.refresh_us, "tree_calls": tree_timer.apply_n,
		"other_apply_us": ore_timer.apply_us + fauna_timer.apply_us,
		"ore_apply_us": ore_timer.apply_us, "ore_calls": ore_timer.apply_n, "ore_cells": ore.get_used_cells().size(),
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
