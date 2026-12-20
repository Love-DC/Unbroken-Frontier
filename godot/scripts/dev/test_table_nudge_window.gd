extends SceneTree

## Native one-cell wooden table nudge in an isolated new colony.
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
	print("TABLE_NUDGE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_TABLE_NUDGE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-table-nudge.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-table-nudge-") \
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
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-table-nudge"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	for _frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var fixture: Dictionary = {}
	var origin := here
	var target := here
	for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		origin = here + dir
		target = here + dir * 2
		if int((game.call("plant_info", target) as Dictionary).get("species", 0)) > 0 \
				or not bool((colony.call("can_place", Buildings.TYPE_WOOD_TABLE, target) as Dictionary).get("ok", false)):
			continue
		fixture = build_fixture(here, colony, [dir], Buildings.TYPE_WOOD_TABLE)
		if bool((game.call("architect_status") as Dictionary).get("active", false)):
			game.call("toggle_architect")
		if fixture.is_empty():
			continue
		if not (game.call("_table_nudge_offer", str(fixture.site)) as Dictionary).is_empty():
			break
		game.call("demolish_building", str(fixture.site))
		fixture = {}
	if fixture.is_empty():
		finish()
		return
	var table_id := str(fixture.site)
	var initial: Dictionary = colony.call("get_building", table_id)
	var current_size: int = colony.call("building_count")
	var row := row_index(await open_site(origin), "nudge_wood_table")
	if not ck(row >= 0 and not bool(game.call("is_tile_walkable", origin)) \
			and bool(game.call("is_tile_walkable", target)),
			"the selected nearby idle resident gets the real push menu"):
		finish()
		return
	var blocker: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_CHAIR, target)
	if not bool(blocker.get("ok", false)):
		finish()
		return
	await click_row(row)
	if not ck(colony.call("building_origin", table_id) == origin \
			and str((colony.call("building_at_tile", target) as Dictionary).get("id", "")) == str(blocker.id),
			"stale UI cannot replace the new occupant or move the table"):
		finish()
		return
	colony.call("remove_building", str(blocker.id))
	hud.call("close_context_menu")
	row = row_index(await open_site(origin), "nudge_wood_table")
	if row < 0:
		finish()
		return
	await click_row(row)
	var expected: Dictionary = initial.duplicate(true)
	expected["x"] = target.x
	expected["y"] = target.y
	if not ck(colony.call("get_building", table_id) == expected and colony.call("building_count") == current_size \
			and (colony.call("building_at_tile", origin) as Dictionary).is_empty(),
			"mouse pushes the same completed table while keeping the full original record except coordinates"):
		finish()
		return
	if not ck(bool(game.call("is_tile_walkable", origin)) and not bool(game.call("is_tile_walkable", target)) \
			and target in (game.call("drawn_building_origins") as Array) and not origin in (game.call("drawn_building_origins") as Array),
			"physical path obstruction and rendering both follow the moved table"):
		finish()
		return
	hud.call("close_context_menu")
	if not ck(row_index(await open_site(target), "nudge_wood_table") < 0,
			"the resident stayed put and cannot push remotely"):
		finish()
		return
	finish()
