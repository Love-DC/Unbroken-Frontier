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
	print("UF_REMOVE_FLOOR_BENEATH %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_REMOVE_FLOOR_BENEATH passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-remove-floor-beneath.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-remove-floor-beneath-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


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
	var colony: Object = game.call("colony_object")
	const FLOOR := "wood_floor"
	const BED := "wood_bed"
	var origin := Vector2i.ZERO
	var tail := Vector2i.ZERO
	var floors: Array[String] = []
	var bed_id := ""
	for dx in range(-4, 5):
		for dy in range(-4, 4):
			var tile := here + Vector2i(dx, dy)
			var second := tile + Vector2i.DOWN
			if abs(dx) + abs(dy) < 3 or abs(dx) + abs(dy) > 5 \
					or game.call("tile_state", tile) != World.VISIBLE or game.call("tile_state", second) != World.VISIBLE:
				continue
			if not bool((colony.call("can_place", BED, tile) as Dictionary).get("ok", false)) \
					or not bool((colony.call("can_place", FLOOR, tile) as Dictionary).get("ok", false)) \
					or not bool((colony.call("can_place", FLOOR, second) as Dictionary).get("ok", false)):
				continue
			var one: Dictionary = game.call("place_building", FLOOR, tile)
			var two: Dictionary = game.call("place_building", FLOOR, second)
			var bed: Dictionary = game.call("place_building", BED, tile)
			if bool(one.get("ok", false)) and bool(two.get("ok", false)) and bool(bed.get("ok", false)):
				floors = [str(one.id), str(two.id)]
				bed_id = str(bed.id)
				origin = tile
				tail = second
				break
		if not bed_id.is_empty():
			break
	if not check(not bed_id.is_empty() and floors.size() == 2 and origin != tail
			and str((colony.call("building_at_tile", tail) as Dictionary).get("id", "")) == bed_id,
			"real finished two-cell bed covers two distinct finished floor IDs"):
		finish()
		return
	await open_tile(tail)
	var actions: Array = hud.call("context_menu_actions")
	var seen_floor := false
	var seen_furniture := false
	for action: Dictionary in actions:
		seen_floor = seen_floor or (action.get("id") == "demolish_floor_beneath_furniture" \
			and str(action.get("label", "")).contains("拆除此格地板（保留家具）"))
		seen_furniture = seen_furniture or action.get("id") == "demolish"
	var target: Dictionary = game.call("context_target")
	var offer: Dictionary = target.get("offered_floor_beneath_furniture", {})
	if not check(seen_floor and seen_furniture and target.get("tile") == origin
			and offer.get("tile") == tail and offer.get("floor") == floors[1] and offer.get("furniture") == bed_id,
			"actual furniture menu retains its original action and snapshots the clicked non-anchor floor"):
		finish()
		return
	check(await click_option("demolish_floor_beneath_furniture", "保留家具")
			and (colony.call("floor_at_tile", tail) as Dictionary).is_empty()
			and str((colony.call("floor_at_tile", origin) as Dictionary).get("id", "")) == floors[0]
			and str((colony.call("building_at_tile", origin) as Dictionary).get("id", "")) == bed_id
			and str((colony.call("building_at_tile", tail) as Dictionary).get("id", "")) == bed_id,
			"only clicked floor goes away; anchor floor and same bed remain on both tiles")
	finish()
