extends SceneTree
## Controlled disposable-profile scene test: normal cold opening is proven
## separately by test_frontier_loop_player.gd; here we intentionally create
## corner-case location snapshots in synthetic slots.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch = preload("res://scripts/rules/world_launch.gd")
const Save = preload("res://scripts/world/world_save.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const World := "res://scenes/game/colony_world.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, what: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", what)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func settled(world: Node) -> bool:
	for _i in 520:
		if not world.actor_location_restore_pending():
			return true
		await process_frame
	return false

func fixture(world: Node, slot: String, locations: Dictionary, finite: bool = false) -> RefCounted:
	var save := Save.new(slot)
	if not ck(save.configure_new_world_mods({"uf.finite_world": finite}).ok, "configure isolated " + slot):
		return null
	if not locations.is_empty():
		save.set_actor_locations(locations)
	if not ck(save.save_world(Vector2i.ZERO, world.simulation_time(), {}, [], {},
			world.colony_object(), world.work_settings_object()), "create isolated " + slot):
		return null
	return save

func finish() -> void:
	print("ACTOR-LOCATION-SLOT-PLAYER %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)

func run() -> void:
	if Guard.exact_home("uf-290-slot-player.") == "" or DisplayServer.get_name() != "X11" 			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not ck(Launch.stage_new(root, {}).ok and change_scene_to_file(World) == OK, "enter isolated player scene"):
		finish()
		return
	await frames(45)
	var world := current_scene
	world.set_simulation_paused(true)
	var stream := world.get_node("ChunkStreamer")
	var actor := world.get_node("Colonists").get_child(0)
	var id: String = actor.get("stable_id")
	var home: Vector2i = world.get("_founder_spawn_tiles")[id]
	var far := Vector2i(224, -96)
	for y in 8:
		for x in 8:
			var tile := Vector2i(224 + x, -96 + y)
			if world.is_tile_walkable(tile):
				far = tile
				break
		if world.is_tile_walkable(far):
			break
	var far_chunk := Coords.world_to_chunk(far)
	if not ck(not stream.is_chunk_active(far_chunk) and world.is_tile_walkable(far), "candidate is legal but resident chunk is not yet ready"):
		finish()
		return
	var old := fixture(world, "old", {})
	var remote := fixture(world, "remote", {id: far})
	var finite := fixture(world, "finite", {id: far}, true)
	if old == null or remote == null or finite == null:
		finish()
		return
	var hash := FileAccess.get_sha256(remote.save_path())
	var before: Vector2i = actor.world_tile()
	ck(world.load_slot("remote").ok and world.actor_location_restore_pending(), "loading remote slot starts async adoption")
	ck(actor.world_tile() == before and not stream.is_chunk_active(far_chunk), "no early placement in cold terrain")
	ck(not world.save_slot("remote") and FileAccess.get_sha256(remote.save_path()) == hash,
		"save requested during adoption cannot overwrite saved position with a temporary position")
	ck(world.load_slot("old").ok and not world.actor_location_restore_pending(),
		"switching into a legacy slot cancels old pending restoration")
	world.set_simulation_paused(true)
	await frames(90)
	print("legacy slot actor=", actor.world_tile(), " before=", before, " pin=", stream.is_pinned_chunk(far_chunk))
	ck(world.session_slot() == "old" and actor.world_tile() == before and not stream.is_pinned_chunk(far_chunk),
		"stale async result cannot move a legacy actor or keep a remote pin")
	var remote_load: Dictionary = world.load_slot("remote")
	world.set_simulation_paused(true)
	ck(remote_load.ok and await settled(world), "far terrain arrives for current session")
	ck(actor.world_tile() == far and stream.is_chunk_active(far_chunk) and stream.is_pinned_chunk(far_chunk),
		"remote actor is placed on active terrain and remains pinned while idle")
	ck(FileAccess.get_sha256(remote.save_path()) == hash, "loading a snapshot preserves original save bytes")
	world.teleport_colonist(0, Coords.chunk_center_world(Vector2i.ZERO))
	for down in [true,false]:
		var ev := InputEventKey.new()
		ev.keycode = KEY_F9
		ev.pressed = down
		root.push_input(ev, true)
		await frames(2)
	ck(await settled(world) and actor.world_tile() == far, "real F9 restores the original frontier tile, not the live offset")
	world.teleport_colonist(0, Memory.tile_center_world(home))
	var finite_load: Dictionary = world.load_slot("finite")
	world.set_simulation_paused(true)
	print("finite load: ", finite_load.get("error", "ok"))
	ck(finite_load.ok and await settled(world), "finite slot can load despite an optional outside location hint")
	ck(world.session_slot() == "finite" and actor.world_tile() == home and not stream.is_pinned_chunk(far_chunk),
		"outside finite target moves to default and cannot keep streaming out of bounds")
	var wall := Vector2i.ZERO
	var colony: Object = world.colony_object()
	for x in range(4, 15):
		var tile := Vector2i(x, 3)
		if colony.can_place("wood_wall", tile).get("ok", false):
			wall = tile
			break
	if not ck(wall != Vector2i.ZERO and colony.place_building("wood_wall", wall).get("ok", false),
			"controlled slot contains a completed solid wall at the stored tile"):
		finish()
		return
	var blocked := fixture(world, "blocked", {id: wall})
	if blocked == null:
		finish()
		return
	var blocked_load: Dictionary = world.load_slot("blocked")
	world.set_simulation_paused(true)
	ck(blocked_load.ok and await settled(world), "blocked but valid hint does not invalidate slot")
	print("blocked=", wall, " eligible=", world.is_tile_walkable(wall), " home=", home, " actor=", actor.world_tile())
	ck(actor.world_tile() == home and not world.is_tile_walkable(wall), "current collision vetoes saved wall tile, actor lands at safe default")
	var to_open: bool = world.save_slot("remote")
	world.set_simulation_paused(true)
	ck(to_open and await settled(world) and actor.world_tile() == far, "actual cross-slot save adopts the open target's own remote location")
	var source := Save.new("blocked")
	ck(source.load_world().ok and source.actor_location_section().tiles[id] == [home.x, home.y],
		"source position is committed to its own slot before switching")
	var open_target := Save.new("remote")
	ck(open_target.load_world().ok and open_target.actor_location_section().tiles[id] == [far.x, far.y],
		"unbounded detached commit did not copy a source actor onto the target")
	world.teleport_colonist(0, Memory.tile_center_world(home))
	var to_finite: bool = world.save_slot("finite")
	world.set_simulation_paused(true)
	ck(to_finite and await settled(world) and actor.world_tile() == home, "actual cross-slot save into finite with unsafe hint falls back")
	var finite_target := Save.new("finite")
	ck(finite_target.load_world().ok and finite_target.actor_location_section().tiles[id] == [far.x, far.y],
		"finite detached commit also preserves its own optional snapshot")
	finish()
