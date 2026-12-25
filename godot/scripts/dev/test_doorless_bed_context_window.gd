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
	print("UF_DOORLESS_BED %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_DOORLESS_BED passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-doorless-bed")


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


const NOTE := "This resident is outside a room with no completed door"

func flags(tile: Vector2i) -> Dictionary:
	var data: Dictionary = game.call("context_actions_at_screen", screen(World.tile_center_world(tile)))
	var action := false
	for row: Dictionary in data.get("actions", []):
		action = action or row.get("id", "") == "rest_at_bed"
	return {"note": (data.get("notes", []) as Array).has(NOTE), "action": action}

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-doorless-bed"]) \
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
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var origin := find_room(colony, here)
	if origin == BAD or place(colony, "wood_bed", origin).is_empty() \
			or not bool(colony.call("set_energy_value", str(actor.get("stable_id")), 70.0)):
		finish()
		return
	var sides := ring(origin)
	var selected_wall := ""
	for j in sides.size():
		var wall := place(colony, "wood_wall", sides[j])
		if wall.is_empty():
			finish()
			return
		if j == 0:
			selected_wall = wall
	game.call("select_colonist", 0)
	await open_tile(origin)
	var before := flags(origin)
	check(not before.action and before.note and not has_action("rest_at_bed"),
		"actual bed menu explains the proved missing door to the outside resident")
	check(bool(colony.call("remove_building", selected_wall)) and not flags(origin).note,
		"opening a wall immediately removes the sealed-room diagnosis")
	var door: Dictionary = colony.call("place_blueprint", "wood_door", sides[0])
	check(door.get("ok", false) and not flags(origin).note,
		"a door blueprint does not count as a completed boundary")
	if door.get("ok", false):
		var materials: Dictionary = colony.call("build_materials", str(door.id))
		for item in materials:
			colony.call("deliver_material", str(door.id), item, int(materials[item]))
		colony.call("advance_construction", str(door.id), 1000.0)
	var room: Dictionary = colony.call("room_at", origin)
	check(int(room.get("doors", 0)) == 1 and not flags(origin).note,
		"the completed door seals the room without a doorless access warning")
	finish()


const BAD := Vector2i(32767, 32767)


func ring(tile: Vector2i) -> Array[Vector2i]:
	return [tile + Vector2i.LEFT, tile + Vector2i.UP, tile + Vector2i.RIGHT,
		tile + Vector2i(-1, 1), tile + Vector2i(1, 1), tile + Vector2i(0, 2)]


func find_room(colony: Object, here: Vector2i) -> Vector2i:
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var p := here + Vector2i(dx, dy)
			if absi(dx) + absi(dy) < 3 or absi(dx) + absi(dy) > 6 \
					or game.call("tile_state", p) != World.VISIBLE or game.call("tile_state", p + Vector2i.DOWN) != World.VISIBLE \
					or not bool(colony.call("can_place", "wood_bed", p).get("ok", false)):
				continue
			var valid := true
			var sides := ring(p)
			for j in sides.size():
				valid = valid and bool(colony.call("can_place",
					"wood_door" if j == 0 else "wood_wall", sides[j]).get("ok", false))
			if valid:
				return p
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