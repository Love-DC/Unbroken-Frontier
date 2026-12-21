extends SceneTree

## Controlled paid wall sites; real menu wording, demolition, and physical refund.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stocked_mode := false
var inbound_mode := false
var finished_while_open_mode := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("DEMOLITION_MATERIALS %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	var marker := "UF_STOCKED_DEMOLITION_MENU" if stocked_mode else "UF_DEMOLITION_MATERIALS"
	if inbound_mode:
		marker = "UF_DEMOLISH_BOUND_DEPOSIT"
	if finished_while_open_mode:
		marker = "UF_CANCEL_BLUEPRINT_FINISHED_WHILE_OPEN"
	print("%s passed=%d total=%d" % [marker, passed, total])
	quit(0 if passed == total and total == (3 if finished_while_open_mode else 5) else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-demolition-materials.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-demolition-materials-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const LOG := "wood.log"


func site(colony: Object, here: Vector2i) -> Dictionary:
	for offset: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3),
			Vector2i(3, 3), Vector2i(-3, -3), Vector2i(3, -3), Vector2i(-3, 3)]:
		var tile := here + offset
		if int(game.call("tile_state", tile)) != World.VISIBLE:
			continue
		var made: Dictionary = colony.call("place_blueprint", Buildings.TYPE_WOOD_WALL, tile)
		if bool(made.get("ok", false)):
			return {"id": str(made.id), "tile": tile}
	return {}


func nearby_logs(tile: Vector2i) -> int:
	var count := 0
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		count += int(game.call("ground_item_count", tile + offset, LOG))
	return count


func run() -> void:
	stocked_mode = OS.get_cmdline_user_args().has("--uf-stocked-demolition-menu")
	inbound_mode = OS.get_cmdline_user_args().has("--uf-demolish-bound-deposit")
	finished_while_open_mode = OS.get_cmdline_user_args() == PackedStringArray(["--uf-cancel-blueprint-finished-while-open"])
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
	TranslationServer.set_locale("zh_CN")
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var actor: Node = game.call("_colonist_by_id", str(ids[0]))
	var here: Vector2i = actor.call("world_tile")
	if finished_while_open_mode:
		await finish_while_open(colony, here)
		return
	if inbound_mode:
		await inbound_menu(colony, ids, here)
		return
	if stocked_mode:
		await stocked_menu(colony, here)
		return
	var supplied := site(colony, here)
	var finished := site(colony, here)
	if supplied.is_empty() or finished.is_empty():
		finish()
		return
	var supplied_id := str(supplied.id)
	var supplied_tile: Vector2i = supplied.tile
	var finished_id := str(finished.id)
	var finished_tile: Vector2i = finished.tile
	var bill: Dictionary = colony.call("build_materials", finished_id)
	var paid := int(bill.get(LOG, 0))
	if paid != 2 or int((colony.call("deliver_material", finished_id, LOG, paid) as Dictionary).get("accepted", 0)) != paid:
		finish()
		return
	if not bool((colony.call("advance_construction", finished_id, 60.0) as Dictionary).get("completed", false)):
		finish()
		return
	var rows: Array = await open_site(supplied_tile)
	var row := row_index(rows, "demolish")
	if not ck(row >= 0 and str(rows[row].get("label", "")) == "取消蓝图（未交料）",
		"empty blueprint says no material has arrived, before clicking"):
		finish()
		return
	await key(KEY_ESCAPE)
	if int((colony.call("deliver_material", supplied_id, LOG, 1) as Dictionary).get("accepted", 0)) != 1:
		finish()
		return
	rows = await open_site(supplied_tile)
	row = row_index(rows, "demolish")
	if not ck(row >= 0 and str(rows[row].get("label", "")).begins_with("取消蓝图（退回 1 × "),
		"partially supplied wall shows exactly one delivered log, not the two-log bill"):
		finish()
		return
	var pre := nearby_logs(supplied_tile)
	await click_row(row)
	if not ck(not bool(colony.call("has_building", supplied_id)) and nearby_logs(supplied_tile) == pre + 1,
		"real menu cancellation returns the one delivered log to physical ground"):
		finish()
		return
	rows = await open_site(finished_tile)
	row = row_index(rows, "demolish")
	if not ck(row >= 0 and bool(colony.call("is_complete", finished_id))
		and str(rows[row].get("label", "")) == "拆除成品（不返料）",
		"the genuinely paid finished wall says expressly that demolition returns nothing"):
		finish()
		return
	pre = nearby_logs(finished_tile)
	await click_row(row)
	ck(not bool(colony.call("has_building", finished_id)) and nearby_logs(finished_tile) == pre,
		"real finished-wall demolition does not create any new ground materials")
	finish()

func finish_while_open(colony: Object, here: Vector2i) -> void:
	var built := site(colony, here)
	if built.is_empty():
		finish()
		return
	var id := str(built.id)
	var tile: Vector2i = built.tile
	var paid := int((colony.call("build_materials", id) as Dictionary).get(LOG, 0))
	if paid != 2 or int((colony.call("deliver_material", id, LOG, paid) as Dictionary).get("accepted", 0)) != paid:
		finish()
		return
	var rows := await open_site(tile)
	var cancel := row_index(rows, "demolish")
	if not ck(cancel >= 0 and str(rows[cancel].get("label", "")).begins_with("取消蓝图（退回 2 × ")
			and bool((colony.call("advance_construction", id, 60.0) as Dictionary).get("completed", false)),
			"open real cancel row first, then complete the already paid wall with the actual construction transaction"):
		finish()
		return
	var before := nearby_logs(tile)
	await click_row(cancel)
	if not ck(bool(colony.call("is_complete", id)) and nearby_logs(tile) == before,
			"the old Cancel blueprint click neither demolishes the finished wall nor refunds material"):
		finish()
		return
	if bool(hud.call("context_menu_open")):
		await key(KEY_ESCAPE)
	rows = await open_site(tile)
	var demolish := row_index(rows, "demolish")
	var intentional := demolish >= 0 and str(rows[demolish].get("label", "")) == "拆除成品（不返料）"
	if intentional:
		await click_row(demolish)
	ck(intentional and not bool(colony.call("has_building", id)) and nearby_logs(tile) == before,
		"reopening shows finished demolition and a deliberate click still removes without a refund")
	finish()


## Controlled real storage pair and genuine right buttons. No world or item rule is modified.
func stocked_menu(colony: Object, here: Vector2i) -> void:
	var locations: Array[Dictionary] = []
	for offset: Vector2i in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4),
			Vector2i(4, 4), Vector2i(-4, 4), Vector2i(4, -4), Vector2i(-4, -4)]:
		var tile := here + offset
		if int(game.call("tile_state", tile)) != World.VISIBLE:
			continue
		var created: Dictionary = game.call("place_building", Buildings.TYPE_MINERAL_DEPOT, tile)
		if bool(created.get("ok", false)):
			locations.append({"id": str(created.id), "tile": tile})
			if locations.size() == 2:
				break
	var ore: String = preload("res://scripts/world/item_types.gd").ID_IRON_ORE
	var stocked := str(locations[0].id) if locations.size() == 2 else ""
	var filled: Dictionary = colony.call("add_storage", stocked, ore, 1) if not stocked.is_empty() else {}
	if not ck(bool(filled.get("ok", false)) and int(colony.call("storage_total", stocked, ore)) == 1, "controlled pair has only one stocked depot"):
		finish()
		return
	var rows := await open_site(locations[0].tile)
	var hit: Dictionary = game.call("world_hit_at_screen", point(locations[0].tile))
	ck(hud.call("context_menu_open") and str(hit.get("id", "")) == stocked
		and row_index(rows, "demolish") == -1, "stocked depot right click has no failing demolition button")
	ck("请先取空该仓库，再拆除。" in (hud.call("context_menu_notes") as Array), "Chinese explanation is in the actual menu")
	await key(KEY_ESCAPE)
	var empty := str(locations[1].id)
	var empty_rows := await open_site(locations[1].tile)
	var demolish := row_index(empty_rows, "demolish")
	ck(demolish >= 0, "empty depot retains demolition action")
	if demolish >= 0:
		await click_row(demolish)
	ck(not bool(colony.call("is_storage_building", empty)) and int(colony.call("storage_total", stocked, ore)) == 1,
		"actual empty-depot click removes only the empty depot, preserving cargo")
	finish()


## Both residents get real manual deposit orders while the game is paused.
func inbound_menu(colony: Object, ids: Array, here: Vector2i) -> void:
	var locations: Array[Dictionary] = []
	var ore: String = preload("res://scripts/world/item_types.gd").ID_IRON_ORE
	for offset: Vector2i in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4),
			Vector2i(4, 3), Vector2i(-4, 3), Vector2i(4, -3), Vector2i(-4, -3)]:
		var tile := here + offset
		if int(game.call("tile_state", tile)) != World.VISIBLE:
			continue
		var placed: Dictionary = game.call("place_building", Buildings.TYPE_MINERAL_DEPOT, tile)
		if bool(placed.get("ok", false)):
			locations.append({"id": str(placed.id), "tile": tile})
			if locations.size() == 2:
				break
	if not ck(ids.size() >= 2 and locations.size() == 2, "controlled pair of empty depots"):
		finish()
		return
	var carriers: Array[Node2D] = []
	var cargo_before: Array[Dictionary] = []
	var scheduler: Object = game.get("scheduler")
	for i in range(2):
		var id := str(ids[i])
		var actor: Node2D = game.call("_colonist_by_id", id)
		game.call("_release_auto", actor)
		actor.call("stop")
		var prior: Dictionary = colony.call("add_cargo", id, ore, 1)
		if not bool(prior.get("ok", false)) or not await choose_actor(actor, id):
			finish()
			return
		var rows := await open_site(locations[i].tile)
		var row := row_index(rows, "store_carried_ore")
		if row >= 0:
			await click_row(row)
		if not ck(row >= 0 and str(actor.get("work_building_id")) == str(locations[i].id)
				and bool(actor.get("has_move_target")) and str(actor.get("work_source")) == "manual"
				and str(scheduler.call("owner_of", "pantry:store:%s" % id)) == id,
				"real inbound order holds its own route and manual claim"):
			finish()
			return
		carriers.append(actor)
		var held: Dictionary = colony.call("cargo_of", id)
		cargo_before.append(held.duplicate(true))
	var rows := await open_site(locations[0].tile)
	var row := row_index(rows, "demolish")
	if row >= 0:
		await click_row(row)
	var first := carriers[0]
	var second := carriers[1]
	ck(row >= 0 and not bool(colony.call("has_building", str(locations[0].id)))
		and not bool(first.get("has_move_target")) and not bool(first.get("has_work_target"))
		and str(scheduler.call("owner_of", "pantry:store:%s" % str(ids[0]))).is_empty()
		and colony.call("cargo_of", str(ids[0])) == cargo_before[0],
		"demolition while paused stops only bound incoming route and keeps carried material")
	ck(str(second.get("work_building_id")) == str(locations[1].id) and bool(second.get("has_move_target"))
		and str(scheduler.call("owner_of", "pantry:store:%s" % str(ids[1]))) == str(ids[1])
		and colony.call("cargo_of", str(ids[1])) == cargo_before[1],
		"other resident route claim and cargo remain unchanged")
	finish()
