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
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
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

	# UX-02B model checks: player speed is a separate runtime multiplier and
	# combines with the existing capture-only scale on the single clock delta.
	_check("player_speed_starts_at_one",
		is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0),
		"new world starts at 1x")
	_check("player_speed_accepts_two_and_three",
		bool(_controller.call("set_player_simulation_speed", 2.0))
			and bool(_controller.call("set_player_simulation_speed", 3.0))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0),
		"supported player speed presets")
	var speed_before_invalid: float = float(_controller.call("player_simulation_speed"))
	_check("player_speed_rejects_unknown_preset",
		not bool(_controller.call("set_player_simulation_speed", 1.5))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), speed_before_invalid),
		"invalid value does not mutate the selected speed")
	var original_capture_scale: float = float(_controller.get("simulation_scale"))
	_controller.set("simulation_scale", 2.0)
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("_advance_simulation", 0.001)
	_check("player_speed_and_capture_scale_share_one_delta",
		is_equal_approx(float(_controller.call("simulation_delta")), 0.006)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"0.001 × capture 2x × player 3x = 0.006 on the authoritative clock")
	_controller.set("simulation_scale", original_capture_scale)
	_controller.call("set_player_simulation_speed", 1.0)

	# New-world adoption clears player controls, but must not overwrite the
	# test/capture multiplier used by existing rest-loop GUI captures.
	_controller.set("simulation_scale", 2.0)
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	var reset_new_world_ok: bool = bool(_controller.call("start_new_world", SLOT))
	_check("new_world_resets_player_time_controls_only",
		reset_new_world_ok
			and not bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"pause off and player speed 1x; capture scale preserved")
	_controller.set("simulation_scale", original_capture_scale)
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
	var pause_rect_under_guide: Rect2 = _hud.call("time_control_button_rect", "pause")
	_check("hud_time_controls_hide_under_first_entry_guide",
		pause_rect_under_guide.size == Vector2.ZERO,
		"the guide owns the screen while it is open")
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
	var time_panel_rect: Rect2 = _hud.call("time_control_panel_rect")
	var pause_rect: Rect2 = _hud.call("time_control_button_rect", "pause")
	var speed_two_rect: Rect2 = _hud.call("time_control_button_rect", "2x")
	var speed_three_rect: Rect2 = _hud.call("time_control_button_rect", "3x")
	_check("hud_management_buttons_are_visible",
		build_rect.size.x > 0.0 and work_rect.size.x > 0.0,
		"Build and Colonists / Work entry points")
	_check("hud_time_controls_are_visible",
		pause_rect.size.x > 0.0 and speed_two_rect.size.x > 0.0
			and speed_three_rect.size.x > 0.0,
		"Pause and 1x/2x/3x buttons are in the player HUD")
	var hint_rect: Rect2 = (_hud.get_node("HintLine") as Control).get_global_rect()
	var ground_rect: Rect2 = (_hud.get_node("GroundLine") as Control).get_global_rect()
	var viewport_rect: Rect2 = get_viewport().get_visible_rect()
	_check("hud_time_controls_fit_viewport",
		time_panel_rect.position.x >= -0.5 and time_panel_rect.position.y >= -0.5
			and time_panel_rect.end.x <= viewport_rect.size.x + 0.5
			and time_panel_rect.end.y <= viewport_rect.size.y + 0.5,
		"time panel=%s viewport=%s" % [str(time_panel_rect), str(viewport_rect.size)])
	_check("hud_time_controls_do_not_overlap_status_lines",
		not time_panel_rect.intersects(hint_rect)
			and not time_panel_rect.intersects(ground_rect),
		"time controls stay above the hint and ground readouts")
	_check("hud_colonist_strip_uses_live_colonists",
		int(_hud.call("colonist_strip_count")) >= 2
			and str(_hud.call("visible_text")).contains("Colonist0")
			and str(_hud.call("visible_text")).contains("Colonist1"),
		"dynamic rows come from the current work report")
	await _shot("04_management_and_colonists")

	if DisplayServer.get_name() != "headless":
		# Pause is an in-game clock state, not SceneTree pause: HUD buttons keep
		# receiving input, and the world timestamp must remain unchanged.
		var zoom_before_time_controls: float = float(_controller.call("camera_zoom"))
		await _wheel_at(pause_rect.get_center(), MOUSE_BUTTON_WHEEL_UP)
		_check("hud_time_control_wheel_does_not_zoom_world",
			is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_time_controls),
			"wheel over time controls is consumed by the UI")
		await _click_at(pause_rect.get_center())
		var paused_world_time: float = float(_controller.call("simulation_time"))
		await _wait_frames(8)
		_check("hud_pause_stops_clock_without_pausing_scene_tree",
			bool(_controller.call("is_simulation_paused"))
				and not get_tree().paused
				and is_equal_approx(float(_controller.call("simulation_time")), paused_world_time),
			"world time is frozen while the HUD remains live")
		_check("hud_pause_button_changes_to_resume",
			str(_hud.call("visible_text")).contains("Resume"),
			"the visible control exposes Resume while paused")
		await _shot("05_time_controls_paused")
		speed_three_rect = _hud.call("time_control_button_rect", "3x")
		await _click_at(speed_three_rect.get_center())
		_check("hud_speed_button_changes_player_rate_while_paused",
			is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0)
				and bool(_controller.call("is_simulation_paused")),
			"speed choice remains editable while paused")
		await _shot("06_time_controls_speed_3x")
		pause_rect = _hud.call("time_control_button_rect", "pause")
		await _click_at(pause_rect.get_center())
		_check("hud_resume_button_resumes_clock",
			not bool(_controller.call("is_simulation_paused"))
				and not get_tree().paused,
			"Resume unpauses only the SimulationClock")
		var resumed_world_time: float = float(_controller.call("simulation_time"))
		await _wait_frames(8)
		_check("hud_resume_advances_world_time",
			float(_controller.call("simulation_time")) > resumed_world_time,
			"world time advances again after Resume")
		speed_two_rect = _hud.call("time_control_button_rect", "2x")
		await _click_at(speed_two_rect.get_center())
		_check("hud_speed_two_button_selects_two_x",
			is_equal_approx(float(_controller.call("player_simulation_speed")), 2.0),
			"2x selected")
		await _click_at(_hud.call("time_control_button_rect", "1x").get_center())
		_check("hud_speed_one_button_restores_one_x",
			is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0),
			"1x selected")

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
		var roster_viewport_rect: Rect2 = get_viewport().get_visible_rect()
		_check("hud_roster_fits_current_viewport",
			roster_rect.position.x >= -0.5 and roster_rect.position.y >= -0.5
				and roster_rect.end.x <= roster_viewport_rect.size.x + 0.5
				and roster_rect.end.y <= roster_viewport_rect.size.y + 0.5,
			"roster=%s viewport=%s" % [str(roster_rect), str(roster_viewport_rect.size)])
		_check("hud_roster_does_not_overlap_management_toolbar",
			not roster_rect.intersects(management_rect),
			"roster=%s toolbar=%s viewport=%s" % [str(roster_rect), str(management_rect), str(viewport_rect.size)])
		_check("hud_colonist_strip_hides_behind_roster",
			not bool((_hud.get_node("ColonistStripPanel") as Control).visible),
			"no overlap with the right-side roster")
		var time_panel_while_roster: Rect2 = _hud.call("time_control_panel_rect")
		_check("hud_time_controls_hide_behind_roster",
			time_panel_while_roster.size == Vector2.ZERO,
			"time panel yields to the roster")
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
	_controller.call("set_simulation_paused", true)
	_hud.call("refresh_now")
	_check("hud_pause_resume_text_localizes_chinese",
		str(_hud.call("visible_text")).contains("继续"),
		"paused control is translated as Resume")
	_controller.call("set_simulation_paused", false)
	_hud.call("refresh_now")
	_check("hud_pause_text_localizes_chinese",
		str(_hud.call("visible_text")).contains("暂停"),
		"running control is translated as Pause")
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
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var loaded_defaults: Dictionary = _controller.call("load_slot", "mvp03c_hud_defaults")
	await _wait_frames(6)
	_check("load_keeps_the_saved_policy",
		int(_controller.call("work_priority_of", CARRIER,
			WorkSettingsScript.JOB_MINING)) == WorkSettingsScript.ENABLED_PRIORITY,
		"a load does not re-seed the scene defaults")
	_check("successful_load_resets_player_time_controls_only",
		bool(loaded_defaults.get("ok", false))
			and not bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"successful load resets player pause/speed; capture scale is preserved")
	_controller.set("simulation_scale", original_capture_scale)

	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var missing_target: Object = WorldSaveScript.new("mvp03c_missing_target")
	var missing_target_path: String = str(missing_target.call("save_path"))
	if FileAccess.file_exists(missing_target_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(missing_target_path))
	var failed_load: Dictionary = _controller.call("load_slot", "mvp03c_missing_target")
	_check("failed_load_preserves_current_player_time_controls",
		not bool(failed_load.get("ok", true))
			and bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"rejected missing target preserves pause, speed and capture scale")
	_controller.call("set_simulation_paused", false)
	_controller.call("set_player_simulation_speed", 1.0)
	_controller.set("simulation_scale", original_capture_scale)

	# A slot switch to an existing but unreadable save is rejected before target
	# adoption. This uses only the isolated user:// profile of the test process.
	var previous_slot_name: String = str(_controller.call("session_slot"))
	var bad_target: Object = WorldSaveScript.new("mvp03c_ux02b_corrupt")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(str(bad_target.call("slot_dir"))))
	var bad_file: FileAccess = FileAccess.open(
		str(bad_target.call("save_path")), FileAccess.WRITE)
	var bad_file_written: bool = bad_file != null
	if bad_file != null:
		bad_file.store_string("{ invalid json")
		bad_file.close()
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var failed_switch: bool = bool(_controller.call(
		"save_slot", "mvp03c_ux02b_corrupt"))
	_check("failed_slot_switch_preserves_current_player_time_controls",
		bad_file_written and not failed_switch
			and str(_controller.call("session_slot")) == previous_slot_name
			and bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"unreadable target rejected before adoption; prior session and clock state remain")
	_controller.call("set_simulation_paused", false)
	_controller.call("set_player_simulation_speed", 1.0)
	_controller.set("simulation_scale", original_capture_scale)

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

	# save_slot() on a new slot is the existing public route through
	# _switch_slot_and_save(); successful adoption must reset only player state.
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var switched_slot_ok: bool = bool(_controller.call("save_slot", "mvp03c_ux02b_switch"))
	_check("successful_slot_switch_resets_player_time_controls_only",
		switched_slot_ok
			and not bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"slot adoption resets pause/speed but preserves capture scale")
	_controller.set("simulation_scale", original_capture_scale)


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
