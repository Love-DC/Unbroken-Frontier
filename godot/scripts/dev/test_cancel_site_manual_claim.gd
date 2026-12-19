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
	print("UF_CANCEL_SITE_MANUAL_CLAIM %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_CANCEL_SITE_MANUAL_CLAIM passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cancel-site-manual-claim.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-cancel-site-manual-claim-") and home.to_lower() == expected.to_lower() \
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
	var id := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	const SITE := "wood_wall"
	const WOOD := "wood.log"
	var sites: Array[Dictionary] = []
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := here + Vector2i(dx, dy)
			if abs(dx) + abs(dy) < 3 or abs(dx) + abs(dy) > 6 \
					or game.call("tile_state", tile) != World.VISIBLE:
				continue
			var gate: Dictionary = colony.call("can_place", SITE, tile)
			if not bool(gate.get("ok", false)):
				continue
			var route: Dictionary = game.call("_plan_direct", here, tile, 2000)
			if not bool(route.get("ok", false)):
				continue
			var placed: Dictionary = colony.call("place_blueprint", SITE, tile)
			if bool(placed.get("ok", false)):
				sites.append({"tile": tile, "id": str(placed.get("id", ""))})
			if sites.size() == 2:
				break
		if sites.size() == 2:
			break
	game.call("select_colonist", 0)
	var added: Dictionary = colony.call("add_cargo", id, WOOD, 1)
	var cargo: Dictionary = colony.call("cargo_of", id)
	if not check(sites.size() == 2 and bool(added.get("ok", false)) and not cargo.is_empty(),
			"two unfinished sites with a selected resident carrying real wood"):
		finish()
		return
	var first := str(sites[0].id)
	var second := str(sites[1].id)
	var first_key := "haul:%s:deliver:%s" % [first, id]
	var second_key := "haul:%s:deliver:%s" % [second, id]
	await open_tile(sites[0].tile)
	if not check(await click_option("deliver_blueprint", "交付")
			and str(game.call("debug_claim_owner", first_key)) == id,
			"actual context menu starts a named manual delivery while paused"):
		finish()
		return
	await open_tile(sites[0].tile)
	if not check(await click_option("demolish", "拆除")
			and str(game.call("debug_claim_owner", first_key)).is_empty()
			and not bool(actor.get("has_work_target"))
			and (colony.call("cargo_of", id) as Dictionary) == cargo,
			"cancel frees the same resident immediately and retains exact cargo without a tick"):
		finish()
		return
	await open_tile(sites[1].tile)
	check(await click_option("deliver_blueprint", "交付")
			and str(game.call("debug_claim_owner", second_key)) == id
			and str(actor.get("work_building_id")) == second
			and bool(game.call("is_simulation_paused")),
			"direct the same resident to the second site without unpausing")
	finish()
