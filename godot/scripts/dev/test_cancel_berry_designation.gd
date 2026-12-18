extends SceneTree

## Official new colony; cancellation of one real marked bush and preservation of explicit work.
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
	print("CANCEL_BERRY_DESIGNATION %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CANCEL_BERRY_DESIGNATION passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cancel-berry-designation.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-cancel-berry-designation-") \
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
	var tile: Vector2i = find_source(actor, other)
	if not ck(tile.x != 32767 and await choose_actor(actor, id), "normal colony offers a real ripe bush and a selected picker"):
		finish()
		return
	var rows: Array = await open_bush(tile)
	var mark: int = row_index(rows, "mark_berry_harvest")
	if not ck(mark >= 0 and row_index(rows, "cancel_berry_designation") < 0,
		"unmarked real bush offers mark rather than cancel"):
		finish()
		return
	await click_row(mark)
	var settings: Object = game.get("work_settings")
	var claims: Object = game.get("scheduler")
	var claim_key: String = str(game.call("_berry_key", tile))
	rows = await open_bush(tile)
	var manual: int = row_index(rows, "priority_berry_harvest")
	if not ck(settings.berry_marks.has(tile) and manual >= 0,
		"one ordinary designation is real and can coexist with an explicit order"):
		finish()
		return
	await click_row(manual)
	rows = await open_bush(tile)
	var cancel: int = row_index(rows, "cancel_berry_designation")
	if not ck(cancel >= 0 and claims.call("owner_of", claim_key) == id
		and str(actor.get("work_source")) == "manual",
		"the cancel designation row remains available while the selected resident owns the explicit order"):
		finish()
		return
	var before: int = count(tile, Food.FOOD_ITEM_ID)
	await click_row(cancel)
	if not ck(not settings.berry_marks.has(tile) and claims.call("owner_of", claim_key) == id
		and str(actor.get("work_source")) == "manual" and count(tile, Food.FOOD_ITEM_ID) == before,
		"real cancel removes just the mark, not the named claim or the resource"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in range(480):
		if count(tile, Food.FOOD_ITEM_ID) > before:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(count(tile, Food.FOOD_ITEM_ID) > before and not settings.berry_marks.has(tile)
		and claims.call("owner_of", claim_key) == "",
		"the unchanged selected order completes once and releases its claim without recreating the mark")
	finish()
