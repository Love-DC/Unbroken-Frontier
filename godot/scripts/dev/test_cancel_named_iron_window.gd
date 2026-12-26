extends SceneTree

## Controlled smelter/mineral stock; real shared bill, named fetch and iron output.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var resume_after_cancel := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("CANCEL_NAMED_IRON %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	var marker := "UF_RESUME_NAMED_IRON" if resume_after_cancel else "UF_CANCEL_NAMED_IRON"
	print("%s passed=%d total=%d" % [marker, passed, total])
	quit(0 if passed == total and total == (8 if resume_after_cancel else 5) else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cancel-named-iron.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-cancel-named-iron-") \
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
	resume_after_cancel = "--uf-resume-named-iron" in OS.get_cmdline_user_args()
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
	var depot := nearest_building(colony, Buildings.TYPE_MINERAL_DEPOT, here, Vector2i.LEFT)
	var smelter := nearest_building(colony, Buildings.TYPE_IRON_SMELTER, here, Vector2i.RIGHT)
	if depot.is_empty() or smelter.is_empty():
		finish()
		return
	var store_id := str(depot.id)
	var smelter_id := str(smelter.id)
	var smelter_tile: Vector2i = smelter.tile
	var interaction: Vector2i = colony.call("building_interact_tile", smelter_id)
	var added: Dictionary = colony.call("add_storage", store_id, IRON, 2)
	if int(added.get("accepted", 0)) != 2 or not await choose_actor(actor, id):
		finish()
		return
	game.call("set_work_priority", id, "production", 4)
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + smelter_id
	var rows: Array = await open_site(smelter_tile)
	if not ck(row_index(rows, ACTION) < 0 and not bool(colony.call("production_enabled", smelter_id))
		and str(scheduler.call("owner_of", key)).is_empty(),
		"the personal-next option cannot start or resume a stopped iron bill"):
		finish()
		return
	var row := row_index(rows, "production_4")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(smelter_tile)
	row = row_index(rows, ACTION)
	if not ck(row >= 0 and int(colony.call("production_remaining", smelter_id)) == 4
		and is_zero_approx(float(colony.call("production_progress", smelter_id))),
		"the ordinary mouse bill remains four and now exposes a named next-ingot choice"):
		finish()
		return
	await click_row(row)
	var start_ingots := ingots(interaction)
	if not ck(str(actor.get("work_kind")) == "produce_fetch" and str(actor.get("work_building_id")) == smelter_id
		and str(scheduler.call("owner_of", key)) == id and int(colony.call("production_remaining", smelter_id)) == 4
		and int(colony.call("storage_total", store_id, IRON)) == 2 and (colony.call("cargo_of", id) as Dictionary).is_empty(),
		"native click reserves the existing work for A without inventing ore, output or a new order"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var really_carried := false
	for frame in 1500:
		var bag: Dictionary = colony.call("cargo_of", id)
		if str(actor.get("work_kind")) == "produce" and str(bag.get("item_type_id", "")) == IRON \
				and not str(bag.get("cargo_id", "")).is_empty() and int(bag.get("count", 0)) == 2:
			really_carried = true
			break
		await process_frame
	if not ck(really_carried and int(colony.call("storage_total", store_id, IRON)) == 0
		and str(scheduler.call("owner_of", key)) == id and (colony.call("cargo_of", other_id) as Dictionary).is_empty(),
		"the same resident really takes two iron ore from the visible mineral depot with the shared reservation"):
		finish()
		return
	game.call("set_simulation_paused", true)
	var saved_bag: Dictionary = colony.call("cargo_of", id)
	var progress := float(colony.call("production_progress", smelter_id))
	rows = await open_site(smelter_tile)
	row = row_index(rows, "cancel_selected_shared_iron")
	if row < 0:
		finish()
		return
	await click_row(row)
	var cancelled := ck(ingots(interaction) == start_ingots and int(colony.call("production_remaining", smelter_id)) == 4
		and bool(colony.call("production_enabled", smelter_id))
		and is_equal_approx(float(colony.call("production_progress", smelter_id)), progress)
		and colony.call("cargo_of", id) == saved_bag and not bool(actor.get("has_work_target"))
		and str(scheduler.call("owner_of", key)).is_empty(),
		"real cancellation releases only the named worker, retaining cargo and the four-unit shared bill")
	if not cancelled or not resume_after_cancel:
		finish()
		return
	# From exactly the same paused colony and carried stack, reopen the player
	# menu. Do not seed any more ore or change the shared order.
	rows = await open_site(smelter_tile)
	row = row_index(rows, ACTION)
	if not ck(row >= 0 and str(game.call("selected_colonist_id")) == id
			and colony.call("cargo_of", id) == saved_bag and int(colony.call("storage_total", store_id, IRON)) == 0
			and str(scheduler.call("owner_of", key)).is_empty(),
			"reopened menu offers the next ingot using the selected worker's original ore"):
		finish()
		return
	await click_row(row)
	if not ck(str(actor.get("work_kind")) == "produce" and str(actor.get("work_building_id")) == smelter_id
			and str(scheduler.call("owner_of", key)) == id and colony.call("cargo_of", id) == saved_bag
			and int(colony.call("production_remaining", smelter_id)) == 4,
			"native resume sends the same resident directly to the furnace without another pickup"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 2400:
		if ingots(interaction) > start_ingots and int(colony.call("production_remaining", smelter_id)) < 4:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(ingots(interaction) == start_ingots + 1 and int(colony.call("production_remaining", smelter_id)) == 3
			and bool(colony.call("production_enabled", smelter_id)) and str(scheduler.call("owner_of", key)).is_empty()
			and (colony.call("cargo_of", id) as Dictionary).is_empty()
			and (colony.call("cargo_of", other_id) as Dictionary).is_empty()
			and int(colony.call("storage_total", store_id, IRON)) == 0,
			"resumed bill consumes the retained stack once, produces one ingot and keeps the other three batches")
	finish()
