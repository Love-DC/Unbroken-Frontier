extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-fog-record-reuse"
const Tiles := preload("res://scripts/world/exploration_state.gd")
const Fog := preload("res://scripts/world/fog_controller.gd")

class PreviousState:
	extends ExplorationState
	var copies := 0

	func mark_visible(tile: Vector2i, terrain: int, ore: Variant = null, plant_code: int = -1,
			fauna_code: int = -1) -> bool:
		if not _allows_observation(tile):
			return false
		var k: String = key(tile)
		_visible[k] = true
		var previous: Variant = _cells.get(k)
		var cell: Dictionary
		if previous == null:
			_observed_chunks[ChunkCoordsScript.world_to_chunk(tile)] = true
			cell = _empty_cell()
		else:
			copies += 1
			cell = (previous as Dictionary).duplicate()
		if terrain >= 0:
			cell["terrain"] = terrain
		if plant_code >= 0 and plant_code <= PLANT_CODE_MAX:
			cell["plant"] = plant_code
		if fauna_code >= 0:
			cell["fauna"] = fauna_code & FAUNA_CODE_MAX
		if ore is Dictionary and not (ore as Dictionary).is_empty():
			var info: Dictionary = ore as Dictionary
			cell["ore_id"] = int(info.get("ore_id", 0))
			cell["ore_remaining"] = int(info.get("remaining", 0))
			cell["ground_id"] = int(info.get("ground_id", 0))
			cell["ground_count"] = int(info.get("ground_count", 0))
			if int(cell["ore_id"]) > 0:
				_ore_tiles[k] = true
			else:
				_ore_tiles.erase(k)
		_cells[k] = cell
		return previous == null
	
var game: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT)
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false, middle := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if middle else (MOUSE_BUTTON_MASK_LEFT if dragging else 0)
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true



func _refuse(code: String) -> void:
	print("UF_FOG_RECORD_REUSE denied=", code)
	finish()

func finish() -> void:
	print("UF_FOG_RECORD_REUSE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_FOG_RECORD_REUSE_GATE gate=%d passed=%d" % [total, int(ok)])

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-fog-record-reuse-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		_refuse("profile")
		return
	if change_scene_to_file(MENU) != OK:
		_refuse("menu")
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_refuse("menu")
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_refuse("new_colony")
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_refuse("world")
		return



	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(90)
	var live := game.get("fog") as FogController
	var actors: Array = game.get("_colonists")
	if live == null or actors.size() < 2 or live.state.visible_count() <= 0:
		_refuse("actors")
		return
	var a: Vector2 = actors[0].global_position
	var b: Vector2 = actors[1].global_position
	var initial: Dictionary = live.state.serialize()
	var old := PreviousState.new()
	var now := Tiles.new()
	var old_fog := _shadow(live, old, actors)
	var now_fog := _shadow(live, now, actors)
	check(old.deserialize(initial) and now.deserialize(initial) and initial == now.serialize())
	var a_us := 0
	var b_us := 0
	var samples := 0
	var identical := true
	var internal_record_reused := true
	var visible: Array = live.state.visible_keys()
	var ref_cell: Dictionary = now.get("_cells")[str(visible[0])]
	var prior_zoom: float = game.call("camera_zoom")
	var prior_pos: Vector2 = game.call("camera_position")
	var cursor := Vector2(712, 301)
	for _i in 3:
		await click(cursor, MOUSE_BUTTON_WHEEL_DOWN)
	await button(cursor, MOUSE_BUTTON_MIDDLE, true)
	for i in 20:
		var next := cursor - Vector2(12, 0)
		await motion(next, cursor, false, true)
		cursor = next
		# Compare the existing algorithm and candidate synchronously against the
		# same real terrain/actors; only the observed-cell write differs.
		var start := Time.get_ticks_usec()
		var prior_dirty: Array
		var now_dirty: Array
		if i % 2 == 0:
			prior_dirty = old_fog.refresh_visible()
			a_us += Time.get_ticks_usec() - start
			start = Time.get_ticks_usec()
			now_dirty = now_fog.refresh_visible()
			b_us += Time.get_ticks_usec() - start
		else:
			now_dirty = now_fog.refresh_visible()
			b_us += Time.get_ticks_usec() - start
			start = Time.get_ticks_usec()
			prior_dirty = old_fog.refresh_visible()
			a_us += Time.get_ticks_usec() - start
		samples += 1
		identical = identical and prior_dirty == now_dirty and old.visible_keys() == now.visible_keys() \
			and old.serialize() == now.serialize() and live.state.visible_keys() == now.visible_keys() \
			and live.state.serialize() == now.serialize()
		internal_record_reused = internal_record_reused and is_same(ref_cell, now.get("_cells")[str(visible[0])])
	await button(cursor, MOUSE_BUTTON_MIDDLE, false)
	var current_pos: Vector2 = game.call("camera_position")
	check(float(game.call("camera_zoom")) < prior_zoom and current_pos.distance_to(prior_pos) > 100.0 \
		and a == actors[0].global_position and b == actors[1].global_position)
	check(identical and samples == 20)
	check(old.copies > 2000 and internal_record_reused)
	check(_history_inputs())
	print("UF_FOG_RECORD_REUSE_WORK copies=%d samples=%d old_ms=%d new_ms=%d" % [
		old.copies, samples, int(round(a_us / 1000.0)), int(round(b_us / 1000.0))])
	finish()

func _shadow(live: FogController, state: ExplorationState, actors: Array) -> FogController:
	var shadow := Fog.new()
	shadow.state = state
	shadow.configure(null, live.get("_terrain_provider"), live.state.get("_visibility_provider"))
	shadow.set_world_bounds(live.state.get("_world_bounds"))
	shadow.set_circle_radius(live.vision_radius)
	shadow.set("_shape", live.get("_shape"))
	shadow.set_colonists(actors)
	return shadow

func _history_inputs() -> bool:
	var now := Tiles.new()
	var old := PreviousState.new()
	var at := Vector2i(-2, 3)
	var next := Vector2i(-1, 3)
	for state in [old, now]:
		state.mark_visible(at, 1, null, Tiles.encode_plant(1, false, false), Tiles.encode_fauna(1, false, false))
		state.mark_visible(next, 1, null, 0, 0)
	var snapshot: Dictionary = now.serialize()
	var held_ore: Dictionary = now.get_remembered_ore(at)
	var held_plant: Dictionary = now.get_remembered_plant(at)
	var held_fauna: Dictionary = now.get_remembered_fauna(at)
	for state in [old, now]:
		state.mark_visible(at, 1, {"ore_id": 2, "remaining": 4}, Tiles.encode_plant(2, true, false), Tiles.encode_fauna(1, true, true))
		state.clear_visible()
		state.mark_visible(next, -1)
	var decoded := Tiles.new()
	var decoded_latest := Tiles.new()
	var broken: Dictionary = snapshot.duplicate(true)
	broken["cells"][0][8] = -1
	var candidate_before := now.serialize()
	var corrupt_unchanged := not now.deserialize(broken) and now.serialize() == candidate_before
	return corrupt_unchanged and now.get_state(at) == Tiles.EXPLORED and now.get_state(next) == Tiles.VISIBLE \
		and old.serialize() == now.serialize() and old.remembered_ore_tiles() == now.remembered_ore_tiles() \
		and held_ore["ore_id"] == 0 and held_plant != now.get_remembered_plant(at) \
		and held_fauna != now.get_remembered_fauna(at) and decoded.deserialize(snapshot) \
		and decoded.serialize() == snapshot and snapshot != now.serialize() \
		and decoded_latest.deserialize(candidate_before) and decoded_latest.serialize() == candidate_before
