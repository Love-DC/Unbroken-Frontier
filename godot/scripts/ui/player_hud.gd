extends CanvasLayer

## The player-facing HUD (MVP-03, Issue #32).
##
## This is deliberately a different node from the developer panel in
## `scripts/dev/exploration_hud.gd`. The dev panel prints what the code knows and
## is what every test scene binds to; this one prints what a player needs and
## never shows a frame counter, a path-call count or a chunk-loading number.
##
## Layout: colony line (top left), selected colonist card (bottom left), build
## sites (right), a one-line hint (bottom right), a first-entry guide (centre)
## and an F1 help panel. Everything is built in code so a test can read the text
## without parsing drawn pixels.

const Text = preload("res://scripts/ui/player_text.gd")
const FoodConfig = preload("res://scripts/world/food_config.gd")
const ArchitectMenuScript = preload("res://scripts/world/architect_menu.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")
const MapCanvas = preload("res://scripts/ui/world_map_canvas.gd")
const MapMemory = preload("res://scripts/world/exploration_state.gd")
const UI_THEME = preload("res://resources/themes/unbroken_frontier.tres")

const COMBAT_BUTTON_LABELS: Dictionary = {
	"rally": "Rally all",
	"hold": "Hold position",
	"retreat": "Retreat",
	"release": "Release all tactical orders",
}

const REFRESH_INTERVAL: float = 0.25
const GUIDE_SEEN_PATH: String = "user://player_guide_seen.json"
const GUIDE_PROGRESS_PATH: String = "user://player_guide_progress.json"
const PANEL_BG: Color = Color(0.08, 0.09, 0.10, 0.78)
const PANEL_BORDER: Color = Color(0.55, 0.62, 0.66, 0.55)
const TEXT_COLOR: Color = Color(0.95, 0.93, 0.88)
const DIM_COLOR: Color = Color(0.68, 0.72, 0.74)
const ACCENT_COLOR: Color = Color(0.93, 0.78, 0.38)
const INSPECT_COLUMN_WIDTH: float = 384.0
const INSPECT_COLUMN_MARGIN: float = 16.0

var _controller: Object = null
var _colony_label: Label = null
var _colonist_label: Label = null
var _sites_label: Label = null
var _focus_blueprint_button: Button = null
var _focus_food_bin_button: Button = null
var _hint_label: Label = null
var _ground_label: Label = null
## Issue #70: visible entry points to the existing Architect and Colonists/Work
## panels. These controls hold no game state; button presses delegate to the
## existing controller/HUD methods.
var _combat_panel: PanelContainer = null
var _combat_label: Label = null
var _draft_button: Button = null
var _draft_view: Dictionary = {}
var _management_panel: PanelContainer = null
var _management_build_button: Button = null
var _management_work_button: Button = null
var _map_button: Button = null
var _center_view_button: Button = null
var _map_panel: PanelContainer = null
var _map_canvas: Control = null
var _map_title: Label = null
var _map_legend: Label = null
var _map_home: Button = null
var _map_focus: Button = null
var _map_return: Button = null
var _map_return_position: Variant = null
var _map_pause: Button = null
var _map_close: Button = null
var _map_bound_memory: Object = null
## Player-selected time controls are runtime UI state, not save data.
var _time_controls_panel: PanelContainer = null
var _time_pause_button: Button = null
var _time_speed_buttons: Dictionary = {}
var _time_speed_group: ButtonGroup = null
## Dynamic, horizontally scrollable selection strip; the controller's
## work_report() remains the only source of colonist activity and order.
var _colonist_strip_panel: PanelContainer = null
var _colonist_strip_scroll: ScrollContainer = null
var _deselect_residents: Button = null
var _control_groups_menu: MenuButton = null
var _colonist_strip_rows: HBoxContainer = null
var _colonist_strip_buttons: Dictionary = {}
## UX-01: the inspect target is independent of the command actor. This panel
## never writes world state; every fact comes from the controller's read-only
## inspect_target() projection.
var _inspect_panel: PanelContainer = null
var _inspect_body: Label = null
var _inspect_contents: VBoxContainer = null
var _inspect_cook_button: Button = null
var _inspect_pause_button: Button = null
var _inspect_actions_button: Button = null
var _inspect_action_target: Variant = null
var _inspect_pause_building: String = ""
var _inspect_cook_building: String = ""
var _context_panel: PanelContainer = null
var _context_scroll: ScrollContainer
var _context_anchor := Vector2.ZERO
var _context_view_rect := Rect2()
var _context_left_capture := false
var _context_rows: VBoxContainer = null
var _context_actions: Array = []
var _context_notes: Array = []
var _context_target: Dictionary = {}
var _context_menu_open: bool = false
var _guide_panel: PanelContainer = null
var _help_panel: PanelContainer = null
var _architect_panel: PanelContainer = null
var _architect_menu: VBoxContainer = null
var _architect_placement_box: VBoxContainer = null
var _architect_placement_hint: Label = null
var _architect_batch_button: Button = null
var _architect_categories: HFlowContainer = null
var _architect_scroll: ScrollContainer = null
var _architect_category: String = ""
var _architect_choices: VBoxContainer = null
var _architect_choice_signature: String = ""
## Issue #52: colonist roster and shared work identities.
var _roster_panel: PanelContainer = null
var _roster_open: bool = false
## "colonists" or "identities": which list the digit keys address.
var _roster_focus: String = "colonists"
## Colonist ids ticked for a bulk assignment. Cleared when the panel closes.
var _roster_selection: Array = []
## Highlighted identity in the identity list.
var _roster_cursor: int = 0
## Highlighted colonist in the colonist list. Digits only reach nine of them and
## a real colony can hold far more, so the arrows walk this cursor and Enter
## ticks the colonist it stands on.
var _roster_colonist_cursor: int = 0
## Which job the 0-4 keys edit while the identity list has focus.
var _roster_job_index: int = 0
var _roster_feedback: String = ""
## Issue #52 review M1: a colony holds up to 64 colonists, so the body is a
## scrolling column of one Label per line instead of a single Label. The scroll
## position follows the cursor, otherwise every row past the panel edge would be
## a blind keypress.
var _roster_scroll: ScrollContainer = null
var _roster_rows: VBoxContainer = null
var _roster_contents: VBoxContainer
var _roster_modes: HBoxContainer
var _roster_work_header: VBoxContainer
var _roster_farm_orders: VBoxContainer
var _roster_farm_mode := false
var _roster_row_labels: Array = []
var _shared_work_grid := preload("res://scripts/ui/shared_work_grid.gd").new()
var _work_bind_press: Array = []
var _work_binding := false
var _work_binding_hint: Label
var _roster_row_press: Array = []
var _work_mode: Button
var _work_priority_view: VBoxContainer
var _work_binding_view: VBoxContainer
var _work_target: OptionButton
var _work_target_rows: Array = []
var _work_mouse_scope: Label
var _work_priority_hint: Label
var _roster_shortcut_footer: Label
var _work_mouse_job: Button
var _work_mouse_assign: Button
var _work_mouse_levels: Array[Button] = []
var _farm_order_buttons: Dictionary = {}
var _emergency_forage_button: Button
var _sowing_pause_button: Button
var _sowing_pause_hint: Label
## Line the viewport must reveal, -1 when nothing is pending.
var _roster_reveal_line: int = -1
## Frames left to re-apply that reveal. The container lays rows out after
## `_process` in the same frame, so the first attempt uses last frame's heights.
var _roster_reveal_frames: int = 0
## Focus/cursor/content signature the current reveal was computed for, so a
## plain refresh does not fight a scroll the player made with the wheel.
var _roster_reveal_key: String = ""
var _rename_edit: LineEdit = null
var _renaming: bool = false
var _elapsed: float = 0.0
var _guide_open: bool = false
var _guide_start_button: Button = null
var _guide_skip_mine_button: Button = null
var _guide_build_button: Button = null
var _help_open: bool = false
var _guide_step: int = 0
## F1 from the first-entry guide opens help without consuming the guide: the
## step is held here and restored when the player leaves help again.
var _help_from_guide: bool = false
var _help_return_step: int = 0
## Test-facing: the scene slot the guide key should be remembered under.
var guide_key: String = ""


func _ready() -> void:
	LocaleScript.apply_startup()
	layer = 10
	_colony_label = _make_label(Vector2(16, 12), 15, TEXT_COLOR)
	_colony_label.name = "ColonyLine"
	_colonist_label = _make_label(Vector2(16, 0), 15, TEXT_COLOR)
	_colonist_label.name = "ColonistCard"
	_colonist_label.anchor_top = 1.0
	_colonist_label.anchor_bottom = 1.0
	_colonist_label.offset_left = 16
	_colonist_label.offset_bottom = -52
	_colonist_label.offset_right = 460
	_colonist_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_sites_label = _make_label(Vector2(0, 12), 15, TEXT_COLOR)
	_sites_label.name = "SitesPanel"
	_sites_label.anchor_left = 1.0
	_sites_label.anchor_right = 1.0
	_sites_label.offset_left = -246
	_sites_label.offset_right = -16
	_sites_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_sites_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_sites_label.add_theme_stylebox_override("normal", _status_background())
	_focus_blueprint_button = _management_button("FocusVisibleBlueprint", "Locate blueprint", Vector2(130, 28))
	add_child(_focus_blueprint_button)
	_focus_blueprint_button.anchor_left = 1.0
	_focus_blueprint_button.anchor_right = 1.0
	_focus_blueprint_button.offset_left = -190
	_focus_blueprint_button.offset_right = -16
	_focus_blueprint_button.offset_top = 12
	_focus_blueprint_button.offset_bottom = 44
	_focus_blueprint_button.hide()
	_focus_blueprint_button.pressed.connect(_on_focus_blueprint_pressed)
	_focus_food_bin_button = _management_button("FocusVisibleFoodBin", "Locate food bin", Vector2(130, 28))
	add_child(_focus_food_bin_button)
	_focus_food_bin_button.anchor_left = 1.0
	_focus_food_bin_button.anchor_right = 1.0
	_focus_food_bin_button.offset_left = -190
	_focus_food_bin_button.offset_right = -16
	_focus_food_bin_button.hide()
	_focus_food_bin_button.pressed.connect(_on_focus_food_bin_pressed)
	_hint_label = _make_label(Vector2(0, 0), 13, DIM_COLOR)
	_hint_label.name = "HintLine"
	_hint_label.anchor_top = 1.0
	_hint_label.anchor_bottom = 1.0
	_hint_label.anchor_left = 1.0
	_hint_label.anchor_right = 1.0
	_hint_label.offset_left = -430
	_hint_label.offset_right = -16
	_hint_label.offset_top = -34
	_hint_label.offset_bottom = -12
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hint_label.text = tr("B build   F5 save   F1 help")
	# A ground stack has no sprite yet, so this line is the only thing that tells
	# the player where the wood from a felled tree actually is. It sits directly
	# above the hint line and only appears when the cursor is over a visible pile.
	_ground_label = _make_label(Vector2(0, 0), 14, ACCENT_COLOR)
	_ground_label.name = "GroundLine"
	_ground_label.anchor_top = 1.0
	_ground_label.anchor_bottom = 1.0
	_ground_label.anchor_left = 1.0
	_ground_label.anchor_right = 1.0
	_ground_label.offset_left = -430
	_ground_label.offset_right = -16
	_ground_label.offset_top = -56
	_ground_label.offset_bottom = -36
	_ground_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ground_label.visible = false
	# Inspect panel lives above the colonist card. It is a plain read-out; all
	# state changes still go through controller commands.
	_inspect_panel = _make_panel("InspectPanel")
	_inspect_panel.anchor_left = 0.0
	_inspect_panel.anchor_right = 0.0
	_inspect_panel.anchor_top = 1.0
	_inspect_panel.anchor_bottom = 1.0
	_inspect_panel.offset_left = 16
	# Narrow enough to stay clear of the centre of a 900px-wide window.
	_inspect_panel.offset_right = 400
	_inspect_panel.offset_top = -330
	_inspect_panel.offset_bottom = -58
	_inspect_body = _inspect_panel.get_node("Body") as Label
	_inspect_contents = VBoxContainer.new()
	_inspect_panel.add_child(_inspect_contents)
	_inspect_body.reparent(_inspect_contents, false)
	_inspect_contents.minimum_size_changed.connect(_layout_wrapped_inspect_panel)
	_inspect_cook_button = Button.new()
	_inspect_cook_button.name = "CookOneMeal"
	_inspect_cook_button.text = tr("Cook 1 meal")
	_inspect_cook_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_inspect_cook_button.hide()
	_inspect_cook_button.pressed.connect(_cook_one_from_inspect)
	_inspect_contents.add_child(_inspect_cook_button)
	_inspect_pause_button = Button.new()
	_inspect_pause_button.name = "PauseInspectedProduction"
	_inspect_pause_button.text = tr("Pause production order")
	_inspect_pause_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_inspect_pause_button.hide()
	_inspect_pause_button.pressed.connect(_pause_production_from_inspect)
	_inspect_contents.add_child(_inspect_pause_button)
	# Context menu is a small stack of real Buttons. Its input ownership is
	# handled in _input(), so a click that opens, chooses or cancels it can never
	# fall through to the world underneath.
	_context_panel = _make_panel("ContextMenu")
	# Wheel ticks must not bubble out of the menu to the world camera. The root
	# panel swallows them, so a scroll over a Button cannot zoom the map.
	_context_panel.mouse_force_pass_scroll_events = false
	_context_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_context_scroll = ScrollContainer.new()
	_context_scroll.name = "Scroll"
	_context_scroll.theme = UI_THEME
	_context_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_context_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_context_scroll.scroll_deadzone = 8
	_context_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	_context_scroll.mouse_force_pass_scroll_events = false
	_context_rows = VBoxContainer.new()
	_context_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_context_rows.theme = UI_THEME
	_context_rows.name = "Rows"
	_context_rows.add_theme_constant_override("separation", 4)
	var old_body: Label = _context_panel.get_node_or_null("Body") as Label
	if old_body != null:
		_context_panel.remove_child(old_body)
		old_body.queue_free()
	_context_panel.add_child(_context_scroll)
	_context_scroll.add_child(_context_rows)
	get_viewport().size_changed.connect(_layout_context_menu)
	_guide_panel = _make_panel("FirstEntryGuide")
	var guide_body := _guide_panel.get_node("Body") as Label
	guide_body.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_guide_start_button = _management_button("GuideStartButton", "Start playing", Vector2(140, 36))
	_guide_start_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_guide_start_button.size_flags_vertical = Control.SIZE_SHRINK_END
	_guide_start_button.focus_mode = Control.FOCUS_ALL
	_guide_start_button.pressed.connect(dismiss_guide)
	_guide_panel.add_child(_guide_start_button)
	# The ore lesson is optional. Offer the same action to mouse-only players.
	_guide_skip_mine_button = _management_button("GuideSkipMineButton", "Skip optional mining", Vector2(140, 36))
	_guide_skip_mine_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_guide_skip_mine_button.size_flags_vertical = Control.SIZE_SHRINK_END
	_guide_skip_mine_button.visible = false
	_guide_skip_mine_button.pressed.connect(_skip_guide_step)
	_guide_panel.add_child(_guide_skip_mine_button)
	_guide_build_button = _management_button("GuideBuildButton", "Build", Vector2(140, 36))
	_guide_build_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_guide_build_button.size_flags_vertical = Control.SIZE_SHRINK_END
	_guide_build_button.focus_mode = Control.FOCUS_NONE
	_guide_build_button.visible = false
	_guide_build_button.pressed.connect(_on_guide_build_pressed)
	_guide_panel.add_child(_guide_build_button)
	_guide_panel.visibility_changed.connect(_focus_guide_start.call_deferred)
	_help_panel = _make_panel("HelpPanel")
	# Long camera bindings should wrap instead of growing beyond the window.
	var help_body := _help_panel.get_node("Body") as Label
	help_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help_body.add_theme_constant_override("line_spacing", 3)
	_layout_help_panel()
	get_viewport().size_changed.connect(_layout_help_panel)
	# The build panel sits on the left, clear of the centred guide/help overlay,
	# so the player can read the reason while the red footprint is under the cursor.
	_architect_panel = _make_panel("ArchitectPanel")
	_architect_panel.anchor_left = 0.0
	_architect_panel.anchor_right = 0.0
	_architect_panel.anchor_top = 0.0
	_architect_panel.anchor_bottom = 0.0
	_architect_panel.offset_left = 16
	_architect_panel.offset_right = 430
	_architect_panel.offset_top = 162
	_architect_panel.offset_bottom = 518
	_architect_placement_box = VBoxContainer.new()
	_architect_placement_box.name = "PlacementControls"
	_architect_placement_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_architect_placement_box.visible = false
	_architect_panel.add_child(_architect_placement_box)
	var back := _management_button("ArchitectBack", "Back to building list", Vector2(132, 44))
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.pressed.connect(_on_architect_back_pressed)
	_architect_placement_box.add_child(back)
	_architect_placement_hint = _architect_panel.get_node("Body").duplicate() as Label
	_architect_placement_hint.name = "PlacementHint"
	_architect_placement_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_architect_placement_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_architect_placement_box.add_child(_architect_placement_hint)
	_architect_batch_button = _management_button("MouseBatchPlacement", "Batch placement", Vector2(148, 32))
	_architect_batch_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_architect_batch_button.toggle_mode = true
	_architect_batch_button.pressed.connect(_on_architect_batch_pressed)
	_architect_placement_box.add_child(_architect_batch_button)

	_architect_menu = VBoxContainer.new()
	_architect_menu.name = "Menu"
	_architect_menu.visible = false
	_architect_panel.add_child(_architect_menu)
	_architect_categories = HFlowContainer.new()
	_architect_categories.name = "Categories"
	_architect_menu.add_child(_architect_categories)
	_architect_scroll = ScrollContainer.new()
	_architect_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_architect_scroll.name = "Scroll"
	_architect_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_architect_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_architect_scroll.mouse_force_pass_scroll_events = false
	_architect_scroll.scroll_deadzone = 8
	_architect_scroll.visible = false
	_architect_menu.add_child(_architect_scroll)
	_architect_choices = VBoxContainer.new()
	_architect_choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_architect_choices.name = "Choices"
	_architect_choices.add_theme_constant_override("separation", 4)
	_architect_choices.visible = false
	_architect_scroll.add_child(_architect_choices)
	# The roster is the one panel big enough to need its own placement: it sits on
	# the right so it does not cover the selected colonist card or the build menu.
	_roster_panel = _make_panel("RosterPanel")
	_roster_panel.anchor_left = 1.0
	_roster_panel.anchor_right = 1.0
	_roster_panel.anchor_top = 0.0
	_roster_panel.anchor_bottom = 0.0
	_roster_panel.offset_left = -620
	_roster_panel.offset_right = -16
	_roster_panel.offset_top = 96
	# The panel now reaches the bottom hint line instead of stopping mid-screen:
	# the taller viewport is the cheap half of "a big colony stays readable", the
	# scroll view below it is the half that actually removes the ceiling.
	_roster_panel.offset_bottom = 640
	# Unlike every other panel the roster body is a scroll view, not one Label.
	_attach_roster_scroll(_roster_panel)
	_rename_edit = LineEdit.new()
	_rename_edit.theme = UI_THEME
	_rename_edit.name = "RenameEdit"
	_rename_edit.max_length = 64
	_rename_edit.visible = false
	_rename_edit.position = Vector2(16, 470)
	_rename_edit.size = Vector2(320, 32)
	_rename_edit.text_submitted.connect(_on_rename_submitted)
	add_child(_rename_edit)
	_build_management_controls()
	_build_world_map()
	for readout in [_colony_label, _colonist_label]:
		var backing := StyleBoxFlat.new()
		backing.bg_color = Color(0.055, 0.09, 0.10, 0.89)
		backing.border_color = ACCENT_COLOR
		backing.border_width_left = 3
		backing.set_corner_radius_all(3)
		backing.set_content_margin_all(8)
		backing.content_margin_left = 13
		readout.add_theme_stylebox_override("normal", backing)
		readout.add_theme_constant_override("outline_size", 0)
	_colonist_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for panel in [_colony_label, _management_panel, _colonist_strip_panel, _time_controls_panel]:
		panel.minimum_size_changed.connect(_layout_responsive_panels, CONNECT_DEFERRED)
	if not get_viewport().size_changed.is_connected(_layout_responsive_panels):
		get_viewport().size_changed.connect(_layout_responsive_panels)
	_layout_responsive_panels()
	# Read-outs must never steal a world click. In a small window the inspect
	# card can sit over the tile the player is aiming at; it is a projection,
	# not a modal surface. Only the context menu, roster and rename field own
	# mouse input.
	for passive in [_colony_label, _colonist_label, _sites_label, _hint_label,
			_ground_label, _inspect_panel]:
		_set_mouse_through(passive as Control)
	# The readout stays click-through; only its explicit action takes input.
	_inspect_cook_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_inspect_pause_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_fill_guide()
	_fill_help()
	_help_panel.visible = false


## Build the compact management entry points and dynamic colonist strip.
## They sit below the colony summary, within the 414px left column so the
## existing right-side site summary remains clear at 900px and wider.
func _build_management_controls() -> void:
	_management_panel = _make_panel("ManagementToolbar")
	var management_body: Label = _management_panel.get_node_or_null("Body") as Label
	if management_body != null:
		_management_panel.remove_child(management_body)
		management_body.queue_free()
	_management_panel.anchor_left = 0.0
	_management_panel.anchor_right = 0.0
	_management_panel.anchor_top = 0.0
	_management_panel.anchor_bottom = 0.0
	_management_panel.offset_left = 16
	_management_panel.offset_right = 356
	_management_panel.offset_top = 42
	_management_panel.offset_bottom = 84
	_set_compact_panel_style(_management_panel)
	_management_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_management_panel.mouse_force_pass_scroll_events = false
	var management_row: HBoxContainer = HBoxContainer.new()
	management_row.name = "Buttons"
	management_row.theme = UI_THEME
	management_row.add_theme_constant_override("separation", 8)
	management_row.mouse_filter = Control.MOUSE_FILTER_STOP
	_management_panel.add_child(management_row)

	_management_build_button = _management_button("BuildButton", "Build", Vector2(88, 32))
	_management_build_button.pressed.connect(_on_management_build_pressed)
	management_row.add_child(_management_build_button)
	_management_work_button = _management_button(
		"ColonistsWorkButton", "Colonists / Work", Vector2(146, 32))
	_management_work_button.pressed.connect(_on_management_work_pressed)
	management_row.add_child(_management_work_button)
	_map_button = _management_button("MapButton", "Map", Vector2(58, 32))
	_map_button.pressed.connect(toggle_world_map)
	management_row.add_child(_map_button)
	_center_view_button = _management_button("CenterViewButton", "Center view", Vector2(82, 32))
	_center_view_button.pressed.connect(_on_center_view_pressed)
	management_row.add_child(_center_view_button)

	_colonist_strip_panel = _make_panel("ColonistStripPanel")
	var strip_body: Label = _colonist_strip_panel.get_node_or_null("Body") as Label
	if strip_body != null:
		_colonist_strip_panel.remove_child(strip_body)
		strip_body.queue_free()
	_colonist_strip_panel.anchor_left = 0.0
	_colonist_strip_panel.anchor_right = 0.0
	_colonist_strip_panel.anchor_top = 0.0
	_colonist_strip_panel.anchor_bottom = 0.0
	_colonist_strip_panel.offset_left = 16
	_colonist_strip_panel.offset_right = 430
	_colonist_strip_panel.offset_top = 84
	_colonist_strip_panel.offset_bottom = 156
	_set_compact_panel_style(_colonist_strip_panel, 4)
	_colonist_strip_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_colonist_strip_panel.mouse_force_pass_scroll_events = false
	_colonist_strip_scroll = ScrollContainer.new()
	_colonist_strip_scroll.name = "Scroll"
	_colonist_strip_scroll.theme = UI_THEME
	_colonist_strip_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_colonist_strip_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_colonist_strip_scroll.mouse_force_pass_scroll_events = false
	_colonist_strip_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	var strip_line := HBoxContainer.new()
	strip_line.name = "ResidentActions"
	# ScrollContainer does not contribute its children's 46px portrait height
	# to VBox minimum size. Keep the original resident row fully clickable.
	strip_line.custom_minimum_size.y = 46
	strip_line.size_flags_vertical = Control.SIZE_EXPAND_FILL
	strip_line.add_theme_constant_override("separation", 6)
	var strip_column := VBoxContainer.new()
	strip_column.add_theme_constant_override("separation", 3)
	_colonist_strip_panel.add_child(strip_column)
	strip_column.add_child(strip_line)
	_colonist_strip_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip_line.add_child(_colonist_strip_scroll)
	_deselect_residents = _management_button("DeselectResidentsButton", "Deselect", Vector2(80, 32))
	_deselect_residents.size_flags_horizontal = Control.SIZE_SHRINK_END
	_deselect_residents.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_deselect_residents.add_theme_font_size_override("font_size", 14)
	_deselect_residents.pressed.connect(_on_deselect_residents_pressed)
	strip_line.add_child(_deselect_residents)
	# Keep this click target out of the inspection readout. In a short
	# landscape viewport the readout can sit under the combat toolbar.
	_inspect_actions_button = _management_button("InspectActions", "Target actions", Vector2(112, 44))
	_inspect_actions_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_inspect_actions_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_inspect_actions_button.hide()
	_inspect_actions_button.pressed.connect(_open_inspection_actions)
	strip_line.add_child(_inspect_actions_button)
	_colonist_strip_rows = HBoxContainer.new()
	_colonist_strip_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_colonist_strip_rows.name = "Rows"
	_colonist_strip_rows.theme = UI_THEME
	_colonist_strip_rows.add_theme_constant_override("separation", 6)
	_colonist_strip_rows.mouse_filter = Control.MOUSE_FILTER_PASS
	_colonist_strip_scroll.add_child(_colonist_strip_rows)
	_control_groups_menu = MenuButton.new()
	_control_groups_menu.name = "ControlGroupsMenu"
	_control_groups_menu.theme = UI_THEME
	# The full-size theme adds 12px padding on each side of a button.
	# This auxiliary row uses compact vertical padding without changing it globally.
	for style_name: StringName in [&"normal", &"hover", &"pressed", &"disabled", &"focus"]:
		var compact := _control_groups_menu.get_theme_stylebox(style_name).duplicate() as StyleBox
		compact.set_content_margin(SIDE_TOP, 3.0)
		compact.set_content_margin(SIDE_BOTTOM, 3.0)
		_control_groups_menu.add_theme_stylebox_override(style_name, compact)
	_control_groups_menu.get_popup().theme = UI_THEME
	_control_groups_menu.add_theme_font_size_override("font_size", 14)
	_control_groups_menu.custom_minimum_size.y = 22
	_control_groups_menu.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_control_groups_menu.focus_mode = Control.FOCUS_NONE
	_control_groups_menu.mouse_filter = Control.MOUSE_FILTER_STOP
	_control_groups_menu.about_to_popup.connect(_fill_control_groups_menu)
	_control_groups_menu.get_popup().id_pressed.connect(_on_control_group_chosen)
	_control_groups_menu.hide()
	strip_column.add_child(_control_groups_menu)
	_build_time_controls()
	_build_combat_controls()


## Compact player controls. These buttons stay active while the world clock is paused.
func _build_combat_controls() -> void:
	_combat_panel = _make_panel("CombatToolbar")
	var body: Label = _combat_panel.get_node_or_null("Body") as Label
	if body != null:
		_combat_panel.remove_child(body)
		body.queue_free()
	_combat_panel.anchor_left = 0.0
	_combat_panel.anchor_right = 0.0
	_combat_panel.anchor_top = 0.0
	_combat_panel.anchor_bottom = 0.0
	_combat_panel.offset_left = 16
	_combat_panel.offset_right = 430
	_combat_panel.offset_top = 160
	_combat_panel.offset_bottom = 220
	_set_compact_panel_style(_combat_panel, 4)
	_combat_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_combat_panel.mouse_force_pass_scroll_events = false
	var column := VBoxContainer.new()
	column.theme = UI_THEME
	_combat_panel.add_child(column)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	column.add_child(row)
	for mode: String in COMBAT_BUTTON_LABELS:
		var button: Button = _management_button("Combat_" + mode, COMBAT_BUTTON_LABELS[mode], Vector2(76, 26))
		if mode == "release":
			button.tooltip_text = tr("Ends tactical orders for the whole colony. Does not cancel priority work.")
		button.pressed.connect(_on_combat_button.bind(mode))
		row.add_child(button)
	var status_row := HBoxContainer.new()
	column.add_child(status_row)
	_draft_button = _management_button("DraftButton", "Draft", Vector2(106, 44))
	_draft_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_draft_button.pressed.connect(_on_draft_pressed)
	status_row.add_child(_draft_button)
	_combat_label = Label.new()
	_combat_label.add_theme_font_size_override("font_size", 12)
	_combat_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_combat_label.clip_text = true
	status_row.add_child(_combat_label)


func _on_combat_button(mode: String) -> void:
	if _controller == null:
		return
	if mode == "release":
		_controller.call("release_combat_orders")
	else:
		_controller.call("prepare_combat_position", mode)
	_refresh()


func _on_draft_pressed() -> void:
	if _controller != null and _draft_button.is_visible_in_tree() and not _draft_button.disabled:
		_controller.call("toggle_selected_draft", str(_draft_view.get("id", "")), bool(_draft_view.get("drafted", false)))
		_refresh()


func _refresh_combat_controls() -> void:
	if _combat_panel == null or _controller == null:
		return
	_combat_panel.visible = not (_context_menu_open or _guide_open or _help_open or _renaming or _roster_open or _architect_panel.visible)
	if not _combat_panel.visible:
		return
	var id: String = str(_controller.call("selected_colonist_id"))
	var mode: String = str(_controller.call("combat_mode", id))
	var pending: String = str(_controller.call("combat_pending"))
	_draft_view = _controller.call("selected_draft_status") if _controller.has_method("selected_draft_status") else {}
	_draft_button.disabled = not bool(_draft_view.get("available", false)) or not pending.is_empty()
	_draft_button.text = tr("Undraft") if bool(_draft_view.get("drafted", false)) else tr("Draft")
	if pending != "":
		_combat_label.text = tr("%s: right-click visible ground · Esc cancels") % tr(COMBAT_BUTTON_LABELS.get(pending, pending))
	elif mode == "draft":
		_combat_label.text = tr("Drafted · manual orders only")
	elif mode != "":
		_combat_label.text = tr("Combat: %s") % tr(mode)
	else:
		_combat_label.text = tr("Right-click a monster to attack")


## A full viewport modal avoids stacking another permanently visible panel.
func _build_world_map() -> void:
	_map_panel = PanelContainer.new()
	_map_panel.name = "WorldMap"
	_map_panel.theme = UI_THEME
	_map_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_map_panel.mouse_force_pass_scroll_events = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#172126")
	style.set_content_margin_all(12)
	_map_panel.add_theme_stylebox_override("panel", style)
	add_child(_map_panel)
	_map_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_STOP
	_map_panel.add_child(column)
	_map_title = Label.new()
	_map_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_map_title)
	_map_canvas = MapCanvas.new()
	_map_canvas.name = "MapCanvas"
	_map_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_canvas.connect("jump_requested", _jump_from_map)
	column.add_child(_map_canvas)
	_map_legend = Label.new()
	_map_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_legend.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_map_legend)
	var row := HFlowContainer.new()
	column.add_child(row)
	_map_home = _management_button("MapHome", "Starting land", Vector2(0, 36))
	_map_home.pressed.connect(_jump_from_map.bind(Vector2i.ZERO))
	row.add_child(_map_home)
	_map_focus = _management_button("MapFocus", "Selected colonist", Vector2(0, 36))
	_map_focus.pressed.connect(_focus_from_map)
	row.add_child(_map_focus)
	_map_return = _management_button("MapReturn", "Return to previous view", Vector2(0, 36))
	_map_return.pressed.connect(_return_from_map)
	_map_return.hide()
	row.add_child(_map_return)
	_map_pause = _management_button("MapPause", "Pause", Vector2(0, 36))
	_map_pause.pressed.connect(_on_time_pause_pressed)
	row.add_child(_map_pause)
	_map_close = _management_button("MapClose", "Close map", Vector2(0, 36))
	_map_close.pressed.connect(close_world_map)
	row.add_child(_map_close)
	_map_panel.hide()


func world_map_open() -> bool:
	return is_instance_valid(_map_panel) and _map_panel.visible


func toggle_world_map() -> void:
	if world_map_open():
		close_world_map()
		return
	if _controller == null or not _controller.has_method("map_memory"):
		return
	if _guide_open or _help_open or _roster_open or _renaming or _context_menu_open:
		return
	var status: Dictionary = _controller.call("architect_status")
	if bool(status.get("active", false)) or str(_controller.call("combat_pending")) != "":
		return
	_map_bound_memory = _controller.call("map_memory")
	if _map_bound_memory == null:
		return
	_map_canvas.call("bind_memory", _map_bound_memory, MapMemory.world_pos_to_tile(_controller.call("camera_position")))
	_map_panel.show()
	_refresh_world_map()


func close_world_map() -> void:
	if not is_instance_valid(_map_panel):
		return
	_map_panel.hide()
	_map_bound_memory = null
	_map_canvas.call("unbind_memory")


func _refresh_world_map() -> void:
	if not world_map_open():
		return
	if _controller == null or _controller.call("map_memory") != _map_bound_memory:
		close_world_map()
		return
	var paused: bool = bool(_controller.call("is_simulation_paused"))
	_map_title.text = tr("Exploration map - time paused") if paused else tr("Exploration map - time continues")
	_map_pause.text = tr("Resume") if paused else tr("Pause")
	_map_pause.disabled = _controller.has_method("actor_location_restore_pending") \
		and bool(_controller.call("actor_location_restore_pending"))
	_map_legend.text = tr("Dark: last seen | Purple: corruption | Pink: iron | Orange: copper | Gold: start | Cyan: colonists | White: camera") + "\n" + tr("Wheel: zoom | Right drag: pan | Click known land: visit")
	_map_home.text = tr("Starting land")
	_map_return.text = tr("Return to previous view")
	_map_return.visible = _map_return_is_explored()
	var selection: Array = _controller.call("selected_colonist_ids")
	_map_focus.text = tr("Center selected group") if selection.size() > 1 else tr("Selected colonist")
	_map_close.text = tr("Close map")
	_map_focus.disabled = selection.is_empty()
	var positions: Array = _controller.call("colonist_positions")
	var ids: Array = _controller.call("colonist_ids")
	var markers: Array[Vector2i] = []
	for i in mini(positions.size(), ids.size()):
		var health: Dictionary = _controller.call("health_state", str(ids[i]))
		if bool(health.get("alive", false)):
			markers.append(MapMemory.world_pos_to_tile(positions[i]))
	_map_canvas.call("set_markers", MapMemory.world_pos_to_tile(_controller.call("camera_position")), markers)


func _jump_from_map(tile: Vector2i) -> void:
	if not world_map_open() or _controller == null:
		return
	if _controller.call("map_memory") != _map_bound_memory:
		close_world_map()
		return
	if not bool(_map_canvas.call("is_jump_allowed", tile)):
		return
	var previous: Vector2 = _controller.call("camera_position")
	_pan_to_map_tile(tile)
	var current: Vector2 = _controller.call("camera_position")
	if not current.is_equal_approx(previous):
		_map_return_position = previous if bool(_map_canvas.call("is_jump_allowed",
				MapMemory.world_pos_to_tile(previous))) else null
	close_world_map()


func _map_return_is_explored() -> bool:
	return _map_return_position is Vector2 and bool(_map_canvas.call("is_jump_allowed",
			MapMemory.world_pos_to_tile(_map_return_position)))


func clear_map_return_view() -> void:
	_map_return_position = null
	if is_instance_valid(_map_return):
		_map_return.hide()


func _return_from_map() -> void:
	if not world_map_open() or _controller == null:
		return
	if _controller.call("map_memory") != _map_bound_memory:
		clear_map_return_view()
		close_world_map()
		return
	if not _map_return_is_explored():
		clear_map_return_view()
		return
	var previous: Vector2 = _map_return_position
	var current: Vector2 = _controller.call("camera_position")
	# Same normal clamp as a map visit, preserving the original sub-tile view.
	_controller.call("pan_camera", previous - current)
	clear_map_return_view()
	close_world_map()


func _pan_to_map_tile(tile: Vector2i) -> void:
	var target: Vector2 = MapMemory.tile_center_world(tile)
	var previous: Vector2 = _controller.call("camera_position")
	_controller.call("pan_camera", target - previous)


func _can_center_on_starting_land() -> bool:
	if _controller == null or not _controller.has_method("map_memory"):
		return false
	var memory: Object = _controller.call("map_memory")
	return memory != null and bool(memory.call("is_explored", Vector2i.ZERO))


func _refresh_center_view_button(blocked: bool) -> void:
	var selection: Array = _controller.call("selected_colonist_ids")
	var can_focus := not selection.is_empty()
	var restoring: bool = _controller.has_method("actor_location_restore_pending") \
		and bool(_controller.call("actor_location_restore_pending"))
	_center_view_button.disabled = blocked or restoring or (not can_focus and not _can_center_on_starting_land())
	var focus_label := tr("Center selected group") if selection.size() > 1 else tr("Selected colonist")
	_center_view_button.tooltip_text = "%s (%s)" % [focus_label, Text._shortcut("focus_selected_colonist", "F")] \
		if can_focus else tr("Starting land")


func _on_focus_blueprint_pressed() -> void:
	if not _focus_blueprint_button.is_visible_in_tree() or _context_menu_open or _guide_open \
			or _help_open or _renaming or _roster_open or world_map_open():
		return
	_controller.call("focus_first_visible_blueprint")


func _on_focus_food_bin_pressed() -> void:
	if not _focus_food_bin_button.is_visible_in_tree() or _context_menu_open or _guide_open \
			or _help_open or _renaming or _roster_open or world_map_open():
		return
	_controller.call("focus_visible_food_bin")


func _on_center_view_pressed() -> void:
	if _controller == null or _center_view_button.disabled or world_map_open():
		return
	var selection: Array = _controller.call("selected_colonist_ids")
	if not selection.is_empty():
		_controller.call("focus_selected")
	elif _can_center_on_starting_land():
		_pan_to_map_tile(Vector2i.ZERO)


func _focus_from_map() -> void:
	if world_map_open() and _controller != null and bool(_controller.call("focus_selected")):
		close_world_map()


func _build_time_controls() -> void:
	_time_controls_panel = _make_panel("TimeControls")
	var body: Label = _time_controls_panel.get_node_or_null("Body") as Label
	if body != null:
		_time_controls_panel.remove_child(body)
		body.queue_free()
	_time_controls_panel.anchor_left = 1.0
	_time_controls_panel.anchor_right = 1.0
	_time_controls_panel.anchor_top = 1.0
	_time_controls_panel.anchor_bottom = 1.0
	_time_controls_panel.offset_left = -276.0
	_time_controls_panel.offset_right = -16.0
	_time_controls_panel.offset_top = -104.0
	_time_controls_panel.offset_bottom = -62.0
	_set_compact_panel_style(_time_controls_panel, 4)
	_time_controls_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_time_controls_panel.mouse_force_pass_scroll_events = false
	_time_controls_panel.visible = false

	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Buttons"
	row.theme = UI_THEME
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	_time_controls_panel.add_child(row)

	_time_pause_button = _management_button("PauseButton", "Pause", Vector2(76, 32))
	_time_pause_button.pressed.connect(_on_time_pause_pressed)
	row.add_child(_time_pause_button)

	_time_speed_group = ButtonGroup.new()
	for speed in [1.0, 2.0, 3.0]:
		var speed_label: String = "%dx" % int(speed)
		var speed_button: Button = _management_button(
			"Speed%sButton" % int(speed), speed_label, Vector2(42, 32))
		# Numeric multipliers must not pick up an unrelated template translation.
		speed_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		speed_button.text = speed_label
		speed_button.toggle_mode = true
		speed_button.button_group = _time_speed_group
		speed_button.set_meta("simulation_speed", float(speed))
		speed_button.tooltip_text = tr("Simulation speed")
		speed_button.pressed.connect(_on_time_speed_pressed.bind(float(speed)))
		_time_speed_buttons[speed_label] = speed_button
		row.add_child(speed_button)

	# Full pause/save menu is separate from the colony's simulation clock.
	var pause_menu := get_parent().get_node_or_null("PauseMenuController")
	if pause_menu != null and pause_menu.has_method("pause"):
		var menu_button := _management_button("GameMenuButton", "Game menu", Vector2(92, 44))
		# Keep the source key so Godot retranslates it after a locale change.
		menu_button.text = "Game menu"
		menu_button.pressed.connect(Callable(pause_menu, &"pause"))
		row.add_child(menu_button)


func _time_pause_allowed() -> bool:
	return _controller != null and _controller.has_method("set_simulation_paused") \
		and (not _controller.has_method("can_toggle_simulation_pause") \
			or bool(_controller.call("can_toggle_simulation_pause")))


func _on_time_pause_pressed() -> void:
	if not _time_pause_allowed():
		return
	var paused: bool = bool(_controller.call("is_simulation_paused"))
	_controller.call("set_simulation_paused", not paused)
	refresh_now()


func _on_time_speed_pressed(speed: float) -> void:
	if _controller == null or not _controller.has_method("set_player_simulation_speed"):
		return
	_controller.call("set_player_simulation_speed", speed)
	refresh_now()


func _refresh_time_controls() -> void:
	if _time_controls_panel == null:
		return
	if _controller == null:
		_time_controls_panel.visible = false
		return
	var modal_open: bool = _context_menu_open or _guide_open or _help_open \
		or _renaming or _roster_open
	_time_controls_panel.visible = not modal_open
	if _time_controls_panel.visible:
		_layout_responsive_panels()
	# During cold restoration the controller intentionally refuses world input.
	var restore_pending: bool = _controller.has_method("actor_location_restore_pending") \
		and bool(_controller.call("actor_location_restore_pending"))
	_time_pause_button.disabled = restore_pending or not _time_pause_allowed()
	_time_pause_button.tooltip_text = Text._shortcut("toggle_simulation_pause", "Space")
	var paused: bool = bool(_controller.call("is_simulation_paused"))
	_time_pause_button.text = tr("Resume") if paused else tr("Pause")
	var speed: float = float(_controller.call("player_simulation_speed"))
	for speed_label in _time_speed_buttons.keys():
		var button: Button = _time_speed_buttons[speed_label] as Button
		var button_speed: float = float(button.get_meta("simulation_speed", 1.0))
		button.disabled = restore_pending
		button.button_pressed = is_equal_approx(speed, button_speed)
		button.tooltip_text = tr("Simulation speed")


func time_control_button_rect(which: String) -> Rect2:
	if _time_controls_panel == null or not _time_controls_panel.visible:
		return Rect2()
	var button: Button = _time_pause_button if which == "pause" else _time_speed_buttons.get(which) as Button
	return button.get_global_rect() if button != null and button.visible else Rect2()


## Keep the right-side roster inside small desktop viewports. The content is
## already scrollable, so shrinking its viewport is enough; no new layout
## framework or alternate roster implementation is needed.
func _layout_responsive_panels() -> void:
	if not is_instance_valid(_roster_panel):
		return
	var view_size: Vector2 = get_viewport().get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return
	var roster_width: float = minf(604.0, maxf(240.0, view_size.x - 32.0))
	_roster_panel.offset_left = -roster_width - 16.0
	_roster_panel.offset_right = -16.0
	_roster_panel.offset_bottom = maxf(216.0, minf(640.0, view_size.y - 16.0))
	_layout_roster_mode(view_size.y < 520.0)
	# Use the theme's measured heights, including translated button labels,
	# before positioning the next panel. Fixed offsets clipped the second
	# summary line and covered the bottom of the management buttons.
	var right := minf(430.0, view_size.x - 16.0)
	_colony_label.offset_right = right
	_colony_label.offset_bottom = _colony_label.offset_top + _colony_label.get_combined_minimum_size().y
	_colonist_label.offset_right = right
	var top := _colony_label.offset_bottom + 6.0
	for panel: PanelContainer in [_management_panel, _colonist_strip_panel]:
		if panel == null:
			continue
		panel.offset_right = right
		panel.offset_top = top
		var minimum_height := 72.0 if panel == _colonist_strip_panel else 42.0
		panel.offset_bottom = top + maxf(minimum_height, panel.get_combined_minimum_size().y)
		top = panel.offset_bottom + 6.0
		if panel == _management_panel:
			_roster_panel.offset_top = maxf(96.0, panel.offset_bottom + 8.0)
	# Combat and Architect are mutually exclusive and share the next slot.
	# Do not anchor combat to a fixed y: translated summary rows and the
	# measured colonist strip can extend past its former 160px start.
	if is_instance_valid(_combat_panel):
		_combat_panel.offset_right = right
		_combat_panel.offset_top = top
		_combat_panel.offset_bottom = top + maxf(60.0, _combat_panel.get_combined_minimum_size().y)
	if is_instance_valid(_architect_panel):
		_architect_panel.offset_right = right
		_architect_panel.offset_top = top
		_architect_panel.offset_bottom = minf(518.0, view_size.y - 16.0)
	if is_instance_valid(_time_controls_panel):
		# Anchor from measured button width so every speed preset stays clickable.
		# Keep this panel above the ground/hint status band at compact resolutions.
		var minimum: Vector2 = _time_controls_panel.get_combined_minimum_size()
		var panel_width: float = maxf(minimum.x, 260.0)
		var panel_height: float = maxf(minimum.y, 42.0)
		var status_top: float = view_size.y - 56.0
		var bottom: float = minf(view_size.y - 16.0, status_top - 6.0)
		_time_controls_panel.offset_right = -16.0
		_time_controls_panel.offset_left = -16.0 - minf(panel_width, maxf(120.0, view_size.x - 32.0))
		_time_controls_panel.offset_bottom = bottom - view_size.y
		_time_controls_panel.offset_top = bottom - panel_height - view_size.y


func _set_compact_panel_style(panel: PanelContainer, margin: int = 5) -> void:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.border_color = PANEL_BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(margin)
	panel.add_theme_stylebox_override("panel", style)


func _management_button(node_name: String, label: String, minimum: Vector2) -> Button:
	var button: Button = Button.new()
	button.theme = UI_THEME
	button.name = node_name
	button.text = tr(label)
	button.custom_minimum_size = minimum
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 16)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	return button


func _refresh_management_controls() -> void:
	if _management_panel == null or _colonist_strip_panel == null:
		return
	if _controller == null:
		_management_panel.visible = false
		_colonist_strip_panel.visible = false
		if _time_controls_panel != null:
			_time_controls_panel.visible = false
		return
	_management_build_button.text = tr("Build")
	_management_work_button.text = tr("Colonists / Work")
	_map_button.text = tr("Map")
	_map_button.tooltip_text = Text._shortcut("toggle_world_map", "M")
	_center_view_button.text = tr("Center view")
	var modal_open: bool = _context_menu_open or _guide_open or _help_open or _renaming
	_management_panel.visible = not modal_open
	_refresh_center_view_button(modal_open or _roster_open or world_map_open())
	if modal_open or _roster_open:
		# The modal (including the full Work roster) owns the interface.
		# Keep time controls current, but rebuild strip rows only when shown.
		_colonist_strip_panel.visible = false
		_refresh_time_controls()
		return

	_control_groups_menu.text = tr("Control groups")
	_control_groups_menu.visible = _controller.has_method("session_control_group_options") \
		and not (_controller.call("session_control_group_options") as Array).is_empty()
	var selection: Array = _controller.call("selected_colonist_ids")
	var queue_status: Dictionary = _controller.call("selected_group_walk_queue_counts") \
		if _controller.has_method("selected_group_walk_queue_counts") else {}
	var queue_counts: Dictionary = queue_status.get("counts", {})
	var queue_capacity := int(queue_status.get("capacity", 0))
	_deselect_residents.text = tr("Deselect")
	_deselect_residents.tooltip_text = tr("Clear resident selection without stopping orders")
	_deselect_residents.disabled = selection.is_empty() or not _controller.has_method("clear_resident_selection") \
		or (_controller.has_method("actor_location_restore_pending") \
			and bool(_controller.call("actor_location_restore_pending")))
	var rows: Array = _controller.call("work_report") as Array
	var present: Dictionary = {}
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		var colonist_id: String = str(row.get("id", ""))
		if colonist_id == "":
			continue
		present[colonist_id] = true
		var button: Button = _colonist_strip_buttons.get(colonist_id) as Button
		if button == null:
			button = Button.new()
			button.theme = UI_THEME
			button.name = "ColonistButton%d" % button.get_instance_id()
			button.toggle_mode = true
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.custom_minimum_size = Vector2(136, 46)
			button.clip_text = true
			button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			button.add_theme_font_size_override("font_size", 12)
			button.focus_mode = Control.FOCUS_NONE
			button.mouse_filter = Control.MOUSE_FILTER_STOP
			button.pressed.connect(_on_colonist_strip_button_pressed.bind(button))
			button.gui_input.connect(_on_colonist_strip_button_input.bind(button))
			_colonist_strip_buttons[colonist_id] = button
			_colonist_strip_rows.add_child(button)
		var display_row: Dictionary = row.duplicate(true)
		var building_id: String = str(display_row.get("building", ""))
		var building: Dictionary = _controller.call("building_record", building_id) \
			if building_id != "" and _controller.has_method("building_record") else {}
		display_row["building_type"] = str(building.get("type", ""))
		var activity: String = Text.job_label(display_row)
		var resident_name := str(row.get("display_name", colonist_id))
		var queue_hint := ""
		var pending := -1
		if queue_counts.has(colonist_id):
			pending = int(queue_counts[colonist_id])
			queue_hint = tr("Waypoints %d/%d") % [pending, queue_capacity]
		var status_line := activity if queue_hint.is_empty() else "%s · %s" % [queue_hint, activity]
		var button_text: String = "%s\n%s" % [resident_name, status_line]
		if button.text != button_text:
			button.text = button_text
		var identity := resident_name if resident_name == colonist_id else "%s (%s)" % [resident_name, colonist_id]
		button.tooltip_text = "%s — %s" % [identity, activity]
		if not queue_hint.is_empty():
			button.tooltip_text += "\n" + queue_hint + " — " + tr("Waiting waypoints; current move not counted")
			if pending == queue_capacity:
				button.tooltip_text += "\n" + tr("Movement queue is full")
		if str(row.get("state", "")) != "dead":
			button.tooltip_text += "\n" + tr("Shift-click: add or remove from selection")
			button.tooltip_text += "\n" + tr("Double-click: focus colonist")
		button.set_meta("colonist_id", colonist_id)
		button.set_meta("colonist_index", int(row.get("index", -1)))
		var should_be_pressed: bool = selection.has(colonist_id)
		if button.button_pressed != should_be_pressed:
			button.button_pressed = should_be_pressed

	for id_v in _colonist_strip_buttons.keys().duplicate():
		var colonist_id: String = str(id_v)
		if present.has(colonist_id):
			continue
		var stale: Button = _colonist_strip_buttons[colonist_id] as Button
		_colonist_strip_rows.remove_child(stale)
		stale.queue_free()
		_colonist_strip_buttons.erase(colonist_id)

	_colonist_strip_panel.visible = not rows.is_empty()
	_refresh_time_controls()


func _on_guide_build_pressed() -> void:
	if _guide_open and _guide_is_blueprint_step() and not _architect_panel.visible:
		_on_management_build_pressed()


func _guide_is_blueprint_step() -> bool:
	return Text.guide_action(_guide_step) == "blueprint"


func _on_management_build_pressed() -> void:
	if _controller == null or not _controller.has_method("toggle_architect"):
		return
	if _roster_open:
		close_roster()
	_controller.call("toggle_architect")
	refresh_now()


func _on_management_work_pressed() -> void:
	if _controller == null:
		return
	if not _roster_open and _controller.has_method("architect_status"):
		var status: Dictionary = _controller.call("architect_status") as Dictionary
		if bool(status.get("active", false)) and _controller.has_method("toggle_architect"):
			_controller.call("toggle_architect")
	toggle_roster()
	refresh_now()


func _fill_control_groups_menu() -> void:
	var popup := _control_groups_menu.get_popup()
	popup.clear()
	if _controller == null or not _controller.has_method("session_control_group_options"):
		return
	var groups: Array = _controller.call("session_control_group_options")
	for row: Dictionary in groups:
		var slot := int(row["slot"])
		popup.add_item(tr("Group %d (%d living)") % [slot, int(row["living"])], slot)


func _on_control_group_chosen(slot: int) -> void:
	if _controller == null or not _control_groups_menu.is_visible_in_tree() \
			or _roster_open or _renaming or _context_menu_open or not _controller.has_method("recall_session_control_group"):
		return
	_controller.call("recall_session_control_group", slot)
	refresh_now()


func _on_deselect_residents_pressed() -> void:
	if _controller == null or _deselect_residents.disabled or not _controller.has_method("clear_resident_selection"):
		return
	_controller.call("clear_resident_selection")
	refresh_now()


func _on_colonist_strip_button_pressed(button: Button) -> void:
	if _controller == null or button == null:
		return
	var colonist_id: String = str(button.get_meta("colonist_id", ""))
	var additive := bool(button.get_meta("shift_selection_press", false))
	button.set_meta("shift_selection_press", false)
	if additive:
		_controller.call("toggle_selected_colonist", colonist_id)
		refresh_now()
		return
	var ids: Array = _controller.call("colonist_ids") as Array
	var colonist_index: int = ids.find(colonist_id)
	if colonist_index < 0:
		refresh_now()
		return
	# A second button release on the same sole selection must not issue
	# another select action; a regular click on a selected member still reduces a group.
	var selected: Array = _controller.call("selected_colonist_ids")
	if selected == [colonist_id] and str(_controller.call("selected_colonist_id")) == colonist_id:
		# The button can toggle itself before pressed; follow the actual selection.
		refresh_now()
		return
	_controller.call("select_colonist", colonist_index)
	refresh_now()


func _on_colonist_strip_button_input(event: InputEvent, button: Button) -> void:
	if _controller == null or not is_instance_valid(button) or button.disabled or not button.is_visible_in_tree():
		return
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if not (_context_menu_open or _guide_open or _help_open or _roster_open or _renaming or world_map_open()) \
				and _controller.has_method("movement_portrait_context"):
			var resident := str(button.get_meta("colonist_id", ""))
			var payload: Dictionary = _controller.call("movement_portrait_context", resident)
			if not payload.is_empty():
				button.accept_event()
				open_context_menu(payload, button.get_global_rect().get_center())
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	# BaseButton emits pressed on release. Keep the modifier from this press
	# so releasing Shift before the mouse cannot collapse a group.
	button.set_meta("shift_selection_press", event.shift_pressed)
	if event.shift_pressed or not event.double_click:
		return
	var id: String = str(button.get_meta("colonist_id", ""))
	# Only focus the same living, sole selection made by the first click.
	# A stale second click cannot focus somebody selected in the meantime.
	if str(_controller.call("selected_colonist_id")) == id and _controller.call("selected_colonist_ids") == [id]:
		_controller.call("focus_selected")


func management_button_rect(which: String) -> Rect2:
	var button: Button = _management_build_button if which == "build" else _management_work_button
	return button.get_global_rect() if button != null and button.visible else Rect2()


func colonist_strip_button_rect(colonist_id: String) -> Rect2:
	var button: Button = _colonist_strip_buttons.get(colonist_id) as Button
	return button.get_global_rect() if button != null and button.visible else Rect2()


func colonist_strip_count() -> int:
	return _colonist_strip_buttons.size()


## Same contract as the dev panel, so the controller does not care which one it
## is talking to.
func bind(controller: Object) -> void:
	if world_map_open():
		close_world_map()
	_controller = controller
	if guide_key == "" and controller.has_method("session_slot"):
		guide_key = str(controller.call("session_slot"))
	if controller.has_signal("player_action") and not controller.is_connected(
			"player_action", Callable(self, "_on_player_action")):
		controller.connect("player_action", Callable(self, "_on_player_action"))
	if _bound_world_load_failed():
		# No tutorial modal may intercept Esc on the path out of a failed load.
		_guide_open = false
		_guide_panel.hide()
		_refresh()
		return
	_guide_step = _read_step()
	_refresh()
	_show_guide_if_new()


func _notification(what: int) -> void:
	# TranslationServer emits this on a language switch. Rebuild the static panel
	# bodies as well as the live labels so no English line stays behind.
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		# A locale may be applied before this CanvasLayer finished _ready(); the
		# panels are rebuilt in _ready() in that case.
		if _guide_panel == null or _help_panel == null:
			return
		_fill_guide()
		_fill_help()
		if _context_menu_open and _context_rows != null:
			var action_index: int = 0
			for child in _context_rows.get_children():
				if child is Button and action_index < _context_actions.size():
					var action: Dictionary = _context_actions[action_index] as Dictionary
					(child as Button).text = tr(str(action.get("label", "")))
					action_index += 1
				elif child is Label:
					var note_index: int = child.get_index() - action_index
					if note_index >= 0 and note_index < _context_notes.size():
						(child as Label).text = Text.context_note(
							str(_context_notes[note_index]))
			_layout_context_menu()
		_refresh()


## Test hook: update the labels now instead of waiting for the next tick. The
## refresh is time-based, and a headless run has frames far shorter than 0.25 s,
## so a test that wants to read the text after a state change must ask for it.
func refresh_now() -> void:
	_refresh()


func _process(delta: float) -> void:
	if _controller == null:
		return
	# Runs before the refresh gate on purpose: a cursor move must pull the row into
	# view on the next frame, not up to a quarter of a second later.
	if _roster_reveal_frames > 0:
		_apply_roster_reveal()
	_elapsed += delta
	if _elapsed < REFRESH_INTERVAL:
		return
	_elapsed = 0.0
	_refresh()


func _input(event: InputEvent) -> void:
	if world_map_open() and event is InputEventKey:
		var map_key: InputEventKey = event as InputEventKey
		if map_key.pressed and not map_key.echo and (map_key.keycode == KEY_ESCAPE or map_key.is_action_pressed("toggle_world_map")):
			close_world_map()
		get_viewport().set_input_as_handled()
		return
	if not _renaming and event is InputEventKey and event.is_action_pressed("toggle_world_map") and not event.is_echo():
		toggle_world_map()
		get_viewport().set_input_as_handled()
		return
	# UX-01 input isolation. A modal context menu owns Esc and every mouse press
	# until it closes: outside clicks and Esc only dismiss it, and inside clicks
	# are left to the real Buttons so the world never sees them as commands.
	if _context_menu_open:
		if event is InputEventKey:
			var menu_key: InputEventKey = event as InputEventKey
			if menu_key.pressed and not menu_key.echo and menu_key.keycode == KEY_ESCAPE:
				close_context_menu()
			# Every other key (X/R/B/F5/F9/H/C/0-4 and modifiers) belongs to
			# the menu while it is open. GUI key input for the Buttons is not
			# needed: a player chooses an action with the left mouse button.
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton:
			var menu_mb: InputEventMouseButton = event as InputEventMouseButton
			var inside_scroll := _context_scroll.get_global_rect().has_point(menu_mb.position)
			if menu_mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN,
					MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
				# The scroll view consumes wheel input, even at its bounds. The map
				# must never zoom behind a menu, including when wheeling outside it.
				if not inside_scroll:
					get_viewport().set_input_as_handled()
				return
			if menu_mb.button_index == MOUSE_BUTTON_LEFT:
				if menu_mb.pressed:
					_context_left_capture = inside_scroll
					if inside_scroll:
						return
				elif _context_left_capture:
					# A drag can end off the menu. Let the original GUI focus
					# receive this release so the scroll view can finish it.
					_context_left_capture = false
					return
			if menu_mb.pressed and not _context_panel.get_global_rect().has_point(menu_mb.position):
				close_context_menu()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseMotion:
			# Hover is visual only; leaving motion unhandled lets the Button
			# highlight itself, while middle-drag cannot start (its press was
			# consumed above) and so cannot pan the world.
			return
		# Joypad, actions and any other event type are not menu commands.
		get_viewport().set_input_as_handled()
		return
	# Architect-launched zone tools temporarily hide the build panel. An
	# explicit cancel goes one level back, before the template pause menu or
	# the world can interpret the same gesture.
	if not (_guide_open or _help_open or _roster_open or _renaming or world_map_open() or get_tree().paused) \
			and _controller != null and _controller.has_method("consume_architect_zone_cancel"):
		var zone_cancel: bool = (event is InputEventKey and event.pressed and not event.echo \
				and event.keycode == KEY_ESCAPE) or (event is InputEventMouseButton and event.pressed \
				and event.button_index == MOUSE_BUTTON_RIGHT)
		if zone_cancel and bool(_controller.call("consume_architect_zone_cancel")):
			refresh_now()
			get_viewport().set_input_as_handled()
			return
	# The building-placement controller owns the first right click. Once
	# it has returned to the Architect menu, right click backs out like Esc
	# before the GUI or world can interpret this same press as another action.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT \
			and (not _guide_open or _guide_docks_at_right()) \
			and not (_help_open or _roster_open or _renaming or world_map_open()) \
			and _controller != null and _controller.has_method("architect_status") \
			and _controller.has_method("consume_architect_escape"):
		var architect_status: Dictionary = _controller.call("architect_status")
		if architect_status.get("state") == "menu" and bool(_controller.call("consume_architect_escape")):
			refresh_now()
			get_viewport().set_input_as_handled()
			return
	if not (event is InputEventKey):
		return
	var kb: InputEventKey = event as InputEventKey
	if not kb.pressed or kb.echo:
		return
	# A rename field owns every key while it is open; Esc backs out of it without
	# closing the panel the player was in the middle of.
	if _renaming:
		if kb.keycode == KEY_ESCAPE:
			_cancel_rename()
			get_viewport().set_input_as_handled()
		return
	# The Architect build session owns Esc while it is open (placing -> menu,
	# menu -> closed). This runs in _input, ahead of the template
	# PauseMenuController's _unhandled_input, so backing out of a blueprint
	# never also opens the pause menu.
	if kb.keycode == KEY_ESCAPE and _controller != null \
			and _controller.has_method("consume_architect_escape"):
		if bool(_controller.call("consume_architect_escape")):
			get_viewport().set_input_as_handled()
			return
	if kb.is_action_pressed("toggle_colonist_roster"):
		toggle_roster()
		get_viewport().set_input_as_handled()
		return
	# Modal: while the roster is open nothing reaches the gameplay hotkeys, so
	# editing an identity cannot also issue work orders.
	if _roster_open:
		press_roster_key(kb.keycode, kb.shift_pressed)
		get_viewport().set_input_as_handled()
		return
	# Space also serves the template's ui_accept and jump actions. Only
	# the ordinary, live colony view claims the exact unmodified binding.
	if kb.is_action_pressed("toggle_simulation_pause", false, true) \
			and not (_guide_open or _help_open or get_tree().paused) and _time_pause_allowed():
		var focus: Control = get_viewport().gui_get_focus_owner()
		var architect_view: Dictionary = _controller.call("architect_status") \
			if _controller.has_method("architect_status") else {}
		var modal_architect: bool = str(architect_view.get("state", "")) == "menu"
		if not (focus is LineEdit or focus is TextEdit or focus is BaseButton) and not modal_architect:
			_on_time_pause_pressed()
			get_viewport().set_input_as_handled()
			return
	# The visible placement prompt owns Esc before the template opens its
	# pause menu in _unhandled_input. Cancelling does not change clock state.
	if kb.keycode == KEY_ESCAPE and not (_guide_open or _help_open) \
			and _controller != null and _controller.has_method("cancel_combat_position") \
			and str(_controller.call("combat_pending")) != "":
		_controller.call("cancel_combat_position")
		_refresh_combat_controls()
		get_viewport().set_input_as_handled()
		return
	if kb.is_action_pressed("toggle_controls_help"):
		# Issue #32 review: the guide footer promises "F1: controls", so F1 must
		# really show the controls instead of closing the guide and recording it
		# as seen. The guide step survives the detour and comes back on Enter.
		if _guide_open:
			open_help_from_guide()
		else:
			toggle_help()
		get_viewport().set_input_as_handled()
		return
	# Help offers a real way back into the guide; Enter is unused by the help
	# panel and does not belong to any gameplay action while it is open.
	if _help_open and (kb.keycode == KEY_ENTER or kb.keycode == KEY_KP_ENTER):
		return_from_help()
		get_viewport().set_input_as_handled()
		return
	if _guide_open and kb.keycode == KEY_N:
		_skip_guide_step()
		get_viewport().set_input_as_handled()
		return
	if _guide_open and (kb.keycode == KEY_ENTER or kb.keycode == KEY_KP_ENTER
			or kb.keycode == KEY_ESCAPE):
		dismiss_guide()
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ sections

## A wrapped Label learns its height after the Container assigns its width.
## Reflow only the wrapped read-out when that measured minimum changes.
func _layout_wrapped_inspect_panel() -> void:
	if _inspect_panel.visible and _inspect_body.autowrap_mode != TextServer.AUTOWRAP_OFF:
		_layout_inspect_panel()


## The inspection card sits immediately ABOVE the selected-colonist card.
## `ColonistCard` keeps its root path (issue #32's test contract), so instead
## of reparenting both into a container the inspect panel is re-anchored from
## the card's measured/line-count height on every refresh. No two texts share
## the same pixels, and the stack grows upward away from the hint line.
func _layout_inspect_panel() -> void:
	if _inspect_panel == null:
		return
	var body: Label = _inspect_body
	if body == null:
		return
	var view: Rect2 = get_viewport().get_visible_rect()
	var wraps := body.autowrap_mode != TextServer.AUTOWRAP_OFF
	var panel_width := INSPECT_COLUMN_WIDTH
	if wraps:
		panel_width = minf(panel_width, maxf(64.0, view.size.x - 2.0 * INSPECT_COLUMN_MARGIN))
	var card_height: float = 0.0
	var lines: int = _colonist_label.text.count("\n") + 1
	if _colonist_label.visible:
		# `size.y` is one layout pass behind a text change; the line count is
		# authoritative. 24px overestimates the 15px theme line, so the card can
		# never grow into the inspection panel between two refreshes.
		card_height = maxf(_colonist_label.size.y, _colonist_label.get_combined_minimum_size().y)
		# Reserve one extra wrapped line while the card is settling after a
		# work/activity change; its actual minimum can arrive a frame later.
		card_height = maxf(card_height, float(lines) * 24.0 + 32.0)
	var bottom_abs: float = view.size.y - 52.0 - card_height - 8.0
	var panel_height: float = maxf(_inspect_contents.get_combined_minimum_size().y + 32.0, 64.0)
	var min_top_abs: float = 56.0
	var left_top := min_top_abs
	var left_right := _colonist_label.get_rect().end.x
	for control: Control in [_colonist_strip_panel, _combat_panel]:
		if is_instance_valid(control) and control.visible:
			left_top = maxf(left_top, maxf(control.offset_bottom, control.get_rect().end.y) + 8.0)
			left_right = maxf(left_right, control.get_rect().end.x)
	# On compact windows the left toolbars and colonist card can leave less
	# vertical space than this readout needs. Keep the whole readout in the
	# right column when it fits between local storage and the clock controls.
	var right_left := maxf(view.size.x - 400.0, left_right + 8.0)
	var right_width := view.size.x - 16.0 - right_left
	# Wrapped read-outs use the same width in either column, so a height
	# measured on the left remains valid if the card moves to the right.
	var right_min_width := panel_width if wraps else maxf(300.0, body.get_combined_minimum_size().x + 32.0)
	if bottom_abs - panel_height < left_top and not _roster_open and right_width >= right_min_width:
		var right_top := 16.0
		if _sites_label.visible:
			right_top = maxf(right_top, _sites_label.position.y + maxf(
				_sites_label.size.y, _sites_label.get_combined_minimum_size().y) + 8.0)
		var right_bottom := view.size.y - 56.0
		if _time_controls_panel.visible:
			right_bottom = minf(right_bottom, _time_controls_panel.get_rect().position.y - 8.0)
		if right_top + panel_height <= right_bottom:
			_inspect_panel.offset_left = right_left
			_inspect_panel.offset_right = view.size.x - 16.0
			_inspect_panel.offset_top = right_top - view.size.y
			_inspect_panel.offset_bottom = right_top + panel_height - view.size.y
			return
	# Only clamp when a real viewport can fit both cards. A 64x64 headless
	# window has negative bottom offsets; shrinking the panel there would push
	# it back into the colonist card.
	if bottom_abs > min_top_abs + 48.0 and bottom_abs - panel_height < min_top_abs:
		panel_height = bottom_abs - min_top_abs
	var top_abs: float = bottom_abs - panel_height
	_inspect_panel.offset_left = INSPECT_COLUMN_MARGIN
	# Narrow enough to stay clear of the centre of a 900px-wide window.
	_inspect_panel.offset_right = INSPECT_COLUMN_MARGIN + panel_width
	_inspect_panel.offset_top = top_abs - view.size.y
	_inspect_panel.offset_bottom = bottom_abs - view.size.y


func _refresh() -> void:
	if _controller == null:
		return
	_colony_label.text = _colony_text()
	_colonist_label.text = _colonist_text()
	_sites_label.text = _sites_text()
	_sites_label.visible = _sites_label.text != ""
	_focus_blueprint_button.text = tr("Locate blueprint")
	_focus_blueprint_button.tooltip_text = tr("Center on the first currently visible blueprint")
	_focus_blueprint_button.visible = _sites_label.visible and not (_context_menu_open or _guide_open \
			or _help_open or _renaming or _roster_open or world_map_open()) \
			and _controller.has_method("has_visible_blueprint_to_focus") \
			and bool(_controller.call("has_visible_blueprint_to_focus"))
	_focus_food_bin_button.text = tr("Locate food bin")
	_focus_food_bin_button.visible = _sites_label.visible and not (_context_menu_open or _guide_open \
			or _help_open or _renaming or _roster_open or world_map_open()) \
			and not bool((_controller.call("architect_status") as Dictionary).get("active", false)) \
			and _controller.has_method("has_visible_food_bin_to_focus") \
			and bool(_controller.call("has_visible_food_bin_to_focus"))
	var locator_top := 48 if _focus_blueprint_button.visible else 12
	_focus_food_bin_button.offset_top = locator_top
	_focus_food_bin_button.offset_bottom = locator_top + 32
	_sites_label.offset_top = locator_top + 36 if _focus_food_bin_button.visible else locator_top
	_hint_label.text = _toast_or_hint()
	var arch_text: String = _architect_text()
	(_architect_panel.get_node("Body") as Label).text = arch_text
	_architect_placement_hint.text = arch_text
	_architect_panel.visible = arch_text != ""
	# Let the actual Architect menu and map receive pointer input without
	# dismissing or advancing the blueprint lesson.
	_guide_panel.visible = _guide_open and not (_architect_panel.visible and _guide_is_blueprint_step()) \
		and not (_context_menu_open and _guide_docks_at_right())
	if _guide_open and _guide_docks_at_right():
		_layout_guide_panel()
	_refresh_architect_choices()
	# The expanded colonist details and Architect menu share the left column.
	# While building, the persistent colonist strip still identifies the selected
	# worker and activity; hide the larger card rather than let it overlap a
	# placement/menu panel at compact viewport heights.
	_colonist_label.visible = _colonist_label.text != "" and not _architect_panel.visible
	_ground_label.text = _ground_text()
	_ground_label.visible = _ground_label.text != ""
	# The architect menu owns the left-hand column while it is open; showing the
	# inspection card on top of it was the overlap the UX-01 review caught.
	_update_inspection(_inspection_target())
	if _roster_open:
		_fill_roster()
	_refresh_management_controls()
	_refresh_combat_controls()
	_refresh_world_map()


func _bound_world_load_failed() -> bool:
	return _controller != null and _controller.has_method("load_failed") \
		and bool(_controller.call("load_failed"))


## The hint line doubles as a toast: one line of feedback, no separate widget to
## keep in sync with the panel it belongs to.
func _toast_or_hint() -> String:
	if _bound_world_load_failed():
		return tr("Colony not loaded. Esc → Main Menu (without saving).")
	var toast: String = str(_controller.call("toast_text")) \
		if _controller.has_method("toast_text") else ""
	if toast != "":
		return toast
	# One line of context, never a guess from raw chunk data: the controller
	# answers only through its own visibility gates (ore, ground, fog, building).
	if _controller.has_method("player_context"):
		var ctx: Dictionary = _controller.call("player_context") as Dictionary
		if not ctx.is_empty():
			if bool(ctx.get("placing", false)) and _controller.has_method("architect_status"):
				var status: Dictionary = _controller.call("architect_status") as Dictionary
				var drag_feedback := _architect_drag_feedback(status)
				if not drag_feedback.is_empty():
					return drag_feedback
				if not _architect_can_place(str(status.get("status", "")), _architect_preview_report()):
					return tr("RMB/Esc: back   %s: close") % Text._shortcut("open_architect", "B")
			return Text.context_hint(ctx)
	return tr("B build   F5 save   F1 help")


## The Architect panel the player actually reads. Everything comes from the
## controller's architect_status(), which already carries ArchitectMode's
## status_text() and the menu rows; the HUD keeps no second copy of that state.
## "blocked: ..." is printed verbatim, so a red footprint always comes with the
## reason the placement gate gave.
## Menu rows are real controls, while placement feedback remains mouse-through.
## The existing controller remains the single owner of build selection and rules.
func _refresh_architect_choices() -> void:
	var status: Dictionary = _controller.call("architect_status") as Dictionary \
		if _controller.has_method("architect_status") else {}
	var menu_open: bool = str(status.get("state", "")) == "menu"
	var body: Label = _architect_panel.get_node("Body") as Label
	var show_batch: bool = bool(status.get("supports_batch", false))
	var placing: bool = str(status.get("state", "")) == "placing"
	body.visible = not menu_open and not placing
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_architect_placement_box.visible = placing
	_architect_batch_button.visible = show_batch
	var armed: bool = bool(status.get("mouse_batch_armed", false))
	_architect_batch_button.set_pressed_no_signal(armed)
	_architect_batch_button.disabled = bool(status.get("batch_dragging", false))
	_architect_batch_button.text = tr("Batch placement ready") if armed else tr("Batch placement")
	_architect_batch_button.tooltip_text = tr("Click, then drag once to place a batch.")
	_architect_menu.visible = menu_open
	_architect_scroll.visible = menu_open
	_architect_choices.visible = menu_open
	_architect_panel.mouse_filter = Control.MOUSE_FILTER_STOP if menu_open else Control.MOUSE_FILTER_IGNORE
	_architect_panel.mouse_force_pass_scroll_events = false
	if not menu_open:
		_architect_choice_signature = ""
		return
	var signature: String = str(status.get("category", "")) + "|" + str(ArchitectMenuScript.revision) + "|" + str(status.get("selected_index", 0)) + "|" + TranslationServer.get_locale()
	if signature == _architect_choice_signature:
		return
	_architect_choice_signature = signature
	var category: String = str(status.get("category", ""))
	if category != _architect_category:
		_architect_category = category
		_architect_scroll.scroll_vertical = 0
	for child in _architect_categories.get_children():
		_architect_categories.remove_child(child)
		child.queue_free()
	for child in _architect_choices.get_children():
		_architect_choices.remove_child(child)
		child.queue_free()
	var heading := Label.new()
	heading.text = tr("ARCHITECT MENU")
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_architect_choices.add_child(heading)
	# Categories stay available while the player scrolls the building list.
	for category_v in status.get("categories", []):
		var category_id: String = str(category_v)
		var button: Button = _management_button("Category_" + category_id, tr(ArchitectMenuScript.category_label(category_id)), Vector2(90, 30))
		button.toggle_mode = true
		button.set_pressed_no_signal(category_id == str(status.get("category", "")))
		button.pressed.connect(_on_architect_category_pressed.bind(category_id))
		_architect_categories.add_child(button)
	var close_menu := _management_button("ArchitectClose", "Close", Vector2(76, 44))
	close_menu.pressed.connect(_on_architect_back_pressed)
	_architect_categories.add_child(close_menu)
	if status.get("category") == "zones":
		for erase in [false, true]:
			var button := _architect_scroll_button("ClearStockpile" if erase else "MarkStockpile",
				tr("Clear stockpile zone") if erase else tr("Stockpile zone"), Vector2(0, 30))
			button.pressed.connect(func(): _controller.call("begin_stockpile_order", erase))
			_architect_choices.add_child(button)
		for erase in [false, true]:
			var button := _architect_scroll_button("ClearTimberPriority" if erase else "MarkTimberPriority",
				tr("Clear timber priority") if erase else tr("Prioritize timber"), Vector2(0, 30))
			button.pressed.connect(func(): _controller.call("begin_timber_order", erase))
			_architect_choices.add_child(button)
		var instructions := Label.new()
		instructions.text = tr("Colonists with Hauling enabled bring logs and berries to marked ground.")
		instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_architect_choices.add_child(instructions)
		return
	var rows: Array = status.get("rows", []) as Array
	var first := _page_start(int(status.get("selected_index", 0)))
	var end := mini(first + PAGE_SIZE, rows.size())
	if rows.size() > PAGE_SIZE:
		var pages := HBoxContainer.new()
		pages.name = "Pages"
		_architect_choices.add_child(pages)
		for step in [-1, 1]:
			var target: int = first + step * PAGE_SIZE
			var caption := "‹" if step < 0 else "›"
			var nav := _architect_scroll_button("Previous" if step < 0 else "Next", caption, Vector2(60, 36))
			nav.disabled = target < 0 or target >= rows.size()
			nav.pressed.connect(_on_architect_page.bind(target))
			pages.add_child(nav)
			if step < 0:
				var count := Label.new()
				count.text = "%d–%d / %d" % [first + 1, end, rows.size()]
				pages.add_child(count)
	for i in range(first, end):
		var row: Dictionary = rows[i] as Dictionary
		var type_id: String = str(row.get("type_id", ""))
		var button: Button = _architect_scroll_button("Building_" + type_id, _architect_row_label(i, row), Vector2(0, 30))
		button.set_meta("building_id", type_id)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.toggle_mode = true
		button.set_pressed_no_signal(i == int(status.get("selected_index", 0)))
		button.pressed.connect(_on_architect_building_pressed.bind(type_id))
		_architect_choices.add_child(button)
		if i == int(status.get("selected_index", 0)):
			_reveal_architect_button.call_deferred(button)
	var hint := Label.new()
	hint.text = tr("Choose a category, then a building.")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_architect_choices.add_child(hint)


func _architect_scroll_button(node_name: String, label: String, minimum: Vector2) -> Button:
	var button := _management_button(node_name, label, minimum)
	# Let the ScrollContainer receive the drag from any row. Its scroll-begin
	# notification cancels the button press when the drag passes its deadzone.
	button.mouse_filter = Control.MOUSE_FILTER_PASS
	return button


const PAGE_SIZE := 24


func _reveal_architect_button(button: Button) -> void:
	# A second navigation event may have replaced the page in this frame.
	if is_instance_valid(button) and button.get_parent() == _architect_choices:
		_architect_scroll.ensure_control_visible(button)


func _page_start(index: int) -> int:
	return index - index % PAGE_SIZE


func _on_architect_page(index: int) -> void:
	var mode: Object = _controller.get("architect")
	if mode != null and mode.call("select_index", index):
		_architect_scroll.scroll_vertical = 0
		_refresh()


func _on_architect_category_pressed(category_id: String) -> void:
	if _controller == null or not _controller.has_method("set_architect_category"):
		return
	_controller.call("set_architect_category", category_id)
	_architect_choice_signature = ""
	_refresh()


func _on_architect_back_pressed() -> void:
	if _controller != null and _controller.call("consume_architect_escape"):
		refresh_now()


func _on_architect_batch_pressed() -> void:
	if _controller == null or not _controller.has_method("toggle_architect_mouse_batch"):
		return
	_controller.call("toggle_architect_mouse_batch")
	refresh_now()


func _on_architect_building_pressed(type_id: String) -> void:
	if _controller == null or not _controller.has_method("choose_building"):
		return
	_controller.call("choose_building", type_id)
	_refresh()


func _architect_row_label(index: int, row: Dictionary) -> String:
	var prefix := ""
	if index < 9:
		prefix = "[%s] " % Text._digit_range_hint(index + 1, index + 1)
	return "%s%s   %s" % [prefix, tr(str(row.get("label", ""))), str(row.get("cost", ""))]


func _architect_preview_report() -> Dictionary:
	return _controller.call("preview_report") as Dictionary if _controller.has_method("preview_report") else {}


func _architect_can_place(status_line: String, report: Dictionary) -> bool:
	return not (status_line.contains("blocked:") or status_line.contains(tr("blocked:"))) \
		and (not bool(report.get("drawn", false)) or bool(report.get("valid", false)))


func _architect_drag_feedback(status: Dictionary) -> String:
	if bool(status.get("batch_dragging", false)):
		return tr("Release LMB: place batch   RMB: cancel drag   Esc: back")
	if bool(status.get("mouse_batch_armed", false)):
		return tr("Drag on the map to place one batch. Click the batch button again for single placement.")
	return ""


func _architect_text() -> String:
	if _controller == null or not _controller.has_method("architect_status"):
		return ""
	var status: Dictionary = _controller.call("architect_status") as Dictionary
	if not bool(status.get("active", false)):
		return ""
	var state: String = str(status.get("state", ""))
	var lines: Array = []
	if state == "menu":
		lines.append(tr("ARCHITECT MENU"))
		var category_names: Array = []
		for category_v in (status.get("categories", []) as Array):
			var category_id: String = str(category_v)
			var marker: String = " *" if category_id == str(status.get("category", "")) else ""
			category_names.append(tr(ArchitectMenuScript.category_label(category_id)) + marker)
		lines.append(tr("Categories: %s") % (" | ".join(category_names) \
			if not category_names.is_empty() else tr("none")))
		var rows: Array = status.get("rows", []) as Array
		var selected: int = int(status.get("selected_index", 0))
		var first := _page_start(selected)
		for i in range(first, mini(first + PAGE_SIZE, rows.size())):
			var row: Dictionary = rows[i] as Dictionary
			var chosen: String = "   " + tr("< selected") if i == selected else ""
			lines.append(_architect_row_label(i, row) + chosen)
		var selected_row: Dictionary = status.get("selected", {}) as Dictionary
		lines.append(tr("Selected: %s (%s)") % [tr(str(selected_row.get("label", ""))),
			tr(ArchitectMenuScript.category_label(str(status.get("category", ""))))])
		lines.append(str(status.get("status", "")))
		lines.append(tr("Architect menu: %s pick   Tab category   Enter choose   %s/Esc close") % [
			Text._digit_range_hint(1, mini(rows.size(), 9)) + " / ↑↓", Text._shortcut("open_architect", "B")])
	elif state == "placing":
		var type_id: String = str(status.get("type_id", ""))
		lines.append(tr("PLACING %s (%s)") % [Text.building_name(type_id), ArchitectMenuScript.cost_text(type_id)])
		var status_line: String = str(status.get("status", ""))
		lines.append(status_line)
		var drag_feedback := _architect_drag_feedback(status)
		if bool(status.get("batch_dragging", false)):
			lines.append(drag_feedback)
			return "\n".join(lines)
		if bool(status.get("can_undo_single", false)):
			lines.append(tr("Ctrl+Z: cancel last blueprint"))
		var report := _architect_preview_report()
		var valid := _architect_can_place(status_line, report)
		var preview_error := str(report.get("error", ""))
		if drag_feedback.is_empty() or not valid:
			lines.append(tr("Tap the map to place") if valid else tr("Cannot place here"))
		if preview_error != "" and not status_line.contains(preview_error):
			lines.append(tr("Reason: %s") % Text.feedback(preview_error))
		if not drag_feedback.is_empty():
			lines.append(drag_feedback)
		elif valid:
			lines.append(tr("LMB: place   RMB/Esc: back   %s: close") % Text._shortcut(
				"open_architect", "B"))
		else:
			lines.append(tr("RMB/Esc: back   %s: close") % Text._shortcut("open_architect", "B"))
	else:
		return ""
	return "\n".join(lines)


## "On the ground here: 3 wood". Ground stacks have no sprite yet, so this is
## the player's only cue for where the felled tree went.Visibility-gated by the
## controller: a tile under fog must never advertise what is lying on it.
func _ground_text() -> String:
	if not _controller.has_method("hover_tile") \
			or not _controller.has_method("has_ground_items") \
			or not _controller.has_method("ground_items_at"):
		return ""
	var tile: Vector2i = _controller.call("hover_tile")
	if not bool(_controller.call("has_ground_items", tile)):
		return ""
	var info: Dictionary = _controller.call("ground_items_at", tile)
	return Text.ground_line(info.get("items", []) as Array)


# ---------------------------------------------------------------- UX-01 inspect

func _update_inspection(target: Dictionary) -> void:
	var kind: String = target.get("kind", "")
	var wrap := TextServer.AUTOWRAP_WORD_SMART if kind in ["item", "ore"] else TextServer.AUTOWRAP_OFF
	if _inspect_body.autowrap_mode != wrap:
		_inspect_body.autowrap_mode = wrap
	var inspect_message: String = Text.inspection_lines(target) if not target.is_empty() else ""
	_inspect_body.text = inspect_message
	_inspect_panel.visible = not inspect_message.is_empty() and not _architect_panel.visible
	_inspect_cook_building = str(target.get("id", "")) if bool(target.get("can_cook_one", false)) else ""
	_inspect_cook_button.visible = _inspect_panel.visible and not _inspect_cook_building.is_empty()
	_inspect_pause_building = str(target.get("id", "")) if bool(target.get("can_pause_production", false)) else ""
	_inspect_pause_button.text = tr("Pause production order")
	_inspect_pause_button.visible = _inspect_panel.visible and not _inspect_pause_building.is_empty()
	_inspect_action_target = null
	if kind in ["colonist", "building"] and bool(target.get("visible", false)) and not str(target.get("id", "")).is_empty():
		_inspect_action_target = str(target.id)
	elif target.has("ground_context_action"):
		_inspect_action_target = target.tile
	_inspect_actions_button.visible = _inspect_panel.visible and _inspect_action_target != null \
		and not (_context_menu_open or _roster_open or _guide_open or _help_open or _renaming or world_map_open())
	if _inspect_panel.visible:
		_layout_inspect_panel()


func _inspection_target() -> Dictionary:
	if _controller == null or not _controller.has_method("inspect_target"):
		return {}
	return _controller.call("inspect_target") as Dictionary


func _open_inspection_actions() -> void:
	if not _inspect_actions_button.is_visible_in_tree() or _context_menu_open or _roster_open \
			or _guide_open or _help_open or _renaming or world_map_open() or _controller == null:
		return
	var payload: Dictionary = _controller.call("context_actions_for_inspection", _inspect_action_target)
	if payload.is_empty():
		show_controller_toast(tr("Not currently visible"))
		refresh_now()
	elif (payload.actions as Array).is_empty() and (payload.notes as Array).is_empty():
		show_controller_toast(tr("No actions available"))
	else:
		open_context_menu(payload, _inspect_actions_button.get_global_rect().get_center())


func _cook_one_from_inspect() -> void:
	if not _inspect_cook_button.is_visible_in_tree() or _context_menu_open \
			or _controller == null or not _controller.has_method("command_cook_one_inspected"):
		return
	_controller.call("command_cook_one_inspected", _inspect_cook_building)
	_refresh()


func _pause_production_from_inspect() -> void:
	if not _inspect_pause_button.is_visible_in_tree() or _context_menu_open or _roster_open \
			or _guide_open or _help_open or _renaming or world_map_open() \
			or _controller == null or not _controller.has_method("command_pause_inspected_production"):
		return
	_controller.call("command_pause_inspected_production", _inspect_pause_building)
	_refresh()


## Test-facing exact wording of the inspection panel.
func inspect_text() -> String:
	return _inspect_body.text if _inspect_body != null else ""


func context_menu_open() -> bool:
	return _context_menu_open


func context_menu_actions() -> Array:
	var result: Array = []
	for action_v in _context_actions:
		var action: Dictionary = action_v as Dictionary
		result.append({
			"id": str(action.get("id", "")),
			"label": str(action.get("label", "")),
		})
	return result


func context_menu_notes() -> Array:
	return _context_notes.duplicate()


func context_menu_rect() -> Rect2:
	return _context_panel.get_global_rect() if _context_panel != null else Rect2()


func context_menu_row_rect(index: int) -> Rect2:
	if index < 0 or index >= _context_rows.get_child_count():
		return Rect2()
	return (_context_rows.get_child(index) as Control).get_global_rect()


## Window rects used by the layout regression: the two read-outs must form a
## vertical stack, never two texts drawn over each other.
func inspect_panel_rect() -> Rect2:
	return _inspect_panel.get_global_rect() if _inspect_panel != null and _inspect_panel.visible else Rect2()


func colonist_card_rect() -> Rect2:
	return _colonist_label.get_global_rect() if _colonist_label != null and _colonist_label.visible else Rect2()


## Opens the menu from the controller's read-only payload. `screen_pos` is only
## used to place the panel; the actions themselves carry stable target ids.
func open_context_menu(payload: Dictionary, screen_pos: Vector2 = Vector2.ZERO) -> void:
	if _context_panel == null:
		return
	_context_target = (payload.get("target", {}) as Dictionary).duplicate(true)
	_context_actions = (payload.get("actions", []) as Array).duplicate(true)
	_context_notes = (payload.get("notes", []) as Array).duplicate(true)
	_clear_context_rows()
	for action_v in _context_actions:
		var action: Dictionary = action_v as Dictionary
		# Explain the existing discard action instead of guessing recipe eligibility.
		if str(action.get("id", "")) == "discard_paused_batch" \
				and _context_target.get("type", "") == BuildingTypes.TYPE_IRON_SMELTER \
				and action.get("offer", {}).get("recipe", "") == RecipeTypes.RECIPE_IRON_INGOT:
			_context_notes.append("Switch to copper: discard iron batch (finished ingots stay).")
		var button: Button = Button.new()
		button.theme = UI_THEME
		button.text = tr(str(action.get("label", "")))
		button.name = "Action_%s" % str(action.get("id", ""))
		# Let the scroll view see drags on buttons. Scroll begin cancels the
		# button press through Godot's existing BaseButton notification.
		button.mouse_filter = Control.MOUSE_FILTER_PASS
		button.pressed.connect(_on_context_action.bind(str(action.get("id", ""))))
		_context_rows.add_child(button)
	for note_v in _context_notes:
		var label: Label = Label.new()
		label.theme = UI_THEME
		label.text = Text.context_note(str(note_v))
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", DIM_COLOR)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_context_rows.add_child(label)
	_context_anchor = screen_pos
	_context_left_capture = false
	_context_scroll.scroll_vertical = 0
	_context_panel.visible = true
	_context_menu_open = true
	_refresh_management_controls()
	_layout_context_menu()
	refresh_now()


func _layout_context_menu() -> void:
	if not _context_menu_open:
		return
	# Measure natural rows before clipping. Short menus retain the original
	# pointer-relative size; the scroll viewport, not the rows, bounds the panel.
	for child in _context_rows.get_children():
		if child is Button:
			child.clip_text = false
		elif child is Label:
			child.autowrap_mode = TextServer.AUTOWRAP_OFF
	var view := get_viewport().get_visible_rect()
	var limit := (view.size - Vector2(16, 16)).max(Vector2.ONE)
	var content := _context_rows.get_combined_minimum_size()
	var wanted := content + Vector2(32, 32)
	# AUTO can briefly reserve its gutter before the rows settle. Account for it
	# when clamping near the right edge even if the final bar is hidden.
	var bar_width := _context_scroll.get_v_scroll_bar().get_combined_minimum_size().x
	var width := clampf(wanted.x + bar_width, minf(150.0, limit.x), limit.x)
	var height := limit.y if wanted.x > limit.x else clampf(wanted.y, minf(56.0, limit.y), limit.y)
	for child in _context_rows.get_children():
		if child is Button:
			child.clip_text = wanted.x + bar_width > limit.x
			child.tooltip_text = child.text if child.clip_text else ""
		elif child is Label:
			child.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wanted.x + bar_width > limit.x else TextServer.AUTOWRAP_OFF
	var pos := _context_anchor + Vector2(12, 12)
	pos.x = clampf(pos.x, view.position.x + 4.0, maxf(view.end.x - width - 4.0, view.position.x + 4.0))
	pos.y = clampf(pos.y, view.position.y + 4.0, maxf(view.end.y - height - 4.0, view.position.y + 4.0))
	_context_view_rect = Rect2(pos, Vector2(width, height))
	_apply_context_menu_rect()
	# After wrapping/clipping, Godot recomputes each row's minimum deferred.
	# Reapply the same desired box once so the earlier minimum cannot widen it.
	_apply_context_menu_rect.call_deferred()


func _apply_context_menu_rect() -> void:
	if not _context_menu_open:
		return
	_context_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_context_panel.size = _context_view_rect.size
	_context_panel.position = _context_view_rect.position


func close_context_menu() -> void:
	_context_menu_open = false
	_context_left_capture = false
	if _context_panel != null:
		_context_panel.visible = false
	_context_actions.clear()
	_context_notes.clear()
	_context_target = {}
	_clear_context_rows()
	if _guide_open and _guide_docks_at_right():
		_guide_panel.show()
	_refresh_management_controls()


func _clear_context_rows() -> void:
	if _context_rows == null:
		return
	for child in _context_rows.get_children():
		_context_rows.remove_child(child)
		child.queue_free()


func _on_context_action(action_id: String) -> void:
	if not _context_menu_open or _controller == null:
		return
	close_context_menu()
	var result: Dictionary = _controller.call("execute_context_action", action_id) as Dictionary
	if not bool(result.get("ok", false)):
		show_controller_toast(Text.feedback(str(result.get("error", ""))))
	elif not str(result.get("work_resident", "")).is_empty():
		_open_work_for_resident(str(result.work_resident), str(result.get("work_job", "hauling")))
	refresh_now()


## The HUD owns no world state; player feedback still goes through the
## controller so the same toast is shown for hotkeys and menu actions.
func show_controller_toast(message: String) -> void:
	if _controller != null and _controller.has_method("show_toast"):
		_controller.call("show_toast", message)


func choose_context_action(index: int) -> void:
	if index < 0 or index >= _context_actions.size():
		return
	var action: Dictionary = _context_actions[index] as Dictionary
	_on_context_action(str(action.get("id", "")))


func _colony_text() -> String:
	var counts: Dictionary = {
		"colonists": (_controller.call("colonist_ids") as Array).size(),
		"buildings": int(_controller.call("building_count")),
	}
	var summary: Dictionary = _controller.call("research_summary")
	return "%s    %s" % [Text.colony_line(counts), Text.research_line(summary)]


## One card for the selected colonist: what it is doing, why it stopped, and what
## it is carrying. This is the whole of "工作状态与失败原因".
func _colonist_text() -> String:
	var selected: String = str(_controller.call("selected_colonist_id"))
	if selected == "":
		return ""
	var row: Dictionary = {}
	for entry_v in (_controller.call("work_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		if str(entry.get("id", "")) == selected:
			row = entry
			break
	if row.is_empty():
		return ""
	# The report carries the record id; the card needs the type.
	var record: Dictionary = _controller.call("building_record", str(row.get("building", ""))) \
		if str(row.get("building", "")) != "" else {}
	row["building_type"] = str(record.get("type", ""))
	var lines: Array = ["%s  -  %s" % [selected, Text.job_label(row)]]
	var identity: String = str(row.get("profile_name", ""))
	if identity != "":
		lines.append(tr("Identity: %s") % identity)
	# MVP-04A: the selected colonist's satiety is a first-class player-facing
	# value, read from the same authoritative row as the work state.
	lines.append(Text.colonist_food_status(row))
	# MVP-04B: energy sits next to food, same authority (ColonyState), same row.
	lines.append(tr("Energy %d%%") % int(round(float(row.get("energy", 100.0)))))
	lines.append(tr("Health %d%%") % int(round(float(row.get("health", 100.0)))))
	var detail: String = Text.colonist_detail(row)
	if detail != "":
		lines.append(detail)
	var cargo: Dictionary = _cargo_of(selected)
	# "Carrying 0" is noise: an empty hold is the normal case, not a status.
	if not cargo.is_empty() and int(cargo.get("count", 0)) > 0:
		lines.append(tr("Carrying %d %s") % [int(cargo.get("count", 0)),
			Text.item_name(str(cargo.get("item_type_id", "")))])
		if str(cargo.get("item_type_id", "")) == FoodConfig.FOOD_ITEM_ID \
				and (_controller.call("selected_colonist_ids") as Array).size() == 1:
			lines.append(tr("Planting: right-click suitable ground (1 berry)"))
	var job_parts: Array = []
	if int(row.get("mining", 0)) > 0:
		job_parts.append(tr("mining %d") % int(row["mining"]))
	if int(row.get("research", 0)) > 0:
		job_parts.append(tr("research %d") % int(row["research"]))
	if int(row.get("foraging", 0)) > 0:
		job_parts.append(tr("foraging %d") % int(row["foraging"]))
	if int(row.get("chopping", 0)) > 0:
		job_parts.append(tr("chopping %d") % int(row["chopping"]))
	if int(row.get("hauling", 0)) > 0:
		job_parts.append(tr("hauling %d") % int(row["hauling"]))
	if int(row.get("construction", 0)) > 0:
		job_parts.append(tr("building %d") % int(row["construction"]))
	if int(row.get("production", 0)) > 0:
		job_parts.append(tr("crafting %d") % int(row["production"]))
	lines.append(tr("Jobs: %s") % (", ".join(job_parts) \
		if not job_parts.is_empty() else tr("all off")))
	return "\n".join(lines)


func _cargo_of(colonist_id: String) -> Dictionary:
	for entry_v in (_controller.call("cargo_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		if str(entry.get("colonist_id", "")) == colonist_id:
			return entry
	return {}


## Build sites: name, bill as have/need, progress and the status the controller
## derives. A finished site drops off this list instead of lingering at 100%.
func _sites_text() -> String:
	if not _controller.has_method("haul_report"):
		return ""
	var statuses: Dictionary = {}
	var unstaffed: Dictionary = {}
	for entry_v in (_controller.call("construction_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		statuses[str(entry.get("id", ""))] = str(entry.get("status", ""))
		var job: String = str(entry.get("unstaffed", ""))
		if job != "":
			unstaffed[job] = true
	var rows: Array = []
	for row_v in ((_controller.call("haul_report") as Dictionary).get("rows", []) as Array):
		var row: Dictionary = (row_v as Dictionary).duplicate()
		row["status"] = statuses.get(str(row.get("id", "")), "")
		rows.append(row)
	var storage_rows: Array = []
	if _controller.has_method("storage_report"):
		storage_rows = (_controller.call("storage_report") as Array).filter(
			func(row: Dictionary) -> bool: return bool(row.get("complete", false)))
	var production_rows: Array = []
	if _controller.has_method("production_report"):
		production_rows = _controller.call("production_report") as Array
	if rows.is_empty() and storage_rows.is_empty() and production_rows.is_empty():
		return ""
	var lines: Array = []
	if not rows.is_empty():
		lines.append(tr("BUILD SITES"))
		if unstaffed.has("hauling"):
			lines.append(tr("Assign hauling"))
		if unstaffed.has("construction"):
			lines.append(tr("Assign construction"))
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		lines.append("%s  %s" % [Text.building_name(str(row.get("type", ""))),
			_site_number(row)])
		lines.append("   " + Text.site_detail(row))
	# MVP-05-A: the player must be able to read the stored count and remaining
	# capacity without opening a developer panel. This reuses the existing site
	# text area; storage remains attached to its building id.
	if not storage_rows.is_empty():
		lines.append(tr("LOCAL STORAGE"))
		# Issue #113: one itemized total for finished warehouses, derived from
		# the same storage_report snapshot as the per-building detail below.
		# An empty warehouse reads zero and a world without a warehouse never
		# reaches this block. Blueprints are already filtered out above; carried
		# loads and ground piles never enter a storage ledger.
		var food_line: String = Text.stored_food_summary(storage_rows)
		if food_line != "":
			lines.append(food_line)
		for storage_v in storage_rows:
			var storage: Dictionary = storage_v as Dictionary
			var stored: int = int(storage.get("stored", 0))
			var capacity: int = int(storage.get("capacity", 0))
			lines.append("%s  %s  %s" % [
				Text.building_name(str(storage.get("type", ""))),
				_site_number(storage),
				tr("%d/%d stored  %d free") % [stored, capacity,
					int(storage.get("free", 0))]])
			var items: Dictionary = storage.get("items", {})
			var keys: Array = items.keys()
			keys.sort()
			var contents: Array = []
			for key in keys:
				contents.append(tr("%d %s") % [int(items[key]), Text.item_name(str(key))])
			if not contents.is_empty():
				lines.append("   ".join(contents))
	# MVP-05-B: the order state and the work clock are player-facing facts, so
	# they live in the same site text area instead of a separate workshop window.
	if not production_rows.is_empty():
		lines.append(tr("PRODUCTION"))
		for row_v in production_rows:
			var row: Dictionary = row_v as Dictionary
			lines.append("%s  %s  %s" % [
				Text.building_name(str(row.get("type", ""))),
				_site_number(row),
				_production_state_text(row)])
	return "\n".join(lines)


func _site_number(row: Dictionary) -> String:
	return "#" + str(row.get("id", "")).trim_prefix("building:")


## One workshop's status in a few words: why it is not producing is more useful
## than a bare percentage. The controller's derived `status` is the single
## source of truth, so "fetching", "carrying", "working", "waiting" and the
## paused/unfinished cases cannot disagree with `production_report()`.
func _production_state_text(row: Dictionary) -> String:
	var shared := Text.production_state_text(row)
	var personal := Text.personal_meal_text(row)
	return shared if personal.is_empty() else tr("Shared order: %s") % shared + "\n" + personal


# -------------------------------------------------------------- guide / help

func guide_visible() -> bool:
	return _guide_open


func help_visible() -> bool:
	return _help_open


func toggle_help() -> void:
	# Closing help that was opened from the guide always returns to that step,
	# so F1 and Enter behave the same way and the player cannot lose their place.
	if _help_open and _help_from_guide:
		return_from_help()
		return
	_help_open = not _help_open
	_help_panel.visible = _help_open
	_help_from_guide = false
	if _help_open:
		_fill_help()
	_refresh_management_controls()


## F1 while the guide is open: show the controls, keep the current step, and do
## not write the "seen" flag. This is a detour, not a dismissal.
func open_help_from_guide() -> void:
	_help_return_step = _guide_step
	_help_from_guide = true
	_guide_open = false
	_guide_panel.visible = false
	_help_open = true
	_help_panel.visible = true
	_fill_help()
	_refresh_management_controls()


## Leave help. A help panel opened from the guide restores exactly that step;
## a help panel opened with F1 elsewhere reopens the guide where it was left.
func return_from_help() -> void:
	if _help_from_guide:
		_help_open = false
		_help_panel.visible = false
		_help_from_guide = false
		_guide_step = _help_return_step
		_guide_open = true
		_guide_panel.visible = true
		_fill_guide()
		_refresh_management_controls()
		return
	toggle_help()
	reopen_guide()


func dismiss_guide() -> void:
	_guide_open = false
	_guide_panel.visible = false
	_mark_guide_seen()
	_write_step(_guide_step)
	_refresh_management_controls()


## Only a real controller event advances a step. Opening a panel, waiting, or a
## test-only call never counts; this is the whole tutorial state machine.
func _on_player_action(action: String) -> void:
	if not _guide_open:
		return
	if Text.guide_action(_guide_step) != action:
		return
	if _guide_step >= Text.GUIDE_STEPS.size() - 1:
		_guide_step = Text.GUIDE_STEPS.size()
		_write_step(_guide_step)
		_mark_guide_seen()
		_guide_open = false
		_guide_panel.visible = false
	else:
		_guide_step += 1
		_write_step(_guide_step)
	_fill_guide()
	_refresh_management_controls()


## The ore step is the one a generated world may not offer. N lets the player
## explore instead of being stuck; it never advances any other step.
func _skip_guide_step() -> void:
	if not _guide_open or Text.guide_action(_guide_step) != "mine":
		return
	_guide_step += 1
	_write_step(_guide_step)
	_fill_guide()


func reopen_guide() -> void:
	_guide_step = _read_step()
	if _guide_step >= Text.GUIDE_STEPS.size():
		_guide_step = 0
	_guide_open = true
	_guide_panel.visible = true
	_help_open = false
	_help_panel.visible = false
	_help_from_guide = false
	_fill_guide()
	_refresh_management_controls()


func guide_step_index() -> int:
	return _guide_step


## Test-facing: whether the persisted "seen" flag already covers this slot. The
## F1 detour must leave it false, so a screenshot review cannot be mistaken for
## the player having finished the tutorial.
func guide_marked_seen() -> bool:
	return _guide_seen()


## Test-facing: the exact text a player currently sees, for both "no developer
## numbers" and "the wording says what happened" assertions.
func visible_text() -> String:
	var parts: Array = []
	for label in [_colony_label, _colonist_label, _sites_label, _hint_label, _ground_label]:
		if label != null and label.visible:
			parts.append(label.text)
	if _inspect_panel != null and _inspect_panel.visible:
		parts.append(_inspect_body.text)
	if _management_panel != null and _management_panel.visible:
		parts.append(_management_build_button.text)
		parts.append(_management_work_button.text)
	if _colonist_strip_panel != null and _colonist_strip_panel.visible:
		for id_v in _colonist_strip_buttons.keys():
			var strip_button: Button = _colonist_strip_buttons[id_v] as Button
			parts.append(strip_button.text)
	if _time_controls_panel != null and _time_controls_panel.visible:
		parts.append(_time_pause_button.text)
		for speed_button in _time_speed_buttons.values():
			parts.append((speed_button as Button).text)
	if _context_panel != null and _context_panel.visible:
		for child in _context_rows.get_children():
			if child is Button:
				parts.append((child as Button).text)
			elif child is Label:
				parts.append((child as Label).text)
	if _architect_panel != null and _architect_panel.visible:
		parts.append((_architect_panel.get_node("Body") as Label).text)
	if _roster_open and _roster_panel != null:
		parts.append(_roster_body_text())
	if _guide_open and _guide_panel != null:
		parts.append(_guide_body_text())
	if _help_open and _help_panel != null:
		parts.append(_help_body_text())
	return "\n".join(parts)


func guide_text() -> String:
	return _guide_body_text()


func help_text() -> String:
	return _help_body_text()


func _show_guide_if_new() -> void:
	if _guide_seen():
		return
	_guide_step = _read_step()
	_guide_open = true
	_guide_panel.visible = true
	_fill_guide()
	_refresh_management_controls()


func _guide_seen() -> bool:
	var seen: Dictionary = _read_seen()
	if guide_key == "":
		return false
	return bool(seen.get(guide_key, false))


func _mark_guide_seen() -> void:
	if guide_key == "":
		return
	var seen: Dictionary = _read_seen()
	if bool(seen.get(guide_key, false)):
		return
	seen[guide_key] = true
	var f: FileAccess = FileAccess.open(GUIDE_SEEN_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(seen, "  "))
	f.close()


func _read_seen() -> Dictionary:
	return _read_json(GUIDE_SEEN_PATH)


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed as Dictionary if parsed is Dictionary else {}


func _read_step() -> int:
	if guide_key == "":
		return 0
	var record: Dictionary = _read_json(GUIDE_PROGRESS_PATH)
	var entry: Dictionary = record.get(guide_key, {}) as Dictionary
	return clampi(int(entry.get("step", 0)), 0, Text.GUIDE_STEPS.size())


func _write_step(step: int) -> void:
	if guide_key == "":
		return
	var record: Dictionary = _read_json(GUIDE_PROGRESS_PATH)
	record[guide_key] = {"step": clampi(step, 0, Text.GUIDE_STEPS.size())}
	var f: FileAccess = FileAccess.open(GUIDE_PROGRESS_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(record, "  "))
	f.close()


# ------------------------------------------------- roster / identities (#52)

## The roster is modal on purpose: while it is open the digits, letters and
# arrows address the panel instead of work priorities and camera movement, so a
# player editing an identity cannot accidentally order a colonist to mine.
func roster_visible() -> bool:
	return _roster_open


## Test-facing: exactly the text the panel shows, built from the same state the
## labels use.
func roster_text() -> String:
	return _roster_body_text()


func roster_focus() -> String:
	return _roster_focus


func roster_selection() -> Array:
	return _roster_selection.duplicate()


func roster_cursor() -> int:
	return _roster_cursor


func roster_colonist_cursor() -> int:
	return _roster_colonist_cursor


func roster_feedback() -> String:
	return _roster_feedback


## Window-space rect of one colonist row. A row scrolled out of view still has a
## rect here; `roster_row_is_visible()` is what proves the player can see it.
func roster_row_rect(index: int) -> Rect2:
	return _roster_tag_rect("colonist:%d" % index)


## Same for the identity list: with a big colony the identities sit far below the
## colonists, so their rows need their own visibility check.
func roster_identity_row_rect(index: int) -> Rect2:
	return _roster_tag_rect("identity:%d" % index)


func roster_identity_row_is_visible(index: int) -> bool:
	return _roster_rect_is_visible(_roster_tag_rect("identity:%d" % index))


func _roster_tag_rect(tag: String) -> Rect2:
	for label_v in _roster_row_labels:
		var label: Control = label_v as Control
		if label != null and str(label.get_meta("tag", "")) == tag:
			return label.get_global_rect()
	return Rect2()


## The text of the row the player actually sees, not the joined dump: the `>`
## and `*` marks have to be on the drawn line, not only in the report string.
func roster_row_text(index: int) -> String:
	var tag: String = "colonist:%d" % index
	for label_v in _roster_row_labels:
		var label: Label = label_v as Label
		if label != null and str(label.get_meta("tag", "")) == tag:
			return label.text
	return ""


## The part of the panel a row has to be inside to be readable: the scroll view
## minus the scrollbar that sits over its right edge.
func roster_view_rect() -> Rect2:
	if _roster_scroll == null or not _roster_scroll.visible:
		return Rect2()
	var rect: Rect2 = _roster_scroll.get_global_rect()
	var bar: VScrollBar = _roster_scroll.get_v_scroll_bar()
	if bar != null and bar.visible:
		rect.size.x = maxf(rect.size.x - bar.size.x, 0.0)
	return rect


## True only when the whole row, both edges included, is inside the viewport.
func roster_row_is_visible(index: int) -> bool:
	return _roster_rect_is_visible(roster_row_rect(index))


func _roster_rect_is_visible(row: Rect2) -> bool:
	var view: Rect2 = roster_view_rect()
	if row.size.y <= 0.0 or view.size.y <= 0.0:
		return false
	return row.position.y >= view.position.y - 0.5 \
		and row.end.y <= view.end.y + 0.5 \
		and row.position.x >= view.position.x - 0.5 \
		and row.end.x <= view.end.x + 0.5


func roster_content_height() -> float:
	return _roster_rows.size.y if _roster_rows != null else 0.0


func roster_scroll_offset() -> int:
	return _roster_scroll.scroll_vertical if _roster_scroll != null else 0


## True when the body is taller than the viewport, i.e. when scrolling is the
## only way to read the last row.
func roster_overflows() -> bool:
	return roster_content_height() > roster_view_rect().size.y + 1.0


func roster_panel_rect() -> Rect2:
	return _roster_panel.get_global_rect() if _roster_panel != null else Rect2()


## No reveal is pending and no scroll state survives a close.
func roster_scroll_settled() -> bool:
	return _roster_reveal_line < 0 and _roster_reveal_frames == 0


func marked_job() -> String:
	return str(Text.JOB_ORDER[_roster_job_index % Text.JOB_ORDER.size()])


func is_renaming() -> bool:
	return _renaming


## Test-facing: submitting the rename field is the LineEdit's own signal, so a
## driver fires that signal instead of typing into a control it cannot focus.
func submit_rename_for_test(value: String) -> void:
	if _rename_edit == null:
		return
	_rename_edit.text = value
	_rename_edit.text_submitted.emit(value)


func toggle_roster() -> void:
	if _roster_open:
		close_roster()
		return
	if _controller == null or not _controller.has_method("work_profile_report"):
		return
	_roster_farm_mode = false
	_roster_open = true
	_controller.cancel_berry_order()
	_roster_panel.visible = true
	_layout_responsive_panels()
	_roster_selection.clear()
	_roster_focus = "colonists"
	_roster_cursor = 0
	_roster_colonist_cursor = 0
	_roster_feedback = ""
	_set_work_binding_view(false)
	_reset_roster_scroll()
	_fill_roster()
	_refresh_management_controls()


## Open the existing roster at an exact resident and job without changing work policy.
func _open_work_for_resident(id: String, job: String) -> void:
	if _controller == null:
		return
	var ids: Array = _controller.call("colonist_ids")
	var index := ids.find(id)
	if index < 0:
		return
	if not _roster_open:
		_on_management_work_pressed()
	if not _roster_open:
		return
	_roster_selection.clear()
	_roster_focus = "colonists"
	_roster_job_index = maxi(0, Text.JOB_ORDER.find(job))
	var settings: Object = _controller.call("work_settings_object")
	if settings != null:
		_move_work_profile_cursor(str(settings.call("profile_of", id)))
	_toggle_colonist(index)


func close_roster() -> void:
	if _renaming:
		_cancel_rename()
	_roster_open = false
	_work_bind_press.clear()
	_roster_row_press.clear()
	_roster_panel.visible = false
	_roster_selection.clear()
	_roster_feedback = ""
	_refresh_management_controls()
	# Nothing about the scroll may outlive the panel, or the next open would start
	# half-way down the list and the game would keep a stale input state.
	_reset_roster_scroll()


func _reset_roster_scroll() -> void:
	_roster_reveal_line = -1
	_roster_reveal_frames = 0
	_roster_reveal_key = ""
	if _roster_scroll != null:
		_roster_scroll.scroll_vertical = 0


## The whole keyboard contract of the panel, in one place so the driver exercises
## the same code a player does.
func press_roster_key(code: int, shift: bool) -> bool:
	if not _roster_open:
		return false
	if code == KEY_ESCAPE:
		close_roster()
		return true
	match code:
		KEY_TAB:
			_roster_focus = "identities" if _roster_focus == "colonists" else "colonists"
			# The hint lines and the scroll target both belong to the focused list,
			# so the panel has to be rebuilt now rather than on the next refresh.
			_fill_roster()
			return true
		KEY_UP:
			# Each list owns the arrows while it has focus, so the panel never
			# moves a highlight the player is not looking at.
			if _roster_focus == "colonists":
				_move_colonist_cursor(-1)
			else:
				_move_cursor(-1)
			return true
		KEY_DOWN:
			if _roster_focus == "colonists":
				_move_colonist_cursor(1)
			else:
				_move_cursor(1)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if _roster_focus == "colonists":
				_toggle_colonist(_roster_colonist_cursor)
			return true
		KEY_A:
			_assign_selected()
			return true
		KEY_N:
			_new_identity()
			return true
		KEY_E:
			_begin_rename()
			return true
		KEY_D:
			_duplicate_identity()
			return true
		KEY_X:
			_delete_identity()
			return true
		KEY_H:
			close_roster()
			_controller.begin_farm_order(shift)
			return true
		KEY_G:
			close_roster()
			_controller.begin_berry_order(shift)
			return true
		KEY_Y:
			_controller.set_emergency_foraging(not _controller.work_settings.emergency_foraging)
			_fill_roster()
			return true
		KEY_J:
			_roster_job_index = (_roster_job_index + 1) % Text.JOB_ORDER.size()
			_fill_roster()
			return true
		KEY_0, KEY_1, KEY_2, KEY_3, KEY_4:
			if _roster_focus == "colonists":
				_toggle_colonist(code - KEY_1)
			else:
				_set_level(code - KEY_0)
			return true
		KEY_KP_0, KEY_KP_1, KEY_KP_2, KEY_KP_3, KEY_KP_4:
			if _roster_focus == "colonists":
				_toggle_colonist(code - KEY_KP_1)
			else:
				_set_level(code - KEY_KP_0)
			return true
	return false


func _toggle_colonist(index: int) -> void:
	var ids: Array = _controller.call("colonist_ids") as Array
	if index < 0 or index >= ids.size():
		return
	# The digit is also a jump: leaving the cursor behind would make the next
	# arrow press move a highlight the player just navigated away from.
	_roster_colonist_cursor = index
	var id: String = str(ids[index])
	if _roster_selection.has(id):
		_roster_selection.erase(id)
	else:
		_roster_selection.append(id)
	_fill_roster()


func _move_colonist_cursor(delta: int) -> void:
	var ids: Array = _controller.call("colonist_ids") as Array
	if ids.is_empty():
		return
	_roster_colonist_cursor = clampi(_roster_colonist_cursor + delta, 0, ids.size() - 1)
	_fill_roster()


func _move_cursor(delta: int) -> void:
	var rows: Array = _controller.call("work_profile_report") as Array
	if rows.is_empty():
		return
	_roster_cursor = clampi(_roster_cursor + delta, 0, rows.size() - 1)
	_fill_roster()


func _cursor_profile_id() -> String:
	var rows: Array = _controller.call("work_profile_report") as Array
	if rows.is_empty():
		return ""
	var index: int = clampi(_roster_cursor, 0, rows.size() - 1)
	return str((rows[index] as Dictionary).get("id", ""))


func _assign_selected() -> void:
	if _roster_selection.is_empty():
		_roster_feedback = tr("Select at least one colonist first")
		_fill_roster()
		return
	var profile_id: String = _cursor_profile_id()
	if profile_id == "":
		_roster_feedback = tr("No identity selected")
		_fill_roster()
		return
	var result: Dictionary = _controller.call("assign_work_profile",
		_roster_selection.duplicate(), profile_id) as Dictionary
	if not bool(result.get("ok", false)):
		_roster_feedback = Text.identity_error(str(result.get("error", "")))
	else:
		_roster_feedback = tr("Assigned %d colonists to %s") % [
			int(result.get("moved", 0)), str(result.get("name", ""))]
		_roster_selection.clear()
	_fill_roster()


func _new_identity() -> void:
	var name: String = tr("Default")
	var count: int = (_controller.call("work_profile_report") as Array).size()
	var result: Dictionary = _controller.call("create_work_profile",
		"%s %d" % [name, count + 1]) as Dictionary
	if not bool(result.get("ok", false)):
		_roster_feedback = Text.identity_error(str(result.get("error", "")))
		_fill_roster()
		return
	_roster_focus = "identities"
	var rows: Array = _controller.call("work_profile_report") as Array
	for i in rows.size():
		if str((rows[i] as Dictionary).get("id", "")) == str(result.get("id", "")):
			_roster_cursor = i
			break
	_roster_feedback = tr("Created %s") % str(result.get("name", ""))
	_fill_roster()


## Renaming is the one action that needs free text, so it uses a real LineEdit
## instead of inventing a letter-by-letter editor.
func _begin_rename() -> void:
	var profile_id: String = _cursor_profile_id()
	if profile_id == "":
		return
	_renaming = true
	_rename_edit.text = ""
	for row_v in (_controller.call("work_profile_report") as Array):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == profile_id:
			_rename_edit.text = str(row.get("name", ""))
			break
	_rename_edit.visible = true
	_rename_edit.grab_focus()
	_rename_edit.select_all()
	_fill_roster()
	_refresh_management_controls()


func _on_rename_submitted(value: String) -> void:
	if not _renaming:
		return
	var profile_id: String = _cursor_profile_id()
	_renaming = false
	_rename_edit.visible = false
	_rename_edit.release_focus()
	if profile_id == "":
		_fill_roster()
		_refresh_management_controls()
		return
	var result: Dictionary = _controller.call("rename_work_profile", profile_id, value) as Dictionary
	if not bool(result.get("ok", false)):
		_roster_feedback = Text.identity_error(str(result.get("error", "")))
	else:
		_roster_feedback = tr("Renamed to %s") % str(result.get("name", ""))
	_fill_roster()
	_refresh_management_controls()


func _cancel_rename() -> void:
	_renaming = false
	_rename_edit.visible = false
	_rename_edit.release_focus()
	_fill_roster()
	_refresh_management_controls()


func _duplicate_identity() -> void:
	var profile_id: String = _cursor_profile_id()
	if profile_id == "":
		return
	var result: Dictionary = _controller.call("duplicate_work_profile", profile_id) as Dictionary
	if not bool(result.get("ok", false)):
		_roster_feedback = Text.identity_error(str(result.get("error", "")))
	else:
		_roster_feedback = tr("Duplicated as %s") % str(result.get("name", ""))
		_roster_focus = "identities"
		var rows: Array = _controller.call("work_profile_report") as Array
		for i in rows.size():
			if str((rows[i] as Dictionary).get("id", "")) == str(result.get("id", "")):
				_roster_cursor = i
				break
	_fill_roster()


func _delete_identity() -> void:
	var profile_id: String = _cursor_profile_id()
	if profile_id == "":
		return
	var result: Dictionary = _controller.call("delete_work_profile", profile_id) as Dictionary
	if not bool(result.get("ok", false)):
		# A refused delete is either "still staffed" (worth a count) or "this is
		# the last identity" (a count of zero would read as a bug).
		var members: int = int(result.get("members", 0))
		if members > 0:
			_roster_feedback = tr("Cannot delete %s: %d members") % [
				str(result.get("name", "")), members]
		else:
			_roster_feedback = Text.identity_error(str(result.get("error", "")))
	else:
		_roster_feedback = tr("%s deleted") % str(result.get("name", ""))
		var rows: Array = _controller.call("work_profile_report") as Array
		_roster_cursor = clampi(_roster_cursor, 0, maxi(rows.size() - 1, 0))
	_fill_roster()


func _set_level(level: int, mouse_input := false) -> void:
	var profile_id: String = _cursor_profile_id()
	if profile_id == "":
		return
	var job: String = marked_job()
	var setter := "set_work_profile_priority"
	if mouse_input and _guide_open and Text.guide_action(_guide_step) == "priority" \
			and _controller.has_method("set_mouse_guide_work_priority"):
		setter = "set_mouse_guide_work_priority"
	if not bool(_controller.call(setter, profile_id, job, level)):
		_roster_feedback = Text.identity_error(str(_settings_error()))
	else:
		_roster_feedback = tr("%s: %s %s (%d colonists)") % [
			_staring_name(profile_id), Text.job_name(job), Text.priority_level(level),
			_member_count(profile_id)]
	_fill_roster()


func _settings_error() -> String:
	var settings: Object = _controller.call("work_settings_object") \
		if _controller.has_method("work_settings_object") else null
	return str(settings.get("last_error")) if settings != null else ""


func _staring_name(profile_id: String) -> String:
	for row_v in (_controller.call("work_profile_report") as Array):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == profile_id:
			return str(row.get("name", ""))
	return ""


func _member_count(profile_id: String) -> int:
	for row_v in (_controller.call("work_profile_report") as Array):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == profile_id:
			return int(row.get("members", 0))
	return 0


func _fill_roster() -> void:
	if _roster_panel == null or _roster_rows == null:
		return
	for label in _farm_order_buttons:
		var button: Button = _farm_order_buttons[label]
		button.text = tr(str(label))
		button.tooltip_text = button.text
	if _emergency_forage_button != null and _controller.work_settings != null:
		_emergency_forage_button.text = tr("Y: emergency foraging ON") if _controller.work_settings.emergency_foraging \
			else tr("Y: emergency foraging OFF")
		_emergency_forage_button.tooltip_text = _emergency_forage_button.text
	if _sowing_pause_button != null and _controller.work_settings != null:
		_sowing_pause_button.text = tr("Colony: resume automatic sowing") if _controller.work_settings.sowing_paused \
			else tr("Colony: pause automatic sowing")
		_sowing_pause_hint.text = tr("Mature crops and manual planting continue. Individually paused plots stay paused.")
		_sowing_pause_button.tooltip_text = _sowing_pause_hint.text
	var resident_names: Dictionary = {}
	var profiles: Array = _controller.call("work_profile_report")
	var rows: Array = _roster_lines(resident_names, profiles)
	# The body shrinks when identities are deleted, so surplus row labels go away
	# instead of lingering as empty lines that still take vertical space.
	while _roster_row_labels.size() > rows.size():
		var extra: Label = _roster_row_labels.pop_back() as Label
		if extra != null:
			if extra.get_parent() != null:
				extra.get_parent().remove_child(extra)
			extra.queue_free()
	for i in rows.size():
		var record: Dictionary = rows[i] as Dictionary
		var label: Label = _roster_row_label(i)
		var text: String = str(record.get("text", ""))
		# Only touch the text when it really changed: rewriting the same string
		# still asks the container to re-sort, and that would nudge the scroll the
		# player is reading four times a second.
		if label.text != text:
			label.text = text
		var tag: String = str(record.get("tag", ""))
		var identity: bool = tag.begins_with("identity:")
		# An identity row can list every job. Wrap instead of hiding the last
		# priorities; the existing vertical scroll reveals the entire row.
		var wrap := TextServer.AUTOWRAP_WORD_SMART if identity else TextServer.AUTOWRAP_OFF
		var overrun := TextServer.OVERRUN_NO_TRIMMING if identity else TextServer.OVERRUN_TRIM_ELLIPSIS
		if label.autowrap_mode != wrap:
			label.autowrap_mode = wrap
		if label.clip_text == identity:
			label.clip_text = not identity
		if label.text_overrun_behavior != overrun:
			label.text_overrun_behavior = overrun
		label.set_meta("tag", tag)
		label.tooltip_text = tr("Right-click to center on this resident") if tag.begins_with("colonist:") else ""
		label.mouse_filter = (Control.MOUSE_FILTER_PASS if _roster_modes.visible else Control.MOUSE_FILTER_STOP) \
			if identity or tag.begins_with("colonist:") else Control.MOUSE_FILTER_IGNORE
	_refresh_work_mouse_controls(resident_names, profiles)
	_reveal_roster_row(rows)


## One Label per line: a single Label cannot be scrolled row by row, and a row is
## what the viewport has to keep in sight.
func _roster_row_label(index: int) -> Label:
	while _roster_row_labels.size() <= index:
		var label: Label = Label.new()
		label.theme = UI_THEME
		label.name = "Row%d" % _roster_row_labels.size()
		label.add_theme_font_size_override("font_size", 15)
		label.add_theme_color_override("font_color", TEXT_COLOR)
		# Clip rather than grow: a 64-character identity name must not widen the
		# panel until it leaves the screen.
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.gui_input.connect(_on_work_roster_row_input.bind(label))
		label.visible = not _roster_farm_mode
		_roster_rows.add_child(label)
		_roster_row_labels.append(label)
	return _roster_row_labels[index] as Label


## The panel body as one record per line, so the renderer, the test-facing text
## and the scroll target all read the same ordering and the same marks.
func _roster_lines(resident_names: Variant = null, profiles: Variant = null) -> Array:
	var rows: Array = []
	if _controller == null or not _controller.has_method("work_profile_report"):
		return rows
	var ids: Array = _controller.call("colonist_ids") as Array
	if profiles == null:
		profiles = _controller.call("work_profile_report")
	var activity: Dictionary = {}
	var bound_identity: Dictionary = {}
	var display_names: Dictionary = {}
	for entry_v in (_controller.call("work_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		var id := str(entry.get("id", ""))
		activity[id] = Text.roster_activity(entry)
		var label := str(entry.get("display_name", "")).strip_edges()
		display_names[id] = id if label.is_empty() else label
		bound_identity[id] = str(entry.get("profile_name", ""))
	rows.append(_roster_line(tr("COLONISTS") + "   " + (tr("%s: colonist roster") % Text._shortcut(
		"toggle_colonist_roster", "P"))))
	var cursor: int = clampi(_roster_colonist_cursor, 0, maxi(ids.size() - 1, 0))
	for i in ids.size():
		var id: String = str(ids[i])
		var label := str(display_names.get(id, id))
		if resident_names is Dictionary:
			resident_names[id] = label
		var identity: String = str(bound_identity.get(id, ""))
		if identity == "":
			identity = tr("no identity")
		var display := "%s (%s)" % [label, id] if label != id else id
		rows.append(_roster_line(Text.roster_row(i, display, identity,
			str(activity.get(id, "")), _roster_selection.has(id), i == cursor),
			"colonist:%d" % i))
	if _roster_selection.is_empty():
		rows.append(_roster_line(tr("Select at least one colonist first")))
	else:
		rows.append(_roster_line(tr("%d selected") % _roster_selection.size()))
	if _roster_focus == "colonists":
		rows.append(_roster_line(tr("Up/Down: colonist   Enter: select")))
	rows.append(_roster_line(""))
	rows.append(_roster_line(tr("G: mark berry bushes   Shift+G: unmark")))
	rows.append(_roster_line(tr("H: growing zone   Shift+H: remove zone")))
	rows.append(_roster_line(tr("Y: emergency foraging ON") if _controller.work_settings.emergency_foraging
		else tr("Y: emergency foraging OFF")))
	rows.append(_roster_line(tr("WORK IDENTITIES")))
	for i in profiles.size():
		var row: Dictionary = profiles[i] as Dictionary
		rows.append(_roster_line(Text.identity_row(i, str(row.get("name", "")),
			int(row.get("members", 0)), row.get("policy", {}) as Dictionary,
			i == _roster_cursor), "identity:%d" % i))
	rows.append(_roster_line(tr("Shared identity - edits affect every member")))
	rows.append(_roster_line("%s: %s" % [tr("Job"), Text.job_name(marked_job())]))
	rows.append(_roster_line(""))
	if _roster_feedback != "":
		rows.append(_roster_line(_roster_feedback, "feedback"))
	# One hint per line: with both lists the single footer line used to run past
	# the panel edge and clip the delete key.
	if _roster_focus == "identities":
		rows.append(_roster_line(tr("Up/Down: identity") + "   " + tr("0-4: level   J: job")))
	rows.append(_roster_line(tr("A: assign   N: new   E: rename   D: copy   X: delete")))
	return rows


func _roster_line(text: String, tag: String = "") -> Dictionary:
	return {"text": text, "tag": tag}


func _roster_body_text() -> String:
	var lines: Array = []
	for row_v in _roster_lines():
		lines.append(str((row_v as Dictionary).get("text", "")))
	if not lines.is_empty():
		lines.append(_roster_shortcut_text())
	return "\n".join(lines)


func _roster_shortcut_text() -> String:
	return tr("Tab: colonists / identities") + "   " + tr("Esc: close")


## Replaces the roster's single body Label with a scroll view of one Label per
## line. Every other panel keeps its Label; only this one can outgrow the screen.
func _attach_roster_scroll(panel: PanelContainer) -> void:
	var body: Label = panel.get_node_or_null("Body") as Label
	if body != null:
		panel.remove_child(body)
		body.queue_free()
	_roster_scroll = ScrollContainer.new()
	_roster_scroll.theme = UI_THEME
	_roster_scroll.name = "Scroll"
	# Horizontal stays off: rows clip at the panel edge instead of the whole body
	# sliding sideways under a scrollbar the player never asked for.
	_roster_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_roster_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_roster_scroll.follow_focus = false
	_roster_scroll.scroll_started.connect(func() -> void: _roster_row_press.clear())
	_roster_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_roster_contents = VBoxContainer.new()
	panel.add_child(_roster_contents)
	_build_roster_mode_buttons()
	_roster_work_header = VBoxContainer.new()
	_roster_work_header.name = "RosterWorkHeader"
	_roster_contents.add_child(_roster_work_header)
	_build_work_mouse_controls(_roster_work_header)
	_roster_contents.add_child(_roster_scroll)
	# Keep targeting and close shortcuts visible while the list scrolls.
	_roster_shortcut_footer = Label.new()
	_roster_shortcut_footer.name = "RosterShortcutFooter"
	_roster_shortcut_footer.theme = UI_THEME
	_roster_shortcut_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_roster_contents.add_child(_roster_shortcut_footer)
	_roster_rows = VBoxContainer.new()
	_roster_rows.theme = UI_THEME
	_roster_rows.name = "Rows"
	_roster_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Same rhythm the Label used to draw with `line_spacing`.
	_roster_rows.add_theme_constant_override("separation", 6)
	_roster_scroll.add_child(_roster_rows)
	# The same standing orders exposed by G/H in the roster are also available
	# to mouse players. Keep these separate from the cursor-controlled rows.
	_roster_farm_orders = VBoxContainer.new()
	_roster_farm_orders.name = "FarmOrders"
	_roster_rows.add_child(_roster_farm_orders)
	for group in [
		[["GrowZone", "Create growing zone", KEY_H, false], ["RemoveZone", "Remove growing zone", KEY_H, true]],
		[["Harvest", "Mark berry harvest", KEY_G, false], ["UnmarkHarvest", "Cancel berry harvest", KEY_G, true]],
	]:
		var row := HBoxContainer.new()
		_roster_farm_orders.add_child(row)
		for spec in group:
			var label: String = str(spec[1])
			var button: Button = _management_button(str(spec[0]), label, Vector2(0, 30))
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.clip_text = true
			button.tooltip_text = button.text
			button.mouse_filter = Control.MOUSE_FILTER_PASS
			button.pressed.connect(_on_farm_order_pressed.bind(int(spec[2]), bool(spec[3])))
			row.add_child(button)
			_farm_order_buttons[label] = button
	_emergency_forage_button = _management_button("ToggleEmergencyForaging", "Y: emergency foraging OFF", Vector2(0, 30))
	_emergency_forage_button.clip_text = true
	_emergency_forage_button.pressed.connect(func() -> void: press_roster_key(KEY_Y, false))
	_emergency_forage_button.mouse_filter = Control.MOUSE_FILTER_PASS
	_roster_farm_orders.add_child(_emergency_forage_button)
	_sowing_pause_button = _management_button("ToggleAutomaticSowing", "Colony: pause automatic sowing", Vector2(0, 30))
	_sowing_pause_button.clip_text = true
	_sowing_pause_button.pressed.connect(_on_sowing_pause_pressed)
	_sowing_pause_button.mouse_filter = Control.MOUSE_FILTER_PASS
	_roster_farm_orders.add_child(_sowing_pause_button)
	_sowing_pause_hint = Label.new()
	_sowing_pause_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_roster_farm_orders.add_child(_sowing_pause_hint)


func _build_roster_mode_buttons() -> void:
	_roster_modes = HBoxContainer.new()
	_roster_modes.name = "CompactRosterModes"
	_roster_modes.hide()
	_roster_contents.add_child(_roster_modes)
	for option in [
		["WorkOrdersView", "Colonists / Work", _set_roster_farm_mode.bind(false)],
		["FarmOrdersView", "Harvest and Field Orders", _set_roster_farm_mode.bind(true)],
		["CloseWorkPanel", "Close work panel", close_roster],
	]:
		var item := _management_button(option[0], option[1], Vector2(0, 44))
		item.text = option[1]
		item.clip_text = true
		item.tooltip_text = tr(option[1])
		_roster_modes.add_child(item)
		item.pressed.connect(option[2])


func _layout_roster_mode(compact: bool) -> void:
	_roster_modes.visible = compact
	if not compact:
		_roster_farm_mode = false
	# On a short screen the existing header must scroll too, or it takes
	# virtually the entire roster. Larger windows keep the original layout.
	var host := _roster_rows if compact else _roster_contents
	if _roster_work_header.get_parent() != host:
		_roster_work_header.reparent(host, false)
		host.move_child(_roster_work_header, 0 if compact else 1)
	# Short viewports keep navigation and binding actions above the roster's
	# scroll area; revealing a resident cannot hide the explicit confirmation.
	var switch_host := _roster_modes as Control if compact else _roster_work_header
	if _work_mode.get_parent() != switch_host:
		_work_mode.reparent(switch_host, false)
		switch_host.move_child(_work_mode, 1 if compact else 0)
	var binding_host := _roster_contents if compact else _roster_work_header
	if _work_binding_view.get_parent() != binding_host:
		_work_binding_view.reparent(binding_host, false)
		if compact:
			binding_host.move_child(_work_binding_view, _roster_scroll.get_index())
	_work_binding_hint.visible = not compact
	_work_mode.clip_text = compact
	var show_work := not _roster_farm_mode
	_work_mode.visible = show_work
	_work_binding_view.visible = show_work and _work_binding
	if _roster_work_header.visible != show_work:
		_roster_work_header.visible = show_work
		for label: Label in _roster_row_labels:
			label.visible = show_work
	_roster_shortcut_footer.visible = not _roster_farm_mode
	_roster_farm_orders.visible = not compact or _roster_farm_mode
	_roster_scroll.scroll_deadzone = 8 if compact else 0
	_shared_work_grid.touch_drag_limit = float(_roster_scroll.scroll_deadzone)


func _set_roster_farm_mode(show_orders: bool) -> void:
	if not _roster_open or _renaming or not _roster_modes.visible or _roster_farm_mode == show_orders:
		return
	_roster_farm_mode = show_orders
	_layout_roster_mode(true)
	_reset_roster_scroll()
	_fill_roster()
	# Return to the work header without a reveal scroll to a resident below it.
	_roster_reveal_line = -1
	_roster_reveal_frames = 0
	_roster_scroll.scroll_vertical = 0


func _build_work_mouse_controls(parent: VBoxContainer) -> void:
	_work_mode = _management_button("WorkViewSwitch", "Resident assignment", Vector2(0, 29))
	_work_mode.pressed.connect(func() -> void:
		_set_work_binding_view(not _work_binding)
		_fill_roster())
	parent.add_child(_work_mode)
	_work_priority_view = VBoxContainer.new()
	parent.add_child(_work_priority_view)
	_shared_work_grid.name = "SharedWorkGrid"
	_shared_work_grid.identity_selected.connect(_select_grid_identity)
	_shared_work_grid.priority_requested.connect(_edit_grid_priority)
	_work_priority_view.add_child(_shared_work_grid)
	_work_mouse_scope = Label.new()
	_work_mouse_scope.name = "WorkPriorityScope"
	_work_mouse_scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_work_priority_view.add_child(_work_mouse_scope)
	_work_priority_hint = Label.new()
	_work_priority_hint.name = "WorkPriorityHint"
	_work_priority_hint.theme = UI_THEME
	_work_priority_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_work_priority_view.add_child(_work_priority_hint)
	var row := HFlowContainer.new()
	row.name = "WorkPriorityMouse"
	_work_priority_view.add_child(row)
	_work_mouse_job = _management_button("WorkPriorityJob", "Job", Vector2(118, 29))
	_work_mouse_job.pressed.connect(func() -> void: press_roster_key(KEY_J, false))
	row.add_child(_work_mouse_job)
	for level in range(5):
		var button := _management_button("WorkPriority%d" % level, str(level), Vector2(37, 29))
		button.toggle_mode = true
		button.pressed.connect(_set_level.bind(level, true))
		_work_mouse_levels.append(button)
		row.add_child(button)
	_work_binding_view = VBoxContainer.new()
	parent.add_child(_work_binding_view)
	_work_binding_view.hide()
	_work_binding_hint = Label.new()
	_work_binding_hint.text = tr("Select residents below, choose their work identity, then confirm.")
	_work_binding_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_work_binding_view.add_child(_work_binding_hint)
	var binding_actions := HBoxContainer.new()
	_work_binding_view.add_child(binding_actions)
	_work_target = OptionButton.new()
	_work_target.name = "WorkBindingTarget"
	_work_target.focus_mode = Control.FOCUS_NONE
	_work_target.fit_to_longest_item = false
	_work_target.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_work_target.custom_minimum_size.x = 140
	_work_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_work_target.item_selected.connect(_choose_work_binding_target)
	binding_actions.add_child(_work_target)
	_work_mouse_assign = _management_button("WorkAssignSelected", "Assign selected (%d)", Vector2(200, 29))
	_work_mouse_assign.clip_text = true
	_work_mouse_assign.button_down.connect(func() -> void: _work_bind_press = _bind_target())
	_work_mouse_assign.pressed.connect(_confirm_work_binding)
	binding_actions.add_child(_work_mouse_assign)


func _set_work_binding_view(enabled: bool) -> void:
	_work_binding = enabled
	_work_mode.text = tr("Identity priorities") if enabled else tr("Resident assignment")
	_work_mode.tooltip_text = _work_mode.text
	_work_priority_view.visible = not enabled
	_work_binding_view.visible = enabled and not _roster_farm_mode
	_work_bind_press.clear()
	_roster_row_press.clear()
	if enabled:
		_roster_focus = "colonists"
		_roster_reveal_key = ""
	elif _roster_modes.visible:
		_reset_roster_scroll()


func _choose_work_binding_target(index: int) -> void:
	if not _roster_open or not _work_binding or _renaming:
		return
	_move_work_profile_cursor(str(_work_target.get_item_metadata(index)))
	_fill_roster()


func _refresh_work_binding_targets(profiles: Array) -> void:
	var options: Array = []
	for row in profiles:
		options.append([str(row.id), str(row.name)])
	if options != _work_target_rows:
		_work_target_rows = options
		_work_target.clear()
		for option in options:
			_work_target.add_item(option[1])
			_work_target.set_item_metadata(_work_target.item_count - 1, option[0])
	_work_target.select(clampi(_roster_cursor, 0, options.size() - 1) if not options.is_empty() else -1)
	_work_target.disabled = options.is_empty() or _renaming


func _bind_target() -> Array:
	return [_controller.call("work_settings_object"), _cursor_profile_id(), _roster_selection.duplicate()]


func _confirm_work_binding() -> void:
	if _roster_open and _work_binding and not _renaming and _work_bind_press == _bind_target():
		_assign_selected()
	_work_bind_press.clear()


func _select_grid_identity(settings: Object, id: String) -> void:
	if not _roster_open or _renaming or settings != _controller.call("work_settings_object"):
		return
	_move_work_profile_cursor(id)
	_roster_focus = "identities"
	_fill_roster()


func _edit_grid_priority(settings: Object, id: String, job: String, level: int) -> void:
	if not _roster_open or _renaming or settings != _controller.call("work_settings_object"):
		return
	var setter := "set_work_profile_priority"
	if _guide_open and Text.guide_action(_guide_step) == "priority" and _controller.has_method("set_mouse_guide_work_priority"):
		setter = "set_mouse_guide_work_priority"
	if not bool(_controller.call(setter, id, job, level)):
		_controller.show_toast(Text.identity_error(_settings_error()))
	_fill_roster()


func _refresh_work_mouse_controls(resident_names: Dictionary, profiles: Array) -> void:
	if _work_mouse_scope == null or _controller == null:
		return
	_work_mode.disabled = _renaming
	_work_priority_hint.text = tr("Priority: 0 off, 1 highest, 4 lowest")
	_roster_shortcut_footer.text = _roster_shortcut_text()
	var selected: Dictionary = profiles[clampi(_roster_cursor, 0, profiles.size() - 1)] if not profiles.is_empty() else {}
	var profile := str(selected.get("id", ""))
	var profile_name := str(selected.get("name", ""))
	var settings: Object = _controller.call("work_settings_object")
	var members: Array = selected.get("member_ids", [])
	if _work_binding:
		_refresh_work_binding_targets(profiles)
	else:
		_shared_work_grid.present(profiles, resident_names, settings, profile, _renaming)
	# Reuse the live roster names without recomputing work reports. If names
	# coincide, keep a stable ID to distinguish which residents are affected.
	var name_counts: Dictionary = {}
	for label in resident_names.values():
		name_counts[label] = int(name_counts.get(label, 0)) + 1
	var names := PackedStringArray()
	for i in mini(members.size(), 2):
		var id := str(members[i])
		var label := str(resident_names.get(id, id))
		names.append("%s (%s)" % [label, id] if label != id and int(name_counts.get(label, 0)) > 1 else label)
	_work_mouse_scope.text = tr("Editing %s affects %d: %s") % [
		profile_name, members.size(), ", ".join(names)]
	var job := marked_job()
	_work_mouse_job.text = "%s: %s" % [tr("Job"), Text.job_name(job)]
	_work_mouse_job.tooltip_text = tr("Click to change job")
	var current: int = int(settings.call("profile_priority", profile, job)) if settings != null and not profile.is_empty() else -1
	for level in _work_mouse_levels.size():
		var button := _work_mouse_levels[level]
		# Keep the two easily confused choices explicit on the clickable controls.
		button.text = "%d %s" % [level, Text.priority_level(level)] if level < 2 else str(level)
		button.tooltip_text = Text.priority_level(level)
		button.disabled = profile.is_empty() or _renaming
		button.set_pressed_no_signal(level == current)
	_work_mouse_job.disabled = profile.is_empty() or _renaming
	_work_mouse_assign.text = tr("Assign %d to %s") % [_roster_selection.size(), profile_name]
	var selected_names := PackedStringArray()
	for id in _roster_selection:
		selected_names.append(str(resident_names.get(id, id)))
	_work_mouse_assign.tooltip_text = (tr("Assign selected residents to %s") % profile_name) + "\n" + ", ".join(selected_names)
	_work_mouse_assign.disabled = _roster_selection.is_empty() or profile.is_empty() or _renaming


func _move_work_profile_cursor(profile: String) -> void:
	var profiles: Array = _controller.call("work_profile_report")
	for i in profiles.size():
		if str((profiles[i] as Dictionary).get("id", "")) == profile:
			_roster_cursor = i
			return


func _on_work_roster_row_input(event: InputEvent, row: Label) -> void:
	if not _roster_open or _renaming or not event is InputEventMouseButton:
		return
	var tag := str(row.get_meta("tag", ""))
	if _roster_modes.visible and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_roster_row_press = [row, tag, event.global_position]
			return
		var pressed := _roster_row_press
		_roster_row_press = []
		if pressed.size() != 3 or pressed[0] != row or pressed[1] != tag \
				or Vector2(pressed[2]).distance_to(event.global_position) > _roster_scroll.scroll_deadzone:
			return
	elif not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT and tag.begins_with("colonist:"):
		_focus_work_roster_row(int(tag.trim_prefix("colonist:")))
		row.accept_event()
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if tag.begins_with("colonist:"):
		var index := int(tag.trim_prefix("colonist:"))
		var ids: Array = _controller.call("colonist_ids")
		if index < 0 or index >= ids.size():
			return
		_roster_focus = "colonists"
		_toggle_colonist(index)
	elif tag.begins_with("identity:"):
		_roster_cursor = int(tag.trim_prefix("identity:"))
		_roster_focus = "identities"
		_fill_roster()
	else:
		return
	row.accept_event()



func _focus_work_roster_row(index: int) -> bool:
	if _controller == null or not _controller.has_method("focus_work_roster_resident"):
		return false
	var ids: Array = _controller.call("colonist_ids")
	if index < 0 or index >= ids.size():
		return false
	return bool(_controller.call("focus_work_roster_resident", str(ids[index])))

func _on_sowing_pause_pressed() -> void:
	if not _roster_open or _renaming or _controller.work_settings == null:
		return
	_controller.set_sowing_paused(not _controller.work_settings.sowing_paused)
	_fill_roster()


func _on_farm_order_pressed(key: int, erase: bool) -> void:
	if not _roster_open or _renaming:
		return
	press_roster_key(key, erase)
	refresh_now()


## Remember which row must be visible. Recomputing the reveal only when focus, the
## cursor or the body length changed keeps a wheel scroll from being undone by the
## next quarter-second refresh.
func _reveal_roster_row(rows: Array) -> void:
	if _roster_farm_mode or (_roster_modes.visible and not _work_binding):
		return
	var index: int = _roster_reveal_index(rows)
	if index < 0:
		_roster_reveal_line = -1
		_roster_reveal_frames = 0
		return
	var key: String = "%s:%d:%d" % [_roster_focus, index, rows.size()]
	if key == _roster_reveal_key:
		return
	_roster_reveal_key = key
	_roster_reveal_line = index
	# Two frames: the rows are laid out after `_process` in this frame, so the
	# first attempt uses the previous frame's heights and the second corrects it.
	_roster_reveal_frames = 2
	_apply_roster_reveal()


func _roster_reveal_index(rows: Array) -> int:
	var tag: String = "colonist:%d" % _roster_colonist_cursor \
		if _roster_focus == "colonists" else "identity:%d" % _roster_cursor
	for i in rows.size():
		if str((rows[i] as Dictionary).get("tag", "")) == tag:
			return i
	return -1


## Scroll the smallest amount that puts the whole target row inside the viewport.
func _apply_roster_reveal() -> void:
	if _roster_scroll == null:
		return
	if not _roster_open or _roster_reveal_line < 0:
		_roster_reveal_line = -1
		_roster_reveal_frames = 0
		return
	if _roster_reveal_line >= _roster_row_labels.size():
		_roster_reveal_frames = 0
		_roster_reveal_line = -1
		return
	var view: float = _roster_scroll.size.y
	var row: Control = _roster_row_labels[_roster_reveal_line] as Control
	# A zero-height row or viewport means the container has not laid itself out
	# yet; retry on the next frame instead of scrolling to a guess.
	if view <= 0.0 or row == null or row.size.y <= 0.0:
		return
	# Work in content coordinates: the row's offset inside the scrolled column.
	var top: float = row.get_global_rect().position.y \
		- _roster_scroll.get_global_rect().position.y \
		+ float(_roster_scroll.scroll_vertical)
	var bottom: float = top + row.size.y
	var current: float = float(_roster_scroll.scroll_vertical)
	if top < current:
		current = floorf(top)
	elif bottom > current + view:
		current = ceilf(bottom - view)
	# A row pinned to the bottom edge hides the footer, and the footer carries the
	# keys for the list the player is standing in. When the row still fits with the
	# list pulled to its end, go there instead.
	var max_scroll: float = maxf(0.0, _roster_rows.size.y - view)
	if max_scroll > current and top >= max_scroll - 0.5 \
			and bottom <= max_scroll + view + 0.5:
		current = max_scroll
	_roster_scroll.scroll_vertical = int(current)
	if _roster_reveal_frames > 0:
		_roster_reveal_frames -= 1
		if _roster_reveal_frames == 0:
			_roster_reveal_line = -1


# -------------------------------------------------------------------- layout

func _focus_guide_start() -> void:
	if is_instance_valid(_guide_start_button) and _guide_start_button.is_visible_in_tree():
		_guide_start_button.grab_focus()


func _guide_is_materials_step() -> bool:
	return Text.guide_action(_guide_step) == "build"


## These lessons can stay open while the player runs the colony; leave the
## central map available for ordinary workshop and construction commands.
func _guide_docks_at_right() -> bool:
	return _guide_is_materials_step() or Text.guide_action(_guide_step) == "research"


func _layout_guide_panel() -> void:
	var docked := _guide_docks_at_right()
	var body := _guide_panel.get_node("Body") as Label
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if docked else TextServer.AUTOWRAP_OFF
	_guide_panel.anchor_left = 1.0 if docked else 0.5
	_guide_panel.anchor_right = _guide_panel.anchor_left
	_guide_panel.anchor_top = 0.0 if docked else 0.5
	_guide_panel.anchor_bottom = _guide_panel.anchor_top
	if docked:
		var width := minf(354.0, maxf(1.0, get_viewport().get_visible_rect().size.x - 32.0))
		var top := 84.0
		if _sites_label.visible:
			top = maxf(top, _sites_label.offset_top + _sites_label.get_combined_minimum_size().y + 8.0)
		_guide_panel.offset_left = -16.0 - width
		_guide_panel.offset_right = -16.0
		_guide_panel.offset_top = top
		_guide_panel.offset_bottom = top + 200.0
	else:
		_guide_panel.offset_left = -300.0
		_guide_panel.offset_right = 300.0
		var half_height := 150.0
		if _guide_step == 0:
			# The panel aligns its body to the top and Start to the bottom.
			# Reserve their combined height so Start never covers the quick guide.
			var margins := _guide_panel.get_theme_stylebox("panel").get_minimum_size().y
			var stack_height := body.get_combined_minimum_size().y \
				+ _guide_start_button.get_combined_minimum_size().y + margins + 8.0
			half_height = maxf(half_height, ceilf(stack_height * 0.5))
		_guide_panel.offset_top = -half_height
		_guide_panel.offset_bottom = half_height


func _fill_guide() -> void:
	var body: Label = _guide_panel.get_node("Body") as Label
	body.add_theme_constant_override("line_spacing", 2 if _guide_step == 0 else 6)
	body.text = _guide_body_text()
	if _guide_start_button != null:
		_guide_start_button.text = tr("Start playing")
	if _guide_skip_mine_button != null:
		_guide_skip_mine_button.text = tr("Skip optional mining")
		_guide_skip_mine_button.visible = Text.guide_action(_guide_step) == "mine"
	if _guide_build_button != null:
		_guide_build_button.text = tr("Build")
		_guide_build_button.visible = _guide_is_blueprint_step()
	_layout_guide_panel()


func _layout_help_panel() -> void:
	if _help_panel == null:
		return
	var bounds := get_viewport().get_visible_rect().size
	var half_width := minf(380.0, maxf(1.0, (bounds.x - 32.0) * 0.5))
	var half_height := minf(250.0, maxf(1.0, (bounds.y - 24.0) * 0.5))
	_help_panel.offset_left = -half_width
	_help_panel.offset_right = half_width
	_help_panel.offset_top = -half_height
	_help_panel.offset_bottom = half_height


func _fill_help() -> void:
	var body: Label = _help_panel.get_node("Body") as Label
	body.text = _help_body_text()


func _guide_body_text() -> String:
	var total: int = Text.GUIDE_STEPS.size()
	var index: int = clampi(_guide_step, 0, total - 1)
	var lines: Array = [
		tr("WELCOME TO THE FRONTIER"),
		"",
		tr("Step %d of %d: %s") % [index + 1, total, Text.guide_title(index)],
		Text.guide_detail(index),
	]
	if Text.guide_action(index) == "mine":
		lines.append(tr("No ore in sight? N: skip and explore"))
	lines.append("")
	lines.append(tr("Enter: close   F1: controls   N: skip ore step"))
	return "\n".join(lines)


func _help_body_text() -> String:
	return "%s\n\n%s" % [tr("CONTROLS"), "\n".join(Text.help_lines())]


func _set_mouse_through(control: Control) -> void:
	if control == null:
		return
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in control.get_children():
		if child is Control:
			_set_mouse_through(child as Control)


func _status_background() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.set_corner_radius_all(4)
	style.set_content_margin_all(8)
	return style


func _make_label(pos: Vector2, size: int, color: Color) -> Label:
	var label: Label = Label.new()
	# Issue #32: dynamic labels must use the project theme, whose ui_font.tres
	# carries the Chinese fallback. Without this, generated labels would render
	# zh_CN with Godot's default bitmap font.
	label.theme = UI_THEME
	label.position = pos
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("outline_size", 4)
	add_child(label)
	return label


func _make_panel(panel_name: String) -> PanelContainer:
	var panel: PanelContainer = PanelContainer.new()
	panel.theme = UI_THEME
	panel.name = panel_name
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.border_color = PANEL_BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(16)
	panel.add_theme_stylebox_override("panel", style)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -300
	panel.offset_right = 300
	panel.offset_top = -150
	panel.offset_bottom = 150
	var body: Label = Label.new()
	body.theme = UI_THEME
	body.name = "Body"
	body.add_theme_font_size_override("font_size", 15)
	body.add_theme_color_override("font_color", ACCENT_COLOR if panel_name == "FirstEntryGuide" else TEXT_COLOR)
	body.add_theme_constant_override("line_spacing", 6)
	panel.add_child(body)
	add_child(panel)
	panel.visible = false
	return panel
