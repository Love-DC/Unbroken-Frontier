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
	print("UF_ARCHITECT_FIXED_CATEGORIES passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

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

func run() -> void:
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
	TranslationServer.set_locale("en")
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
		await frames(4)
	if not check(scroll.scroll_vertical > initial_scroll and zones.get_global_rect().get_center().distance_to(initial_center) < 1.0
			and panel.get_global_rect().intersection(root.get_visible_rect()).has_point(initial_center),
			"mouse wheel scrolls the building list but the Zones tab stays visible"):
		finish()
		return
	await click(zones.get_global_rect().get_center())
	await frames(12)
	var mark := hud.find_child("MarkStockpile", true, false) as Button
	if not check(str((game.call("architect_status") as Dictionary).get("category", "")) == "zones"
			and mark != null and mark.is_visible_in_tree()
			and scroll.get_global_rect().has_point(mark.get_global_rect().get_center()),
			"real click on fixed Zones tab reveals the stockpile tool"):
		finish()
		return
	await click(mark.get_global_rect().get_center())
	await frames(12)
	check(not tabs.is_visible_in_tree(), "real stockpile tool click closes category tabs")
	finish()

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
