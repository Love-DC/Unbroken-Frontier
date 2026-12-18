extends SceneTree

## Controlled finished stove and one carried berry; checks only the new cancel control.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
const Food := preload("res://scripts/world/food_config.gd")
const NONE := Vector2i(32767, 32767)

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

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("PERSONAL_COOK_CANCEL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_PERSONAL_COOK_CANCEL passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))

static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

func visible_action_point(tile: Vector2i) -> Vector2:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(5)
	var view := root.get_visible_rect()
	var preferred := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var zoom: float = game.call("camera_zoom")
	var camera: Vector2 = game.call("camera_position")
	game.call("debug_move_camera", camera + (point(World.tile_center_world(tile)) - preferred) / zoom)
	await frames(5)
	return point(World.tile_center_world(tile))


func select_actor(actor: Node2D, id: String) -> bool:
	await reselect(actor)
	return game.call("selected_colonist_ids") == [id]

func open_at(tile: Vector2i) -> void:
	await click(await visible_action_point(tile), MOUSE_BUTTON_RIGHT)


func run() -> void:
	if not exact_native_window("uf-personal-cook-cancel") or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "formal menu isolated new slot"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	game.call("set_simulation_paused", true)
	await frames(115)
	var start := hud.find_child("GuideStartButton", true, false) as Button
	if start != null and start.is_visible_in_tree():
		await click(start.get_global_rect().get_center())
	var a := game.get_node("Colonists").get_child(0) as Node2D
	var b := game.get_node("Colonists").get_child(1) as Node2D
	var aid := str(a.get("stable_id"))
	var bid := str(b.get("stable_id"))
	var colony: Object = game.call("colony_object")
	var here: Vector2i = a.call("world_tile")
	var origin := NONE
	var stove := ""
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := here + Vector2i(dx, dy)
			if cell.distance_squared_to(here) < 9 or not bool(game.call("_stockpile_ground", cell)):
				continue
			if not bool((game.call("_plan_direct", here, cell + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
				continue
			var result: Dictionary = game.call("place_building", "wood_cookstove", cell)
			if bool(result.get("ok", false)):
				stove = str(result.id)
				origin = cell
				break
		if origin != NONE:
			break
	# One known ingredient is staged as cargo for a narrow cancellation
	# fixture. Do not count this as a real harvest or production test.
	var staged: Dictionary = colony.call("add_cargo", aid, Food.FOOD_ITEM_ID, 1)
	var held: Dictionary = (colony.call("cargo_of", aid) as Dictionary).duplicate(true)
	var baseline: Array = (colony.call("production_report_as_array") as Array).duplicate(true)
	if not check(not stove.is_empty() and bool(staged.get("ok", false)) and not held.is_empty()
			and await select_actor(a, aid), "controlled stove and held berry; A actually selected"):
		finish()
		return
	await open_at(origin)
	var cook := menu_action("selected_meal")
	if cook == null:
		finish()
		return
	await click(cook.get_global_rect().get_center())
	var key_name := "produce:" + stove
	if not check((game.call("work_claims") as Dictionary).get(key_name, "") == aid,
			"existing actual named row starts A's trip"):
		finish()
		return
	if not await select_actor(b, bid):
		finish()
		return
	await open_at(origin)
	if not check(menu_action("cancel_personal_meal") == null
			and (game.call("work_claims") as Dictionary).get(key_name, "") == aid,
			"B sees no way to cancel A's named order"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not await select_actor(a, aid):
		finish()
		return
	await open_at(origin)
	var cancel := menu_action("cancel_personal_meal")
	if cancel == null or cancel.text != tr("Cancel personal cooking for %s") % aid:
		finish()
		return
	await click(cancel.get_global_rect().get_center())
	check(not (game.call("work_claims") as Dictionary).has(key_name) and not bool(a.get("has_work_target"))
		and colony.call("cargo_of", aid) == held and (colony.call("cargo_of", bid) as Dictionary).is_empty()
		and colony.call("production_report_as_array") == baseline
		and str(game.call("toast_text")) == tr("Canceled personal cooking for %s") % aid,
		"actual named cancel releases A and preserves the exact berry, B and shared bill")
	finish()
