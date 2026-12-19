extends SceneTree

## One separate Windows check: an ordinary non-drag building never shows a batch entry.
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
	print("UF_MOUSE_BATCH_SINGLE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_MOUSE_BATCH_SINGLE passed=%d total=%d" % [passed, total])
	quit(0 if total == 1 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-mouse-batch-single.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-mouse-batch-single-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func wheel(pos: Vector2, step: MouseButton) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.global_position = pos
	event.pressed = true
	event.button_index = step
	event.factor = 1.0
	root.push_input(event, true)
	await frames(3)


func _setup(stage: int) -> void:
	print("UF_MOUSE_BATCH_SINGLE_SETUP stage=%d" % stage)
	finish()


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-mouse-batch-single"]) \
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
	var build := hud.find_child("BuildButton", true, false) as Button
	if build == null or not build.is_visible_in_tree():
		_setup(2)
		return
	var before: int = int(game.call("building_count"))
	await click(build.get_global_rect().get_center())
	var category := hud.find_child("Category_function", true, false) as Button
	if category == null or not category.is_visible_in_tree():
		_setup(2)
		return
	await click(category.get_global_rect().get_center())
	await frames(8)
	var status: Dictionary = game.call("architect_status")
	if status.get("state", "") != "menu" or status.get("category", "") != "function":
		_setup(3)
		return
	var scroller := hud.get_node_or_null("ArchitectPanel/Menu/Scroll") as ScrollContainer
	var storage := hud.find_child("Building_wood_storage", true, false) as Button
	if scroller == null or storage == null or storage.disabled:
		_setup(3)
		return
	var view: Rect2 = scroller.get_global_rect().grow(-6)
	for _scroll in 20:
		var aim: Vector2 = storage.get_global_rect().get_center()
		if view.has_point(aim):
			break
		await wheel(view.get_center(), MOUSE_BUTTON_WHEEL_DOWN if aim.y > view.end.y else MOUSE_BUTTON_WHEEL_UP)
	if not view.has_point(storage.get_global_rect().get_center()):
		_setup(4)
		return
	await click(storage.get_global_rect().get_center())
	await frames(7)
	status = game.call("architect_status")
	if status.get("state", "") != "placing" or status.get("type_id", "") != Buildings.TYPE_WOOD_STORAGE:
		_setup(5)
		return
	var batch := hud.find_child("MouseBatchPlacement", true, false) as Button
	check(batch != null and not batch.is_visible_in_tree() \
		and not bool(status.get("supports_batch", true)) \
		and not bool(status.get("mouse_batch_armed", true)) and int(game.call("building_count")) == before,
		"real mouse-selected wood storage has no batch placement option")
	finish()
