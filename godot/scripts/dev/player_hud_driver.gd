extends Node

## MVP-03 phase 3 driver: the player-facing HUD, its wording, and the guide.
##
## Modes (pass with `-- --uf-hud-mode=`):
##   full     in-scene suite: player scene wiring, no diagnostics, colonist card,
##            build sites, guide/help, wording table, screenshots
##   (default is full)
##
## Two things are asserted here that a screenshot cannot show: that the official
## entry scene binds the player HUD and not the developer panel, and that no
## developer marker appears anywhere in the text a player can read.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const SLOT: String = "mvp03c_hud"
const PLAYER_SCENE: String = "res://scenes/game/colony_world.tscn"
const WALL_SITE: Vector2i = Vector2i(6, 6)
const GROUND_TILE: Vector2i = Vector2i(9, 9)
const CARRIER: String = "Colonist0"

var _controller: Node = null
var _hud: Object = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _requested_window_size: Vector2i = Vector2i.ZERO
var _report: Dictionary = {"checks": {}, "ok": false}


func _ready() -> void:
	# This suite asserts the English wording table; a zh_CN host must not change
	# its expectations. Bilingual behaviour has its own driver.
	LocaleScript.set_locale(LocaleScript.EN, false)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-hud-mode="):
			_mode = str(arg.trim_prefix("--uf-hud-mode="))
		elif arg.begins_with("--uf-hud-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-hud-shot-prefix="))
		elif arg.begins_with("--uf-hud-window="):
			var parts: PackedStringArray = str(arg.trim_prefix("--uf-hud-window=")).split("x")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				_requested_window_size = Vector2i(parts[0].to_int(), parts[1].to_int())
	_report["mode"] = _mode
	_controller = get_parent()
	call_deferred("_dispatch")


func _dispatch() -> void:
	if DisplayServer.get_name() != "headless" and _requested_window_size != Vector2i.ZERO:
		DisplayServer.window_set_size(_requested_window_size)
		await _wait_frames(8)
		print("[HUD_WINDOW] screen=%s window=%s viewport=%s requested=%s" % [
			str(DisplayServer.screen_get_size()),
			str(DisplayServer.window_get_size()),
			str(get_viewport().get_visible_rect().size),
			str(_requested_window_size)])
	await _run_full()


func _run_full() -> void:
	if DisplayServer.get_name() != "headless" and _requested_window_size != Vector2i.ZERO:
		var actual_viewport: Vector2i = Vector2i(get_viewport().get_visible_rect().size)
		_check("gui_viewport_matches_requested_size", actual_viewport == _requested_window_size,
			"actual=%s requested=%s screen=%s window=%s" % [
				str(actual_viewport), str(_requested_window_size),
				str(DisplayServer.screen_get_size()), str(DisplayServer.window_get_size())])
	_run_scene_checks()
	_run_wording_checks()
	await _run_hud_checks()

	_report["ok"] = _all_checks_ok()
	_print_summary("MVP03_HUD")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


## The official entry must not carry the developer panel, and it must carry the
## player one. Instantiated without entering the tree: `_ready` never runs, so no
## second world is created.
func _run_scene_checks() -> void:
	var packed: PackedScene = load(PLAYER_SCENE) as PackedScene
	_check("player_scene_loads", packed != null, PLAYER_SCENE)
	if packed == null:
		return
	var node: Node = packed.instantiate()
	var hud: Node = node.get_node_or_null("HUD")
	var hud_path: String = ""
	var dev_panels: Array = []
	if hud != null and hud.get_script() != null:
		hud_path = str((hud.get_script() as Script).resource_path)
	for child in node.get_children():
		if child.get_script() != null:
			var path: String = str((child.get_script() as Script).resource_path)
			if path.ends_with("exploration_hud.gd"):
				dev_panels.append(child.name)
	_check("player_scene_binds_player_hud",
		hud_path.ends_with("player_hud.gd"), hud_path)
	_check("player_scene_has_no_dev_panel", dev_panels.is_empty(), str(dev_panels))
	_check("player_scene_keeps_colonists", node.get_node_or_null("Colonists/Colonist0") != null,
		"two colonists")
	# A new colony that does nothing until the player finds the priority keys is
	# not a working game, so the player scene ships a starting policy.
	var jobs: Array = node.get("new_game_jobs") as Array
	_check("player_scene_starts_the_colony_working",
		jobs.has("mining") and jobs.has("hauling") and jobs.has("construction"),
		str(jobs))
	node.free()


## The wording table, checked as data. Every one of these strings is something
## the controller really produces somewhere in the tree.
func _run_wording_checks() -> void:
	# The HUD applies the saved/system language when it becomes ready, so this
	# English wording table has to be pinned right before it is read.
	LocaleScript.set_locale(LocaleScript.EN, false)
	_check("reason_blocked_is_plain",
		PlayerTextScript.reason_label("path failed: target_blocked: building")
			== "blocked - something is in the way",
		PlayerTextScript.reason_label("path failed: target_blocked: building"))
	_check("reason_out_of_sight_is_plain",
		PlayerTextScript.reason_label("ore is no longer visible") == "out of sight now",
		PlayerTextScript.reason_label("ore is no longer visible"))
	_check("reason_missing_materials_is_plain",
		PlayerTextScript.reason_label("build site is missing materials")
			== "there are no materials yet",
		PlayerTextScript.reason_label("build site is missing materials"))
	_check("reason_all_off_is_plain",
		PlayerTextScript.reason_label("all jobs off") == "every job is turned off",
		PlayerTextScript.reason_label("all jobs off"))
	# An unrecognised failure keeps its own words instead of being smoothed into
	# something comforting and wrong.
	_check("reason_unknown_passes_through",
		PlayerTextScript.reason_label("something nobody predicted")
			== "something nobody predicted",
		PlayerTextScript.reason_label("something nobody predicted"))
	_check("job_labels_are_sentences",
		PlayerTextScript.job_label({"job": "chop", "state": "working"}) == "Felling a tree"
		and PlayerTextScript.job_label({"job": "build", "state": "working",
			"building": "building:1", "building_type": "wood_wall"}) == "Building Wood Wall"
		and PlayerTextScript.job_label({"job": "mine", "state": "working"}) == "Mining ore",
		str(PlayerTextScript.job_label({"job": "build", "state": "working",
			"building": "building:1", "building_type": "wood_wall"})))
	_check("manual_move_job_label_is_walking",
		PlayerTextScript.job_label({"job": "", "state": "manual moving"}) == "Walking",
		PlayerTextScript.job_label({"job": "", "state": "manual moving"}))
	_check("manual_move_detail_is_explicit",
		PlayerTextScript.colonist_detail({"job": "", "state": "manual moving"}).contains("Manual move"),
		PlayerTextScript.colonist_detail({"job": "", "state": "manual moving"}))
	_check("idle_job_label_remains_idle",
		PlayerTextScript.job_label({"job": "", "state": "idle"}) == "Idle",
		PlayerTextScript.job_label({"job": "", "state": "idle"}))
	_check("site_status_is_plain",
		PlayerTextScript.site_status("paused") == "Paused"
		and PlayerTextScript.site_status("waiting for materials") == "Waiting for materials"
		and PlayerTextScript.site_status("building") == "Under construction", "paused/waiting/building")
	_check("guide_is_short_and_concrete",
		PlayerTextScript.guide_lines().size() == PlayerTextScript.GUIDE_STEPS.size()
		and PlayerTextScript.guide_detail(4).contains("B")
		and PlayerTextScript.guide_detail(4).contains("1-9"), "real action steps")
	_check("help_lists_the_jobs",
		"C" in "\n".join(PlayerTextScript.help_lines())
		and "F1" in "\n".join(PlayerTextScript.help_lines()), "construction and help")
	_check("diagnostic_markers_are_caught",
		not PlayerTextScript.is_player_facing("FPS: 60")
		and not PlayerTextScript.is_player_facing("Explored: 403")
		and not PlayerTextScript.is_player_facing("Path calls: 0/12")
		and PlayerTextScript.is_player_facing("Wood Wall   2/2 wood   25%   Paused"),
		"marker table")
	_check("ground_line_names_the_pile",
		PlayerTextScript.ground_line([
			{"item_type_id": "wood.log", "count": 3},
			{"item_type_id": "ore.iron", "count": 2},
		]) == "On the ground here: 3 wood, 2 iron ore",
		PlayerTextScript.ground_line([{"item_type_id": "wood.log", "count": 3}]))
	_check("ground_line_is_empty_for_nothing",
		PlayerTextScript.ground_line([{"item_type_id": "wood.log", "count": 0}]) == ""
		and PlayerTextScript.ground_line([]) == "",
		"no pile, no line")


## The HUD itself, on the live world.
func _run_hud_checks() -> void:
	_hud = _controller.get_node_or_null("HUD")
	_check("scene_has_a_hud", _hud != null, "HUD node")
	if _hud == null:
		return
	# A fresh slot, so the first-entry guide has not been seen for this key.
	_clear_guide_memory()
	_check("hud_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(20)
	_hud.set("guide_key", SLOT)
	_hud.call("bind", _controller)
	await _wait_frames(10)
	# Binding runs the HUD's startup language choice; a zh_CN host would
	# otherwise answer this English suite in Chinese.
	LocaleScript.set_locale(LocaleScript.EN, false)
	_hud.call("refresh_now")
	await _wait_frames(2)

	_check("hud_guide_appears_on_first_entry", bool(_hud.call("guide_visible")), "guide open")
	_check("hud_guide_text_is_player_text",
		str(_hud.call("guide_text")).contains("WELCOME TO THE FRONTIER")
		and str(_hud.call("guide_text")).contains("Step 1 of"),
		str(_hud.call("guide_text")).substr(0, 40))
	_focus(Vector2i(6, 6))
	await _wait_frames(8)
	await _shot("01_first_entry_guide")

	_hud.call("dismiss_guide")
	await _wait_frames(4)
	_check("hud_guide_dismissed", not bool(_hud.call("guide_visible")), "closed")
	# Binding again with the same slot must not bring it back: that is what makes
	# it a first-entry guide rather than a nag screen.
	_hud.call("bind", _controller)
	await _wait_frames(4)
	_check("hud_guide_does_not_repeat", not bool(_hud.call("guide_visible")), "stays closed")

	_hud.call("refresh_now")
	_controller.call("select_colonist", 0)
	_hud.call("refresh_now")
	var build_rect: Rect2 = _hud.call("management_button_rect", "build")
	var work_rect: Rect2 = _hud.call("management_button_rect", "work")
	_check("hud_management_buttons_are_visible",
		build_rect.size.x > 0.0 and work_rect.size.x > 0.0,
		"Build and Colonists / Work entry points")
	_check("hud_colonist_strip_uses_live_colonists",
		int(_hud.call("colonist_strip_count")) >= 2
			and str(_hud.call("visible_text")).contains("Colonist0")
			and str(_hud.call("visible_text")).contains("Colonist1"),
		"dynamic rows come from the current work report")
	await _shot("04_management_and_colonists")

	if DisplayServer.get_name() != "headless":
		# The visible buttons must open and close the existing systems, not a
		# second copy of Architect or the roster. Their clicks must also stop at
		# the UI instead of selecting a world target underneath.
		var selected_before_toolbar: String = str(_controller.call("selected_colonist_id"))
		var camera_before_toolbar: Vector2 = _controller.call("camera_position")
		var zoom_before_toolbar_wheel: float = float(_controller.call("camera_zoom"))
		await _wheel_at(build_rect.get_center(), MOUSE_BUTTON_WHEEL_UP)
		_check("hud_management_toolbar_wheel_does_not_zoom_world",
			is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_toolbar_wheel),
			"wheel over toolbar is consumed by the UI")
		await _click_at(build_rect.get_center())
		var camera_after_toolbar: Vector2 = _controller.call("camera_position")
		_check("hud_build_button_click_does_not_reach_world",
			str(_controller.call("selected_colonist_id")) == selected_before_toolbar
				and camera_after_toolbar.distance_to(camera_before_toolbar) < 0.01,
			"world selection and camera remain unchanged")
		var architect_open: Dictionary = _controller.call("architect_status") as Dictionary
		_check("hud_build_button_opens_architect",
			bool(architect_open.get("active", false)), str(architect_open))
		_check("hud_build_hides_expanded_colonist_card",
			not bool((_hud.get_node("ColonistCard") as Control).visible)
				and bool((_hud.get_node("ColonistStripPanel") as Control).visible),
			"the selected colonist remains visible in the strip without left-column overlap")
		_hud.call("refresh_now")
		build_rect = _hud.call("management_button_rect", "build")
		await _click_at(build_rect.get_center())
		var architect_closed: Dictionary = _controller.call("architect_status") as Dictionary
		_check("hud_build_button_closes_architect",
			not bool(architect_closed.get("active", false)), str(architect_closed))
		_check("hud_build_restores_expanded_colonist_card",
			bool((_hud.get_node("ColonistCard") as Control).visible),
			"selected colonist details return when Architect closes")

		work_rect = _hud.call("management_button_rect", "work")
		selected_before_toolbar = str(_controller.call("selected_colonist_id"))
		camera_before_toolbar = _controller.call("camera_position")
		await _click_at(work_rect.get_center())
		camera_after_toolbar = _controller.call("camera_position")
		_check("hud_work_button_click_does_not_reach_world",
			str(_controller.call("selected_colonist_id")) == selected_before_toolbar
				and camera_after_toolbar.distance_to(camera_before_toolbar) < 0.01,
			"world selection and camera remain unchanged")
		_check("hud_work_button_opens_existing_roster",
			bool(_hud.call("roster_visible")), "roster open")
		var roster_rect: Rect2 = (_hud.get_node("RosterPanel") as Control).get_global_rect()
		var management_rect: Rect2 = (_hud.get_node("ManagementToolbar") as Control).get_global_rect()
		var viewport_rect: Rect2 = get_viewport().get_visible_rect()
		_check("hud_roster_fits_current_viewport",
			roster_rect.position.x >= -0.5 and roster_rect.position.y >= -0.5
				and roster_rect.end.x <= viewport_rect.size.x + 0.5
				and roster_rect.end.y <= viewport_rect.size.y + 0.5,
			"roster=%s viewport=%s" % [str(roster_rect), str(viewport_rect.size)])
		_check("hud_roster_does_not_overlap_management_toolbar",
			not roster_rect.intersects(management_rect),
			"roster=%s toolbar=%s viewport=%s" % [str(roster_rect), str(management_rect), str(viewport_rect.size)])
		_check("hud_colonist_strip_hides_behind_roster",
			not bool((_hud.get_node("ColonistStripPanel") as Control).visible),
			"no overlap with the right-side roster")
		work_rect = _hud.call("management_button_rect", "work")
		await _click_at(work_rect.get_center())
		_check("hud_work_button_closes_existing_roster",
			not bool(_hud.call("roster_visible")), "roster closed")
		_hud.call("refresh_now")

		var camera_before_select: Vector2 = _controller.call("camera_position")
		var zoom_before_select: float = float(_controller.call("camera_zoom"))
		var follow_before_select: bool = bool(_controller.call("camera_follow_enabled"))
		var second_colonist_rect: Rect2 = _hud.call(
			"colonist_strip_button_rect", "Colonist1")
		await _click_at(second_colonist_rect.get_center())
		_check("hud_colonist_strip_selects_clicked_colonist",
			str(_controller.call("selected_colonist_id")) == "Colonist1",
			str(_controller.call("selected_colonist_id")))
		var camera_after_select: Vector2 = _controller.call("camera_position")
		_check("hud_colonist_selection_does_not_move_camera",
			camera_after_select.distance_to(camera_before_select) < 0.01
				and is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_select)
				and bool(_controller.call("camera_follow_enabled")) == follow_before_select,
			"selection does not pan, zoom or restore follow")

		var zoom_before_strip_wheel: float = float(_controller.call("camera_zoom"))
		var strip_rect_before_scroll: Rect2 = (_hud.get_node("ColonistStripPanel") as Control).get_global_rect()
		await _wheel_at(strip_rect_before_scroll.get_center(), MOUSE_BUTTON_WHEEL_UP)
		_check("hud_colonist_strip_wheel_does_not_zoom_world",
			is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_strip_wheel),
			"wheel over strip stays out of the world camera")

		# Force the same two real entries into a one-entry viewport. This proves
		# the strip scrolls when content is wider than the visible width without
		# adding fake colonists to the live simulation.
		var strip_panel: PanelContainer = _hud.get_node("ColonistStripPanel") as PanelContainer
		var strip_scroll: ScrollContainer = strip_panel.get_node("Scroll") as ScrollContainer
		var original_strip_right: float = strip_panel.offset_right
		strip_panel.offset_right = 180.0
		await _wait_frames(4)
		var max_scroll: float = strip_scroll.get_h_scroll_bar().max_value
		_check("hud_colonist_strip_scrolls_when_narrow",
			max_scroll > 0.0, "horizontal scroll max=%d" % int(max_scroll))
		if max_scroll > 0.0:
			strip_scroll.scroll_horizontal = int(max_scroll)
			await _wait_frames(2)
			second_colonist_rect = _hud.call("colonist_strip_button_rect", "Colonist1")
			_check("hud_colonist_strip_scroll_reveals_later_entry",
				strip_scroll.get_global_rect().has_point(second_colonist_rect.get_center()),
				"second entry reaches the visible strip")
		strip_panel.offset_right = original_strip_right
		strip_scroll.scroll_horizontal = 0
		await _wait_frames(3)

	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	var chinese_management_text: String = str(_hud.call("visible_text"))
	_check("hud_management_buttons_localize_chinese",
		chinese_management_text.contains("建造")
			and chinese_management_text.contains("殖民者 / 工作"),
		"Build and Colonists / Work use the existing translation table")
	LocaleScript.set_locale(LocaleScript.EN, false)
	_hud.call("refresh_now")

	_check("hud_text_has_no_diagnostics",
		bool(PlayerTextScript.is_player_facing(str(_hud.call("visible_text")))),
		"no FPS / Explored / Path calls")
	_check("hud_research_line_named",
		str(_hud.call("visible_text")).contains("Deep Drilling"), "research line")

	# The starting policy applies to a new world only: loading a save must bring
	# its own settings back untouched.
	# The property is a typed Array[String]; an untyped literal would be refused
	# and the scene default (empty) would silently win.
	var one_job: Array[String] = ["mining"]
	_controller.set("new_game_jobs", one_job)
	var started_world: bool = bool(_controller.call("start_new_world", "mvp03c_hud_defaults"))
	await _wait_frames(6)
	var seeded: bool = int(_controller.call("work_priority_of", CARRIER,
		WorkSettingsScript.JOB_MINING)) == WorkSettingsScript.ENABLED_PRIORITY
	_check("new_world_gets_the_starting_policy", started_world and seeded,
		"mining=%d" % int(_controller.call("work_priority_of", CARRIER,
			WorkSettingsScript.JOB_MINING)))
	var no_jobs: Array[String] = []
	_controller.set("new_game_jobs", no_jobs)
	_controller.call("save_slot", "mvp03c_hud_defaults")
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_MINING, 0)
	_controller.call("load_slot", "mvp03c_hud_defaults")
	await _wait_frames(6)
	_check("load_keeps_the_saved_policy",
		int(_controller.call("work_priority_of", CARRIER,
			WorkSettingsScript.JOB_MINING)) == WorkSettingsScript.ENABLED_PRIORITY,
		"a load does not re-seed the scene defaults")

	# The colonist card, on a job whose timing this test controls: a builder with
	# a supplied site and nothing else to do.
	_controller.call("set_colonist_work_period", 0, 0.2)
	_controller.call("select_colonist", 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_MINING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_RESEARCH, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CHOPPING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", WALL_SITE)
	_controller.call("toggle_architect")
	var site: String = str(placed.get("id", ""))
	_check("hud_site_placed", bool(placed.get("ok", false)), str(placed))
	# Wait on the data, not on the text: the HUD refreshes four times a second, so
	# asserting the text immediately would only be testing the refresh interval.
	var registered: bool = await _wait_until(func() -> bool:
		return not (_controller.call("construction_report") as Array).is_empty(), 300)
	_hud.call("refresh_now")
	_check("hud_site_shows_waiting", registered
		and str(_hud.call("visible_text")).contains("Wood Wall")
		and str(_hud.call("visible_text")).contains("0/2 wood")
		and str(_hud.call("visible_text")).contains("Waiting for materials"),
		"site line before materials")

	_controller.call("colony_object").call("deliver_material", site,
		ItemTypesScript.ID_WOOD_LOG, 2)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var automatic_approach: bool = await _wait_until(func() -> bool:
		var row: Dictionary = _work_row(CARRIER)
		return str(row.get("state", "")) == "moving to work" and str(row.get("job", "")) == "build"
	, 300)
	_hud.call("refresh_now")
	var automatic_text: String = str(_hud.call("visible_text"))
	var automatic_row: Dictionary = _work_row(CARRIER)
	# Match the production HUD projection: work_report carries a building record
	# id, and the visible card resolves that id to a localized building type.
	var automatic_building: Dictionary = _controller.call(
		"building_record", str(automatic_row.get("building", "")))
	automatic_row["building_type"] = str(automatic_building.get("type", ""))
	var automatic_label: String = PlayerTextScript.job_label(automatic_row)
	_check("issue50_automatic_work_move_keeps_job",
		automatic_approach and automatic_label == "Building Wood Wall"
		and automatic_text.contains(automatic_label),
		"label=%s state=%s" % [automatic_label, str(automatic_row)])
	await _shot("issue50_automatic_work_moving")
	var building: bool = await _wait_until(func() -> bool:
		return float(_controller.call("building_construction_fraction", site)) > 0.1, 1800)
	_hud.call("refresh_now")
	_check("hud_site_shows_construction",
		building and str(_hud.call("visible_text")).contains("Under construction"),
		"site line while building")
	_check("hud_site_shows_the_bill_filled",
		str(_hud.call("visible_text")).contains("2/2 wood"), "bill complete")
	_check("hud_card_shows_the_job",
		str(_hud.call("visible_text")).contains("Building Wood Wall"),
		"card job line")
	_check("hud_card_shows_the_colonist",
		str(_hud.call("visible_text")).contains("Colonist0"), "selected colonist")
	_check("hud_card_shows_priorities",
		str(_hud.call("visible_text")).contains("Jobs: building 1"), "jobs line")
	_focus(WALL_SITE, 4.0)
	await _wait_frames(8)
	await _shot("02_colonist_card_and_build_site")

	# Pause while the wall is still a fraction of a wall: turning the job off has
	# to read as "Paused" next to the percentage it stopped at.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 0)
	await _wait_frames(4)
	_hud.call("refresh_now")
	_check("hud_site_shows_paused",
		str(_hud.call("visible_text")).contains("Paused"),
		"paused status at %d%%" % int(round(float(_controller.call(
			"building_construction_fraction", site)) * 100.0)))
	_check("hud_card_back_to_idle",
		str(_hud.call("visible_text")).contains("Idle"), "card after pause")
	_check("hud_still_has_no_diagnostics",
		bool(PlayerTextScript.is_player_facing(str(_hud.call("visible_text")))),
		"after a full work cycle")
	await _shot("02b_build_site_paused")

	# Help panel.
	_hud.call("toggle_help")
	await _wait_frames(6)
	_check("hud_help_opens", bool(_hud.call("help_visible")), "help open")
	_check("hud_help_lists_controls",
		str(_hud.call("help_text")).contains("RMB")
		and str(_hud.call("help_text")).contains("demolish")
		and bool(PlayerTextScript.is_player_facing(str(_hud.call("help_text")))),
		"controls list")
	await _shot("03_help_panel")
	_hud.call("toggle_help")
	await _wait_frames(4)
	_check("hud_help_closes", not bool(_hud.call("help_visible")), "closed")

	# The selected-colonist card must distinguish an in-flight direct move from
	# true idle through the actual world input route.
	await _run_manual_move_gui_check()


## Exercise the production mouse path in a real window. Headless runs retain the
## wording assertions above; GUI runs additionally select and move a colonist.
func _run_manual_move_gui_check() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var colonist: Node2D = _controller.get_node_or_null("Colonists/Colonist0") as Node2D
	if colonist == null:
		_check("issue50_gui_colonist_present", false, "Colonist0")
		return
	var start_tile: Vector2i = colonist.call("world_tile")
	var goal_tile: Vector2i = _find_open_move_tile(start_tile)
	_check("issue50_gui_open_move_goal_found", goal_tile != Vector2i(-1, -1), str(goal_tile))
	if goal_tile == Vector2i(-1, -1):
		return

	# Move the selection away first; the real left click must select Colonist0.
	_controller.call("select_colonist", 1)
	var colonist_screen: Vector2 = get_viewport().get_canvas_transform() * colonist.global_position
	await _click_mouse_at(colonist_screen, MOUSE_BUTTON_LEFT)
	await _wait_frames(2)
	_check("issue50_real_left_click_selects_colonist",
		int(_controller.call("selected_colonist_index")) == 0,
		"selected=%d" % int(_controller.call("selected_colonist_index")))

	await _shot("issue50_selected_before_move")
	var goal_world: Vector2 = ExplorationScript.tile_center_world(goal_tile)
	var goal_screen: Vector2 = get_viewport().get_canvas_transform() * goal_world
	await _click_mouse_at(goal_screen, MOUSE_BUTTON_RIGHT)
	var entered_manual_move: bool = await _wait_until(func() -> bool:
		return str(_work_row(CARRIER).get("state", "")) == "manual moving"
	, 180)
	_hud.call("refresh_now")
	var moving_text: String = str(_hud.call("visible_text"))
	var moving_row: Dictionary = _work_row(CARRIER)
	var moving_label: String = PlayerTextScript.job_label(moving_row)
	var moving_detail: String = PlayerTextScript.colonist_detail(moving_row)
	var moving_card_text: String = str(_hud.call("_colonist_text"))
	_check("issue50_selected_colonist_card_shows_manual_move",
		moving_card_text.contains(CARRIER) and moving_card_text.contains("Walking")
		and moving_card_text.contains("Manual move"),
		moving_card_text.replace("\n", " | "))
	_check("issue50_real_right_click_starts_manual_move",
		entered_manual_move and str(_controller.call("selected_colonist_id")) == CARRIER,
		"selected=%s row=%s" % [str(_controller.call("selected_colonist_id")), str(moving_row)])
	_check("issue50_gui_shows_walking_and_manual_move",
		moving_label == "Walking" and moving_detail.contains("Manual move")
		and not moving_detail.contains("construction disabled")
		and moving_text.contains(moving_label) and moving_text.contains("Manual move"),
		"label=%s detail=%s visible=%s" % [
			moving_label, moving_detail, moving_text.replace("\n", " | ")])
	await _shot("issue50_manual_moving")

	var reached_goal: bool = await _wait_until(func() -> bool:
		return not bool(colonist.get("has_move_target"))
	, 2400)
	_hud.call("refresh_now")
	var final_row: Dictionary = _work_row(CARRIER)
	var final_text: String = str(_hud.call("visible_text"))
	var final_label: String = PlayerTextScript.job_label(final_row)
	var final_detail: String = PlayerTextScript.colonist_detail(final_row)
	var final_card_text: String = str(_hud.call("_colonist_text"))
	_check("issue50_selected_colonist_card_returns_to_idle",
		final_card_text.contains(CARRIER) and final_card_text.contains("Idle")
		and not final_card_text.contains("Manual move"),
		final_card_text.replace("\n", " | "))
	var arrived_at_goal: bool = colonist.call("world_tile") == goal_tile
	_check("issue50_manual_move_returns_to_idle",
		reached_goal and arrived_at_goal and str(final_row.get("state", "")) == "idle"
		and final_label == "Idle" and not final_detail.contains("Manual move")
		and final_text.contains(final_label),
		"reached=%s arrived=%s goal=%s actual=%s label=%s detail=%s row=%s" % [
			str(reached_goal), str(arrived_at_goal), str(goal_tile),
			str(colonist.call("world_tile")), final_label, final_detail, str(final_row)])
	await _shot("issue50_manual_move_idle")


func _find_open_move_tile(start_tile: Vector2i) -> Vector2i:
	_controller.call("debug_set_camera_zoom", 2.0)
	var canvas: Transform2D = get_viewport().get_canvas_transform()
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	for distance in range(6, 13):
		for dy in [-2, -1, 0, 1, 2]:
			var tile: Vector2i = start_tile + Vector2i(distance, dy)
			var screen: Vector2 = canvas * ExplorationScript.tile_center_world(tile)
			if screen.x < 430.0 or screen.x > viewport_size.x - 24.0:
				continue
			if screen.y < 100.0 or screen.y > viewport_size.y - 150.0:
				continue
			var payload: Dictionary = _controller.call("context_actions_at_screen", screen)
			var target: Dictionary = payload.get("target", {}) as Dictionary
			if str(target.get("kind", "")) != "tile":
				continue
			if not bool(target.get("visible", false)) or not bool(target.get("walkable", false)):
				continue
			if not bool(_controller.call("is_tile_walkable", tile)):
				continue
			var path: Dictionary = _controller.call("find_path", start_tile, tile)
			if bool(path.get("ok", false)):
				return tile
	return Vector2i(-1, -1)


func _work_row(colonist_id: String) -> Dictionary:
	for row_v in (_controller.call("work_report") as Array):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == colonist_id:
			return row
	return {}


func _click_mouse_at(point: Vector2, index: MouseButton) -> void:
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = index
		event.pressed = bool(pressed)
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if index == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(event, true)
		await get_tree().process_frame


# ------------------------------------------------------------------- helpers

## The guide memory is user-level UI state, not save data: deleting it is how a
## test asks "what does a player who has never seen this see?".
func _clear_guide_memory() -> void:
	for path in ["user://player_guide_seen.json", "user://player_guide_progress.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _focus(tile: Vector2i, zoom: float = 1.0) -> void:
	_controller.call("debug_move_camera",
		ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", zoom)


## Send real mouse input through the viewport, never call a Button signal.
func _click_at(point: Vector2) -> void:
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = bool(pressed)
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input(event, true)
		await get_tree().process_frame


func _wheel_at(point: Vector2, direction: MouseButton) -> void:
	# A synthetic wheel press with no matching release leaves the viewport's
	# mouse-button state latched, so every later synthetic click is swallowed.
	# Send the complete press/release pair like a real wheel event.
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = direction
		event.pressed = bool(pressed)
		get_viewport().push_input(event, true)
		await get_tree().process_frame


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
	if ok:
		print("[PASS] %s %s" % [name, detail])
	else:
		print("[FAIL] %s %s" % [name, detail])


func _all_checks_ok() -> bool:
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


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false
