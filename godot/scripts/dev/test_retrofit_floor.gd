extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const State := preload("res://scripts/world/colony_state.gd")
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
	print("UF_RETROFIT_FLOOR %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_RETROFIT_FLOOR passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-retrofit-floor.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-retrofit-floor-") and home.to_lower() == expected.to_lower() \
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
	await click(screen(world))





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
	var sites: Array[Dictionary] = []
	for scenario: Dictionary in [{"type": BED}, {"type": "wood_chair"}, {"type": "wood_table"},
			{"type": "wood_wall"}, {"type": "wood_chair", "unfinished": true}]:
		var fixture := str(scenario.type)
		var unfinished := bool(scenario.get("unfinished", false))
		var made := false
		for dx in range(-4, 5):
			for dy in range(-4, 5):
				var t := here + Vector2i(dx, dy)
				if abs(dx) + abs(dy) < 3 or abs(dx) + abs(dy) > 6 or game.call("tile_state", t) != World.VISIBLE:
					continue
				if not bool((colony.call("can_place", fixture, t) as Dictionary).get("ok", false)):
					continue
				var f: Dictionary = colony.call("place_blueprint", fixture, t) if unfinished \
					else game.call("place_building", fixture, t)
				if bool(f.get("ok", false)):
					sites.append({"id": str(f.id), "tile": t})
					made = true
					break
			if made:
				break
	if not check(sites.size() == 5
			and bool((colony.call("can_place", FLOOR, sites[0].tile) as Dictionary).get("ok", false))
			and bool((colony.call("can_place", FLOOR, sites[1].tile) as Dictionary).get("ok", false))
			and not bool((colony.call("can_place", FLOOR, sites[2].tile) as Dictionary).get("ok", false))
			and not bool((colony.call("can_place", FLOOR, sites[3].tile) as Dictionary).get("ok", false))
			and not bool((colony.call("can_place", FLOOR, sites[4].tile) as Dictionary).get("ok", false)),
			"finished bed and chair allow retrofit; table, wall and unfinished chair remain blocked"):
		finish()
		return
	var tile: Vector2i = sites[0].tile
	var bed_id := str(sites[0].id)
	game.call("toggle_architect")
	var picked: Dictionary = game.call("choose_building", FLOOR)
	await open_tile(tile)
	var floor: Dictionary = colony.call("floor_at_tile", tile)
	var floor_id := str(floor.get("id", ""))
	if not check(bool(picked.get("ok", false)) and floor_id != "" and floor.get("state") == "blueprint"
			and str((colony.call("building_at_tile", tile) as Dictionary).get("id", "")) == bed_id,
			"Architect places normal floor on the same cell without replacing or moving the bed"):
		finish()
		return
	var restored := State.new()
	if not check(restored.deserialize(colony.call("serialize"))
			and str(restored.floor_at_tile(tile).get("id", "")) == floor_id
			and str(restored.building_at_tile(tile).get("id", "")) == bed_id
			and restored.building_state(floor_id) == "blueprint",
			"existing save format roundtrips overlapping unfinished floor and completed bed"):
		finish()
		return
	var delivered := restored.deliver_material(floor_id, "wood.log", 1)
	var completed := restored.advance_construction(floor_id, 10.0)
	var finished := State.new()
	check(bool(delivered.get("ok", false)) and bool(completed.get("completed", false))
			and finished.deserialize(restored.serialize())
			and finished.building_state(floor_id) == "complete"
			and str(finished.floor_at_tile(tile).get("id", "")) == floor_id
			and str(finished.building_at_tile(tile).get("id", "")) == bed_id,
			"normal supply and progress finish the standard floor; both IDs survive another roundtrip")
	finish()
