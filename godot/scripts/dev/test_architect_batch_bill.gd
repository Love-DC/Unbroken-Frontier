extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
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
	print("UF_ARCHITECT_BATCH_BILL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ARCHITECT_BATCH_BILL passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-architect-batch-bill.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-architect-batch-bill-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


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
	var origins: Array[Vector2i] = []
	for dx in range(-4, 3):
		for dy in range(-3, 4):
			var start := here + Vector2i(dx, dy)
			if abs(dx) + abs(dy) < 3:
				continue
			var fits := true
			for offset in range(3):
				var tile := start + Vector2i(offset, 0)
				var gate: Dictionary = colony.call("can_place", FLOOR, tile)
				if game.call("tile_state", tile) != World.VISIBLE or not bool(gate.get("ok", false)):
					fits = false
					break
			if fits:
				origins.append(start)
				break
		if not origins.is_empty():
			break
	if origins.is_empty():
		finish()
		return
	var from := origins[0]
	var blocked: Dictionary = game.call("place_building", FLOOR, from + Vector2i.RIGHT)
	game.call("toggle_architect")
	var choice: Dictionary = game.call("choose_building", FLOOR)
	var mode: Object = game.get("architect")
	var before: Array = game.call("blueprint_ids")
	if not check(bool(blocked.get("ok", false)) and bool(choice.get("ok", false))
			and bool(mode.call("begin_drag", from)), "controlled three-tile floor drag with one existing floor"):
		finish()
		return
	mode.call("set_origin", from + Vector2i(2, 0))
	hud.call("refresh_now")
	var summary := "%d × %s → %d %s" % [2, Text.building_name(FLOOR), 2, Text.item_name("wood.log")]
	if not check(str(hud.call("_architect_text")).contains(summary),
			"live Architect card prices only the two buildable tiles"):
		finish()
		return
	mode.call("cancel_drag")
	hud.call("refresh_now")
	check(not str(hud.call("_architect_text")).contains(summary)
			and (game.call("blueprint_ids") as Array) == before,
			"cancel the preview clears batch cost without adding a blueprint")
	finish()
