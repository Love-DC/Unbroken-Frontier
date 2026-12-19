extends SceneTree

## Actual pantry retrieval and two food portions for one controlled starving resident.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("DOWNED_FOOD_AID %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_DOWNED_FOOD_AID passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-downed-food-aid.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-downed-food-aid-") \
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

const MEAL := "food.meal"


## Pantry "retrieve" deliberately deposits its real meal on the ground.
## Leave that cell through ordinary mouse movement so the resident's sprite
## cannot mask the dropped item, then use the existing physical pickup.
func retrieve_once(helper: Node2D, id: String, colony: Object, pantry: Dictionary, before: int) -> bool:
	if not await choose_actor(helper, id):
		return false
	var rows := await open_site(pantry.tile)
	var row := row_index(rows, "retrieve")
	if row < 0 or str(rows[row].get("retrieve_item", "")) != MEAL:
		return false
	await click_row(row)
	var orders: Dictionary = game.get("_retrieve_orders")
	var order: Dictionary = orders.get(id, {})
	if order.is_empty() or str(helper.get("work_kind")) != "retrieve":
		return false
	var dropped_at: Vector2i = order.tile
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if str(helper.get("work_kind")) == "retrieve_drop":
			dropped_at = helper.get("work_tile")
		if not bool(helper.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if bool(helper.get("has_work_target")) or int(colony.call("storage_total", pantry.site, MEAL)) != before - 1 \
			or int(game.call("ground_item_count", dropped_at, MEAL)) != 1:
		return false
	if helper.call("world_tile") == dropped_at:
		if not await move_one_clear_cell(helper, dropped_at):
			return false
	rows = await open_site(dropped_at)
	var hit: Dictionary = game.call("context_target")
	if hit.get("kind") != "item" or hit.get("tile") != dropped_at:
		return false
	row = row_index(rows, "pickup_cooked_meal")
	if row < 0 and (hit.get("item_types", []) as Array) == [MEAL]:
		row = row_index(rows, "pickup")
	if row < 0:
		return false
	await click_row(row)
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if not bool(helper.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var cargo: Dictionary = colony.call("cargo_of", id)
	return str(cargo.get("item_type_id", "")) == MEAL and int(cargo.get("count", 0)) == 1 \
		and not bool(helper.get("has_work_target")) and not bool(helper.get("has_move_target")) \
		and int(game.call("ground_item_count", dropped_at, MEAL)) == 0 \
		and int(colony.call("storage_total", pantry.site, MEAL)) == before - 1


func move_one_clear_cell(helper: Node2D, here: Vector2i) -> bool:
	for offset in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP, Vector2i.LEFT]:
		var tile := here + Vector2i(offset)
		if game.call("tile_state", tile) != World.VISIBLE or not bool(game.call("is_tile_walkable", tile)):
			continue
		game.call("debug_move_camera", World.tile_center_world(tile))
		await frames(8)
		var p := point(tile)
		var hit: Dictionary = game.call("world_hit_at_screen", p)
		if hit.get("kind") not in ["tile", "plant"] or hit.get("tile") != tile:
			continue
		await mouse(p, MOUSE_BUTTON_RIGHT)
		if bool(hud.call("context_menu_open")):
			var actions: Array = hud.call("context_menu_actions")
			var row := row_index(actions, "move_to_tile")
			if row < 0:
				hud.call("close_context_menu")
				continue
			await click_row(row)
		game.call("set_simulation_paused", false)
		for frame in 400:
			if helper.call("world_tile") == tile and not bool(helper.get("has_move_target")):
				break
			await process_frame
		game.call("set_simulation_paused", true)
		if helper.call("world_tile") == tile and not bool(helper.get("has_move_target")):
			return true
	return false

func feed_once(colony: Object, helper_id: String, patient_id: String, patient_tile: Vector2i) -> bool:
	var rows := await open_site(patient_tile)
	var row := row_index(rows, "feed_downed")
	if row < 0:
		return false
	var before := float(colony.call("food_value", patient_id))
	var hp := float(colony.call("health_value", patient_id))
	var held: Dictionary = (colony.call("cargo_of", helper_id) as Dictionary).duplicate()
	await click_row(row)
	var reserved: Dictionary = game.call("work_claims")
	if str(reserved.get("aid:food:" + patient_id, "")) != helper_id \
			or held != colony.call("cargo_of", helper_id) or not is_equal_approx(before, float(colony.call("food_value", patient_id))):
		return false
	game.call("set_simulation_paused", false)
	for frame in 800:
		if (colony.call("cargo_of", helper_id) as Dictionary).is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return (colony.call("cargo_of", helper_id) as Dictionary).is_empty() \
		and float(colony.call("food_value", patient_id)) > before + 39.0 \
		and float(colony.call("health_value", patient_id)) <= hp + 0.0001 \
		and not (game.call("work_claims") as Dictionary).has("aid:food:" + patient_id)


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
	await frames(120)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var helper_id := str(ids[0])
	var patient_id := str(ids[1])
	var helper: Node2D = game.call("_colonist_by_id", helper_id)
	var patient: Node2D = game.call("_colonist_by_id", patient_id)
	var here: Vector2i = helper.call("world_tile")
	var patient_tile: Vector2i = patient.call("world_tile")
	var colony: Object = game.call("colony_object")
	var pantry := build_fixture(here, colony, [Vector2i(3,-1), Vector2i(-3,0), Vector2i(1,3), Vector2i(-2,-3)], Buildings.TYPE_WOOD_FOOD_BIN)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if pantry.is_empty() or not bool(colony.call("add_storage", pantry.site, MEAL, 2).get("ok", false)):
		finish()
		return
	for id: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		var node: Node2D = game.call("_colonist_by_id", id)
		game.call("_release_auto", node)
		node.call("stop")
	colony.call("set_food_value", patient_id, 0.0)
	game.call("apply_colonist_damage", patient_id, 80.035)
	if not await choose_actor(helper, helper_id):
		finish()
		return
	var rows := await open_site(patient_tile)
	var notes: Array = hud.call("context_menu_notes")
	if not ck(bool(game.call("health_state", patient_id).get("downed", false)) \
			and float(colony.call("food_value", patient_id)) == 0.0 and row_index(rows, "feed_downed") < 0
			and notes.has("Select one available resident carrying food to help")
			and int(colony.call("storage_total", pantry.site, MEAL)) == 2,
			"without food in hand, the actual patient menu explains the unavailable aid"):
		finish()
		return
	hud.call("close_context_menu")
	if not ck(await retrieve_once(helper, helper_id, colony, pantry, 2),
			"actual pantry retrieval, ground drop and ordinary pickup transfer one original meal to the rescuer"):
		finish()
		return
	if not ck(await feed_once(colony, helper_id, patient_id, patient_tile),
			"actual patient right-click and a completed adjacent trip spend that exact meal without health credit"):
		finish()
		return
	rows = await open_site(patient_tile)
	notes = hud.call("context_menu_notes")
	var first_food := float(colony.call("food_value", patient_id))
	if not ck(first_food > 39.0 and first_food <= 40.0 and bool(colony.call("needs_food_aid", patient_id))
			and bool(game.call("health_state", patient_id).get("downed", false)) and notes.any(
				func(note: String) -> bool: return note.contains("recovery needs more than 50%")),
			"one real portion is not enough; UI names the existing recovery threshold"):
		finish()
		return
	hud.call("close_context_menu")
	var second_loaded := await retrieve_once(helper, helper_id, colony, pantry, 1)
	var second_fed := false
	if second_loaded:
		second_fed = await feed_once(colony, helper_id, patient_id, patient_tile)
	rows = await open_site(patient_tile)
	if not ck(second_fed and float(colony.call("food_value", patient_id)) > 78.0
			and not bool(colony.call("needs_food_aid", patient_id)) and row_index(rows, "feed_downed") < 0
			and int(colony.call("storage_total", pantry.site, MEAL)) == 0,
			"one more physical meal crosses the cutoff; there is no unlimited stuffing or phantom stock"):
		finish()
		return
	hud.call("close_context_menu")
	var after_feed_hp := float(colony.call("health_value", patient_id))
	game.call("set_simulation_paused", false)
	for frame in 4300:
		if not bool(patient.get("downed")) and not bool(patient.get("incapacitated")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(not bool(patient.get("downed")) and bool(game.call("health_state", patient_id).get("alive", false)) \
		and float(colony.call("health_value", patient_id)) > after_feed_hp
		and patient.call("world_tile") == patient_tile
		and not (game.call("work_claims") as Dictionary).has("aid:food:" + patient_id),
		"the same fed patient later stands from ordinary in-place rest, not from the help transaction")
	finish()
