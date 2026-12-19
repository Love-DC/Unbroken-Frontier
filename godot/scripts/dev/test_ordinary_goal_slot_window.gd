extends SceneTree

## Native mouse direction: compete for an empty final square and release it.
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
	print("UF_ORDINARY_GOAL_SLOT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ORDINARY_GOAL_SLOT passed=%d total=%d" % [passed, total])
	quit(0 if total == 1 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-ordinary-goal-slot.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-ordinary-goal-slot-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func _setup(stage: int) -> void:
	print("UF_ORDINARY_GOAL_SLOT_SETUP stage=%d" % stage)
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


func pending(id: String) -> Array:
	var queues: Dictionary = game.get("_walk_waypoints")
	return (queues.get(id, []) as Array).duplicate()


func leg(actor: Node) -> Array:
	return [actor.get("has_move_target"), actor.get("path_goal_tile"), actor.get("move_order_serial"),
		actor.get("has_work_target"), actor.get("work_source")]


func move_on_map(tile: Vector2i) -> bool:
	await aim(tile)
	if not bare(tile):
		return false
	await click(at(tile), MOUSE_BUTTON_RIGHT)
	return true


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-ordinary-goal-slot"]) \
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
	var there: Vector2i = b.call("world_tile")
	await aim(here)
	var places: Array[Vector2i] = []
	for y in range(-5, 6):
		for x in range(-5, 6):
			var tile := here + Vector2i(x, y)
			if tile.distance_squared_to(here) < 9 or tile.distance_squared_to(there) < 9 or not bare(tile):
				continue
			if bool((game.call("find_path", here, tile, 4096) as Dictionary).get("ok", false)) \
					and bool((game.call("find_path", there, tile, 4096) as Dictionary).get("ok", false)):
				places.append(tile)
			if places.size() == 3:
				break
		if places.size() == 3:
			break
	if places.size() < 3 or not await portrait(id_a) or not await move_on_map(places[0]) \
			or not await portrait(id_b) or not await move_on_map(places[1]):
		_setup(3)
		return
	var la := leg(a)
	var lb := leg(b)
	if not la[0] or not lb[0] or la[1] != places[0] or lb[1] != places[1]:
		_setup(4)
		return
	if not await move_on_map(places[0]):
		_setup(4)
		return
	var refused := leg(a) == la and leg(b) == lb \
		and str(game.call("toast_text")) == "已有居民正前往此处，请点旁边的格子。"
	if not await portrait(id_a) or not await move_on_map(places[2]) or not await portrait(id_b) \
			or not await move_on_map(places[0]):
		_setup(4)
		return
	if not check(refused and a.get("path_goal_tile") == places[2] and b.get("path_goal_tile") == places[0]
			and leg(a) != la and leg(b) != lb,
			"contended empty destination preserves prior leg and becomes available after replacement"):
		finish()
		return

	finish()
