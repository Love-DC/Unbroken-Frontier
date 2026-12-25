extends "res://scripts/dev/test_official_mod_player_flow.gd"

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const WALL := "wood_wall"
const LOG := "wood.log"
const BUTTON := "Action_toggle_blueprint_auto_dispatch"
var game: Node
var passed := 0


func _check_stage(ok: bool) -> bool:
	if ok:
		passed += 1
	return ok


func _world_button(tile: Vector2i) -> bool:
	var world := Exploration.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await _frames(5)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	var wanted := root.get_visible_rect().get_center() + Vector2(90.0, -35.0)
	game.call("debug_move_camera", center + (root.get_canvas_transform() * world - wanted) / zoom)
	await _frames(4)
	var at := root.get_canvas_transform() * world
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	Input.parse_input_event(move)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = MOUSE_BUTTON_RIGHT
		event.button_mask = MOUSE_BUTTON_MASK_RIGHT if down else 0
		event.pressed = down
		Input.parse_input_event(event)
		await process_frame
	await _frames(4)
	return await _click(BUTTON)


func _row(rows: Array, id: String) -> Dictionary:
	for row: Dictionary in rows:
		if str(row.get("building", "")) == id:
			return row
	return {}


func _sites(state: Object, here: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y in range(-4, 5):
		for x in range(-4, 5):
			var at := here + Vector2i(x, y)
			if abs(x) + abs(y) < 3 or game.call("tile_state", at) != Exploration.VISIBLE:
				continue
			if (state.call("can_place", WALL, at) as Dictionary).get("ok", false):
				result.append(at)
	return result


func _new_site(state: Object, position: Vector2i, supplied: bool) -> String:
	var id := str((state.call("place_blueprint", WALL, position) as Dictionary).get("id", ""))
	if id.is_empty() or not supplied:
		return id
	var required: Dictionary = state.call("build_materials", id)
	var receipt: Dictionary = state.call("deliver_material", id, LOG, int(required.get(LOG, 0)))
	return id if receipt.get("ok", false) else ""


func _construction() -> Array:
	return game.call("_construction_candidates")


func _verify() -> void:
	if not await _menu() or not await _click("ColoniesButton") or not await _click("CreateColony"):
		return
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if not is_instance_valid(game) or not game.has_method("session_slot") or game.call("load_failed"):
		return
	game.get_node("HUD").call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await _frames(40)
	var actor := game.get_node("Colonists").get_child(0)
	var actor_id := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var state: Object = game.call("colony_object")
	var sites := _sites(state, here)
	if sites.size() < 3:
		return
	var a := _new_site(state, sites[0], true)
	var b := _new_site(state, sites[1], true)
	var c := _new_site(state, sites[2], false)
	var builders := _construction()
	var row := _row(builders, a)
	if not _check_stage(not a.is_empty() and not b.is_empty() and not c.is_empty()
			and not row.is_empty() and not _row(builders, b).is_empty()):
		return
	var probe: Dictionary = game.call("_probe_candidate", actor, row, {"calls": 0, "limit": 48}, 48)
	row["plan"] = probe.get("plan", {})
	if not _check_stage(probe.get("ok", false) and game.call("_assign_work", actor, actor_id, row)
			and game.call("debug_claim_owner", "build:" + a) == actor_id):
		return
	if not await _world_button(sites[0]):
		return
	if not _check_stage(state.call("blueprint_auto_dispatch_paused", a)
			and game.call("debug_claim_owner", "build:" + a) == actor_id
			and actor.get("work_building_id") == a):
		return
	actor.call("stop")
	game.call("_release_auto", actor)
	if not _check_stage(_row(_construction(), a).is_empty() and not _row(_construction(), b).is_empty()):
		return
	var cargo: Dictionary = state.call("add_cargo", actor_id, LOG, 1)
	var residents: Array = game.call("colonist_ids")
	if not cargo.get("ok", false) or _row(game.call("_haul_candidates", residents), c).is_empty():
		return
	if not await _world_button(sites[2]):
		return
	if not _check_stage(state.call("blueprint_auto_dispatch_paused", c)
			and _row(game.call("_haul_candidates", residents), c).is_empty()):
		return
	if not await _world_button(sites[0]):
		return
	_check_stage(not state.call("blueprint_auto_dispatch_paused", a)
		and not _row(_construction(), a).is_empty() and not _row(_construction(), b).is_empty()
		and state.call("blueprint_auto_dispatch_paused", c))


func _run() -> void:
	var profile := DirAccess.open("user://")
	if (not Guard.exact_native_window("uf-blueprint-auto-dispatch")
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-blueprint-auto-dispatch"])
			or profile == null or profile.dir_exists("saves") or profile.file_exists("saves")
			or profile.is_link("saves")):
		quit(2)
		return
	await _verify()
	print("UF_BLUEPRINT_AUTO_DISPATCH_WINDOW passed=%d/6" % passed)
	quit(0 if passed == 6 and _failures.is_empty() else 1)
