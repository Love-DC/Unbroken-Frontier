extends Node

## Issue #32 specialist driver: bilingual player text, real help, contextual
## mouse hints, font fallback, language persistence and action-driven guide.
##
## Modes:
##   full         the whole suite in one process
##   read_locale  second process: the saved language must still be zh_CN
##
## Every assertion reads the official PlayerHUD node's visible text or real
## control content. Business APIs are used only to create the world state that
## the HUD then describes.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

const SLOT: String = "issue32_guidance"
const SHOT_PREFIX_ARG: String = "--uf-32-shot-prefix="

var _mode: String = "full"
var _shot_prefix: String = ""
var _controller: Node = null
var _hud: Object = null
var _report: Dictionary = {"checks": {}, "ok": false, "mode": "full"}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-32-mode="):
			_mode = str(arg.trim_prefix("--uf-32-mode="))
		elif arg.begins_with(SHOT_PREFIX_ARG):
			_shot_prefix = str(arg.trim_prefix(SHOT_PREFIX_ARG))
	_report["mode"] = _mode
	call_deferred("_dispatch")


func _dispatch() -> void:
	_controller = get_parent()
	_hud = _controller.get_node_or_null("HUD")
	if _mode == "read_locale":
		await _run_read_locale()
	else:
		await _run_full()
	_report["ok"] = _all_checks_ok()
	_write_report()
	_print_summary()
	get_tree().quit(0 if bool(_report["ok"]) else 2)


func _run_read_locale() -> void:
	# A fresh process only sees the saved choice once the config file is read;
	# the shipped scene does that at startup, this dev scene has to ask.
	PlayerConfig.load_config_file()
	_check("saved_locale_is_zh_CN", LocaleScript.effective_locale() == LocaleScript.ZH,
		LocaleScript.effective_locale())
	_clear_guide_memory()
	_check("restart_world_started", bool(_controller.call("start_new_world", SLOT)), SLOT)
	await _wait_frames(8)
	_hud.call("bind", _controller)
	await _wait_frames(4)
	var text: String = _hud_text()
	_check("restart_hud_is_chinese", text.contains("研究：") and text.contains("殖民者"),
		text.substr(0, 120))
	_check("restart_help_is_chinese", str(_hud.call("help_text")).contains("操作说明"),
		str(_hud.call("help_text")).substr(0, 60))


func _run_full() -> void:
	# English baseline first: the host system may be zh_CN, which is exactly why
	# the suite sets the language explicitly instead of assuming one.
	LocaleScript.set_locale(LocaleScript.EN, false)
	_clear_guide_memory()
	_check("world_started", bool(_controller.call("start_new_world", SLOT)), SLOT)
	await _wait_frames(12)
	_hud.set("guide_key", SLOT)
	_hud.call("bind", _controller)
	await _wait_frames(6)
	_check("hud_bound", _hud != null, "official HUD")

	_check_en_text()
	_check_font()
	_check_help()
	_check_context_table()
	await _check_zh_text()
	_check_language_persistence()
	await _check_context()
	await _check_guide()


func _check_en_text() -> void:
	var text: String = _hud_text()
	_check("en_colony_and_research", text.contains("colonist") and text.contains("Research:"),
		text.substr(0, 120))
	_check("en_guide_header", str(_hud.call("guide_text")).contains("WELCOME TO THE FRONTIER"),
		str(_hud.call("guide_text")).substr(0, 60))
	_check("en_help_header", str(_hud.call("help_text")).contains("CONTROLS"),
		str(_hud.call("help_text")).substr(0, 40))


func _check_font() -> void:
	var labels: Array = [
		_hud.call("get_node_or_null", "ColonyLine"),
		_hud.call("get_node_or_null", "ColonistCard"),
		_hud.call("get_node_or_null", "HintLine"),
	]
	for panel_name in ["FirstEntryGuide", "HelpPanel", "ArchitectPanel"]:
		var panel: Object = _hud.call("get_node_or_null", panel_name) as Object
		if panel != null:
			labels.append(panel.call("get_node_or_null", "Body"))
	var all_themed: bool = true
	var font_ok: bool = true
	for label_v in labels:
		var label: Object = label_v as Object
		if label == null:
			all_themed = false
			continue
		var theme: Object = label.get("theme") as Object
		if theme == null or not str(theme.get("resource_path")).ends_with("unbroken_frontier.tres"):
			all_themed = false
			continue
		var font: Object = theme.get("default_font") as Object
		if font == null or not font.has_method("get") or str(font.get("font_names")).find("Microsoft YaHei") < 0:
			font_ok = false
	_check("dynamic_labels_use_project_theme", all_themed, "%d labels" % labels.size())
	_check("project_theme_has_chinese_fallback", font_ok, "ui_font.tres")


func _check_help() -> void:
	var help: String = str(_hud.call("help_text"))
	var save_events := InputMap.action_get_events(&"save_world")
	InputMap.action_erase_events(&"save_world")
	var remapped_save := InputEventKey.new()
	remapped_save.physical_keycode = KEY_F8
	InputMap.action_add_event(&"save_world", remapped_save)
	var remapped_help: String = str(_hud.call("help_text"))
	InputMap.action_erase_events(&"save_world")
	for event: InputEvent in save_events:
		InputMap.action_add_event(&"save_world", event)
	_check("help_matches_real_controls",
		help.contains("1-9 pick, Tab category, Enter choose")
		and help.contains("Shift+0-4: research priority")
		and help.contains("F5: save / F9: reload the current slot")
		and help.contains("G: drop the carried stack")
		and help.contains("H / C: toggle hauling / construction")
		and remapped_help.contains("F8: save / F9: reload the current slot")
		and not remapped_help.contains("F5: save"), remapped_help)
	_check("help_lists_escape_pause", help.contains("Esc: open the pause menu"),
		"Esc entry")
	var wood_lesson: String = PlayerTextScript.guide_detail(2)
	var tree_menu_hint: String = PlayerTextScript.context_hint({"selected": true, "tree": true})
	_check("guide_names_mature_tree_order",
		PlayerTextScript.guide_action(2) == "mine"
		and wood_lesson.begins_with("Right-click ripe berries or a mature tree")
		and wood_lesson.find("open its menu") > 0
		and wood_lesson.find("Choose " + str(tr("Mark for harvest"))) > wood_lesson.find("open its menu")
		and wood_lesson.find("assign chopping") > wood_lesson.find("open its menu")
		and wood_lesson.contains("Mine visible ore or skip this step")
		and tree_menu_hint.contains("mature tree's menu (mouse: right-click)")
		and help.contains("RMB: open context actions on objects"),
		"%s | %s" % [wood_lesson, tree_menu_hint])
	_check("help_offers_guide_reopen", help.contains("reopen the first-entry guide"), "help entry")


## The hint table as data, including the states the world has to supply. Every
## bench branch is paired with a negative so "R starts research" can never come
## back for a bench the game will refuse.
func _check_context_table() -> void:
	var unfinished: String = PlayerTextScript.context_hint({
		"selected": true, "bench": true, "building": true,
		"bench_complete": false, "research_available": true,
	})
	_check("hint_unfinished_bench_waits",
		unfinished.contains("under construction") and not unfinished.contains("R starts")
		and unfinished.contains("X demolishes"), unfinished)
	var exhausted: String = PlayerTextScript.context_hint({
		"selected": true, "bench": true, "building": true,
		"bench_complete": true, "research_available": false,
	})
	_check("hint_finished_bench_without_research",
		exhausted.contains("all research is done") and not exhausted.contains("R starts")
		and exhausted.contains("X demolishes"), exhausted)
	var needs_colonist: String = PlayerTextScript.context_hint({
		"selected": false, "bench": true, "building": true,
		"bench_complete": true, "research_available": true,
	})
	_check("hint_bench_names_selection_prerequisite",
		needs_colonist.contains("select a colonist") and needs_colonist.contains("R starts")
		and needs_colonist.contains("X demolishes"), needs_colonist)
	var ready: String = PlayerTextScript.context_hint({
		"selected": true, "bench": true, "building": true,
		"bench_complete": true, "research_available": true,
	})
	_check("hint_finished_bench_offers_research",
		ready.contains("R starts the next research") and ready.contains("X demolishes"), ready)
	var wall_only: String = PlayerTextScript.context_hint({
		"selected": false, "building": true, "bench": false,
	})
	_check("hint_demolish_without_selection",
		wall_only.contains("X demolishes") and not wall_only.contains("No colonist selected"),
		wall_only)
	var ore_without_selection: String = PlayerTextScript.context_hint({
		"selected": false, "ore": true,
	})
	_check("hint_selection_still_required_for_mining",
		ore_without_selection.contains("No colonist selected"), ore_without_selection)


func _check_zh_text() -> void:
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	await _wait_frames(3)
	var text: String = _hud_text()
	_check("zh_colony_and_research", text.contains("殖民者") and text.contains("研究："),
		text.substr(0, 120))
	_check("zh_help", str(_hud.call("help_text")).contains("操作说明")
		and str(_hud.call("help_text")).contains("建筑菜单")
		and str(_hud.call("help_text")).contains("右键"), "Chinese help")
	_check("zh_help_lists_escape_pause",
		str(_hud.call("help_text")).contains("Esc：打开暂停菜单"), "Esc entry")
	_check("zh_help_no_english_header", not str(_hud.call("help_text")).contains("CONTROLS"),
		"no mixed header")
	var zh_guide: String = str(_hud.call("guide_text"))
	_check("zh_guide_real_steps", _hud.call("guide_step_index") == 0
		and PlayerTextScript.guide_action(0) == "select"
		and zh_guide.contains("选择殖民者") and zh_guide.contains("点选居民")
		and zh_guide.contains(str(tr("Start playing")))
		and zh_guide.contains(str(tr("Harvest and Field Orders")))
		and not zh_guide.contains("Select a colonist"), zh_guide)
	_check("zh_job_and_item_names",
		PlayerTextScript.building_name(BuildingTypesScript.TYPE_WOOD_WALL) == "木墙"
		and PlayerTextScript.item_name("wood.log") == "木材"
		and PlayerTextScript.tech_name("deep_drilling") == "深层钻探",
		"names from CSV")
	# A depleted ore patch is a common, actionable stop reason; its label must
	# be translated rather than leaking the raw English diagnostic token.
	var depleted_label: String = PlayerTextScript.reason_label("ore depleted")
	_check("zh_ore_depleted_reason_translated",
		depleted_label == "矿脉已采尽" and not depleted_label.contains("ore depleted"),
		depleted_label)

	# Architect panel and a real refusal reason, both read from the HUD.
	_controller.call("toggle_architect")
	await _wait_frames(3)
	_hud.call("refresh_now")
	var menu: String = _hud_text()
	_check("zh_architect_menu", menu.contains("建筑菜单") and menu.contains("分类：")
		and menu.contains("木墙") and menu.contains("木材"), menu.substr(0, 160))
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var target: Vector2i = _free_site_near(Vector2i(1, 1))
	var placed: Dictionary = _controller.call("place_blueprint_at", target)
	_check("zh_placement_setup", bool(placed.get("ok", false)), str(placed))
	_controller.call("set_architect_cursor", target)
	_hud.call("refresh_now")
	var blocked: String = _hud_text()
	_check("zh_placement_reason", blocked.contains("受阻") and blocked.contains("重叠"),
		blocked.substr(0, 200))
	_controller.call("toggle_architect")
	await _shot("32_zh_placement_reason")


func _check_language_persistence() -> void:
	LocaleScript.set_locale(LocaleScript.ZH, true)
	_check("locale_saved_to_player_config",
		str(PlayerConfig.get_config(LocaleScript.SECTION, LocaleScript.KEY, "")) == LocaleScript.ZH,
		LocaleScript.SECTION + "/" + LocaleScript.KEY)
	var f: FileAccess = FileAccess.open("user://player_config.cfg", FileAccess.READ)
	var raw: String = f.get_as_text() if f != null else ""
	if f != null:
		f.close()
	_check("locale_config_file_written", raw.contains("zh_CN"), raw.substr(0, 120))


func _hover(tile: Vector2i) -> void:
	_controller.set("_pointer_seen", true)
	var world_pos: Vector2 = ExplorationScript.tile_center_world(tile)
	var screen: Vector2 = get_viewport().get_canvas_transform() * world_pos
	_controller.set("_pointer_screen", screen)


func _hint() -> String:
	_hud.call("refresh_now")
	return str((_hud.call("get_node_or_null", "HintLine") as Object).get("text"))


func _check_context() -> void:
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	var hidden: Vector2i = Vector2i(28, 28)
	_hover(hidden)
	await _wait_frames(2)
	_check("hidden_tile_state", int(_controller.call("tile_state", hidden)) != ExplorationScript.VISIBLE,
		str(int(_controller.call("tile_state", hidden))))
	_check("hidden_tile_no_leak", not _hint().contains("矿") and not _hint().contains("木材"),
		_hint())

	var ore_tile: Vector2i = _find_visible_ore()
	_check("visible_ore_exists", ore_tile != Vector2i(-1, -1), str(ore_tile))
	_hover(ore_tile)
	await _wait_frames(2)
	var ore_ctx: Dictionary = _controller.call("player_context") as Dictionary
	_check("visible_ore_context", bool(ore_ctx.get("ore", false)) and _hint().contains("采矿"),
		"hover=%s ctx=%s hint=%s" % [str(_controller.call("hover_tile")), str(ore_ctx), _hint()])
	await _shot("32_zh_context_ore")

	var pile_tile: Vector2i = Vector2i(3, 3)
	# Fog visibility can precede an active chunk. A rejected fixture write is
	# not retried after the chunk appears, so wait for the authority before seeding.
	var pile_info: Dictionary = _controller.call("ground_items_at", pile_tile)
	for _frame in range(120):
		if bool(pile_info.get("available", false)):
			break
		await get_tree().process_frame
		pile_info = _controller.call("ground_items_at", pile_tile)
	var deposited: Dictionary = {}
	if bool(pile_info.get("available", false)):
		deposited = _controller.call("debug_add_ground_items", pile_tile, "wood.log", 3)
	_hover(pile_tile)
	await _wait_frames(2)
	var pile_ctx: Dictionary = _controller.call("player_context") as Dictionary
	var pile_hint: String = _hint()
	_check("visible_pile_context", bool(deposited.get("ok", false))
		and int(deposited.get("count", 0)) == 3
		and _controller.call("hover_tile") == pile_tile
		and bool(pile_ctx.get("visible", false)) and bool(pile_ctx.get("ground", false))
		and pile_hint.contains("拾取"),
		"seed=%s hover=%s context=%s hint=%s" % [
			str(deposited), str(_controller.call("hover_tile")), str(pile_ctx), pile_hint])

	var tree_tile: Vector2i = Vector2i(4, 4)
	_controller.call("debug_set_tree", tree_tile, 1, 3, true)
	_hover(tree_tile)
	await _wait_frames(2)
	_check("tree_context_names_automatic_and_manual",
		_hint() == "成树可从菜单指派伐木（鼠标右键），也可自动伐木。", _hint())

	_controller.call("set_architect_cursor", Vector2i.ZERO)
	_controller.call("toggle_architect")
	await _wait_frames(2)
	_check("architect_menu_context", _hint().contains("建筑菜单"), _hint())
	_controller.call("toggle_architect")

	# --- bench states: the hint has to match command_selected_research() -----
	var bench_type: String = BuildingTypesScript.TYPE_RESEARCH_BENCH
	var colony: Object = _controller.call("colony_object") as Object
	var unfinished_site: Vector2i = _free_site_for(bench_type, Vector2i(-6, -6))
	var blueprint: Dictionary = colony.call("place_blueprint", bench_type, unfinished_site)
	_check("unfinished_bench_placed", bool(blueprint.get("ok", false)),
		"%s %s" % [str(unfinished_site), str(blueprint)])
	_check("unfinished_bench_site_visible",
		int(_controller.call("tile_state", unfinished_site)) == ExplorationScript.VISIBLE,
		str(unfinished_site))
	_hover(unfinished_site)
	await _wait_frames(2)
	var unfinished_ctx: Dictionary = _controller.call("player_context") as Dictionary
	_check("unfinished_bench_context", bool(unfinished_ctx.get("bench", false))
		and not bool(unfinished_ctx.get("bench_complete", true)), str(unfinished_ctx))
	var unfinished_hint: String = _hint()
	_check("unfinished_bench_hint_waits", unfinished_hint.contains("研究台正在建造")
		and unfinished_hint.contains("完工后才能研究")
		and not unfinished_hint.contains("R") and unfinished_hint.contains("X 拆除"),
		unfinished_hint)
	await _shot("32_zh_context_bench_unfinished")

	var ready_site: Vector2i = _free_site_for(bench_type, Vector2i.ZERO)
	var built: Dictionary = colony.call("place_building", bench_type, ready_site)
	_check("finished_bench_placed", bool(built.get("ok", false)),
		"%s %s" % [str(ready_site), str(built)])
	_check("finished_bench_site_visible",
		int(_controller.call("tile_state", ready_site)) == ExplorationScript.VISIBLE,
		str(ready_site))
	_hover(ready_site)
	await _wait_frames(2)
	var ready_ctx: Dictionary = _controller.call("player_context") as Dictionary
	_check("finished_bench_context", bool(ready_ctx.get("bench_complete", false))
		and bool(ready_ctx.get("research_available", false))
		and bool(ready_ctx.get("selected", false)), str(ready_ctx))
	var ready_hint: String = _hint()
	_check("finished_bench_hint_offers_research",
		ready_hint.contains("R 开始下一项研究") and ready_hint.contains("X 拆除"), ready_hint)
	await _shot("32_zh_context_bench_ready")

	# No colonist selected: research has to name its prerequisite, while the
	# demolition half stays visible because X needs no colonist at all.
	_controller.set("_selected", null)
	_hover(ready_site)
	await _wait_frames(2)
	var no_selection_ctx: Dictionary = _controller.call("player_context") as Dictionary
	_check("bench_context_without_colonist",
		not bool(no_selection_ctx.get("selected", true)), str(no_selection_ctx))
	var no_selection_hint: String = _hint()
	_check("bench_hint_names_selection_prerequisite",
		no_selection_hint.contains("先选择殖民者") and no_selection_hint.contains("R 开始研究")
		and no_selection_hint.contains("X 拆除"), no_selection_hint)

	var wall_site: Vector2i = _free_site_for(BuildingTypesScript.TYPE_WOOD_WALL,
		Vector2i.ZERO)
	var wall: Dictionary = colony.call("place_building", BuildingTypesScript.TYPE_WOOD_WALL,
		wall_site)
	_check("wall_placed_without_selection", bool(wall.get("ok", false)),
		"%s %s" % [str(wall_site), str(wall)])
	_check("wall_site_visible",
		int(_controller.call("tile_state", wall_site)) == ExplorationScript.VISIBLE,
		str(wall_site))
	_hover(wall_site)
	await _wait_frames(2)
	var wall_hint: String = _hint()
	_check("building_demolish_hint_without_colonist",
		wall_hint.contains("X 拆除") and not wall_hint.contains("未选中"), wall_hint)
	await _shot("32_zh_context_demolish_no_selection")

	# Every node unlocked: nothing is left to start, so R must not be offered.
	for _round in 4:
		var available: Array = colony.call("available_research") as Array
		if available.is_empty():
			break
		for tech_v in available:
			colony.call("add_research_seconds", str(tech_v), 1000000.0)
	_check("all_research_completed",
		(colony.call("available_research") as Array).is_empty(),
		str(colony.call("available_research")))
	_hover(ready_site)
	await _wait_frames(2)
	var exhausted_ctx: Dictionary = _controller.call("player_context") as Dictionary
	_check("exhausted_bench_context",
		not bool(exhausted_ctx.get("research_available", true)), str(exhausted_ctx))
	var exhausted_hint: String = _hint()
	_check("exhausted_bench_hint_has_no_research",
		exhausted_hint.contains("所有研究均已完成") and not exhausted_hint.contains("R")
		and exhausted_hint.contains("X 拆除"), exhausted_hint)
	await _shot("32_zh_context_bench_exhausted")


func _check_guide() -> void:
	_clear_guide_memory()
	LocaleScript.set_locale(LocaleScript.EN, false)
	_check("restart_for_guide", bool(_controller.call("start_new_world", SLOT)), SLOT)
	await _wait_frames(8)
	_hud.set("guide_key", SLOT)
	_hud.call("bind", _controller)
	await _wait_frames(4)
	_check("guide_starts_at_select", int(_hud.call("guide_step_index")) == 0,
		str(int(_hud.call("guide_step_index"))))

	_controller.call("select_colonist", 0)
	await _wait_frames(2)
	_check("guide_after_real_select", int(_hud.call("guide_step_index")) == 1,
		str(int(_hud.call("guide_step_index"))))
	# pan_camera() is the real player/middle-drag path; debug_move_camera() is a
	# rendering-only test hook and deliberately emits no player event.
	_controller.call("pan_camera", Vector2(16.0, 0.0))
	await _wait_frames(2)
	_check("guide_after_camera_move", int(_hud.call("guide_step_index")) == 2,
		str(int(_hud.call("guide_step_index"))))

	# No guaranteed ore: N skips this step and explains exploration.
	_press_key(KEY_N)
	await _wait_frames(3)
	_check("guide_ore_step_skipped", int(_hud.call("guide_step_index")) == 3,
		str(int(_hud.call("guide_step_index"))))

	_controller.call("set_selected_work_priority", WorkSettingsScript.JOB_MINING, 1)
	await _wait_frames(2)
	_check("guide_after_priority", int(_hud.call("guide_step_index")) == 4,
		str(int(_hud.call("guide_step_index"))))

	var tile: Vector2i = _free_site_near(Vector2i(6, 6))
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_WOOD_WALL, tile)
	await _wait_frames(2)
	_check("guide_after_blueprint", bool(placed.get("ok", false))
		and int(_hud.call("guide_step_index")) == 5,
		"%s step=%d" % [str(placed), int(_hud.call("guide_step_index"))])
	await _shot("32_en_guide_progress")

	# F1 in the guide is a detour into the controls, not a dismissal: the step
	# survives, the "seen" flag stays false, and Enter comes back to that step.
	var step_before: int = int(_hud.call("guide_step_index"))
	_press_key(KEY_F1)
	await _wait_frames(3)
	var help_from_guide: String = str(_hud.call("help_text"))
	_check("guide_f1_shows_help", bool(_hud.call("help_visible"))
		and not bool(_hud.call("guide_visible")), "F1 in guide")
	_check("guide_f1_keeps_step", int(_hud.call("guide_step_index")) == step_before,
		str(int(_hud.call("guide_step_index"))))
	_check("guide_f1_does_not_mark_seen",
		not bool(_hud.call("guide_marked_seen")), "seen flag untouched")
	_check("guide_f1_help_lists_escape_pause",
		help_from_guide.contains("Esc: open the pause menu"), help_from_guide.substr(0, 80))
	await _shot("32_en_help_from_guide")
	_press_key(KEY_ENTER)
	await _wait_frames(3)
	_check("help_enter_returns_to_guide_step", bool(_hud.call("guide_visible"))
		and not bool(_hud.call("help_visible"))
		and int(_hud.call("guide_step_index")) == step_before
		and not bool(_hud.call("guide_marked_seen")),
		"step=%d seen=%s" % [int(_hud.call("guide_step_index")),
			str(bool(_hud.call("guide_marked_seen")))])

	# Opening help never advances a step; Enter there reopens the guide.
	_hud.call("toggle_help")
	await _wait_frames(2)
	_check("help_does_not_advance_guide", int(_hud.call("guide_step_index")) == 5,
		str(int(_hud.call("guide_step_index"))))
	_press_key(KEY_ENTER)
	await _wait_frames(3)
	_check("help_reopens_guide", bool(_hud.call("guide_visible"))
		and not bool(_hud.call("help_visible")), "Enter in help")
	_hud.call("dismiss_guide")
	await _wait_frames(2)
	_check("guide_can_close_anytime", not bool(_hud.call("guide_visible")), "closed")
	_check("dismiss_marks_seen", bool(_hud.call("guide_marked_seen")), "seen after dismiss")


func _find_visible_ore() -> Vector2i:
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var tile: Vector2i = Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if bool(_controller.call("is_mineable_ore", tile)):
				return tile
	return Vector2i(-1, -1)


func _free_site_near(anchor: Vector2i) -> Vector2i:
	return _free_site_for(BuildingTypesScript.TYPE_WOOD_WALL, anchor)


## Any visible, buildable origin for `type_id`. Used only to create world state;
## every assertion below still reads the official HUD. The search is wide because
## fog only reveals a ring around the colony and an invisible tile would answer
## `player_context()` with `visible=false` instead of a hint.
func _free_site_for(type_id: String, anchor: Vector2i) -> Vector2i:
	for dy in range(-12, 13):
		for dx in range(-12, 13):
			var tile: Vector2i = anchor + Vector2i(dx, dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if not bool(_controller.call("is_tile_walkable", tile)):
				continue
			var gate: Dictionary = (_controller.call("colony_object") as Object).call(
				"can_place", type_id, tile)
			if bool(gate.get("ok", false)):
				return tile
	return anchor


func _press_key(keycode: int) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	Input.parse_input_event(ev)


func _hud_text() -> String:
	_hud.call("refresh_now")
	return str(_hud.call("visible_text"))


func _clear_guide_memory() -> void:
	for path in ["user://player_guide_seen.json", "user://player_guide_progress.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


func _check(name: String, ok: bool, detail: String = "") -> void:
	(_report["checks"] as Dictionary)[name] = {"ok": ok, "detail": detail}
	print("[%s] %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _all_checks_ok() -> bool:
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
	print("[ISSUE32_RESULT] ok=%s passed=%d/%d mode=%s" % [
		str(bool(_report["ok"])), passed, total, _mode])


func _write_report() -> void:
	var f: FileAccess = FileAccess.open("user://issue32_report.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame
