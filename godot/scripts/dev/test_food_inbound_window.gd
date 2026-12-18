extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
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
	print("FOOD_INBOUND %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FOOD_INBOUND passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-food-inbound.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-food-inbound-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func build_fixture(origin: Vector2i, colony: Object, offsets: Array, type_id: String) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", type_id)
	if not bool(chosen.get("ok", false)):
		return {}
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if not bool(placed.get("ok", false)):
			continue
		var site := str(placed.get("id", ""))
		var ledger: Dictionary = game.call("building_bill", site)
		for item in ledger:
			colony.call("deliver_material", site, item, int(ledger[item]))
		colony.call("advance_construction", site, 1000.0)
		if not bool(game.call("is_building_complete", site)):
			return {}
		return {"site": site, "tile": tile}
	return {}

const BERRY := "food.berry"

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
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var worker: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = worker.call("world_tile")
	var colony: Object = game.call("colony_object")
	var first := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)], Buildings.TYPE_WOOD_FOOD_BIN)
	var second := build_fixture(here, colony, [Vector2i(2, 3), Vector2i(-2, 3), Vector2i(-3, 0), Vector2i(0, -4)], Buildings.TYPE_WOOD_FOOD_BIN)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if first.is_empty() or second.is_empty():
		finish()
		return
	var a := str(first.site)
	var b := str(second.site)
	var entry_a: Vector2i = colony.call("building_interact_tile", a)
	var entry_b: Vector2i = colony.call("building_interact_tile", b)
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", other_id))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [other_id], copy.id).get("ok", false)):
		finish()
		return
	for worker_id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(worker_id), job, 1 if worker_id == id and job == Settings.JOB_HAULING else 0)
	for actor in [worker, other]:
		game.call("_release_auto", actor)
		actor.call("stop")
	var source := Vector2i(32767, 32767)
	for d in [Vector2i(-3, -1), Vector2i(-2, -2), Vector2i(3, -2), Vector2i(0, -3)]:
		var tile: Vector2i = here + d
		if tile == entry_a or tile == entry_b or game.call("tile_state", tile) != World.VISIBLE \
				or not (game.call("building_at", tile) as Dictionary).is_empty() \
				or not bool(game.call("find_path", here, tile, 256).get("ok", false)):
			continue
		if bool(game.call("_add_ground_items", tile, BERRY, 2).get("ok", false)):
			source = tile
			break
	if source.x == 32767:
		finish()
		return
	var offers: Array = game.call("_haul_candidates", [id])
	var offer: Dictionary = {}
	for row: Dictionary in offers:
		if row.get("building") == b and row.get("item") == BERRY and row.get("tile") == source:
			offer = row
			break
	var budget := {"calls": 7, "limit": 8}
	if not ck(not offer.is_empty() and offer.get("food_pantry_destination") == entry_b
		and game.call("_probe_candidate", worker, offer, budget, 1).get("reason") == "path call budget exhausted"
		and int(budget.calls) == 7 and int(game.call("ground_item_count", source, BERRY)) == 2,
		"one remaining call defers two-leg food route without changing stock"):
		finish()
		return
	game.call("debug_block_tile", entry_a)
	game.call("_dispatch_pass")
	if not ck(worker.get("work_kind") == "pickup" and worker.get("work_building_id") == b
		and int(game.call("ground_item_count", source, BERRY)) == 2,
		"the initial sealed pantry cannot win source pickup while the other entrance can"):
		finish()
		return
	game.call("debug_block_tile", entry_b)
	game.call("debug_unblock_tile", entry_a)
	game.call("set_simulation_paused", false)
	var fallback_pickup := false
	for elapsed in 1200:
		if worker.get("work_kind") == "pickup" and worker.get("work_building_id") == a:
			fallback_pickup = fallback_pickup or int(game.call("ground_item_count", source, BERRY)) == 2
		if int(colony.call("storage_total", a, BERRY)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(game.call("work_note_contains", id, "pantry entrance cannot be reached")),
		"entry blocked after assignment is caught before taking food")
	ck(fallback_pickup and int(colony.call("storage_total", b, BERRY)) == 0,
		"next pass can send still untouched berries to the reopened alternate pantry")
	ck(int(colony.call("storage_total", a, BERRY)) == 2 and int(game.call("ground_item_count", source, BERRY)) == 0
		and int(colony.call("cargo_total", BERRY)) == 0,
		"both physical berries actually arrive at the reachable pantry without duplication or loss")
	finish()
