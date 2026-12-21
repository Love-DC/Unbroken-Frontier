extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const State := preload("res://scripts/world/colony_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SET_PRIORITY := "Prioritize delivery and construction here"
const CLEAR_PRIORITY := "Clear automatic construction priority"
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
	print("UF_AUTO_CONSTRUCTION_PRIORITY %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_AUTO_CONSTRUCTION_PRIORITY passed=%d total=%d" % [passed, total])
	quit(0 if total == 7 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-auto-construction-priority.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-auto-construction-priority-") and home.to_lower() == expected.to_lower() \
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
	var other := game.get_node("Colonists").get_child(1) as Node2D
	var id := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var settings: Object = game.call("work_settings_object")
	const WALL := "wood_wall"
	const WOOD := "wood.log"
	var sites: Array[Dictionary] = []
	for want in [false, true]:
		var placed_one := false
		for dx in range(-6, 7):
			for dy in range(-6, 7):
				var tile := here + Vector2i(dx, dy)
				var distance := maxi(absi(dx), absi(dy))
				if (want and distance != 5) or (not want and distance != 2) \
						or game.call("tile_state", tile) != World.VISIBLE:
					continue
				if not bool((colony.call("can_place", WALL, tile) as Dictionary).get("ok", false)):
					continue
				var path: Dictionary = game.call("_plan_adjacent", here, tile, 8, 2000, {}, {tile: true})
				if not bool(path.get("ok", false)) or (want and (sites.is_empty()
						or float(path.get("cost", 0.0)) <= float(sites[0].cost))):
					continue
				var bp: Dictionary = colony.call("place_blueprint", WALL, tile)
				if not bool(bp.get("ok", false)):
					continue
				var site := str(bp.id)
				var bill: Dictionary = colony.call("build_materials", site)
				var delivered: Dictionary = colony.call("deliver_material", site, WOOD, int(bill.get(WOOD, 0)))
				if bool(delivered.get("ok", false)):
					sites.append({"id": site, "tile": tile, "cost": float(path.cost)})
					placed_one = true
					break
			if placed_one:
				break
	var builder_policy := str(settings.call("create_profile", "Build only", {"construction": 1}))
	var other_policy := str(settings.call("create_profile", "No work", {}))
	settings.call("assign", id, builder_policy)
	settings.call("assign", str(other.get("stable_id")), other_policy)
	var no_selected: Array[String] = []
	game.call("_set_world_selection", no_selected, "")
	if not check(sites.size() == 2 and float(sites[1].cost) > float(sites[0].cost)
			and game.call("work_priority_of", id, "construction") == 1
			and game.call("work_priority_of", str(other.get("stable_id")), "construction") == 0,
			"two fully supplied reachable sites, with one eligible builder and a nearer candidate"):
		finish()
		return
	var near := str(sites[0].id)
	var far := str(sites[1].id)
	var key := "build:" + far
	await open_tile(sites[1].tile)
	var expected_label := tr(SET_PRIORITY)
	var marked := await click_option("automatic_construction_priority", expected_label)
	if not check(expected_label != SET_PRIORITY and marked and str(game.call("selected_colonist_id")).is_empty()
			and str(game.call("debug_claim_owner", key)).is_empty()
			and str(colony.call("preferred_construction_site")) == far,
			"localized menu sets the preference without claiming a worker"):
		finish()
		return
	var payload: Dictionary = colony.call("serialize")
	var restored := State.new()
	var ignored := State.new()
	var stale: Dictionary = payload.duplicate(true)
	stale["preferred_construction_site"] = "not-a-real-site"
	var restored_ok := check(restored.deserialize(payload) and restored.preferred_construction_site() == far,
			"valid preference survives the colony snapshot round trip")
	var invalid_ok := check(ignored.deserialize(stale) and ignored.preferred_construction_site().is_empty(),
			"invalid optional preference clears without refusing the colony snapshot")
	if not restored_ok or not invalid_ok:
		finish()
		return
	game.call("set_simulation_paused", false)
	game.call("debug_dispatch_now")
	game.call("set_simulation_paused", true)
	if not check(str(game.call("debug_claim_owner", key)) == id
			and str(actor.get("work_source")) == "auto" and str(actor.get("work_building_id")) == far
			and str(game.call("debug_claim_owner", "build:" + near)).is_empty(),
			"real automatic dispatcher assigns the farther marked site before the closer eligible site"):
		finish()
		return
	await open_tile(sites[1].tile)
	var clear_label := tr(CLEAR_PRIORITY)
	var cleared := await click_option("automatic_construction_priority", clear_label)
	cleared = cleared and clear_label != CLEAR_PRIORITY
	var held := str(game.call("debug_claim_owner", key)) == id and str(actor.get("work_building_id")) == far
	check(cleared and str(colony.call("preferred_construction_site")).is_empty() and held
			and str(colony.call("building_state", near)) == "blueprint",
			"clearing the active site's preference leaves its assigned builder and the other blueprint alone")
	finish()
