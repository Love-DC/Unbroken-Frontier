extends SceneTree

## Official new colony; cancellation of one real marked bush and preservation of explicit work.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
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
	print("NAMED_WILD_BERRY_RESCUE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_WILD_BERRY_RESCUE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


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


func count(tile: Vector2i, item: String) -> int:
	return int(game.call("ground_item_count", tile, item))


func find_source(actor: Object, other: Object) -> Vector2i:
	var fog: Object = game.get("fog")
	var here: Vector2i = actor.call("world_tile")
	for key_v in fog.state.visible_keys():
		var tile := World.tile_from_key(key_v)
		var info: Dictionary = game.call("_forage_info", tile)
		if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0:
			continue
		if bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)) \
				and bool((game.call("_plan_adjacent", other.call("world_tile"), tile, 4, 2000) as Dictionary).get("ok", false)):
			return tile
	return Vector2i(32767, 32767)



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


func open_bush(tile: Vector2i) -> Array:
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-wild-berry-rescue.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-wild-berry-rescue-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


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
	var actor := game.call("_colonist_by_id", id) as Node2D
	var other := game.call("_colonist_by_id", str(ids[1])) as Node2D

	var colony: Object = game.call("colony_object")
	# Isolated eligibility fixture: the bush and all resources are natural.
	# Do not wait hours to put this one test actor at the existing seek limit.
	colony.call("set_food_value", id, Food.SEEK_THRESHOLD - 1.0)
	var other_id := str(other.get("stable_id"))
	for worker in [actor, other]:
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("set_work_priority", str(worker.get("stable_id")), "foraging", 0)
	if not (colony.call("storage_ids") as Array).is_empty() or not await choose_actor(actor, id):
		finish()
		return
	var fog: Object = game.get("fog")
	var tile := Vector2i(32767, 32767)
	var live_row: int = -1
	for cell in fog.state.visible_keys():
		var candidate := World.tile_from_key(cell)
		if (game.call("_named_wild_berry_rescue_offer", candidate) as Dictionary).is_empty():
			continue
		var rows: Array = await open_bush(candidate)
		live_row = row_index(rows, "named_wild_berry_rescue")
		if live_row >= 0:
			tile = candidate
			break
	if live_row < 0:
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var claim := str(game.call("_berry_key", tile))
	var before := float(colony.call("food_value", id))
	game.call("select_colonist", 1)
	var changed := str(game.call("selected_colonist_id")) == other_id
	await click_row(live_row)
	if not ck(changed and str(scheduler.call("owner_of", claim)).is_empty() and count(tile, Food.FOOD_ITEM_ID) == 0,
		"the old rescue menu cannot switch to another resident or debit the bush"):
		finish()
		return
	if not await choose_actor(actor, id):
		finish()
		return
	# Keep an existing standing harvest mark; this direct rescue may use the
	# mature crop without removing or converting a separate designation.
	game.call("mark_berry_rect", tile, tile, false)
	var rows: Array = await open_bush(tile)
	live_row = row_index(rows, "named_wild_berry_rescue")
	if live_row < 0:
		finish()
		return
	await click_row(live_row)
	var settings: Object = game.get("work_settings")
	if not ck(str(scheduler.call("owner_of", claim)) == id and actor.get("work_kind") == "emergency_forage"
		and actor.get("work_tile") == tile and (settings.get("berry_marks") as Dictionary).has(tile)
		and count(tile, Food.FOOD_ITEM_ID) == 0,
		"one real click orders the exact resident to the original marked wild bush, with no premature food"):
		finish()
		return
	var previous := float((game.call("plant_info", tile) as Dictionary).get("biomass", 0.0))
	game.call("set_simulation_paused", false)
	var harvested := false
	var ate := false
	for elapsed in range(900):
		var biomass := float((game.call("plant_info", tile) as Dictionary).get("biomass", 0.0))
		if count(tile, Food.FOOD_ITEM_ID) == 1 and biomass < previous:
			harvested = true
		if harvested and count(tile, Food.FOOD_ITEM_ID) == 0 and float(colony.call("food_value", id)) > before:
			ate = true
			break
		previous = biomass
		await process_frame
	game.call("set_simulation_paused", true)
	ck(harvested, "actual biomass fell and a real single berry materialized on the original cell")
	ck(ate and count(tile, Food.FOOD_ITEM_ID) == 0 and actor.get("work_kind") != "emergency_forage"
		and not bool(colony.call("should_seek_food", id)) and (settings.get("berry_marks") as Dictionary).has(tile)
		and str(scheduler.call("owner_of", claim)).is_empty(),
		"that same resident ate real food and recovered satiety; standing harvest mark is preserved")
	finish()
