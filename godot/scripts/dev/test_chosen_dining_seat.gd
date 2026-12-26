extends "res://scripts/dev/test_sheltered_bed_recovery.gd"

const CHAIR := "wood_chair"
const TABLE := "wood_table"
const MEAL := "food.meal"
const ACTION := "chosen_dining_food"


func _layout_near(here: Vector2i) -> Dictionary:
	for y in range(-4, 5):
		for x in range(-3, 4):
			var table := here + Vector2i(x, y)
			var far_seat := table + Vector2i(2, 0)
			var near_seat := table - Vector2i.RIGHT
			if here.distance_squared_to(far_seat) < 9 or here.distance_squared_to(near_seat) < 9:
				continue
			if game.call("tile_state", far_seat) != World.VISIBLE or game.call("tile_state", near_seat) != World.VISIBLE:
				continue
			if (colony.call("can_place", TABLE, table) as Dictionary).get("ok", false) \
					and (colony.call("can_place", CHAIR, far_seat) as Dictionary).get("ok", false) \
					and (colony.call("can_place", CHAIR, near_seat) as Dictionary).get("ok", false):
				return {"table": table, "near": near_seat, "far": far_seat}
	return {}


func _aim(world: Vector2) -> Vector2:
	game.call("debug_move_camera", world)
	await frames(5)
	var pos: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	var wanted := root.get_visible_rect().get_center() + Vector2(92.0, -35.0)
	game.call("debug_move_camera", pos + (root.get_canvas_transform() * world - wanted) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world


func _pointer(at: Vector2, which: MouseButton) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = which
		event.pressed = down
		if down:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		Input.parse_input_event(event)
		await process_frame
	await frames(4)


func _action_button() -> Button:
	return game.find_child("Action_" + ACTION, true, false) as Button


func _open_row(tile: Vector2i, chair: String) -> bool:
	var at := await _aim(World.tile_center_world(tile))
	var hit: Dictionary = game.call("world_hit_at_screen", at)
	if str(hit.get("id", "")) != chair:
		print("UF_CHOSEN_DINING_TRACE hit=0 offer=0 shown=0")
		return false
	var offer := false
	var planned: Dictionary = game.call("context_actions_for_target", hit)
	for action: Dictionary in planned.get("actions", []):
		offer = offer or action.get("id") == ACTION
	await _pointer(at, MOUSE_BUTTON_RIGHT)
	var row := _action_button()
	var shown := is_instance_valid(row) and row.is_visible_in_tree()
	print("UF_CHOSEN_DINING_TRACE hit=1 offer=%d shown=%d" % [int(offer), int(shown)])
	return shown


func _commit_row() -> bool:
	var row := _action_button()
	if not is_instance_valid(row) or not row.is_visible_in_tree() or row.disabled:
		return false
	await _pointer(row.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
	return true


func _cargo_for(resident: String) -> int:
	return int((colony.call("cargo_of", resident) as Dictionary).get("count", 0))


func verify() -> bool:
	if change_scene_to_file(MENU) != OK:
		return false
	await frames(20)
	if not press("ColoniesButton"):
		return false
	await frames(8)
	if not press("CreateColony"):
		return false
	for i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or game.call("load_failed"):
		return false
	game.call("set_simulation_paused", true)
	await frames(40)
	colony = game.call("colony_object")
	var crew := game.get_node("Colonists")
	var eater := crew.get_child(0) as Node2D
	var peer := crew.get_child(1) as Node2D
	var id := str(eater.get("stable_id"))
	var other := str(peer.get("stable_id"))
	var here: Vector2i = eater.call("world_tile")
	var layout := _layout_near(here)
	if layout.is_empty():
		return false
	var far_site: Vector2i = layout.far
	var near_site: Vector2i = layout.near
	var table := place(TABLE, layout.table)
	var far_chair := place(CHAIR, far_site)
	var near_chair := place(CHAIR, near_site)
	var added: Dictionary = colony.call("add_cargo", id, MEAL, 2)
	game.get_node("HUD").call("dismiss_guide")
	game.call("clear_resident_selection")
	if not (game.call("selected_colonist_ids") as Array).is_empty():
		return false
	var actor_point: Vector2 = await _aim(eater.global_position)
	await _pointer(actor_point, MOUSE_BUTTON_LEFT)
	if game.call("selected_colonist_ids") != [id]:
		return false
	game.call("debug_set_food", id, 55.0)
	var scheduler: Object = game.get("scheduler")
	var key_far := "eat:chair:" + far_chair
	if not check(not table.is_empty() and not near_chair.is_empty() and not far_chair.is_empty()
			and added.get("ok", false) and bool(scheduler.call("claim", key_far, other)),
			"controlled table, two chairs, and real carried food"):
		return false
	var occupied_offer := await _open_row(far_site, far_chair)
	game.get_node("HUD").call("close_context_menu")
	scheduler.call("release", key_far, other)
	if not check(not occupied_offer and await _open_row(far_site, far_chair),
			"a reserved seat has no offer but the released seat does"):
		return false
	if not await _commit_row():
		return false
	if not check(game.call("debug_claim_owner", key_far) == id
			and _cargo_for(id) == 2 and eater.call("world_tile") != far_site,
			"reserves the exact chosen seat without eating before travel"):
		return false
	game.call("set_simulation_paused", false)
	for i in 600:
		if _cargo_for(id) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(_cargo_for(id) == 1 and eater.call("world_tile") == far_site
			and float(colony.call("food_value", id)) > 85.0,
			"the designated actor eats exactly one actual meal at the chosen chair"):
		return false
	if not await _open_row(near_site, near_chair):
		return false
	if not await _commit_row():
		return false
	var key_near := "eat:chair:" + near_chair
	if not check(game.call("debug_claim_owner", key_near) == id
			and colony.call("remove_building", near_chair), "second order loses its original exact chair"):
		return false
	var replacement := place(CHAIR, near_site)
	if replacement.is_empty() or replacement == near_chair:
		return false
	game.call("set_simulation_paused", false)
	for i in 600:
		if game.call("debug_claim_owner", key_near) == "":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return check(game.call("debug_claim_owner", key_near) == "" and _cargo_for(id) == 1,
		"same-tile replacement releases the old order without consuming the carried meal")


func run() -> void:
	var isolated := Guard.exact_native_window("uf-chosen-dining-seat") if OS.get_name() == "Windows" \
		else Guard.exact_home("uf-chosen-dining-seat-") != ""
	if (OS.get_cmdline_user_args() != PackedStringArray(["--uf-chosen-dining-seat"])
			or not isolated or DirAccess.dir_exists_absolute("user://saves")):
		quit(2)
		return
	var ok := await verify()
	print("UF_CHOSEN_DINING_SEAT passed=%d/6" % checks)
	quit(0 if ok and checks == 6 else 1)
