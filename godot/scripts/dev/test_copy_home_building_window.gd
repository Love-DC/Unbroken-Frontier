extends "res://scripts/dev/test_official_mod_player_flow.gd"

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const BED := "wood_bed"
const ACTION := "Action_build_same_home_type"
var game: Node
var passed := 0


func _step(ok: bool) -> bool:
	if ok:
		passed += 1
	return ok


func _point(tile: Vector2i) -> Vector2:
	return game.get_viewport().get_canvas_transform() * Exploration.tile_center_world(tile)


func _map_click(tile: Vector2i, which: MouseButton) -> void:
	var at := _point(tile)
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion, true)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = which
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	await _frames(4)


func _sites(state: Object, here: Vector2i) -> Array[Vector2i]:
	var sites: Array[Vector2i] = []
	for y in range(-4, 5):
		for x in range(-5, 6):
			var tile := here + Vector2i(x, y)
			if abs(x) + abs(y) < 3 or game.call("tile_state", tile) != Exploration.VISIBLE \
					or game.call("tile_state", tile + Vector2i.DOWN) != Exploration.VISIBLE:
				continue
			if bool(game.call("_world_pointer_blocks_selection", _point(tile))) \
					or not (state.call("can_place", BED, tile) as Dictionary).get("ok", false):
				continue
			sites.append(tile)
	return sites


func _verify() -> void:
	if not await _menu() or not await _click("ColoniesButton") or not await _click("CreateColony"):
		return
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or game.call("load_failed"):
		return
	var hud := game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await _frames(35)
	var actor := game.get_node("Colonists").get_child(0)
	var resident := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var state: Object = game.call("colony_object")
	var targets := _sites(state, here)
	if targets.size() < 2:
		return
	var source := targets[0]
	# Beds are 1×2; the destination footprint must not overlap the fixture.
	var destinations := targets.filter(func(at: Vector2i) -> bool:
		return at.x != source.x or absi(at.y - source.y) >= 2)
	if destinations.is_empty():
		return
	var dest: Vector2i = destinations[0]
	var created: Dictionary = state.call("place_building", BED, source)
	var id := str(created.get("id", ""))
	if not _step(created.get("ok", false) and state.call("set_bed_preference", id, resident, true)):
		return
	var before: Dictionary = state.call("get_building", id)
	var ids: Array = state.call("building_ids")
	await _frames(12)
	await _map_click(source, MOUSE_BUTTON_RIGHT)
	var action := game.find_child(ACTION, true, false) as Button
	if not _step(is_instance_valid(action) and action.is_visible_in_tree() and "Wood Bed" in action.text):
		return
	if not await _click(ACTION):
		return
	var preview: Dictionary = game.call("architect_status")
	if not _step(preview.state == "placing" and preview.type_id == BED and state.call("building_ids") == ids):
		return
	await _map_click(source, MOUSE_BUTTON_LEFT)
	if not _step(state.call("building_ids") == ids and (game.call("architect_status") as Dictionary).state == "placing"):
		return
	await _map_click(dest, MOUSE_BUTTON_LEFT)
	var new_bed: Dictionary = state.call("building_at_tile", dest)
	var other := str(new_bed.get("id", ""))
	if not _step(not other.is_empty() and new_bed.get("type") == BED and new_bed.get("state") == "blueprint"
			and state.call("build_materials", other) == state.call("build_materials", id)
			and (state.call("delivered_of", other) as Dictionary).is_empty()
			and state.call("bed_preference_owner", other) == ""
			and state.call("bed_preference_owner", id) == resident and state.call("get_building", id) == before):
		return
	game.call("toggle_architect")
	await _frames(12)
	await _map_click(dest, MOUSE_BUTTON_RIGHT)
	var retry := game.find_child(ACTION, true, false) as Button
	_step(not is_instance_valid(retry) or not retry.is_visible_in_tree())


func _run() -> void:
	var profile := DirAccess.open("user://")
	if (not Guard.exact_native_window("uf-copy-home-building")
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-copy-home-building"])
			or profile == null or profile.dir_exists("saves") or profile.file_exists("saves")
			or profile.is_link("saves")):
		quit(2)
		return
	TranslationServer.set_locale("en")
	await _verify()
	print("UF_COPY_HOME_BUILDING passed=%d/6" % passed)
	quit(0 if passed == 6 and _failures.is_empty() else 1)
