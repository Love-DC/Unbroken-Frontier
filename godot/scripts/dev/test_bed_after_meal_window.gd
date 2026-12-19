extends SceneTree

## Controlled beds and carried berry; real selected bed, meals and walking.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BED_AFTER_MEAL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BED_AFTER_MEAL passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-bed-after-meal.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-bed-after-meal-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const BERRY := "food.berry"


func order(tile: Vector2i, action: String) -> bool:
	var rows: Array = await open_site(tile)
	var row := row_index(rows, action)
	if row < 0:
		return false
	await click_row(row)
	return true


func place_bed(colony: Object, here: Vector2i, distance: int) -> Dictionary:
	for dir: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN,
			Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1)]:
		var tile := here + dir * distance
		if int(game.call("tile_state", tile)) != World.VISIBLE or bool(game.call("has_ground_items", tile)):
			continue
		if not bool((game.call("_plan_direct", here, tile, 600) as Dictionary).get("ok", false)):
			continue
		var placed: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_BED, tile)
		if bool(placed.get("ok", false)):
			return {"id": placed.get("id", ""), "tile": tile}
	return {}


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var other_id := str(ids[1])
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_emergency_foraging", false)
	var near := place_bed(colony, here, 2)
	var far := place_bed(colony, here, 4)
	if near.is_empty() or far.is_empty():
		finish()
		return
	var far_tile: Vector2i = far.tile
	var far_id := str(far.id)
	if not await choose_actor(actor, id):
		finish()
		return
	game.call("debug_set_energy", id, 60.0)
	var chosen := await order(far_tile, "rest_at_bed")
	if not ck(chosen and str(actor.get("work_source")) == "chosen_bed_travel"
		and actor.get("path_goal_tile") == far_tile
		and here.distance_squared_to(far_tile) > here.distance_squared_to(near.tile),
		"native click chooses a specific bed farther away than another usable bed"):
		finish()
		return
	game.call("debug_set_food", id, 10.0)
	game.call("debug_set_energy", id, 22.0)
	game.call("set_simulation_paused", false)
	for frame in 160:
		if bool(actor.get("is_resting")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var pending: Dictionary = game.get("_bed_resume_after_more_food")
	if not ck(bool(actor.get("is_resting")) and actor.call("world_tile") != far_tile
		and str(pending.get(id, "")) == far_id and str(actor.get("work_kind")) != "eat",
		"without reachable food, in-place rest pauses but retains the particular chosen bed"):
		finish()
		return
	colony.call("add_cargo", id, BERRY, 1)
	if int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) != 1:
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 900:
		if str(actor.get("work_source")) == "chosen_bed_travel":
			break
		await process_frame
	var restored: bool = float(colony.call("food_value", id)) > 30.0 \
		and (colony.call("cargo_of", id) as Dictionary).is_empty() \
		and str(actor.get("work_source")) == "chosen_bed_travel" and actor.get("path_goal_tile") == far_tile
	if not ck(restored, "the same resident really consumes exactly one berry and resumes that particular bed"):
		finish()
		return
	for frame in 800:
		if bool(actor.get("is_resting")) and actor.call("world_tile") == far_tile:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(bool(actor.get("is_resting")) and actor.call("world_tile") == far_tile,
		"the resident reaches and sleeps on the farther bed, not the nearer alternate"):
		finish()
		return
	game.call("teleport_colonist", 0, World.tile_center_world(here))
	game.call("debug_set_food", id, 90.0)
	game.call("debug_set_energy", id, 60.0)
	if not await choose_actor(actor, id):
		finish()
		return
	if not await order(far_tile, "rest_at_bed"):
		finish()
		return
	game.call("debug_set_food", id, 10.0)
	game.call("set_simulation_paused", false)
	for frame in 120:
		if str((game.get("_bed_resume_after_more_food") as Dictionary).get(id, "")) == far_id:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var paused := str((game.get("_bed_resume_after_more_food") as Dictionary).get(id, "")) == far_id
	var revised_goal := here
	for dir: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
		var tile := here + dir
		if tile == actor.call("world_tile"):
			continue
		var before_serial := int(actor.get("move_order_serial"))
		var menu: Array = await open_site(tile)
		# Blank ground issues a one-click move with no menu. Named move rows
		# still work on interactable cells; both must issue a real new order.
		if int(actor.get("move_order_serial")) == before_serial:
			var row := row_index(menu, "move_to_tile")
			if row >= 0:
				await click_row(row)
		if int(actor.get("move_order_serial")) > before_serial and actor.get("path_goal_tile") == tile:
			revised_goal = tile
			break
		hud.call("close_context_menu")
	if not paused or revised_goal == here or actor.get("path_goal_tile") != revised_goal:
		finish()
		return
	colony.call("add_cargo", id, BERRY, 1)
	game.call("set_simulation_paused", false)
	for frame in 900:
		if float(colony.call("food_value", id)) > 30.0:
			break
		await process_frame
	await frames(90)
	game.call("set_simulation_paused", true)
	ck(float(colony.call("food_value", id)) > 30.0 and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and actor.call("world_tile") == revised_goal and str(actor.get("work_source")) != "chosen_bed_travel"
		and not (game.get("_bed_resume_after_more_food") as Dictionary).has(id),
		"a newer real movement order wins and eating later cannot resurrect the previous bed choice")
	finish()
