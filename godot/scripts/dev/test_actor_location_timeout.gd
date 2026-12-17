extends SceneTree
## Simulates a target provider that never makes the saved positions resident.
## Runs only against a fresh disposable rendered profile; no user save files.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch = preload("res://scripts/rules/world_launch.gd")
const Save = preload("res://scripts/world/world_save.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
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

func settle(world: Node) -> bool:
	for _i in 520:
		if not world.actor_location_restore_pending():
			return true
		await process_frame
	return false

func find_land(world: Node, start: Vector2i) -> Vector2i:
	for y in range(12):
		for x in range(12):
			var tile := start + Vector2i(x,y)
			if world.is_tile_walkable(tile):
				return tile
	return start

func press(key: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = down
		root.push_input(event, true)
		await frames(3)


func finish() -> void:
	print("ACTOR-LOCATION-TIMEOUT %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)

func run() -> void:
	if Guard.exact_home("uf-290-timeout.") == "" or DisplayServer.get_name() != "X11" 			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not ck(Launch.stage_new(root, {}).ok and change_scene_to_file(World) == OK, "enter isolated source scene"):
		finish()
		return
	await frames(35)
	var world := current_scene
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	world.set_simulation_paused(true)
	var stream := world.get_node("ChunkStreamer")
	var a := world.get_node("Colonists").get_child(0)
	var b := world.get_node("Colonists").get_child(1)
	var a_id: String = a.get("stable_id")
	var b_id: String = b.get("stable_id")
	var source := find_land(world, Vector2i(224, -192))
	var target := find_land(world, Vector2i(-224, 224))
	if not ck(world.is_tile_walkable(source) and world.is_tile_walkable(target), "two distinct geometrically walkable areas"):
		finish()
		return
	var home_chunk := Coords.world_to_chunk(Vector2i(1, 1))
	var target_chunk := Coords.world_to_chunk(target)
	var source_pos := Memory.tile_center_world(source)
	world.teleport_colonist(0, source_pos)
	world.teleport_colonist(1, source_pos)
	world.pan_camera(source_pos - world.camera_position())
	for _i in 450:
		if not stream.is_chunk_active(home_chunk) and stream.is_chunk_active(Coords.world_to_chunk(source)):
			break
		await process_frame
	if not ck(not stream.is_chunk_active(home_chunk) and not stream.is_chunk_active(target_chunk), "template fallback and saved target are both cold at switching time"):
		finish()
		return
	var slot := Save.new("target")
	if not ck(slot.configure_new_world_mods({}).ok, "configure target without changing source"):
		finish()
		return
	slot.set_actor_locations({a_id: target, b_id: target})
	if not ck(slot.save_world(Vector2i.ZERO, world.simulation_time(), {}, [], {},
			world.colony_object(), world.work_settings_object()), "write valid target coordinates"):
		finish()
		return
	var digest := FileAccess.get_sha256(slot.save_path())
	if not ck(world.load_slot("target").ok and world.actor_location_restore_pending(), "adopt target session, awaiting resident terrain"):
		finish()
		return
	TranslationServer.set_locale("en")
	var restored: Dictionary = world.player_load()
	stream.set_process(false)
	await frames(18)
	hud.refresh_now()
	ck(restored.ok and world.actor_location_restore_pending()
		and world.toast_text() == "Restoring colonist positions..."
		and hud.visible_text().contains("Restoring colonist positions..."),
		"F9 entry and HUD show pending, not Loaded, while positions are unresolved")
	ck(a.world_tile() == source and not stream.is_chunk_active(target_chunk), "old actor nodes have not yet moved into cold target")
	# Synthetic monotonic expiry keeps the test tightly bounded; stream remains off.
	world.set("_actor_location_started_ms", Time.get_ticks_msec() - 10000)
	await frames(3)
	ck(not world.actor_location_restore_pending() and a.world_tile() == source and b.world_tile() == source,
		"expired readiness never performs an unchecked placement")
	var refused: bool = not world.save_slot("target")
	var sha_unchanged := FileAccess.get_sha256(slot.save_path()) == digest
	var copied := Save.new("target")
	var read := copied.load_world()
	var section: Variant = copied.actor_location_section()
	ck(refused and sha_unchanged and read.ok and section != null 		and section.tiles[a_id] == [target.x,target.y] and section.tiles[b_id] == [target.x,target.y],
		"failed adoption must not overwrite the valid target coordinates with still-present source coordinates")
	TranslationServer.set_locale("en")
	var time: float = world.simulation_time()
	world.set_simulation_paused(false)
	await frames(12)
	ck(world.save_blocked() and is_equal_approx(world.simulation_time(), time),
		"unresolved world remains inert even if simulation unpause is requested")
	ck(world.toast_text() != "Loaded" and world.toast_text().contains("Locations unavailable") and world.toast_text().contains("F9"),
		"failure tells the player how to reload or leave")
	var menu: Node = world.get_node("PauseMenuController").pause_menu
	await press(KEY_ESCAPE)
	ck(menu.visible, "ordinary pause menu still opens to allow leaving")
	await press(KEY_ESCAPE)
	ck(not menu.visible, "ordinary pause menu still closes")
	await press(KEY_F9)
	world.set_simulation_paused(true)
	ck(await settle(world) and a.world_tile() == target and b.world_tile() == target and stream.is_chunk_active(target_chunk),
		"actual F9 retries and restores both vetted positions once chunks are ready")
	hud.refresh_now()
	ck(world.toast_text() == "Loaded" and hud.visible_text().contains("Loaded"),
		"successful retry announces Loaded only after safe placement")
	ck(not world.save_blocked() and FileAccess.get_sha256(slot.save_path()) == digest,
		"successful retry unlocks saving and did not rewrite the existing target")
	finish()
