extends SceneTree

## Native resident selection, bed preference, cold Continue and auto-bed travel.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var cold := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BED_PREFERENCE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BED_PREFERENCE phase=%s passed=%d total=%d" % ["cold" if cold else "new", passed, total])
	quit(0 if passed == total and total == 4 else 1)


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


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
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
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args not in [PackedStringArray(["--bed-pref-new"]), PackedStringArray(["--bed-pref-cold"])]:
		quit(2)
		return
	cold = args[0] == "--bed-pref-cold"
	if not Guard.exact_native_window("uf-bed-reroute") or DirAccess.dir_exists_absolute("user://saves") != cold:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("NewGameButton" if cold else "ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("Load_colony_1" if cold else "CreateColony", current_scene):
		finish()
		return
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(110)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	if cold:
		var assigned := ""
		var open := ""
		for bed: String in colony.call("buildings_of_type", "wood_bed"):
			var owner := str(colony.call("bed_preference_owner", bed))
			if owner == id:
				assigned = bed
			elif owner.is_empty():
				open = bed
		if not ck(not assigned.is_empty() and not open.is_empty(), "real Continue retains one assigned bed and one unassigned bed"):
			finish()
			return
		var own_tile: Vector2i = colony.call("building_origin", assigned)
		var other_tile: Vector2i = colony.call("building_origin", open)
		var available := here.distance_squared_to(other_tile) < here.distance_squared_to(own_tile)
		game.call("_release_auto", actor)
		actor.call("stop")
		game.call("debug_set_food", id, 90.0)
		game.call("debug_set_energy", id, 20.0)
		game.call("set_simulation_paused", false)
		var chose := false
		for i in range(240):
			if str(actor.get("work_source")) == "rest_travel" and bool(actor.get("has_move_target")):
				chose = actor.get("path_goal_tile") == own_tile
				break
			await process_frame
		game.call("set_simulation_paused", true)
		ck(available and chose, "ordinary low-energy travel chooses assigned far bed over the nearer unassigned bed")
		finish()
		return
	var near := ""
	for delta: Vector2i in [Vector2i(-2, 0), Vector2i(0, -2), Vector2i(2, 0), Vector2i(0, 2)]:
		var t := here + delta
		var plan: Dictionary = game.call("_plan_direct", here, t, 4096)
		if not bool(plan.get("ok", false)):
			continue
		var built: Dictionary = colony.call("place_building", "wood_bed", t)
		if bool(built.get("ok", false)):
			near = str(built.get("id", ""))
			break
	var bed := ""
	var far := here
	for delta: Vector2i in [Vector2i(5, 0), Vector2i(0, 5), Vector2i(-5, 0), Vector2i(0, -5), Vector2i(3, 3), Vector2i(-3, -3)]:
		var t := here + delta
		var plan: Dictionary = game.call("_plan_direct", here, t, 4096)
		if not bool(plan.get("ok", false)):
			continue
		var built: Dictionary = colony.call("place_building", "wood_bed", t)
		if bool(built.get("ok", false)):
			far = t
			bed = str(built.get("id", ""))
			break
	if near.is_empty() or bed.is_empty():
		finish()
		return
	await mouse(await screen_site(here))
	var picked := str(game.call("selected_colonist_id")) == id
	await mouse(await screen_site(far), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	var row := row_index(rows, "bed_preference")
	if row < 0:
		finish()
		return
	var label_ok := str(rows[row].get("label", "")).contains("常用床")
	await click_row(row)
	await mouse(await screen_site(far))
	var inspect: Dictionary = game.call("inspect_target")
	if not ck(picked and label_ok and str(colony.call("bed_preference_owner", bed)) == id
			and not str(inspect.get("bed_preference_name", "")).is_empty(),
			"real native resident selection, Chinese bed assignment and inspection all agree"):
		finish()
		return

	game.call("_release_auto", actor)
	actor.call("stop")
	game.call("debug_set_food", id, 90.0)
	game.call("debug_set_energy", id, 20.0)
	game.call("_evaluate_rest")
	if not ck(str(actor.get("work_source")) == "rest_travel" and bool(actor.get("has_move_target"))
			and actor.get("path_goal_tile") == far, "automatic walking to the preferred bed really started"):
		finish()
		return
	var walk: Object = game.get("walkability")
	if walk == null:
		finish()
		return
	walk.call("set_dynamic_blocked", far, true)
	var blocked: Dictionary = game.call("_plan_direct", here, far, 4096)
	var alternate: Vector2i = colony.call("building_origin", near)
	var open_plan: Dictionary = game.call("_plan_direct", here, alternate, 4096)
	print("UF_BED_REROUTE_TOPOLOGY blocked=%d alternate=%d" % [int(not bool(blocked.get("ok", false))), int(bool(open_plan.get("ok", false)))])
	if not ck(not bool(blocked.get("ok", false)) and bool(open_plan.get("ok", false)),
			"dynamic obstruction closed the live route while another completed bed remained reachable"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var slept := false
	for i in range(600):
		if bool(actor.get("is_resting")):
			slept = actor.call("world_tile") == alternate
			break
		await process_frame
	ck(slept and str(colony.call("bed_preference_owner", bed)) == id,
		"the same resident reached and started sleeping at the alternate bed without resetting preference")
	finish()
