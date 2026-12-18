extends SceneTree

## Official new colony and actual pointer orders; appetite and cargo are controlled fixtures.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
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
	print("CARRIED_MEAL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CARRIED_MEAL passed=%d total=%d" % [passed, total])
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


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT) -> void:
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
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_resident(actor: Node2D) -> Array:
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-carried-meal.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-carried-meal-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func held_meal_count(colony: Object, id: String) -> int:
	var cargo: Dictionary = colony.call("cargo_of", id)
	return int(cargo.get("count", 0)) if str(cargo.get("item_type_id", "")) == Food.MEAL_ITEM_ID else 0


# Controlled test setup: issue existing automatic civilian work on a real tree.
func stage_auto_chop(actor: Node2D, id: String) -> String:
	game.call("_detach_auto", actor, "controlled initial fixture")
	actor.call("stop")
	var fog: Object = game.get("fog")
	for tile_key in fog.state.visible_keys():
		var tile: Vector2i = World.tile_from_key(tile_key)
		var offer: Dictionary = game.call("_tree_chop_offer", tile)
		if offer.has("error") or offer.is_empty():
			continue
		var claim: String = str(offer.key)
		var sample := {"key": claim, "job": "chopping", "work_kind": "chop",
			"tile": tile, "plan": offer.plan}
		if bool(game.call("_assign_work", actor, id, sample)):
			return claim
	return ""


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
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id: String = str(ids[0])
	var other: String = str(ids[1])
	var actor := game.call("_colonist_by_id", id) as Node2D
	var colony: Object = game.call("colony_object")
	var added: Dictionary = colony.call("add_cargo", id, Food.MEAL_ITEM_ID, 1)
	game.call("_sync_cargo_visuals")
	game.call("debug_set_food", id, Food.MAX_FOOD)
	if not ck(bool(added.get("ok", false)) and await choose_actor(actor, id), "controlled cargo on the pointer-selected resident only"):
		finish()
		return
	var old_claim: String = stage_auto_chop(actor, id)
	var scheduler: Object = game.get("scheduler")
	var at: Vector2 = root.get_canvas_transform() * actor.global_position
	var full_hit: Dictionary = game.call("world_hit_at_screen", at)
	var full_payload: Dictionary = game.call("context_actions_for_target", full_hit)
	if not ck(full_hit.get("kind") == "colonist" and full_hit.get("id") == id
		and row_index(full_payload.get("actions", []), "eat_carried_meal") < 0
		and not old_claim.is_empty() and str(scheduler.call("owner_of", old_claim)) == id
		and held_meal_count(colony, id) == 1,
		"full resident has no meal offer and keeps its controlled automatic chop"):
		finish()
		return
	game.call("debug_set_food", id, 75.0)
	var offer: Dictionary = game.call("_carried_meal_offer", id)
	var selection: Array = game.call("selected_colonist_ids")
	var idle: bool = not bool(actor.get("has_move_target")) and not bool(actor.get("has_work_target")) \
		and not (game.get("_auto_assignments") as Dictionary).has(id) \
		and not (game.get("_manual_claims") as Dictionary).has(id)
	var clear_path: bool = game.call("tile_state", actor.call("world_tile")) == World.VISIBLE
	var choices: Array = await open_resident(actor)
	var row: int = row_index(choices, "eat_carried_meal")
	print("UF_CARRIED_MEAL_OFFER selected=%d idle=%d visible=%d eligible=%d menu=%d" %
		[int(selection.size() == 1 and str(selection[0]) == id), int(idle), int(clear_path),
			int(not offer.is_empty()), int(row >= 0)])
	if not ck(row >= 0 and not bool(colony.call("should_seek_food", id)),
		"pointer menu offers eating before automatic hunger"):
		finish()
		return
	await click_row(row)
	var target: Dictionary = (game.call("food_state", id) as Dictionary).get("target", {})
	if not ck(not str(target.get("offered_cargo_id", "")).is_empty()
		and (game.call("food_state", other) as Dictionary).get("target", {}).is_empty()
		and held_meal_count(colony, id) == 1
		and str(scheduler.call("owner_of", old_claim)).is_empty()
		and str(scheduler.call("owner_of", "eat:carried:" + id)) == id
		and is_equal_approx(float(colony.call("food_value", id)), 75.0),
		"click releases automatic chop and commits chosen resident eating without instant consumption"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in range(300):
		if held_meal_count(colony, id) == 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(held_meal_count(colony, id) == 0
		and is_equal_approx(float(colony.call("food_value", id)), Food.MAX_FOOD)
		and (game.call("food_state", id) as Dictionary).get("target", {}).is_empty()
		and (game.call("food_state", other) as Dictionary).get("target", {}).is_empty(),
		"one portion actually consumed once, capped at fullness; other resident never receives it")
	finish()
