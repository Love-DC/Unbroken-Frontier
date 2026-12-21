extends SceneTree

## Native multiplayer-select input witness; paused fixtures preserve ordinary jobs and paths.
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
	print("UF_GROUP_WALK_QUEUE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_GROUP_WALK_QUEUE passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-group-walk-queue.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-group-walk-queue-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func _setup(stage: int) -> void:
	print("UF_GROUP_WALK_QUEUE_SETUP stage=%d" % stage)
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


func nearby_open(tile: Vector2i) -> int:
	var count := 0
	for offset in [Vector2i.ZERO, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
		if bare(tile + offset):
			count += 1
	return count


func run() -> void:
	var undo_only := OS.get_cmdline_user_args() == PackedStringArray(["--uf-group-walk-queue", "--undo-last-waypoint"])
	if (OS.get_cmdline_user_args() != PackedStringArray(["--uf-group-walk-queue"]) and not undo_only) \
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
	var anchors: Array[Vector2i] = []
	var all: Array[Vector2i] = []
	for y in range(-6, 7):
		for x in range(-6, 7):
			var cell := here + Vector2i(x, y)
			if cell.distance_squared_to(here) < 9 or cell.distance_squared_to(there) < 9 or not bare(cell):
				continue
			if not bool((game.call("find_path", here, cell, 4096) as Dictionary).get("ok", false)) \
					or not bool((game.call("find_path", there, cell, 4096) as Dictionary).get("ok", false)):
				continue
			if anchors.is_empty() and nearby_open(cell) >= 3:
				anchors.append(cell)
			elif anchors.size() == 1 and cell.distance_squared_to(anchors[0]) >= 16 and nearby_open(cell) >= 3:
				anchors.append(cell)
			all.append(cell)
	if anchors.size() != 2:
		_setup(3)
		return
	var points: Array[Vector2i] = []
	for cell in all:
		if cell.distance_squared_to(anchors[0]) > 5 and cell.distance_squared_to(anchors[1]) > 5:
			points.append(cell)
	if points.size() < 6 or not await portrait(id_a):
		_setup(3)
		return
	if not bool(game.call("command_selected_move", World.tile_center_world(points[0]))):
		_setup(4)
		return
	game.call("_enqueue_walk_waypoint", points[2])
	if not await portrait(id_b) or not bool(game.call("command_selected_move", World.tile_center_world(points[1]))):
		_setup(4)
		return
	game.call("_enqueue_walk_waypoint", points[3])
	if not await portrait(id_a) or not await portrait(id_b, true):
		_setup(4)
		return
	var selection: Array = game.call("selected_colonist_ids")
	var a_leg := leg(a)
	var b_leg := leg(b)
	if not check(selection == [id_a, id_b] and a_leg[0] and b_leg[0] \
			and pending(id_a) == [points[2]] and pending(id_b) == [points[3]],
			"real two portrait selection with separate active paths and pending tails"):
		finish()
		return
	await aim(anchors[0])
	if not bare(anchors[0]):
		_setup(5)
		return
	await click(at(anchors[0]), MOUSE_BUTTON_RIGHT, true)
	var qa := pending(id_a)
	var qb := pending(id_b)
	if not check(qa.size() == 2 and qb.size() == 2 and qa[0] == points[2] and qb[0] == points[3] \
			and qa[1] != qb[1] and Vector2i(qa[1]).distance_squared_to(anchors[0]) <= 4 \
			and Vector2i(qb[1]).distance_squared_to(anchors[0]) <= 4 \
			and str(game.call("toast_text")) == "已为 2/2 名殖民者追加移动路点",
			"real Shift right click appends two distinct nearby FIFO destinations"):
		finish()
		return
	check(leg(a) == a_leg and leg(b) == b_leg and game.call("selected_colonist_ids") == selection,
			"new queue entries preserve both active paths and current selection")
	if undo_only:
		await aim(here)
		await click(root.get_canvas_transform() * (a as Node2D).global_position, MOUSE_BUTTON_RIGHT)
		var undo := hud.find_child("Action_undo_last_walk_waypoint", true, false) as Button
		var shown := undo != null and undo.is_visible_in_tree() and undo.text == "移除此居民最后一个排队路点"
		check(shown, "actual right-click offers undo for the selected resident")
		if shown:
			await click(undo.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
		check(pending(id_a) == [points[2]] and pending(id_b) == qb and leg(a) == a_leg \
				and leg(b) == b_leg and game.call("selected_colonist_ids") == selection,
				"actual click only removed that resident’s final pending waypoint")
		finish()
		return
	await click(at(anchors[0]), MOUSE_BUTTON_RIGHT, true)
	check(pending(id_a) == qa and pending(id_b) == qb and leg(a) == a_leg and leg(b) == b_leg,
			"repeating the same group click leaves both actual tails unchanged")
	if not await portrait(id_b):
		_setup(6)
		return
	game.call("_enqueue_walk_waypoint", points[4])
	game.call("_enqueue_walk_waypoint", points[5])
	var full_b := pending(id_b)
	if full_b.size() != 4 or not await portrait(id_a) or not await portrait(id_b, true):
		_setup(6)
		return
	await aim(anchors[1])
	if not bare(anchors[1]):
		_setup(6)
		return
	await click(at(anchors[1]), MOUSE_BUTTON_RIGHT, true)
	var after_a := pending(id_a)
	check(after_a.size() == 3 and after_a.slice(0, 2) == qa and pending(id_b) == full_b \
			and leg(a) == a_leg and leg(b) == b_leg and str(game.call("toast_text")) == "已为 1/2 名殖民者追加移动路点 · %s: 移动队列已满" % str(game.call("_resident_display_name", id_b)),
			"full member keeps all old orders while the other adds one with partial feedback")
	finish()
