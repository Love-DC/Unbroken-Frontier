extends SceneTree

## Native selected group portrait HUD; controlled moves, no group queue dispatch proof.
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
	print("UF_GROUP_QUEUE_PORTRAIT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_GROUP_QUEUE_PORTRAIT passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-group-queue-portrait.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-group-queue-portrait-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func _setup(stage: int) -> void:
	print("UF_GROUP_QUEUE_PORTRAIT_SETUP stage=%d" % stage)
	finish()



func at(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func bare(tile: Vector2i) -> bool:
	var hit: Dictionary = game.call("world_hit_at_screen", at(tile))
	var ctx: Dictionary = game.call("context_actions_for_target", hit)
	return str(hit.get("kind", "")) == "tile" and bool(hit.get("visible", false)) \
		and bool(hit.get("walkable", false)) and (ctx.get("actions", []) as Array).is_empty()


func aim(tile: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(3)


func portrait(id: String, shift := false) -> bool:
	hud.call("refresh_now")
	await frames(5)
	var rect: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not rect.has_area():
		return false
	await click(rect.get_center(), MOUSE_BUTTON_LEFT, shift)
	return true


func portrait_button(id: String) -> Button:
	return (hud.get("_colonist_strip_buttons") as Dictionary).get(id) as Button


func includes_queue(button: Button, amount: int) -> bool:
	return button != null and button.is_visible_in_tree() and button.text.contains("\n路点 %d/4" % amount) \
		and button.tooltip_text.contains("路点 %d/4" % amount)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-group-queue-portrait"]) \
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
	var actors := game.get_node("Colonists")
	if actors.get_child_count() != 2:
		_setup(2)
		return
	var a := actors.get_child(0)
	var b := actors.get_child(1)
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	var here: Vector2i = a.call("world_tile")
	await aim(here)
	var points: Array[Vector2i] = []
	for y in range(-5, 6):
		for x in range(-5, 6):
			var cell := here + Vector2i(x, y)
			if cell.distance_squared_to(here) >= 9 and bare(cell):
				points.append(cell)
	if points.size() < 6 or not await portrait(id_a):
		_setup(3)
		return
	var route := false
	for cell in points:
		if bool(game.call("command_selected_move", World.tile_center_world(cell))):
			route = true
			points.erase(cell)
			break
	if not route:
		_setup(3)
		return
	game.call("_enqueue_walk_waypoint", points[0])
	if not await portrait(id_b):
		_setup(4)
		return
	for point in points.slice(1, 5):
		game.call("_enqueue_walk_waypoint", point)
	if not await portrait(id_a) or not await portrait(id_b, true):
		_setup(4)
		return
	await create_timer(0.32).timeout
	var ba := portrait_button(id_a)
	var bb := portrait_button(id_b)
	if not check((game.call("selected_colonist_ids") as Array).size() == 2 \
			and bool(a.get("has_move_target")) and includes_queue(ba, 1) and includes_queue(bb, 4),
			"visible real portraits show individual waiting counts and exclude the active leg"):
		finish()
		return
	var prefix := "路点 4/4"
	var font: Font = bb.get_theme_font("font")
	check(bb.tooltip_text.contains("移动队列已满") and not ba.tooltip_text.contains("移动队列已满") \
			and bb.tooltip_text.contains("只计等待的路点") \
			and font.get_string_size(prefix, HORIZONTAL_ALIGNMENT_LEFT, -1, bb.get_theme_font_size("font_size")).x < bb.size.x - 16.0,
			"only the full portrait explains the cap and its visible counter fits")
	game.call("_clear_walk_waypoints", id_a, false)
	await create_timer(0.32).timeout
	check(includes_queue(ba, 0) and includes_queue(bb, 4) and bool(a.get("has_move_target")),
			"one resident clearing their queue updates only that portrait and keeps their active move")
	if not await portrait(id_b):
		_setup(5)
		return
	await create_timer(0.32).timeout
	check((game.call("selected_colonist_ids") as Array) == [id_b]
			and not ba.text.contains("路点") and not bb.text.contains("路点")
			and not bb.tooltip_text.contains("移动队列已满"),
			"returning to individual selection removes group counters and tooltip")
	finish()
