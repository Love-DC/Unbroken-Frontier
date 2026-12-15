extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SLOT_OFF := "colony_1"
const SLOT_ON := "colony_2"
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Exploration = preload("res://scripts/world/exploration_state.gd")
const Save = preload("res://scripts/world/world_save.gd")
const MOD_ID = "uf.fog_of_war"
var _failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failures.append(label)
		push_error(label)
	else:
		print("PASS: ", label)
	return ok

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _menu() -> bool:
	if not _check(change_scene_to_file(MENU) == OK, "real main menu scene loads"):
		return false
	await _frames(5)
	return _check(is_instance_valid(current_scene) and current_scene.find_child("ModsButton", true, false) != null, "MOD manager gate enabled")

func _click(id: String) -> bool:
	var item := current_scene.find_child(id, true, false) as BaseButton
	if not _check(is_instance_valid(item) and item.is_visible_in_tree(), "visible button: " + id):
		return false
	var pos := item.get_global_rect().get_center()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = pos
	ev.global_position = pos
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(1)
	ev = ev.duplicate() as InputEventMouseButton
	ev.pressed = false
	Input.parse_input_event(ev)
	await _frames(3)
	return true

func _enter(slot: String, stored: bool, enabled: bool) -> bool:
	if not await _menu():
		return false
	if not stored and not enabled:
		if not await _click("ModsButton") or not await _click("Mod_uf_fog_of_war") or not await _click("Apply"):
			return false
	if not await _click("ColoniesButton") or not await _click(("Load_" + slot) if stored else "CreateColony"):
		return false
	for i in 480:
		await process_frame
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
			break
	if not _check(is_instance_valid(current_scene) and current_scene.has_method("session_slot"), "entered actual ColonyWorld"):
		return false
	if not _check(not current_scene.call("load_failed") and current_scene.call("session_slot") == slot, "expected world loaded: " + slot):
		return false
	var stream: Object = current_scene.get_node("ChunkStreamer")
	for i in 480:
		if not (stream.call("active_chunk_keys") as Array).is_empty():
			break
		await process_frame
	var ring: Vector2i = Vector2i(-99999, -99999)
	for key in stream.call("active_chunk_keys"):
		var coord: Vector2i = Exploration.tile_from_key(str(key))
		var origin: Vector2i = Coords.chunk_to_world_origin(coord)
		for off in [Vector2i.ZERO, Vector2i(31, 0), Vector2i(0, 31), Vector2i(31, 31)]:
			var tile: Vector2i = origin + off
			var far := true
			for c in current_scene.get_node("Colonists").get_children():
				var c_tile: Vector2i = c.call("world_tile")
				far = far and c_tile.distance_to(tile) > float(current_scene.get("vision_radius")) + 3.0
			if far:
				ring = tile
				break
		if ring.x != -99999:
			break
	if not _check(ring.x != -99999 and stream.call("has_active_chunk_at", ring), "selected truly resident tile outside normal sight"):
		return false
	var world_center := Vector2(ring * Coords.TILE_SIZE) + Vector2.ONE * (Coords.TILE_SIZE * 0.5)
	var screen: Vector2 = current_scene.get_viewport().get_canvas_transform() * world_center
	var hit: Dictionary = current_scene.call("inspect_at_screen", screen)
	_check(hit.get("tile") == ring and hit.get("visible") == not enabled, "live inspect honors slot MOD at far resident tile")
	if not stored:
		_check(bool((current_scene.call("player_save") as Dictionary).get("ok", false)), "actual player save succeeded")
	var loaded: Dictionary = Save.new(slot).load_world()
	var rules: Dictionary = loaded.get("official_mod_rules", {})
	var mod_on: Variant = (rules.get("enabled", {}) as Dictionary).get(MOD_ID)
	_check(bool(loaded.get("ok", false)) and mod_on == enabled, "disk snapshot matches expected slot MOD")
	return true

func _run() -> void:
	# Explicit opt-in plus empty slots guards pre-existing game data. Run the
	# write and read invocation with the same dedicated XDG_DATA_HOME.
	if not "--uf-mod-player-flow" in OS.get_cmdline_user_args():
		push_error("Use isolated XDG_DATA_HOME and --uf-mod-player-flow")
		quit(2)
		return
	var is_read := "--uf-mod-player-reload" in OS.get_cmdline_user_args()
	if not is_read:
		var save_dir := DirAccess.open(Save.SAVE_ROOT)
		if save_dir != null and (save_dir.dir_exists(SLOT_OFF) or save_dir.dir_exists(SLOT_ON)):
			push_error("Refusing to use occupied test slots")
			quit(2)
			return
	if await _enter(SLOT_OFF, is_read, false):
		await _enter(SLOT_ON, is_read, true)
	print("official-mod-player-flow failures: ", _failures)
	quit(0 if _failures.is_empty() else 1)
