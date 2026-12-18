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
	print("UF_NAMED_BLUEPRINT_LOG_FETCH %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_NAMED_BLUEPRINT_LOG_FETCH passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-blueprint-log-fetch.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-named-blueprint-log-fetch-") and home.to_lower() == expected.to_lower() \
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
	var storage := ""
	var site := ""
	var origin := Vector2i.ZERO
	var pickup := Vector2i.ZERO
	for which in ["wood_storage", "wood_wall"]:
		for dx in range(-4, 5):
			for dy in range(-4, 5):
				var tile := here + Vector2i(dx, dy)
				if abs(dx) + abs(dy) < 3 or abs(dx) + abs(dy) > 6 \
						or game.call("tile_state", tile) != World.VISIBLE:
					continue
				var gate: Dictionary = colony.call("can_place", which, tile)
				if not bool(gate.get("ok", false)):
					continue
				var goal := tile + Vector2i.DOWN if which == "wood_storage" else tile
				var start := here if which == "wood_storage" else pickup
				var route: Dictionary = game.call("_plan_direct", start, goal, 2000)
				if not bool(route.get("ok", false)):
					continue
				var placed: Dictionary = game.call("place_building", which, tile) if which == "wood_storage" \
					else colony.call("place_blueprint", which, tile)
				if bool(placed.get("ok", false)):
					if which == "wood_storage":
						storage = str(placed.id)
						pickup = goal
					else:
						site = str(placed.id)
						origin = tile
					break
			if (which == "wood_storage" and not storage.is_empty()) or (which == "wood_wall" and not site.is_empty()):
				break
	var needed := int((colony.call("missing_materials", site) as Dictionary).get(LOG, 0))
	const STOCK := 12
	var staged: Dictionary = colony.call("add_storage", storage, LOG, STOCK)
	if not check(not storage.is_empty() and not site.is_empty() and needed > 0
			and int(staged.get("accepted", 0)) == STOCK, "visible warehouse holds logs and separate real site needs them"):
		finish()
		return
	await open_tile(origin)
	var claim := "haul:%s:pickup:%s" % [site, LOG]
	var other := game.get_node("Colonists").get_child(1) as Node2D
	var other_id := str(other.get("stable_id"))
	game.call("select_colonist", 1)
	if not check(str(game.call("selected_colonist_id")) == other_id and other_id != id
			and await click_option("fetch_blueprint_logs", "取")
			and str(game.call("debug_claim_owner", claim)).is_empty()
			and int(colony.call("storage_total", storage, LOG)) == STOCK
			and (colony.call("cargo_of", id) as Dictionary).is_empty()
			and (colony.call("cargo_of", other_id) as Dictionary).is_empty(),
			"a stale offered row for another resident neither claims nor transfers stock"):
		finish()
		return
	game.call("select_colonist", 0)
	await open_tile(origin)
	if not check(await click_option("fetch_blueprint_logs", "取") and str(game.call("debug_claim_owner", claim)) == id
			and str(actor.get("work_building_id")) == site
			and str(actor.get("work_kind")) == "haul_fetch"
			and int(colony.call("storage_total", storage, LOG)) == STOCK
			and (colony.call("cargo_of", id) as Dictionary).is_empty(),
			"real right click reserves for the same named resident without deducting stock before arrival"):
		finish()
		return
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for i in 1100:
		if int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == needed:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(int(colony.call("storage_total", storage, LOG)) == STOCK - needed
			and int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == needed
			and (colony.call("cargo_of", id) as Dictionary).is_empty()
			and str(game.call("debug_claim_owner", claim)).is_empty(),
			"same resident really carries the exact logs from this warehouse into this site")
	finish()
