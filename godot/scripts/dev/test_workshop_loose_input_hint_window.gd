extends SceneTree

## Controlled smelter/mineral stock; real shared bill, named fetch and iron output.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var reserve_focus := false
var total := 0
var passed := 0


var inspect_pause_focus := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("LOOSE_INPUT_HINT %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	var marker := "UF_INSPECT_PAUSE_PRODUCTION" if inspect_pause_focus else (
		"UF_STOVE_RESERVE_RESTOCK_HINT" if reserve_focus else "UF_LOOSE_INPUT_HINT")
	print("%s passed=%d total=%d" % [marker, passed, total])
	quit(0 if passed == total and total == (6 if inspect_pause_focus else (4 if reserve_focus else 5)) else 1)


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


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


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


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-loose-input-hint.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-loose-input-hint-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const IRON := "ore.iron"
const INGOT := "metal.iron"
const ACTION := "selected_shared_iron"


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}


func ingots(tile: Vector2i) -> int:
	var result := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			result += int(game.call("ground_item_count", tile + Vector2i(x, y), INGOT))
	return result


func run() -> void:
	var args := OS.get_cmdline_user_args()
	inspect_pause_focus = args == PackedStringArray(["--uf-inspect-pause-production"])
	reserve_focus = inspect_pause_focus or args == PackedStringArray(["--uf-stove-reserve-restock-hint"])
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
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var other_id := str(ids[1])
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	if reserve_focus:
		await _check_stove_restock_hint(colony, actor, id, here)
		finish()
		return
	var depot := nearest_building(colony, Buildings.TYPE_MINERAL_DEPOT, here, Vector2i.LEFT)
	var smelter := nearest_building(colony, Buildings.TYPE_IRON_SMELTER, here, Vector2i.RIGHT)
	if depot.is_empty() or smelter.is_empty():
		finish()
		return
	var store_id := str(depot.id)
	var smelter_id := str(smelter.id)
	var smelter_tile: Vector2i = smelter.tile
	var interaction: Vector2i = colony.call("building_interact_tile", smelter_id)
	if not await choose_actor(actor, id):
		finish()
		return
	var text_script := preload("res://scripts/ui/player_text.gd")
	var rows: Array = await open_site(smelter_tile)
	var row := row_index(rows, "production_4")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("debug_move_camera", World.tile_center_world(smelter_tile))
	await frames(8)
	await mouse(point(smelter_tile))
	var initial: Dictionary = game.call("inspect_target")
	if not ck(str(initial.get("id", "")) == smelter_id
		and str((initial.get("production", {}) as Dictionary).get("status", "")) == "waiting for input",
		"normal click inspects an enabled empty smelter"):
		finish()
		return
	ck(not text_script.inspection_lines(initial).contains("Nearby on the ground:"), "empty ground does not advertise materials")
	var added: Dictionary = game.call("_add_ground_items", interaction, IRON, 2)
	if not ck(bool(added.get("ok", false)) and int(game.call("tile_state", interaction)) == World.VISIBLE
		and int((game.call("inspect_target") as Dictionary).get("production_visible_loose_input", 0)) == 2,
		"only the intentionally placed nearby visible ore is reported"):
		finish()
		return
	var shown: String = text_script.inspection_lines(game.call("inspect_target"))
	ck(shown.contains("Nearby on the ground: 2") and shown.contains("route not checked")
		and shown.contains("production worker pick them up"), "inspection wording offers the real actions without guaranteeing a route")
	var placed: Dictionary = colony.call("add_storage", store_id, IRON, 2)
	var stocked: Dictionary = game.call("inspect_target")
	ck(int(placed.get("accepted", 0)) == 2
		and not text_script.inspection_lines(stocked).contains("Nearby on the ground:"),
		"stocked smelter does not receive the missing-input hint")
	finish()


# The empty stove is fixture setup; the order and inspection use real mouse input.
func _check_stove_restock_hint(colony: Object, actor: Node2D, id: String, here: Vector2i) -> void:
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if not ck(not stove.is_empty() and await choose_actor(actor, id), "empty stove and resident ready"):
		return
	var tile: Vector2i = stove.tile
	var row := row_index(await open_site(tile), "production_reserve_two")
	if not ck(row >= 0, "real stove menu offers the two-meal reserve"):
		return
	await click_row(row)
	await mouse(point(tile))
	await frames(4)
	var inspected: Dictionary = game.call("inspect_target")
	var order: Dictionary = inspected.get("production", {})
	var reserve: Dictionary = order.get("reserve", {})
	var hint := tr("Mark berries for harvest and store them in a food bin.")
	var label := hud.get("_inspect_body") as Label
	if not ck(str(inspected.get("id", "")) == str(stove.id)
		and str(order.get("status", "")) == "waiting for input" and int(reserve.get("count", -1)) == 0
		and label != null and label.is_visible_in_tree() and label.text.contains(hint),
		"ordinary visible inspection shows the action for missing berries"):
		return
	var paused := inspected.duplicate(true)
	paused["production"]["enabled"] = false
	var met := inspected.duplicate(true)
	met["production"]["reserve"]["met"] = true
	var projection := preload("res://scripts/ui/player_text.gd")
	ck(not projection.inspection_lines(paused).contains(hint)
		and not projection.inspection_lines(met).contains(hint), "paused and met projections do not ask for berries")

	if inspect_pause_focus:
		var pause := hud.find_child("PauseInspectedProduction", true, false) as Button
		var ready := false
		var previous := Rect2()
		var stable := 0
		for _frame in 24:
			if is_instance_valid(pause) and pause.is_visible_in_tree() and not pause.disabled:
				var rect := pause.get_global_rect()
				if rect.has_area() and root.get_visible_rect().encloses(rect):
					stable = stable + 1 if rect == previous else 1
					previous = rect
					if stable >= 2:
						ready = true
						break
				else:
					stable = 0
			else:
				stable = 0
			await process_frame
		var observed := {"pressed": false}
		if ready:
			pause.pressed.connect(func(): observed["pressed"] = true, CONNECT_ONE_SHOT)
		var clicked: bool = ready and await click_node("PauseInspectedProduction", hud)
		var disabled: bool = not bool(game.call("production_order_enabled", str(stove.id)))
		if not ready:
			print("UF_INSPECT_PAUSE_DIAG button_not_ready")
		elif not clicked:
			print("UF_INSPECT_PAUSE_DIAG button_not_clicked")
		elif not disabled:
			print("UF_INSPECT_PAUSE_DIAG order_still_enabled_after_signal" if observed["pressed"] else "UF_INSPECT_PAUSE_DIAG button_signal_missing")
		elif not bool(colony.call("meal_reserve", str(stove.id))):
			print("UF_INSPECT_PAUSE_DIAG reserve_missing")
		elif pause.is_visible_in_tree():
			print("UF_INSPECT_PAUSE_DIAG button_still_visible")
		if not ck(clicked and disabled and bool(colony.call("meal_reserve", str(stove.id))) \
				and not pause.is_visible_in_tree(), "inspector mouse pause retains reserve and then hides"):
			return
		if not bool(game.call("command_set_production", str(stove.id), true).get("ok", false)):
			return
		var fog: Object = game.get("fog")
		var state: Object = fog.get("state")
		state.call("clear_visible")
		hud.call("refresh_now")
		ck(not pause.is_visible_in_tree() \
			and not bool(game.call("command_pause_inspected_production", str(stove.id))) \
			and bool(game.call("production_order_enabled", str(stove.id))),
			"stale invisible inspector cannot pause the live workshop")
