extends SceneTree

## Official new colony, natural visible bush, actual pointer orders.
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
	print("MANUAL_BERRY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_MANUAL_BERRY passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 12 else 1)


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
	await frames(5)
	var view := root.get_visible_rect()
	var preferred := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var zoom: float = game.call("camera_zoom")
	var camera: Vector2 = game.call("camera_position")
	game.call("debug_move_camera", camera + (point(tile) - preferred) / zoom)
	await frames(5)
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-manual-berry.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-manual-berry-") \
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
	if not ck(await click_node("CreateColony", current_scene), "formal menu starts a fresh colony"):
		finish()
		return
	for _i in 250:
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
	if ids.size() < 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var actor := game.call("_colonist_by_id", id) as Node2D
	var other := game.call("_colonist_by_id", other_id) as Node2D
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	var scheduler: Object = game.get("scheduler")
	if not ck(int(settings.job_priority(id, "foraging")) > 0 and int(settings.job_priority(other_id, "foraging")) > 0,
			"formal fresh colony makes both residents eligible without changing their work settings"):
		finish()
		return
	var target := find_source(actor, other)
	if not ck(target.x != 32767 and await choose_actor(other, other_id), "visible reachable natural ripe bush and visible second resident"):
		finish()
		return
	var key := str(game.call("_berry_key", target))
	var initial := count(target, Food.FOOD_ITEM_ID)
	var rows := await open_bush(target)
	var action := row_index(rows, "priority_berry_harvest")
	if not ck(action >= 0 and row_index(rows, "mark_berry_harvest") >= 0, "selected order and ordinary marking are separate choices"):
		finish()
		return
	await click_row(action)
	if not ck(scheduler.call("owner_of", key) == other_id and str(other.get("work_source")) == "manual" and settings.berry_marks.is_empty(),
			"explicit choice claims only for clicked resident without changing marks"):
		finish()
		return
	if not ck(await choose_actor(actor, id), "player can select first resident independently"):
		finish()
		return
	rows = await open_bush(target)
	if not ck(row_index(rows, "priority_berry_harvest") < 0 and scheduler.call("owner_of", key) == other_id and count(target, Food.FOOD_ITEM_ID) == initial,
			"another resident cannot acquire the same bush"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not await choose_actor(other, other_id):
		finish()
		return
	var old_tile: Vector2i = other.call("world_tile")
	var walk := old_tile
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var nearby: Vector2i = old_tile + offset
		if nearby != target and game.call("tile_state", nearby) == World.VISIBLE \
				and bool(game.call("is_tile_walkable", nearby)):
			walk = nearby
			break
	# This is the normal movement command (UI routes the empty-ground click to it).
	if not ck(walk != old_tile and bool(game.call("command_selected_move", World.tile_center_world(walk)))
			and scheduler.call("owner_of", key) == "" and count(target, Food.FOOD_ITEM_ID) == initial,
			"manual movement cancels claim without harvesting"):
		finish()
		return
	if not await choose_actor(actor, id):
		finish()
		return
	rows = await open_bush(target)
	action = row_index(rows, "priority_berry_harvest")
	if action < 0:
		finish()
		return
	await click_row(action)
	if not ck(scheduler.call("owner_of", key) == id and str(actor.get("work_kind")) == "forage",
			"the selected resident takes the newly available task"):
		finish()
		return
	var before_count: int = int(colony.call("cargo_total", Food.FOOD_ITEM_ID))
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 480:
		if count(target, Food.FOOD_ITEM_ID) > initial:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var after := count(target, Food.FOOD_ITEM_ID)
	ck(after > initial and int(colony.call("cargo_total", Food.FOOD_ITEM_ID)) == before_count,
		"real harvesting deposits berries on the ground without cargo injection")
	ck(scheduler.call("owner_of", key) == "" and settings.berry_marks.is_empty()
		and not bool(actor.get("has_work_target")), "single action completes and releases, without enabling an automatic harvest")
	game.call("set_simulation_paused", false)
	await frames(24)
	game.call("set_simulation_paused", true)
	ck(count(target, Food.FOOD_ITEM_ID) == after and scheduler.call("owner_of", key) == "",
		"without a mark the finished order does not harvest again")
	finish()
