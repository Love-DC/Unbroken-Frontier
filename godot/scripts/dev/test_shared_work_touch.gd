extends SceneTree
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
var total := 0
var hits := 0
var world: Node
const MINING := "mining"
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func check(ok: bool, label: String) -> bool:
	total += 1
	hits += int(ok)
	print("UF_IDENTITY_TOUCH ", "PASS " if ok else "FAIL ", label)
	return ok

func finish() -> void:
	print("UF_IDENTITY_TOUCH ", hits, "/", total, " viewport=", root.size)
	quit(0 if hits == total and total == 16 else 1)

func finger(at: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = 0
	event.position = at
	event.pressed = pressed
	event.window_id = root.get_window_id()
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await frames(2)

func tap(at: Vector2) -> void:
	await finger(at, true)
	await finger(at, false)
	await frames(3)

func swipe(from: Vector2, to: Vector2) -> void:
	await finger(from, true)
	var previous := from
	for i in range(1, 9):
		var at := from.lerp(to, i / 8.0)
		var event := InputEventScreenDrag.new()
		event.index = 0
		event.position = at
		event.relative = at - previous
		event.screen_relative = event.relative
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await frames(2)
		previous = at
	await finger(to, false)
	await frames(14)

func control(p: Node, n: String) -> Control:
	return p.find_child(n, true, false) as Control

func hit_rect(item: Control) -> Rect2:
	if item == null or not item.is_visible_in_tree():
		return Rect2()
	var area := item.get_global_rect().intersection(root.get_visible_rect())
	var ancestor := item.get_parent()
	while ancestor is Control:
		if ancestor.clip_contents:
			area = area.intersection(ancestor.get_global_rect())
		ancestor = ancestor.get_parent()
	return area

func press(item: Control) -> bool:
	var area := hit_rect(item)
	if area.size.y < 14 or area.size.x < 14 or (item is BaseButton and item.disabled):
		print("UF_IDENTITY_TOUCH not tappable ", item.name if item else "(null)", " actual ", item.get_global_rect() if item else Rect2(), " clipped ", area)
		return false
	await tap(area.get_center())
	return true

func profile(id: String) -> String:
	return str(world.call("work_profile_of", id))

func priority(id: String) -> int:
	return int(world.call("get_work_priority", id, MINING))

func run() -> void:
	root.size = Vector2i(844, 390)
	if Guard.exact_home("uf-shared-work-touch.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(30)
	if not check(await press(control(current_scene, "ColoniesButton")) and await press(control(current_scene, "CreateColony")), "official menu new colony via touch"):
		finish()
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if world == null or not world.has_method("session_slot") or world.call("load_failed"):
		check(false, "official colony entered")
		finish()
		return
	var hud := world.get_node("HUD")
	await frames(22)
	if hud.call("guide_visible"):
		await press(control(hud, "GuideStartButton"))
	await press(control(hud, "PauseButton"))
	if not check(await press(control(hud, "ColonistsWorkButton")) and hud.call("roster_visible"), "real tap opens Compact work panel"):
		finish()
		return
	var ids: Array = world.call("colonist_ids")
	var a: String = ids[0]
	var b: String = ids[1]
	var original := profile(a)
	var grid := control(hud, "SharedWorkGrid")
	var switch := control(hud, "WorkViewSwitch")
	var outer := control(hud, "RosterPanel").find_child("Rows", true, false).get_parent() as ScrollContainer
	var cell: Control = grid.call("cell_for", original, MINING) as Control
	print("UF_IDENTITY_TOUCH area=", outer.get_global_rect(), " scroll=", outer.scroll_vertical, " switch=", hit_rect(switch), " cell=", hit_rect(cell))
	if not check(original == profile(b) and cell != null, "both residents initially share one row"):
		finish()
		return
	check(outer.scroll_vertical == 0 and hit_rect(switch).has_area() and hit_rect(cell).has_area(),
		"first frame exposes the priority grid and fixed binding switch")
	var old := priority(a)
	var at := hit_rect(cell).get_center()
	await swipe(at, at + Vector2(17, 0))
	check(priority(a) == old and priority(b) == old,
		"finger drag starting and ending in the priority cell does not change it")
	var requested := (old + 1) % 5
	var cell_click := await press(cell)
	check(cell_click and priority(a) == requested and priority(b) == requested, "touch priority changes both members immediately")
	check(profile(a) == original and profile(b) == original and (world.call("work_profile_report") as Array).size() == 1, "priority touch does not bind/create an identity")
	var second: Dictionary = world.call("create_work_profile", "Test alternate role")
	var target: Control = grid.call("target_for", str(second.id))
	await frames(20)
	target = grid.call("target_for", str(second.id))
	check(second.ok and target != null, "explicit alternative identity fixture")
	if not check(await press(switch) and not grid.is_visible_in_tree(), "real touch switches to binding from panel header"):
		finish()
		return
	var picker := control(hud, "WorkBindingTarget") as OptionButton
	var assign := control(hud, "WorkAssignSelected") as Button
	print("UF_IDENTITY_TOUCH binding area=", outer.get_global_rect(), " picker=", hit_rect(picker), " assign=", hit_rect(assign), " offset=", outer.scroll_vertical)
	if not check(await press(picker) and picker.get_popup().visible, "touch opens authoritative identity picker"):
		finish()
		return
	var popup := picker.get_popup()
	var p := Vector2(popup.position) + Vector2(float(popup.size.x) * 0.5, float(popup.size.y) * 0.75)
	await tap(p)
	check(picker.selected == 1 and profile(a) == original and profile(b) == original, "dropdown touch picks a target but never binds")
	var resident: Control
	for row in outer.get_node("Rows").get_children():
		if row.get_meta("tag", "") == "colonist:0":
			resident = row
			break
	var view := outer.get_global_rect()
	var before_scroll := outer.scroll_vertical
	var from := hit_rect(resident).get_center()
	Input.emulate_touch_from_mouse = true
	await swipe(from, Vector2(from.x, view.end.y - 4.0))
	Input.emulate_touch_from_mouse = false
	check(outer.scroll_vertical != before_scroll and (hud.call("roster_selection") as Array).is_empty() \
		and profile(a) == original and profile(b) == original,
		"swipe starting on a resident row scrolls without selecting or binding")
	check(hit_rect(picker).size.y >= 44 and hit_rect(assign).size.y >= 44,
		"identity picker and confirmation remain fixed after scrolling the residents")

	check(await press(resident) and hud.call("roster_selection") == [a] and profile(a) == original, "resident tap selects but does not bind")
	check(await press(assign) and profile(a) == str(second.id) and profile(b) == original, "explicit touch confirmation only changes selected resident")
	check(await press(resident) and await press(switch) and grid.is_visible_in_tree() \
		and await press(control(hud, "CloseWorkPanel")) and await press(control(hud, "ColonistsWorkButton")) \
		and grid.is_visible_in_tree() and (hud.call("roster_selection") as Array).is_empty() \
		and profile(a) == str(second.id) and profile(b) == original,
		"switch back and cancel clears selection without an unexpected assignment")
	finish()
