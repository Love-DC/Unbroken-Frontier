extends SceneTree

## Controlled Windows HUD predicate: direct production build-state API; no building-menu click.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("UF_MOUSE_BATCH_HUD %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_MOUSE_BATCH_HUD passed=%d total=%d" % [passed, total])
	quit(0 if total == 3 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-mouse-batch-hud.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-mouse-batch-hud-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func _setup(stage: int) -> void:
	print("UF_MOUSE_BATCH_HUD_SETUP stage=%d" % stage)
	finish()


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-mouse-batch-hud"]) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		_setup(0)
		return
	if change_scene_to_file(MENU) != OK:
		_setup(1)
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_setup(1)
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_setup(1)
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_setup(1)
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	game.call("set_simulation_paused", true)
	await frames(85)
	var before: int = int(game.call("building_count"))
	game.call("toggle_architect")
	var floor_choice: Dictionary = game.call("choose_building", Buildings.TYPE_WOOD_FLOOR)
	var armed: bool = game.call("toggle_architect_mouse_batch")
	hud.call("refresh_now")
	var batch := hud.find_child("MouseBatchPlacement", true, false) as Button
	var status: Dictionary = game.call("architect_status")
	if not check(bool(floor_choice.get("ok", false)) and armed and bool(status.get("mouse_batch_armed", false))
			and batch != null and batch.is_visible_in_tree() and batch.button_pressed
			and str(status.get("type_id", "")) == Buildings.TYPE_WOOD_FLOOR, "floor arm is visible and pressed"):
		finish()
		return
	var storage_choice: Dictionary = game.call("choose_building", Buildings.TYPE_WOOD_STORAGE)
	hud.call("refresh_now")
	status = game.call("architect_status")
	check(bool(storage_choice.get("ok", false)) and str(status.get("state", "")) == "placing"
			and str(status.get("type_id", "")) == Buildings.TYPE_WOOD_STORAGE
			and not bool(status.get("supports_batch", true)) and not bool(status.get("mouse_batch_armed", true))
			and not batch.is_visible_in_tree() and not batch.button_pressed,
			"direct non-drag storage assignment hides and resets the real HUD control")
	floor_choice = game.call("choose_building", Buildings.TYPE_WOOD_FLOOR)
	hud.call("refresh_now")
	status = game.call("architect_status")
	check(bool(floor_choice.get("ok", false)) and bool(status.get("supports_batch", false))
			and not bool(status.get("mouse_batch_armed", true))
			and batch.is_visible_in_tree() and not batch.button_pressed and int(game.call("building_count")) == before,
			"returning to floor does not resurrect the previous arm or place a blueprint")
	finish()
