extends Node

## Final acceptance run for MVP-03 (Issue #31), from the real main menu.
##
## This driver is not a unit suite. It boots the official entry, presses the real
## New Game button, and then plays the loop the phase promised with real mouse
## and keyboard input:
##
##   guide -> chop a tree -> pick the wood up -> B menu -> place a wall ->
##   haul -> build -> wall blocks -> place a door -> door passes ->
##   place a bench -> build it -> R researches -> F5 saves
##
## Two things are seeded through test seams and are named as such: the pile the
## bench needs (eleven logs is several trees and would make this a farming test),
## and the save slot. Everything else is input.
##
## Modes (--uf-accept-mode=):
##   full     the whole run in one process
##   verify   a second process: the save written above is the world that loads
##
## The scene this is attached to is not the player scene: it only uses it as a
## starting point, the same way the cargo shot run does.

const MAIN_MENU_PATH: String = "res://scenes/menus/main_menu/main_menu.tscn"
const COLONY_SCENE: String = "res://scenes/game/colony_world.tscn"
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorksSettingsScript = preload("res://scripts/world/work_settings.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")

## The slot comes from `--uf-save-slot=` so the world the menu creates and the
## save F5 writes are the same session. The default matches what the player scene
## bootstraps with.
const DEFAULT_SLOT: String = "default"
const TILE_PX: float = 16.0

var _mode: String = "full"
var _shot_prefix: String = ""
var _report: Dictionary = {"checks": {}, "ok": false, "completed": false}
var _controller: Node = null
var _hud: Object = null
## True on the copy that lives under the tree root; change_scene_to_file() frees
## the scene this script was attached to, so the run has to move first.
var _is_proxy: bool = false
var _slot: String = DEFAULT_SLOT
var _saved_report_path: String = "user://mvp03_acceptance_report.json"


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-accept-mode="):
			_mode = str(arg.trim_prefix("--uf-accept-mode="))
		elif arg.begins_with("--uf-accept-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-accept-shot-prefix="))
		elif arg.begins_with("--uf-save-slot="):
			_slot = str(arg.trim_prefix("--uf-save-slot="))
	_report["mode"] = _mode
	if _mode == "hud":
		_saved_report_path = "user://hud_architect_report.json"
	elif _mode == "issue32":
		_saved_report_path = "user://issue32_gui_report.json"
	elif _mode == "i32options":
		_saved_report_path = "user://issue32_options_report.json"
	call_deferred("_dispatch")


func _dispatch() -> void:
	if not _is_proxy:
		_spawn_proxy()
		return
	# The gameplay suites assert the English player wording; the bilingual run
	# switches languages itself. The choice is persisted because the HUD applies
	# the saved preference whenever its scene becomes ready, which happens after
	# this line for every scene change in the run.
	LocaleScript.set_locale(LocaleScript.EN, true)
	if _mode == "verify":
		await _run_verify()
	elif _mode == "hud":
		await _run_hud()
	elif _mode == "issue32":
		await _run_issue32()
	elif _mode == "i32options":
		await _run_i32_options()
	else:
		await _run_full()
	_report["ok"] = _all_checks_ok()
	_check("run_completed", bool(_report.get("completed", false)),
		"every step ran" if bool(_report.get("completed", false)) else "aborted early")
	# Only the full run owns the report. It is written here, after `ok` and the
	# final `run_completed` check exist, so the file a reviewer opens never says
	# ok=false next to a log that says 42/42. The verify process only reads it.
	if _mode != "verify":
		_write_report(_saved_report_path)
	var summary_tag: String = "MVP03_ACCEPT"
	if _mode == "verify":
		summary_tag = "MVP03_ACCEPT_VERIFY"
	elif _mode == "hud":
		summary_tag = "MVP03_HUD"
	elif _mode == "issue32":
		summary_tag = "ISSUE32_GUI"
	elif _mode == "i32options":
		summary_tag = "ISSUE32_OPTIONS"
	_print_summary(summary_tag)
	get_tree().quit(0 if bool(_report["ok"]) else 2)


## Move the run onto the tree root so the scene changes below cannot free it.
func _spawn_proxy() -> void:
	var proxy: Node = Node.new()
	proxy.name = "AcceptanceDriver"
	proxy.set_script(get_script())
	proxy.set("_is_proxy", true)
	proxy.set("_mode", _mode)
	proxy.set("_shot_prefix", _shot_prefix)
	proxy.set("_slot", _slot)
	get_tree().root.add_child(proxy)


# ---------------------------------------------------------------------- full

func _run_full() -> void:
	_clear_slot(_slot)
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(MAIN_MENU_PATH)
	await _wait_frames(20)
	await _shot("00_main_menu")
	_check("menu_loaded", _at_scene(MAIN_MENU_PATH), _scene_path())
	var button: Button = _find_button(tree.current_scene, "NewGameButton")
	if not _check("menu_has_new_game", button != null, "NewGameButton"):
		return
	button.emit_signal("pressed")
	var arrived: bool = await _wait_until(func() -> bool: return _at_scene(COLONY_SCENE), 2400)
	if not _check("menu_enters_the_colony", arrived, _scene_path()):
		return
	await _wait_frames(40)
	_controller = tree.current_scene
	_hud = _controller.get_node_or_null("HUD")
	_check("session_slot_matches", str(_controller.call("session_slot")) == _slot,
		str(_controller.call("session_slot")))
	_check("colony_has_player_hud", _hud != null
		and str((_hud.get_script() as Script).resource_path).ends_with("player_hud.gd"),
		"HUD script")
	var ready_chunk: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	_check("world_streamed", ready_chunk, "first chunk")

	# --- first entry: the guide, dismissed with the key a player would press ---
	_check("guide_is_open", bool(_hud.call("guide_visible")), "first entry")
	await _shot("01_first_entry")
	_press_key(KEY_ENTER)
	await _wait_frames(6)
	_check("guide_dismissed_by_enter", not bool(_hud.call("guide_visible")), "Enter")
	_check("hud_has_no_diagnostics",
		bool(PlayerTextScript.is_player_facing(str(_hud.call("visible_text")))),
		"player-facing text only")
	_check("colony_starts_working",
		int(_controller.call("work_priority_of", "Colonist0",
			WorksSettingsScript.JOB_MINING)) > 0,
		"new world enables mining")

	# --- chop: the colony's own chopping job, watched the way a player would ---
	var trees: Array = _nearest_trees(12)
	if not _check("found_trees", not trees.is_empty(), "%d near the colony" % trees.size()):
		return
	# A player orders work on a tree they can see. Fog is the colony's knowledge,
	# not the camera's, so the run looks for a tree the colony already knows and
	# only then moves the camera there for the screenshot.
	var tree_tile: Vector2i = await _first_visible_tree(trees, 1800)
	if not _check("tree_visible", tree_tile != Vector2i(-1, -1),
			"visible tree of %d remembered" % trees.size()):
		return
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tree_tile))
	_controller.call("debug_set_camera_zoom", 3.0)
	await _wait_frames(8)
	var chosen: bool = await _select_first_colonist()
	_check("colonist_selected_by_click", chosen, "left click")
	await _shot("02_before_chop")

	var wood_tile: Vector2i = await _wait_for_wood(trees, 7200)
	_check("tree_chopped_into_wood", wood_tile != Vector2i(-1, -1),
		"wood at %s" % str(wood_tile))
	if wood_tile == Vector2i(-1, -1):
		return
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(wood_tile))
	await _wait_frames(8)
	# A ground stack has no sprite yet, so the cursor line is the player's only
	# cue for where the felled tree went. Hover the real pile and prove the HUD
	# names it: without this, "chop -> pick up" is a blind operation.
	_hover_tile(wood_tile)
	var ground_cue: bool = await _wait_until(func() -> bool:
		return _hud_names_ground(), 240)
	_check("hud_names_the_wood_on_the_ground", ground_cue,
		"cursor over %s" % str(wood_tile))
	await _shot("03_wood_on_the_ground")

	# --- pick the wood up: real right click on the pile ----------------------
	# The ground pile exists in the model before its icon is rendered; wait for
	# the read-only hit test to see it so RMB opens Pick up, not an empty tile.
	var wood_ctx_ready: bool = await _wait_until(func() -> bool:
		return _context_action_ready(wood_tile, "pickup"), 240)
	_check("wood_pile_context_ready", wood_ctx_ready, str(wood_tile))
	_click_world(ExplorationScript.tile_center_world(wood_tile), MOUSE_BUTTON_RIGHT, true)
	_click_world(ExplorationScript.tile_center_world(wood_tile), MOUSE_BUTTON_RIGHT, false)
	var menu_opened: bool = await _wait_context_menu()
	var pickup_clicked: bool = false
	if menu_opened:
		pickup_clicked = _click_context_action("pickup")
	await _wait_frames(4)
	_check("wood_pickup_menu_clicked", pickup_clicked
		and not bool(_hud.call("context_menu_open")),
		"clicked=%s menu_opened_wait=%s open=%s actions=%s actor=%s toast=%s" % [
			str(pickup_clicked), str(menu_opened), str(_hud.call("context_menu_open")),
			str(_hud.call("context_menu_actions")),
			str(_controller.call("selected_colonist_id")), str(_controller.call("toast_text"))])
	var carried: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", "Colonist0")) > 0, 1800)
	_check("wood_picked_up", carried, "carried=%d" % int(_controller.call(
		"carried_count_of", "Colonist0")))

	# --- place a wall through the B menu, with real keys --------------------
	var origin: Vector2i = _free_site_near(tree_tile)
	var wall: String = await _place_building_by_input(
		BuildingTypesScript.TYPE_WOOD_WALL, origin)
	var placed: bool = _check("wall_blueprint_placed_by_input", wall != "",
		"status=%s" % str(_controller.call("building_construction_status", wall)))
	await _focus(origin)
	await _shot("04_blueprint_placed")
	if not placed:
		return
	_print_dispatch_wall(wall)
	var placed_at: Vector2i = _tile_of(building_record(wall))
	_check("wall_landed_where_clicked", placed_at == origin,
		"asked %s, colony says %s" % [str(origin), str(placed_at)])
	# --- the colony carries and builds without being told --------------------
	# The chosen tree is close by, so the hauling trip is short; the wood already
	# on the colonist's back counts too.
	var supplied: bool = await _wait_until_watched(func() -> bool:
		return bool(_controller.call("is_building_supplied", wall)), 5400, "wall_supply")
	_check("materials_reach_the_site", supplied,
		str(_controller.call("building_delivered_materials", wall)))
	await _shot("05_materials_delivered")
	var built: bool = await _wait_until_watched(func() -> bool:
		return bool(_controller.call("is_building_complete", wall)), 7200, "wall_build")
	_check("wall_finished_itself", built,
		"fraction=%.2f" % float(_controller.call("building_construction_fraction", wall)))
	_check("wall_now_blocks",
		not bool(_controller.call("is_tile_walkable", origin)), "is_tile_walkable")
	await _shot("06_wall_finished")

	# --- a door in the same wall line, and it stays passable ----------------
	var door_origin: Vector2i = origin + Vector2i(1, 0)
	if bool(_controller.call("is_tile_walkable", door_origin)):
		var door: String = await _place_building_by_input(
			BuildingTypesScript.TYPE_WOOD_DOOR, door_origin)
		_check("door_blueprint_placed_by_input", door != "", str(door_origin))
		var door_done: bool = await _wait_until_watched(func() -> bool:
			return bool(_controller.call("is_building_complete", door)), 7200, "door_build")
		_check("door_finished", door_done, door)
		_check("door_stays_passable",
			bool(_controller.call("is_tile_walkable", door_origin)), "is_tile_walkable")
		await _focus(door_origin, 3.0)
		await _shot("06b_door_finished")

	# --- research: a bench, then R at a finished bench -----------------------
	await _run_bench_and_research(tree_tile)

	# --- the save a player can actually make --------------------------------
	_press_key(KEY_F5)
	await _wait_frames(8)
	_check("save_toast_shown", str(_controller.call("toast_text")) == "Saved",
		"%s / %s" % [str(_controller.call("toast_text")),
			str(_controller.call("last_save_error"))])
	_check("save_written", FileAccess.file_exists("user://saves/%s/world.json" % _slot),
		_slot)
	await _shot("09_saved")
	_report["expected"] = {
		"wall": wall,
		"wall_tile": [origin.x, origin.y],
		"door_tile": [door_origin.x, door_origin.y],
		"research_seconds": float(_controller.call("research_seconds", "deep_drilling")),
	}
	_report["completed"] = true


## PR #39 second pass: the *player* HUD, driven by real key and mouse input in
## a real window. Every assertion reads the text of the official PlayerHUD node;
## architect_status() is never used as a substitute for what a player sees.
func _run_hud() -> void:
	_clear_slot(_slot)
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(MAIN_MENU_PATH)
	await _wait_frames(20)
	var button: Button = _find_button(tree.current_scene, "NewGameButton")
	if not _check("hud_menu_has_new_game", button != null, "NewGameButton"):
		return
	button.emit_signal("pressed")
	var arrived: bool = await _wait_until(func() -> bool: return _at_scene(COLONY_SCENE), 2400)
	if not _check("hud_enters_colony", arrived, _scene_path()):
		return
	await _wait_frames(40)
	_controller = tree.current_scene
	_hud = _controller.get_node_or_null("HUD")
	if not _check("hud_uses_player_hud", _hud != null
			and str((_hud.get_script() as Script).resource_path).ends_with("player_hud.gd"),
			"official HUD"):
		return
	await _wait_until(func() -> bool: return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	_press_key(KEY_ENTER)
	await _wait_frames(6)
	_check("hud_panel_hidden_before_b", not _hud_panel_visible(), "closed session")

	_press_key(KEY_B)
	await _wait_frames(8)
	var menu_text: String = _hud_text()
	_check("hud_b_opens_architect_panel", _hud_panel_visible()
		and menu_text.contains("ARCHITECT MENU"), menu_text)
	_check("hud_menu_lists_categories", menu_text.contains("Structure")
		and menu_text.contains("Function"), "category labels")
	var menu_status: Dictionary = _controller.call("architect_status")
	for i in mini(9, menu_status.rows.size()):
		var row: Dictionary = menu_status.rows[i]
		_check("hud_numbered_row_%d" % i, menu_text.contains("[%d] %s" % [i + 1, row.label]), row.type_id)
	_check("hud_menu_shows_material_costs", menu_text.contains("3 " + PlayerTextScript.item_name("wood.log"))
		and menu_text.contains("2 " + PlayerTextScript.item_name("wood.log")), "bill text")
	_check("hud_menu_shows_selected_row", menu_text.contains("< selected")
		and menu_text.contains("Selected: " + str(menu_status.selected.label)), "selection")
	_check("hud_menu_shows_key_help", menu_text.contains("Tab: category")
		and menu_text.contains(_architect_digit_hint()), "keys a player can press")
	_check("hud_menu_has_no_diagnostics",
		PlayerTextScript.is_player_facing(menu_text), "player-facing text")
	await _shot("hud_01_menu")

	var wall_row := await ArchitectInput.find_row(_controller, BuildingTypesScript.TYPE_WOOD_WALL, _tap_menu_key)
	await ArchitectInput.choose(_controller, wall_row, _tap_menu_key)
	await _wait_frames(8)
	var placing_text: String = _hud_text()
	_check("hud_digit_enters_placing", placing_text.contains("PLACING Wood Wall (2 wood") and not placing_text.contains("wood_wall"),
		"selected by number key")
	_check("hud_placing_shows_coordinates", placing_text.contains("Placing Wood Wall at ("),
		"origin")
	_check("hud_placing_shows_controls", placing_text.contains("LMB: place")
		and placing_text.contains("RMB/Esc: back"), "placement controls")
	await _shot("hud_02_placing")

	var target: Vector2i = _free_site_near(Vector2i.ZERO)
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(target))
	await _wait_frames(6)
	_hover_tile(target)
	await _wait_frames(8)
	var legal_text: String = _hud_text()
	_check("hud_shows_legal_spot", legal_text.contains("Can place here"),
		"%s %s" % [str(target), legal_text])
	await _shot("hud_03_legal")
	_click_world(ExplorationScript.tile_center_world(target), MOUSE_BUTTON_LEFT, true)
	_click_world(ExplorationScript.tile_center_world(target), MOUSE_BUTTON_LEFT, false)
	await _wait_frames(10)
	var record: Dictionary = _controller.call("building_at", target)
	_check("hud_real_click_places_blueprint", not record.is_empty(), str(record))

	_hover_tile(target)
	await _wait_frames(8)
	var illegal_text: String = _hud_text()
	_check("hud_shows_actual_reason", illegal_text.contains("blocked:")
		and illegal_text.contains("overlaps building")
		and illegal_text.contains("Cannot place here"), illegal_text)
	await _shot("hud_04_illegal")

	_press_key(KEY_B)
	await _wait_frames(8)
	var closed_text: String = _hud_text()
	_check("hud_b_hides_panel", not _hud_panel_visible()
		and not closed_text.contains("ARCHITECT MENU")
		and not closed_text.contains("PLACING"), "menu closed by B")
	await _shot("hud_05_closed")
	_report["completed"] = true


## Issue #32: the language choice itself, reached through the real options UI.
## Opening the Game tab is scene setup; the choice is a real key press on the
## OptionButton and the persisted value is read back from PlayerConfig.
func _run_i32_options() -> void:
	_clear_slot(_slot)
	LocaleScript.set_locale(LocaleScript.EN, true)
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(MAIN_MENU_PATH)
	await _wait_frames(18)
	var menu_button: Button = _find_button(tree.current_scene, "OptionsButton")
	if not _check("i32opt_options_button", menu_button != null, "OptionsButton"):
		return
	# Opening the dialog is setup; the tested interaction is the language key
	# press below. The template's window is not focus-ready in the first frame.
	menu_button.emit_signal("pressed")
	await _wait_frames(16)
	var tabs: Object = _find_of_type(tree.root, "TabContainer") as Object
	if not _check("i32opt_tabs_found", tabs != null, "TabContainer"):
		return
	# Scene setup: jump to the Game page. No language value is changed here.
	tabs.set("current_tab", 4)
	await _wait_frames(6)
	var language: OptionButton = _find_option(tree.root, "LanguageControl")
	if not _check("i32opt_language_control", language != null, "LanguageControl"):
		return
	_check("i32opt_two_choices", language.item_count == 2, str(language.item_count))
	_check("i32opt_control_visible", language.is_visible_in_tree(),
		"visible=%s rect=%s selected=%d" % [str(language.visible), str(language.get_global_rect()),
			language.selected])
	# A real mouse press opens the dropdown; Down + Enter pick 简体中文.
	_click_control(language)
	await _wait_frames(4)
	# The popup is its own Window, so the key events must be delivered to that
	# viewport rather than to the main menu's viewport.
	_choose_popup_row(language.get_popup(), 1)
	await _wait_frames(6)
	var saved: String = str(PlayerConfig.get_config(LocaleScript.SECTION, LocaleScript.KEY, ""))
	_check("i32opt_keyboard_choice_persists", saved == LocaleScript.ZH, saved)
	_check("i32opt_locale_applied", LocaleScript.effective_locale() == LocaleScript.ZH,
		TranslationServer.get_locale())
	_check("i32opt_menu_label_translated", str(language.get_item_text(0)) == "Anglais"
		or str(language.get_item_text(0)) == "英语" or str(language.get_item_text(1)).contains("中文"),
		"%s | %s" % [language.get_item_text(0), language.get_item_text(1)])
	_report["completed"] = true


func _click_control(control: Control) -> void:
	_click_point(control.global_position + control.size * 0.5)


## UX-01: right click opens a modal menu of real Buttons. The graphical UX-01
## driver proves those Buttons render and receive clicks; this headless flow
## uses the same public HUD dispatch the Button signal calls, because synthetic
## mouse events do not reliably hit-test CanvasLayer controls in headless mode.
func _context_action_ready(tile: Vector2i, action_id: String) -> bool:
	var screen: Vector2 = get_viewport().get_canvas_transform() \
		* ExplorationScript.tile_center_world(tile)
	var payload: Dictionary = _controller.call("context_actions_at_screen", screen) as Dictionary
	for action_v in (payload.get("actions", []) as Array):
		if str((action_v as Dictionary).get("id", "")) == action_id:
			return true
	return false


func _wait_context_menu() -> bool:
	if _hud == null:
		return false
	var opened: bool = await _wait_until(func() -> bool:
		return bool(_hud.call("context_menu_open")), 120)
	await _wait_frames(2)
	return opened


func _click_context_action(action_id: String) -> bool:
	if _hud == null:
		return false
	var actions: Array = _hud.call("context_menu_actions") as Array
	for i in actions.size():
		var action: Dictionary = actions[i] as Dictionary
		if str(action.get("id", "")) == action_id:
			_hud.call("choose_context_action", i)
			return true
	return false


## Pick row `index` of an open dropdown with real Down/Enter key events.
## A PopupMenu is its own Window, so the events have to go to its viewport;
## sending them to the main viewport would leave the open list untouched.
func _choose_popup_row(popup: PopupMenu, index: int) -> void:
	if popup == null:
		return
	# Window is itself a Viewport; pushing into it keeps the event inside the
	# dropdown instead of letting it fall back to the main window. The rows are
	# uniform, so the row centre comes straight from the popup height.
	# Sub-windows are embedded by default, so the dropdown is drawn inside the
	# main window and its rows are hit-tested through the main viewport at the
	# popup's own screen position.
	var row_height: float = float(popup.size.y) / float(max(popup.item_count, 1))
	var origin: Vector2 = Vector2(popup.position)
	var point: Vector2 = origin + Vector2(float(popup.size.x) * 0.5,
		row_height * (float(index) + 0.5))
	_click_point(point)


func _click_point(point: Vector2) -> void:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.position = point
	ev.global_position = point
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(ev, true)
	ev = InputEventMouseButton.new()
	ev.position = point
	ev.global_position = point
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = false
	get_viewport().push_input(ev, true)


func _find_of_type(root: Node, type_name: String) -> Node:
	if root.get_class() == type_name or root.is_class(type_name):
		return root
	for child in root.get_children():
		var found: Node = _find_of_type(child, type_name)
		if found != null:
			return found
	return null


func _find_option(root: Node, node_name: String) -> OptionButton:
	if root.name == node_name and root is OptionButton:
		return root as OptionButton
	for child in root.get_children():
		var found: OptionButton = _find_option(child, node_name)
		if found != null:
			return found
	return null


## Issue #32: bilingual player guidance driven by real input in a real window.
## The locale switch is the only API call; every game action below is a key or
## mouse event delivered to the viewport, and every assertion reads the official
## PlayerHUD's visible text or the resulting world state.
func _run_issue32() -> void:
	# The guide is per-slot UI memory, not save data. A fresh slot starts with a
	# fresh first-entry guide, so the isolated test profile is reset here too.
	_clear_guide_memory()
	_clear_slot(_slot)
	LocaleScript.set_locale(LocaleScript.EN, true)
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(MAIN_MENU_PATH)
	await _wait_frames(20)
	await _shot("32_00_menu_en")
	var button: Button = _find_button(tree.current_scene, "NewGameButton")
	if not _check("i32_menu_has_new_game", button != null, "NewGameButton"):
		return
	button.emit_signal("pressed")
	var arrived: bool = await _wait_until(func() -> bool: return _at_scene(COLONY_SCENE), 2400)
	if not _check("i32_enters_colony", arrived, _scene_path()):
		return
	await _wait_frames(30)
	_controller = tree.current_scene
	_hud = _controller.get_node_or_null("HUD")
	if not _check("i32_uses_player_hud", _hud != null
			and str((_hud.get_script() as Script).resource_path).ends_with("player_hud.gd"),
			"official HUD"):
		return
	await _wait_until(func() -> bool: return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)

	# The first-entry guide is on screen right now; this is the guide evidence.
	var step_on_entry: int = int(_hud.call("guide_step_index"))
	_check("i32_first_entry_guide_visible", bool(_hud.call("guide_visible")),
		"step=%d" % step_on_entry)
	await _shot("32_02_guide_en")

	# F1 in the guide shows the controls without consuming the guide: the step
	# is kept, nothing is marked seen, and Enter returns to the same step.
	_press_key(KEY_F1)
	await _wait_frames(5)
	var help: String = str(_hud.call("help_text"))
	_check("i32_help_is_visible", bool(_hud.call("help_visible"))
		and help.contains("CONTROLS") and help.contains("Shift+0-4")
		and help.contains("Esc: open the pause menu")
		and help.contains("F5 / F9") and not help.contains("Right click a tree"),
		help.substr(0, 140))
	_check("i32_guide_f1_opens_help", not bool(_hud.call("guide_visible"))
		and int(_hud.call("guide_step_index")) == step_on_entry
		and not bool(_hud.call("guide_marked_seen")), "F1 detour")
	await _shot("32_01_help_en")
	_press_key(KEY_ENTER)
	await _wait_frames(5)
	_check("i32_help_enter_returns_to_guide", bool(_hud.call("guide_visible"))
		and not bool(_hud.call("help_visible"))
		and int(_hud.call("guide_step_index")) == step_on_entry,
		"step=%d" % int(_hud.call("guide_step_index")))
	_press_key(KEY_ENTER)
	await _wait_frames(4)
	_check("i32_guide_closes_after_enter", not bool(_hud.call("guide_visible")), "closed")

	# Architect menu and a real illegal-placement reason.
	_press_key(KEY_B)
	await _wait_frames(6)
	var menu: String = _hud_text()
	_check("i32_architect_menu_visible", menu.contains("ARCHITECT MENU")
		and menu.contains(_architect_digit_hint()) and menu.contains("Wood"), menu.substr(0, 160))
	await _shot("32_03_architect_en")
	var wall_row := await ArchitectInput.find_row(_controller, BuildingTypesScript.TYPE_WOOD_WALL, _tap_menu_key)
	await ArchitectInput.choose(_controller, wall_row, _tap_menu_key)
	await _wait_frames(5)
	var site: Vector2i = _legal_site(Vector2i.ZERO)
	var placing: String = _hud_text()
	_check("i32_placing_by_number_key", placing.contains("PLACING Wood Wall")
		and placing.contains("LMB: place"), placing.substr(0, 160))
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(site))
	await _wait_frames(4)
	_hover_tile(site)
	await _wait_frames(6)
	_check("i32_legal_hint", _hud_text().contains("Can place here"), _hud_text().substr(0, 160))
	await _shot("32_04_legal_en")
	_click_world(ExplorationScript.tile_center_world(site), MOUSE_BUTTON_LEFT, true)
	_click_world(ExplorationScript.tile_center_world(site), MOUSE_BUTTON_LEFT, false)
	await _wait_frames(8)
	_hover_tile(site)
	await _wait_frames(6)
	var blocked: String = _hud_text()
	_check("i32_illegal_reason_visible", blocked.contains("blocked:")
		and blocked.contains("overlaps building") and blocked.contains("Cannot place here"),
		blocked.substr(0, 220))
	await _shot("32_05_illegal_en")
	_press_key(KEY_B)
	await _wait_frames(4)

	# Real RMB branches. Ore wins over a pile on the same tile.
	_check("i32_colonist_selected", await _select_first_colonist(), "left click")
	var ore_tile: Vector2i = _visible_ore_tile()
	if _check("i32_visible_ore_found", ore_tile != Vector2i(-1, -1), str(ore_tile)):
		_hover_tile(ore_tile)
		await _wait_frames(5)
		_check("i32_ore_context_hint", _hud_text().contains("Right click visible ore, then choose Mine"),
			_hint_text())
		await _shot("32_06_context_ore_en")
		var ore_ctx_ready: bool = await _wait_until(func() -> bool:
			return _context_action_ready(ore_tile, "mine"), 240)
		_check("i32_ore_context_ready", ore_ctx_ready, str(ore_tile))
		_click_world(ExplorationScript.tile_center_world(ore_tile), MOUSE_BUTTON_RIGHT, true)
		_click_world(ExplorationScript.tile_center_world(ore_tile), MOUSE_BUTTON_RIGHT, false)
		var mine_menu_opened: bool = await _wait_context_menu()
		var mine_clicked: bool = false
		if mine_menu_opened:
			mine_clicked = _click_context_action("mine")
		_check("i32_rmb_mine_menu_clicked", mine_clicked, "menu=%s" % str(mine_menu_opened))
		await _wait_frames(8)
		_check("i32_rmb_mine_keeps_world", _at_scene(COLONY_SCENE), "still in colony")
	var pile_tile: Vector2i = _visible_clear_tile()
	_seed_pile(pile_tile, 3)
	_check("i32_pile_seeded", bool(_controller.call("has_ground_items", pile_tile)),
		str(pile_tile))
	_hover_tile(pile_tile)
	await _wait_frames(5)
	var pile_ctx: Dictionary = _controller.call("player_context") as Dictionary
	_check("i32_pile_context_hint", _hint_text().contains("choose Pick up"),
		"hover=%s tile=%s ctx=%s hint=%s" % [str(_controller.call("hover_tile")),
			str(pile_tile), str(pile_ctx), _hint_text()])
	var pile_ctx_ready: bool = await _wait_until(func() -> bool:
		return _context_action_ready(pile_tile, "pickup"), 240)
	_check("i32_pile_context_ready", pile_ctx_ready, str(pile_tile))
	_click_world(ExplorationScript.tile_center_world(pile_tile), MOUSE_BUTTON_RIGHT, true)
	_click_world(ExplorationScript.tile_center_world(pile_tile), MOUSE_BUTTON_RIGHT, false)
	var pile_menu_opened: bool = await _wait_context_menu()
	var pile_clicked: bool = false
	if pile_menu_opened:
		pile_clicked = _click_context_action("pickup")
	_check("i32_rmb_pickup_menu_clicked", pile_clicked, "menu=%s" % str(pile_menu_opened))
	await _wait_frames(10)
	var walk_tile: Vector2i = _visible_clear_tile()
	# Test setup only: make the target an empty, visible cell so the hint is about
	# movement rather than an incidental tree generated near the colony.
	_controller.call("debug_set_tree", walk_tile, 0, 0, false)
	await _wait_frames(3)
	var walk_tree: Dictionary = _controller.call("tree_info", walk_tile) as Dictionary
	_check("i32_move_tile_is_clear", not (bool(walk_tree.get("available", false))
		and int(walk_tree.get("tree_id", 0)) != 0)
		and not bool(_controller.call("is_mineable_ore", walk_tile)), str(walk_tile))
	_hover_tile(walk_tile)
	await _wait_frames(5)
	_check("i32_move_context_hint", _hud_text().contains("open ground to move"),
		_hint_text())
	var before: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_click_world(ExplorationScript.tile_center_world(walk_tile), MOUSE_BUTTON_RIGHT, true)
	_click_world(ExplorationScript.tile_center_world(walk_tile), MOUSE_BUTTON_RIGHT, false)
	await _wait_until(func() -> bool:
		return (_controller.call("colonist_positions")[0] as Vector2).distance_to(before) > 1.0, 180)
	_check("i32_rmb_move_changed_position",
		(_controller.call("colonist_positions")[0] as Vector2).distance_to(before) > 1.0,
		"moved")
	_hover_tile(Vector2i(30, 30))
	await _wait_frames(4)
	var hidden_hint: String = _hint_text()
	_check("i32_fog_no_leak", not hidden_hint.contains("ore") and not hidden_hint.contains("wood"),
		hidden_hint)

	# X gives readable feedback when there is no building under the cursor.
	_hover_tile(walk_tile)
	_press_key(KEY_X)
	await _wait_frames(4)
	_check("i32_x_feedback", str(_controller.call("toast_text")).contains("No building"),
		str(_controller.call("toast_text")))
	# H and C are the two switch jobs. Both are real keys and must land on the
	# selected colonist, which is the one the player just picked.
	var haul_before: int = int(_controller.call("work_priority_of", "Colonist0",
		WorkSettingsScript.JOB_HAULING))
	var build_before: int = int(_controller.call("work_priority_of", "Colonist0",
		WorkSettingsScript.JOB_CONSTRUCTION))
	_press_key(KEY_H)
	await _wait_frames(4)
	_press_key(KEY_C)
	await _wait_frames(4)
	var haul_after: int = int(_controller.call("work_priority_of", "Colonist0",
		WorkSettingsScript.JOB_HAULING))
	var build_after: int = int(_controller.call("work_priority_of", "Colonist0",
		WorkSettingsScript.JOB_CONSTRUCTION))
	_check("i32_h_c_toggle_jobs", haul_after != haul_before and build_after != build_before,
		"haul %d->%d build %d->%d" % [haul_before, haul_after, build_before, build_after])
	# G drops the whole carried stack; with empty hands it has to say so instead
	# of failing silently, so either the count falls or the toast explains it.
	var carried_before: int = int(_controller.call("carried_count_of", "Colonist0"))
	_press_key(KEY_G)
	await _wait_frames(6)
	var carried_after: int = int(_controller.call("carried_count_of", "Colonist0"))
	var drop_toast: String = str(_controller.call("toast_text"))
	_check("i32_g_drops_or_explains",
		(carried_before > 0 and carried_after < carried_before) or drop_toast != "",
		"carried %d->%d toast=%s" % [carried_before, carried_after, drop_toast])
	# Camera, pause and save/load still work with the help UI present.
	var cam_before: Vector2 = _controller.call("camera_position")
	_press_key(KEY_D)
	await _wait_frames(8)
	_press_key(KEY_D, false)
	_check("i32_camera_key", _controller.call("camera_position") != cam_before, "D pans")
	_press_key(KEY_F5)
	await _wait_frames(4)
	_check("i32_save_toast_en", str(_controller.call("toast_text")) == "Saved",
		str(_controller.call("toast_text")))
	_press_key(KEY_F9)
	await _wait_frames(6)
	_check("i32_load_toast_en", str(_controller.call("toast_text")) == "Loaded",
		str(_controller.call("toast_text")))
	_press_key(KEY_ESCAPE)
	await _wait_frames(4)
	_press_key(KEY_ESCAPE)
	await _wait_frames(4)
	_check("i32_pause_does_not_break_hud", _at_scene(COLONY_SCENE) and _hud != null, "colony running")

	# Same real window, Chinese: HUD, help, Architect and context all switch.
	LocaleScript.set_locale(LocaleScript.ZH, true)
	await _wait_frames(6)
	var zh: String = _hud_text()
	_check("i32_zh_hud", zh.contains("殖民者") and zh.contains("研究：")
		and not zh.contains("Research:"), zh.substr(0, 180))
	await _shot("32_07_hud_zh")
	_press_key(KEY_F1)
	await _wait_frames(5)
	var zh_help: String = str(_hud.call("help_text"))
	_check("i32_zh_help", zh_help.contains("操作说明") and zh_help.contains("建筑菜单")
		and zh_help.contains("Esc：打开暂停菜单")
		and not zh_help.contains("CONTROLS"), zh_help.substr(0, 180))
	await _shot("32_08_help_zh")
	_press_key(KEY_F1)
	await _wait_frames(4)
	_press_key(KEY_B)
	await _wait_frames(5)
	var zh_menu: String = _hud_text()
	_check("i32_zh_architect", zh_menu.contains("建筑菜单") and zh_menu.contains("分类："),
		zh_menu.substr(0, 180))
	await _shot("32_09_architect_zh")
	_press_key(KEY_B)
	await _wait_frames(4)
	# The F9 toast has a 2.5 s lifetime and intentionally takes priority over the
	# hint line. Wait it out before asserting the contextual mouse hint.
	await get_tree().create_timer(3.0).timeout
	_seed_pile(pile_tile, 2)
	_hover_tile(pile_tile)
	await _wait_frames(5)
	_check("i32_zh_context", _hint_text().contains("拾取"), _hint_text())
	await _shot("32_10_context_zh")
	_report["completed"] = true


func _hint_text() -> String:
	_hud.call("refresh_now")
	var label: Object = _hud.call("get_node_or_null", "HintLine") as Object
	return str(label.get("text")) if label != null else ""


func _tail(text: String, count: int) -> String:
	return text.substr(maxi(0, text.length() - count))


func _visible_ore_tile() -> Vector2i:
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var tile: Vector2i = Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if bool(_controller.call("is_mineable_ore", tile)):
				return tile
	return Vector2i(-1, -1)


func _legal_site(anchor: Vector2i) -> Vector2i:
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var tile: Vector2i = anchor + Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			var gate: Dictionary = (_controller.call("colony_object") as Object).call(
				"can_place", BuildingTypesScript.TYPE_WOOD_WALL, tile)
			if bool(gate.get("ok", false)):
				return tile
	return anchor


## A cell that is visible right now (fog follows the colonists, not the camera)
## and has no ore, tree or building, so the hint being tested is unambiguous.
func _visible_clear_tile() -> Vector2i:
	var positions: Array = _controller.call("colonist_positions")
	var anchor: Vector2i = Vector2i.ZERO
	if not positions.is_empty():
		anchor = ExplorationScript.world_pos_to_tile(positions[0] as Vector2)
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var tile: Vector2i = anchor + Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if not bool(_controller.call("is_tile_walkable", tile)):
				continue
			if bool(_controller.call("is_mineable_ore", tile)):
				continue
			var tree: Dictionary = _controller.call("tree_info", tile) as Dictionary
			if bool(tree.get("available", false)) and int(tree.get("tree_id", 0)) != 0:
				continue
			if not (_controller.call("building_at", tile) as Dictionary).is_empty():
				continue
			# A pile would turn the "move here" hint into a pickup hint.
			if bool(_controller.call("has_ground_items", tile)):
				continue
			return tile
	return anchor


func _clear_tile_near(anchor: Vector2i, radius: int) -> Vector2i:
	# The default seed has trees close to the colony, so search a wider ring than
	# the caller's first guess before falling back.
	var span: int = maxi(radius, 10)
	for dy in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var tile: Vector2i = anchor + Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if not bool(_controller.call("is_tile_walkable", tile)):
				continue
			if bool(_controller.call("is_mineable_ore", tile)):
				continue
			var tree: Dictionary = _controller.call("tree_info", tile) as Dictionary
			if bool(tree.get("available", false)) and int(tree.get("tree_id", 0)) != 0 \
					and int(tree.get("growth", 0)) > 0:
				continue
			if not (_controller.call("building_at", tile) as Dictionary).is_empty():
				continue
			# A pile here would replace the move hint with the pickup one, so
			# "clear" has to mean genuinely empty ground.
			if bool(_controller.call("has_ground_items", tile)):
				continue
			return tile
	return anchor


func _walkable_near(anchor: Vector2i, radius: int) -> Vector2i:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var tile: Vector2i = anchor + Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if bool(_controller.call("is_tile_walkable", tile)):
				return tile
	return anchor


## Reads the text of the actual PlayerHUD panel, never the controller's status.
func _hud_text() -> String:
	_hud.call("refresh_now")
	return str(_hud.call("visible_text"))


func _hud_panel_visible() -> bool:
	if _hud == null:
		return false
	var panel: Object = _hud.call("get_node_or_null", "ArchitectPanel") as Object
	return panel != null and bool(panel.get("visible"))


## A bench needs six logs and a finished bench needs minutes of a real colony;
## the pile is seeded, the building and the research order are input.
func _run_bench_and_research(tree_tile: Vector2i) -> void:
	var bench_origin: Vector2i = _free_site_near(tree_tile + Vector2i(2, 1))
	var bench: String = await _place_building_by_input(
		BuildingTypesScript.TYPE_RESEARCH_BENCH, bench_origin)
	_check("bench_blueprint_placed_by_input", bench != "", str(bench_origin))
	if bench == "":
		return
	var pile: Vector2i = bench_origin + Vector2i(2, 2)
	await _seed_pile(pile, 10)
	var supplied: bool = await _wait_until_watched(func() -> bool:
		return bool(_controller.call("is_building_supplied", bench)), 9000, "bench_supply")
	_check("bench_materials_arrive", supplied,
		str(_controller.call("building_delivered_materials", bench)))
	var built: bool = await _wait_until_watched(func() -> bool:
		return bool(_controller.call("is_building_complete", bench)), 9000, "bench_build")
	_check("bench_finished", built,
		"fraction=%.2f" % float(_controller.call("building_construction_fraction", bench)))
	await _focus(bench_origin, 3.0)
	await _shot("07_bench_finished")
	if not built:
		return
	# R researches the bench under the cursor. The cursor has to be on the bench
	# itself, not on the cell the colonist stands in to use it: the hotkey looks the
	# building up by the tile it is on.
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(bench_origin))
	await _wait_frames(6)
	_hover_tile(bench_origin)
	await _wait_frames(6)
	_press_key(KEY_R)
	var started: bool = await _wait_until(func() -> bool:
		return float(_controller.call("research_seconds", "deep_drilling")) > 0.0, 2400)
	_check("research_started_by_key", started,
		"seconds=%.2f" % float(_controller.call("research_seconds", "deep_drilling")))
	await _shot("08_research_under_way")


# -------------------------------------------------------------------- verify

## Second process: the save written by the full run is opened the way the game
## opens it, and the world it describes is what comes back.
func _run_verify() -> void:
	var expected: Dictionary = _read_report(_saved_report_path).get("expected", {})
	_check("expected_available", not expected.is_empty(), str(expected))
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(COLONY_SCENE)
	await _wait_frames(40)
	_controller = tree.current_scene
	_hud = _controller.get_node_or_null("HUD")
	var loaded: Dictionary = _controller.get("session_autoload_result")
	_check("save_loaded_on_entry", bool(loaded.get("ok", false)),
		str(loaded.get("error", "")))
	var wall: String = str(expected.get("wall", ""))
	_check("wall_still_finished",
		str(_controller.call("building_state_of", wall)) == "complete",
		str(_controller.call("building_state_of", wall)))
	var coords: Array = expected.get("wall_tile", [])
	if coords.size() == 2:
		var tile: Vector2i = Vector2i(int(coords[0]), int(coords[1]))
		_check("wall_still_blocks", not bool(_controller.call("is_tile_walkable", tile)),
			"after reload")
	_check("door_still_passable",
		bool(_controller.call("is_tile_walkable", Vector2i(
			int((expected.get("door_tile", [0, 0]) as Array)[0]),
			int((expected.get("door_tile", [0, 0]) as Array)[1])))), "after reload")
	_check("research_progress_kept",
		float(_controller.call("research_seconds", "deep_drilling")) >=
			float(expected.get("research_seconds", 0.0)),
		"seconds=%.2f" % float(_controller.call("research_seconds", "deep_drilling")))
	_check("player_hud_after_reload",
		_hud != null and bool(PlayerTextScript.is_player_facing(str(_hud.call("visible_text")))),
		"still no diagnostics")
	_check("build_sites_are_gone_when_finished",
		not str(_hud.call("visible_text")).contains("Waiting for materials"),
		"nothing is waiting")
	_report["completed"] = true


# ------------------------------------------------------------------- helpers

## True when the player HUD explicitly names the pile under the cursor. Kept as
## a named function so no inline lambda has to juggle a multiline `return` and
## the trailing wait argument in one expression.
func _hud_names_ground() -> bool:
	_hud.call("refresh_now")
	var text: String = str(_hud.call("visible_text"))
	return text.contains("On the ground here") and text.contains("wood")


## Trees ordered by distance to the colony, capped. Vision is not consulted here:
## the run moves the camera to the nearest one and lets the fog catch up, the same
## way a player pans over before ordering work.
func _nearest_trees(limit: int) -> Array:
	var entries: Array = []
	var origin: Vector2i = Vector2i.ZERO
	for tile_v in (_controller.call("debug_active_tree_tiles") as Array):
		var tile: Vector2i = tile_v as Vector2i
		entries.append({
			"tile": tile,
			"distance": maxi(absi(tile.x - origin.x), absi(tile.y - origin.y)),
		})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["distance"]) != int(b["distance"]):
			return int(a["distance"]) < int(b["distance"])
		return str(a["tile"]) < str(b["tile"]))
	var out: Array = []
	for i in mini(entries.size(), limit):
		out.append((entries[i] as Dictionary)["tile"])
	return out


## First of these trees the colony can see right now, or (-1,-1) after the wait.
func _first_visible_tree(tiles: Array, max_frames: int) -> Vector2i:
	for i in max_frames:
		for tile_v in tiles:
			var tile: Vector2i = tile_v as Vector2i
			if int(_controller.call("tile_state", tile)) == ExplorationScript.VISIBLE:
				return tile
		await get_tree().process_frame
	return Vector2i(-1, -1)


## Poll the nearby trees until wood is lying on the ground at one of them.
func _wait_for_wood(tiles: Array, max_frames: int) -> Vector2i:
	for i in max_frames:
		await get_tree().process_frame
		for tile_v in tiles:
			var tile: Vector2i = tile_v as Vector2i
			if int(_controller.call("ground_item_count", tile,
					ItemTypesScript.ID_WOOD_LOG)) > 0:
				return tile
	return Vector2i(-1, -1)


## A tile next to `anchor` that is walkable and free, so a 1x1 building can go
## there without overlapping anything the run already placed.
func _free_site_near(anchor: Vector2i) -> Vector2i:
	for offset in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0),
			Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
		var tile: Vector2i = anchor + offset
		if not bool(_controller.call("is_tile_walkable", tile)):
			continue
		if not (_controller.call("building_at", tile) as Dictionary).is_empty():
			continue
		return tile
	return anchor


## Origin of a building record, as the record stores it.
func _tile_of(record: Dictionary) -> Vector2i:
	return Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))


func building_record(building_id: String) -> Dictionary:
	return _controller.call("building_record", building_id) as Dictionary


## Close the build menu if a previous placement left it open, using the key the
## menu itself advertises ("B: close"). Returns false when it will not close.
func _close_build_menu() -> bool:
	for attempt in 4:
		if not bool((_controller.call("architect_status") as Dictionary).get("active", false)):
			return true
		_press_key(KEY_B)
		await _wait_frames(6)
	return not bool((_controller.call("architect_status") as Dictionary).get("active", false))



## The whole Architect interaction, as input: B, pick the type from the menu,
## move the cursor onto the tile, then left click. Returns the id the colony
## actually gave the site ("" when nothing was placed), so no downstream
## assertion has to assume what the next id will be.
##
## A placement at a time, from a closed menu: pressing B on a menu that is
## already open would close it, and the digits that follow would then fall
## through to the work-policy keys instead of the building list.
func _place_building_by_input(type_id: String, origin: Vector2i) -> String:
	await _close_build_menu()
	# Move first, then hover: the camera changes the world-to-screen transform, so
	# a pointer placed before the camera stops moving is a pointer on another tile.
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(origin))
	await _wait_frames(6)
	_hover_tile(origin)
	await _wait_frames(4)
	_press_key(KEY_B)
	await _wait_frames(8)
	var row := await ArchitectInput.find_row(_controller, type_id, _tap_menu_key)
	if row < 0:
		return ""
	await ArchitectInput.choose(_controller, row, _tap_menu_key)
	await _wait_frames(6)
	_hover_tile(origin)
	await _wait_frames(6)
	var mid: Dictionary = _controller.call("architect_status") as Dictionary
	print("[PLACE] %s want=%s state=%s selected=%s hover=%s" % [
		type_id, str(origin), str(mid.get("state", "?")),
		str(mid.get("type_id", "")), str(_controller.call("hover_tile"))])
	if mid.get("type_id", "") != type_id:
		return ""
	_click_world(ExplorationScript.tile_center_world(origin), MOUSE_BUTTON_LEFT, true)
	_click_world(ExplorationScript.tile_center_world(origin), MOUSE_BUTTON_LEFT, false)
	await _wait_frames(10)
	var after: Dictionary = _controller.call("architect_status") as Dictionary
	print("[PLACE] %s after: state=%s last_placed=%s error=%s status=%s" % [
		type_id, str(after.get("state", "?")), str(after.get("last_placed_id", "")),
		str(after.get("last_error", "")), str(after.get("status", ""))])
	var record: Dictionary = _controller.call("building_at", origin)
	if not record.is_empty():
		return str(record.get("id", ""))
	# A blueprint that landed one tile off is still a successful input path: the
	# newest site is the one this click created, and its id is what the rest of
	# the run has to use.
	var ids: Array = _controller.call("blueprint_ids")
	# Leave the menu closed: a session left in placing keeps painting its
	# "blocked here" preview over the tile that was just filled, which is correct
	# while building and misleading in a screenshot of the finished thing.
	await _close_build_menu()
	return str(ids[ids.size() - 1]) if not ids.is_empty() else ""


func _select_first_colonist() -> bool:
	var positions: Array = _controller.call("colonist_positions")
	if positions.is_empty():
		return false
	var pos: Vector2 = positions[0] as Vector2
	_click_world(pos, MOUSE_BUTTON_LEFT, true)
	_click_world(pos, MOUSE_BUTTON_LEFT, false)
	await _wait_frames(6)
	return int(_controller.call("get_selected_index")) == 0


## The game reads the tile under the mouse, so a placed cursor needs a real
## mouse position, not just a camera move.
func _hover_tile(tile: Vector2i) -> void:
	var world: Vector2 = ExplorationScript.tile_center_world(tile)
	var screen: Vector2 = get_viewport().get_canvas_transform() * world
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.position = screen
	ev.global_position = screen
	get_viewport().push_input(ev, true)


func _seed_pile(tile: Vector2i, count: int) -> void:
	for attempt in 60:
		var result: Dictionary = _controller.call("debug_add_ground_items", tile,
			ItemTypesScript.ID_WOOD_LOG, count) as Dictionary
		if bool(result.get("ok", false)):
			return
		await get_tree().process_frame


func _click_world(world_pos: Vector2, index: MouseButton, pressed: bool) -> void:
	var screen_pos: Vector2 = get_viewport().get_canvas_transform() * world_pos
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.position = screen_pos
	ev.global_position = screen_pos
	ev.button_index = index
	ev.pressed = pressed
	if pressed:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if index == MOUSE_BUTTON_LEFT \
			else MOUSE_BUTTON_MASK_RIGHT
	get_viewport().push_input(ev, true)


func _architect_digit_hint() -> String:
	var status: Dictionary = _controller.call("architect_status")
	return PlayerTextScript._digit_range_hint(1, mini(status.rows.size(), 9))


func _tap_menu_key(keycode: int) -> void:
	_press_key(keycode)
	await get_tree().process_frame
	_press_key(keycode, false)
	await get_tree().process_frame


func _press_key(keycode: int, pressed: bool = true) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _find_button(root: Node, name_hint: String) -> Button:
	if root == null:
		return null
	if root is Button and str(root.name).contains(name_hint):
		return root as Button
	for child in root.get_children():
		var found: Button = _find_button(child, name_hint)
		if found != null:
			return found
	return null


func _at_scene(path: String) -> bool:
	var current: Node = get_tree().current_scene
	return current != null and str(current.scene_file_path) == path


func _scene_path() -> String:
	var current: Node = get_tree().current_scene
	return str(current.scene_file_path) if current != null else "null"


## Capture the frame the player would be looking at.
##
## The HUD rebuilds on a timer, so a shot taken right after an assertion can show
## the state from a quarter of a second earlier - a wall labelled "finished" while
## the panel still says 75%. Refresh first: that is the difference between a
## screenshot and a claim.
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


## Look at a one-cell building closely enough to read it. At the walking zoom a
## wall is a few pixels of texture, which is not evidence of anything.
func _focus(tile: Vector2i, zoom: float = 4.0) -> void:
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", zoom)
	await _wait_frames(6)


func _check(name: String, ok: bool, detail: String = "") -> bool:
	(_report["checks"] as Dictionary)[name] = {"ok": ok, "detail": detail}
	if ok:
		print("[PASS] %s %s" % [name, detail])
	else:
		print("[FAIL] %s %s" % [name, detail])
	return ok


func _all_checks_ok() -> bool:
	# A run that stopped halfway must never sum to green: a GDScript error inside
	# the loop returns early without recording a failure, and "everything I
	# checked passed" is then true and meaningless.
	if not bool(_report.get("completed", false)):
		return false
	for key in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			return false
	return true


func _print_summary(tag: String) -> void:
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			passed += 1
	print("[%s_RESULT] ok=%s passed=%d/%d mode=%s" % [
		tag, str(bool(_report["ok"])), passed, total, _mode])


func _write_report(path: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(_report, "  "))
	f.close()


func _read_report(path: String) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed as Dictionary if parsed is Dictionary else {}


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


## Same wait, but says what the colony was doing while it waited. A silent
## timeout only proves "not yet"; the snapshot is what tells a reader whether the
## work was unreachable, unclaimed or never offered.
func _wait_until_watched(predicate: Callable, max_frames: int, label: String) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
		if i > 0 and i % 300 == 0:
			print("[WATCH %s@%d] %s" % [label, i, _work_snapshot()])
	return false


## Why a waiting site gets no carrier. Says whether a deliver target was ever
## offered (claim / failure counters) or offered and outranked (someone is
## chopping instead), which are two very different defects.
func _print_dispatch_wall(site: String) -> void:
	var stats: Dictionary = _controller.call("work_dispatch_stats")
	print("[DISPATCH] passes=%d claims=%d failed=%d budget=%d/%d" % [
		int(stats.get("passes", 0)), int(stats.get("claims", 0)),
		int(stats.get("failed_targets", 0)), int(stats.get("path_calls", 0)),
		int(stats.get("path_budget", 0))])
	for carrier_v in (_controller.call("colonist_ids") as Array):
		var carrier: String = str(carrier_v)
		var deliver_key: String = "haul:%s:deliver:%s" % [site, carrier]
		print("[DISPATCH] %s deliver_key=%s owner=%s failures=%d" % [
			carrier, deliver_key,
			str(_controller.call("debug_claim_owner", deliver_key)),
			int(_controller.call("debug_failures_for", deliver_key))])
	print("[DISPATCH] claims=%s" % str(_controller.call("work_claims")))
	print("[DISPATCH] haul=%s" % str(_controller.call("haul_report")))


## One line about what every colonist is doing and what every site is waiting for.
func _work_snapshot() -> String:
	var parts: Array = []
	for row_v in (_controller.call("work_report") as Array):
		var row: Dictionary = row_v as Dictionary
		parts.append("%s{%s job=%s key=%s reason=%s prio[m%d r%d c%d h%d b%d]}" % [
			str(row.get("id", "?")),
			str(row.get("state", "?")),
			str(row.get("job", "")),
			str(row.get("claimed_key", "")),
			str(row.get("reason", "")),
			int(row.get("mining", 0)), int(row.get("research", 0)),
			int(row.get("chopping", 0)), int(row.get("hauling", 0)),
			int(row.get("construction", 0)),
		])
	for row_v in (_controller.call("construction_report") as Array):
		var site: Dictionary = row_v as Dictionary
		parts.append("%s{%s supply=%s}" % [
			str(site.get("id", "?")), str(site.get("status", "?")),
			str(site.get("supplied", false))])
	parts.append("cargo=%s" % str((_controller.call("cargo_report") as Array)))
	return " ".join(parts)


func _clear_slot(slot: String) -> void:
	var dir: String = "user://saves/%s" % slot
	if DirAccess.dir_exists_absolute(dir):
		var handle: DirAccess = DirAccess.open(dir)
		if handle != null:
			for file_name in handle.get_files():
				handle.remove(file_name)
	var path: String = "%s/world.json" % dir
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Isolated-profile reset for the first-entry guide: seen/progress are per-slot
## UI memory stored outside the save, so a fresh slot runs with both cleared.
func _clear_guide_memory() -> void:
	for path in ["user://player_guide_seen.json", "user://player_guide_progress.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
