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
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("MATERIAL_BUILD_PLAN %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_MATERIAL_PLAN_STAGE %d" % stage)
	print("UF_MATERIAL_BUILD_PLAN passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-material-build-plan.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-material-build-plan-") \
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

	var pile := here
	var logs := here
	for delta: Vector2i in [Vector2i(-2, -1), Vector2i(0, -2), Vector2i(2, 1), Vector2i(0, 2), Vector2i(2, -1), Vector2i(-2, 1)]:
		var tile := here + delta
		if not bool(game.call("_stockpile_ground", tile)) or bool(game.call("has_ground_items", tile)):
			continue
		if pile == here:
			pile = tile
		elif logs == here:
			logs = tile
			break
	var plank := Items.ID_WOOD_PLANK
	var wood := Items.ID_WOOD_LOG
	if pile == here or logs == here or not bool(game.call("_add_ground_items", pile, plank, 3).get("ok", false)) \
			or not bool(game.call("_add_ground_items", logs, wood, 20).get("ok", false)):
		finish()
		return
	stage = 1
	var rows := await open_site(pile)
	if not ck(row_index(rows, "plan_from_ground_material") == -1, "pile with only three planks cannot buy the whole known bill"):
		finish()
		return
	await key(KEY_ESCAPE)
	stage = 2
	rows = await open_site(logs)
	if not ck(row_index(rows, "plan_from_ground_material") == -1, "ambiguous log uses do not expand the menu"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not bool(game.call("_add_ground_items", pile, plank, 1).get("ok", false)):
		finish()
		return
	stage = 3
	rows = await open_site(pile)
	var row := row_index(rows, "plan_from_ground_material")
	var originals: Array = game.call("blueprint_ids")
	if row >= 0:
		await click_row(row)
	var preview: Dictionary = game.call("architect_status")
	if not ck(row >= 0 and bool(preview.get("active", false)) \
			and str(preview.get("type_id", "")) == Buildings.TYPE_WOOD_STOREHOUSE \
			and game.call("blueprint_ids") == originals and int(game.call("ground_item_count", pile, plank)) == 4,
			"real menu selects the unique registry-derived storehouse without placing it or consuming planks"):
		finish()
		return
	stage = 4
	var anchor := here
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var at := here + Vector2i(dx, dy)
			if maxi(absi(dx), absi(dy)) >= 2 and game.call("tile_state", at) == World.VISIBLE \
					and not Buildings.footprint_cells(Buildings.TYPE_WOOD_STOREHOUSE, at).has(pile) \
					and Buildings.interact_tile(Buildings.TYPE_WOOD_STOREHOUSE, at) != pile \
					and bool(game.call("blueprint_preview_at", at).get("valid", false)):
				anchor = at
				break
		if anchor != here:
			break
	if anchor == here:
		finish()
		return
	game.call("debug_move_camera", World.tile_center_world(anchor))
	await frames(8)
	await mouse(point(anchor))
	var actual: Dictionary = game.call("building_at", anchor)
	var site := str(actual.get("id", ""))
	if not ck(not site.is_empty() and actual.get("type", "") == Buildings.TYPE_WOOD_STOREHOUSE
			and str(actual.get("state", "")) == "blueprint"
			and int(game.call("ground_item_count", pile, plank)) == 4,
			"normal mouse placement creates exactly the ordinary unpaid blueprint"):
		finish()
		return
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	stage = 5
	game.call("set_simulation_paused", false)
	for i in range(1700):
		if bool(game.call("is_building_complete", site)):
			break
		await process_frame
	ck(bool(game.call("is_building_complete", site)) and int(game.call("ground_item_count", pile, plank)) == 0
		and int(colony.call("storage_capacity", site)) > 0, "ordinary delivery and construction turn the four physical planks into a usable building")
	finish()
