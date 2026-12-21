extends SceneTree

## Native-window input probe. A single seeded pile isolates selection and order behavior.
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
	print("UF_SINGLE_RESIDENT_PICKUP %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_SINGLE_RESIDENT_PICKUP passed=%d total=%d" % [passed, total])
	quit(0 if total == (6 if "--cancel-ground-pickup" in OS.get_cmdline_user_args() else 4) and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-single-resident-pickup.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-single-resident-pickup-") and home.to_lower() == expected.to_lower() \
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


func escape_menu() -> void:
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape, true)
	await process_frame
	escape = InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	root.push_input(escape, true)
	await process_frame


func has_pickup_action() -> bool:
	for action: Dictionary in (hud.call("context_menu_actions") as Array):
		if str(action.get("id", "")) == "pickup":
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
	if not await menu_button("CreateColony"):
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
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		finish()
		return
	var actor := actors.get_child(0) as Node2D
	var other := actors.get_child(1) as Node2D
	var id := str(actor.get("stable_id"))
	var other_id := str(other.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var alone: Array[String] = [id]
	var both: Array[String] = [id, other_id]
	game.call("select_colonist", 0)
	var pile := here
	const LOG := "wood.log"
	for offset: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3), Vector2i(2, 2)]:
		var tile := here + offset
		if tile == other.call("world_tile") or game.call("tile_state", tile) != World.VISIBLE \
				or not bool(game.call("is_tile_walkable", tile)) or not bool(game.call("_can_reach_pickup", tile)):
			continue
		var before := int(game.call("ground_item_count", tile, LOG))
		if before != 0:
			continue
		game.call("debug_add_ground_items", tile, LOG, 1)
		if int(game.call("ground_item_count", tile, LOG)) == 1:
			pile = tile
			break
	if not check(pile != here, "one reachable visible physical stack"):
		finish()
		return
	var claim := "pickup:%d,%d" % [pile.x, pile.y]
	game.call("_set_world_selection", both, id)
	await open_tile(pile)
	var target: Dictionary = game.call("context_target")
	var report: Dictionary = game.call("context_actions_for_target", target)
	if not check(str(target.get("kind", "")) == "item" and bool(hud.call("context_menu_open")) and not has_pickup_action()
			and (report.get("notes", []) as Array).has("请选择一名居民拾取物品"),
			"visible item menu blocks ambiguous group pickup and gives the Chinese instruction"):
		finish()
		return
	await escape_menu()
	game.call("_set_world_selection", alone, id)
	var at := screen(World.tile_center_world(pile))
	var offer: Dictionary = game.call("context_actions_at_screen", at)
	var offered := false
	for row: Dictionary in (offer.get("actions", []) as Array):
		if str(row.get("id", "")) == "pickup":
			offered = str(row.get("actor_id", "")) == id
	var other_work := str(other.get("work_kind"))
	game.call("_set_world_selection", both, id)
	var stale: Dictionary = game.call("execute_context_action", "pickup")
	if not check(offered and not bool(stale.get("ok", false))
			and str(game.call("debug_claim_owner", claim)).is_empty()
			and str(other.get("work_kind")) == other_work,
			"adding a second resident with the same primary does not enact an existing offer"):
		finish()
		return
	game.call("_set_world_selection", alone, id)
	await open_tile(pile)
	check(await click_option("pickup", "拾取")
			and str(game.call("debug_claim_owner", claim)) == id
			and str(actor.get("work_kind")) == "pickup"
			and str(other.get("work_kind")) == other_work
			and int(game.call("ground_item_count", pile, LOG)) == 1
			and bool(game.call("is_simulation_paused")),
			"the real menu still assigns exactly one resident while paused without moving the stack")
	if "--cancel-ground-pickup" in OS.get_cmdline_user_args():
		await open_tile(pile)
		var new_order: Dictionary = game.call("command_selected_pickup", pile)
		check(bool(new_order.get("ok", false)) and await click_option("cancel_ground_pickup_at_source", "取消拾取") \
				and str(game.call("debug_claim_owner", claim)) == id and str(actor.get("work_kind")) == "pickup",
				"actual click on stale cancel menu leaves replacement order intact")
		await open_tile(pile)
		check(await click_option("cancel_ground_pickup_at_source", "取消拾取") \
				and str(game.call("debug_claim_owner", claim)).is_empty() \
				and not bool(actor.get("has_work_target")) and not bool(actor.get("has_move_target")) \
				and int(game.call("ground_item_count", pile, LOG)) == 1 \
				and str(other.get("work_kind")) == other_work,
				"actual cancel releases only selected resident, leaves physical stack and other worker")
	finish()
