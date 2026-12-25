extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
const Types := preload("res://scripts/world/building_types.gd")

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
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_WORK_MOUSE_PRIORITIES passed=%d total=%d" % [passed, total])
	quit(0 if total == 12 and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

func priority_button_fits(button: Button) -> bool:
	if button == null or button.size.x < button.get_combined_minimum_size().x \
		or button.size.y < button.get_combined_minimum_size().y:
		return false
	var rect := button.get_global_rect()
	if not root.get_visible_rect().encloses(rect):
		return false
	var ancestor := button.get_parent()
	while ancestor != null:
		var control := ancestor as Control
		if control != null and control.clip_contents and not control.get_global_rect().encloses(rect):
			return false
		ancestor = ancestor.get_parent()
	return true

func click_named(name: String) -> bool:
	var b := visible_button(name)
	if b == null:
		return false
	await click(b.get_global_rect().get_center())
	return true

func active_buttons(node: Node) -> int:
	var count := 1 if node is BaseButton and node.is_visible_in_tree() and not node.disabled else 0
	for child in node.get_children():
		count += active_buttons(child)
	return count

func screen(w: Vector2) -> Vector2:
	return root.get_canvas_transform() * w

func two_clicks(at: Vector2) -> void:
	await click(at)
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.double_click = true
	root.push_input(e, true)
	await process_frame
	await button(at, MOUSE_BUTTON_LEFT, false)

func card_for(id: String) -> Button:
	var strip := hud.find_child("ColonistStripPanel", true, false)
	for node: Node in strip.find_child("Rows", true, false).get_children():
		if node is Button and node.get_meta("colonist_id", "") == id and node.visible:
			return node
	return null

func focus_stage(at: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(at))
	await frames(6)

func try_world_move(actor: Node2D, goal: Vector2i) -> bool:
	await focus_stage(goal)
	var wp := screen(World.tile_center_world(goal))
	var hit: Dictionary = game.call("world_hit_at_screen", wp)
	if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
		return false
	await click(wp, MOUSE_BUTTON_RIGHT)
	if actor.get("path_goal_tile") != goal:
		return false
	for frame in 150:
		if actor.call("world_tile") == goal:
			return true
		await process_frame
	return false

func pick_build_row(type_id: String) -> bool:
	var row := visible_button("Building_" + type_id)
	var scroll := hud.get("_architect_scroll") as ScrollContainer
	if row == null or scroll == null:
		return false
	for i in 16:
		var rect := scroll.get_global_rect()
		var center := row.get_global_rect().get_center()
		if rect.has_point(center):
			await click(center)
			return str((game.call("architect_status") as Dictionary).get("type_id", "")) == type_id
		await click(rect.get_center(), MOUSE_BUTTON_WHEEL_DOWN if center.y >= rect.end.y else MOUSE_BUTTON_WHEEL_UP)
	return false

func choose_blueprint(type_id: String, category: String) -> bool:
	if not await click_named("BuildButton"):
		return false
	if not await click_named("Category_" + category):
		return false
	return await pick_build_row(type_id)

func back_out_architect(w: Vector2) -> void:
	for i in 3:
		if not bool((game.call("architect_status") as Dictionary).get("active", false)):
			break
		await click(w, MOUSE_BUTTON_RIGHT)

func legal_site(colony: Object, actor: Node2D, type_id: String) -> Vector2i:
	var here: Vector2i = actor.call("world_tile")
	for dist in range(2, 6):
		for dy in range(-dist, dist + 1):
			for dx in range(-dist, dist + 1):
				if maxi(absi(dx), absi(dy)) != dist:
					continue
				var at := here + Vector2i(dx, dy)
				if game.call("tile_state", at) == World.VISIBLE and bool(colony.call("can_place", type_id, at).get("ok", false)):
					return at
	return Vector2i(32767, 32767)

func priority_pair(job: String, ids: Array) -> Array:
	return [game.call("work_priority_of", str(ids[0]), job), game.call("work_priority_of", str(ids[1]), job)]

func ordinary_chop(actor: Node) -> bool:
	return str(actor.get("work_kind")) == "chop" and str(actor.get("work_source")) == "auto"

func observe_chop(actor: Node, limit: int) -> bool:
	for frame in limit:
		if ordinary_chop(actor):
			return true
		await process_frame
	return false

func exact_assign_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-work-first-mouse.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-work-mouse-assign-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	var assign_probe := "--uf-work-mouse-assign" in OS.get_cmdline_user_args()
	var focus_probe := "--uf-roster-focus" in OS.get_cmdline_user_args()
	var safe_home := exact_assign_home() if assign_probe or focus_probe else (Guard.exact_native_window("uf-work-first-mouse")
		and DisplayServer.window_get_size() == Vector2i(900, 600))
	if not safe_home \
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
	TranslationServer.set_locale("en")
	await frames(55)
	if bool(hud.call("guide_visible")):
		await key(KEY_ENTER) # the actual printed first-screen footer; no F1/input knowledge
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var ids: Array = game.call("colonist_ids")
	var settings: Object = game.call("work_settings_object")
	var original_a := str(settings.call("profile_of", str(ids[0])))
	var original_b := str(settings.call("profile_of", str(ids[1])))
	const JOB := "chopping"
	var before := priority_pair(JOB, ids)
	if (assign_probe or focus_probe or "--uf-work-source-guard" in OS.get_cmdline_user_args()) and not bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	if not check(await click_named("ColonistsWorkButton") and hud.call("roster_visible"), "real mouse finds Colonists / Work"):
		finish()
		return
	if focus_probe:
		var row_b: Rect2 = hud.call("roster_row_rect", 1)
		await click(row_b.get_center())
		var roster_before: Array = hud.call("roster_selection")
		var world_before: Array = game.call("selected_colonist_ids")
		var center := root.get_visible_rect().get_center()
		game.call("debug_move_camera", a.global_position + Vector2(160, 0))
		await frames(8)
		var row: Rect2 = hud.call("roster_row_rect", 0)
		var view: Rect2 = hud.call("roster_view_rect")
		var distance := screen(a.global_position).distance_to(center)
		check(distance > 30.0 and roster_before == [str(ids[1])] and view.has_point(row.get_center()),
			"prepare camera offset with a different roster selection")
		await click(row.get_center(), MOUSE_BUTTON_RIGHT)
		await frames(10)
		check(screen(a.global_position).distance_to(center) < 4.0 and hud.call("roster_visible"),
			"right-click centers the actual camera without closing the roster")
		check(hud.call("roster_selection") == roster_before and game.call("selected_colonist_ids") == world_before,
			"right-click preserves both selections")
		print("UF_WORK_ROSTER_FOCUS passed=%d total=4" % passed)
		quit(0 if passed == 4 else 1)
		return
	if assign_probe:
		await probe_assign(settings, ids, original_a, original_b)
		return
	var row: Rect2 = hud.call("roster_row_rect", 0)
	var view: Rect2 = hud.call("roster_view_rect")
	if "--uf-work-source-guard" in OS.get_cmdline_user_args():
		await probe_copy_source(settings, ids, original_a)
		return
	var old_goal: Vector2i = a.get("path_goal_tile")
	await click(row.get_center())
	check(view.has_point(row.get_center()) and hud.call("roster_selection") == [str(ids[0])]
		and a.get("path_goal_tile") == old_goal, "real resident row selects only A without a world order")
	for i in range(10):
		if str(hud.call("marked_job")) == JOB:
			break
		if not await click_named("WorkPriorityJob"):
			break
	var scope := hud.find_child("WorkPriorityScope", true, false) as Label
	if not check(scope != null and scope.text.contains(str(ids[0])) and scope.text.contains(str(ids[1]))
			and hud.call("marked_job") == JOB and str(original_a) == str(original_b),
			"shared scope explicitly names A and B before a priority click"):
		finish()
		return
	TranslationServer.set_locale("zh_CN")
	await frames(18)
	var off := visible_button("WorkPriority0")
	var highest := visible_button("WorkPriority1")
	var personal := visible_button("WorkPersonalCopy")
	check(off != null and off.text == "0 关闭" and priority_button_fits(off)
		and highest != null and highest.text == "1 最高" and priority_button_fits(highest)
		and personal != null and personal.text.contains("复制并分配身份")
		and root.get_visible_rect().encloses(personal.get_global_rect())
		and scope.text.contains("影响2人"), "actual Chinese priority labels, scope and action are visible in 900×600")
	check(await click_named("WorkPriority0") and priority_pair(JOB, ids) == [0, 0],
		"clicking visible Chinese zero disables both rather than assigning highest")
	check(await click_named("WorkPriority1") and priority_pair(JOB, ids) == [1, 1],
		"clicking visible Chinese one restores shared chopping")
	if not await click_named("WorkPersonalCopy"):
		finish()
		return
	var split_a := str(settings.call("profile_of", str(ids[0])))
	var split_b := str(settings.call("profile_of", str(ids[1])))
	check(split_a != original_a and split_b == original_b and visible_button("WorkPersonalCopy") == null
		and await click_named("WorkPriority0") and priority_pair(JOB, ids) == [0, 1],
		"explicit personal copy separates only selected A, then mouse edits it independently")
	await key(KEY_ESCAPE)
	if bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	await click_named("Speed3Button")
	var card := card_for(str(ids[0]))
	if card != null:
		await click(card.get_global_rect().get_center())
	for target: Vector2i in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		await try_world_move(a, target)
	var b_is_chopping := await observe_chop(b, 320)
	check(b_is_chopping and not ordinary_chop(a), "in the normal colony only enabled B actually chops after the independent edit")
	if not await click_named("ColonistsWorkButton"):
		finish()
		return
	await click((hud.call("roster_row_rect", 0) as Rect2).get_center())
	check(await click_named("WorkPriority2") and priority_pair(JOB, ids) == [2, 1]
		and str(settings.call("profile_of", str(ids[1]))) == original_b, "A restores enabled work with its own level; B still unchanged")
	await key(KEY_ESCAPE)
	check(await observe_chop(a, 340), "restoring A's setting actually restores automatic chopping")
	# Existing save/read bindings only verify persistence, not menu discovery.
	await key(KEY_F5)
	await frames(60)
	var path := "user://saves/%s/world.json" % game.call("session_slot")
	var saved := FileAccess.file_exists(path)
	await key(KEY_F9)
	await frames(100)
	var reloaded: Object = game.call("work_settings_object")
	check(saved and reloaded != settings and priority_pair(JOB, ids) == [2, 1]
		and str(reloaded.call("profile_of", str(ids[0]))) == split_a
		and str(reloaded.call("profile_of", str(ids[1]))) == original_b,
		"existing save and reload keep the independent priorities and identity IDs")
	finish()

func pick_identity_row(index: int) -> bool:
	for i in 18:
		var rect: Rect2 = hud.call("roster_identity_row_rect", index)
		var view: Rect2 = hud.call("roster_view_rect")
		if view.has_point(rect.get_center()):
			await click(rect.get_center())
			return hud.call("roster_cursor") == index and hud.call("roster_focus") == "identities"
		await click(view.get_center(), MOUSE_BUTTON_WHEEL_DOWN if rect.get_center().y >= view.end.y else MOUSE_BUTTON_WHEEL_UP)
	return false

func probe_copy_source(settings: Object, ids: Array, source: String) -> void:
	var a_id := str(ids[0])
	var b_id := str(ids[1])
	await click((hud.call("roster_row_rect", 0) as Rect2).get_center())
	check(hud.call("roster_selection") == [a_id] and visible_button("WorkPersonalCopy") != null,
		"selected resident can copy their currently shared identity")
	var role: Dictionary = game.call("duplicate_work_profile", source)
	await frames(22)
	var roles: Array = game.call("work_profile_report")
	var source_index := -1
	var other_index := -1
	for i in roles.size():
		if str(roles[i].id) == source:
			source_index = i
		if str(roles[i].id) == str(role.get("id", "")):
			other_index = i
	if not check(source_index >= 0 and other_index >= 0 and await pick_identity_row(other_index),
			"actual mouse can highlight a different identity while A stays selected"):
		print("UF_WORK_COPY_SOURCE passed=%d total=%d" % [passed, total])
		quit(1)
		return
	var button := hud.find_child("WorkPersonalCopy", true, false) as Button
	var disabled := button != null and button.disabled
	var world_selection: Array = game.call("selected_colonist_ids")
	var inspection: Dictionary = (game.call("inspect_target") as Dictionary).duplicate(true)
	var work_before: Array = []
	for actor in game.get_node("Colonists").get_children():
		work_before.append([actor.get("path_goal_tile"), actor.get("work_kind"), actor.get("work_source")])
	var blocked_press := false
	if button != null and button.is_visible_in_tree():
		var point := button.get_global_rect().get_center()
		await motion(point, point)
		await self.button(point, MOUSE_BUTTON_LEFT, true)
		blocked_press = not bool(game.get("_world_selection_pending"))
		await self.button(point, MOUSE_BUTTON_LEFT, false)
	var work_after: Array = []
	for actor in game.get_node("Colonists").get_children():
		work_after.append([actor.get("path_goal_tile"), actor.get("work_kind"), actor.get("work_source")])
	check(bool(game.call("is_simulation_paused")) and blocked_press
		and not bool(game.get("_world_selection_pending"))
		and hud.call("roster_selection") == [a_id]
		and game.call("selected_colonist_ids") == world_selection
		and game.call("inspect_target") == inspection and work_before == work_after,
		"disabled button press and release do not reach world selection or change inspection or either order")
	check(disabled and str(settings.call("profile_of", a_id)) == source
		and str(settings.call("profile_of", b_id)) == source
		and (game.call("work_profile_report") as Array).size() == roles.size(),
		"wrong highlighted source disables real click without copying or reassigning either resident")
	check(await pick_identity_row(source_index) and await click_named("WorkPersonalCopy")
		and str(settings.call("profile_of", a_id)) not in [source, str(role.get("id", ""))]
		and str(settings.call("profile_of", b_id)) == source,
		"returning to actual current source permits explicit copy for A only")
	print("UF_WORK_COPY_SOURCE passed=%d total=%d" % [passed, total])
	quit(0 if total == 7 and passed == total else 1)

func probe_assign(settings: Object, ids: Array, original_a: String, original_b: String) -> void:
	var a_id := str(ids[0])
	var b_id := str(ids[1])
	var job := str(hud.call("marked_job"))
	var b_before := int(game.call("work_priority_of", b_id, job))
	var target: Dictionary = game.call("duplicate_work_profile", original_a)
	var target_id := str(target.get("id", ""))
	var target_index := -1
	await frames(22)
	var profiles: Array = game.call("work_profile_report")
	for i in profiles.size():
		if str(profiles[i].id) == target_id:
			target_index = i
	var assign := hud.find_child("WorkAssignSelected", true, false) as Button
	check(assign != null and assign.disabled and root.get_visible_rect().encloses(assign.get_global_rect()),
		"the real mouse assign button is visible but blocked with no selected residents")
	var resident_row: Rect2 = hud.call("roster_row_rect", 0)
	await click(resident_row.get_center())
	check(hud.call("roster_selection") == [a_id], "real pointer selects only the intended resident")
	check(target_index >= 0 and await pick_identity_row(target_index),
		"real pointer highlights a different existing identity")
	var scope := hud.find_child("WorkPriorityScope", true, false) as Label
	var assign_line := hud.tr("Assign selected residents to %s") % str(target.get("name", ""))
	check(scope != null and scope.is_visible_in_tree()
		and scope.text.ends_with("\n" + assign_line),
		"assignment destination is visible before clicking, not confined to hover text")
	var wanted := 2 if b_before != 2 else 3
	check(await click_named("WorkPriority%d" % wanted)
		and str(settings.call("profile_of", a_id)) == original_a
		and int(settings.call("profile_priority", target_id, job)) == wanted,
		"editing the highlighted profile before assigning does not silently reassign anyone")
	check(assign != null and not assign.disabled and assign.text.contains("1")
		and assign.tooltip_text.contains(str(target.get("name", "")))
		and await click_named("WorkAssignSelected"),
		"real mouse applies the named highlighted identity to one selected resident")
	check(str(settings.call("profile_of", a_id)) == target_id and str(settings.call("profile_of", b_id)) == original_b
		and int(game.call("work_priority_of", a_id, job)) == wanted
		and int(game.call("work_priority_of", b_id, job)) == b_before
		and hud.call("roster_selection").is_empty() and assign.disabled
		and not scope.text.contains(assign_line)
		and str(hud.call("roster_feedback")).contains(str(target.get("name", ""))),
		"only that resident moves and takes the new priority; the other resident stays unchanged")
	print("UF_WORK_MOUSE_ASSIGN passed=%d total=%d" % [passed, total])
	quit(0 if total == 9 and passed == total else 1)
