extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-hud-deselect"
const Tiles := preload("res://scripts/world/exploration_state.gd")
var game: Node
var total := 0
var passed := 0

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
		event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT)
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false, middle := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if middle else (MOUSE_BUTTON_MASK_LEFT if dragging else 0)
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



func _refuse(code: String) -> void:
	print("UF_HUD_DESELECT denied=", code)
	finish()

func finish() -> void:
	print("UF_HUD_DESELECT passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_HUD_DESELECT_GATE gate=%d passed=%d" % [total, int(ok)])

func _screen(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * Tiles.tile_center_world(tile)

func _target(pawn_a: Node2D, pawn_b: Node2D, exclude: Vector2i) -> Vector2i:
	var from_a: Vector2i = pawn_a.call("world_tile")
	var from_b: Vector2i = pawn_b.call("world_tile")
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var at := from_a + Vector2i(dx, dy)
			if at.distance_to(from_a) < 4.0 or at.distance_to(from_b) < 4.0 \
					or (exclude != Vector2i(-999, -999) and at.distance_to(exclude) < 3.5):
				continue
			var px := _screen(at)
			if not Rect2(430, 180, 290, 210).has_point(px):
				continue
			var menu: Dictionary = game.call("context_actions_at_screen", px)
			var spot: Dictionary = menu.get("target", {})
			if str(spot.get("kind")) != "tile" or not bool(spot.get("visible")) \
					or not bool(spot.get("walkable")) or not (menu.get("actions", []) as Array).is_empty():
				continue
			var one: Dictionary = game.call("find_path", from_a, at, 2000)
			var two: Dictionary = game.call("find_path", from_b, at + Vector2i.UP, 2000)
			if bool(one.get("ok")) and bool(two.get("ok")) \
					and int(game.call("tile_state", at + Vector2i.UP)) == Tiles.VISIBLE:
				return at
	return Vector2i(-999, -999)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-hud-deselect-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		_refuse("profile")
		return
	if change_scene_to_file(MENU) != OK:
		_refuse("menu")
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_refuse("menu")
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_refuse("new_colony")
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_refuse("world")
		return





	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(90)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		_refuse("actors")
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	game.call("debug_move_camera", (a.global_position + b.global_position) * 0.5)
	await frames(8)
	var button_view := hud.find_child("DeselectResidentsButton", true, false) as Button
	var strip := hud.find_child("ColonistStripPanel", true, false) as Control
	if button_view == null or strip == null or not button_view.is_visible_in_tree():
		_refuse("button")
		return
	var init_a: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	var init_b: Rect2 = hud.call("colonist_strip_button_rect", id_b)
	await click(init_a.get_center())
	await click(init_b.get_center(), MOUSE_BUTTON_LEFT, true)
	await frames(4)
	var group: Array = game.call("selected_colonist_ids")
	var bounds := button_view.get_global_rect()
	var pa: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	var pb: Rect2 = hud.call("colonist_strip_button_rect", id_b)
	check(group.size() == 2 and not button_view.disabled and button_view.text == tr("Deselect")
		and root.get_visible_rect().encloses(strip.get_global_rect()) and not bounds.intersects(pa)
		and not bounds.intersects(pb) and root.get_visible_rect().encloses(bounds))
	var none := Vector2i(-999, -999)
	var goal := _target(a, b, none)
	if goal == none:
		_refuse("target")
		return
	var ground := _screen(goal)
	await click(ground)
	check(group == game.call("selected_colonist_ids"))
	var inspection_before: Dictionary = (game.get("_inspect_target") as Dictionary).duplicate(true)
	await click(ground, MOUSE_BUTTON_RIGHT)
	var ga: Vector2i = a.get("path_goal_tile")
	var gb: Vector2i = b.get("path_goal_tile")
	var sa: int = a.get("move_order_serial")
	var sb: int = b.get("move_order_serial")
	var p0 := a.global_position
	var p1 := b.global_position
	game.call("set_simulation_paused", false)
	for _i in 85:
		if a.global_position.distance_to(p0) >= 1.0 and b.global_position.distance_to(p1) >= 1.0:
			break
		await process_frame
	check(bool(a.get("has_move_target")) and bool(b.get("has_move_target")) and ga != gb
		and a.global_position.distance_to(p0) >= 1.0 and b.global_position.distance_to(p1) >= 1.0)
	var cam: Vector2 = game.call("camera_position")
	var here_a := a.global_position
	var here_b := b.global_position
	await click(button_view.get_global_rect().get_center())
	var inspected: Dictionary = game.get("_inspect_target")
	check((game.call("selected_colonist_ids") as Array).is_empty() and button_view.disabled
		and sa == int(a.get("move_order_serial")) and sb == int(b.get("move_order_serial"))
		and a.get("path_goal_tile") == ga and b.get("path_goal_tile") == gb
		and cam.is_equal_approx(game.call("camera_position")) and inspection_before == inspected)
	for _i in 85:
		if a.global_position.distance_to(here_a) >= 1.0 and b.global_position.distance_to(here_b) >= 1.0:
			break
		await process_frame
	check(a.global_position.distance_to(here_a) >= 1.0 and b.global_position.distance_to(here_b) >= 1.0)
	game.call("set_simulation_paused", true)
	pa = hud.call("colonist_strip_button_rect", id_a)
	pb = hud.call("colonist_strip_button_rect", id_b)
	await click(pa.get_center())
	await click(pb.get_center(), MOUSE_BUTTON_LEFT, true)
	check(group == game.call("selected_colonist_ids") and not button_view.disabled)
	finish()
