extends SceneTree

## One physical six-log pile, two real blueprints and one player choice.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("BED_OR_STOVE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BED_OR_STOVE_STAGE ", stage)
	print("UF_BED_OR_STOVE passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-first-bed-or-stove.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-first-bed-or-stove-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func build_fixture(origin: Vector2i, offsets: Array, type_id: String) -> Dictionary:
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
	TranslationServer.set_locale("en")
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
	var stove := build_fixture(here, [Vector2i(2,-1), Vector2i(-3,0), Vector2i(1,2), Vector2i(-2,-2)], Buildings.TYPE_WOOD_COOKSTOVE)
	var bed := build_fixture(here, [Vector2i(5,0), Vector2i(0,5), Vector2i(-5,0), Vector2i(0,-5), Vector2i(4,2), Vector2i(-4,2)], Buildings.TYPE_WOOD_BED)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if stove.is_empty() or bed.is_empty():
		finish()
		return
	var stove_id := str(stove.site)
	var bed_id := str(bed.site)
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
	var log_item := "wood.log"
	var source := Vector2i(32767, 32767)
	for offset in [Vector2i(1,0),Vector2i(0,2),Vector2i(-2,0),Vector2i(0,-2)]:
		var tile := here + Vector2i(offset)
		if tile == bed.tile or tile == stove.tile or game.call("tile_state", tile) != World.VISIBLE \
				or not bool(game.call("is_tile_walkable", tile)) or bool(game.call("has_ground_items", tile)):
			continue
		var from: Dictionary = game.call("find_path", here, tile, 4096)
		var bed_plan: Dictionary = game.call("find_path", tile, colony.call("building_interact_tile", bed_id), 4096)
		var stove_plan: Dictionary = game.call("find_path", tile, colony.call("building_interact_tile", stove_id), 4096)
		if from.get("ok", false) and bed_plan.get("ok", false) and stove_plan.get("ok", false):
			source = tile
			break
	stage = 1
	if not ck(source != Vector2i(32767, 32767) and int(game.call("building_bill", bed_id).get(log_item, 0)) == 6 \
			and int(game.call("building_bill", stove_id).get(log_item, 0)) == 6
			and bool(game.call("debug_add_ground_items", source, log_item, 6).get("ok", false))
			and int(game.call("ground_item_count", source, log_item)) == 6 and int(colony.call("cargo_total", log_item)) == 0,
			"controlled exact six real ground logs with one reachable bed and one reachable stove bill"):
		finish()
		return
	var rows := await open_site(bed.tile)
	var row := row_index(rows, "automatic_construction_priority")
	stage = 2
	if row < 0:
		finish()
		return
	var label_ok := str(rows[row].get("label", "")) == "Prioritize delivery and construction here"
	await click_row(row)
	if not ck(label_ok and str(colony.call("preferred_construction_site")) == bed_id \
			and int(colony.call("delivered_of", bed_id).get(log_item, 0)) == 0,
			"real right-click can prioritize the empty bed without delivering or reserving materials"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var carried := false
	for i in 1700:
		var cargo: Dictionary = colony.call("cargo_of", id)
		carried = carried or (str(cargo.get("item_type_id", "")) == log_item and int(cargo.get("count", 0)) == 6)
		if bool(colony.call("is_supplied", bed_id)) or bool(colony.call("is_supplied", stove_id)):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	stage = 3
	if not ck(carried and bool(colony.call("is_supplied", bed_id)) \
			and int(colony.call("delivered_of", bed_id).get(log_item, 0)) == 6,
			"ordinary hauler picks up the exact shared pile and all six physically arrive at the chosen bed first"):
		finish()
		return
	stage = 4
	ck(int(game.call("ground_item_count", source, log_item)) == 0 and int(colony.call("cargo_total", log_item)) == 0 \
			and int(colony.call("delivered_of", stove_id).get(log_item, 0)) == 0
			and str(colony.call("building_state", stove_id)) == "blueprint"
			and int(game.call("building_bill", stove_id).get(log_item, 0)) == 6,
		"the other real blueprint stays queued, with no duplicate or missing stock")
	finish()
