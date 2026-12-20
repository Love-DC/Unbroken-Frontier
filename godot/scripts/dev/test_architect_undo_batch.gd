extends "res://scripts/dev/test_architect_batch_bill.gd"

const FLOOR := "wood_floor"


func _aim(from: Vector2i) -> void:
	var world := World.tile_center_world(from)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.10, -35.0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(4)


func _screen(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func _stage_batch(mode: Object, from: Vector2i) -> bool:
	await _aim(from)
	var first := _screen(from)
	var last := _screen(from + Vector2i(2, 0))
	var start_motion := InputEventMouseMotion.new()
	start_motion.position = first
	start_motion.global_position = first
	Input.parse_input_event(start_motion)
	await process_frame
	var first_click := InputEventMouseButton.new()
	first_click.position = first
	first_click.global_position = first
	first_click.button_index = MOUSE_BUTTON_LEFT
	first_click.button_mask = MOUSE_BUTTON_MASK_LEFT
	first_click.shift_pressed = true
	first_click.pressed = true
	Input.parse_input_event(first_click)
	await process_frame
	var move := InputEventMouseMotion.new()
	move.position = last
	move.global_position = last
	move.relative = last - first
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	move.shift_pressed = true
	Input.parse_input_event(move)
	await process_frame
	var end_click := InputEventMouseButton.new()
	end_click.position = last
	end_click.global_position = last
	end_click.button_index = MOUSE_BUTTON_LEFT
	end_click.shift_pressed = true
	end_click.pressed = false
	Input.parse_input_event(end_click)
	await frames(4)
	return (mode.get("last_batch_blueprint_ids") as Array).size() == 3


func _undo_key() -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_Z
		event.physical_keycode = KEY_Z
		event.ctrl_pressed = true
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func _origin(colony: Object, start: Vector2i) -> Dictionary:
	for y in range(-4, 5):
		for x in range(-5, 3):
			var from := start + Vector2i(x, y)
			var valid := true
			for dx in 4:
				var tile := from + Vector2i(dx, 0)
				if game.call("tile_state", tile) != World.VISIBLE \
						or not (colony.call("can_place", FLOOR, tile) as Dictionary).get("ok", false):
					valid = false
					break
			if valid:
				return {"origin": from}
	return {}


func _observe(ok: bool) -> bool:
	if ok:
		passed += 1
	return ok


func _verify() -> void:
	if change_scene_to_file(MENU) != OK:
		return
	await frames(20)
	if not await menu_button("ColoniesButton") or not await menu_button("CreateColony"):
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or game.call("load_failed"):
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(40)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var spot := _origin(colony, here)
	if spot.is_empty():
		return
	var from: Vector2i = spot.origin
	var keep: Dictionary = colony.call("place_blueprint", FLOOR, from + Vector2i(3, 0))
	var kept := str(keep.get("id", ""))
	game.call("toggle_architect")
	var mode: Object = game.get("architect")
	if not _observe(not kept.is_empty() and (game.call("choose_building", FLOOR) as Dictionary).get("ok", false)):
		return
	if not await _stage_batch(mode, from):
		return
	var initial: Array = (mode.get("last_batch_blueprint_ids") as Array).duplicate()
	if not _observe(initial.size() == 3 and not initial.has(kept)
			and (game.call("architect_status") as Dictionary).get("has_undo_batch", false)):
		return
	# A focused native text control must keep Ctrl+Z out of Architect.
	var focused := LineEdit.new()
	focused.position = Vector2(40, 40)
	focused.size = Vector2(160, 32)
	root.add_child(focused)
	focused.grab_focus()
	await process_frame
	var before_focus: Array = game.call("blueprint_ids")
	var focus_acquired := root.gui_get_focus_owner() == focused
	await _undo_key()
	var kept_while_focused: bool = focus_acquired and root.gui_get_focus_owner() == focused \
			and game.call("blueprint_ids") == before_focus \
			and (mode.get("last_batch_blueprint_ids") as Array) == initial
	focused.release_focus()
	focused.queue_free()
	await process_frame
	if not _observe(kept_while_focused and root.gui_get_focus_owner() == null):
		return
	await _undo_key()
	if not _observe(game.call("blueprint_ids") == [kept]
			and (game.call("architect_status") as Dictionary).state == "placing"):
		return

	if not await _stage_batch(mode, from):
		return
	var prior: Array = game.call("blueprint_ids")
	var paid_id := str((colony.call("floor_at_tile", from) as Dictionary).get("id", ""))
	var logged: Dictionary = colony.call("deliver_material", paid_id, "wood.log", 1)
	if not logged.get("ok", false):
		return
	await _undo_key()
	if not _observe(game.call("blueprint_ids") == prior
			and colony.call("delivered_of", paid_id) == {"wood.log": 1}):
		return
	if not game.call("demolish_building", paid_id):
		return
	var replacement: Dictionary = colony.call("place_blueprint", FLOOR, from)
	var new_id := str(replacement.get("id", ""))
	var after_replace: Array = game.call("blueprint_ids")
	await _undo_key()
	if not _observe(not new_id.is_empty() and new_id != paid_id and game.call("blueprint_ids") == after_replace):
		return

	# Independent final single click: choosing and then undoing a newer site
	# must not fall back to the refused drag or disturb the replaced site.
	if not game.call("demolish_building", new_id):
		return
	var remain: Array = game.call("blueprint_ids")
	await _aim(from)
	await click(_screen(from))
	var single_placed: bool = (game.call("blueprint_ids") as Array).size() == remain.size() + 1
	await _undo_key()
	_observe(single_placed and game.call("blueprint_ids") == remain and remain.has(kept))


func run() -> void:
	var profile := DirAccess.open("user://")
	if (not Guard.exact_native_window("uf-architect-undo-batch")
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-architect-undo-batch"])
			or profile == null or profile.dir_exists("saves") or profile.file_exists("saves")
			or profile.is_link("saves")):
		quit(2)
		return
	await _verify()
	print("UF_ARCHITECT_UNDO_BATCH passed=%d/7" % passed)
	quit(0 if passed == 7 else 1)
