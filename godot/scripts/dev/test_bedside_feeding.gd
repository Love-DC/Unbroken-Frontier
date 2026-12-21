extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Items := preload("res://scripts/world/item_types.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "feed_bed_patient"
var game: Node
var passed := 0
var bed_target_mode := false


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	var expected := 5 if bed_target_mode else 4
	print("UF_BEDSIDE_FEEDING passed=%d total=%d" % [passed, expected])
	quit(0 if passed == expected else 1)


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}



func menu(patient: Node2D) -> Dictionary:
	return game.call("context_actions_at_screen", root.get_canvas_transform() * patient.global_position)


func offers_feed(context: Dictionary) -> bool:
	for row: Dictionary in context.get("actions", []):
		if row.id == ACTION:
			return true
	return false


func pointer_click(pos: Vector2, button: MouseButton) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = button
		event.button_mask = (MOUSE_BUTTON_MASK_RIGHT if button == MOUSE_BUTTON_RIGHT else MOUSE_BUTTON_MASK_LEFT) if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func run() -> void:
	bed_target_mode = OS.get_cmdline_user_args() == PackedStringArray(["--uf-feed-from-bed"])
	if bed_target_mode and not Guard.exact_native_window("uf-bedside-feeding"):
		quit(2)
		return
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-bedside-feeding-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _i in 100:
		await process_frame
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var patient := str(ids[0])
	var helper_id := str(ids[1])
	var recipient: Node2D = game.call("_colonist_by_id", patient)
	var helper_actor: Node2D = game.call("_colonist_by_id", helper_id)
	var here: Vector2i = recipient.call("world_tile")
	var colony: Object = game.call("colony_object")
	var bed := nearest_building(colony, Buildings.TYPE_WOOD_BED, here, Vector2i.RIGHT)
	if bed.is_empty():
		finish()
		return
	var site := str(bed.id)
	var tile: Vector2i = bed.tile
	game.call("teleport_colonist", 0, World.tile_center_world(tile))
	game.call("teleport_colonist", 1, World.tile_center_world(tile + (Vector2i.RIGHT if bed_target_mode else Vector2i.DOWN)))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	var injured: float = game.call("apply_colonist_damage", patient, 40.0)
	game.call("debug_set_food", patient, 60.0)
	if injured <= 0.0 or not bool(game.call("_command_selected_rest_at_bed", site, true)):
		finish()
		return
	var recovery_source := str(recipient.get("work_source"))
	var before_hp := float(colony.call("health_value", patient))
	var before_food := float(colony.call("food_value", patient))
	var patient_bag: Dictionary = colony.call("cargo_of", patient)
	game.call("select_colonist", 1)
	helper_actor.call("stop")
	game.call("_release_auto", helper_actor)
	game.call("debug_move_camera", recipient.global_position)
	for _i in 12:
		await process_frame
	var log_item := Items.ID_WOOD_LOG
	var berry := Food.FOOD_ITEM_ID
	if not bool((colony.call("add_cargo", helper_id, log_item, 1) as Dictionary).get("ok", false)):
		finish()
		return
	if bool(recipient.get("is_resting")) and before_hp < 100.0 and not offers_feed(menu(recipient)):
		passed += 1
	colony.call("remove_cargo", helper_id, 1)
	colony.call("add_cargo", helper_id, berry, 2)
	if not offers_feed(menu(recipient)):
		finish()
		return
	colony.call("remove_cargo", helper_id, 2)
	colony.call("add_cargo", helper_id, berry, 2)
	var new_bag: Dictionary = colony.call("cargo_of", helper_id)
	var stale: Dictionary = game.call("execute_context_action", ACTION)
	if not stale.get("ok", false) and colony.call("cargo_of", helper_id) == new_bag \
			and float(colony.call("food_value", patient)) == before_food:
		passed += 1
	var dispatched := false
	if bed_target_mode:
		var hud: Node = game.get_node("HUD")
		var point := root.get_canvas_transform() * World.tile_center_world(tile + Vector2i.DOWN)
		var hit: Dictionary = game.call("world_hit_at_screen", point)
		if str(hit.get("kind", "")) != "building" or str(hit.get("id", "")) != site:
			finish()
			return
		hud.call("close_context_menu")
		await pointer_click(point, MOUSE_BUTTON_RIGHT)
		var rows: Array = hud.call("context_menu_actions")
		var found := -1
		for i in rows.size():
			if str(rows[i].get("id", "")) == ACTION:
				found = i
				break
		if found < 0:
			finish()
			return
		passed += 1
		var rect: Rect2 = hud.call("context_menu_row_rect", found)
		if not rect.has_area() or not root.get_visible_rect().has_point(rect.get_center()):
			finish()
			return
		await pointer_click(rect.get_center(), MOUSE_BUTTON_LEFT)
		dispatched = true
	else:
		if not offers_feed(menu(recipient)):
			finish()
			return
		dispatched = bool((game.call("execute_context_action", ACTION) as Dictionary).get("ok", false))
	var remains: Dictionary = colony.call("cargo_of", helper_id)
	if dispatched and int(remains.get("count", 0)) == 1 \
			and remains.get("cargo_id") == new_bag.get("cargo_id") \
			and is_equal_approx(float(colony.call("food_value", patient)), minf(Food.MAX_FOOD, before_food + Food.restore_for(berry))) \
			and colony.call("cargo_of", patient) == patient_bag \
			and float(colony.call("health_value", patient)) == before_hp and bool(recipient.get("is_resting")) \
			and str(recipient.get("work_source")) == recovery_source and recipient.call("world_tile") == tile:
		passed += 1
	game.call("_tick_food_state", 60.0)
	game.call("_tick_energy", 60.0)
	if float(colony.call("health_value", patient)) > before_hp and bool(recipient.get("is_resting")) \
			and str(recipient.get("work_source")) == recovery_source and recipient.call("world_tile") == tile:
		passed += 1
	finish()
