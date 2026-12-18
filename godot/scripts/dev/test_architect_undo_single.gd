extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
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

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_ARCHITECT_UNDO_SINGLE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ARCHITECT_UNDO_SINGLE passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-architect-undo-single.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-architect-undo-single-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "official menu opens a new colony"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var owner: Object = game.call("colony_object")
	const FLOOR := "wood_floor"
	game.call("toggle_architect")
	var choice: Dictionary = game.call("choose_building", FLOOR)
	var ids: Array[String] = []
	for dx in range(-4, 5):
		for dy in range(-3, 4):
			var tile := here + Vector2i(dx, dy)
			if abs(dx) + abs(dy) < 3 or game.call("tile_state", tile) != World.VISIBLE:
				continue
			var gate: Dictionary = owner.call("can_place", FLOOR, tile)
			if bool(gate.get("ok", false)):
				var point: Vector2 = await build_point(tile)
				if bool(game.call("_world_pointer_blocks_selection", point)):
					continue
				await click(point)
				var floor: Dictionary = owner.call("floor_at_tile", tile)
				if str(floor.get("state", "")) == "blueprint":
					ids.append(str(floor.get("id", "")))
			if ids.size() == 2:
				break
		if ids.size() == 2:
			break
	hud.call("refresh_now")
	if not check(bool(choice.get("ok", false)) and ids.size() == 2
			and str(hud.call("_architect_text")).contains("Ctrl+Z：取消最后一个蓝图"),
			"two single placements advertise the exact available undo"):
		finish()
		return
	var original: Array = game.call("blueprint_ids")
	var field := LineEdit.new()
	field.set_deferred("position", Vector2(4, 4))
	hud.add_child(field)
	field.grab_focus()
	await process_frame
	await undo_key()
	var kept_focus := root.gui_get_focus_owner() == field
	field.release_focus()
	field.queue_free()
	await process_frame
	await undo_key(true)
	if not check(kept_focus and (game.call("blueprint_ids") as Array) == original
			and bool((game.call("architect_status") as Dictionary).get("can_undo_single", false)),
			"focused text input and held-key echo leave the latest blueprint untouched"):
		finish()
		return
	await undo_key()
	var left: Array = game.call("blueprint_ids")
	if not check(left.has(ids[0]) and not left.has(ids[1]),
			"Ctrl+Z cancels the latest only without leaving build placement"):
		finish()
		return
	await undo_key()
	var status: Dictionary = game.call("architect_status")
	check((game.call("blueprint_ids") as Array) == left and status.get("state") == "placing"
			and not bool(status.get("can_undo_single", false)),
			"repeat does not cancel an earlier blueprint or close the tool")
	finish()


func undo_key(echo_only := false) -> void:
	for down in ([true] if echo_only else [true, false]):
		var event := InputEventKey.new()
		event.keycode = KEY_Z
		event.physical_keycode = KEY_Z
		event.ctrl_pressed = true
		event.echo = echo_only
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func build_point(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.10, -35.0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(4)
	return root.get_canvas_transform() * world
