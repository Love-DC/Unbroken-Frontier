extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-portrait-walk-stop"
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
	print("UF_PORTRAIT_WALK_STOP denied=", code)
	finish()

func finish() -> void:
	print("UF_PORTRAIT_WALK_STOP passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_PORTRAIT_WALK_STOP_GATE gate=%d passed=%d" % [total, int(ok)])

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
	var args := OS.get_cmdline_user_args()
	var baseline := args == PackedStringArray([CLI, "--comparison-baseline"])
	var group_variant := args == PackedStringArray([CLI, "--group-portrait-stop"])
	if (args != PackedStringArray([CLI]) and not baseline and not group_variant) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-portrait-walk-stop-") \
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
	await frames(80)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		_refuse("actors")
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	game.call("debug_move_camera", (a.global_position + b.global_position) * 0.5)
	await frames(7)
	var ap: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	var bp: Rect2 = hud.call("colonist_strip_button_rect", id_b)
	await click(ap.get_center())
	await click(bp.get_center(), MOUSE_BUTTON_LEFT, true)
	var tile := _target(a, b, Vector2i(-999, -999))
	var next := _target(a, b, tile)
	if tile == Vector2i(-999, -999) or next == Vector2i(-999, -999):
		_refuse("targets")
		return
	await click(_screen(tile), MOUSE_BUTTON_RIGHT)
	var before: Array = game.call("selected_colonist_ids")
	check(before.size() == 2 and before.has(id_a) and before.has(id_b) \
		and bool(a.get("has_move_target")) and bool(b.get("has_move_target")))
	var actor_at := root.get_canvas_transform() * a.global_position
	await click(actor_at, MOUSE_BUTTON_RIGHT)
	var world_stop := hud.find_child("Action_stop_selected_walk", true, false) as Button
	var group_stop := bool(hud.call("context_menu_open")) and world_stop != null \
		and world_stop.is_visible_in_tree() and world_stop.text == tr("Stop selected walks (%d)") % 2
	await key(KEY_ESCAPE)
	if group_variant:
		game.call("pan_camera", Vector2(960, 615))
		await frames(8)
		check(group_stop and not root.get_visible_rect().has_point(root.get_canvas_transform() * a.global_position))
		await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
		var stop_group := hud.find_child("Action_portrait_stop_group_walk", true, false) as Button
		var stop_one := hud.find_child("Action_stop_selected_walk", true, false) as Button
		var visible := stop_group != null and stop_group.is_visible_in_tree()
		check(visible and stop_one != null and stop_one.is_visible_in_tree())
		if visible:
			await click(stop_group.get_global_rect().get_center())
		check(not bool(a.get("has_move_target")) and not bool(b.get("has_move_target")))
		check(game.call("selected_colonist_ids") == before and (game.get("_combat_orders") as Dictionary).is_empty())
		finish()
		return
	await click(ap.get_center())
	await click(_screen(next), MOUSE_BUTTON_RIGHT, true)
	await click(bp.get_center(), MOUSE_BUTTON_RIGHT)
	var unselected_has_no_stop := not bool(hud.call("context_menu_open"))
	await click(bp.get_center(), MOUSE_BUTTON_LEFT, true)
	var queue: Dictionary = game.get("_walk_waypoints")
	check(group_stop and unselected_has_no_stop and queue.has(id_a) and (queue[id_a] as Array).size() == 1)
	var other_serial := int(b.get("move_order_serial"))
	var other_goal: Vector2i = b.get("path_goal_tile")
	var source: Vector2 = a.global_position
	var other_pos: Vector2 = b.global_position
	game.call("pan_camera", Vector2(960, 615))
	await frames(8)
	var offscreen := not root.get_visible_rect().has_point(root.get_canvas_transform() * a.global_position)
	ap = hud.call("colonist_strip_button_rect", id_a)
	await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
	var action := hud.find_child("Action_stop_selected_walk", true, false) as Button
	var menu_open := bool(hud.call("context_menu_open"))
	var shown := menu_open and action != null and action.is_visible_in_tree() \
		and action.text == tr("Stop this resident's movement") \
		and not (hud.find_child("Action_stop_selected_tactical_move", true, false) is Button)
	print("UF_PORTRAIT_WALK_STOP_WITNESS menu=%d offscreen=%d" % [int(menu_open), int(offscreen)])
	check(offscreen and (not menu_open if baseline else shown))
	if shown:
		await click(action.get_global_rect().get_center())
	var own_walking := bool(a.get("has_move_target"))
	var other_preserved: bool = bool(b.get("has_move_target")) and int(b.get("move_order_serial")) == other_serial \
		and b.get("path_goal_tile") == other_goal
	var still_group: Array = game.call("selected_colonist_ids")
	var keep_queue := queue.has(id_a)
	check(other_preserved and (own_walking and keep_queue if baseline else not own_walking and not keep_queue) \
		and still_group == before and (game.get("_combat_orders") as Dictionary).is_empty())
	game.call("set_simulation_paused", false)
	for _i in 115:
		if b.global_position.distance_to(other_pos) >= 1.5:
			break
		await process_frame
	check(b.global_position.distance_to(other_pos) >= 1.5 \
		and (a.global_position.distance_to(source) >= 1.0 if baseline else a.global_position.distance_to(source) < 0.1))
	finish()
