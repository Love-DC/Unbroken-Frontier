extends SceneTree

const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Adoption = preload("res://scripts/world/actor_location_adoption.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Launch = preload("res://scripts/rules/world_launch.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const WORLD := "res://scenes/game/colony_world.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)
	return ok

func finish() -> void:
	print("ACTOR-LOCATION-STREAMING %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)

func frames(n: int) -> void:
	for i in n:
		await process_frame

func run() -> void:
	var home := Guard.exact_home("uf-290-streaming.")
	if home.is_empty() or DisplayServer.get_name() != "X11" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not ck(Launch.stage_new(root, {}).ok and change_scene_to_file(WORLD) == OK, "ordinary staged fresh world"):
		finish()
		return
	await frames(50)
	var world := current_scene
	if not ck(world != null and not world.load_failed(), "world loaded"):
		finish()
		return
	world.set_simulation_paused(true)
	world.set_process(false)
	var actor := world.get_node("Colonists").get_child(0) as Node2D
	var actor_id: String = actor.get("stable_id")
	var stream := world.get_node("ChunkStreamer")
	var target := Vector2i(224, -96)
	for y in range(0, 10):
		for x in range(0, 10):
			var t := Vector2i(224 + x, -96 + y)
			if world.is_tile_walkable(t):
				target = t
				break
		if world.is_tile_walkable(target):
			break
	var target_chunk := Coords.world_to_chunk(target)
	if not ck(world.is_tile_walkable(target) and not stream.is_chunk_active(target_chunk),
			"deterministic walkability knows remote terrain even while it is not resident"):
		finish()
		return
	var plan := Adoption.new()
	plan.begin("world", 2, Adoption.encode("world", {actor_id: target}), {actor_id: actor.world_tile()},
		func(_tile):return true)
	var is_ready := Callable(stream, "is_chunk_active")
	var walkable := Callable(world, "is_tile_walkable")
	ck(plan.poll("world", 2, is_ready, walkable).status == "waiting", "planner won't place into known yet cold terrain")
	var state: Dictionary
	for _i in 520:
		stream.set_simulation_chunks(plan.requested_chunks())
		state = plan.poll("world", 2, is_ready, walkable)
		if state.status != "waiting":
			break
		await process_frame
	if not ck(state.get("status") == "ready" and state.get("tiles", {}).get(actor_id) == target 			and stream.is_chunk_active(target_chunk), "real streamer makes exactly requested remote tile ready"):
		finish()
		return
	# Controlled adoption seam only: there is no WorldSave integration in this proof.
	actor.stop()
	actor.global_position = Memory.tile_center_world(target)
	ck(plan.acknowledge("world", 2), "temporary adoption pins can be retired")
	world._sync_simulation_pins()
	ck(not actor.get("has_move_target") and not actor.get("has_work_target") and stream.is_pinned_chunk(target_chunk),
		"standing actor retains the chunk after temporary pins are removed")
	await frames(70)
	ck(stream.is_chunk_active(target_chunk) and actor.world_tile() == target, "remote idle actor remains over resident terrain")
	ck(stream.pinned_chunk_count() == 2, "two living actors distributed across two chunks pin exactly two")
	var other := world.get_node("Colonists").get_child(1) as Node2D
	var other_tile: Vector2i = other.world_tile()
	var home_chunk := Coords.world_to_chunk(other_tile)
	actor.global_position = Memory.tile_center_world(other_tile)
	world._sync_simulation_pins()
	ck(stream.pinned_chunk_count() == 1 and stream.is_pinned_chunk(home_chunk) and not stream.is_pinned_chunk(target_chunk),
		"moving restores only the occupied home pin and releases the previous chunk")
	await frames(70)
	ck(not stream.is_chunk_active(target_chunk), "vacated far terrain unloads normally")
	# Controlled health/actor lifecycle check, independent of persistence.
	actor.global_position = Memory.tile_center_world(target)
	world._sync_simulation_pins()
	world.apply_colonist_damage(actor_id, 1000.0)
	world._sync_simulation_pins()
	ck(stream.pinned_chunk_count() == 1 and not stream.is_pinned_chunk(target_chunk),
		"dead remote actor releases standing residency")
	other.free()
	# Isolate pin handling of a just-freed entry; the game currently has no dynamic removal path.
	world._sync_simulation_pins()
	ck(stream.pinned_chunk_count() == 0, "removed actor is skipped and leaves no standing pin")
	var roster: Array = world.get("_colonists")
	roster.pop_back()
	finish()
