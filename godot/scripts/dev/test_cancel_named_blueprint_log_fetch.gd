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
	print("UF_CANCEL_NAMED_BLUEPRINT_LOG_FETCH %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_CANCEL_NAMED_BLUEPRINT_LOG_FETCH passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cancel-named-blueprint-log-fetch.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-cancel-named-blueprint-log-fetch-") and home.to_lower() == expected.to_lower() \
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
	var settings: Object = game.call("work_settings_object")
	settings.call("set_priority", id, "hauling", 1)
	game.call("select_colonist", 0)
	const LOG := "wood.log"
	var sites: Array[Dictionary] = []
	var storage := ""
	var pickup := Vector2i.ZERO
	for kind in ["wood_storage", "wood_wall", "wood_wall"]:
		var made := false
		for dx in range(-4, 5):
			for dy in range(-4, 5):
				var tile := here + Vector2i(dx, dy)
				if abs(dx) + abs(dy) < 3 or abs(dx) + abs(dy) > 6 \
						or game.call("tile_state", tile) != World.VISIBLE:
					continue
				if kind == "wood_wall" and tile.distance_to(pickup) < 3.0:
					continue
				var gate: Dictionary = colony.call("can_place", kind, tile)
				if not bool(gate.get("ok", false)):
					continue
				var goal := tile + Vector2i.DOWN if kind == "wood_storage" else tile
				var from := here if kind == "wood_storage" else pickup
				var path: Dictionary = game.call("_plan_direct", from, goal, 2000)
				if not bool(path.get("ok", false)):
					continue
				var placed: Dictionary = game.call("place_building", kind, tile) if kind == "wood_storage" \
					else colony.call("place_blueprint", kind, tile)
				if not bool(placed.get("ok", false)):
					continue
				if kind == "wood_storage":
					storage = str(placed.id)
					pickup = goal
				else:
					sites.append({"id": str(placed.id), "tile": tile})
				made = true
				break
			if made:
				break
	var staged: Dictionary = colony.call("add_storage", storage, LOG, 12)
	if not check(sites.size() == 2 and int(staged.get("accepted", 0)) == 12,
			"two distinct incomplete sites and an existing stocked warehouse"):
		finish()
		return
	var first := str(sites[0].id)
	var second := str(sites[1].id)
	var key := "haul:%s:pickup:%s" % [first, LOG]
	await open_tile(sites[0].tile)
	if not check(await click_option("fetch_blueprint_logs", "取") and str(game.call("debug_claim_owner", key)) == id,
			"actual named menu starts the targeted request"):
		finish()
		return
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for i in 900:
		if str(actor.get("work_kind")) == "haul" and not (colony.call("cargo_of", id) as Dictionary).is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var cargo: Dictionary = colony.call("cargo_of", id)
	var before: Dictionary = colony.call("delivered_of", first)
	var stock_before := int(colony.call("storage_total", storage, LOG))
	await open_tile(sites[0].tile)
	if not check(str(actor.get("work_kind")) == "haul" and int(cargo.get("count", 0)) > 0
			and await click_option("cancel_named_blueprint_log_fetch", "取消这次原木送料")
			and (colony.call("cargo_of", id) as Dictionary) == cargo
			and (colony.call("delivered_of", first) as Dictionary) == before
			and int(colony.call("storage_total", storage, LOG)) == stock_before
			and str(colony.call("building_state", first)) == "blueprint"
			and str(game.call("debug_claim_owner", key)).is_empty()
			and not bool(actor.get("has_work_target")),
			"cancel on the in-transit leg leaves cargo and same incomplete blueprint intact immediately"):
		finish()
		return
	await open_tile(sites[1].tile)
	check(await click_option("deliver_blueprint", "交付")
			and str(actor.get("work_building_id")) == second
			and (colony.call("cargo_of", id) as Dictionary) == cargo
			and bool(game.call("is_simulation_paused")),
			"same resident can take a different order with the original stack while paused")
	finish()
