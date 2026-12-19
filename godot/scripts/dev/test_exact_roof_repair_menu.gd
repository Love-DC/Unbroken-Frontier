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
	print("UF_ROOF_REPAIR %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ROOF_REPAIR passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-roof-repair")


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


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-roof-repair"]) \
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
	var colony: Object = game.call("colony_object")
	var origin := find_room(colony, here)
	if origin == BAD:
		finish()
		return
	var tail := origin + Vector2i.DOWN
	var bed := place(colony, "wood_bed", origin)
	var walls: Array[String] = []
	var sides := ring(origin)
	for j in sides.size():
		walls.append(place(colony, "wood_door" if j == 0 else "wood_wall", sides[j]))
	var existing := place(colony, "wood_roof", origin)
	if not check(origin != BAD and not bed.is_empty() and not walls.has("") and not existing.is_empty()
			and str((colony.call("building_at_tile", tail) as Dictionary).get("id", "")) == bed,
			"fixture establishes a real enclosed two-square room with only its bed origin roofed"):
		finish()
		return
	await open_tile(tail)
	var context: Dictionary = game.call("context_target")
	var offer: Dictionary = context.get("offered_roof_tile", {})
	if not check(has_action("plan_roof_tile") and context.get("tile") == origin and offer.get("tile") == tail,
			"actual native context offers the clicked non-anchor square"):
		finish()
		return
	if not check(bool(colony.call("remove_building", walls[1])) and await click_option("plan_roof_tile", "在此格规划屋顶")
			and (colony.call("roof_at_tile", tail) as Dictionary).is_empty(),
			"opening a wall invalidates the already displayed roof action without placing"):
		finish()
		return
	if place(colony, "wood_wall", sides[1]).is_empty():
		finish()
		return
	await open_tile(tail)
	if not await click_option("plan_roof_tile", "在此格规划屋顶"):
		finish()
		return
	var roof: Dictionary = colony.call("roof_at_tile", tail)
	var plan := str(roof.get("id", ""))
	if not check(not plan.is_empty() and roof.get("type") == "wood_roof" and roof.get("state") == "blueprint"
			and colony.call("build_materials", plan) == {"wood.log": 1}
			and colony.call("delivered_of", plan) == {"wood.log": 0}
			and colony.call("missing_materials", plan) == {"wood.log": 1}
			and str((colony.call("roof_at_tile", origin) as Dictionary).get("id", "")) == existing
			and str((colony.call("building_at_tile", origin) as Dictionary).get("id", "")) == bed
			and int((colony.call("room_at", tail) as Dictionary).get("roof_count", 0)) == 1,
			"only one exact roof blueprint is placed with the standard bill and no materials injected"):
		finish()
		return
	await open_tile(tail)
	check(not has_action("plan_roof_tile") and str((colony.call("roof_at_tile", tail) as Dictionary).get("id", "")) == plan,
		"existing planned roof disables duplicate placement")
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
