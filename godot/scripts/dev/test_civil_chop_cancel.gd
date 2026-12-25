extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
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
	print("UF_CIVIL_CHOP_CANCEL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_CIVIL_CHOP_CANCEL passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-civil-chop-cancel.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-civil-chop-cancel-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func select_card(id: String) -> bool:
	var strip := hud.find_child("ColonistStripPanel", true, false)
	if strip == null:
		return false
	var rows := strip.find_child("Rows", true, false)
	if rows == null:
		return false
	for node: Node in rows.get_children():
		if node is Button and node.get_meta("colonist_id", "") == id and node.is_visible_in_tree():
			await click(node.get_global_rect().get_center())
			return game.call("selected_colonist_ids") == [id]
	return false


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func bring_into_view(tile: Vector2i) -> void:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var goal := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - goal) / zoom)
	await frames(4)


func menu_row(id: String) -> int:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) == id:
			return i
	return -1


func resident_menu(actor: Node2D) -> bool:
	await bring_into_view(actor.call("world_tile"))
	var point := screen(actor.global_position)
	var hit: Dictionary = game.call("world_hit_at_screen", point)
	if str(hit.get("kind", "")) != "colonist" or hit.get("id") != actor.get("stable_id"):
		return false
	await click(point, MOUSE_BUTTON_RIGHT)
	return bool(hud.call("context_menu_open"))


func tree_menu(tile: Vector2i) -> bool:
	await bring_into_view(tile)
	var at := screen(World.tile_center_world(tile))
	var hit: Dictionary = game.call("world_hit_at_screen", at)
	if str(hit.get("kind", "")) != "tree" or hit.get("tile") != tile:
		return false
	await click(at, MOUSE_BUTTON_RIGHT)
	return bool(hud.call("context_menu_open"))


func reachable_tree(actor: Node2D, excluded: Vector2i) -> Vector2i:
	var bad := Vector2i(32767, 32767)
	if not await select_card(str(actor.get("stable_id"))):
		return bad
	var here: Vector2i = actor.call("world_tile")
	var candidates: Array[Vector2i] = []
	for tile: Vector2i in game.call("debug_active_tree_tiles"):
		if tile != excluded and here.distance_squared_to(tile) <= 81 and game.call("tile_state", tile) == World.VISIBLE:
			candidates.append(tile)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := here.distance_squared_to(a)
		var db := here.distance_squared_to(b)
		return da < db or (da == db and (a.y < b.y or (a.y == b.y and a.x < b.x))))
	for i in mini(candidates.size(), 24):
		var tile := candidates[i]
		if (game.call("_tree_chop_offer", tile) as Dictionary).has("error"):
			continue
		await bring_into_view(tile)
		var hit: Dictionary = game.call("world_hit_at_screen", screen(World.tile_center_world(tile)))
		if hit.get("kind", "") == "tree" and hit.get("tile") == tile:
			return tile
	return bad


func hold_sim(value: bool) -> bool:
	if bool(game.call("is_simulation_paused")) != value:
		var rect: Rect2 = hud.call("time_control_button_rect", "pause")
		await click(rect.get_center())
	return bool(game.call("is_simulation_paused")) == value


func scout_toward_tree(actor: Node2D, excluded: Vector2i) -> bool:
	if not await select_card(str(actor.get("stable_id"))):
		return false
	var here: Vector2i = actor.call("world_tile")
	var nearest := Vector2i(32767, 32767)
	var best := INF
	for tile: Vector2i in game.call("debug_active_tree_tiles"):
		if tile == excluded:
			continue
		var distance := Vector2(here).distance_to(Vector2(tile))
		if distance < best:
			nearest = tile
			best = distance
	if nearest.x == 32767:
		return false
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	var scout := here
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var tile := here + Vector2i(dx, dy)
			var p := screen(World.tile_center_world(tile))
			var distance := Vector2(tile).distance_to(Vector2(nearest))
			if distance >= best or not Rect2(130, 90, 640, 405).has_point(p):
				continue
			var hit: Dictionary = game.call("world_hit_at_screen", p)
			if str(hit.get("kind", "")) != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
				continue
			var path: Dictionary = game.call("_plan_direct", here, tile, 2000)
			if bool(path.get("ok", false)):
				best = distance
				scout = tile
	if scout == here:
		return false
	await click(screen(World.tile_center_world(scout)), MOUSE_BUTTON_RIGHT)
	if actor.get("path_goal_tile") != scout or not await hold_sim(false):
		return false
	for i in 260:
		if actor.call("world_tile") == scout and not bool(actor.get("has_move_target")):
			break
		await process_frame
	if not await hold_sim(true):
		return false
	await frames(8)
	return actor.call("world_tile") != here


func issue_tree(actor: Node2D, tile: Vector2i) -> bool:
	if tile.x == 32767 or not await select_card(str(actor.get("stable_id"))):
		return false
	await bring_into_view(tile)
	await click(screen(World.tile_center_world(tile)), MOUSE_BUTTON_RIGHT)
	var row := menu_row("chop_tree")
	if row < 0:
		if bool(hud.call("context_menu_open")):
			await key(KEY_ESCAPE)
		return false
	await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	return actor.get("work_tile") == tile and str(actor.get("work_kind")) == "chop" \
		and str(actor.get("work_source")) == "manual"


func run() -> void:
	print("UF_CIVIL_STAGE started")
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	print("UF_CIVIL_STAGE profile_ok")
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	print("UF_CIVIL_STAGE scene_requested")
	await frames(20)
	if current_scene != null:
		print("UF_CIVIL_STAGE menu_loaded")
	if not await menu_button("ColoniesButton"):
		finish()
		return
	print("UF_CIVIL_STAGE colonies_clicked")
	await frames(8)
	if not check(await menu_button("CreateColony"), "normal menu opens the two-resident colony"):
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
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	await frames(55)
	if not await hold_sim(true):
		finish()
		return
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var a_id := str(a.get("stable_id"))
	var b_id := str(b.get("stable_id"))
	var bad := Vector2i(32767, 32767)
	# Scout both residents before issuing either job. Once the pair is ready,
	# remain paused so scouting B cannot let A's chop finish.
	var ta := bad
	var tb := bad
	for scout_pass in 7:
		ta = await reachable_tree(a, bad)
		tb = await reachable_tree(b, ta)
		if ta != bad and tb != bad:
			break
		if not bool(game.call("is_simulation_paused")) or scout_pass == 6:
			break
		if ta == bad:
			if not await scout_toward_tree(a, tb):
				break
		elif not await scout_toward_tree(b, ta):
			break
	var a_ordered := false
	var b_ordered := false
	if ta != bad and tb != bad and bool(game.call("is_simulation_paused")):
		a_ordered = await issue_tree(a, ta)
		b_ordered = await issue_tree(b, tb)
	var scheduler: Object = game.get("scheduler")
	var key_a := "chop:%d,%d" % [ta.x, ta.y]
	var key_b := "chop:%d,%d" % [tb.x, tb.y]
	var a_claimed: bool = scheduler.call("owner_of", key_a) == a_id
	var b_claimed: bool = scheduler.call("owner_of", key_b) == b_id
	print("UF_CIVIL_TREE_SETUP a_candidate=%d b_candidate=%d a_order=%d b_order=%d a_claim=%d b_claim=%d" % [
		int(ta != bad), int(tb != bad), int(a_ordered), int(b_ordered), int(a_claimed), int(b_claimed)])
	if not check(ta != bad and tb != bad and ta != tb and a_ordered and b_ordered
			and a_claimed and b_claimed, "real mouse scouts, then queues two different natural tree chops"):
		finish()
		return
	var from_tree := "--uf-cancel-chop-at-tree" in OS.get_cmdline_user_args()
	var cancel_id := "cancel_chop_at_tree" if from_tree else "cancel_chop"
	var opened := await tree_menu(ta) if from_tree else await resident_menu(a)
	check(opened and menu_row(cancel_id) == -1,
		"clicking A while only B is selected cannot cancel A")
	if bool(hud.call("context_menu_open")):
		await key(KEY_ESCAPE)
	var selected_a := await select_card(a_id)
	var have_a_menu := false
	if selected_a:
		have_a_menu = await tree_menu(ta) if from_tree else await resident_menu(a)
	var action := hud.find_child("Action_" + cancel_id, true, false) as Button
	if not check(have_a_menu and menu_row(cancel_id) >= 0 and action != null
			and action.is_visible_in_tree() and action.text == "取消这条砍树命令",
			"selected A's own resident menu offers the translated explicit chop cancellation"):
		finish()
		return
	var tree: Dictionary = game.call("tree_info", ta)
	var wood := int(game.call("ground_item_count", ta, "wood.log"))
	var start: Vector2i = a.call("world_tile")
	var b_before := [b.get("work_kind"), b.get("work_source"), b.get("work_tile"), b.get("path_goal_tile")]
	await click((hud.call("context_menu_row_rect", menu_row(cancel_id)) as Rect2).get_center())
	check(a.call("world_tile") == start and not bool(a.get("has_move_target")) and not bool(a.get("has_work_target"))
		and scheduler.call("owner_of", key_a) == "" and scheduler.call("owner_of", key_b) == b_id
		and b_before == [b.get("work_kind"), b.get("work_source"), b.get("work_tile"), b.get("path_goal_tile")]
		and game.call("tree_info", ta) == tree and int(game.call("ground_item_count", ta, "wood.log")) == wood,
		"click stops only A's chop and reservation, without moving, cutting, or changing B")
	opened = await tree_menu(ta) if from_tree else await resident_menu(a)
	check(opened and menu_row(cancel_id) == -1, "no cancel entry remains when A has no manual chop")
	finish()
