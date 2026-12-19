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
	print("UF_BED_BLOCK_REASON %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_BED_BLOCK_REASON passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-bed-block-reason")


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


const OCCUPIED := "Another resident is using or heading to this bed"
const RESTED := "This resident has had enough rest"

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-bed-block-reason"]) \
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
	var residents := game.get_node("Colonists")
	var actor := residents.get_child(0) as Node2D
	var blocker := residents.get_child(1) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var id := str(actor.get("stable_id"))
	var blocker_start := blocker.global_position
	var origin := find_bed(colony, here)
	if origin == BAD or place(colony, "wood_bed", origin).is_empty():
		finish()
		return
	game.call("select_colonist", 0)
	colony.call("set_energy_value", id, 100.0)
	await open_tile(origin)
	if not check((hud.call("context_menu_notes") as Array).has(RESTED) and not has_action("rest_at_bed"),
		"an actual bed menu explains why this fully rested resident has no rest option"):
		finish()
		return
	hud.call("close_context_menu")
	# Controlled actor placement only: a real other resident is present on the bed tile.
	colony.call("set_energy_value", id, 70.0)
	blocker.call("stop")
	blocker.global_position = World.tile_center_world(origin)
	await open_tile(origin)
	if not check(blocker.call("world_tile") == origin
		and (hud.call("context_menu_notes") as Array).has(OCCUPIED) and not has_action("rest_at_bed"),
		"an actual bed menu identifies visible occupancy without replacing the selected resident's order"):
		finish()
		return
	hud.call("close_context_menu")
	# Remove the controlled blocker, not the bed or its preferences.
	blocker.global_position = blocker_start
	await open_tile(origin)
	var available := not (hud.call("context_menu_notes") as Array).has(OCCUPIED) and has_action("rest_at_bed")
	var clicked := await click_option("rest_at_bed", "Rest in this bed")
	if not check(available and clicked,
		"after the obstruction is removed the same bed offers the original real rest button"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if bool(actor.get("is_resting")) and actor.call("world_tile") == origin:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(bool(actor.get("is_resting")) and actor.call("world_tile") == origin,
		"the actual selected resident walked to and rested in the same bed")
	finish()


const BAD := Vector2i(32767, 32767)


func find_bed(colony: Object, here: Vector2i) -> Vector2i:
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var tile := here + Vector2i(dx, dy)
			var dist := absi(dx) + absi(dy)
			if dist < 3 or dist > 5 or game.call("tile_state", tile) != World.VISIBLE:
				continue
			if not bool(colony.call("can_place", "wood_bed", tile).get("ok", false)):
				continue
			var path: Dictionary = game.call("_plan_direct", here, tile, 256)
			if path.get("ok", false) and not (path.get("path", []) as Array).is_empty():
				return tile
	return BAD


func place(colony: Object, kind: String, tile: Vector2i) -> String:
	if tile == BAD:
		return ""
	var result: Dictionary = colony.call("place_building", kind, tile)
	return str(result.get("id", "")) if result.get("ok", false) else ""


func has_action(id: String) -> bool:
	for row: Dictionary in hud.call("context_menu_actions"):
		if row.get("id", "") == id:
			return true
	return false