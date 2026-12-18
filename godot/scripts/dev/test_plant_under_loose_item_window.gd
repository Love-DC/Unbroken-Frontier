extends SceneTree

## Controlled two plots, one carried berry and unrelated existing ground goods.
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
	print("PLANT_UNDER_LOOSE_ITEM %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PLANT_UNDER_LOOSE_ITEM passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-plant-under-loose-item.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-plant-under-loose-item-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plant := preload("res://scripts/world/plant_types.gd")
const BERRY := "food.berry"
const MEAL := "food.meal"
const SOW := "sow_berry"
const FETCH := "fetch_seed_and_sow"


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
	var plots: Array[Vector2i] = []
	for offset in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2),
			Vector2i(3, 1), Vector2i(-3, -1), Vector2i(1, 3), Vector2i(-1, -3)]:
		var test_tile: Vector2i = here + offset
		if bool(game.call("_plantable_farm_tile", test_tile)) and not bool(game.call("has_ground_items", test_tile)) \
				and game.call("_colonist_on_tile", test_tile) == null \
				and bool(game.call("_plan_adjacent", here, test_tile, 4, 1024).get("ok", false)):
			plots.append(test_tile)
		if plots.size() == 2:
			break
	if plots.size() != 2 or not bool(colony.call("add_cargo", id, BERRY, 1).get("ok", false)):
		finish()
		return
	var first := plots[0]
	var second := plots[1]
	if not bool(game.call("_add_ground_items", first, MEAL, 1).get("ok", false)) \
			or not bool(game.call("_add_ground_items", second, MEAL, 1).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", str(resident), 95.0)
	game.call("set_sowing_paused", true)
	if not await choose_actor(actor, id):
		finish()
		return
	var rows := await open_site(first)
	var hit: Dictionary = game.get("_context_target")
	if not ck(hit.get("kind", "") == "item" and row_index(rows, SOW) < 0
		and row_index(rows, FETCH) < 0 and bool(game.call("_plantable_farm_tile", first)),
		"an ordinary item-hit tile remains untouched without a farm designation"):
		finish()
		return
	hud.call("close_context_menu")
	if int(game.call("mark_farm_rect", first, first, false)) != 1:
		finish()
		return
	rows = await open_site(first)
	hit = game.get("_context_target")
	var row := row_index(rows, SOW)
	var invisible: Dictionary = game.call("context_actions_for_target", {"kind": "item", "tile": first, "visible": false})
	if not ck(row >= 0 and hit.get("kind", "") == "item" and (invisible.get("actions", []) as Array).is_empty(),
		"the visible marked item hit exposes planting while hidden-context inspection does not expose it"):
		finish()
		return
	await click_row(row)
	var key: String = game.call("_sow_key", first)
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", key)) == id and str(actor.get("work_kind")) == "sow"
		and int(colony.call("cargo_of", id).get("count", 0)) == 1
		and int(game.call("ground_item_count", first, MEAL)) == 1,
		"the actual item-menu action walks the selected resident without instantly moving their seed or the meal"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(game.call("plant_cell_anywhere", first).get("species", -1)) == Plant.BERRY_BUSH
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and int(game.call("ground_item_count", first, MEAL)) == 1
		and str(scheduler.call("owner_of", key)).is_empty(),
		"the same worker really sows one carried seed and leaves the existing meal in its original tile"):
		finish()
		return
	var actor_tile: Vector2i = actor.call("world_tile")
	var source := actor_tile
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var p: Vector2i = actor_tile + offset
		if p == first or p == second or not bool(game.call("is_tile_walkable", p)) \
				or int(game.call("tile_state", p)) != World.VISIBLE \
				or not bool(game.call("_plan_adjacent", actor_tile, p, 4, 1024).get("ok", false)):
			continue
		if not bool(game.call("_plan_adjacent", actor_tile, second, 4, 1024).get("ok", false)):
			continue
		source = p
		break
	if source == actor_tile or not bool(game.call("_add_ground_items", source, BERRY, 1).get("ok", false)) \
			or int(game.call("mark_farm_rect", second, second, false)) != 1:
		finish()
		return
	rows = await open_site(second)
	hit = game.get("_context_target")
	ck(row_index(rows, FETCH) >= 0 and row_index(rows, SOW) < 0 and hit.get("kind", "") == "item"
		and int(game.call("ground_item_count", second, MEAL)) == 1
		and int(game.call("ground_item_count", source, BERRY)) == 1,
		"the second marked item hit offers the existing fetch-and-sow route without moving either stack")
	finish()
