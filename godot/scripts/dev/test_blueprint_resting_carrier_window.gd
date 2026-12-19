extends SceneTree

## Normal New Colony; controlled mixed-material blueprint and local mineral stock.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BLUEPRINT_RESTING_CARRIER %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BLUEPRINT_RESTING_CARRIER passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-blueprint-resting-carrier.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-blueprint-resting-carrier-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const INGOT := "metal.iron"


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i, blueprint := false) -> Dictionary:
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
				var placed: Dictionary = colony.call("place_blueprint" if blueprint else "place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}


func has_offer(ids: Array, site: String, kind: String, carrier_or_depot: String) -> bool:
	for candidate: Dictionary in game.call("_haul_candidates", ids):
		if str(candidate.get("building", "")) == site and candidate.get("item", "") == INGOT \
				and candidate.get("work_kind", "") == kind and (
					candidate.get("storage", "") == carrier_or_depot or candidate.get("carrier", "") == carrier_or_depot):
			return true
	return false


func run() -> void:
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
	var blueprint := nearest_building(colony, "reinforced_storehouse", here, Vector2i.RIGHT, true)
	if depot.is_empty() or blueprint.is_empty():
		finish()
		return
	var storage := str(depot.id)
	var site := str(blueprint.id)
	var worker_b: Node2D = game.call("_colonist_by_id", other_id)
	if not ck(int((colony.call("add_storage", storage, INGOT, 2) as Dictionary).get("accepted", 0)) == 2
			and bool((colony.call("add_cargo", id, INGOT, 1) as Dictionary).get("ok", false))
			and (colony.call("missing_materials", site) as Dictionary) == {"wood.plank": 4, INGOT: 2},
			"natural New Colony boot with controlled physical iron stocks and an actual mixed-material blueprint"):
		finish()
		return
	game.call("set_work_priority", id, "hauling", 1)
	game.call("set_work_priority", other_id, "hauling", 1)
	var scheduler: Object = game.get("scheduler")
	var bag_key := "haul:%s:deliver:%s" % [site, id]
	var source_key := "haul:%s:pickup:%s" % [site, INGOT]
	var idle_bag := has_offer(ids, site, "haul", id) and not has_offer(ids, site, "haul_fetch", storage)
	game.call("_dispatch_pass")
	if not ck(idle_bag and str(scheduler.call("owner_of", bag_key)) == id
			and not has_offer(ids, site, "haul_fetch", storage) and (colony.call("cargo_of", other_id) as Dictionary).is_empty(),
			"A's already claimed real delivery still suppresses a duplicate from the depot"):
		finish()
		return
	game.call("debug_set_energy", id, 0.0)
	game.call("_start_rest", actor)
	if not ck(bool(actor.get("is_resting")) and str(scheduler.call("owner_of", bag_key)).is_empty()
			and has_offer(ids, site, "haul_fetch", storage) and not has_offer(ids, site, "haul", id),
			"the real rest transition unlocks the depot without waking or reassigning A"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var began_fetch := false
	for _frame in 1200:
		if str(scheduler.call("owner_of", source_key)) == other_id and str(worker_b.get("work_kind")) == "haul_fetch":
			began_fetch = true
			break
		await process_frame
	if not ck(began_fetch and str(worker_b.get("work_building_id")) == site
			and int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) == 1 and bool(actor.get("is_resting")),
			"B actually starts the iron fetch for this blueprint while A sleeps holding their own ingot"):
		finish()
		return
	var delivered := false
	for _frame in 1500:
		if int((colony.call("delivered_of", site) as Dictionary).get(INGOT, 0)) == 2:
			delivered = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(delivered and (colony.call("missing_materials", site) as Dictionary) == {"wood.plank": 4}
		and int(colony.call("storage_total", storage, INGOT)) == 0
		and int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) == 1
		and (colony.call("cargo_of", other_id) as Dictionary).is_empty(),
		"B consumes exactly the stocked two ingots into the blueprint; A and the unrelated plank bill are unchanged")
	finish()
