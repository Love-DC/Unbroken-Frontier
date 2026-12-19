extends "res://scripts/dev/test_architect_batch_bill.gd"

const FLOOR := "wood_floor"


func _stage_batch(mode: Object, from: Vector2i) -> bool:
	if not bool(mode.call("begin_drag", from)):
		return false
	var result: Dictionary = mode.call("finish_drag", from + Vector2i(2, 0))
	return int(result.get("placed", 0)) == 3


func _undo_key() -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_Z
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
	if not _stage_batch(mode, from):
		return
	var initial: Array = (mode.get("last_batch_blueprint_ids") as Array).duplicate()
	if not _observe(initial.size() == 3 and not initial.has(kept)
			and (game.call("architect_status") as Dictionary).get("has_undo_batch", false)):
		return
	await _undo_key()
	if not _observe(game.call("blueprint_ids") == [kept]
			and (game.call("architect_status") as Dictionary).state == "placing"):
		return

	if not _stage_batch(mode, from):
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
	var pos: Vector2 = game.get_viewport().get_canvas_transform() * World.tile_center_world(from)
	await click(pos)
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
	print("UF_ARCHITECT_UNDO_BATCH passed=%d/6" % passed)
	quit(0 if passed == 6 else 1)
