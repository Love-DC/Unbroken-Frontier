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
	print("WALL_REPAIR %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	if ROUTE_MODE in OS.get_cmdline_user_args():
		print("UF_WALL_REPAIR_ROUTE_FEEDBACK passed=%d total=%d" % [passed, total])
		quit(0 if passed == total and total == 7 else 1)
		return
	print("UF_WALL_REPAIR passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-wall-repair.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-wall-repair-") \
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

const WOOD := "wood.log"
const REPAIR := "repair_wood_wall"
const ROUTE_MODE := "--uf-wall-repair-route-feedback"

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
	var wall := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(-3, 1), Vector2i(2, -2)], Buildings.TYPE_WOOD_WALL)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if wall.is_empty() or not bool(colony.call("add_cargo", id, WOOD, 2).get("ok", false)):
		finish()
		return
	var wall_id := str(wall.site)
	var full := int(colony.call("building_health", wall_id))
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 1 if job == Settings.JOB_CONSTRUCTION else 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
	if not await choose_actor(actor, id):
		finish()
		return
	var rows := await open_site(wall.tile)
	var unavailable := row_index(rows, REPAIR) < 0
	hud.call("close_context_menu")
	var damaged: Dictionary = colony.call("damage_building", wall_id, 80)
	var initial := int(damaged.get("hp", 0))
	rows = await open_site(wall.tile)
	var row := row_index(rows, REPAIR)
	if not ck(unavailable and row >= 0 and full == 120 and initial == 40
		and str(rows[row].get("label", "")).contains("1 log")
		and str(rows[row].get("label", "")).contains("60 HP"),
		"only a damaged wall offers repair, with material cost and bounded actual restoration"):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var key := "repair:" + wall_id
	if ROUTE_MODE in OS.get_cmdline_user_args():
		if not await check_repair_route_feedback(wall.tile, actor, colony, scheduler, id, wall_id, initial):
			finish()
			return
		rows = await open_site(wall.tile)
		row = row_index(rows, REPAIR)
		if row < 0:
			finish()
			return
	await click_row(row)
	if not ck(str(actor.get("work_kind")) == "repair_wall" and str(scheduler.call("owner_of", key)) == id
		and int(colony.call("building_health", wall_id)) == initial and int(colony.call("cargo_total", WOOD)) == 2,
		"real right-click claims the repair and begins without immediate heal or material debit"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1000:
		if float(actor.get_meta("wood_wall_repair_seconds", 0.0)) >= 1.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(float(actor.get_meta("wood_wall_repair_seconds", 0.0)) >= 1.0
		and float(actor.get_meta("wood_wall_repair_seconds", 0.0)) < 2.0
		and int(colony.call("building_health", wall_id)) == initial and int(colony.call("cargo_total", WOOD)) == 2,
		"one actual work second at the wall does not grant free HP or spend material early"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1000:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var repaired := int(colony.call("building_health", wall_id))
	if not ck(repaired == 100 and int(colony.call("cargo_total", WOOD)) == 1
		and str(scheduler.call("owner_of", key)).is_empty(),
		"actual full repair duration restores exactly 60 HP and consumes only one real carried log"):
		finish()
		return
	rows = await open_site(wall.tile)
	row = row_index(rows, REPAIR)
	if row < 0:
		finish()
		return
	var capped := str(rows[row].get("label", "")).contains("20 HP")
	await click_row(row)
	var had_claim := str(scheduler.call("owner_of", key)) == id
	var moved := bool(game.call("command_selected_move", World.tile_center_world(here)))
	game.call("set_simulation_paused", false)
	await frames(220)
	game.call("set_simulation_paused", true)
	ck(capped and had_claim and moved and str(scheduler.call("owner_of", key)).is_empty()
		and int(colony.call("building_health", wall_id)) == repaired and int(colony.call("cargo_total", WOOD)) == 1,
		"moving away cancels the second repair with no free HP and no wood loss")
	finish()


## Exercise the real menu and shared navigator. Block the repair approaches
## without changing the damage, material, selected resident or claim.
func check_repair_route_feedback(tile: Vector2i, actor: Node2D, colony: Object,
		scheduler: Object, id: String, wall: String, initial: int) -> bool:
	hud.call("close_context_menu")
	TranslationServer.set_locale("zh_CN")
	var blocked: Array[Vector2i] = []
	for y in range(-1, 2):
		for x in range(-1, 2):
			if x != 0 or y != 0:
				var approach := tile + Vector2i(x, y)
				if bool(game.call("is_tile_walkable", approach)) and bool(game.call("debug_block_tile", approach)):
					blocked.append(approach)
	var row := row_index(await open_site(tile), REPAIR)
	if row >= 0:
		await click_row(row)
	var not_started := not bool(actor.get("has_work_target")) and str(scheduler.call("owner_of", "repair:" + wall)).is_empty()
	var temporary := str(game.call("toast_text")) == "暂未找到可达的维修位置。请重试。"
	for approach: Vector2i in blocked:
		game.call("debug_unblock_tile", approach)
	if not ck(not blocked.is_empty() and row >= 0 and temporary and not_started
		and int(colony.call("cargo_total", WOOD)) == 2 and int(colony.call("building_health", wall)) == initial,
		"real failed repair click reports a temporary route problem without spending or claiming"):
		return false
	TranslationServer.set_locale("en")
	hud.call("close_context_menu")
	row = row_index(await open_site(tile), REPAIR)
	if row < 0:
		return false
	game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 0)
	await click_row(row)
	game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 1)
	return ck(str(game.call("toast_text")) == "Wall repair is no longer available"
		and not bool(actor.get("has_work_target")) and str(scheduler.call("owner_of", "repair:" + wall)).is_empty()
		and int(colony.call("cargo_total", WOOD)) == 2 and int(colony.call("building_health", wall)) == initial,
		"an expired offer still reports the normal stale repair error without spending or claiming")
