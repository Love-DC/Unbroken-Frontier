extends SceneTree

## Controlled live circuit and cold-continue witness; ordinary mouse actions.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Terrain := preload("res://scripts/world/chunk_generator.gd")
const O := Vector2i(18,18)
const AT := O + Vector2i(3,0)
const EAST := O + Vector2i(5,0)
const SOUTH := O + Vector2i(0,5)
const STORE := O + Vector2i(-3,1)
const WORLD_PATH := "res://scenes/game/colony_world.tscn"
const SLOT := "default"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0
var expected := 7
var colony: Object


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("ISOLATOR %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_ISOLATOR_STAGE %d" % stage)
	print("UF_ISOLATOR passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == expected else 1)


func click_node(name: String, tree: Node) -> bool:
	# The presentation HUD refreshes on its own timer, independently of when
	# the Architect controller opens. Never click until the actual button
	# both exists and is the target of a real viewport hover at its center.
	for _frame in 40:
		var target := tree.find_child(name, true, false) as Button
		if target == null or not target.is_visible_in_tree() or target.disabled:
			await process_frame
			continue
		var pos := target.get_global_rect().get_center()
		if not root.get_visible_rect().has_point(pos):
			await process_frame
			continue
		var motion := InputEventMouseMotion.new()
		motion.position = pos
		motion.global_position = pos
		root.push_input(motion, true)
		await process_frame
		if not is_instance_valid(target) or not target.is_visible_in_tree() or target.disabled:
			continue
		var hovered := root.gui_get_hovered_control()
		if target.get_global_rect().get_center() != pos or hovered == null \
				or (hovered != target and not target.is_ancestor_of(hovered)):
			continue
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
	return false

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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-isolator.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-isolator-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not exact_window():
		quit(2)
		return
	var cold := "--continue-isolator" in OS.get_cmdline_user_args()
	if cold:
		expected = 3
		if not Launch.stage_continue(root, SLOT).ok:
			finish()
			return
	else:
		if DirAccess.dir_exists_absolute("user://saves") or not Launch.stage_new(root, {}, true).ok:
			finish()
			return
	if change_scene_to_file(WORLD_PATH) != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	for _i in 500:
		if bool(game.call("chunk_active", Vector2i.ZERO)) and not bool(game.call("actor_location_restore_pending")):
			break
		await process_frame
	colony = game.call("colony_object")
	if colony == null or not bool(game.call("chunk_active", Vector2i.ZERO)):
		finish()
		return
	if cold:
		await continue_lane()
	else:
		await new_lane()


func site_id(tile: Vector2i) -> String:
	var record: Dictionary = game.call("building_at",tile)
	return str(record.get("id",""))


func powered(id: String) -> bool:
	return bool(game.call("_industrial_powered", id))


func toggle(button_id: String) -> bool:
	var rows := await open_site(AT)
	var row := row_index(rows, button_id)
	if row < 0 or row_index(rows, "industrial_operate") >= 0:
		return false
	await click_row(row)
	return true


func scan_count(id: String) -> int:
	var count := 0
	for deposit: Dictionary in colony.call("underground_deposits"):
		if str(deposit.get("scanner_id","")) == id:
			count += 1
	return count


func operate(tile: Vector2i, actor: Node2D, id: String) -> bool:
	if not await choose_actor(actor, id):
		return false
	var rows := await open_site(tile)
	var row := row_index(rows, "industrial_operate")
	if row < 0:
		return false
	await click_row(row)
	return str(actor.get("work_kind")) == "scan"


func owns_scanner(scanner: String, worker: String) -> bool:
	var scheduler: Object = game.get("scheduler")
	return str(scheduler.call("owner_of", "industrial:" + scanner)) == worker


func free_lines(cells: Array) -> bool:
	for offset: Vector2i in cells:
		if not bool(game.call("place_building", Buildings.TYPE_POWER_CONDUIT, O + offset).get("ok", false)):
			return false
	return true


func new_lane() -> void:
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var chunk: Object = game.call("chunk_data", Vector2i.ZERO)
	for x in range(12,28):
		for y in range(12,28):
			var at := Vector2i(x,y)
			chunk.call("set_tile", at, Terrain.TERRAIN_GRASS)
			game.call("debug_set_tree", at, 0, 0)
			game.call("debug_set_surface_ore", at, 0, 0)
	for id: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		var actor: Node2D = game.call("_colonist_by_id", id)
		game.call("_release_auto", actor)
		actor.call("stop")
		game.call("debug_set_food", id, 90.0)
	game.call("teleport_colonist", 0, World.tile_center_world(O + Vector2i(3,2)))
	game.call("teleport_colonist", 1, World.tile_center_world(O + Vector2i(1,4)))
	game.get("fog").call("refresh_visible")
	for tech: String in ["deep_drilling","ground_penetrating_scanner"]:
		colony.call("add_research_seconds", tech, 10000.0)
	var gen: Dictionary = game.call("place_building", Buildings.TYPE_BASIC_GENERATOR, O)
	var east: Dictionary = game.call("place_building", Buildings.TYPE_UNDERGROUND_SCANNER, EAST)
	var south: Dictionary = game.call("place_building", Buildings.TYPE_UNDERGROUND_SCANNER, SOUTH)
	var depot: Dictionary = game.call("place_building", Buildings.TYPE_MINERAL_DEPOT, STORE)
	var blocks_ok := free_lines([Vector2i(2,0),Vector2i(4,0),Vector2i(0,2),Vector2i(0,3),Vector2i(0,4)])
	if not ck(bool(gen.get("ok",false)) and bool(east.get("ok",false)) and bool(south.get("ok",false)) \
			and bool(depot.get("ok",false)) and blocks_ok and not powered(str(east.get("id",""))) and powered(str(south.get("id",""))),
			"one real generator powers only its existing southern branch before the switch"):
		finish()
		return
	stage = 1
	var store_id := str(depot.id)
	var east_id := str(east.id)
	var south_id := str(south.id)
	var copper := Items.ID_COPPER_INGOT
	var supplied: bool = int(colony.call("add_storage", store_id, copper, 1).get("accepted",0)) == 1
	print("UF_ISOLATOR_PLACE stock=%d" % int(supplied))
	if not supplied:
		finish()
		return
	var focus := root.gui_get_focus_owner()
	print("UF_ISOLATOR_PLACE text_focus=%d" % int(focus is LineEdit or focus is TextEdit))
	await key(KEY_B)
	var menu: Dictionary = game.call("architect_status")
	var row_present := false
	for row: Dictionary in menu.get("rows",[]):
		row_present = row_present or str(row.get("type_id","")) == Buildings.TYPE_COPPER_ISOLATOR
	var button := hud.find_child("Building_" + Buildings.TYPE_COPPER_ISOLATOR,true,false) as Button
	var shown := button != null and button.is_visible_in_tree() and not button.disabled
	var inside := shown and root.get_visible_rect().has_point(button.get_global_rect().get_center())
	print("UF_ISOLATOR_PLACE menu=%d structure=%d row=%d control=%d inside=%d" % [
		int(menu.get("state","") == "menu"),int(menu.get("category","") == "structure"),
		int(row_present),int(shown),int(inside)])
	if not await click_node("Building_" + Buildings.TYPE_COPPER_ISOLATOR, hud):
		finish()
		return
	var selected: Dictionary = game.call("architect_status")
	var build_ok: bool = bool(colony.call("can_place", Buildings.TYPE_COPPER_ISOLATOR,AT).get("ok",false))
	var visible: bool = int(game.call("tile_state",AT)) == World.VISIBLE
	print("UF_ISOLATOR_PLACE selected=%d legal=%d visible=%d" % [
		int(selected.get("state","") == "placing" and selected.get("type_id","") == Buildings.TYPE_COPPER_ISOLATOR),
		int(build_ok),int(visible)])
	game.call("debug_move_camera", World.tile_center_world(AT))
	await frames(8)
	var pixel := point(AT)
	var motion := InputEventMouseMotion.new()
	motion.position = pixel
	motion.global_position = pixel
	root.push_input(motion,true)
	await frames(2)
	var real_preview: Dictionary = game.call("preview_report")
	var real_tile: Vector2i = World.world_pos_to_tile(game.call("screen_to_world",pixel))
	print("UF_ISOLATOR_PLACE screen=%d painted=%d drawn_ok=%d" % [
		int(real_tile == AT),int(bool(real_preview.get("drawn",false)) and real_preview.get("origin") == AT),
		int(bool(real_preview.get("valid",false)))])
	await mouse(pixel)
	var switch_id := site_id(AT)
	var hit: Dictionary = game.call("building_at",AT)
	print("UF_ISOLATOR_PLACE site=%d kind=%d blueprint=%d bill=%d east_off=%d south_on=%d" % [
		int(not switch_id.is_empty()),int(hit.get("type","") == Buildings.TYPE_COPPER_ISOLATOR),
		int(hit.get("state","") == "blueprint"),int(int(colony.call("missing_materials",switch_id).get(copper,0)) == 1),
		int(not powered(east_id)),int(powered(south_id))])
	if bool(game.call("architect_status").get("active",false)):
		await key(KEY_ESCAPE)
	if bool(game.call("architect_status").get("active",false)):
		await key(KEY_ESCAPE)
	if not ck(not switch_id.is_empty() and str(colony.call("building_state",switch_id)) == "blueprint" \
		and int(colony.call("missing_materials", switch_id).get(copper,0)) == 1 and not powered(east_id) and powered(south_id),
		"real Architect placement creates a paid unfinished blueprint, not an electrical connection"):
		finish()
		return
	stage = 2
	var east_worker_id := str(ids[0])
	var south_worker_id := str(ids[1])
	game.call("set_work_priority",east_worker_id,Settings.JOB_HAULING,4)
	game.call("set_work_priority",east_worker_id,Settings.JOB_CONSTRUCTION,4)
	game.call("set_simulation_paused",false)
	for _i in 1600:
		if bool(game.call("is_building_complete",switch_id)):
			break
		await process_frame
	game.call("set_simulation_paused",true)
	game.call("set_work_priority",east_worker_id,Settings.JOB_HAULING,0)
	game.call("set_work_priority",east_worker_id,Settings.JOB_CONSTRUCTION,0)
	if not ck(bool(game.call("is_building_complete",switch_id)) and int(colony.call("storage_total",store_id,copper)) == 0 \
		and int(colony.call("delivered_of",switch_id).get(copper,0)) == 1 \
		and bool(colony.call("get_building",switch_id).get("power_disabled",false)) and not powered(east_id) and powered(south_id),
		"real hauling and construction consumes the copper, completing a switch that starts open"):
		finish()
		return
	stage = 3
	var east_worker: Node2D = game.call("_colonist_by_id",east_worker_id)
	var south_worker: Node2D = game.call("_colonist_by_id",south_worker_id)
	if not await toggle("circuit_close") or not powered(east_id) or not powered(south_id) \
			or not await operate(EAST,east_worker,east_worker_id) or not await operate(SOUTH,south_worker,south_worker_id):
		finish()
		return
	game.call("set_simulation_paused",false)
	for _i in 1300:
		if scan_count(east_id)>0 and scan_count(south_id)>0:
			break
		await process_frame
	game.call("set_simulation_paused",true)
	if not ck(scan_count(east_id)>0 and scan_count(south_id)>0 and owns_scanner(east_id,east_worker_id) \
			and owns_scanner(south_id,south_worker_id) and powered(east_id) and powered(south_id),
			"normal clicks connect the circuit and both actual assigned scanners discover ore"):
		finish()
		return
	stage = 4
	if not await toggle("circuit_open") or powered(east_id) or not powered(south_id):
		finish()
		return
	var east_before := scan_count(east_id)
	var south_before := scan_count(south_id)
	game.call("set_simulation_paused",false)
	for _i in 1000:
		if scan_count(south_id)>south_before:
			break
		await process_frame
	game.call("set_simulation_paused",true)
	if not ck(scan_count(east_id)==east_before and scan_count(south_id)>south_before and owns_scanner(east_id,east_worker_id) \
		and str(east_worker.get("work_kind")) == "scan" and not powered(east_id) and powered(south_id),
		"opening freezes the named eastern scanner without releasing its claim while the southern scanner still works"):
		finish()
		return
	stage = 5
	if not await toggle("circuit_close"):
		finish()
		return
	game.call("set_simulation_paused",false)
	for _i in 1000:
		if scan_count(east_id)>east_before:
			break
		await process_frame
	game.call("set_simulation_paused",true)
	if not ck(scan_count(east_id)>east_before and owns_scanner(east_id,east_worker_id) \
			and powered(east_id) and powered(south_id),
			"closing resumes the same operator's real eastern scanning without a new order"):
		finish()
		return
	stage = 6
	if not await toggle("circuit_open"):
		finish()
		return
	await key(KEY_F5)
	await frames(12)
	ck(FileAccess.file_exists("user://saves/default/world.json") and bool(game.call("last_save_ok")),
		"ordinary F5 writes the open switch for the separate process")
	stage = 7
	finish()


func continue_lane() -> void:
	var east_id := site_id(EAST)
	var south_id := site_id(SOUTH)
	var switch_id := site_id(AT)
	var row: Dictionary = colony.call("get_building",switch_id)
	stage = 7
	if not ck(not east_id.is_empty() and not south_id.is_empty() and not switch_id.is_empty() \
		and bool(row.get("power_disabled",false)) and int(colony.call("delivered_of",switch_id).get(Items.ID_COPPER_INGOT,0)) == 1 \
		and not powered(east_id) and powered(south_id),
		"fresh engine process continues the real save; copper bill and open circuit survive"):
		finish()
		return
	stage = 8
	if not ck(await toggle("circuit_close") and powered(east_id) and powered(south_id),
		"ordinary click after cold load restores both electric branches"):
		finish()
		return
	stage = 9
	var bypass := free_lines([Vector2i(1,-1),Vector2i(2,-1),Vector2i(3,-1),Vector2i(4,-1),Vector2i(5,-1)])
	ck(bypass and await toggle("circuit_open") and bool(colony.call("get_building",switch_id).get("power_disabled",false)) \
		and powered(east_id) and powered(south_id),
		"a real cardinal bypass legitimately feeds both branches even with the switch open")
	stage = 10
	finish()
