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
	print("UF_EARLY_BERRY_MARK %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_EARLY_BERRY_MARK passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-early-berry-mark")


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world), MOUSE_BUTTON_RIGHT)





func click_option(action: String, title_prefix: String) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or not entry.text.contains(title_prefix):
			return false
		await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
		return true
	return false


const ACTION := "mark_berry_harvest"

func has_action(payload: Dictionary, id: String) -> bool:
	for row: Dictionary in payload.get("actions", []):
		if row.get("id") == id:
			return true
	return false

func candidate(tile: Vector2i) -> bool:
	for row: Dictionary in game.call("_berry_candidates"):
		if row.get("tile") == tile:
			return true
	return false

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-early-berry-mark"]) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	if not await menu_button("CreateColony"):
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
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var origin: Vector2i = actor.call("world_tile")
	var settings: Object = game.call("work_settings_object")
	var streamer: Object = game.get("_streamer")
	var now := float(game.call("simulation_time"))
	var tile := Vector2i(32767, 32767)
	for y in range(-4, 5):
		for x in range(-4, 5):
			var p := origin + Vector2i(x, y)
			if p != origin and bool(game.call("_plantable_farm_tile", p)) \
					and bool(streamer.call("sow_berry", p, now).get("ok", false)):
				tile = p
				break
		if tile.x != 32767:
			break
	if tile.x == 32767:
		finish()
		return
	# Use a real ecology seedling, since natural baseline bushes are mature.
	var state: Dictionary = game.call("_forage_info", tile)
	var spec := {"kind": "plant", "tile": tile, "visible": true}
	var before: Dictionary = game.call("context_actions_for_target", spec)
	check(not state.is_empty() and not state.get("mature", false)
		and has_action(before, ACTION) and (before.notes as Array).has("Berries are not ripe yet")
		and not has_action(before, "priority_berry_harvest"), "immature patch offers a designation, not forced harvest")
	var marked: Dictionary = (settings.get("berry_marks") as Dictionary).duplicate()
	marked[tile] = true
	var unchanged: Dictionary = game.call("plant_cell_anywhere", tile)
	await open_tile(tile)
	check(await click_option(ACTION, "Mark for harvest") and settings.get("berry_marks") == marked
		and game.call("plant_cell_anywhere", tile) == unchanged, "real right-click marks the seedling without harvesting")
	check(not candidate(tile) and str(actor.get("work_kind")) != "forage",
		"existing dispatcher does not see the immature marked crop as ready")
	streamer.call("drain_ecology_at", now + 100.0, 48)
	check(bool(game.call("_forage_info", tile).get("mature", false)) and candidate(tile)
		and settings.get("berry_marks") == marked,
		"real ecology maturation makes the same existing designation available to dispatch")
	finish()
