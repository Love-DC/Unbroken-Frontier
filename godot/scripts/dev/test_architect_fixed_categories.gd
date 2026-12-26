extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var narrow_label_probe := false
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
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	var marker := "UF_ARCHITECT_NARROW_LABEL" if narrow_label_probe else "UF_ARCHITECT_FIXED_CATEGORIES"
	print("%s passed=%d total=%d" % [marker, passed, total])
	quit(0 if total == (7 if narrow_label_probe else 6) and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

func click_named(name: String) -> bool:
	var b := visible_button(name)
	if b == null:
		return false
	await click(b.get_global_rect().get_center())
	return true

func run() -> void:
	narrow_label_probe = "--uf-architect-narrow-label" in OS.get_cmdline_user_args()
	if not exact_native_window("uf-architect-fixed") \
			or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "official menu fresh colony with original identities"):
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
	TranslationServer.set_locale("zh_CN" if narrow_label_probe else "en")
	await frames(55)
	if bool(hud.call("guide_visible")):
		if not await click_named("GuideStartButton"):
			finish()
			return
	if not check(await click_named("BuildButton"), "real Build button opens Architect"):
		finish()
		return
	await frames(12)
	var panel := hud.find_child("ArchitectPanel", true, false) as Control
	var scroll := panel.find_child("Scroll", true, false) as ScrollContainer if panel != null else null
	var tabs := panel.find_child("Categories", true, false) as HFlowContainer if panel != null else null
	if not check(scroll != null and tabs != null and scroll.is_visible_in_tree() and tabs.is_visible_in_tree()
			and not scroll.is_ancestor_of(tabs), "category tabs are outside the building-list scroll"):
		finish()
		return
	if narrow_label_probe:
		await check_narrow_label(scroll)
		finish()
		return
	var zones := tabs.get_node_or_null("Category_zones") as Button
	if zones == null:
		finish()
		return
	var initial_center := zones.get_global_rect().get_center()
	var initial_scroll := scroll.scroll_vertical
	var at := scroll.get_global_rect().intersection(root.get_visible_rect()).get_center()
	for tick in 16:
		await motion(at, at)
		var wheel := InputEventMouseButton.new()
		wheel.position = at
		wheel.global_position = at
		wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
		wheel.pressed = true
		wheel.factor = 1.0
		root.push_input(wheel, true)
		# Windows Godot generates a wheel release immediately after the press.
		# Without it, Viewport keeps mouse focus on the scrolled control.
		var wheel_up := wheel.duplicate() as InputEventMouseButton
		wheel_up.pressed = false
		root.push_input(wheel_up, true)
		await frames(4)
	if not check(scroll.scroll_vertical > initial_scroll and zones.get_global_rect().get_center().distance_to(initial_center) < 1.0
			and panel.get_global_rect().intersection(root.get_visible_rect()).has_point(initial_center),
			"mouse wheel scrolls the building list but the Zones tab stays visible"):
		finish()
		return
	var center := zones.get_global_rect().get_center()
	await motion(center, center)
	await frames(2)
	var hovered: Control = root.gui_get_hovered_control()
	var hovered_zones := hovered == zones or (hovered != null and zones.is_ancestor_of(hovered))
	var pressed_witness := [false]
	zones.pressed.connect(func() -> void: pressed_witness[0] = true)
	await click(center)
	await frames(12)
	var mark := hud.find_child("MarkStockpile", true, false) as Button
	var selected_zones := str((game.call("architect_status") as Dictionary).get("category", "")) == "zones"
	var shown := mark != null and mark.is_visible_in_tree()
	var inside := shown and scroll.get_global_rect().has_point(mark.get_global_rect().get_center())
	print("UF_ARCHITECT_ZONE_INPUT hover=%d pressed=%d zones=%d shown=%d clip=%d" % [
		int(hovered_zones), int(pressed_witness[0]), int(selected_zones), int(shown), int(inside)
	])
	if not check(selected_zones and shown and inside,
			"real click on fixed Zones tab reveals the stockpile tool"):
		finish()
		return
	await click(mark.get_global_rect().get_center())
	await frames(12)
	check(not tabs.is_visible_in_tree(), "real stockpile tool click closes category tabs")
	finish()

func check_narrow_label(scroll: ScrollContainer) -> void:
	var status: Dictionary = game.call("architect_status")
	var chosen: Dictionary = status.get("selected", {})
	var type_id := str(chosen.get("type_id", ""))
	var row := visible_button("Building_" + type_id)
	if not check(DisplayServer.window_get_size() == Vector2i(900, 600)
			and TranslationServer.get_locale() == "zh_CN" and row != null and not type_id.is_empty(),
			"chosen building row exists in the compact Chinese Build menu"):
		return
	var clip := scroll.get_global_rect().intersection(root.get_visible_rect())
	var row_rect := row.get_global_rect()
	if not check(row.clip_text and row.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS
			and clip.encloses(row_rect), "ellipsis-enabled row fits entirely inside the scroll viewport"):
		return
	var center := row_rect.get_center()
	await motion(center, center)
	await frames(2)
	var hover := root.gui_get_hovered_control()
	var cost := str(chosen.get("cost", ""))
	if not check((hover == row or (hover != null and row.is_ancestor_of(hover)))
			and not cost.is_empty() and row.get_tooltip() == row.text and row.get_tooltip().contains(cost),
			"hovered row offers untruncated building title and material cost"):
		return
	await click(center)
	await frames(4)
	var after: Dictionary = game.call("architect_status")
	check(str(after.get("state", "")) != "menu" and str(after.get("type_id", "")) == type_id,
		"real click selects the same building type for placement")


static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()
