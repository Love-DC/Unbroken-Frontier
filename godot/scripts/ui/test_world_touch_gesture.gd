extends SceneTree

## Real Input.parse_input_event touch and original Viewport mouse paths.
## The normal UI creates a fresh colony in a disposable Linux profile.
const GUARD := preload("res://scripts/dev/finite_test_profile_guard.gd")
const WORLD := preload("res://scripts/world/exploration_state.gd")
var failures := 0
var checks := 0
var col: Object
var game: Node
var hud: Node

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

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true


func dispatch(e: InputEvent) -> void:
	e.window_id = root.get_window_id()
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await frames(3)


func desktop_left(at: Vector2, down: bool, shift: bool = false) -> void:
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	e.shift_pressed = shift
	await dispatch(e)


func finger(at: Vector2, down: bool, id: int = 0, canceled: bool = false) -> void:
	var e := InputEventScreenTouch.new()
	e.index = id
	e.position = at
	e.pressed = down
	e.canceled = canceled
	await dispatch(e)


func slide(from: Vector2, to: Vector2, id: int = 0) -> void:
	var e := InputEventScreenDrag.new()
	e.index = id
	e.position = to
	e.relative = to - from
	e.screen_relative = to - from
	await dispatch(e)


func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
	print("UF_WORLD_TOUCH ", "PASS " if ok else "FAIL ", label)
	return ok


func aim(world: Vector2) -> Vector2:
	await frames(18)
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", world)
	await frames(5)
	for frac: Vector2 in [Vector2(0.58, 0.50), Vector2(0.62, 0.56), Vector2(0.69, 0.58), Vector2(0.57, 0.71)]:
		var desired := Vector2(root.size) * frac
		var cam: Vector2 = game.call("camera_position")
		game.call("debug_move_camera", cam + ((root.get_canvas_transform() * world) - desired) / zoom)
		await frames(5)
		var point := root.get_canvas_transform() * world
		await motion(point, point)
		if root.gui_get_hovered_control() == null:
			return point
	return root.get_canvas_transform() * world


func legal_floor(center: Vector2i, adjacent := false) -> Vector2i:
	for y in range(-6, 7):
		for x in range(-6, 7):
			var start := center + Vector2i(x, y)
			if game.call("tile_state", start) != WORLD.VISIBLE or not col.call("can_place", "wood_floor", start).get("ok"):
				continue
			if adjacent:
				var second := start + Vector2i.RIGHT
				if game.call("tile_state", second) != WORLD.VISIBLE or not col.call("can_place", "wood_floor", second).get("ok"):
					continue
			return start
	return Vector2i(99999, 99999)


func count_buildings() -> int:
	return col.call("building_count")


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] != "--uf-world-touch" or GUARD.exact_home("uf-world-touch.") == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var dims := args[1].split("x")
	root.size = Vector2i(dims[0].to_int(), dims[1].to_int())
	change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn")
	await frames(25)
	if not await menu_button("ColoniesButton"):
		quit(2)
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		quit(2)
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(30)
	col = game.call("colony_object")
	var resident := game.get_node("Colonists").get_child(0) as Node2D
	var rid: String = resident.get("stable_id")
	var center: Vector2i = resident.call("world_tile")
	print("UF_WORLD_TOUCH ", root.size, " mouse emulation=", ProjectSettings.get_setting("input_devices/pointing/emulate_mouse_from_touch"))
	var pt := await aim(resident.global_position)
	var camera_before: Vector2 = game.call("camera_position")
	await finger(pt, true)
	await slide(pt, pt + Vector2(3, 0))
	await finger(pt + Vector2(3, 0), false)
	check(game.call("inspect_target").get("id") == rid and game.call("camera_position") == camera_before, "short jitter remains an inspect tap")
	await finger(pt, true)
	await slide(pt, pt + Vector2(24, 0))
	await slide(pt + Vector2(24, 0), pt + Vector2(24, 38))
	await finger(pt + Vector2(24, 38), false)
	var delta: Vector2 = Vector2(game.call("camera_position")) - camera_before
	print("UF_WORLD_TOUCH pan witness point=", pt, " delta=", delta)
	check(delta.length() > 10.0 and delta.x < 0, "single touch pans even while in-game time is paused")
	check(game.call("inspect_target").get("id") == rid, "drag never re-inspects")

	check(game.call("choose_building", "wood_floor").get("ok"), "enter actual Architect placement")
	var tile := legal_floor(center)
	pt = await aim(WORLD.tile_center_world(tile))
	var n := count_buildings()
	camera_before = game.call("camera_position")
	await finger(pt, true)
	check(count_buildings() == n, "press alone cannot place")
	await slide(pt, pt + Vector2(26, 16))
	await finger(pt + Vector2(26, 16), false)
	check(count_buildings() == n and Vector2(game.call("camera_position")).distance_to(camera_before) > 10.0, "drag pans without creating a blueprint")

	pt = await aim(WORLD.tile_center_world(tile))
	await finger(pt, true)
	await finger(pt + Vector2(15, 20), true, 1)
	await slide(pt + Vector2(15, 20), pt + Vector2(54, 32), 1)
	await finger(pt + Vector2(54, 32), false, 1)
	await finger(pt, false)
	check(count_buildings() == n, "second finger aborts original tap")
	await finger(pt, true)
	await finger(pt, false, 0, true)
	check(count_buildings() == n, "OS cancellation cannot place")
	await finger(pt, true)
	game.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await finger(pt, false)
	check(count_buildings() == n, "focus loss cannot place")
	await finger(pt, true)
	game.call("choose_building", "wood_wall")
	await finger(pt, false)
	check(count_buildings() == n, "a changed build selection is not confirmed by a stale release")
	game.call("choose_building", "wood_floor")
	pt = await aim(WORLD.tile_center_world(tile))
	await finger(pt, true)
	await slide(pt, pt + Vector2(26, 0))
	await slide(pt + Vector2(26, 0), pt)
	await finger(pt, false)
	check(count_buildings() == n, "a drag back to its start cannot become a tap")
	var build: Button = hud.find_child("BuildButton", true, false)
	var gui_start := build.get_global_rect().get_center()
	camera_before = game.call("camera_position")
	await finger(gui_start, true)
	await slide(gui_start, pt)
	await finger(pt, false)
	check(count_buildings() == n and camera_before == game.call("camera_position"), "HUD-origin drag owns no world gesture")
	await finger(pt, true)
	check(count_buildings() == n, "quiet placement waits through press")
	await finger(pt, false)
	# Ground-paving blueprints are tracked in the colony's floor lookup.
	check(count_buildings() == n + 1 and col.call("building_origin", col.call("building_ids").back()) == tile,
		"tap release commits exactly one blueprint at previewed ground")

	tile = legal_floor(center)
	pt = await aim(WORLD.tile_center_world(tile))
	n = count_buildings()
	await button(pt, MOUSE_BUTTON_LEFT, true)
	check(count_buildings() == n + 1, "desktop pointer still confirms on press")
	await button(pt, MOUSE_BUTTON_LEFT, false)
	check(count_buildings() == n + 1, "desktop release does not duplicate")

	tile = legal_floor(center, true)
	pt = await aim(WORLD.tile_center_world(tile))
	var dest := root.get_canvas_transform() * WORLD.tile_center_world(tile + Vector2i.RIGHT)
	n = count_buildings()
	check(game.call("toggle_architect_mouse_batch"), "arm the existing Architect box tool")
	await desktop_left(pt, true)
	check(count_buildings() == n and game.get("architect").call("dragging"), "desktop batch starts without early commit")
	await motion(dest, pt, true)
	await desktop_left(dest, false)
	check(count_buildings() == n + 2, "desktop batch uses the same two cells")
	if game.get("architect").call("dragging"):
		game.get("architect").call("cancel_drag")
	tile = legal_floor(center, true)
	pt = await aim(WORLD.tile_center_world(tile))
	dest = root.get_canvas_transform() * WORLD.tile_center_world(tile + Vector2i.RIGHT)
	n = count_buildings()
	check(game.call("toggle_architect_mouse_batch"), "explicit box tool can also be armed for touch")
	await finger(pt, true)
	check(count_buildings() == n and game.get("architect").call("dragging"), "armed touch follows existing box behavior")
	await slide(pt, dest)
	await finger(dest, false)
	check(count_buildings() == n + 2, "armed touch box places both cells without panning")

	tile = legal_floor(center, true)
	pt = await aim(WORLD.tile_center_world(tile))
	dest = root.get_canvas_transform() * WORLD.tile_center_world(tile + Vector2i.RIGHT)
	n = count_buildings()
	await desktop_left(pt, true, true)
	check(count_buildings() == n and game.get("architect").call("dragging"), "real mouse Shift still starts a box")
	await motion(dest, pt, true)
	await desktop_left(dest, false, true)
	check(count_buildings() == n + 2, "real mouse Shift box still lands on both cells")
	if game.get("architect").call("dragging"):
		game.get("architect").call("cancel_drag")


	var architecture: Object = game.get("architect")
	architecture.call("back_to_menu")
	hud.call("refresh_now")
	await frames(10)
	var scroll := hud.find_child("Choices", true, false).get_parent() as ScrollContainer
	var sr := scroll.get_global_rect().intersection(root.get_visible_rect())
	var from := Vector2(sr.get_center().x, sr.end.y - 10.0)
	var to := Vector2(from.x, sr.position.y + 10.0)
	var scroll_before := scroll.scroll_vertical
	n = count_buildings()
	camera_before = game.call("camera_position")
	await finger(from, true)
	await slide(from, to)
	await finger(to, false)
	await frames(10)
	check(game.call("camera_position") == camera_before and count_buildings() == n, "touch inside the actual scrolling Architect list does not pan or build")
	print("UF_WORLD_TOUCH architect swipe scroll ", scroll_before, " -> ", scroll.scroll_vertical)

	architecture.call("close")
	await frames(12)
	pt = await aim(resident.global_position)
	var zoom_before: float = game.call("camera_zoom")
	await button(pt, MOUSE_BUTTON_WHEEL_UP, true)
	check(game.call("camera_zoom") > zoom_before, "actual desktop wheel still zooms")
	paused = true
	camera_before = game.call("camera_position")
	await finger(pt, true)
	await slide(pt, pt + Vector2(40, 20))
	await finger(pt + Vector2(40, 20), false)
	check(game.call("camera_position") == camera_before, "full game pause blocks pan")
	paused = false
	hud.call("toggle_world_map")
	await frames(8)
	if check(hud.call("world_map_open"), "real world map open"):
		camera_before = game.call("camera_position")
		await finger(pt, true)
		await slide(pt, pt + Vector2(40, 20))
		await finger(pt + Vector2(40, 20), false)
		check(game.call("camera_position") == camera_before, "world map overlay blocks world pan")
	print("UF_WORLD_TOUCH checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
