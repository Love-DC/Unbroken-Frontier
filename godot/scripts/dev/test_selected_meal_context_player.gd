extends SceneTree

## Controlled mature stove; natural berries and all stove orders use real mouse.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
const Food := preload("res://scripts/world/food_config.gd")
const NONE := Vector2i(32767, 32767)

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("PERSONAL_COOK_UI %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_PERSONAL_COOK_UI passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 15 else 1)

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))

func drag_tile(tile: Vector2i, other: Vector2i = Vector2i(32767, 32767)) -> void:
	var at := point(World.tile_center_world(tile))
	await motion(at, at)
	var down := InputEventMouseButton.new()
	down.position = at
	down.global_position = at
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	root.push_input(down, true)
	await frames(3)
	var up := down.duplicate() as InputEventMouseButton
	if other != Vector2i(32767, 32767):
		var finish_at := point(World.tile_center_world(other))
		await motion(finish_at, at, true)
		up.position = finish_at
		up.global_position = finish_at
	up.pressed = false
	up.button_mask = 0
	root.push_input(up, true)
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(3)

static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

func visible_action_point(tile: Vector2i) -> Vector2:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(5)
	var view := root.get_visible_rect()
	var preferred := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var zoom: float = game.call("camera_zoom")
	var camera: Vector2 = game.call("camera_position")
	game.call("debug_move_camera", camera + (point(World.tile_center_world(tile)) - preferred) / zoom)
	await frames(5)
	return point(World.tile_center_world(tile))


func choose_context(tile: Vector2i, action: String) -> bool:
	await click(await visible_action_point(tile), MOUSE_BUTTON_RIGHT)
	var row := menu_action(action)
	if row == null or row.disabled:
		return false
	await click(row.get_global_rect().get_center())
	return true


func natural_target(actor: Node2D, is_tree: bool) -> Vector2i:
	var here: Vector2i = actor.call("world_tile")
	var candidates: Array[Vector2i] = []
	if is_tree:
		for tile: Vector2i in game.call("debug_active_tree_tiles"):
			candidates.append(tile)
	else:
		var fog: Object = game.get("fog")
		for key_v in fog.state.visible_keys():
			candidates.append(World.tile_from_key(key_v))
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var d1 := here.distance_squared_to(a)
		var d2 := here.distance_squared_to(b)
		return d1 < d2 if d1 != d2 else (a.y < b.y if a.y != b.y else a.x < b.x))
	for tile in candidates:
		if game.call("tile_state", tile) != World.VISIBLE or here.distance_squared_to(tile) > 100:
			continue
		var data: Dictionary = game.call("tree_info", tile) if is_tree else game.call("_forage_info", tile)
		if not bool(data.get("mature", false)) or bool(data.get("corrupted", false)):
			continue
		if not bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)):
			continue
		var p := await visible_action_point(tile)
		var hit: Dictionary = game.call("world_hit_at_screen", p)
		if str(hit.get("kind", "")) == ("tree" if is_tree else "plant"):
			return tile
	return NONE


static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func choose_zone() -> bool:
	await key(KEY_B)
	for name in ["Category_zones", "MarkStockpile"]:
		var row: Button = null
		for _i in 50:
			row = hud.find_child(name, true, false) as Button
			if row != null and row.is_visible_in_tree() and not row.disabled:
				break
			await process_frame
		if row == null or not row.is_visible_in_tree() or row.disabled:
			return false
		await click(row.get_global_rect().get_center())
	return true

func select_actor(actor: Node2D, id: String) -> bool:
	await reselect(actor)
	return game.call("selected_colonist_ids") == [id]

func open_at(tile: Vector2i) -> void:
	await click(await visible_action_point(tile), MOUSE_BUTTON_RIGHT)

func claims() -> Dictionary:
	return game.call("work_claims")

func fruit(tile: Vector2i) -> int:
	return int(game.call("ground_item_count", tile, Food.FOOD_ITEM_ID))

func meals(at: Vector2i) -> int:
	var count := 0
	for tile: Vector2i in game.call("_production_output_cells", at):
		count += int(game.call("ground_item_count", tile, Food.MEAL_ITEM_ID))
	return count

func until(predicate: Callable, budget: int) -> bool:
	game.call("set_simulation_paused", false)
	for _i in budget:
		if bool(predicate.call()):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return bool(predicate.call())

func stage_stove(source: Vector2i) -> Dictionary:
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var tile := source + Vector2i(dx, dy)
			var distance := source.distance_squared_to(tile)
			if distance < 9 or distance > 36 or not bool(game.call("_stockpile_ground", tile)):
				continue
			if not bool((game.call("_plan_direct", source, tile + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
				continue
			var real: Dictionary = game.call("place_building", "wood_cookstove", tile)
			if bool(real.get("ok", false)):
				return {"id": str(real.id), "tile": tile}
	return {}

func cancel_by_mouse(actor: Node2D) -> bool:
	var here: Vector2i = actor.call("world_tile")
	for offset in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2)]:
		var tile: Vector2i = here + offset
		var at := await visible_action_point(tile)
		var hit: Dictionary = game.call("world_hit_at_screen", at)
		if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)) \
				or bool(game.call("_world_pointer_blocks_selection", at)) \
				or not bool((game.call("_plan_direct", here, tile, 2000) as Dictionary).get("ok", false)):
			continue
		await click(at, MOUSE_BUTTON_RIGHT)
		return actor.get("path_goal_tile") == tile
	return false

func run() -> void:
	if not exact_native_window("uf-personal-cook-ui") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "formal menu fresh new slot"):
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
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(115)
	var start := hud.find_child("GuideStartButton", true, false) as Button
	if start != null and start.is_visible_in_tree():
		await click(start.get_global_rect().get_center())
	var a := game.get_node("Colonists").get_child(0) as Node2D
	var b := game.get_node("Colonists").get_child(1) as Node2D
	var aid := str(a.get("stable_id"))
	var bid := str(b.get("stable_id"))
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	var profiles: Dictionary = (settings.profiles as Dictionary).duplicate(true)
	var source := await natural_target(a, false)
	if not check(source != NONE and fruit(source) == 0 and bool(game.call("_stockpile_ground", source)),
			"visible natural ripe bush; no prepared ingredient"):
		finish()
		return
	var setup := stage_stove(source)
	if not check(not setup.is_empty(), "controlled setup only: one finished stove"):
		finish()
		return
	var id := str(setup.id)
	var at: Vector2i = setup.tile
	var interact: Vector2i = colony.call("building_interact_tile", id)
	var order := "produce:" + id
	var forage := "forage:%d,%d" % [source.x, source.y]
	var ledger: Array = (colony.call("production_report_as_array") as Array).duplicate(true)
	var before := meals(interact)
	if not await select_actor(a, aid):
		finish()
		return
	await open_at(at)
	if not check(menu_action("selected_meal") == null
			and (hud.call("context_menu_notes") as Array).has(tr("No reachable berries for personal cooking"))
			and not claims().has(order), "mouse stove menu reports missing ingredient"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not check(await choose_context(source, "priority_berry_harvest") and claims().get(forage) == aid,
			"real A harvest order"):
		finish()
		return
	game.call("set_player_simulation_speed", 3.0)
	var ready := await until(func() -> bool: return fruit(source) > 0 and not claims().has(forage), 500)
	var available := fruit(source)
	if not check(ready and available > 0 and (colony.call("cargo_of", aid) as Dictionary).is_empty(),
			"real harvest gives ground berries"):
		finish()
		return
	await visible_action_point(source)
	if not await choose_zone():
		finish()
		return
	await drag_tile(source)
	if not check(settings.stockpile_tiles.has(source) and fruit(source) == available
			and (colony.call("storage_ids") as Array).is_empty(), "real mouse drag marks original berries without pantry"):
		finish()
		return
	if not await select_actor(a, aid):
		finish()
		return
	await open_at(at)
	var row := menu_action("selected_meal")
	if not check(row != null and row.text == tr("Cook 1 meal with %s") % aid and not claims().has(order),
			"named A visible before any claim"):
		finish()
		return
	await click(row.get_global_rect().get_center())
	if not check(claims().get(order) == aid and game.call("toast_text") == tr("%s will cook 1 meal") % aid
			and colony.call("production_report_as_array") == ledger, "mouse click assigns A alone with visible confirmation"):
		finish()
		return
	if not await select_actor(b, bid):
		finish()
		return
	await open_at(at)
	if not check(menu_action("selected_meal") == null and claims().get(order) == aid
			and (hud.call("context_menu_notes") as Array).has(tr("%s has a personal cooking order here") % aid),
			"B cannot take A's assignment in the real context menu"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not await select_actor(a, aid):
		finish()
		return
	var fetched := await until(func() -> bool:
		var held: Dictionary = colony.call("cargo_of", aid)
		return held.get("item_type_id", "") == Food.FOOD_ITEM_ID and int(held.get("count", 0)) == 1,
		500)
	var retained: Dictionary = colony.call("cargo_of", aid)
	if not check(fetched and not str(retained.get("cargo_id", "")).is_empty()
			and fruit(source) == available - 1 and meals(interact) == before
			and (colony.call("cargo_of", bid) as Dictionary).is_empty(), "A physically fetches from ground zone"):
		finish()
		return
	if not check(await cancel_by_mouse(a) and not claims().has(order) and colony.call("cargo_of", aid) == retained
			and meals(interact) == before and colony.call("production_report_as_array") == ledger,
			"ordinary RMB movement cancels and preserves exact held input"):
		finish()
		return
	var stopped := await until(func() -> bool: return not bool(a.get("has_move_target")), 180)
	if not check(stopped and not claims().has(order) and colony.call("cargo_of", aid) == retained
			and (colony.call("cargo_of", bid) as Dictionary).is_empty() and meals(interact) == before,
			"normal ticks never hand off cancelled work to B"):
		finish()
		return
	if not check(await select_actor(a, aid) and await choose_context(at, "selected_meal")
			and claims().get(order) == aid, "new explicit UI order returns work only to A"):
		finish()
		return
	var cooked := await until(func() -> bool: return meals(interact) == before + 1, 700)
	check(cooked and (colony.call("cargo_of", aid) as Dictionary).is_empty()
		and (colony.call("cargo_of", bid) as Dictionary).is_empty() and not claims().has(order)
		and fruit(source) == available - 1 and colony.call("production_report_as_array") == ledger
		and settings.profiles == profiles, "one legal cooked output; unchanged shared ledger and work policy")
	finish()
