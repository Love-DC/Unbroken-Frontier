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
	print("DINING_LIVING_OCCUPANT %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_DINING_LIVING_OCCUPANT passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-dining-living-occupant.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-dining-living-occupant-") \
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
	await frames(80)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var seated_id := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var occupant: Node2D = game.call("_colonist_by_id", seated_id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var pantry := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)], Buildings.TYPE_WOOD_FOOD_BIN)
	var table := build_fixture(here, colony, [Vector2i(-4, 1), Vector2i(4, 2), Vector2i(-3, -2)], Buildings.TYPE_WOOD_TABLE)
	if pantry.is_empty() or table.is_empty():
		finish()
		return
	var stool := build_fixture(table.tile, colony, [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN], Buildings.TYPE_WOOD_CHAIR)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if stool.is_empty():
		finish()
		return
	var seat: Vector2i = stool.tile
	var storage := str(pantry.site)
	if not bool(colony.call("is_dining_seat", seat)) or not bool(colony.call("add_storage", storage, MEAL, 2).get("ok", false)):
		finish()
		return
	for resident_id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident_id), job, 0)
		var resident: Node2D = game.call("_colonist_by_id", resident_id)
		game.call("_release_auto", resident)
		resident.call("stop")
	# A controlled occupant, and a real navigation/work cycle for the other resident.
	occupant.global_position = World.tile_center_world(seat)
	if not bool(colony.call("set_food_value", id, 50.0)):
		finish()
		return
	game.call("select_colonist", 0)
	var rows: Array = await open_site(pantry.tile)
	var row := row_index(rows, "eat_from_pantry")
	if not ck(row >= 0 and game.call("_colonist_on_tile", seat, true) == occupant
		and bool(colony.call("is_alive", seated_id)), "living occupant actually reserves the only chair"):
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for elapsed in 1200:
		if int(colony.call("storage_total", storage, MEAL)) == 1 and str(actor.get("work_kind")) != "eat":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(colony.call("storage_total", storage, MEAL)) == 1
		and actor.call("world_tile") != seat and float(colony.call("food_value", id)) > 50.0,
		"first real meal is consumed without taking the occupied seat"):
		finish()
		return
	colony.call("apply_damage", seated_id, 1000.0)
	game.call("_set_colonist_dead", seated_id)
	if not ck(not bool(colony.call("is_alive", seated_id)) and is_instance_valid(occupant)
		and occupant.call("world_tile") == seat and game.call("_colonist_on_tile", seat) == occupant
		and game.call("_colonist_on_tile", seat, true) == null,
		"retained deceased node still exists at the chair but is not a living diner"):
		finish()
		return
	if not bool(colony.call("set_food_value", id, 50.0)):
		finish()
		return
	rows = await open_site(pantry.tile)
	row = row_index(rows, "eat_from_pantry")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var dining_seen := false
	for elapsed in 1400:
		var targets: Dictionary = game.get("_food_targets")
		dining_seen = dining_seen or bool((targets.get(id, {}) as Dictionary).get("dining", false))
		if int(colony.call("storage_total", storage, MEAL)) == 0 and str(actor.get("work_kind")) != "eat":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(dining_seen, "second real pantry order actually selected a dining trip")
	ck(actor.call("world_tile") == seat and float(colony.call("food_value", id)) > 50.0
		and int(colony.call("storage_total", storage, MEAL)) == 0 and int(colony.call("cargo_total", MEAL)) == 0
		and bool(game.call("work_note_contains", id, "ate at table")),
		"living resident reaches same chair and finishes that meal once")
	finish()
