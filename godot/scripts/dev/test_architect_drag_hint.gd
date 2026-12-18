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
	print("UF_ARCHITECT_DRAG_HINT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ARCHITECT_DRAG_HINT passed=%d total=%d" % [passed, total])
	quit(0 if total == 3 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-architect-drag-hint.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-architect-drag-hint-") and home.to_lower() == expected.to_lower() \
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
	var mode: Object = game.get("architect")
	game.call("toggle_architect")
	var choice: Dictionary = game.call("choose_building", "wood_floor")
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var at: Vector2i = actor.call("world_tile")
	var before: Array = game.call("blueprint_ids")
	# Controlled in-progress preview; synchronous HUD read avoids relying on
	# simulated held-button state, which the controller checks every frame.
	if not bool(choice.get("ok", false)) or not bool(mode.call("begin_drag", at)):
		finish()
		return
	mode.call("set_origin", at + Vector2i(1, 1))
	hud.call("refresh_now")
	if not check(str(hud.call("_architect_text")).contains("右键：取消拖拽")
			and str(hud.call("_toast_or_hint")).contains("松开左键"),
			"active drag panel and footer show release and cancel rather than single click"):
		finish()
		return
	# Send right press before yielding; the existing drag input handler must
	# keep single placement active and must not commit any blueprints.
	var e := InputEventMouseButton.new()
	e.position = root.get_visible_rect().get_center() + Vector2(50, -50)
	e.global_position = e.position
	e.button_index = MOUSE_BUTTON_RIGHT
	e.button_mask = MOUSE_BUTTON_MASK_RIGHT
	e.pressed = true
	root.push_input(e, true)
	hud.call("refresh_now")
	check(not bool(mode.call("dragging")) and bool(mode.call("placing"))
			and (game.call("blueprint_ids") as Array) == before
			and not str(hud.call("_architect_text")).contains("右键：取消拖拽"),
			"right press cancels drag without exiting placement or committing")
	finish()
