extends SceneTree
## Godot headless viewport regression. With a fresh /tmp/uf-shared-work.* XDG
## profile, run with -- --write and then -- --read in a fresh process.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const JOB := "mining"
var checks := 0
var failed := 0
var world: Node
var grid: Control


func _initialize() -> void:
	run.call_deferred()


func frames(count: int) -> void:
	for _i in count:
		await process_frame


func click(button: Control, which := MOUSE_BUTTON_LEFT) -> bool:
	if button == null or not button.is_visible_in_tree() or (button is BaseButton and button.disabled):
		return false
	var at := button.get_global_rect().get_center()
	if not root.get_visible_rect().has_point(at):
		return false
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion, true)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = which
		event.pressed = down
		if down:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(event, true)
		await process_frame
	return true


func assign_pointer(at: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	event.pressed = down
	root.push_input(event, true)
	await process_frame


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func expect(ok: bool, label: String) -> bool:
	checks += 1
	failed += int(not ok)
	print("UF_SHARED_GRID %s %s" % ["PASS" if ok else "FAIL", label])
	return ok


func finish() -> void:
	print("UF_SHARED_GRID %d/%d" % [checks - failed, checks])
	quit(0 if failed == 0 else 1)


func cell(id: String, job: String = JOB) -> BaseButton:
	return grid.call("cell_for", id, job) as BaseButton


func level(id: String, job := JOB) -> int:
	return int(world.call("get_work_priority", id, job))


func profile(id: String) -> String:
	return str(world.call("work_profile_of", id))


func profile_count() -> int:
	return (world.call("work_profile_report") as Array).size()


func run() -> void:
	root.size = Vector2i(900, 600)
	var args := OS.get_cmdline_user_args()
	var writing := args == PackedStringArray(["--write"])
	if (not writing and args != PackedStringArray(["--read"])) \
			or DisplayServer.get_name() != "headless" \
			or Guard.exact_home("uf-shared-work.") == "" \
			or (writing == DirAccess.dir_exists_absolute("user://saves")):
		printerr("Run only in isolated headless profile; cold --read follows --write.")
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	if change_scene_to_file(MENU) != OK:
		quit(2)
		return
	await frames(25)
	if not await click(current_scene.find_child("ColoniesButton", true, false) as BaseButton):
		quit(2)
		return
	await frames(8)
	var entry := "CreateColony" if writing else "Load_colony_1"
	if not await click(current_scene.find_child(entry, true, false) as BaseButton):
		quit(2)
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	world = current_scene
	if not expect(world != null and world.has_method("session_slot") and not world.call("load_failed"), "official colony scene loaded"):
		finish()
		return
	var hud := world.get_node("HUD")
	hud.call("dismiss_guide")
	world.call("set_simulation_paused", true)
	await frames(60)
	await key(KEY_P)
	await frames(4)
	grid = hud.find_child("SharedWorkGrid", true, false) as Control
	if not expect(grid != null and grid.is_visible_in_tree(), "P opens visible shared work grid"):
		finish()
		return
	var ids: Array = world.call("colonist_ids")
	if not expect(ids.size() >= 2, "two live starter residents available"):
		finish()
		return
	var first := str(ids[0])
	var second := str(ids[1])
	var original := profile(second)
	var original_count := profile_count()
	var original_cell := cell(original)
	if not expect(original_cell != null and root.get_visible_rect().has_point(original_cell.get_global_rect().get_center()), "shared cell fits at 900x600"):
		finish()
		return
	if not writing:
		var right := cell(original, "foraging")
		print("UF_SHARED_GRID_RIGHT rect=", right.get_global_rect(), " grid=", right.get_parent().get_global_rect(), " clip=", right.get_parent().get_parent().get_global_rect(), " cell min=", right.get_combined_minimum_size())
		expect(level(first) == 1 and level(second) == 4, "cold Continue restores authoritative priorities")
		expect(profile(first) != original and profile_count() == 2, "cold Continue retains explicit assignment, with no extra profile")
		expect(original_cell.text.begins_with("4") and cell(profile(first)).text.begins_with("1"), "cold grid shows the saved identities")
		finish()
		return
	expect(profile(first) == original and original_count == 1, "both residents initially share one identity")
	var other := level(first, "hauling")
	var before := level(first)
	var next := (before + 1) % 5
	var clicked := await click(original_cell)
	expect(clicked and level(first) == next and level(second) == next, "one left click updates both shared members")
	expect(profile(first) == original and profile(second) == original and profile_count() == original_count, "shared edit never splits or copies a profile")
	expect(level(first, "hauling") == other and level(second, "hauling") == other, "other job unchanged")
	clicked = await click(original_cell, MOUSE_BUTTON_RIGHT)
	expect(clicked and level(first) == before and level(second) == before, "right click reverses shared edit")
	for _i in 5:
		clicked = await click(original_cell)
	expect(clicked and level(first) == before and level(second) == before and profile_count() == original_count, "full cycle keeps assignments intact")
	var created: Dictionary = world.call("create_work_profile", "Test hauling crew")
	if not expect(created.ok, "create a second identity explicitly"):
		finish()
		return
	var alternative := str(created.id)
	expect(bool(world.call("set_work_profile_priority", original, JOB, 4)), "prepare original priority 4")
	expect(bool(world.call("set_work_profile_priority", alternative, JOB, 1)), "prepare alternate priority 1")
	await frames(20)
	var roster := hud.find_child("RosterPanel", true, false) as Control
	var assign := hud.find_child("WorkAssignSelected", true, false) as BaseButton
	var mode := hud.find_child("WorkViewSwitch", true, false) as BaseButton
	var options := hud.find_child("WorkBindingTarget", true, false) as OptionButton
	var target := grid.call("target_for", alternative) as BaseButton
	var grid_scroll := target.get_parent().get_parent().get_parent() as ScrollContainer if target != null else null
	var target_rect := target.get_global_rect() if target != null else Rect2()
	var viewport_rect := grid_scroll.get_global_rect() if grid_scroll != null else Rect2()
	expect(grid_scroll != null and grid_scroll.scroll_vertical == 0 and viewport_rect.has_point(target_rect.get_center()),
		"second identity hit point is initially visible without scrolling")
	var rightmost := cell(alternative, "foraging")
	if rightmost != null:
		print("UF_SHARED_GRID_RIGHT rect=", rightmost.get_global_rect(), " grid=", rightmost.get_parent().get_global_rect(), " clip=", viewport_rect, " cell min=", rightmost.get_combined_minimum_size())
	expect(rightmost != null and viewport_rect.encloses(rightmost.get_global_rect()),
		"rightmost foraging button fits completely inside the grid scroll viewport")
	var target_clicked := await click(target)
	print("UF_SHARED_GRID_TARGET clicked=", target_clicked, " cell=", target_rect, " viewport=", viewport_rect)
	expect(target_clicked and assign.tooltip_text.contains("Test hauling crew") and profile(first) == original and profile(second) == original, "identity button selects only the target, not an assignment")
	var opened := await click(mode)
	await frames(4)
	expect(opened and mode.text == "身份优先级" and not grid.is_visible_in_tree() and assign.is_visible_in_tree(), "switch opens binding without displaying the priority grid")
	expect(options.get_item_metadata(options.selected) == alternative, "binding inherits the chosen matrix identity")
	await key(KEY_1)
	expect(assign != null and not assign.disabled, "existing keyboard resident selection works")
	await key(KEY_1)
	expect(assign != null and assign.disabled, "deselect disables assignment")
	await key(KEY_1)
	await key(KEY_ESCAPE)
	await key(KEY_P)
	await frames(4)
	expect(grid.is_visible_in_tree() and not assign.is_visible_in_tree() and assign.disabled and profile(first) == original and profile(second) == original, "closing cancels selection without reassigning")
	opened = await click(mode)
	await frames(4)
	expect(opened and options.get_item_metadata(options.selected) == original, "reopening clears the old target and resident selection")
	var popup_opened := await click(options)
	var popup := options.get_popup()
	await frames(4)
	var visible_popup := popup.visible
	if visible_popup:
		var local := Vector2(popup.size) * Vector2(0.5, 0.75)
		var absolute := Vector2(popup.position) + local
		print("UF_SHARED_GRID_POPUP bounds=", popup.position, " ", popup.size, " at=", absolute)
		var motion := InputEventMouseMotion.new()
		motion.position = absolute
		motion.global_position = absolute
		Input.parse_input_event(motion)
		await process_frame
		for down in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = absolute
			event.global_position = absolute
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = down
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
			Input.parse_input_event(event)
			await process_frame
	await frames(4)
	expect(popup_opened and visible_popup and not popup.visible and options.get_item_metadata(options.selected) == alternative,
		"mouse click on the second dropdown row selects the alternate identity")
	var resident: Control
	for label in roster.find_child("Rows", true, false).get_children():
		if label.get_meta("tag", "") == "colonist:0":
			resident = label
			break
	var roster_scroll := roster.find_child("Scroll", true, false) as ScrollContainer
	if resident != null:
		roster_scroll.ensure_control_visible(resident)
	await frames(4)
	var resident_clicked := await click(resident)
	expect(resident_clicked and not assign.disabled, "clicking first roster resident selects them")
	var assign_at := assign.get_global_rect().get_center()
	await assign_pointer(assign_at, true)
	var armed := not (hud.get("_work_bind_press") as Array).is_empty()
	await key(KEY_2)
	var changed := (hud.get("_roster_selection") as Array).size() == 2
	await assign_pointer(assign_at, false)
	expect(armed and changed and profile(first) == original and profile(second) == original, "changing the selection while holding Assign rejects the stale press")
	await key(KEY_2)
	var assigned := await click(assign)
	expect(assigned and profile(first) == alternative and profile(second) == original and level(first) == 1 and level(second) == 4 and profile_count() == 2, "explicit Assign only moves selected resident")
	var back := await click(mode)
	await frames(4)
	expect(back and mode.text == "居民绑定" and grid.is_visible_in_tree() and not assign.is_visible_in_tree(), "returning to priorities hides binding")
	expect(target.tooltip_text.contains(first) and not target.tooltip_text.contains(second),
		"assigned identity now names only its selected member")
	await key(KEY_ESCAPE)
	var path: String = world.get("_session").call("save_path")
	var previous_hash := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	await key(KEY_F5)
	var hash := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	expect(not hash.is_empty() and hash != previous_hash and str(world.call("last_save_error")) == "", "Esc + F5 saves shared profiles and assignment")
	finish()
