extends SceneTree

## Official new colony, named resident shown and selected through the real portrait list.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")


const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("PORTRAIT_RESIDENT_NAME %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PORTRAIT_RESIDENT_NAME passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-portrait-resident-name.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-portrait-resident-name-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not ck(await click_node("CreateColony", current_scene), "formal menu starts a fresh colony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	hud.call("refresh_now")
	# Compare two settled layouts; changing locale can resize both buttons deferred.
	await frames(8)
	var ids: Array = game.call("_living_ids")
	if ids.size() < 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var before: Rect2 = hud.call("colonist_strip_button_rect", id)
	var other_before: Rect2 = hud.call("colonist_strip_button_rect", other_id)
	await frames(4)
	var same_first: Rect2 = hud.call("colonist_strip_button_rect", id)
	var same_second: Rect2 = hud.call("colonist_strip_button_rect", other_id)
	var baseline_settled: bool = before == same_first and other_before == same_second
	var colony: Object = game.call("colony_object")
	var population: Object = colony.get("_population")
	var records: Array = population.call("serialize")
	var roster_name := "阿弥·西境 — " + "测试长姓名".repeat(14)
	for record: Dictionary in records:
		if str(record.get("id", "")) == id:
			record["name"] = roster_name
	if not ck(bool(population.call("deserialize", records)) and before.has_area() and other_before.has_area() and baseline_settled,
		"existing population identity is edited in the isolated fixture"):
		finish()
		return
	hud.call("refresh_now")
	await frames(8)
	var buttons: Dictionary = hud.get("_colonist_strip_buttons")
	var first := buttons.get(id) as Button
	var second := buttons.get(other_id) as Button
	if not ck(first != null and second != null and first.text.begins_with(roster_name + "\n") \
		and first.tooltip_text.begins_with("%s (%s)" % [roster_name, id]) \
		and not second.text.begins_with(roster_name),
		"the visible button and full tooltip use that resident's current roster name"):
		finish()
		return
	var after: Rect2 = hud.call("colonist_strip_button_rect", id)
	var other_after: Rect2 = hud.call("colonist_strip_button_rect", other_id)
	var first_widened := after.size.x > before.size.x + 0.01
	var second_widened := other_after.size.x > other_before.size.x + 0.01
	var no_expansion := not first_widened and not second_widened
	var scroll := hud.get("_colonist_strip_scroll") as Control
	var centers_fit := scroll.get_global_rect().has_point(after.get_center()) and scroll.get_global_rect().has_point(other_after.get_center())
	var disjoint := not after.intersects(other_after)
	print("UF_PORTRAIT_RESIDENT_LAYOUT width=%d fit=%d disjoint=%d clip=%d first_widened=%d second_widened=%d" % [
		int(no_expansion), int(centers_fit), int(disjoint), int(first.clip_text), int(first_widened), int(second_widened)])
	# Different glyph metrics can change text height without widening the strip.
	if not ck(no_expansion and centers_fit and disjoint and first.clip_text,
		"the long name does not expand or overlap the two portraits"):
		finish()
		return
	await mouse(other_after.get_center())
	var chose_other := str(game.call("selected_colonist_id")) == other_id
	await mouse(after.get_center())
	ck(chose_other and str(game.call("selected_colonist_id")) == id \
		and first.button_pressed and not second.button_pressed, "each real mouse click still selects its stable resident ID")
	finish()
