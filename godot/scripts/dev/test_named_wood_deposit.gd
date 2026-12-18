extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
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
	print("UF_NAMED_WOOD_DEPOSIT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_NAMED_WOOD_DEPOSIT passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-wood-deposit.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-named-wood-deposit-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func click_intake(origin: Vector2i, action: String, title: String) -> bool:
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
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or (not title.is_empty() and entry.text != title):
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
	if not check(await menu_button("CreateColony"), "normal menu starts an isolated colony"):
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
	const LOG := "wood.log"
	var colony: Object = game.call("colony_object")
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var other := game.get_node("Colonists").get_child(1) as Node2D
	var id := str(actor.get("stable_id"))
	var other_id := str(other.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var stores: Array[Dictionary] = []
	# Completed warehouses and the actor's initial load are deliberate
	# fixtures. All intake/selection/deposit menu actions are real clicks.
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := here + Vector2i(dx, dy)
			if abs(dx) + abs(dy) < 3 or game.call("tile_state", tile) != World.VISIBLE:
				continue
			if not bool((colony.call("can_place", "wood_storage", tile) as Dictionary).get("ok", false)):
				continue
			var approach: Dictionary = game.call("_plan_direct", here, tile + Vector2i(0, 1), 2000)
			if not bool(approach.get("ok", false)):
				continue
			var made: Dictionary = game.call("place_building", "wood_storage", tile)
			if bool(made.get("ok")):
				stores.append({"tile": tile, "id": str(made.id)})
			if stores.size() == 2:
				break
		if stores.size() == 2:
			break
	if not check(stores.size() == 2 and bool((colony.call("add_cargo", id, LOG, 2) as Dictionary).get("ok", false)),
			"fixture has two reachable lumber stores and exactly one named carrier"):
		finish()
		return
	await frames(12)
	var strip := hud.find_child("ColonistStripPanel", true, false)
	var rows := strip.find_child("Rows", true, false) if strip != null else null
	if rows != null:
		for card in rows.get_children():
			if card is Button and card.get_meta("colonist_id", "") == id and card.is_visible_in_tree():
				await click(card.get_global_rect().get_center())
				break
	var refused: Dictionary = stores[0]
	var chosen: Dictionary = stores[1]
	var cargo: Dictionary = colony.call("cargo_of", id)
	if not check(game.call("selected_colonist_ids") == [id]
			and await click_intake(refused.tile, "wood_intake_planks", "只收木板")
			and not await click_intake(refused.tile, "store_carried_wood", "")
			and colony.call("cargo_of", id) == cargo and colony.call("storage_total", refused.id) == 0,
			"actual disallowed store never offers unloading this resident's logs"):
		finish()
		return
	if bool(hud.call("context_menu_open")):
		await key(KEY_ESCAPE)
	var other_before := [other.get("work_kind"), other.get("work_source"), other.get("path_goal_tile")]
	if not check(await click_intake(chosen.tile, "store_carried_wood", "")
			and str(actor.get("work_kind")) == "store_carried_food"
			and str(actor.get("work_building_id")) == str(chosen.id) and str(actor.get("work_source")) == "manual"
			and other_before == [other.get("work_kind"), other.get("work_source"), other.get("path_goal_tile")]
			and colony.call("cargo_of", id) == cargo,
			"actual allowed-store action binds the named carrier and exact destination before moving"):
		finish()
		return
	var pause_rect: Rect2 = hud.call("time_control_button_rect", "pause")
	await click(pause_rect.get_center())
	for i in 500:
		if int(colony.call("storage_total", chosen.id, LOG)) == 2:
			break
		await process_frame
	check(colony.call("storage_total", chosen.id, LOG) == 2 and colony.call("storage_total", refused.id, LOG) == 0
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and (colony.call("cargo_of", other_id) as Dictionary).is_empty(),
		"actual movement and deposit transfer the full load to the chosen warehouse only")
	finish()
