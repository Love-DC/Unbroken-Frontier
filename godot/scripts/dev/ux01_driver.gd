extends Node

## UX-01 acceptance driver (Issue #64).
##
## Runs inside the formal `res://scenes/game/colony_world.tscn`, not a mock
## scene. The driver spawns a proxy on the tree root so a scene change cannot
## free it, then performs real pointer/key input through the viewport:
##
##   select colonist -> inspect building/blueprint/pile/tile ->
##   right click ore/pile/bench/wall/tree -> choose a menu action ->
##   confirm the controller actually executed it
##
## It also proves the menu query is read-only, Esc/outside clicks do not leak
## world commands, fogged cells reveal nothing, and en/zh_CN labels render.
##
## Modes (`-- --uf-ux01-mode=`):
##   full   the complete suite in one process (headless or graphical)
##
## Screenshots are written only when `--uf-ux01-shot-prefix=` is supplied.

const COLONY_SCENE: String = "res://scenes/game/colony_world.tscn"
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")

const SLOT: String = "ux01_probe"
const TILE_PX: float = 16.0
const WALL_TILE: Vector2i = Vector2i(6, 6)
const BLUEPRINT_TILE: Vector2i = Vector2i(7, 6)
const BENCH_TILE: Vector2i = Vector2i(10, 6)
const ITEM_TILE: Vector2i = Vector2i(9, 9)
const ORE_TILE: Vector2i = Vector2i(4, 4)
const FOGGED_TILE: Vector2i = Vector2i(15, 15)

var _mode: String = "full"
var _shot_prefix: String = ""
var _report: Dictionary = {"checks": {}, "ok": false, "completed": false}
var _controller: Node = null
var _hud: Object = null
var _is_proxy: bool = false
var _tree_tile: Vector2i = Vector2i(-1, -1)
var _empty_tile: Vector2i = Vector2i(-1, -1)
## A headless window is 64x64, so GUI Buttons cannot be hit there. Graphical
## runs additionally exercise the real `pressed` signal with mouse events.
var _graphical: bool = false
var _window_size: Vector2i = Vector2i.ZERO


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-ux01-mode="):
			_mode = str(arg.trim_prefix("--uf-ux01-mode="))
		elif arg.begins_with("--uf-ux01-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-ux01-shot-prefix="))
		elif arg.begins_with("--uf-ux01-window="):
			var parts: PackedStringArray = str(arg.trim_prefix("--uf-ux01-window=")).split("x")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				_window_size = Vector2i(parts[0].to_int(), parts[1].to_int())
	_report["mode"] = _mode
	call_deferred("_dispatch")


func _dispatch() -> void:
	if not _is_proxy:
		var proxy: Node = Node.new()
		proxy.name = "UX01Driver"
		proxy.set_script(get_script())
		proxy.set("_is_proxy", true)
		proxy.set("_mode", _mode)
		proxy.set("_shot_prefix", _shot_prefix)
		proxy.set("_window_size", _window_size)
		get_tree().root.add_child(proxy)
		return
	if DisplayServer.get_name() != "headless" and _window_size != Vector2i.ZERO:
		DisplayServer.window_set_size(_window_size)
		await _wait_frames(8)
	await _run_full()
	_report["ok"] = _all_checks_ok()
	_check("run_completed", bool(_report.get("completed", false)),
		"every step ran" if bool(_report.get("completed", false)) else "aborted early")
	_print_summary()
	get_tree().quit(0 if bool(_report["ok"]) else 2)


func _run_full() -> void:
	_clear_slot()
	_clear_guide_memory()
	LocaleScript.set_locale(LocaleScript.EN, false)
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(COLONY_SCENE)
	var arrived: bool = await _wait_until(func() -> bool: return _at_scene(COLONY_SCENE), 900)
	if not _check("formal_scene_loaded", arrived, _scene_path()):
		return
	await _wait_frames(30)
	_controller = tree.current_scene
	_hud = _controller.get_node_or_null("HUD")
	if not _check("player_hud_bound", _hud != null
			and str((_hud.get_script() as Script).resource_path).ends_with("player_hud.gd"),
			"HUD script"):
		return
	var streamed: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	if not _check("world_streamed", streamed, "chunk 0,0"):
		return
	await _wait_frames(20)
	if bool(_hud.call("guide_visible")):
		_press_key(KEY_ENTER)
		await _wait_frames(6)
	_freeze_autonomous_work()
	await _seed_world()
	var architect_status: Dictionary = _controller.call("architect_status") as Dictionary
	_check("architect_closed_after_seed", not bool(architect_status.get("active", true)),
		str(architect_status.get("state", "")))
	if not await _locate_objects():
		return
	_graphical = get_viewport().get_visible_rect().size.x >= 800.0
	print("[UX01_VIEWPORT] size=%s graphical=%s" % [
		str(get_viewport().get_visible_rect().size), str(_graphical)])
	await _run_selection_checks()
	await _run_dynamic_inspection_checks()
	await _run_layout_and_menu_checks()
	await _run_context_checks()
	await _run_input_isolation_checks()
	await _run_button_mouse_leak_checks()
	await _run_cancel_and_move_checks()
	await _run_fog_checks()
	await _run_locale_checks()
	await _run_real_button_checks()
	await _run_chunk_reload_checks()
	_report["completed"] = true


func _freeze_autonomous_work() -> void:
	for id_v in (_controller.call("colonist_ids") as Array):
		var id: String = str(id_v)
		for job in PlayerTextScript.JOB_ORDER:
			_controller.call("set_work_priority", id, str(job), 0)
	_controller.call("debug_reset_work_state")
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(1, 1)))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(8, 4)))


func _seed_world() -> void:
	# Complete building, blueprint, bench, pile and ore: all inside the initial
	# vision union so the player can actually see what the test clicks.
	_controller.call("place_building", "wood_wall", WALL_TILE)
	_controller.call("choose_building", "wood_wall")
	_controller.call("place_blueprint_at", BLUEPRINT_TILE)
	_controller.call("place_building", "research_bench", BENCH_TILE)
	_controller.call("debug_add_ground_items", ITEM_TILE, "wood.log", 3)
	_controller.call("debug_set_surface_ore", ORE_TILE, 1, 12)
	_controller.call("debug_set_surface_ore", FOGGED_TILE, 1, 9)
	# A fixed visible tree keeps the "no direct chop order" assertion exact;
	# gameplay never seeds a tree this way.
	_controller.call("debug_set_tree", Vector2i(12, 9), 1, 100, true)
	# choose_building() deliberately leaves ArchitectMode in placing mode: a
	# player normally chains blueprints until Esc/right-click. This test seeds
	# through controller methods, so close that modal session explicitly before
	# exercising the real pointer path; otherwise LMB would keep placing and the
	# first RMB would only return to the Architect menu.
	var architect: Object = _controller.get("architect") as Object
	if architect != null:
		architect.call("close")
	_controller.call("clear_architect_cursor")
	# The dim ore memory may have been recorded by an earlier run; this isolated
	# profile starts clean, so the far cell must stay UNEXPLORED.
	await _wait_frames(20)


func _locate_objects() -> bool:
	for x in range(0, 15):
		for y in range(0, 15):
			var tile: Vector2i = Vector2i(x, y)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if _tree_tile == Vector2i(-1, -1):
				var tree: Dictionary = _controller.call("tree_info", tile)
				var layer: Node = _controller.get_node_or_null("TreeLayer")
				if int(tree.get("tree_id", 0)) != 0 and layer != null \
						and int(layer.call("rendered_tree_kind", tile)) > 0:
					_tree_tile = tile
			if _empty_tile == Vector2i(-1, -1) and _is_empty_walkable(tile):
				_empty_tile = tile
	if not _check("found_visible_tree", _tree_tile != Vector2i(-1, -1),
			"tree at %s" % str(_tree_tile)):
		return false
	if not _check("found_empty_walkable_tile", _empty_tile != Vector2i(-1, -1),
			"empty tile at %s" % str(_empty_tile)):
		return false
	return true


func _is_empty_walkable(tile: Vector2i) -> bool:
	if not bool(_controller.call("is_tile_walkable", tile)):
		return false
	if not (_controller.call("building_at", tile) as Dictionary).is_empty():
		return false
	if bool(_controller.call("has_ground_items", tile)):
		return false
	if bool(_controller.call("is_mineable_ore", tile)):
		return false
	for pos_v in (_controller.call("colonist_positions") as Array):
		if ExplorationScript.world_pos_to_tile(pos_v as Vector2) == tile:
			return false
	return true


# ---------------------------------------------------------------- selection

func _run_selection_checks() -> void:
	var colonist_pos: Vector2 = (_controller.call("colonist_positions") as Array)[0] as Vector2
	await _focus_world(colonist_pos, 4.0)
	_click_world(colonist_pos, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	var actor: String = str(_controller.call("selected_colonist_id"))
	_check("colonist_click_selects_command_actor", actor == "Colonist0", actor)
	var target: Dictionary = _controller.call("inspect_target") as Dictionary
	_check("colonist_is_inspect_target", str(target.get("kind", "")) == "colonist",
		str(target.get("kind", "")))
	_check("colonist_inspection_is_visible", str(_hud.call("inspect_text")).contains("Colonist"),
		str(_hud.call("inspect_text")).replace("\n", " | "))
	await _shot("01_select_colonist")

	await _focus_tile(WALL_TILE, 5.0)
	_click_tile(WALL_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	target = _controller.call("inspect_target") as Dictionary
	_check("building_inspected", str(target.get("kind", "")) == "building",
		str(target.get("kind", "")))
	_check("building_inspection_names_type",
		str(_hud.call("inspect_text")).contains("Wood Wall"), "Wood Wall")
	_check("actor_kept_when_inspecting_building",
		str(_controller.call("selected_colonist_id")) == "Colonist0", "Colonist0")
	await _shot("02_inspect_building")

	await _focus_tile(BLUEPRINT_TILE, 5.0)
	_click_tile(BLUEPRINT_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	target = _controller.call("inspect_target") as Dictionary
	_check("blueprint_inspected", str(target.get("kind", "")) == "building"
		and str(target.get("state", "")) != "complete", str(target.get("state", "")))
	_check("actor_kept_when_inspecting_blueprint",
		str(_controller.call("selected_colonist_id")) == "Colonist0", "Colonist0")

	await _focus_tile(ITEM_TILE, 5.0)
	_click_tile(ITEM_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	target = _controller.call("inspect_target") as Dictionary
	_check("ground_item_inspected", str(target.get("kind", "")) == "item",
		str(target.get("kind", "")))
	_check("ground_item_shows_type_and_count",
		str(_hud.call("inspect_text")).contains("wood") and str(_hud.call("inspect_text")).contains("3"),
		str(_hud.call("inspect_text")).replace("\n", " | "))
	_check("actor_kept_when_inspecting_item",
		str(_controller.call("selected_colonist_id")) == "Colonist0", "Colonist0")
	await _shot("03_inspect_item")

	await _focus_tile(_empty_tile, 5.0)
	_click_tile(_empty_tile, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	target = _controller.call("inspect_target") as Dictionary
	_check("tile_inspected", str(target.get("kind", "")) == "tile", str(target.get("kind", "")))
	_check("tile_inspection_is_player_facing",
		PlayerTextScript.is_player_facing(str(_hud.call("inspect_text"))),
		str(_hud.call("inspect_text")).replace("\n", " | "))
	_check("actor_kept_when_inspecting_tile",
		str(_controller.call("selected_colonist_id")) == "Colonist0", "Colonist0")


# ------------------------------------------------- dynamic inspection (review)

func _run_dynamic_inspection_checks() -> void:
	# The panel is a live projection, not the dictionary copied at click time.
	await _focus_tile(ITEM_TILE, 5.0)
	_click_tile(ITEM_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	var before: String = str(_hud.call("inspect_text"))
	_check("dynamic_item_start", before.contains("3"), before.replace("\n", " | "))
	_controller.call("debug_add_ground_items", ITEM_TILE, "wood.log", 2)
	var updated: bool = await _wait_until(func() -> bool:
		_hud.call("refresh_now")
		return str(_hud.call("inspect_text")).contains("5"), 300)
	_check("ground_item_count_updates_live", updated,
		str(_hud.call("inspect_text")).replace("\n", " | "))

	await _focus_tile(ORE_TILE, 5.0)
	_click_tile(ORE_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	before = str(_hud.call("inspect_text"))
	_check("dynamic_ore_start", before.contains("12"), before.replace("\n", " | "))
	_controller.call("debug_set_surface_ore", ORE_TILE, 1, 7)
	updated = await _wait_until(func() -> bool:
		_hud.call("refresh_now")
		return str(_hud.call("inspect_text")).contains("7 left"), 300)
	_check("ore_remaining_updates_live", updated,
		str(_hud.call("inspect_text")).replace("\n", " | "))

	await _focus_tile(BLUEPRINT_TILE, 5.0)
	_click_tile(BLUEPRINT_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	var site: Dictionary = _controller.call("building_at", BLUEPRINT_TILE) as Dictionary
	var site_id: String = str(site.get("id", ""))
	_check("dynamic_blueprint_identified", site_id != "", site_id)
	var colony_obj: Object = _controller.call("colony_object") as Object
	colony_obj.call("deliver_material", site_id, "wood.log", 2)
	updated = await _wait_until(func() -> bool:
		_hud.call("refresh_now")
		return str(_hud.call("inspect_text")).contains("2/2"), 300)
	_check("blueprint_materials_update_live", updated,
		str(_hud.call("inspect_text")).replace("\n", " | "))
	colony_obj.call("advance_construction", site_id, 1.0)
	updated = await _wait_until(func() -> bool:
		_hud.call("refresh_now")
		return str(_hud.call("inspect_text")).contains("25%"), 300)
	_check("blueprint_progress_updates_live", updated,
		str(_hud.call("inspect_text")).replace("\n", " | "))
	colony_obj.call("advance_construction", site_id, 10.0)
	updated = await _wait_until(func() -> bool:
		_hud.call("refresh_now")
		return str(_hud.call("inspect_text")).contains("Finished"), 300)
	_check("finished_building_shows_finished", updated,
		str(_hud.call("inspect_text")).replace("\n", " | "))
	_controller.call("demolish_building", site_id)
	_hud.call("refresh_now")
	await _wait_frames(3)
	var after_demolition: Dictionary = _controller.call("inspect_target") as Dictionary
	_check("demolished_building_clears_inspection", after_demolition.is_empty()
		and str(_hud.call("inspect_text")).is_empty(),
		"target=%s panel=%s" % [str(after_demolition), str(_hud.call("inspect_text"))])


# ------------------------------------------- layout / menu geometry (review)

func _run_layout_and_menu_checks() -> void:
	var colonist: Object = _controller.get_node_or_null("Colonists/Colonist0")
	var world: Vector2 = (colonist as Node2D).global_position
	await _focus_world(world, 4.0)
	_click_world(world, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	_hud.call("refresh_now")
	await _wait_frames(2)
	var card: Rect2 = _hud.call("colonist_card_rect")
	var inspect: Rect2 = _hud.call("inspect_panel_rect")
	var view: Rect2 = get_viewport().get_visible_rect()
	_check("colonist_card_readable", card.size.y > 0.0, str(card))
	_check("inspect_panel_readable", inspect.size.y > 0.0, str(inspect))
	_check("inspect_panel_stacks_above_colonist_card",
		card.size.y > 0.0 and inspect.size.y > 0.0 and not card.intersects(inspect)
		and inspect.end.y <= card.position.y + 0.5,
		"card=%s inspect=%s" % [str(card), str(inspect)])
	if _graphical:
		_check("inspect_panel_inside_viewport",
			inspect.position.y >= 0.0 and inspect.end.y <= view.end.y + 0.5,
			"view=%s inspect=%s" % [str(view), str(inspect)])

	for tile in [WALL_TILE, ITEM_TILE, _empty_tile]:
		await _focus_tile(tile, 5.0)
		_click_tile(tile, MOUSE_BUTTON_LEFT)
		await _wait_frames(4)
		_hud.call("refresh_now")
		card = _hud.call("colonist_card_rect")
		inspect = _hud.call("inspect_panel_rect")
		_check("layout_no_overlap_at_%d_%d" % [tile.x, tile.y],
			card.size.y > 0.0 and inspect.size.y > 0.0 and not card.intersects(inspect),
			"card=%s inspect=%s" % [str(card), str(inspect)])

	await _focus_tile(ORE_TILE, 5.0)
	_click_tile(ORE_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	var single: Rect2 = _hud.call("context_menu_rect")
	_check("single_action_menu_compact",
		single.size.x > 0.0 and single.size.x < 400.0 and single.size.y < 180.0, str(single))
	await _shot("08_compact_menu")
	_hud.call("close_context_menu")

	await _focus_tile(BENCH_TILE, 5.0)
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	var multi: Rect2 = _hud.call("context_menu_rect")
	_check("multi_action_menu_grows_with_content", multi.size.y > single.size.y,
		"single=%s multi=%s" % [str(single), str(multi)])
	if _graphical:
		_check("multi_action_menu_fits_viewport", multi.size.x <= view.size.x,
			"view=%s multi=%s" % [str(view), str(multi)])
	_hud.call("close_context_menu")

	var payload: Dictionary = _controller.call("context_actions_at_screen", _tile_screen(BENCH_TILE))
	_hud.call("open_context_menu", payload, view.end - Vector2(4, 4))
	await _wait_frames(3)
	var edge: Rect2 = _hud.call("context_menu_rect")
	if _graphical:
		_check("menu_clamped_at_viewport_edge",
			edge.position.x >= view.position.x and edge.position.y >= view.position.y
			and edge.end.x <= view.end.x and edge.end.y <= view.end.y,
			"view=%s menu=%s" % [str(view), str(edge)])
	await _shot("09_edge_menu")
	_hud.call("close_context_menu")


# ------------------------------------------- input isolation (review High 1)

func _run_input_isolation_checks() -> void:
	await _focus_tile(BENCH_TILE, 5.0)
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	if not _check("isolation_menu_opened", bool(_hud.call("context_menu_open")), "bench"):
		return
	var before: Dictionary = _world_snapshot()
	var keys: Array = [KEY_X, KEY_R, KEY_B, KEY_F5, KEY_F9, KEY_H, KEY_C,
		KEY_G, KEY_0, KEY_1, KEY_2, KEY_3, KEY_4, KEY_P]
	for keycode in keys:
		_press_key(keycode, false)
		await _wait_frames(2)
	for keycode in [KEY_0, KEY_1, KEY_2, KEY_3, KEY_4]:
		_press_key(keycode, true)
		await _wait_frames(2)
	# Non-menu mouse input inside the panel: RMB and wheel must stay local.
	var menu: Rect2 = _hud.call("context_menu_rect")
	var inside: Vector2 = menu.position + Vector2(6.0, 6.0)
	_click_point(inside, MOUSE_BUTTON_RIGHT)
	await _wait_frames(2)
	_wheel_at(inside, MOUSE_BUTTON_WHEEL_UP)
	_wheel_at(inside, MOUSE_BUTTON_WHEEL_DOWN)
	await _wait_frames(3)
	var after: Dictionary = _world_snapshot()
	_check("menu_consumes_keyboard_and_mouse_input", before == after
		and bool(_hud.call("context_menu_open")),
		"before=%s after=%s open=%s" % [str(before), str(after),
			str(_hud.call("context_menu_open"))])
	_press_key(KEY_ESCAPE, false)
	await _wait_frames(3)
	_check("menu_esc_still_consumes_input", before == _world_snapshot()
		and not bool(_hud.call("context_menu_open")),
		"after=%s" % str(_world_snapshot()))


# ------------------------------- menu-Button mouse leak (review round 2, High)

## The first round dispatched mouse isolation from the panel rect only, so a
## wheel tick or a right/middle click that landed ON a real menu Button was
## treated as "over a Button" and passed through to the world camera. Point the
## cursor at an actual Button and fire every non-left button there, including a
## full middle-button drag (press -> motion with `relative` -> release), which is
## what `_unhandled_input()` turns into a `pan_camera()` move.
func _run_button_mouse_leak_checks() -> void:
	# Sensitivity control first: the very same drag injected over open ground MUST
	# pan Camera2D, otherwise "no pan over the menu Button" would prove nothing
	# about the probe and everything about a dead test.
	await _focus_tile(_empty_tile, 5.0)
	var ground: Vector2 = _tile_screen(_empty_tile)
	var control_before: String = str(_controller.call("camera_position"))
	_middle_drag_at(ground, Vector2(60.0, 40.0))
	await _wait_frames(4)
	_check("middle_drag_probe_is_sensitive",
		str(_controller.call("camera_position")) != control_before,
		"pos %s -> %s" % [control_before, str(_controller.call("camera_position"))])

	await _focus_tile(BENCH_TILE, 5.0)
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	if not _check("button_leak_menu_opened", bool(_hud.call("context_menu_open")), "bench"):
		return
	var rows: Node = (_hud as Node).get_node_or_null("ContextMenu/Rows")
	if not _check("button_leak_rows_present", rows != null
			and rows.get_child_count() > 0, str(rows.get_child_count() if rows != null else -1)):
		return
	var button: Button = rows.get_child(0) as Button
	var centre: Vector2 = button.global_position + button.size * 0.5
	var button_rect: Rect2 = button.get_global_rect()
	var menu_rect: Rect2 = _hud.call("context_menu_rect") as Rect2
	# Where the "hit" comes from matters for the evidence: the headless viewport is
	# 64x64, so a point can only be inside the Button *rectangle* there. Real GUI
	# hit-testing is asserted below only when a real viewport exists.
	print("[UX01_BTN] hit_test=%s view=%s button=%s centre=%s menu=%s" % [
		"gui" if _graphical else "synthetic-rect",
		str(get_viewport().get_visible_rect().size), str(button_rect), str(centre),
		str(menu_rect)])
	_check("button_centre_is_inside_button_rect",
		button_rect.has_point(centre) and menu_rect.has_point(centre),
		"centre=%s button=%s menu=%s" % [str(centre), str(button_rect), str(menu_rect)])
	if _graphical:
		_hover_at(centre)
		await _wait_frames(2)
		var hovered: Control = get_viewport().gui_get_hovered_control()
		_check("button_centre_is_real_gui_hit", hovered == button,
			hovered.name if hovered != null else "none")

	var before: Dictionary = _world_snapshot()
	var zoom_before: String = str(_controller.call("camera_zoom"))
	var pos_before: String = str(_controller.call("camera_position"))

	# The middle drag goes FIRST, from a clean menu state: a leaked wheel tick or
	# right click can re-anchor the camera (and a leaked right click re-opens the
	# menu over a different tile), which would invalidate the Button rect this
	# drag is aimed at. Capture the camera immediately before the drag so the
	# assertion is attributable to the drag alone.
	var drag_pos_before: String = pos_before
	var drag_zoom_before: String = zoom_before
	_middle_drag_at(centre, Vector2(60.0, 40.0))
	await _wait_frames(4)
	_check("button_middle_drag_does_not_pan_camera",
		str(_controller.call("camera_position")) == drag_pos_before
		and str(_controller.call("camera_zoom")) == drag_zoom_before,
		"pos %s -> %s zoom %s -> %s" % [drag_pos_before,
			str(_controller.call("camera_position")), drag_zoom_before,
			str(_controller.call("camera_zoom"))])
	_check("button_middle_drag_keeps_menu_open",
		bool(_hud.call("context_menu_open")), "still open")
	# The press itself must never arm the world drag; this is the state that would
	# have let the very next motion pan Camera2D.
	_check("button_middle_press_does_not_start_camera_drag",
		not bool(_controller.get("_camera_dragging")),
		"dragging=%s" % str(_controller.get("_camera_dragging")))

	# Wheel both ways, then a right click, all dead centre on the Button. None of
	# them is a menu action, and none may reach the world.
	_wheel_at(centre, MOUSE_BUTTON_WHEEL_UP)
	await _wait_frames(2)
	_wheel_at(centre, MOUSE_BUTTON_WHEEL_DOWN)
	await _wait_frames(2)
	_click_point(centre, MOUSE_BUTTON_RIGHT)
	await _wait_frames(3)

	var after: Dictionary = _world_snapshot()
	_check("button_wheel_and_rmb_mmb_keep_menu_open",
		bool(_hud.call("context_menu_open")), "still open")
	_check("button_wheel_and_rmb_mmb_do_not_change_world", before == after,
		"before=%s after=%s" % [str(before), str(after)])
	_check("button_wheel_does_not_zoom_camera",
		str(_controller.call("camera_zoom")) == zoom_before
		and str(_controller.call("camera_position")) == pos_before,
		"zoom %s -> %s pos %s -> %s" % [zoom_before, str(_controller.call("camera_zoom")),
			pos_before, str(_controller.call("camera_position"))])

	# The left button path is asserted separately by `_run_real_button_checks`,
	# which watches the Button's own `pressed` signal and the issued order.
	_hud.call("close_context_menu")
	await _wait_frames(2)


func _world_snapshot() -> Dictionary:
	var save_sig: String = "none"
	var save_path: String = "user://saves/%s/world.json" % SLOT
	if FileAccess.file_exists(save_path):
		var f: FileAccess = FileAccess.open(save_path, FileAccess.READ)
		if f != null:
			save_sig = str(f.get_as_text().hash())
			f.close()
	var work_rows: Array = []
	for id_v in (_controller.call("colonist_ids") as Array):
		var id: String = str(id_v)
		var colonist: Object = _controller.get_node_or_null("Colonists/%s" % id)
		if colonist == null:
			work_rows.append([id, "missing"])
			continue
		work_rows.append([id, str(colonist.get("work_kind")), str(colonist.get("work_building_id")),
			str(colonist.get("work_tile")), bool(colonist.get("has_move_target"))])
	return {
		"claims": JSON.stringify(_controller.call("work_claims")),
		"buildings": JSON.stringify(_controller.call("building_ids")),
		"research": JSON.stringify(_controller.call("research_summary")),
		"profiles": JSON.stringify(_controller.call("work_profile_report")),
		"work": JSON.stringify(work_rows),
		"selected": str(_controller.call("selected_colonist_id")),
		"architect": JSON.stringify(_controller.call("architect_status")),
		"camera": "%s|%s" % [str(_controller.call("camera_position")),
			str(_controller.call("camera_zoom"))],
		"save": save_sig,
		"roster": str(_hud.call("roster_visible")),
		"guide": str(_hud.call("guide_visible")),
	}


# ------------------------------------------------------------ context menu

func _run_context_checks() -> void:
	# Query purity: opening the menu must not move, claim or mutate an item.
	await _focus_tile(ORE_TILE, 5.0)
	var screen: Vector2 = _tile_screen(ORE_TILE)
	var claims_before: String = JSON.stringify(_controller.call("work_claims"))
	var ore_before: Dictionary = _controller.call("surface_ore_info", ORE_TILE)
	var payload: Dictionary = _controller.call("context_actions_at_screen", screen)
	var claims_after: String = JSON.stringify(_controller.call("work_claims"))
	var ore_after: Dictionary = _controller.call("surface_ore_info", ORE_TILE)
	_check("context_query_is_read_only", claims_before == claims_after
		and ore_before == ore_after, "claims and ore unchanged")
	_check("context_query_lists_mine", _has_action(payload, "mine"),
		str((payload.get("actions", []) as Array).size()))

	_click_tile(ORE_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("ore_menu_opened", bool(_hud.call("context_menu_open")), "mine")
	_check("ore_menu_has_real_button", _has_hud_action("mine"), str(_hud.call("context_menu_actions")))
	await _shot("04_context_mine")
	_hud.call("choose_context_action", _hud_action_index("mine"))
	var mined: bool = await _wait_until(func() -> bool:
		return str(_controller.call("debug_claim_owner", "mine:%d,%d" % [ORE_TILE.x, ORE_TILE.y])) == "Colonist0", 240)
	_check("mine_executed_through_existing_command", mined,
		str(_controller.call("debug_claim_owner", "mine:%d,%d" % [ORE_TILE.x, ORE_TILE.y])))

	await _focus_tile(ITEM_TILE, 5.0)
	_click_tile(ITEM_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("item_menu_lists_pickup", _has_hud_action("pickup"), str(_hud.call("context_menu_actions")))
	_hud.call("choose_context_action", _hud_action_index("pickup"))
	var picked: bool = await _wait_until(func() -> bool:
		return str(_controller.call("debug_claim_owner", "pickup:%d,%d" % [ITEM_TILE.x, ITEM_TILE.y])) == "Colonist0", 240)
	_check("pickup_executed_through_existing_command", picked,
		str(_controller.call("debug_claim_owner", "pickup:%d,%d" % [ITEM_TILE.x, ITEM_TILE.y])))

	await _focus_tile(BENCH_TILE, 5.0)
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("bench_menu_lists_research", _has_hud_action("research"), str(_hud.call("context_menu_actions")))
	_check("building_menu_lists_demolish", _has_hud_action("demolish"), str(_hud.call("context_menu_actions")))
	await _shot("05_context_bench")
	_hud.call("choose_context_action", _hud_action_index("research"))
	var researched: bool = await _wait_until(func() -> bool:
		var colonist: Object = _controller.get_node_or_null("Colonists/Colonist0")
		return colonist != null and str(colonist.get("work_kind")) == "research", 240)
	_check("research_executed_through_existing_command", researched, "work_kind=research")

	await _focus_tile(_tree_tile, 5.0)
	_click_tile(_tree_tile, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("tree_menu_has_no_chop_action", not _has_hud_action("chop"),
		str(_hud.call("context_menu_actions")))
	_check("tree_menu_explains_automatic_chopping",
		str(_hud.call("context_menu_notes")).to_lower().contains("chopping"),
		str(_hud.call("context_menu_notes")))
	_hud.call("close_context_menu")

	# Demolish is the last destructive action so it cannot disturb the menu
	# checks above.
	await _focus_tile(WALL_TILE, 5.0)
	_click_tile(WALL_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("wall_menu_lists_demolish", _has_hud_action("demolish"), str(_hud.call("context_menu_actions")))
	_hud.call("choose_context_action", _hud_action_index("demolish"))
	await _wait_frames(4)
	_check("demolish_executed_through_existing_command",
		(_controller.call("building_at", WALL_TILE) as Dictionary).is_empty(), "wall removed")


func _run_cancel_and_move_checks() -> void:
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(8, 4)))
	await _wait_frames(4)
	var colonist: Object = _controller.get_node_or_null("Colonists/Colonist1")
	var colonist_pos: Vector2 = (colonist as Node2D).global_position
	# Keep the click inside the real viewport. The controller never auto-follows
	# a teleport, so a test that skips this would be clicking off-screen.
	await _focus_world(colonist_pos, 4.0)
	colonist_pos = (colonist as Node2D).global_position
	var colonist_screen: Vector2 = get_viewport().get_canvas_transform() * colonist_pos
	var predicted: Dictionary = _controller.call("world_hit_at_screen", colonist_screen) as Dictionary
	_click_world(colonist_pos, MOUSE_BUTTON_LEFT)
	await _wait_frames(3)
	var second_actor: String = str(_controller.call("selected_colonist_id"))
	_check("second_colonist_selected", second_actor == "Colonist1",
		"actor=%s predicted=%s#%s screen=%s pos=%s" % [
			second_actor, str(predicted.get("kind", "")), str(predicted.get("id", "")),
			str(colonist_screen), str(colonist_pos)])

	await _focus_tile(BENCH_TILE, 5.0)
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(3)
	var claims_before: String = JSON.stringify(_controller.call("work_claims"))
	var selected_before: String = str(_controller.call("selected_colonist_id"))
	_press_key(KEY_ESCAPE)
	await _wait_frames(3)
	_check("esc_closes_menu", not bool(_hud.call("context_menu_open")), "Esc")
	_check("esc_does_not_leak_commands", claims_before == JSON.stringify(_controller.call("work_claims"))
		and selected_before == str(_controller.call("selected_colonist_id")), "no world change")

	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(3)
	_check("menu_reopened_for_outside_click", bool(_hud.call("context_menu_open")), "bench")
	var move_before: bool = bool(colonist.get("has_move_target"))
	_click_tile(_empty_tile, MOUSE_BUTTON_LEFT)
	await _wait_frames(3)
	_check("outside_click_closes_menu", not bool(_hud.call("context_menu_open")), "outside")
	_check("outside_click_does_not_select_or_move",
		str(_controller.call("selected_colonist_id")) == selected_before
		and bool(colonist.get("has_move_target")) == move_before, "no order leaked")

	await _focus_tile(_empty_tile, 5.0)
	var empty_screen: Vector2 = _tile_screen(_empty_tile)
	var move_payload: Dictionary = _controller.call("context_actions_at_screen", empty_screen) as Dictionary
	var move_target: Dictionary = move_payload.get("target", {}) as Dictionary
	_click_tile(_empty_tile, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	var moved: bool = await _wait_until(func() -> bool:
		return bool(colonist.get("has_move_target")), 240)
	_check("empty_ground_right_click_still_moves", moved and not bool(_hud.call("context_menu_open")),
		"moved=%s target=%s kind=%s visible=%s walkable=%s actor=%s nav=%s" % [
			str(moved), str(move_target.get("tile", "")), str(move_target.get("kind", "")),
			str(move_target.get("visible", "")), str(move_target.get("walkable", "")),
			second_actor, str(_controller.get("last_navigation_result"))])
	_check("manual_move_is_player_facing",
		PlayerTextScript.is_player_facing(str(_hud.call("visible_text"))),
		str(_hud.call("visible_text")).replace("\n", " | "))


func _run_fog_checks() -> void:
	var state: int = int(_controller.call("tile_state", FOGGED_TILE))
	_check("fogged_tile_is_unexplored", state == ExplorationScript.UNEXPLORED, str(state))
	await _focus_tile(FOGGED_TILE, 5.0)
	_click_tile(FOGGED_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	var target: Dictionary = _controller.call("inspect_target") as Dictionary
	_check("fogged_inspection_reveals_no_live_details",
		str(target.get("kind", "")) == "tile" and not bool(target.get("visible", true))
		and str(_hud.call("inspect_text")).contains("Not currently visible"),
		str(_hud.call("inspect_text")).replace("\n", " | "))
	# The selected colonist may still be walking from the previous move check.
	# Compare before/after so this asserts "the fog click added no order", not
	# "nobody was moving beforehand".
	var selected_index: int = int(_controller.call("selected_colonist_index"))
	var move_before_fog: bool = colonist_has_move(selected_index)
	_click_tile(FOGGED_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("fogged_tile_has_no_mine_action", not _has_hud_action("mine"),
		str(_hud.call("context_menu_actions")))
	_check("fogged_tile_has_no_move_leak",
		colonist_has_move(selected_index) == move_before_fog,
		"selected=%d before=%s after=%s" % [
			selected_index, str(move_before_fog), str(colonist_has_move(selected_index))])
	_hud.call("close_context_menu")
	await _shot("06_fog_no_leak")


func colonist_has_move(index: int) -> bool:
	var colonist: Object = _controller.get_node_or_null("Colonists/Colonist%d" % index)
	return colonist != null and bool(colonist.get("has_move_target"))


func _run_locale_checks() -> void:
	await _focus_tile(BENCH_TILE, 5.0)
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	var labels: Array = _hud.call("context_menu_actions") as Array
	var zh_ok: bool = false
	for action_v in labels:
		var action: Dictionary = action_v as Dictionary
		if str(action.get("id", "")) == "demolish" and str(action.get("label", "")) == "Demolish" \
				and _button_text_contains("拆除"):
			zh_ok = true
	_check("zh_cn_menu_renders", zh_ok,
		"actions=%s buttons=%s" % [str(labels), str(_button_texts())])
	await _shot("07_zh_cn_menu")
	_hud.call("close_context_menu")

	_click_tile(BENCH_TILE, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	_check("zh_cn_inspection_renders",
		str(_hud.call("inspect_text")).contains("命令执行者"),
		str(_hud.call("inspect_text")).replace("\n", " | "))
	LocaleScript.set_locale(LocaleScript.EN, false)
	_hud.call("refresh_now")
	await _wait_frames(2)
	_check("en_inspection_renders",
		str(_hud.call("inspect_text")).contains("Command actor"),
		str(_hud.call("inspect_text")).replace("\n", " | "))


func _button_text_contains(needle: String) -> bool:
	for text in _button_texts():
		if str(text).contains(needle):
			return true
	return false


func _button_texts() -> Array:
	var rows: Node = (_hud as Node).get_node_or_null("ContextMenu/Rows")
	if rows == null:
		return []
	var texts: Array = []
	for child in rows.get_children():
		if child is Button:
			texts.append((child as Button).text)
	return texts


# -------------------------------------------- real GUI button / chunk reload

func _run_real_button_checks() -> void:
	if not _graphical:
		return
	# Start from a clean claim so a second mine order can be attributed to the
	# button click rather than to the earlier automated action.
	_controller.call("debug_reset_work_state")
	_controller.call("debug_set_surface_ore", ORE_TILE, 1, 12)
	await _focus_tile(ORE_TILE, 5.0)
	var colonist: Object = _controller.get_node_or_null("Colonists/Colonist0")
	await _focus_world((colonist as Node2D).global_position, 4.0)
	_click_world((colonist as Node2D).global_position, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	var before: Dictionary = _world_snapshot()

	_click_tile(ORE_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	_check("gui_mine_menu_opened", bool(_hud.call("context_menu_open")), "mine")
	var pressed: bool = await _click_hud_button("mine")
	_check("gui_mine_button_pressed_signal", pressed, "Button.pressed fired")
	var mine_key: String = "mine:%d,%d" % [ORE_TILE.x, ORE_TILE.y]
	var mined: bool = await _wait_until(func() -> bool:
		return str(_controller.call("debug_claim_owner", mine_key)) == "Colonist0", 240)
	_check("gui_real_click_starts_mining", mined,
		str(_controller.call("debug_claim_owner", mine_key)))

	await _focus_tile(BENCH_TILE, 5.0)
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	pressed = await _click_hud_button("research")
	_check("gui_research_button_pressed_signal", pressed, "Button.pressed fired")
	var researching: bool = await _wait_until(func() -> bool:
		return colonist != null and str(colonist.get("work_kind")) == "research", 240)
	_check("gui_real_click_starts_research", researching,
		str(colonist.get("work_kind")) if colonist != null else "missing")

	# Menu open + X/R/F5 must not change the world in the graphical run either.
	_click_tile(BENCH_TILE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(4)
	var isolation_before: Dictionary = _world_snapshot()
	for keycode in [KEY_X, KEY_R, KEY_F5]:
		_press_key(keycode, false)
		await _wait_frames(2)
	_check("gui_menu_blocks_x_r_f5", isolation_before == _world_snapshot()
		and bool(_hud.call("context_menu_open")), "world unchanged")
	_press_key(KEY_ESCAPE, false)
	await _wait_frames(3)
	_check("gui_esc_closes_menu_without_action",
		not bool(_hud.call("context_menu_open")) and isolation_before == _world_snapshot(),
		"closed and unchanged")
	# Research legitimately walks the colonist to the bench, so "no move target"
	# would be a false assertion. What must not leak from a menu Button is a
	# selection or build command.
	var after_real: Dictionary = _world_snapshot()
	_check("gui_real_clicks_only_issued_menu_actions",
		str(after_real.get("selected", "")) == str(before.get("selected", ""))
		and str(after_real.get("buildings", "")) == str(before.get("buildings", "")),
		"selected=%s buildings=%s" % [str(after_real.get("selected", "")),
			str(after_real.get("buildings", ""))])
	_check("gui_snapshot_captured", not before.is_empty(), "%d fields" % before.size())


func _run_chunk_reload_checks() -> void:
	await _focus_tile(_empty_tile, 4.0)
	_click_tile(_empty_tile, MOUSE_BUTTON_LEFT)
	await _wait_frames(4)
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(Vector2i(220, 220)))
	var unloaded: bool = await _wait_until(func() -> bool:
		return not bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	_check("target_chunk_unloaded", unloaded, "camera moved far away")
	var during: Dictionary = _controller.call("inspect_target") as Dictionary
	_check("unloaded_inspection_is_safe", str(during.get("kind", "")) == "tile",
		str(during.get("kind", "")))
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(_empty_tile))
	var reloaded: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	_hud.call("refresh_now")
	await _wait_frames(4)
	var after: String = str(_hud.call("inspect_text"))
	_check("reloaded_tile_inspection_is_player_facing",
		reloaded and PlayerTextScript.is_player_facing(after) and after.contains("Tile:"),
		after.replace("\n", " | "))


## Drive a real Button: establish hover, press, then release with a frame between
## them. No HUD helper is called, so `pressed` is the only path to the action.
func _click_hud_button(action_id: String) -> bool:
	var rows: Node = (_hud as Node).get_node_or_null("ContextMenu/Rows")
	if rows == null:
		return false
	var button: Button = rows.get_node_or_null("Action_%s" % action_id) as Button
	if button == null or not button.visible:
		return false
	var fired: Array = [false]
	button.pressed.connect(func() -> void: fired[0] = true, CONNECT_ONE_SHOT)
	var point: Vector2 = button.global_position + button.size * 0.5
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	get_viewport().push_input(motion, true)
	await _wait_frames(2)
	for pressed in [true, false]:
		var ev: InputEventMouseButton = InputEventMouseButton.new()
		ev.position = point
		ev.global_position = point
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		get_viewport().push_input(ev, true)
		await _wait_frames(3)
	await _wait_frames(3)
	return bool(fired[0])


# ----------------------------------------------------------------- helpers

func _has_action(payload: Dictionary, id: String) -> bool:
	for action_v in (payload.get("actions", []) as Array):
		if str((action_v as Dictionary).get("id", "")) == id:
			return true
	return false


func _has_hud_action(id: String) -> bool:
	return _hud_action_index(id) >= 0


func _hud_action_index(id: String) -> int:
	var actions: Array = _hud.call("context_menu_actions") as Array
	for i in actions.size():
		if str((actions[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


func _tile_world(tile: Vector2i) -> Vector2:
	return ExplorationScript.tile_center_world(tile)


func _tile_screen(tile: Vector2i) -> Vector2:
	return get_viewport().get_canvas_transform() * _tile_world(tile)


func _click_tile(tile: Vector2i, index: MouseButton) -> void:
	_click_point(_tile_screen(tile), index)


func _click_world(world_pos: Vector2, index: MouseButton) -> void:
	_click_point(get_viewport().get_canvas_transform() * world_pos, index)


func _click_point(point: Vector2, index: MouseButton) -> void:
	for pressed in [true, false]:
		var ev: InputEventMouseButton = InputEventMouseButton.new()
		ev.position = point
		ev.global_position = point
		ev.button_index = index
		ev.pressed = pressed
		if pressed:
			ev.button_mask = MOUSE_BUTTON_MASK_LEFT if index == MOUSE_BUTTON_LEFT \
				else MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(ev, true)


func _press_key(keycode: int, shift: bool = false) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	ev.shift_pressed = shift
	Input.parse_input_event(ev)


func _wheel_at(point: Vector2, index: MouseButton) -> void:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.position = point
	ev.global_position = point
	ev.button_index = index
	ev.pressed = true
	get_viewport().push_input(ev, true)


func _hover_at(point: Vector2) -> void:
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.position = point
	ev.global_position = point
	get_viewport().push_input(ev, true)


## Middle press -> one motion carrying a non-zero `relative` -> release, all at
## the same Button. This is exactly what `ColonyExploration._unhandled_input()`
## converts into `_camera_dragging = true` plus `pan_camera()`; the button mask is
## set on both the press and the motion so the drag is a real one.
func _middle_drag_at(point: Vector2, relative: Vector2) -> void:
	var press: InputEventMouseButton = InputEventMouseButton.new()
	press.position = point
	press.global_position = point
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	press.pressed = true
	get_viewport().push_input(press, true)

	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = point + relative
	motion.global_position = point + relative
	motion.relative = relative
	motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	get_viewport().push_input(motion, true)

	var release: InputEventMouseButton = InputEventMouseButton.new()
	release.position = point + relative
	release.global_position = point + relative
	release.button_index = MOUSE_BUTTON_MIDDLE
	release.button_mask = 0
	release.pressed = false
	get_viewport().push_input(release, true)


func _focus_tile(tile: Vector2i, zoom: float) -> void:
	_focus_world(_tile_world(tile), zoom)


func _focus_world(world_pos: Vector2, zoom: float) -> void:
	_controller.call("debug_move_camera", world_pos)
	_controller.call("debug_set_camera_zoom", zoom)
	await _wait_frames(6)


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	if _hud != null and _hud.has_method("refresh_now"):
		_hud.call("refresh_now")
	await _wait_frames(2)
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var err: int = img.save_png("%s%s.png" % [_shot_prefix, tag])
	_check("shot_%s" % tag, err == OK, "%s%s.png" % [_shot_prefix, tag])


func _check(name: String, ok: bool, detail: String = "") -> bool:
	(_report["checks"] as Dictionary)[name] = {"ok": ok, "detail": detail}
	if ok:
		print("[PASS] %s %s" % [name, detail])
	else:
		print("[FAIL] %s %s" % [name, detail])
	return ok


func _all_checks_ok() -> bool:
	if not bool(_report.get("completed", false)):
		return false
	for key in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			return false
	return true


func _print_summary() -> void:
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			passed += 1
	print("[UX01_RESULT] ok=%s passed=%d/%d mode=%s" % [
		str(bool(_report["ok"])), passed, total, _mode])


func _at_scene(path: String) -> bool:
	var current: Node = get_tree().current_scene
	return current != null and str(current.scene_file_path) == path


func _scene_path() -> String:
	var current: Node = get_tree().current_scene
	return current.scene_file_path if current != null else ""


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _clear_slot() -> void:
	var dir: String = "user://saves/%s" % SLOT
	if DirAccess.dir_exists_absolute(dir):
		var handle: DirAccess = DirAccess.open(dir)
		if handle != null:
			for file_name in handle.get_files():
				handle.remove(file_name)
	var path: String = "%s/world.json" % dir
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func _clear_guide_memory() -> void:
	for path in ["user://player_guide_seen.json", "user://player_guide_progress.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
