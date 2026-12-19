extends SceneTree

## Observe actual naturally aged animals and their native context menu.
## The fixture never hunts, changes age, or writes position/inventory.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Fauna := preload("res://scripts/world/fauna_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const YOUNG := "幼年野生动物。成年后才能狩猎。"
const CHOOSE := "成年野生动物。先选一名居民再狩猎。"
const ADULT := "成年野生动物"
const NO_TILE := Vector2i(21474, 21474)
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for i in n:
		await process_frame


func ck(ok: bool) -> bool:
	total += 1
	passed += int(ok)
	print("WILDLIFE_MENU %s gate=%d" % ["PASS" if ok else "FAIL", total])
	return ok


func finish() -> void:
	print("UF_WILDLIFE_MENU passed=%d total=%d" % [passed, total])
	quit(0 if passed == 4 and total == 4 else 1)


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


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world



func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-wildlife-menu.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-wildlife-menu-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func find_live(mature: bool, need_route: bool = false) -> Vector2i:
	var fog: Object = game.get("fog")
	for key in fog.state.visible_keys():
		var tile := World.tile_from_key(key)
		var observed: Dictionary = game.call("fauna_info", tile)
		var painted := str(game.call("rendered_fauna_kind", tile))
		if painted not in ["unknown", "none"] and not painted.begins_with("dim_") \
				and bool(observed.get("present", false)) and int(observed.get("species", 0)) == Fauna.HERBIVORE \
				and bool(observed.get("mature", false)) == mature \
				and not is_instance_valid(game.call("_colonist_on_tile", tile)) \
				and (not need_route or not (game.call("_wild_hunt_offer", tile) as Dictionary).is_empty()):
			return tile
	return NO_TILE


func open_tile(tile: Vector2i) -> Array:
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_notes")


## Verify that closing the animal note and clicking a nearby empty tile
## still issues an ordinary movement order. Simulation stays paused.
func can_still_move(actor: Node2D) -> bool:
	var here: Vector2i = actor.call("world_tile")
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		var tile := here + offset
		if int(game.call("tile_state", tile)) != World.VISIBLE or not bool(game.call("is_tile_walkable", tile)):
			continue
		var spot := await screen_site(tile)
		var payload: Dictionary = game.call("context_actions_at_screen", spot)
		if payload.get("target", {}).get("kind", "") != "tile" or payload.get("visible_wildlife_note", false) \
				or not (payload.get("actions", []) as Array).is_empty():
			continue
		await mouse(spot, MOUSE_BUTTON_RIGHT)
		var moved := bool(actor.get("has_move_target"))
		actor.call("stop")
		return moved
	return false


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(22)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("fauna_info"):
			break
		await process_frame
	game = current_scene
	if not is_instance_valid(game) or not game.has_method("fauna_info") \
			or bool(game.call("load_failed")) or float(game.get("simulation_scale")) != 1.0:
		finish()
		return
	hud = game.get_node("HUD")
	await frames(85)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("colonist_ids")
	if ids.is_empty():
		finish()
		return
	var resident := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", resident)
	await screen_site(actor.call("world_tile"))
	await mouse(root.get_canvas_transform() * actor.global_position)
	var young := NO_TILE
	var ready_until := Time.get_ticks_msec() + 12000
	var selected := str(game.call("selected_colonist_id")) == resident
	while selected and Time.get_ticks_msec() < ready_until:
		young = find_live(false)
		if young != NO_TILE:
			break
		await frames(10)
	var live_young := 0
	var painted_young := 0
	var fog: Object = game.get("fog")
	for key in fog.state.visible_keys():
		var tile := World.tile_from_key(key)
		var detail: Dictionary = game.call("fauna_info", tile)
		if not bool(detail.get("present", false)) or bool(detail.get("mature", false)):
			continue
		live_young += 1
		var painted := str(game.call("rendered_fauna_kind", tile))
		painted_young += int(painted not in ["unknown", "none"] and not painted.begins_with("dim_"))
	print("UF_WILDLIFE_MENU_READY live=%d painted=%d selected=%d" % [live_young, painted_young, int(selected)])
	if young == NO_TILE or not selected:
		finish()
		return
	game.call("set_simulation_paused", true)
	var notes := await open_tile(young)
	var reports_young := notes.has(YOUNG) and row_index(hud.call("context_menu_actions"), "hunt_wildlife") < 0 \
		and not bool(actor.get("has_move_target"))
	hud.call("close_context_menu")
	if not ck(reports_young and await can_still_move(actor)):
		finish()
		return
	var hidden := NO_TILE
	for animal: Dictionary in game.call("fauna_population"):
		var pos: Array = animal.get("pos", [])
		if pos.size() != 2:
			continue
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		if int(game.call("tile_state", tile)) != World.VISIBLE \
				and tile.distance_squared_to(actor.call("world_tile")) < 400:
			hidden = tile
			break
	if hidden == NO_TILE:
		finish()
		return
	notes = await open_tile(hidden)
	if not ck(notes.all(func(n): return not str(n).contains("野生动物")) \
			and row_index(hud.call("context_menu_actions"), "hunt_wildlife") < 0):
		finish()
		return
	hud.call("close_context_menu")
	var button: Rect2 = hud.call("time_control_button_rect", "3x")
	if not button.has_area():
		finish()
		return
	await mouse(button.get_center())
	if float(game.call("player_simulation_speed")) != 3.0:
		finish()
		return
	var resume_button: Rect2 = hud.call("time_control_button_rect", "pause")
	if not resume_button.has_area():
		finish()
		return
	await mouse(resume_button.get_center())
	var adult := NO_TILE
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 55000 and float(game.call("simulation_time")) < 82.0:
		adult = find_live(true, true)
		if adult != NO_TILE:
			break
		await frames(8)
	if adult == NO_TILE:
		finish()
		return
	game.call("set_simulation_paused", true)
	game.call("clear_resident_selection")
	notes = await open_tile(adult)
	if not ck(notes.has(CHOOSE) and row_index(hud.call("context_menu_actions"), "hunt_wildlife") < 0):
		finish()
		return
	hud.call("close_context_menu")
	await screen_site(actor.call("world_tile"))
	await mouse(root.get_canvas_transform() * actor.global_position)
	notes = await open_tile(adult)
	ck(notes.has(ADULT) and row_index(hud.call("context_menu_actions"), "hunt_wildlife") >= 0
		and str(actor.get("work_kind")) != "hunt")
	finish()
