extends Node2D

## Issue #32: a player action that succeeded. The first-entry guide listens to
## this; it is emitted only from real operation paths, never from a timer or a
## test-only advance function.
signal player_action(action: String)

## MVP-01 development scene controller.
## Wires ChunkView + ChunkStreamer + FogController + colonists + free camera.
## No gameplay systems beyond selection/movement/fog (per spec).
##
## Issue #25: the camera is independent of the colonists. It starts where the
## scene puts it, never follows a selection, and only moves when the player pans
## (WASD/arrows, middle-drag), zooms (wheel) or presses F for a one-shot focus.

const FogControllerScript = preload("res://scripts/world/fog_controller.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ActorLocationPlan = preload("res://scripts/world/actor_location_adoption.gd")
const ACTOR_RESTORE_GIVE_UP_MS := 8000
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const IndustrialOreKinds = preload("res://scripts/world/surface_ore.gd")
const WorldLaunchScript = preload("res://scripts/rules/world_launch.gd")
const Modules := preload("res://scripts/rules/official_mods.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const IndustrialPowerScript = preload("res://scripts/world/power_grid.gd")
const FrontierRules = preload("res://scripts/world/frontier_threats.gd")
var _combat_orders: Dictionary = {}
var _combat_pending: String = ""
var _frontier_runtime = preload("res://scripts/world/frontier_threat_runtime.gd").new()
var _frontier_view = preload("res://scripts/world/frontier_threat_view.gd").new()
const PowerGridScript = IndustrialPowerScript
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ManualStorageIntakeScript = preload("res://scripts/world/manual_storage_intake.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const SimulationClockScript = preload("res://scripts/world/simulation_clock.gd")
const WalkabilityScript = preload("res://scripts/world/walkability.gd")
const NavigationServiceScript = preload("res://scripts/world/navigation_service.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const WorkSchedulerScript = preload("res://scripts/world/work_scheduler.gd")
const WorkDispatch := preload("res://scripts/world/work_dispatch.gd")
const WorkExecution := preload("res://scripts/world/work_execution.gd")
const WorkshopOrders := preload("res://scripts/world/workshop_orders.gd")
const ProductionExecution := preload("res://scripts/world/production_execution.gd")
const ArchitectModeScript = preload("res://scripts/world/architect_mode.gd")
const BlueprintPreviewScript = preload("res://scripts/world/blueprint_preview.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const StockWithdrawal := preload("res://scripts/world/stock_withdrawal.gd")
const MaterialDemand := preload("res://scripts/world/material_demand.gd")
const ProductionInput := preload("res://scripts/world/production_input.gd")
const RecipeTypesScript = preload("res://scripts/world/recipe_types.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
## Direct ingot retrieval retains cargo; the reinforced warehouse can take that same cargo back.
const DIRECT_INGOT_CARGO_ITEMS := [ItemTypesScript.ID_IRON_INGOT, ItemTypesScript.ID_COPPER_INGOT]

## Pass canonical identifiers into the manual rule without loading live
## authored content or the item registry from inside the rule.
const MANUAL_INTAKE_IDENTIFIERS := {
	"food_kind": BuildingTypesScript.TYPE_WOOD_FOOD_BIN,
	"wood_kinds": [BuildingTypesScript.TYPE_WOOD_STORAGE, BuildingTypesScript.TYPE_WOOD_STOREHOUSE],
	"mineral_kind": BuildingTypesScript.TYPE_MINERAL_DEPOT,
	"reinforced_kind": BuildingTypesScript.TYPE_REINFORCED_STOREHOUSE,
	"food_cargo": [FoodConfigScript.FOOD_ITEM_ID, FoodConfigScript.MEAL_ITEM_ID, ItemTypesScript.ID_FOOD_RAW_MEAT],
	"direct_ingots": DIRECT_INGOT_CARGO_ITEMS,
}

const RestConfigScript = preload("res://scripts/world/rest_config.gd")
const RecoveryHealthScript = preload("res://scripts/world/health_config.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")

@export var vision_radius: int = 8
## Issue #25: the camera is independent by default, so selecting or watching a
## colonist never moves it. This export only seeds the runtime flag, which lets
## a scene or `--uf-mvp-no-follow` decide how the world starts; every manual pan
## or zoom clears it again. It is deliberately NOT read anywhere else.
@export var enable_camera_follow: bool = false
## Pan speed in world units per second for WASD / arrow keys. Zoom does not
## change it: the player pans a constant amount of world, not of screen.
@export var camera_pan_speed: float = 320.0
## The formal game entry uses this so a real launch restores its own save when
## one exists. Dev scenes leave it off: they must start from a known clean slot
## unless a test explicitly passes --uf-autoload-save.
@export var autoload_save_if_exists: bool = false
## Jobs a brand-new world starts with, for colonists to begin with. Empty means
## the engine default ("every job off"), which is what every test scene wants:
## a suite must never be fast because the scene quietly turned work on. The
## player-facing scene opts in, because a colony that does nothing until the
## player finds the priority keys is not a working game.
##
## The list order *is* the priority order: the first job listed is the job done
## first (1 = highest, 4 = lowest, see WorkSettings.MIN_PRIORITY). This matters
## because the player HUD shows work but cannot yet reorder it, so the default
## has to be an order that actually finishes what the player placed instead of
## one that gathers forever - see _seed_new_game_jobs().
@export var new_game_jobs: Array[String] = []

var fog: Object = null
var _view: Object = null
var _ore_view: Object = null
var _plant_view: Object = null
var _tree_view: Object = null
## Issue #82 fauna overlay. Optional: the ecology runs and saves without it.
var _fauna_view: Object = null
## Issue #31: ground item overlay. A wood pile used to be real data with no
## pixel, so "chop a tree, carry the log to the blueprint" pointed the player at
## an empty-looking tile. This layer draws one icon per VISIBLE ground stack.
var _item_view: Object = null
var _underground_view = preload("res://scripts/world/underground_view.gd").new()
var _building_view: Node2D = null
var _streamer: Object = null
var _camera: Camera2D = null
## Issue #25 runtime camera state. `enable_camera_follow` is only the scene seed;
## this flag is what gameplay, input and the tests read, and what any manual pan
## or zoom clears.
var _camera_follow: bool = false
var _observed_wildlife_id: String = ""
var _observed_wildlife_tile: Vector2i = Vector2i.ZERO
var _wildlife_observation_dirty: bool = false
## True while the middle mouse button is held down for drag-panning.
var _camera_dragging: bool = false
var _camera_drag_origin: Vector2 = Vector2.ZERO
var _camera_drag_crossed_threshold: bool = false
const CAMERA_DRAG_CHORD_PX: float = 8.0
const WorldTouchGesture = preload("res://scripts/ui/world_touch_gesture.gd")
var _world_touch := WorldTouchGesture.new()
var _colonists: Array = []
## UX-01 keeps the command actor and the inspected object apart. `_selected` is
## the colonist that receives direct orders; `_inspect_target` is only what the
## player is looking at and never changes world state.
var _selected: Object = null
var _world_selected_ids: Array[String] = []
# Only runtime selection identities. Never serialized or shared across worlds.
var _session_control_groups: Dictionary = {}
const CONTROL_GROUP_DOUBLE_RECALL_MS := 400
var _last_keyboard_group_recall_slot := 0
var _last_keyboard_group_recall_ms := 0
const MAX_PENDING_WALK_WAYPOINTS := 4
const GROUP_FORMATION_OFFSETS: Array[Vector2i] = [
		Vector2i.ZERO, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT,
		Vector2i(-1, -1), Vector2i(1, -1), Vector2i(1, 1), Vector2i(-1, 1),
		Vector2i(0, -2), Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0)]
const WALK_WAYPOINT_PATH_BUDGET := 1024
var _walk_waypoints: Dictionary = {}
var _active_walk_waypoints: Dictionary = {}
var _walk_waypoint_turn := 0
const WORLD_SELECTION_DRAG_PX: float = 8.0
var _world_selection_pending := false
var _world_selection_generation := 0
# Screen start only detects physical drag distance. Actual drag geometry
# preserves the world point pressed before a keyboard pan or follow update.
var _world_selection_start := Vector2.ZERO
var _world_selection_world_anchor := Vector2.ZERO
var _world_selection_drag_endpoint: Variant = null
var _world_selection_additive := false
var _world_selection_double_click := false
var _world_selection_crossed_threshold := false
var _world_selection_box: Panel = null
var _inspect_target: Dictionary = {}
var _context_target: Dictionary = {}
# Explicit player direction for the current session only. This is not a work
# assignment and never replaces individual job priorities or existing claims.
var _automatic_research_focus: String = ""
## Revision of existing building geometry, read only by residents in a shelter
## order. No topology scan occurs during ordinary movement or dispatch.
var _shelter_geometry_revision := 0
const SHELTER_ORDER_META := "selected_shelter_order"
const SHELTER_WORK_SOURCE := "civilian_shelter"
var _hud: Object = null
## Short-lived player feedback ("Saved", "Could not save: ..."), in seconds of
## wall time. Never used for gameplay state: losing a toast must not lose a fact.
var _toast_text: String = ""
var _toast_left: float = 0.0

## MVP-03-A build session: menu -> placing -> blueprint. Owns no nodes; the
## preview node below paints whatever it reports.
var architect: Object = null
var _blueprint_preview: Node2D = null
## Explicit cursor for the build preview. A headless test has no reliable mouse
## position, so the controller can pin where the preview looks without faking an
## input event. Play never sets this.
var _architect_cursor: Vector2i = Vector2i.ZERO
var _architect_cursor_pinned: bool = false
# An existing deposit menu can initialize the normal ghost before the mouse
# leaves its action button. The first world movement restores ordinary control.
var _deposit_preview_origin: Variant = null
var _power_cache_signature: String = ""
var _power_cache: Dictionary = {}

## Last pointer position, in viewport pixels, from the input events this node
## received. `_pointer_seen` stays false until the first mouse event, which keeps
## the OS cursor as the fallback for a scene that never sees one.
var _pointer_screen: Vector2 = Vector2.ZERO
var _pointer_seen: bool = false

## One authoritative clock for the whole world. Created here (not in the scene
## file) so every dev scene gets the same service without scene-tree ordering
## problems: the controller ticks it first, then hands its delta to colonists.
var simulation_clock: Object = null

## SDD-09: one shared blocking query and one bounded A* service for every
## future mover (colonists today, monsters/work selectors later).
var walkability: Object = null
var navigation: Object = null
var last_navigation_result: Dictionary = {}

## Test-only time compression (`--uf-sim-scale=<n>`), default 1.0. It multiplies
## the frame delta handed to SimulationClock and nothing else, so the whole
## pipeline (movement, work cycles, needs, dispatch) still runs in its normal
## order — only simulated time passes faster. A capture session needs it because
## one rest cycle is 45000 simulated seconds at the prototype rates; nothing in
## gameplay reads it, and 1.0 is a byte-for-byte no-op.
var simulation_scale: float = 1.0

## UX-02B: player-selected speed is independent of the capture multiplier.
## Both factors feed the same authoritative SimulationClock delta.
const PLAYER_SIMULATION_SPEED_PRESETS: Array[float] = [1.0, 2.0, 3.0]
var _player_simulation_speed: float = 1.0

## Eight-neighbour approach order. Ties keep the first entry, so the chosen
## approach cell is deterministic for a given colonist position.
const APPROACH_ORDER: Array[Vector2i] = [
	Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
	Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1),
]

## Budget for player move commands. Large enough for cross-chunk travel, still
## finite; automated tests can pass a smaller budget to force exhaustion.
const MOVE_PATH_BUDGET: int = 4096

## --- Issue #25: independent free camera ------------------------------------
##
## The camera is a plain Camera2D in the colony scene. Panning and zooming touch
## nothing else: no colonist position, no command, no save field. The one shared
## value is the chunk the camera looks at, which ChunkStreamer already uses for
## streaming. Simulation pins come from colonist targets (see
## `_sync_simulation_pins()`), never from the camera, so looking elsewhere cannot
## unload a chunk somebody is still walking or working in.
const CAMERA_ZOOM_MIN: float = 0.5
const CAMERA_ZOOM_MAX: float = 3.0
const CHOSEN_BED_TRAVEL: String = "chosen_bed_travel"
const CHOSEN_GROUND_REST_TRAVEL: String = "chosen_ground_rest_travel"
const GROUND_REST_RANGE := 8
const GROUND_REST_MAX_PATH := 18
var _ground_rest_tool_actor: String = ""
const RECOVERY_BED_TRAVEL := "chosen_recovery_bed_travel"
const RECOVERY_BED_REST := "chosen_recovery_bed_rest"
const CAMERA_ZOOM_STEP: float = 1.15

## --- SDD-01 autonomous work (Issue #16) ------------------------------------
##
## A dispatch pass runs at most once per WORK_DISPATCH_INTERVAL seconds of
## simulation time and only while the clock advances. It never runs A* on an
## unbounded candidate set: the candidate list is capped, and one colonist may
## spend at most WORK_MAX_PATH_ATTEMPTS path queries before it waits for the next
## pass. That is the whole "scheduler": no queue, no task graph.
const WORK_DISPATCH_INTERVAL: float = 0.4
## Issue #18: the cap counts real find_path() calls, not candidate targets. One
## mining candidate can spend WORK_APPROACH_PROBES queries (one per interaction
## cell it probes), a research candidate exactly one, so counting targets would
## understate the work by up to 4x.
const WORK_MAX_PATH_ATTEMPTS: int = 6
## How many of an ore tile's eight neighbours may be probed for a reachable
## interaction cell during an automatic assignment.
const WORK_APPROACH_PROBES: int = 4
## Cheaper budget for the short walk from a colonist to an adjacent work cell.
const WORK_PATH_BUDGET: int = 1024
## Player commands may try all eight neighbours: it is one explicit action by a
## human, not a repeated background scan.
const MANUAL_APPROACH_PROBES: int = 8
## Bounded enumeration of remembered ore / research candidates per pass.
const MAX_ORE_CANDIDATES: int = 32
const MAX_RESEARCH_CANDIDATES: int = 16
## MVP-03-B. Hauling is bounded like research: at most this many fetch/deliver
## targets per pass, so a large colony cannot turn one dispatch into an unbounded
## scan of every blueprint and every pile.
const MAX_HAUL_CANDIDATES: int = 8
## Active build sites are few by nature; the cap keeps a pathological colony from
## turning one dispatch pass into an unbounded list.
const MAX_BUILD_CANDIDATES: int = 8
## MVP-04A eating uses the same bounded dispatch budgets as the other jobs; the
## numeric tuning values live in FoodConfig, not here.
const FOOD_TARGET_KEY_PREFIX: String = "eat:"
## How far (in chunks) the haul search looks for a source pile. Matches the
## walkability of a short errand, not a colony-wide logistics network.
const HAUL_SEARCH_CHUNK_RADIUS: int = 3
## MVP-05-A: a minimal retrieval request takes one accepted unit at a time.
## This is an interaction default, not an economic balance value.
const RETRIEVE_UNITS: int = 1
## MVP-05-B: workshops are few by nature (one bench, one recipe), and the cap
## keeps a pathological colony from turning one dispatch pass into an unbounded
## scan. It matches the other job budgets on purpose.
const MAX_PRODUCTION_CANDIDATES: int = 8
## How often a single target may fail its commit before the scheduler stops
## offering it until the slot is reloaded. Without this a stale ore memory would
## re-trigger the same failing cycle every dispatch interval.
const MAX_TARGET_FAILURES: int = 2
## Issue #18: one pass compares same-priority candidates by their real path cost,
## so the whole pass shares a hard cap of find_path() calls. With two colonists
## this is 2 x WORK_MAX_PATH_ATTEMPTS; it exists so a third colonist (or a large
## candidate set) cannot turn one pass into an unbounded path campaign.
const WORK_DISPATCH_PATH_BUDGET: int = 12
## Issue #18: when a path call is refused the ranking is only *partly* measured.
## One string is used for the plan result, the HUD flag and the tests, so the
## diagnostic the player reads is the same one the evidence asserts.
const BUDGET_EXHAUSTED_REASON: String = "path call budget exhausted"
const RANKING_INCOMPLETE_TEXT: String = "ranking incomplete: " + BUDGET_EXHAUSTED_REASON

## MVP-02A: one WorldSave instance per active save slot. The same instance is
## loaded from disk, injected into ChunkStreamer as disk provider and reused by
## every later save, so staged modified chunks are never thrown away.
var _session: Object = null
var _session_slot: String = ""
var _last_switch_error: String = ""
var session_autoload_result: Dictionary = {}

## MVP-02C-A: colony state (buildings + research). It is not a child of the save
## session because the session is swapped on slot changes and hard-dropped on a
## failed load; the controller owns the live copy and hands it to save_world().
var colony: Object = null:
	set(value):
		if colony == value:
			return
		if is_instance_valid(colony) and colony.is_connected("building_changed", _on_stockpile_building_changed):
			colony.disconnect("building_changed", _on_stockpile_building_changed)
		colony = value
		_automatic_research_focus = ""
		if is_instance_valid(colony):
			colony.connect("building_changed", _on_stockpile_building_changed)
		# The previous world may have drawn designations, even if the new one has none.
		if is_instance_valid(_berry_overlay):
			_berry_overlay.queue_redraw()

## SDD-01: per-slot work settings and the central reservation table. Both live
## beside `colony` for the same reason: they belong to the loaded slot, not to
## the save session object.
var work_settings: Object = null
var scheduler: Object = null
## colonist stable id -> {"key": target key, "job": job id}. Runtime only; never
## persisted, because an unfinished assignment must not survive a load.
var _auto_assignments: Dictionary = {}
# A player availability choice for this session only; never saved.
var _off_duty_workers: Dictionary = {}
## colonist stable id -> target key held by a *manual* order. Manual work goes
## through the same reservation table as the scheduler, so the automatic pass
## cannot hand the same ore tile or tech to somebody else while the player is
## using it. Released when the manual target ends, is replaced or cancelled.
var _manual_claims: Dictionary = {}
var _manual_chop_ticket := 0
# One explicit follow-up per worker, bound to the active manual chop ticket.
var _manual_next_chop: Dictionary = {}
var _manual_berry_harvest_ticket := 0
var _manual_mine_ticket := 0
var _manual_hunt_ticket := 0
var _manual_build_ticket := 0
var _manual_sow_ticket := 0
var _manual_farm_seed_fetches: Dictionary = {}
var _manual_carry_harvest: Dictionary = {}
var _manual_research_ticket := 0
var _chosen_bed_ticket := 0
var _personal_meal_ticket := 0
var _named_plank_ticket := 0
var _manual_blueprint_deliveries: Dictionary = {}
var _named_blueprint_log_ticket: int = 0
var _manual_pantry_deposits: Dictionary = {}
var _manual_priority_wood_hauls: Dictionary = {}
var _priority_wood_haul_ticket := 0
var _manual_meal_pickups: Dictionary = {}
var _manual_ingredient_pickups: Dictionary = {}
var _wood_batch_enabled := false
## colonist stable id -> readable reason for the HUD ("no reachable candidate",
## "mining disabled", "manual command"...).
var _work_notes: Dictionary = {}
var _dispatch_timer: float = 0.0
var _dispatch_passes: int = 0
var _stockpile_window_offset := 0
## Issue #21 ecology state: the rate limiter for the plant tick and the stats of
## the most recent one, kept for the HUD and for the evidence.
var _ecology_timer: float = 0.0
var _ecology_last_stats: Dictionary = {}
## Issue #82 fauna tick. Same rate limit as the plant layer, but its own timer:
## the two channels have independent backlogs and must not starve each other.
var _fauna_timer: float = 0.0
var _fauna_last_stats: Dictionary = {}
## Issue #18 diagnostics for the most recent pass: how many real find_path()
## calls and how many candidate costs were measured. Evidence asserts the caps.
var _last_pass_path_calls: int = 0
var _last_pass_cost_samples: int = 0
## How many candidates of the tier being ranked were left without a probe in the
## most recent pass because the shared path budget ran out.
var _last_pass_unmeasured: int = 0
## Issue #18: colonist stable id -> "ranking incomplete: path call budget
## exhausted". Kept apart from `_work_notes` on purpose: a successful assignment
## clears the note, but it must not clear the fact that the order was partial.
var _ranking_incomplete: Dictionary = {}
var _duplicate_ids_reported: bool = false
## target key -> failed commit count. Reset on load / slot switch / new world.
var _failed_targets: Dictionary = {}
## Runtime-only eating targets: colonist id -> {"key","tile"}. Deliberately not
## persisted: after load every colonist reevaluates food and targets, and no
## stale reservation can survive a new process.
var _food_targets: Dictionary = {}
# A player's chosen bed (or interrupted sleep) preserved across meals.
var _bed_resume_after_more_food: Dictionary = {}
# Actual beneficiary from the previous energy tick, keyed by completed bed ID.
# This is transient recovery state, not a resident assignment or save field.
var _bed_recovery_by_id: Dictionary = {}
var _berry_cursor: Dictionary = {}
var _food_cursor: Dictionary = {}
# Per-resident lower bound for the next bounded ground-food window.
var _food_ground_after: Dictionary = {}
var _zoned_berry_after: Dictionary = {}
## Next visible stocked pantry to try after an unsuccessful search window.
var _food_storage_cursor: Dictionary = {}
## Off-tree scene inspection must not allocate an unparented CanvasItem.
@onready var _berry_overlay := preload("res://scripts/ui/berry_orders.gd").new()
## Append-only log of the reasons shown in the HUD. Evidence uses it to prove
## *why* a colonist stopped, after the row already moved on to the next job.
var _note_history: Array = []
## Test-only fault injection for the carry-ledger half of a pickup/drop. The
## ledger is pre-validated, so without this hook the rollback branch is
## unreachable and an amount-based "undo" could pass every ordinary test while
## silently rewriting stack ids. Only the ledger half is injected; by then the
## ground half has really succeeded. Never persisted, default empty in play.
var _inject_transfer_fault: String = ""
## MVP-05-A: the second leg of a player retrieval order is transient work state,
## just like a path or a claim. Cargo/storage are the authoritative ledgers, so
## a save or a load never persists this tile guess.
var _retrieve_orders: Dictionary = {}

## Fail-closed guard. When the requested save slot cannot be loaded, the world is
## NOT started: no chunks are generated, no session is bound and saving is
## refused. Otherwise the scene would build a freshly generated world in memory
## and the first save would overwrite the unreadable-but-still-precious file.
var _load_failed: bool = false
var _load_failed_error: String = ""


var _founder_spawn_tiles: Dictionary = {}
var _actor_location_plan: RefCounted = null
var _actor_location_epoch: int = 0
var _actor_location_started_ms: int = 0
var _actor_location_restore_failed: bool = false


func _ready() -> void:
	add_child(_berry_overlay)
	_underground_view.z_index = 4
	add_child(_underground_view)
	_frontier_view.controller = self
	_frontier_view.z_index = 5
	add_child(_frontier_view)
	# Issue #32: restore the saved language before any player-facing text is
	# built by the HUD. Tests may override it afterwards via PlayerLocale.
	LocaleScript.apply_startup()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-vision="):
			vision_radius = int(arg.substr(16))
		elif arg == "--uf-mvp-no-follow":
			enable_camera_follow = false
		elif arg.begins_with("--uf-sim-scale="):
			# Capture-only knob: see simulation_scale. Clamped so a typo cannot
			# ask for a negative or absurd frame step. The prefix is stripped by
			# name so a length change here can never shift the parsed number.
			var raw_scale: String = arg.trim_prefix("--uf-sim-scale=")
			simulation_scale = clampf(float(raw_scale), 0.01, 100000.0)

	_view = get_node_or_null("TileMapLayer")
	_ore_view = get_node_or_null("OreLayer")
	_plant_view = get_node_or_null("PlantLayer")
	_tree_view = get_node_or_null("TreeLayer")
	_fauna_view = get_node_or_null("FaunaLayer")
	_item_view = get_node_or_null("ItemLayer")
	_building_view = get_node_or_null("BuildingLayer") as Node2D
	_streamer = get_node_or_null("ChunkStreamer")
	_camera = get_node_or_null("Camera2D") as Camera2D
	_camera_follow = enable_camera_follow
	_hud = get_node_or_null("HUD")

	var colonist_root: Node = get_node_or_null("Colonists")
	if colonist_root != null:
		for child in colonist_root.get_children():
			if child is Node2D and child.has_method("command_move"):
				_colonists.append(child)
				_founder_spawn_tiles[str(child.get("stable_id"))] = child.call("world_tile")

	fog = FogControllerScript.new()
	fog.set_circle_radius(vision_radius)
	fog.configure(_view, _streamer)
	fog.set_colonists(_colonists)
	fog.set_resource_view(_ore_view)
	fog.set_plant_view(_plant_view)
	if _view != null and _view.has_method("set_fog_state"):
		_view.call("set_fog_state", fog.state)
	if _ore_view != null and _ore_view.has_method("set_fog_state"):
		_ore_view.call("set_fog_state", fog.state)
	if _plant_view != null and _plant_view.has_method("set_fog_state"):
		_plant_view.call("set_fog_state", fog.state)
	if _streamer != null and _streamer.has_method("set_ore_view"):
		_streamer.call("set_ore_view", _ore_view)
	if _streamer != null and _streamer.has_method("set_plant_view"):
		_streamer.call("set_plant_view", _plant_view)
	if _tree_view != null and _tree_view.has_method("set_fog_state"):
		_tree_view.call("set_fog_state", fog.state)
	if _tree_view != null and fog.has_method("set_tree_view"):
		fog.call("set_tree_view", _tree_view)
	if _streamer != null and _streamer.has_method("set_tree_view"):
		_streamer.call("set_tree_view", _tree_view)
	if _fauna_view != null and _fauna_view.has_method("set_fog_state"):
		_fauna_view.call("set_fog_state", fog.state)
	if _fauna_view != null and fog.has_method("set_fauna_view"):
		fog.call("set_fauna_view", _fauna_view)
	if _streamer != null and _streamer.has_method("set_fauna_view"):
		_streamer.call("set_fauna_view", _fauna_view)
	if _item_view != null and _item_view.has_method("set_fog_state"):
		_item_view.call("set_fog_state", fog.state)
	if _streamer != null and _item_view != null and _item_view.has_method("set_streamer"):
		_item_view.call("set_streamer", _streamer)
	for colonist in _colonists:
		if colonist.has_signal("work_cycle_finished"):
			colonist.work_cycle_finished.connect(_on_work_cycle_finished)

	_make_world_selection_box()
	if not _colonists.is_empty():
		select_colonist(0)

	simulation_clock = SimulationClockScript.new()
	walkability = WalkabilityScript.new()
	navigation = NavigationServiceScript.new()
	navigation.call("configure", walkability)
	for colonist in _colonists:
		(colonist as Object).set("navigation_client", self)

	# Slot-scoped work policy. A fresh world (and any slot whose file predates
	# work settings) starts with both jobs off; _bind_initial_session replaces
	# them when the slot really stores settings.
	work_settings = WorkSettingsScript.new()
	scheduler = WorkSchedulerScript.new()

	# Bind the save session before the streamer's first _process(), so the very
	# first chunk generation already sees the session's modified chunks. Doing
	# this later would let already-generated chunks ignore the disk data.
	_bind_initial_session()
	# The placement gate follows the same live world view as navigation. Doing
	# this before the session is built would leave the first preview unchecked.
	_sync_navigation_bindings()
	_bind_architect()

	# Bind the player HUD only after the save slot and restored colony are live.
	# The HUD scopes its first-entry guide state to session_slot(); binding before
	# _bind_initial_session() supplies an empty key and loses the dismissal flag.
	if _hud != null and _hud.has_method("bind"):
		_hud.call("bind", self)


func _blueprint_remembered_terrain(tile: Vector2i) -> int:
	if fog == null or not _blueprint_tile_is_explored(tile):
		return -1
	return int(fog.state.call("get_remembered_terrain", tile))


func _blueprint_tile_is_explored(tile: Vector2i) -> bool:
	return tile_state(tile) in [ExplorationScript.VISIBLE, ExplorationScript.EXPLORED]


## MVP-03-A: the build session and its preview node. Built in code rather than in
## the scene file so every dev scene and the formal entry share one setup, and a
## scene cannot accidentally ship a session wired to nothing.
func _bind_architect() -> void:
	architect = ArchitectModeScript.new()
	architect.call("set_tile_visibility", _tile_is_visible_for_drill_hint)
	architect.call("set_tile_exploration", _blueprint_tile_is_explored)
	architect.call("set_remembered_terrain", _blueprint_remembered_terrain)
	architect.call("set_colony", colony)
	_blueprint_preview = BlueprintPreviewScript.new()
	_blueprint_preview.name = "BlueprintPreview"
	# The preview reads textures from the building view but owns no state, so a
	# missing building layer only costs the ghost sprite, never the outline.
	_blueprint_preview.call("set_building_view", _building_view)
	_blueprint_preview.call("set_mode", architect)
	add_child(_blueprint_preview)


## Slot-scoped session bootstrap. `--uf-save-slot=<slot>` selects the slot (the
## dev/test scenes default to "default"); `--uf-autoload-save` additionally
## reads the slot from disk at startup, which is the real game-start path.
func _bind_session_visibility(session: Object) -> void:
	fog.call("set_world_bounds", _session_extent(session))
	var rules: Dictionary = session.call("get_bound_rules")
	_wood_batch_enabled = bool(rules.get("enabled", {}).get(Modules.WOOD_BATCH, false))
	Modules.bind_world(rules, fog, _streamer, vision_radius)


func _session_corruption_enabled(session: Object) -> bool:
	if session == null:
		return true
	var rules: Dictionary = session.call("get_bound_rules")
	return bool(rules.get("enabled", {}).get("uf.corruption", true))


func _session_extent(session: Object) -> Object:
	return session.call("world_extent_policy") if session != null and session.has_method("world_extent_policy") else null


## Preserve the current actors, rather than silently teleporting to this
## target. Cold starts use the real scene founders; same-process switches
## check their live positions before touching any current state.
func _finite_adoption_error(session: Object) -> String:
	var bounds: Object = _session_extent(session)
	if bounds == null:
		return ""
	for actor in _colonists:
		var tile: Vector2i = actor.call("world_tile")
		if not bounds.call("contains_tile", tile):
			return "finite world cannot adopt colonist '%s' at %s outside world bounds" % [
				str(actor.get("stable_id")), str(tile)]
	if not bounds.call("contains_chunk", _camera_chunk()):
		return "current camera is outside finite world bounds"
	return ""


func _rebind_session_chunks(session: Object) -> void:
	var bounds: Object = _session_extent(session)
	if walkability != null:
		walkability.call("set_world_bounds", bounds)
	if _streamer == null:
		return
	if _streamer.has_method("rebind_disk_provider"):
		_streamer.call("rebind_disk_provider", session, _session_corruption_enabled(session), bounds)
	elif _streamer.has_method("set_disk_provider"):
		_streamer.call("set_disk_provider", session)


func _sync_finite_transition(previous: Object, target: Object) -> void:
	if _session_extent(previous) == null and _session_extent(target) == null:
		return
	_sync_navigation_bindings()
	if architect != null:
		architect.call("set_colony", colony)


func _exit_tree() -> void:
	Modules.release_world()


func _bind_initial_session() -> void:
	var slot: String = "default"
	var autoload_save: bool = false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-save-slot="):
			slot = str(arg.substr(15))
		elif arg == "--uf-autoload-save":
			autoload_save = true
	var launch: Dictionary = WorldLaunchScript.take(get_tree().root)
	if not launch.is_empty():
		if not bool(launch.get("ok", false)):
			_enter_load_failure("invalid world launch: " + str(launch.get("error", "")))
			return
		slot = str(launch.slot)
		autoload_save = launch.intent == "continue"
	elif autoload_save_if_exists:
		var probe: Object = WorldSaveScript.new(slot)
		if bool(probe.call("has_save_file")):
			autoload_save = true
	_session = WorldSaveScript.new(slot)
	_session_slot = slot
	if launch.get("intent") == "new":
		var configured: Dictionary = _session.call("configure_new_world_mods", launch.enabled, launch.snapshot)
		if not bool(configured.get("ok", false)):
			_enter_load_failure(str(configured.get("error", "could not configure new world MODs")))
			return
	if not autoload_save:
		var extent_error := _finite_adoption_error(_session)
		if not extent_error.is_empty():
			_enter_load_failure(extent_error)
			return
		_bind_session_visibility(_session)
	colony = ColonyStateScript.new()
	_prepare_colony_needs(colony)
	if not autoload_save:
		# The player path: a fresh world from the menu, not start_new_world().
		_seed_new_game_jobs()
	if autoload_save:
		session_autoload_result = _session.call("load_world")
		if not bool(session_autoload_result.get("ok", false)):
			_enter_load_failure(str(session_autoload_result.get("error", "unknown error")))
			return
		var extent_error := _finite_adoption_error(_session)
		if not extent_error.is_empty():
			_enter_load_failure(extent_error)
			return
		# load_world() validates exploration before returning, but validation alone
		# does not restore the live FogController. Apply the persisted memory before
		# the streamer starts loading chunks; otherwise a real process restart starts
		# with only the newly visible area and silently loses the saved fog history.
		_bind_session_visibility(_session)
		var saved_exploration: Variant = session_autoload_result.get("exploration", {})
		if not (saved_exploration is Dictionary) or not apply_exploration(saved_exploration as Dictionary):
			_enter_load_failure("validated exploration payload could not be applied during autoload")
			return
		# Same reasoning for the colony: a validated payload that is never adopted
		# would silently start the session with no buildings and no research.
		var saved_colony: Variant = session_autoload_result.get("colony_state", null)
		if saved_colony == null or not (saved_colony is Object):
			_enter_load_failure("validated colony state was not returned by load_world")
			return
		colony = saved_colony
		# A cargo record whose holder is not in this scene cannot be attached to
		# anybody. Dropping it would silently delete items, so the load fails.
		var holder_error: String = str(colony.call("validate_cargo_holders", _stable_ids()))
		if holder_error != "":
			_enter_load_failure("colony cargo is invalid: " + holder_error)
			return
		var needs_error: String = _prepare_colony_needs(colony)
		if needs_error != "":
			_enter_load_failure(needs_error)
			return
		# Restore the slot's accumulated simulation time before the first frame
		# can advance it. A malformed value fails the world start, like any
		# other corrupt persisted field.
		if not _apply_saved_world_time(session_autoload_result.get("world_time", 0.0)):
			_enter_load_failure("world_time could not be restored: " + str(simulation_clock.get("last_error")))
			return
		# Work settings belong to the slot too. A version 1 (PR #9) index payload
		# is converted here, before the first save could reach the disk.
		var saved_settings: Variant = session_autoload_result.get("work_settings", null)
		if saved_settings == null or not (saved_settings is Object) or not _adopt_work_settings(saved_settings):
			_enter_load_failure("validated work settings could not be applied during autoload")
			return
	_apply_colony_actor_needs()
	_rebind_session_chunks(_session)
	if autoload_save:
		_begin_actor_location_restore()
	# A restored save must show its carried stacks on the colonists right away,
	# not only after the next transfer.
	_sync_cargo_visuals()


## Refuse to run a world we could not read. Streaming is stopped so no
## procedurally generated terrain can stand in for the real save, and the session
## is dropped so nothing can stage or commit into that slot by accident.
func _enter_load_failure(error: String) -> void:
	_clear_wildlife_observation()
	_cancel_actor_location_restore()
	_load_failed = true
	_load_failed_error = error
	_session = null
	_session_slot = ""
	# Drop the colony too: keeping the generated placeholder around would let a
	# later placement mutation look like real state that no file ever held.
	colony = null
	# Same for the work policy and every runtime reservation.
	work_settings = WorkSettingsScript.new()
	if scheduler != null:
		scheduler.call("reset")
	_auto_assignments.clear()
	_off_duty_workers.clear()
	_manual_claims.clear()
	_manual_farm_seed_fetches.clear()
	_manual_carry_harvest.clear()
	_manual_blueprint_deliveries.clear()
	_manual_pantry_deposits.clear()
	_manual_priority_wood_hauls.clear()
	_manual_meal_pickups.clear()
	_manual_ingredient_pickups.clear()
	_retrieve_orders.clear()
	_work_notes.clear()
	_ranking_incomplete.clear()
	_food_targets.clear()
	_bed_resume_after_more_food.clear()
	_bed_recovery_by_id.clear()
	_berry_cursor.clear()
	_food_cursor.clear()
	_food_ground_after.clear()
	_food_storage_cursor.clear()
	_berry_overlay.cancel()
	_ecology_timer = 0.0
	_ecology_last_stats = {}
	if simulation_clock != null:
		simulation_clock.call("reset")
	if _streamer != null:
		if _streamer.has_method("set_disk_provider"):
			_streamer.call("set_disk_provider", null)
		if _streamer.has_method("set_simulation_chunks"):
			_streamer.call("set_simulation_chunks", [])
		_streamer.set_process(false)
	push_error("[ColonyExploration] world not started, save slot could not be loaded: " + error)


func load_failed() -> bool:
	return _load_failed


func load_failed_error() -> String:
	return _load_failed_error


## True while the controller refuses to write. Checked by save_slot().
func save_blocked() -> bool:
	return _load_failed or _actor_location_plan != null or _actor_location_restore_failed


## Explicit recovery: the caller has looked at load_failed_error() and decided to
## abandon that save and start a different world. This is the only way out of the
## blocked state; nothing recovers implicitly.
## Apply the scene's starting policy to a brand-new world. Only called from
## start_new_world: a loaded save brings its own settings and must not be
## overwritten by the scene's defaults.
##
## Issue #52: a new world starts with ONE identity shared by every initial
## colonist, never one identity per colonist. The player is meant to see that
## work policy is a shared thing from the first frame, and the roster is where
## they split it up if they want to.
##
## List order becomes priority: first entry gets MIN_PRIORITY, each later one a
## step lower, clamped at MAX_PRIORITY. Equal priorities look harmless but are
## not: candidates of one rank are ordered by their target key and only the first
## few are measured against a path, so with every job enabled at the same level a
## colonist chops twelve trees before a carried load is ever considered for the
## blueprint three tiles away.
func _seed_new_game_jobs() -> void:
	if work_settings == null:
		return
	_seed_new_game_identity(work_settings)


func _new_game_policy() -> Dictionary:
	var policy: Dictionary = {}
	for i in new_game_jobs.size():
		var job: String = str(new_game_jobs[i])
		if not WorkSettingsScript.is_known_job(job):
			continue
		policy[job] = mini(
			WorkSettingsScript.ENABLED_PRIORITY + i, WorkSettingsScript.MAX_PRIORITY)
	return policy


## The identity exists even when the scene lists no default jobs: every colonist
## must belong to one, and an empty policy is a legal starting point ("nobody
## works until you assign something").
func _seed_new_game_identity(settings: Object) -> bool:
	if settings == null:
		return false
	var profile_id: String = str(settings.call(
		"seed_shared_profile", tr("Default"), _stable_ids(), _new_game_policy()))
	if profile_id == "":
		show_toast(PlayerTextScript.feedback(str(settings.get("last_error"))))
		return false
	return true


func start_new_world(slot: String) -> bool:
	if slot == "":
		_last_switch_error = "start_new_world: empty slot"
		return false
	_clear_wildlife_observation()
	_cancel_actor_location_restore()
	_actor_location_restore_failed = false
	_session = WorldSaveScript.new(slot)
	_session_slot = slot
	_load_failed = false
	_load_failed_error = ""
	_last_switch_error = ""
	_bind_session_visibility(_session)
	colony = ColonyStateScript.new()
	_prepare_colony_needs(colony)
	work_settings = WorkSettingsScript.new()
	_seed_new_game_jobs()
	if scheduler == null:
		scheduler = WorkSchedulerScript.new()
	_reset_runtime_work_state()
	# A new world has no history: its clock starts from zero and is unpaused.
	if simulation_clock == null:
		simulation_clock = SimulationClockScript.new()
	simulation_clock.call("reset")
	_player_simulation_speed = 1.0
	for colonist in _colonists:
		(colonist as Object).call("stop")
	_apply_colony_actor_needs()
	if _streamer != null:
		if _streamer.has_method("set_simulation_chunks"):
			_streamer.call("set_simulation_chunks", [])
		_rebind_session_chunks(_session)
		_streamer.set_process(true)
	return true


func _process(delta: float) -> void:
	if _world_selection_pending and (_world_map_open() or (architect != null and bool(architect.call("active")))):
		_cancel_world_selection_gesture()
	_underground_view.set_colony(colony)
	_sync_navigation_bindings()
	_advance_toast(delta)
	if _actor_location_plan != null:
		_step_actor_location_restore()
		# Do not expose simulation, fog or transient work from template positions.
		return
	if _actor_location_restore_failed:
		return
	_advance_simulation(delta)
	# Pins are recomputed from the colonists' *current* targets, so a finished or
	# cancelled job releases its chunks on the same frame it stopped. This runs
	# before ChunkStreamer._process() (parent before children), so the streamer
	# never unloads a chunk a colonist is still using.
	_sync_simulation_pins()
	if fog != null:
		var changed_visibility: Array = fog.call("refresh_visible")
		if not _observed_wildlife_id.is_empty() and not changed_visibility.is_empty():
			_wildlife_observation_dirty = true
		if work_settings != null and (not work_settings.stockpile_tiles.is_empty() or not work_settings.timber_marks.is_empty()):
			for changed_tile in changed_visibility:
				if work_settings.stockpile_tiles.has(changed_tile) or work_settings.timber_marks.has(changed_tile):
					_berry_overlay.queue_redraw()
					break
	_frontier_view.refresh_threats(colony != null and bool(colony.call("has_living_monsters")))
	# Cheap identity hand-off: the view redraws only when its signature changes,
	# so slot switches and loads need no extra plumbing.
	if _building_view != null and _building_view.has_method("set_colony"):
		_building_view.call("set_colony", colony)
		if _building_view.has_method("animate_doors"):
			_building_view.call("animate_doors", _colonists, simulation_delta())
	if _plant_view != null and _plant_view.has_method("set_occupancy_source"):
		_plant_view.call("set_occupancy_source", colony)
	if _tree_view != null and _tree_view.has_method("set_occupancy_source"):
		_tree_view.call("set_occupancy_source", colony)
	# The build session follows the colony instance, so a slot switch or a reload
	# can never leave it placing into a discarded state.
	if architect != null:
		architect.call("set_colony", colony)
		# Tracking the cursor here instead of in the mouse-motion handler keeps the
		# preview correct when the camera pans under a still cursor.
		if bool(architect.call("placing")):
			if bool(architect.call("dragging")) and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
				architect.call("cancel_drag")
			architect.call("set_origin", _build_cursor_tile())
		else:
			_deposit_preview_origin = null
	# Issue #25: keyboard pan runs on the real frame delta, before the (disabled
	# by default) follow snap, so holding a pan key with follow explicitly turned
	# on pans first and switches follow off for that same frame.
	_handle_camera_keys(delta)
	if not _observed_wildlife_id.is_empty():
		if _world_map_open() or (architect != null and bool(architect.call("active"))):
			_clear_wildlife_observation()
		elif _wildlife_observation_dirty:
			_refresh_wildlife_observation()
	if _camera_follow and _camera != null and _selected != null:
		_set_camera_center((_selected as Node2D).global_position)
	if _world_selection_pending and _world_selection_drag_endpoint != null:
		_refresh_world_selection_box(_world_selection_drag_endpoint)


func actor_location_restore_pending() -> bool:
	return _actor_location_plan != null


func _cancel_actor_location_restore() -> void:
	_actor_location_epoch += 1
	_actor_location_plan = null


func _allow_actor_location_tile(tile: Vector2i) -> bool:
	# An extreme integer tile may not have a representable engine world center.
	return not _outside_world(tile) and ExplorationScript.world_pos_to_tile(
		ExplorationScript.tile_center_world(tile)) == tile


func _begin_actor_location_restore() -> void:
	_cancel_actor_location_restore()
	_actor_location_restore_failed = false
	if _session == null or _streamer == null or not _streamer.has_method("is_chunk_active"):
		return
	var saved: Variant = _session.call("actor_location_section")
	if saved == null:
		return # No new placement rule for legacy worlds.
	var defaults: Dictionary = {}
	for actor in _colonists:
		if not is_instance_valid(actor):
			continue
		var id: String = str(actor.get("stable_id"))
		if _founder_spawn_tiles.has(id) and bool(colony.call("is_alive", id)):
			defaults[id] = _founder_spawn_tiles[id]
	if defaults.is_empty():
		return
	_actor_location_started_ms = Time.get_ticks_msec()
	_actor_location_plan = ActorLocationPlan.new()
	_actor_location_plan.call("begin", _session_slot, _actor_location_epoch, saved,
		defaults, Callable(self, "_allow_actor_location_tile"))


func _step_actor_location_restore() -> void:
	var elapsed := Time.get_ticks_msec() - _actor_location_started_ms
	var state: Dictionary = _actor_location_plan.call("poll", _session_slot, _actor_location_epoch,
		Callable(_streamer, "is_chunk_active"), Callable(self, "is_tile_walkable"))
	if state.status == "waiting" and elapsed < ACTOR_RESTORE_GIVE_UP_MS:
		_streamer.call("set_simulation_chunks", _actor_location_plan.call("requested_chunks"))
		return
	if state.status == "ready" and bool(_actor_location_plan.call("acknowledge", _session_slot, _actor_location_epoch)):
		for id: String in state.tiles:
			var actor := _colonist_by_id(id) as Node2D
			if is_instance_valid(actor):
				actor.global_position = ExplorationScript.tile_center_world(state.tiles[id])
		_cancel_actor_location_restore()
		_sync_simulation_pins()
		show_toast(tr("Loaded"))
		return
	# The target still owns its saved locations. Unavailable terrain is not an
	# invalid coordinate and must not turn another slot's live actors into a
	# replacement snapshot. Leave this world inert until a reload/exit.
	_actor_location_restore_failed = true
	_cancel_actor_location_restore()
	_streamer.call("set_simulation_chunks", [])


## One authoritative tick per frame: the clock decides the delta, then every
## colonist consumes exactly that value for both movement and work. A world
## that failed to load is never simulated.
func _advance_simulation(delta: float) -> void:
	if simulation_clock == null:
		simulation_clock = SimulationClockScript.new()
	if _load_failed:
		simulation_clock.call("advance", 0.0)
		return
	var sim_delta: float = float(simulation_clock.call(
		"advance", delta * simulation_scale * _player_simulation_speed))
	for colonist in _colonists:
		if colonist != null and colonist.has_method("simulate"):
			if sim_delta > 0.0 and colonist.work_kind == "emergency_forage":
				var named: bool = colonist.work_source == "manual"
				if not safe_forage_cell(colonist.work_tile, colonist.world_tile(), named):
					colonist.stop()
					if named:
						var id: String = colonist.stable_id
						_release_manual(id)
						_note(id, "unsafe berry route")
					else:
						_release_auto(colonist, "unsafe berry route")
			var actor_delta: float = sim_delta
			if colonist.work_kind in ["scan", "drill"] and not bool(colonist.get("has_move_target")):
				var device_id: String = str(colonist.get("work_building_id"))
				if colony == null or not bool(colony.call("has_building", device_id)):
					_fail_work_target(colonist, "Industrial device was removed")
				elif not _industrial_powered(device_id):
					actor_delta = 0.0
			colonist.call("simulate", actor_delta)
	# Work dispatch consumes the same clock value. A paused frame (0.0) neither
	# assigns new work nor advances the interval, so pausing cannot "bank" passes.
	if sim_delta > 0.0:
		_tick_work(sim_delta)
		_tick_ecology(sim_delta)
		_tick_fauna(sim_delta)
		if _frontier_runtime.tick(self, sim_delta):
			_tick_combat_orders()


## Issue #21: the plant layer advances on the same authoritative clock. A paused
## frame never reaches this function (it is called under `sim_delta > 0`), so
## nothing grows, disperses or dies while the simulation is stopped.
##
## The tick interval is a *rate limit*, not a source of time: growth is computed
## from absolute world timestamps, so a missed or delayed tick loses nothing.
const ECOLOGY_TICK_INTERVAL: float = 0.25

func _tick_ecology(sim_delta: float) -> void:
	if _streamer == null or not _streamer.has_method("update_ecology"):
		return
	_ecology_timer += sim_delta
	if _ecology_timer < ECOLOGY_TICK_INTERVAL:
		return
	_ecology_timer = 0.0
	_ecology_last_stats = _streamer.call("update_ecology", simulation_time())


## Issue #82: animals advance on the same authoritative clock, and only there.
## A paused frame never reaches this function, so a herd cannot graze, pair or
## breed while the simulation is stopped, and a closed game simulates nothing at
## all -- the chunk cursor resumes from the saved world time instead.
func _tick_fauna(sim_delta: float) -> void:
	if _streamer == null or not _streamer.has_method("update_fauna"):
		return
	_fauna_timer += sim_delta
	if _fauna_timer < ECOLOGY_TICK_INTERVAL:
		return
	_fauna_timer = 0.0
	_fauna_last_stats = _streamer.call("update_fauna", simulation_time())
	if not _observed_wildlife_id.is_empty():
		_wildlife_observation_dirty = true


## Keep the shared walkability service pointed at the live world objects.
## Session/colony identity can change on load, slot switch or new world; doing
## this once per frame avoids adding navigation updates to every such path.
func _sync_navigation_bindings() -> void:
	if walkability == null:
		walkability = WalkabilityScript.new()
		navigation = NavigationServiceScript.new()
		navigation.call("configure", walkability)
	walkability.call("configure", _streamer, _session, colony, ChunkCoordsScript.SEED)
	# Fauna movement asks the SAME service, not a private copy of the building
	# rules: finished buildings block, blueprints stay passable.
	if _streamer != null and _streamer.has_method("set_fauna_blocked_query"):
		_streamer.call("set_fauna_blocked_query", Callable(self, "fauna_tile_blocked"))
	# SDD-03 §4: preview and commit both ask ColonyState.can_place(); giving it
	# the shared Walkability view is what makes terrain/access legality live.
	if colony != null and colony.has_method("set_placement_provider"):
		colony.call("set_placement_provider", walkability)
	for colonist in _colonists:
		var c: Object = colonist as Object
		if c.get("navigation_client") != self:
			c.set("navigation_client", self)


## Facade used by Colonist path following and by later work/monster systems.
func find_path(start_tile: Vector2i, goal_tile: Vector2i, expansion_budget: int = -1) -> Dictionary:
	if navigation == null:
		_sync_navigation_bindings()
	last_navigation_result = navigation.call("find_path", start_tile, goal_tile, expansion_budget)
	return last_navigation_result


func is_tile_walkable(world_tile: Vector2i) -> bool:
	if walkability == null:
		_sync_navigation_bindings()
	return bool(walkability.call("is_walkable", world_tile))


## Animal entry uses the same terrain and construction rules as residents,
## except that a completed door excludes wildlife. The ecology checks the
## intended destination/diagonal edges, not the animal's current tile.
func fauna_tile_blocked(world_tile: Vector2i) -> bool:
	if walkability == null:
		_sync_navigation_bindings()
	return not bool(walkability.call("is_walkable_for_wildlife", world_tile))


func tile_walkability(world_tile: Vector2i) -> Dictionary:
	if walkability == null:
		_sync_navigation_bindings()
	return walkability.call("check", world_tile)


func navigation_service() -> Object:
	return navigation


func walkability_service() -> Object:
	return walkability


## --- SDD-01: stable colonist identity --------------------------------------

## Stable ids in scene order. This order is only used to *report*; scheduling
## sorts by priority first (see WorkDispatch.ordered_workers), never by array position.
func _stable_ids() -> Array:
	var ids: Array = []
	for colonist in _colonists:
		var c: Object = colonist as Object
		var id: String = str(c.get("stable_id"))
		if id == "":
			id = str(c.call("resolve_stable_id"))
		ids.append(id)
	return ids


func _living_ids() -> Array:
	var ids: Array = []
	for id_value in _stable_ids():
		var id: String = str(id_value)
		if colony == null or not colony.has_method("is_alive") \
				or bool(colony.call("is_alive", id)):
			ids.append(id)
	return ids


## Validate a colony's persisted food ledger against this scene and give every
## current colonist a value when the save predates the food channel. Returns ""
## on success, otherwise the reason a world must not be started.
func _prepare_colony_food(target_colony: Object) -> String:
	if target_colony == null or not target_colony.has_method("ensure_food_values"):
		return "colony state has no food ledger"
	var ids: Array = _stable_ids()
	if target_colony.has_method("validate_food_holders"):
		var error: String = str(target_colony.call("validate_food_holders", ids))
		if error != "":
			return "colony food is invalid: " + error
	target_colony.call("ensure_food_values", ids)
	return ""


## Validate a colony's persisted energy ledger against this scene and give every
## current colonist a value when the save predates the energy channel. Exactly
## the food contract, one channel later: an unknown holder is corruption, a
## missing value is a migration.
func _prepare_colony_energy(target_colony: Object) -> String:
	if target_colony == null or not target_colony.has_method("ensure_energy_values"):
		return "colony state has no energy ledger"
	var ids: Array = _stable_ids()
	if target_colony.has_method("validate_energy_holders"):
		var error: String = str(target_colony.call("validate_energy_holders", ids))
		if error != "":
			return "colony energy is invalid: " + error
	target_colony.call("ensure_energy_values", ids)
	return ""


## Validate and complete the detached target ledger only. In particular, do
## not move, incapacitate, or release claims on any live actor during preflight.
func _prepare_colony_needs(target_colony: Object) -> String:
	# Until dynamic actor restoration lands, the registry records only the
	# existing scene members. Never silently ignore an added resident.
	var scene_ids: Array = _stable_ids()
	for member_id in target_colony.call("population_ids"):
		if not scene_ids.has(member_id):
			return "population member has no runtime actor: " + str(member_id)
	for actor_id in scene_ids:
		var actor: Object = _colonist_by_id(str(actor_id))
		var name: String = str(actor.get("display_name")) if actor != null else str(actor_id)
		if name.strip_edges().is_empty() or name == "Colonist":
			name = str(actor_id)
		if not bool(target_colony.call("ensure_founder_identity", str(actor_id), name)):
			return "could not register founder " + str(actor_id)
	var food_error: String = _prepare_colony_food(target_colony)
	if food_error != "":
		return food_error
	var energy_error: String = _prepare_colony_energy(target_colony)
	if energy_error != "":
		return energy_error
	if not target_colony.has_method("ensure_health_values"):
		return "colony state has no health ledger"
	var ids: Array = _stable_ids()
	if target_colony.has_method("validate_health_holders"):
		var health_error: String = str(target_colony.call("validate_health_holders", ids))
		if health_error != "":
			return "colony health is invalid: " + health_error
	target_colony.call("ensure_health_values", ids)
	return ""


## Synchronize actors only once the target colony has been adopted.
func _apply_colony_actor_needs() -> void:
	for id_value in _stable_ids():
		var id: String = str(id_value)
		var actor: Object = _colonist_by_id(id)
		if not bool(colony.call("is_alive", id)):
			_set_colonist_dead(id)
		elif actor != null and is_instance_valid(actor):
			_sync_living_downed(id)


## Common damage entry for threat systems. ColonyState owns the value and death
## transition; the controller releases every runtime reservation exactly once.
func apply_colonist_damage(colonist_id: String, amount: float) -> float:
	if colony == null or not colony.has_method("apply_damage"):
		return 0.0
	var applied: float = float(colony.call("apply_damage", colonist_id, amount))
	if applied > 0.0:
		if bool(colony.call("is_alive", colonist_id)):
			_sync_living_downed(colonist_id)
		else:
			_set_colonist_dead(colonist_id)
	return applied


## Health, not a transient flag or a job, determines whether a live person
## is down. Apply on damage, real recovery, and exact save adoption.
func _sync_living_downed(id: String) -> void:
	var actor: Object = _colonist_by_id(id)
	if not is_instance_valid(actor) or not bool(colony.call("is_alive", id)):
		return
	var should_be_downed: bool = colony.call("is_downed", id)
	if should_be_downed == bool(actor.get("downed")):
		# Loading can reuse nodes. Clear stale incapacitation on a healthy actor.
		if not should_be_downed and bool(actor.get("incapacitated")):
			actor.call("set_incapacitated", false)
		return
	actor.call("set_downed", should_be_downed)
	if not should_be_downed:
		_note(id, "")
		return
	_bed_resume_after_more_food.erase(id)
	_food_ground_after.erase(id)
	_combat_orders.erase(id)
	_clear_walk_waypoints(id, false)
	_release_auto_by_id(id, "")
	_release_manual(id)
	_note(id, "downed")


func _set_colonist_dead(colonist_id: String) -> void:
	_bed_resume_after_more_food.erase(colonist_id)
	_food_ground_after.erase(colonist_id)
	_combat_orders.erase(colonist_id)
	var colonist: Object = _colonist_by_id(colonist_id)
	if colonist == null or not is_instance_valid(colonist):
		return
	if bool(colonist.get("downed")):
		colonist.call("set_downed", false)
	if colonist.has_method("stop_rest"):
		colonist.call("stop_rest")
	colonist.call("set_incapacitated", true)
	_release_auto_by_id(colonist_id, "")
	_release_manual(colonist_id)
	_note(colonist_id, "dead")
	if _world_selected_ids.has(colonist_id):
		_set_world_selection(_world_selected_ids, selected_colonist_id())


func _colonist_by_id(colonist_id: String) -> Object:
	for colonist in _colonists:
		if str((colonist as Object).get("stable_id")) == colonist_id:
			return colonist as Object
	return null


## Ids used by more than one colonist. A duplicate identity would let two
## colonists share one work policy and one reservation, so dispatch refuses to
## run at all instead of silently merging or guessing.
func duplicate_stable_ids() -> Array:
	var seen: Dictionary = {}
	var duplicates: Dictionary = {}
	for id in _stable_ids():
		var key: String = str(id)
		if seen.has(key):
			duplicates[key] = true
		seen[key] = true
	var out: Array = duplicates.keys()
	out.sort()
	return out


func _adopt_work_settings(settings: Object) -> bool:
	if not _prepare_work_settings(settings):
		return false
	work_settings = settings
	return true


## Brings a decoded settings object into a state that is legal to save and to
## schedule with. Two steps, in this order:
##
## 1. finalize_migration() turns anything older than v5 (per-colonist v2/v3/v4
##    priorities, a v1 index list, or an absent payload) into one identity per
##    current colonist. A real v5 payload is already finalized and this is a
##    no-op.
## 2. validate_against() proves the invariant the scheduler relies on: every
##    colonist in this scene owns exactly one identity that exists. A v5 file
##    that cannot describe everybody is corruption, and the load must fail
##    instead of quietly handing out a default policy.
func _prepare_work_settings(settings: Object) -> bool:
	if settings == null or not settings.has_method("migration_pending"):
		return false
	if not bool(settings.call("finalize_migration", _stable_ids())):
		return false
	if not bool(settings.call("validate_against", _stable_ids())):
		return false
	return true


## Runtime reservations and failed-target counters belong to one world, not to
## the policy: dropping them on load/switch/new world is what keeps a loaded
## slot from inheriting claims nobody holds.
func _reset_runtime_work_state() -> void:
	_camera_follow = false
	_ground_rest_tool_actor = ""
	if _hud != null and _hud.has_method("clear_map_return_view"):
		_hud.call("clear_map_return_view")
	if architect != null:
		architect.call("disarm_mouse_batch")
	_stockpile_window_offset = 0
	_zoned_berry_after.clear()
	_session_control_groups.clear()
	_last_keyboard_group_recall_slot = 0
	_walk_waypoints.clear()
	_active_walk_waypoints.clear()
	_walk_waypoint_turn = 0
	_cancel_world_selection_gesture()
	var previous_primary := selected_colonist_id()
	var initial: Array[String] = []
	if not previous_primary.is_empty():
		initial.append(previous_primary)
	_set_world_selection(initial, previous_primary)
	release_combat_orders()
	for actor in _colonists:
		if str(actor.get("work_kind")) == "attack":
			actor.call("stop")
	# A slot switch must not leave a walking picker on the previous route.
	for worker in _colonists:
		if worker.work_kind in ["forage", "emergency_forage"]:
			worker.stop()
	if scheduler != null:
		scheduler.call("reset")
	_auto_assignments.clear()
	_off_duty_workers.clear()
	_manual_claims.clear()
	_manual_next_chop.clear()
	_manual_farm_seed_fetches.clear()
	_manual_carry_harvest.clear()
	_manual_blueprint_deliveries.clear()
	_manual_pantry_deposits.clear()
	_manual_priority_wood_hauls.clear()
	_manual_meal_pickups.clear()
	_manual_ingredient_pickups.clear()
	_retrieve_orders.clear()
	_work_notes.clear()
	_ranking_incomplete.clear()
	_food_targets.clear()
	_bed_resume_after_more_food.clear()
	_bed_recovery_by_id.clear()
	_berry_cursor.clear()
	_food_cursor.clear()
	_food_ground_after.clear()
	_food_storage_cursor.clear()
	_berry_overlay.cancel()
	_ecology_timer = 0.0
	_ecology_last_stats = {}
	_failed_targets.clear()
	_note_history.clear()
	_dispatch_timer = 0.0
	for colonist in _colonists:
		var c: Object = colonist
		c.set("auto_note", "")
		# MVP-04B: resting is runtime state too. A loaded world re-evaluates the
		# need on its first simulation tick instead of resuming a rest that the
		# file never stored.
		if c.has_method("stop_rest"):
			c.call("stop_rest")


func work_settings_object() -> Object:
	return work_settings


## --- SDD-01: dispatch loop -------------------------------------------------

func _tick_work(sim_delta: float) -> void:
	# MVP-04B runs first: energy decides whether this colonist is available at
	# all, and starting a rest releases an ordinary auto claim before the food
	# need and the dispatch pass get to look at the same colonist.
	_tick_energy(sim_delta)
	# MVP-04A runs on the same authoritative tick as every other job. Hunger is
	# advanced and ordinary auto work is pre-empted BEFORE reconciliation, so a
	# hungry colonist releases its old claim in the same frame it decides to eat.
	_tick_food_state(sim_delta)
	_reconcile_assignments()
	_dispatch_timer -= sim_delta
	if _dispatch_timer > 0.0:
		return
	_dispatch_timer = WORK_DISPATCH_INTERVAL
	# Eating is dispatched first: a hungry colonist is then genuinely busy and
	# the ordinary scheduler skips it. No second work system is introduced.
	_prune_walk_waypoints()
	_dispatch_food()
	_advance_walk_waypoints()
	_dispatch_pass()


## --- MVP-04B: energy and in-place rest -------------------------------------
##
## The authoritative energy value lives in ColonyState, exactly like food. This
## controller advances it by the shared clock and decides whether a colonist is
## resting; the Colonist only carries the activity flag.
##
## Rest is deliberately NOT a work target: it never enters the candidate list,
## never takes a scheduler claim and never emits work_cycle_finished. That is
## what makes "two colonists rest at the same time" true by construction instead
## of by a reservation scheme.

func _tick_energy(sim_delta: float) -> void:
	if colony == null or not colony.has_method("advance_energy"):
		return
	# One step for the whole colony, then one decision per colonist on the value
	# that step produced. A colonist that crosses the threshold this frame starts
	# (or ends) resting in that same frame, so the HUD never shows "25% and
	# working" for a frame after the decision should have been made.
	_bed_recovery_by_id = _live_bed_recovery()
	var sheltered_sleepers: Array = []
	var floored_sleepers: Array = []
	for bed: String in _bed_recovery_by_id:
		var grade := int(colony.call("bed_room_comfort", bed))
		if grade >= ColonyStateScript.BedRoomComfort.SHELTERED:
			var resident: String = str(_bed_recovery_by_id[bed])
			sheltered_sleepers.append(resident)
			if grade == ColonyStateScript.BedRoomComfort.FLOORED:
				floored_sleepers.append(resident)
	colony.call("advance_energy", sim_delta, _resting_ids(), _living_ids(),
		_bed_recovery_by_id.values(), sheltered_sleepers, floored_sleepers)
	_evaluate_rest()


func _resting_ids() -> Array:
	var out: Array = []
	for colonist in _colonists:
		var c: Object = colonist as Object
		if c != null and is_instance_valid(c) and bool(c.get("is_resting")):
			out.append(str(c.get("stable_id")))
	return out


## Start and end rest. Both thresholds come from RestConfig, and a rest that
## already started is kept until the higher one, so the value sitting near a
## single number cannot toggle the activity back and forth.
func _evaluate_rest() -> void:
	for colonist in _colonists:
		var c: Object = colonist as Object
		if c == null or not is_instance_valid(c):
			continue
		var id: String = str(c.get("stable_id"))
		if colony != null and colony.has_method("is_alive") \
				and not bool(colony.call("is_alive", id)):
			c.call("stop_rest")
			continue
		if bool(c.get("downed")) or _combat_orders.has(id):
			continue
		var rest_source := str(c.get("work_source"))
		if rest_source == CHOSEN_GROUND_REST_TRAVEL:
			_advance_ground_rest_trip(c, id)
			continue
		if rest_source in [RECOVERY_BED_TRAVEL, RECOVERY_BED_REST]:
			_advance_recovery_bed(c, id, rest_source == RECOVERY_BED_REST)
			continue
		if rest_source in ["rest_travel", CHOSEN_BED_TRAVEL]:
			if bool(c.get("has_move_target")):
				var goal: Vector2i = c.get("path_goal_tile")
				var bed := _completed_bed_id_at(goal)
				if bed.is_empty():
					c.call("stop")
				elif bool(colony.call("should_seek_food", id)):
					if rest_source == CHOSEN_BED_TRAVEL:
						# Preserve only the player's explicit choice. The normal food
						# cycle rechecks this exact bed after hunger is satisfied.
						_bed_resume_after_more_food[id] = bed
					c.call("stop")
				else:
					continue
			else:
				# A failed explicit trip is not permission to sleep on the ground.
				# The automatic case keeps its current fallback; an explicit case
				# can return to ordinary auto-rest on the next evaluation if tired.
				if rest_source == CHOSEN_BED_TRAVEL and not str(c.get("path_failure")).is_empty():
					c.call("stop")
					_note(id, "")
					if c == _selected:
						show_toast(tr("There is no route to that target"))
					continue
				var failed_goal: Variant = null
				if rest_source == "rest_travel" and not str(c.get("path_failure")).is_empty():
					failed_goal = c.get("path_goal_tile")
				c.call("stop")
				# A blocked automatic trip can still have another reachable bed.
				# Skip the failed destination for this check only; keep its preference.
				if failed_goal != null and not bool(colony.call("should_seek_food", id)) \
						and _try_walk_to_bed(c, failed_goal):
					_note(id, "Going to bed")
					continue
				c.call("start_rest")
				_note(id, "")
				continue
		if bool(c.get("is_resting")):
			if bool(colony.call("should_end_rest", id)):
				_end_rest(c)
			continue
		if not bool(colony.call("should_rest", id)):
			continue
		# A player's direct order outranks the rest need, and an eat cycle that
		# is already running outranks it too. Neither is interrupted here.
		if _manual_command_active(c):
			continue
		if bool(c.get("has_work_target")) and str(c.get("work_kind")) in ["eat", "emergency_forage"]:
			continue
		_start_rest(c)


## True while the colonist is executing an order the player issued, which is the
## only timer-free way to tell "manual move" from "walking to an auto job".
func _manual_command_active(colonist: Object) -> bool:
	if str(colonist.get("work_source")) != "manual":
		return false
	return bool(colonist.get("has_move_target")) or bool(colonist.get("has_work_target"))


## Interrupt ordinary automatic work and rest where the colonist stands.
##
## The reservation is released before the target is dropped so the ore, bench or
## site becomes available on the same pass; `stop()` clears the move, the path
## and any unfinished cycle so nothing keeps accruing (or can be committed)
## while resting.
func _start_rest(colonist: Object) -> void:
	var id: String = str(colonist.get("stable_id"))
	# A tired resident can rest in place while waiting for reachable food.
	# That fallback must not forget the bed chosen before the meal.
	if not bool(colony.call("should_seek_food", id)):
		_bed_resume_after_more_food.erase(id)
	var key: String = _auto_key_of(colonist)
	if key != "":
		_release_auto_by_id(id, key)
	_release_manual(id)
	colonist.call("stop")
	if not bool(colony.call("should_seek_food", id)) and _try_walk_to_bed(colonist):
		_note(id, "Going to bed")
		return
	colonist.call("start_rest")
	# Resting is a state, not a failure: the HUD reads it from `resting`, and a
	# stale "work target ended" line would read as if something went wrong.
	_note(id, "")


## A bed is ordinary persistent construction. Its sleeping tile is its origin.
## Movement and occupancy are derived from live actors; no new save fields.
func _completed_bed_at(tile: Vector2i) -> bool:
	return not _completed_bed_id_at(tile).is_empty()


func _completed_bed_id_at(tile: Vector2i) -> String:
	var record: Dictionary = colony.call("building_at_tile", tile)
	if str(record.get("type", "")) == BuildingTypesScript.TYPE_WOOD_BED \
			and str(record.get("state", "")) == "complete" \
			and Vector2i(int(record.get("x", 0)), int(record.get("y", 0))) == tile:
		return str(record.get("id", ""))
	return ""


func _bed_resting_ids() -> Array:
	return _live_bed_recovery().values()


func _live_bed_recovery() -> Dictionary:
	var occupied: Dictionary = {}
	if colony == null:
		return occupied
	for actor in _colonists:
		if not bool(actor.get("is_resting")):
			continue
		var id: String = str(actor.get("stable_id"))
		if not bool(colony.call("is_alive", id)):
			continue
		var bed := _completed_bed_id_at(actor.call("world_tile"))
		# Same-tick arrivals retain the old deterministic tie-break. Someone
		# already recovering in this bed keeps it while live and still resting.
		if not bed.is_empty() and (not occupied.has(bed) or _bed_recovery_by_id.get(bed) == id):
			occupied[bed] = id
	return occupied


func _occupied_bed_tiles(actor: Object, physically_occupied: Variant = null) -> Dictionary:
	var occupied: Dictionary = {}
	for other in _colonists:
		if other == actor or not is_instance_valid(other) \
				or not bool(colony.call("is_alive", str(other.get("stable_id")))):
			continue
		var other_tile: Vector2i = other.call("world_tile")
		occupied[other_tile] = true
		if physically_occupied is Dictionary:
			physically_occupied[other_tile] = true
		if str(other.get("work_source")) in ["rest_travel", CHOSEN_BED_TRAVEL, RECOVERY_BED_TRAVEL] \
				and bool(other.get("has_move_target")):
			occupied[other.get("path_goal_tile")] = true
	return occupied


func _try_walk_to_bed(actor: Object, skip_tile: Variant = null) -> bool:
	var here: Vector2i = actor.call("world_tile")
	var actor_id := str(actor.get("stable_id"))
	var candidates: Array[Vector2i] = []
	var preferred: Array[Vector2i] = []
	var occupied := _occupied_bed_tiles(actor)
	for bed_id in colony.call("buildings_of_type", BuildingTypesScript.TYPE_WOOD_BED):
		if not bool(colony.call("is_complete", str(bed_id))):
			continue
		var owner := str(colony.call("bed_preference_owner", str(bed_id)))
		if not owner.is_empty() and owner != actor_id:
			continue
		var tile: Vector2i = colony.call("building_origin", str(bed_id))
		if tile != skip_tile and not occupied.has(tile) and here.distance_to(tile) <= RestConfigScript.BED_SEARCH_RADIUS:
			if owner == actor_id:
				preferred.append(tile)
			else:
				candidates.append(tile)
	var attempts: int = 0
	if not preferred.is_empty():
		var own := preferred[0]
		if own == here:
			return false
		attempts += 1
		var own_plan := _plan_direct(here, own, MOVE_PATH_BUDGET)
		if bool(own_plan.get("ok", false)) and not (own_plan.get("path", []) as Array).is_empty() \
				and bool(actor.call("command_path", own_plan.path, ExplorationScript.tile_center_world(own), own, MOVE_PATH_BUDGET)):
			actor.set("work_source", "rest_travel")
			return true
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return here.distance_squared_to(a) < here.distance_squared_to(b))
	var first: Dictionary = {}
	var sheltered: Dictionary = {}
	var inaccessible_room_cells: Dictionary = {}
	for tile in candidates:
		if inaccessible_room_cells.has(tile):
			continue
		if tile == here:
			return false
		if attempts >= RestConfigScript.BED_PATH_ATTEMPTS:
			break
		if not first.is_empty():
			var first_tile: Vector2i = first.tile
			if here.distance_squared_to(tile) != here.distance_squared_to(first_tile):
				break
			if not bool(colony.call("room_at", tile).get("sheltered", false)):
				continue
		attempts += 1
		var plan: Dictionary = _plan_direct(here, tile, MOVE_PATH_BUDGET)
		if not bool(plan.get("ok", false)) or (plan.get("path", []) as Array).is_empty():
			# A real failure alone says nothing about other beds. Only reuse it
			# within this search when completed walls enclose a room with no door
			# and this actor is outside. Distinct rooms still get their own probe.
			if first.is_empty() and attempts < RestConfigScript.BED_PATH_ATTEMPTS:
				var room: Dictionary = colony.call("room_at", tile, true)
				var members: Array = room.get("closed_cells", [])
				if not members.has(here):
					for cell: Vector2i in members:
						inaccessible_room_cells[cell] = true
			continue
		if first.is_empty():
			first = {"tile": tile, "plan": plan}
			if bool(colony.call("room_at", tile).get("sheltered", false)):
				break
		elif is_equal_approx(float(plan.cost), float(first.plan.cost)):
			sheltered = {"tile": tile, "plan": plan}
			break
	for candidate: Dictionary in [sheltered, first]:
		if candidate.is_empty():
			continue
		var tile: Vector2i = candidate.tile
		if bool(actor.call("command_path", candidate.plan.path,
				ExplorationScript.tile_center_world(tile), tile, MOVE_PATH_BUDGET)):
			actor.set("work_source", "rest_travel")
			return true
	return false


## Query before dropping any existing order; deliberate rest uses the same
## destination reservation and arrival/recovery as automatic bed trips.
func _bed_preference_name(resident: String) -> String:
	if resident.is_empty() or colony == null:
		return ""
	var member: Dictionary = colony.call("population_member", resident)
	return str(member.get("name", resident))


func _bed_preference_offer(bed_id: String) -> Dictionary:
	var resident := selected_colonist_id()
	if bed_id.is_empty() or resident.is_empty() or selected_colonist_ids() != [resident] \
			or colony == null or _selected == null or not bool(colony.call("is_alive", resident)):
		return {}
	var bed: Dictionary = colony.call("get_building", bed_id)
	if bed.get("type", "") != BuildingTypesScript.TYPE_WOOD_BED or not is_building_complete(bed_id) \
			or not _building_visible(bed):
		return {}
	var owner := str(colony.call("bed_preference_owner", bed_id))
	if owner == resident:
		return {"bed": bed_id, "resident": resident, "assigned": false}
	if not owner.is_empty() or _occupied_bed_tiles(_selected).has(colony.call("building_origin", bed_id)) \
			or _selected_resident_outside_doorless_bed(bed_id):
		return {}
	return {"bed": bed_id, "resident": resident, "assigned": true}


func _bed_reassignment_offer(bed_id: String) -> Dictionary:
	var resident := selected_colonist_id()
	if colony == null or not is_instance_valid(_selected) or resident.is_empty() \
			or selected_colonist_ids() != [resident] or not bool(colony.call("is_alive", resident)):
		return {}
	var bed: Dictionary = colony.call("get_building", bed_id)
	if str(bed.get("type", "")) != BuildingTypesScript.TYPE_WOOD_BED \
			or not is_building_complete(bed_id) or not _building_visible(bed):
		return {}
	var former := str(colony.call("bed_preference_owner", bed_id))
	if former.is_empty() or former == resident or _selected_resident_outside_doorless_bed(bed_id):
		return {}
	# Include the selected actor too: only unused, unreserved preferences can
	# be shifted. Intent is not permission to interrupt a sleeper or walker.
	var occupied := _occupied_bed_tiles(null)
	var old_bed := str(colony.call("preferred_bed_of", resident))
	if occupied.has(colony.call("building_origin", bed_id)) \
			or (not old_bed.is_empty() and occupied.has(colony.call("building_origin", old_bed))):
		return {}
	return {"bed": bed_id, "former": former, "resident": resident, "old_bed": old_bed}


func _execute_bed_reassignment() -> Dictionary:
	var shown: Dictionary = _context_target.get("offered_bed_reassignment", {})
	_context_target = {}
	if shown.is_empty() or shown != _bed_reassignment_offer(str(shown.get("bed", ""))) \
			or not bool(colony.call("reassign_preferred_bed", shown.bed, shown.former, shown.resident, shown.old_bed)):
		var error := tr("Bed or selection changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	show_toast(tr("Preferred bed reassigned to %s") % _bed_preference_name(str(shown.resident)))
	return {"ok": true, "error": ""}


func _execute_bed_preference() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_bed_preference", {})
	_context_target = {}
	if expected.is_empty() or expected != _bed_preference_offer(str(expected.get("bed", ""))) \
			or not bool(colony.call("set_bed_preference", expected.bed, expected.resident, expected.assigned)):
		var err := tr("Bed or selection changed. Open the menu again.")
		show_toast(err)
		return {"ok": false, "error": err}
	show_toast(tr("Preferred bed assigned to %s") % _bed_preference_name(expected.resident)
		if bool(expected.assigned) else tr("Preferred bed cleared."))
	return {"ok": true, "error": ""}


func _can_recover_in_bed(id: String) -> bool:
	return not id.is_empty() and bool(colony.call("is_alive", id)) \
		and float(colony.call("health_value", id)) < RecoveryHealthScript.MAX_HEALTH \
		and float(colony.call("food_value", id)) > RecoveryHealthScript.RECOVERY_MIN_FOOD


func _stop_recovery_bed(actor: Object, id: String) -> void:
	actor.remove_meta("selected_recovery_bed")
	actor.call("stop")
	_note(id, "")


func _advance_recovery_bed(actor: Object, id: String, resting: bool) -> void:
	var bed := str(actor.get_meta("selected_recovery_bed", ""))
	var destination: Vector2i = colony.call("building_origin", bed)
	var here: Vector2i = actor.call("world_tile")
	if not _can_recover_in_bed(id) or bed.is_empty() or _completed_bed_id_at(destination) != bed \
			or _visible_threat_near_rest(here) \
			or not str(actor.get("path_failure")).is_empty():
		_stop_recovery_bed(actor, id)
	elif resting:
		# Unlike ordinary bed rest, reaching the normal energy stop level is
		# not the end condition for this explicit injury recovery order.
		if not bool(actor.get("is_resting")) or here != destination:
			_stop_recovery_bed(actor, id)
	elif not bool(actor.get("has_move_target")):
		if here != destination or _occupied_bed_tiles(actor).has(destination):
			_stop_recovery_bed(actor, id)
		else:
			actor.call("start_rest")
			actor.set("work_source", RECOVERY_BED_REST)
			_note(id, "")


func _selected_bed_plan(building_id: String, recovery: bool = false, rejection: Variant = null) -> Dictionary:
	if colony == null or not is_instance_valid(_selected) or building_id.is_empty():
		return {}
	var id := selected_colonist_id()
	if selected_colonist_ids() != [id]:
		return {}
	if not bool(colony.call("is_alive", id)) or bool(_selected.get("incapacitated")) or _combat_orders.has(id):
		return {}
	var needs_food := bool(colony.call("should_seek_food", id)) \
		or str(_selected.get("work_kind")) in ["eat", "emergency_forage"]
	if needs_food and (recovery or not rejection is Dictionary):
		return {}
	var well_rested := not recovery and bool(colony.call("should_end_rest", id))
	if recovery:
		if not _can_recover_in_bed(id) or bool(_selected.get("is_resting")) \
				or _visible_threat_near_rest(_selected.call("world_tile")):
			return {}
	elif well_rested and not rejection is Dictionary:
		return {}
	var bed: Dictionary = colony.call("get_building", building_id)
	if bed.is_empty() or str(bed.get("type", "")) != BuildingTypesScript.TYPE_WOOD_BED \
			or not is_building_complete(building_id) or not _building_visible(bed):
		return {}
	var goal: Vector2i = colony.call("building_origin", building_id)
	if tile_state(goal) != ExplorationScript.VISIBLE:
		return {}
	if needs_food:
		rejection["message"] = tr("This resident needs to eat before resting")
		return {}
	# A visible bed may have a travel reservation. It blocks reuse, but is not
	# evidence that someone is visibly on the bed.
	var physically_occupied: Variant = {} if not recovery and rejection is Dictionary else null
	if _occupied_bed_tiles(_selected, physically_occupied).has(goal):
		if physically_occupied is Dictionary and physically_occupied.has(goal):
			rejection["message"] = tr("Another resident is using this bed")
		return {}
	if well_rested:
		rejection["message"] = tr("This resident is well rested and does not need to rest yet")
		rejection["only_ordinary_rest"] = true
		return {}
	if recovery and _visible_threat_near_rest(goal):
		return {}
	var here: Vector2i = _selected.call("world_tile")
	if here == goal:
		return {"tile": goal, "path": []}
	var path: Dictionary = _plan_direct(here, goal, MOVE_PATH_BUDGET)
	if not bool(path.get("ok", false)) or (path.get("path", []) as Array).is_empty():
		return {}
	return {"tile": goal, "path": path["path"]}


## Explain only a proved closed room. An ordinary failed path can also
## mean budget, hunger, fog or temporary occupancy; do not guess from it.
func _selected_resident_outside_doorless_bed(building_id: String) -> bool:
	if colony == null or not is_instance_valid(_selected) or selected_colonist_ids().size() != 1:
		return false
	var id := selected_colonist_id()
	if not bool(colony.call("is_alive", id)) or not is_building_complete(building_id):
		return false
	var tile: Vector2i = colony.call("building_origin", building_id)
	if tile_state(tile) != ExplorationScript.VISIBLE:
		return false
	var room: Dictionary = colony.call("room_at", tile, true)
	var cells: Array = room.get("closed_cells", [])
	return not cells.is_empty() and not cells.has(_selected.call("world_tile"))


func _command_selected_rest_at_bed(building_id: String, recovery: bool = false) -> bool:
	var plan := _selected_bed_plan(building_id, recovery)
	if plan.is_empty():
		return false
	var actor: Object = _selected
	var id := selected_colonist_id()
	var key := _auto_key_of(actor)
	var goal: Vector2i = plan["tile"]
	var path: Array = plan["path"]
	if not path.is_empty():
		if not bool(actor.call("command_path", path, ExplorationScript.tile_center_world(goal),
				goal, MOVE_PATH_BUDGET)):
			return false
		actor.call("stop_rest")
		_mark_chosen_bed_trip(actor, recovery)
	else:
		actor.call("start_rest")
		if recovery:
			_chosen_bed_ticket += 1
			actor.set_meta("chosen_bed_ticket", _chosen_bed_ticket)
			actor.set("work_source", RECOVERY_BED_REST)
	if recovery:
		actor.set_meta("selected_recovery_bed", building_id)
	else:
		actor.remove_meta("selected_recovery_bed")
	if key != "":
		_release_auto_by_id(id, key)
	_release_manual(id)
	_bed_resume_after_more_food.erase(id)
	_note(id, "Going to bed" if not path.is_empty() else "")
	return true


# Both a direct choice and a resumed choice after eating are fresh trips.
func _mark_chosen_bed_trip(actor: Object, recovery: bool = false) -> void:
	_chosen_bed_ticket += 1
	actor.set_meta("chosen_bed_ticket", _chosen_bed_ticket)
	actor.set("work_source", RECOVERY_BED_TRAVEL if recovery else CHOSEN_BED_TRAVEL)


## Rest now before exhaustion, without requiring a bed or overwriting any
## current order. Energy recovery and emergency hunger stay authoritative.
func _can_rest_here(id: String) -> bool:
	return selected_colonist_ids() == [id] and selected_colonist_id() == id and _can_rest_actor_here(id)


func _can_rest_actor_here(id: String) -> bool:
	if colony == null or id.is_empty():
		return false
	var actor := _colonist_by_id(id)
	return is_instance_valid(actor) \
		and bool(colony.call("is_alive", id)) and not bool(actor.get("incapacitated")) \
		and not _is_busy(id) and not _manual_claims.has(id) and not _auto_assignments.has(id) \
		and not _walk_waypoints.has(id) and not _active_walk_waypoints.has(id) \
		and not bool(colony.call("should_seek_food", id)) \
		and not bool(colony.call("should_end_rest", id)) \
		and not _visible_threat_near_rest(actor.call("world_tile"))


## An explicit nearby ground rest shares the ordinary recovery and hunger
## model. This intent lives on the move order, not in a second saved schedule.
func _ground_rest_spot_open(actor: Object, tile: Vector2i) -> bool:
	if tile_state(tile) != ExplorationScript.VISIBLE or not is_tile_walkable(tile) \
			or not building_at(tile).is_empty() or _visible_threat_near_rest(tile):
		return false
	for other in _colonists:
		if other != actor and is_instance_valid(other) \
				and bool(colony.call("is_alive", str(other.get("stable_id")))) and other.call("world_tile") == tile:
			return false
	return true


func _ground_rest_trip_plan(id: String, tile: Vector2i) -> Dictionary:
	if not _can_rest_here(id):
		return {}
	var actor := _colonist_by_id(id)
	var here: Vector2i = actor.call("world_tile")
	if here == tile or here.distance_squared_to(tile) > GROUND_REST_RANGE * GROUND_REST_RANGE \
			or not _ground_rest_spot_open(actor, tile):
		return {}
	var plan := _plan_direct(here, tile, MOVE_PATH_BUDGET)
	var path: Array = plan.get("path", [])
	if not bool(plan.get("ok", false)) or path.is_empty() or path.size() > GROUND_REST_MAX_PATH:
		return {}
	# Use the established visible-threat check on the short measured route.
	for step: Vector2i in path:
		if tile_state(step) != ExplorationScript.VISIBLE or _visible_threat_near_rest(step):
			return {}
	return plan


func _begin_ground_rest_tool() -> Dictionary:
	var id := str(_context_target.get("offered_ground_rest_actor", ""))
	_context_target = {}
	if not _can_rest_here(id):
		return {"ok": false, "error": tr("This nearby resting spot is no longer available")}
	_ground_rest_tool_actor = id
	_cancel_world_selection_gesture()
	show_toast(tr("Click a nearby safe empty square to rest here"))
	return {"ok": true, "error": ""}


func _cancel_ground_rest_tool() -> bool:
	if _ground_rest_tool_actor.is_empty():
		return false
	_ground_rest_tool_actor = ""
	show_toast("", 0.0)
	return true


func _choose_ground_rest_spot(screen_pos: Vector2) -> void:
	var id := _ground_rest_tool_actor
	if selected_colonist_ids() != [id]:
		_cancel_ground_rest_tool()
		return
	var hit := world_hit_at_screen(screen_pos)
	var tile: Vector2i = hit.get("tile", Vector2i.ZERO)
	var plan := _ground_rest_trip_plan(id, tile) if hit.get("kind") == "tile" else {}
	if not plan.is_empty():
		var actor := _colonist_by_id(id)
		if bool(actor.call("command_path", plan.path, ExplorationScript.tile_center_world(tile),
				tile, MOVE_PATH_BUDGET)):
			actor.set("work_source", CHOSEN_GROUND_REST_TRAVEL)
			# Colonist clears its path goal at successful arrival; the
			# destination of this explicit rest intent outlives that path.
			actor.set_meta("chosen_ground_rest_goal", tile)
			_clear_walk_waypoints(id, false)
			_bed_resume_after_more_food.erase(id)
			_note(id, "Going to the chosen rest spot")
			_cancel_ground_rest_tool()
			return
	show_toast(tr("This nearby resting spot is no longer available"))


func _advance_ground_rest_trip(actor: Object, id: String) -> void:
	var goal: Vector2i = actor.get_meta("chosen_ground_rest_goal", Vector2i(2147483647, 2147483647))
	var here: Vector2i = actor.call("world_tile")
	if bool(colony.call("should_seek_food", id)) or bool(colony.call("should_end_rest", id)) \
			or not str(actor.get("path_failure")).is_empty() or int(actor.get("path_replans")) > 0 \
			or _visible_threat_near_rest(here) or not _ground_rest_spot_open(actor, goal):
		actor.remove_meta("chosen_ground_rest_goal")
		actor.call("stop")
		_note(id, "")
		return
	if bool(actor.get("has_move_target")):
		return
	actor.remove_meta("chosen_ground_rest_goal")
	actor.call("stop")
	_note(id, "")
	if here == goal:
		actor.call("start_rest")


func _cancel_ground_rest_offer(id: String) -> Dictionary:
	if id.is_empty() or selected_colonist_ids() != [id] or colony == null \
			or not bool(colony.call("is_alive", id)) or not is_instance_valid(_selected) \
			or bool(_selected.get("incapacitated")) or not bool(_selected.get("has_move_target")) \
			or str(_selected.get("work_source")) != CHOSEN_GROUND_REST_TRAVEL:
		return {}
	return {"resident": id, "serial": int(_selected.get("move_order_serial")), "goal": _selected.get("path_goal_tile")}


func _execute_cancel_ground_rest() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_cancel_ground_rest", {})
	_context_target = {}
	if offered.is_empty() or _cancel_ground_rest_offer(str(offered.resident)) != offered:
		return {"ok": false, "error": tr("This nearby resting spot is no longer available")}
	_selected.remove_meta("chosen_ground_rest_goal")
	_selected.call("stop")
	_note(str(offered.resident), "")
	return {"ok": true, "error": ""}


## Each eligible resident rests in place. No bed reservation or existing
## work/combat order is changed; tired residents can still be fed normally.
func _group_rest_offer(clicked: String) -> Dictionary:
	var selection := selected_colonist_ids()
	if selection.size() < 2 or not selection.has(clicked):
		return {}
	var ready: Array[String] = []
	for id in selection:
		if _can_rest_actor_here(id):
			ready.append(id)
	if ready.is_empty():
		return {}
	return {"selection": selection, "ready": ready}


func _execute_group_rest() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_group_rest", {})
	var clicked := str(_context_target.get("id", ""))
	_context_target = {}
	var live := _group_rest_offer(clicked)
	if offered.is_empty() or live != offered:
		var error := tr("Selection or rest needs changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	for id: String in live.ready:
		_colonist_by_id(id).call("start_rest")
		_note(id, "")
	return {"ok": true, "error": ""}


func _visible_threat_near_rest(here: Vector2i) -> bool:
	# Use the established four-tile civilian warning distance, including
	# adjacent threats where a retreat path might already be unavailable.
	for row: Dictionary in colony.call("living_monsters"):
		var tile := Vector2i(int(row.get("x", 0)), int(row.get("y", 0)))
		if absi(tile.x - here.x) + absi(tile.y - here.y) <= 4 and monster_is_visible(tile):
			return true
	return false


func _cancel_chosen_bed_offer(id: String) -> Dictionary:
	if id.is_empty() or colony == null or not is_instance_valid(_selected) \
			or selected_colonist_ids() != [id] or selected_colonist_id() != id \
			or not bool(colony.call("is_alive", id)) or bool(_selected.get("incapacitated")) \
			or _combat_orders.has(id) or _manual_claims.has(id) or _auto_assignments.has(id):
		return {}
	var ticket := int(_selected.get_meta("chosen_bed_ticket", 0))
	if ticket <= 0:
		return {}
	if str(_selected.get("work_source")) == RECOVERY_BED_REST and bool(_selected.get("is_resting")):
		var bed := str(_selected.get_meta("selected_recovery_bed", ""))
		if not bed.is_empty() and _completed_bed_id_at(_selected.call("world_tile")) == bed:
			return {"actor": id, "ticket": ticket, "bed": bed, "recovery": true}
	if bool(_selected.get("is_resting")) or not bool(_selected.get("has_move_target")) \
			or str(_selected.get("work_source")) not in [CHOSEN_BED_TRAVEL, RECOVERY_BED_TRAVEL]:
		return {}
	return {"actor": id, "ticket": ticket, "goal": _selected.get("path_goal_tile")}


func _execute_cancel_chosen_bed() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_cancel_chosen_bed", {})
	var id := str(_context_target.get("id", ""))
	_context_target = {}
	if offered.is_empty() or offered != _cancel_chosen_bed_offer(id):
		return {"ok": false, "error": tr("Bed options changed. Open the menu again.")}
	if bool(offered.get("recovery", false)):
		_stop_recovery_bed(_selected, id)
	else:
		if str(_selected.get("work_source")) == RECOVERY_BED_TRAVEL:
			_selected.remove_meta("selected_recovery_bed")
		_selected.call("stop")
	_selected.remove_meta("chosen_bed_ticket")
	_note(id, "")
	# The bed's travel intent was represented by the live path. Clearing it
	# frees this bed without blocking the ordinary automatic rest policy.
	return {"ok": true, "error": ""}


## Leave rest. Nothing is released because nothing was reserved: the ordinary
## scheduler re-assigns work on its own next pass, which is the "no new dispatch
## loop" rule of SDD-01 §3.3.
func _end_rest(colonist: Object) -> void:
	if not bool(colonist.get("is_resting")):
		return
	colonist.call("stop_rest")
	var id := str(colonist.get("stable_id"))
	_bed_resume_after_more_food.erase(id)
	_note(id, "")


## --- MVP-04A: food need and eating work provider ---------------------------
##
## The authoritative value lives in ColonyState; this controller only advances
## it by the shared clock, publishes eat targets through the existing scheduler,
## and commits the ground-stack removal together with the food restore.

func _tick_food_state(sim_delta: float) -> void:
	if colony == null or not colony.has_method("advance_food"):
		return
	# Health uses the same simulation step and the pre-drain food value.
	for actor_id_v in _living_ids():
		var actor_id: String = str(actor_id_v)
		var actor: Object = _colonist_by_id(actor_id)
		if actor == null:
			continue
		var change: float = float(colony.call("advance_survival_health", actor_id, sim_delta, bool(actor.get("is_resting"))))
		if change < 0.0 and not bool(colony.call("is_alive", actor_id)):
			_set_colonist_dead(actor_id)
			show_toast(tr("A colonist died of starvation"))
		elif change != 0.0 or bool(actor.get("downed")):
			_sync_living_downed(actor_id)
	colony.call("advance_food", sim_delta, _living_ids())
	for colonist in _colonists:
		var c: Object = colonist as Object
		if c == null or not is_instance_valid(c):
			continue
		var id: String = str(c.get("stable_id"))
		if colony.has_method("is_alive") and not bool(colony.call("is_alive", id)):
			continue
		if not bool(colony.call("should_seek_food", id)):
			continue
		if str(c.get("work_kind")) in ["eat", "emergency_forage"]:
			continue
		# Automatic work yields to an urgent need. A player's direct command is
		# left alone: the existing direct-command contract is unchanged here.
		if bool(c.get("has_work_target")) and str(c.get("work_source")) == "auto":
			c.call("stop")
			_release_auto(c, "food needed")
			_note(id, "looking for food")


## Food targets come from the authoritative active ground stacks, filtered by
## the fog boundary before the bounded list is filled.
##
## SDD-02 §5: an explored tile that is no longer visible may only be used
## through the last observed memory, never by reading its live ChunkData. This
## candidate pass reads real stacks, so it may only ask about tiles that are
## VISIBLE right now. MVP-04A deliberately stops here: there is no ground-item
## memory yet, therefore no hidden berry pile can enter the candidate list, and
## tracking a remembered pile outside the vision radius is out of scope until
## such a memory exists.
func _accept_food_stack(tile: Vector2i, item_type_id: String) -> bool:
	if item_type_id == FoodConfigScript.FOOD_ITEM_ID and not _named_ground_seed_owner(tile).is_empty():
		return false
	if FoodConfigScript.restore_for(item_type_id) <= 0.0:
		return false
	if fog == null or fog.state == null:
		return false
	return int(fog.state.call("get_state", tile)) == ExplorationScript.VISIBLE


func _accept_ground_food_after(tile: Vector2i, item: String, lower_bound: Dictionary) -> bool:
	if not lower_bound.is_empty():
		# Same row/column/item order as ChunkStreamer.active_ground_stacks.
		var previous: Vector2i = lower_bound.tile
		if tile.y < previous.y or (tile.y == previous.y and (tile.x < previous.x \
				or (tile.x == previous.x and item <= str(lower_bound.item_type_id)))):
			return false
	return _accept_food_stack(tile, item)


func _food_target_key(tile: Vector2i) -> String:
	return "%s%d,%d" % [FOOD_TARGET_KEY_PREFIX, tile.x, tile.y]


func _food_candidates(colonist: Object, colonist_id: String,
		pass_budget: Dictionary, stock_sight: Dictionary) -> Array:
	var out: Array = []
	if _streamer == null or not _streamer.has_method("active_ground_stacks"):
		return out
	var lower_bound: Dictionary = _food_ground_after.get(colonist_id, {})
	var raw: Array = _streamer.call("active_ground_stacks", FoodConfigScript.MAX_FOOD_CANDIDATES,
		Callable(self, "_accept_ground_food_after").bind(lower_bound)) as Array
	var from_tile: Vector2i = colonist.call("world_tile")
	var ctx: Dictionary = {"pass": pass_budget, "left": WORK_MAX_PATH_ATTEMPTS, "calls": 0}
	# Stored meals use the same claim and work cycle as ground meals.
	# Limit storage probes so a blocked pantry cannot starve ground searches.
	var storages: Array = []
	var pantry_order := FoodConfigScript.pantry_order()
	for storage_v in colony.call("storage_ids"):
		var storage: String = str(storage_v)
		if not bool(colony.call("is_complete", storage)):
			continue
		var food_item := ""
		for item: String in pantry_order:
			if int(colony.call("storage_total", storage, item)) > 0:
				food_item = item
				break
		if food_item.is_empty():
			continue
		var origin: Vector2i = colony.call("building_origin", storage)
		if fog == null or int(fog.state.call("get_state", origin)) != ExplorationScript.VISIBLE:
			stock_sight["hidden"] = true
			continue
		stock_sight["visible"] = true
		var key: String = "eat:storage:" + storage
		if bool(scheduler.call("is_claimed_by_other", key, colonist_id)):
			continue
		var tile: Vector2i = colony.call("building_interact_tile", storage)
		storages.append({"id": storage, "tile": tile, "key": key, "food_item": food_item})
	storages.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: int = from_tile.distance_squared_to(a["tile"])
		var db: int = from_tile.distance_squared_to(b["tile"])
		return da < db or (da == db and str(a["id"]) < str(b["id"])))
	# Keep the four-probe window, but continue from the next pantry when all
	# attempted entrances were blocked. A hungry colonist must not starve
	# beside reachable food merely because four closer bins are inaccessible.
	if storages.is_empty():
		_food_storage_cursor.erase(colonist_id)
	else:
		var storage_start: int = int(_food_storage_cursor.get(colonist_id, 0)) % storages.size()
		var storage_probes: int = 0
		for i in mini(storages.size(), 4):
			if ctx.left <= 0 or pass_budget.calls >= pass_budget.limit:
				break
			var entry: Dictionary = storages[(storage_start + i) % storages.size()]
			var tile: Vector2i = entry["tile"]
			var plan: Dictionary = _plan_direct(from_tile, tile, FoodConfigScript.FOOD_PATH_BUDGET, ctx)
			storage_probes += 1
			if bool(plan.get("ok", false)):
				out.append({"key": entry["key"], "job": "eat", "tile": tile,
					"storage": entry["id"], "food_item": entry["food_item"], "cost": float(plan.get("cost", 0.0)), "plan": plan})
		if out.is_empty():
			_food_storage_cursor[colonist_id] = (storage_start + storage_probes) % storages.size()
		else:
			_food_storage_cursor.erase(colonist_id)
	# A blocked prefix cannot monopolize every meal search. Resume an
	# unfinished scan before spending any remaining probes on wild bushes.
	var start: int = mini(int(_food_cursor.get(colonist_id, 0)), maxi(0, raw.size() - 1))
	for i in range(start, raw.size()):
		if ctx.left <= 0 or pass_budget.calls >= pass_budget.limit:
			_food_cursor[colonist_id] = i
			return scheduler.sort_by_path_cost(out)
		var entry: Dictionary = raw[i]
		var tile: Vector2i = entry.get("tile", Vector2i.ZERO)
		if int(entry.get("count", 0)) < 1:
			continue
		var key: String = _food_target_key(tile)
		if bool(scheduler.call("is_claimed_by_other", key, colonist_id)):
			continue
		# The ground-food commit already permits eating on the food tile.
		# A resident standing on it does not need a neighboring route.
		var plan: Dictionary = _plan_direct(from_tile, tile, FoodConfigScript.FOOD_PATH_BUDGET, ctx) \
			if from_tile == tile else _plan_adjacent(from_tile, tile,
				FoodConfigScript.FOOD_APPROACH_PROBES, FoodConfigScript.FOOD_PATH_BUDGET, ctx)
		if not bool(plan.get("ok", false)):
			if plan.get("exhausted", false) and i > start:
				# Retry this partially probed pile with a fresh per-worker budget.
				_food_cursor[colonist_id] = i
				return scheduler.sort_by_path_cost(out)
			continue
		out.append({
			"key": key,
			"job": "eat",
			"tile": tile,
			"food_item": str(entry.get("item_type_id", FoodConfigScript.FOOD_ITEM_ID)),
			"cost": float(plan.get("cost", 0.0)),
			"plan": plan,
		})
	_food_cursor.erase(colonist_id)
	if out.is_empty() and raw.size() == FoodConfigScript.MAX_FOOD_CANDIDATES:
		# The whole current window was considered. Search after it on the next
		# dispatch tick, without visiting a second window or spending more A* now.
		var last: Dictionary = raw.back()
		_food_ground_after[colonist_id] = {"tile": last.tile, "item_type_id": last.item_type_id}
	else:
		# A short or empty tail (including stacks disappearing) wraps to the
		# current first window. Always reapply live fog and resource checks.
		_food_ground_after.erase(colonist_id)
	return scheduler.call("sort_by_path_cost", out) as Array


## Standing harvest orders survive regrowth. A mark never authorizes a live
## plant read behind fog, including during a drag or on a newly loaded save.
func cancel_berry_order() -> void:
	_berry_overlay.cancel()


func begin_berry_order(erase: bool) -> void:
	_berry_overlay.begin(erase)


func begin_farm_order(erase: bool) -> void:
	_berry_overlay.begin(erase, true)


func begin_stockpile_order(erase: bool) -> void:
	_begin_architect_zone_tool(erase, false)


func begin_timber_order(erase: bool) -> void:
	_begin_architect_zone_tool(erase, true)


func _begin_architect_zone_tool(erase: bool, timber: bool) -> void:
	var return_to_menu: bool = architect != null and bool(architect.call("menu_open")) \
		and str(architect.call("category")) == "zones"
	if architect != null:
		architect.call("close")
	_berry_overlay.begin(erase, false, not timber, timber)
	_berry_overlay.returns_to_architect = return_to_menu


## User cancel, not a successful designation or a tool launched from the world.
## The HUD consumes the original gesture before the pause controller or map.
func consume_architect_zone_cancel() -> bool:
	if architect == null or not _berry_overlay.active or not _berry_overlay.returns_to_architect:
		return false
	_berry_overlay.cancel()
	architect.call("open_menu")
	show_toast("", 0.0)
	return true


## A timber mark changes only ordinary candidate preference, not reservations.
func _single_timber_priority_offer(tile: Vector2i) -> Dictionary:
	if _load_failed or work_settings == null or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var tree := tree_info(tile)
	var tree_id := int(tree.get("tree_id", 0))
	if tree_id <= 0 or not bool(tree.get("mature", false)) or bool(tree.get("corrupted", false)):
		return {}
	return {"tile": tile, "tree_id": tree_id, "erase": work_settings.timber_marks.has(tile)}


func mark_timber_rect(a: Vector2i, b: Vector2i, erase: bool) -> int:
	if _load_failed or work_settings == null or fog == null:
		return 0
	var rect := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
	var marks: Dictionary = work_settings.timber_marks
	var changed := 0
	if erase:
		for tile: Vector2i in marks.keys():
			if rect.has_point(tile):
				marks.erase(tile)
				changed += 1
	else:
		for key in fog.state.visible_keys():
			var tile := ExplorationScript.tile_from_key(key)
			if not rect.has_point(tile) or marks.has(tile) or _outside_world(tile):
				continue
			var tree := tree_info(tile)
			if int(tree.get("tree_id", 0)) > 0 and bool(tree.get("mature", false)) and not bool(tree.get("corrupted", false)):
				marks[tile] = true
				changed += 1
	if changed > 0:
		work_settings.modified = true
		_berry_overlay.queue_redraw()
	return changed


func _on_stockpile_building_changed(_id: String, _origin: Vector2i) -> void:
	_shelter_geometry_revision += 1
	if is_instance_valid(_berry_overlay) and work_settings != null and not work_settings.stockpile_tiles.is_empty():
		_berry_overlay.queue_redraw()


func _stockpile_ground(tile: Vector2i) -> bool:
	return colony != null and _streamer != null and not _outside_world(tile) \
		and tile_state(tile) == ExplorationScript.VISIBLE and building_at(tile).is_empty() \
		and is_tile_walkable(tile) and not work_settings.farm_marks.has(tile)


func _can_mark_ground_berries_as_stockpile(tile: Vector2i) -> bool:
	return not _load_failed and work_settings != null and not work_settings.stockpile_tiles.has(tile) \
		and _stockpile_ground(tile) and ground_item_count(tile, FoodConfigScript.FOOD_ITEM_ID) > 0


func mark_stockpile_rect(a: Vector2i, b: Vector2i, erase: bool) -> int:
	if _load_failed or work_settings == null or fog == null:
		return 0
	var rect := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
	var marks: Dictionary = work_settings.stockpile_tiles
	var changed := 0
	if erase:
		for tile in marks.keys():
			if rect.has_point(tile):
				marks.erase(tile)
				changed += 1
	else:
		# Iterate visible cells instead of the unbounded drag rectangle.
		for key in fog.state.visible_keys():
			var tile := ExplorationScript.tile_from_key(key)
			if rect.has_point(tile) and not marks.has(tile) and _stockpile_ground(tile):
				marks[tile] = true
				changed += 1
	if changed > 0:
		work_settings.refresh_stockpile_tile_order()
		work_settings.modified = true
		_berry_overlay.queue_redraw()
	return changed


func _can_convert_stockpile_to_farm(tile: Vector2i) -> bool:
	if _load_failed or work_settings == null or not work_settings.stockpile_tiles.has(tile) \
			or work_settings.farm_marks.has(tile) or not _farm_soil_ready(tile):
		return false
	var ground := ground_items_at(tile)
	return bool(ground.get("available", false)) and (ground.get("items", []) as Array).is_empty()


func _execute_convert_stockpile_to_farm() -> Dictionary:
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	var offered := bool(_context_target.get("offered_stockpile_to_farm", false))
	_context_target = {}
	if not offered or not _can_convert_stockpile_to_farm(tile):
		var error := tr("The storage square is no longer empty or suitable for growing.")
		show_toast(error)
		return {"ok": false, "error": error}
	# Both changes are synchronous and leave physical ground/cargo untouched.
	# In-flight deliveries already recheck _stockpile_room before any drop.
	work_settings.stockpile_tiles.erase(tile)
	work_settings.refresh_stockpile_tile_order()
	work_settings.farm_marks[tile] = true
	work_settings.modified = true
	_berry_overlay.queue_redraw()
	return {"ok": true, "error": ""}


func _plantable_farm_tile(tile: Vector2i) -> bool:
	return work_settings != null and not work_settings.stockpile_tiles.has(tile) and _farm_soil_ready(tile)


func _farm_soil_ready(tile: Vector2i) -> bool:
	return colony != null and _streamer != null and tile_state(tile) == ExplorationScript.VISIBLE \
		and building_at(tile).is_empty() and colony.call("floor_at_tile", tile).is_empty() \
		and colony.call("roof_at_tile", tile).is_empty() and is_tile_walkable(tile) \
		and bool(_streamer.call("can_sow_berry", tile))


func mark_farm_rect(a: Vector2i, b: Vector2i, erase: bool) -> int:
	if _load_failed or work_settings == null or fog == null:
		return 0
	var rect := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
	var changed := 0
	if erase:
		for tile in work_settings.farm_marks.keys():
			if not rect.has_point(tile):
				continue
			work_settings.farm_marks.erase(tile)
			work_settings.paused_farm_tiles.erase(tile)
			if _context_target.get("tile") == tile:
				# A same-cell redesignation is not the field named by an old row.
				_context_target.erase("offered_farm_pause_tile")
				_context_target.erase("offered_farm_pause_harvest_tile")
			changed += 1
			var owner: String = scheduler.owner_of(_sow_key(tile))
			if owner != "" and not _stop_named_seed_trip_for_removed_square(owner, tile):
				_stop_job_for(owner, WorkSettings.JOB_FORAGING)
			owner = scheduler.owner_of(_berry_key(tile))
			if owner != "" and not work_settings.berry_marks.has(tile):
				_stop_job_for(owner, WorkSettings.JOB_FORAGING)
	else:
		for visible_key in fog.state.visible_keys():
			var tile := ExplorationScript.tile_from_key(visible_key)
			if not rect.has_point(tile) or work_settings.farm_marks.has(tile) or work_settings.stockpile_tiles.has(tile):
				continue
			if _plantable_farm_tile(tile) or not _forage_info(tile).is_empty():
				work_settings.farm_marks[tile] = true
				changed += 1
	if changed > 0:
		work_settings.modified = true
		_berry_overlay.queue_redraw()
	return changed


func _can_mark_existing_berry_farm(tile: Vector2i) -> bool:
	return not _load_failed and work_settings != null and tile_state(tile) == ExplorationScript.VISIBLE \
		and not work_settings.farm_marks.has(tile) and not work_settings.stockpile_tiles.has(tile) \
		and not _forage_info(tile).is_empty()


func _can_unmark_existing_berry_farm(tile: Vector2i) -> bool:
	return not _load_failed and work_settings != null and tile_state(tile) == ExplorationScript.VISIBLE \
		and work_settings.farm_marks.has(tile) and not _forage_info(tile).is_empty()


func _can_remove_empty_farm_square(tile: Vector2i) -> bool:
	return not _load_failed and work_settings != null and work_settings.farm_marks.has(tile) \
		and tile_state(tile) == ExplorationScript.VISIBLE \
		and int(plant_cell_anywhere(tile).get("species", -1)) == PlantTypesScript.NONE


func _execute_remove_empty_farm_square() -> Dictionary:
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	var offered := bool(_context_target.get("offered_remove_empty_farm_square", false))
	_context_target = {}
	if not offered or not _can_remove_empty_farm_square(tile) or mark_farm_rect(tile, tile, true) != 1:
		var error := tr("The farm square is no longer empty or available.")
		show_toast(error)
		return {"ok": false, "error": error}
	return {"ok": true, "error": ""}


func _sow_key(tile: Vector2i) -> String:
	return "sow:%d,%d" % [tile.x, tile.y]


func _farm_candidates(ids: Array) -> Array:
	var out: Array = []
	if work_settings.sowing_paused or work_settings.farm_marks.is_empty():
		return out
	var carriers: Array = []
	for id_v in ids:
		var id: String = str(id_v)
		if work_settings.job_priority(id, WorkSettings.JOB_FORAGING) <= 0:
			continue
		var cargo: Dictionary = colony.call("cargo_of", id)
		if str(cargo.get("item_type_id", "")) == FoodConfigScript.FOOD_ITEM_ID and int(cargo.get("count", 0)) > 0:
			carriers.append(id)
	var plots: Array = work_settings.farm_marks.keys()
	plots.sort()
	for tile in plots:
		if work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_SOW) or not _plantable_farm_tile(tile) \
				or scheduler.owner_of(_sow_key(tile)) != "":
			continue
		if not carriers.is_empty():
			out.append({"key": _sow_key(tile), "job": WorkSettings.JOB_FORAGING, "work_kind": "sow", "tile": tile, "carrier": carriers[out.size() % carriers.size()]})
			if out.size() >= 8:
				break
			continue
		# One plot claim, with a second visible pantry only after path refusal.
		var stock_offer: Dictionary = {}
		for storage_v in _storages_holding(FoodConfigScript.FOOD_ITEM_ID, true):
			var storage: String = str(storage_v)
			if _free_stock(storage, FoodConfigScript.FOOD_ITEM_ID) <= 0:
				continue
			var source := {"tile": colony.call("building_interact_tile", storage), "building": storage}
			if stock_offer.is_empty():
				stock_offer = {"key": _sow_key(tile), "job": WorkSettings.JOB_FORAGING,
					"work_kind": "sow_fetch", "needs_empty_cargo": true, "seed_plot": tile}
				stock_offer.merge(source)
			else:
				stock_offer["alternate_seed_source"] = source
				break
		if not stock_offer.is_empty():
			return [stock_offer]
		var stacks: Array = _streamer.call("active_ground_stacks", 16, Callable(self, "_accept_seed_stack"))
		if not stacks.is_empty():
			return [{"key": _sow_key(tile), "job": WorkSettings.JOB_FORAGING, "work_kind": "sow_fetch", "tile": stacks[0]["tile"], "needs_empty_cargo": true}]
		break
	return out


func _accept_seed_stack(tile: Vector2i, item: String) -> bool:
	return item == FoodConfigScript.FOOD_ITEM_ID and tile_state(tile) == ExplorationScript.VISIBLE \
		and _named_ground_seed_owner(tile).is_empty() and not _ground_food_reserved_for_item(tile, item)


func mark_berry_rect(a: Vector2i, b: Vector2i, erase: bool) -> int:
	if _load_failed or work_settings == null or fog == null:
		return 0
	var rect := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
	var marks: Dictionary = work_settings.berry_marks
	var changed := 0
	if erase:
		for tile in marks.keys():
			if rect.has_point(tile):
				marks.erase(tile)
				changed += 1
				var owner: String = scheduler.owner_of(_berry_key(tile))
				if owner != "":
					_stop_job_for(owner, WorkSettings.JOB_FORAGING)
	else:
		for visible_key in fog.state.visible_keys():
			var tile := ExplorationScript.tile_from_key(visible_key)
			if rect.has_point(tile) and not marks.has(tile) and not _forage_info(tile, true).is_empty():
				marks[tile] = true
				changed += 1
	if changed > 0:
		work_settings.modified = true
		_berry_overlay.queue_redraw()
	return changed


## A colony-wide policy, not a crop or harvest order. Stop only automatic
## sowing claims; a seed already in cargo stays with its owner as edible food.
func set_sowing_paused(paused: bool) -> void:
	if work_settings == null or _load_failed or work_settings.sowing_paused == paused:
		return
	work_settings.sowing_paused = paused
	work_settings.modified = true
	if not paused:
		return
	for id: String in _auto_assignments.keys():
		var assignment: Dictionary = _auto_assignments[id]
		var key := str(assignment.get("key", ""))
		if not key.begins_with("sow:"):
			continue
		_cancel_automatic_sow(id, key)


func _cancel_automatic_sow(id: String, key: String) -> void:
	var actor: Object = _colonist_by_id(id)
	if actor != null and str(actor.get("work_source")) == "auto" \
			and str(actor.get("work_kind")) in ["sow", "sow_fetch"]:
		actor.call("stop")
	_release_auto_by_id(id, key)


func _farm_pause_available(tile: Vector2i) -> bool:
	return not _load_failed and work_settings != null and scheduler != null \
		and not _outside_world(tile) and tile_state(tile) != ExplorationScript.UNEXPLORED \
		and work_settings.farm_marks.has(tile)


func _known_farm_policy(tile: Vector2i) -> Dictionary:
	return {"kind": "tile", "tile": tile, "visible": false, "managed_farm": true,
		"actor_id": selected_colonist_id(), "sow_paused": work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_SOW),
		"harvest_paused": work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_HARVEST)}


func _execute_farm_pause_tile(harvesting: bool = false) -> Dictionary:
	var context_key := "offered_farm_pause_harvest_tile" if harvesting else "offered_farm_pause_tile"
	var offered: Dictionary = _context_target.get(context_key, {})
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	_context_target = {}
	var flag: int = WorkSettings.FARM_PAUSE_HARVEST if harvesting else WorkSettings.FARM_PAUSE_SOW
	if offered.is_empty() or not _farm_pause_available(tile) \
			or work_settings.farm_pause_active(tile, flag) != bool(offered.was_paused):
		return {"ok": false, "error": tr("This farm square or its work policy changed")}
	var paused := not bool(offered.was_paused)
	work_settings.set_farm_pause(tile, flag, paused)
	if paused:
		var key := _berry_key(tile) if harvesting else _sow_key(tile)
		var id: String = scheduler.owner_of(key)
		if not id.is_empty() and _auto_assignments.get(id, {}).get("key", "") == key:
			if harvesting:
				var worker := _colonist_by_id(id)
				if is_instance_valid(worker) and str(worker.get("work_source")) == "auto" \
						and str(worker.get("work_kind")) == "forage":
					worker.call("stop")
					_release_auto_by_id(id, key)
			else:
				_cancel_automatic_sow(id, key)
	return {"ok": true, "error": ""}


func set_emergency_foraging(enabled: bool) -> void:
	if work_settings == null or _load_failed or work_settings.emergency_foraging == enabled:
		return
	work_settings.emergency_foraging = enabled
	work_settings.modified = true
	if not enabled:
		for id: String in _auto_assignments.keys():
			var assignment: Dictionary = _auto_assignments[id]
			if str(assignment.get("job", "")) != "emergency_forage":
				continue
			var actor: Object = _colonist_by_id(id)
			var resume_rest := actor != null and str(actor.get("work_kind")) == "emergency_forage" \
				and bool(assignment.get("resume_rest", false))
			_stop_job_for(id, "emergency_forage")
			# Canceling the rescue should not end a rest that it only suspended.
			if resume_rest and colony != null and bool(colony.call("is_alive", id)) \
					and not bool(colony.call("should_end_rest", id)) and not _combat_orders.has(id):
				_start_rest(actor)


func _berry_key(tile: Vector2i) -> String:
	return "forage:%d,%d" % [tile.x, tile.y]


## Only explicit harvest orders can include creator crops. Never feed a hungry
## colonist a nonfood crop or count it as a berry farm.
func _forage_info(tile: Vector2i, include_crops: bool = false) -> Dictionary:
	if fog == null or not fog.state.is_visible(tile):
		return {}
	var info := plant_info(tile)
	if not info.get("available", false) or info.corrupted:
		return {}
	if info.species == PlantTypesScript.BERRY_BUSH or (include_crops
			and info.species > PlantTypesScript.MAX_SPECIES and PlantTypesScript.is_harvestable(info.species)):
		return info
	return {}


func _berry_candidates() -> Array:
	var out: Array = []
	if fog == null or (work_settings.berry_marks.is_empty() and work_settings.farm_marks.is_empty()):
		return out
	for visible_key in fog.state.visible_keys():
		var tile := ExplorationScript.tile_from_key(visible_key)
		var marked: bool = work_settings.berry_marks.has(tile)
		if work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_HARVEST):
			continue
		if not (marked or work_settings.farm_marks.has(tile)) or not _forage_info(tile, marked).get("mature", false):
			continue
		var key := _berry_key(tile)
		if scheduler.owner_of(key) == "":
			out.append({"key": key, "job": WorkSettings.JOB_FORAGING, "tile": tile})
	return out


## Only an active, currently visible cell inside this worker's sight is safe.
## Unknown terrain, suspended chunks and corrupt cells all fail closed.
func safe_forage_cell(tile: Vector2i, origin: Vector2i, named := false) -> bool:
	if fog == null or (not named and not work_settings.emergency_foraging) \
			or origin.distance_squared_to(tile) > fog.vision_radius * fog.vision_radius \
			or not fog.state.is_visible(tile):
		return false
	var info := plant_info(tile)
	return info.get("available", false) and not info.get("corrupted", true)


## A restricted view of the shared walkability service, used only by rescue
## searches. A* applies this predicate to both diagonal guards as well.
class SafeForageWalk extends RefCounted:
	var world: Node
	var origin: Vector2i
	var named: bool = false

	func begin_query() -> void:
		world.walkability.begin_query()

	func end_query() -> void:
		world.walkability.end_query()

	func check(tile: Vector2i) -> Dictionary:
		if not world.safe_forage_cell(tile, origin, named):
			return {"available": true, "walkable": false, "reason": "unsafe berry route"}
		return world.tile_walkability(tile)


func _try_emergency_forage(worker: Object, id: String, pass_budget: Dictionary, remaining: int) -> bool:
	if not work_settings.emergency_foraging or fog == null or remaining <= 0 \
			or pass_budget.calls >= pass_budget.limit or _food_cursor.has(id):
		return false
	var origin: Vector2i = worker.world_tile()
	var radius: int = fog.vision_radius
	var targets: Array[Vector2i] = []
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			if x * x + y * y > radius * radius:
				continue
			var tile := origin + Vector2i(x, y)
			if _forage_info(tile).get("biomass", 0.0) >= 1.0 and scheduler.owner_of(_berry_key(tile)) == "":
				targets.append(tile)
	if targets.is_empty():
		return false
	targets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := origin.distance_squared_to(a)
		var db := origin.distance_squared_to(b)
		return da < db or (da == db and a < b))
	var restricted := SafeForageWalk.new()
	restricted.world = self
	restricted.origin = origin
	var nav := NavigationServiceScript.new()
	nav.configure(restricted)
	var ctx := {"pass": pass_budget, "left": remaining, "calls": 0, "nav": nav}
	var best: Dictionary = {}
	# Rotate past unreachable bushes instead of testing the same prefix forever.
	var start: int = int(_berry_cursor.get(id, 0)) % targets.size()
	for i in targets.size():
		if ctx.left <= 0 or pass_budget.calls >= pass_budget.limit:
			_berry_cursor[id] = start + i
			break
		var tile := targets[(start + i) % targets.size()]
		# Known illegal standing cells should not consume the limited path
		# probes. Keep the same restricted navigator for the remaining route.
		var blocked: Dictionary = {}
		for offset: Vector2i in APPROACH_ORDER:
			var approach := tile + offset
			var stand := restricted.check(approach)
			if not bool(stand.get("available", false)) or not bool(stand.get("walkable", false)):
				blocked[approach] = true
		if blocked.size() == APPROACH_ORDER.size():
			continue
		var plan := _plan_adjacent(origin, tile, FoodConfigScript.FOOD_APPROACH_PROBES,
			FoodConfigScript.FOOD_PATH_BUDGET, ctx, blocked)
		if plan.ok and (best.is_empty() or plan.cost < best.cost):
			best = {"key": _berry_key(tile), "job": "emergency_forage", "tile": tile,
				"cost": plan.cost, "plan": plan}
	if best.is_empty():
		return false
	_berry_cursor.erase(id)
	var interrupted_rest := bool(worker.get("is_resting"))
	var rest_bed := _sleeping_bed_id(worker)
	if not _assign_work(worker, id, best):
		return false
	_auto_assignments[id]["resume_rest"] = interrupted_rest
	_auto_assignments[id]["rest_bed"] = rest_bed
	return true


## Use the same local survival navigator for one explicit choice, independent
## of whether the colony is allowed to make this choice automatically.
func _named_berry_meal_offer(tile: Vector2i, include_plan := false) -> Dictionary:
	var id := selected_colonist_id()
	if _load_failed or id.is_empty() or selected_colonist_ids() != [id] or not is_instance_valid(_selected) \
			or scheduler == null or colony == null or work_settings == null or _is_busy(id) \
			or _manual_claims.has(id) or _auto_assignments.has(id) or bool(_selected.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or not bool(colony.call("should_seek_food", id)):
		return {}
	var here: Vector2i = _selected.call("world_tile")
	if not safe_forage_cell(here, here, true) or not safe_forage_cell(tile, here, true):
		return {}
	var info := _forage_info(tile)
	if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0 \
			or scheduler.owner_of(_berry_key(tile)) != "" or not _ground_seed_is_available(tile):
		return {}
	var restricted := SafeForageWalk.new()
	restricted.world = self
	restricted.origin = here
	restricted.named = true
	var nav := NavigationServiceScript.new()
	nav.configure(restricted)
	var blocked: Dictionary = {}
	for offset: Vector2i in APPROACH_ORDER:
		var approach := tile + offset
		var stand: Dictionary = restricted.check(approach)
		if not bool(stand.get("available", false)) or not bool(stand.get("walkable", false)):
			blocked[approach] = true
	var limit: int = FoodConfigScript.FOOD_APPROACH_PROBES
	var ctx := {"pass": {"calls": 0, "limit": limit}, "left": limit, "calls": 0, "nav": nav}
	var plan := _plan_adjacent(here, tile, limit, FoodConfigScript.FOOD_PATH_BUDGET, ctx, blocked)
	if not bool(plan.get("ok", false)):
		return {}
	var offer := {"actor": id, "tile": tile}
	if include_plan:
		offer["plan"] = plan
	return offer


func _execute_named_berry_meal() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_named_berry_meal", {})
	_context_target = {}
	if not offered.is_empty():
		var live := _named_berry_meal_offer(offered.tile, true)
		var plan: Dictionary = live.get("plan", {})
		live.erase("plan")
		var id := str(offered.actor)
		var tile: Vector2i = offered.tile
		if offered == live and _claim_manual(id, _berry_key(tile)):
			var goal: Vector2i = plan.goal
			if bool(_selected.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
					goal, "emergency_forage", tile, "", "", FoodConfigScript.FOOD_PATH_BUDGET, "manual")):
				_clear_walk_waypoints(id, false)
				return {"ok": true, "error": ""}
			_release_manual(id)
	return {"ok": false, "error": tr("Berry harvest is no longer available")}


## The Work roster controls automatic jobs. One explicit order on a farm
## square is a one-shot exception, without changing that resident's profile.
func _can_work_berry_harvest(id: String, tile: Vector2i, manual: bool) -> bool:
	return work_settings.job_priority(id, WorkSettings.JOB_FORAGING) > 0 \
		or (manual and work_settings.farm_marks.has(tile))


func _berry_harvest_offer(tile: Vector2i) -> Dictionary:
	var id := selected_colonist_id()
	if _load_failed or id.is_empty() or selected_colonist_ids().size() != 1 or _selected == null \
			or scheduler == null or colony == null or work_settings == null:
		return {}
	var info := _forage_info(tile)
	if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0 \
			or bool(_selected.get("incapacitated")) or not bool(colony.call("is_alive", id)) \
			or bool(colony.call("should_seek_food", id)) or _combat_orders.has(id) \
			or str(_selected.get("work_kind")) in ["eat", "emergency_forage"] \
			or not _can_work_berry_harvest(id, tile, true):
		return {}
	var key := _berry_key(tile)
	if not str(scheduler.call("owner_of", key)).is_empty():
		return {}
	var plan := _plan_adjacent(_selected.call("world_tile"), tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	return {"actor_id": id, "key": key, "plan": plan} if bool(plan.get("ok", false)) else {}


func _can_carry_farm_harvest(id: String, tile: Vector2i) -> bool:
	if work_settings == null or not work_settings.farm_marks.has(tile) or _is_busy(id):
		return false
	var capacity: Dictionary = colony.call("can_accept_cargo", id, FoodConfigScript.FOOD_ITEM_ID, 1)
	return bool(capacity.get("ok", false)) and int(capacity.get("accepted", 0)) > 0


func _execute_priority_berry_harvest(carry := false) -> Dictionary:
	var snapshot := _context_target
	_context_target = {}
	var id := str(snapshot.get("offered_berry_harvest_actor", ""))
	var tile: Vector2i = snapshot.get("tile", Vector2i.ZERO)
	var offer := _berry_harvest_offer(tile)
	if id.is_empty() or id != selected_colonist_id() or id != str(offer.get("actor_id", "")) \
			or (carry and (not bool(snapshot.get("offered_berry_harvest_carry", false))
				or not _can_carry_farm_harvest(id, tile))):
		return {"ok": false, "error": tr("Berry harvest is no longer available")}
	var actor: Object = _selected
	var plan: Dictionary = offer.plan
	var goal: Vector2i = plan.goal
	if not bool(actor.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
			goal, "forage", tile, "", "", MOVE_PATH_BUDGET, "manual")):
		return {"ok": false, "error": tr("There is no route to that target")}
	_detach_auto(actor, "manual berry harvest")
	# The synchronous offer above rejected all existing owners, so this may not
	# use _claim_manual's ordinary preemption of another worker.
	if not _claim_manual(id, str(offer.key)):
		actor.call("stop")
		return {"ok": false, "error": tr("Berry harvest is no longer available")}
	_clear_walk_waypoints(id, false)
	_manual_berry_harvest_ticket += 1
	actor.set_meta("manual_berry_harvest_ticket", _manual_berry_harvest_ticket)
	if carry:
		_manual_carry_harvest[id] = tile
	return {"ok": true}


## Ecology owns the crop commit. Write only this harvest's overflow to the
## ground; never pick up the pre-existing stack to fill the worker's cargo.
func _commit_carried_berry_harvest(tile: Vector2i, id: String, item: String, count: int) -> Dictionary:
	if item != FoodConfigScript.FOOD_ITEM_ID or count <= 0:
		return {"ok": false, "reason": "not a berry harvest"}
	var capacity: Dictionary = colony.call("can_accept_cargo", id, item, count)
	var carried := int(capacity.get("accepted", 0)) if bool(capacity.get("ok", false)) else 0
	var overflow := count - carried
	var ground: Dictionary = {"ok": true}
	var old: Dictionary = {}
	if overflow > 0:
		old = _streamer.call("capture_ground_items_at", tile, item)
		if not old.get("ok", false):
			return {"ok": false, "reason": "ground stack unavailable"}
		ground = _add_ground_items(tile, item, overflow)
		if not ground.get("ok", false):
			return ground
	if carried > 0 and not bool(colony.call("add_cargo", id, item, carried).get("ok", false)):
		if overflow > 0:
			_streamer.call("restore_ground_items_at", tile, item, old)
		return {"ok": false, "reason": "berry cargo refused"}
	return ground


func _apply_forage_cycle(worker: Node, tile: Vector2i) -> void:
	var id: String = worker.stable_id
	var emergency: bool = worker.work_kind == "emergency_forage"
	var manual: bool = str(worker.work_source) == "manual"
	var named_emergency: bool = emergency and manual
	if not emergency and not manual and work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_HARVEST):
		worker.call("cancel_work")
		_release_auto(worker)
		return
	var interrupted_rest := emergency and bool(_auto_assignments.get(id, {}).get("resume_rest", false))
	var rest_bed := str(_auto_assignments.get(id, {}).get("rest_bed", ""))
	var here: Vector2i = worker.world_tile()
	var key := _berry_key(tile)
	fog.refresh_visible()
	var info := _forage_info(tile, not emergency and not manual and work_settings.berry_marks.has(tile))
	var permitted: bool = (safe_forage_cell(here, here, named_emergency)
		and safe_forage_cell(tile, here, named_emergency) and colony.should_seek_food(id)
		and (not named_emergency or (info.get("mature", false) and _ground_seed_is_available(tile)))) \
		if emergency else ((manual or work_settings.berry_marks.has(tile) or work_settings.farm_marks.has(tile))
		and _can_work_berry_harvest(id, tile, manual) and info.get("mature", false))
	var reservation := str(_manual_claims.get(id, "")) if manual else _auto_key_of(worker)
	if not permitted or not _is_adjacent_to(here, tile) or reservation != key \
			or scheduler.owner_of(key) != id or info.get("biomass", 0.0) < 1.0:
		_fail_work_target(worker, "berry target is invalid", false)
		if manual:
			_release_manual(id)
		return
	# Preserve fractional growth. Emergency pickers take one real serving.
	var amount := 1.0 if emergency else floorf(info.biomass)
	var carry: bool = manual and not emergency and _manual_carry_harvest.get(id) == tile
	var result: Dictionary = {}
	if carry:
		if _streamer == null or not work_settings.farm_marks.has(tile):
			_fail_work_target(worker, "berry target is invalid", false)
			_release_manual(id)
			return
		var commit := func(_local: Vector2i, count: int, item: String) -> Dictionary:
			return _commit_carried_berry_harvest(tile, id, item, count)
		result = _streamer.call("harvest_plant", tile, amount, simulation_time(), commit)
	else:
		result = harvest_plant(tile, amount)
	if not result.get("items_committed", false):
		_fail_work_target(worker, "berry harvest failed", false)
		if manual:
			_release_manual(id)
		return
	fog.refresh_visible()
	worker.cancel_work()
	if manual:
		if carry:
			_sync_cargo_visuals()
		_release_manual(id)
	else:
		_release_auto(worker)
	if emergency:
		# Still adjacent. Reserve the actual pile for the ordinary eating cycle,
		# so interruption leaves the picked berry on the ground.
		_assign_food(worker, id, {"key": _food_target_key(tile), "tile": tile,
			"plan": {"ok": true, "goal": here, "path": [here]}, "resume_rest": interrupted_rest, "rest_bed": rest_bed})


func _dispatch_food() -> void:
	if _load_failed or scheduler == null or colony == null or not duplicate_stable_ids().is_empty():
		return
	var pass_budget: Dictionary = {"calls": 0, "limit": WORK_DISPATCH_PATH_BUDGET}
	for id in WorkDispatch.ordered_workers(_stable_ids(), work_settings):
		var colonist_id: String = str(id)
		if colony.has_method("is_alive") \
				and not bool(colony.call("is_alive", colonist_id)):
			continue
		var colonist: Object = _colonist_by_id(colonist_id)
		if not is_instance_valid(colonist) or bool(colonist.get("incapacitated")):
			continue
		if _combat_orders.has(colonist_id) or not bool(colony.call("should_seek_food", colonist_id)):
			continue
		if bool(colonist.get("has_move_target")) or bool(colonist.get("has_work_target")):
			# Only starvation may replace ordinary manual work, and only after
			# a real food target was planned, claimed and accepted.
			if float(colony.call("food_value", colonist_id)) <= 0.0 \
					and _manual_command_active(colonist) \
					and str(colonist.get("work_kind")) not in ["eat", "forage", "emergency_forage", "attack"]:
				var urgent := _carried_food_sample(colonist, colonist_id)
				var started := not urgent.is_empty() and _assign_food(colonist, colonist_id, urgent)
				if not started:
					# Reuse the same visibility, stock, claim and bounded route checks
					# as idle food dispatch. No emergency forage while replacing a
					# direct order; its safety and interrupt rules are separate.
					var stock_sight := {"visible": false, "hidden": false}
					for candidate: Dictionary in _food_candidates(colonist, colonist_id, pass_budget, stock_sight):
						if _assign_food(colonist, colonist_id, candidate):
							started = true
							break
				if started:
					_release_manual(colonist_id)
					_clear_walk_waypoints(colonist_id, false)
					_food_cursor.erase(colonist_id)
					_food_ground_after.erase(colonist_id)
					_food_storage_cursor.erase(colonist_id)
					show_toast(tr("Food %d%% · very hungry") % 0)
			continue
		# Preference only ranks already-reachable food in the existing search
		# budget. At starvation (empty food bar), ordinary survival comes first.
		var prefer_cooked: bool = work_settings != null and work_settings.cooked_meal_preferences.has(colonist_id) \
			and float(colony.call("food_value", colonist_id)) > 0.0
		# Food already in the durable cargo ledger survives interruption or reload.
		var held := _carried_food_sample(colonist, colonist_id)
		var held_fallback: Dictionary = {}
		if not held.is_empty():
			if prefer_cooked and held.food_item != FoodConfigScript.MEAL_ITEM_ID:
				held_fallback = held
			elif _assign_food(colonist, colonist_id, held):
				_food_ground_after.erase(colonist_id)
				continue
		var before: int = pass_budget.calls
		var stock_sight := {"visible": false, "hidden": false}
		var candidates: Array = _food_candidates(colonist, colonist_id, pass_budget, stock_sight)
		if prefer_cooked:
			var cooked: Array = []
			var other: Array = []
			for candidate: Dictionary in candidates:
				if candidate.get("food_item") == FoodConfigScript.MEAL_ITEM_ID:
					cooked.append(candidate)
				else:
					other.append(candidate)
			if not held_fallback.is_empty():
				cooked.append(held_fallback)
			cooked.append_array(other)
			candidates = cooked
		var assigned: bool = false
		# Food outranks rest (SDD-07 §7). Assigning the walk is what ends a rest:
		# _assign_food() issues an ordinary work command, and command_work_path()
		# runs cancel_work(), the single interruption path. A resting colonist is
		# only woken when a pile was really reachable, because a failed candidate
		# list never reaches this loop.
		for sample_v in candidates:
			if _assign_food(colonist, colonist_id, sample_v as Dictionary):
				assigned = true
				break
		if assigned:
			_food_cursor.erase(colonist_id)
			_food_ground_after.erase(colonist_id)
			_food_storage_cursor.erase(colonist_id)
		else:
			var remaining: int = WORK_MAX_PATH_ATTEMPTS - (pass_budget.calls - before)
			assigned = _try_emergency_forage(colonist, colonist_id, pass_budget, remaining)
			if assigned:
				_food_ground_after.erase(colonist_id)
		if not assigned and (_food_cursor.has(colonist_id) or _food_ground_after.has(colonist_id)):
			_note(colonist_id, "looking for food")
			continue
		if not assigned and stock_sight["hidden"] and not stock_sight["visible"]:
			# Colony-wide stock totals are already player-visible. Describe the
			# restriction without exposing a pantry position or bypassing fog.
			_note(colonist_id, "stored food out of sight")
			continue
		if not assigned:
			# No fallback item is generated, and no abstract stock is consulted.
			# A resting colonist keeps resting and keeps showing this reason.
			_note(colonist_id, "no reachable known food" if work_settings.emergency_foraging
				else "no reachable known food: emergency foraging off")


func _carried_food_sample(actor: Object, id: String) -> Dictionary:
	var cargo: Dictionary = colony.call("cargo_of", id)
	var item := str(cargo.get("item_type_id", ""))
	var identity := str(colony.call("cargo_id_of", id))
	if FoodConfigScript.restore_for(item) <= 0.0 or int(cargo.get("count", 0)) <= 0 or identity.is_empty():
		return {}
	var here: Vector2i = actor.call("world_tile")
	var plan: Dictionary = _plan_direct(here, here, FoodConfigScript.FOOD_PATH_BUDGET)
	return {"key": "eat:carried:" + id, "tile": here, "plan": plan,
		"food_item": item, "carried": true, "cargo_identity": identity}


## A standing preference for the next automatic food search, not a new meal
## order. Changing it does not disturb a current trip, reservation or carried item.
## Explicit neighboring handoff only. This is not eating or an assigned job.
func _give_food_offer(receiver: String, tile: Vector2i) -> Dictionary:
	if _load_failed or colony == null or scheduler == null or receiver.is_empty() \
			or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var sender := selected_colonist_id()
	if sender.is_empty() or sender == receiver or selected_colonist_ids() != [sender]:
		return {}
	var source := _colonist_by_id(sender)
	var destination := _colonist_by_id(receiver)
	if not is_instance_valid(source) or not is_instance_valid(destination) \
			or not bool(colony.call("is_alive", sender)) or not bool(colony.call("is_alive", receiver)) \
			or bool(source.get("incapacitated")) or bool(destination.get("incapacitated")) \
			or _is_busy(sender) or _is_busy(receiver) or _manual_claims.has(sender) or _manual_claims.has(receiver) \
			or _auto_assignments.has(sender) or _auto_assignments.has(receiver):
		return {}
	var source_tile: Vector2i = source.call("world_tile")
	var delta: Vector2i = (source_tile - tile).abs()
	# Sharing a side, not a diagonal across two blocked corners.
	if destination.call("world_tile") != tile or delta.x + delta.y != 1 \
			or tile_state(source_tile) != ExplorationScript.VISIBLE:
		return {}
	var cargo: Dictionary = colony.call("cargo_of", sender)
	var item := str(cargo.get("item_type_id", ""))
	var identity := str(cargo.get("cargo_id", ""))
	if identity.is_empty() or int(cargo.get("count", 0)) < 1 or FoodConfigScript.restore_for(item) <= 0.0:
		return {}
	var capacity: Dictionary = colony.call("can_accept_cargo", receiver, item, 1)
	if not bool(capacity.get("ok", false)) or int(capacity.get("accepted", 0)) != 1:
		return {}
	return {"sender": sender, "receiver": receiver, "tile": tile, "source_tile": source_tile,
		"item": item, "cargo": identity, "count": int(cargo.get("count", 0))}


## One selected capable resident can offer one already-carried food portion.
## This is not a self-eat or a visit to a pantry. No transfer occurs on click.
func _feed_downed_offer(target: String, tile: Vector2i) -> Dictionary:
	var id := selected_colonist_id()
	if colony == null or scheduler == null or target.is_empty() or id.is_empty() or id == target \
			or selected_colonist_ids() != [id] or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var helper := _colonist_by_id(id)
	var patient := _colonist_by_id(target)
	if not is_instance_valid(helper) or not is_instance_valid(patient) \
			or not bool(colony.call("is_alive", id)) or bool(helper.get("incapacitated")) \
			or _is_busy(id) or _manual_claims.has(id) or _auto_assignments.has(id) \
			or patient.call("world_tile") != tile or not bool(colony.call("needs_food_aid", target)) \
			or _visible_threat_near_rest(tile) or _visible_threat_near_rest(helper.call("world_tile")) \
			or str(scheduler.call("owner_of", "aid:food:" + target)) != "":
		return {}
	var cargo: Dictionary = colony.call("cargo_of", id)
	var item := str(cargo.get("item_type_id", ""))
	var cargo_id := str(cargo.get("cargo_id", ""))
	if cargo_id.is_empty() or int(cargo.get("count", 0)) < 1 or FoodConfigScript.restore_for(item) <= 0.0:
		return {}
	return {"actor": id, "patient": target, "tile": tile, "cargo": cargo_id, "item": item}


func _execute_feed_downed() -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_feed_downed", {})
	_context_target = {}
	var error := tr("Food aid is no longer available")
	if offer.is_empty() or offer != _feed_downed_offer(offer.patient, offer.tile):
		show_toast(error)
		return {"ok": false, "error": error}
	var helper := _colonist_by_id(str(offer.actor))
	var tile: Vector2i = offer.tile
	var plan := _plan_adjacent(helper.call("world_tile"), tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		error = tr("There is no route to that target")
		show_toast(error)
		return {"ok": false, "error": error}
	if not _claim_manual(str(offer.actor), "aid:food:" + str(offer.patient)):
		show_toast(error)
		return {"ok": false, "error": error}
	var approach: Vector2i = plan.goal
	if not bool(helper.call("command_work_path", plan.path, ExplorationScript.tile_center_world(approach),
			approach, "feed_downed", tile, "", str(offer.patient), MOVE_PATH_BUDGET, "manual")):
		_release_manual(str(offer.actor))
		show_toast(error)
		return {"ok": false, "error": error}
	helper.set_meta("food_aid_cargo", str(offer.cargo))
	return {"ok": true, "error": ""}


func _apply_feed_downed_cycle(helper: Node, tile: Vector2i) -> void:
	var id := str(helper.get("stable_id"))
	var patient_id := str(helper.get("work_tech"))
	var patient := _colonist_by_id(patient_id)
	var key := "aid:food:" + patient_id
	var aid_ok: bool = str(_manual_claims.get(id, "")) == key and str(scheduler.call("owner_of", key)) == id \
		and is_instance_valid(patient) and patient.call("world_tile") == tile \
		and _is_adjacent_to(helper.call("world_tile"), tile) and tile_state(tile) == ExplorationScript.VISIBLE \
		and bool(colony.call("needs_food_aid", patient_id)) \
		and not bool(helper.get("incapacitated")) \
		and not _visible_threat_near_rest(tile) \
		and not _visible_threat_near_rest(helper.call("world_tile"))
	var expected_cargo := str(helper.get_meta("food_aid_cargo", ""))
	helper.remove_meta("food_aid_cargo")
	var cargo: Dictionary = colony.call("cargo_of", id)
	if aid_ok and bool(colony.call("feed_one_carried_food", id, patient_id,
			str(cargo.get("item_type_id", "")), expected_cargo)):
		_sync_cargo_visuals()
		helper.call("cancel_work")
		_note(id, "")
	else:
		_fail_work_target(helper, "Food aid is no longer available", false)
	_release_manual(id)


func _feed_bed_patient_offer(patient: String, tile: Vector2i) -> Dictionary:
	var helper := selected_colonist_id()
	if colony == null or helper.is_empty() or patient.is_empty() or helper == patient \
			or selected_colonist_ids() != [helper] or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var supplier := _colonist_by_id(helper)
	var recipient := _colonist_by_id(patient)
	if not is_instance_valid(supplier) or not is_instance_valid(recipient) \
			or not bool(colony.call("is_alive", helper)) or not bool(colony.call("is_alive", patient)) \
			or bool(supplier.get("incapacitated")) or bool(recipient.get("incapacitated")) \
			or _is_busy(helper) or _manual_claims.has(helper) or _auto_assignments.has(helper) \
			or not bool(recipient.get("is_resting")) or recipient.call("world_tile") != tile \
			or float(colony.call("health_value", patient)) >= RecoveryHealthScript.MAX_HEALTH \
			or float(colony.call("food_value", patient)) >= FoodConfigScript.MAX_FOOD:
		return {}
	var source_tile: Vector2i = supplier.call("world_tile")
	var side := (source_tile - tile).abs()
	var bed := _completed_bed_id_at(tile)
	if side.x + side.y != 1 or tile_state(source_tile) != ExplorationScript.VISIBLE or bed.is_empty() \
			or _live_bed_recovery().get(bed, "") != patient or _visible_threat_near_rest(tile) \
			or _visible_threat_near_rest(source_tile):
		return {}
	var cargo: Dictionary = colony.call("cargo_of", helper)
	var item := str(cargo.get("item_type_id", ""))
	var identity := str(cargo.get("cargo_id", ""))
	if identity.is_empty() or int(cargo.get("count", 0)) <= 0 or FoodConfigScript.restore_for(item) <= 0.0:
		return {}
	return {"helper": helper, "patient": patient, "tile": tile, "source_tile": source_tile,
		"bed": bed, "item": item, "cargo": identity, "count": int(cargo.count)}


func _execute_feed_bed_patient() -> Dictionary:
	var shown: Dictionary = _context_target.get("offered_feed_bed_patient", {})
	_context_target = {}
	if shown.is_empty() or shown != _feed_bed_patient_offer(str(shown.patient), shown.tile) \
			or not bool(colony.call("feed_one_carried_food", shown.helper, shown.patient, shown.item, shown.cargo)):
		return {"ok": false, "error": tr("Feeding at the bedside is no longer possible")}
	_sync_cargo_visuals()
	return {"ok": true, "error": ""}


func _execute_give_food() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_give_food", {})
	_context_target = {}
	if offered.is_empty() or _give_food_offer(offered.receiver, offered.tile) != offered \
			or not bool(colony.call("give_one_carried_food", offered.sender, offered.receiver, offered.item, offered.cargo)):
		return {"ok": false, "error": tr("This food handoff is no longer possible")}
	_sync_cargo_visuals()
	return {"ok": true, "error": ""}


func _cooked_meal_preference_offer(resident: String, tile: Vector2i) -> Dictionary:
	if _load_failed or work_settings == null or colony == null or resident.is_empty() \
			or tile_state(tile) != ExplorationScript.VISIBLE or not bool(colony.call("is_alive", resident)):
		return {}
	var actor := _colonist_by_id(resident)
	if not is_instance_valid(actor) or actor.call("world_tile") != tile:
		return {}
	return {"resident": resident, "tile": tile, "was_preferred": work_settings.cooked_meal_preferences.has(resident)}


func _execute_cooked_meal_preference() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_cooked_meal_preference", {})
	_context_target = {}
	if offered.is_empty() or _cooked_meal_preference_offer(offered.resident, offered.tile) != offered:
		return {"ok": false, "error": tr("The resident or their meal preference changed")}
	if bool(offered.was_preferred):
		work_settings.cooked_meal_preferences.erase(offered.resident)
	else:
		work_settings.cooked_meal_preferences[offered.resident] = true
	work_settings.modified = true
	return {"ok": true, "error": ""}


func _carried_food_order_offer(resident: String, tile: Vector2i) -> Dictionary:
	if _load_failed or colony == null or scheduler == null or resident.is_empty() \
			or selected_colonist_ids() != [resident] or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var actor := _colonist_by_id(resident)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", resident)) or actor.call("world_tile") != tile \
			or _is_busy(resident) or _auto_assignments.has(resident) or _manual_claims.has(resident) \
			or float(colony.call("food_value", resident)) >= FoodConfigScript.MAX_FOOD:
		return {}
	var cargo: Dictionary = colony.call("cargo_of", resident)
	var item := str(cargo.get("item_type_id", ""))
	var identity := str(colony.call("cargo_id_of", resident))
	if FoodConfigScript.restore_for(item) <= 0.0 or int(cargo.get("count", 0)) <= 0 or identity.is_empty():
		return {}
	return {"resident": resident, "tile": tile, "item": item, "cargo_identity": identity}


func _execute_carried_food_order() -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_eat_own_food", {})
	_context_target = {}
	if not offer.is_empty() and _carried_food_order_offer(offer.resident, offer.tile) == offer:
		var resident := str(offer.resident)
		var here: Vector2i = offer.tile
		var plan := _plan_direct(here, here, FoodConfigScript.FOOD_PATH_BUDGET)
		if _assign_food(_colonist_by_id(resident), resident, {"key": "eat:carried:" + resident,
				"tile": here, "plan": plan, "food_item": offer.item, "carried": true,
				"cargo_identity": offer.cargo_identity}):
			return {"ok": true, "error": ""}
	return {"ok": false, "error": tr("The resident or carried food changed. Open the menu again.")}


## A named ground meal uses the regular food reservation, exact physical group,
## and normal eating cycle. Nothing is picked up when the order is placed.
func _ground_meal_stacks(tile: Vector2i, item: String = FoodConfigScript.MEAL_ITEM_ID) -> Array:
	if _streamer == null:
		return []
	var capture: Dictionary = _streamer.call("capture_ground_items_at", tile, item)
	return capture.get("stacks", [])


func _ground_meal_order_offer(tile: Vector2i, id: String, include_plan: bool = false,
		item: String = FoodConfigScript.MEAL_ITEM_ID) -> Dictionary:
	if not ItemTypesScript.is_valid_id(item) or FoodConfigScript.restore_for(item) <= 0.0 \
			or not _painted_item_types(tile).has(item) or _load_failed or colony == null or scheduler == null or id.is_empty() \
			or selected_colonist_ids() != [id] or _selected == null or tile_state(tile) != ExplorationScript.VISIBLE \
			or not bool(colony.call("is_alive", id)) or _is_busy(id) \
			or bool(_selected.get("incapacitated")) or _auto_assignments.has(id) or _manual_claims.has(id) \
			or float(colony.call("food_value", id)) >= FoodConfigScript.MAX_FOOD:
		return {}
	var key := _food_target_key(tile)
	if scheduler.owner_of(key) != "" or scheduler.owner_of(_ground_pickup_key(tile)) != "":
		return {}
	if item == FoodConfigScript.FOOD_ITEM_ID and not _ground_seed_is_available(tile):
		return {}
	for trip: Dictionary in _auto_assignments.values():
		if str(trip.get("key", "")).begins_with("haulstore:") and trip.get("tile") == tile \
				and trip.get("item") == item:
			return {}
	var stacks := _ground_meal_stacks(tile, item)
	if stacks.is_empty():
		return {}
	var from_tile: Vector2i = _selected.call("world_tile")
	var plan: Dictionary = _plan_direct(from_tile, tile, FoodConfigScript.FOOD_PATH_BUDGET) \
		if from_tile == tile else _plan_adjacent(from_tile, tile,
			FoodConfigScript.FOOD_APPROACH_PROBES, FoodConfigScript.FOOD_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {}
	var offer := {"actor": id, "tile": tile, "item": item, "stacks": stacks}
	if include_plan:
		offer["plan"] = plan
	return offer


func _ground_food_action(item: String) -> String:
	match item:
		FoodConfigScript.MEAL_ITEM_ID:
			return "eat_ground_meal"
		FoodConfigScript.FOOD_ITEM_ID:
			return "eat_ground_berry"
	return "eat_registered_from_ground:" + item


func _is_ground_food_action(action: String) -> bool:
	return action in ["eat_ground_meal", "eat_ground_berry"] or action.begins_with("eat_registered_from_ground:")


func _execute_ground_meal_order(action: String) -> Dictionary:
	var options: Dictionary = _context_target.get("offered_ground_foods", {})
	var offered: Dictionary = options.get(action, {})
	_context_target = {}
	if not offered.is_empty():
		var item := str(offered.item)
		var id := str(offered.actor)
		var tile: Vector2i = offered.tile
		var live := _ground_meal_order_offer(tile, id, true, item)
		var plan: Dictionary = live.get("plan", {})
		live.erase("plan")
		if _ground_food_action(item) == action and live == offered and _assign_food(_selected, id,
				{"key": _food_target_key(tile), "tile": tile, "plan": plan, "food_item": item}):
			_food_targets[id]["ordered_ground_food"] = live.stacks
			return {"ok": true, "error": ""}
	var error := tr("The resident or meal on the ground changed. Open the menu again.")
	show_toast(error)
	return {"ok": false, "error": error}


func _ground_food_reserved_for_item(tile: Vector2i, item: String) -> bool:
	if scheduler == null:
		return false
	var eater: String = scheduler.owner_of(_food_target_key(tile))
	return not eater.is_empty() and _food_targets.get(eater, {}).get("food_item", "") == item


func _ground_meal_reserved_for_order(tile: Vector2i) -> bool:
	return _ground_ordered_food_reserved(tile, FoodConfigScript.MEAL_ITEM_ID)


func _ground_ordered_food_reserved(tile: Vector2i, item: String) -> bool:
	if not _ground_food_reserved_for_item(tile, item):
		return false
	var owner: String = scheduler.owner_of(_food_target_key(tile))
	return _food_targets.get(owner, {}).has("ordered_ground_food")


func _assign_food(colonist: Object, colonist_id: String, sample: Dictionary) -> bool:
	var key: String = str(sample.get("key", ""))
	var tile: Vector2i = sample.get("tile", Vector2i.ZERO)
	var plan: Dictionary = sample.get("plan", {})
	if key == "" or not bool(plan.get("ok", false)):
		return false
	if not bool(scheduler.call("claim", key, colonist_id)):
		return false
	var approach: Vector2i = plan.get("goal", tile)
	var final_pos: Vector2 = ExplorationScript.tile_center_world(approach)
	var interrupted_rest := bool(colonist.get("is_resting")) or bool(sample.get("resume_rest", false))
	var rest_bed := str(sample.get("rest_bed", _sleeping_bed_id(colonist)))
	var ok: bool = bool(colonist.call("command_work_path", plan.get("path", []), final_pos,
		approach, "eat", tile, "", "", WORK_PATH_BUDGET, "auto"))
	if not ok:
		scheduler.call("release", key, colonist_id)
		return false
	_auto_assignments[colonist_id] = {"key": key, "job": "eat", "tile": tile,
		"cost": float(sample.get("cost", 0.0))}
	_food_targets[colonist_id] = {"key": key, "tile": tile, "storage": str(sample.get("storage", "")),
		"food_item": str(sample.get("food_item", FoodConfigScript.FOOD_ITEM_ID)), "carried": bool(sample.get("carried", false)),
		"resume_rest": interrupted_rest, "rest_bed": rest_bed,
		"cargo_identity": str(sample.get("cargo_identity", ""))}
	_work_notes.erase(colonist_id)
	colonist.set("auto_note", "")
	return true


## After taking one real food item, prefer a reachable unclaimed chair beside a
## table. If no such seat exists or the worker already carries a different item,
## the normal eat-at-source path remains available.
func _begin_dining_trip(actor: Node, id: String, item: String) -> bool:
	if not bool(colony.call("can_accept_cargo", id, item, 1).get("ok", false)):
		return false
	var here: Vector2i = actor.call("world_tile")
	var candidates: Array = []
	for chair_v in colony.call("buildings_of_type", BuildingTypesScript.TYPE_WOOD_CHAIR):
		var chair_id: String = str(chair_v)
		var seat: Vector2i = colony.call("building_origin", chair_id)
		if here.distance_squared_to(seat) > 144 or not bool(colony.call("is_dining_seat", seat)):
			continue
		if tile_state(seat) != ExplorationScript.VISIBLE:
			continue
		var occupant: Object = _colonist_on_tile(seat, true)
		if occupant != null and occupant != actor:
			continue
		var key: String = "eat:chair:" + chair_id
		if bool(scheduler.call("is_claimed_by_other", key, id)):
			continue
		candidates.append({"key": key, "tile": seat, "distance": here.distance_squared_to(seat)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["distance"] < b["distance"])
	var inaccessible_room_cells: Dictionary = {}
	var attempts := 0
	for seat_info: Dictionary in candidates:
		var seat: Vector2i = seat_info["tile"]
		if inaccessible_room_cells.has(seat):
			continue
		if attempts >= 4:
			break
		attempts += 1
		var plan: Dictionary = _plan_direct(here, seat, FoodConfigScript.FOOD_PATH_BUDGET)
		if not bool(plan.get("ok", false)):
			# An unsuccessful path does not prove a sealed room. Reuse only
			# independently confirmed doorless membership, for this meal.
			if attempts < 4:
				var room: Dictionary = colony.call("room_at", seat, true)
				var cells: Array = room.get("closed_cells", [])
				if not cells.has(here):
					for cell: Vector2i in cells:
						inaccessible_room_cells[cell] = true
			continue
		var key: String = str(seat_info["key"])
		var old_key: String = _auto_key_of(actor)
		var resume_rest := bool(_food_targets.get(id, {}).get("resume_rest", false))
		var rest_bed := str(_food_targets.get(id, {}).get("rest_bed", ""))
		var added: Dictionary = colony.call("add_cargo", id, item, 1)
		if not bool(added.get("ok", false)):
			return false
		if not _assign_food(actor, id, {"key": key, "tile": seat, "plan": plan, "food_item": item,
				"carried": true, "rest_bed": rest_bed}):
			colony.call("remove_cargo", id, 1)
			return false
		scheduler.call("release", old_key, id)
		_food_targets[id]["dining"] = true
		_food_targets[id]["resume_rest"] = resume_rest
		_sync_cargo_visuals()
		return true
	return false


## An interrupted trip leaves the meal in cargo. A demolished chair does not
## destroy food or prevent the colonist from eating on the spot.
func _apply_carried_food_cycle(actor: Node, id: String, tile: Vector2i, target: Dictionary) -> void:
	var item: String = str(target.get("food_item", ""))
	var cargo: Dictionary = colony.call("cargo_of", id)
	var exact_stack := str(target.get("cargo_identity", ""))
	if not exact_stack.is_empty() and str(colony.call("cargo_id_of", id)) != exact_stack:
		_fail_work_target(actor, "food state invalid", false)
		return
	if actor.call("world_tile") != tile or str(cargo.get("item_type_id", "")) != item or FoodConfigScript.restore_for(item) <= 0.0:
		_fail_work_target(actor, "food state invalid", false)
		return
	var removed: Dictionary = colony.call("remove_cargo", id, 1)
	if not bool(removed.get("ok", false)):
		_fail_work_target(actor, "food state invalid", false)
		return
	if not bool(colony.call("eat_food", id, item)):
		colony.call("add_cargo", id, item, 1)
		_fail_work_target(actor, "food state invalid", false)
		return
	var at_table: bool = bool(target.get("dining", false)) and bool(colony.call("is_dining_seat", tile))
	_sync_cargo_visuals()
	_finish_eat_cycle(actor, id, "ate at table" if at_table else "meal eaten")


## One eat action, committed only when every precondition still holds. The
## ground-stack capture/restore pair makes the item half reversible if the food
## half refuses to write, so the two halves are one logical operation.
func _apply_eat_cycle(colonist: Node, tile: Vector2i) -> void:
	if colonist == null or not is_instance_valid(colonist):
		return
	var id: String = str(colonist.get("stable_id"))
	var target_v: Variant = _food_targets.get(id, null)
	if target_v == null or not (target_v is Dictionary):
		_fail_work_target(colonist, "berry target was cancelled")
		return
	var target: Dictionary = target_v as Dictionary
	if bool(target.get("carried", false)):
		_apply_carried_food_cycle(colonist, id, tile, target)
		return
	var storage: String = str(target.get("storage", ""))
	var expected_key: String = _food_target_key(tile) if storage == "" else "eat:storage:" + storage
	if str(target.get("key", "")) != expected_key \
			or str(colonist.get("work_kind")) != "eat" \
			or (colonist.get("work_tile") as Vector2i) != tile:
		_fail_work_target(colonist, "berry target is invalid")
		return
	var food_id: String = str(target.get("food_item", FoodConfigScript.FOOD_ITEM_ID))
	if FoodConfigScript.restore_for(food_id) <= 0.0:
		_fail_work_target(colonist, "food state invalid")
		return
	if storage != "":
		_apply_stored_food_cycle(colonist, id, storage, tile, food_id)
		return
	var here: Vector2i = colonist.call("world_tile")
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not close enough to berries")
		return
	if fog == null:
		_fail_work_target(colonist, "berry stack out of sight")
		return
	# The work cycle completes inside Colonist.simulate(), which runs before
	# _process() recomputes the vision union for the frame. A colonist that has
	# just walked up to the berries is therefore still described by the previous
	# frame's fog snapshot, which can know the tile as EXPLORED only. Recompute
	# from the live colonist positions first, then demand the strict VISIBLE
	# state: an EXPLORED memory is not allowed to hand over live ground items,
	# and it is also not allowed to reject a legitimate arrival.
	fog.call("refresh_visible")
	if int(fog.state.call("get_state", tile)) != ExplorationScript.VISIBLE:
		_fail_work_target(colonist, "berry stack out of sight")
		return
	if colony == null or _streamer == null:
		_fail_work_target(colonist, "world unavailable")
		return
	if food_id == FoodConfigScript.FOOD_ITEM_ID and not _named_ground_seed_owner(tile).is_empty():
		_fail_work_target(colonist, "berry stack reserved for sowing", false)
		return
	var captured: Dictionary = _streamer.call("capture_ground_items_at", tile, food_id)
	const ORDERED_KEY := "ordered_ground_food"
	if target.has(ORDERED_KEY) and (scheduler == null or scheduler.owner_of(expected_key) != id \
			or not bool(colony.call("is_alive", id)) \
			or float(colony.call("food_value", id)) >= FoodConfigScript.MAX_FOOD \
			or captured.get("stacks", []) != target[ORDERED_KEY]):
		_fail_work_target(colonist, tr("The resident or meal on the ground changed. Open the menu again."), false)
		return
	if not bool(captured.get("ok", false)):
		_fail_work_target(colonist, "berry stack is empty")
		return
	var removed: Dictionary = _streamer.call("remove_ground_items_at", tile, food_id, 1)
	if not bool(removed.get("ok", false)):
		_fail_work_target(colonist, "berry stack is empty")
		return
	if _begin_dining_trip(colonist, id, food_id):
		return
	if not bool(colony.call("eat_food", id, food_id)):
		# Undo the exact stack ids/counts, not an equivalent re-add.
		_streamer.call("restore_ground_items_at", tile, food_id, captured)
		_fail_work_target(colonist, "food state invalid")
		return
	_finish_eat_cycle(colonist, id, "berry eaten" if food_id == FoodConfigScript.FOOD_ITEM_ID else "meal eaten")


## Consume exactly one stored berry at the actual pantry interaction tile.
## Removal and food restoration use the existing ledgers, with rollback on refusal.
func _apply_stored_food_cycle(actor: Node, id: String, storage: String, tile: Vector2i, item: String) -> void:
	if colony == null or fog == null or not bool(colony.call("is_alive", id)) \
			or not bool(colony.call("is_complete", storage)) \
			or not bool(colony.call("is_storage_building", storage)) \
			or colony.call("building_interact_tile", storage) != tile \
			or actor.call("world_tile") != tile:
		_fail_work_target(actor, "Food storage unavailable")
		return
	fog.call("refresh_visible")
	var origin: Vector2i = colony.call("building_origin", storage)
	if int(fog.state.call("get_state", origin)) != ExplorationScript.VISIBLE:
		_fail_work_target(actor, "Food storage unavailable")
		return
	var target: Dictionary = _food_targets.get(id, {})
	if target.has("personal_pantry_amount") and (item != str(target.get("personal_pantry_item", "")) \
			or storage != str(target.get("storage", "")) or scheduler == null \
			or str(scheduler.call("owner_of", "eat:storage:" + storage)) != id \
			or int(colony.call("storage_total", storage, item)) != int(target.personal_pantry_amount) \
			or float(colony.call("food_value", id)) >= FoodConfigScript.MAX_FOOD):
		_fail_work_target(actor, tr("This meal order changed. Open the pantry menu again."), false)
		return
	var removed: Dictionary = colony.call("remove_storage", storage, item, 1)
	if not bool(removed.get("ok", false)) or int(removed.get("removed", 0)) != 1:
		_fail_work_target(actor, "Food storage unavailable")
		return
	if _begin_dining_trip(actor, id, item):
		return
	if not bool(colony.call("eat_food", id, item)):
		colony.call("add_storage", storage, item, 1)
		_fail_work_target(actor, "food state invalid")
		return
	var message := "berry eaten" if item == FoodConfigScript.FOOD_ITEM_ID else "meal eaten"
	if item not in [FoodConfigScript.FOOD_ITEM_ID, FoodConfigScript.MEAL_ITEM_ID]:
		message = tr("Ate %s") % PlayerTextScript.item_name(item)
	_finish_eat_cycle(actor, id, message)


## Eating can interrupt an existing rest. Finish the food transaction before
## trying to resume it; the marker belongs only to that one food assignment.
func _sleeping_bed_id(actor: Object) -> String:
	if colony == null or not bool(actor.get("is_resting")):
		return ""
	var tile: Vector2i = actor.call("world_tile")
	if not _completed_bed_at(tile):
		return ""
	return str(colony.call("building_at_tile", tile).get("id", ""))


func _resume_interrupted_bed(actor: Node, id: String, bed: String) -> void:
	var record: Dictionary = colony.call("get_building", bed)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_BED \
			or not bool(colony.call("is_complete", bed)):
		return
	var tile: Vector2i = colony.call("building_origin", bed)
	if _occupied_bed_tiles(actor).has(tile):
		return
	var here: Vector2i = actor.call("world_tile")
	if here == tile:
		actor.call("start_rest")
		_note(id, "")
		return
	var plan := _plan_direct(here, tile, MOVE_PATH_BUDGET)
	if bool(plan.get("ok", false)) and bool(actor.call("command_path", plan.get("path", []),
			ExplorationScript.tile_center_world(tile), tile, MOVE_PATH_BUDGET)):
		_mark_chosen_bed_trip(actor)
		_note(id, "Going to bed")


func _finish_eat_cycle(actor: Node, id: String, reason: String) -> void:
	var target: Dictionary = _food_targets.get(id, {})
	var resume_rest := bool(target.get("resume_rest", false))
	var rest_bed := str(target.get("rest_bed", ""))
	var pending_bed := str(_bed_resume_after_more_food.get(id, ""))
	var manual_active := _manual_command_active(actor)
	_food_targets.erase(id)
	actor.call("cancel_work")
	_release_auto(actor, reason)
	if manual_active or _combat_orders.has(id) or bool(actor.get("has_move_target")) \
			or bool(actor.get("has_work_target")) or not bool(colony.call("is_alive", id)) \
			or bool(colony.call("should_end_rest", id)):
		_bed_resume_after_more_food.erase(id)
		return
	if bool(colony.call("should_seek_food", id)):
		if pending_bed.is_empty() and resume_rest and not rest_bed.is_empty():
			_bed_resume_after_more_food[id] = rest_bed
		return
	_bed_resume_after_more_food.erase(id)
	if not pending_bed.is_empty():
		_resume_interrupted_bed(actor, id, pending_bed)
	elif resume_rest:
		_start_rest(actor)


## Release the reservation of every colonist that no longer holds its work
## target. This single place covers depletion, a finished research node, a
## demolished bench, a manual command and a cancelled command, so none of those
## paths can leak a claim.
func _reconcile_assignments() -> void:
	if _auto_assignments.is_empty() and _manual_claims.is_empty():
		return
	var finished: Array = []
	var stale: Array = []
	for id in _auto_assignments.keys():
		var colonist: Object = _colonist_by_id(str(id))
		if colonist == null or not is_instance_valid(colonist):
			finished.append(str(id))
			continue
		if not bool(colonist.get("has_work_target")):
			finished.append(str(id))
			continue
		var assignment: Dictionary = _auto_assignments.get(id, {})
		if _assignment_went_stale(str(assignment.get("key", ""))):
			stale.append(str(id))
	# A stale mining target is dropped *before* the colonist arrives: the
	# remembered index is the only source the scheduler trusts, so it is also
	# the only source allowed to revoke a target. Charging the failure here is
	# what keeps the same dead key from being re-claimed on the next pass.
	for id in stale:
		var stale_colonist: Object = _colonist_by_id(str(id))
		if stale_colonist != null:
			_fail_work_target(stale_colonist, "ore target is no longer minable: memory refreshed")
	for id in finished:
		var assignment: Dictionary = _auto_assignments.get(id, {})
		var abort_reason: String = _take_abort_reason(id)
		_release_auto_by_id(id, str(assignment.get("key", "")))
		if abort_reason != "":
			# The colonist stopped itself (a path that could not be re-planned).
			# Keep the navigation reason: "work target ended" would hide why.
			_note(id, "work stopped: " + abort_reason)
		elif not _work_notes.has(id):
			_note(id, "work target ended")
	_release_finished_manual_claims()


## Manual reservations are released the moment the colonist no longer performs
## the ordered work, which covers completion, cancellation, a new command and a
## manual target that was replaced by a player move.
func _release_finished_manual_claims() -> void:
	if _manual_claims.is_empty():
		return
	var done: Array = []
	for id in _manual_claims.keys():
		var colonist: Object = _colonist_by_id(str(id))
		if colonist == null or not is_instance_valid(colonist):
			done.append(str(id))
			continue
		if not bool(colonist.get("has_work_target")) or str(colonist.get("work_source")) != "manual":
			done.append(str(id))
	for id in done:
		var colonist_id: String = str(id)
		# A manual order ends exactly like an automatic one: when the colonist
		# stopped itself because its path could not be re-planned, that
		# navigation reason is the only explanation the player gets. Consume it
		# here as well, otherwise the HUD falls back to a generic line and the
		# manual case looks like it failed for no reason.
		var abort_reason: String = _take_abort_reason(colonist_id)
		_release_manual(colonist_id)
		if abort_reason != "":
			_note(colonist_id, "work stopped: " + abort_reason)


func _take_abort_reason(colonist_id: String) -> String:
	var colonist: Object = _colonist_by_id(colonist_id)
	if colonist == null or not colonist.has_method("take_abort_reason"):
		return ""
	return str(colonist.call("take_abort_reason"))


## True when a reserved key can no longer be honoured by the remembered world.
## Only mining keys can expire this way; a research key is validated against the
## live colony state at commit time instead.
func _assignment_went_stale(key: String) -> bool:
	if not key.begins_with("mine:"):
		return false
	var parts: PackedStringArray = key.substr(5).split(",")
	if parts.size() != 2:
		return false
	var tile := Vector2i(int(parts[0]), int(parts[1]))
	if fog == null:
		return false
	var memory: Dictionary = fog.state.call("get_remembered_ore", tile)
	return int(memory.get("ore_id", 0)) <= 0 or int(memory.get("ore_remaining", 0)) <= 0


func _release_auto_by_id(colonist_id: String, key: String) -> bool:
	if colonist_id == "":
		return false
	var released: bool = false
	var trip: Dictionary = _auto_assignments.get(colonist_id, {})
	if scheduler != null and str(trip.get("key", "")).begins_with("produce:"):
		if key != "" and key != trip.key:
			return false
		released = WorkshopOrders.release(colony, scheduler, trip, colonist_id)
	elif scheduler != null:
		if key != "":
			released = bool(scheduler.call("release", key, colonist_id))
		if int(scheduler.call("release_all_for", colonist_id)) > 0:
			released = true
	_auto_assignments.erase(colonist_id)
	_food_targets.erase(colonist_id)
	return released


func _release_auto(colonist: Object, reason: String = "") -> bool:
	if colonist == null:
		return false
	var id: String = str(colonist.get("stable_id"))
	var assignment: Variant = _auto_assignments.get(id, null)
	if assignment == null:
		return false
	var key: String = str((assignment as Dictionary).get("key", ""))
	var released: bool = _release_auto_by_id(id, key)
	if reason != "":
		_note(id, reason)
	return released


## Reserve `key` for a manual order. The player outranks an *automatic*
## reservation on the same target (that colonist is stopped and released), but
## two manual orders may never share one target: the existing manual holder
## keeps it and the new order is refused before any command is issued.
func _claim_manual(colonist_id: String, key: String) -> bool:
	if scheduler == null or colonist_id == "" or key == "":
		return false
	if colony != null and colony.has_method("is_alive") \
			and not bool(colony.call("is_alive", colonist_id)):
		return false
	var owner: String = str(scheduler.call("owner_of", key))
	if owner != "" and owner != colonist_id:
		if _manual_claims.has(owner):
			return false
		var other: Object = _colonist_by_id(owner)
		if other != null and is_instance_valid(other):
			# `stop()` and not `cancel_work()`: the preempted colonist may still
			# be walking to a target it no longer owns, and stopping only the
			# work would leave it marching to an abandoned job.
			other.call("stop")
		if _auto_assignments.has(owner):
			_release_auto(other, "manual order from %s took the target" % colonist_id)
		else:
			scheduler.call("release", key, owner)
		_note(owner, "manual order from %s took the target" % colonist_id)
	_release_manual(colonist_id)
	if not bool(scheduler.call("claim", key, colonist_id)):
		return false
	_manual_claims[colonist_id] = key
	return true


func _release_manual(colonist_id: String) -> bool:
	if colonist_id == "":
		return false
	var key: String = str(_manual_claims.get(colonist_id, ""))
	_manual_claims.erase(colonist_id)
	_manual_next_chop.erase(colonist_id)
	var seed := _farm_seed_source_key(_manual_farm_seed_fetches.get(colonist_id, {}))
	if not seed.is_empty() and scheduler != null:
		scheduler.call("release", seed, colonist_id)
	_manual_farm_seed_fetches.erase(colonist_id)
	_manual_carry_harvest.erase(colonist_id)
	_manual_blueprint_deliveries.erase(colonist_id)
	_manual_pantry_deposits.erase(colonist_id)
	_manual_priority_wood_hauls.erase(colonist_id)
	_manual_meal_pickups.erase(colonist_id)
	_manual_ingredient_pickups.erase(colonist_id)
	_retrieve_orders.erase(colonist_id)
	if key == "" or scheduler == null:
		return false
	return bool(scheduler.call("release", key, colonist_id))


## A player command always wins. The reservation is dropped *before* the new
## command is issued, so the automatic system cannot re-claim the target while
## the manual order is still running.
func _detach_auto(colonist: Object, reason: String) -> void:
	if colonist == null:
		return
	_bed_resume_after_more_food.erase(str(colonist.get("stable_id")))
	_release_auto(colonist, reason)


func _note(colonist_id: String, text: String) -> void:
	if colonist_id == "":
		return
	if text == "":
		_work_notes.erase(colonist_id)
		return
	_work_notes[colonist_id] = text
	_note_history.append({"id": colonist_id, "text": text, "t": simulation_time()})
	if _note_history.size() > 512:
		_note_history.pop_front()
	var colonist: Object = _colonist_by_id(colonist_id)
	if colonist != null:
		colonist.set("auto_note", text)


## Read-only reason log. `colonist_id` "" returns every entry.
func work_note_history(colonist_id: String = "") -> Array:
	if colonist_id == "":
		return _note_history.duplicate(true)
	var out: Array = []
	for entry in _note_history:
		if str((entry as Dictionary).get("id", "")) == colonist_id:
			out.append((entry as Dictionary).duplicate(true))
	return out


## True when `text` appears (substring) in any recorded reason for that colonist.
func work_note_contains(colonist_id: String, text: String) -> bool:
	for entry in work_note_history(colonist_id):
		if str((entry as Dictionary).get("text", "")).contains(text):
			return true
	return false


## Guards and sheltered civilians can have no move or work target.
## Only dispatch may cancel a stale shelter order. Inspection treats it as
## reserved until the next simulation pass, even while the game is paused.
func _stationed_for_safety(id: String, reconcile_shelter: bool) -> bool:
	if combat_mode(id) in ["hold", "hold_until_clear", "draft"]:
		return true
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or not actor.has_meta(SHELTER_ORDER_META):
		return false
	return not reconcile_shelter or not _valid_shelter_order(actor).is_empty()


func _accepts_ordinary_automatic_work(id: String, reconcile_shelter: bool, ignore_pause := false) -> bool:
	# Dispatch must still process any stale shelter state before this opt-out.
	return not _stationed_for_safety(id, reconcile_shelter) and (ignore_pause or not _off_duty_workers.has(id))


func _dispatch_pass() -> void:
	# Never issue a route or claim against the temporary spawn positions.
	if _load_failed or _actor_location_plan != null or _actor_location_restore_failed:
		return
	if work_settings == null or scheduler == null:
		return
	if colony == null or _colonists.is_empty():
		return
	var ids: Array = []
	for id_value in _stable_ids():
		var id: String = str(id_value)
		var actor := _colonist_by_id(id)
		if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
				or not bool(colony.call("is_alive", id)):
			continue
		if not _accepts_ordinary_automatic_work(id, true):
			continue
		ids.append(id)
	var duplicates: Array = duplicate_stable_ids()
	if not duplicates.is_empty():
		if not _duplicate_ids_reported:
			_duplicate_ids_reported = true
			push_error("[ColonyExploration] duplicate colonist id(s): %s; automatic work dispatch disabled" % str(duplicates))
		for id in duplicates:
			_note(str(id), "duplicate colonist id: work dispatch disabled")
		return
	_duplicate_ids_reported = false
	_dispatch_passes += 1
	# One budget for the whole pass: every find_path() call that compares two
	# same-priority candidates (including each mining approach probe) is charged
	# here, so the cost of "real path cost" ranking stays fixed per pass.
	var pass_budget: Dictionary = {"calls": 0, "limit": WORK_DISPATCH_PATH_BUDGET}
	_last_pass_path_calls = 0
	_last_pass_cost_samples = 0
	_last_pass_unmeasured = 0
	# A flag describes one ranking attempt. Idle colonists are about to be
	# re-measured, so their old flag is dropped; a busy colonist keeps it, which
	# is what makes "assigned but ranked on a partial comparison" visible.
	for id in ids:
		if not _is_busy(str(id)):
			_ranking_incomplete.erase(str(id))

	var candidates: Array = _work_candidates(ids)
	if candidates.is_empty():
		# A colonist that is already working has no reason to be told there is
		# nothing to do: the candidate list only holds *free* targets, so the
		# targets its own reservation hides are exactly the ones it is busy with.
		for id in ids:
			if _is_busy(str(id)):
				continue
			if not _work_notes.has(str(id)):
				_note(str(id), str(scheduler.REASON_NO_TARGET))
		return

	var policies := {}
	for id: String in ids:
		if _is_busy(id) or colony.should_seek_food(id):
			continue
		var policy := WorkDispatch.priorities(work_settings, id)
		if policy.is_empty():
			_note(id, "all jobs off")
			continue
		policies[id] = policy
	for id: String in WorkDispatch.ordered_workers(policies.keys(), work_settings, policies):
		var colonist := _colonist_by_id(id)
		if colonist == null or _is_busy(id):
			continue
		var priorities: Dictionary = policies[id]
		var ranked: Array = scheduler.call("rank_candidates", candidates, priorities)
		ranked = WorkDispatch.prefer_marked_timber(ranked, not work_settings.timber_marks.is_empty())
		if ranked.is_empty():
			_note(str(id), str(scheduler.REASON_NO_TARGET))
			continue
		# Issue #18: rank by priority first, then by the cost the navigation
		# service actually returned. The measurement is charged to this pass's
		# shared path budget, so comparing candidates can never fan out.
		var measured: Array = _measure_candidates(colonist, str(id), ranked, pass_budget)
		var assigned: bool = false
		for sample in measured:
			if _assign_work(colonist, str(id), sample as Dictionary):
				assigned = true
				break
		if assigned:
			_note(str(id), "")


## Measure the real path cost of the candidates a colonist may take, and return
## them ordered by (priority, cost, stable key).
##
## Priority stays the first key: a cheaper target at a worse priority can never
## outrank the job the player ranked higher, so measurement stops as soon as the
## priority tier changes and something at the better tier was reachable.
##
## Every find_path() call is charged twice — to the colonist's remaining
## WORK_MAX_PATH_ATTEMPTS and to the pass-wide budget — because one mining
## candidate may spend several queries probing interaction cells. Measuring the
## cheapest candidate is also what plans the walk: the winning sample carries its
## path, so assignment never repeats the search.
##
## Issue #18: when the budget runs out mid-ranking the order is *partial*, and
## that is recorded instead of hidden. `_ranking_incomplete` keeps a per-colonist
## "ranking incomplete: path call budget exhausted" flag that survives the
## assignment and the next pass while the colonist is busy, and every candidate
## that could not be measured simply has no sample: nothing gets a made-up cost.
func _measure_candidates(colonist: Object, colonist_id: String, ranked: Array,
		pass_budget: Dictionary) -> Array:
	var measured: Array = []
	var calls_left: int = WORK_MAX_PATH_ATTEMPTS
	var best_priority: int = -1
	var last_failure: String = ""
	var budget_cut: bool = false
	var stopped_at: int = ranked.size()
	for i in ranked.size():
		var item: Variant = ranked[i]
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item as Dictionary
		var key: String = str(entry.get("key", ""))
		if bool(scheduler.call("is_claimed_by_other", key, colonist_id)):
			continue
		# MVP-03-B: a deliver target only exists for the colonist carrying the
		# item, and a pickup target is useless to one whose hands are full. Both
		# are filtered here, before any path search is charged.
		if str(entry.get("carrier", "")) != "" and str(entry.get("carrier", "")) != colonist_id:
			continue
		if bool(entry.get("needs_empty_cargo", false)) and _carried_count(colonist_id) > 0:
			continue
		# Another worker may have taken the last unit earlier in this pass.
		if entry.has("storage"):
			var free: int = _free_stock(entry.storage, entry.item)
			if free < (int(entry.count) if entry.work_kind == "produce_fetch" else 1):
				continue
			entry.count = mini(int(entry.count), free)
		var priority: int = int(entry.get("priority", 0))
		if best_priority < 0:
			best_priority = priority
		elif priority != best_priority and not measured.is_empty():
			break
		if calls_left <= 0 or int(pass_budget["calls"]) >= int(pass_budget["limit"]):
			budget_cut = true
			stopped_at = i
			break
		var probe: Dictionary = _probe_candidate(colonist, entry, pass_budget, calls_left)
		calls_left -= int(probe.get("calls", 0))
		if not bool(probe.get("ok", false)):
			# A refused call is not an unreachable target: the candidate was
			# never measured, so it must not be reported as "unreachable" and it
			# must not end up in the sort with a placeholder cost.
			if str(probe.get("reason", "")) == BUDGET_EXHAUSTED_REASON:
				budget_cut = true
				stopped_at = i
				break
			last_failure = str(probe.get("reason", ""))
			continue
		var sample: Dictionary = entry.duplicate()
		# An alternate keeps this candidate's stable key and priority, but its
		# measured route must reserve and walk to the actual alternate source.
		sample.merge(probe.get("selected_fetch", {}), true)
		sample.merge(probe.get("selected_research", {}), true)
		sample["cost"] = float(probe.get("cost", 0.0))
		sample["plan"] = probe.get("plan", {})
		measured.append(sample)
		_last_pass_cost_samples += 1
		if bool(probe.get("exhausted", false)):
			# The candidate itself is measured, but its own approach cells were
			# only partly compared: the ranking cannot claim completeness.
			budget_cut = true
			stopped_at = i + 1
			break
	if budget_cut:
		_ranking_incomplete[colonist_id] = RANKING_INCOMPLETE_TEXT
		_last_pass_unmeasured += _count_unmeasured(ranked, stopped_at, colonist_id, best_priority)
	if measured.is_empty():
		if budget_cut:
			# The pass never got to compare anything: say so instead of leaving a
			# stale or misleading "nothing to do" note.
			_note(colonist_id, RANKING_INCOMPLETE_TEXT)
		elif last_failure != "":
			# Keep the "why" the old first-success search produced: skipping an
			# unreachable candidate must not leave the colonist with a stale reason.
			_note(colonist_id, "unreachable: " + last_failure)
		return []
	var ordered: Array = scheduler.call("sort_by_path_cost", measured)
	return WorkDispatch.measured_order(ordered, colonist_id,
		work_settings != null and not work_settings.timber_marks.is_empty(),
		str(colony.preferred_construction_site()) if colony != null else "")


## How many candidates of the tier being measured never got a probe because the
## budget ran out. Reported in the dispatch stats, so "this order was partial"
## is a number, not a guess.
func _count_unmeasured(ranked: Array, start: int, colonist_id: String,
		best_priority: int) -> int:
	var count: int = 0
	for i in range(maxi(start, 0), ranked.size()):
		var item: Variant = ranked[i]
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item as Dictionary
		if bool(scheduler.call("is_claimed_by_other", str(entry.get("key", "")), colonist_id)):
			continue
		if best_priority >= 0 and int(entry.get("priority", 0)) != best_priority:
			break
		count += 1
	return count


## One candidate, measured with the shared navigation service. Mining probes up
## to WORK_APPROACH_PROBES interaction cells and keeps the cheapest reachable
## one; research walks straight to the bench's interaction cell.
func _probe_candidate(colonist: Object, candidate: Dictionary, pass_budget: Dictionary,
		calls_left: int, record_ground_refusal: bool = true) -> Dictionary:
	var ctx: Dictionary = {"pass": pass_budget, "left": calls_left, "calls": 0}
	var from_tile: Vector2i = colonist.call("world_tile")
	var target_tile: Vector2i = candidate.get("tile", Vector2i.ZERO)
	var plan: Dictionary = {}
	var selected_fetch: Dictionary = {}
	var selected_research: Dictionary = {}
	var job: String = str(candidate.get("job", ""))
	var work_kind: String = str(candidate.get("work_kind", ""))
	if job == WorkSettings.JOB_RESEARCH:
		if _research_bench_in_use(str(candidate.get("building", "")), colonist):
			plan = {"ok": false, "reason": "research bench in use"}
		else:
			plan = _plan_direct(from_tile, target_tile, WORK_PATH_BUDGET, ctx)
		var alternate_research: Dictionary = candidate.get("alternate_research", {})
		if (not alternate_research.is_empty() and not plan.get("ok", false)
				and plan.get("reason") != BUDGET_EXHAUSTED_REASON
				and not _research_bench_in_use(str(alternate_research.building), colonist)):
			var alternate_plan: Dictionary = _plan_direct(from_tile, alternate_research.tile,
				WORK_PATH_BUDGET, ctx)
			if alternate_plan.get("ok", false):
				plan = alternate_plan
				selected_research = alternate_research
			elif alternate_plan.get("reason") == BUDGET_EXHAUSTED_REASON:
				plan = alternate_plan
	elif work_kind == "sow_fetch" and str(candidate.get("building", "")) != "":
		plan = _plan_direct(from_tile, target_tile, WORK_PATH_BUDGET, ctx)
		var alternate_seed: Dictionary = candidate.get("alternate_seed_source", {})
		var status := str(plan.get("reason", "")).get_slice(":", 0)
		var pantries_refused: bool = not plan.get("ok", false) \
			and status in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]
		if pantries_refused and not alternate_seed.is_empty():
			var alternate_plan := _plan_direct(from_tile, alternate_seed.tile, WORK_PATH_BUDGET, ctx)
			status = str(alternate_plan.get("reason", "")).get_slice(":", 0)
			pantries_refused = not alternate_plan.get("ok", false) \
				and status in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]
			if alternate_plan.get("ok", false):
				plan = alternate_plan
				selected_fetch = alternate_seed
			elif alternate_plan.get("reason") == BUDGET_EXHAUSTED_REASON:
				plan = alternate_plan
		if pantries_refused and candidate.has("seed_plot"):
			var fallback := _probe_automatic_ground_seed(from_tile, candidate.seed_plot, ctx)
			if not fallback.is_empty():
				plan = fallback.plan
				selected_fetch = fallback.get("source", {})
	elif work_kind == "sow_fetch":
		# Direct loose seeds must own the same physical pickup as a pantry
		# fallback. Another worker may have taken it since candidate generation.
		if not _ground_seed_is_available(target_tile):
			plan = {"ok": false, "reason": "pile already claimed"}
		else:
			plan = _plan_adjacent(from_tile, target_tile, WORK_APPROACH_PROBES, WORK_PATH_BUDGET, ctx)
			if plan.get("ok", false):
				selected_fetch = {"ground_pickup": _ground_pickup_key(target_tile), "count": 1}
	elif candidate.has("blueprint_ground_exclusions") and work_kind == "pickup":
		if str(scheduler.call("owner_of", _ground_pickup_key(target_tile))) != "":
			plan = {"ok": false, "reason": "pile already claimed"}
		else:
			plan = _plan_blueprint_ground_approach(from_tile, target_tile, ctx)
			if not plan.get("ok", false) and plan.get("confirmed_refused", false):
				if int(ctx.left) <= 0 or int(pass_budget.calls) >= int(pass_budget.limit):
					plan = {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}
				else:
					var alternate := _backup_blueprint_ground_stack(candidate, target_tile)
					if not alternate.is_empty():
						target_tile = alternate.tile
						plan = _plan_blueprint_ground_approach(from_tile, target_tile, ctx)
			if plan.get("ok", false):
				selected_fetch = {"tile": target_tile, "ground_pickup": _ground_pickup_key(target_tile)}
				selected_fetch.merge(_prefer_ground_blueprint_destination(candidate, target_tile, plan, ctx))
	elif candidate.has("ground_pickup"):
		# This walkability graph has symmetric edges and costs. Searching
		# out of the pickup cell detects an actual sealed source without
		# exhausting the worker's outside region; reverse the same valid
		# route for movement. The separate onward leg still spends one probe.
		plan = _plan_direct(target_tile, from_tile, WORK_PATH_BUDGET, ctx)
		if plan.get("ok", false):
			var onward := _plan_direct(target_tile, candidate.destination, WORK_PATH_BUDGET, ctx)
			if onward.get("ok", false):
				plan.path.reverse()
				plan.goal = target_tile
				plan.cost += onward.cost
			else:
				plan = onward
	elif candidate.has("food_pantry_destination") and work_kind == "pickup":
		# Reserve one search for the onward leg under the same shared budget.
		# An incomplete measure must retry on a later pass, never cost a failure.
		var available := mini(int(ctx.left), int(pass_budget.limit) - int(pass_budget.calls))
		if available < 2:
			plan = {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}
		else:
			plan = _plan_adjacent(from_tile, target_tile, mini(WORK_APPROACH_PROBES, available - 1), WORK_PATH_BUDGET, ctx)
			if plan.get("ok", false):
				var onward := _plan_direct(plan.goal, candidate.food_pantry_destination, WORK_PATH_BUDGET, ctx)
				if not onward.get("ok", false):
					plan = onward
	elif candidate.has("stockpile_destination") and work_kind == "pickup":
		plan = _plan_dispatch_fetch(from_tile, target_tile, candidate.stockpile_destination, ctx)
	elif job in [WorkSettings.JOB_MINING, WorkSettings.JOB_CHOPPING, WorkSettings.JOB_FORAGING] \
			or work_kind == "pickup" or work_kind == "build":
		var blocked: Dictionary = {}
		if work_kind == "build":
			blocked = _site_footprint(str(candidate.get("building", "")))
		plan = _plan_adjacent(from_tile, target_tile, WORK_APPROACH_PROBES,
			WORK_PATH_BUDGET, ctx, blocked)
	elif work_kind in ["haul_fetch", "produce_fetch"]:
		plan = _plan_dispatch_fetch(from_tile, target_tile, candidate.destination, ctx)
		var alternate: Dictionary = candidate.get("alternate_fetch", {})
		if work_kind == "produce_fetch" and not alternate.is_empty() and not plan.get("ok", false) \
				and plan.get("reason") != BUDGET_EXHAUSTED_REASON \
				and _free_stock(alternate.storage, alternate.item) >= int(alternate.count):
			# Only a completed, refused whole-crate probe opens the fallback.
			# Do not start it unless the same pass can afford both its legs.
			if int(ctx.left) < 2 or int(pass_budget.limit) - int(pass_budget.calls) < 2:
				plan = {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}
			else:
				plan = _plan_dispatch_fetch(from_tile, alternate.tile, alternate.destination, ctx)
				if plan.get("ok", false):
					selected_fetch = alternate
	else:
		plan = _plan_direct(from_tile, target_tile, WORK_PATH_BUDGET, ctx)
	if record_ground_refusal and candidate.has("ground_pickup") \
			and not bool(candidate.get("stockpile_plank_source", false)) \
			and not bool(candidate.get("bounded_smelter_source", false)) and not plan.get("ok", false):
		var status := str(plan.get("reason", "")).get_slice(":", 0)
		if status in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]:
			_zoned_berry_after[str(candidate.building)] = target_tile
	return {
		"ok": bool(plan.get("ok", false)),
		"plan": plan,
		"selected_fetch": selected_fetch,
		"selected_research": selected_research,
		"cost": float(plan.get("cost", 0.0)),
		"calls": int(ctx["calls"]),
		"reason": str(plan.get("reason", "")),
		"exhausted": bool(plan.get("exhausted", false)),
	}


## Pantries still come first. Only a real refusal reaches this bounded lookup
## for a nearby, unreserved berry, using the same dispatch path-call budget.
func _probe_automatic_ground_seed(from_tile: Vector2i, plot: Vector2i, ctx: Dictionary) -> Dictionary:
	if int(ctx.left) <= 0 or int(ctx.pass.calls) >= int(ctx.pass.limit):
		return {"plan": {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}}
	var found: Dictionary = _streamer.call("find_ground_stack", FoodConfigScript.FOOD_ITEM_ID, plot,
		HAUL_SEARCH_CHUNK_RADIUS, [], Callable(self, "_ground_seed_is_available"))
	if found.is_empty():
		return {}
	var tile: Vector2i = found.tile
	var pickup := _plan_direct(from_tile, tile, WORK_PATH_BUDGET, ctx) if from_tile == tile \
		else _plan_adjacent(from_tile, tile, WORK_APPROACH_PROBES, WORK_PATH_BUDGET, ctx)
	if not pickup.get("ok", false):
		return {"plan": pickup}
	var onward := _plan_adjacent(pickup.goal, plot, WORK_APPROACH_PROBES, WORK_PATH_BUDGET, ctx)
	if not onward.get("ok", false):
		return {"plan": onward}
	# Count both legs in the ranking but only issue the ordinary seed-fetch
	# path. Normal work still rechecks the plot and sows after collecting.
	pickup.cost = float(pickup.cost) + float(onward.cost)
	if onward.get("exhausted", false):
		pickup["exhausted"] = true
		pickup["reason"] = BUDGET_EXHAUSTED_REASON
	return {"plan": pickup, "source": {"tile": tile, "building": "", "count": 1,
		"ground_pickup": _ground_pickup_key(tile)}}


## For a physical blueprint pile, reject an alternative only after all the
## known legal approach cells disagree. Static blocked cells need no A* call.
func _plan_blueprint_ground_approach(from_tile: Vector2i, pile: Vector2i, ctx: Dictionary) -> Dictionary:
	var blocked: Dictionary = {}
	for offset in APPROACH_ORDER:
		var approach := pile + offset
		if not is_tile_walkable(approach):
			blocked[approach] = true
	if blocked.size() == APPROACH_ORDER.size():
		return {"ok": false, "confirmed_refused": true, "reason": NavigationServiceScript.STATUS_TARGET_BLOCKED}
	return _plan_adjacent(from_tile, pile, APPROACH_ORDER.size(), WORK_PATH_BUDGET, ctx, blocked, true)


## A priority mark may reuse this already-measured physical pile on a different
## compatible site. Never hide the default option from the dispatcher: if the
## marked onward leg does not fit the current budget or isn't reachable, it is
## still this same ordinary candidate for its original site.
func _prefer_ground_blueprint_destination(candidate: Dictionary, pile: Vector2i,
		first: Dictionary, ctx: Dictionary) -> Dictionary:
	if int(ctx.left) <= 0 or int(ctx.pass.calls) >= int(ctx.pass.limit):
		return {}
	var marked := str(colony.call("preferred_construction_site"))
	if marked.is_empty() or marked == str(candidate.building) or tile_state(pile) != ExplorationScript.VISIBLE:
		return {}
	var item := str(candidate.item)
	var needed := int(colony.call("missing_materials", marked).get(item, 0))
	var key := "haul:%s:pickup:%s" % [marked, item]
	if needed <= 0 or int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES \
			or str(scheduler.call("owner_of", key)) != "":
		return {}
	var destination: Vector2i = colony.call("building_interact_tile", marked)
	var chunks := (ChunkCoordsScript.world_to_chunk(pile) - ChunkCoordsScript.world_to_chunk(destination)).abs()
	if maxi(chunks.x, chunks.y) > HAUL_SEARCH_CHUNK_RADIUS:
		return {}
	var onward := _plan_direct(first.goal, destination, WORK_PATH_BUDGET, ctx)
	if not onward.get("ok", false):
		return {}
	return {"building": marked, "key": key, "blueprint_destination": destination,
		"count": mini(needed, ItemTypesScript.CARRY_CAPACITY)}


func _backup_blueprint_ground_stack(candidate: Dictionary, primary: Vector2i) -> Dictionary:
	var item := str(candidate.item)
	var excluded: Array = (candidate.blueprint_ground_exclusions.get(item, []) as Array).duplicate()
	if not excluded.has(primary):
		excluded.append(primary)
	var gate := func(tile: Vector2i) -> bool:
		return tile_state(tile) == ExplorationScript.VISIBLE \
			and str(scheduler.call("owner_of", _ground_pickup_key(tile))) == ""
	return _streamer.call("find_ground_stack", item, candidate.blueprint_destination,
		HAUL_SEARCH_CHUNK_RADIUS, excluded, gate)


## Preflight both fetch legs in the same context, then keep only the path to
## the crate. The fetch cycle still reacquires a path after the actual pickup.
func _plan_dispatch_fetch(from_tile: Vector2i, storage: Vector2i, destination: Vector2i,
		ctx: Dictionary) -> Dictionary:
	var first := _plan_direct(from_tile, storage, WORK_PATH_BUDGET, ctx)
	if not first.get("ok", false):
		return first
	var onward := _plan_direct(storage, destination, WORK_PATH_BUDGET, ctx)
	if not onward.get("ok", false):
		return onward
	first.cost += onward.cost
	return first


## Cells a builder must not stand in: the site's own footprint, in stable order.
## Empty for a site that no longer exists, which makes the refusal happen in the
## work cycle instead of at path time.
func _site_footprint(site_id: String) -> Dictionary:
	var out: Dictionary = {}
	if colony == null or site_id == "":
		return out
	var record: Dictionary = colony.call("get_building", site_id)
	if record.is_empty():
		return out
	var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
	for cell_v in BuildingTypesScript.footprint_cells(str(record.get("type", "")), origin):
		out[cell_v as Vector2i] = true
	return out


## True when the colonist already owns a target (automatic or manual). Used to
## keep dispatch bookkeeping from overwriting the reason of a busy colonist.
func _is_busy(colonist_id: String) -> bool:
	var colonist: Object = _colonist_by_id(colonist_id)
	if colonist == null:
		return false
	# Resting counts as busy: the colonist is doing something on purpose, so an
	# empty candidate list is not a reason to tell it there is nothing to do.
	return _combat_orders.has(colonist_id) or bool(colonist.get("incapacitated")) \
		or bool(colonist.get("is_resting")) or bool(colonist.get("has_move_target")) or bool(colonist.get("has_work_target"))


## Build the bounded candidate list for this pass. Mining candidates come from
## ExplorationState's remember-only ore index, so a tile the colony never saw
## cannot become a work target; the live chunk is never consulted here.
func _work_candidates(ids: Array) -> Array:
	var any_mining: bool = false
	var any_research: bool = false
	var any_chopping: bool = false
	var any_foraging: bool = false
	var any_hauling: bool = false
	var any_construction: bool = false
	var any_production: bool = false
	for id in ids:
		if int(work_settings.call("job_priority", str(id), WorkSettings.JOB_MINING)) > 0:
			any_mining = true
		if int(work_settings.call("job_priority", str(id), WorkSettings.JOB_RESEARCH)) > 0:
			any_research = true
		if int(work_settings.call("job_priority", str(id), WorkSettings.JOB_CHOPPING)) > 0:
			any_chopping = true
		if work_settings.job_priority(str(id), WorkSettings.JOB_FORAGING) > 0:
			any_foraging = true
		if int(work_settings.call("job_priority", str(id), WorkSettings.JOB_HAULING)) > 0:
			any_hauling = true
		if int(work_settings.call("job_priority", str(id), WorkSettings.JOB_CONSTRUCTION)) > 0:
			any_construction = true
		if int(work_settings.call("job_priority", str(id), WorkSettings.JOB_PRODUCTION)) > 0:
			any_production = true
	var out: Array = []
	if any_mining:
		out.append_array(_mining_candidates())
	if any_research:
		out.append_array(_research_candidates())
	if any_foraging:
		out.append_array(_berry_candidates())
		out.append_array(_farm_candidates(ids))
	if any_chopping:
		out.append_array(_tree_candidates())
	if any_hauling:
		out.append_array(_haul_candidates(ids))
	if any_construction:
		out.append_array(_construction_candidates())
	if any_production:
		out.append_array(_production_candidates(ids))
	return out


## Construction targets: every blueprint whose bill is fully delivered and which
## is not finished yet. A site that still waits for materials is not a build
## candidate at all - the colonist would walk there and be refused, and the
## dispatch pass would spend a path search to learn that.
##
## One key per site (`build:<id>`), so two colonists cannot advance the same
## clock in the same pass; the scheduler's claim is what serialises them.
func _construction_candidates() -> Array:
	var out: Array = []
	if colony == null:
		return out
	var preferred := str(colony.call("preferred_construction_site"))
	var first := _construction_candidate(preferred, 0)
	if not first.is_empty():
		out.append(first)
	var sites := blueprint_ids()
	for offset in sites.size():
		if out.size() >= MAX_BUILD_CANDIDATES:
			break
		var site: String = sites[(_dispatch_passes + offset) % sites.size()]
		if not first.is_empty() and site == preferred:
			continue
		var row := _construction_candidate(site, offset + int(not first.is_empty()))
		if not row.is_empty():
			out.append(row)
	return out


func _construction_candidate(site: String, order: int) -> Dictionary:
	if site.is_empty() or bool(colony.call("blueprint_auto_dispatch_paused", site)) \
			or not bool(colony.call("is_supplied", site)):
		return {}
	var key := "build:" + site
	if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES or str(scheduler.call("owner_of", key)) != "":
		return {}
	return {"key": key, "probe_key": "build:%08d" % order, "job": WorkSettings.JOB_CONSTRUCTION,
		"work_kind": "build", "tile": colony.call("building_interact_tile", site), "building": site}


## Stock on the way to being collected is still physically in storage. Only
## active fetch legs reserve units. Cancellation or a reload releases them.
func _free_stock(storage: String, item: String, excluding_worker: String = "") -> int:
	var count: int = colony.call("storage_total", storage, item)
	for worker: String in _auto_assignments:
		if worker == excluding_worker:
			continue
		var assignment: Dictionary = _auto_assignments[worker]
		if assignment.get("storage", "") == storage and assignment.get("item", "") == item:
			count -= int(assignment.get("reserved", 0))
	return maxi(0, count)


## Same locality as ground pickup. Always try the closest crate to the site,
## rotating a second option so an inaccessible front row cannot hide the rest.
func _site_sources(site_tile: Vector2i, item: String, builtin_wood_only := false) -> Array:
	var center: Vector2i = ChunkCoordsScript.world_to_chunk(site_tile)
	var sources: Array = []
	for storage: String in _storages_holding(item):
		if builtin_wood_only and not _is_builtin_wood_storage(colony.call("get_building", storage) as Dictionary):
			continue
		var tile: Vector2i = colony.call("building_interact_tile", storage)
		var delta: Vector2i = (ChunkCoordsScript.world_to_chunk(tile) - center).abs()
		if maxi(delta.x, delta.y) > HAUL_SEARCH_CHUNK_RADIUS or _free_stock(storage, item) == 0:
			continue
		sources.append({"storage": storage, "tile": tile, "distance": tile.distance_squared_to(site_tile)})
	sources.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.distance == b.distance:
			return a.storage < b.storage
		return a.distance < b.distance)
	if sources.size() <= 2:
		return sources
	return [sources[0], sources[1 + _dispatch_passes % (sources.size() - 1)]]


## Reserve one real free pantry unit only when this pantry already supplied
## an in-flight cook, or its meal can actually be picked up nearby. Never
## change the storage ledger, other recipes, manual transfers, or saved data.
## Intake modes restrict automation, not the container's existing items or
## the storage ledger's physical acceptance and retrieval capabilities.
func _automatic_storage_allows(storage: String, item: String) -> bool:
	return bool(colony.call("wood_intake_allows", storage, item)) \
		and not bool(colony.call("pantry_intake_paused", storage)) \
		and (item == FoodConfigScript.MEAL_ITEM_ID or not bool(colony.call("pantry_meals_only", storage)))


func _automatic_storage_space(storage: String, item: String) -> int:
	var free: int = colony.call("storage_remaining", storage)
	if free <= 0 or item != FoodConfigScript.FOOD_ITEM_ID \
			or int(colony.call("storage_capacity", storage)) <= 1 \
			or FoodConfigScript.MEAL_ITEM_ID not in (colony.call("storage_accepted_items", storage) as Array) \
			or int(colony.call("storage_total", storage, FoodConfigScript.MEAL_ITEM_ID)) > 0:
		return free
	# A compatible alternative with physical free space is enough to leave
	# berries alone. It may still be fogged or unreachable: do not turn this
	# storage policy into a second navigation probe.
	var center: Vector2i = colony.call("building_interact_tile", storage)
	for other_v in colony.call("storage_ids"):
		var other: String = str(other_v)
		if other != storage and bool(colony.call("is_complete", other)) \
				and FoodConfigScript.MEAL_ITEM_ID in (colony.call("storage_accepted_items", other) as Array) \
				and int(colony.call("storage_remaining", other)) > 0:
			return free
	var has_meal_picker := false
	for actor in _colonists:
		if actor == null or not is_instance_valid(actor):
			continue
		var id: String = str(actor.get("stable_id"))
		if not bool(colony.call("is_alive", id)):
			continue
		var cargo: Dictionary = colony.call("cargo_of", id)
		var trip: Dictionary = _auto_assignments.get(id, {})
		if trip.get("storage", "") == storage and trip.get("item", "") == item \
				and int(trip.get("reserved", -1)) == 0 and str(actor.get("work_kind")) == "produce" \
				and bool(actor.get("has_work_target")) and cargo.get("item_type_id", "") == item:
			var workshop: String = str(actor.get("work_building_id"))
			var recipe: String = str(colony.call("production_recipe_of", workshop))
			if bool(colony.call("production_enabled", workshop)) \
					and RecipeTypesScript.output_item(recipe) == FoodConfigScript.MEAL_ITEM_ID \
					and int(cargo.get("count", 0)) >= RecipeTypesScript.input_count(recipe):
				return free - 1
		if not work_settings.is_enabled(id, WorkSettings.JOB_HAULING):
			continue
		if cargo.is_empty() and not bool(actor.get("is_resting")) and not colony.should_seek_food(id):
			var already_fetching: bool = str(actor.get("work_kind")) == "pickup" \
				and str(actor.get("work_source")) == "auto" and str(actor.get("work_building_id")) == storage \
				and trip.get("item", "") == FoodConfigScript.MEAL_ITEM_ID
			if already_fetching or (not bool(actor.get("has_move_target")) and not bool(actor.get("has_work_target"))):
				has_meal_picker = true
		if cargo.get("item_type_id", "") == FoodConfigScript.MEAL_ITEM_ID \
				and str(actor.get("work_kind")) != "eat":
			var chunk_delta := (ChunkCoordsScript.world_to_chunk(actor.call("world_tile")) \
				- ChunkCoordsScript.world_to_chunk(center)).abs()
			if maxi(chunk_delta.x, chunk_delta.y) <= HAUL_SEARCH_CHUNK_RADIUS:
				return free - 1
	# No one can pick up a different stack with full hands. Without a free
	# hauler or a pending pickup, let raw cargo unload rather than deadlock.
	if has_meal_picker and _streamer != null and _streamer.has_method("find_ground_stack"):
		var meal: Dictionary = _streamer.call("find_ground_stack",
			FoodConfigScript.MEAL_ITEM_ID, center, HAUL_SEARCH_CHUNK_RADIUS, [])
		if not meal.is_empty():
			return free - 1
	return free


## Build-material hauling.
##   haul_fetch - walk to local stock, then carry only the outstanding bill.
##
##   pickup  - a visible ground stack of something a blueprint still needs. Any
##             colonist with empty hands may take it; a colonist already carrying
##             a load is filtered out before it is measured, so an occupied
##             carrier never wastes a path search on a trip it cannot make.
##   deliver - a colonist already carrying a needed item walks it to the site.
##             Bound to that one carrier, because "the items are on my back" is
##             not a property of a tile.
##
## Splitting the trip in two is what makes the whole thing survive an interrupted
## work cycle: the carried stack lives in ColonyState, so a cancelled haul leaves
## the logs on the colonist instead of dropping them on the ground.
func _haul_candidates(ids: Array) -> Array:
	var out: Array = []
	if colony == null or _streamer == null:
		return out
	if not _streamer.has_method("find_ground_stack"):
		return out
	# Blueprint candidates are emitted first. Storage candidates are
	# appended later, with only their selected physical sources protected.
	var sites: Array = blueprint_ids()
	# Reserve only the physical sources selected by an available blueprint haul.
	# Other stacks of the same item type remain eligible for ordinary storage.
	var blueprint_reserved_tiles: Dictionary = {}
	# Protect only the physical wood pile this explicit two-leg order owns.
	# Other ground stacks and ordinary storage/blueprint sources stay eligible.
	for order: Dictionary in _manual_priority_wood_hauls.values():
		var reserved: Array = blueprint_reserved_tiles.get(ItemTypesScript.ID_WOOD_LOG, [])
		reserved.append(order.source)
		blueprint_reserved_tiles[ItemTypesScript.ID_WOOD_LOG] = reserved
	if _wood_batch_enabled:
		for assignment: Dictionary in _auto_assignments.values():
			if assignment.has("wood_batch_source"):
				var reserved: Array = blueprint_reserved_tiles.get(ItemTypesScript.ID_WOOD_LOG, [])
				reserved.append(assignment.wood_batch_source)
				blueprint_reserved_tiles[ItemTypesScript.ID_WOOD_LOG] = reserved
	var blueprint_reserved_carriers: Dictionary = {}
	# A carrier already following an explicit command cannot automatically
	# deliver their backpack. Snapshot once, independent of the site/recipe loop.
	var player_busy: Dictionary = {}
	for actor in _colonists:
		if is_instance_valid(actor) and _manual_command_active(actor):
			player_busy[str(actor.get("stable_id"))] = true
	# Rotate before the candidate cap. Preserve that order through the
	# smaller path budget without changing claim keys or measured cost ties.
	for offset in sites.size():
		if out.size() >= MAX_HAUL_CANDIDATES:
			return out
		var site: String = sites[(_dispatch_passes + offset) % sites.size()]
		if bool(colony.call("blueprint_auto_dispatch_paused", site)):
			continue
		var missing: Dictionary = colony.call("missing_materials", site)
		if missing.is_empty():
			continue
		var interact: Vector2i = colony.call("building_interact_tile", site)
		var item_ids: Array = missing.keys()
		item_ids.sort()
		for item_v in item_ids:
			var item: String = str(item_v)
			# Cargo held by a worker with hauling off cannot supply this bill.
			var has_hauler := false
			for id_v in ids:
				var carrier: String = str(id_v)
				var cargo: Dictionary = colony.call("cargo_of", carrier)
				if cargo.is_empty() or str(cargo.get("item_type_id", "")) != item:
					continue
				var deliver_key: String = "haul:%s:deliver:%s" % [site, carrier]
				if int(_failed_targets.get(deliver_key, 0)) >= MAX_TARGET_FAILURES:
					continue
				var delivery_owner := str(scheduler.call("owner_of", deliver_key))
				if player_busy.has(carrier) and delivery_owner != carrier:
					continue
				if delivery_owner != "":
					# A real in-flight delivery remains first in line.
					has_hauler = true
					blueprint_reserved_carriers[carrier] = true
					continue
				# Stock can substitute for a backpack which the dispatcher
				# cannot use right now (rest, another order or hunger).
				if _is_busy(carrier) or colony.should_seek_food(carrier):
					continue
				if work_settings.is_enabled(carrier, WorkSettings.JOB_HAULING):
					has_hauler = true
				blueprint_reserved_carriers[carrier] = true
				out.append({
					"key": deliver_key, "probe_key": "haul:%08d" % offset,
					"delivery": {"building_id": site, "item": item,
						"count": mini(int(missing[item]), int(cargo.count))},
					"job": WorkSettings.JOB_HAULING,
					"work_kind": "haul",
					"tile": interact,
					"building": site,
					"item": item,
					"carrier": carrier,
				})
			# Ground and stored alternatives share the same site/item claim.
			# Only one worker can set off, even when two crates are accessible.
			var pickup_key: String = "haul:%s:pickup:%s" % [site, item]
			if int(_failed_targets.get(pickup_key, 0)) >= MAX_TARGET_FAILURES:
				continue
			if has_hauler:
				continue
			var claimed: bool = str(scheduler.call("owner_of", pickup_key)) != ""
			var sources: Array = [] if claimed else _site_sources(interact, item)
			for source: Dictionary in sources:
				if out.size() >= MAX_HAUL_CANDIDATES:
					break
				out.append({
					"key": pickup_key, "probe_key": "haul:%08d" % offset, "job": WorkSettings.JOB_HAULING,
					"work_kind": "haul_fetch", "building": site, "item": item,
					"storage": source.storage, "tile": source.tile, "destination": interact,
					"count": mini(int(missing[item]), ItemTypesScript.CARRY_CAPACITY),
					"needs_empty_cargo": true,
				})
			var reserved_for_item: Array = blueprint_reserved_tiles.get(item, []) as Array
			var center: Vector2i = interact
			var stack: Dictionary = _streamer.call("find_ground_stack",
				item, center, HAUL_SEARCH_CHUNK_RADIUS, reserved_for_item)
			if stack.is_empty():
				continue
			var stack_tile: Vector2i = stack.get("tile", interact) as Vector2i
			if not blueprint_reserved_tiles.has(item):
				blueprint_reserved_tiles[item] = []
			reserved_for_item = blueprint_reserved_tiles[item] as Array
			if not reserved_for_item.has(stack_tile):
				reserved_for_item.append(stack_tile)
			if claimed:
				continue
			if out.size() >= MAX_HAUL_CANDIDATES:
				return out
			out.append({
				"key": pickup_key, "probe_key": "haul:%08d" % offset,
				"job": WorkSettings.JOB_HAULING,
				"work_kind": "pickup",
				"tile": stack.get("tile", interact),
				"building": site,
				"item": item,
				"count": mini(int(missing[item]), ItemTypesScript.CARRY_CAPACITY),
				"blueprint_destination": interact,
				"blueprint_ground_exclusions": blueprint_reserved_tiles,
				"needs_empty_cargo": true,
			})
	# MVP-05-A storage deposits. Capacity is checked again at the commit, so a
	# candidate here is only "worth walking to", never a reservation of space.
	if not colony.has_method("storage_ids"):
		return out
	# Storage receives all surplus resources. Only the exact ground stacks and
	# carriers already selected by blueprint work above are protected from a
	# competing deposit candidate; unrelated same-type items stay available.
	for storage_v in colony.call("storage_ids"):
		if out.size() >= MAX_HAUL_CANDIDATES:
			return out
		var storage: String = str(storage_v)
		if not bool(colony.call("is_complete", storage)) \
				or not bool(colony.call("is_storage_building", storage)):
			continue
		var storage_free: int = colony.call("storage_remaining", storage)
		if storage_free <= 0:
			continue
		var interact: Vector2i = colony.call("building_interact_tile", storage)
		for item_v in (colony.call("storage_accepted_items", storage) as Array):
			var item: String = str(item_v)
			if not _automatic_storage_allows(storage, item):
				continue
			if storage_free == 1 and item == FoodConfigScript.FOOD_ITEM_ID \
					and _automatic_storage_space(storage, item) <= 0:
				continue
			for id_v in ids:
				var carrier: String = str(id_v)
				var cargo: Dictionary = colony.call("cargo_of", carrier)
				if cargo.is_empty() or str(cargo.get("item_type_id", "")) != item:
					continue
				if blueprint_reserved_carriers.has(carrier):
					continue
				var key: String = "haulstore:%s:deliver:%s" % [storage, carrier]
				if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES:
					continue
				if str(scheduler.call("owner_of", key)) != "":
					continue
				out.append({
					"key": key,
					"job": WorkSettings.JOB_HAULING,
					"work_kind": "haul",
					"tile": interact,
					"building": storage,
					"item": item,
					"carrier": carrier,
				})
			var pickup_key: String = "haulstore:%s:pickup:%s" % [storage, item]
			if int(_failed_targets.get(pickup_key, 0)) >= MAX_TARGET_FAILURES:
				continue
			if str(scheduler.call("owner_of", pickup_key)) != "":
				continue
			if _hauling_carrier_exists_for(ids, item):
				continue
			var excluded_tiles: Array = blueprint_reserved_tiles.get(item, []) as Array
			var source_gate := Callable()
			if item == FoodConfigScript.MEAL_ITEM_ID:
				source_gate = func(source: Vector2i) -> bool: return not _ground_meal_reserved_for_order(source)
			elif _stockpile_item_allowed(item) and not work_settings.stockpile_tiles.is_empty():
				source_gate = func(source: Vector2i) -> bool: return not _stockpile_holds_source(source)
			var stack: Dictionary = _streamer.call("find_ground_stack", item,
				interact, HAUL_SEARCH_CHUNK_RADIUS, excluded_tiles, source_gate)
			if stack.is_empty():
				continue
			var offer := {
				"key": pickup_key,
				"job": WorkSettings.JOB_HAULING,
				"work_kind": "pickup",
				"tile": stack.get("tile", interact),
				"building": storage,
				"item": item,
				"needs_empty_cargo": true,
			}
			if FoodConfigScript.restore_for(item) > 0.0:
				offer["food_pantry_destination"] = interact
			out.append(offer)
	_append_stockpile_candidates(out, ids, blueprint_reserved_tiles, blueprint_reserved_carriers)
	return out


## A designation on unseen ground is preserved without re-reading it.
## Visible conflicts (such as a newer growing zone or building) mean this
## is no longer stocked ground for the existing source selection.
func _stockpile_holds_source(tile: Vector2i) -> bool:
	return work_settings.stockpile_tiles.has(tile) and (
		tile_state(tile) != ExplorationScript.VISIBLE or _stockpile_ground(tile))


func _stockpile_item_allowed(item: String) -> bool:
	return item in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_FOOD_RAW_MEAT] \
		or (item != FoodConfigScript.MEAL_ITEM_ID and FoodConfigScript.restore_for(item) > 0.0)


## The ground itself determines a cell's role. An empty cell accepts a
## supported item; a nonempty cell accepts only that physical item's type.
## There is no second inventory, saved policy, or mixing at delivery time.
func _stockpile_intake(tile: Vector2i) -> Dictionary:
	if not work_settings.stockpile_tiles.has(tile) or not _stockpile_ground(tile):
		return {}
	var info := ground_items_at(tile)
	if not bool(info.get("available", false)):
		return {}
	var item := ItemTypesScript.ID_WOOD_LOG if work_settings.stockpile_requires_wood(tile) else ""
	var count := 0
	for stack: Dictionary in info.get("items", []):
		var kind := str(stack.get("item_type_id", ""))
		if not _stockpile_item_allowed(kind) or (item != "" and item != kind):
			return {}
		item = kind
		count += int(stack.get("count", 0))
	return {"item": item, "room": maxi(0, ItemTypesScript.MAX_STACK_COUNT - count)}


func _wood_stockpile_mode_offer(tile: Vector2i) -> Dictionary:
	if work_settings == null or not work_settings.stockpile_tiles.has(tile) or not _stockpile_ground(tile):
		return {}
	var already: bool = work_settings.stockpile_requires_wood(tile)
	if not already:
		var intake := _stockpile_intake(tile)
		if intake.is_empty() or str(intake.item) not in ["", ItemTypesScript.ID_WOOD_LOG]:
			return {}
	return {"tile": tile, "wood_only": already}


func _execute_wood_stockpile_mode() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_wood_stockpile_mode", {})
	_context_target = {}
	if offered.is_empty() or offered != _wood_stockpile_mode_offer(offered.tile) \
			or not work_settings.set_stockpile_wood_only(offered.tile, not bool(offered.wood_only)):
		var error := tr("Stockpile changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	return {"ok": true, "error": ""}


func _stockpile_rejects_nonwood(tile: Vector2i, item: String) -> bool:
	return work_settings != null and item != "" and item != ItemTypesScript.ID_WOOD_LOG \
		and work_settings.stockpile_requires_wood(tile)


func _stockpile_room(tile: Vector2i, item: String = ItemTypesScript.ID_WOOD_LOG) -> int:
	var intake := _stockpile_intake(tile)
	if not _stockpile_item_allowed(item) or intake.is_empty() or intake.item not in ["", item]:
		return 0
	return int(intake.room)


## Food seeking reserves its real ground tile before ordinary work dispatch.
## Respect that reservation both while offering a haul and on the source turn.
func _stockpile_can_take_source(tile: Vector2i, item: String) -> bool:
	return tile_state(tile) == ExplorationScript.VISIBLE and not _stockpile_holds_source(tile) \
		and (FoodConfigScript.restore_for(item) <= 0.0 or scheduler.owner_of(_food_target_key(tile)) == "")


func _append_stockpile_candidates(out: Array, ids: Array, reserved_tiles: Dictionary,
		reserved_carriers: Dictionary) -> void:
	var marks: Dictionary = work_settings.stockpile_tiles
	if marks.is_empty() or out.size() >= MAX_HAUL_CANDIDATES:
		return
	var tiles: Array = work_settings.stockpile_tile_order()
	var types: Array = [ItemTypesScript.ID_WOOD_LOG, FoodConfigScript.FOOD_ITEM_ID, ItemTypesScript.ID_FOOD_RAW_MEAT]
	for registered_item: String in FoodConfigScript.pantry_order():
		if _stockpile_item_allowed(registered_item) and not types.has(registered_item):
			types.append(registered_item)
	# The fixed window advances by its full span each pass and wraps. Filled,
	# blocked or unseen marks consume inspection slots too; no failed mark can
	# turn a dispatch into a historical map scan, or starve later marks.
	const WINDOW := 4
	for offset in mini(WINDOW, tiles.size()):
		if out.size() >= MAX_HAUL_CANDIDATES:
			break
		var index := _stockpile_window_offset % tiles.size()
		_stockpile_window_offset = (index + 1) % tiles.size()
		var tile: Vector2i = tiles[index]
		var intake := _stockpile_intake(tile)
		if intake.is_empty() or int(intake.room) <= 0:
			continue
		for item: String in types:
			if intake.item not in ["", item]:
				continue
			_append_stockpile_item_offer(out, ids, reserved_tiles.get(item, []), reserved_carriers,
				tile, item, int(intake.room))


func _append_stockpile_item_offer(out: Array, ids: Array, excluded: Array, reserved_carriers: Dictionary,
		tile: Vector2i, item: String, room: int) -> void:
	for id_v in ids:
		if out.size() >= MAX_HAUL_CANDIDATES:
			return
		var id := str(id_v)
		var cargo: Dictionary = colony.call("cargo_of", id)
		if cargo.get("item_type_id", "") != item or int(cargo.get("count", 0)) > room \
				or reserved_carriers.has(id):
			continue
		out.append({"key": "stockpile:deliver:%d,%d:%s" % [tile.x, tile.y, id],
			"job": WorkSettings.JOB_HAULING, "work_kind": "haul", "tile": tile,
			"item": item, "carrier": id, "stockpile_destination": tile})
	if out.size() >= MAX_HAUL_CANDIDATES or _hauling_carrier_exists_for(ids, item):
		return
	var stack: Dictionary = _streamer.call("find_ground_stack", item, tile, HAUL_SEARCH_CHUNK_RADIUS, excluded,
		func(source: Vector2i) -> bool:
			return _stockpile_can_take_source(source, item) and (item == ItemTypesScript.ID_WOOD_LOG \
				or scheduler.owner_of(_ground_pickup_key(source)) == ""))
	if stack.is_empty():
		return
	var source: Vector2i = stack.tile
	# Non-wood uses the same physical claim as manual pickup.
	# Keep the existing original wood claim and blueprint coordination.
	var key := _ground_pickup_key(source) if item != ItemTypesScript.ID_WOOD_LOG \
		else "stockpile:pickup:%d,%d" % [source.x, source.y]
	out.append({"key": key, "job": WorkSettings.JOB_HAULING, "work_kind": "pickup", "tile": source,
		"item": item, "needs_empty_cargo": true, "stockpile_destination": tile})


## MVP-05-B production targets.
##
## One key per workshop (`produce:<id>`) covers both legs of the job, so the
## reservation that stops two colonists from working the same bench also stops a
## second colonist from carrying a log towards it. The leg offered depends on
## whether somebody already holds the recipe input:
##
##   produce       - that carrier walks to the workshop and runs the recipe.
##   produce_fetch - walk to a storage building and take an exact reserved
##                   amount. A carrier with a partial stack can top it up at
##                   another crate through the same dispatch and path budget.
##
## A workshop with the order switched off emits nothing at all: "paused" is not
## a target, it is the absence of one. The recipe is read from RecipeTypes, so
## this function names no item id and no number itself.
##
## The cap is global (`MAX_PRODUCTION_CANDIDATES`), so exactly one candidate is
## emitted per runnable workshop per pass: either the produce leg for a carrier
## already holding the input, or a fetch leg for a single crate that workshop
## owns. Extra crates of the same workshop do not ride along in the same pass.
##
## They used to. Every crate of a workshop shares one `produce:<workshop>` key,
## and rank_candidates() orders by (priority, key) with a per-colonist
## measurement budget of WORK_MAX_PATH_ATTEMPTS. A workshop owning many crates
## therefore filled that whole measurement window with its own keys and left the
## other workshops' candidates unmeasured -- even under the global cap of eight
## and even with only two runnable benches. `_storages_in_pass_order()` turns the
## crate list of each workshop by one crate per dispatch pass instead, so every
## crate still gets its own path search, just in a later pass.
##
## Two bounds sit on top of that: a crate belongs to exactly one bench, and the
## set of benches on offer rotates once there are more of them than a colonist
## can measure in one pass.
## A deliberately single-stove mode. Ordinary orders never call the stock
## count, and a second finished stove suspends only the reserve order.
const MEAL_RESERVE_TARGET := 2


func _meal_reserve_block(workshop: String) -> String:
	if not bool(colony.call("meal_reserve", workshop)):
		return ""
	return str(_meal_reserve_feedback(workshop).get("block", ""))


func _meal_reserve_feedback(workshop: String) -> Dictionary:
	var info := {"target": MEAL_RESERVE_TARGET, "count": -1, "met": false, "block": ""}
	if colony.call("production_recipe_of", workshop) not in [
			RecipeTypesScript.RECIPE_BERRY_MEAL, RecipeTypesScript.RECIPE_MEAT_MEAL]:
		info.block = "Reserve cooking needs the standard berry meal recipe"
		return info
	var stoves: int = 0
	for id: String in colony.call("buildings_of_type", BuildingTypesScript.TYPE_WOOD_COOKSTOVE):
		if bool(colony.call("is_complete", id)):
			stoves += 1
			if stoves > 1:
				info.block = "Reserve cooking waits until there is one finished stove"
				return info
	var meals: int = colony.call("storage_total_all", FoodConfigScript.MEAL_ITEM_ID)
	if meals >= MEAL_RESERVE_TARGET:
		return _meal_reserve_met(info)
	for id: String in _living_ids():
		var held: Dictionary = colony.call("cargo_of", id)
		if held.get("item_type_id", "") == FoodConfigScript.MEAL_ITEM_ID:
			meals += int(held.get("count", 0))
			if meals >= MEAL_RESERVE_TARGET:
				return _meal_reserve_met(info)
	var interact: Vector2i = colony.call("building_interact_tile", workshop)
	for tile: Vector2i in _production_output_cells(interact):
		if _outside_world(tile):
			continue
		var count := ground_item_count(tile, FoodConfigScript.MEAL_ITEM_ID)
		if count < 0:
			info.block = "Reserve cooking waits for the stove area to load"
			return info
		meals += count
		if meals >= MEAL_RESERVE_TARGET:
			return _meal_reserve_met(info)
	info.count = meals
	return info


func _meal_reserve_met(info: Dictionary) -> Dictionary:
	# The production guard deliberately stops counting at the target; this
	# guarantees the target is met, not that the total is exactly two.
	info.met = true
	info.block = "Two meals already counted"
	return info


func _production_power_block(workshop: String, type_id: String) -> String:
	if BuildingTypesScript.power_demand(type_id) > 0 and not _industrial_powered(workshop):
		return "Workshop needs power"
	return ""


## One physical unit belongs to exactly one of these ledgers. Commit and
## transfer are synchronous; promises, reservations and delivered bills are not stock.
func _shared_production_reserve_block(workshop: String) -> String:
	var record: Dictionary = colony.call("get_building", workshop)
	var power_block := _production_power_block(workshop, str(record.get("type", "")))
	if not power_block.is_empty():
		return power_block
	if not bool(colony.call("has_output_reserve", workshop)):
		return _meal_reserve_block(workshop)
	var target: int = colony.call("plank_reserve_target", workshop)
	return _plank_reserve_stock_block(workshop, target)


func _plank_reserve_stock_block(workshop: String, target: int) -> String:
	var item := ItemTypesScript.ID_WOOD_PLANK
	var count: int = colony.call("storage_total_all", item)
	for id: String in _living_ids():
		if count >= target:
			break
		var cargo: Dictionary = colony.call("cargo_of", id)
		if cargo.get("item_type_id", "") == item:
			count += int(cargo.get("count", 0))
	var interact: Vector2i = colony.call("building_interact_tile", workshop)
	for tile: Vector2i in _production_output_cells(interact):
		if count >= target:
			break
		if _outside_world(tile):
			continue
		var at := ground_item_count(tile, item)
		if at < 0:
			return tr("Plank reserve waits for the workshop area to load")
		count += at
	return tr("%d planks already available") % target if count >= target else ""


func _managed_workshop(id: String, tile: Vector2i) -> bool:
	return not _load_failed and WorkshopOrders.manageable(colony, id, tile)


func _plank_reserve_action(workshop: String, tile: Vector2i) -> String:
	if scheduler == null or not _managed_workshop(workshop, tile):
		return ""
	if bool(colony.call("has_output_reserve", workshop)):
		return "plank_reserve_stop"
	if not str(scheduler.call("owner_of", "produce:" + workshop)).is_empty():
		return ""
	return "plank_reserve_start" if bool(colony.call("can_start_plank_reserve", workshop)) else ""


func _production_candidates(ids: Array, only_dormant: String = "", visible_sources_only := false,
		allow_named_farm_berries := false) -> Array:
	var out: Array = []
	if colony == null or scheduler == null or not colony.has_method("production_ids"):
		return out
	# One cheap pass over the benches that can run right now. The rotation below
	# needs the whole runnable set before a single candidate is emitted.
	var runnable: Array = []
	var recipes: Dictionary = {}
	var potential_probes: int = 0
	for workshop_v in (colony.call("production_ids") as Array):
		var workshop: String = str(workshop_v)
		if not only_dormant.is_empty() and workshop != only_dormant:
			continue
		if not bool(colony.call("is_production_building", workshop)) \
				or not bool(colony.call("is_complete", workshop)):
			continue
		if workshop != only_dormant and (not bool(colony.call("production_enabled", workshop)) or _shared_production_reserve_block(workshop) != ""):
			continue
		var recipe: String = str(colony.call("production_recipe_of", workshop))
		var input_item: String = RecipeTypesScript.input_item(recipe)
		var input_count: int = RecipeTypesScript.input_count(recipe)
		if input_item == "" or input_count <= 0:
			continue
		var key: String = "produce:%s" % workshop
		if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES:
			continue
		if str(scheduler.call("owner_of", key)) != "":
			continue
		runnable.append(workshop)
		recipes[workshop] = {"item": input_item, "count": input_count}
		potential_probes += 4 if input_count > 1 else 2
	if runnable.is_empty():
		return out
	# Two probes normally, or up to four when a complete crate fails and a
	# multi-unit input has a fragment fallback. Rotate the logical workshops
	# before a fixed prefix can consume the full budget every pass.
	var windowed: bool = potential_probes > WORK_MAX_PATH_ATTEMPTS
	var window: Array = runnable
	if windowed:
		window = _workshops_in_pass_order(runnable, WORK_MAX_PATH_ATTEMPTS)
	# Crate ownership is one per-pass decision shared by every bench: computing
	# it once per recipe input replaces the old per-bench rescan of all benches
	# against all crates.
	var ownership: Dictionary = {}
	var shared_pool_offered: Dictionary = {}
	var continuation_offered: Dictionary = {}
	var demand := MaterialDemand.new(colony, _auto_assignments, _manual_blueprint_deliveries)
	# At most one timber source check per automatic production pass. Rotate
	# eligible finite benches within the existing candidate and route budget.
	var finite_plank_benches: Array[String] = []
	if only_dormant.is_empty():
		for candidate: String in window:
			if int(colony.call("production_remaining", candidate)) > 0 \
					and str(colony.call("production_recipe_of", candidate)) == RecipeTypesScript.RECIPE_PLANK:
				finite_plank_benches.append(candidate)
	var ground_bench := ""
	if not finite_plank_benches.is_empty():
		ground_bench = finite_plank_benches[_dispatch_passes % finite_plank_benches.size()]
	var finite_smelters: Array[String] = []
	if only_dormant.is_empty() and not work_settings.stockpile_tiles.is_empty():
		for candidate: String in window:
			var inputs: Dictionary = recipes[candidate]
			if _is_zoned_smelting_recipe(candidate, str(inputs.item), int(inputs.count)):
				finite_smelters.append(candidate)
	var ground_smelter := ""
	if not finite_smelters.is_empty():
		ground_smelter = finite_smelters[_dispatch_passes % finite_smelters.size()]
	for offset in window.size():
		var workshop: String = str(window[offset])
		var inputs: Dictionary = recipes[workshop] as Dictionary
		var input_item: String = str(inputs["item"])
		var input_count: int = int(inputs["count"])
		var key: String = "produce:%s" % workshop
		var head: Dictionary = {}
		var supply := ProductionInput.choose_carrier(demand, work_settings, ids,
			input_item, input_count, _auto_assignments, continuation_offered)
		if supply.missing == 0:
			head = _produce_candidate(workshop, key, input_item,
				colony.call("building_interact_tile", workshop), supply.carrier)
		else:
			var partial_carrier: String = supply.carrier
			var missing: int = supply.missing
			if not ownership.has(input_item):
				ownership[input_item] = _crate_ownership(input_item, only_dormant, visible_sources_only)
			var offer := ProductionInput.workshop_stock_offer(ownership[input_item], workshop, missing,
				_dispatch_passes, not partial_carrier.is_empty(), not shared_pool_offered.has(input_item))
			if offer.has("uses_shared_pool"):
				shared_pool_offered[input_item] = true
			if not offer.is_empty():
				head = ProductionInput.fetch_candidate(colony, workshop, key, input_item, offer.count, offer.storage, partial_carrier)
				if offer.has("fallback"):
					head["alternate_fetch"] = ProductionInput.fetch_candidate(colony, workshop, key, input_item,
						offer.fallback.count, offer.fallback.storage, partial_carrier)
				if not partial_carrier.is_empty():
					continuation_offered[partial_carrier] = true
			elif partial_carrier.is_empty() and workshop == ground_bench:
				head = _stockpile_plank_candidate(workshop, "", true)
			elif partial_carrier.is_empty() and workshop == ground_smelter:
				head = _shared_smelter_stockpile_offer(workshop, key, input_item, input_count,
					floori(float(_dispatch_passes) / float(finite_smelters.size())))
			elif partial_carrier.is_empty() and (
					_is_zoned_berry_recipe(workshop, input_item, input_count)
					or _is_zoned_alternate_cooking_recipe(workshop, input_item, input_count)):
				head = _zoned_berry_fetch_candidate(workshop, key, input_count, input_item)
				if head.is_empty() and (visible_sources_only or allow_named_farm_berries) \
						and input_item == FoodConfigScript.FOOD_ITEM_ID:
					head = _named_farm_berry_fetch_candidate(workshop, key, input_count)
		if head.is_empty():
			continue
		if out.size() >= MAX_PRODUCTION_CANDIDATES:
			break
		if head.work_kind == "produce_fetch" and not str(head.carrier).is_empty():
			# Measure before generic storage at equal priority. No special
			# dispatch is granted unless both legs actually pass preflight.
			head["probe_key"] = "haul_continuation:%08d" % offset
		elif windowed:
			# Only the probe order rotates. Claims and measured-cost tie breaks
			# keep the stable produce:<workshop> target.
			head["probe_key"] = "produce:%08d" % offset
		out.append(head)
	return out


## Deliberately only the existing one-batch berry stove. A player's cargo or
## the usual warehouse offer has already had its chance before this fallback.
func _is_zoned_berry_recipe(workshop: String, item: String, count: int) -> bool:
	return item == FoodConfigScript.FOOD_ITEM_ID and count > 0 \
		and count == RecipeTypesScript.input_count(RecipeTypesScript.RECIPE_BERRY_MEAL) \
		and colony.call("production_recipe_of", workshop) == RecipeTypesScript.RECIPE_BERRY_MEAL \
		and colony.call("get_building", workshop).get("type") == BuildingTypesScript.TYPE_WOOD_COOKSTOVE


## A finite alternate recipe or the explicit meat reserve may use its declared
## marked buffer; finite edible authored crops keep their existing path. This does not grant
## the ingredient itself nutrition or changes the ordinary berry recipe.
func _is_zoned_alternate_cooking_recipe(workshop: String, item: String, count: int) -> bool:
	if count != 1 or not ItemTypesScript.is_valid_id(item) or not production_order_enabled(workshop) \
			or colony.call("get_building", workshop).get("type") != BuildingTypesScript.TYPE_WOOD_COOKSTOVE:
		return false
	var recipe := str(colony.call("production_recipe_of", workshop))
	if int(colony.call("production_remaining", workshop)) <= 0 and not (
			recipe == RecipeTypesScript.RECIPE_MEAT_MEAL and bool(colony.call("meal_reserve", workshop))
			and _meal_reserve_block(workshop).is_empty()):
		return false
	var edible_crop := item.begins_with("crop.") and FoodConfigScript.restore_for(item) > 0.0
	return (edible_crop or RecipeTypesScript.accepts_marked_stockpile_input(recipe)) \
		and RecipeTypesScript.is_alternate_for(recipe, BuildingTypesScript.TYPE_WOOD_COOKSTOVE) \
		and RecipeTypesScript.input_item(recipe) == item and RecipeTypesScript.input_count(recipe) == count \
		and RecipeTypesScript.output_item(recipe) == FoodConfigScript.MEAL_ITEM_ID


## Ore permission comes from the same recipe flag as other marked inputs.
## Only a whole finite batch on the existing smelter may use this fallback.
func _is_zoned_smelting_recipe(workshop: String, item: String, count: int) -> bool:
	if count != 2 or item not in [ItemTypesScript.ID_IRON_ORE, ItemTypesScript.ID_COPPER_ORE] \
			or not production_order_enabled(workshop) or int(colony.call("production_remaining", workshop)) <= 0 \
			or str(colony.call("get_building", workshop).get("type", "")) != BuildingTypesScript.TYPE_IRON_SMELTER:
		return false
	var recipe := str(colony.call("production_recipe_of", workshop))
	return RecipeTypesScript.accepts_marked_stockpile_input(recipe) and RecipeTypesScript.input_item(recipe) == item \
		and RecipeTypesScript.input_count(recipe) == count


func _shared_smelter_stockpile_offer(workshop: String, key: String, item: String, count: int, turn: int) -> Dictionary:
	var destination: Vector2i = colony.call("building_interact_tile", workshop)
	var sources := _smelter_stockpile_sources(destination, item, count)
	if sources.is_empty():
		return {}
	var source: Vector2i = sources[turn % sources.size()].tile
	return {"key": key, "job": WorkSettings.JOB_PRODUCTION, "work_kind": "produce_fetch",
		"item": item, "count": count, "tile": source, "destination": destination, "building": workshop,
		"carrier": "", "ground_pickup": _ground_pickup_key(source), "needs_empty_cargo": true,
		"marked_input_recipe": str(colony.call("production_recipe_of", workshop)), "bounded_smelter_source": true}


## Ground scanners already disregard empty stacks. A larger batch must also
## skip short stacks before a route is offered. Arrival still rechecks the count.
func _zoned_berry_source_allowed(tile: Vector2i) -> bool:
	return work_settings.stockpile_tiles.has(tile) and _stockpile_ground(tile) \
		and scheduler.owner_of(_food_target_key(tile)) == ""


func _zoned_berry_unclaimed(tile: Vector2i, item: String, minimum: int) -> bool:
	return _zoned_berry_source_allowed(tile) and not _stockpile_rejects_nonwood(tile, item) \
		and scheduler.owner_of(_ground_pickup_key(tile)) == "" \
		and (item == FoodConfigScript.FOOD_ITEM_ID or not _ground_food_reserved_for_item(tile, item)) \
		and (minimum <= 1 or ground_item_count(tile, item) >= minimum)


func _zoned_berry_page_entry(tile: Vector2i, item: String, center_chunk: Vector2i, after: Variant,
		requested_item: String, minimum: int) -> bool:
	if item != requested_item:
		return false
	if after is Vector2i and (tile.y < after.y or (tile.y == after.y and tile.x <= after.x)):
		return false
	var chunk: Vector2i = ChunkCoordsScript.world_to_chunk(tile)
	if maxi(absi(chunk.x - center_chunk.x), absi(chunk.y - center_chunk.y)) > HAUL_SEARCH_CHUNK_RADIUS:
		return false
	return _zoned_berry_unclaimed(tile, item, minimum)


func _ground_pickup_key(tile: Vector2i) -> String:
	return "pickup:%d,%d" % [tile.x, tile.y]


func _zoned_berry_fetch_candidate(workshop: String, key: String, count: int,
		item: String = FoodConfigScript.FOOD_ITEM_ID) -> Dictionary:
	if work_settings.stockpile_tiles.is_empty():
		return {}
	var destination: Vector2i = colony.call("building_interact_tile", workshop)
	var stack: Dictionary = {}
	if not _zoned_berry_after.has(workshop):
		stack = _streamer.call("find_ground_stack", item, destination, HAUL_SEARCH_CHUNK_RADIUS, [],
			Callable(self, "_zoned_berry_unclaimed").bind(item, count))
	else:
		# One offer, two ordinary route legs, unchanged A* budget. Only a
		# measured refusal advances the cursor to the next row/column on the
		# next dispatch. If that page ended, wrap to the first eligible tile.
		var center_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(destination)
		var accept := Callable(self, "_zoned_berry_page_entry")
		var page: Array = _streamer.call("active_ground_stacks", 1,
			accept.bind(center_chunk, _zoned_berry_after[workshop], item, count))
		if page.is_empty():
			page = _streamer.call("active_ground_stacks", 1, accept.bind(center_chunk, null, item, count))
		if not page.is_empty():
			stack = page[0]
	if stack.is_empty():
		return {}
	var source: Vector2i = stack.tile
	var candidate := {"key": key, "job": WorkSettings.JOB_PRODUCTION, "work_kind": "produce_fetch",
		"count": count, "tile": source, "destination": destination, "building": workshop,
		"item": item, "carrier": "", "ground_pickup": _ground_pickup_key(source), "needs_empty_cargo": true}
	if item != FoodConfigScript.FOOD_ITEM_ID:
		candidate["marked_input_recipe"] = str(colony.call("production_recipe_of", workshop))
	return candidate


## Manual cooking may use berries already on a marked farm square, but
## never pick the plant itself or take precedence over any ordinary store.
func _named_farm_berry_source_allowed(tile: Vector2i, owner: String = "") -> bool:
	return work_settings.farm_marks.has(tile) and _ground_seed_is_available(tile, owner) \
		and building_at(tile).is_empty() and is_tile_walkable(tile)


func _named_farm_berry_fetch_candidate(workshop: String, key: String, count: int, excluded: Array = []) -> Dictionary:
	if _streamer == null or work_settings.farm_marks.is_empty():
		return {}
	var destination: Vector2i = colony.call("building_interact_tile", workshop)
	var item := FoodConfigScript.FOOD_ITEM_ID
	var stack: Dictionary = _streamer.call("find_ground_stack", item, destination,
		HAUL_SEARCH_CHUNK_RADIUS, excluded, func(tile: Vector2i) -> bool:
			return _named_farm_berry_source_allowed(tile) \
				and (count <= 1 or ground_item_count(tile, item) >= count))
	if stack.is_empty():
		return {}
	var source: Vector2i = stack.tile
	return {"key": key, "job": WorkSettings.JOB_PRODUCTION, "work_kind": "produce_fetch",
		"count": count, "tile": source, "destination": destination, "building": workshop,
		"item": item, "carrier": "", "ground_pickup": _ground_pickup_key(source),
		"needs_empty_cargo": true, "named_farm_berries": true}


func _produce_candidate(workshop: String, key: String, input_item: String,
		interact: Vector2i, carrier: String) -> Dictionary:
	return {
		"key": key,
		"job": WorkSettings.JOB_PRODUCTION,
		"work_kind": "produce",
		"tile": interact,
		"building": workshop,
		"item": input_item,
		"carrier": carrier,
	}


## Named cooking may only reveal supply from a visible pantry and entrance.
## Existing automatic production keeps its own source policy.
func _named_ingredient_storage_visible(storage: String) -> bool:
	return colony != null and fog != null and _building_visible(colony.call("get_building", storage)) \
		and tile_state(colony.call("building_interact_tile", storage)) == ExplorationScript.VISIBLE


## All finished storage buildings that really hold `item_type_id`, in stable id
## order. This is a description of stock, not a routing decision: distance and
## reachability belong to the existing navigation measurement in
## `_measure_candidates()`, so a blocked nearer crate can no longer suppress a
## farther crate the worker can actually reach.
func _storages_holding(item_type_id: String, visible_sources_only := false) -> Array:
	var out: Array = []
	if colony == null or item_type_id == "" or not colony.has_method("storage_ids"):
		return out
	for storage_v in (colony.call("storage_ids") as Array):
		var storage: String = str(storage_v)
		if not bool(colony.call("is_storage_building", storage)) \
				or not bool(colony.call("is_complete", storage)):
			continue
		if visible_sources_only and not _named_ingredient_storage_visible(storage):
			continue
		if int(colony.call("storage_total", storage, item_type_id)) < 1:
			continue
		out.append(storage)
	out.sort()
	return out


## Which bench owns which loaded crate, for one recipe input, computed once per
## dispatch pass and shared by every bench.
##
## `owner` maps each crate id to exactly one workshop id; when the input can only
## be served by a single bench the map stays empty and every crate goes to that
## bench. The map is built for a single crate as well: skipping the split when
## there is only one loaded crate let two benches offer the same box under two
## different `produce:<workshop>` claims, so two workers walked to the same crate
## and one of the two orders failed for nothing.
##
## Distance is only used to decide *which* bench a crate belongs to. Whether
## that bench's worker can actually reach the crate is still measured by the
## existing path search; a crate is never dropped for being far from this bench,
## and a workshop whose order is off does not claim any crate.
func _crate_ownership(item_type_id: String, include_dormant: String = "", visible_sources_only := false) -> Dictionary:
	var crates: Array = _storages_holding(item_type_id, visible_sources_only)
	var owner: Dictionary = {}
	var free: Dictionary = {}
	var physical: Dictionary = {}
	for storage: String in crates:
		free[storage] = _free_stock(storage, item_type_id)
	if colony == null or crates.is_empty():
		return {"free": free, "owner": owner, "physical": physical}
	var benches: Array = []
	for workshop_v in (colony.call("production_ids") as Array):
		var other: String = str(workshop_v)
		if not bool(colony.call("is_production_building", other)) \
				or not bool(colony.call("is_complete", other)):
			continue
		if other != include_dormant and not bool(colony.call("production_enabled", other)):
			continue
		var other_item: String = RecipeTypesScript.input_item(
			str(colony.call("production_recipe_of", other)))
		if other_item != item_type_id:
			continue
		# A reserve stove that cannot currently cook cannot own a crate. This
		# matches production candidate eligibility without changing recipe rules.
		if other != include_dormant and _shared_production_reserve_block(other) != "":
			continue
		var required: int = RecipeTypesScript.input_count(str(colony.call("production_recipe_of", other)))
		benches.append([other, colony.call("building_interact_tile", other), required])
	if benches.size() <= 1:
		return {"free": free, "owner": owner, "physical": physical}
	for storage_v in crates:
		var storage: String = str(storage_v)
		var tile: Vector2i = colony.call("building_interact_tile", storage)
		var stock := int(colony.call("storage_total", storage, item_type_id))
		physical[storage] = stock
		var best_owner: String = ""
		var best: int = -1
		for pair_v in benches:
			var pair: Array = pair_v
			if stock < int(pair[2]):
				continue
			var bench: Vector2i = pair[1]
			var distance: int = absi(bench.x - tile.x) + absi(bench.y - tile.y)
			# Ties go to the lower stable id, so the split never depends on the
			# order production_ids() happens to return.
			if best < 0 or distance < best \
					or (distance == best and str(pair[0]) < best_owner):
				best = distance
				best_owner = str(pair[0])
		owner[storage] = best_owner
	return {"free": free, "owner": owner, "physical": physical}


## The runnable benches this pass should offer, at most `width` of them, turning
## by one bench per dispatch pass.
##
## _production_candidates carries this order through the scheduler in probe_key,
## so every bench eventually goes first even if two-leg probes exhaust the
## budget inside the offered window. This also rotates a full four-bench list.
func _workshops_in_pass_order(workshops: Array, width: int) -> Array:
	if workshops.is_empty():
		return []
	var start: int = _dispatch_passes % workshops.size()
	var out: Array = []
	for index in mini(width, workshops.size()):
		out.append(workshops[(start + index) % workshops.size()])
	return out


## Do not schedule a duplicate storage trip while an enabled hauler has the item.
func _hauling_carrier_exists_for(ids: Array, item_type_id: String, minimum: int = 1) -> bool:
	if colony == null:
		return false
	for id_v in ids:
		var id := str(id_v)
		if not work_settings.is_enabled(id, WorkSettings.JOB_HAULING):
			continue
		var cargo: Dictionary = colony.call("cargo_of", id)
		if not cargo.is_empty() and str(cargo.get("item_type_id", "")) == item_type_id \
				and int(cargo.get("count", 0)) >= minimum:
			return true
	return false


## Trees are discovered from resident chunks, then gated by fog: an area the
## colony has never seen cannot become a work target. The key is the absolute
## tile, so a tree's reservation is stable across chunk unload/reload.
func _tree_candidates() -> Array:
	var out: Array = []
	if _streamer == null or fog == null or not _streamer.has_method("active_tree_tiles"):
		return out
	# The streamer emits in sorted chunk-key order, which would starve positive
	# coordinates once the cap is reached. Keep every discovered tree, then pick
	# the nearest ones to a colonist before applying the dispatch cap.
	var tiles: Array = _streamer.call("active_tree_tiles", 4096)
	var near: Array = []
	var marks: Dictionary = work_settings.timber_marks if work_settings != null else {}
	var marked := not marks.is_empty()
	for tile_v in tiles:
		var tile: Vector2i = tile_v as Vector2i
		# Only a tree the colony can actually see may be ordered: the work
		# cycle itself enforces the same rule when it commits.
		if int(fog.state.call("get_state", tile)) != ExplorationScript.VISIBLE:
			continue
		var key: String = "chop:%d,%d" % [tile.x, tile.y]
		if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES:
			continue
		if str(scheduler.call("owner_of", key)) != "":
			continue
		var entry := {"tile": tile, "key": key, "distance": _nearest_colonist_distance(tile)}
		if marked and marks.has(tile):
			entry["timber_priority"] = true
		near.append(entry)
	near.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if marked and a.has("timber_priority") != b.has("timber_priority"):
			return a.has("timber_priority")
		if int(a["distance"]) != int(b["distance"]):
			return int(a["distance"]) < int(b["distance"])
		return str(a["key"]) < str(b["key"]))
	for i in mini(near.size(), MAX_ORE_CANDIDATES):
		var entry: Dictionary = near[i]
		var candidate := {
			"key": str(entry["key"]),
			"job": WorkSettings.JOB_CHOPPING,
			"tile": entry["tile"],
		}
		if marked and entry.has("timber_priority"):
			candidate["timber_priority"] = true
		out.append(candidate)
	return out


func _nearest_colonist_distance(tile: Vector2i) -> int:
	var best: int = 1 << 30
	for colonist in _colonists:
		var here: Vector2i = (colonist as Object).call("world_tile")
		var d: int = maxi(absi(tile.x - here.x), absi(tile.y - here.y))
		best = mini(best, d)
	return best


func _mining_candidates() -> Array:
	var out: Array = []
	if fog == null:
		return out
	var tiles: Array = fog.state.call("remembered_ore_tiles")
	var scanned: int = 0
	for tile_v in tiles:
		if scanned >= MAX_ORE_CANDIDATES:
			break
		var tile: Vector2i = tile_v as Vector2i
		var memory: Dictionary = fog.state.call("get_remembered_ore", tile)
		if int(memory.get("ore_id", 0)) <= 0:
			continue
		if int(memory.get("ore_remaining", 0)) <= 0:
			continue
		scanned += 1
		var key: String = "mine:%d,%d" % [tile.x, tile.y]
		if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES:
			continue
		if str(scheduler.call("owner_of", key)) != "":
			continue
		out.append({
			"key": key,
			"job": WorkSettings.JOB_MINING,
			"tile": tile,
			"remembered_remaining": int(memory.get("ore_remaining", 0)),
		})
	return out


func _research_candidates() -> Array:
	var out: Array = []
	if colony == null:
		return out
	var available: Array = colony.call("available_research")
	var focus := _active_automatic_research_focus()
	if not focus.is_empty() and str(scheduler.call("owner_of", "research:" + focus)).is_empty():
		available = [focus]
	if available.is_empty():
		return out
	var benches: Array = colony.call("buildings_of_type", BuildingTypesScript.TYPE_RESEARCH_BENCH)
	# Only a FINISHED bench offers research work. A blueprint keeps the same id the
	# finished bench will have, so filtering on state (not id) is what stops the
	# dispatcher from sending a colonist to a foundation that can never complete.
	var usable: Array = []
	for bench_v in benches:
		var candidate_id: String = str(bench_v)
		if bool(colony.call("is_complete", candidate_id)):
			usable.append(candidate_id)
	if usable.is_empty():
		return out
	# Prefer the primary when it is reachable. Probe one rotating fallback
	# without claiming the same technology twice.
	var bench_id: String = str(usable[0])
	var interact: Vector2i = colony.call("building_interact_tile", bench_id)
	var alternate_research: Dictionary = {}
	if usable.size() > 1:
		var alternate_id: String = str(usable[1 + (_dispatch_passes % (usable.size() - 1))])
		alternate_research = {"building": alternate_id,
			"tile": colony.call("building_interact_tile", alternate_id)}
	var count: int = 0
	for tech_v in available:
		if count >= MAX_RESEARCH_CANDIDATES:
			break
		var tech: String = str(tech_v)
		var key: String = "research:%s" % tech
		if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES:
			continue
		if str(scheduler.call("owner_of", key)) != "":
			continue
		out.append({
			"key": key,
			"job": WorkSettings.JOB_RESEARCH,
			"tile": interact,
			"tech": tech,
			"building": bench_id,
			"alternate_research": alternate_research,
		})
		count += 1
	return out


## Reserve and command one already-measured candidate. The sample carries the
## plan that produced its cost, so the search is never repeated here; the claim
## is still re-checked because another colonist may have taken the key in the
## meantime. Returns false so the caller can fall through to the next-cheapest
## sample.
func _assign_work(colonist: Object, colonist_id: String, sample: Dictionary) -> bool:
	var target_tile: Vector2i = sample.get("tile", Vector2i.ZERO)
	if sample.get("work_kind") == "pickup" and sample.get("item") in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK]:
		var pickup_item := str(sample.item)
		var holder := _named_reserved_ground_log_owner(target_tile, pickup_item)
		if (not holder.is_empty() and holder != colonist_id) \
				or (pickup_item == ItemTypesScript.ID_WOOD_LOG and _wood_batch_enabled \
					and _wood_batch_taken_by_other(target_tile, colonist_id)):
			return false
	var ground_pickup := str(sample.get("ground_pickup", ""))
	var started := WorkExecution.start(scheduler, colonist_id, sample, ground_pickup,
		Callable(colonist, "command_work_path"), WORK_PATH_BUDGET)
	if started != WorkExecution.Start.ACCEPTED:
		if started == WorkExecution.Start.REJECTED:
			_note(colonist_id, "command rejected: %s" % str(colonist.get("path_failure")))
		return false
	_auto_assignments[colonist_id] = WorkExecution.assignment(sample, ground_pickup)
	if colony != null and sample.get("job") == WorkSettings.JOB_PRODUCTION:
		_auto_assignments[colonist_id]["work_recipe"] = colony.production_recipe_of(str(sample.building))
	_work_notes.erase(colonist_id)
	colonist.set("auto_note", "")
	return true


## Path to a cell adjacent to `target` (mining: never stand on the ore tile).
## The eight neighbours are ordered by the navigation service's octile estimate,
## then by (y, x); only the first `probes` are actually path-searched, which is
## the bounded part of "use real path cost, not straight-line distance".
##
## `ctx` is the dispatch cost budget ({"pass": {calls, limit}, "left", "calls"}).
## It is empty for player commands, where one explicit order may probe freely;
## for automatic dispatch every probe is charged, so a mining candidate that
## needs four interaction cells costs four calls, not one.
##
## Issue #18: a successful probe no longer ends the search. Every reachable
## interaction cell in the window is compared by the cost A* actually returned,
## and the cheapest one wins — the octile order only decides which cells are
## probed first, never which one is chosen. The loop stops early only when it can
## be *proved* that nothing left can win: the remaining cells are sorted by an
## admissible octile estimate, so once that estimate is >= the best cost found,
## no unprobed cell can be cheaper.
##
## `exhausted` means the budget ran out before the comparison finished. The user
## of this plan must not present the returned cell as the cheapest one: it is
## only the cheapest of the cells that could still be measured.
##
## `blocked` names cells that may not be stood in at all. A builder passes its
## own site's footprint: finishing the last second of a two-cell bench while
## standing on the bench's other cell would walk the colonist into a wall it just
## built.
func _plan_adjacent(from_tile: Vector2i, target: Vector2i, probes: int, budget: int,
		ctx: Dictionary = {}, blocked: Dictionary = {}, confirm_all_refusals := false) -> Dictionary:
	var ordered: Array = []
	for offset in APPROACH_ORDER:
		var tile: Vector2i = target + offset
		if blocked.has(tile):
			continue
		var estimate: Dictionary = navigation.call("estimate_cost", from_tile, tile)
		ordered.append({"tile": tile, "estimate": float(estimate.get("cost", 0.0))})
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca: float = float(a["estimate"])
		var cb: float = float(b["estimate"])
		if absf(ca - cb) > 0.0001:
			return ca < cb
		var ta: Vector2i = a["tile"]
		var tb: Vector2i = b["tile"]
		if ta.y != tb.y:
			return ta.y < tb.y
		return ta.x < tb.x)
	var limit: int = clampi(probes, 1, ordered.size())
	var best: Dictionary = {}
	var last_reason: String = "no candidate approach cell"
	var probed: int = 0
	var exhausted: bool = false
	var exact_refusals := true
	for i in limit:
		# Nothing unprobed can be cheaper than its own lower bound.
		if not best.is_empty() \
				and float(ordered[i]["estimate"]) >= float(best["cost"]) - 0.0001:
			break
		var candidate: Dictionary = ordered[i]
		var result: Dictionary = _budgeted_find_path(from_tile, candidate["tile"] as Vector2i, budget, ctx)
		if result.is_empty():
			exhausted = true
			last_reason = BUDGET_EXHAUSTED_REASON
			break
		probed += 1
		if bool(result.get("ok", false)):
			var cost: float = float(result.get("cost", 0.0))
			if best.is_empty() or cost < float(best["cost"]):
				best = {"tile": candidate["tile"], "path": result.get("path", []), "cost": cost}
			continue
		var status := str(result.get("status", "no_path"))
		if confirm_all_refusals and status not in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]:
			exact_refusals = false
		last_reason = status + ": " + str(result.get("reason", ""))
	if best.is_empty():
		var refusal := {"ok": false, "reason": last_reason, "exhausted": exhausted, "probed": probed}
		if confirm_all_refusals:
			refusal["confirmed_refused"] = not exhausted and exact_refusals and probed == ordered.size()
		return refusal
	return {
		"ok": true,
		"path": best["path"],
		"goal": best["tile"],
		"cost": best["cost"],
		"exhausted": exhausted,
		"probed": probed,
		"reason": BUDGET_EXHAUSTED_REASON if exhausted else "",
	}


## Path straight to a walkable interaction cell (research: the bench's interact
## tile is a normal floor cell the colonist stands on). Costs exactly one call
## when a dispatch budget is passed, which is why research and mining are
## comparable in the same ranking.
func _plan_direct(from_tile: Vector2i, target: Vector2i, budget: int,
		ctx: Dictionary = {}) -> Dictionary:
	var result: Dictionary = _budgeted_find_path(from_tile, target, budget, ctx)
	if result.is_empty():
		return {"ok": false, "reason": BUDGET_EXHAUSTED_REASON}
	if bool(result.get("ok", false)):
		return {"ok": true, "path": result.get("path", []), "goal": target, "cost": float(result.get("cost", 0.0))}
	return {"ok": false, "reason": str(result.get("status", "no_path")) + ": " + str(result.get("reason", ""))}


## Single place where a dispatch-time search is charged. An empty `ctx` means the
## caller is a player command (not budgeted); otherwise the call is refused once
## the colonist's remaining calls or the pass-wide budget is used up, and the
## caller must treat the empty result as "stop measuring".
func _budgeted_find_path(from_tile: Vector2i, goal_tile: Vector2i, budget: int,
		ctx: Dictionary) -> Dictionary:
	if ctx.is_empty():
		return find_path(from_tile, goal_tile, budget)
	var pass_budget: Dictionary = ctx.get("pass", {}) as Dictionary
	if int(ctx.get("left", 0)) <= 0 or int(pass_budget.get("calls", 0)) >= int(pass_budget.get("limit", 0)):
		return {}
	ctx["left"] = int(ctx["left"]) - 1
	ctx["calls"] = int(ctx["calls"]) + 1
	pass_budget["calls"] = int(pass_budget["calls"]) + 1
	_last_pass_path_calls += 1
	if ctx.has("nav"):
		return ctx.nav.find_path(from_tile, goal_tile, budget)
	return find_path(from_tile, goal_tile, budget)


## A living colonist must stand on resident terrain even after work ends and
## the camera has moved away. Pin their standing chunk and any active targets;
## finishing work immediately releases target-only pins.
func _sync_simulation_pins() -> void:
	if _streamer == null or not _streamer.has_method("set_simulation_chunks"):
		return
	var pins: Array = []
	for colonist in _colonists:
		if not is_instance_valid(colonist):
			continue
		var c: Object = colonist as Object
		if colony == null or not bool(colony.call("is_alive", str(c.get("stable_id")))):
			continue
		var here_tile: Vector2i = c.call("world_tile")
		pins.append(ChunkCoordsScript.world_to_chunk(here_tile))
		if bool(c.get("has_work_target")):
			pins.append(ChunkCoordsScript.world_to_chunk(c.get("work_tile") as Vector2i))
		if bool(c.get("has_move_target")):
			var goal: Vector2i = Vector2i.ZERO
			if bool(c.get("path_active")):
				goal = c.get("path_goal_tile") as Vector2i
			else:
				goal = ExplorationScript.world_pos_to_tile(c.get("move_target") as Vector2)
			pins.append(ChunkCoordsScript.world_to_chunk(goal))
	_streamer.call("set_simulation_chunks", pins)


## --- SDD-01: work policy API (HUD / tests / hotkeys) -----------------------

func set_work_priority(colonist_id: String, job: String, value: int) -> bool:
	if work_settings == null:
		return false
	if not bool(work_settings.call("set_priority", colonist_id, job, value)):
		return false
	# The edit went into a shared identity, so it did not only change this
	# colonist: every member that was working a now-disabled job has to stop and
	# release its claim, otherwise the other members keep mining a job the
	# player just switched off. Members whose job is still enabled are left
	# alone by the guard inside _enforce_policy_of.
	_enforce_profile_policy(work_profile_of(colonist_id))
	return true


## Identity-first variant, used by the roster's identity editor.
func set_work_profile_priority(profile_id: String, job: String, value: int) -> bool:
	if work_settings == null:
		return false
	if not bool(work_settings.call("set_profile_priority", profile_id, job, value)):
		return false
	_enforce_profile_policy(profile_id)
	return true


## A mouse edit in the priority lesson counts only if it changed the policy
## of an identity containing a currently selected live resident. The ordinary
## setter stays silent so loading, automation and other editors do not teach.
func set_mouse_guide_work_priority(profile_id: String, job: String, value: int) -> bool:
	if work_settings == null:
		return false
	var previous := int(work_settings.call("profile_priority", profile_id, job))
	if not set_work_profile_priority(profile_id, job, value):
		return false
	if previous != value and colony != null:
		for id in selected_colonist_ids():
			if work_profile_of(id) == profile_id:
				_record_player_action("priority")
				break
	return true

## Issue #52: after a policy edit or a reassignment, every member whose CURRENT
## automatic job is now switched off must let go of it and release its claim.
## Members whose job is still enabled are deliberately left alone: a priority
## change alone must never make an in-progress job thrash (SDD-01 §4), the new
## level only matters at the next selection.
func _enforce_profile_policy(profile_id: String) -> void:
	for id_v in (work_settings.call("member_ids", profile_id) as Array):
		_enforce_policy_of(str(id_v))


func _enforce_policy_of(colonist_id: String) -> void:
	if work_settings == null:
		return
	var assignment: Variant = _auto_assignments.get(colonist_id, null)
	if assignment == null:
		return
	var job: String = str((assignment as Dictionary).get("job", ""))
	if job in ["", "eat", "emergency_forage"]:
		return
	if int(work_settings.call("job_priority", colonist_id, job)) > 0:
		return
	_stop_job_for(colonist_id, job)


## Turning a job off must not leave a colonist silently working it. Only the
## matching job is stopped; raising or lowering a priority never interrupts a
## running cycle (the next selection uses the new value).
func _stop_job_for(colonist_id: String, job: String) -> void:
	var assignment: Variant = _auto_assignments.get(colonist_id, null)
	if assignment == null:
		return
	if str((assignment as Dictionary).get("job", "")) != job:
		return
	var colonist: Object = _colonist_by_id(colonist_id)
	if colonist != null:
		colonist.call("stop")
	_release_auto_by_id(colonist_id, str((assignment as Dictionary).get("key", "")))
	_note(colonist_id, "%s disabled" % job)


func set_selected_work_priority(job: String, value: int) -> bool:
	if _selected == null:
		return false
	var id: String = str((_selected as Object).get("stable_id"))
	if not set_work_priority(id, job, value):
		return false
	# SDD-01 §3.2 / acceptance #21: the existing hotkeys now edit a shared
	# identity, so the feedback has to say which identity changed and how many
	# colonists it affects. Without that a player reasonably assumes they only
	# changed the one colonist they had selected.
	show_toast(PlayerTextScript.priority_feedback(
		work_profile_name(id), PlayerTextScript.job_name(job), value,
		int(work_settings.call("member_count", work_profile_of(id)))))
	_record_player_action("priority")
	return true


# ------------------------------------------------- shared work identities (#52)

## One row per identity, for the roster panel and the tests. Sorted by the
## settings object (profile id), which is stable across renames.
func work_profile_report() -> Array:
	var rows: Array = []
	if work_settings == null:
		return rows
	for id_v in (work_settings.call("profile_ids") as Array):
		var profile_id: String = str(id_v)
		rows.append({
			"id": profile_id,
			"name": str(work_settings.call("profile_name", profile_id)),
			"members": int(work_settings.call("member_count", profile_id)),
			"member_ids": work_settings.call("member_ids", profile_id),
			"policy": work_settings.call("profile_policy", profile_id),
		})
	return rows


func work_profile_of(colonist_id: String) -> String:
	if work_settings == null:
		return ""
	return str(work_settings.call("profile_of", colonist_id))


func work_profile_name(colonist_id: String) -> String:
	if work_settings == null:
		return ""
	return str(work_settings.call("profile_name", work_profile_of(colonist_id)))


## Feedback shape for every identity operation: {ok, error, ...}. The UI never
## has to guess why something was refused, and a refused operation changes
## nothing.
func create_work_profile(display_name: String) -> Dictionary:
	if work_settings == null:
		return {"ok": false, "error": "no work settings"}
	var profile_id: String = str(work_settings.call("create_profile", display_name))
	if profile_id == "":
		return {"ok": false, "error": str(work_settings.get("last_error"))}
	return {"ok": true, "id": profile_id,
		"name": str(work_settings.call("profile_name", profile_id))}


func rename_work_profile(profile_id: String, display_name: String) -> Dictionary:
	if work_settings == null:
		return {"ok": false, "error": "no work settings"}
	var previous: String = str(work_settings.call("profile_name", profile_id))
	if not bool(work_settings.call("rename_profile", profile_id, display_name)):
		return {"ok": false, "error": str(work_settings.get("last_error"))}
	return {"ok": true, "id": profile_id, "name": display_name,
		"previous": previous,
		"members": int(work_settings.call("member_count", profile_id))}


func duplicate_work_profile(profile_id: String, display_name: String = "") -> Dictionary:
	if work_settings == null:
		return {"ok": false, "error": "no work settings"}
	var copy_id: String = str(work_settings.call("duplicate_profile", profile_id, display_name))
	if copy_id == "":
		return {"ok": false, "error": str(work_settings.get("last_error"))}
	return {"ok": true, "id": copy_id,
		"name": str(work_settings.call("profile_name", copy_id))}


func delete_work_profile(profile_id: String) -> Dictionary:
	if work_settings == null:
		return {"ok": false, "error": "no work settings"}
	var name: String = str(work_settings.call("profile_name", profile_id))
	var members: int = int(work_settings.call("member_count", profile_id))
	if not bool(work_settings.call("delete_profile", profile_id)):
		return {"ok": false, "error": str(work_settings.get("last_error")),
			"name": name, "members": members}
	return {"ok": true, "name": name}


## Bulk assignment from the roster. Reassigning is immediate (SDD-01 §3.1): the
## new policy is in force on the same frame, and any member whose current
## automatic job the new identity does not allow stops and releases its claim.
func assign_work_profile(ids: Array, profile_id: String) -> Dictionary:
	if work_settings == null:
		return {"ok": false, "error": "no work settings", "moved": 0}
	# A bulk assignment is all-or-nothing, and only this scene knows who its
	# colonists are: an id that is not one of them would otherwise get an
	# assignment nobody can ever satisfy.
	var known: Array = colonist_ids()
	for id_v in ids:
		if not known.has(str(id_v)):
			return {"ok": false, "error": "unknown colonist '%s'" % str(id_v), "moved": 0}
	var moved: int = int(work_settings.call("assign_many", ids, profile_id))
	if moved < 0:
		return {"ok": false, "error": str(work_settings.get("last_error")), "moved": 0}
	for id_v in ids:
		_enforce_policy_of(str(id_v))
	return {"ok": true, "moved": moved, "id": profile_id,
		"name": str(work_settings.call("profile_name", profile_id)),
		"members": int(work_settings.call("member_count", profile_id))}


## Test/setup hook: give every colonist a private copy of its current identity.
## A new world deliberately starts with one shared identity, so a scene that
## needs per-colonist policies (the older work suites) has to say so explicitly
## instead of relying on a hidden private copy.
func debug_split_profiles() -> int:
	if work_settings == null:
		return 0
	var created: int = 0
	for id_v in colonist_ids():
		var id: String = str(id_v)
		var current: String = work_profile_of(id)
		if current == "":
			continue
		if int(work_settings.call("member_count", current)) <= 1:
			continue
		var copy_id: String = str(work_settings.call(
			"duplicate_profile", current, str(work_settings.call("profile_name", current))))
		if copy_id == "":
			continue
		if not bool(work_settings.call("assign", id, copy_id)):
			continue
		created += 1
	return created


func cycle_work_priority(colonist_id: String, job: String) -> int:
	if work_settings == null:
		return 0
	var current: int = int(work_settings.call("job_priority", colonist_id, job))
	var next: int = current + 1
	if next > WorkSettings.MAX_PRIORITY:
		next = 0
	set_work_priority(colonist_id, job, next)
	return next


func get_work_priority(colonist_id: String, job: String) -> int:
	if work_settings == null:
		return 0
	return int(work_settings.call("job_priority", colonist_id, job))


## Read-only view used by the HUD and the driver. One row per colonist in scene
## order, with the stable id first so no assertion depends on array position.
func work_report() -> Array:
	var rows: Array = []
	var bed_sleepers: Array = _bed_resting_ids() if colony != null else []
	for i in _colonists.size():
		var c: Object = _colonists[i] as Object
		var id: String = str(c.get("stable_id"))
		var has_work: bool = bool(c.get("has_work_target"))
		var has_move: bool = bool(c.get("has_move_target"))
		var resting: bool = bool(c.get("is_resting"))
		var dead: bool = colony != null and colony.has_method("is_alive") \
			and not bool(colony.call("is_alive", id))
		var state: String = "dead" if dead else "idle"
		# MVP-04B: resting is its own activity. It must never fall through to
		# "idle", which would read as "nothing to do" while the colonist is
		# deliberately recovering.
		if dead:
			state = "dead"
		elif bool(c.get("downed")):
			state = "incapacitated"
		elif resting:
			state = "resting"
		elif has_work and has_move:
			state = "moving to work"
		elif has_work:
			state = "working"
		elif has_move:
			state = "moving"
		var source: String = str(c.get("work_source"))
		if source == "manual" and (has_work or has_move):
			state = "manual " + state
		var assignment: Dictionary = _auto_assignments.get(id, {})
		var harvest_name := ""
		if has_work and c.get("work_kind") == "forage":
			var crop := _forage_info(c.get("work_tile"), true)
			if crop.get("species", 0) > PlantTypesScript.MAX_SPECIES:
				harvest_name = crop.name
		rows.append({
			"index": i,
			"id": id,
			"display_name": _resident_display_name(id),
			# Issue #52: the card and the roster both name the shared identity this
			# colonist belongs to, so "why is it not mining" has a visible answer.
			"profile_id": work_profile_of(id),
			"profile_name": work_profile_name(id),
			"state": state,
			"combat": str((_combat_orders.get(id, {}) as Dictionary).get("mode", "")),
			"job": str(c.get("work_kind")) if has_work else str(assignment.get("job", "")),
			"harvest_name": harvest_name,
			"target": c.get("work_tile") if has_work else assignment.get("tile", Vector2i.ZERO),
			"tech": str(c.get("work_tech")),
			"building": str(c.get("work_building_id")),
			"auto": assignment.size() > 0,
			"manual": _manual_claims.has(id),
			"claimed_key": str(assignment.get("key", "")),
			"cost": float(assignment.get("cost", -1.0)),
			"progress": float(c.call("work_progress_fraction")),
			"mining": int(work_settings.call("job_priority", id, WorkSettings.JOB_MINING)) if work_settings != null else 0,
			"research": int(work_settings.call("job_priority", id, WorkSettings.JOB_RESEARCH)) if work_settings != null else 0,
			"foraging": work_settings.job_priority(id, WorkSettings.JOB_FORAGING) if work_settings != null else 0,
			"chopping": int(work_settings.call("job_priority", id, WorkSettings.JOB_CHOPPING)) if work_settings != null else 0,
			"hauling": int(work_settings.call("job_priority", id, WorkSettings.JOB_HAULING)) if work_settings != null else 0,
			"construction": int(work_settings.call("job_priority", id, WorkSettings.JOB_CONSTRUCTION)) if work_settings != null else 0,
			"production": int(work_settings.call("job_priority", id, WorkSettings.JOB_PRODUCTION)) if work_settings != null else 0,
			"reason": str(_work_notes.get(id, "")),
			"ranking": str(_ranking_incomplete.get(id, "")),
			"food": float(colony.call("food_value", id)) if colony != null \
				and colony.has_method("food_value") else FoodConfigScript.INITIAL_FOOD,
			"seeking_food": bool(colony.call("should_seek_food", id)) if colony != null \
				and colony.has_method("should_seek_food") else false,
			"food_reason": str(_work_notes.get(id, "")),
			"food_item": str((_food_targets.get(id, {}) as Dictionary).get("food_item", "")),
			"dining": bool((_food_targets.get(id, {}) as Dictionary).get("dining", false)),
			"resting": resting,
			"in_bed": bed_sleepers.has(id),
			"going_to_bed": source in ["rest_travel", CHOSEN_BED_TRAVEL, RECOVERY_BED_TRAVEL] and has_move,
			"energy": float(colony.call("energy_value", id)) if colony != null \
				and colony.has_method("energy_value") else RestConfigScript.INITIAL_ENERGY,
			"health": float(colony.call("health_value", id)) if colony != null \
				and colony.has_method("health_value") else 100.0,
			"needs_rest": bool(colony.call("should_rest", id)) if colony != null \
				and colony.has_method("should_rest") else false,
		})
	return rows


func work_claims() -> Dictionary:
	return scheduler.call("claims_snapshot") if scheduler != null else {}


func work_dispatch_stats() -> Dictionary:
	return {
		"passes": _dispatch_passes,
		"claims": int(scheduler.call("claim_count")) if scheduler != null else 0,
		"assignments": _auto_assignments.size(),
		"manual_claims": _manual_claims.size(),
		"interval": WORK_DISPATCH_INTERVAL,
		"max_path_attempts": WORK_MAX_PATH_ATTEMPTS,
		"path_budget": WORK_DISPATCH_PATH_BUDGET,
		"production_candidate_cap": MAX_PRODUCTION_CANDIDATES,
		"path_calls": _last_pass_path_calls,
		"cost_samples": _last_pass_cost_samples,
		"unmeasured": _last_pass_unmeasured,
		"ranking_incomplete": _ranking_incomplete.size(),
		"ranking_reason": RANKING_INCOMPLETE_TEXT if not _ranking_incomplete.is_empty() else "",
		"duplicates": duplicate_stable_ids(),
		"failed_targets": _failed_targets.size(),
		"paused": is_simulation_paused(),
	}


func colonist_id_of(index: int) -> String:
	if index < 0 or index >= _colonists.size():
		return ""
	return str((_colonists[index] as Object).get("stable_id"))


func colonist_index_by_id(colonist_id: String) -> int:
	for i in _colonists.size():
		if str((_colonists[i] as Object).get("stable_id")) == colonist_id:
			return i
	return -1


## Test/diagnostic hook: run one dispatch pass now instead of waiting for the
## interval. A paused world refuses, exactly like the periodic path, so a test
## cannot use this to "prove" dispatch works while time is frozen.
func debug_dispatch_now() -> int:
	_dispatch_timer = 0.0
	if _load_failed or work_settings == null or scheduler == null:
		return 0
	if is_simulation_paused():
		return int(scheduler.call("claim_count"))
	_dispatch_pass()
	return int(scheduler.call("claim_count"))


## Test hook: which stable id owns a target key ("" when free).
func debug_claim_owner(key: String) -> String:
	return str(scheduler.call("owner_of", key)) if scheduler != null else ""


## Test-only: force one target ledger half of the next transfer to refuse, after
## the source half already succeeded. `kind` is "cargo_add" (pickup/retrieve),
## "cargo_remove" (drop/deposit) or "storage_add" (deposit); any other value
## leaves both transactions untouched.
func debug_inject_transfer_fault(kind: String) -> void:
	_inject_transfer_fault = kind


func debug_clear_transfer_fault() -> void:
	_inject_transfer_fault = ""


## Test-only: run one deposit commit synchronously at the colonist's current
## tile. Dispatch timing and A* are already covered by the real hauling tests;
## this hook makes the commit-time capacity/invalidation/rollback branches
## deterministic when a fault must be injected before arrival.
func debug_deposit_to_storage(building_id: String, colonist_id: String) -> void:
	if colony == null:
		return
	var node: Object = _colonist_by_id(colonist_id)
	if node == null:
		return
	var cargo: Dictionary = colony.call("cargo_of", colonist_id)
	if cargo.is_empty():
		return
	_apply_storage_deposit_cycle(node as Node, building_id,
		str(cargo.get("item_type_id", "")), int(cargo.get("count", 0)), colonist_id)


## Test-only counterpart for the storage -> cargo commit.
func debug_take_from_storage(building_id: String, colonist_id: String, item_type_id: String) -> void:
	if colony == null:
		return
	var node: Object = _colonist_by_id(colonist_id)
	if node == null:
		return
	node.set("work_kind", "retrieve")
	node.set("work_building_id", building_id)
	node.set("work_tech", item_type_id)
	_apply_retrieve_cycle(node as Node, colony.call("building_interact_tile", building_id))


## Test hook: the note text the HUD would print for one colonist.
func debug_work_note(colonist_id: String) -> String:
	return str(_work_notes.get(colonist_id, ""))


func debug_failures_for(key: String) -> int:
	return int(_failed_targets.get(key, 0))


## Test hook: park the camera somewhere and stop following, to prove work keeps
## running off-screen.
func debug_move_camera(world_pos: Vector2) -> void:
	_camera_follow = false
	if _camera != null:
		_set_camera_center(world_pos)


## Test hook: zoom the playback camera so a single tile is legible in an
## evidence screenshot. Rendering only; vision radius and simulation are
## untouched.
func debug_set_camera_zoom(zoom_level: float) -> void:
	if _camera == null:
		return
	var z: float = clampf(zoom_level, 0.25, 8.0)
	_camera.zoom = Vector2(z, z)


## Test hook: drop every command and reservation so the next dispatch starts
## from a known state. Gameplay never needs this; a load does the same thing.
func debug_reset_work_state() -> void:
	for colonist in _colonists:
		(colonist as Object).call("stop")
		(colonist as Object).set("auto_note", "")
	_reset_runtime_work_state()


## Test hook: block/unblock one tile through the shared Walkability service, so
## "the world changed under the path" is reproducible without a second code path.
func debug_block_tile(tile: Vector2i) -> bool:
	if walkability == null:
		return false
	walkability.call("set_dynamic_blocked", tile, true)
	return true


func debug_unblock_tile(tile: Vector2i) -> bool:
	if walkability == null:
		return false
	walkability.call("set_dynamic_blocked", tile, false)
	return true


func debug_reset_dynamic_blocks() -> void:
	if walkability != null:
		walkability.call("clear_dynamic_blocks")


## Which chunks are currently pinned for simulation (evidence + tests).
func pinned_chunk_keys() -> Array:
	if _streamer == null or not _streamer.has_method("pinned_chunk_keys"):
		return []
	return _streamer.call("pinned_chunk_keys")


## --- Simulation clock controls / read-only views -------------------------

func simulation_clock_service() -> Object:
	return simulation_clock


func simulation_time() -> float:
	return float(simulation_clock.get("world_time")) if simulation_clock != null else 0.0


func simulation_delta() -> float:
	return float(simulation_clock.get("simulation_delta")) if simulation_clock != null else 0.0


func can_toggle_simulation_pause() -> bool:
	return simulation_clock != null and not get_tree().paused and not _load_failed \
		and _actor_location_plan == null and not _actor_location_restore_failed


func set_simulation_paused(value: bool) -> void:
	if simulation_clock != null:
		simulation_clock.call("set_paused", value)


func is_simulation_paused() -> bool:
	return bool(simulation_clock.call("is_paused")) if simulation_clock != null else false


func player_simulation_speed() -> float:
	return _player_simulation_speed


func set_player_simulation_speed(value: float) -> bool:
	if not is_finite(value):
		return false
	for preset in PLAYER_SIMULATION_SPEED_PRESETS:
		if is_equal_approx(value, preset):
			_player_simulation_speed = preset
			return true
	return false


func _apply_saved_world_time(value: Variant) -> bool:
	if simulation_clock == null:
		simulation_clock = SimulationClockScript.new()
	var restored: bool = bool(simulation_clock.call("restore_time", value))
	if not restored:
		return false
	# A successful adoption starts with neutral player controls. The capture
	# multiplier is separate and intentionally survives world/slot changes.
	simulation_clock.call("set_paused", false)
	_player_simulation_speed = 1.0
	return true


## Decode a persisted world_time without touching the live clock. Returns -1
## for malformed values so a slot switch can abort before writing anything.
## Missing/null is a legal older save and means zero.
func _decode_world_time(value: Variant) -> float:
	if value == null:
		return 0.0
	var t: int = typeof(value)
	if t != TYPE_INT and t != TYPE_FLOAT:
		return -1.0
	var decoded: float = float(value)
	if not is_finite(decoded) or decoded < 0.0:
		return -1.0
	return decoded


## Resolve a number through InputMap so Architect selection and work priorities
## follow the same user-configurable digit bindings.
func _digit_action_index(event: InputEventKey) -> int:
	for digit in range(10):
		if event.is_action_pressed(StringName("digit_%d" % digit), false, false):
			return digit
	return -1


## `research` is true for Shift+digit. Off (0) is a legal level and stops a
## running automatic job of that kind; other levels only affect future picks.
## MVP-03-B: H flips hauling for the selected colonist. Hauling is a separate
## job, so it needs its own switch: a player who wants builders fetching materials
## should not have to leave mining on for everybody.
func _toggle_selected_hauling() -> void:
	if _selected == null or work_settings == null:
		return
	var id: String = str((_selected as Object).get("stable_id"))
	var current: int = int(work_settings.call("job_priority", id, WorkSettings.JOB_HAULING))
	var next: int = 0 if current > 0 else WorkSettings.ENABLED_PRIORITY
	if set_work_priority(id, WorkSettings.JOB_HAULING, next):
		_record_player_action("priority")


## MVP-03-C: C flips construction for the selected colonist. Turning it off is
## also how a player pauses a build: the progress lives in ColonyState, so the
## site keeps what it earned and resumes from there.
func _toggle_selected_construction() -> void:
	if _selected == null or work_settings == null:
		return
	var id: String = str((_selected as Object).get("stable_id"))
	var current: int = int(work_settings.call("job_priority", id, WorkSettings.JOB_CONSTRUCTION))
	var next: int = 0 if current > 0 else WorkSettings.ENABLED_PRIORITY
	if set_work_priority(id, WorkSettings.JOB_CONSTRUCTION, next):
		_record_player_action("priority")


func _apply_priority_hotkey(level: int, research: bool) -> void:
	var job: String = WorkSettings.JOB_RESEARCH if research else WorkSettings.JOB_MINING
	# The single event comes from set_selected_work_priority(), so the guide can
	# never skip two steps when a hotkey and the public API share a code path.
	set_selected_work_priority(job, level)


## Remember where the pointer was, in viewport pixels, from the events the game
## actually receives.
##
## `hover_tile()` used to ask the operating system for the mouse position, which
## is a different source than the click that follows it: the preview and the
## commit could therefore name different tiles whenever the two disagreed (a
## synthetic event in a test, a camera that moved between the two reads). One
## source of truth removes that class of disagreement, and for a player the two
## values are the same pixel anyway.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		# A release while another window owns the pointer may never arrive.
		_camera_dragging = false
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_PAUSED]:
		_world_touch.reset()


func _input(event: InputEvent) -> void:
	if _world_touch.index != -1 and event is InputEventScreenTouch:
		if event.canceled or (event.pressed and event.index != _world_touch.index):
			_world_touch.reset()
		elif not event.pressed and event.index == _world_touch.index:
			# A release over GUI may not reach the world. Let GUI run first,
			# then clean up any matching gesture still left unfinished.
			_end_world_touch.call_deferred(_world_touch.generation)
	if _camera_dragging:
		# GUI receives releases before _unhandled_input. End the old camera
		# gesture here without consuming the GUI's event or starting a drag.
		if event is InputEventMouseButton:
			var button := event as InputEventMouseButton
			if button.button_index == MOUSE_BUTTON_MIDDLE and not button.pressed:
				_camera_dragging = false
		elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE) == 0:
			_camera_dragging = false
	var blocked_after_restore_failure := _actor_location_restore_failed and not get_tree().paused \
		and not (event.is_action("load_world") or event.is_action("ui_cancel"))
	if _actor_location_plan != null or blocked_after_restore_failure:
		_cancel_world_selection_gesture()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		_pointer_screen = motion.position
		_pointer_seen = true
		_deposit_preview_origin = null
		# Remember that this was a drag even if HUD consumes the movement.
		# Only the world input path draws the box or commits the selection.
		if _world_selection_pending and not _world_selection_crossed_threshold \
				and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0 \
				and _world_selection_start.distance_squared_to(motion.position) >= WORLD_SELECTION_DRAG_PX * WORLD_SELECTION_DRAG_PX:
			_world_selection_crossed_threshold = true
	elif event is InputEventMouseButton:
		var pointer := event as InputEventMouseButton
		_pointer_screen = pointer.position
		_pointer_seen = true
		if _world_selection_pending:
			if not pointer.pressed and pointer.button_index == MOUSE_BUTTON_LEFT:
				# GUI runs before _unhandled_input. If it takes this release,
				# cancel instead of finishing against the world under a widget.
				_cancel_world_selection_release.call_deferred(_world_selection_generation)
			elif pointer.pressed and pointer.button_index != MOUSE_BUTTON_LEFT:
				var cancel_only: bool = pointer.button_index == MOUSE_BUTTON_RIGHT and _world_selection_crossed_threshold
				_cancel_world_selection_gesture()
				# Like Esc, right-click on a live selection box cancels the
				# gesture only; it must not issue an order to the old group.
				if cancel_only:
					get_viewport().set_input_as_handled()
	elif event is InputEventKey and _world_selection_pending:
		var key := event as InputEventKey
		# A world Stop shortcut must not turn an in-progress box into a
		# command to the old selection. Leave the gesture and key untouched.
		if key.is_action_pressed("stop_selected_walks", false, true):
			return
		if key.pressed and not key.echo and key.keycode not in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
			var cancel_only := key.keycode == KEY_ESCAPE and _world_selection_crossed_threshold
			_cancel_world_selection_gesture()
			if cancel_only:
				get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.keycode == KEY_ESCAPE and key.pressed and not key.echo and _waypoint_escape_allowed():
			if _cancel_selected_walk_waypoints(true):
				show_toast(tr("Movement queue cleared"))
				get_viewport().set_input_as_handled()


func _end_world_touch(generation: int) -> void:
	if _world_touch.generation == generation:
		_world_touch.reset()


func _world_touch_mode() -> String:
	if get_tree().paused or _load_failed or _actor_location_plan != null \
			or _actor_location_restore_failed or _world_map_open() or _berry_overlay.active \
			or not _ground_rest_tool_actor.is_empty() or not _combat_pending.is_empty() or _camera_dragging:
		return ""
	if architect != null and bool(architect.call("active")):
		# Keep explicit box placement and zone tools on their existing paths.
		if bool(architect.call("placing")) and not bool(architect.call("dragging")) \
				and not bool(architect.call("mouse_batch_armed")):
			return "place:" + str(architect.call("type_id"))
		return ""
	return "inspect"


func _unhandled_world_touch(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.device == InputEvent.DEVICE_ID_EMULATION \
			and event.button_index == MOUSE_BUTTON_LEFT:
		if _world_touch_mode().is_empty() and _world_touch.index == -1:
			return false
		if event.pressed:
			_world_touch.pending_mouse = event.position
			# Godot dispatches the matching screen press in the same input pass.
			_end_world_touch.call_deferred(_world_touch.generation)
		return true
	if not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return false
	var mode := _world_touch_mode()
	if event is InputEventScreenTouch and event.pressed:
		return _world_touch.begin(event, mode)
	if event.index != _world_touch.index:
		return false
	if mode != _world_touch.mode or _world_pointer_blocks_selection(event.position):
		_world_touch.reset()
		return true
	if event is InputEventScreenDrag:
		var delta := _world_touch.drag(event.position)
		if delta != Vector2.ZERO and _camera != null:
			pan_camera(-(delta / _camera.zoom))
	elif _world_touch.finish(event):
		if mode == "inspect":
			inspect_at_screen(event.position)
		else:
			_pointer_screen = event.position
			_pointer_seen = true
			_confirm_pointer_blueprint(event.position, false)
	return true


func _unhandled_input(event: InputEvent) -> void:
	if _unhandled_world_touch(event):
		get_viewport().set_input_as_handled()
		return
	if _world_map_open():
		_cancel_ground_rest_tool()
		_cancel_world_selection_gesture()
		_camera_dragging = false
		get_viewport().set_input_as_handled()
		return
	if not _ground_rest_tool_actor.is_empty() and event is InputEventMouseButton:
		var rest_click := event as InputEventMouseButton
		if rest_click.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if rest_click.pressed:
				if rest_click.button_index == MOUSE_BUTTON_LEFT:
					_choose_ground_rest_spot(rest_click.position)
				else:
					_cancel_ground_rest_tool()
			get_viewport().set_input_as_handled()
			return
	if _berry_overlay.handle_event(event):
		_cancel_world_selection_gesture()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		# Prototype build/research hotkeys (see docs): B opens the Architect menu
		# (MVP-03-A), X demolish, R research the next available node at the hovered
		# bench. F is the Issue #25 camera focus (one shot, never continuous follow).
		var kb: InputEventKey = event as InputEventKey
		if not kb.pressed or kb.echo:
			return
		if kb.is_action_pressed("stop_selected_walks", false, true):
			if _try_stop_selected_walks_shortcut():
				get_viewport().set_input_as_handled()
			return
		if _handle_session_control_group(kb):
			get_viewport().set_input_as_handled()
			return
		var tile: Vector2i = hover_tile()
		# The build session owns the keyboard while it is open, so digits mean
		# "pick a building" instead of "set a work priority". Esc is consumed by
		# consume_architect_escape() in the HUD's earlier _input pass so the
		# template pause menu never sees it.
		if _handle_architect_key(kb):
			return
		if kb.keycode == KEY_ESCAPE and _combat_pending != "":
			cancel_combat_position()
			get_viewport().set_input_as_handled()
			return
		# World actions are matched against InputMap, not raw keycodes. This makes
		# the Controls screen's remapping apply to the actual colony commands.
		if kb.is_action_pressed("open_architect"):
			toggle_architect()
		elif kb.is_action_pressed("demolish_building"):
			var hovered: Dictionary = building_at(tile)
			if colony != null:
				if kb.shift_pressed:
					hovered = colony.call("roof_at_tile", tile)
				elif hovered.is_empty():
					hovered = colony.call("floor_at_tile", tile)
					if hovered.is_empty():
						hovered = colony.call("roof_at_tile", tile)
			if hovered.is_empty():
				show_toast(PlayerTextScript.feedback("No building under the cursor"))
			else:
				var building_id: String = str(hovered.get("id", ""))
				if not demolish_building(building_id):
					show_toast(PlayerTextScript.feedback(_demolition_refusal_reason(building_id)))
		elif kb.is_action_pressed("start_research"):
			var bench: Dictionary = building_at(tile)
			if bench.is_empty():
				show_toast(PlayerTextScript.feedback("No research bench under the cursor"))
			else:
				var ordered: Dictionary = command_selected_research_next(str(bench.get("id", "")))
				if not bool(ordered.get("ok", false)):
					show_toast(PlayerTextScript.feedback(str(ordered.get("error", ""))))
		elif kb.is_action_pressed("focus_selected_colonist"):
			focus_selected()
		elif kb.is_action_pressed("select_next_visible_colonist", false, true):
			_select_next_visible_colonist()
			get_viewport().set_input_as_handled()
		elif kb.is_action_pressed("toggle_selected_hauling"):
			_toggle_selected_hauling()
		elif kb.is_action_pressed("toggle_selected_construction"):
			_toggle_selected_construction()
		# Player-facing save/load. The slot remains bound to this world.
		elif kb.is_action_pressed("save_world"):
			player_save()
		elif kb.is_action_pressed("load_world"):
			player_load()
		elif kb.is_action_pressed("drop_carried_stack"):
			command_selected_drop()
		else:
			# Plain digits set mining priority; Shift+digit sets research.
			var digit: int = _digit_action_index(kb)
			if digit >= 0 and digit <= 4:
				_apply_priority_hotkey(digit, kb.shift_pressed)
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		# Issue #25: wheel and middle-drag are camera-only. They return before the
		# selection/command branch below, so zooming or dragging can never select a
		# colonist or issue an order.
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				# High-resolution Windows wheels can send several fractional
				# events for one notch. Keep the normal 1-notch factor intact.
				var notches: float = mb.factor if is_finite(mb.factor) and mb.factor > 0.0 else 1.0
				var ratio: float = pow(CAMERA_ZOOM_STEP, notches)
				zoom_camera(ratio if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / ratio, mb.position)
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			_camera_dragging = mb.pressed
			if mb.pressed:
				_camera_drag_origin = mb.position
				_camera_drag_crossed_threshold = false
				disable_camera_follow()
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed \
				and _camera_dragging and _camera_drag_crossed_threshold:
			# A map press while the middle-button camera gesture is active is
			# not a new command to the old selection. HUD receives input first.
			get_viewport().set_input_as_handled()
			return
		if architect != null and bool(architect.call("dragging")):
			if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				architect.call("cancel_drag")
				return
			if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
				var end_tile: Vector2i = ExplorationScript.world_pos_to_tile(screen_to_world(mb.position))
				var batch: Dictionary = architect.call("finish_drag", end_tile)
				show_toast(tr("Blueprints placed: %d; skipped: %d") % [int(batch.get("placed", 0)), int(batch.get("skipped", 0))])
				return
		if not mb.pressed:
			if mb.button_index == MOUSE_BUTTON_LEFT and _world_selection_pending:
				if (architect != null and bool(architect.call("active"))) or _world_pointer_blocks_selection(mb.position):
					_cancel_world_selection_gesture()
				else:
					_finish_world_selection_gesture(mb.position)
				get_viewport().set_input_as_handled()
			return
		# Placing owns both buttons: left places the blueprint the preview shows,
		# right backs out to the menu. Neither may fall through to colonist
		# selection or a move order.
		if architect != null and bool(architect.call("placing")):
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_confirm_pointer_blueprint(mb.position, mb.shift_pressed or bool(architect.call("mouse_batch_armed")))
				return
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				architect.call("back_to_menu")
				return
		# Use the event's own position, not the OS cursor: a click must resolve at
		# the pixel it was delivered at, which also keeps synthetic events in tests
		# equivalent to real ones.
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if not _camera_dragging and (architect == null or not bool(architect.call("active"))):
				_begin_world_selection_gesture(mb.position, mb.shift_pressed,
					mb.double_click and not (mb.ctrl_pressed or mb.alt_pressed or mb.meta_pressed))
			else:
				inspect_at_screen(mb.position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_right_click_at_screen(mb.position, mb.shift_pressed)
		return
	if event is InputEventMouseMotion and _world_selection_pending:
		var drag := event as InputEventMouseMotion
		if (drag.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_cancel_world_selection_gesture()
		else:
			_draw_world_selection_gesture(drag.position)
		return
	if event is InputEventMouseMotion and _camera_dragging and _camera != null:
		# `relative` is in screen pixels; divide by the zoom scale to get world
		# units. Dragging right moves the world right, so the camera goes left.
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if not _camera_drag_crossed_threshold and _camera_drag_origin.distance_squared_to(mm.position) >= CAMERA_DRAG_CHORD_PX * CAMERA_DRAG_CHORD_PX:
			_camera_drag_crossed_threshold = true
		pan_camera(-(mm.relative / _camera.zoom))


## The existing preview/placement path is used by mouse press and touch tap.
func _confirm_pointer_blueprint(position: Vector2, batch: bool) -> void:
	if _deposit_preview_origin is Vector2i:
		var hovered := ExplorationScript.world_pos_to_tile(screen_to_world(position))
		var was_aimed_here: bool = hovered == _deposit_preview_origin
		_deposit_preview_origin = null
		if not was_aimed_here:
			# A camera change or an unmoved pointer cannot confirm a
			# ghost on a different tile; resume the usual cursor.
			architect.call("set_origin", hovered)
			return
	if batch and bool(architect.call("supports_drag")):
		architect.call("begin_drag", ExplorationScript.world_pos_to_tile(screen_to_world(position)))
		return
	var placement: Dictionary = place_blueprint_at_cursor()
	if bool(placement.get("ok", false)):
		architect.set("last_single_blueprint_id", str(placement.get("id", "")))
		var type_id: String = str(architect.call("type_id"))
		show_toast(tr("Placed %s") % PlayerTextScript.building_name(type_id))


## Keyboard ownership for the build session. Returns true when the key was
## consumed, so the caller stops before the work-priority digits and the
## demolish / research hotkeys ever see it. That is what keeps "1" meaning "pick
## the first building" only while the menu is open.
func _handle_architect_key(kb: InputEventKey) -> bool:
	if architect == null:
		return false
	if kb.keycode == KEY_ESCAPE:
		if bool(architect.call("placing")):
			architect.call("back_to_menu")
			return true
		if bool(architect.call("menu_open")):
			architect.call("close")
			return true
		return false
	if not bool(architect.call("active")):
		return false
	if kb.keycode == KEY_TAB:
		architect.call("cycle_category", -1 if kb.shift_pressed else 1)
		return true
	if bool(architect.call("placing")) and kb.ctrl_pressed and kb.keycode == KEY_Z \
			and not (kb.alt_pressed or kb.meta_pressed or kb.shift_pressed):
		var focus := get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit:
			return false
		var id := _architect_single_undo_id()
		if not id.is_empty():
			if demolish_building(id):
				architect.set("last_single_blueprint_id", "")
				show_toast(tr("Last blueprint canceled"))
			else:
				show_toast(PlayerTextScript.feedback(_demolition_refusal_reason(id)))
		get_viewport().set_input_as_handled()
		return true
	# Arrows and digits stay with the rest of the game while placing.
	if not bool(architect.call("menu_open")):
		return false
	if kb.keycode == KEY_UP:
		architect.call("move_selection", -1)
		return true
	if kb.keycode == KEY_DOWN:
		architect.call("move_selection", 1)
		return true
	if kb.keycode == KEY_ENTER or kb.keycode == KEY_KP_ENTER:
		architect.call("choose_selected")
		return true
	var digit: int = _architect_digit_index(kb)
	if digit < 0:
		return false
	# A digit both moves the cursor and confirms: one key press picks a building,
	# which is exactly what the menu row advertises.
	if bool(architect.call("select_index", digit)):
		architect.call("choose_selected")
	return true


func _architect_digit_index(event: InputEventKey) -> int:
	var digit: int = _digit_action_index(event)
	return digit - 1 if digit >= 1 and digit <= 9 else -1


## WASD / arrows move the camera only, on the real frame delta. This never writes
## a colonist position or a command, so camera control cannot control units.
## Diagonals are normalized: holding W+D covers the same distance as W alone.
func _handle_camera_keys(delta: float) -> void:
	if _world_map_open():
		_camera_dragging = false
		return
	if _camera == null:
		return
	var pan: Vector2 = Vector2.ZERO
	# WASD now follows the same InputMap actions exposed in Controls. Arrow
	# keys remain secondary defaults for keyboard navigation and legacy muscle
	# memory; joystick move axes also work through these actions.
	if Input.is_action_pressed("move_left") or Input.is_key_pressed(KEY_LEFT):
		pan.x -= 1.0
	if Input.is_action_pressed("move_right") or Input.is_key_pressed(KEY_RIGHT):
		pan.x += 1.0
	if Input.is_action_pressed("move_forward") or Input.is_key_pressed(KEY_UP):
		pan.y -= 1.0
	if Input.is_action_pressed("move_backward") or Input.is_key_pressed(KEY_DOWN):
		pan.y += 1.0
	if pan == Vector2.ZERO:
		return
	if pan.length() > 1.0:
		pan = pan.normalized()
	pan_camera(pan * camera_pan_speed * delta)


## Shared by real left-click input and automated tests.
func select_colonist_nearest(world_pos: Vector2) -> int:
	var best: int = -1
	var best_dist: float = 40.0
	for i in _colonists.size():
		var d: float = (_colonists[i] as Node2D).global_position.distance_to(world_pos)
		if d < best_dist:
			best_dist = d
			best = i
	if best >= 0:
		select_colonist(best)
	return best


## Shared by real right-click input and automated tests. Direct move now goes
## through the shared A* service; an unreachable or blocked goal is refused
## with a readable `last_navigation_result` instead of walking through it.
func command_selected_move(world_pos: Vector2) -> bool:
	if _selected == null:
		return false
	var start_tile: Vector2i = (_selected as Object).call("world_tile")
	var goal_tile: Vector2i = ExplorationScript.world_pos_to_tile(world_pos)
	var result: Dictionary = find_path(start_tile, goal_tile, MOVE_PATH_BUDGET)
	if not bool(result.get("ok", false)):
		return false
	return _dispatch_selected_walk(result.get("path", []), world_pos, goal_tile)


func _dispatch_selected_walk(tiles: Array, world_pos: Vector2, goal_tile: Vector2i,
		allowed: Callable = Callable(), projected_walk: RefCounted = null) -> bool:
	if _selected == null or bool(_selected.get("incapacitated")) or tiles.is_empty():
		return false
	# The player's order wins: free the reservation before the walk starts so the
	# scheduler cannot re-claim this target while the manual command runs.
	_detach_auto(_selected, "manual move")
	# A move also ends whatever manual work target this colonist was holding, so
	# the ore tile or tech becomes available to the scheduler again.
	_release_manual(str((_selected as Object).get("stable_id")))
	var moved: bool = bool((_selected as Object).call("command_path", tiles,
		world_pos, goal_tile, MOVE_PATH_BUDGET, allowed, projected_walk))
	if moved:
		var id := str((_selected as Object).get("stable_id"))
		_clear_walk_waypoints(id, false)
		if combat_mode(id) == "draft":
			_combat_orders[id]["anchor"] = goal_tile
		else:
			_combat_orders.erase(id)
		_record_player_action("move")
	return moved


## Called only when a real movement edge became unusable and re-planning failed.
func report_interrupted_selected_walk(actor: Object) -> void:
	if actor != _selected or selected_colonist_ids().size() != 1 \
		or _combat_orders.has(str(actor.get("stable_id"))):
		return
	show_toast(tr("Movement blocked. Issue a new move order."))


## An explicit exploration order can finish or stop while another resident is
## selected. Report the interruption without exposing its location or reason.
func report_interrupted_exploration(actor: Object) -> void:
	if not is_instance_valid(actor) or colony == null or _load_failed:
		return
	var id := str(actor.get("stable_id"))
	if not id.is_empty() and bool(colony.call("is_alive", id)):
		show_toast(tr("Movement blocked. Issue a new move order."))


func _explore_tile_visible(tile: Vector2i) -> bool:
	return not _outside_world(tile) and tile_state(tile) == ExplorationScript.VISIBLE


func _can_offer_explore(tile: Vector2i, id: String) -> bool:
	return _selected != null and colony != null and not id.is_empty() \
		and selected_colonist_ids() == [id] and bool(colony.call("is_alive", id)) \
		and not bool(_selected.get("incapacitated")) and not _outside_world(tile) \
		and tile_state(tile) == ExplorationScript.UNEXPLORED


func _execute_frontier_explore(target: Vector2i, actor_id: String) -> Dictionary:
	if not _can_offer_explore(target, actor_id) or navigation == null:
		return {"ok": false, "error": tr("No visible route toward this area")}
	var start: Vector2i = _selected.call("world_tile")
	var toward := Vector2(target) - Vector2(start)
	var candidates: Array[Vector2i] = []
	for y in range(-8, 9):
		for x in range(-8, 9):
			var offset := Vector2i(x, y)
			var candidate := start + offset
			if Vector2(offset).dot(toward) <= 0.0 or not _explore_tile_visible(candidate):
				continue
			for side: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var beyond := candidate + side
				if Vector2(side).dot(toward) > 0.0 and not _outside_world(beyond) \
						and tile_state(beyond) == ExplorationScript.UNEXPLORED:
					candidates.append(candidate)
					break
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var score_a := (Vector2(a) - Vector2(target)).length_squared()
		var score_b := (Vector2(b) - Vector2(target)).length_squared()
		if score_a == score_b:
			return a.y < b.y or (a.y == b.y and a.x < b.x)
		return score_a < score_b)
	var allowed := Callable(self, "_explore_tile_visible")
	for i in range(mini(candidates.size(), 6)):
		var goal := candidates[i]
		if _ordinary_click_goal_taken(goal):
			continue
		var route: Dictionary = navigation.call("find_path", start, goal, 384, allowed)
		if bool(route.get("ok", false)) and _dispatch_selected_walk(route.get("path", []),
				ExplorationScript.tile_center_world(goal), goal, allowed):
			return {"ok": true, "error": ""}
	return {"ok": false, "error": tr("No visible route toward this area")}


func _walk_waypoint_ground_ok(tile: Vector2i) -> bool:
	return not _outside_world(tile) and tile_state(tile) == ExplorationScript.VISIBLE \
		and is_tile_walkable(tile)


func _walk_waypoint_actor_ok(actor: Object, id: String) -> bool:
	return is_instance_valid(actor) and colony != null and bool(colony.call("is_alive", id)) \
		and not bool(actor.get("incapacitated")) and not bool(actor.get("is_resting")) \
		and not bool(actor.get("has_work_target")) and not _combat_orders.has(id) \
		and not bool(colony.call("should_seek_food", id)) and not bool(colony.call("should_rest", id)) \
		and (not bool(actor.get("has_move_target")) or str(actor.get("work_source")) == "manual")


func _enqueue_walk_waypoint(tile: Vector2i) -> void:
	var ids := selected_colonist_ids()
	if ids.size() > 1:
		var skipped: Dictionary = {}
		var added := _enqueue_group_walk_waypoint(ids, tile, skipped)
		var message := tr("Queued move for %d of %d colonists") % [added, ids.size()]
		for id in ids:
			if skipped.has(id):
				message += " · %s: %s" % [_resident_display_name(id), tr(str(skipped[id]))]
				break
		show_toast(message)
		return
	if ids.is_empty():
		show_toast(tr("Select one colonist to queue movement"))
		return
	var id := ids[0]
	var actor := _colonist_by_id(id)
	if not _walk_waypoint_actor_ok(actor, id) or not _walk_waypoint_ground_ok(tile):
		show_toast(tr("Cannot queue this move now"))
		return
	var pending: Array = _walk_waypoints.get(id, [])
	if not pending.is_empty() and pending.back() == tile:
		return
	if pending.is_empty() and (actor.get("path_goal_tile") == tile if bool(actor.get("has_move_target"))
			else actor.call("world_tile") == tile):
		return
	if pending.size() >= MAX_PENDING_WALK_WAYPOINTS:
		show_toast(tr("Movement queue is full"))
		return
	pending.append(tile)
	_walk_waypoints[id] = pending
	show_toast(tr("%d moves queued") % pending.size())


## Allocate only visible open destinations; the usual per-resident scheduler
## owns all path requests and the current moves and jobs are not replaced.
func _enqueue_group_walk_waypoint(ids: Array[String], anchor: Vector2i, skipped: Dictionary = {}) -> int:
	if colony == null or not _walk_waypoint_ground_ok(anchor):
		for id in ids:
			skipped[id] = "No open spot near that destination"
		return 0
	var occupied: Dictionary = {}
	for actor in _colonists:
		if not is_instance_valid(actor):
			continue
		var id := str(actor.get("stable_id"))
		if not bool(colony.call("is_alive", id)):
			continue
		var here: Vector2i = actor.call("world_tile")
		occupied[here] = true
		if not ids.has(id) and bool(actor.get("has_move_target")):
			occupied[actor.get("path_goal_tile")] = true
	var slots: Array[Vector2i] = []
	for offset in GROUP_FORMATION_OFFSETS:
		var cell: Vector2i = anchor + offset
		if occupied.has(cell) or not _walk_waypoint_ground_ok(cell):
			continue
		if not (colony.call("building_at_tile", cell) as Dictionary).is_empty() \
				or not _painted_item_types(cell).is_empty() or _painted_vein_at(cell) or _painted_tree_at(cell):
			continue
		if _plant_view != null and _plant_view.has_method("rendered_plant_atlas"):
			if str(_plant_view.call("plant_kind", int(_plant_view.call("rendered_plant_atlas", cell)))) != "none":
				continue
		slots.append(cell)
		if slots.size() == ids.size():
			break
	var added := 0
	# Reserve positions in selection order even if one member is busy or full.
	# A second click must not shift another resident into that member's slot.
	for index in range(ids.size()):
		var id := ids[index]
		if index >= slots.size():
			skipped[id] = "No open spot near that destination"
			continue
		var actor := _colonist_by_id(id)
		if not _walk_waypoint_actor_ok(actor, id):
			skipped[id] = "Cannot queue this move now"
			continue
		var pending: Array = _walk_waypoints.get(id, [])
		var cell := slots[index]
		if pending.size() >= MAX_PENDING_WALK_WAYPOINTS:
			skipped[id] = "Movement queue is full"
			continue
		if (not pending.is_empty() and pending.back() == cell) \
				or (pending.is_empty() and bool(actor.get("has_move_target")) and actor.get("path_goal_tile") == cell):
			skipped[id] = "That destination is already queued"
			continue
		pending.append(cell)
		_walk_waypoints[id] = pending
		added += 1
	return added


## Read-only HUD summary for the existing selected group. The active leg and
## actual destination tiles are deliberately not included.
func selected_group_walk_queue_counts() -> Dictionary:
	var ids := selected_colonist_ids()
	if ids.size() < 2:
		return {}
	var counts: Dictionary = {}
	var any_waiting := false
	for id in ids:
		var amount := (_walk_waypoints.get(id, []) as Array).size()
		counts[id] = amount
		any_waiting = any_waiting or amount > 0
	return {"counts": counts, "capacity": MAX_PENDING_WALK_WAYPOINTS} if any_waiting else {}


func _owns_queued_walk(actor: Object, id: String) -> bool:
	return is_instance_valid(actor) and _active_walk_waypoints.has(id) \
		and bool(actor.get("has_move_target")) and not bool(actor.get("has_work_target")) \
		and str(actor.get("work_source")) == "manual" \
		and actor.get("path_goal_tile") == _active_walk_waypoints[id]


func _clear_walk_waypoints(id: String, stop_owned_leg: bool) -> bool:
	var changed := _walk_waypoints.erase(id)
	if _active_walk_waypoints.has(id):
		var actor := _colonist_by_id(id)
		if stop_owned_leg and _owns_queued_walk(actor, id):
			actor.call("stop")
		_active_walk_waypoints.erase(id)
		changed = true
	return changed


func _cancel_selected_walk_waypoints(stop_owned_leg: bool) -> bool:
	var changed := false
	for id in selected_colonist_ids():
		changed = _clear_walk_waypoints(id, stop_owned_leg) or changed
	return changed


func _waypoint_escape_allowed() -> bool:
	if get_tree().paused or _world_map_open() or not _combat_pending.is_empty() \
			or (architect != null and bool(architect.call("active"))):
		return false
	if is_instance_valid(_hud):
		for check in ["context_menu_open", "guide_visible", "help_visible", "roster_visible"]:
			if _hud.has_method(check) and bool(_hud.call(check)):
				return false
	return true


## Unlike tactical Stop/Hold, this clears only ordinary manual movement.
## A queued later walk may be removed without affecting an ongoing work order.
func _selected_walk_stop_offer(clicked_id: String, portrait_only := false) -> Dictionary:
	var selection := selected_colonist_ids()
	var clicked := _colonist_by_id(clicked_id)
	if colony == null or not selection.has(clicked_id) or not _can_world_select(clicked) \
			or tile_state(clicked.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	if portrait_only:
		var one: Array[String] = []
		one.append(clicked_id)
		var offer := _selected_walk_stop_snapshot(one)
		if offer.is_empty() or not bool(offer.orders[clicked_id].moving):
			return {}
		return offer
	return _selected_walk_stop_snapshot(selection)


func _selected_walk_stop_snapshot(selection: Array[String]) -> Dictionary:
	var orders: Dictionary = {}
	for id in selection:
		var actor := _colonist_by_id(id)
		if not _can_world_select(actor) or bool(actor.get("incapacitated")) or _combat_orders.has(id):
			continue
		var moving := bool(actor.get("has_move_target")) and not bool(actor.get("has_work_target")) \
			and str(actor.get("work_source")) == "manual" \
			and not _manual_claims.has(id) and not _auto_assignments.has(id)
		var queued: Array = _walk_waypoints.get(id, [])
		if moving or not queued.is_empty():
			orders[id] = {"moving": moving, "serial": int(actor.get("move_order_serial")),
				"goal": actor.get("path_goal_tile") if moving else Vector2i.ZERO, "queued": queued.duplicate()}
	if orders.is_empty():
		return {}
	return {"selection": selection, "orders": orders}


func _execute_selected_walk_stop(group_from_portrait := false) -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_portrait_group_stop" \
		if group_from_portrait else "offered_selected_walk_stop", {})
	var clicked_id := str(_context_target.get("id", ""))
	var portrait_only := not group_from_portrait and bool(_context_target.get("portrait_movement_only", false))
	_context_target = {}
	var current := _selected_walk_stop_offer(clicked_id, portrait_only)
	if offered.is_empty() or current != offered:
		var error := tr("Movement or selection changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	_apply_selected_walk_stops(current)
	return {"ok": true, "error": ""}


func _last_walk_waypoint_offer(id: String) -> Dictionary:
	var selection := selected_colonist_ids()
	var resident := _colonist_by_id(id)
	var pending: Array = _walk_waypoints.get(id, [])
	if not selection.has(id) or pending.is_empty() or not _can_world_select(resident) \
			or not _walk_waypoint_actor_ok(resident, id) \
			or tile_state(resident.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	return {"selection": selection, "pending": pending.duplicate(), "serial": int(resident.get("move_order_serial"))}


func _execute_undo_last_walk_waypoint() -> Dictionary:
	var resident := str(_context_target.get("id", ""))
	var offered: Dictionary = _context_target.get("offered_last_walk_waypoint", {})
	_context_target = {}
	if offered.is_empty() or offered != _last_walk_waypoint_offer(resident):
		return {"ok": false, "error": tr("Movement or selection changed. Open the menu again.")}
	var pending: Array = _walk_waypoints[resident]
	pending.pop_back()
	if pending.is_empty():
		_walk_waypoints.erase(resident)
	return {"ok": true, "error": ""}


func _apply_selected_walk_stops(snapshot: Dictionary) -> void:
	for id: String in snapshot.orders:
		if bool(snapshot.orders[id].moving):
			_colonist_by_id(id).call("stop")
		_clear_walk_waypoints(id, false)


func _try_stop_selected_walks_shortcut() -> bool:
	if colony == null or _load_failed or _world_selection_pending or not _waypoint_escape_allowed() \
			or (is_instance_valid(_berry_overlay) and _berry_overlay.active):
		return false
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or focus is BaseButton:
		return false
	var snapshot := _selected_walk_stop_snapshot(selected_colonist_ids())
	if snapshot.is_empty():
		return false
	_apply_selected_walk_stops(snapshot)
	show_toast(tr("Stopped selected walks: %d") % (snapshot.orders as Dictionary).size())
	return true


## This runs on the existing dispatch cadence, before automatic work and
## before food dispatch so an owned waypoint leg can yield to eating.
func _prune_walk_waypoints() -> void:
	for id: String in _active_walk_waypoints.keys():
		var actor := _colonist_by_id(id)
		var goal: Vector2i = _active_walk_waypoints[id]
		if not _walk_waypoint_actor_ok(actor, id) or not _walk_waypoint_ground_ok(goal):
			_clear_walk_waypoints(id, true)
		elif not _owns_queued_walk(actor, id):
			_active_walk_waypoints.erase(id)
	for id: String in _walk_waypoints.keys():
		var actor := _colonist_by_id(id)
		if not _walk_waypoint_actor_ok(actor, id) or not str(actor.get("path_failure")).is_empty():
			_clear_walk_waypoints(id, true)


## Spend at most one additional bounded navigation query for the whole world
## per existing dispatch pass. No planning happens during mouse input.
func _advance_walk_waypoints() -> void:
	var ids := _walk_waypoints.keys()
	for offset in range(ids.size()):
		var index := (_walk_waypoint_turn + offset) % ids.size()
		var id := str(ids[index])
		var actor := _colonist_by_id(id)
		if not _walk_waypoint_actor_ok(actor, id):
			_clear_walk_waypoints(id, false)
			continue
		if bool(actor.get("has_move_target")):
			continue
		_walk_waypoint_turn = index + 1
		var pending: Array = _walk_waypoints[id]
		var target: Vector2i = pending.pop_front()
		if pending.is_empty():
			_walk_waypoints.erase(id)
		var here: Vector2i = actor.call("world_tile")
		if not _walk_waypoint_ground_ok(target) or here == target:
			return
		var result := find_path(here, target, WALK_WAYPOINT_PATH_BUDGET)
		if bool(result.get("ok", false)) and bool(actor.call("command_path", result.get("path", []),
				ExplorationScript.tile_center_world(target), target, WALK_WAYPOINT_PATH_BUDGET)):
			_active_walk_waypoints[id] = target
			_record_player_action("move")
		return


## MVP group movement: choose bounded, visible formation cells near the click.
## Use stable scene order and only consume a slot after a real path succeeds.
## An actor that has no eligible destination keeps its existing order.
func command_formation_move(ids: Array, ground_tile: Vector2i) -> Dictionary:
	var requested: Dictionary = {}
	for value in ids:
		var id := str(value)
		if not id.is_empty():
			requested[id] = true
	var assigned: Dictionary = {}
	var result := {"requested": requested.size(), "destinations": assigned}
	if colony == null or requested.size() < 2 or _outside_world(ground_tile) \
			or tile_state(ground_tile) != ExplorationScript.VISIBLE \
			or not is_tile_walkable(ground_tile):
		return result
	var occupants: Dictionary = {}
	var unavailable: Dictionary = {}
	for other in _colonists:
		if not is_instance_valid(other):
			continue
		var id := str(other.get("stable_id"))
		if not bool(colony.call("is_alive", id)):
			continue
		var other_tile: Vector2i = other.call("world_tile")
		if occupants.has(other_tile):
			unavailable[other_tile] = true
		occupants[other_tile] = id
		if not requested.has(id) and bool(other.get("has_move_target")):
			unavailable[other.get("path_goal_tile")] = true
	# This action runs in the mouse event. A bounded budget shared across all
	# actors keeps a blocked group from running six searches for each actor.
	var remaining_probes := 16
	var slots: Array[Vector2i] = []
	for offset in GROUP_FORMATION_OFFSETS:
		var cell := ground_tile + offset
		if not _outside_world(cell) and not unavailable.has(cell) \
				and tile_state(cell) == ExplorationScript.VISIBLE and is_tile_walkable(cell):
			slots.append(cell)
	for actor in _colonists:
		if slots.is_empty() or remaining_probes == 0:
			break
		if not is_instance_valid(actor) or bool(actor.get("incapacitated")):
			continue
		var id := str(actor.get("stable_id"))
		if not requested.has(id) or not bool(colony.call("is_alive", id)) or combat_mode(id) == "draft":
			continue
		var from: Vector2i = actor.call("world_tile")
		# A colonist already in the formation keeps that place and its current
		# task. Do not treat a same-cell path as an issued movement order.
		if slots.has(from):
			slots.erase(from)
			continue
		var probes := 0
		for cell in slots:
			if occupants.has(cell) and occupants[cell] != id:
				continue
			probes += 1
			remaining_probes -= 1
			var route: Dictionary = find_path(from, cell, MOVE_PATH_BUDGET)
			var path: Array = route.get("path", [])
			if bool(route.get("ok", false)) and not path.is_empty() \
					and bool(actor.call("command_path", path,
						ExplorationScript.tile_center_world(cell), cell, MOVE_PATH_BUDGET)):
				_detach_auto(actor, "manual move")
				_release_manual(id)
				_combat_orders.erase(id)
				_clear_walk_waypoints(id, false)
				assigned[id] = cell
				slots.erase(cell)
				break
			if probes >= 6 or remaining_probes == 0:
				break
	if not assigned.is_empty():
		_record_player_action("move")
	return result


## --- MVP-02B: surface ore commands -----------------------------------------
##
## Right-click is a context action: a currently visible ore cell with remaining
## ore starts a mining command, anything else keeps the MVP-01 move command.
## All ore reads go through surface_ore_info(), which refuses to answer unless
## the tile is VISIBLE -- hidden ore must not be readable by the UI or by input.

func surface_ore_info(world_tile: Vector2i) -> Dictionary:
	if fog == null or _streamer == null:
		return {}
	if int(fog.state.call("get_state", world_tile)) != ExplorationScript.VISIBLE:
		return {}
	var info: Dictionary = _streamer.call("get_surface_ore_at", world_tile)
	if not bool(info.get("available", false)):
		return {}
	return info


func is_mineable_ore(world_tile: Vector2i) -> bool:
	var info: Dictionary = surface_ore_info(world_tile)
	return not info.is_empty() and int(info.get("ore_id", 0)) != 0 and int(info.get("remaining", 0)) > 0


## Deterministic approach cell: the eight-neighbour tile closest to the colonist,
## first entry of APPROACH_ORDER winning ties.
func mine_approach_tile(ore_tile: Vector2i, from_pos: Vector2) -> Vector2i:
	var best: Vector2i = ore_tile + APPROACH_ORDER[0]
	var best_dist: float = INF
	for offset in APPROACH_ORDER:
		var candidate: Vector2i = ore_tile + offset
		var d: float = from_pos.distance_squared_to(ExplorationScript.tile_center_world(candidate))
		if d < best_dist - 0.0001:
			best_dist = d
			best = candidate
	return best


func command_selected_mine(ore_tile: Vector2i) -> bool:
	if _selected == null or not is_mineable_ore(ore_tile):
		return false
	var from_tile: Vector2i = (_selected as Object).call("world_tile")
	var plan: Dictionary = _plan_adjacent(from_tile, ore_tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return false
	return _commit_mine_order(_selected, ore_tile, plan)


func _commit_mine_order(actor: Object, ore_tile: Vector2i, plan: Dictionary) -> bool:
	var approach: Vector2i = plan.get("goal", ore_tile)
	var colonist_id: String = str(actor.get("stable_id"))
	_detach_auto(actor, "manual mining")
	# Manual work reserves the target exactly like automatic work does, so a
	# second colonist cannot be dispatched onto the same ore tile.
	if not _claim_manual(colonist_id, "mine:%d,%d" % [ore_tile.x, ore_tile.y]):
		_note(colonist_id, "target already ordered by another colonist")
		return false
	if not bool(actor.call("command_work_path", plan.get("path", []),
			ExplorationScript.tile_center_world(approach), approach, "mine", ore_tile, "", "",
			MOVE_PATH_BUDGET, "manual")):
		_release_manual(colonist_id)
		return false
	_manual_mine_ticket += 1
	actor.set_meta("manual_mine_ticket", _manual_mine_ticket)
	_record_player_action("mine")
	return true


## Returns "mine", "pickup", "move" or "none" so the test driver can assert the
## branch. Ore wins over a pile on the same cell: mining is the action that
## produced that pile, and it is the one the player is aiming at.
func command_selected_at(world_pos: Vector2) -> String:
	if _selected == null:
		show_toast(PlayerTextScript.feedback("no colonist selected"))
		return "none"
	var tile: Vector2i = ExplorationScript.world_pos_to_tile(world_pos)
	if is_mineable_ore(tile):
		return "mine" if command_selected_mine(tile) else "none"
	if has_ground_items(tile):
		return "pickup" if bool(command_selected_pickup(tile).get("ok", false)) else "none"
	return "move" if command_selected_move(world_pos) else "none"


## --- UX-01: inspection and context actions ---------------------------------
##
## The old right-click dispatcher guessed from the cursor tile. These queries
## start from the object the player can actually see: colonist sprites, painted
## building rects, painted item icons and painted ore/tree layers. Everything
## below is a read-only projection. The only functions that change the world are
## the execute_* entry points, which call the existing command methods again.

## UX-01 review fix: the HUD calls this on every refresh, so the projection is
## rebuilt from the authoritative stores instead of returning the dictionary
## copied at click time. `_inspect_target` now holds only a stable identity
## (object id / world tile); quantities, construction state and fog visibility
## are re-read here. A target that no longer exists returns {}, which makes the
## HUD drop the panel instead of showing a finished/demolished object forever.
func inspect_target() -> Dictionary:
	if _inspect_target.is_empty():
		return {}
	var spec: Dictionary = _inspect_target
	var kind: String = str(spec.get("kind", "tile"))
	var tile: Vector2i = spec.get("tile", Vector2i.ZERO)
	var id: String = str(spec.get("id", ""))
	var visible_now: bool = tile_state(tile) == ExplorationScript.VISIBLE
	var target: Dictionary = {
		"kind": kind,
		"id": id,
		"tile": tile,
		"visible": visible_now,
		"actor_id": selected_colonist_id(),
		"world_pos": spec.get("world_pos", ExplorationScript.tile_center_world(tile)),
	}
	if not visible_now and kind in ["tile", "plant", "item"] and _farm_pause_available(tile):
		var field := _known_farm_policy(tile)
		if work_settings.berry_marks.has(tile):
			field["hidden_harvest_mark"] = true
		return field
	# The order is player-authored; keep it inspectable through fog without
	# querying live plants, maturity, biomass, or a resource at this tile.
	if (not visible_now and kind in ["tile", "plant"] and work_settings != null
			and work_settings.berry_marks.has(tile)):
		target["hidden_harvest_mark"] = true
	match kind:
		"monster":
			if colony == null:
				return {}
			var monster: Dictionary = colony.call("monster_record", id)
			if monster.is_empty() or int(monster.get("hp", 0)) <= 0:
				return {}
			var at := Vector2i(int(monster["x"]), int(monster["y"]))
			if tile_state(at) != ExplorationScript.VISIBLE:
				return {}
			target["tile"] = at
			target["visible"] = true
			target["hp"] = int(monster["hp"])
		"colonist":
			var chosen: Object = null
			for colonist_v in _colonists:
				var colonist: Object = colonist_v as Object
				if colonist == null or not is_instance_valid(colonist):
					continue
				if str(colonist.get("stable_id")) == id:
					chosen = colonist
					break
			if chosen == null:
				return {}
			target["tile"] = chosen.call("world_tile")
			target["world_pos"] = (chosen as Node2D).global_position
			target["visible"] = true
			if colony != null:
				target["health"] = colony.call("health_value", id)
				target["off_duty"] = _off_duty_workers.has(id) and bool(colony.call("is_alive", id))
				target["food"] = colony.call("food_value", id)
				target["resting"] = bool(chosen.get("is_resting"))
				target["can_reenable_emergency_forage"] = not work_settings.emergency_foraging and bool(colony.call("should_seek_food", id))
		"building":
			if colony == null:
				return {}
			var record: Dictionary = colony.call("get_building", id)
			if record.is_empty():
				return {}
			if not visible_now or not _building_visible(record):
				var dispatch := _blueprint_auto_dispatch_offer(target)
				if not dispatch.is_empty():
					return _known_blueprint_policy(id, tile, dispatch)
				if _managed_storage(id, tile):
					return _known_storage(id, tile)
				if not _managed_workshop(id, tile):
					return {}
				# A narrow ledger projection. Never inspect surrounding hidden cells.
				target["visible"] = false
				target["managed_workshop"] = true
				target["type"] = record.type
				target["state"] = record.state
				target["personal_cook"] = _selected_meal_at(id)
				target["production"] = production_report(id)[0]
				if record.has("output_reserve"):
					target["production"]["output_reserve"] = record.output_reserve.duplicate(true)
				target["can_pause_production"] = _can_pause_inspected_production(id)
				target["can_cook_one"] = _selected_meal_at(id).is_empty() and _can_start_inspected_meal(id)
				return target
			target["type"] = str(record.get("type", ""))
			target["state"] = str(record.get("state", ""))
			var personal_cook := _selected_meal_at(id)
			target["personal_cook"] = personal_cook
			target["can_pause_production"] = visible_now and _can_pause_inspected_production(id)
			target["can_cook_one"] = visible_now and personal_cook.is_empty() and _can_start_inspected_meal(id)
			target["status"] = building_construction_status(id)
			target["bill"] = colony.call("build_materials", id)
			target["delivered"] = colony.call("delivered_of", id)
			target["construction"] = float(colony.call("construction_fraction", id))
			target["power"] = _power_for_building(id)
			target["hp"] = colony.call("building_health", id)
			target["max_hp"] = FrontierRules.structure_max(str(record.get("type", "")))
			target["exposed"] = FrontierRules.exposed(colony.call("building_origin", id))
			if target["type"] == BuildingTypesScript.TYPE_WOOD_BED and target["state"] == "complete":
				target["bed_preference_name"] = _bed_preference_name(str(colony.call("bed_preference_owner", id)))
				var comfort := int(colony.call("bed_room_comfort", id))
				if comfort >= ColonyStateScript.BedRoomComfort.SHELTERED:
					target["bed_shelter_bonus"] = roundi((RestConfigScript.SHELTERED_BED_RESTORE_MULTIPLIER - 1.0) * 100.0)
				if comfort == ColonyStateScript.BedRoomComfort.FLOORED:
					target["bed_floor_bonus"] = roundi((RestConfigScript.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER - 1.0) * 100.0)
				var bed_tile: Vector2i = colony.call("building_origin", id)
				for sleeper_id: String in _bed_resting_ids():
					var sleeper: Object = _colonist_by_id(sleeper_id)
					if sleeper != null and sleeper.call("world_tile") == bed_tile:
						target["bed_sleeper"] = sleeper_id
						break
			if target["type"] == BuildingTypesScript.TYPE_RESEARCH_BENCH and target["state"] == "complete":
				target["bench_research"] = _bench_research_rows(id)
			if target["type"] == BuildingTypesScript.TYPE_DEEP_DRILLER and target["state"] == "complete":
				# Same bounded, discovered-only target as extraction. This is not an
				# output-space or power diagnosis.
				var drill_origin: Vector2i = colony.call("building_origin", id)
				var drill_ore: Dictionary = colony.call("underground_target", drill_origin)
				target["drill_out_of_ore"] = drill_ore.is_empty()
				if not drill_ore.is_empty() and _tile_is_visible_for_drill_hint(drill_ore["tile"]):
					target["drill_target_item"] = ItemTypesScript.ore_item_id(int(drill_ore["ore_id"]))
			# Inspection stays inside the existing visible-building gate. Use the
			# same report rows as the colony panel, restricted to this building.
			var stores: Array = storage_report(id)
			if not stores.is_empty():
				target["storage"] = stores[0]
			var orders: Array = production_report(id)
			if not orders.is_empty():
				target["production"] = orders[0]
				var production: Dictionary = orders[0]
				if str(production.get("status", "")) == "waiting for input" \
						and str(production.get("recipe", "")) in [RecipeTypesScript.RECIPE_PLANK, RecipeTypesScript.RECIPE_IRON_INGOT]:
					target["production_visible_loose_input"] = _visible_loose_recipe_input(
						colony.call("building_interact_tile", id), str(production.get("input_item", "")))
				if bool(colony.call("meal_reserve", id)):
					target["production"]["reserve"] = _meal_reserve_feedback(id)
				if record.has("output_reserve"):
					target["production"]["output_reserve"] = (record["output_reserve"] as Dictionary).duplicate(true)
				if str(orders[0].get("status", "")) == "waiting for worker":
					target["production_staffing_needed"] = _production_disabled_for_living_colonists()
		"item":
			if not visible_now:
				return target
			var painted: Array = _painted_item_types(tile)
			if painted.is_empty():
				return {}
			target["item_types"] = painted
			target["items"] = _ground_item_counts(tile, painted)
		"ore":
			if not visible_now:
				return target
			if not _painted_vein_at(tile) or not is_mineable_ore(tile):
				return {}
			var ore: Dictionary = surface_ore_info(tile)
			target["ore_id"] = int(ore.get("ore_id", 0))
			target["remaining"] = int(ore.get("remaining", 0))
		"tree":
			if not visible_now:
				return target
			if not _painted_tree_at(tile):
				return {}
			var tree: Dictionary = tree_info(tile)
			if not bool(tree.get("available", false)) or int(tree.get("tree_id", 0)) == 0:
				return {}
			target["tree_id"] = int(tree.get("tree_id", 0))
			target["growth"] = int(tree.get("growth", 0))
		"plant":
			if not visible_now:
				return target
			if _plant_view == null or not _plant_view.has_method("rendered_plant_atlas"):
				return {}
			var plant_kind: String = str(_plant_view.call("plant_kind",
				int(_plant_view.call("rendered_plant_atlas", tile))))
			if plant_kind == "none" or plant_kind.begins_with("dim_"):
				return {}
			var crop := _forage_info(tile, true)
			if crop.get("species", 0) == PlantTypesScript.BERRY_BUSH:
				target["berry_mature"] = bool(crop.get("mature", false))
			elif crop.get("species", 0) > PlantTypesScript.MAX_SPECIES:
				target["plant_name"] = crop.name
				target["harvest_item"] = ItemTypesScript.harvest_item_id(crop.species)
		_:
			# Tile: re-read the terrain every refresh so an unloaded/reloaded
			# chunk cannot leave a stale atlas name in the panel.
			if visible_now:
				var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(tile))
				if data != null and data.has_method("get_terrain_at"):
					target["terrain"] = int(data.call("get_terrain_at",
						ChunkCoordsScript.world_to_local_tile(tile)))
				target["walkable"] = is_tile_walkable(tile)
				if _view != null and _view.has_method("rendered_atlas"):
					target["terrain_kind"] = str(_view.call("atlas_kind",
						int(_view.call("rendered_atlas", tile))))
	# Only inspect the clicked visible mark. Reuse the same intake query the
	# haulers use, without scanning the colony or calling the path planner.
	if visible_now and kind not in ["colonist", "monster"] and work_settings != null \
			and work_settings.stockpile_tiles.has(tile):
		if not _stockpile_ground(tile):
			target["stockpile_intake"] = {"state": "blocked"}
		else:
			var intake := _stockpile_intake(tile)
			if intake.is_empty():
				target["stockpile_intake"] = {"state": "incompatible"}
			else:
				target["stockpile_intake"] = {
					"state": "full" if int(intake.room) == 0 else "open",
					"item": str(intake.item), "room": int(intake.room),
				}
	# Only supplement the live surface inspection. A marked but fogged deposit
	# has no live reserves exposed through this path.
	if visible_now and colony != null and kind not in ["colonist", "monster"]:
		var underground: Dictionary = colony.call("discovered_underground_at", tile)
		if not underground.is_empty():
			target["underground"] = underground
	# Animal detail supplements a selected cell; it never changes the hit kind
	# used by commands or follows an animal as it leaves the observed tile.
	if visible_now and kind != "colonist" and kind != "monster":
		var painted := rendered_fauna_kind(tile)
		if painted != "unknown" and painted != "none" and not painted.begins_with("dim_"):
			var animal := fauna_info(tile)
			if animal.get("present", false):
				target["animal_name"] = tr("wild herbivore") if int(animal.species) == FaunaTypesScript.HERBIVORE else animal.name
				target["animal_mature"] = bool(animal.get("mature", false))
				var species := int(animal.species)
				var hunt_drop := FaunaTypesScript.hunt_drop(species)
				target["animal_observation_only"] = hunt_drop.is_empty()
				if bool(target.animal_mature) and not hunt_drop.is_empty():
					target["animal_hunt_drop"] = hunt_drop
				var hunger := float(animal.get("hunger", 0.0))
				target["animal_hunger"] = floori(hunger)
				target["animal_starving"] = hunger >= FaunaTypesScript.starve_hunger(species)
				target["animal_breeding"] = int(animal.get("phase", FaunaTypesScript.PHASE_IDLE)) == FaunaTypesScript.PHASE_BREEDING
	if bool(target.get("visible", false)) and colony != null and kind != "monster":
		target["room"] = colony.call("room_at", target.get("tile", tile))
	var ground_action := _inspection_ground_action(kind, tile)
	if not ground_action.is_empty():
		target["ground_context_action"] = ground_action
	return target


## Cached derived topology: the signature includes only fields that can alter a
## component (identity, type, location, footprint lifecycle). Power is never
## persisted separately from these authoritative building records.
func _power_for_building(building_id: String) -> Dictionary:
	if colony == null:
		return {}
	var parts: Array[String] = []
	for raw_id in colony.call("building_ids"):
		var id: String = str(raw_id)
		var record: Dictionary = colony.call("get_building", id)
		parts.append("%s:%s:%d,%d:%s:%s:%s" % [id, str(record.get("type", "")),
			int(record.get("x", 0)), int(record.get("y", 0)), str(record.get("state", "complete")),
			str(record.get("power_disabled", false)), str(record.get("power_priority", false))])
	var signature: String = "|".join(parts)
	if signature != _power_cache_signature:
		_power_cache = PowerGridScript.evaluate_colony(colony)
		_power_cache_signature = signature
	var power_map: Dictionary = _power_cache.get("power_by_building", {}) as Dictionary
	return (power_map.get(building_id, {}) as Dictionary).duplicate()


func context_target() -> Dictionary:
	return _context_target.duplicate(true)


func _production_disabled_for_living_colonists() -> bool:
	if colony == null or work_settings == null:
		return false
	var has_living_colonist := false
	for id: String in colonist_ids():
		if not bool(colony.call("is_alive", id)):
			continue
		has_living_colonist = true
		if work_settings.is_enabled(id, WorkSettings.JOB_PRODUCTION):
			return false
	return has_living_colonist


func _production_work_entry(site: String) -> Dictionary:
	var resident := selected_colonist_id()
	if colony == null or site.is_empty() or resident.is_empty() or selected_colonist_ids() != [resident] \
			or not _production_disabled_for_living_colonists() \
			or not bool(colony.call("is_alive", resident)):
		return {}
	var record: Dictionary = colony.call("get_building", site)
	if record.is_empty() or not _managed_workshop(site, colony.building_origin(site)):
		return {}
	var orders := production_report(site)
	if orders.is_empty() or str(orders[0].get("status", "")) != "waiting for worker":
		return {}
	return {"site": site, "resident": resident}


func _tile_is_visible_for_drill_hint(tile: Vector2i) -> bool:
	return tile_state(tile) == ExplorationScript.VISIBLE


func _building_visible(record: Dictionary) -> bool:
	if record.is_empty():
		return false
	var type_id: String = str(record.get("type", ""))
	var origin: Vector2i = Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
	for cell_v in BuildingTypesScript.footprint_cells(type_id, origin):
		if tile_state(cell_v as Vector2i) != ExplorationScript.VISIBLE:
			return false
	return true


func _painted_item_types(tile: Vector2i) -> Array:
	var result: Array = []
	if _item_view != null and _item_view.has_method("items_at"):
		for type_v in (_item_view.call("items_at", tile) as Array):
			var type_id: String = str(type_v)
			if type_id != "" and not result.has(type_id):
				result.append(type_id)
	# Ore piles are painted by OreView, not ItemView. A dim remembered pile is
	# never a live target, so only the undimmed atlas kinds are accepted here.
	var ore_kind: String = rendered_ore_kind(tile)
	if not ore_kind.begins_with("dim_"):
		if ore_kind.contains("iron_pile") or ore_kind.contains("iron_both"):
			if not result.has("ore.iron"):
				result.append("ore.iron")
		if ore_kind.contains("copper_pile") or ore_kind.contains("copper_both"):
			if not result.has("ore.copper"):
				result.append("ore.copper")
	return result


func _painted_vein_at(tile: Vector2i) -> bool:
	var ore_kind: String = rendered_ore_kind(tile)
	return not ore_kind.begins_with("dim_") \
		and (ore_kind.contains("_vein") or ore_kind.contains("_both"))


func _painted_tree_at(tile: Vector2i) -> bool:
	return _tree_view != null and _tree_view.has_method("rendered_tree_kind") \
		and int(_tree_view.call("rendered_tree_kind", tile)) > 0


const WORLD_EDGE_HINT := "Map edge. Choose a tile inside the map."


func _outside_world(tile: Vector2i) -> bool:
	var bounds: Object = _session_extent(_session)
	return bounds != null and not bounds.call("contains_tile", tile)


## Hit test in draw order: colonists are children of the topmost node, then
## buildings, item icons, ore/tree overlays and finally the terrain cell.
func world_hit_at_screen(screen_pos: Vector2) -> Dictionary:
	var world: Vector2 = screen_to_world(screen_pos)
	var tile: Vector2i = ExplorationScript.world_pos_to_tile(world)
	var hit: Dictionary = {
		"kind": "tile", "id": "", "tile": tile, "visible": false,
		"actor_id": selected_colonist_id(), "world_pos": world,
	}

	# Outside the fixed atlas there is no terrain, actor or object to probe.
	if _outside_world(tile):
		return hit
	var visible: bool = tile_state(tile) == ExplorationScript.VISIBLE
	hit.visible = visible

	var nearest: int = -1
	var nearest_dist: float = INF
	for i in _colonists.size():
		var colonist: Node2D = _colonists[i] as Node2D
		if colonist == null or not is_instance_valid(colonist):
			continue
		var pos: Vector2 = colonist.global_position
		# Sprite is 12x16 centred on the node with a (0,-2) offset. A small pad
		# keeps the click target forgiving without reverting to the old 40px
		# radius that selected a colonist several tiles away.
		var rect: Rect2 = Rect2(pos.x - 8.0, pos.y - 10.0, 16.0, 18.0)
		if not rect.has_point(world):
			continue
		var d: float = pos.distance_squared_to(world)
		if d < nearest_dist:
			nearest_dist = d
			nearest = i
	if nearest >= 0:
		var chosen: Object = _colonists[nearest] as Object
		hit["kind"] = "colonist"
		hit["id"] = str(chosen.get("stable_id"))
		hit["index"] = nearest
		hit["tile"] = chosen.call("world_tile")
		hit["visible"] = true
		return hit

	if visible and colony != null:
		for monster in colony.call("living_monsters"):
			var at := Vector2i(int(monster["x"]), int(monster["y"]))
			if at == tile:
				hit["kind"] = "monster"
				hit["id"] = str(monster["id"])
				return hit
	# Look up only the registered structure at this cell, never hidden world entities.
	if colony != null and tile_state(tile) != ExplorationScript.UNEXPLORED:
		var owned := building_at(tile)
		var site := str(owned.get("id", ""))
		if not site.is_empty() and not _building_visible(owned):
			var anchor: Vector2i = colony.building_origin(site)
			if _managed_storage(site, anchor):
				return _known_storage(site, anchor)
		if not site.is_empty() and colony.is_production_building(site) and not _building_visible(owned):
			var origin: Vector2i = colony.building_origin(site)
			if _managed_workshop(site, origin):
				hit.merge({"kind": "building", "id": site, "tile": origin,
					"type": owned.type, "state": owned.state, "visible": false}, true)
				return hit
		if not site.is_empty() and owned.get("state") == ColonyStateScript.STATE_BLUEPRINT and not _building_visible(owned):
			var origin: Vector2i = colony.building_origin(site)
			var plan := {"kind": "building", "id": site, "tile": origin}
			var dispatch := _blueprint_auto_dispatch_offer(plan)
			if not dispatch.is_empty():
				return _known_blueprint_policy(site, origin, dispatch)
	if colony != null and _building_view != null and _building_view.has_method("building_rect"):
		for id_v in (colony.call("building_ids") as Array):
			var building_id: String = str(id_v)
			var record: Dictionary = colony.call("get_building", building_id)
			var listed_type: String = str(record.get("type", ""))
			if record.is_empty() or not _building_visible(record) or listed_type == BuildingTypesScript.TYPE_WOOD_FLOOR \
					or BuildingTypesScript.is_roof(listed_type):
				continue
			var rect: Rect2 = _building_view.call("building_rect",
				str(record.get("type", "")),
				Vector2i(int(record.get("x", 0)), int(record.get("y", 0))))
			if not rect.has_point(world):
				continue
			hit["kind"] = "building"
			hit["id"] = building_id
			hit["type"] = str(record.get("type", ""))
			hit["state"] = str(record.get("state", ""))
			hit["tile"] = Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
			hit["visible"] = true
			hit["bill"] = colony.call("build_materials", building_id)
			hit["delivered"] = colony.call("delivered_of", building_id)
			hit["construction"] = float(colony.call("construction_fraction", building_id))
			hit["status"] = "complete" if hit["state"] == "complete" else "building"
			return hit

	if visible:
		var painted_items: Array = _painted_item_types(tile)
		if not painted_items.is_empty():
			hit["kind"] = "item"
			hit["items"] = _ground_item_counts(tile, painted_items)
			hit["item_types"] = painted_items
			return hit
		if _painted_vein_at(tile) and is_mineable_ore(tile):
			var ore: Dictionary = surface_ore_info(tile)
			hit["kind"] = "ore"
			hit["ore_id"] = int(ore.get("ore_id", 0))
			hit["remaining"] = int(ore.get("remaining", 0))
			return hit
		if _painted_tree_at(tile):
			var tree: Dictionary = tree_info(tile)
			hit["kind"] = "tree"
			hit["tree_id"] = int(tree.get("tree_id", 0))
			hit["growth"] = int(tree.get("growth", 0))
			return hit
		if _plant_view != null and _plant_view.has_method("rendered_plant_atlas"):
			var plant_kind: String = str(_plant_view.call("plant_kind",
				int(_plant_view.call("rendered_plant_atlas", tile))))
			if plant_kind != "none" and not plant_kind.begins_with("dim_"):
				hit["kind"] = "plant"
				return hit
		var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(tile))
		if data != null and data.has_method("get_terrain_at"):
			hit["terrain"] = int(data.call("get_terrain_at",
				ChunkCoordsScript.world_to_local_tile(tile)))
		hit["walkable"] = is_tile_walkable(tile)
		if _view != null and _view.has_method("rendered_atlas"):
			hit["terrain_kind"] = str(_view.call("atlas_kind", int(_view.call("rendered_atlas", tile))))
	return hit


func _ground_item_counts(tile: Vector2i, wanted: Array) -> Array:
	var result: Array = []
	var info: Dictionary = ground_items_at(tile)
	for stack_v in (info.get("items", []) as Array):
		var stack: Dictionary = stack_v as Dictionary
		var type_id: String = str(stack.get("item_type_id", ""))
		if wanted.has(type_id):
			result.append({"item_type_id": type_id, "count": int(stack.get("count", 0))})
	return result


## Left click: set the inspect target. Only clicking a colonist also changes the
## command actor; inspecting a building, pile or tile leaves that actor alone.
func inspect_at_screen(screen_pos: Vector2) -> Dictionary:
	return _apply_world_inspection(world_hit_at_screen(screen_pos), true)


func _apply_world_inspection(hit: Dictionary, choose_actor: bool) -> Dictionary:
	if choose_actor and str(hit.get("kind", "")) == "colonist" and int(hit.get("index", -1)) >= 0:
		select_colonist(int(hit["index"]))
	hit["actor_id"] = selected_colonist_id()
	# Store identity only. inspect_target() rebuilds the live projection from
	# this spec on each HUD refresh, so the panel follows quantities, ore
	# remaining, construction progress and fog changes without another click.
	_inspect_target = {
		"kind": str(hit.get("kind", "tile")),
		"id": str(hit.get("id", "")),
		"tile": hit.get("tile", Vector2i.ZERO),
		"visible": bool(hit.get("visible", false)),
		"world_pos": hit.get("world_pos", Vector2.ZERO),
	}
	_record_player_action("inspect")
	if _hud != null and _hud.has_method("refresh_now"):
		_hud.call("refresh_now")
	return hit.duplicate(true)


func _can_reach_mine(tile: Vector2i) -> bool:
	if _selected == null:
		return false
	var from: Vector2i = (_selected as Object).call("world_tile")
	return bool((_plan_adjacent(from, tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET) as Dictionary).get("ok", false))


func _can_reach_pickup(tile: Vector2i) -> bool:
	if _selected == null:
		return false
	var from: Vector2i = (_selected as Object).call("world_tile")
	var plan: Dictionary = _plan_direct(from, tile, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		plan = _plan_adjacent(from, tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	return bool(plan.get("ok", false))


## Only called for a visible finished bench's live inspection. The research
## ledger owns progress; an assignment without its current claim is not work.
func _bench_research_rows(bench: String) -> Array:
	var rows: Array = []
	if scheduler == null or colony == null:
		return rows
	var interact: Vector2i = colony.call("building_interact_tile", bench)
	for actor in _colonists:
		if not is_instance_valid(actor) or not bool(actor.get("has_work_target")) \
				or str(actor.get("work_kind")) != "research" \
				or str(actor.get("work_building_id")) != bench:
			continue
		var id := str(actor.get("stable_id"))
		var tech := str(actor.get("work_tech"))
		if not bool(colony.call("is_alive", id)) or bool(actor.get("incapacitated")) \
				or not ResearchTreeScript.is_known(tech) or bool(colony.call("is_unlocked", tech)) \
				or str(scheduler.call("owner_of", "research:" + tech)) != id:
			continue
		var stage := "assigned"
		if bool(actor.call("is_working")) and actor.call("world_tile") == interact:
			stage = "working"
		elif bool(actor.get("has_move_target")):
			stage = "moving"
		rows.append({"name": _production_resident_name(id), "tech": tech, "stage": stage,
			"percent": clampi(floori(float(colony.call("research_fraction", tech)) * 100.0), 0, 99)})
	return rows


func _active_automatic_research_focus() -> String:
	if colony != null and not _automatic_research_focus.is_empty() \
			and bool(colony.call("can_research", _automatic_research_focus)):
		return _automatic_research_focus
	return ""


func _automatic_research_focus_offer(bench: String) -> Dictionary:
	if _load_failed or colony == null or scheduler == null or bench.is_empty() or not is_building_complete(bench):
		return {}
	var record: Dictionary = colony.call("get_building", bench)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH or not _building_visible(record):
		return {}
	var tech := ResearchTreeScript.TECH_STOCK_PLANNING
	if not bool(colony.call("can_research", tech)):
		return {}
	return {"bench": bench, "tech": tech, "active": _active_automatic_research_focus() == tech}


func _execute_automatic_research_focus() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_automatic_research_focus", {})
	_context_target = {}
	if not offered.is_empty() and _automatic_research_focus_offer(str(offered.bench)) == offered:
		_automatic_research_focus = "" if bool(offered.active) else str(offered.tech)
		return {"ok": true, "error": ""}
	var error := tr("Research options changed. Open the menu again.")
	show_toast(error)
	return {"ok": false, "error": error}


## Read-only preview of the colony's next technology. Building rewards come
## from the same registry that gates Architect placement.
func _bench_next_research_note() -> String:
	if colony == null:
		return ""
	var available: Array = colony.call("available_research")
	var tech := _active_automatic_research_focus()
	if tech.is_empty():
		if available.is_empty():
			return ""
		tech = str(available[0])
	var percent := clampi(floori(float(colony.call("research_fraction", tech)) * 100.0), 0, 99)
	var names := PackedStringArray()
	for type_id in BuildingTypesScript.types_unlocked_by(tech):
		names.append(PlayerTextScript.building_name(str(type_id)))
	if names.is_empty():
		return tr("Next research: %s (%d%%)") % [PlayerTextScript.tech_name(tech), percent]
	return tr("Next research: %s (%d%%). Unlocks: %s") % [PlayerTextScript.tech_name(tech), percent, ", ".join(names)]


## A completed technology may lead directly to ordinary placement; this
## resolves a building choice only, never commits a blueprint or spends stock.
func _research_bench_build_options(bench: String, tile: Vector2i) -> Array[String]:
	var options: Array[String] = []
	if _load_failed or colony == null or architect == null or _world_map_open() \
			or bool(architect.call("active")) or _berry_overlay.active \
			or bench.is_empty() or tile_state(tile) != ExplorationScript.VISIBLE:
		return options
	var record := building_at(tile)
	if str(record.get("id", "")) != bench \
			or str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH \
			or not is_building_complete(bench) or not _building_visible(record):
		return options
	for tech: String in colony.call("unlocked_ids"):
		for type_id: String in BuildingTypesScript.types_unlocked_by(tech):
			if BuildingTypesScript.is_placeable(type_id):
				options.append(type_id)
	return options


func _execute_plan_research_building(action_id: String) -> Dictionary:
	var snapshot := _context_target
	_context_target = {}
	var options: Array = snapshot.get("offered_research_buildings", [])
	var type_id := action_id.trim_prefix("plan_research_building:")
	var bench := str(snapshot.get("id", ""))
	if options.has(type_id) and _research_bench_build_options(bench, snapshot.get("tile", Vector2i.ZERO)).has(type_id):
		return choose_building(type_id)
	var error := tr("Research building options changed. Open the menu again.")
	show_toast(error)
	return {"ok": false, "error": error}


## The physical worksite and the research technology are separate constraints.
## An ordinary work target includes the en-route interval before any progress.
func _research_bench_in_use(bench: String, requester: Object) -> bool:
	if bench.is_empty():
		return false
	for actor: Object in _colonists:
		if actor != requester and is_instance_valid(actor) and bool(actor.get("has_work_target")) \
				and str(actor.get("work_kind")) == "research" and str(actor.get("work_building_id")) == bench:
			return true
	return false


func _offered_context_research(building_id: String, optional_tech: String = "") -> Dictionary:
	var id := selected_colonist_id()
	if _selected == null or id.is_empty() or selected_colonist_ids().size() != 1:
		return {"error": tr("Select one colonist to research")}
	if colony == null or scheduler == null:
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty() or not _building_visible(record) or str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH:
		return {}
	if not is_building_complete(building_id):
		return {"error": tr("That bench is not finished yet")}
	if bool(_selected.get("incapacitated")) or not bool(colony.call("is_alive", id)) \
			or _combat_orders.has(id) or str(_selected.get("work_kind")) in ["eat", "emergency_forage"]:
		return {"error": tr("This colonist cannot research right now")}
	if _research_bench_in_use(building_id, _selected):
		return {"error": tr("This research bench is in use")}
	var available: Array = colony.call("available_research")
	if not optional_tech.is_empty():
		if not ResearchTreeScript.is_manual_only(optional_tech) or not bool(colony.call("can_research", optional_tech)):
			return {}
		available = [optional_tech]
	if available.is_empty():
		return {"error": tr("No research is available right now")}
	var tech := ""
	for tech_v in available:
		var owner := str(scheduler.call("owner_of", "research:%s" % str(tech_v)))
		if owner.is_empty() or owner == id:
			tech = str(tech_v)
			break
	if tech.is_empty():
		return {"error": tr("Available research is already assigned")}
	var from: Vector2i = _selected.call("world_tile")
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	if not bool(_plan_direct(from, interact, MOVE_PATH_BUDGET).get("ok", false)):
		return {"error": tr("There is no route to that target")}
	return {"building_id": building_id, "actor_id": id, "tech_id": tech}

## Only exact manual research on the visible finished bench. No tech state
## is changed by viewing the menu or cancelling this one worker.
func _cancel_named_research_offer(bench: String) -> Dictionary:
	var id := selected_colonist_id()
	if id.is_empty() or selected_colonist_ids() != [id] or _selected == null \
			or bench.is_empty() or colony == null or scheduler == null:
		return {}
	var actor: Object = _selected
	if not bool(actor.get("has_work_target")) or str(actor.get("work_source")) != "manual" \
			or str(actor.get("work_kind")) != "research" or str(actor.get("work_building_id")) != bench:
		return {}
	var record: Dictionary = colony.call("get_building", bench)
	if record.is_empty() or str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH \
			or not is_building_complete(bench) or not _building_visible(record):
		return {}
	var tech := str(actor.get("work_tech"))
	var key := "research:" + tech
	var ticket := int(actor.get_meta("manual_research_ticket", 0))
	if tech.is_empty() or ticket <= 0 or str(_manual_claims.get(id, "")) != key \
			or str(scheduler.call("owner_of", key)) != id:
		return {}
	return {"actor": id, "bench": bench, "tech": tech, "ticket": ticket}


func _execute_cancel_named_research() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_named_research", {})
	_context_target = {}
	var live := _cancel_named_research_offer(str(expected.get("bench", "")))
	if expected.is_empty() or expected != live:
		var error := tr("Research order changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	_release_manual(live.actor)
	_selected.call("stop")
	_note(live.actor, "")
	show_toast(tr("Research order canceled. Progress kept."))
	return {"ok": true, "error": ""}


func _tree_chop_offer(tile: Vector2i) -> Dictionary:
	var id := selected_colonist_id()
	if id.is_empty() or selected_colonist_ids().size() != 1:
		return {"error": "Select one colonist to chop"}
	return _tree_chop_offer_for(id, _selected, tile)


func _tree_chop_offer_for(id: String, actor: Object, tile: Vector2i) -> Dictionary:
	if tile_state(tile) != ExplorationScript.VISIBLE:
		return {"error": "Not currently visible"}
	var tree := tree_info(tile)
	var species := int(tree.get("tree_id", 0))
	if species == 0 or not bool(tree.get("mature", false)) or bool(tree.get("corrupted", false)):
		return {"error": "That tree is not ready to chop"}
	if colony == null or scheduler == null or not is_instance_valid(actor) \
			or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or bool(colony.call("should_seek_food", id)) \
			or str(actor.get("work_kind")) in ["eat", "emergency_forage"] or _combat_orders.has(id):
		return {"error": "This colonist cannot chop right now"}
	var key := "chop:%d,%d" % [tile.x, tile.y]
	var owner := str(scheduler.call("owner_of", key))
	if not owner.is_empty():
		return {"error": "Already chopping this tree" if owner == id else "target already ordered by another colonist"}
	var here: Vector2i = actor.call("world_tile")
	var plan := _plan_adjacent(here, tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {"error": "There is no route to that target"}
	return {"actor_id": id, "tile": tile, "tree_id": species, "key": key, "plan": plan}


func _execute_tree_chop() -> Dictionary:
	var snapshot := _context_target
	_context_target = {}
	var id := str(snapshot.get("offered_chop_actor", ""))
	if id.is_empty() or id != selected_colonist_id():
		return {"ok": false, "error": "action not available"}
	var tile: Vector2i = snapshot.get("tile", Vector2i.ZERO)
	var offer := _tree_chop_offer(tile)
	if offer.has("error"):
		return {"ok": false, "error": offer.error}
	if int(offer.tree_id) != int(snapshot.get("tree_id", 0)):
		return {"ok": false, "error": "That tree is not ready to chop"}
	return _commit_tree_chop_offer(offer, _selected)


func _commit_tree_chop_offer(offer: Dictionary, actor: Object) -> Dictionary:
	var id: String = offer.actor_id
	var tile: Vector2i = offer.tile
	var plan: Dictionary = offer.plan
	var goal: Vector2i = plan.goal
	if not bool(actor.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
			goal, "chop", tile, "", "", MOVE_PATH_BUDGET, "manual")):
		return {"ok": false, "error": "There is no route to that target"}
	# A valid path and unclaimed tree were checked above. Work and reservation
	# are synchronous, so we never take a target from an existing worker.
	_detach_auto(actor, "manual chopping")
	if not _claim_manual(id, str(offer.key)):
		actor.call("stop")
		return {"ok": false, "error": "target already ordered by another colonist"}
	_clear_walk_waypoints(id, false)
	_manual_chop_ticket += 1
	actor.set_meta("manual_chop_ticket", _manual_chop_ticket)
	_record_player_action("chop")
	return {"ok": true}


## A group order chooses one worker, not a second kind of forestry task.
## Inspect at most four nearby idle candidates only when the context is opened.
func _available_group_worker(id: String, actor: Object) -> bool:
	return colony != null and scheduler != null and _can_world_select(actor) \
			and not bool(actor.get("incapacitated")) and not _is_busy(id) \
			and not _manual_claims.has(id) and not _auto_assignments.has(id) \
			and not _walk_waypoints.has(id) and not _active_walk_waypoints.has(id) \
			and tile_state(actor.call("world_tile")) == ExplorationScript.VISIBLE


func _group_workers_by_distance(selection: Array[String], tile: Vector2i) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	for id: String in selection:
		var actor := _colonist_by_id(id)
		if _available_group_worker(id, actor) and not bool(colony.call("should_seek_food", id)):
			var here: Vector2i = actor.call("world_tile")
			candidates.append({"id": id, "distance": here.distance_squared_to(tile)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.id < b.id if a.distance == b.distance else a.distance < b.distance)
	return candidates


func _group_tree_chop_offer(tile: Vector2i) -> Dictionary:
	var selection := selected_colonist_ids()
	if selection.size() < 2:
		return {}
	var candidates := _group_workers_by_distance(selection, tile)
	for index in mini(4, candidates.size()):
		var id: String = candidates[index].id
		var offer := _tree_chop_offer_for(id, _colonist_by_id(id), tile)
		if not offer.has("error"):
			return {"selection": selection, "id": id, "tile": tile, "tree_id": offer.tree_id}
	return {}


func _execute_group_tree_chop() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_group_tree_chop", {})
	_context_target = {}
	var selection := selected_colonist_ids()
	if expected.is_empty() or selection.size() < 2 or selection != expected.selection:
		return {"ok": false, "error": tr("Selected group or its chop order changed. Open the menu again.")}
	var actor := _colonist_by_id(expected.id)
	if not _available_group_worker(expected.id, actor):
		return {"ok": false, "error": tr("Selected group or its chop order changed. Open the menu again.")}
	var live := _tree_chop_offer_for(expected.id, actor, expected.tile)
	if live.has("error") or int(live.tree_id) != int(expected.tree_id):
		return {"ok": false, "error": tr("Selected group or its chop order changed. Open the menu again.")}
	return _commit_tree_chop_offer(live, actor)


func _group_mine_ore_identity(tile: Vector2i) -> int:
	if scheduler == null or tile_state(tile) != ExplorationScript.VISIBLE:
		return 0
	if not str(scheduler.call("owner_of", "mine:%d,%d" % [tile.x, tile.y])).is_empty():
		return 0
	var ore := surface_ore_info(tile)
	return int(ore.get("ore_id", 0)) if int(ore.get("remaining", 0)) > 0 else 0


func _group_mine_offer(tile: Vector2i) -> Dictionary:
	var selection := selected_colonist_ids()
	var ore_id := _group_mine_ore_identity(tile)
	if selection.size() < 2 or ore_id == 0:
		return {}
	var candidates := _group_workers_by_distance(selection, tile)
	for index in mini(4, candidates.size()):
		var id: String = candidates[index].id
		var actor := _colonist_by_id(id)
		if not _valid_shelter_order(actor).is_empty():
			continue
		var from: Vector2i = actor.call("world_tile")
		var plan := _plan_adjacent(from, tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
		if bool(plan.get("ok", false)):
			return {"selection": selection, "id": id, "tile": tile, "ore_id": ore_id}
	return {}


func _execute_group_mine() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_group_mine", {})
	_context_target = {}
	var failure := {"ok": false, "error": tr("Selected group or its mining order changed. Open the menu again.")}
	if expected.is_empty() or selected_colonist_ids() != expected.selection:
		return failure
	var id: String = expected.id
	var tile: Vector2i = expected.tile
	var actor := _colonist_by_id(id)
	if not _available_group_worker(id, actor) or bool(colony.call("should_seek_food", id)) \
			or not _valid_shelter_order(actor).is_empty() \
			or _group_mine_ore_identity(tile) != int(expected.ore_id):
		return failure
	var from: Vector2i = actor.call("world_tile")
	var plan := _plan_adjacent(from, tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)) or not _commit_mine_order(actor, tile, plan):
		return failure
	return {"ok": true}


## Only an explicit current chop for exactly the resident being inspected.
func _cancel_chop_offer(target_id: String) -> Dictionary:
	if target_id.is_empty() or target_id != selected_colonist_id() or selected_colonist_ids().size() != 1 \
			or _selected == null or scheduler == null:
		return {}
	var actor: Object = _selected
	if str(actor.get("work_source")) != "manual" or str(actor.get("work_kind")) != "chop" \
			or not bool(actor.get("has_work_target")):
		return {}
	var tile: Vector2i = actor.get("work_tile")
	var key := "chop:%d,%d" % [tile.x, tile.y]
	var ticket := int(actor.get_meta("manual_chop_ticket", 0))
	if ticket <= 0 or str(_manual_claims.get(target_id, "")) != key \
			or str(scheduler.call("owner_of", key)) != target_id:
		return {}
	return {"actor": target_id, "tile": tile, "key": key, "ticket": ticket}


## Queue only after the player's active manual reservation. The follow-up
## itself is never reserved until the current tree actually produces wood.
func _next_chop_offer(target: Dictionary) -> Dictionary:
	if target.has("error"):
		return {}
	var id: String = target.actor_id
	var active := _cancel_chop_offer(id)
	if active.is_empty() or _manual_next_chop.has(id):
		return {}
	return {"id": id, "current": active.tile, "ticket": active.ticket,
		"next": target.tile, "tree_id": target.tree_id}


func _execute_next_chop() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_next_chop", {})
	_context_target = {}
	if expected.is_empty() or _next_chop_offer(_tree_chop_offer(expected.next)) != expected:
		return {"ok": false, "error": tr("Chop queue changed. Open the menu again.")}
	_manual_next_chop[expected.id] = expected
	show_toast(tr("Queued one more tree for this resident"))
	return {"ok": true, "error": ""}


func _finished_chop_followup(id: String, actor: Object, tile: Vector2i) -> Dictionary:
	var queued: Dictionary = _manual_next_chop.get(id, {})
	var key := "chop:%d,%d" % [tile.x, tile.y]
	if queued.is_empty() or scheduler == null or queued.current != tile \
			or int(actor.get_meta("manual_chop_ticket", 0)) != int(queued.ticket) \
			or str(_manual_claims.get(id, "")) != key or str(scheduler.call("owner_of", key)) != id:
		return {}
	return queued


func _continue_finished_chop(id: String, actor: Object, queued: Dictionary) -> bool:
	if queued.is_empty() or colony == null or bool(colony.call("should_rest", id)):
		return false
	var next := _tree_chop_offer_for(id, actor, queued.next)
	return not next.has("error") and int(next.tree_id) == int(queued.tree_id) \
			and bool(_commit_tree_chop_offer(next, actor).get("ok", false))


func _cancel_chop_at_tree_offer(tile: Vector2i) -> Dictionary:
	if tile_state(tile) != ExplorationScript.VISIBLE or tree_info(tile).is_empty():
		return {}
	var active := _cancel_chop_offer(selected_colonist_id())
	return active if not active.is_empty() and active.tile == tile else {}


func _execute_cancel_chop(from_tree: bool = false) -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_chop", {})
	var target_id := selected_colonist_id() if from_tree else str(_context_target.get("id", ""))
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	_context_target = {}
	var live := _cancel_chop_at_tree_offer(tile) if from_tree else _cancel_chop_offer(target_id)
	return _commit_manual_field_cancel(target_id, expected, live,
		tr("Chop order changed. Open the menu again."), tr("Priority chop canceled."))


## Cancel a single player-issued harvest, never a shared mark or survival action.
func _cancel_personal_berry_harvest_offer(resident: String) -> Dictionary:
	if resident.is_empty() or selected_colonist_ids() != [resident] or not is_instance_valid(_selected) \
			or colony == null or scheduler == null or _combat_orders.has(resident):
		return {}
	var actor: Object = _selected
	if not bool(colony.call("is_alive", resident)) or bool(actor.get("incapacitated")) \
			or tile_state(actor.call("world_tile")) != ExplorationScript.VISIBLE \
			or str(actor.get("work_kind")) != "forage" or str(actor.get("work_source")) != "manual" \
			or not bool(actor.get("has_work_target")):
		return {}
	var tile: Vector2i = actor.get("work_tile")
	var key := _berry_key(tile)
	var ticket := int(actor.get_meta("manual_berry_harvest_ticket", 0))
	if ticket <= 0 or str(_manual_claims.get(resident, "")) != key \
			or str(scheduler.call("owner_of", key)) != resident:
		return {}
	return {"actor": resident, "tile": tile, "key": key, "ticket": ticket}


func _execute_cancel_personal_berry_harvest(from_crop: bool = false) -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_personal_berry_harvest", {})
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	var resident := str(expected.get("actor", "")) if from_crop else str(_context_target.get("id", ""))
	_context_target = {}
	if expected.is_empty() or expected != _cancel_personal_berry_harvest_offer(resident) \
			or (from_crop and (expected.tile != tile or tile_state(tile) != ExplorationScript.VISIBLE)):
		var error := tr("This harvest order changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	_release_manual(resident)
	_selected.call("stop")
	_note(resident, "")
	show_toast(tr("Personal harvest canceled."))
	return {"ok": true, "error": ""}


## Cancel only the selected resident's exact current player-issued mining ticket.
func _cancel_mine_offer(resident: String) -> Dictionary:
	if resident.is_empty() or resident != selected_colonist_id() or selected_colonist_ids() != [resident] \
			or _selected == null or colony == null or scheduler == null or _combat_orders.has(resident) \
			or not bool(colony.call("is_alive", resident)) or bool(_selected.get("incapacitated")):
		return {}
	var actor: Object = _selected
	if str(actor.get("work_source")) != "manual" or str(actor.get("work_kind")) != "mine" \
			or not bool(actor.get("has_work_target")):
		return {}
	var tile: Vector2i = actor.get("work_tile")
	var key := "mine:%d,%d" % [tile.x, tile.y]
	var ticket := int(actor.get_meta("manual_mine_ticket", 0))
	if ticket <= 0 or str(_manual_claims.get(resident, "")) != key \
			or str(scheduler.call("owner_of", key)) != resident:
		return {}
	return {"actor": resident, "key": key, "ticket": ticket}


func _execute_cancel_mine() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_mine", {})
	var resident := str(_context_target.get("id", ""))
	_context_target = {}
	var live := _cancel_mine_offer(resident)
	return _commit_manual_field_cancel(resident, expected, live,
		tr("Mining order changed. Open the menu again."), tr("Mining order canceled. Mined ore kept."))


## Callers keep their action-specific selection, target, ticket and owner checks
## in the live offer. Commit only when it is still exactly what the player saw.
func _commit_manual_field_cancel(resident: String, offered: Dictionary, live: Dictionary,
		changed_message: String, canceled_message: String) -> Dictionary:
	if offered.is_empty() or offered != live:
		show_toast(changed_message)
		return {"ok": false, "error": changed_message}
	_release_manual(resident)
	_selected.call("stop")
	_note(resident, "")
	show_toast(canceled_message)
	return {"ok": true, "error": ""}


## Use the same material, route and per-site claim as automatic construction.
## Querying the menu never reserves or changes a job.
## One selected builder can repair a structure with the material from its
## repair definition. No new fetches or simultaneous repair claims.
func _wall_repair_order_offer(wall: String, id: String, tile: Vector2i) -> Dictionary:
	if _load_failed or colony == null or scheduler == null or id.is_empty() or selected_colonist_ids() != [id] \
			or tile_state(tile) != ExplorationScript.VISIBLE or work_priority_of(id, WorkSettings.JOB_CONSTRUCTION) <= 0:
		return {}
	var record: Dictionary = building_at(tile)
	var wall_kind := str(record.get("type", ""))
	var profile := BuildingTypesScript.repair_profile(wall_kind)
	if str(record.get("id", "")) != wall or profile.is_empty() \
			or not bool(colony.call("is_complete", wall)) or str(scheduler.call("owner_of", "repair:" + wall)) != "" \
			or not _structure_repair_worksite_idle(wall, profile):
		return {}
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) or not bool(colony.call("is_alive", id)) \
			or _is_busy(id) or _auto_assignments.has(id) or _manual_claims.has(id):
		return {}
	var cargo: Dictionary = colony.call("cargo_of", id)
	if str(cargo.get("item_type_id", "")) != str(profile.item) or int(cargo.get("count", 0)) < 1:
		return {}
	var hp := int(colony.call("building_health", wall))
	var full := FrontierRules.structure_max(wall_kind)
	if hp <= 0 or hp >= full:
		return {}
	var gain := mini(full - hp, int(profile.max_hp))
	return {"wall": wall, "actor": id, "tile": tile, "wall_kind": wall_kind, "hp": hp,
		"gain": gain, "cargo_id": str(cargo.get("cargo_id", ""))} if gain > 0 else {}


func _structure_repair_worksite_idle(site: String, profile: Dictionary) -> bool:
	return not bool(profile.get("needs_paused_production", false)) or (
		not production_order_enabled(site) and str(scheduler.call("owner_of", "produce:" + site)).is_empty())


func _wall_repair_sequence_offer(single: Dictionary) -> Dictionary:
	if single.is_empty() or str(single.wall_kind) not in [
			BuildingTypesScript.TYPE_WOOD_WALL, BuildingTypesScript.TYPE_REINFORCED_WALL]:
		return {}
	var actor := _colonist_by_id(str(single.actor))
	if not is_instance_valid(actor) or _visible_threat_near_rest(actor.call("world_tile")) \
			or _visible_threat_near_rest(single.tile):
		return {}
	var profile := BuildingTypesScript.repair_profile(str(single.wall_kind))
	var hp_cap := int(profile.max_hp)
	var missing := FrontierRules.structure_max(str(single.wall_kind)) - int(single.hp)
	var cargo: Dictionary = colony.call("cargo_of", str(single.actor))
	var cap := mini(int(cargo.get("count", 0)), ceili(float(missing) / hp_cap))
	if cap <= 1:
		return {}
	var result := single.duplicate()
	result["repair_logs"] = cap
	return result


func _execute_wall_repair_order(repeat: bool = false) -> Dictionary:
	var offer_key := "offered_repair_wall_repeat" if repeat else "offered_repair_wood_wall"
	var offer: Dictionary = _context_target.get(offer_key, {})
	_context_target = {}
	if offer.is_empty():
		return {"ok": false, "error": tr("Wall repair is no longer available")}
	var fresh := _wall_repair_order_offer(offer.wall, offer.actor, offer.tile)
	if repeat:
		fresh = _wall_repair_sequence_offer(fresh)
	if fresh == offer:
		var id := str(offer.actor)
		var actor := _colonist_by_id(id)
		var tile: Vector2i = offer.tile
		var plan := _plan_adjacent(actor.call("world_tile"), tile, WORK_APPROACH_PROBES, MOVE_PATH_BUDGET)
		if plan.get("ok", false) and _claim_manual(id, "repair:" + str(offer.wall)):
			var approach: Vector2i = plan.goal
			if bool(actor.call("command_work_path", plan.path, ExplorationScript.tile_center_world(approach),
					approach, "repair_wall", tile, offer.wall, "repair_repeat" if repeat else "", MOVE_PATH_BUDGET, "manual")):
				actor.set_meta("wood_wall_repair_cargo", offer.cargo_id)
				actor.set_meta("wall_repair_type", offer.wall_kind)
				actor.set_meta("wood_wall_repair_seconds", 0.0)
				actor.set_meta("repair_logs_left", int(offer.get("repair_logs", 0)))
				return {"ok": true, "error": ""}
			_release_manual(id)
	return {"ok": false, "error": tr("Wall repair is no longer available")}


func _apply_wall_repair_cycle(actor: Node, tile: Vector2i) -> void:
	var id := str(actor.get("stable_id"))
	var wall := str(actor.get("work_building_id"))
	var key := "repair:" + wall
	var cargo_id := str(actor.get_meta("wood_wall_repair_cargo", ""))
	var wall_kind := str(actor.get_meta("wall_repair_type", ""))
	var profile := BuildingTypesScript.repair_profile(wall_kind)
	var recheck_fog := wall_kind == BuildingTypesScript.TYPE_WOOD_DOOR or bool(profile.get("needs_paused_production", false))
	if recheck_fog and fog != null:
		fog.call("refresh_visible")
	var record := building_at(tile)
	if (recheck_fog and tile_state(tile) != ExplorationScript.VISIBLE) \
			or profile.is_empty() or not _structure_repair_worksite_idle(wall, profile) \
			or str(record.get("type", "")) != wall_kind or str(_manual_claims.get(id, "")) != key or str(scheduler.call("owner_of", key)) != id \
			or str(building_at(tile).get("id", "")) != wall or not _is_adjacent_to(actor.call("world_tile"), tile) \
			or cargo_id.is_empty() or str(colony.call("cargo_id_of", id)) != cargo_id:
		_fail_work_target(actor, "Wall repair is no longer available", false)
		_release_manual(id)
		return
	var repeat := str(actor.get("work_tech")) == "repair_repeat"
	if repeat and (_visible_threat_near_rest(actor.call("world_tile")) or _visible_threat_near_rest(tile)):
		_fail_work_target(actor, tr("Repair stopped: a threat is nearby"), false)
		_release_manual(id)
		return
	var spent := float(actor.get_meta("wood_wall_repair_seconds", 0.0)) + float(actor.get("work_period"))
	actor.set_meta("wood_wall_repair_seconds", spent)
	if spent + ColonyStateScript.PROGRESS_EPSILON < float(profile.seconds):
		return
	var restored := int(colony.call("repair_wall_from_cargo", wall, id, cargo_id, wall_kind))
	if restored > 0:
		_sync_cargo_visuals()
		if repeat:
			var left := int(actor.get_meta("repair_logs_left", 0)) - 1
			actor.set_meta("repair_logs_left", left)
			if left > 0 and str(colony.call("cargo_id_of", id)) == cargo_id \
					and int(colony.call("building_health", wall)) < FrontierRules.structure_max(wall_kind):
				actor.set_meta("wood_wall_repair_seconds", 0.0)
				return
		actor.call("cancel_work")
	else:
		_fail_work_target(actor, "Wall repair is no longer available", false)
	_release_manual(id)


func _prioritize_build_offer(site: String) -> Dictionary:
	var actor_id := selected_colonist_id()
	if actor_id.is_empty() or selected_colonist_ids().size() != 1 or _selected == null:
		return {"error": tr("Select one colonist to build")}
	if colony == null or scheduler == null:
		return {"error": tr("action not available")}
	var record: Dictionary = colony.call("get_building", site)
	if record.is_empty() or not _building_visible(record) or is_building_complete(site):
		return {"error": tr("action not available")}
	if not is_building_supplied(site):
		return {"error": tr("Deliver all materials before prioritizing construction")}
	if bool(_selected.get("incapacitated")) or not bool(colony.call("is_alive", actor_id)) 			or bool(colony.call("should_seek_food", actor_id)) 			or str(_selected.get("work_kind")) in ["eat", "emergency_forage"] 			or _combat_orders.has(actor_id) or work_priority_of(actor_id, WorkSettings.JOB_CONSTRUCTION) <= 0:
		return {"error": tr("This colonist cannot build right now")}
	var key := "build:" + site
	var owner := str(scheduler.call("owner_of", key))
	if not owner.is_empty() and str(_manual_claims.get(owner, "")) == key:
		return {"error": tr("Construction is already prioritized here")}
	var tile: Vector2i = colony.call("building_interact_tile", site)
	var from: Vector2i = _selected.call("world_tile")
	var plan := _plan_adjacent(from, tile, WORK_APPROACH_PROBES,
		WORK_PATH_BUDGET, {}, _site_footprint(site))
	if not bool(plan.get("ok", false)):
		return {"error": tr("There is no route to that target")}
	return {"actor_id": actor_id, "key": key, "tile": tile, "plan": plan}


func _execute_prioritize_build() -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_prioritize_build", {})
	_context_target = {}
	var site := str(offer.get("building_id", ""))
	if site.is_empty() or str(offer.get("actor_id", "")) != selected_colonist_id():
		return {"ok": false, "error": tr("action not available")}
	var live := _prioritize_build_offer(site)
	if live.has("error"):
		return {"ok": false, "error": live.error}
	var plan: Dictionary = live.plan
	var goal: Vector2i = plan.goal
	var actor: Object = _selected
	if not bool(actor.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
			goal, "build", live.tile, site, "", WORK_PATH_BUDGET, "manual")):
		return {"ok": false, "error": tr("There is no route to that target")}
	_detach_auto(actor, "manual construction")
	if not _claim_manual(live.actor_id, live.key):
		actor.call("stop")
		return {"ok": false, "error": tr("action not available")}
	_clear_walk_waypoints(live.actor_id, false)
	_manual_build_ticket += 1
	actor.set_meta("manual_build_ticket", _manual_build_ticket)
	return {"ok": true, "error": ""}


## Release the exact named construction intent, never the blueprint or a shared job.
func _cancel_named_build_offer(site: String) -> Dictionary:
	var id := selected_colonist_id()
	if site.is_empty() or id.is_empty() or selected_colonist_ids().size() != 1 \
			or _selected == null or colony == null or scheduler == null:
		return {}
	var actor: Object = _selected
	if str(actor.get("work_source")) != "manual" or str(actor.get("work_kind")) != "build" \
			or not bool(actor.get("has_work_target")) or str(actor.get("work_building_id")) != site:
		return {}
	var record: Dictionary = colony.call("get_building", site)
	if record.is_empty() or not _building_visible(record) or is_building_complete(site):
		return {}
	var key := "build:" + site
	var ticket := int(actor.get_meta("manual_build_ticket", 0))
	if ticket <= 0 or str(_manual_claims.get(id, "")) != key or str(scheduler.call("owner_of", key)) != id:
		return {}
	return {"actor": id, "site": site, "ticket": ticket}


func _execute_cancel_named_build() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_named_build", {})
	_context_target = {}
	var live := _cancel_named_build_offer(str(expected.get("site", "")))
	if expected.is_empty() or expected != live:
		var error := tr("Construction order changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	_release_manual(live.actor)
	_selected.call("stop")
	_note(live.actor, "")
	show_toast(tr("Construction order canceled. Blueprint unchanged."))
	return {"ok": true, "error": ""}


## Radius-three ripe designation is a bounded convenience, not a new job type.
## _forage_info defaults to wild berries and rejects unseen or corrupted cells.
func _nearby_ripe_berry_marks(anchor: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if _load_failed or work_settings == null or not bool(_forage_info(anchor).get("mature", false)):
		return cells
	const RADIUS := 3
	for y in range(-RADIUS, RADIUS + 1):
		for x in range(-RADIUS, RADIUS + 1):
			var offset := Vector2i(x, y)
			if offset.length_squared() > RADIUS * RADIUS:
				continue
			var tile := anchor + offset
			if not work_settings.berry_marks.has(tile) and bool(_forage_info(tile).get("mature", false)):
				cells.append(tile)
	return cells


func _execute_mark_nearby_ripe_berries() -> Dictionary:
	var offered: Array = _context_target.get("offered_nearby_ripe_berries", [])
	var anchor: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	_context_target = {}
	var live := _nearby_ripe_berry_marks(anchor)
	if live.size() < 2 or live != offered:
		return {"ok": false, "error": tr("Nearby harvest changed. Open the menu again.")}
	for tile: Vector2i in live:
		work_settings.berry_marks[tile] = true
	work_settings.modified = true
	_berry_overlay.queue_redraw()
	show_toast(tr("Marked %d nearby ripe berry bushes") % live.size())
	return {"ok": true, "error": ""}


## Pure query: builds action descriptors without claiming a target, moving a
## colonist, changing a reservation or touching ChunkData/ColonyState.
## First manual hunt: use a real visible animal and the same approach,
## replacement and reservation behavior as other named field work.
## Current sight comes before any live wildlife lookup. A remembered icon is
## not an observation target and no visible neighbour can reveal a hidden one.
func _visible_observation_id(tile: Vector2i) -> String:
	if tile_state(tile) != ExplorationScript.VISIBLE:
		return ""
	var painted: String = rendered_fauna_kind(tile)
	if painted == "none" or painted == "unknown" or painted.begins_with("dim_"):
		return ""
	return str(fauna_info(tile).get("id", ""))


func _wildlife_observation_offer(tile: Vector2i) -> Dictionary:
	if _camera == null or _load_failed or _actor_location_plan != null or _actor_location_restore_failed \
			or _world_map_open() or (architect != null and bool(architect.call("active"))):
		return {}
	var id: String = _visible_observation_id(tile)
	if id.is_empty():
		return {}
	return {"id": id, "tile": tile, "stopping": id == _observed_wildlife_id}


func _clear_wildlife_observation() -> void:
	_observed_wildlife_id = ""
	_observed_wildlife_tile = Vector2i.ZERO
	_wildlife_observation_dirty = false


func _execute_wildlife_observation() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_wildlife_observation", {})
	_context_target = {}
	if offered.is_empty() or offered != _wildlife_observation_offer(offered.tile):
		return {"ok": false, "error": tr("Wild animal is no longer visible.")}
	if bool(offered.stopping):
		_clear_wildlife_observation()
	else:
		_camera_follow = false
		_observed_wildlife_id = str(offered.id)
		_observed_wildlife_tile = offered.tile
		_wildlife_observation_dirty = false
		_set_camera_center(ExplorationScript.tile_center_world(_observed_wildlife_tile))
	return {"ok": true, "error": ""}


## Called only after the existing ecology update or a changed visible set, and
## only when explicitly enabled. Limit reacquisition to this one-step box.
func _refresh_wildlife_observation() -> void:
	_wildlife_observation_dirty = false
	if _visible_observation_id(_observed_wildlife_tile) == _observed_wildlife_id:
		return
	for dy: int in range(-1, 2):
		for dx: int in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var nearby: Vector2i = _observed_wildlife_tile + Vector2i(dx, dy)
			if _visible_observation_id(nearby) == _observed_wildlife_id:
				_observed_wildlife_tile = nearby
				_set_camera_center(ExplorationScript.tile_center_world(nearby))
				return
	_clear_wildlife_observation()
	show_toast(tr("Wild animal is no longer visible."))


func _wildlife_door_offer(tile: Vector2i, existing: Dictionary = {}) -> Dictionary:
	if colony == null or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var building: Dictionary = existing if not existing.is_empty() else building_at(tile)
	var id: String = str(building.get("id", ""))
	if id.is_empty() or not BuildingTypesScript.is_door(str(building.get("type", ""))) \
			or str(building.get("state", "")) != ColonyStateScript.STATE_COMPLETE:
		return {}
	return {"id": id, "tile": tile, "owner": colony.get_instance_id(),
		"open": bool(building.get("wildlife_door_open", false))}


func _execute_wildlife_door_passage() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_wildlife_door", {})
	_context_target = {}
	if offered.is_empty() or offered != _wildlife_door_offer(offered.tile):
		return {"ok": false, "error": tr("Door passage changed. Open the menu again.")}
	var ok: bool = bool(colony.call("set_wildlife_door_open", str(offered.id), not bool(offered.open)))
	return {"ok": ok, "error": "" if ok else tr("Door passage changed. Open the menu again.")}


func _wild_hunt_offer(tile: Vector2i) -> Dictionary:
	var resident := selected_colonist_id()
	if resident.is_empty() or selected_colonist_ids().size() != 1 \
			or _selected == null or colony == null or scheduler == null \
			or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	if not bool(colony.call("is_alive", resident)) or bool(_selected.get("incapacitated")) \
			or bool(colony.call("should_seek_food", resident)) or _combat_orders.has(resident) \
			or str(_selected.get("work_kind")) in ["eat", "emergency_forage"]:
		return {}
	var animal := fauna_info(tile)
	if not bool(animal.get("mature", false)) or FaunaTypesScript.hunt_drop(int(animal.get("species", 0))).is_empty():
		return {}
	var animal_id := str(animal.get("id", ""))
	if animal_id.is_empty():
		return {}
	var key := "hunt:" + animal_id
	if not str(scheduler.call("owner_of", key)).is_empty():
		return {}
	var origin: Vector2i = _selected.call("world_tile")
	var plan := _plan_adjacent(origin, tile, WORK_APPROACH_PROBES, WORK_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {}
	return {"actor": resident, "animal": animal_id, "tile": tile, "key": key, "plan": plan}


func _execute_wild_hunt() -> Dictionary:
	var shown: Dictionary = _context_target.get("offered_hunt_wildlife", {})
	_context_target = {}
	if shown.is_empty():
		return {"ok": false, "error": tr("Hunt target changed")}
	var latest := _wild_hunt_offer(shown.tile)
	if latest.is_empty() or latest.actor != shown.actor or latest.animal != shown.animal:
		return {"ok": false, "error": tr("Hunt target changed")}
	var plan: Dictionary = latest.plan
	var goal: Vector2i = plan.goal
	var actor: Object = _selected
	var path: Array = plan.path
	if path.is_empty() and actor.call("world_tile") == goal:
		path = [goal]
	if not bool(actor.call("command_work_path", path, ExplorationScript.tile_center_world(goal),
			goal, "hunt", latest.tile, "", "", WORK_PATH_BUDGET, "manual")):
		return {"ok": false, "error": tr("Hunt target changed")}
	_detach_auto(actor, "manual hunt")
	if not _claim_manual(latest.actor, latest.key):
		actor.call("stop")
		return {"ok": false, "error": tr("Hunt target changed")}
	_manual_hunt_ticket += 1
	actor.set_meta("manual_hunt_ticket", _manual_hunt_ticket)
	_clear_walk_waypoints(latest.actor, false)
	return {"ok": true, "error": ""}


## The resident and its local order are sufficient to cancel. Never query
## where the prey went or what is behind the fog.
func _cancel_hunt_offer(resident: String) -> Dictionary:
	if resident.is_empty() or selected_colonist_ids() != [resident] or not is_instance_valid(_selected) \
			or colony == null or scheduler == null or _combat_orders.has(resident):
		return {}
	var actor: Object = _selected
	if not bool(colony.call("is_alive", resident)) or bool(actor.get("incapacitated")) \
			or tile_state(actor.call("world_tile")) != ExplorationScript.VISIBLE \
			or str(actor.get("work_kind")) != "hunt" or str(actor.get("work_source")) != "manual" \
			or not bool(actor.get("has_work_target")):
		return {}
	var key: String = str(_manual_claims.get(resident, ""))
	var ticket: int = int(actor.get_meta("manual_hunt_ticket", 0))
	if ticket <= 0 or not key.begins_with("hunt:") or str(scheduler.call("owner_of", key)) != resident:
		return {}
	return {"actor": resident, "key": key, "ticket": ticket}


func _cancel_hunt_at_prey_offer(tile: Vector2i) -> Dictionary:
	if tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var order := _cancel_hunt_offer(selected_colonist_id())
	if order.is_empty():
		return {}
	var prey := fauna_info(tile)
	var animal := str(prey.get("id", ""))
	return order if not animal.is_empty() and order.key == "hunt:" + animal else {}


func _execute_cancel_hunt(from_prey: bool = false) -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_hunt", {})
	var resident: String = str(expected.get("actor", "")) if from_prey else str(_context_target.get("id", ""))
	var latest := _cancel_hunt_at_prey_offer(_context_target.get("tile", Vector2i.ZERO)) if from_prey else _cancel_hunt_offer(resident)
	_context_target = {}
	return _commit_manual_field_cancel(resident, expected, latest,
		tr("Hunt order changed. Open the menu again."), tr("Hunt canceled."))


func _drive_wildlife_offer(tile: Vector2i) -> Dictionary:
	var resident: String = selected_colonist_id()
	if resident.is_empty() or selected_colonist_ids() != [resident] or not is_instance_valid(_selected) \
			or colony == null or scheduler == null or _streamer == null or _combat_orders.has(resident):
		return {}
	var actor: Object = _selected
	if not bool(colony.call("is_alive", resident)) or bool(actor.get("incapacitated")) \
			or bool(actor.get("has_move_target")) or bool(actor.get("has_work_target")) or bool(actor.get("is_resting")):
		return {}
	var here: Vector2i = actor.call("world_tile")
	if not _is_adjacent_to(here, tile) or tile_state(here) != ExplorationScript.VISIBLE:
		return {}
	var id: String = _visible_observation_id(tile)
	if id.is_empty() or not str(scheduler.call("owner_of", "hunt:" + id)).is_empty():
		return {}
	return {"id": id, "tile": tile, "resident": resident, "here": here, "owner": colony.get_instance_id()}


func _execute_drive_wildlife() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_drive_wildlife", {})
	_context_target = {}
	var error: String = tr("That animal or resident moved. Open the menu again.")
	if offered.is_empty() or offered != _drive_wildlife_offer(offered.tile):
		return {"ok": false, "error": error}
	if is_simulation_paused():
		return {"ok": false, "error": tr("Resume before driving away wildlife.")}
	var result: String = _step_visible_wildlife_away(offered.tile, str(offered.id), offered.here)
	match result:
		"moved":
			return {"ok": true, "error": ""}
		"breeding":
			error = tr("This animal will not leave its breeding site.")
		"blocked":
			error = tr("No safe space to drive this animal away.")
	return {"ok": false, "error": error}


## One bounded movement used by an explicit drive action and by contact with a
## visible moving threat. The existing ecology step is the only position writer.
func _step_visible_wildlife_away(tile: Vector2i, id: String, threat: Vector2i) -> String:
	var away: Vector2i = tile - threat
	var offsets: Array[Vector2i] = []
	if away.x != 0:
		offsets.append(Vector2i(signi(away.x), 0))
	if away.y != 0:
		offsets.append(Vector2i(0, signi(away.y)))
	for step: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if not offsets.has(step):
			offsets.append(step)
	var candidates: Array[Vector2i] = []
	for step: Vector2i in offsets:
		var dest: Vector2i = tile + step
		if (dest - threat).length_squared() > away.length_squared() and tile_state(dest) == ExplorationScript.VISIBLE \
				and not is_instance_valid(_colonist_on_tile(dest)):
			candidates.append(dest)
	var result: String = str(_streamer.call("drive_wildlife_step", tile, id, candidates, simulation_time()))
	if result == "moved" and _observed_wildlife_id == id:
		_wildlife_observation_dirty = true
	return result


## A successful hostile step can alarm at most one newly contacted animal.
## This is not a fear-radius scan: test the entered cell and its four cardinal
## neighbours once. Ignore ongoing contact, hidden cells and assigned hunts.
func on_frontier_threat_step(previous: Vector2i, current: Vector2i) -> void:
	var length: int = (current - previous).length_squared()
	if _load_failed or _streamer == null or scheduler == null or length < 1 or length > 2 \
			or not monster_is_visible(current):
		return
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var contact: Vector2i = current + offset
		var before: Vector2i = contact - previous
		if offset != Vector2i.ZERO and absi(before.x) + absi(before.y) <= 1:
			continue
		var id: String = _visible_observation_id(contact)
		if id.is_empty() or not str(scheduler.call("owner_of", "hunt:" + id)).is_empty():
			continue
		if _step_visible_wildlife_away(contact, id, current) == "moved":
			return

## Classify the already resolved pointer hit. This is not an action authority:
## each menu offer and execution still calls its existing soil/stock/ticket checks.
func _farm_target_from_hit(hit: Dictionary, tile: Vector2i) -> Dictionary:
	var marked: bool = work_settings != null and work_settings.farm_marks.has(tile)
	match str(hit.get("kind", "tile")):
		"tile":
			return {"field": true, "seed_trip": marked, "sow": true, "ground": true}
		"plant":
			return {"field": true, "harvest": true, "plant": true}
		"item":
			return {"field": true, "seed_trip": marked, "sow": marked,
				"harvest": marked, "loose_cover": true}
		"colonist":
			# Do not expose an adjacent square through the sprite's forgiving apron.
			var point: Variant = hit.get("world_pos")
			var exact_marked_tile := marked and bool(hit.get("visible", false)) and point is Vector2 \
				and ExplorationScript.world_pos_to_tile(point) == tile
			return {"seed_trip": exact_marked_tile, "sow": exact_marked_tile}
		_:
			return {}


func _append_named_workshop_actions(actions: Array, notes: Array, building_id: String, tile: Vector2i, actor_id: String) -> void:
	var recipe: String = colony.production_recipe_of(building_id)
	var production_worker_name := _production_resident_name(actor_id)
	var cancel_plank := _named_plank_cancel_offer(building_id, tile)
	if not cancel_plank.is_empty():
		actions.append({"id": "cancel_selected_shared_plank", "offer": cancel_plank,
			"label": tr("Cancel this resident's plank task")})
	var plank := _named_plank_order(building_id, actor_id, tile)
	if not plank.is_empty():
		if _named_plank_trip(plank).is_empty():
			notes.append(tr("No reachable visible logs for this plank"))
		else:
			actions.append({"id": "selected_shared_plank",
				"label": tr("Assign next existing plank to %s") % production_worker_name, "offer": plank})
	var fresh_plank := _named_plank_order(building_id, actor_id, tile, true)
	if not fresh_plank.is_empty() and not _named_plank_trip(fresh_plank).is_empty():
		actions.append({"id": "start_selected_single_plank", "offer": fresh_plank,
			"label": tr("Make one plank with %s") % production_worker_name})
	var cancel_iron := _named_plank_cancel_offer(building_id, tile, "named_iron_ticket")
	if not cancel_iron.is_empty():
		var label := tr("Cancel personal iron task and pause this order") if bool(cancel_iron.get("fresh_single", false)) \
			else tr("Cancel this resident's iron task")
		if str(cancel_iron.get("recipe", "")) == RecipeTypesScript.RECIPE_COPPER_INGOT:
			label = tr("Cancel this resident's copper task")
		actions.append({"id": "cancel_selected_shared_iron", "offer": cancel_iron, "label": label})
	var fresh_iron := not production_order_enabled(building_id)
	var iron := _named_iron_order(building_id, actor_id, tile, fresh_iron)
	if not iron.is_empty() and not _named_iron_trip(iron).is_empty():
		var worker: Dictionary = colony.call("population_member", actor_id)
		var worker_name := str(worker.get("name", actor_id))
		if worker_name.strip_edges().is_empty():
			worker_name = actor_id
		actions.append({"id": "start_selected_single_iron" if fresh_iron else "selected_shared_iron", "offer": iron,
			"label": (tr("Smelt one iron ingot with %s") if fresh_iron else tr("Assign next existing iron ingot to %s")) % worker_name})
	if recipe == RecipeTypesScript.RECIPE_COPPER_INGOT:
		var copper := _named_iron_order(building_id, actor_id, tile, false, RecipeTypesScript.RECIPE_COPPER_INGOT)
		if not copper.is_empty() and not _named_iron_trip(copper).is_empty():
			actions.append({"id": "selected_shared_copper", "offer": copper,
				"label": tr("Assign next existing copper ingot to %s") % production_worker_name})
	var authored_batch := _named_authored_batch_offer(building_id, actor_id, tile)
	if not authored_batch.is_empty() and not _named_authored_batch_trip(authored_batch).is_empty():
		var exact_output := RecipeTypesScript.output_item(str(authored_batch.recipe))
		actions.append({"id": "selected_authored_batch", "offer": authored_batch,
			"label": tr("Assign next batch of %s to %s") % [
				PlayerTextScript.item_name(exact_output), production_worker_name]})


func _append_bill_actions(actions: Array, notes: Array, building_id: String, tile: Vector2i) -> void:
	var recipe: String = colony.production_recipe_of(building_id)
	var type_id := str(colony.get_building(building_id).type)
	var left: int = colony.production_remaining(building_id)
	var using_alternate := RecipeTypesScript.is_alternate_for(recipe, type_id)
	var reserve := bool(colony.meal_reserve(building_id))
	var plank_reserve := _plank_reserve_action(building_id, tile)
	for alternate: String in RecipeTypesScript.alternatives_for(type_id):
		if _alternate_batch_available(building_id, tile, alternate):
			actions.append({"id": "alternate_recipe:" + alternate, "building_id": building_id,
				"label": tr("%s: %d × %s to %d × %s") % [
					tr(RecipeTypesScript.alternative_name(alternate)),
					RecipeTypesScript.input_count(alternate),
					PlayerTextScript.item_name(RecipeTypesScript.input_item(alternate)),
					RecipeTypesScript.output_count(alternate),
					PlayerTextScript.item_name(RecipeTypesScript.output_item(alternate)),
				]})
			actions.append({"id": "alternate_recipe_4:" + alternate, "building_id": building_id,
				"label": tr("Queue 4 batches of %s") % tr(RecipeTypesScript.alternative_name(alternate))})
	if plank_reserve == "plank_reserve_start":
		actions.append({"id": plank_reserve, "building_id": building_id,
			"label": tr("Maintain a stock of at least four planks")})
	elif plank_reserve == "plank_reserve_stop":
		var current_target: int = colony.call("plank_reserve_target", building_id)
		for value: int in ColonyStateScript.PLANK_RESERVE_TARGETS:
			if value != current_target:
				actions.append({"id": "plank_reserve_change", "building_id": building_id,
					"old_target": current_target, "target_count": value,
					"label": tr("Change plank reserve target to %d") % value})
		notes.append(tr("Plank reserve target: %d") % current_target)
		actions.append({"id": plank_reserve, "building_id": building_id,
			"label": tr("Stop maintaining plank reserve")})
		var reserve_note := _shared_production_reserve_block(building_id)
		if not reserve_note.is_empty():
			notes.append(reserve_note)
	if type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE and recipe == RecipeTypesScript.RECIPE_BERRY_MEAL:
		if not reserve:
			actions.append({"id": "production_reserve_two", "label": tr("Maintain two cooked meals"), "building_id": building_id})
	if type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE and _selected_meal_at(building_id).is_empty():
		if bool(colony.call("can_change_meal_reserve_recipe", building_id, RecipeTypesScript.RECIPE_MEAT_MEAL)):
			actions.append({"id": "production_reserve_meat", "label": tr("Maintain two cooked meals from meat"), "building_id": building_id})
		if reserve and recipe == RecipeTypesScript.RECIPE_MEAT_MEAL \
				and bool(colony.call("can_change_meal_reserve_recipe", building_id, RecipeTypesScript.RECIPE_BERRY_MEAL)):
			actions.append({"id": "production_stop_meat_reserve", "label": tr("Stop maintaining the meat meal reserve"), "building_id": building_id})
	if production_order_enabled(building_id):
		actions.append({"id": "production_toggle",
			"label": "Pause production order", "intent": "pause", "building_id": building_id})
	else:
		actions.append({"id": "production_toggle",
			"label": tr("Resume plank reserve") if plank_reserve == "plank_reserve_stop" else \
				(tr("Resume meal reserve") if reserve else ("Resume batch" if left > 0 else "Produce continuously")),
			"intent": "resume_batch" if left > 0 else "continuous", "building_id": building_id})
	var last_batch := _finish_current_alternate_offer(building_id, tile)
	if not last_batch.is_empty():
		actions.append({"id": "finish_current_alternate", "offer": last_batch,
			"label": tr("Finish current batch, then stop")})
	var discard := _paused_batch_discard_offer(building_id, tile)
	if not discard.is_empty():
		actions.append({"id": "discard_paused_batch", "offer": discard,
			"label": tr("Discard paused batch and partial work")})
	if left > 0 and not using_alternate:
		actions.append({"id": "production_continuous", "label": "Produce continuously", "building_id": building_id, "limit": 0})
	for quantity in ([] if using_alternate else [1, 4]):
		var label: String = "Make 1 plank" if quantity == 1 else "Make 4 planks"
		match recipe:
			RecipeTypesScript.RECIPE_PLANK:
				pass
			RecipeTypesScript.RECIPE_BERRY_MEAL:
				label = "Cook 1 meal" if quantity == 1 else "Cook 4 meals"
			RecipeTypesScript.RECIPE_IRON_INGOT:
				label = "Smelt 1 iron ingot" if quantity == 1 else "Smelt 4 iron ingots"
			_:
				label = "%d × %s" % [quantity * RecipeTypesScript.output_count(recipe),
					PlayerTextScript.item_name(RecipeTypesScript.output_item(recipe))]
		actions.append({"id": "production_%d" % quantity, "label": label,
			"building_id": building_id, "limit": quantity})


func _append_farm_pause_actions(actions: Array, tile: Vector2i) -> void:
	var paused: bool = work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_SOW)
	var label := tr("Resume automatic planting on this square") if paused \
		else tr("Pause automatic planting on this square")
	actions.append({"id": "farm_pause_tile", "label": label, "offer": {"was_paused": paused}})
	var harvest_paused: bool = work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_HARVEST)
	var harvest_label := tr("Resume automatic harvest on this square") if harvest_paused \
		else tr("Pause automatic harvest on this square")
	actions.append({"id": "farm_pause_harvest_tile", "label": harvest_label,
		"offer": {"was_paused": harvest_paused}})


func _append_blueprint_dispatch_action(actions: Array, notes: Array, dispatch: Dictionary) -> void:
	if not dispatch.is_empty():
		actions.append({"id": "toggle_blueprint_auto_dispatch", "offer": dispatch,
			"label": tr("Resume new automatic jobs here") if bool(dispatch.paused) \
				else tr("Pause new automatic jobs here")})
		if bool(dispatch.paused):
			notes.append(tr("New automatic jobs paused. Existing and manual jobs can finish."))


func _managed_storage(id: String, tile: Vector2i) -> bool:
	return colony != null and not id.is_empty() and tile_state(tile) != ExplorationScript.UNEXPLORED \
		and WorkshopOrders.registered_at(colony, id, tile) and colony.is_complete(id) and colony.is_storage_building(id)


func _known_storage(id: String, tile: Vector2i) -> Dictionary:
	var record: Dictionary = colony.get_building(id)
	return {"kind": "building", "id": id, "tile": tile, "type": record.type,
		"state": record.state, "visible": false, "managed_storage": true, "storage": storage_report(id)[0]}


func _append_storage_policy_actions(actions: Array, notes: Array, building_id: String, building: Dictionary) -> void:
	if str(building.get("type", "")) == BuildingTypesScript.TYPE_WOOD_FOOD_BIN and is_building_complete(building_id):
		var paused := bool(colony.call("pantry_intake_paused", building_id))
		actions.append({"id": "pantry_resume_intake" if paused else "pantry_pause_intake",
			"label": tr("Resume food intake here") if paused else tr("Pause food intake here"),
			"building_id": building_id})
		if paused:
			notes.append(tr("Food intake paused. Existing food can still be taken."))
		else:
			var meals_only := bool(colony.call("pantry_meals_only", building_id))
			actions.append({"id": "pantry_mixed" if meals_only else "pantry_meals_only",
				"label": tr("Allow automatic berries and meals") if meals_only else tr("Only haul cooked meals here"),
				"building_id": building_id})
			if meals_only:
				notes.append(tr("Mixed pantry needed to auto-store berries. Existing food can still be used."))
	if _is_builtin_wood_storage(building) and is_building_complete(building_id):
		var intake := str(colony.call("wood_intake_mode", building_id))
		var labels := {"both": "Accept logs and planks", "logs": "Accept only logs", "planks": "Accept only planks"}
		notes.append(tr("Wood intake: %s. Existing stock stays.") % tr(str(labels[intake])))
		for mode: String in ["both", "logs", "planks"]:
			if mode != intake:
				actions.append({"id": "wood_intake_" + mode, "label": str(labels[mode]),
					"building_id": building_id, "previous_intake": intake, "intake": mode})


func context_actions_for_target(target: Dictionary) -> Dictionary:
	var actions: Array = []
	var notes: Array = []
	var tile: Vector2i = target.get("tile", Vector2i.ZERO)
	var kind: String = str(target.get("kind", "tile"))
	if _outside_world(tile):
		return {"target": target.duplicate(true), "actions": actions,
			"notes": [WORLD_EDGE_HINT]}
	if kind == "building" and colony != null:
		var site := str(target.get("id", ""))
		if not site.is_empty() and not WorkshopOrders.registered_at(colony, site, tile):
			return {"target": target.duplicate(true), "actions": actions, "notes": notes}
		var dispatch := _blueprint_auto_dispatch_offer(target)
		if not dispatch.is_empty() and (not bool(target.get("visible", false)) or not _building_visible(colony.get_building(site))):
			_append_blueprint_dispatch_action(actions, notes, dispatch)
			var refund := _blueprint_refund(site)
			actions.append({"id": "demolish", "building_id": site,
				"label": tr("Cancel blueprint (no delivered materials)") if refund.is_empty() \
					else tr("Cancel blueprint (return delivered materials)"), "refund_offer": refund})
			return {"target": _known_blueprint_policy(site, tile, dispatch), "actions": actions, "notes": notes}
		if _managed_storage(site, tile) and (not bool(target.get("visible", false)) or not _building_visible(colony.get_building(site))):
			_append_storage_policy_actions(actions, notes, site, colony.get_building(site))
			return {"target": _known_storage(site, tile), "actions": actions, "notes": notes}
		if _managed_workshop(site, tile) and (not bool(target.get("visible", false)) \
				or not _building_visible(colony.get_building(site))):
			_append_named_workshop_actions(actions, notes, site, tile, selected_colonist_id())
			_append_bill_actions(actions, notes, site, tile)
			return {"target": target.duplicate(true), "actions": actions, "notes": notes}
	if kind in ["tile", "plant", "item"] and tile_state(tile) == ExplorationScript.EXPLORED and _farm_pause_available(tile):
		_append_farm_pause_actions(actions, tile)
		return {"target": _known_farm_policy(tile), "actions": actions, "notes": notes}
	if not bool(target.get("visible", false)):
		notes.append("out of sight")
		# Distinguish only the player's map memory; don't inspect hidden terrain.
		var sight_state := tile_state(tile)
		if sight_state == ExplorationScript.UNEXPLORED:
			notes.append("Map: unexplored")
		elif sight_state == ExplorationScript.EXPLORED:
			notes.append("Map: explored earlier")
		var scout_id := selected_colonist_id()
		if not scout_id.is_empty() and colony != null and bool(colony.call("is_alive", scout_id)):
			if _can_offer_explore(tile, scout_id):
				actions.append({"id": "explore_frontier", "label": "Explore toward here"})
				notes.append("Choose Explore to approach the visible edge")
			else:
				notes.append("Esc, then right-click visible open ground to scout closer")
		return {"target": target.duplicate(true), "actions": actions, "notes": notes}

	var actor_id: String = selected_colonist_id()
	if kind in ["tile", "item", "ore"]:
		var drill_plan := _deep_drill_deposit_offer(tile)
		if not drill_plan.is_empty():
			actions.append({"id": "plan_drill_at_deposit", "offer": drill_plan,
				"label": tr("Preview a deep drill at this deposit")})
	if kind not in ["colonist", "building", "monster"]:
		var hunt := _wild_hunt_offer(tile)
		if not hunt.is_empty():
			actions.append({"id": "hunt_wildlife", "offer": hunt, "label": tr("Hunt this wild animal")})
		else:
			var cancel_at_prey := _cancel_hunt_at_prey_offer(tile)
			if not cancel_at_prey.is_empty():
				actions.append({"id": "cancel_hunt_at_prey", "label": tr("Cancel this hunt"), "order": cancel_at_prey})
		var observe: Dictionary = _wildlife_observation_offer(tile)
		if not observe.is_empty():
			var label: String = tr("Stop observing this animal") if bool(observe.stopping) else tr("Observe this animal")
			actions.append({"id": "wildlife_observation", "offer": observe, "label": label})
	if kind not in ["colonist", "monster"]:
		var drive: Dictionary = _drive_wildlife_offer(tile)
		if not drive.is_empty():
			actions.append({"id": "drive_wildlife", "offer": drive, "label": tr("Drive this animal away")})
	if kind in ["tile", "item", "plant"]:
		var stockpile_mode := _wood_stockpile_mode_offer(tile)
		if not stockpile_mode.is_empty():
			var title := tr("Allow ordinary stockpile goods") if bool(stockpile_mode.wood_only) \
				else tr("Reserve this stockpile square for logs")
			actions.append({"id": "toggle_wood_stockpile_mode", "offer": stockpile_mode, "label": title})
	if kind in ["tile", "colonist"]:
		var timed_guard := _local_guard_offer(tile)
		if not timed_guard.is_empty():
			actions.append({"id": "guard_until_clear", "offer": timed_guard,
				"label": tr("Guard here until the nearby threat clears")})
	if kind == "tile" and _can_convert_stockpile_to_farm(tile):
		actions.append({"id": "stockpile_to_farm", "label": tr("Convert empty storage square to berry field")})
	if kind == "colonist":
		var resident := str(target.get("id", ""))
		var duty := _automatic_duty_offer(resident)
		if not duty.is_empty():
			var duty_label := tr("Return to automatic work") if bool(duty.off_duty) \
				else tr("Finish this job, then go off duty")
			actions.append({"id": "toggle_automatic_duty", "label": duty_label, "offer": duty})
		var shelter_end := _shelter_release_offer(resident)
		if not shelter_end.is_empty():
			actions.append({"id": "release_shelter", "offer": shelter_end, "label": tr("End indoor shelter order")})
		var carried_drop := _carried_drop_offer(resident)
		if not carried_drop.is_empty():
			actions.append({"id": "drop_own_carried_stack", "offer": carried_drop,
				"label": tr("Drop %d × %s at their feet") % [int(carried_drop.count),
					PlayerTextScript.item_name(str(carried_drop.item))]})
			var one_drop := _carried_one_drop_offer(resident)
			if not one_drop.is_empty():
				actions.append({"id": "drop_one_own_carried", "offer": one_drop,
					"label": tr("Put down one %s and keep the rest") % PlayerTextScript.item_name(str(one_drop.item))})
		if tile_state(tile) == ExplorationScript.VISIBLE and colony != null and bool(colony.call("needs_food_aid", resident)):
			var food := float(colony.call("food_value", resident))
			notes.append(tr("Food %d%%; recovery needs more than %d%%") % [
				floori(food), int(RecoveryHealthScript.RECOVERY_MIN_FOOD)])
			var feed := _feed_downed_offer(resident, tile)
			if not feed.is_empty():
				actions.append({"id": "feed_downed", "offer": feed, "label": tr("Feed %s one %s") % [
					_resident_display_name(resident), PlayerTextScript.item_name(str(feed.item))]})
			else:
				notes.append(tr("Select one available resident carrying food to help"))
		var feed_patient := _feed_bed_patient_offer(resident, tile)
		if not feed_patient.is_empty():
			actions.append({"id": "feed_bed_patient", "offer": feed_patient,
				"label": tr("Feed %s one %s without waking them") % [_resident_display_name(resident),
					PlayerTextScript.item_name(str(feed_patient.item))]})
		var give_food := _give_food_offer(resident, tile)
		if not give_food.is_empty():
			actions.append({"id": "give_food", "offer": give_food,
				"label": tr("Give %s one %s") % [_resident_display_name(resident),
					PlayerTextScript.item_name(str(give_food.item))]})
		var meal_preference := _cooked_meal_preference_offer(resident, tile)
		if not meal_preference.is_empty():
			var label := tr("Use ordinary automatic food selection") if bool(meal_preference.was_preferred) \
				else tr("Prefer available cooked meals (other food is allowed)")
			actions.append({"id": "cooked_meal_preference", "offer": meal_preference, "label": label})
		var carried_food := _carried_food_order_offer(resident, tile)
		if not carried_food.is_empty():
			actions.append({"id": "eat_own_food", "offer": carried_food,
				"label": tr("Eat one carried %s") % PlayerTextScript.item_name(str(carried_food.item))})
		if _can_rest_here(resident):
			actions.append({"id": "rest_here", "label": tr("Rest here"), "actor_id": resident})
			actions.append({"id": "choose_ground_rest", "label": tr("Choose a resting spot"), "actor_id": resident})
		# A resident standing on the bed can cover the building's pointer hit.
		var occupied_bed := _completed_bed_id_at(tile)
		if resident == actor_id and not occupied_bed.is_empty() and not _selected_bed_plan(occupied_bed).is_empty():
			actions.append({"id": "rest_at_bed", "label": "Rest in this bed",
				"building_id": occupied_bed, "actor_id": resident})
		if resident == actor_id and not occupied_bed.is_empty() and not _selected_bed_plan(occupied_bed, true).is_empty():
			actions.append({"id": "recover_at_bed", "label": tr("Rest in this bed until healed"),
				"building_id": occupied_bed, "actor_id": resident})
		elif resident == actor_id and selected_colonist_ids() == [resident] and not occupied_bed.is_empty() \
				and bool(colony.call("is_alive", resident)) and not bool(_selected.get("incapacitated")) \
				and not _combat_orders.has(resident) \
				and float(colony.call("health_value", resident)) < RecoveryHealthScript.MAX_HEALTH \
				and float(colony.call("food_value", resident)) <= RecoveryHealthScript.RECOVERY_MIN_FOOD:
			notes.append(tr("This resident needs to eat before resting"))
		var group_rest := _group_rest_offer(resident)
		if not group_rest.is_empty():
			actions.append({"id": "group_rest_here", "label": tr("Rest here with selected residents (%d)") % group_rest.ready.size(),
				"order": group_rest})
		var walking := _selected_walk_stop_offer(resident)
		if not walking.is_empty():
			actions.append({"id": "stop_selected_walk", "label": tr("Stop selected walks (%d)") % (walking.orders as Dictionary).size(),
				"order": walking})
		var last_waypoint := _last_walk_waypoint_offer(resident)
		if not last_waypoint.is_empty():
			actions.append({"id": "undo_last_walk_waypoint", "label": tr("Remove this resident’s last queued move"),
				"order": last_waypoint})
		var stop_order := _selected_tactical_stop_offer(str(target.get("id", "")))
		if not stop_order.is_empty():
			actions.append({"id": "stop_selected_tactical_move", "label": "Stop selected tactical movement and hold here", "orders": stop_order})
		var cancel_camp := _cancel_ground_rest_offer(resident)
		if not cancel_camp.is_empty():
			actions.append({"id": "cancel_ground_rest", "order": cancel_camp, "label": tr("Cancel trip to rest spot")})
		var cancel_bed := _cancel_chosen_bed_offer(str(target.get("id", "")))
		if not cancel_bed.is_empty():
			actions.append({"id": "cancel_chosen_bed", "label": tr("Stop this recovery rest") \
				if bool(cancel_bed.get("recovery", false)) else "Cancel trip to this bed", "order": cancel_bed})
		var cancel_chop := _cancel_chop_offer(str(target.get("id", "")))
		if not cancel_chop.is_empty():
			actions.append({"id": "cancel_chop", "label": "Cancel this chop order", "order": cancel_chop})
		var cancel_berry := _cancel_personal_berry_harvest_offer(resident)
		if not cancel_berry.is_empty():
			actions.append({"id": "cancel_personal_berry_harvest", "label": tr("Cancel this harvest order"),
				"order": cancel_berry})
		var cancel_priority_haul := _cancel_priority_wood_haul_offer(resident)
		if not cancel_priority_haul.is_empty():
			actions.append({"id": "cancel_priority_wood_haul", "label": tr("Cancel this priority wood haul"),
				"order": cancel_priority_haul})
		var cancel_mine := _cancel_mine_offer(resident)
		if not cancel_mine.is_empty():
			actions.append({"id": "cancel_mine", "label": tr("Cancel this mining order"), "order": cancel_mine})
		var cancel_hunt := _cancel_hunt_offer(resident)
		if not cancel_hunt.is_empty():
			actions.append({"id": "cancel_hunt", "label": tr("Cancel this hunt"), "order": cancel_hunt})
	if kind == "monster":
		var id: String = str(target.get("id", ""))
		var monster: Dictionary = colony.call("monster_record", id) if colony != null else {}
		if not monster.is_empty() and int(monster.get("hp", 0)) > 0:
			var at := Vector2i(int(monster["x"]), int(monster["y"]))
			if combat_mode(actor_id) == "draft":
				notes.append(tr("Undraft to use tactical orders."))
			elif actor_id != "" and tile_state(at) == ExplorationScript.VISIBLE:
				actions.append({"id": "attack", "label": "Attack monster", "monster_id": id})
			else:
				notes.append("no colonist selected" if actor_id == "" else "out of sight")
		return {"target": target.duplicate(true), "actions": actions, "notes": notes}
	if is_mineable_ore(tile):
		if selected_colonist_ids().size() > 1:
			var mine_group := _group_mine_offer(tile)
			if mine_group.is_empty():
				notes.append(tr("No selected idle resident can take this mining order"))
			else:
				actions.append({"id": "group_mine", "offer": mine_group,
					"label": tr("From this group, assign %s to mine this deposit") % _resident_display_name(mine_group.id)})
		elif actor_id == "":
			notes.append("no colonist selected")
		elif not _can_reach_mine(tile):
			notes.append("no route to the target")
		else:
			actions.append({"id": "mine", "label": "Mine", "tile": tile})
	var painted_types := _painted_item_types(tile)
	for item: String in FoodConfigScript.ground_order(painted_types):
		var offer := _ground_meal_order_offer(tile, actor_id, false, item)
		if offer.is_empty():
			continue
		var label: String
		match item:
			FoodConfigScript.MEAL_ITEM_ID:
				label = tr("Eat one cooked meal from the ground")
			FoodConfigScript.FOOD_ITEM_ID:
				label = tr("Eat one raw berry from the ground")
			_:
				label = tr("Eat one %s from the ground") % PlayerTextScript.item_name(item)
		actions.append({"id": _ground_food_action(item), "offer": offer, "label": label})
	if not painted_types.is_empty() and has_ground_items(tile):
		if actor_id == "":
			notes.append("no colonist selected")
		elif selected_colonist_ids() != [actor_id]:
			notes.append(tr("Select one colonist to pick up items"))
		elif _pickup_claimed_by_other(tile, actor_id):
			notes.append("target already ordered by another colonist")
		elif not _can_reach_pickup(tile):
			notes.append("no route to the target")
		else:
			var pickup_item := pickup_item_type_at(tile)
			var wood_owner := _named_reserved_ground_log_owner(tile, pickup_item)
			var wood_reserved := pickup_item in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK] \
				and not wood_owner.is_empty() and wood_owner != actor_id
			if wood_reserved:
				notes.append(tr("These planks already have a named construction delivery") \
					if pickup_item == ItemTypesScript.ID_WOOD_PLANK else tr("These logs already have a named construction delivery"))
			var meal_reserved: bool = painted_types.has(FoodConfigScript.MEAL_ITEM_ID) \
				and _ground_meal_reserved_for_order(tile)
			if not wood_reserved and (not meal_reserved or pickup_item != FoodConfigScript.MEAL_ITEM_ID):
				actions.append({"id": "pickup", "label": "Pick up", "tile": tile, "actor_id": actor_id})
				if painted_types.size() > 1 and not pickup_item.is_empty():
					notes.append(tr("Mixed pile: pickup currently favors %s") % PlayerTextScript.item_name(pickup_item))
			if meal_reserved:
				notes.append(tr("This cooked meal is reserved for an eating order"))
			elif painted_types.size() > 1 and painted_types.has(FoodConfigScript.MEAL_ITEM_ID):
				actions.append({"id": "pickup_cooked_meal", "label": tr("Pick up 1 cooked meal"),
					"tile": tile, "actor_id": actor_id})
			if painted_types.size() > 1 and painted_types.has(ItemTypesScript.ID_IRON_INGOT) \
					and pickup_item_type_at(tile) != ItemTypesScript.ID_IRON_INGOT:
				actions.append({"id": "pickup_iron_ingots", "label": tr("Pick up iron ingots"),
					"tile": tile, "actor_id": actor_id})
			var ingredient := _cooking_pickup_offer(tile, actor_id)
			if not ingredient.is_empty():
				actions.append({"id": "pickup_cooking_ingredient", "offer": ingredient,
					"label": (tr("Pick up 1 × %s") % PlayerTextScript.item_name(ingredient.item)
						if bool(ingredient.get("material", false)) else tr("Pick up %d × %s for cooking") % [
							ingredient.count, PlayerTextScript.item_name(ingredient.item)])})
	if kind == "item":
		var plan := _unique_bill_from_visible_pile(tile)
		if not plan.is_empty():
			actions.append({"id": "plan_from_ground_material", "offer": plan,
				"label": tr("Plan %s (%d × %s)") % [PlayerTextScript.building_name(plan.type),
					plan.count, PlayerTextScript.item_name(plan.item)]})
	if kind == "item" and _can_mark_ground_berries_as_stockpile(tile):
		actions.append({"id": "mark_ground_berry_stockpile",
			"label": tr("Mark this berry pile as a stockpile tile"), "tile": tile})
	if kind == "item" and work_settings != null and work_settings.stockpile_tiles.has(tile) \
			and _stockpile_ground(tile) and has_ground_items(tile):
		actions.append({"id": "remove_stockpile_cell",
			"label": tr("Remove this stockpile tile (keep items)"), "tile": tile})
	if kind == "item" and actor_id != "" and selected_colonist_ids() == [actor_id] \
			and colony != null and bool(colony.call("is_alive", actor_id)) and is_tile_walkable(tile):
		actions.append({"id": "move_to_tile", "label": "Move", "tile": tile})
	if kind == "item" and not actor_id.is_empty():
		var cancel_from_source := _cancel_priority_wood_haul_at_source_offer(tile, actor_id)
		if not cancel_from_source.is_empty():
			actions.append({"id": "cancel_priority_wood_haul", "label": tr("Cancel this priority wood haul"),
				"order": cancel_from_source})
		var is_plank_pile := painted_types.size() == 1 and painted_types.has(ItemTypesScript.ID_WOOD_PLANK)
		var haul_item := ItemTypesScript.ID_WOOD_PLANK if is_plank_pile else ItemTypesScript.ID_WOOD_LOG
		var wood_haul := _priority_wood_haul_offer(tile, actor_id, notes, haul_item)
		if not wood_haul.is_empty():
			var label := tr("Haul these planks to wood storage") if is_plank_pile else "Prioritize hauling to wood storage"
			var action := {"id": "priority_wood_haul", "label": label, "tile": tile,
				"actor_id": actor_id, "storage": wood_haul.storage, "count": wood_haul.count}
			if is_plank_pile:
				action["item_type_id"] = haul_item
			if wood_haul.has("stockpile_destination"):
				action["label"] = "Prioritize hauling to stockpile zone"
				action["stockpile_destination"] = wood_haul.stockpile_destination
			actions.append(action)
	if kind == "building" or kind == "tile":
		var building: Dictionary = building_at(tile)
		var building_id: String = str(building.get("id", ""))
		if BuildingTypesScript.is_door(str(building.get("type", ""))):
			var passage: Dictionary = _wildlife_door_offer(tile, building)
			if not passage.is_empty():
				var label: String = tr("Block wild animals at this door") if bool(passage.open) \
					else tr("Allow wild animals through this door")
				actions.append({"id": "wildlife_door_passage", "label": label, "offer": passage})
		if str(building.get("type", "")) == BuildingTypesScript.TYPE_WOOD_BED:
			var preference := _bed_preference_offer(building_id)
			if not preference.is_empty():
				var preference_label := tr("Assign as preferred bed for %s") % _bed_preference_name(actor_id) \
					if bool(preference.assigned) else tr("Clear this preferred bed")
				actions.append({"id": "bed_preference", "label": preference_label, "offer": preference})
			else:
				var reassignment := _bed_reassignment_offer(building_id)
				if not reassignment.is_empty():
					var transfer_label := tr("Reassign preferred bed from %s to %s") % [
						_bed_preference_name(str(reassignment.former)), _bed_preference_name(str(reassignment.resident))]
					actions.append({"id": "bed_reassign_preference", "label": transfer_label, "offer": reassignment})
			var recovery_available := not actor_id.is_empty() and not _selected_bed_plan(building_id, true).is_empty()
			if selected_colonist_ids().size() != 1 and is_building_complete(building_id) and _building_visible(building):
				notes.append(tr("Select one colonist to choose a bed"))
			else:
				var rest_rejection: Dictionary = {}
				if not _selected_bed_plan(building_id, false, rest_rejection).is_empty():
					actions.append({"id": "rest_at_bed", "label": "Rest in this bed",
						"building_id": building_id, "actor_id": actor_id})
				elif rest_rejection.has("message"):
					if not recovery_available or not bool(rest_rejection.get("only_ordinary_rest", false)):
						notes.append(str(rest_rejection.message))
				elif _selected_resident_outside_doorless_bed(building_id):
					notes.append(tr("This resident is outside a room with no completed door"))
			if recovery_available:
				actions.append({"id": "recover_at_bed", "label": tr("Rest in this bed until healed"),
					"building_id": building_id, "actor_id": actor_id})
		if building_id != "" and BuildingTypesScript.is_power_isolator(str(building.get("type", ""))) \
				and is_building_complete(building_id) and _building_visible(building):
			var open := bool(building.get("power_disabled", false))
			actions.append({"id": "circuit_close" if open else "circuit_open",
				"label": tr("Connect this circuit") if open else tr("Disconnect this circuit"),
				"building_id": building_id})
		if not building_id.is_empty() and BuildingTypesScript.power_demand(str(building.get("type", ""))) > 0 \
				and is_building_complete(building_id) and _building_visible(building):
			var priority := bool(building.get("power_priority", false))
			actions.append({"id": "power_priority_normal" if priority else "power_priority_high",
				"label": tr("Use normal power priority") if priority else tr("Prioritize power to this device"),
				"building_id": building_id, "enabled": not priority})
		if building_id != "" and BuildingTypesScript.can_switch_generator(str(building.get("type", ""))) \
				and is_building_complete(building_id) and _building_visible(building):
			var generator_off := bool(building.get("power_disabled", false))
			actions.append({"id": "industrial_power_on" if generator_off else "industrial_power_off",
				"label": tr("Start generator") if generator_off else tr("Stop generator"),
				"building_id": building_id})
		var device_type := str(building.get("type", ""))
		if building_id != "" and BuildingTypesScript.can_switch_power_consumer(device_type) \
				and is_building_complete(building_id) and _building_visible(building):
			var switched_off := bool(building.get("power_disabled", false))
			actions.append({"id": "industrial_power_on" if switched_off else "industrial_power_off",
				"label": "Restore device power" if switched_off else "Switch device power off", "building_id": building_id})
		if building_id != "" and BuildingTypesScript.can_switch_industrial_power(device_type) \
				and is_building_complete(building_id):
			var off := bool(building.get("power_disabled", false))
			var once := _drill_once_offer(building_id)
			if not once.is_empty():
				actions.append({"id": "industrial_drill_once", "offer": once, "label": tr("Extract one load of ore")})
			var power := _power_for_building(building_id)
			if not bool(power.get("powered", false)):
				var power_note := PlayerTextScript.power_line(power)
				if not power_note.is_empty():
					notes.append(power_note)
			if not off and actor_id != "":
				actions.append({"id": "industrial_operate", "label": "Operate scanner" if str(building.get("type")) == "underground_scanner" else "Operate drill", "building_id": building_id})
				if _can_offer_targeted_scan(building_id, actor_id):
					for item: String in [ItemTypesScript.ID_IRON_ORE, ItemTypesScript.ID_COPPER_ORE]:
						actions.append({"id": "industrial_scan_once:" + item, "building_id": building_id,
							"label": tr("Scan once for %s") % PlayerTextScript.item_name(item)})
			elif not off:
				notes.append("no colonist selected")
		if building_id != "" and str(building.get("type", "")) == BuildingTypesScript.TYPE_RESEARCH_BENCH:
			if is_building_complete(building_id):
				var next_research := _bench_next_research_note()
				if not next_research.is_empty():
					notes.append(next_research)
			var focus := _automatic_research_focus_offer(building_id)
			if not focus.is_empty():
				var focus_label := tr("Clear colony research focus") if bool(focus.active) \
					else tr("Colony research focus this session: %s") % PlayerTextScript.tech_name(str(focus.tech))
				actions.append({"id": "automatic_research_focus", "label": focus_label, "order": focus})
			for type_id: String in _research_bench_build_options(building_id, tile):
				actions.append({"id": "plan_research_building:" + type_id,
					"label": tr("Plan %s in Architect") % PlayerTextScript.building_name(type_id)})
			var cancel := _cancel_named_research_offer(building_id)
			if not cancel.is_empty():
				actions.append({"id": "cancel_named_research", "label": tr("Cancel this research order"), "order": cancel})
			else:
				var offer := _offered_context_research(building_id)
				if offer.has("tech_id"):
					actions.append({"id": "research", "label": tr("Start research: %s") % PlayerTextScript.tech_name(offer.tech_id),
						"building_id": building_id, "actor_id": offer.actor_id, "tech_id": offer.tech_id})
				elif offer.has("error"):
					notes.append(str(offer.error))
				for optional: String in colony.call("available_research", true):
					if not ResearchTreeScript.is_manual_only(optional):
						continue
					var extra := _offered_context_research(building_id, optional)
					if extra.has("tech_id"):
						actions.append({"id": "research_optional", "label": tr("Start optional research: %s — %s") % [
							PlayerTextScript.tech_name(optional), tr(ResearchTreeScript.reward_label(optional))],
							"building_id": building_id, "actor_id": extra.actor_id, "tech_id": optional})
		if building_id != "" and colony != null \
				and bool(colony.call("is_storage_building", building_id)):
			_append_storage_policy_actions(actions, notes, building_id, building)
			if str(target.get("type", "")) == BuildingTypesScript.TYPE_WOOD_FOOD_BIN \
					and is_building_complete(building_id) and selected_colonist_ids().size() != 1 \
					and _building_visible(building) and int(colony.call("storage_total", building_id, FoodConfigScript.MEAL_ITEM_ID)) > 0:
				notes.append(tr("Select one resident, then right-click the food bin to eat."))
			actions.append_array(_personal_pantry_food_actions(building_id, actor_id))
			var ration := _pantry_ration_offer(building_id, actor_id)
			if not ration.is_empty():
				actions.append({"id": "pack_pantry_ration", "offer": ration,
					"label": tr("Pack 1 cooked meal as a ration")})
			var deposit_type := str(building.get("type", ""))
			if selected_colonist_ids().size() == 1:
				var deposit := _pantry_deposit_offer(building_id, actor_id, notes)
				if not deposit.is_empty():
					if not _pantry_deposit_path(deposit).is_empty():
						deposit["label"] = tr("Store %d × %s here (manual)") % [
							deposit.count, PlayerTextScript.item_name(deposit.item)]
						actions.append(deposit)
					elif deposit_type == BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
						var deposit_actor: Object = _colonist_by_id(actor_id)
						if deposit_actor != null and not bool(deposit_actor.get("incapacitated")):
							notes.append(tr("There is no route to that target"))
			if actor_id == "":
				notes.append("no colonist selected")
			elif not is_building_complete(building_id):
				notes.append("That storage is not finished yet")
			elif int(colony.call("storage_total", building_id)) <= 0:
				notes.append("That storage is empty")
			elif not (colony.call("cargo_of", actor_id) as Dictionary).is_empty():
				notes.append("Drop carried items before retrieving more")
			else:
				var item := _first_retrievable_item(building_id)
				if not item.is_empty():
					actions.append({"id": "retrieve",
						"label": tr("Retrieve 1 × %s") % PlayerTextScript.item_name(item),
						"building_id": building_id, "retrieve_item": item})
					var plank := ItemTypesScript.ID_WOOD_PLANK
					if item == ItemTypesScript.ID_WOOD_LOG and _is_builtin_wood_storage(building) \
							and int(colony.call("storage_total", building_id, plank)) > 0:
						actions.append({"id": "retrieve_plank",
							"label": tr("Retrieve 1 × %s") % PlayerTextScript.item_name(plank),
							"building_id": building_id, "retrieve_item": plank})
				if BuildingTypesScript.stage_of(str(building.get("type", ""))) == "mod":
					for extra: String in (colony.call("storage_accepted_items", building_id) as Array):
						if extra == item:
							continue
						var authored_pick := _authored_retrieval_offer(building_id, actor_id, extra)
						if not authored_pick.is_empty():
							actions.append(authored_pick)
				if item == FoodConfigScript.FOOD_ITEM_ID:
					var meal_pick := _pantry_meal_retrieval_offer(building_id, actor_id)
					if not meal_pick.is_empty():
						actions.append(meal_pick)
				for ingot: String in DIRECT_INGOT_CARGO_ITEMS:
					var ingot_pick := _ingot_cargo_retrieval_offer(building_id, actor_id, ingot)
					if not ingot_pick.is_empty():
						actions.append(ingot_pick)
				if _is_builtin_wood_storage(building):
					for batch_item: String in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK]:
						var batch := _wood_retrieve_batch_offer(building_id, actor_id, batch_item)
						if not batch.is_empty():
							actions.append(batch)
		# A new batch replaces the old target, retaining work already done. Labels are
		# translation keys, so a localized build reads them from the CSV.
		if building_id != "" and colony != null \
				and bool(colony.call("is_production_building", building_id)):
			if bool(colony.call("is_complete", building_id)):
				var recipe: String = str(colony.call("production_recipe_of", building_id))
				var recipe_note := PlayerTextScript.production_recipe_line({
					"input_item": RecipeTypesScript.input_item(recipe),
					"input_count": RecipeTypesScript.input_count(recipe),
					"output_item": RecipeTypesScript.output_item(recipe),
					"output_count": RecipeTypesScript.output_count(recipe),
				})
				if not recipe_note.is_empty():
					notes.append(recipe_note)
				var left: int = colony.call("production_remaining", building_id)
				var reserve := bool(colony.call("meal_reserve", building_id))
				var production_worker_name := _production_resident_name(actor_id)
				var work_entry := _production_work_entry(building_id)
				if not work_entry.is_empty():
					actions.append({"id": "production_staffing_work", "offer": work_entry,
						"label": tr("Open production work for %s") % production_worker_name})
				var type_id := str(target.get("type", ""))
				var using_alternate := RecipeTypesScript.is_alternate_for(recipe, type_id)
				if using_alternate and type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE:
					var named := _named_alternate_offer(building_id, actor_id, tile, true)
					if named.has("ingredient_feedback"):
						notes.append(str(named.ingredient_feedback))
					elif not named.is_empty():
						actions.append({"id": "selected_alternate_meal", "offer": named,
							"label": tr("Assign next batch of %s to %s") % [
								tr(RecipeTypesScript.alternative_name(recipe)), production_worker_name]})
				if str(target.get("type", "")) == BuildingTypesScript.TYPE_WOOD_COOKSTOVE \
						and recipe == RecipeTypesScript.RECIPE_BERRY_MEAL:
					var assigned_cook := _selected_meal_at(building_id)
					if not assigned_cook.is_empty():
						notes.append(tr("%s has a personal cooking order here") % _production_resident_name(assigned_cook))
						var cancel_meal := _personal_meal_cancel_offer(building_id, tile)
						if not cancel_meal.is_empty():
							actions.append({"id": "cancel_personal_meal", "label": tr("Cancel personal cooking for %s") % _production_resident_name(assigned_cook),
								"order": cancel_meal})
					else:
						var shared_bill := _can_name_shared_meal_batch(building_id, actor_id)
						var meal_refusal := _selected_meal_entry_error(building_id, actor_id, tile, shared_bill)
						if meal_refusal.is_empty():
							if preview_selected_meal_trip(building_id, actor_id, shared_bill).is_empty():
								notes.append(tr("No reachable berries for personal cooking"))
							elif shared_bill:
								actions.append({"id": "selected_shared_meal",
									"label": tr("Assign next existing meal to %s") % production_worker_name,
									"actor_id": actor_id, "building_id": building_id, "remaining": left,
									"progress": float(colony.call("production_progress", building_id))})
							else:
								actions.append({"id": "selected_meal", "label": tr("Cook 1 meal with %s") % production_worker_name,
									"actor_id": actor_id, "building_id": building_id})
						else:
							notes.append(meal_refusal)
				if reserve:
					var info := _meal_reserve_feedback(building_id)
					var order := {"enabled": production_order_enabled(building_id), "reserve": info}
					notes.append(PlayerTextScript.reserve_order_title(order))
					notes.append(PlayerTextScript.reserve_order_count(info))
					notes.append(tr("Counts meals in storage, carried by living colonists, and next to this stove"))
				_append_named_workshop_actions(actions, notes, building_id, tile, actor_id)
				_append_bill_actions(actions, notes, building_id, tile)
			else:
				notes.append("That workshop is not finished yet")
		if building_id != "":
			var repair := _wall_repair_order_offer(building_id, actor_id, tile)
			if str(building.get("type", "")) == BuildingTypesScript.TYPE_COPPER_SAWBENCH \
					and is_building_complete(building_id) and production_order_enabled(building_id) \
					and int(colony.call("building_health", building_id)) < FrontierRules.structure_max(BuildingTypesScript.TYPE_COPPER_SAWBENCH):
				notes.append(tr("Pause the sawbench order before repairing"))
			if not repair.is_empty():
				var repair_label := tr("Repair door with 1 log (up to %d HP)") \
					if str(repair.wall_kind) == BuildingTypesScript.TYPE_WOOD_DOOR \
					else tr("Repair wall with 1 log (up to %d HP)")
				if str(repair.wall_kind) == BuildingTypesScript.TYPE_COPPER_SAWBENCH:
					repair_label = tr("Repair sawbench with 1 copper ingot (up to %d HP)")
				actions.append({"id": "repair_wood_wall", "offer": repair,
					"label": repair_label % int(repair.gain)})
				var repeated := _wall_repair_sequence_offer(repair)
				if not repeated.is_empty():
					actions.append({"id": "repair_wall_repeat", "offer": repeated,
						"label": tr("Continue repairing (up to %d logs)") % int(repeated.repair_logs)})
			var dispatch := _blueprint_auto_dispatch_offer(target)
			_append_blueprint_dispatch_action(actions, notes, dispatch)
			var preference := _construction_preference_offer(target)
			if not preference.is_empty() and not bool(dispatch.get("paused", false)):
				var active := str(preference.current) == str(preference.site)
				actions.append({"id": "automatic_construction_priority", "offer": preference, "label":
					tr("Clear automatic construction priority") if active else tr("Prioritize delivery and construction here")})
			if not is_building_complete(building_id) and not actor_id.is_empty():
				var cancel_build := _cancel_named_build_offer(building_id)
				if not cancel_build.is_empty():
					actions.append({"id": "cancel_named_build", "label": tr("Cancel this construction order"),
						"order": cancel_build})
				else:
					var build_offer := _prioritize_build_offer(building_id)
					if build_offer.has("error"):
						notes.append(str(build_offer.error))
					else:
						actions.append({"id": "prioritize_build", "label": tr("Prioritize construction"),
							"building_id": building_id, "actor_id": build_offer.actor_id})
			var named_fetch := _cancel_named_blueprint_log_fetch_offer(building_id)
			if not named_fetch.is_empty():
				var cancel_label := tr("Cancel this plank delivery") if named_fetch.item == ItemTypesScript.ID_WOOD_PLANK \
					else tr("Cancel this log delivery")
				actions.append({"id": "cancel_named_blueprint_log_fetch",
					"label": cancel_label, "offer": named_fetch})
			var work_entry := _blueprint_hauling_work_entry(building_id)
			if not work_entry.is_empty():
				actions.append({"id": "blueprint_hauling_work", "offer": work_entry,
					"label": tr("Hauling is off for %s. Open Work") % _bed_preference_name(work_entry.resident)})
			var fetch := _selected_blueprint_log_fetch(building_id)
			if not fetch.is_empty():
				actions.append({"id": "fetch_blueprint_logs", "label": (tr("Fetch %d logs from the ground for this blueprint") if fetch.has("ground_tile")
						else tr("Fetch %d logs for this blueprint")) % int(fetch.count),
					"offer": _blueprint_log_fetch_identity(fetch)})
			var planks := _selected_blueprint_log_fetch(building_id, ItemTypesScript.ID_WOOD_PLANK)
			if not planks.is_empty():
				actions.append({"id": "fetch_blueprint_planks", "label":
					(tr("Fetch %d planks from the ground for this blueprint") if planks.has("ground_tile") \
						else tr("Fetch %d planks from storage for this blueprint")) % int(planks.count),
					"offer": _blueprint_log_fetch_identity(planks)})
			var delivery := _blueprint_hand_delivery(building_id, actor_id) if selected_colonist_ids().size() == 1 else {}
			if not delivery.is_empty():
				if _blueprint_hand_delivery_visibly_sealed(building_id, _selected):
					notes.append(tr("There is no route to that target"))
				else:
					delivery["id"] = "deliver_blueprint"
					delivery["label"] = tr("Deliver %d × %s") % [delivery.count, PlayerTextScript.item_name(delivery.item)]
					actions.append(delivery)
			elif not actor_id.is_empty() and selected_colonist_ids() == [actor_id]:
				var mismatch := _blueprint_carried_material_note(building_id, actor_id)
				if not mismatch.is_empty():
					notes.append(mismatch)
			var shelter_here := _door_shelter_offer(building_id)
			if not shelter_here.is_empty():
				actions.append({"id": "shelter_inside_door", "offer": shelter_here,
					"label": tr("Shelter inside this doorway")})
			var table_nudge := _table_nudge_offer(building_id)
			if not table_nudge.is_empty():
				actions.append({"id": "nudge_wood_table", "offer": table_nudge,
					"label": tr("Push wooden table one square away")})
			var demolition_label := tr("Demolish completed building (no materials returned)")
			if str(target.get("state", "")) == "blueprint":
				var refund := _blueprint_refund(building_id)
				demolition_label = tr("Cancel blueprint (no delivered materials)") if refund.is_empty() \
					else tr("Cancel blueprint (return delivered materials)")
				if refund.size() == 1:
					var material_id := str(refund.keys()[0])
					demolition_label = tr("Cancel blueprint (return %d × %s)") % [
						int(refund[material_id]), PlayerTextScript.item_name(material_id)]
			# Stock is authoritative; an empty storage can still be demolished.
			if int(colony.call("storage_total", building_id)) > 0:
				notes.append(PlayerTextScript.feedback("Empty this storage before demolishing it"))
			else:
				var demolition := {"id": "demolish", "label": demolition_label, "building_id": building_id}
				if str(target.get("state", "")) == "blueprint":
					demolition["refund_offer"] = _blueprint_refund(building_id)
				actions.append(demolition)
			# A furniture hit keeps its anchor in target.tile. The floor action
			# deliberately uses the actual pointer coordinate, not that anchor.
			if kind == "building" and target.get("world_pos") is Vector2:
				var clicked := ExplorationScript.world_pos_to_tile(target.world_pos)
				var floor := _floor_beneath_furniture(clicked, building_id)
				if not floor.is_empty():
					var floor_label := tr("Cancel this floor blueprint (keep furniture)") if floor.state == "blueprint" \
						else tr("Remove this floor tile (keep furniture)")
					if str(building_at(clicked).get("type", "")) == BuildingTypesScript.TYPE_POWER_CONDUIT:
						floor_label = tr("Cancel this floor blueprint (keep conduit)") if floor.state == "blueprint" \
							else tr("Remove this floor tile (keep conduit)")
					actions.append({"id": "demolish_floor_beneath_furniture",
						"label": floor_label, "offer": floor})
	var farm_target := _farm_target_from_hit(target, tile)
	if farm_target.get("field", false) and _farm_pause_available(tile):
		_append_farm_pause_actions(actions, tile)
	if farm_target.get("seed_trip", false) and _plantable_farm_tile(tile):
		var seed_trip := _farm_seed_trip_offer(actor_id, tile)
		if not seed_trip.is_empty():
			var seed_label := tr("Pick one ripe berry nearby and plant this square") if seed_trip.has("plant_key") \
				else tr("Fetch one berry and plant this square")
			actions.append({"id": "fetch_seed_and_sow", "offer": _farm_seed_identity(seed_trip), "label": seed_label})
		if work_settings.sowing_paused or work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_SOW):
			notes.append(tr("Automatic planting is paused; manual planting still works"))
		if seed_trip.is_empty() and selected_colonist_ids() == [actor_id] and colony != null and bool(colony.call("is_alive", actor_id)):
			var seed: Dictionary = colony.call("cargo_of", actor_id)
			if str(seed.get("item_type_id", "")) != FoodConfigScript.FOOD_ITEM_ID or int(seed.get("count", 0)) <= 0:
				notes.append(tr("For manual planting this resident must carry a berry"))
	var cancel_sow := _cancel_named_sow_offer(tile) if farm_target.get("field", false) else {}
	if not cancel_sow.is_empty():
		actions.append({"id": "cancel_named_sow", "label": tr("Cancel this planting order (keep seed)"),
			"offer": cancel_sow})
	elif farm_target.get("sow", false) and actor_id != "" and _can_sow_berry(actor_id, tile):
		if selected_colonist_ids().size() == 1:
			actions.append({"id": "sow_berry", "label": "Plant berry bush (1 berry)", "tile": tile, "actor_id": actor_id})
		else:
			notes.append(tr("Select one colonist to plant"))
		if farm_target.get("ground", false):
			actions.append({"id": "move_to_tile", "label": "Move", "tile": tile})
	if farm_target.get("harvest", false):
		var cancel_harvest := _cancel_personal_berry_harvest_offer(actor_id)
		if not cancel_harvest.is_empty() and cancel_harvest.tile == tile:
			actions.append({"id": "cancel_personal_berry_harvest_at_crop", "label": tr("Cancel this harvest order"),
				"order": cancel_harvest})
		var harvest := _berry_harvest_offer(tile)
		if not harvest.is_empty():
			actions.append({"id": "priority_berry_harvest", "label": tr("Prioritize berry harvest"),
				"actor_id": harvest.actor_id})
			if _can_carry_farm_harvest(str(harvest.actor_id), tile):
				actions.append({"id": "carry_berry_harvest",
					"label": tr("Harvest and carry berries (leave any excess here)"),
					"actor_id": harvest.actor_id})
	# Loose cargo may win the visual hit over a ripe wild bush. Keep its real
	# growing-zone command available without changing the item or crop hit order.
	if farm_target.get("loose_cover", false) and _can_mark_existing_berry_farm(tile) \
			and bool(_forage_info(tile).get("mature", false)):
		actions.append({"id": "mark_existing_berry_farm", "label": tr("Create growing zone"), "tile": tile})
	if farm_target.get("plant", false):
		var nearby := _nearby_ripe_berry_marks(tile)
		if nearby.size() >= 2:
			actions.append({"id": "mark_nearby_ripe_berries",
				"label": tr("Mark %d nearby ripe berry bushes") % nearby.size(), "tiles": nearby})
	if farm_target.get("plant", false):
		# A ground plant is a legitimate scouting waypoint even when harvestable.
		if actor_id != "" and colony != null and bool(colony.call("is_alive", actor_id)) and is_tile_walkable(tile):
			actions.append({"id": "move_to_tile", "label": "Move", "tile": tile})
		var berry := _forage_info(tile)
		if not berry.is_empty():
			var named_meal := _named_berry_meal_offer(tile)
			if not named_meal.is_empty():
				actions.append({"id": "pick_one_berry_meal", "offer": named_meal,
					"label": tr("Pick one berry and eat it")})
			if _can_mark_existing_berry_farm(tile):
				actions.append({"id": "mark_existing_berry_farm", "label": tr("Create growing zone"), "tile": tile})
				if bool(berry.get("mature", false)) and selected_colonist_ids().size() == 1:
					notes.append(tr("To harvest and carry, first create a growing zone on this bush."))
			elif _can_unmark_existing_berry_farm(tile):
				actions.append({"id": "unmark_existing_berry_farm", "label": tr("Remove growing zone"), "tile": tile})
			if work_settings.berry_marks.has(tile):
				actions.append({"id": "cancel_berry_designation", "label": tr("Cancel berry harvest designation"), "tile": tile})
			else:
				actions.append({"id": "mark_berry_harvest", "label": tr("Mark for harvest"), "tile": tile})
			if not bool(berry.get("mature", false)):
				notes.append(tr("Berries are not ripe yet"))
		else:
			notes.append("Trees and plants follow the chopping work; there is no direct order")
	if kind == "tree":
		var cancel_here := _cancel_chop_at_tree_offer(tile)
		if not cancel_here.is_empty():
			actions.append({"id": "cancel_chop_at_tree", "label": tr("Cancel this chop order"), "order": cancel_here})
		var timber := _single_timber_priority_offer(tile)
		if not timber.is_empty():
			actions.append({"id": "single_timber_priority", "offer": timber,
				"label": tr("Clear timber priority") if timber.erase else tr("Mark tree for priority (automatic chopping)")})
		if selected_colonist_ids().size() > 1:
			var group := _group_tree_chop_offer(tile)
			if not group.is_empty():
				actions.append({"id": "group_chop_tree", "offer": group,
					"label": tr("From this group, assign %s to chop this tree") % _resident_display_name(group.id)})
			elif not timber.is_empty():
				notes.append(tr("No selected idle resident can take this chop order"))
		else:
			var offer := _tree_chop_offer(tile)
			if offer.has("error"):
				notes.append(str(offer.error))
			else:
				var worker: Dictionary = colony.call("population_member", str(offer.actor_id))
				var worker_name := str(worker.get("name", offer.actor_id))
				if worker_name.strip_edges().is_empty():
					worker_name = str(offer.actor_id)
				actions.append({"id": "chop_tree", "label": tr("Assign %s to chop this tree") % worker_name,
					"actor_id": offer.actor_id})
				var followup := _next_chop_offer(offer)
				if not followup.is_empty():
					actions.append({"id": "queue_next_chop", "offer": followup,
						"label": tr("Chop this tree after the current one")})
	if kind in ["tile", "item"] and _can_remove_empty_farm_square(tile):
		actions.append({"id": "remove_empty_farm_square", "label": tr("Remove this empty farm square")})
	if kind == "building" and str(target.get("type", "")) == BuildingTypesScript.TYPE_WOOD_BED:
		var bedroom := _bedroom_last_roof(target)
		if bedroom.get("pending", false):
			notes.append(tr("The final bedroom roof square is already planned. Finish it to improve rest."))
		elif not bedroom.is_empty() and bedroom.tile != tile:
			actions.append({"id": "plan_last_bedroom_roof", "label": tr("Plan final bedroom roof square for faster rest"),
				"offer": bedroom})
	var roof_plan := _roof_repair_offer(target)
	if not roof_plan.is_empty():
		actions.append({"id": "plan_roof_tile", "label": tr("Plan roof on this square"), "offer": roof_plan})
	if actions.is_empty() and notes.is_empty():
		notes.append("No direct action here")
	return {"target": target.duplicate(true), "actions": actions, "notes": notes}


## Offer one unambiguous use of a currently visible physical pile. Never list
## every recipe for common materials or suggest an incomplete composite bill.
# Offer only one unambiguous extra action. Do not create a parallel general
# inventory picker or decide which of several extra ingredients the player wants.
func _cooking_pickup_offer(tile: Vector2i, id: String) -> Dictionary:
	if colony == null or scheduler == null or id.is_empty() or not has_ground_items(tile) \
			or selected_colonist_ids() != [id] or not bool(colony.call("is_alive", id)):
		return {}
	var painted := _painted_item_types(tile)
	if painted.size() < 2:
		return {}
	var primary := pickup_item_type_at(tile)
	var recipes := RecipeTypesScript.alternatives_for(BuildingTypesScript.TYPE_WOOD_COOKSTOVE)
	recipes.append(RecipeTypesScript.recipe_for_building(BuildingTypesScript.TYPE_WOOD_COOKSTOVE))
	var offer := {}
	var stove_inputs := {}
	for recipe: String in recipes:
		var inputs := RecipeTypesScript.input_of(recipe)
		if inputs.size() != 1:
			continue
		var item := str(inputs.keys()[0])
		stove_inputs[item] = true
		# Already has a separate exact menu and reservation rules.
		if item == primary or item in [FoodConfigScript.MEAL_ITEM_ID, ItemTypesScript.ID_IRON_INGOT]:
			continue
		var count := int(inputs[item])
		if not _cooking_pickup_valid(tile, id, item, count):
			continue
		if not offer.is_empty() and (offer.item != item or offer.count != count):
			return {}
		offer = {"actor": id, "tile": tile, "item": item, "count": count}
	# Preserve existing cooking offers (including no choice between multiple
	# valid stove ingredients). Only extend an otherwise empty exact option.
	if offer.is_empty():
		var checked := {}
		var info := ground_items_at(tile)
		for stack: Dictionary in info.get("items", []):
			var item := str(stack.get("item_type_id", ""))
			if checked.has(item):
				continue
			checked[item] = true
			if item == primary or stove_inputs.has(item) or not Modules.Active.is_registered_item(item) \
					or FoodConfigScript.restore_for(item) > 0.0 or not _cooking_pickup_valid(tile, id, item, 1, true):
				continue
			if not offer.is_empty():
				return {}
			offer = {"actor": id, "tile": tile, "item": item, "count": 1, "material": true}
	if not offer.is_empty():
		if not painted.has(offer.item):
			return {}
		offer["stacks"] = _ground_meal_stacks(tile, offer.item)
		if offer.stacks.is_empty():
			return {}
	return offer


func _cooking_pickup_valid(tile: Vector2i, id: String, item: String, count: int, material := false) -> bool:
	if colony == null or scheduler == null or not ItemTypesScript.is_valid_id(item) \
			or count <= 0 or count > ItemTypesScript.CARRY_CAPACITY or not has_ground_items(tile) \
			or ground_item_count(tile, item) < count or not bool(colony.call("is_alive", id)):
		return false
	var owner: String = scheduler.owner_of(_ground_pickup_key(tile))
	if not owner.is_empty() and owner != id:
		return false
	if _ground_food_reserved_for_item(tile, item):
		return false
	if item == ItemTypesScript.ID_WOOD_LOG:
		var logs := _named_reserved_ground_log_owner(tile)
		if not logs.is_empty() and logs != id:
			return false
	if item == FoodConfigScript.FOOD_ITEM_ID:
		var seed := _named_ground_seed_owner(tile)
		if _ground_ordered_food_reserved(tile, FoodConfigScript.FOOD_ITEM_ID) or (not seed.is_empty() and seed != id):
			return false
	if material:
		for worker: String in _auto_assignments:
			var trip: Dictionary = _auto_assignments[worker]
			if worker != id and trip.get("tile") == tile and trip.get("item") == item:
				return false
	var room: Dictionary = colony.call("can_accept_cargo", id, item, count)
	return bool(room.get("ok", false)) and int(room.get("accepted", 0)) >= count


func _deep_drill_deposit_offer(tile: Vector2i) -> Dictionary:
	if _load_failed or colony == null or architect == null or bool(architect.call("active")) \
			or _world_map_open() or _berry_overlay.active or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	const TYPE := BuildingTypesScript.TYPE_DEEP_DRILLER
	var tech := BuildingTypesScript.required_tech(TYPE)
	if not tech.is_empty() and not bool(colony.call("is_unlocked", tech)):
		return {}
	var cell: Dictionary = colony.call("discovered_underground_at", tile)
	if int(cell.get("remaining", 0)) <= 0:
		return {}
	# All placement cells must also be visible before asking the ordinary
	# placement rules. The menu must never scout a neighbouring hidden tile.
	for footprint_cell: Vector2i in BuildingTypesScript.footprint_cells(TYPE, tile):
		if tile_state(footprint_cell) != ExplorationScript.VISIBLE:
			return {}
	if tile_state(BuildingTypesScript.interact_tile(TYPE, tile)) != ExplorationScript.VISIBLE \
			or not bool((colony.call("can_place", TYPE, tile) as Dictionary).get("ok", false)):
		return {}
	return {"tile": tile, "ore": int(cell.get("ore_id", 0))}


func _unique_bill_from_visible_pile(tile: Vector2i) -> Dictionary:
	if _load_failed or colony == null or architect == null or bool(architect.call("active")) \
			or _world_map_open() or _berry_overlay.active or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var stacks: Array = ground_items_at(tile).get("items", [])
	var item := ""
	var total := 0
	for stack: Dictionary in stacks:
		var next := str(stack.get("item_type_id", ""))
		if next.is_empty() or (not item.is_empty() and next != item):
			return {}
		item = next
		total += int(stack.get("count", 0))
	if item.is_empty() or total <= 0:
		return {}
	var match_type := ""
	var count := 0
	for type_id: String in BuildingTypesScript.placeable_types():
		var tech := BuildingTypesScript.required_tech(type_id)
		if not tech.is_empty() and not bool(colony.call("is_unlocked", tech)):
			continue
		var bill := BuildingTypesScript.build_materials(type_id)
		if bill.size() != 1 or not bill.has(item):
			continue
		if not match_type.is_empty():
			return {}
		match_type = type_id
		count = int(bill[item])
	if match_type.is_empty() or count <= 0 or total < count:
		return {}
	return {"type": match_type, "item": item, "count": count, "tile": tile}


func _bedroom_last_roof(target: Dictionary) -> Dictionary:
	if _load_failed or colony == null or str(target.get("kind", "")) != "building":
		return {}
	var id := str(target.get("id", ""))
	var bed: Dictionary = colony.call("get_building", id)
	if bed.get("type") != BuildingTypesScript.TYPE_WOOD_BED or bed.get("state") != "complete" \
			or not _building_visible(bed):
		return {}
	var origin: Vector2i = colony.call("building_origin", id)
	var room: Dictionary = colony.call("room_at", origin, false, true)
	if not room.has("last_roof_gap") or int(room.get("doors", 0)) <= 0:
		return {}
	var gap: Vector2i = room.last_roof_gap
	if tile_state(gap) != ExplorationScript.VISIBLE or _outside_world(gap):
		return {}
	var roofing: Dictionary = colony.call("roof_at_tile", gap)
	if not roofing.is_empty():
		return {"pending": true} if roofing.get("state") == "blueprint" else {}
	var placement: Dictionary = colony.call("can_place", BuildingTypesScript.TYPE_WOOD_ROOF, gap)
	return {"bed": id, "tile": gap} if bool(placement.get("ok", false)) else {}


func _roof_repair_offer(target: Dictionary) -> Dictionary:
	if _load_failed or colony == null or not (target.get("world_pos") is Vector2) \
			or str(target.get("kind", "")) not in ["tile", "building", "item"]:
		return {}
	# Building hits may have a different anchor from the actual clicked square.
	var tile := ExplorationScript.world_pos_to_tile(target.world_pos)
	if _outside_world(tile) or tile_state(tile) != ExplorationScript.VISIBLE \
			or not (colony.call("roof_at_tile", tile) as Dictionary).is_empty():
		return {}
	# The first-week shortcut is limited to an existing room/building context.
	# General outdoor move clicks keep their old path without a room flood fill.
	if str(target.get("kind", "")) != "building":
		var near_room := false
		for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var adjacent: Vector2i = tile + direction
			if _outside_world(adjacent) or tile_state(adjacent) != ExplorationScript.VISIBLE:
				continue
			var nearby: Dictionary = building_at(adjacent)
			if not (colony.call("roof_at_tile", adjacent) as Dictionary).is_empty() \
					or (str(nearby.get("state", "")) == "complete" \
					and BuildingTypesScript.is_room_boundary(str(nearby.get("type", "")))):
				near_room = true
				break
		if not near_room:
			return {}
	var placement: Dictionary = colony.call("can_place", BuildingTypesScript.TYPE_WOOD_ROOF, tile)
	return {"tile": tile} if placement.get("ok", false) else {}


## This is a non-combat order; it shares no state with guards and never
## suppresses the existing food/rest logic. A real move or job wins afterward.
func _shelter_tile_belongs_to_door(door: String, tile: Vector2i) -> bool:
	if colony == null or _outside_world(tile) or tile_state(tile) != ExplorationScript.VISIBLE \
			or not is_tile_walkable(tile):
		return false
	var structure: Dictionary = colony.call("get_building", door)
	if not BuildingTypesScript.is_door(str(structure.get("type", ""))) \
			or str(structure.get("state", "")) != ColonyStateScript.STATE_COMPLETE:
		return false
	var entry: Vector2i = colony.call("building_origin", door)
	var delta := entry - tile
	if absi(delta.x) + absi(delta.y) != 1:
		return false
	var room: Dictionary = colony.call("room_at", tile)
	return bool(room.get("sheltered", false))


func _clear_shelter_order(actor: Object, stop_travel: bool) -> void:
	if not is_instance_valid(actor) or not actor.has_meta(SHELTER_ORDER_META):
		return
	actor.remove_meta(SHELTER_ORDER_META)
	if str(actor.get("work_source")) != SHELTER_WORK_SOURCE:
		return
	if stop_travel and bool(actor.get("has_move_target")):
		actor.call("stop")
	else:
		actor.set("work_source", "")


func _valid_shelter_order(actor: Object) -> Dictionary:
	if not is_instance_valid(actor) or not actor.has_meta(SHELTER_ORDER_META):
		return {}
	var order: Dictionary = actor.get_meta(SHELTER_ORDER_META)
	var id := str(actor.get("stable_id"))
	if colony == null or int(order.owner) != colony.get_instance_id() \
			or str(actor.get("work_source")) != SHELTER_WORK_SOURCE \
			or int(actor.get("move_order_serial")) != int(order.serial):
		_clear_shelter_order(actor, false)
		return {}
	var travelling := bool(actor.get("has_move_target"))
	if not bool(colony.call("is_alive", id)) or bool(actor.get("incapacitated")) \
			or bool(colony.call("should_seek_food", id)) or bool(actor.get("is_resting")) \
			or bool(actor.get("has_work_target")) or _combat_orders.has(id) \
			or (not travelling and actor.call("world_tile") != order.tile):
		_clear_shelter_order(actor, travelling)
		return {}
	if int(order.geometry) != _shelter_geometry_revision:
		if not _shelter_tile_belongs_to_door(str(order.door), order.tile):
			_clear_shelter_order(actor, travelling)
			return {}
		order["geometry"] = _shelter_geometry_revision
	return order


func _door_shelter_offer(door: String) -> Dictionary:
	var id := selected_colonist_id()
	if _load_failed or colony == null or id.is_empty() or selected_colonist_ids() != [id] \
			or not is_instance_valid(_selected) or not bool(colony.call("is_alive", id)) \
			or bool(_selected.get("incapacitated")) or _combat_orders.has(id) \
			or bool(colony.call("should_seek_food", id)):
		return {}
	var structure: Dictionary = colony.call("get_building", door)
	if not BuildingTypesScript.is_door(str(structure.get("type", ""))) \
			or str(structure.get("state", "")) != ColonyStateScript.STATE_COMPLETE:
		return {}
	var entry: Vector2i = colony.call("building_origin", door)
	if tile_state(entry) != ExplorationScript.VISIBLE:
		return {}
	var goal: Variant = null
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var tile := entry + offset
		if not _shelter_tile_belongs_to_door(door, tile):
			continue
		# No implicit side decision between two sheltered rooms.
		if goal != null:
			return {}
		goal = tile
	if goal == null:
		return {}
	var goal_tile: Vector2i = goal
	var occupant := _colonist_on_tile(goal_tile)
	if (occupant != null and occupant != _selected) or _ordinary_click_goal_taken(goal_tile):
		return {}
	for row: Dictionary in colony.call("living_monsters"):
		if Vector2i(int(row.get("x", 0)), int(row.get("y", 0))) == goal_tile:
			return {}
	return {"resident": id, "door": door, "tile": goal_tile, "owner": colony.get_instance_id()}


func _shelter_release_offer(id: String) -> Dictionary:
	if id.is_empty() or selected_colonist_ids() != [id] or not is_instance_valid(_selected) \
			or tile_state(_selected.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	var order := _valid_shelter_order(_selected)
	return {} if order.is_empty() else {"resident": id, "serial": order.serial, "owner": order.owner}


func _execute_shelter_order(release: bool) -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_shelter_order", {})
	_context_target = {}
	var error := tr("Shelter or resident changed. Open the menu again.")
	if offer.is_empty():
		return {"ok": false, "error": error}
	if release:
		if offer != _shelter_release_offer(str(offer.resident)):
			return {"ok": false, "error": error}
		_clear_shelter_order(_selected, true)
		show_toast(tr("Indoor shelter order ended"))
		return {"ok": true, "error": ""}
	if offer != _door_shelter_offer(str(offer.door)):
		return {"ok": false, "error": error}
	var goal: Vector2i = offer.tile
	if not command_selected_move(ExplorationScript.tile_center_world(goal)):
		return {"ok": false, "error": tr("There is no route to that target")}
	_selected.set("work_source", SHELTER_WORK_SOURCE)
	offer["serial"] = int(_selected.get("move_order_serial"))
	offer["geometry"] = _shelter_geometry_revision
	_selected.set_meta(SHELTER_ORDER_META, offer)
	show_toast(tr("Resident will shelter indoors instead of taking automatic work"))
	return {"ok": true, "error": ""}


func _table_nudge_offer(id: String) -> Dictionary:
	var resident := selected_colonist_id()
	if _load_failed or colony == null or scheduler == null or selected_colonist_ids() != [resident] \
			or resident.is_empty() or not is_instance_valid(_selected) or _combat_orders.has(resident) \
			or not bool(colony.call("is_alive", resident)) or bool(_selected.get("incapacitated")) \
			or bool(_selected.get("has_work_target")) or bool(_selected.get("has_move_target")) \
			or bool(_selected.get("path_active")) or bool(_selected.get("is_resting")):
		return {}
	var table: Dictionary = colony.call("get_building", id)
	if str(table.get("type", "")) != BuildingTypesScript.TYPE_WOOD_TABLE \
			or str(table.get("state", "")) != ColonyStateScript.STATE_COMPLETE:
		return {}
	var source: Vector2i = colony.call("building_origin", id)
	var actor_tile: Vector2i = _selected.call("world_tile")
	var push := source - actor_tile
	if absi(push.x) + absi(push.y) != 1 or tile_state(source) != ExplorationScript.VISIBLE:
		return {}
	var target := source + push
	if _outside_world(target) or tile_state(target) != ExplorationScript.VISIBLE \
			or not is_tile_walkable(target) or _colonist_on_tile(target) != null \
			or _ordinary_click_goal_taken(target) or bool(fauna_info(target).get("present", false)) \
			or int(plant_info(target).get("species", 0)) > 0 or not (ground_items_at(target).get("items", []) as Array).is_empty():
		return {}
	if work_settings != null and (work_settings.farm_marks.has(target) or work_settings.stockpile_tiles.has(target)):
		return {}
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var seat := source + offset
		var chair: Dictionary = colony.call("building_at_tile", seat)
		if str(chair.get("type", "")) == BuildingTypesScript.TYPE_WOOD_CHAIR \
				and (_colonist_on_tile(seat) != null \
				or not str(scheduler.call("owner_of", "eat:chair:" + str(chair.get("id", "")))).is_empty()):
			return {}
	if not bool((colony.call("can_place", BuildingTypesScript.TYPE_WOOD_TABLE, target) as Dictionary).get("ok", false)):
		return {}
	return {"id": id, "resident": resident, "source": source, "target": target, "owner": colony.get_instance_id()}


func _floor_beneath_furniture(tile: Vector2i, furniture_id: String) -> Dictionary:
	if colony == null or furniture_id.is_empty() or tile_state(tile) != ExplorationScript.VISIBLE:
		return {}
	var furniture := building_at(tile)
	if str(furniture.get("id", "")) != furniture_id \
			or not bool(colony.call("floor_can_share_furniture_type", str(furniture.get("type", "")))):
		return {}
	var floor: Dictionary = colony.call("floor_at_tile", tile)
	var state := str(floor.get("state", ""))
	if state not in ["blueprint", "complete"]:
		return {}
	return {"tile": tile, "furniture": furniture_id, "floor": str(floor.get("id", "")), "state": state}


func _blueprint_auto_dispatch_offer(target: Dictionary) -> Dictionary:
	if _load_failed or colony == null or str(target.get("kind", "")) != "building":
		return {}
	var site := str(target.get("id", ""))
	var origin: Vector2i = target.get("tile", Vector2i.ZERO)
	# Only the colony's registered plan at its canonical anchor can be edited.
	# A known plan's policy does not require any live footprint or terrain data.
	if tile_state(origin) == ExplorationScript.UNEXPLORED \
			or not WorkshopOrders.registered_at(colony, site, origin) \
			or str(colony.call("building_state", site)) != ColonyStateScript.STATE_BLUEPRINT:
		return {}
	return {"site": site, "paused": bool(colony.call("blueprint_auto_dispatch_paused", site))}


func _known_blueprint_policy(site: String, tile: Vector2i, dispatch: Dictionary) -> Dictionary:
	return {"kind": "building", "id": site, "tile": tile, "visible": false,
		"managed_blueprint": true, "actor_id": selected_colonist_id(),
		"blueprint_dispatch_paused": bool(dispatch.paused)}


func _construction_preference_offer(target: Dictionary) -> Dictionary:
	if colony == null or str(target.get("kind", "")) != "building" \
			or not (target.get("world_pos") is Vector2):
		return {}
	var tile := ExplorationScript.world_pos_to_tile(target.world_pos)
	var site := str(target.get("id", ""))
	if tile_state(tile) != ExplorationScript.VISIBLE or str(building_at(tile).get("id", "")) != site \
			or str(colony.call("building_state", site)) != "blueprint":
		return {}
	return {"site": site, "current": str(colony.call("preferred_construction_site"))}


func context_actions_at_screen(screen_pos: Vector2) -> Dictionary:
	return _offer_context_actions(world_hit_at_screen(screen_pos))


func _inspection_ground_action(kind: String, tile: Vector2i) -> String:
	if kind not in ["tile", "plant"] or not is_instance_valid(_selected) or colony == null \
			or bool(_selected.get("incapacitated")):
		return ""
	var actor := selected_colonist_id()
	if actor.is_empty() or selected_colonist_ids() != [actor]:
		return ""
	if kind == "tile" and _can_offer_explore(tile, actor):
		return "explore_frontier"
	if _walk_waypoint_ground_ok(tile) and not _ordinary_click_goal_taken(tile):
		return "move_to_tile"
	return ""


func context_actions_for_inspection(expected: Variant) -> Dictionary:
	if not _world_context_available():
		return {}
	var hit := inspect_target()
	if expected is Vector2i:
		if hit.get("tile") == expected and bool(hit.get("managed_farm", false)):
			return _offer_context_actions(hit)
		var action := str(hit.get("ground_context_action", ""))
		if action.is_empty() or hit.get("tile") != expected:
			return {}
		_context_target = hit
		var label := "Explore toward here" if action == "explore_frontier" else "Move here"
		return {"target": hit, "actions": [{"id": action, "label": label}], "notes": []}
	var kind := str(hit.get("kind", ""))
	var managed := kind == "building" and (bool(hit.get("managed_workshop", false)) \
		or bool(hit.get("managed_blueprint", false)) or bool(hit.get("managed_storage", false)))
	if not expected is String or expected.is_empty() or hit.get("id") != expected \
			or kind not in ["colonist", "building"] or not (bool(hit.get("visible", false)) or managed):
		return {}
	return _offer_context_actions(hit)


func _execute_inspected_ground_action(action_id: String) -> Dictionary:
	var shown := _context_target
	_context_target = {}
	var live := inspect_target()
	if not _world_context_available() or shown.get("ground_context_action") != action_id \
			or live.get("ground_context_action") != action_id or live.get("actor_id") != shown.get("actor_id") \
			or live.get("tile") != shown.get("tile") or live.get("kind") != shown.get("kind"):
		return {"ok": false, "error": tr("Movement or selection changed. Open the menu again.")}
	var tile: Vector2i = shown.tile
	if action_id == "explore_frontier":
		return _execute_frontier_explore(tile, str(shown.actor_id))
	var ok := command_selected_move(ExplorationScript.tile_center_world(tile))
	return {"ok": ok, "error": "" if ok else tr("There is no route to that target")}


func _offer_context_actions(hit: Dictionary) -> Dictionary:
	_context_target = hit
	var payload := context_actions_for_target(hit)
	for action: Dictionary in (payload.get("actions", []) as Array):
		if str(action.get("id", "")) == "blueprint_hauling_work":
			_context_target["offered_blueprint_hauling_work"] = action.get("offer", {})
		elif str(action.get("id", "")) == "production_staffing_work":
			_context_target["offered_production_staffing_work"] = action.get("offer", {})
		elif str(action.get("id", "")) == "plan_drill_at_deposit":
			_context_target["offered_plan_drill_at_deposit"] = action.get("offer", {})
		elif str(action.get("id", "")) == "plan_from_ground_material":
			_context_target["offered_ground_material_plan"] = action.get("offer", {})
		elif str(action.get("id", "")) == "hunt_wildlife":
			_context_target["offered_hunt_wildlife"] = action.get("offer", {})
		elif str(action.get("id", "")) == "wildlife_observation":
			_context_target["offered_wildlife_observation"] = action.get("offer", {})
		elif str(action.get("id", "")) == "drive_wildlife":
			_context_target["offered_drive_wildlife"] = action.get("offer", {})
		elif str(action.get("id", "")) == "mark_ground_berry_stockpile":
			_context_target["offered_mark_ground_berry_stockpile"] = true
		elif str(action.get("id", "")) == "remove_stockpile_cell":
			_context_target["offered_remove_stockpile_cell"] = true
		elif str(action.get("id", "")) in ["shelter_inside_door", "release_shelter"]:
			_context_target["offered_shelter_order"] = action.get("offer", {})
		elif str(action.get("id", "")) == "nudge_wood_table":
			_context_target["offered_table_nudge"] = action.get("offer", {})
		elif str(action.get("id", "")) == "demolish_floor_beneath_furniture":
			_context_target["offered_floor_beneath_furniture"] = action.get("offer", {})
		elif str(action.get("id", "")) in ["plan_roof_tile", "plan_last_bedroom_roof"]:
			_context_target["offered_roof_tile"] = action.get("offer", {})
		elif str(action.get("id", "")) == "drop_one_own_carried":
			_context_target["offered_carried_one_drop"] = action.get("offer", {})
		elif str(action.get("id", "")) == "toggle_wood_stockpile_mode":
			_context_target["offered_wood_stockpile_mode"] = action.get("offer", {})
		elif str(action.get("id", "")) == "guard_until_clear":
			_context_target["offered_guard_until_clear"] = action.get("offer", {})
		elif str(action.get("id", "")) == "feed_downed":
			_context_target["offered_feed_downed"] = action.get("offer", {})
		elif str(action.get("id", "")) == "toggle_automatic_duty":
			_context_target["offered_automatic_duty"] = action.get("offer", {})
		elif str(action.get("id", "")) == "drop_own_carried_stack":
			_context_target["offered_carried_drop"] = action.get("offer", {})
		elif str(action.get("id", "")) == "bed_reassign_preference":
			_context_target["offered_bed_reassignment"] = action.get("offer", {})
		elif str(action.get("id", "")) == "bed_preference":
			_context_target["offered_bed_preference"] = action.get("offer", {})
		elif str(action.get("id", "")) in ["rest_at_bed", "recover_at_bed"]:
			var key := "offered_recovery_bed" if str(action.get("id", "")) == "recover_at_bed" else "offered_bed"
			_context_target[key + "_actor"] = str(action.get("actor_id", ""))
			_context_target[key] = str(action.get("building_id", ""))
		elif str(action.get("id", "")) == "selected_meal":
			_context_target["offered_selected_meal"] = action.duplicate()
		elif str(action.get("id", "")) == "selected_alternate_meal":
			_context_target["offered_selected_alternate_meal"] = action.get("offer", {}).duplicate()
		elif str(action.get("id", "")) == "selected_shared_meal":
			_context_target["offered_selected_shared_meal"] = action.duplicate()
		elif str(action.get("id", "")) == "cancel_selected_shared_plank":
			_context_target["offered_cancel_selected_shared_plank"] = action.get("offer", {})
		elif str(action.get("id", "")) == "cancel_selected_shared_iron":
			_context_target["offered_cancel_selected_shared_iron"] = action.get("offer", {})
		elif str(action.get("id", "")) == "start_selected_single_iron":
			_context_target["offered_start_selected_single_iron"] = action.get("offer", {})
		elif str(action.get("id", "")) == "selected_shared_iron":
			_context_target["offered_selected_shared_iron"] = action.get("offer", {})
		elif str(action.get("id", "")) == "selected_shared_copper":
			_context_target["offered_selected_shared_copper"] = action.get("offer", {})
		elif str(action.get("id", "")) == "start_selected_single_plank":
			_context_target["offered_start_selected_single_plank"] = action.get("offer", {})
		elif str(action.get("id", "")) == "selected_shared_plank":
			_context_target["offered_selected_shared_plank"] = action.get("offer", {})
		elif str(action.get("id", "")) == "cancel_personal_meal":
			_context_target["offered_cancel_personal_meal"] = action.get("order", {})
		elif str(action.get("id", "")) == "mark_nearby_ripe_berries":
			_context_target["offered_nearby_ripe_berries"] = (action.get("tiles", []) as Array).duplicate()
		elif str(action.get("id", "")) == "pick_one_berry_meal":
			_context_target["offered_named_berry_meal"] = action.get("offer", {})
		elif str(action.get("id", "")) in ["priority_berry_harvest", "carry_berry_harvest"]:
			_context_target["offered_berry_harvest_actor"] = str(action.get("actor_id", ""))
			if str(action.get("id", "")) == "carry_berry_harvest":
				_context_target["offered_berry_harvest_carry"] = true
		elif str(action.get("id", "")) == "fetch_seed_and_sow":
			_context_target["offered_fetch_seed_and_sow"] = action.get("offer", {})
		elif str(action.get("id", "")) == "sow_berry":
			_context_target["offered_sow_actor"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "stockpile_to_farm":
			_context_target["offered_stockpile_to_farm"] = true
		elif str(action.get("id", "")) == "cancel_named_sow":
			_context_target["offered_cancel_named_sow"] = action.get("offer", {})
		elif str(action.get("id", "")) == "stop_selected_tactical_move":
			_context_target["offered_selected_tactical_stop"] = action.get("orders", {})
		elif _is_ground_food_action(str(action.get("id", ""))):
			var foods: Dictionary = _context_target.get("offered_ground_foods", {})
			foods[action.id] = action.get("offer", {})
			_context_target["offered_ground_foods"] = foods
		elif str(action.get("id", "")) == "feed_bed_patient":
			_context_target["offered_feed_bed_patient"] = action.get("offer", {})
		elif str(action.get("id", "")) == "give_food":
			_context_target["offered_give_food"] = action.get("offer", {})
		elif str(action.get("id", "")) == "cooked_meal_preference":
			_context_target["offered_cooked_meal_preference"] = action.get("offer", {})
		elif str(action.get("id", "")) == "eat_own_food":
			_context_target["offered_eat_own_food"] = action.get("offer", {})
		elif str(action.get("id", "")) == "rest_here":
			_context_target["offered_rest_here"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "group_rest_here":
			_context_target["offered_group_rest"] = action.get("order", {})
		elif str(action.get("id", "")) == "undo_last_walk_waypoint":
			_context_target["offered_last_walk_waypoint"] = action.get("order", {})
		elif str(action.get("id", "")) == "stop_selected_walk":
			_context_target["offered_selected_walk_stop"] = action.get("order", {})
		elif str(action.get("id", "")) == "choose_ground_rest":
			_context_target["offered_ground_rest_actor"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "cancel_ground_rest":
			_context_target["offered_cancel_ground_rest"] = action.get("order", {})
		elif str(action.get("id", "")) == "cancel_chosen_bed":
			_context_target["offered_cancel_chosen_bed"] = action.get("order", {})
		elif str(action.get("id", "")) == "unmark_existing_berry_farm":
			_context_target["offered_unmark_existing_berry_farm"] = true
		elif str(action.get("id", "")) == "mark_existing_berry_farm":
			_context_target["offered_mark_existing_berry_farm"] = true
		elif str(action.get("id", "")) in ["farm_pause_tile", "farm_pause_harvest_tile"]:
			_context_target["offered_" + str(action.get("id", ""))] = action.get("offer", {})
		elif str(action.get("id", "")) == "remove_empty_farm_square":
			_context_target["offered_remove_empty_farm_square"] = true
		elif str(action.get("id", "")) == "cancel_priority_wood_haul":
			_context_target["offered_cancel_priority_wood_haul"] = action.get("order", {})
		elif str(action.get("id", "")) == "cancel_mine":
			_context_target["offered_cancel_mine"] = action.get("order", {})
		elif str(action.get("id", "")) in ["cancel_hunt", "cancel_hunt_at_prey"]:
			_context_target["offered_cancel_hunt"] = action.get("order", {})
		elif str(action.get("id", "")) == "single_timber_priority":
			_context_target["offered_single_timber_priority"] = action.get("offer", {})
		elif str(action.get("id", "")) in ["cancel_chop", "cancel_chop_at_tree"]:
			_context_target["offered_cancel_chop"] = action.get("order", {})
		elif str(action.get("id", "")) in ["cancel_personal_berry_harvest", "cancel_personal_berry_harvest_at_crop"]:
			_context_target["offered_cancel_personal_berry_harvest"] = action.get("order", {})
		elif str(action.get("id", "")) == "chop_tree":
			_context_target["offered_chop_actor"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "queue_next_chop":
			_context_target["offered_next_chop"] = action.get("offer", {})
		elif str(action.get("id", "")) == "group_mine":
			_context_target["offered_group_mine"] = action.get("offer", {})
		elif str(action.get("id", "")) == "group_chop_tree":
			_context_target["offered_group_tree_chop"] = action.get("offer", {})
		elif str(action.get("id", "")) in ["research", "research_optional"]:
			var offers: Dictionary = _context_target.get("offered_research", {})
			offers[str(action.get("id", ""))] = action.duplicate()
			_context_target["offered_research"] = offers
		elif str(action.get("id", "")) == "cancel_named_research":
			_context_target["offered_cancel_named_research"] = action.get("order", {})
		elif str(action.get("id", "")) == "automatic_research_focus":
			_context_target["offered_automatic_research_focus"] = action.get("order", {}).duplicate()
		elif str(action.get("id", "")).begins_with("plan_research_building:"):
			var options: Array = _context_target.get("offered_research_buildings", [])
			options.append(str(action.id).trim_prefix("plan_research_building:"))
			_context_target["offered_research_buildings"] = options
		elif str(action.get("id", "")) == "pickup":
			_context_target["offered_pickup_actor"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "pickup_cooking_ingredient":
			_context_target["offered_cooking_pickup"] = action.get("offer", {}).duplicate(true)
		elif str(action.get("id", "")) == "pickup_iron_ingots":
			_context_target["offered_pickup_iron_ingots"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "pickup_cooked_meal":
			_context_target["offered_pickup_cooked_meal"] = str(action.get("actor_id", ""))
		elif str(action.get("id", "")) == "priority_wood_haul":
			_context_target["offered_priority_wood_haul"] = action.duplicate()
		elif _is_personal_pantry_eat_action(str(action.get("id", ""))):
			var choices: Dictionary = _context_target.get("offered_eat_from_pantry", {})
			choices[str(action.get("id", ""))] = action.get("order", {}).duplicate()
			_context_target["offered_eat_from_pantry"] = choices
		elif str(action.get("id", "")) in ManualStorageIntakeScript.ACTIONS:
			_context_target["offered_pantry_deposit"] = action.duplicate()
		elif str(action.get("id", "")) == "demolish" and action.has("refund_offer"):
			_context_target["cancel_refund_offer"] = action.refund_offer.duplicate()
		elif str(action.get("id", "")) == "toggle_blueprint_auto_dispatch":
			_context_target["offered_blueprint_auto_dispatch"] = action.get("offer", {}).duplicate()
		elif str(action.get("id", "")) == "automatic_construction_priority":
			_context_target["offered_construction_preference"] = action.get("offer", {})
		elif str(action.get("id", "")) == "repair_wall_repeat":
			_context_target["offered_repair_wall_repeat"] = action.get("offer", {})
		elif str(action.get("id", "")) == "repair_wood_wall":
			_context_target["offered_repair_wood_wall"] = action.get("offer", {})
		elif str(action.get("id", "")) == "prioritize_build":
			_context_target["offered_prioritize_build"] = action
		elif str(action.get("id", "")) == "cancel_named_build":
			_context_target["offered_cancel_named_build"] = action.get("order", {})
		elif str(action.get("id", "")) == "deliver_blueprint":
			_context_target["offered_blueprint_delivery"] = action
		elif str(action.get("id", "")) == "fetch_blueprint_logs":
			_context_target["offered_blueprint_log_fetch"] = action.get("offer", {})
		elif str(action.get("id", "")) == "fetch_blueprint_planks":
			_context_target["offered_blueprint_plank_fetch"] = action.get("offer", {})
		elif str(action.get("id", "")) == "cancel_named_blueprint_log_fetch":
			_context_target["offered_cancel_blueprint_log_fetch"] = action.get("offer", {})
		elif str(action.get("id", "")) == "retrieve":
			_context_target["offered_retrieve_item"] = str(action.get("retrieve_item", ""))
			_context_target["offered_retrieve_building"] = str(action.get("building_id", ""))
		elif str(action.get("id", "")).begins_with("retrieve_authored:"):
			var offers: Dictionary = _context_target.get("offered_retrieve_authored", {})
			offers[str(action.id)] = action.duplicate()
			_context_target["offered_retrieve_authored"] = offers
		elif str(action.get("id", "")).begins_with("retrieve_batch_"):
			var offers: Dictionary = _context_target.get("offered_retrieve_batches", {})
			offers[str(action.id)] = action.duplicate()
			_context_target["offered_retrieve_batches"] = offers
		elif str(action.get("id", "")) == "pack_pantry_ration":
			_context_target["offered_pantry_ration"] = action.get("offer", {}).duplicate()
		elif str(action.get("id", "")) == "retrieve_pantry_meal":
			_context_target["offered_retrieve_pantry_meal"] = action.duplicate()
		elif str(action.get("id", "")) == "selected_authored_batch":
			_context_target["offered_selected_authored_batch"] = action.get("offer", {}).duplicate()
		elif str(action.get("id", "")) in ["retrieve_iron_cargo", "retrieve_copper_cargo"]:
			_context_target["offered_" + str(action.id)] = action.duplicate()
		elif str(action.get("id", "")) == "retrieve_plank":
			_context_target["offered_retrieve_plank_building"] = str(action.get("building_id", ""))
		elif str(action.get("id", "")).begins_with("wood_intake_"):
			var offers: Dictionary = _context_target.get("offered_wood_intake", {})
			offers[str(action.get("id", ""))] = action.duplicate()
			_context_target["offered_wood_intake"] = offers
		elif str(action.get("id", "")).begins_with("pantry_"):
			_context_target["offered_pantry"] = str(action.get("building_id", ""))
		elif str(action.get("id", "")) in ["circuit_close", "circuit_open"]:
			_context_target["offered_isolator"] = action.duplicate()
		elif str(action.get("id", "")) == "wildlife_door_passage":
			_context_target["offered_wildlife_door"] = action.get("offer", {})
		elif str(action.get("id", "")).begins_with("industrial_scan_once:"):
			var scans: Dictionary = _context_target.get("offered_targeted_scan", {})
			scans[str(action.id)] = str(action.get("building_id", ""))
			_context_target["offered_targeted_scan"] = scans
		elif str(action.get("id", "")) == "industrial_drill_once":
			_context_target["offered_industrial_drill_once"] = action.get("offer", {})
		elif str(action.get("id", "")) in ["power_priority_normal", "power_priority_high"]:
			_context_target["offered_power_priority"] = action.duplicate()
		elif str(action.get("id", "")).begins_with("industrial_power_"):
			_context_target["offered_industrial_power_building"] = str(action.get("building_id", ""))
		elif str(action.get("id", "")) == "finish_current_alternate":
			_context_target["offered_finish_current_alternate"] = action.get("offer", {})
		elif str(action.get("id", "")) == "discard_paused_batch":
			_context_target["offered_discard_paused_batch"] = action.get("offer", {})
		elif str(action.get("id", "")).begins_with("alternate_recipe:") \
				or str(action.get("id", "")).begins_with("alternate_recipe_4:"):
			var alternate_offers: Dictionary = _context_target.get("alternate_recipe_offers", {})
			alternate_offers[str(action.id)] = str(action.get("building_id", ""))
			_context_target["alternate_recipe_offers"] = alternate_offers
		elif str(action.get("id", "")) == "plank_reserve_change":
			_context_target["offered_plank_reserve_change"] = action.duplicate()
		elif str(action.get("id", "")) in ["plank_reserve_start", "plank_reserve_stop"]:
			_context_target["offered_plank_reserve"] = action.duplicate()
		elif str(action.get("id", "")) == "production_toggle":
			_context_target["offered_production_toggle"] = str(action.get("intent", ""))
		if str(action.get("id", "")).begins_with("production_"):
			_context_target["offered_production_building"] = str(action.get("building_id", ""))
	if _context_target.has("offered_production_building"):
		_context_target["bill_snapshot"] = WorkshopOrders.snapshot(colony, _context_target.offered_production_building)
	return payload


## This only arbitrates the final cell of a new ordinary world click. People
## are never inserted into walkability: crossing the same doorway or reaching
## somebody for work or rescue is unrelated to this destination promise.
func _ordinary_click_goal_taken(tile: Vector2i) -> bool:
	if colony == null or not is_instance_valid(_selected) or _selected.call("world_tile") == tile:
		return false
	for actor in _colonists:
		if actor == _selected or not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
				or not bool(actor.get("has_move_target")) or not bool(actor.get("path_active")) \
				or bool(actor.get("has_work_target")) or str(actor.get("work_source")) != "manual" \
				or actor.get("path_goal_tile") != tile:
			continue
		var id := str(actor.get("stable_id"))
		if bool(colony.call("is_alive", id)) and not _combat_orders.has(id) \
				and not _manual_claims.has(id) and not _auto_assignments.has(id):
			return true
	return false


## A per-order projection for the existing A*: only current observations
## (or a real attempted edge) may consult live walkability.
class PlayerKnowledgeWalk extends RefCounted:
	var world: Node
	var edge_blocked: Dictionary = {}

	func begin_query() -> void:
		world.walkability.begin_query()

	func end_query() -> void:
		world.walkability.end_query()

	func check(tile: Vector2i) -> Dictionary:
		if world._outside_world(tile):
			return {"available": true, "walkable": false}
		if world.tile_state(tile) == ExplorationScript.VISIBLE:
			return world.tile_walkability(tile)
		if edge_blocked.has(tile):
			return {"available": true, "walkable": false}
		var remembered: int = world.fog.state.get_remembered_terrain(tile)
		return {"available": true, "walkable": remembered != ChunkGeneratorScript.TERRAIN_OCEAN}

	func replan(here: Vector2i, waypoint: Vector2i, goal: Vector2i, budget: int) -> Dictionary:
		var cells := [waypoint]
		if here.x != waypoint.x and here.y != waypoint.y:
			cells.append(Vector2i(here.x, waypoint.y))
			cells.append(Vector2i(waypoint.x, here.y))
		for cell: Vector2i in cells:
			var actual: Dictionary = world.tile_walkability(cell)
			if not bool(actual.get("available", false)):
				return {"ok": false, "status": "data_unavailable"}
			if not bool(actual.get("walkable", false)):
				edge_blocked[cell] = true
		var search: Object = NavigationServiceScript.new()
		search.configure(self)
		return search.find_path(here, goal, budget)


func _command_player_knowledge_walk(world_pos: Vector2, goal: Vector2i) -> bool:
	if not is_instance_valid(_selected) or fog == null or fog.state == null or walkability == null:
		return false
	var projection := PlayerKnowledgeWalk.new()
	projection.world = self
	var search: Object = NavigationServiceScript.new()
	search.configure(projection)
	var result: Dictionary = search.find_path(_selected.call("world_tile"), goal, MOVE_PATH_BUDGET)
	if not bool(result.get("ok", false)):
		var status := str(result.get("status", ""))
		if status in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]:
			show_toast(tr("There is no route to that target"))
		else:
			show_toast(tr("Movement blocked. Issue a new move order."))
		return false
	return _dispatch_selected_walk(result.get("path", []), world_pos, goal,
		Callable(), projection)


func _right_click_at_screen(screen_pos: Vector2, shift: bool = false) -> void:
	if _combat_pending != "":
		var target_tile: Vector2i = ExplorationScript.world_pos_to_tile(screen_to_world(screen_pos))
		if _outside_world(target_tile):
			show_toast(tr(WORLD_EDGE_HINT))
			return
		if tile_state(target_tile) == ExplorationScript.VISIBLE:
			var order: String = _combat_pending
			_combat_pending = ""
			var count: int = issue_combat_position(order, target_tile)
			show_toast(tr("Combat orders issued: %d") % count)
		else:
			show_toast(tr("Choose visible ground"))
		return
	var payload: Dictionary = context_actions_at_screen(screen_pos)
	var target: Dictionary = payload.get("target", {}) as Dictionary
	var clicked: Vector2i = ExplorationScript.world_pos_to_tile(screen_to_world(screen_pos))
	var knowledge: int = tile_state(clicked)
	if not shift and selected_colonist_ids().size() == 1 and not _outside_world(clicked) \
			and (knowledge == ExplorationScript.UNEXPLORED or (knowledge == ExplorationScript.EXPLORED \
			and (payload.get("actions", []) as Array).is_empty())):
		_context_target = {}
		_command_player_knowledge_walk(screen_to_world(screen_pos), clicked)
		return
	# Only the original one-click move target can be queued. Shift does not
	# turn resource, building, or fog clicks into another kind of order.
	var open_ground := str(target.get("kind", "")) == "tile" and bool(target.get("visible", false)) \
		and bool(target.get("walkable", false)) and (payload.get("actions", []) as Array).is_empty()
	if shift:
		if open_ground:
			_enqueue_walk_waypoint(target.get("tile", Vector2i.ZERO))
		else:
			show_toast(tr("Choose visible ground"))
		_context_target = {}
		return
	if open_ground:
		var group: Array[String] = selected_colonist_ids()
		if group.size() > 1:
			var moves := command_formation_move(group, target.get("tile", Vector2i.ZERO))
			var count: int = (moves["destinations"] as Dictionary).size()
			if count == 0:
				show_toast(tr("There is no route to that target"))
			else:
				show_toast(tr("Move orders: %d of %d colonists") % [count, int(moves["requested"])])
		elif group.size() == 1:
			if _ordinary_click_goal_taken(target.get("tile", Vector2i.ZERO)):
				show_toast(tr("Another resident is heading there. Choose a nearby tile."))
			elif not command_selected_move(screen_to_world(screen_pos)):
				show_toast(tr("There is no route to that target"))
		return
	if _hud != null and _hud.has_method("open_context_menu"):
		_hud.call("open_context_menu", payload, screen_pos)


## Execute through the same controller methods the old hotkeys and right-click
## dispatcher use. Re-query first so a stale menu can never act on a target that
## became invisible, unreachable or empty while the menu was open.
func execute_context_action(action_id: String) -> Dictionary:
	if _context_target.is_empty():
		return {"ok": false, "error": "no context target"}
	if _context_target.has("ground_context_action"):
		return _execute_inspected_ground_action(action_id)
	if action_id.begins_with("alternate_recipe:") or action_id.begins_with("alternate_recipe_4:"):
		var snapshot := _context_target
		_context_target = {}
		var offer: Dictionary = snapshot.get("alternate_recipe_offers", {})
		var id := str(offer.get(action_id, ""))
		var four := action_id.begins_with("alternate_recipe_4:")
		var recipe := action_id.trim_prefix("alternate_recipe_4:" if four else "alternate_recipe:")
		if _alternate_batch_available(id, snapshot.get("tile", Vector2i.ZERO), recipe) \
				and bool(colony.call("start_alternate_production", id, recipe, 4 if four else 1)):
			_failed_targets.erase("produce:" + id)
			return {"ok": true, "error": ""}
		var changed := tr("Production order changed. Open the menu again.")
		show_toast(changed)
		return {"ok": false, "error": changed}
	if action_id == "selected_authored_batch":
		return _execute_named_authored_batch()
	if action_id.begins_with("industrial_scan_once:"):
		var snapshot := _context_target
		_context_target = {}
		var offered := str((snapshot.get("offered_targeted_scan", {}) as Dictionary).get(action_id, ""))
		var picked := selected_colonist_id()
		if str(snapshot.get("actor_id", "")) != picked or not _can_offer_targeted_scan(offered, picked):
			return {"ok": false, "error": tr("Scanner or selected resident changed. Open the menu again.")}
		return command_selected_industrial(offered, false, action_id.trim_prefix("industrial_scan_once:"))
	if action_id == "feed_downed":
		return _execute_feed_downed()
	if action_id == "blueprint_hauling_work":
		var shown: Dictionary = _context_target.get("offered_blueprint_hauling_work", {})
		_context_target = {}
		if not shown.is_empty() and shown == _blueprint_hauling_work_entry(str(shown.site)):
			return {"ok": true, "work_resident": shown.resident}
		return {"ok": false, "error": tr("Materials or blueprint changed. Open the menu again.")}
	if action_id == "production_staffing_work":
		var shown: Dictionary = _context_target.get("offered_production_staffing_work", {})
		_context_target = {}
		if not shown.is_empty() and shown == _production_work_entry(str(shown.site)):
			return {"ok": true, "work_resident": shown.resident, "work_job": WorkSettings.JOB_PRODUCTION}
		return {"ok": false, "error": tr("Production order changed. Open the menu again.")}
	if action_id == "plan_drill_at_deposit":
		var shown: Dictionary = _context_target.get("offered_plan_drill_at_deposit", {})
		_context_target = {}
		var tile: Vector2i = shown.get("tile", Vector2i.ZERO)
		if shown.is_empty() or shown != _deep_drill_deposit_offer(tile):
			return {"ok": false, "error": tr("Deposit or build site changed. Open the menu again.")}
		var result := choose_building(BuildingTypesScript.TYPE_DEEP_DRILLER)
		if bool(result.get("ok", false)):
			_deposit_preview_origin = tile
			architect.call("set_origin", tile)
		return result
	if action_id == "plan_from_ground_material":
		var offer: Dictionary = _context_target.get("offered_ground_material_plan", {})
		_context_target = {}
		if not offer.is_empty() and offer == _unique_bill_from_visible_pile(offer.tile):
			return choose_building(str(offer.type))
		return {"ok": false, "error": tr("Materials or blueprint changed. Open the menu again.")}
	if action_id == "hunt_wildlife":
		return _execute_wild_hunt()
	if action_id == "wildlife_observation":
		return _execute_wildlife_observation()
	if action_id == "drive_wildlife":
		return _execute_drive_wildlife()
	if action_id == "wildlife_door_passage":
		return _execute_wildlife_door_passage()
	if action_id in ["portrait_camera_follow", "portrait_camera_unfollow"]:
		return _execute_portrait_camera_follow(action_id)
	if action_id == "bed_reassign_preference":
		return _execute_bed_reassignment()
	if action_id == "bed_preference":
		return _execute_bed_preference()
	if action_id == "industrial_drill_once":
		var shown: Dictionary = _context_target.get("offered_industrial_drill_once", {})
		_context_target = {}
		if shown.is_empty() or shown != _drill_once_offer(str(shown.site)):
			return {"ok": false, "error": tr("The drill order changed. Open the menu again.")}
		return command_selected_industrial(str(shown.site), true)
	if action_id == "finish_current_alternate":
		var offer: Dictionary = _context_target.get("offered_finish_current_alternate", {}).duplicate()
		_context_target = {}
		if not offer.is_empty():
			var live := _finish_current_alternate_offer(str(offer.site), offer.tile)
			var offered_progress := float(offer.get("progress", 0.0))
			var live_progress := float(live.get("progress", 0.0))
			# Normal progress may grow while a player reads the menu. A reset,
			# a new batch, a moved target or a changed worker are different.
			offer.erase("progress")
			live.erase("progress")
			if live == offer and live_progress >= offered_progress \
					and bool(colony.call("finish_current_alternate", str(offer.site), str(offer.recipe), int(offer.left))):
				return {"ok": true, "error": ""}
		var changed := tr("Production order changed. Open the menu again.")
		show_toast(changed)
		return {"ok": false, "error": changed}
	if action_id == "discard_paused_batch":
		var batch: Dictionary = _context_target.get("offered_discard_paused_batch", {})
		_context_target = {}
		if not batch.is_empty() and _paused_batch_discard_offer(batch.id, batch.tile) == batch \
				and bool(colony.call("discard_paused_batch", batch.id)):
			return {"ok": true, "error": ""}
		var changed := tr("Production order changed. Open the menu again.")
		show_toast(changed)
		return {"ok": false, "error": changed}
	if action_id == "unmark_existing_berry_farm":
		var farm_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		var was_offered := bool(_context_target.get("offered_unmark_existing_berry_farm", false))
		_context_target = {}
		var changed := mark_farm_rect(farm_tile, farm_tile, true) \
			if was_offered and _can_unmark_existing_berry_farm(farm_tile) else 0
		show_toast(tr("Growing zone tiles changed: %d") % changed)
		return {"ok": changed == 1, "error": ""}
	if action_id == "mark_existing_berry_farm":
		var farm_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		var was_offered := bool(_context_target.get("offered_mark_existing_berry_farm", false))
		_context_target = {}
		var changed := mark_farm_rect(farm_tile, farm_tile, false) \
			if was_offered and _can_mark_existing_berry_farm(farm_tile) else 0
		show_toast(tr("Growing zone tiles changed: %d") % changed)
		return {"ok": changed == 1, "error": ""}
	if action_id == "single_timber_priority":
		var timber: Dictionary = _context_target.get("offered_single_timber_priority", {})
		_context_target = {}
		var changed := mark_timber_rect(timber.tile, timber.tile, timber.erase) \
			if not timber.is_empty() and _single_timber_priority_offer(timber.tile) == timber else 0
		show_toast(tr("Timber marks changed: %d") % changed)
		return {"ok": changed == 1, "error": ""}
	if action_id == "pick_one_berry_meal":
		return _execute_named_berry_meal()
	if _is_ground_food_action(action_id):
		return _execute_ground_meal_order(action_id)
	if action_id == "feed_bed_patient":
		return _execute_feed_bed_patient()
	if action_id == "give_food":
		return _execute_give_food()
	if action_id == "cooked_meal_preference":
		return _execute_cooked_meal_preference()
	if action_id == "eat_own_food":
		return _execute_carried_food_order()
	if action_id == "drop_one_own_carried":
		var shown_one: Dictionary = _context_target.get("offered_carried_one_drop", {})
		_context_target = {}
		if shown_one.is_empty() or shown_one != _carried_one_drop_offer(str(shown_one.get("resident", ""))):
			return {"ok": false, "error": tr("Carried stack changed. Open the menu again.")}
		return drop_cargo_for(str(shown_one.resident), shown_one.tile, true, 1)
	if action_id == "toggle_automatic_duty":
		return _execute_toggle_automatic_duty()
	if action_id == "drop_own_carried_stack":
		var shown: Dictionary = _context_target.get("offered_carried_drop", {})
		_context_target = {}
		if shown.is_empty() or _carried_drop_offer(str(shown.get("resident", ""))) != shown:
			return {"ok": false, "error": tr("Carried stack changed. Open the menu again.")}
		return command_selected_drop()
	if action_id == "toggle_wood_stockpile_mode":
		return _execute_wood_stockpile_mode()
	if action_id == "guard_until_clear":
		var guard: Dictionary = _context_target.get("offered_guard_until_clear", {})
		_context_target = {}
		if not guard.is_empty() and guard == _local_guard_offer(guard.tile) \
				and issue_combat_position("hold_until_clear", guard.tile) > 0:
			return {"ok": true, "error": ""}
		var error := tr("The guard position or visible threat changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	if action_id == "stockpile_to_farm":
		return _execute_convert_stockpile_to_farm()
	if action_id in ["plan_roof_tile", "plan_last_bedroom_roof"]:
		var old_target := _context_target
		_context_target = {}
		var roof_offer: Dictionary = old_target.get("offered_roof_tile", {})
		var live := _bedroom_last_roof(old_target) if action_id == "plan_last_bedroom_roof" else _roof_repair_offer(old_target)
		if roof_offer.is_empty() or live != roof_offer:
			var refused := tr("Roof site changed. Open the menu again.")
			show_toast(refused)
			return {"ok": false, "error": refused}
		var placed: Dictionary = colony.call("place_blueprint", BuildingTypesScript.TYPE_WOOD_ROOF, roof_offer.tile)
		if bool(placed.get("ok", false)):
			_record_player_action("blueprint")
		else:
			show_toast(PlayerTextScript.feedback(str(placed.get("error", ""))))
		return placed
	if action_id in ["shelter_inside_door", "release_shelter"]:
		return _execute_shelter_order(action_id == "release_shelter")
	if action_id == "nudge_wood_table":
		var offered_table: Dictionary = _context_target.get("offered_table_nudge", {})
		_context_target = {}
		if not offered_table.is_empty() and _table_nudge_offer(str(offered_table.id)) == offered_table \
				and bool(colony.call("nudge_wood_table", str(offered_table.id), offered_table.source, offered_table.target)):
			return {"ok": true, "error": ""}
		var changed := tr("Table, resident or destination changed. Open the menu again.")
		show_toast(changed)
		return {"ok": false, "error": changed}
	if action_id == "demolish_floor_beneath_furniture":
		var offer: Dictionary = _context_target.get("offered_floor_beneath_furniture", {})
		_context_target = {}
		if offer.is_empty() or _floor_beneath_furniture(offer.tile, str(offer.furniture)) != offer:
			var error := tr("Floor changed. Open the menu again.")
			show_toast(error)
			return {"ok": false, "error": error}
		var floor_id := str(offer.floor)
		var removed := demolish_building(floor_id)
		if not removed:
			var error := _demolition_refusal_reason(floor_id)
			show_toast(PlayerTextScript.feedback(error))
			return {"ok": false, "error": error}
		return {"ok": true, "error": ""}
	if action_id == "chop_tree":
		return _execute_tree_chop()
	if action_id == "queue_next_chop":
		return _execute_next_chop()
	if action_id == "group_mine":
		return _execute_group_mine()
	if action_id == "group_chop_tree":
		return _execute_group_tree_chop()
	if action_id == "rest_here":
		var actor_id := str(_context_target.get("offered_rest_here", ""))
		_context_target = {}
		if not _can_rest_here(actor_id):
			return {"ok": false, "error": tr("action not available")}
		_selected.call("start_rest")
		_note(actor_id, "")
		return {"ok": true, "error": ""}
	if action_id == "group_rest_here":
		return _execute_group_rest()
	if action_id == "undo_last_walk_waypoint":
		return _execute_undo_last_walk_waypoint()
	if action_id == "stop_selected_walk":
		return _execute_selected_walk_stop()
	if action_id == "portrait_stop_group_walk":
		return _execute_selected_walk_stop(true)
	if action_id == "choose_ground_rest":
		return _begin_ground_rest_tool()
	if action_id == "cancel_ground_rest":
		return _execute_cancel_ground_rest()
	if action_id == "cancel_chosen_bed":
		return _execute_cancel_chosen_bed()
	if action_id == "cancel_priority_wood_haul":
		return _execute_cancel_priority_wood_haul()
	if action_id == "cancel_mine":
		return _execute_cancel_mine()
	if action_id in ["cancel_hunt", "cancel_hunt_at_prey"]:
		return _execute_cancel_hunt(action_id == "cancel_hunt_at_prey")
	if action_id in ["cancel_chop", "cancel_chop_at_tree"]:
		return _execute_cancel_chop(action_id == "cancel_chop_at_tree")
	if action_id in ["cancel_personal_berry_harvest", "cancel_personal_berry_harvest_at_crop"]:
		return _execute_cancel_personal_berry_harvest(action_id == "cancel_personal_berry_harvest_at_crop")
	if action_id in ["farm_pause_tile", "farm_pause_harvest_tile"]:
		return _execute_farm_pause_tile(action_id == "farm_pause_harvest_tile")
	if action_id == "remove_empty_farm_square":
		return _execute_remove_empty_farm_square()
	if action_id == "mark_nearby_ripe_berries":
		return _execute_mark_nearby_ripe_berries()
	if action_id == "stop_selected_tactical_move":
		var clicked := str(_context_target.get("id", ""))
		var offered: Dictionary = _context_target.get("offered_selected_tactical_stop", {})
		var portrait_only := bool(_context_target.get("portrait_movement_only", false))
		_context_target = {}
		return _stop_selected_tactical_move(clicked, offered, portrait_only)
	if action_id in ["priority_berry_harvest", "carry_berry_harvest"]:
		return _execute_priority_berry_harvest(action_id == "carry_berry_harvest")
	if action_id == "fetch_seed_and_sow":
		return _execute_fetch_seed_and_sow()
	if action_id == "cancel_named_sow":
		return _execute_cancel_named_sow()
	if action_id == "selected_meal":
		return _execute_selected_meal_context()
	if action_id == "selected_alternate_meal":
		return _execute_named_alternate_meal()
	if action_id == "selected_shared_meal":
		return _execute_selected_meal_context(true)
	if action_id == "cancel_selected_shared_plank":
		return _execute_cancel_named_plank()
	if action_id == "cancel_selected_shared_iron":
		return _execute_cancel_named_plank(true)
	if action_id == "start_selected_single_iron":
		return _execute_named_iron(true)
	if action_id == "selected_shared_iron":
		return _execute_named_iron()
	if action_id == "selected_shared_copper":
		return _execute_named_iron(false, RecipeTypesScript.RECIPE_COPPER_INGOT)
	if action_id == "start_selected_single_plank":
		return _execute_named_plank(true)
	if action_id == "selected_shared_plank":
		return _execute_named_plank()
	if action_id == "cancel_personal_meal":
		return _execute_cancel_personal_meal()
	if action_id == "priority_wood_haul":
		var order: Dictionary = _context_target.get("offered_priority_wood_haul", {})
		_context_target = {}
		return _command_priority_wood_haul(order)
	if action_id == "pickup_cooking_ingredient":
		var offered: Dictionary = _context_target.get("offered_cooking_pickup", {})
		_context_target = {}
		if offered.is_empty() or _cooking_pickup_offer(offered.tile, offered.actor) != offered:
			return {"ok": false, "error": tr("Pickup order changed. Open the menu again.")}
		return command_selected_pickup(offered.tile, false, false, offered)
	if action_id == "pickup_iron_ingots":
		var ingot_picker := str(_context_target.get("offered_pickup_iron_ingots", ""))
		var ingot_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		_context_target = {}
		if ingot_picker.is_empty() or selected_colonist_ids() != [ingot_picker]:
			return {"ok": false, "error": tr("Pickup order changed. Open the menu again.")}
		return command_selected_pickup(ingot_tile, false, true)
	if action_id == "pickup_cooked_meal":
		var meal_picker := str(_context_target.get("offered_pickup_cooked_meal", ""))
		var meal_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		_context_target = {}
		if meal_picker.is_empty() or selected_colonist_ids() != [meal_picker]:
			return {"ok": false, "error": tr("Pickup order changed. Open the menu again.")}
		return command_selected_pickup(meal_tile, true)
	if action_id == "pickup":
		var offered_actor := str(_context_target.get("offered_pickup_actor", ""))
		var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		_context_target = {}
		var result := {"ok": false, "error": "Pickup order changed. Open the menu again."}
		if not offered_actor.is_empty() and selected_colonist_ids() == [offered_actor]:
			result = command_selected_pickup(tile)
		if not bool(result.get("ok", false)):
			show_toast(PlayerTextScript.feedback(str(result.get("error", ""))))
		return result
	if action_id == "cancel_named_research":
		return _execute_cancel_named_research()
	if action_id == "automatic_research_focus":
		return _execute_automatic_research_focus()
	if action_id.begins_with("plan_research_building:"):
		return _execute_plan_research_building(action_id)
	if action_id == "cancel_named_build":
		return _execute_cancel_named_build()
	if action_id == "toggle_blueprint_auto_dispatch":
		var offer: Dictionary = _context_target.get("offered_blueprint_auto_dispatch", {})
		var live := _blueprint_auto_dispatch_offer(_context_target)
		_context_target = {}
		if not offer.is_empty() and offer == live:
			var paused := not bool(offer.paused)
			if bool(colony.call("set_blueprint_auto_dispatch_paused", str(offer.site), paused)):
				show_toast(tr("New automatic jobs paused. Existing and manual jobs can finish.") if paused
					else tr("New automatic jobs resumed here."))
				return {"ok": true, "error": ""}
		return {"ok": false, "error": tr("Materials or blueprint changed. Open the menu again.")}
	if action_id == "automatic_construction_priority":
		var offer: Dictionary = _context_target.get("offered_construction_preference", {})
		var current := _construction_preference_offer(_context_target)
		_context_target = {}
		if not offer.is_empty() and offer == current:
			var next := "" if str(offer.site) == str(offer.current) else str(offer.site)
			if bool(colony.call("set_preferred_construction_site", next)):
				return {"ok": true, "error": ""}
		var error := tr("Materials or blueprint changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	if action_id == "cancel_named_blueprint_log_fetch":
		var offer: Dictionary = _context_target.get("offered_cancel_blueprint_log_fetch", {})
		_context_target = {}
		if offer.is_empty() or _cancel_named_blueprint_log_fetch_offer(str(offer.get("site", ""))) != offer:
			var error := tr("Materials or blueprint changed. Open the menu again.")
			show_toast(error)
			return {"ok": false, "error": error}
		_selected.call("stop")
		_release_auto(_selected)
		_note(str(offer.actor), "")
		show_toast(tr("Plank delivery canceled. Blueprint and cargo unchanged.")
			if offer.item == ItemTypesScript.ID_WOOD_PLANK else tr("Log delivery canceled. Blueprint and cargo unchanged."))
		return {"ok": true, "error": ""}
	if action_id in ["fetch_blueprint_logs", "fetch_blueprint_planks"]:
		var planks := action_id == "fetch_blueprint_planks"
		var offer: Dictionary = _context_target.get("offered_blueprint_plank_fetch" if planks else "offered_blueprint_log_fetch", {})
		_context_target = {}
		var item := ItemTypesScript.ID_WOOD_PLANK if planks else ItemTypesScript.ID_WOOD_LOG
		var fetch := _selected_blueprint_log_fetch(str(offer.get("building", "")), item)
		if not offer.is_empty() and _blueprint_log_fetch_identity(fetch) == offer \
				and _assign_work(_selected, str(offer.actor_id), fetch):
			var trip: Dictionary = _auto_assignments[str(offer.actor_id)]
			_named_blueprint_log_ticket += 1
			trip["fixed_blueprint_logs"] = offer.duplicate()
			trip["named_blueprint_log_ticket"] = _named_blueprint_log_ticket
			_note(str(offer.actor_id), tr("Fetching planks for this blueprint") if planks else tr("Fetching logs for this blueprint"))
			return {"ok": true, "error": ""}
		var error := tr("Materials or blueprint changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	if action_id in ["repair_wood_wall", "repair_wall_repeat"]:
		return _execute_wall_repair_order(action_id == "repair_wall_repeat")
	if action_id == "prioritize_build":
		var result := _execute_prioritize_build()
		if not bool(result.get("ok")):
			show_toast(str(result.get("error", "")))
		return result
	if _is_personal_pantry_eat_action(action_id):
		return _execute_personal_pantry_meal(action_id)
	if action_id in ManualStorageIntakeScript.ACTIONS:
		var order: Dictionary = _context_target.get("offered_pantry_deposit", {})
		_context_target = {}
		if str(order.get("id", "")) != action_id:
			return {"ok": false, "error": tr("action not available")}
		var result := _command_pantry_deposit(order)
		if not bool(result.get("ok")):
			show_toast(PlayerTextScript.feedback(str(result.get("error", ""))))
		return result
	if action_id.begins_with("retrieve_authored:"):
		return _execute_authored_retrieval(action_id)
	if action_id in ["retrieve_iron_cargo", "retrieve_copper_cargo"]:
		var offered: Dictionary = _context_target.get("offered_" + action_id, {})
		_context_target = {}
		var ingot := ItemTypesScript.ID_COPPER_INGOT if action_id == "retrieve_copper_cargo" else ItemTypesScript.ID_IRON_INGOT
		var live := _ingot_cargo_retrieval_offer(str(offered.get("building_id", "")), str(offered.get("actor", "")), ingot)
		if offered.is_empty() or live != offered:
			return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
		return command_retrieve_from_storage(str(live.building_id), int(live.count), ingot, true)
	if action_id == "retrieve_plank":
		return _execute_wood_plank_retrieval()
	if action_id == "pack_pantry_ration":
		return _execute_pantry_ration()
	if action_id == "retrieve_pantry_meal":
		return _execute_pantry_meal_retrieval()
	if action_id.begins_with("retrieve_batch_"):
		return _execute_wood_retrieve_batch(action_id)
	if action_id == "retrieve":
		var storage := str(_context_target.get("offered_retrieve_building", ""))
		if not storage.is_empty() and (colony == null \
				or not _building_visible(colony.call("get_building", storage) as Dictionary)):
			_context_target = {}
			return {"ok": false, "error": "Not currently visible"}
	var production_click := action_id.begins_with("production_")
	var offered_building := str(_context_target.get("offered_production_building", ""))
	if production_click and (not _managed_workshop(offered_building, _context_target.tile) \
			or _context_target.get("bill_snapshot", {}) != WorkshopOrders.snapshot(colony, offered_building)):
		_context_target = {}
		return {"ok": false, "error": tr("Production order changed. Open the menu again.")}
	if action_id == "explore_frontier":
		var explore_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		var explore_actor := str(_context_target.get("actor_id", ""))
		_context_target = {}
		return _execute_frontier_explore(explore_tile, explore_actor)
	if action_id == "move_to_tile":
		var open_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
		if _outside_world(open_tile) or tile_state(open_tile) != ExplorationScript.VISIBLE:
			_context_target = {}
			return {"ok": false, "error": "Not currently visible"}
		if str(_context_target.get("kind", "")) == "item":
			var offered_actor := str(_context_target.get("actor_id", ""))
			if offered_actor.is_empty() or selected_colonist_ids() != [offered_actor] or not is_tile_walkable(open_tile):
				_context_target = {}
				return {"ok": false, "error": tr("action not available")}
	var payload: Dictionary = context_actions_for_target(_context_target)
	var chosen: Dictionary = {}
	for action_v in (payload.get("actions", []) as Array):
		var action: Dictionary = action_v as Dictionary
		if str(action.get("id", "")) == action_id:
			chosen = action
			break
	if chosen.is_empty():
		var notes: Array = payload.get("notes", []) as Array
		return {"ok": false, "error": str(notes[0]) if not notes.is_empty() else "action not available"}
	if production_click and str(chosen.get("building_id", "")) != offered_building:
		_context_target = {}
		return {"ok": false, "error": "action not available"}
	var ok: bool = false
	var error: String = ""
	match action_id:
		"move_to_tile":
			ok = command_selected_move(ExplorationScript.tile_center_world(chosen.get("tile", Vector2i.ZERO)))
			if not ok:
				error = "There is no route to that target"
		"mark_ground_berry_stockpile":
			var tile: Vector2i = chosen.get("tile", Vector2i.ZERO)
			ok = bool(_context_target.get("offered_mark_ground_berry_stockpile", false)) \
				and _can_mark_ground_berries_as_stockpile(tile) and mark_stockpile_rect(tile, tile, false) == 1
			if not ok:
				error = tr("action not available")
		"remove_stockpile_cell":
			var tile: Vector2i = chosen.get("tile", Vector2i.ZERO)
			# This removes only a visible designation; ground goods remain loose.
			ok = bool(_context_target.get("offered_remove_stockpile_cell", false)) \
				and mark_stockpile_rect(tile, tile, true) == 1
			if not ok:
				error = tr("action not available")
		"mark_berry_harvest":
			var tile: Vector2i = chosen.get("tile", Vector2i.ZERO)
			# Designation can wait for ripening; _berry_candidates still checks
			# maturity before dispatch. Reject hidden, missing or already marked patches.
			if not _forage_info(tile).is_empty() and not work_settings.berry_marks.has(tile):
				ok = mark_berry_rect(tile, tile, false) == 1
			if not ok:
				error = tr("Berry harvest is no longer available")
		"cancel_berry_designation":
			var tile: Vector2i = chosen.get("tile", Vector2i.ZERO)
			if not _forage_info(tile).is_empty() and work_settings.berry_marks.has(tile):
				# The shared mark can cancel its automatic picker, not a named order.
				ok = mark_berry_rect(tile, tile, true) == 1
			if not ok:
				error = tr("Berry harvest is no longer available")
		"sow_berry":
			var actor_id := str(_context_target.get("offered_sow_actor", ""))
			if actor_id.is_empty() or selected_colonist_ids().size() != 1 \
					or actor_id != selected_colonist_id() or actor_id != str(chosen.get("actor_id", "")):
				error = tr("Planting selection changed. Open the menu again.")
			else:
				var result: Dictionary = command_selected_sow(chosen.get("tile", Vector2i.ZERO))
				ok = bool(result.get("ok", false))
				error = str(result.get("error", ""))
		"attack":
			ok = command_selected_attack(str(chosen.get("monster_id", "")))
			if not ok:
				error = "There is no route to that target"
		"mine":
			ok = command_selected_mine(chosen.get("tile", Vector2i.ZERO))
			if not ok:
				error = "There is no route to that target"
		"deliver_blueprint":
			var offered: Dictionary = _context_target.get("offered_blueprint_delivery", {})
			var result := {"ok": false, "error": tr("Materials or blueprint changed. Open the menu again.")}
			if chosen == offered:
				result = _command_blueprint_hand_delivery(chosen)
			ok = bool(result.get("ok", false))
			error = str(result.get("error", ""))
		"retrieve":
			var building_id := str(chosen.get("building_id", ""))
			var item := str(chosen.get("retrieve_item", ""))
			if item.is_empty() or item != str(_context_target.get("offered_retrieve_item", "")) \
					or building_id != str(_context_target.get("offered_retrieve_building", "")):
				error = tr("Storage contents changed. Open the menu again.")
			else:
				var result: Dictionary = command_retrieve_from_storage(building_id, RETRIEVE_UNITS, item)
				ok = bool(result.get("ok", false))
				error = str(result.get("error", ""))
		"research", "research_optional":
			var offered: Dictionary = _context_target.get("offered_research", {}).get(action_id, {})
			var option := str(offered.get("tech_id", "")) if action_id == "research_optional" else ""
			var live := _offered_context_research(str(offered.get("building_id", "")), option)
			if live.is_empty() or not live.has("tech_id") or live.get("actor_id") != offered.get("actor_id") \
					or live.get("building_id") != offered.get("building_id") or live.get("tech_id") != offered.get("tech_id"):
				error = tr("Research options changed. Open the menu again.")
			elif bool(_selected.get("has_work_target")) and str(_selected.get("work_source")) == "manual" \
					and str(_selected.get("work_kind")) == "research" and str(_selected.get("work_building_id")) == str(live.building_id) \
					and str(_selected.get("work_tech")) == str(live.tech_id) \
					and str(scheduler.call("owner_of", "research:%s" % str(live.tech_id))) == str(live.actor_id):
				# Already executing this exact personal order. Do not detach/restart it.
				ok = true
			else:
				var result: Dictionary = command_selected_research(str(live.building_id), str(live.tech_id))
				ok = bool(result.get("ok", false))
				error = str(result.get("error", ""))
		"wood_intake_both", "wood_intake_logs", "wood_intake_planks":
			var id := str(chosen.get("building_id", ""))
			var offered: Dictionary = (_context_target.get("offered_wood_intake", {}) as Dictionary).get(action_id, {})
			if chosen == offered and _managed_storage(id, _context_target.tile):
				ok = bool(colony.call("set_wood_intake_mode", id, str(chosen.get("intake", ""))))
			if not ok:
				error = "Storage options changed. Open the menu again."
		"pantry_resume_intake", "pantry_pause_intake":
			var id := str(chosen.get("building_id", ""))
			var pause := action_id == "pantry_pause_intake"
			if id == str(_context_target.get("offered_pantry", "")) and _managed_storage(id, _context_target.tile) \
					and bool(colony.call("pantry_intake_paused", id)) != pause:
				ok = bool(colony.call("set_pantry_intake_paused", id, pause))
			if not ok:
				error = tr("Storage options changed. Open the menu again.")
		"pantry_mixed", "pantry_meals_only":
			var id := str(chosen.get("building_id", ""))
			if id == str(_context_target.get("offered_pantry", "")) and _managed_storage(id, _context_target.tile):
				ok = bool(colony.call("set_pantry_meals_only", id, action_id == "pantry_meals_only"))
			if not ok:
				error = "Storage options changed. Open the menu again."
		"rest_at_bed", "recover_at_bed":
			var bed := str(chosen.get("building_id", ""))
			var key := "offered_recovery_bed" if action_id == "recover_at_bed" else "offered_bed"
			ok = not bed.is_empty() and bed == str(_context_target.get(key, "")) \
				and selected_colonist_id() == str(_context_target.get(key + "_actor", "")) \
				and _command_selected_rest_at_bed(bed, action_id == "recover_at_bed")
			if not ok:
				error = "Bed options changed. Open the menu again."
		"circuit_close", "circuit_open":
			var offer: Dictionary = _context_target.get("offered_isolator", {})
			var target_tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
			var live := building_at(target_tile)
			var id := str(live.get("id", ""))
			var want_open := action_id == "circuit_open"
			if colony != null and not id.is_empty() and str(offer.get("id", "")) == action_id \
					and id == str(offer.get("building_id", "")) and id == str(chosen.get("building_id", "")) \
					and is_building_complete(id) and _building_visible(live) \
					and BuildingTypesScript.is_power_isolator(str(live.get("type", ""))) \
					and bool(live.get("power_disabled", false)) != want_open:
				ok = bool(colony.call("set_industrial_power_disabled", id, want_open))
			if not ok:
				error = tr("Device power options changed. Open the menu again.")
		"power_priority_normal", "power_priority_high":
			var offer: Dictionary = _context_target.get("offered_power_priority", {})
			var at: Vector2i = _context_target.get("tile", Vector2i.ZERO)
			var live := building_at(at)
			var id := str(live.get("id", ""))
			var enabled := action_id == "power_priority_high"
			if colony != null and not id.is_empty() and chosen == offer \
					and str(offer.get("building_id", "")) == id and bool(offer.get("enabled", false)) == enabled \
					and is_building_complete(id) and _building_visible(live) \
					and bool(live.get("power_priority", false)) != enabled:
				ok = bool(colony.call("set_power_priority", id, enabled))
			if not ok:
				error = tr("Device power options changed. Open the menu again.")
		"industrial_power_on", "industrial_power_off":
			var id := str(chosen.get("building_id", ""))
			var want_off := action_id == "industrial_power_off"
			if id != "" and id == str(_context_target.get("offered_industrial_power_building", "")) and colony != null:
				var live: Dictionary = colony.call("get_building", id)
				var type_id := str(live.get("type", ""))
				if is_building_complete(id) and _building_visible(live) \
						and (BuildingTypesScript.can_switch_power_consumer(type_id) \
							or BuildingTypesScript.can_switch_generator(type_id)) \
						and bool(live.get("power_disabled", false)) != want_off:
					ok = bool(colony.call("set_industrial_power_disabled", id, want_off))
			if not ok:
				error = "Device power options changed. Open the menu again."
		"industrial_operate":
			var result: Dictionary = command_selected_industrial(str(chosen.get("building_id", "")))
			ok = bool(result.get("ok", false))
			error = str(result.get("error", ""))
		"plank_reserve_change":
			var shown: Dictionary = _context_target.get("offered_plank_reserve_change", {})
			var site := str(shown.get("building_id", ""))
			var goal := int(shown.get("target_count", 0))
			var previous := int(shown.get("old_target", 0))
			if not shown.is_empty() and chosen == shown and goal != previous \
					and _plank_reserve_action(site, _context_target.get("tile", Vector2i.ZERO)) == "plank_reserve_stop" \
					and int(colony.call("plank_reserve_target", site)) == previous:
				ok = bool(colony.call("change_plank_reserve_target", site, goal))
			if not ok:
				error = tr("Production order changed. Open the menu again.")
		"plank_reserve_start", "plank_reserve_stop":
			var offer: Dictionary = _context_target.get("offered_plank_reserve", {})
			var site := str(chosen.get("building_id", ""))
			if str(offer.get("id", "")) == action_id and str(offer.get("building_id", "")) == site \
					and _plank_reserve_action(site, _context_target.get("tile", Vector2i.ZERO)) == action_id:
				if action_id == "plank_reserve_start":
					ok = bool(colony.call("set_plank_reserve", site))
					if ok:
						_failed_targets.erase("produce:%s" % site)
				else:
					ok = bool(colony.call("clear_output_reserve", site))
					if ok:
						_stop_production_work(site)
			if not ok:
				error = tr("Production order changed. Open the menu again.")
		"production_reserve_two", "production_reserve_meat":
			var recipe := RecipeTypesScript.RECIPE_MEAT_MEAL if action_id == "production_reserve_meat" else RecipeTypesScript.RECIPE_BERRY_MEAL
			var result := _command_set_meal_reserve(str(chosen.get("building_id", "")), recipe)
			ok = bool(result.get("ok", false))
			error = str(result.get("error", ""))
		"production_stop_meat_reserve":
			ok = bool(colony.call("clear_meat_meal_reserve", str(chosen.get("building_id", ""))))
			if not ok:
				error = tr("Production order changed. Open the menu again.")
		"production_1", "production_4", "production_continuous":
			var result := command_set_production(str(chosen.building_id), true, int(chosen.limit))
			ok = bool(result.get("ok", false))
			error = str(result.get("error", ""))
		"production_toggle":
			var intent := str(chosen.get("intent", ""))
			if intent == "" or intent != str(_context_target.get("offered_production_toggle", "")):
				error = tr("Production order changed. Open the menu again.")
			else:
				var result: Dictionary = command_set_production(str(chosen.get("building_id", "")), intent != "pause")
				ok = bool(result.get("ok", false))
				error = str(result.get("error", ""))
		"demolish":
			var building_id: String = str(chosen.get("building_id", ""))
			if bool(_context_target.get("managed_blueprint", false)) or (colony != null \
					and str(_context_target.get("state", "")) == "blueprint" \
					and not _building_visible(colony.get_building(building_id))):
				var dispatch := _blueprint_auto_dispatch_offer(_context_target)
				if dispatch.get("site", "") == building_id and not building_id.is_empty() \
						and _blueprint_refund(building_id) == _context_target.get("cancel_refund_offer", null):
					ok = demolish_building(building_id, true)
				if not ok:
					error = tr("Construction options changed. Open the menu again.")
				_context_target = {}
				if not ok:
					show_toast(PlayerTextScript.feedback(error))
				return {"ok": ok, "error": error}
			if str(_context_target.get("state", "")) == "blueprint" and colony != null \
					and str(colony.call("building_state", building_id)) == "complete":
				# An open "Cancel blueprint" row never consents to finished demolition.
				error = tr("The blueprint is finished. Open the menu again to demolish it.")
			else:
				ok = demolish_building(building_id)
				if not ok:
					error = _demolition_refusal_reason(building_id)
	if not ok and error != "":
		show_toast(PlayerTextScript.feedback(error))
	_context_target = {}
	return {"ok": ok, "error": error if not ok else ""}


## One completed work cycle from a colonist. The controller re-checks the target
## against the live state and then applies at most one state change, so a cycle
## can never be credited twice by frame backlog.
func _on_work_cycle_finished(colonist: Node, tile: Vector2i) -> void:
	if colonist == null or not is_instance_valid(colonist):
		return
	if not colonist.has_work_target or colonist.work_tile != tile:
		return
	if str(colonist.get("work_kind")) == "hunt":
		_apply_wild_hunt_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "feed_downed":
		_apply_feed_downed_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "sow_fetch":
		if str(colonist.get("work_source")) == "manual":
			_apply_manual_farm_seed_fetch(colonist, tile)
		else:
			_apply_seed_fetch_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "sow":
		_apply_sow_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "attack":
		_apply_attack_cycle(colonist)
		return
	if str(colonist.get("work_kind")) in ["scan", "drill"]:
		_apply_industrial_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "research":
		_apply_research_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) in ["forage", "emergency_forage"]:
		_apply_forage_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "chop":
		_apply_chopping_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "pickup":
		if _manual_priority_wood_hauls.has(str(colonist.get("stable_id"))):
			_advance_priority_wood_haul(colonist, tile)
		else:
			_apply_pickup_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "haul_fetch":
		_apply_site_fetch_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "store_carried_food":
		_apply_manual_pantry_deposit(colonist)
		return
	if str(colonist.get("work_kind")) == "haul":
		if _manual_priority_wood_hauls.has(str(colonist.get("stable_id"))):
			_finish_priority_wood_haul(colonist)
		else:
			_apply_haul_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "retrieve":
		_apply_retrieve_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "retrieve_drop":
		_apply_retrieve_drop_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "produce_fetch":
		_apply_production_fetch_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "produce":
		_apply_production_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "repair_wall":
		_apply_wall_repair_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "build":
		_apply_construction_cycle(colonist, tile)
		return
	if str(colonist.get("work_kind")) == "eat":
		_apply_eat_cycle(colonist, tile)
		return
	_apply_mining_cycle(colonist, tile)


func _auto_key_of(colonist: Object) -> String:
	var assignment: Variant = _auto_assignments.get(str(colonist.get("stable_id")), null)
	if assignment == null:
		return ""
	return str((assignment as Dictionary).get("key", ""))


## Cancel a work target that could not commit. The reason is recorded for the
## HUD, the automatic reservation is dropped, and the target is charged one
## failure so a permanently stale memory cannot re-trigger the same cycle.
##
## `charge` is false for a refusal that is known to be transient: a transfer
## that was rejected (not a world that changed) leaves every ledger exactly as it
## was, so the order is allowed to try again instead of being given up on after
## two passes. A production order that gives up would silently stop working while
## the HUD still says it is on.
func _fail_work_target(colonist: Object, reason: String, charge: bool = true) -> void:
	_manual_next_chop.erase(str(colonist.get("stable_id")))
	var key: String = _auto_key_of(colonist)
	var trip: Dictionary = _auto_assignments.get(str(colonist.get("stable_id")), {})
	if key.is_empty():
		_release_manual(str(colonist.get("stable_id")))
	if key != "" and charge and not bool(trip.get("selected_meal", false)):
		_failed_targets[key] = int(_failed_targets.get(key, 0)) + 1
	# Repaint/refresh the memory while the colonist is standing next to the tile:
	# if the remembered ore was stale, this is what makes the next pass agree
	# with the world instead of repeating the same doomed assignment.
	if fog != null:
		fog.call("refresh_visible")
	# A failed trip may still be walking. Clear that route with the job,
	# otherwise the dispatcher sees a busy worker walking to a released source.
	colonist.call("stop")
	if key != "":
		_release_auto(colonist, reason)
	else:
		# A manual order has no automatic assignment to release, but the player
		# still needs to see why the ordered work stopped.
		_note(str(colonist.get("stable_id")), reason)


## True when `tile` is one of the eight interaction neighbours of `target`.
## Mining is credited only from an adjacent cell: a colonist that lost its path
## may never take ore from a tile it is not standing next to.
func _is_adjacent_to(here: Vector2i, target: Vector2i) -> bool:
	var delta: Vector2i = here - target
	return maxi(absi(delta.x), absi(delta.y)) == 1


func _apply_wild_hunt_cycle(colonist: Node, tile: Vector2i) -> void:
	var id := str(colonist.get("stable_id"))
	var key := str(_manual_claims.get(id, ""))
	var result: Dictionary = {}
	if key.begins_with("hunt:") and str(colonist.get("work_source")) == "manual" \
			and scheduler != null and str(scheduler.call("owner_of", key)) == id \
			and colony != null and bool(colony.call("is_alive", id)) \
			and _is_adjacent_to(colonist.call("world_tile"), tile) and _streamer != null:
		var here: Vector2i = colonist.call("world_tile")
		var animal := key.trim_prefix("hunt:")
		# Preserve the ordered tile's existing approach, including permitted
		# diagonals. A moved target must already be in cardinal reach; no
		# rerouting through walls or world-wide search behind fog.
		if tile_state(tile) == ExplorationScript.VISIBLE and fauna_info(tile).get("id", "") == animal:
			result = _streamer.call("harvest_wild_game_at", tile, animal)
		else:
			for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var current := here + offset
				if current != tile and tile_state(current) == ExplorationScript.VISIBLE \
						and is_tile_walkable(current) and fauna_info(current).get("id", "") == animal:
					result = _streamer.call("harvest_wild_game_at", current, animal)
					break
	_release_manual(id)
	colonist.call("cancel_work")
	var message := tr("Hunt target changed")
	if bool(result.get("ok", false)):
		fog.call("refresh_visible")
		if result.item_type_id == ItemTypesScript.ID_FOOD_RAW_MEAT:
			message = tr("Wild game harvested: raw meat is on the ground")
		else:
			message = tr("Hunt complete: %d × %s on the ground") % [
				int(result.count), PlayerTextScript.item_name(str(result.item_type_id))]
	_note(id, message)
	if selected_colonist_ids().has(id):
		show_toast(message)


func _apply_mining_cycle(colonist: Node, tile: Vector2i) -> void:
	if _streamer == null or fog == null:
		_fail_work_target(colonist, "world unavailable")
		return
	var here: Vector2i = colonist.call("world_tile")
	if not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not adjacent to the ore tile")
		return
	if int(fog.state.call("get_state", tile)) != ExplorationScript.VISIBLE:
		_fail_work_target(colonist, "ore is no longer visible")
		return
	var result: Dictionary = _streamer.call("mine_surface_ore", tile)
	if not bool(result.get("ok", false)):
		_fail_work_target(colonist, "ore target is no longer minable: " + str(result.get("reason", "")))
		return
	fog.call("refresh_visible")
	if bool(result.get("depleted", false)):
		var manually_ordered := str(colonist.get("work_source")) == "manual"
		colonist.call("cancel_work")
		_release_auto(colonist, "ore depleted")
		if manually_ordered:
			_note(str(colonist.get("stable_id")), "ore depleted")
			if colonist == _selected:
				show_toast(PlayerTextScript.feedback("ore depleted"))


## Issue #34-A: one chop cycle, committed only when the colonist is next to the
## tree and can still see it. The streamer's chop_tree() is atomic: the tree is
## cut only after the wood.log stack write succeeds.
func _apply_chopping_cycle(colonist: Node, tile: Vector2i) -> void:
	if _streamer == null or fog == null:
		_fail_work_target(colonist, "world unavailable")
		return
	var here: Vector2i = colonist.call("world_tile")
	if not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not adjacent to the tree tile")
		return
	if int(fog.state.call("get_state", tile)) != ExplorationScript.VISIBLE:
		_fail_work_target(colonist, "tree is no longer visible")
		return
	var result: Dictionary = _streamer.call("chop_tree", tile, simulation_time())
	if not bool(result.get("ok", false)):
		_fail_work_target(colonist, "tree target is not choppable: " + str(result.get("reason", "")))
		return
	fog.call("refresh_visible")
	if work_settings != null and work_settings.timber_marks.erase(tile):
		work_settings.modified = true
		_berry_overlay.queue_redraw()
	# A felled tree is now a stump and no longer a candidate; release the claim
	# so the colonist can be dispatched to the next tree on the following pass.
	var manually_ordered := str(colonist.get("work_source")) == "manual"
	var id := str(colonist.get("stable_id"))
	var queued := _finished_chop_followup(id, colonist, tile) if manually_ordered else {}
	colonist.call("cancel_work")
	if manually_ordered:
		_release_manual(id)
		# command_work_path resets work progress; the next tree requires its
		# normal travel and complete work cycle, never credit from this one.
		var started_next := _continue_finished_chop(id, colonist, queued)
		if selected_colonist_ids().has(id):
			if started_next:
				show_toast(tr("Tree felled; moving on to the queued tree"))
			elif not queued.is_empty():
				show_toast(tr("Tree felled; the queued tree is no longer available"))
			else:
				show_toast(tr("Tree felled"))
	else:
		_release_auto(colonist, "tree felled")


## MVP-02C-A research cycle. The bench, the tech and the prerequisite chain are
## all re-read from the live colony state at commit time: another colonist may
## have finished the tech meanwhile, and a demolished bench must stop the work.
## Monster damage uses the existing atomic terrain-corruption entry point.
## Temporary tactical orders, independent of work profiles and cargo.
func monster_is_visible(tile: Vector2i) -> bool:
	return tile_state(tile) == ExplorationScript.VISIBLE


func combat_mode(id: String) -> String:
	return str((_combat_orders.get(id, {}) as Dictionary).get("mode", ""))


## Draft is a session-only tactical stance. Moving is still the actor's
## existing path state, not a separate order or saved worker profile.
func selected_draft_status() -> Dictionary:
	var id := selected_colonist_id()
	if id.is_empty() or selected_colonist_ids() != [id] or not _can_world_select(_selected):
		return {}
	var mode := combat_mode(id)
	var drafted := mode == "draft"
	return {"id": id, "drafted": drafted,
		"available": drafted or (mode.is_empty() and not _draft_needs_release(_selected, id))}


func _draft_needs_release(actor: Object, id: String) -> bool:
	# An empty food bar is already the colony's starvation boundary, unlike
	# ordinary low energy. Do not interrupt an active recovery or survival trip.
	return colony == null or bool(actor.get("incapacitated")) \
		or str(actor.get("work_source")) in [RECOVERY_BED_TRAVEL, RECOVERY_BED_REST] \
		or str(actor.get("work_kind")) in ["eat", "emergency_forage"] \
		or float(colony.call("food_value", id)) <= 0.0


func toggle_selected_draft(expected_id: String, expected_drafted: bool) -> bool:
	if not _world_context_available():
		return false
	var status := selected_draft_status()
	if not bool(status.get("available", false)) or str(status.get("id", "")) != expected_id \
			or bool(status.get("drafted", false)) != expected_drafted:
		return false
	if expected_drafted:
		_release_draft(expected_id, _selected)
		return true
	_selected.call("stop")
	_detach_auto(_selected, "drafted")
	_release_manual(expected_id)
	_clear_walk_waypoints(expected_id, false)
	_combat_orders[expected_id] = {"mode": "draft", "anchor": _selected.call("world_tile")}
	return true


func _release_draft(id: String, actor: Object) -> void:
	var order: Dictionary = _combat_orders[id]
	# Do not cancel later recovery or food work when a stance is released.
	if bool(actor.get("has_move_target")) and not bool(actor.get("has_work_target")) \
			and str(actor.get("work_source")) == "manual" and actor.get("path_goal_tile") == order.anchor:
		actor.call("stop")
	_combat_orders.erase(id)


func combat_pending() -> String:
	return _combat_pending


func prepare_combat_position(mode: String) -> bool:
	if mode not in ["rally", "hold", "retreat"] or colony == null \
			or (mode != "rally" and (_selected == null or combat_mode(selected_colonist_id()) == "draft")):
		return false
	_combat_pending = mode
	show_toast(tr("Right-click visible ground for combat order"))
	return true


func cancel_combat_position() -> void:
	_combat_pending = ""


## An off-camera portrait is only a mouse shortcut, not a fog bypass or
## a full world inspection. This menu can affect exactly the named resident.
func _world_context_available() -> bool:
	return not (_load_failed or _actor_location_plan != null or _actor_location_restore_failed or get_tree().paused \
		or _world_map_open() or not _combat_pending.is_empty() or (architect != null and bool(architect.call("active"))))


func _can_follow_portrait(id: String) -> bool:
	return _world_context_available() and selected_colonist_ids() == [id] and _can_world_select(_selected) \
		and tile_state(_selected.call("world_tile")) == ExplorationScript.VISIBLE


func movement_portrait_context(clicked_id: String) -> Dictionary:
	if not _world_context_available():
		return {}
	var payload := _portrait_work_or_movement_context(clicked_id)
	var group := _selected_walk_stop_offer(clicked_id)
	if not group.is_empty() and (group.orders as Dictionary).size() > 1:
		if payload.is_empty():
			var target := {"kind": "colonist", "id": clicked_id}
			_context_target = target.duplicate()
			payload = {"target": target, "actions": [], "notes": []}
		_context_target["offered_portrait_group_stop"] = group
		(payload.actions as Array).append({"id": "portrait_stop_group_walk",
			"label": tr("Stop selected walks (%d)") % (group.orders as Dictionary).size()})
	if not _can_follow_portrait(clicked_id):
		return payload
	if payload.is_empty():
		var identity := {"kind": "colonist", "id": clicked_id}
		_context_target = identity.duplicate()
		payload = {"target": identity, "actions": [], "notes": []}
	var action := "portrait_camera_unfollow" if _camera_follow else "portrait_camera_follow"
	_context_target["offered_portrait_follow"] = action
	(payload["actions"] as Array).append({"id": action,
		"label": tr("Stop following this resident") if _camera_follow else tr("Follow this resident")})
	return payload


func _execute_portrait_camera_follow(action: String) -> Dictionary:
	var id := str(_context_target.get("id", ""))
	var offered := str(_context_target.get("offered_portrait_follow", ""))
	_context_target = {}
	var follow := action == "portrait_camera_follow"
	if offered != action or follow == _camera_follow or not _can_follow_portrait(id):
		return {"ok": false, "error": ""}
	set_camera_follow(follow)
	return {"ok": true, "error": ""}


func _portrait_work_or_movement_context(clicked_id: String) -> Dictionary:
	var tactical := _selected_tactical_stop_offer(clicked_id, true)
	var walking := _selected_walk_stop_offer(clicked_id, true) if tactical.is_empty() else {}
	if tactical.is_empty() and walking.is_empty():
		return _personal_work_portrait_context(clicked_id)
	var identity := {"kind": "colonist", "id": clicked_id}
	_context_target = identity.duplicate()
	_context_target["portrait_movement_only"] = true
	if not tactical.is_empty():
		_context_target["offered_selected_tactical_stop"] = tactical
		return {"target": identity, "actions": [{"id": "stop_selected_tactical_move",
			"label": "Stop this resident and hold here"}], "notes": []}
	_context_target["offered_selected_walk_stop"] = walking
	return {"target": identity, "actions": [{"id": "stop_selected_walk",
		"label": "Stop this resident's movement"}], "notes": []}


func _personal_work_portrait_context(id: String) -> Dictionary:
	if selected_colonist_ids() != [id] or colony == null or not is_instance_valid(_selected) \
			or not bool(colony.call("is_alive", id)) or bool(_selected.get("incapacitated")) \
			or _combat_orders.has(id) or tile_state(_selected.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	var order: Dictionary = {}
	var action := ""
	var target_key := ""
	var label := ""
	match str(_selected.get("work_kind")):
		"chop":
			order = _cancel_chop_offer(id)
			action = "cancel_chop"
			target_key = "offered_cancel_chop"
			label = tr("Cancel this chop order")
		"mine":
			order = _cancel_mine_offer(id)
			action = "cancel_mine"
			target_key = "offered_cancel_mine"
			label = tr("Cancel this mining order")
		"hunt":
			order = _cancel_hunt_offer(id)
			action = "cancel_hunt"
			target_key = "offered_cancel_hunt"
			label = tr("Cancel this hunt")
		"forage":
			order = _cancel_personal_berry_harvest_offer(id)
			action = "cancel_personal_berry_harvest"
			target_key = "offered_cancel_personal_berry_harvest"
			label = tr("Cancel this harvest order")
	if order.is_empty():
		return {}
	var identity := {"kind": "colonist", "id": id}
	_context_target = identity.duplicate()
	_context_target[target_key] = order
	return {"target": identity, "actions": [{"id": action, "label": label}], "notes": []}


func _selected_tactical_stop_offer(clicked_id: String, portrait_only := false) -> Dictionary:
	var selected := selected_colonist_ids()
	var clicked := _colonist_by_id(clicked_id)
	if colony == null or not selected.has(clicked_id) or not _can_world_select(clicked) \
			or tile_state(clicked.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	var moving: Dictionary = {}
	var targets: Array[String] = []
	if portrait_only:
		targets.append(clicked_id)
	else:
		targets.assign(selected)
	for id in targets:
		var worker := _colonist_by_id(id)
		var order: Dictionary = _combat_orders.get(id, {})
		if _can_world_select(worker) and not bool(worker.get("incapacitated")) \
				and bool(worker.get("has_move_target")) and not bool(worker.get("has_work_target")) \
				and str(order.get("mode", "")) in ["rally", "hold", "hold_until_clear", "retreat"] \
				and worker.get("path_goal_tile") == order.get("anchor"):
			moving[id] = order.duplicate()
	return moving


func _stop_selected_tactical_move(clicked_id: String, offered: Dictionary, portrait_only := false) -> Dictionary:
	if offered.is_empty() or offered != _selected_tactical_stop_offer(clicked_id, portrait_only):
		var error := tr("Tactical movement changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	for id: String in offered:
		var actor := _colonist_by_id(id)
		var here: Vector2i = actor.call("world_tile")
		actor.call("stop")
		# Existing transient tactical Hold; no saved job or cargo changes.
		_combat_orders[id] = {"mode": "hold", "anchor": here}
	show_toast(tr("Selected residents now hold position: %d") % offered.size())
	return {"ok": true, "error": ""}


func release_combat_orders() -> void:
	for id in _combat_orders.keys():
		var actor: Object = _colonist_by_id(str(id))
		if actor != null:
			actor.call("stop")
	_combat_orders.clear()
	_combat_pending = ""


func _local_guard_offer(tile: Vector2i) -> Dictionary:
	var id := selected_colonist_id()
	if colony == null or not is_instance_valid(_selected) or id.is_empty() \
			or selected_colonist_ids() != [id] or not bool(colony.call("is_alive", id)) \
			or bool(_selected.get("incapacitated")) or tile_state(tile) != ExplorationScript.VISIBLE \
			or not is_tile_walkable(tile):
		return {}
	var occupant := _colonist_on_tile(tile)
	if (occupant != null and occupant != _selected) or not _visible_threat_near_rest(tile):
		return {}
	return {"tile": tile, "actor": id}


func issue_combat_position(mode: String, tile: Vector2i) -> int:
	if colony == null or mode not in ["rally", "hold", "hold_until_clear", "retreat"]:
		return 0
	if tile_state(tile) != ExplorationScript.VISIBLE or (mode == "hold_until_clear" and _local_guard_offer(tile).is_empty()):
		return 0
	var actors: Array = _living_ids() if mode == "rally" else [selected_colonist_id()]
	var reserved: Dictionary = {}
	var issued: int = 0
	for id_v in actors:
		var id: String = str(id_v)
		var worker: Object = _colonist_by_id(id)
		if worker == null or not colony.call("is_alive", id) or combat_mode(id) == "draft":
			continue
		var here: Vector2i = worker.call("world_tile")
		var plan: Dictionary = {}
		var goal: Vector2i = tile
		# Rally uses neighbouring distinct cells instead of stacking everyone.
		# The limited guard must reach the exact observed post, never a substitute.
		var offsets: Array = [Vector2i.ZERO] if mode == "hold_until_clear" else [
			Vector2i.ZERO, Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i(-1, -1), Vector2i(1, 1)]
		for offset: Vector2i in offsets:
			var candidate: Vector2i = tile + offset
			if reserved.has(candidate) or not is_tile_walkable(candidate):
				continue
			var route: Dictionary = _plan_direct(here, candidate, MOVE_PATH_BUDGET)
			if route.get("ok", false):
				goal = candidate
				plan = route
				break
		if plan.is_empty():
			continue
		_detach_auto(worker, "combat order")
		_release_manual(id)
		if worker.call("command_path", plan["path"], ExplorationScript.tile_center_world(goal), goal, MOVE_PATH_BUDGET):
			_combat_orders[id] = {"mode": mode, "anchor": goal}
			reserved[goal] = true
			issued += 1
	return issued


## Autonomous civilians avoid a nearby visible enemy when a safe route exists.
## This never overrides an explicit combat or ordinary manual command.
func try_civilian_evade(id: String, enemy_tile: Vector2i) -> bool:
	if colony == null or _combat_orders.has(id) or not colony.call("is_alive", id):
		return false
	var actor: Object = _colonist_by_id(id)
	if actor == null or _manual_command_active(actor) or not _valid_shelter_order(actor).is_empty():
		return false
	var here: Vector2i = actor.call("world_tile")
	var distance: int = absi(here.x - enemy_tile.x) + absi(here.y - enemy_tile.y)
	if distance <= 1 or distance > 4 or not monster_is_visible(enemy_tile):
		return false
	var best: Dictionary = {}
	var best_safety: int = distance
	for direction in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		var goal: Vector2i = here + direction * 4
		if tile_state(goal) != ExplorationScript.VISIBLE or not is_tile_walkable(goal):
			continue
		var safety: int = absi(goal.x - enemy_tile.x) + absi(goal.y - enemy_tile.y)
		if safety <= best_safety:
			continue
		var plan: Dictionary = _plan_direct(here, goal, MOVE_PATH_BUDGET)
		if not plan.get("ok", false):
			continue
		var safe_path: bool = true
		for cell in plan["path"]:
			var at: Vector2i = cell
			if absi(at.x - enemy_tile.x) + absi(at.y - enemy_tile.y) < distance:
				safe_path = false
				break
		if safe_path:
			best = plan
			best_safety = safety
	if best.is_empty():
		return false
	var goal: Vector2i = best["goal"]
	_detach_auto(actor, "avoiding monster")
	_release_manual(id)
	if not actor.call("command_path", best["path"], ExplorationScript.tile_center_world(goal), goal, MOVE_PATH_BUDGET):
		return false
	_combat_orders[id] = {"mode": "retreat", "anchor": goal}
	_note(id, "avoiding monster")
	return true


func _tick_combat_orders() -> void:
	for id_v in _combat_orders.keys():
		var id: String = str(id_v)
		var worker: Object = _colonist_by_id(id)
		if worker == null or not colony.call("is_alive", id):
			_combat_orders.erase(id)
			continue
		var order: Dictionary = _combat_orders[id]
		var mode: String = str(order["mode"])
		if mode == "draft":
			if _draft_needs_release(worker, id):
				_release_draft(id, worker)
				show_toast(tr("Draft ended for urgent needs."))
			elif not bool(worker.get("has_move_target")):
				order["anchor"] = worker.call("world_tile")
			# A drafted resident waits here; unlike Hold, it never auto-attacks.
			continue
		if mode != "attack" and bool(worker.get("has_work_target")):
			_combat_orders.erase(id)
			continue
		if mode == "attack":
			if str(worker.get("work_kind")) != "attack":
				_combat_orders.erase(id)
			continue
		if bool(worker.get("has_move_target")):
			continue
		var here: Vector2i = worker.call("world_tile")
		if here != order["anchor"]:
			_combat_orders.erase(id)
			continue
		if mode == "retreat":
			# Arrival ends emergency control; ordinary needs and work resume.
			_combat_orders.erase(id)
			continue
		if mode not in ["hold", "hold_until_clear"]:
			continue
		if mode == "hold_until_clear":
			if not _visible_threat_near_rest(here):
				# No omniscient check or automatic patrol. A single missing tick
				# at the fog boundary is not enough to abandon a guarded post.
				var clear_ticks := int(order.get("clear_ticks", 0)) + 1
				if clear_ticks >= 2:
					_combat_orders.erase(id)
					_note(str(id), "")
				else:
					order["clear_ticks"] = clear_ticks
				continue
			order["clear_ticks"] = 0
		for row in colony.call("living_monsters"):
			var tile := Vector2i(int(row["x"]), int(row["y"]))
			if absi(here.x - tile.x) + absi(here.y - tile.y) <= 1 and tile_state(tile) == ExplorationScript.VISIBLE:
				strike_monster(str(row["id"]))
				break


func _corrupt_monster_death(tile: Vector2i, radius: int) -> bool:
	if not _session_corruption_enabled(_session):
		return true
	return bool(corrupt_tile(tile, radius).get("ok", false))


func strike_monster(id: String) -> bool:
	if colony == null:
		return false
	var result: Dictionary = colony.call("damage_monster", id, FrontierRules.COLONIST_DAMAGE, Callable(self, "_corrupt_monster_death"))
	if result.get("dead", false):
		show_toast(tr("Monster defeated; ground corrupted"))
	return not result.is_empty()


func apply_structure_damage(id: String, amount: int) -> void:
	if colony == null:
		return
	var loot: Dictionary = {}
	var origin := Vector2i.ZERO
	var building: Dictionary = colony.call("get_building", id)
	if str(building.get("type", "")) == BuildingTypesScript.TYPE_WOOD_STORAGE \
			and is_building_complete(id) and amount > 0 and int(colony.call("building_health", id)) <= amount:
		# Capture only the existing small crate's inventory before the normal
		# lethal transaction removes it. Never include construction materials.
		loot = colony.call("storage_of", id)
		origin = colony.call("building_origin", id)
	var result: Dictionary = colony.call("damage_building", id, amount)
	if not result.get("destroyed", false):
		return
	for worker in _colonists:
		if _stop_shared_production_with_removed_source(worker, id):
			continue
		if str(worker.get("work_building_id")) == id:
			worker.call("stop")
			_release_auto(worker, "building destroyed")
			_release_manual(str(worker.get("stable_id")))
	_sync_navigation_bindings()
	if loot.is_empty():
		show_toast(tr("Frontier building destroyed"))
	else:
		var spilled := _spill_destroyed_wood_storage(origin, loot)
		show_toast(tr("Wood storage destroyed: %d of %d stored units spilled nearby.") % [spilled.written, spilled.total])


func _spill_destroyed_wood_storage(origin: Vector2i, loot: Dictionary) -> Dictionary:
	var written := 0
	var total := 0
	var items: Array = loot.keys()
	items.sort()
	for raw_item in items:
		var item := str(raw_item)
		var left := int(loot[item])
		total += left
		for offset: Vector2i in [Vector2i.ZERO, Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
			if left <= 0:
				break
			var tile := origin + offset
			if _outside_world(tile) or not is_tile_walkable(tile) or not building_at(tile).is_empty() \
					or _colonist_on_tile(tile) != null or _stockpile_rejects_nonwood(tile, item) \
					or (scheduler != null and not str(scheduler.call("owner_of", _ground_pickup_key(tile))).is_empty()):
				continue
			var ground := ground_items_at(tile)
			if not bool(ground.get("available", false)):
				continue
			var occupied := 0
			for stack: Dictionary in ground.get("items", []):
				occupied += int(stack.get("count", 0))
			var count := mini(left, ItemTypesScript.MAX_STACK_COUNT - occupied)
			if count <= 0:
				continue
			var result := _add_ground_items(tile, item, count)
			if bool(result.get("ok", false)):
				var placed := int(result.get("count", 0))
				left -= placed
				written += placed
	return {"written": written, "total": total}


func _attack_route(worker: Object, id: String) -> bool:
	if colony == null or worker == null:
		return false
	var monster: Dictionary = colony.call("monster_record", id)
	if monster.is_empty() or int(monster.get("hp", 0)) <= 0:
		return false
	var tile := Vector2i(int(monster["x"]), int(monster["y"]))
	if tile_state(tile) != ExplorationScript.VISIBLE:
		return false
	var here: Vector2i = worker.call("world_tile")
	var best: Dictionary = {}
	for offset in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		var goal: Vector2i = tile + offset
		var plan: Dictionary = _plan_direct(here, goal, MOVE_PATH_BUDGET)
		if plan.get("ok", false) and (best.is_empty() or float(plan["cost"]) < float(best["cost"])):
			best = plan
	if best.is_empty():
		return false
	var goal: Vector2i = best["goal"]
	return bool(worker.call("command_work_path", best["path"],
		ExplorationScript.tile_center_world(goal), goal, "attack", tile, "", id,
		MOVE_PATH_BUDGET, "manual"))


func command_selected_attack(id: String) -> bool:
	if _selected == null or colony == null:
		return false
	var actor_id: String = str(_selected.get("stable_id"))
	if not colony.call("is_alive", actor_id) or combat_mode(actor_id) == "draft":
		return false
	if not _attack_route(_selected, id):
		return false
	_detach_auto(_selected, "attack command")
	_release_manual(actor_id)
	_combat_orders[actor_id] = {"mode": "attack", "anchor": _selected.call("world_tile"), "target": id}
	return true


func _apply_attack_cycle(worker: Object) -> void:
	if colony == null:
		worker.call("cancel_work")
		return
	var id: String = str(worker.get("work_tech"))
	var monster: Dictionary = colony.call("monster_record", id)
	if monster.is_empty() or int(monster.get("hp", 0)) <= 0:
		worker.call("cancel_work")
		return
	var tile := Vector2i(int(monster["x"]), int(monster["y"]))
	var here: Vector2i = worker.call("world_tile")
	var order: Dictionary = _combat_orders.get(str(worker.get("stable_id")), {})
	var anchor: Vector2i = order.get("anchor", here)
	if tile_state(tile) != ExplorationScript.VISIBLE or absi(tile.x - anchor.x) + absi(tile.y - anchor.y) > 16:
		worker.call("cancel_work")
		return
	if absi(tile.x - here.x) + absi(tile.y - here.y) <= 1:
		strike_monster(id)
	elif not _attack_route(worker, id):
		worker.call("cancel_work")


func _industrial_powered(building_id: String) -> bool:
	if colony == null or not bool(colony.call("is_complete", building_id)):
		return false
	_power_for_building(building_id)
	return IndustrialPowerScript.building_is_powered(_power_cache, building_id)


func _drill_once_offer(building_id: String) -> Dictionary:
	var actor_id := selected_colonist_id()
	if colony == null or scheduler == null or actor_id.is_empty() or selected_colonist_ids() != [actor_id] \
			or not bool(colony.call("is_alive", actor_id)) or not is_building_complete(building_id):
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_DEEP_DRILLER \
			or bool(record.get("power_disabled", false)) or not _building_visible(record):
		return {}
	var owner := str(scheduler.call("owner_of", "industrial:" + building_id))
	if not owner.is_empty() and owner != actor_id:
		return {}
	var origin: Vector2i = colony.call("building_origin", building_id)
	if (colony.call("underground_target", origin) as Dictionary).is_empty():
		return {}
	return {"site": building_id, "actor": actor_id}


func _targeted_scan_ore(item: String) -> int:
	match item:
		ItemTypesScript.ID_IRON_ORE:
			return IndustrialOreKinds.ORE_IRON
		ItemTypesScript.ID_COPPER_ORE:
			return IndustrialOreKinds.ORE_COPPER
	return IndustrialOreKinds.ORE_NONE


func _can_offer_targeted_scan(id: String, actor: String) -> bool:
	if colony == null or scheduler == null or id.is_empty() or actor.is_empty() \
			or selected_colonist_ids() != [actor] or not is_instance_valid(_selected) \
			or bool(_selected.get("incapacitated")) or not bool(colony.call("is_alive", actor)):
		return false
	var record: Dictionary = colony.call("get_building", id)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_UNDERGROUND_SCANNER \
			or bool(record.get("power_disabled", false)) or not is_building_complete(id) \
			or not _building_visible(record):
		return false
	var owner := str(scheduler.call("owner_of", "industrial:" + id))
	return owner.is_empty() or owner == actor


func command_selected_industrial(building_id: String, one_load: bool = false, targeted_scan: String = "") -> Dictionary:
	if _selected == null or colony == null or not is_building_complete(building_id):
		return {"ok": false, "error": "Select a colonist and a completed device"}
	var record: Dictionary = colony.call("get_building", building_id)
	var type_id: String = str(record.get("type", ""))
	if not BuildingTypesScript.can_switch_industrial_power(type_id):
		return {"ok": false, "error": "Not an industrial device"}
	if bool(record.get("power_disabled", false)):
		return {"ok": false, "error": "Device power switched off"}
	if one_load and _drill_once_offer(building_id).is_empty():
		return {"ok": false, "error": tr("The drill order changed. Open the menu again.")}
	if not targeted_scan.is_empty() and (one_load or _targeted_scan_ore(targeted_scan) == IndustrialOreKinds.ORE_NONE \
			or not _can_offer_targeted_scan(building_id, selected_colonist_id())):
		return {"ok": false, "error": tr("Scanner or selected resident changed. Open the menu again.")}
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	var plan: Dictionary = _plan_direct((_selected as Object).call("world_tile"), interact, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {"ok": false, "error": "There is no route to that target"}
	_detach_auto(_selected, "manual industrial work")
	var actor_id: String = str((_selected as Object).get("stable_id"))
	if not _claim_manual(actor_id, "industrial:" + building_id):
		return {"ok": false, "error": "Device already has an operator"}
	var kind: String = "scan" if type_id == "underground_scanner" else "drill"
	var trip_mode := "drill_once" if one_load else targeted_scan
	if not bool((_selected as Object).call("command_work_path", plan.get("path", []),
			ExplorationScript.tile_center_world(interact), interact, kind, interact, building_id, trip_mode, MOVE_PATH_BUDGET, "manual")):
		_release_manual(actor_id)
		return {"ok": false, "error": "Industrial work command rejected"}
	return {"ok": true, "error": ""}


func _apply_industrial_cycle(worker: Node, tile: Vector2i) -> void:
	var id: String = str(worker.get("work_building_id"))
	if colony == null or not is_building_complete(id):
		_fail_work_target(worker, "Industrial device was removed")
		return
	if (colony.call("building_interact_tile", id) as Vector2i) != tile or (worker.call("world_tile") as Vector2i) != tile:
		_fail_work_target(worker, "Operator is not at the device")
		return
	if not _industrial_powered(id):
		return
	if str(worker.get("work_kind")) == "scan":
		var target_item := str(worker.get("work_tech"))
		var ore := _targeted_scan_ore(target_item)
		var worker_id := str(worker.get("stable_id"))
		if ore != IndustrialOreKinds.ORE_NONE and (str(worker.get("work_source")) != "manual" \
				or str(_manual_claims.get(worker_id, "")) != "industrial:" + id):
			_fail_work_target(worker, tr("Scanner or selected resident changed. Open the menu again."), false)
			return
		var row: Dictionary = colony.call("discover_underground", id, _session_extent(_session), ore)
		if not row.is_empty():
			var cell: Dictionary = row["cells"][0]
			_underground_view.queue_redraw()
			show_toast(tr("Underground deposit discovered at (%d, %d)") % [int(cell["x"]), int(cell["y"])])
		if ore != IndustrialOreKinds.ORE_NONE:
			# One powered work cycle consumes only this transient assignment,
			# whether or not the normal geology found a matching deposit.
			worker.call("cancel_work")
			_release_manual(worker_id)
			if row.is_empty():
				show_toast(tr("No %s found this scan. Try a general scan.") % PlayerTextScript.item_name(target_item))
		return
	# The ledger calls the writer only for a discovered, nonempty target.
	# Capture that boundary rather than searching again or guessing why a tile failed.
	var output_attempt := {"started": false}
	var write_output := func(item: String, count: int) -> bool:
		output_attempt["started"] = true
		return _write_drill_output(item, count, id)
	var result: Dictionary = colony.call("extract_underground", id, write_output)
	var worker_id: String = str(worker.get("stable_id"))
	if result.is_empty():
		if output_attempt["started"]:
			_note(worker_id, "drill output blocked")
		else:
			# The valid writer was not called: no discovered, nonempty target
			# remains in this drill's existing bounded extraction area.
			if str(worker.get("work_source")) == "manual" \
					and str(_manual_claims.get(worker_id, "")) == "industrial:" + id:
				worker.call("cancel_work")
				_release_manual(worker_id)
			_note(worker_id, "drill no discovered ore")
	else:
		if str(_work_notes.get(worker_id, "")) in ["drill output blocked", "drill no discovered ore"]:
			_note(worker_id, "")
			worker.set("auto_note", "")
		_underground_view.queue_redraw()
		if str(worker.get("work_tech")) == "drill_once" and str(worker.get("work_source")) == "manual" \
				and str(_manual_claims.get(worker_id, "")) == "industrial:" + id:
			worker.call("cancel_work")
			_release_manual(worker_id)


func _write_drill_output(item: String, count: int, building_id: String) -> bool:
	var origin: Vector2i = colony.call("building_origin", building_id)
	var marked: Array[Vector2i] = []
	var neighbour_cells: Array[Vector2i] = []
	var unmarked: Array[Vector2i] = []
	for offset in [Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, 2), Vector2i(1, 2)]:
		var tile: Vector2i = origin + offset
		neighbour_cells.append(tile)
		if work_settings != null and work_settings.stockpile_tiles.has(tile):
			# Do not disturb a player's pickup claim or inspect an unseen marked cell.
			if not _stockpile_rejects_nonwood(tile, item) \
					and tile_state(tile) == ExplorationScript.VISIBLE and (scheduler == null \
					or str(scheduler.call("owner_of", _ground_pickup_key(tile))) == ""):
				marked.append(tile)
		else:
			unmarked.append(tile)
	# Keep a player's valid marked discharge position ahead of any implicit
	# depot; storage is an option only in the same original output footprint.
	if _try_drill_ground_output(item, count, marked):
		return true
	if _try_drill_depot_output(item, count, neighbour_cells):
		return true
	return _try_drill_ground_output(item, count, unmarked)


func _try_drill_depot_output(item: String, count: int, cells: Array[Vector2i]) -> bool:
	if item not in [ItemTypesScript.ID_IRON_ORE, ItemTypesScript.ID_COPPER_ORE]:
		return false
	var checked: Dictionary = {}
	for tile: Vector2i in cells:
		if tile_state(tile) != ExplorationScript.VISIBLE:
			continue
		var building := building_at(tile)
		if str(building.get("type", "")) != BuildingTypesScript.TYPE_MINERAL_DEPOT:
			continue
		var depot := str(building.get("id", ""))
		if depot.is_empty() or checked.has(depot):
			continue
		checked[depot] = true
		# Preflight the full load because the shared storage API can accept
		# only part of a transfer. The commit is synchronous with this check.
		var gate: Dictionary = colony.call("can_accept_storage", depot, item, count)
		if not bool(gate.get("ok", false)) or int(gate.get("accepted", 0)) != count:
			continue
		var result: Dictionary = colony.call("add_storage", depot, item, count)
		if bool(result.get("ok", false)) and int(result.get("accepted", 0)) == count:
			return true
	return false


func _try_drill_ground_output(item: String, count: int, cells: Array[Vector2i]) -> bool:
	for tile: Vector2i in cells:
		if not is_tile_walkable(tile) or not building_at(tile).is_empty() or _colonist_on_tile(tile) != null:
			continue
		var info: Dictionary = ground_items_at(tile)
		if not bool(info.get("available", false)):
			continue
		var total: int = 0
		var compatible: bool = true
		for stack in info.get("items", []):
			if str(stack.get("item_type_id", "")) != item:
				compatible = false
				break
			total += int(stack.get("count", 0))
		if not compatible or total + count > ItemTypesScript.MAX_STACK_COUNT:
			continue
		var result: Dictionary = _add_ground_items(tile, item, count)
		if bool(result.get("ok", false)):
			return true
	return false


func _apply_research_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var building_id: String = str(colonist.get("work_building_id"))
	var tech_id: String = str(colonist.get("work_tech"))
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty():
		_fail_work_target(colonist, "research bench was removed")
		return
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH:
		_fail_work_target(colonist, "target is not a research bench")
		return
	if (colony.call("building_interact_tile", building_id) as Vector2i) != tile:
		_fail_work_target(colonist, "research bench moved")
		return
	# Research is credited only from the bench's own interaction cell. A colonist
	# that never arrived (for example because its path could not be re-planned)
	# must not submit seconds from a distance.
	if (colonist.call("world_tile") as Vector2i) != tile:
		_fail_work_target(colonist, "not at the research bench interaction cell")
		return
	var work_period: float = float(colonist.get("work_period"))
	if bool(colony.call("research_bench_is_sheltered", building_id)):
		work_period *= ResearchTreeScript.SHELTERED_BENCH_FACTOR
	var result: Dictionary = colony.call("add_research_seconds", tech_id, work_period)
	if not bool(result.get("ok", false)):
		_fail_work_target(colonist, "research target is no longer available")
		return
	if bool(result.get("completed", false)):
		if _automatic_research_focus == tech_id:
			_automatic_research_focus = ""
		# Nothing left to do on this node; the scheduler picks the next one.
		colonist.call("cancel_work")
		_release_auto(colonist, "research complete")
		match tech_id:
			ResearchTreeScript.TECH_DEEP_DRILLING:
				show_toast(tr("Research complete: %s. Next: %s at the research bench.") % [
					PlayerTextScript.tech_name(tech_id),
					PlayerTextScript.tech_name(ResearchTreeScript.TECH_SCANNER)])
			ResearchTreeScript.TECH_SCANNER:
				show_toast(tr("Research complete: %s. Build %s from the Architect menu.") % [
					PlayerTextScript.tech_name(tech_id),
					PlayerTextScript.building_name(BuildingTypesScript.TYPE_UNDERGROUND_SCANNER)])
			_:
				var reward := ResearchTreeScript.reward_label(tech_id)
				if not reward.is_empty():
					show_toast(tr("Research complete: %s. Unlocks: %s") % [PlayerTextScript.tech_name(tech_id), tr(reward)])


## --- MVP-03-A: Architect menu and blueprint placement -----------------------

## Where the build preview looks. A pinned cursor (tests only) wins over the
## mouse so the preview can be asserted from a headless run; gameplay leaves the
## pin off and gets the real cursor.
func _build_cursor_tile() -> Vector2i:
	if _architect_cursor_pinned:
		return _architect_cursor
	if _deposit_preview_origin is Vector2i and architect != null \
			and str(architect.call("type_id")) == BuildingTypesScript.TYPE_DEEP_DRILLER:
		return _deposit_preview_origin
	return hover_tile()


## Pins the build preview to `tile` and moves the session there immediately, so a
## caller does not have to wait for the next frame to see the new preview.
func set_architect_cursor(tile: Vector2i) -> void:
	_architect_cursor = tile
	_architect_cursor_pinned = true
	if architect != null and bool(architect.call("placing")):
		architect.call("set_origin", tile)


func clear_architect_cursor() -> void:
	_architect_cursor_pinned = false


## Opens / closes the build menu. B is the player-facing way in.
func toggle_architect() -> void:
	_cancel_ground_rest_tool()
	_berry_overlay.cancel()
	if architect == null:
		return
	architect.call("toggle_menu")


func toggle_architect_mouse_batch() -> bool:
	if architect == null or _load_failed or _actor_location_plan != null \
			or _actor_location_restore_failed or get_tree().paused or _world_map_open():
		return false
	return bool(architect.call("toggle_mouse_batch"))


## Everything the HUD and a test need to describe the current session without
## Consumes one Esc on behalf of the build session. The HUD calls this from its
## earlier _input pass so the template PauseMenuController (also listening for
## ui_cancel in _unhandled_input) never opens the pause menu while the player
## is placing a blueprint or choosing a building. Returns true only when the
## build session actually handled the key.
func consume_architect_escape() -> bool:
	if _cancel_ground_rest_tool():
		return true
	if architect == null:
		return false
	if bool(architect.call("placing")):
		architect.call("back_to_menu")
		return true
	if bool(architect.call("menu_open")):
		architect.call("close")
		return true
	return false


## reaching into the object.
func architect_status() -> Dictionary:
	if architect == null:
		return {"active": false, "state": "closed", "rows": [], "status": ""}
	return {
		"active": bool(architect.call("active")),
		"state": str(architect.call("state")),
		"category": str(architect.call("category")),
		"category_label": str(architect.call("category_label")),
		"categories": architect.call("categories"),
		"selected_index": int(architect.call("selected_index")),
		"selected": architect.call("selected_row"),
		"rows": architect.call("rows"),
		"type_id": str(architect.call("type_id")),
		"status": str(architect.call("status_text")),
		"last_error": str(architect.get("last_error")),
		"last_placed_id": str(architect.get("last_placed_id")),
		"supports_batch": bool(architect.call("supports_drag")),
		"mouse_batch_armed": bool(architect.call("mouse_batch_armed")),
		"batch_dragging": bool(architect.call("dragging")),
		"can_undo_single": not _architect_single_undo_id().is_empty(),
	}


## Programmatic selection, shared by the menu hotkey and the tests. Returns the
## ArchitectMode answer so a caller can assert the refusal reason.
func choose_building(type_id: String) -> Dictionary:
	_deposit_preview_origin = null
	if architect == null:
		return {"ok": false, "error": "build session unavailable"}
	return architect.call("choose_type", type_id)


## Switches the menu category. Returns the new category, "" when disabled.
func set_architect_category(category_id: String) -> String:
	if architect == null:
		return ""
	architect.call("open_menu")
	architect.call("cycle_category", 0)
	var categories: Array = architect.call("categories")
	if not categories.has(category_id):
		return str(architect.call("category"))
	while str(architect.call("category")) != category_id:
		var before: String = str(architect.call("category"))
		architect.call("cycle_category", 1)
		if str(architect.call("category")) == before:
			break
	return str(architect.call("category"))


func _architect_single_undo_id() -> String:
	if colony == null or architect == null or not bool(architect.call("placing")) \
			or bool(architect.call("dragging")):
		return ""
	var id := str(architect.get("last_single_blueprint_id"))
	if id.is_empty():
		return ""
	var record: Dictionary = colony.call("get_building", id)
	return id if str(record.get("state", "")) == "blueprint" and _building_visible(record) else ""


## Places the currently selected blueprint at `tile`. This is the single path the
## mouse click and the tests both use, so what a test asserts is what a player
## gets.
func place_blueprint_at(tile: Vector2i) -> Dictionary:
	if architect == null:
		return {"ok": false, "id": "", "error": "build session unavailable"}
	if not bool(architect.call("placing")):
		return {"ok": false, "id": "", "error": "no building selected"}
	architect.call("set_origin", tile)
	var placed: Dictionary = architect.call("commit")
	if bool(placed.get("ok", false)):
		_record_player_action("blueprint")
	return placed


func place_blueprint_at_cursor() -> Dictionary:
	# The click places where the preview already stands. Both go through the same
	# resolver, so a placed wall can never be one tile away from the ghost the
	# player was looking at.
	return place_blueprint_at(_build_cursor_tile())


## What the preview would do at `tile` without placing anything. Leaves the
## session's own origin untouched so a test can probe a spot without moving the
## player's cursor.
func blueprint_preview_at(tile: Vector2i) -> Dictionary:
	if architect == null:
		return {"active": false, "valid": false, "error": "build session unavailable"}
	var previous: Vector2i = architect.call("origin")
	var had_hover: bool = bool(architect.call("has_hover"))
	architect.call("set_origin", tile)
	var view: Dictionary = architect.call("preview")
	if had_hover:
		architect.call("set_origin", previous)
	return view


## Last painted preview state. Test-facing only.
func preview_report() -> Dictionary:
	if _blueprint_preview == null:
		return {"drawn": false, "cells": 0, "valid": false, "error": "", "type_id": "", "origin": Vector2i.ZERO, "draws": 0}
	return {
		"drawn": bool(_blueprint_preview.get("drawn_preview")),
		"cells": int(_blueprint_preview.get("drawn_cells")),
		"valid": bool(_blueprint_preview.get("preview_valid")),
		"error": str(_blueprint_preview.get("preview_error")),
		"type_id": str(_blueprint_preview.get("drawn_type_id")),
		"origin": _blueprint_preview.get("drawn_origin"),
		"draws": int(_blueprint_preview.get("draw_calls")),
	}


func blueprint_preview_signature() -> String:
	if _blueprint_preview == null:
		return "none"
	return str(_blueprint_preview.call("signature"))


## Ids of every blueprint (not yet finished) in stable order.
func blueprint_ids() -> Array:
	var result: Array = []
	if colony == null:
		return result
	for building_id in colony.call("building_ids"):
		if not bool(colony.call("is_complete", str(building_id))):
			result.append(str(building_id))
	return result


## "blueprint" / "complete" / "" straight from the colony record.
func building_state_of(building_id: String) -> String:
	if colony == null:
		return ""
	return str(colony.call("building_state", building_id))


func is_building_complete(building_id: String) -> bool:
	if colony == null:
		return false
	return bool(colony.call("is_complete", building_id))


## What still has to be carried to a blueprint ({} once it is fully supplied).
func building_missing_materials(building_id: String) -> Dictionary:
	if colony == null:
		return {}
	return colony.call("missing_materials", building_id)


## What already arrived at a blueprint, item type id -> count.
func building_delivered_materials(building_id: String) -> Dictionary:
	if colony == null:
		return {}
	return colony.call("delivered_of", building_id)


## Exact bill of a building, independent of what has arrived.
func building_bill(building_id: String) -> Dictionary:
	if colony == null:
		return {}
	return colony.call("build_materials", building_id)


## 0..1 of the construction time already served; 1.0 for a finished building.
func building_construction_fraction(building_id: String) -> float:
	if colony == null:
		return 0.0
	return float(colony.call("construction_fraction", building_id))


## True when the FINISHED building at that tile blocks movement. Blueprints and
## empty tiles never block.
func tile_blocks_movement(tile: Vector2i) -> bool:
	if colony == null:
		return false
	return bool(colony.call("blocks_movement_at", tile))


## --- MVP-02C-A: buildings and research -------------------------------------


## Instant, free placement (prototype rule). Returns the stable id on success so
## callers and tests never have to guess it.
func place_building(type_id: String, origin: Vector2i) -> Dictionary:
	if colony == null:
		return {"ok": false, "id": "", "error": "colony state unavailable"}
	var placed: Dictionary = colony.call("place_building", type_id, origin)
	if bool(placed.get("ok", false)):
		_record_player_action("blueprint")
	return placed


## Called only after a failed voluntary demolition; report physical stock,
## not a reservation or currently selected item.
func _demolition_refusal_reason(building_id: String) -> String:
	if colony != null and int(colony.call("storage_total", building_id)) > 0:
		return "Empty this storage before demolishing it"
	if not _blueprint_refund(building_id).is_empty():
		return "Cannot return delivered materials onto nearby ground"
	return "That building cannot be demolished"


func _blueprint_refund(building_id: String) -> Dictionary:
	var materials: Dictionary = {}
	if colony == null or str(colony.call("building_state", building_id)) != "blueprint":
		return materials
	var delivered: Dictionary = colony.call("delivered_of", building_id)
	for id: String in delivered:
		if int(delivered[id]) > 0:
			materials[id] = int(delivered[id])
	return materials


## Keep the blueprint, its physical deliveries and its workers until every
## ground write can commit. Snapshots restore original stacks and IDs in reverse
## order. Finished buildings and non-player destruction never use this path.
func _cancel_supplied_blueprint(building_id: String, origin: Vector2i, materials: Dictionary,
		at_origin: bool = false) -> bool:
	if _streamer == null:
		return false
	var drop := origin
	if not at_origin:
		var have_ground := false
		for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var candidate := origin + offset
			if is_tile_walkable(candidate):
				drop = candidate
				have_ground = true
				break
		if not have_ground:
			return false
	var removed := bool(_streamer.call("edit_ground_cell", drop,
		func(data: Object, local: Vector2i) -> bool:
			return _commit_blueprint_refund(data, local, building_id, materials), at_origin))
	if removed and fog != null:
		fog.call("refresh_visible")
	return removed


func _commit_blueprint_refund(data: Object, local: Vector2i, building_id: String, materials: Dictionary) -> bool:
	var undo: Array[Dictionary] = []
	var written := true
	var ids := materials.keys()
	ids.sort()
	for id: String in ids:
		var capture: Dictionary = data.call("capture_item_group", local, id)
		if not bool(capture.get("ok", false)):
			written = false
			break
		undo.append({"id": id, "capture": capture})
		var placed: Dictionary = data.call("add_ground_items", local, id, materials[id])
		if not bool(placed.get("ok", false)) or _inject_transfer_fault == "cancel_blueprint_ground":
			written = false
			break
	if written and bool(colony.call("remove_building", building_id)):
		return true
	for i in range(undo.size() - 1, -1, -1):
		var item: Dictionary = undo[i]
		var restored: Dictionary = data.call("restore_item_group", local, item.id, item.capture)
		if not bool(restored.get("ok", false)):
			push_error("Canceled blueprint ground rollback failed")
	return false


## Demolition also clears any colonist working at that bench. Research progress
## and (later) discovered deposits are deliberately untouched.
func demolish_building(building_id: String, refund_at_origin: bool = false) -> bool:
	if colony == null:
		return false
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty():
		return false
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	var refund := _blueprint_refund(building_id)
	var removed := bool(colony.call("remove_building", building_id)) if refund.is_empty() \
		else _cancel_supplied_blueprint(building_id, colony.call("building_origin", building_id), refund, refund_at_origin)
	if not removed:
		return false
	_zoned_berry_after.erase(building_id)
	for colonist in _colonists:
		var c: Object = colonist
		var id := str(c.get("stable_id"))
		if _stop_shared_production_with_removed_source(c, building_id):
			continue
		var wood_order: Dictionary = _manual_priority_wood_hauls.get(id, {})
		if str(wood_order.get("storage", "")) == building_id:
			_stop_priority_wood_haul(c)
			continue
		if str(c.get("work_building_id")) == building_id:
			var deposit: Dictionary = _manual_pantry_deposits.get(id, {})
			var deposit_key := "pantry:store:%s" % id
			if str(c.get("work_kind")) == "store_carried_food" and str(c.get("work_source")) == "manual" \
					and str(deposit.get("building_id", "")) == building_id \
					and str(_manual_claims.get(id, "")) == deposit_key:
				c.call("stop")
				_release_manual(id)
				continue
			if str(record.get("state", "")) == "blueprint":
				var manual_key := str(_manual_claims.get(id, ""))
				var manual_site_job := str(c.get("work_source")) == "manual" and manual_key in [
					"build:" + building_id, "haul:%s:deliver:%s" % [building_id, id]]
				c.call("stop")
				# Reconciliation does not run while paused. Release this canceled
				# site's explicit claim now; neither path touches carried cargo.
				if manual_site_job:
					_release_manual(id)
				else:
					_release_auto(c)
			else:
				var kind := str(c.get("work_kind"))
				if kind in ["produce", "produce_fetch", "research", "scan", "drill"]:
					_stop_completed_worksite_trip(c, id, building_id, kind)
				else:
					c.call("cancel_work")
					_release_auto(c, "worksite demolished")
		elif str(record.get("type", "")) == BuildingTypesScript.TYPE_RESEARCH_BENCH \
				and str(c.get("work_kind")) == "research" and str(c.get("work_building_id")) == "" \
				and (c.get("work_tile") as Vector2i) == interact:
			# Legacy unnamed research routes can only belong to this actual bench.
			_stop_completed_worksite_trip(c, id, building_id, "research")
	return true


func _stop_shared_production_with_removed_source(worker: Object, source: String) -> bool:
	var trip: Dictionary = _auto_assignments.get(str(worker.get("stable_id")), {})
	if str(worker.get("work_kind")) != "produce_fetch" or str(trip.get("storage", "")) != source \
			or bool(trip.get("selected_meal", false)):
		return false
	# A source vanished, not the destination bill. Release the walking worker
	# without changing that bill, its progress, or anything already carried.
	worker.call("stop")
	_release_auto(worker, "the storage building is no longer usable")
	return true


func _stop_completed_worksite_trip(worker: Object, id: String, site: String, kind: String) -> void:
	var manual_key := str(_manual_claims.get(id, ""))
	var industrial := kind in ["scan", "drill"] and manual_key == "industrial:" + site
	var research := kind == "research" and manual_key == "research:" + str(worker.get("work_tech"))
	# cancel_work() alone leaves has_move_target true while walking to the
	# removed station. Stop the bound route, not anybody else's order or cargo.
	worker.call("stop")
	if industrial or research:
		_release_manual(id)
	_release_auto(worker, "worksite demolished")


func building_at(world_tile: Vector2i) -> Dictionary:
	if colony == null:
		return {}
	return colony.call("building_at_tile", world_tile)


## Order the selected colonist to research `tech_id` at `building_id`.
## Returns a dictionary because there are several legitimate refusals (no
## selection, wrong building, prerequisite missing, already complete) and the
## driver asserts on the reason.
func command_selected_research(building_id: String, tech_id: String) -> Dictionary:
	if _selected == null:
		return {"ok": false, "tile": Vector2i.ZERO, "error": "no colonist selected"}
	if colony == null:
		return {"ok": false, "tile": Vector2i.ZERO, "error": "colony state unavailable"}
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty():
		return {"ok": false, "tile": Vector2i.ZERO, "error": "unknown building '%s'" % building_id}
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH:
		return {"ok": false, "tile": Vector2i.ZERO, "error": "building '%s' is not a research bench" % building_id}
	# MVP-03-A: a bench only works once it is finished. The blueprint keeps the id
	# the finished bench will have, so the check has to be the lifecycle state and
	# not the id or the type.
	if not bool(colony.call("is_complete", building_id)):
		return {"ok": false, "tile": Vector2i.ZERO, "error": "research bench '%s' is not finished yet" % building_id}
	if not bool(colony.call("can_research", tech_id)):
		return {"ok": false, "tile": Vector2i.ZERO, "error": "research '%s' is not available" % tech_id}
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	if _research_bench_in_use(building_id, _selected):
		return {"ok": false, "tile": interact, "error": tr("This research bench is in use")}
	var from_tile: Vector2i = (_selected as Object).call("world_tile")
	var plan: Dictionary = _plan_direct(from_tile, interact, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {"ok": false, "tile": interact, "error": "research bench is unreachable: " + str(plan.get("reason", ""))}
	_detach_auto(_selected, "manual research")
	var colonist_id: String = str((_selected as Object).get("stable_id"))
	# Same exclusivity rule as mining: the player's tech is reserved while the
	# manual order runs, so a second colonist cannot be dispatched onto it.
	if not _claim_manual(colonist_id, "research:%s" % tech_id):
		_note(colonist_id, "target already ordered by another colonist")
		return {"ok": false, "tile": interact, "error": "research target is already ordered by another colonist"}
	if not bool((_selected as Object).call("command_work_path", plan.get("path", []),
			ExplorationScript.tile_center_world(interact), interact, "research", interact, building_id, tech_id,
			MOVE_PATH_BUDGET, "manual")):
		_release_manual(colonist_id)
		return {"ok": false, "tile": interact, "error": "research command rejected"}
	_manual_research_ticket += 1
	_selected.set_meta("manual_research_ticket", _manual_research_ticket)
	_record_player_action("research")
	return {"ok": true, "tile": interact, "error": ""}


## Convenience for the prototype hotkey: pick the first available node.
func command_selected_research_next(building_id: String) -> Dictionary:
	if colony == null:
		return {"ok": false, "tile": Vector2i.ZERO, "error": "colony state unavailable"}
	var available: Array = colony.call("available_research")
	if available.is_empty():
		return {"ok": false, "tile": Vector2i.ZERO, "error": "no research available"}
	return command_selected_research(building_id, str(available[0]))


func research_summary() -> Dictionary:
	if colony == null:
		return {"unlocked": [], "available": [], "progress": {}}
	var progress: Dictionary = {}
	for tech_id in ResearchTreeScript.all_ids():
		progress[str(tech_id)] = {
			"seconds": float(colony.call("progress_of", str(tech_id))),
			"fraction": float(colony.call("research_fraction", str(tech_id))),
			"required": ResearchTreeScript.required_seconds(str(tech_id)),
			"unlocked": bool(colony.call("is_unlocked", str(tech_id))),
		}
	return {
		"unlocked": colony.call("unlocked_ids"),
		"available": colony.call("available_research"),
		"progress": progress,
	}


func colony_state() -> Dictionary:
	return colony.call("serialize") if colony != null else {}


func get_selected_index() -> int:
	return _colonists.find(_selected)


## Only the selection changes here. Issue #25: switching colonists must never
## move the camera -- the player decides where to look, and F is the explicit
## one-shot way to bring a colonist into view.
## Stable id of the colonist the player is looking at, or "" when none is
## selected. The HUD needs the id, not the node: every report is keyed by it.
func selected_colonist_id() -> String:
	if _selected == null or not is_instance_valid(_selected):
		return ""
	return str((_selected as Object).get("stable_id"))


func selected_colonist_index() -> int:
	if _selected == null or not is_instance_valid(_selected):
		return -1
	return _colonists.find(_selected)


func colonist_ids() -> Array:
	var out: Array = []
	for colonist in _colonists:
		out.append(str((colonist as Object).get("stable_id")))
	return out


## Read-only group selection. Runtime-only and ordered by the scene, not
## the order in which the mouse crossed the actors.
func selected_colonist_ids() -> Array[String]:
	var ids: Array[String] = []
	for actor: Object in _colonists:
		if _can_world_select(actor):
			var id := str(actor.get("stable_id"))
			if _world_selected_ids.has(id):
				ids.append(id)
	return ids


func _can_world_select(actor: Object) -> bool:
	return is_instance_valid(actor) and (colony == null
		or bool(colony.call("is_alive", str(actor.get("stable_id")))))


func select_colonist(index: int) -> void:
	if index < 0 or index >= _colonists.size() or not _can_world_select(_colonists[index]):
		return
	var id := str(_colonists[index].get("stable_id"))
	_set_world_selection([id], id)
	_record_player_action("select")


## The HUD has the same selection-only operation as an empty, non-additive
## world box. Ongoing routes, work, inspection and camera state are untouched.
func clear_resident_selection() -> void:
	if _load_failed or _actor_location_restore_failed or _actor_location_plan != null or get_tree().paused:
		return
	_cancel_world_selection_gesture()
	var empty: Array[String] = []
	_set_world_selection(empty, "")


## World Shift-click and the portrait strip share the same membership rule.
func toggle_selected_colonist(id: String) -> void:
	if not _can_world_select(_colonist_by_id(id)):
		return
	var next := selected_colonist_ids()
	if next.has(id):
		next.erase(id)
		_set_world_selection(next, selected_colonist_id())
	else:
		next.append(id)
		_set_world_selection(next, id)
	if not next.is_empty():
		_record_player_action("select")
	show_toast(tr("%d selected") % next.size())


func _select_next_visible_colonist() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if not _waypoint_escape_allowed() or focus is LineEdit or focus is TextEdit \
			or (is_instance_valid(_berry_overlay) and _berry_overlay.active):
		return
	var view := get_viewport().get_visible_rect()
	var canvas := get_viewport().get_canvas_transform()
	var start := _colonists.find(_selected)
	for offset in range(1, _colonists.size() + 1):
		var index := (start + offset) % _colonists.size()
		var actor: Node2D = _colonists[index]
		if _can_world_select(actor) and view.has_point(canvas * actor.global_position) \
				and tile_state(actor.call("world_tile")) == ExplorationScript.VISIBLE:
			select_colonist(index)
			return


func _set_world_selection(ids: Array[String], primary_id: String) -> void:
	var accepted: Array[String] = []
	var first: Object = null
	var primary: Object = null
	for actor: Object in _colonists:
		if not is_instance_valid(actor):
			continue
		var id := str(actor.get("stable_id"))
		var selected := _can_world_select(actor) and ids.has(id)
		actor.call("set_selected", selected)
		if selected:
			accepted.append(id)
			if first == null:
				first = actor
			if id == primary_id:
				primary = actor
	var next_primary: Object = primary if primary != null else first
	if _camera_follow and (next_primary != _selected or accepted.size() != 1):
		disable_camera_follow()
	_world_selected_ids = accepted
	_selected = next_primary


## A single recall restores the selection; a quick second keyboard recall
## focuses the same group, without moving units or changing work priorities.
func _handle_session_control_group(event: InputEventKey) -> bool:
	if not event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return false
	var slot := _digit_action_index(event)
	if slot < 1 or slot > 9:
		return false
	if not _control_group_input_available():
		_last_keyboard_group_recall_slot = 0
		return true
	if event.shift_pressed:
		var live_ids := _living_control_group_members(slot)
		var now := Time.get_ticks_msec()
		var center := not live_ids.is_empty() and _last_keyboard_group_recall_slot == slot \
			and now - _last_keyboard_group_recall_ms <= CONTROL_GROUP_DOUBLE_RECALL_MS \
			and selected_colonist_ids() == live_ids
		recall_session_control_group(slot)
		_last_keyboard_group_recall_slot = 0 if center or live_ids.is_empty() else slot
		_last_keyboard_group_recall_ms = now
		if center:
			focus_selected()
	else:
		_last_keyboard_group_recall_slot = 0
		var ids := selected_colonist_ids()
		if not ids.is_empty():
			_session_control_groups[slot] = {"ids": ids, "primary": selected_colonist_id()}
			show_toast(tr("Saved control group %d") % slot)
	return true


func _control_group_input_available() -> bool:
	var focus := get_viewport().gui_get_focus_owner()
	if _load_failed or _actor_location_plan != null or _actor_location_restore_failed \
			or _world_map_open() or get_tree().paused or focus is LineEdit or focus is TextEdit \
			or (architect != null and bool(architect.call("active"))) or _combat_pending != "":
		return false
	if _hud != null:
		for overlay in ["help_visible", "guide_visible"]:
			if _hud.has_method(overlay) and _hud.call(overlay):
				return false
	return true


func _living_control_group_members(slot: int) -> Array[String]:
	var group: Dictionary = _session_control_groups.get(slot, {})
	var existing: Array = group.get("ids", [])
	var live_ids: Array[String] = []
	# Recall is about ownership/liveness, not visibility.
	for id: String in existing:
		if _can_world_select(_colonist_by_id(id)):
			live_ids.append(id)
	return live_ids


## Read-only projection for the HUD. The current world is the sole group owner.
func session_control_group_options() -> Array[Dictionary]:
	var options: Array[Dictionary] = []
	if _session_control_groups.is_empty() or not _control_group_input_available():
		return options
	for slot in range(1, 10):
		if not _session_control_groups.has(slot):
			continue
		var count := _living_control_group_members(slot).size()
		if count > 0:
			options.append({"slot": slot, "living": count})
	return options


func recall_session_control_group(slot: int) -> void:
	if not _control_group_input_available() or slot < 1 or slot > 9:
		return
	var group: Dictionary = _session_control_groups.get(slot, {})
	var live_ids := _living_control_group_members(slot)
	if live_ids.is_empty():
		_session_control_groups.erase(slot)
		return
	_set_world_selection(live_ids, str(group.get("primary", "")))
	show_toast(tr("Recalled control group %d") % slot)

func _make_world_selection_box() -> void:
	var layer := CanvasLayer.new()
	layer.name = "WorldSelectionLayer"
	layer.layer = 9 # Below management controls; never intercept the pointer.
	add_child(layer)
	_world_selection_box = Panel.new()
	_world_selection_box.name = "WorldSelectionBox"
	_world_selection_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.30, 0.85, 0.66, 0.13)
	style.border_color = Color(0.48, 1.0, 0.78, 0.94)
	style.set_border_width_all(1)
	_world_selection_box.add_theme_stylebox_override("panel", style)
	layer.add_child(_world_selection_box)
	_world_selection_box.hide()
	get_window().focus_exited.connect(_cancel_world_selection_gesture)
	get_window().mouse_exited.connect(_cancel_world_selection_gesture)


func _begin_world_selection_gesture(pos: Vector2, additive: bool, double_click: bool = false) -> void:
	_world_selection_generation += 1
	_world_selection_pending = true
	_world_selection_start = pos
	_world_selection_world_anchor = get_viewport().get_canvas_transform().affine_inverse() * pos
	_world_selection_drag_endpoint = null
	_world_selection_additive = additive
	_world_selection_double_click = double_click
	_world_selection_crossed_threshold = false
	_world_selection_box.hide()


func _draw_world_selection_gesture(pos: Vector2) -> void:
	if not _world_selection_crossed_threshold \
			and _world_selection_start.distance_squared_to(pos) < WORLD_SELECTION_DRAG_PX * WORLD_SELECTION_DRAG_PX:
		_world_selection_box.hide()
		return
	_world_selection_crossed_threshold = true
	_world_selection_drag_endpoint = pos
	_refresh_world_selection_box(pos)


func _world_selection_screen_rect(pos: Vector2, canvas: Transform2D) -> Rect2:
	var anchor := canvas * _world_selection_world_anchor
	return Rect2(anchor, pos - anchor).abs()


func _refresh_world_selection_box(pos: Vector2) -> void:
	var rect := _world_selection_screen_rect(pos, get_viewport().get_canvas_transform())
	if rect.size.length_squared() < WORLD_SELECTION_DRAG_PX * WORLD_SELECTION_DRAG_PX:
		_world_selection_box.hide()
		return
	_world_selection_box.position = rect.position
	_world_selection_box.size = rect.size
	_world_selection_box.show()


func _cancel_world_selection_gesture() -> void:
	_world_selection_pending = false
	_world_selection_crossed_threshold = false
	_world_selection_drag_endpoint = null
	if is_instance_valid(_world_selection_box):
		_world_selection_box.hide()


func _cancel_world_selection_release(generation: int) -> void:
	if _world_selection_generation == generation and _world_selection_pending:
		_cancel_world_selection_gesture()


func _world_pointer_blocks_selection(pos: Vector2) -> bool:
	# An interactive control may let through a release when it didn't
	# receive the original press. Check the real hovered mouse owner too.
	var control := get_viewport().gui_get_hovered_control()
	while is_instance_valid(control):
		if control.mouse_filter == Control.MOUSE_FILTER_STOP and control.get_global_rect().has_point(pos):
			return true
		control = control.get_parent_control()
	return false


func _finish_world_selection_gesture(pos: Vector2) -> void:
	var was_dragging := _world_selection_crossed_threshold
	var was_double_click := _world_selection_double_click
	var canvas := get_viewport().get_canvas_transform()
	_cancel_world_selection_gesture()
	if not was_dragging \
			and _world_selection_start.distance_squared_to(pos) < WORLD_SELECTION_DRAG_PX * WORLD_SELECTION_DRAG_PX:
		if was_double_click and _select_visible_residents_from_double_click(pos, _world_selection_additive):
			return
		if not _world_selection_additive:
			inspect_at_screen(pos)
			return
		var hit := world_hit_at_screen(pos)
		var index := int(hit.get("index", -1))
		if hit.get("kind", "") == "colonist" and index >= 0 and _can_world_select(_colonists[index]):
			toggle_selected_colonist(str(_colonists[index].get("stable_id")))
		_apply_world_inspection(hit, false)
		return
	var rect := _world_selection_screen_rect(pos, canvas)
	if rect.size.length_squared() < WORLD_SELECTION_DRAG_PX * WORLD_SELECTION_DRAG_PX:
		return # Dragging back to its current world anchor is not a click.
	var next: Array[String] = []
	if _world_selection_additive:
		next = selected_colonist_ids()
	for actor: Node2D in _colonists:
		if _can_world_select(actor) and tile_state(actor.call("world_tile")) == ExplorationScript.VISIBLE \
				and rect.has_point(canvas * actor.global_position):
			var id := str(actor.get("stable_id"))
			if not next.has(id):
				next.append(id)
	_set_world_selection(next, selected_colonist_id())
	if not next.is_empty():
		_record_player_action("select")
	show_toast(tr("%d selected") % next.size())


func _select_visible_residents_from_double_click(pos: Vector2, additive: bool) -> bool:
	var hit := world_hit_at_screen(pos)
	var index := int(hit.get("index", -1))
	if hit.get("kind") != "colonist" or index < 0 or index >= _colonists.size() \
			or not _can_world_select(_colonists[index]):
		return false
	var primary := str(_colonists[index].get("stable_id"))
	var viewport_rect := get_viewport().get_visible_rect()
	var canvas := get_viewport().get_canvas_transform()
	# Add to the command group, including previously selected off-screen
	# members, but only recruit new members via the existing visible gate.
	var next: Array[String] = []
	if additive:
		next = selected_colonist_ids()
	var primary_visible := false
	for actor: Node2D in _colonists:
		if _can_world_select(actor) and viewport_rect.has_point(canvas * actor.global_position) \
				and tile_state(actor.call("world_tile")) == ExplorationScript.VISIBLE:
			var id := str(actor.get("stable_id"))
			primary_visible = primary_visible or id == primary
			if not next.has(id):
				next.append(id)
	if not primary_visible:
		return false
	_set_world_selection(next, primary)
	_apply_world_inspection(hit, false)
	_record_player_action("select")
	show_toast(tr("%d selected") % next.size())
	return true


func get_fog_stats() -> Dictionary:
	return fog.call("stats") if fog != null else {}


func get_streamer_stats() -> Dictionary:
	return _streamer.call("get_debug_stats") if _streamer != null and _streamer.has_method("get_debug_stats") else {}


## Current camera chunk, used as the save's resume anchor.
func _camera_chunk() -> Vector2i:
	if _camera == null:
		return Vector2i.ZERO
	var center_tile: Vector2i = ExplorationScript.world_pos_to_tile(_camera.global_position)
	return ChunkCoordsScript.world_to_chunk(center_tile)


func _serialize_fog() -> Dictionary:
	return fog.state.call("serialize") if fog != null else {}


## Stage every chunk the streamer is still holding for the *current* world and
## commit `session` to disk. `exploration` is written verbatim, so callers can
## pass a specific slot's fog data instead of the live one. `colony_data` works
## the same way: a slot switch commits each slot with its own colony state.
## `world_time_value` is the target slot's own clock: a cross-slot commit must
## never copy the live slot's accumulated time into another save.
func _commit_session(session: Object, exploration: Dictionary, colony_data: Variant = null, world_time_value: float = -1.0, work_data: Variant = null) -> bool:
	if session == null:
		return false
	var colony_to_write: Object = colony if colony_data == null else (colony_data as Object)
	var work_to_write: Object = work_settings if work_data == null else (work_data as Object)
	if colony_data == null and session == _session:
		var locations: Dictionary = {}
		for actor in _colonists:
			if is_instance_valid(actor):
				var id: String = str(actor.get("stable_id"))
				if colony != null and bool(colony.call("is_alive", id)):
					locations[id] = actor.call("world_tile")
		session.call("set_actor_locations", locations)
	var time_to_write: float = simulation_time() if world_time_value < 0.0 else world_time_value
	# Collect once. The target writer validates this whole batch before
	# staging any of it, including in unbounded worlds.
	var collected: Array = []
	if _streamer != null and _streamer.has_method("collect_modified_chunks"):
		collected = _streamer.call("collect_modified_chunks")
	return bool(session.call("save_world", _camera_chunk(), time_to_write, {},
		collected, exploration, colony_to_write, work_to_write))


## Save into `slot` using that slot's own persistent session.
##
## Same slot  -> stage every modified chunk, then commit that session to disk.
## Other slot -> commit the current slot to its own file first, so no unsaved
##               edit is dropped, then build the target slot from the target
##               slot's own data only: an existing save is read from disk, a
##               missing one starts as a fresh world. Chunks modified in the
##               previous slot are never staged into the new session.
## Returns true only when the target slot's world.json was written and verified.
## Player-facing save. The session slot is whatever this world was started with,
## so "save" never asks the player to name a file.
func player_save(notify_failure: bool = true) -> Dictionary:
	var slot: String = _session_slot
	if save_slot(slot):
		var saved_slot_name := WorldLaunchScript.display_slot_name(_session_slot)
		show_toast(tr("Saved") if saved_slot_name.is_empty() else tr("Saved: %s") % saved_slot_name)
		return {"ok": true, "slot": slot, "error": ""}
	var error: String = last_save_error()
	if notify_failure:
		show_toast(tr("Could not save: %s") % error)
	var player_reason := ""
	if _actor_location_restore_failed:
		player_reason = "resident_locations_unavailable"
	elif _actor_location_plan != null:
		player_reason = "resident_locations_pending"
	return {"ok": false, "slot": slot, "error": error, "player_reason": player_reason}


## Player-facing reload of the current session slot.
func player_load() -> Dictionary:
	var result: Dictionary = load_slot(_session_slot)
	if bool(result.get("ok", false)):
		if _actor_location_plan == null:
			show_toast(tr("Loaded"))
	else:
		show_toast(tr("Could not load: %s") % str(result.get("error", "")))
	return result


func show_toast(text: String, seconds: float = 2.5) -> void:
	_toast_text = text
	_toast_left = seconds


func toast_text() -> String:
	if _actor_location_plan != null:
		return tr("Restoring colonist positions...")
	if _actor_location_restore_failed:
		return tr("Locations unavailable. Reload (%s) or return to the menu.") \
			% PlayerTextScript._shortcut(&"load_world", "F9")
	return _toast_text


func _record_player_action(action: String) -> void:
	player_action.emit(action)


## Issue #32 context hint input. Every content-bearing field is answered through
## the controller's visibility gates: a fogged tile returns only `visible=false`,
## so the HUD cannot name a resource, pile, tree or building the player cannot
## see (and cannot even say "nothing here" about one).
func player_context() -> Dictionary:
	var tile: Vector2i = hover_tile()
	var visible: bool = tile_state(tile) == ExplorationScript.VISIBLE
	var ctx: Dictionary = {
		"visible": visible,
		"selected": selected_colonist_id() != "",
	}
	if architect != null and bool(architect.call("active")):
		ctx["architect_menu"] = bool(architect.call("menu_open"))
		if ctx["architect_menu"]:
			ctx["architect_rows"] = architect.call("rows").size()
		ctx["placing"] = bool(architect.call("placing"))
		return ctx
	if not visible:
		return ctx
	# Same order as command_selected_at(): ore wins over a pile on the same tile.
	ctx["ore"] = is_mineable_ore(tile)
	ctx["ground"] = has_ground_items(tile)
	var tree: Dictionary = tree_info(tile)
	# `available` means the chunk answered, not that a tree is there. A mature or
	# growing tree_id is the fact the hint must describe; an empty cell with an
	# available chunk must fall through to the move hint.
	ctx["tree"] = bool(tree.get("available", false)) \
		and int(tree.get("tree_id", 0)) != 0 and int(tree.get("growth", 0)) > 0
	var building: Dictionary = building_at(tile)
	ctx["building"] = not building.is_empty()
	ctx["bench"] = ctx["building"] and str(building.get("type", "")) \
		== BuildingTypesScript.TYPE_RESEARCH_BENCH
	# The hint must match what command_selected_research() accepts: an
	# unfinished bench is refused, and a fully researched tree has no next node.
	# Both checks are read-only and only run on a VISIBLE tile.
	if bool(ctx["bench"]):
		var bench_id: String = str(building.get("id", ""))
		ctx["bench_complete"] = bench_id != "" and colony != null \
			and bool(colony.call("is_complete", bench_id))
		var available: Array = []
		if colony != null and colony.has_method("available_research"):
			available = colony.call("available_research") as Array
		ctx["research_available"] = not available.is_empty()
	ctx["walkable"] = is_tile_walkable(tile)
	return ctx


func _advance_toast(delta: float) -> void:
	if _toast_left <= 0.0:
		if _toast_text != "":
			_toast_text = ""
		return
	_toast_left -= delta
	if _toast_left <= 0.0:
		_toast_text = ""


func save_slot(slot: String) -> bool:
	_last_switch_error = ""
	if _actor_location_restore_failed:
		_last_switch_error = "save blocked: actor locations could not be restored"
		return false
	if _actor_location_plan != null:
		_last_switch_error = "save waiting for actor locations"
		return false
	if _load_failed:
		# Never write while the world we are holding is not the world on disk:
		# committing now would replace an unreadable save with a generated one.
		_last_switch_error = "save blocked: slot could not be loaded (%s); call start_new_world() to abandon it" % _load_failed_error
		return false
	if _session == null:
		_session = WorldSaveScript.new(slot)
		_session_slot = slot
		if _streamer != null and _streamer.has_method("set_disk_provider"):
			_streamer.call("set_disk_provider", _session)
		return _commit_session(_session, _serialize_fog())
	if _session_slot == slot:
		return _commit_session(_session, _serialize_fog())
	return _switch_slot_and_save(slot)


## Cross-slot save: persist the current slot, adopt the target slot's own world,
## then commit it. Source and target commits are not one disk transaction:
## a target I/O failure can follow a successful source save. For finite
## transitions, the live provider is not rebound until the target commits.
func _switch_slot_and_save(slot: String) -> bool:
	var previous_session: Object = _session
	var previous_slot: String = _session_slot

	var target: Object = WorldSaveScript.new(slot)
	var tested_target: Dictionary = {}
	# Read and validate the target scene before flushing or mutating the live slot.
	if target.call("has_save_file"):
		tested_target = target.call("load_world")
		if not tested_target.get("ok", false):
			_last_switch_error = str(tested_target.get("error", "target save could not be loaded"))
			return false
		_last_switch_error = _preflight_loaded_scene(target, tested_target)
		if not _last_switch_error.is_empty():
			return false

	# 1) The current slot keeps its own edits: flush them to its own file first.
	if not _commit_session(previous_session, _serialize_fog()):
		_last_switch_error = "current slot '%s' could not be saved: %s" % [
			previous_slot, str(previous_session.call("last_save_error"))
		]
		return false

	# 2) Target session: read the target slot from disk when it exists, otherwise
	#    it is a fresh world with no chunks and no exploration.
	var target_exploration: Dictionary = {}
	var target_colony: Object = ColonyStateScript.new()
	var target_work: Object = WorkSettingsScript.new()
	var target_time: float = 0.0
	if not tested_target.is_empty():
		target_exploration = tested_target.exploration
		target_colony = tested_target.colony_state
		target_work = tested_target.work_settings
		target_time = _decode_world_time(tested_target.get("world_time", 0.0))
	else:
		# A slot with no file is a new world and starts the way a new world does:
		# one editable identity shared by every colonist. Seeding it here is also
		# what keeps the first save of that slot out of the un-migrated-payload
		# guard, which would otherwise refuse to write a settings object that
		# describes nobody.
		_seed_new_game_identity(target_work)
		if not _prepare_work_settings(target_work):
			_last_switch_error = "target slot '%s' could not prepare work settings" % slot
			return false

	# 3) A finite transition writes the detached target state first. The
	# source was already saved, but its active chunks and pins must survive
	# a target I/O failure. Only the target's own decoded chunks are needed.
	if _session_extent(previous_session) != null or _session_extent(target) != null:
		var target_rules: Dictionary = target.call("get_bound_rules")
		var previous_content := Modules.Active.swap(target_rules.get("content", {}))
		var committed: bool = target.call("save_world", _camera_chunk(), target_time, {}, [],
			target_exploration, target_colony, target_work)
		Modules.Active.swap(previous_content)
		if not committed:
			_last_switch_error = "target slot '%s' could not be saved: %s" % [
				slot, str(target.call("last_save_error"))
			]
			return false
		_bind_session_visibility(target)
		_rebind_session_chunks(target)
		_session = target
		_session_slot = slot
	else:
		# Leave legacy unbounded-to-unbounded switch semantics unchanged.
		_bind_session_visibility(target)
		_rebind_session_chunks(target)
		_session = target
		_session_slot = slot
		if not _commit_session(target, target_exploration, target_colony, target_time, target_work):
			_last_switch_error = "target slot '%s' could not be saved: %s" % [
				slot, str(target.call("last_save_error"))
			]
			_session = previous_session
			_session_slot = previous_slot
			_bind_session_visibility(previous_session)
			_rebind_session_chunks(previous_session)
			return false

	# 5) The in-memory fog, colony AND clock now belong to the target slot.
	#    Only after the target file was verified do we adopt its time.
	apply_exploration(target_exploration)
	colony = target_colony
	work_settings = target_work
	_sync_finite_transition(previous_session, target)
	# The reservations of the previous slot must not follow the switch.
	# A previous movement target must not run during or after a new placement.
	if target.call("actor_location_section") != null:
		for actor in _colonists:
			if is_instance_valid(actor):
				actor.call("stop")
	_reset_runtime_work_state()
	_apply_colony_actor_needs()
	_apply_saved_world_time(target_time)
	_begin_actor_location_restore()
	return true


func last_switch_error() -> String:
	return _last_switch_error


## Scene checks only inspect live state and prepare the detached target ledgers.
func _preflight_loaded_scene(session: Object, result: Dictionary) -> String:
	var loaded_exploration: Variant = result.get("exploration", {})
	var loaded_colony: Variant = result.get("colony_state", null)
	var loaded_work: Variant = result.get("work_settings", null)
	var restored_time: float = _decode_world_time(result.get("world_time", 0.0))
	var scene_error := _finite_adoption_error(session)
	if scene_error.is_empty():
		if fog == null or fog.state == null or not (loaded_exploration is Dictionary):
			scene_error = "validated exploration payload could not be applied after load_slot"
		elif loaded_colony == null or not (loaded_colony is Object):
			scene_error = "validated colony state was not returned by load_world"
		else:
			var holder_error: String = str(loaded_colony.call("validate_cargo_holders", _stable_ids()))
			if holder_error != "":
				scene_error = "colony cargo is invalid: " + holder_error
			else:
				scene_error = _prepare_colony_needs(loaded_colony)
	if scene_error == "" and (loaded_work == null or not (loaded_work is Object) or not _prepare_work_settings(loaded_work)):
		scene_error = "validated work settings could not be applied after load_slot"
	if scene_error == "" and restored_time < 0.0:
		scene_error = "save slot has an invalid world_time"
	return scene_error


## Load `slot` from disk into a fresh session and adopt it.
## A failed load leaves the current session and chunk state untouched; it also
## keeps (or enters) the blocked state, so the failure can never be papered over
## by a later save.
func load_slot(slot: String) -> Dictionary:
	var fresh: Object = WorldSaveScript.new(slot)
	var result: Dictionary = fresh.call("load_world")
	if not bool(result.get("ok", false)):
		# A refused slot only invalidates the controller when there is no usable
		# world to fall back on (startup). Mid-session the held session is still
		# exactly what is on disk, and marking it load-failed would block saving
		# a world the player never left.
		if _session == null:
			_load_failed = true
			_load_failed_error = str(result.get("error", "unknown error"))
		return result
	# Validate scene-specific invariants before changing the held slot, policy,
	# live chunks, or fog. WorldSave has already validated the exploration codec.
	var loaded_exploration: Variant = result.get("exploration", {})
	var loaded_colony: Variant = result.get("colony_state", null)
	var loaded_work: Variant = result.get("work_settings", null)
	var restored_time: float = _decode_world_time(result.get("world_time", 0.0))
	var scene_error := _preflight_loaded_scene(fresh, result)
	if scene_error != "":
		if _session == null:
			_enter_load_failure(scene_error)
		result["ok"] = false
		result["error"] = scene_error
		return result
	var previous_session: Object = _session
	_session = fresh
	_session_slot = slot
	_load_failed = false
	_load_failed_error = ""
	_bind_session_visibility(fresh)
	_rebind_session_chunks(fresh)
	# WorldSave already decoded the same payload into a detached ExplorationState.
	# Do not report success if the live application ever breaks that contract.
	if not apply_exploration(loaded_exploration as Dictionary):
		_enter_load_failure("validated exploration payload could not be applied after load_slot")
		result["ok"] = false
		result["error"] = _load_failed_error
		return result
	colony = loaded_colony
	work_settings = loaded_work
	_sync_finite_transition(previous_session, fresh)
	_apply_saved_world_time(restored_time)
	for colonist in _colonists:
		(colonist as Object).call("stop")
	_reset_runtime_work_state()
	_apply_colony_actor_needs()
	_sync_cargo_visuals()
	if _streamer != null:
		_streamer.set_process(true)
	_begin_actor_location_restore()
	return result


func session_slot() -> String:
	return _session_slot


func session_modified_count() -> int:
	if _session == null:
		return -1
	return int(_session.call("modified_chunk_count"))


func session_has_chunk(c: Vector2i) -> bool:
	if _session == null:
		return false
	return bool(_session.call("has_modified_chunk", ChunkCoordsScript.chunk_key(c)))


func last_save_ok() -> bool:
	if _session == null:
		return false
	return bool(_session.call("last_save_ok"))


func last_save_error() -> String:
	if _session == null:
		return "no session"
	return str(_session.call("last_save_error"))


func last_saved_chunks() -> int:
	if _session == null:
		return -1
	return int(_session.call("last_saved_chunks"))


## --- ChunkStreamer persistence / eviction introspection (test helpers) ---

func collect_modified_keys() -> Array:
	var keys: Array = []
	if _streamer == null or not _streamer.has_method("collect_modified_chunks"):
		return keys
	for data in (_streamer.call("collect_modified_chunks") as Array):
		keys.append(str((data as Object).key))
	keys.sort()
	return keys


func stage_modified_chunks() -> Dictionary:
	if _streamer == null or not _streamer.has_method("stage_modified_chunks"):
		return {}
	return _streamer.call("stage_modified_chunks")


func chunk_queued_apply(c: Vector2i) -> bool:
	if _streamer == null or not _streamer.has_method("is_chunk_queued_apply"):
		return false
	return bool(_streamer.call("is_chunk_queued_apply", c))


func chunk_data(c: Vector2i) -> Object:
	if _streamer == null or not _streamer.has_method("get_active_chunk"):
		return null
	return _streamer.call("get_active_chunk", c)


func chunk_tile(c: Vector2i, local: Vector2i) -> int:
	var data: Object = chunk_data(c)
	if data == null:
		return -1
	return int((data as Object).call("get_tile", local))


func cache_size() -> int:
	if _streamer == null or not _streamer.has_method("cache_size"):
		return -1
	return int(_streamer.call("cache_size"))


func eviction_stats() -> Dictionary:
	if _streamer == null or not _streamer.has_method("eviction_stats"):
		return {}
	return _streamer.call("eviction_stats")


func set_drain_enabled(enabled: bool) -> void:
	if _streamer != null and _streamer.has_method("set_drain_enabled"):
		_streamer.call("set_drain_enabled", enabled)


func queue_size() -> int:
	if _streamer == null or not _streamer.has_method("get_debug_stats"):
		return -1
	return int((_streamer.call("get_debug_stats") as Dictionary).get("op_queue_size", -1))


## Test helper: apply a deserialized exploration payload to the live fog state.
func apply_exploration(data: Dictionary) -> bool:
	if fog == null:
		return false
	var ok: bool = bool(fog.state.call("deserialize", data))
	if ok:
		_clear_wildlife_observation()
		if _hud != null and _hud.has_method("close_world_map"):
			_hud.call("close_world_map")
		# The plant overlay paints from the fog memory, which just changed world
		# (load or save-slot switch). Cells painted for the previous world must
		# not survive at the same coordinate, so drop them and repaint every
		# remembered cell -- including the dimmed ones outside the current vision
		# radius, which the "visibility changed" pass would not revisit.
		if _plant_view != null and _plant_view.has_method("reset_view"):
			_plant_view.call("reset_view")
		if _tree_view != null and _tree_view.has_method("reset_view"):
			_tree_view.call("reset_view")
		if _fauna_view != null and _fauna_view.has_method("reset_view"):
			_fauna_view.call("reset_view")
		if _item_view != null and _item_view.has_method("reset_view"):
			_item_view.call("reset_view")
		fog.call("refresh_after_exploration_restore")
		fog.call("refresh_all_visible_cells")
	return ok


## Test helper: move a colonist instantly (no pathfinding) to a world position.
func teleport_colonist(index: int, world_pos: Vector2) -> void:
	if index < 0 or index >= _colonists.size():
		return
	var colonist = _colonists[index]
	colonist.call("stop")
	(colonist as Node2D).global_position = world_pos
	# Issue #25: the camera only follows when follow was explicitly enabled; a
	# test teleport must not drag the viewport around otherwise.
	if _camera_follow and _camera != null and _selected == colonist:
		_set_camera_center(world_pos)


## Test helper: move a colonist *without* touching its current command. This is
## the only way to prove that a commit is refused because of where the colonist
## stands -- `teleport_colonist()` stops the work first, which would hide it.
func debug_move_colonist_keep_work(index: int, world_pos: Vector2) -> void:
	if index < 0 or index >= _colonists.size():
		return
	(_colonists[index] as Node2D).global_position = world_pos


## Test helper: query the fog state of a world tile.
func tile_state(world_tile: Vector2i) -> int:
	if fog == null:
		return -1
	return int(fog.state.call("get_state", world_tile))


## Test helper: advance every colonist by an explicit delta without touching the
## shared clock. Lets a test freeze the world and then step path following one
## frame at a time, so "edge becomes blocked mid-path" is reproducible instead of
## racing real frame timing.
func debug_step_colonists(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	for colonist in _colonists:
		if colonist != null and colonist.has_method("simulate"):
			colonist.call("simulate", delta)


func colonist_positions() -> Array:
	var result: Array = []
	for colonist in _colonists:
		result.append((colonist as Node2D).global_position)
	return result


func get_colonist_count() -> int:
	return _colonists.size()


## Test helpers: inspect the actual TileMap rendering, not just fog state.
func rendered_atlas(world_tile: Vector2i) -> int:
	if _view == null or not _view.has_method("rendered_atlas"):
		return -1
	return int(_view.call("rendered_atlas", world_tile))


func rendered_kind(world_tile: Vector2i) -> String:
	var atlas: int = rendered_atlas(world_tile)
	if _view == null or not _view.has_method("atlas_kind"):
		return "unknown"
	return str(_view.call("atlas_kind", atlas))


func set_colonist_speed(index: int, speed: float) -> void:
	if index < 0 or index >= _colonists.size():
		return
	(_colonists[index] as Object).call("set_move_speed", speed)


func get_colonist_speed(index: int) -> float:
	if index < 0 or index >= _colonists.size():
		return -1.0
	return float((_colonists[index] as Object).get("move_speed"))


func chunk_active(c: Vector2i) -> bool:
	if _streamer == null or not _streamer.has_method("is_chunk_active"):
		return false
	return bool(_streamer.call("is_chunk_active", c))


func chunk_cached(c: Vector2i) -> bool:
	if _streamer == null or not _streamer.has_method("is_chunk_cached"):
		return false
	return bool(_streamer.call("is_chunk_cached", c))


func chunk_erasing(c: Vector2i) -> bool:
	if _streamer == null or not _streamer.has_method("is_chunk_erasing"):
		return false
	return bool(_streamer.call("is_chunk_erasing", c))


## Unified apply+erase per-frame TileMap budget evidence.
func get_tile_ops_stats() -> Dictionary:
	if _streamer == null or not _streamer.has_method("get_tile_ops_stats"):
		return {}
	return _streamer.call("get_tile_ops_stats")


func reset_tile_ops_stats() -> void:
	if _streamer != null and _streamer.has_method("reset_tile_ops_stats"):
		_streamer.call("reset_tile_ops_stats")


## Read-only observation source for the map. Never query hidden chunks here.
func map_memory() -> Object:
	return fog.state if fog != null else null


func _world_map_open() -> bool:
	return _hud != null and _hud.has_method("world_map_open") and bool(_hud.call("world_map_open"))


## Keep the center inside the world; the viewport may still show the void
## beyond its boundary. All pan/follow/zoom/visit inputs share this rule.
func _set_camera_center(value: Vector2) -> void:
	if _camera == null:
		return
	var bounds: Object = _session_extent(_session)
	_camera.global_position = bounds.call("clamp_camera_center", value) if bounds != null else value


func camera_position() -> Vector2:
	return _camera.global_position if _camera != null else Vector2.ZERO


## --- Issue #25: camera API (input, HUD and tests share one path) -----------

func camera_zoom() -> float:
	return _camera.zoom.x if _camera != null else 1.0


func camera_follow_enabled() -> bool:
	return _camera_follow


## Explicitly turn continuous follow on or off. Turning it on snaps once to the
## current selection so the state is visible; it is the only place that does.
func set_camera_follow(value: bool) -> void:
	if value:
		_clear_wildlife_observation()
	_camera_follow = value
	if value and _camera != null and _selected != null:
		_set_camera_center((_selected as Node2D).global_position)


func disable_camera_follow() -> void:
	_camera_follow = false
	_clear_wildlife_observation()


## Manual camera motion. Keyboard and middle-drag both end continuous follow, so
## there is exactly one place that moves the camera and clears the flag.
func pan_camera(world_delta: Vector2) -> void:
	if _camera == null:
		return
	_set_camera_center(_camera.global_position + world_delta)
	disable_camera_follow()
	if world_delta.length_squared() > 0.0001:
		_record_player_action("move")


## One-shot re-centre on the selection (the F key). It never enables follow, and
## it clears a follow that is already running: F must be one-shot even when the
## scene or the player had continuous follow switched on, otherwise the next
## frame would drag the camera along with the colonist again.
## A locator for the first currently visible blueprint, in the existing site order.
## Do not project a position or name to the HUD, even for an explored site.
func _first_visible_blueprint_origin() -> Variant:
	if colony == null or _load_failed or _actor_location_plan != null or _actor_location_restore_failed:
		return null
	for candidate in blueprint_ids():
		var tile: Vector2i = colony.call("building_origin", str(candidate))
		if tile_state(tile) == ExplorationScript.VISIBLE:
			return tile
	return null


func has_visible_blueprint_to_focus() -> bool:
	return _first_visible_blueprint_origin() != null


func focus_first_visible_blueprint() -> bool:
	if _camera == null or _world_map_open() or (architect != null and bool(architect.call("active"))):
		return false
	var tile: Variant = _first_visible_blueprint_origin()
	if tile == null:
		return false
	_set_camera_center(ExplorationScript.tile_center_world(tile))
	disable_camera_follow()
	return true


## A deliberate camera action; never discloses remembered or invisible food bins.
func _visible_food_bin_origin() -> Variant:
	if colony == null or _load_failed or _actor_location_plan != null or _actor_location_restore_failed:
		return null
	var fallback: Variant = null
	for value in (colony.call("storage_ids") as Array):
		var id := str(value)
		var row: Dictionary = colony.call("get_building", id)
		if str(row.get("type", "")) != BuildingTypesScript.TYPE_WOOD_FOOD_BIN or not is_building_complete(id):
			continue
		var tile: Vector2i = colony.call("building_origin", id)
		if tile_state(tile) != ExplorationScript.VISIBLE:
			continue
		if int(colony.call("storage_total", id, FoodConfigScript.FOOD_ITEM_ID)) > 0 \
				or int(colony.call("storage_total", id, FoodConfigScript.MEAL_ITEM_ID)) > 0:
			return tile
		if fallback == null:
			fallback = tile
	return fallback


func focus_visible_food_bin() -> bool:
	if _camera == null or _world_map_open() or (architect != null and bool(architect.call("active"))):
		return false
	var tile: Variant = _visible_food_bin_origin()
	if tile == null:
		return false
	_set_camera_center(ExplorationScript.tile_center_world(tile))
	disable_camera_follow()
	return true


func has_visible_food_bin_to_focus() -> bool:
	return _visible_food_bin_origin() != null


func focus_work_roster_resident(id: String) -> bool:
	if _camera == null or id.is_empty():
		return false
	var actor: Node2D = _colonist_by_id(id) as Node2D
	if actor == null or not _can_world_select(actor):
		return false
	_set_camera_center(actor.global_position)
	disable_camera_follow()
	return true


func focus_selected() -> bool:
	if _camera == null:
		return false
	var selection := selected_colonist_ids()
	if selection.is_empty():
		return false
	var bounds := Rect2()
	var first := true
	for actor: Node2D in _colonists:
		if not _can_world_select(actor) or not selection.has(str(actor.get("stable_id"))):
			continue
		if first:
			bounds = Rect2(actor.global_position, Vector2.ZERO)
			first = false
		else:
			bounds = bounds.expand(actor.global_position)
	if first:
		return false
	# Use the outermost selected positions, not the primary resident or an
	# average that favors a larger cluster. Zoom stays where the player left it.
	_set_camera_center(bounds.get_center())
	disable_camera_follow()
	return true


## Screen (viewport) position -> world position under that pixel. The single
## conversion used by zoom anchoring and by tests that assert the anchor holds.
func screen_to_world(screen_pos: Vector2) -> Vector2:
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return screen_pos
	return viewport.get_canvas_transform().affine_inverse() * screen_pos


## Zoom about a screen point: the world position under the cursor stays under
## the cursor. `factor` > 1 zooms in, < 1 zooms out; the result is clamped to
## CAMERA_ZOOM_MIN..CAMERA_ZOOM_MAX, and a clamped request is a no-op.
func zoom_camera(factor: float, screen_pos: Vector2) -> void:
	if _camera == null:
		return
	var old_zoom: float = _camera.zoom.x
	var new_zoom: float = clampf(old_zoom * factor, CAMERA_ZOOM_MIN, CAMERA_ZOOM_MAX)
	if is_equal_approx(new_zoom, old_zoom):
		return
	var centre: Vector2 = get_viewport_rect().size * 0.5
	var offset: Vector2 = (screen_pos - centre) / old_zoom
	var world_under_cursor: Vector2 = _camera.global_position + offset
	_camera.zoom = Vector2(new_zoom, new_zoom)
	_set_camera_center(world_under_cursor - (screen_pos - centre) / new_zoom)
	disable_camera_follow()
	_record_player_action("move")


## --- MVP-02B test helpers ---------------------------------------------------

func hover_tile() -> Vector2i:
	if _pointer_seen:
		return ExplorationScript.world_pos_to_tile(screen_to_world(_pointer_screen))
	return ExplorationScript.world_pos_to_tile(get_global_mouse_position())


func hover_ore_info() -> Dictionary:
	return surface_ore_info(hover_tile())


func rendered_ore_kind(world_tile: Vector2i) -> String:
	if _ore_view == null or not _ore_view.has_method("rendered_ore_atlas"):
		return "unknown"
	var atlas: int = int(_ore_view.call("rendered_ore_atlas", world_tile))
	return str(_ore_view.call("ore_kind", atlas))


func ore_view_stats() -> Dictionary:
	if _ore_view == null or not _ore_view.has_method("ops_since_start"):
		return {}
	return _ore_view.call("ops_since_start")


## --- Issue #21: plant layer ------------------------------------------------
##
## `available=false` means "this chunk is not loaded", never "no plant". The HUD
## and the tests both rely on that distinction: treating a hidden chunk as empty
## ground is exactly the fog leak the design forbids.

func plant_info(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("get_plant_at"):
		return {"available": false}
	return _streamer.call("get_plant_at", world_tile)


## Plant cell in absolute world space, resolved even when the chunk is not
## loaded (saved record or deterministic baseline). This is the same lookup the
## ecology tick uses for seed sources across a chunk border.
func plant_cell_anywhere(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("plant_cell_anywhere"):
		return {}
	return _streamer.call("plant_cell_anywhere", world_tile)


func hover_plant_info() -> Dictionary:
	return plant_info(hover_tile())


## Cut biomass but keep the roots: this is the harvest rule, not the uproot rule.
func harvest_plant(world_tile: Vector2i, amount: float) -> Dictionary:
	if _streamer == null or not _streamer.has_method("harvest_plant"):
		return {"ok": false, "reason": "no streamer"}
	return _streamer.call("harvest_plant", world_tile, amount, simulation_time())


## Issue #34-A read-only tree state and the same atomic chop entry point the
## colonist work cycle uses. Useful for verification drivers and the debug HUD.
func tree_info(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("get_tree_at"):
		return {"available": false}
	return _streamer.call("get_tree_at", world_tile)


func chop_tree(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("chop_tree"):
		return {"ok": false, "reason": "no streamer"}
	return _streamer.call("chop_tree", world_tile, simulation_time())


## Read-only ground item stacks for verification / debug HUD.
func ground_items_at(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("get_ground_items_at"):
		return {"available": false, "items": []}
	return _streamer.call("get_ground_items_at", world_tile)


## --- Issue #30 colonist cargo ----------------------------------------------
##
## Ground stacks stay in ChunkData; carried stacks live in ColonyState. A
## transfer touches both, so every operation here is written as: validate
## everything -> mutate the ground -> mutate the ledger -> undo the ground if the
## ledger refused. Nothing is deferred to the next frame, because a half-applied
## transfer is exactly the "items vanished" bug this feature has to avoid.

## Test/dev helper: put a real ground stack on an active chunk. Used to seed the
## pickup scenarios; it goes through the same ChunkData write path as mining, so a
## seeded pile is indistinguishable from a mined one.
func debug_add_ground_items(world_tile: Vector2i, item_type_id: String, count: int) -> Dictionary:
	return _add_ground_items(world_tile, item_type_id, count)


## Test-only removal from the authoritative ground store, used to invalidate an
## eat target between reservation and commit. Gameplay still goes through the
## controller's atomic eat path; this helper only sets up the failure case.
func debug_remove_ground_items(world_tile: Vector2i, item_type_id: String, count: int) -> Dictionary:
	if _streamer == null:
		return {"ok": false, "reason": "no streamer"}
	return _streamer.call("remove_ground_items_at", world_tile, item_type_id, count)


## Visibility-gated read used by the right-click dispatcher: a tile the player
## cannot see must not advertise items.
func has_ground_items(world_tile: Vector2i) -> bool:
	if fog == null or _streamer == null:
		return false
	if int(fog.state.call("get_state", world_tile)) != ExplorationScript.VISIBLE:
		return false
	var info: Dictionary = ground_items_at(world_tile)
	if not bool(info.get("available", false)):
		return false
	return not (info.get("items", []) as Array).is_empty()


## Which stack a pickup on this cell would take: the type with the largest total,
## ties broken by item_type_id. Deterministic, so two presses on the same cell
## always name the same item type in the HUD and in the tests.
func pickup_item_type_at(world_tile: Vector2i) -> String:
	var info: Dictionary = ground_items_at(world_tile)
	if not bool(info.get("available", false)):
		return ""
	var totals: Dictionary = {}
	for stack in info.get("items", []):
		var type_id: String = str((stack as Dictionary).get("item_type_id", ""))
		if not ItemTypesScript.is_valid_id(type_id):
			continue
		totals[type_id] = int(totals.get(type_id, 0)) + int((stack as Dictionary).get("count", 0))
	var best: String = ""
	var best_count: int = 0
	var keys: Array = totals.keys()
	keys.sort()
	for key in keys:
		var count: int = int(totals[key])
		if count > best_count:
			best_count = count
			best = str(key)
	return best


## Atomic pickup. `max_count` <= 0 means "as much as fits".
##
## The ground removal happens first: ChunkData.remove_ground_items() is the only
## component that knows whether the requested amount is really there, and its
## refusal is the one that must win. Before that write the exact (cell, type)
## group is captured. If the ledger write after it fails, the snapshot is put
## back -- stack ids, counts and allocator included -- so a failed pickup leaves
## the ground byte-identical instead of merely having the right total.
func pickup_from_tile(colonist_id: String, world_tile: Vector2i, max_count: int = -1,
		requested_type: String = "") -> Dictionary:
	if colony == null:
		return {"ok": false, "taken": 0, "type_id": "", "remaining": 0, "cargo_id": "", "error": "colony state unavailable"}
	if _streamer == null:
		return {"ok": false, "taken": 0, "type_id": "", "remaining": 0, "cargo_id": "", "error": "world unavailable"}
	if colonist_id == "" or _colonist_by_id(colonist_id) == null:
		return {"ok": false, "taken": 0, "type_id": "", "remaining": 0, "cargo_id": "", "error": "unknown colonist '%s'" % colonist_id}
	if fog != null and int(fog.state.call("get_state", world_tile)) != ExplorationScript.VISIBLE:
		return {"ok": false, "taken": 0, "type_id": "", "remaining": 0, "cargo_id": "", "error": "source tile is not visible"}
	var type_id: String = requested_type if requested_type != "" else pickup_item_type_at(world_tile)
	if type_id in [ItemTypesScript.ID_IRON_ORE, ItemTypesScript.ID_COPPER_ORE]:
		var smelter_owner := _named_smelter_ground_owner(world_tile, type_id)
		if not smelter_owner.is_empty() and smelter_owner != colonist_id:
			return {"ok": false, "taken": 0, "type_id": type_id, "remaining": 0, "cargo_id": "",
				"error": "ore is reserved for a named smelting batch", "source_missing": true}
	if type_id in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK]:
		var holder := _named_reserved_ground_log_owner(world_tile, type_id)
		if not holder.is_empty() and holder != colonist_id:
			return {"ok": false, "taken": 0, "type_id": type_id, "remaining": 0, "cargo_id": "",
				"error": tr("These planks already have a named construction delivery") if type_id == ItemTypesScript.ID_WOOD_PLANK \
					else "logs reserved for a named work order", "source_missing": true}
	if type_id == FoodConfigScript.MEAL_ITEM_ID and _ground_meal_reserved_for_order(world_tile):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": 0, "cargo_id": "",
			"error": "cooked meal reserved by a player eating order", "source_missing": true}
	if type_id == "":
		return {"ok": false, "taken": 0, "type_id": "", "remaining": 0, "cargo_id": "", "error": "no ground items on this tile"}
	var available: int = 0
	for stack in (ground_items_at(world_tile).get("items", []) as Array):
		if str((stack as Dictionary).get("item_type_id", "")) == type_id:
			available += int((stack as Dictionary).get("count", 0))
	if available <= 0:
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": 0, "cargo_id": "",
			"error": "requested ground stack is gone", "source_missing": true}
	if type_id not in [FoodConfigScript.FOOD_ITEM_ID, FoodConfigScript.MEAL_ITEM_ID] \
			and _ground_ordered_food_reserved(world_tile, type_id):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "food reserved by a player eating order", "source_missing": true}
	if type_id == FoodConfigScript.FOOD_ITEM_ID:
		if _ground_ordered_food_reserved(world_tile, FoodConfigScript.FOOD_ITEM_ID):
			return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
				"error": "berry reserved by a player eating order", "source_missing": true}
		var seed_owner := _named_ground_seed_owner(world_tile)
		if not seed_owner.is_empty() and seed_owner != colonist_id:
			return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
				"error": "berry stack reserved for sowing", "source_missing": true}
	var wanted: int = available if max_count <= 0 else mini(max_count, available)
	var gate: Dictionary = colony.call("can_accept_cargo", colonist_id, type_id, wanted)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "", "error": str(gate.get("error", "cargo refused"))}
	var take: int = int(gate.get("accepted", 0))
	if take <= 0:
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "", "error": "nothing can be taken"}
	# Snapshot the exact group first. Undoing a removal by re-adding the same
	# amount would restore the total but not the world: the count would merge into
	# whichever stack survived and a fresh ordinal would be burnt. A failed pickup
	# has to leave the ground byte-identical, so the capture is what the rollback
	# puts back.
	var capture: Dictionary = _streamer.call("capture_ground_items_at", world_tile, type_id)
	if not bool(capture.get("ok", false)):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "ground stack could not be read: " + str(capture.get("reason", ""))}
	var removed: Dictionary = _streamer.call("remove_ground_items_at", world_tile, type_id, take)
	if not bool(removed.get("ok", false)):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "ground stack refused the removal: " + str(removed.get("reason", ""))}
	var added: Dictionary = {"ok": false, "error": "injected cargo add failure"}
	if _inject_transfer_fault != "cargo_add":
		added = colony.call("add_cargo", colonist_id, type_id, take)
	if not bool(added.get("ok", false)):
		# Put the group back exactly. A restore failure would be a genuine loss,
		# so it is reported instead of being swallowed.
		var restore: Dictionary = _streamer.call("restore_ground_items_at", world_tile, type_id, capture)
		if not bool(restore.get("ok", false)):
			return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
				"error": "pickup rolled back but the ground restore failed: " + str(restore.get("reason", ""))}
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "carry ledger refused the item: " + str(added.get("error", ""))}
	_sync_cargo_visuals()
	if fog != null:
		fog.call("refresh_visible")
	return {
		"ok": true,
		"taken": take,
		"type_id": type_id,
		"remaining": int(removed.get("remaining", 0)),
		"cargo_id": str(added.get("cargo_id", "")),
		"error": "",
	}


## Atomic drop at the colonist's own tile. The colonist is always standing on a
## walkable cell, so no separate legallity search is needed here.
##
## The ground write comes first for the same reason as pickup: if the destination
## refuses the stack (corrupt chunk data, inactive chunk) the carried items were
## never touched. Before that write the destination group is captured. If the
## ledger then refuses to clear, the snapshot is restored exactly: the stack this
## drop created is removed, merges are undone and the allocator is not advanced.
func drop_cargo_for(colonist_id: String, world_tile: Vector2i = Vector2i.ZERO, use_tile: bool = false,
		requested_count: int = -1) -> Dictionary:
	if colony == null:
		return {"ok": false, "dropped": 0, "type_id": "", "tile": Vector2i.ZERO, "error": "colony state unavailable"}
	if _streamer == null:
		return {"ok": false, "dropped": 0, "type_id": "", "tile": Vector2i.ZERO, "error": "world unavailable"}
	var colonist: Object = _colonist_by_id(colonist_id)
	if colonist == null:
		return {"ok": false, "dropped": 0, "type_id": "", "tile": Vector2i.ZERO, "error": "unknown colonist '%s'" % colonist_id}
	var cargo: Dictionary = colony.call("cargo_of", colonist_id)
	if cargo.is_empty():
		return {"ok": false, "dropped": 0, "type_id": "", "tile": Vector2i.ZERO, "error": "colonist carries nothing"}
	var target: Vector2i = world_tile if use_tile else (colonist.call("world_tile") as Vector2i)
	var type_id: String = str(cargo.get("item_type_id", ""))
	var held: int = int(cargo.get("count", 0))
	var count := held if requested_count == -1 else requested_count
	if count <= 0 or count > held:
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target, "error": "invalid drop quantity"}
	# Snapshot the destination group so a ledger refusal can be undone exactly:
	# the stack this drop created is removed and the stacks it merged into go back
	# to their previous counts, with the allocator counter restored too.
	var capture: Dictionary = _streamer.call("capture_ground_items_at", target, type_id)
	if not bool(capture.get("ok", false)):
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
			"error": "destination could not be read: " + str(capture.get("reason", ""))}
	var added: Dictionary = _streamer.call("add_ground_items_at", target, type_id, count)
	if not bool(added.get("ok", false)):
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
			"error": "ground refused the drop: " + str(added.get("reason", ""))}
	var removed: Dictionary = {"ok": false, "error": "injected cargo remove failure"}
	if _inject_transfer_fault != "cargo_remove":
		removed = colony.call("remove_cargo", colonist_id, count)
	if not bool(removed.get("ok", false)):
		var undo: Dictionary = _streamer.call("restore_ground_items_at", target, type_id, capture)
		if not bool(undo.get("ok", false)):
			return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
				"error": "drop rolled back but the ground undo failed: " + str(undo.get("reason", ""))}
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
			"error": "carry ledger refused the removal: " + str(removed.get("error", ""))}
	_sync_cargo_visuals()
	if fog != null:
		fog.call("refresh_visible")
	return {"ok": true, "dropped": count, "type_id": type_id, "tile": target, "error": ""}


## "Walk to this stack and take it". The transfer itself still happens on the
## work-cycle commit, so a path that fails leaves the items where they were.
## Plant a real carried berry. The normal foraging designation then harvests
## the mature bush repeatedly; the roots and seedling persist in chunk ecology.
func _can_sow_berry(id: String, tile: Vector2i) -> bool:
	if colony == null or _streamer == null or not bool(colony.call("is_alive", id)) \
			or tile_state(tile) != ExplorationScript.VISIBLE or not building_at(tile).is_empty() \
			or not is_tile_walkable(tile):
		return false
	var cargo: Dictionary = colony.call("cargo_of", id)
	return str(cargo.get("item_type_id", "")) == FoodConfigScript.FOOD_ITEM_ID \
		and int(cargo.get("count", 0)) > 0 and _plantable_farm_tile(tile)


func command_selected_sow(tile: Vector2i) -> Dictionary:
	if _selected == null or selected_colonist_ids().size() != 1:
		return {"ok": false, "error": tr("Select one colonist to plant")}
	var actor: Object = _selected
	var id: String = str(actor.get("stable_id"))
	if not _can_sow_berry(id, tile):
		return {"ok": false, "error": "Unsuitable planting ground or no carried berries"}
	var plan: Dictionary = _plan_adjacent(actor.call("world_tile"), tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {"ok": false, "error": "no path to planting ground"}
	var goal: Vector2i = plan.get("goal", tile)
	_detach_auto(actor, "manual planting")
	if not _claim_manual(id, "sow:%d,%d" % [tile.x, tile.y]):
		return {"ok": false, "error": "target already ordered by another colonist"}
	if not bool(actor.call("command_work_path", plan.get("path", []), ExplorationScript.tile_center_world(goal),
			goal, "sow", tile, "", "", MOVE_PATH_BUDGET, "manual")):
		_release_manual(id)
		return {"ok": false, "error": "planting path was refused"}
	_manual_sow_ticket += 1
	actor.set_meta("manual_sow_ticket", _manual_sow_ticket)
	return {"ok": true, "error": ""}


## Cancel only this resident's personal order; the seed is not spent until sowing.
func _cancel_named_sow_offer(tile: Vector2i) -> Dictionary:
	var id := selected_colonist_id()
	if id.is_empty() or selected_colonist_ids() != [id] or _selected == null \
			or scheduler == null or tile_state(tile) != ExplorationScript.VISIBLE \
			or not bool(_selected.get("has_work_target")) or str(_selected.get("work_source")) != "manual" \
			or (str(_selected.get("work_kind")) != "sow" or _selected.get("work_tile") != tile) \
			and (str(_selected.get("work_kind")) != "sow_fetch" or _manual_farm_seed_fetches.get(id, {}).get("plot") != tile):
		return {}
	var key := _sow_key(tile)
	var ticket := int(_selected.get_meta("manual_sow_ticket", 0))
	if ticket <= 0 or str(_manual_claims.get(id, "")) != key or str(scheduler.call("owner_of", key)) != id:
		return {}
	return {"actor": id, "tile": tile, "ticket": ticket}


func _execute_cancel_named_sow() -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_cancel_named_sow", {})
	_context_target = {}
	if offer.is_empty() or offer != _cancel_named_sow_offer(offer.tile):
		var error := tr("Planting order changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	_release_manual(offer.actor)
	_selected.call("stop")
	_note(offer.actor, "")
	return {"ok": true, "error": ""}


## Removing a farm square invalidates its named two-leg order immediately.
## A separate direct sow order and unrelated manual work are unaffected.
func _stop_named_seed_trip_for_removed_square(id: String, tile: Vector2i) -> bool:
	var trip: Dictionary = _manual_farm_seed_fetches.get(id, {})
	var key := _sow_key(tile)
	if trip.get("plot") != tile or str(_manual_claims.get(id, "")) != key or scheduler.owner_of(key) != id:
		return false
	var actor := _colonist_by_id(id)
	var ticket := int(trip.get("ticket", 0))
	if not is_instance_valid(actor) or ticket <= 0 or int(actor.get_meta("manual_sow_ticket", 0)) != ticket \
			or not bool(actor.get("has_work_target")) or str(actor.get("work_source")) != "manual":
		return false
	var kind := str(actor.get("work_kind"))
	if not ((kind == "sow_fetch" and actor.get("work_tile") == trip.get("entry")) \
			or (kind == "sow" and actor.get("work_tile") == tile)):
		return false
	actor.call("stop")
	_release_manual(id)
	return true


func _farm_seed_source_key(trip: Dictionary) -> String:
	return str(trip.get("plant_key", trip.get("ground_key", "")))


func _farm_seed_identity(trip: Dictionary) -> Dictionary:
	var identity := {"actor": trip.actor, "plot": trip.plot, "storage": trip.storage, "entry": trip.entry}
	if trip.has("ground_key"):
		identity["ground_key"] = trip.ground_key
		identity["ground_stacks"] = trip.ground_stacks
	if trip.has("plant_key"):
		identity["plant_key"] = trip.plant_key
	return identity


func _named_ground_seed_owner(tile: Vector2i) -> String:
	if scheduler == null:
		return ""
	var key := _ground_pickup_key(tile)
	var owner: String = scheduler.owner_of(key)
	return owner if _manual_farm_seed_fetches.get(owner, {}).get("ground_key", "") == key else ""


func _ground_seed_is_available(tile: Vector2i, owner: String = "") -> bool:
	if tile_state(tile) != ExplorationScript.VISIBLE or scheduler.owner_of(_ground_pickup_key(tile)) != owner \
			or scheduler.owner_of(_food_target_key(tile)) != "":
		return false
	for worker: String in _auto_assignments:
		if worker == owner:
			continue
		var trip: Dictionary = _auto_assignments[worker]
		if trip.get("tile") == tile and (str(trip.get("key", "")).begins_with("sow:") \
				or trip.get("item") == FoodConfigScript.FOOD_ITEM_ID):
			return false
	return true


func _ground_seed_fallback(id: String, here: Vector2i, plot: Vector2i) -> Dictionary:
	if _streamer == null:
		return {}
	# Only retry after measured route refusal. The same visible/unclaimed
	# gate runs for both candidates and the second search excludes the first.
	var excluded: Array[Vector2i] = []
	for _attempt in 2:
		var found: Dictionary = _streamer.call("find_ground_stack", FoodConfigScript.FOOD_ITEM_ID, here,
			HAUL_SEARCH_CHUNK_RADIUS, excluded, Callable(self, "_ground_seed_is_available"))
		if found.is_empty():
			return {}
		var entry: Vector2i = found.tile
		var pickup := _plan_direct(here, entry, MOVE_PATH_BUDGET) if here == entry \
			else _plan_adjacent(here, entry, WORK_APPROACH_PROBES, MOVE_PATH_BUDGET)
		if not pickup.get("ok", false) or not bool(_plan_adjacent(pickup.goal, plot,
				WORK_APPROACH_PROBES, MOVE_PATH_BUDGET).get("ok", false)):
			excluded.append(entry)
			continue
		var capture: Dictionary = _streamer.call("capture_ground_items_at", entry, FoodConfigScript.FOOD_ITEM_ID)
		var stacks: Array = capture.get("stacks", [])
		if stacks.is_empty():
			return {}
		return {"actor": id, "plot": plot, "storage": "", "entry": entry, "pickup": pickup,
			"ground_key": _ground_pickup_key(entry), "ground_stacks": stacks}
	return {}


## For an explicit visible farm-square menu only. Work and food dispatch stay
## unchanged. Try no more than two of the nearest locally visible ripe shrubs.
func _ripe_seed_fallback(id: String, here: Vector2i, plot: Vector2i) -> Dictionary:
	var local: Array[Vector2i] = []
	const RADIUS := 4
	for y in range(-RADIUS, RADIUS + 1):
		for x in range(-RADIUS, RADIUS + 1):
			var offset := Vector2i(x, y)
			if offset.length_squared() > RADIUS * RADIUS:
				continue
			var tile := plot + offset
			if not work_settings.farm_marks.has(tile) and _ripe_seed_shrub_ready(tile, ""):
				local.append(tile)
	local.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := here.distance_squared_to(a)
		var db := here.distance_squared_to(b)
		return da < db or (da == db and (a.y < b.y or (a.y == b.y and a.x < b.x))))
	for i in mini(local.size(), 2):
		var tile := local[i]
		var pickup := _plan_adjacent(here, tile, WORK_APPROACH_PROBES, MOVE_PATH_BUDGET)
		if pickup.get("ok", false) and bool(_plan_adjacent(pickup.goal, plot, WORK_APPROACH_PROBES, MOVE_PATH_BUDGET).get("ok", false)):
			return {"actor": id, "plot": plot, "storage": "", "entry": tile,
				"plant_key": _berry_key(tile), "pickup": pickup}
	return {}


func _ripe_seed_shrub_ready(tile: Vector2i, owner: String) -> bool:
	if str(scheduler.call("owner_of", _berry_key(tile))) != owner:
		return false
	var info := _forage_info(tile)
	return bool(info.get("mature", false)) and float(info.get("biomass", 0.0)) >= 1.0


func _farm_seed_trip_offer(id: String, plot: Vector2i) -> Dictionary:
	if _load_failed or colony == null or scheduler == null or work_settings == null \
			or id.is_empty() or selected_colonist_ids() != [id] or not work_settings.farm_marks.has(plot) \
			or not _plantable_farm_tile(plot) or str(scheduler.call("owner_of", _sow_key(plot))) != "":
		return {}
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or not bool(colony.call("is_alive", id)) \
			or bool(actor.get("incapacitated")) or _is_busy(id) or _auto_assignments.has(id) \
			or _manual_claims.has(id) or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		return {}
	var here: Vector2i = actor.call("world_tile")
	var seen := 0
	for source_v in _storages_holding(FoodConfigScript.FOOD_ITEM_ID):
		var source := str(source_v)
		if _free_stock(source, FoodConfigScript.FOOD_ITEM_ID) <= 0 \
				or not _building_visible(colony.call("get_building", source)):
			continue
		seen += 1
		var entry: Vector2i = colony.call("building_interact_tile", source)
		var pickup := _plan_direct(here, entry, MOVE_PATH_BUDGET)
		if pickup.get("ok", false) and bool(_plan_adjacent(entry, plot, WORK_APPROACH_PROBES, MOVE_PATH_BUDGET).get("ok", false)):
			return {"actor": id, "plot": plot, "storage": source, "entry": entry, "pickup": pickup}
		if seen >= 2:
			break
	var ground := _ground_seed_fallback(id, here, plot)
	return ground if not ground.is_empty() else _ripe_seed_fallback(id, here, plot)


func _execute_fetch_seed_and_sow() -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_fetch_seed_and_sow", {})
	_context_target = {}
	if not offer.is_empty():
		var trip := _farm_seed_trip_offer(offer.actor, offer.plot)
		if not trip.is_empty() and _farm_seed_identity(trip) == offer:
			var id := str(trip.actor)
			var actor := _colonist_by_id(id)
			var entry: Vector2i = trip.entry
			if _claim_manual(id, _sow_key(trip.plot)):
				var identity := _farm_seed_identity(trip)
				var source_key := _farm_seed_source_key(identity)
				if not source_key.is_empty() and not bool(scheduler.call("claim", source_key, id)):
					_release_manual(id)
					return {"ok": false, "error": tr("Planting order changed. Open the menu again.")}
				_manual_farm_seed_fetches[id] = identity
				var approach: Vector2i = trip.pickup.goal
				if bool(actor.call("command_work_path", trip.pickup.path, ExplorationScript.tile_center_world(approach),
						approach, "sow_fetch", entry, trip.storage, "", MOVE_PATH_BUDGET, "manual")):
					_manual_sow_ticket += 1
					actor.set_meta("manual_sow_ticket", _manual_sow_ticket)
					identity["ticket"] = _manual_sow_ticket
					return {"ok": true, "error": ""}
				_release_manual(id)
	return {"ok": false, "error": tr("Planting order changed. Open the menu again.")}


func _stop_manual_farm_seed_fetch(actor: Node, id: String, reason := "Seed order unavailable") -> void:
	_fail_work_target(actor, reason, false)
	_release_manual(id)


func _apply_manual_farm_seed_fetch(actor: Node, tile: Vector2i) -> void:
	var id := str(actor.get("stable_id"))
	var trip: Dictionary = _manual_farm_seed_fetches.get(id, {})
	var source_key := _farm_seed_source_key(trip)
	var here: Vector2i = actor.call("world_tile")
	var close_enough := here == tile or (not source_key.is_empty() and _is_adjacent_to(here, tile))
	if trip.is_empty() or tile != trip.entry or not close_enough \
			or str(actor.get("work_building_id")) != trip.storage \
			or str(_manual_claims.get(id, "")) != _sow_key(trip.plot) \
			or str(scheduler.call("owner_of", _sow_key(trip.plot))) != id:
		_stop_manual_farm_seed_fetch(actor, id)
		return
	fog.refresh_visible()
	var item := FoodConfigScript.FOOD_ITEM_ID
	# The plot was visible when this exact order was accepted. On the pickup leg
	# it can lose vision as the worker moves away; validate its live soil when
	# the worker is back in reach, without reading the hidden tile here.
	var plot_state: int = tile_state(trip.plot)
	var plot_ok := plot_state == ExplorationScript.EXPLORED \
			or (plot_state == ExplorationScript.VISIBLE and _plantable_farm_tile(trip.plot))
	if not work_settings.farm_marks.has(trip.plot) or not plot_ok \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		_stop_manual_farm_seed_fetch(actor, id)
		return
	var plan := _plan_adjacent(here, trip.plot, WORK_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not plan.get("ok", false):
		_stop_manual_farm_seed_fetch(actor, id)
		return
	if trip.has("plant_key"):
		if not _ripe_seed_shrub_ready(tile, id):
			_stop_manual_farm_seed_fetch(actor, id, "named_seed_source_changed")
			return
		# Ecology commits the actual output. A rejected cargo transfer leaves
		# the shrub's biomass untouched.
		var commit := func(_local: Vector2i, count: int, output_item: String) -> Dictionary:
			if output_item != item or count != 1:
				return {"ok": false, "reason": "seed output changed"}
			return colony.call("add_cargo", id, output_item, count)
		var harvest: Dictionary = _streamer.call("harvest_plant", tile, 1.0, simulation_time(), commit)
		if not bool(harvest.get("items_committed", false)):
			_stop_manual_farm_seed_fetch(actor, id)
			return
		scheduler.call("release", source_key, id)
		trip.erase("plant_key")
	elif source_key.is_empty():
		if not bool(colony.call("is_complete", trip.storage)) \
				or colony.call("building_interact_tile", trip.storage) != tile \
				or not _building_visible(colony.call("get_building", trip.storage)) \
				or _free_stock(trip.storage, item) <= 0 \
				or not bool(colony.call("remove_storage", trip.storage, item, 1).get("ok", false)):
			_stop_manual_farm_seed_fetch(actor, id)
			return
		if not bool(colony.call("add_cargo", id, item, 1).get("ok", false)):
			colony.call("add_storage", trip.storage, item, 1)
			_stop_manual_farm_seed_fetch(actor, id)
			return
	else:
		if tile_state(tile) != ExplorationScript.VISIBLE or _named_ground_seed_owner(tile) != id:
			_stop_manual_farm_seed_fetch(actor, id)
			return
		var captured: Dictionary = _streamer.call("capture_ground_items_at", tile, item)
		if captured.get("stacks", []) != trip.ground_stacks:
			_stop_manual_farm_seed_fetch(actor, id, "named_seed_source_changed")
			return
		if not bool(pickup_from_tile(id, tile, 1, item).get("ok", false)):
			_stop_manual_farm_seed_fetch(actor, id)
			return
		scheduler.call("release", source_key, id)
		trip.erase("ground_key")
		trip.erase("ground_stacks")
	_sync_cargo_visuals()
	# Only after the physical transfer: queue sow on the same actor under the
	# existing plot claim and ticket. If that command fails the berry stays held.
	var goal: Vector2i = plan.goal
	if not bool(actor.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
			goal, "sow", trip.plot, "", "", MOVE_PATH_BUDGET, "manual")):
		_stop_manual_farm_seed_fetch(actor, id)

func _apply_seed_fetch_cycle(actor: Node, tile: Vector2i) -> void:
	var id: String = str(actor.get("stable_id"))
	var key: String = _auto_key_of(actor)
	if work_settings.sowing_paused:
		actor.call("stop")
		if key.begins_with("sow:"):
			_release_auto_by_id(id, key)
		return
	if not key.begins_with("sow:") or scheduler.owner_of(key) != id or not colony.call("cargo_of", id).is_empty():
		_fail_work_target(actor, "Seed order unavailable", false)
		return
	var here: Vector2i = actor.call("world_tile")
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(actor, "Seed order unavailable", false)
		return
	fog.refresh_visible()
	var item: String = FoodConfigScript.FOOD_ITEM_ID
	var storage: String = str(actor.get("work_building_id"))
	if storage != "":
		if not bool(colony.call("is_complete", storage)) or colony.call("building_interact_tile", storage) != tile \
				or not _named_ingredient_storage_visible(storage) or _free_stock(storage, item, id) <= 0:
			_fail_work_target(actor, "Seed order unavailable", false)
			return
		var removed: Dictionary = colony.call("remove_storage", storage, item, 1)
		if not bool(removed.get("ok", false)):
			_fail_work_target(actor, "No berries available for sowing", false)
			return
		if not bool(colony.call("add_cargo", id, item, 1).get("ok", false)):
			colony.call("add_storage", storage, item, 1)
			_fail_work_target(actor, "Seed order unavailable", false)
			return
	else:
		var reserved_ground: String = str(_auto_assignments.get(id, {}).get("ground_pickup", ""))
		if reserved_ground != _ground_pickup_key(tile) or not _ground_seed_is_available(tile, id):
			_fail_work_target(actor, "Seed order unavailable", false)
			return
		var captured: Dictionary = _streamer.call("capture_ground_items_at", tile, item)
		var removed: Dictionary = _streamer.call("remove_ground_items_at", tile, item, 1)
		if not bool(removed.get("ok", false)):
			_fail_work_target(actor, "No berries available for sowing", false)
			return
		if not bool(colony.call("add_cargo", id, item, 1).get("ok", false)):
			_streamer.call("restore_ground_items_at", tile, item, captured)
			_fail_work_target(actor, "Seed order unavailable", false)
			return
	_sync_cargo_visuals()
	actor.call("cancel_work")
	_release_auto(actor, "Seed collected")


func _apply_sow_cycle(actor: Node, tile: Vector2i) -> void:
	var id: String = str(actor.get("stable_id"))
	var automatic: bool = str(actor.get("work_source")) == "auto"
	if automatic and (work_settings.sowing_paused or work_settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_SOW)):
		var claim: String = _auto_key_of(actor)
		actor.call("stop")
		if claim.begins_with("sow:"):
			_release_auto_by_id(id, claim)
		return
	fog.refresh_visible()
	var key: String = _sow_key(tile)
	if not automatic and _manual_farm_seed_fetches.has(id) and not work_settings.farm_marks.has(tile):
		_fail_work_target(actor, "Planting ground changed", false)
		_release_manual(id)
		return
	var permitted: bool = (work_settings.farm_marks.has(tile) and _auto_key_of(actor) == key and work_settings.job_priority(id, WorkSettings.JOB_FORAGING) > 0) if automatic else str(_manual_claims.get(id, "")) == key
	if not permitted or scheduler.owner_of(key) != id or not _can_sow_berry(id, tile) or not _is_adjacent_to(actor.call("world_tile"), tile):
		_fail_work_target(actor, "Unsuitable planting ground or no carried berries")
		return
	var removed: Dictionary = colony.call("remove_cargo", id, 1)
	if not bool(removed.get("ok", false)):
		_fail_work_target(actor, "No carried berries")
		return
	var planted: Dictionary = _streamer.call("sow_berry", tile, simulation_time())
	if not bool(planted.get("ok", false)):
		colony.call("add_cargo", id, FoodConfigScript.FOOD_ITEM_ID, 1)
		_fail_work_target(actor, str(planted.get("reason", "Unsuitable planting ground")))
		return
	if not automatic:
		work_settings.berry_marks[tile] = true
	work_settings.modified = true
	_berry_overlay.queue_redraw()
	_sync_cargo_visuals()
	fog.refresh_visible()
	actor.call("cancel_work")
	if automatic:
		_release_auto(actor, "Berry bush planted")
	else:
		_release_manual(id)
		show_toast(tr("Berry bush planted"))


## Manual delivery only offers an existing physical stack against the live bill.
## This is a one-off, never a job priority or a saved order.
## One explicit stock-to-blueprint run, along the same reserved haul legs
## as ordinary work. No pickup is committed during menu queries.
## Explain only the measured work-policy gate, not source availability.
## The roster shortcut never mutates the assigned identity or current work.
func _blueprint_hauling_work_entry(site: String) -> Dictionary:
	var resident := selected_colonist_id()
	if colony == null or resident.is_empty() or selected_colonist_ids() != [resident] \
			or not bool(colony.call("is_alive", resident)) \
			or int(work_priority_of(resident, WorkSettings.JOB_HAULING)) > 0:
		return {}
	var record: Dictionary = colony.call("get_building", site)
	var missing: Dictionary = colony.call("missing_materials", site)
	if str(record.get("state", "")) != "blueprint" or not _building_visible(record) \
			or (int(missing.get(ItemTypesScript.ID_WOOD_LOG, 0)) <= 0
				and int(missing.get(ItemTypesScript.ID_WOOD_PLANK, 0)) <= 0) \
			or not (colony.call("cargo_of", resident) as Dictionary).is_empty():
		return {}
	return {"site": site, "resident": resident}


## Stored timber uses one delivery path. Ground pickup stays log-only because
## its existing claim protects loose logs, not loose planks.
func _selected_blueprint_log_fetch(site: String, item: String = ItemTypesScript.ID_WOOD_LOG) -> Dictionary:
	if item not in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK]:
		return {}
	var id := selected_colonist_id()
	if colony == null or scheduler == null or site.is_empty() or id.is_empty() \
			or selected_colonist_ids() != [id] or not is_instance_valid(_selected) \
			or _is_busy(id) or bool(_selected.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or bool(colony.call("should_seek_food", id)) \
			or work_priority_of(id, WorkSettings.JOB_HAULING) <= 0 \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		return {}
	var record: Dictionary = colony.call("get_building", site)
	if str(record.get("state", "")) != "blueprint" or not _building_visible(record):
		return {}
	var needed := int((colony.call("missing_materials", site) as Dictionary).get(item, 0))
	var key := "haul:%s:pickup:%s" % [site, item]
	if needed <= 0 or str(scheduler.call("owner_of", key)) != "":
		return {}
	var from: Vector2i = _selected.call("world_tile")
	var destination: Vector2i = colony.call("building_interact_tile", site)
	# An explicit order must not spend the automatic scheduler’s path budget.
	# _site_sources returns at most two sources; each has two bounded legs.
	for source: Dictionary in _site_sources(destination, item, item == ItemTypesScript.ID_WOOD_PLANK):
		var storage := str(source.storage)
		if not _building_visible(colony.call("get_building", storage) as Dictionary):
			continue
		var count := mini(needed, mini(ItemTypesScript.CARRY_CAPACITY, _free_stock(storage, item)))
		if count <= 0:
			continue
		var plan := _plan_dispatch_fetch(from, source.tile, destination, {})
		if bool(plan.get("ok", false)):
			return {"actor_id": id, "key": key, "job": WorkSettings.JOB_HAULING, "work_kind": "haul_fetch",
				"building": site, "item": item, "storage": storage, "tile": source.tile,
				"count": count, "plan": plan}
	return _named_blueprint_loose_logs(site, id, key, needed, from, destination, item)


## Only the new named ground trip uses this visibility-constrained provider.
class VisibleBlueprintLogWalk extends RefCounted:
	var world: Node

	func begin_query() -> void:
		world.walkability.begin_query()

	func end_query() -> void:
		world.walkability.end_query()

	func check(tile: Vector2i) -> Dictionary:
		if world.tile_state(tile) != ExplorationScript.VISIBLE:
			return {"available": true, "walkable": false, "reason": "outside current vision"}
		return world.tile_walkability(tile)


func _blueprint_log_visible_plan(from: Vector2i, goal: Vector2i) -> Dictionary:
	var provider := VisibleBlueprintLogWalk.new()
	provider.world = self
	var nav := NavigationServiceScript.new()
	nav.configure(provider)
	return nav.find_path(from, goal, WORK_PATH_BUDGET)


func _named_reserved_ground_log_owner(tile: Vector2i, item: String = ItemTypesScript.ID_WOOD_LOG) -> String:
	var owner := str(scheduler.call("owner_of", _ground_pickup_key(tile))) if scheduler != null else ""
	var trip: Dictionary = _auto_assignments.get(owner, {})
	var fixed: Dictionary = trip.get("fixed_blueprint_logs", {})
	return owner if (fixed.get("ground_tile") == tile and fixed.get("item") == item) \
		or (item == ItemTypesScript.ID_WOOD_LOG and bool(trip.get("stockpile_plank_source", false)) \
			and trip.get("tile") == tile) else ""


func _blueprint_ground_log_unclaimed(tile: Vector2i) -> bool:
	if str(scheduler.call("owner_of", _ground_pickup_key(tile))) != "":
		return false
	for worker: String in _auto_assignments:
		var actor := _colonist_by_id(worker)
		if is_instance_valid(actor) and str(actor.get("work_kind")) == "pickup" and actor.get("work_tile") == tile:
			return false
	return true


func _named_blueprint_loose_logs(site: String, id: String, key: String, needed: int,
		from: Vector2i, destination: Vector2i, item: String = ItemTypesScript.ID_WOOD_LOG) -> Dictionary:
	if item not in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK] \
			or fog == null or _streamer == null or walkability == null or tile_state(destination) != ExplorationScript.VISIBLE:
		return {}
	# Only the two nearest eligible sources, preserving scan order for equal
	# distance. The common case still needs just the first candidate's paths.
	const RADIUS := 8
	var nearest: Array[Dictionary] = []
	for y in range(-RADIUS, RADIUS + 1):
		for x in range(-RADIUS, RADIUS + 1):
			var distance := x * x + y * y
			if distance > RADIUS * RADIUS or (nearest.size() == 2 and distance >= nearest[1].distance):
				continue
			var tile := destination + Vector2i(x, y)
			if tile_state(tile) != ExplorationScript.VISIBLE:
				continue
			var available := ground_item_count(tile, item)
			if available <= 0 or not is_tile_walkable(tile) or not _blueprint_ground_log_unclaimed(tile):
				continue
			var count := mini(needed, mini(available, ItemTypesScript.CARRY_CAPACITY))
			var insert_at := 0 if nearest.is_empty() or distance < nearest[0].distance else 1
			nearest.insert(insert_at, {"tile": tile, "count": count, "distance": distance})
			if nearest.size() > 2:
				nearest.pop_back()
	for candidate: Dictionary in nearest:
		var source: Vector2i = candidate.tile
		var route := _blueprint_log_visible_plan(from, source)
		if not bool(route.get("ok", false)) or not bool(_blueprint_log_visible_plan(source, destination).get("ok", false)):
			continue
		var captured: Dictionary = _streamer.call("capture_ground_items_at", source, item)
		if not bool(captured.get("ok", false)) or (captured.get("stacks", []) as Array).is_empty():
			return {}
		route["goal"] = source
		return {"actor_id": id, "key": key, "job": WorkSettings.JOB_HAULING, "work_kind": "haul_fetch",
			"building": site, "item": item, "storage": "", "tile": source,
			"ground_tile": source, "ground_stacks": captured.stacks, "ground_pickup": _ground_pickup_key(source),
			"count": candidate.count, "plan": route}
	return {}


func _blueprint_log_fetch_identity(offer: Dictionary) -> Dictionary:
	if offer.is_empty():
		return {}
	var identity := {"actor_id": offer.actor_id, "building": offer.building, "storage": offer.storage,
		"item": offer.item, "count": offer.count}
	if offer.has("ground_tile"):
		identity["ground_tile"] = offer.ground_tile
		identity["ground_stacks"] = offer.ground_stacks
	return identity


## The player may stop this one named job without moving the resident, losing
## held logs, or canceling the site. Ordinary automatic hauling is not offered.
func _cancel_named_blueprint_log_fetch_offer(site: String) -> Dictionary:
	var actor_id := selected_colonist_id()
	if site.is_empty() or actor_id.is_empty() or selected_colonist_ids() != [actor_id] \
			or colony == null or scheduler == null or not is_instance_valid(_selected) \
			or not bool(colony.call("is_alive", actor_id)) or not bool(_selected.get("has_work_target")) \
			or str(_selected.get("work_source")) != "auto" \
			or str(_selected.get("work_kind")) not in ["haul_fetch", "haul"] \
			or str(_selected.get("work_building_id")) != site:
		return {}
	var record: Dictionary = colony.call("get_building", site)
	if str(record.get("state", "")) != "blueprint" or not _building_visible(record):
		return {}
	var trip: Dictionary = _auto_assignments.get(actor_id, {})
	var fixed: Dictionary = trip.get("fixed_blueprint_logs", {})
	var ticket := int(trip.get("named_blueprint_log_ticket", 0))
	var key := str(trip.get("key", ""))
	if ticket <= 0 or str(fixed.get("actor_id", "")) != actor_id or str(fixed.get("building", "")) != site \
			or key.is_empty() or str(scheduler.call("owner_of", key)) != actor_id:
		return {}
	return {"actor": actor_id, "site": site, "ticket": ticket, "item": str(fixed.item)}


## This describes only the current load and outstanding bill, not route or availability.
func _blueprint_carried_material_note(site: String, actor_id: String) -> String:
	if colony == null or not bool(colony.call("is_alive", actor_id)):
		return ""
	var record: Dictionary = colony.call("get_building", site)
	if str(record.get("state", "")) != "blueprint" or not _building_visible(record):
		return ""
	var missing: Dictionary = colony.call("missing_materials", site)
	if int(missing.get(ItemTypesScript.ID_WOOD_LOG, 0)) <= 0 \
			and int(missing.get(ItemTypesScript.ID_WOOD_PLANK, 0)) <= 0:
		return ""
	var cargo: Dictionary = colony.call("cargo_of", actor_id)
	var item := str(cargo.get("item_type_id", ""))
	if item.is_empty() or str(cargo.get("cargo_id", "")).is_empty() \
			or int(cargo.get("count", 0)) <= 0 or int(missing.get(item, 0)) > 0:
		return ""
	return tr("Carrying %s — this blueprint does not need it.") % PlayerTextScript.item_name(item)


func _blueprint_hand_delivery(building_id: String, actor_id: String) -> Dictionary:
	if colony == null or actor_id.is_empty() or not bool(colony.call("is_alive", actor_id)):
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if str(record.get("state", "")) != "blueprint" or not _building_visible(record):
		return {}
	var cargo: Dictionary = colony.call("cargo_of", actor_id)
	var item := str(cargo.get("item_type_id", ""))
	var cargo_id := str(cargo.get("cargo_id", ""))
	var missing: Dictionary = colony.call("missing_materials", building_id)
	var count := mini(int(cargo.get("count", 0)), int(missing.get(item, 0)))
	if count <= 0 or cargo_id.is_empty():
		return {}
	return {"building_id": building_id, "actor_id": actor_id, "item": item,
		"cargo_id": cargo_id, "count": count}


## A preview cannot prove every possible route without inspecting unseen
## terrain. Decline only a closed ring of currently visible, static blockers.
## Opening incomplete or uncertain terrain still uses the original click plan.
func _blueprint_hand_delivery_visibly_sealed(site: String, actor: Object) -> bool:
	if not is_instance_valid(actor) or colony == null or walkability == null:
		return false
	var target: Vector2i = colony.call("building_interact_tile", site)
	if tile_state(target) != ExplorationScript.VISIBLE or actor.call("world_tile") == target:
		return false
	for offset: Vector2i in APPROACH_ORDER:
		var cell := target + offset
		if tile_state(cell) != ExplorationScript.VISIBLE:
			return false
		var info: Dictionary = walkability.call("check", cell)
		if str(info.get("reason", "")) not in [WalkabilityScript.REASON_BUILDING, WalkabilityScript.REASON_OCEAN]:
			return false
	return true


func _matches_blueprint_hand_delivery(offered: Dictionary, site: String, actor_id: String) -> bool:
	var live := _blueprint_hand_delivery(site, actor_id)
	return not live.is_empty() and live.item == offered.get("item") \
		and live.cargo_id == offered.get("cargo_id") and live.count == offered.get("count")


func _command_blueprint_hand_delivery(order: Dictionary) -> Dictionary:
	var actor: Object = _selected
	var actor_id := selected_colonist_id()
	var site := str(order.get("building_id", ""))
	if actor == null or bool(actor.get("incapacitated")) or scheduler == null \
			or selected_colonist_ids().size() != 1 \
			or str(order.get("actor_id", "")) != actor_id \
			or not _matches_blueprint_hand_delivery(order, site, actor_id):
		return {"ok": false, "error": tr("Materials or blueprint changed. Open the menu again.")}
	var tile: Vector2i = colony.call("building_interact_tile", site)
	var from: Vector2i = actor.call("world_tile")
	var plan := _plan_direct(from, tile, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		var record: Dictionary = colony.call("get_building", site)
		var blocked := {}
		for cell: Vector2i in BuildingTypesScript.footprint_cells(str(record.type), colony.call("building_origin", site)):
			blocked[cell] = true
		plan = _plan_adjacent(from, tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET, {}, blocked)
	if not bool(plan.get("ok", false)):
		return {"ok": false, "error": "There is no route to that target"}
	var goal: Vector2i = plan.get("goal", tile)
	# The per-carrier key also used by automatic delivery cannot preempt an
	# unrelated carrier. Do not release the player's previous task on refusal.
	var key := "haul:%s:deliver:%s" % [site, actor_id]
	var owner := str(scheduler.call("owner_of", key))
	if owner != "" and owner != actor_id:
		return {"ok": false, "error": "action not available"}
	if not bool(actor.call("command_work_path", plan.get("path", []), ExplorationScript.tile_center_world(goal),
			goal, "haul", tile, site, "", MOVE_PATH_BUDGET, "manual")):
		return {"ok": false, "error": "There is no route to that target"}
	_detach_auto(actor, "manual blueprint delivery")
	if not _claim_manual(actor_id, key):
		actor.call("stop")
		return {"ok": false, "error": "action not available"}
	_manual_blueprint_deliveries[actor_id] = order.duplicate()
	return {"ok": true, "error": ""}


func _pantry_deposit_offer(building_id: String, actor_id: String, notes: Variant = null) -> Dictionary:
	if colony == null or actor_id.is_empty() or not bool(colony.call("is_alive", actor_id)):
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	var type_id := str(record.get("type", ""))
	var kind := ManualStorageIntakeScript.kind_for(type_id, BuildingTypesScript.is_authored_storage_type(type_id), MANUAL_INTAKE_IDENTIFIERS)
	var action := ManualStorageIntakeScript.action_for(kind)
	if action.is_empty() or not is_building_complete(building_id) or not _building_visible(record):
		return {}
	var cargo: Dictionary = colony.call("cargo_of", actor_id)
	var item := str(cargo.get("item_type_id", ""))
	if str(cargo.get("cargo_id", "")).is_empty():
		return {}
	var intake_paused := action == ManualStorageIntakeScript.FOOD and bool(colony.call("pantry_intake_paused", building_id))
	var wood_allowed := action != ManualStorageIntakeScript.WOOD or bool(colony.call("wood_intake_allows", building_id, item))
	if not ManualStorageIntakeScript.policy_allows(kind, item, intake_paused, wood_allowed, MANUAL_INTAKE_IDENTIFIERS):
		return {}
	var gate: Dictionary = colony.call("can_accept_storage", building_id, item, int(cargo.get("count", 0)))
	var offer := ManualStorageIntakeScript.snapshot(action, building_id, actor_id, cargo, gate)
	if offer.is_empty() and notes is Array and action == ManualStorageIntakeScript.FOOD \
			and int(colony.call("storage_remaining", building_id)) == 0:
		notes.append(tr("Food bin is full. Free space or choose another food bin."))
	return offer

func _pantry_deposit_path(offer: Dictionary) -> Dictionary:
	var actor: Object = _colonist_by_id(str(offer.get("actor_id", "")))
	if actor == null or bool(actor.get("incapacitated")):
		return {}
	var tile: Vector2i = colony.call("building_interact_tile", str(offer.building_id))
	var from: Vector2i = actor.call("world_tile")
	var plan := _plan_direct(from, tile, MOVE_PATH_BUDGET)
	return plan if bool(plan.get("ok", false)) else {}


func _manual_deposit_change_error(action: String) -> String:
	match action:
		"store_carried_authored":
			return tr("Carried items or cabinet changed. Open the menu again.")
		"store_carried_ore":
			return tr("Carried ore or mineral depot changed. Open the menu again.")
		"store_carried_wood":
			return tr("Carried wood or warehouse changed. Open the menu again.")
	return tr("Carried food or pantry changed. Open the menu again.")

func _command_pantry_deposit(order: Dictionary) -> Dictionary:
	var action := str(order.get("id", ""))
	var error := _manual_deposit_change_error(action)
	var refused := {"ok": false, "error": error}
	var id := selected_colonist_id()
	var building_id := str(order.get("building_id", ""))
	if scheduler == null or selected_colonist_ids().size() != 1 or id != str(order.get("actor_id", "")):
		return refused
	var live := _pantry_deposit_offer(building_id, id)
	if not ManualStorageIntakeScript.matches_click(order, live):
		return refused
	var plan := _pantry_deposit_path(live)
	if plan.is_empty():
		return {"ok": false, "error": "There is no route to that target"}
	var key := "pantry:store:%s" % id
	var owner := str(scheduler.call("owner_of", key))
	if owner != "" and owner != id:
		return refused
	var tile: Vector2i = colony.call("building_interact_tile", building_id)
	var actor: Object = _colonist_by_id(id)
	if not bool(actor.call("command_work_path", plan.get("path", []), ExplorationScript.tile_center_world(tile),
			tile, "store_carried_food", tile, building_id, "", MOVE_PATH_BUDGET, "manual")):
		return {"ok": false, "error": "There is no route to that target"}
	var reason := str({
		"store_carried_authored": "manual cabinet deposit",
		"store_carried_ore": "manual mineral deposit",
		"store_carried_wood": "manual wood deposit",
	}.get(action, "manual pantry deposit"))
	_detach_auto(actor, reason)
	if not _claim_manual(id, key):
		actor.call("stop")
		return refused
	_manual_pantry_deposits[id] = live
	return {"ok": true, "error": ""}


func _apply_manual_pantry_deposit(actor: Node) -> void:
	var id := str(actor.get("stable_id"))
	var order: Dictionary = _manual_pantry_deposits.get(id, {})
	var building_id := str(actor.get("work_building_id"))
	var action := str(order.get("id", ""))
	var live := _pantry_deposit_offer(building_id, id)
	var accepted := ManualStorageIntakeScript.arrival_count(order, live)
	if accepted <= 0 or actor.call("world_tile") != colony.call("building_interact_tile", building_id):
		_fail_work_target(actor, _manual_deposit_change_error(action), false)
	else:
		_apply_storage_deposit_cycle(actor, building_id, str(order.item), accepted, id)
	_release_manual(id)


func _pickup_claimed_by_other(tile: Vector2i, id: String) -> bool:
	if scheduler == null:
		return false
	var key := "pickup:%d,%d" % [tile.x, tile.y]
	var owner := str(scheduler.call("owner_of", key))
	return not owner.is_empty() and owner != id \
		and (_manual_claims.has(owner) or not _named_smelter_ground_owner(tile).is_empty())


func command_selected_pickup(world_tile: Vector2i, exact_cooked_meal: bool = false,
		exact_iron_ingots: bool = false, ingredient: Dictionary = {}) -> Dictionary:
	if _selected == null:
		return {"ok": false, "error": "no colonist selected"}
	if not has_ground_items(world_tile):
		return {"ok": false, "error": "no visible ground items on this tile"}
	var colonist: Object = _selected as Object
	var colonist_id: String = str(colonist.get("stable_id"))
	var pickup_item := pickup_item_type_at(world_tile)
	var holder := _named_reserved_ground_log_owner(world_tile, pickup_item)
	var smelter_owner := _named_smelter_ground_owner(world_tile)
	if not smelter_owner.is_empty() and smelter_owner != colonist_id:
		return {"ok": false, "error": tr("This ore pile is reserved for a named smelting batch")}
	if not ingredient.is_empty() and (ingredient.get("tile") != world_tile \
			or ingredient.get("actor") != colonist_id or _cooking_pickup_offer(world_tile, colonist_id) != ingredient):
		return {"ok": false, "error": tr("Pickup order changed. Open the menu again.")}
	if ingredient.is_empty() and not exact_cooked_meal and not exact_iron_ingots and not holder.is_empty() and holder != colonist_id \
			and pickup_item in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK]:
		return {"ok": false, "error": tr("These planks already have a named construction delivery") \
			if pickup_item == ItemTypesScript.ID_WOOD_PLANK else tr("These logs already have a named construction delivery")}
	if ingredient.is_empty() and not exact_iron_ingots \
			and (exact_cooked_meal or pickup_item_type_at(world_tile) == FoodConfigScript.MEAL_ITEM_ID) \
				and _ground_meal_reserved_for_order(world_tile):
		return {"ok": false, "error": tr("This cooked meal is reserved for an eating order")}
	if exact_cooked_meal:
		if colony == null or selected_colonist_ids() != [colonist_id] \
				or ground_item_count(world_tile, FoodConfigScript.MEAL_ITEM_ID) <= 0:
			return {"ok": false, "error": tr("Cooked meal is no longer available")}
		var capacity: Dictionary = colony.call("can_accept_cargo", colonist_id, FoodConfigScript.MEAL_ITEM_ID, 1)
		if not bool(capacity.get("ok", false)) or int(capacity.get("accepted", 0)) < 1:
			return {"ok": false, "error": str(capacity.get("error", "cargo refused"))}
	if exact_iron_ingots:
		if colony == null or selected_colonist_ids() != [colonist_id] \
				or not bool(colony.call("is_alive", colonist_id)) \
				or ground_item_count(world_tile, ItemTypesScript.ID_IRON_INGOT) <= 0:
			return {"ok": false, "error": tr("Pickup order changed. Open the menu again.")}
		var capacity: Dictionary = colony.call("can_accept_cargo", colonist_id, ItemTypesScript.ID_IRON_INGOT, 1)
		if int(capacity.get("accepted", 0)) <= 0:
			return {"ok": false, "error": str(capacity.get("error", "cargo refused"))}
	if _pickup_claimed_by_other(world_tile, colonist_id):
		return {"ok": false, "error": "target already ordered by another colonist"}
	var from_tile: Vector2i = colonist.call("world_tile")
	# Standing on the stack is the natural target; a stack on an unwalkable cell
	# (mined ore leaves its output on the ore tile) is reached from next to it.
	var plan: Dictionary = _plan_direct(from_tile, world_tile, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		plan = _plan_adjacent(from_tile, world_tile, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		_note(colonist_id, "cannot reach the item stack")
		return {"ok": false, "error": "no path to the item stack"}
	var goal: Vector2i = plan.get("goal", world_tile)
	_detach_auto(colonist, "manual pickup")
	if not _claim_manual(colonist_id, "pickup:%d,%d" % [world_tile.x, world_tile.y]):
		_note(colonist_id, "target already ordered by another colonist")
		return {"ok": false, "error": "another colonist already claimed this stack"}
	if not bool(colonist.call("command_work_path", plan.get("path", []),
			ExplorationScript.tile_center_world(goal), goal, "pickup", world_tile, "", ItemTypesScript.ID_IRON_INGOT if exact_iron_ingots else "",
			MOVE_PATH_BUDGET, "manual")):
		_release_manual(colonist_id)
		return {"ok": false, "error": "pickup path was refused"}
	if exact_cooked_meal:
		_manual_meal_pickups[colonist_id] = world_tile
	if not ingredient.is_empty():
		_manual_ingredient_pickups[colonist_id] = ingredient.duplicate(true)
	return {"ok": true, "error": ""}


func _automatic_duty_offer(resident: String) -> Dictionary:
	if colony == null or resident.is_empty() or selected_colonist_ids() != [resident]:
		return {}
	var actor := _colonist_by_id(resident)
	if not _can_world_select(actor) or bool(actor.get("incapacitated")) \
			or tile_state(actor.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	return {"resident": resident, "off_duty": _off_duty_workers.has(resident)}


func _execute_toggle_automatic_duty() -> Dictionary:
	var shown: Dictionary = _context_target.get("offered_automatic_duty", {})
	_context_target = {}
	if shown.is_empty() or shown != _automatic_duty_offer(str(shown.get("resident", ""))):
		return {"ok": false, "error": tr("Work availability changed. Open the menu again.")}
	var resident := str(shown.resident)
	# No stop, reassignment, priority edit or needs rule: only the ordinary
	# dispatcher ignores their ID on later passes.
	if bool(shown.off_duty):
		_off_duty_workers.erase(resident)
		show_toast(tr("%s can take automatic work again") % _resident_display_name(resident))
	else:
		_off_duty_workers[resident] = true
		show_toast(tr("%s will not take new automatic work this session") % _resident_display_name(resident))
	return {"ok": true, "error": ""}


## Snapshot a visible, sole selection's exact stack for an explicit menu choice.
## The transfer itself is still the existing keyboard action.
func _carried_drop_offer(resident: String) -> Dictionary:
	if resident.is_empty() or colony == null or selected_colonist_ids() != [resident]:
		return {}
	var actor: Object = _colonist_by_id(resident)
	if not _can_world_select(actor) or tile_state(actor.call("world_tile")) != ExplorationScript.VISIBLE:
		return {}
	var cargo: Dictionary = colony.call("cargo_of", resident)
	var item: String = str(cargo.get("item_type_id", ""))
	var count: int = int(cargo.get("count", 0))
	var cargo_id: String = str(colony.call("cargo_id_of", resident))
	if item.is_empty() or count <= 0 or cargo_id.is_empty():
		return {}
	return {"resident": resident, "item": item, "count": count,
		"cargo_id": cargo_id, "tile": actor.call("world_tile")}


func _carried_one_drop_offer(resident: String) -> Dictionary:
	var stack := _carried_drop_offer(resident)
	if stack.is_empty() or int(stack.count) < 2 or scheduler == null or _is_busy(resident) \
			or _auto_assignments.has(resident) or _manual_claims.has(resident):
		return {}
	var actor := _colonist_by_id(resident)
	if bool(actor.get("incapacitated")):
		return {}
	var tile: Vector2i = actor.call("world_tile")
	var item := str(stack.item)
	if not bool(ground_items_at(tile).get("available", false)) \
			or ground_item_count(tile, item) >= ItemTypesScript.MAX_STACK_COUNT \
			or str(scheduler.call("owner_of", _ground_pickup_key(tile))) != "":
		return {}
	if work_settings != null and work_settings.stockpile_tiles.has(tile) and _stockpile_room(tile, item) <= 0:
		return {}
	return stack


## G: drop the whole carried stack where the selected colonist stands.
func command_selected_drop() -> Dictionary:
	if _selected == null:
		return {"ok": false, "error": "no colonist selected"}
	var colonist_id: String = str((_selected as Object).get("stable_id"))
	var result: Dictionary = drop_cargo_for(colonist_id)
	if not bool(result.get("ok", false)):
		_note(colonist_id, "drop failed: " + str(result.get("error", "")))
		return result
	_note(colonist_id, "dropped %s x%d" % [str(result.get("type_id", "")), int(result.get("dropped", 0))])
	return result


## The named menu option and the command use the same existing stock order.
## A direct player order for one visible homogeneous loose wood pile. The two
## legs keep the same physical pickup reservation and never rewrite work policy.
func _priority_wood_source_count(tile: Vector2i, item: String = ItemTypesScript.ID_WOOD_LOG) -> int:
	if tile_state(tile) != ExplorationScript.VISIBLE:
		return 0
	var total := 0
	for stack: Dictionary in ground_items_at(tile).get("items", []):
		if str(stack.get("item_type_id", "")) != item:
			return 0
		total += int(stack.get("count", 0))
	return total


func _priority_wood_storage_space(storage: String, item: String = ItemTypesScript.ID_WOOD_LOG) -> int:
	if colony == null or not _is_builtin_wood_storage(colony.call("get_building", storage)) \
			or not bool(colony.call("is_complete", storage)) \
			or not bool(colony.call("wood_intake_allows", storage, item)):
		return 0
	var gate: Dictionary = colony.call("can_accept_storage", storage, item,
		ItemTypesScript.CARRY_CAPACITY)
	return int(gate.get("accepted", 0)) if bool(gate.get("ok", false)) else 0


func _priority_wood_haul_offer(source: Vector2i, id: String, notes: Variant = null,
		item: String = ItemTypesScript.ID_WOOD_LOG) -> Dictionary:
	if item not in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK]:
		return {}
	if colony == null or scheduler == null or id.is_empty() or id != selected_colonist_id() \
			or selected_colonist_ids().size() != 1 or _pickup_claimed_by_other(source, id) \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty() \
			or bool(_selected.get("incapacitated")) or bool(_selected.get("is_resting")) \
			or bool(colony.call("should_seek_food", id)) or str(_selected.get("work_kind")) in ["eat", "emergency_forage"] \
			or _combat_orders.has(id):
		return {}
	if not _named_reserved_ground_log_owner(source, item).is_empty():
		return {}
	if item == ItemTypesScript.ID_WOOD_PLANK and (bool(_selected.get("has_work_target")) or bool(_selected.get("has_move_target"))):
		return {}
	var count := _priority_wood_source_count(source, item)
	if count <= 0 or _stockpile_holds_source(source):
		return {}
	# An already active ordinary pickup by someone else keeps its work. New
	# ordinary candidates exclude the exact source after our claim is made.
	for worker: String in _auto_assignments:
		if worker == id:
			continue
		var other := _colonist_by_id(worker)
		if other != null and str(other.get("work_kind")) == "pickup" and other.get("work_tile") == source:
			return {}
	var start: Vector2i = _selected.call("world_tile")
	var pickup := _plan_direct(start, source, MOVE_PATH_BUDGET)
	if not bool(pickup.get("ok", false)):
		pickup = _plan_adjacent(start, source, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(pickup.get("ok", false)):
		return {}
	var approach: Vector2i = pickup.goal
	var stores: Array[Dictionary] = []
	for storage: String in colony.call("storage_ids"):
		var capacity := _priority_wood_storage_space(storage, item)
		var record: Dictionary = colony.call("get_building", storage)
		if capacity > 0 and _building_visible(record):
			var goal: Vector2i = colony.call("building_interact_tile", storage)
			stores.append({"storage": storage, "goal": goal, "count": mini(count, capacity),
				"distance": approach.distance_squared_to(goal)})
	stores.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.storage) < str(b.storage) if a.distance == b.distance else a.distance < b.distance)
	for i in mini(stores.size(), MANUAL_APPROACH_PROBES):
		var store := stores[i]
		if bool(_plan_direct(approach, store.goal, MOVE_PATH_BUDGET).get("ok", false)):
			return {"storage": store.storage, "count": store.count, "pickup": pickup}
	if item != ItemTypesScript.ID_WOOD_LOG:
		return {}
	var zone := _priority_wood_zone_offer(source, approach, count, notes)
	if zone.is_empty():
		return {}
	zone["storage"] = ""
	zone["pickup"] = pickup
	return zone


## Explicit orders inspect a small area around the source. Do not walk the
## historical zone list or depend on the automatic dispatcher's rotating cursor.
func _priority_wood_zone_offer(source: Vector2i, approach: Vector2i, count: int, notes: Variant = null) -> Dictionary:
	if work_settings.stockpile_tiles.is_empty():
		return {}
	const SEARCH_RADIUS := 12
	var candidates: Array[Vector2i] = []
	var nearby_full_log_cell := false
	for y in range(-SEARCH_RADIUS, SEARCH_RADIUS + 1):
		for x in range(-SEARCH_RADIUS, SEARCH_RADIUS + 1):
			var tile := source + Vector2i(x, y)
			if not work_settings.stockpile_tiles.has(tile):
				continue
			var intake := _stockpile_intake(tile)
			if intake.is_empty() or intake.item not in ["", ItemTypesScript.ID_WOOD_LOG]:
				continue
			if int(intake.room) > 0:
				candidates.append(tile)
			elif intake.item == ItemTypesScript.ID_WOOD_LOG:
				nearby_full_log_cell = true
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := approach.distance_squared_to(a)
		var db := approach.distance_squared_to(b)
		return a < b if da == db else da < db)
	for i in mini(candidates.size(), MANUAL_APPROACH_PROBES):
		var tile := candidates[i]
		if _plan_direct(approach, tile, MOVE_PATH_BUDGET).get("ok", false):
			return {"stockpile_destination": tile,
				"count": mini(ItemTypesScript.CARRY_CAPACITY, mini(count, _stockpile_room(tile)))}
	if nearby_full_log_cell and notes is Array:
		notes.append("A nearby stockpile cell is full of logs. Make room or mark more open ground.")
	return {}


func _command_priority_wood_haul(order: Dictionary) -> Dictionary:
	var refused := {"ok": false, "error": "Priority wood haul changed. Open the menu again."}
	var id := str(order.get("actor_id", ""))
	var tile: Vector2i = order.get("tile", Vector2i.ZERO)
	var item := str(order.get("item_type_id", ItemTypesScript.ID_WOOD_LOG))
	var live := _priority_wood_haul_offer(tile, id, null, item)
	if order.is_empty() or live.is_empty() or live.storage != order.get("storage") \
			or live.count != order.get("count") \
			or live.get("stockpile_destination") != order.get("stockpile_destination"):
		return refused
	var path: Dictionary = live.pickup
	var goal: Vector2i = path.goal
	if not bool(_selected.call("command_work_path", path.path, ExplorationScript.tile_center_world(goal),
			goal, "pickup", tile, str(live.storage), "", MOVE_PATH_BUDGET, "manual")):
		return refused
	_detach_auto(_selected, "priority wood hauling")
	if not _claim_manual(id, "pickup:%d,%d" % [tile.x, tile.y]):
		_selected.call("stop")
		return refused
	_priority_wood_haul_ticket += 1
	_manual_priority_wood_hauls[id] = {"source": tile, "storage": live.storage, "count": live.count,
		"ticket": _priority_wood_haul_ticket, "item_type_id": item}
	if live.has("stockpile_destination"):
		_manual_priority_wood_hauls[id]["stockpile_destination"] = live.stockpile_destination
	_clear_walk_waypoints(id, false)
	_record_player_action("haul")
	return {"ok": true}


## This option belongs to one selected resident and their exact priority trip.
## Cargo already picked up stays with the resident, as in other stop paths.
func _cancel_priority_wood_haul_offer(resident: String) -> Dictionary:
	if resident.is_empty() or selected_colonist_ids() != [resident] or _selected == null \
			or colony == null or scheduler == null or _combat_orders.has(resident) \
			or not bool(colony.call("is_alive", resident)) or bool(_selected.get("incapacitated")):
		return {}
	var actor: Object = _selected
	if not bool(actor.get("has_work_target")) or str(actor.get("work_source")) != "manual" \
			or str(actor.get("work_kind")) not in ["pickup", "haul"]:
		return {}
	var order: Dictionary = _manual_priority_wood_hauls.get(resident, {})
	var source: Variant = order.get("source")
	var ticket := int(order.get("ticket", 0))
	if ticket <= 0 or not (source is Vector2i):
		return {}
	var key := "pickup:%d,%d" % [source.x, source.y]
	if str(_manual_claims.get(resident, "")) != key or str(scheduler.call("owner_of", key)) != resident:
		return {}
	return {"actor": resident, "key": key, "ticket": ticket}


func _cancel_priority_wood_haul_at_source_offer(tile: Vector2i, resident: String) -> Dictionary:
	if tile_state(tile) != ExplorationScript.VISIBLE or not has_ground_items(tile):
		return {}
	var offer := _cancel_priority_wood_haul_offer(resident)
	if offer.is_empty() or str(offer.key) != _ground_pickup_key(tile):
		return {}
	offer["source_tile"] = tile
	return offer


func _execute_cancel_priority_wood_haul() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_priority_wood_haul", {})
	var resident := str(_context_target.get("id", ""))
	var live := _cancel_priority_wood_haul_offer(resident)
	if expected.has("source_tile"):
		live = _cancel_priority_wood_haul_at_source_offer(expected.source_tile, str(expected.get("actor", "")))
	_context_target = {}
	if expected.is_empty() or expected != live:
		var error := tr("Priority haul changed. Open the menu again.")
		show_toast(error)
		return {"ok": false, "error": error}
	_stop_priority_wood_haul(_selected)
	return {"ok": true, "error": ""}


func _stop_priority_wood_haul(actor: Object) -> void:
	actor.call("stop")
	var id := str(actor.get("stable_id"))
	_release_manual(id)
	var carrying := colony != null and not (colony.call("cargo_of", id) as Dictionary).is_empty()
	var message := tr("Priority wood haul stopped. The load was kept.") if carrying \
		else tr("Priority wood haul stopped before pickup.")
	_note(id, message)
	show_toast(message)


func _advance_priority_wood_haul(actor: Node, tile: Vector2i) -> void:
	var id := str(actor.get("stable_id"))
	var order: Dictionary = _manual_priority_wood_hauls.get(id, {})
	var storage := str(order.get("storage", ""))
	var count := int(order.get("count", 0))
	var here: Vector2i = actor.call("world_tile")
	var to_zone := order.has("stockpile_destination")
	var item := str(order.get("item_type_id", ItemTypesScript.ID_WOOD_LOG))
	var space := _stockpile_room(order.stockpile_destination) if to_zone else _priority_wood_storage_space(storage, item)
	if order.get("source") != tile or (here != tile and not _is_adjacent_to(here, tile)) \
			or count <= 0 or _priority_wood_source_count(tile, item) < count or _stockpile_holds_source(tile) \
			or space < count or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		_stop_priority_wood_haul(actor)
		return
	var goal: Vector2i = order.stockpile_destination if to_zone else colony.call("building_interact_tile", storage)
	var path := _plan_direct(here, goal, MOVE_PATH_BUDGET)
	if not bool(path.get("ok", false)):
		_stop_priority_wood_haul(actor)
		return
	var taken := pickup_from_tile(id, tile, count, item)
	if not bool(taken.get("ok", false)):
		_stop_priority_wood_haul(actor)
		return
	order["cargo_id"] = str(taken.get("cargo_id", ""))
	order["count"] = int(taken.get("taken", 0))
	if not bool(actor.call("command_work_path", path.path, ExplorationScript.tile_center_world(goal),
			goal, "haul", goal, storage, "", MOVE_PATH_BUDGET, "manual")):
		_stop_priority_wood_haul(actor)


func _finish_priority_wood_haul(actor: Node) -> void:
	var id := str(actor.get("stable_id"))
	var order: Dictionary = _manual_priority_wood_hauls.get(id, {})
	var storage := str(order.get("storage", ""))
	var count := int(order.get("count", 0))
	var cargo: Dictionary = colony.call("cargo_of", id)
	var item := str(order.get("item_type_id", ItemTypesScript.ID_WOOD_LOG))
	if str(actor.get("work_building_id")) != storage or count <= 0 \
			or str(cargo.get("cargo_id", "")) != str(order.get("cargo_id", "")) \
			or str(cargo.get("item_type_id", "")) != item \
			or int(cargo.get("count", 0)) != count:
		_stop_priority_wood_haul(actor)
		return
	if order.has("stockpile_destination"):
		var tile: Vector2i = order.stockpile_destination
		if actor.call("world_tile") != tile or _stockpile_room(tile) < count or not drop_cargo_for(id).get("ok", false):
			_stop_priority_wood_haul(actor)
			return
		actor.call("cancel_work")
		_release_manual(id)
		return
	if _priority_wood_storage_space(storage, item) < count:
		_stop_priority_wood_haul(actor)
		return
	_apply_storage_deposit_cycle(actor, storage, item, count, id)
	_release_manual(id)


func _is_builtin_wood_storage(record: Dictionary) -> bool:
	return ManualStorageIntakeScript.is_wood_storage(str(record.get("type", "")), MANUAL_INTAKE_IDENTIFIERS)


## A menu may outlive its original stock or the selected colonist. Its
## alternate is always the same item even if wood has since run out.
func _execute_wood_plank_retrieval() -> Dictionary:
	var building_id := str(_context_target.get("offered_retrieve_plank_building", ""))
	var actor_id := str(_context_target.get("actor_id", ""))
	_context_target = {}
	if colony == null or building_id.is_empty() or actor_id.is_empty() or actor_id != selected_colonist_id():
		return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	var record: Dictionary = colony.call("get_building", building_id)
	if not _is_builtin_wood_storage(record) or not _building_visible(record):
		return {"ok": false, "error": "Not currently visible"}
	var plank := ItemTypesScript.ID_WOOD_PLANK
	if int(colony.call("storage_total", building_id, plank)) < RETRIEVE_UNITS:
		return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	var result := command_retrieve_from_storage(building_id, RETRIEVE_UNITS, plank)
	return {"ok": bool(result.get("ok", false)), "error": str(result.get("error", ""))}


## The primary meal-only action remains the existing single-item retrieval.
## For mixed pantries this additional choice never substitutes berries.
## The two original commands keep their stable ids. Registered foods share
## one generic action family and are bound to the offer's exact item id.
func _is_personal_pantry_eat_action(action_id: String) -> bool:
	return action_id in ["eat_from_pantry", "eat_berry_from_pantry"] \
		or action_id.begins_with("eat_registered_from_pantry:")


func _personal_pantry_food_actions(pantry: String, id: String) -> Array:
	var actions: Array = []
	if id.is_empty() or colony == null:
		return actions
	var record: Dictionary = colony.call("get_building", pantry)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
		return actions
	var common: Dictionary = {}
	for item: String in FoodConfigScript.pantry_order():
		var count: int = colony.call("storage_total", pantry, item)
		if count <= 0:
			continue
		if common.is_empty():
			common = _personal_pantry_meal_offer(pantry, id, false, item)
			if common.is_empty():
				break # All choices have the same resident, pantry and route.
		var order := common.duplicate()
		order["item"] = item
		order["amount"] = count
		var action := "eat_registered_from_pantry:" + item
		var label: String
		match item:
			FoodConfigScript.MEAL_ITEM_ID:
				action = "eat_from_pantry"
				label = tr("Eat one cooked meal from here")
			FoodConfigScript.FOOD_ITEM_ID:
				action = "eat_berry_from_pantry"
				label = tr("Eat one raw berry from here")
			_:
				label = tr("Eat one %s from here") % PlayerTextScript.item_name(item)
		actions.append({"id": action, "label": label, "order": order})
	return actions


## The named meal is an existing eat trip, not a retrieve/drop order.
## A snapshot is accepted only for one available resident and this exact pantry.
func _personal_pantry_meal_offer(pantry: String, id: String, include_plan: bool = false,
		item: String = FoodConfigScript.MEAL_ITEM_ID) -> Dictionary:
	if FoodConfigScript.restore_for(item) <= 0.0 \
			or colony == null or scheduler == null or id.is_empty() or selected_colonist_ids() != [id] \
			or _selected == null or not bool(colony.call("is_alive", id)) or _combat_orders.has(id) \
			or bool(_selected.get("incapacitated")) or bool(_selected.get("is_resting")) \
			or bool(_selected.get("has_move_target")) or bool(_selected.get("has_work_target")) \
			or _auto_assignments.has(id) or _manual_claims.has(id) \
			or float(colony.call("food_value", id)) >= FoodConfigScript.MAX_FOOD:
		return {}
	var record: Dictionary = colony.call("get_building", pantry)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_FOOD_BIN \
			or not _building_visible(record) or not is_building_complete(pantry):
		return {}
	var amount: int = colony.call("storage_total", pantry, item)
	var key := "eat:storage:" + pantry
	if amount <= 0 or not str(scheduler.call("owner_of", key)).is_empty():
		return {}
	var tile: Vector2i = colony.call("building_interact_tile", pantry)
	var here: Vector2i = _selected.call("world_tile")
	var plan := _plan_direct(here, tile, FoodConfigScript.FOOD_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		return {}
	var offer := {"actor": id, "pantry": pantry, "tile": tile, "amount": amount, "item": item}
	if include_plan:
		offer["plan"] = plan
	return offer


func _execute_personal_pantry_meal(action_id: String) -> Dictionary:
	var choices: Dictionary = _context_target.get("offered_eat_from_pantry", {})
	var expected: Dictionary = choices.get(action_id, {})
	_context_target = {}
	var id := str(expected.get("actor", ""))
	var pantry := str(expected.get("pantry", ""))
	var item := str(expected.get("item", ""))
	var live := _personal_pantry_meal_offer(pantry, id, true, item)
	var plan: Dictionary = live.get("plan", {})
	live.erase("plan")
	if not expected.is_empty() and expected == live:
		var tile: Vector2i = live.tile
		if _assign_food(_selected, id, {"key": "eat:storage:" + pantry, "tile": tile, "storage": pantry,
				"plan": plan, "food_item": item}):
			_food_targets[id]["personal_pantry_amount"] = int(live.amount)
			_food_targets[id]["personal_pantry_item"] = item
			return {"ok": true, "error": ""}
	var error := tr("This meal order changed. Open the pantry menu again.")
	show_toast(error)
	return {"ok": false, "error": error}


## Existing eating and production reservations take precedence over packing.
func _pantry_ration_source(building_id: String, record: Dictionary) -> bool:
	return colony != null and scheduler != null and not building_id.is_empty() \
		and record.get("type", "") == BuildingTypesScript.TYPE_WOOD_FOOD_BIN \
		and _building_visible(record) and is_building_complete(building_id) \
		and str(scheduler.call("owner_of", "eat:storage:" + building_id)).is_empty() \
		and _free_stock(building_id, FoodConfigScript.MEAL_ITEM_ID) > 0


func _pantry_ration_offer(building_id: String, id: String) -> Dictionary:
	if colony == null or id.is_empty() or selected_colonist_ids() != [id] \
			or not is_instance_valid(_selected) or bool(_selected.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or _is_busy(id) or _combat_orders.has(id) \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	return {"building_id": building_id, "actor": id} if _pantry_ration_source(building_id, record) else {}


func _execute_pantry_ration() -> Dictionary:
	var offer: Dictionary = _context_target.get("offered_pantry_ration", {})
	_context_target = {}
	var building_id := str(offer.get("building_id", ""))
	if offer.is_empty() or _pantry_ration_offer(building_id, str(offer.actor)) != offer:
		var changed := tr("Storage contents changed. Open the menu again.")
		show_toast(changed)
		return {"ok": false, "error": changed}
	var result := command_retrieve_from_storage(building_id, 1, FoodConfigScript.MEAL_ITEM_ID, false, true)
	if not result.get("ok", false):
		show_toast(PlayerTextScript.feedback(str(result.get("error", ""))))
	return result


func _pantry_meal_retrieval_offer(building_id: String, actor_id: String) -> Dictionary:
	if colony == null or actor_id.is_empty() or actor_id != selected_colonist_id() or selected_colonist_ids().size() != 1 \
			or not (colony.call("cargo_of", actor_id) as Dictionary).is_empty():
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_FOOD_BIN \
			or not _building_visible(record) or not is_building_complete(building_id):
		return {}
	var meal := FoodConfigScript.MEAL_ITEM_ID
	if not bool((colony.call("can_remove_storage", building_id, meal, RETRIEVE_UNITS) as Dictionary).get("ok", false)):
		return {}
	return {"id": "retrieve_pantry_meal", "label": tr("Retrieve 1 × %s") % PlayerTextScript.item_name(meal),
		"building_id": building_id, "actor": actor_id, "retrieve_item": meal}


func _execute_pantry_meal_retrieval() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_retrieve_pantry_meal", {})
	_context_target = {}
	var live := _pantry_meal_retrieval_offer(str(offered.get("building_id", "")), str(offered.get("actor", "")))
	if offered.is_empty() or live != offered:
		return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	return command_retrieve_from_storage(str(live.building_id), RETRIEVE_UNITS, FoodConfigScript.MEAL_ITEM_ID)


func _wood_retrieve_batch_offer(building_id: String, id: String, item: String) -> Dictionary:
	if colony == null or id.is_empty() or id != selected_colonist_id() or selected_colonist_ids().size() != 1 \
			or item not in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK] \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if not _is_builtin_wood_storage(record) or not _building_visible(record) or not is_building_complete(building_id):
		return {}
	var stock: Dictionary = colony.call("can_remove_storage", building_id, item, ItemTypesScript.CARRY_CAPACITY)
	var count := int(stock.get("available", 0))
	if count <= RETRIEVE_UNITS:
		return {}
	return {"id": "retrieve_batch_logs" if item == ItemTypesScript.ID_WOOD_LOG else "retrieve_batch_planks",
		"label": tr("Retrieve up to %d × %s") % [count, PlayerTextScript.item_name(item)],
		"building_id": building_id, "actor": id, "retrieve_item": item, "count": count}


func _execute_wood_retrieve_batch(action_id: String) -> Dictionary:
	var offered: Dictionary = (_context_target.get("offered_retrieve_batches", {}) as Dictionary).get(action_id, {})
	_context_target = {}
	var live := _wood_retrieve_batch_offer(str(offered.get("building_id", "")), str(offered.get("actor", "")),
		str(offered.get("retrieve_item", "")))
	if offered.is_empty() or live != offered:
		return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	return command_retrieve_from_storage(str(live.building_id), int(live.count), str(live.retrieve_item))


## Authored storage can offer more than one material. Record the exact choice;
## if the former primary slot changes this choice never falls through to it.
func _authored_retrieval_offer(building_id: String, actor_id: String, item: String) -> Dictionary:
	if colony == null or item.is_empty() or actor_id.is_empty() or selected_colonist_ids() != [actor_id] \
			or not bool(colony.call("is_alive", actor_id)) \
			or not (colony.call("cargo_of", actor_id) as Dictionary).is_empty():
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if BuildingTypesScript.stage_of(str(record.get("type", ""))) != "mod" \
			or not bool(colony.call("is_storage_building", building_id)) \
			or not is_building_complete(building_id) or not _building_visible(record):
		return {}
	var gate: Dictionary = colony.call("can_remove_storage", building_id, item, RETRIEVE_UNITS)
	if not bool(gate.get("ok", false)):
		return {}
	return {"id": "retrieve_authored:" + item, "actor": actor_id, "building_id": building_id,
		"retrieve_item": item, "label": tr("Retrieve 1 × %s") % PlayerTextScript.item_name(item)}


func _execute_authored_retrieval(action_id: String) -> Dictionary:
	var offered: Dictionary = (_context_target.get("offered_retrieve_authored", {}) as Dictionary).get(action_id, {})
	_context_target = {}
	var live := _authored_retrieval_offer(str(offered.get("building_id", "")), str(offered.get("actor", "")),
		str(offered.get("retrieve_item", "")))
	if offered.is_empty() or live != offered:
		return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	return command_retrieve_from_storage(str(live.building_id), RETRIEVE_UNITS, str(live.retrieve_item))


func _first_retrievable_item(building_id: String) -> String:
	for candidate_v in (colony.call("storage_accepted_items", building_id) as Array):
		var candidate := str(candidate_v)
		if int(colony.call("storage_total", building_id, candidate)) > 0:
			return candidate
	return ""


## MVP-05-A: one minimal player retrieval order. The colonist walks to the
## storage building, takes one accepted unit into its existing cargo ledger,
## then walks to a legal ground tile and drops it. No stock is moved by this
## command itself: only the two work-cycle commits below change ownership.
func _ingot_cargo_source(record: Dictionary, building_id: String) -> bool:
	return str(record.get("type", "")) in [BuildingTypesScript.TYPE_MINERAL_DEPOT, BuildingTypesScript.TYPE_REINFORCED_STOREHOUSE] \
		and is_building_complete(building_id) and _building_visible(record)


func _ingot_cargo_retrieval_offer(building_id: String, actor_id: String, ingot: String) -> Dictionary:
	if colony == null or actor_id.is_empty() or selected_colonist_ids() != [actor_id] \
			or ingot not in DIRECT_INGOT_CARGO_ITEMS \
			or not bool(colony.call("is_alive", actor_id)) \
			or not (colony.call("cargo_of", actor_id) as Dictionary).is_empty():
		return {}
	var record: Dictionary = colony.call("get_building", building_id)
	if not _ingot_cargo_source(record, building_id):
		return {}
	var capacity: Dictionary = colony.call("can_accept_cargo", actor_id, ingot, 2)
	var count := mini(int(capacity.get("accepted", 0)), _free_stock(building_id, ingot, actor_id))
	if count <= 0:
		return {}
	return {"id": "retrieve_copper_cargo" if ingot == ItemTypesScript.ID_COPPER_INGOT else "retrieve_iron_cargo",
		"label": tr("Take %d × %s into inventory") % [count, PlayerTextScript.item_name(ingot)],
		"building_id": building_id, "actor": actor_id, "count": count}


func command_retrieve_from_storage(building_id: String, count: int = RETRIEVE_UNITS,
		exact_item: String = "", retain_ingot: bool = false, retain_ration: bool = false) -> Dictionary:
	if _selected == null:
		return {"ok": false, "error": "no colonist selected"}
	if colony == null:
		return {"ok": false, "error": "colony state unavailable"}
	var record: Dictionary = colony.call("get_building", building_id)
	# MVP-05C added the plank storehouse as a second storage type. Use the
	# colony's generic storage identity so manual retrieval works from every
	# storage building, not only the original wood_storage crate.
	if record.is_empty() or not bool(colony.call("is_storage_building", building_id)):
		return {"ok": false, "error": "not a storage building"}
	if not bool(colony.call("is_complete", building_id)):
		return {"ok": false, "error": "storage is not finished"}
	var colonist: Object = _selected as Object
	var colonist_id: String = str(colonist.get("stable_id"))
	if not (colony.call("cargo_of", colonist_id) as Dictionary).is_empty():
		return {"ok": false, "error": "colonist is already carrying items"}
	var item := _first_retrievable_item(building_id) if exact_item.is_empty() else exact_item
	if retain_ingot:
		var live := _ingot_cargo_retrieval_offer(building_id, colonist_id, item)
		if live.is_empty() or int(live.count) != count:
			return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	if item.is_empty():
		return {"ok": false, "error": "storage has no accepted items"}
	if retain_ration and (retain_ingot or count != 1 or item != FoodConfigScript.MEAL_ITEM_ID \
			or not _pantry_ration_source(building_id, record)):
		return {"ok": false, "error": tr("Storage contents changed. Open the menu again.")}
	var gate: Dictionary = colony.call("can_remove_storage", building_id, item, mini(count, ItemTypesScript.CARRY_CAPACITY))
	if not bool(gate.get("ok", false)):
		return {"ok": false, "error": str(gate.get("error", "storage refused"))}
	var from_tile: Vector2i = colonist.call("world_tile")
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	var plan: Dictionary = _plan_direct(from_tile, interact, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		plan = _plan_adjacent(from_tile, interact, MANUAL_APPROACH_PROBES, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		_note(colonist_id, "cannot reach the storage building")
		return {"ok": false, "error": "no path to the storage building"}
	var key: String = "retrieve:%s:%s" % [building_id, colonist_id]
	_detach_auto(colonist, "manual retrieval")
	if not _claim_manual(colonist_id, key):
		return {"ok": false, "error": "another colonist already claimed this storage"}
	var goal: Vector2i = plan.get("goal", interact)
	var drop_tile: Vector2i = goal if retain_ration else _retrieve_drop_tile(goal, interact)
	_retrieve_orders[colonist_id] = {"tile": drop_tile, "count": int(gate.get("available", RETRIEVE_UNITS)),
		"retain_ingot": retain_ingot, "retain_ration": retain_ration}
	if not bool(colonist.call("command_work_path", plan.get("path", []),
			ExplorationScript.tile_center_world(goal), goal, "retrieve",
			interact, building_id, item, MOVE_PATH_BUDGET, "manual")):
		_retrieve_orders.erase(colonist_id)
		_release_manual(colonist_id)
		return {"ok": false, "error": "retrieval path was refused"}
	return {"ok": true, "item": item, "drop_tile": drop_tile, "error": ""}


## MVP-05-B: the one production order switch. There is no recipe selector and no
## queue - a workshop either has its order switched on or it does not.
##
## Switching it off stops whoever is working this bench, but it never deletes a
## carried input: a log someone already took out of storage stays in cargo, and
## the existing drop / store paths can still place it. Switching it back on
## forgives the failures charged to the old order, otherwise a bench that was
## paused after two unreachable attempts could never be revived by the player.
func _command_set_meal_reserve(building_id: String, recipe: String = RecipeTypesScript.RECIPE_BERRY_MEAL) -> Dictionary:
	if not _selected_meal_at(building_id).is_empty():
		return {"ok": false, "error": "selected resident is already cooking here"}
	if colony == null or not bool(colony.call("set_meal_reserve", building_id, recipe)):
		return {"ok": false, "error": "The stove cannot use reserve cooking"}
	_failed_targets.erase("produce:%s" % building_id)
	return {"ok": true, "error": ""}


func _finish_current_alternate_offer(site: String, tile: Vector2i) -> Dictionary:
	if colony == null or scheduler == null or site.is_empty() \
			or not _managed_workshop(site, tile) or not bool(colony.call("can_finish_current_alternate", site)) \
			or not _selected_meal_at(site).is_empty():
		return {}
	var owner := str(scheduler.call("owner_of", "produce:" + site))
	var assignment: Dictionary = _auto_assignments.get(owner, {})
	for named: String in ["named_alternate_meal", "named_iron", "named_authored_batch"]:
		if assignment.has(named):
			return {}
	return {"site": site, "tile": tile, "owner": owner,
		"recipe": str(colony.call("production_recipe_of", site)),
		"left": int(colony.call("production_remaining", site)),
		"progress": float(colony.call("production_progress", site))}


func _paused_batch_discard_offer(id: String, tile: Vector2i) -> Dictionary:
	if not _managed_workshop(id, tile) or production_order_enabled(id) \
			or bool(colony.call("meal_reserve", id)) or not _selected_meal_at(id).is_empty():
		return {}
	var remaining := int(colony.call("production_remaining", id))
	if remaining <= 0:
		return {}
	return {"id": id, "tile": tile, "remaining": remaining,
		"progress": float(colony.call("production_progress", id)),
		"recipe": str(colony.call("production_recipe_of", id))}


func command_set_production(building_id: String, enabled: bool, limit: int = -1) -> Dictionary:
	if colony == null:
		return {"ok": false, "error": "colony state unavailable"}
	if building_id == "" or not bool(colony.call("is_production_building", building_id)):
		return {"ok": false, "error": "not a production building"}
	if not _selected_meal_at(building_id).is_empty():
		return {"ok": false, "error": "selected resident is already cooking here"}
	var result: Dictionary = colony.call("set_production_enabled", building_id, enabled, limit)
	if not bool(result.get("ok", false)):
		return result
	if enabled:
		if limit >= 0 and scheduler != null:
			# An explicit new public quantity supersedes a personal instruction.
			var owner: String = scheduler.owner_of("produce:" + building_id)
			if not owner.is_empty() and _auto_assignments.has(owner):
				_auto_assignments[owner].erase("personal_batch")
		_failed_targets.erase("produce:%s" % building_id)
	else:
		_stop_production_work(building_id)
	return {"ok": true, "enabled": enabled, "error": ""}


## Input affordance only. No claim or shared-bill write happens while the
## menu is being drawn. The selected id is the same label as the resident card.
## Selecting one resident can claim the next unit of a finite timber bill.
## This does not start another bill, take a worker's claim, or enable a job.
func _named_plank_order(workshop: String, id: String, tile: Vector2i, fresh := false) -> Dictionary:
	if id.is_empty() or selected_colonist_ids() != [id] or _load_failed \
			or colony == null or scheduler == null or work_settings == null \
			or not _managed_workshop(workshop, tile):
		return {}
	var record := building_at(tile)
	if str(record.get("id", "")) != workshop \
			or str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_WORKSHOP \
			or str(colony.call("production_recipe_of", workshop)) != RecipeTypesScript.RECIPE_PLANK \
			or not str(scheduler.call("owner_of", "produce:" + workshop)).is_empty():
		return {}
	var remaining := int(colony.call("production_remaining", workshop))
	var progress := float(colony.call("production_progress", workshop))
	if fresh:
		if production_order_enabled(workshop) or remaining != 0 or progress != 0.0:
			return {}
	elif not production_order_enabled(workshop) or remaining <= 0:
		return {}
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or _combat_orders.has(id) \
			or bool(colony.call("should_seek_food", id)) or _auto_assignments.has(id) \
			or _manual_claims.has(id) or bool(actor.get("has_move_target")) or bool(actor.get("has_work_target")) \
			or work_priority_of(id, WorkSettings.JOB_PRODUCTION) <= 0:
		return {}
	var cargo: Dictionary = colony.call("cargo_of", id)
	if not cargo.is_empty() and str(cargo.get("item_type_id", "")) != ItemTypesScript.ID_WOOD_LOG:
		return {}
	return {"actor_id": id, "workshop": workshop, "remaining": remaining, "progress": progress}


func _production_resident_name(id: String) -> String:
	return _resident_display_name(id)


func _resident_display_name(id: String) -> String:
	if id.is_empty() or colony == null:
		return id
	var worker: Dictionary = colony.call("population_member", id)
	var display_name := str(worker.get("name", id)).strip_edges()
	return id if display_name.is_empty() else display_name


func _named_plank_trip(order: Dictionary) -> Dictionary:
	var ordinary := _named_production_trip(order)
	if not ordinary.is_empty():
		return ordinary
	var id := str(order.actor_id)
	if not (colony.call("cargo_of", id) as Dictionary).is_empty():
		return {}
	var sample := _stockpile_plank_candidate(str(order.workshop), id, false)
	if sample.is_empty():
		return {}
	var actor := _colonist_by_id(id)
	var probe := _probe_candidate(actor, sample, {"calls": 0, "limit": WORK_MAX_PATH_ATTEMPTS},
		WORK_MAX_PATH_ATTEMPTS, false)
	if not bool(probe.get("ok", false)):
		return {}
	sample["plan"] = probe.plan
	return sample


func _stockpile_plank_candidate(workshop: String, resident: String, shared: bool) -> Dictionary:
	if _streamer == null or work_settings == null:
		return {}
	var finish_at: Vector2i = colony.call("building_interact_tile", workshop)
	var stack := _marked_plank_input_source(finish_at)
	var loose := false
	if stack.is_empty() and shared:
		stack = _visible_loose_plank_source(workshop, finish_at)
		loose = not stack.is_empty()
	if stack.is_empty():
		return {}
	var source: Vector2i = stack.tile
	return {"key": "produce:" + workshop, "job": WorkSettings.JOB_PRODUCTION,
		"work_kind": "produce_fetch", "item": ItemTypesScript.ID_WOOD_LOG, "count": 1,
		"tile": source, "building": workshop, "destination": finish_at, "carrier": resident,
		"ground_pickup": _ground_pickup_key(source), "stockpile_plank_source": true,
		"shared_stockpile_plank": shared, "loose_plank_source": loose, "needs_empty_cargo": true}


## Shared marked input query: no path search, claim or inventory write.
func _marked_plank_input_source(finish_at: Vector2i) -> Dictionary:
	if _streamer == null or work_settings == null or work_settings.stockpile_tiles.is_empty():
		return {}
	return _streamer.call("find_ground_stack", ItemTypesScript.ID_WOOD_LOG, finish_at,
		HAUL_SEARCH_CHUNK_RADIUS, [], Callable(self, "_named_plank_stockpile_source"))


## Match the dispatch fallback without assigning a worker, reserving or routing.
## Check at most thirteen nearby tiles per selected finite workshop.
func _visible_loose_plank_source(workshop: String, finish_at: Vector2i) -> Dictionary:
	if _streamer == null or work_settings == null or scheduler == null \
			or not _loose_plank_order_available(workshop, finish_at):
		return {}
	for distance in range(3):
		for y in range(-distance, distance + 1):
			for x in range(-distance, distance + 1):
				if absi(x) + absi(y) != distance:
					continue
				var tile := finish_at + Vector2i(x, y)
				if not _stockpile_ground(tile) or work_settings.stockpile_tiles.has(tile) \
						or not _loose_log_on_workshop_path(finish_at, tile) \
						or ground_item_count(tile, ItemTypesScript.ID_WOOD_LOG) <= 0 \
						or not _blueprint_ground_log_unclaimed(tile) \
						or (_wood_batch_enabled and _wood_batch_taken_by_other(tile, "")):
					continue
				return {"tile": tile}
	return {}


## A two-cell local shortcut only uses logs visibly connected to the bench.
## The dispatch budget still tests the real two legs before reserving anything.
func _loose_log_on_workshop_path(bench: Vector2i, tile: Vector2i) -> bool:
	var delta := tile - bench
	var distance := absi(delta.x) + absi(delta.y)
	if distance <= 1:
		return true
	if distance != 2:
		return false
	if delta.x != 0:
		var step_x := bench + Vector2i(signi(delta.x), 0)
		if tile_state(step_x) == ExplorationScript.VISIBLE and is_tile_walkable(step_x):
			return true
	if delta.y != 0:
		var step_y := bench + Vector2i(0, signi(delta.y))
		return tile_state(step_y) == ExplorationScript.VISIBLE and is_tile_walkable(step_y)
	return false


func _loose_plank_order_available(workshop: String, finish_at: Vector2i) -> bool:
	var record: Dictionary = colony.call("get_building", workshop)
	if record.get("type", "") != BuildingTypesScript.TYPE_WOOD_WORKSHOP or not _building_visible(record) \
			or tile_state(finish_at) != ExplorationScript.VISIBLE or not production_order_enabled(workshop) \
			or int(colony.call("production_remaining", workshop)) <= 0:
		return false
	var priority := str(colony.call("preferred_construction_site"))
	return priority.is_empty() or int(colony.call("missing_materials", priority).get(ItemTypesScript.ID_WOOD_LOG, 0)) == 0

func _named_plank_stockpile_source(tile: Vector2i) -> bool:
	return work_settings.stockpile_tiles.has(tile) and _stockpile_ground(tile) \
		and _blueprint_ground_log_unclaimed(tile) \
		and (not _wood_batch_enabled or not _wood_batch_taken_by_other(tile, ""))


func _named_production_trip(order: Dictionary) -> Dictionary:
	var id := str(order.actor_id)
	var actor := _colonist_by_id(id)
	var candidates := _production_candidates([id], str(order.workshop))
	if candidates.size() != 1:
		return {}
	var sample: Dictionary = candidates[0]
	var probe := _probe_candidate(actor, sample, {"calls": 0, "limit": WORK_MAX_PATH_ATTEMPTS},
		WORK_MAX_PATH_ATTEMPTS, false)
	if not bool(probe.get("ok", false)):
		return {}
	var actual: Dictionary = probe.get("selected_fetch", {})
	if not actual.is_empty():
		sample = actual
	var trip := sample.duplicate()
	trip["plan"] = probe.plan
	return trip


## A personal action on an authored bench never opens a new production bill.
## The chosen carrier must already hold every unit required by the next batch.
func _named_authored_batch_offer(workshop: String, id: String, tile: Vector2i) -> Dictionary:
	if id.is_empty() or selected_colonist_ids() != [id] or _load_failed \
			or colony == null or scheduler == null or work_settings == null \
			or not _managed_workshop(workshop, tile):
		return {}
	var record := building_at(tile)
	if str(record.get("id", "")) != workshop \
			or BuildingTypesScript.stage_of(str(record.get("type", ""))) != "mod" \
			or not production_order_enabled(workshop) \
			or not str(scheduler.call("owner_of", "produce:" + workshop)).is_empty():
		return {}
	var remaining := int(colony.call("production_remaining", workshop))
	if remaining <= 0:
		return {}
	var recipe := str(colony.call("production_recipe_of", workshop))
	if RecipeTypesScript.input_of(recipe).size() != 1 or RecipeTypesScript.output_count(recipe) <= 0:
		return {}
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or _is_busy(id) \
			or bool(colony.call("should_seek_food", id)) or _auto_assignments.has(id) or _manual_claims.has(id) \
			or work_priority_of(id, WorkSettings.JOB_PRODUCTION) <= 0:
		return {}
	var cargo: Dictionary = colony.call("cargo_of", id)
	var count := RecipeTypesScript.input_count(recipe)
	if count <= 0 or cargo.get("item_type_id", "") != RecipeTypesScript.input_item(recipe) \
			or int(cargo.get("count", 0)) < count:
		return {}
	return {"actor_id": id, "workshop": workshop, "recipe": recipe, "remaining": remaining,
		"progress": float(colony.call("production_progress", workshop)),
		"cargo_id": str(cargo.get("cargo_id", "")), "carried": int(cargo.get("count", 0))}


func _named_authored_batch_trip(offer: Dictionary) -> Dictionary:
	var trip := _named_production_trip(offer)
	# Do not turn this action into a search for materials held elsewhere.
	return trip if trip.get("work_kind", "") == "produce" else {}


func _execute_named_authored_batch() -> Dictionary:
	var snap := _context_target
	_context_target = {}
	var offer: Dictionary = snap.get("offered_selected_authored_batch", {})
	if not offer.is_empty():
		var id := str(offer.actor_id)
		var current := _named_authored_batch_offer(str(offer.workshop), id, snap.get("tile", Vector2i.ZERO))
		if current == offer:
			var trip := _named_authored_batch_trip(current)
			if not trip.is_empty() and _assign_work(_colonist_by_id(id), id, trip):
				_auto_assignments[id]["named_authored_batch"] = offer
				return {"ok": true, "error": ""}
	var error := tr("The batch or its carried materials changed. Open the menu again.")
	show_toast(error)
	return {"ok": false, "error": error}


## Specify one worker for an existing finite smelter order. Only iron can
## create a fresh named order; copper must already be the furnace's chosen bill.
func _named_iron_order(workshop: String, id: String, tile: Vector2i, fresh := false,
		recipe: String = RecipeTypesScript.RECIPE_IRON_INGOT) -> Dictionary:
	if recipe not in [RecipeTypesScript.RECIPE_IRON_INGOT, RecipeTypesScript.RECIPE_COPPER_INGOT] \
			or (fresh and recipe != RecipeTypesScript.RECIPE_IRON_INGOT):
		return {}
	if id.is_empty() or selected_colonist_ids() != [id] or _load_failed \
			or colony == null or scheduler == null or work_settings == null \
			or not _managed_workshop(workshop, tile):
		return {}
	var record := building_at(tile)
	if str(record.get("id", "")) != workshop or str(record.get("type", "")) != BuildingTypesScript.TYPE_IRON_SMELTER \
			or str(colony.call("production_recipe_of", workshop)) != recipe \
			or not str(scheduler.call("owner_of", "produce:" + workshop)).is_empty():
		return {}
	var remaining := int(colony.call("production_remaining", workshop))
	var progress := float(colony.call("production_progress", workshop))
	if fresh:
		# A paused order (including continuous or partially worked) must not be replaced.
		if production_order_enabled(workshop) or remaining != 0 or progress != 0.0:
			return {}
	elif remaining <= 0 or not production_order_enabled(workshop):
		return {}
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or _is_busy(id) \
			or bool(colony.call("should_seek_food", id)) or _auto_assignments.has(id) or _manual_claims.has(id) \
			or work_priority_of(id, WorkSettings.JOB_PRODUCTION) <= 0:
		return {}
	var cargo: Dictionary = colony.call("cargo_of", id)
	if not cargo.is_empty() and str(cargo.get("item_type_id", "")) != RecipeTypesScript.input_item(recipe):
		return {}
	return {"actor_id": id, "workshop": workshop, "remaining": remaining, "recipe": recipe,
		"progress": float(colony.call("production_progress", workshop)),
		"cargo_id": str(cargo.get("cargo_id", "")), "carried": int(cargo.get("count", 0))}


func _named_iron_trip(order: Dictionary) -> Dictionary:
	var recipe := str(order.recipe)
	var item := RecipeTypesScript.input_item(recipe)
	var needed := RecipeTypesScript.input_count(recipe)
	var trip := _named_production_trip(order)
	if not trip.is_empty() and str(trip.get("item", "")) == item:
		if str(trip.get("work_kind", "")) != "produce_fetch":
			return trip
		var source := str(trip.get("storage", ""))
		# A fragment cannot finish this resident's named batch. Keep a
		# fully stocked colony cabinet ahead of an outdoor pile.
		if not source.is_empty() and colony.is_storage_building(source) and colony.is_complete(source) \
				and int(trip.get("count", 0)) + int(order.carried) == needed:
			return trip
	if int(order.carried) != 0:
		return {}
	return _named_smelter_stockpile_trip(order, item, needed)


func _smelter_stockpile_sources(destination: Vector2i, item: String, count: int,
		first_only: bool = false) -> Array[Dictionary]:
	if work_settings == null or work_settings.stockpile_tiles.is_empty() or count <= 0:
		return []
	# Never poll historical stockpile tiles. Look only at visible marked cells
	# in a bounded radius and probe at most the two closest usable sources.
	const RADIUS := 8
	var nearest: Array[Dictionary] = []
	for y in range(-RADIUS, RADIUS + 1):
		for x in range(-RADIUS, RADIUS + 1):
			var distance := x * x + y * y
			var tile := destination + Vector2i(x, y)
			if distance > RADIUS * RADIUS or (nearest.size() == 2 and distance >= nearest[1].distance) \
					or not work_settings.stockpile_tiles.has(tile) or not _stockpile_ground(tile) \
					or _stockpile_rejects_nonwood(tile, item) or not _blueprint_ground_log_unclaimed(tile) \
					or ground_item_count(tile, item) < count:
				continue
			if first_only:
				return [{"tile": tile, "distance": distance}]
			var insert_at := 0 if nearest.is_empty() or distance < nearest[0].distance else 1
			nearest.insert(insert_at, {"tile": tile, "distance": distance})
			if nearest.size() > 2:
				nearest.pop_back()
	return nearest


func _named_smelter_stockpile_trip(order: Dictionary, item: String, count: int) -> Dictionary:
	var workshop := str(order.workshop)
	var actor_id := str(order.actor_id)
	var actor := _colonist_by_id(actor_id)
	var destination: Vector2i = colony.call("building_interact_tile", workshop)
	for candidate: Dictionary in _smelter_stockpile_sources(destination, item, count):
		var source: Vector2i = candidate.tile
		var sample := {"key": "produce:" + workshop, "job": WorkSettings.JOB_PRODUCTION,
			"work_kind": "produce_fetch", "item": item, "count": count, "tile": source,
			"building": workshop, "destination": destination, "carrier": actor_id,
			"ground_pickup": _ground_pickup_key(source), "smelter_stockpile": true}
		var path := _probe_candidate(actor, sample, {"calls": 0, "limit": WORK_MAX_PATH_ATTEMPTS},
			WORK_MAX_PATH_ATTEMPTS, false)
		if not bool(path.get("ok", false)):
			continue
		var exact := _ground_meal_stacks(source, item)
		if exact.is_empty():
			continue
		sample["plan"] = path.plan
		sample["ground_stacks"] = exact
		return sample
	return {}


func _named_smelter_ground_owner(tile: Vector2i, item: String = "") -> String:
	if scheduler == null:
		return ""
	var owner := str(scheduler.call("owner_of", _ground_pickup_key(tile)))
	var trip: Dictionary = _auto_assignments.get(owner, {})
	return owner if bool(trip.get("smelter_stockpile", false)) and trip.get("tile") == tile \
		and (item.is_empty() or str(trip.get("item", "")) == item) else ""


func _execute_named_iron(fresh := false, recipe: String = RecipeTypesScript.RECIPE_IRON_INGOT) -> Dictionary:
	var snapshot := _context_target
	_context_target = {}
	var copper := recipe == RecipeTypesScript.RECIPE_COPPER_INGOT
	var slot := "offered_selected_shared_copper" if copper else (
		"offered_start_selected_single_iron" if fresh else "offered_selected_shared_iron")
	var offer: Dictionary = snapshot.get(slot, {})
	if not offer.is_empty():
		var id := str(offer.actor_id)
		var live := _named_iron_order(str(offer.workshop), id, snapshot.get("tile", Vector2i.ZERO), fresh, recipe)
		if live == offer:
			var trip := _named_iron_trip(live)
			var actor := _colonist_by_id(id)
			if not trip.is_empty() and _assign_work(actor, id, trip):
				var fixed := offer.duplicate()
				if fresh:
					var started := command_set_production(str(offer.workshop), true, 1)
					if not started.get("ok", false):
						actor.call("stop")
						_release_auto(actor)
						return started
					fixed["remaining"] = 1
					_auto_assignments[id]["personal_batch"] = true
				fixed["source"] = str(trip.get("storage", ""))
				_named_plank_ticket += 1
				_auto_assignments[id]["named_iron_ticket"] = _named_plank_ticket
				_auto_assignments[id]["named_iron"] = fixed
				return {"ok": true}
	return {"ok": false, "error": tr("Copper ingot order or available ore changed. Open the menu again.") if copper
		else tr("Iron ingot order or available ore changed. Open the menu again.")}


func _named_iron_input_valid(fixed: Dictionary, id: String, workshop: String) -> bool:
	if str(fixed.get("actor_id", "")) != id or str(fixed.get("workshop", "")) != workshop \
			or scheduler == null or str(scheduler.call("owner_of", "produce:" + workshop)) != id \
			or not production_order_enabled(workshop) \
			or int(colony.call("production_remaining", workshop)) != int(fixed.get("remaining", -1)) \
			or str(colony.call("production_recipe_of", workshop)) != str(fixed.get("recipe", "")) \
			or not is_building_complete(workshop):
		return false
	var cargo: Dictionary = colony.call("cargo_of", id)
	return str(cargo.get("cargo_id", "")) == str(fixed.get("cargo_id", "")) \
		and int(cargo.get("count", 0)) == int(fixed.get("carried", -1)) \
		and (cargo.is_empty() or str(cargo.get("item_type_id", "")) == RecipeTypesScript.input_item(str(fixed.recipe)))


func _execute_named_plank(fresh := false) -> Dictionary:
	var snapshot := _context_target
	_context_target = {}
	var slot := "offered_start_selected_single_plank" if fresh else "offered_selected_shared_plank"
	var offered: Dictionary = snapshot.get(slot, {})
	if not offered.is_empty():
		var id := str(offered.actor_id)
		var workshop := str(offered.workshop)
		var live := _named_plank_order(workshop, id, snapshot.get("tile", Vector2i.ZERO), fresh)
		if live == offered:
			var trip := _named_plank_trip(live)
			if trip.is_empty():
				return {"ok": false, "error": tr("No reachable visible logs for this plank")}
			# Standard production owns the reservation, consumes one input, then
			# releases the ordinary claim after exactly one completed batch.
			var actor := _colonist_by_id(id)
			if _assign_work(actor, id, trip):
				# Reserve the actual worker and source first. If starting the
				# single bill refuses, release only that transient trip without
				# consuming cargo or changing a pre-existing order.
				if fresh:
					var started := command_set_production(workshop, true, 1)
					if not started.get("ok", false):
						actor.call("stop")
						_release_auto(actor)
						return started
					_auto_assignments[id]["personal_batch"] = true
				_named_plank_ticket += 1
				_auto_assignments[id]["selected_plank_ticket"] = _named_plank_ticket
				show_toast((tr("%s will make one plank") if fresh else tr("%s will make the next plank in the existing order")) % id)
				return {"ok": true}
	return {"ok": false, "error": tr("Plank order changed. Open the menu again.")}


## A personal assignment can end without stopping the ordinary shared bill.
func _named_plank_cancel_offer(workshop: String, tile: Vector2i,
		ticket_key: String = "selected_plank_ticket") -> Dictionary:
	var id := selected_colonist_id()
	if id.is_empty() or selected_colonist_ids() != [id] or _load_failed or colony == null \
			or scheduler == null or not _managed_workshop(workshop, tile):
		return {}
	var key := "produce:" + workshop
	var trip: Dictionary = _auto_assignments.get(id, {})
	var ticket := int(trip.get(ticket_key, 0))
	var actor := _colonist_by_id(id)
	if ticket <= 0 or str(trip.get("key", "")) != key \
			or str(scheduler.call("owner_of", key)) != id or not is_instance_valid(actor) \
			or not bool(colony.call("is_alive", id)) or not bool(actor.get("has_work_target")) \
			or str(actor.get("work_building_id")) != workshop \
			or str(actor.get("work_kind")) not in ["produce", "produce_fetch"]:
		return {}
	var offer := {"actor": id, "workshop": workshop, "ticket": ticket}
	var fixed: Dictionary = trip.get("named_iron", {})
	if ticket_key == "named_iron_ticket":
		offer["recipe"] = str(fixed.get("recipe", ""))
		if bool(trip.get("personal_batch", false)) and int(colony.call("production_remaining", workshop)) == 1:
			offer["fresh_single"] = true
	return offer


func _execute_cancel_named_plank(iron: bool = false) -> Dictionary:
	var key := "offered_cancel_selected_shared_iron" if iron else "offered_cancel_selected_shared_plank"
	var ticket_key := "named_iron_ticket" if iron else "selected_plank_ticket"
	var offer: Dictionary = _context_target.get(key, {})
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	_context_target = {}
	if offer.is_empty() or _named_plank_cancel_offer(offer.workshop, tile, ticket_key) != offer:
		if str(offer.get("recipe", "")) == RecipeTypesScript.RECIPE_COPPER_INGOT:
			return {"ok": false, "error": tr("Copper ingot order or available ore changed. Open the menu again.")}
		return {"ok": false, "error": tr("Iron ingot order or available ore changed. Open the menu again.") if iron
			else tr("Plank order changed. Open the menu again.")}
	var actor := _colonist_by_id(str(offer.actor))
	# All interruptions release the trip through the same policy.
	actor.call("stop")
	_release_auto(actor)
	return {"ok": true, "error": ""}


# Assign the next batch of an already enabled bill; never commission a new bill or
# preempt work. Use carried ingredients or one visible, fully stocked cabinet.
func _named_alternate_offer(workshop: String, id: String, tile: Vector2i, explain_ingredients := false) -> Dictionary:
	if colony == null or scheduler == null or id.is_empty() or workshop.is_empty() \
			or tile_state(tile) != ExplorationScript.VISIBLE \
			or str(building_at(tile).get("id", "")) != workshop:
		return {}
	var recipe := str(colony.call("production_recipe_of", workshop))
	if not RecipeTypesScript.is_alternate_for(recipe, BuildingTypesScript.TYPE_WOOD_COOKSTOVE) \
			or not _selected_meal_entry_error(workshop, id, tile, true).is_empty():
		return {}
	var cargo: Dictionary = colony.call("cargo_of", id)
	var offered := {"actor_id": id, "building_id": workshop, "recipe": recipe,
		"remaining": int(colony.call("production_remaining", workshop)),
		"progress": float(colony.call("production_progress", workshop)),
		"cargo_id": str(cargo.get("cargo_id", ""))}
	if not cargo.is_empty():
		return offered
	var item := RecipeTypesScript.input_item(recipe)
	var need := RecipeTypesScript.input_count(recipe)
	var ingredient := PlayerTextScript.item_name(item) if explain_ingredients else ""
	var source := ""
	for storage: String in _storages_holding(item, true):
		if _free_stock(storage, item) < need:
			continue
		if not source.is_empty():
			return {"ingredient_feedback": tr("Several visible stores can supply %d × %s. Have the resident carry the full batch.") % [need, ingredient]} if explain_ingredients else {}
		source = storage
	if source.is_empty():
		return {"ingredient_feedback": tr("The resident needs %d × %s. Carry the full batch or supply one visible store.") % [need, ingredient]} if explain_ingredients else {}
	var preview := preview_selected_meal_trip(workshop, id, true)
	var sample: Dictionary = preview.get("sample", {})
	var room: Dictionary = colony.call("can_accept_cargo", id, item, need)
	if sample.get("work_kind") != "produce_fetch" or sample.get("storage") != source \
			or sample.get("item") != item or int(sample.get("count", 0)) != need \
			or int(room.get("accepted", 0)) != need:
		return {"ingredient_feedback": tr("The resident cannot fetch %d × %s for this batch. Carry the full batch or clear the route.") % [need, ingredient]} if explain_ingredients else {}
	offered["source"] = source
	offered["source_tile"] = sample.tile
	offered["item"] = item
	offered["amount"] = need
	return offered


func _execute_named_alternate_meal() -> Dictionary:
	var offered: Dictionary = _context_target.get("offered_selected_alternate_meal", {})
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	_context_target = {}
	var changed := tr("Personal cooking target changed. Open the menu again.")
	if offered.is_empty() or offered != _named_alternate_offer(offered.building_id, offered.actor_id, tile) \
			or not _begin_selected_meal_trip(offered.building_id, offered.actor_id, true, offered):
		return {"ok": false, "error": changed}
	_auto_assignments[offered.actor_id]["named_alternate_meal"] = offered
	return {"ok": true}


func _selected_meal_entry_error(workshop: String, id: String, tile: Vector2i, shared_bill := false) -> String:
	if id.is_empty() or selected_colonist_ids() != [id]:
		return tr("Select one colonist for personal cooking")
	if _load_failed or colony == null or scheduler == null or work_settings == null \
			or workshop.is_empty() or tile_state(tile) != ExplorationScript.VISIBLE \
			or str(building_at(tile).get("id", "")) != workshop \
			or not _building_visible(colony.call("get_building", workshop)):
		return tr("Personal cooking target changed. Open the menu again.")
	if shared_bill:
		if not _can_name_shared_meal_batch(workshop, id):
			return tr("Personal cooking target changed. Open the menu again.")
	elif not _can_start_inspected_meal(workshop) or not _selected_meal_at(workshop).is_empty():
		return tr("Personal cooking needs a stove without an existing order")
	var actor := _colonist_by_id(id)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", id)) or _combat_orders.has(id) \
			or bool(colony.call("should_seek_food", id)) or _auto_assignments.has(id) \
			or _manual_claims.has(id) or bool(actor.get("has_move_target")) or bool(actor.get("has_work_target")) \
			or work_priority_of(id, WorkSettings.JOB_PRODUCTION) <= 0:
		return tr("%s cannot take a personal cooking order right now") % id
	var cargo: Dictionary = colony.call("cargo_of", id)
	if not cargo.is_empty() and str(cargo.get("item_type_id", "")) != RecipeTypesScript.input_item(
			str(colony.call("production_recipe_of", workshop))):
		return tr("%s must put away the other carried item first") % id
	return ""


func _execute_selected_meal_context(shared_bill := false) -> Dictionary:
	var snapshot := _context_target
	_context_target = {}
	var offer_key := "offered_selected_shared_meal" if shared_bill else "offered_selected_meal"
	var offered: Dictionary = snapshot.get(offer_key, {})
	var id := str(offered.get("actor_id", ""))
	var workshop := str(offered.get("building_id", ""))
	var tile: Vector2i = snapshot.get("tile", Vector2i.ZERO)
	if offered.is_empty() or id != selected_colonist_id():
		return {"ok": false, "error": tr("Personal cooking target changed. Open the menu again.")}
	var failure := _selected_meal_entry_error(workshop, id, tile, shared_bill)
	if not failure.is_empty():
		return {"ok": false, "error": failure}
	if shared_bill and (int(offered.remaining) != int(colony.call("production_remaining", workshop)) \
			or float(offered.progress) != float(colony.call("production_progress", workshop))):
		return {"ok": false, "error": tr("Personal cooking target changed. Open the menu again.")}
	if not _begin_selected_meal_trip(workshop, id, shared_bill):
		return {"ok": false, "error": tr("No reachable berries for personal cooking")}
	var toast := tr("%s will cook the next meal in the existing order") if shared_bill else tr("%s will cook 1 meal")
	show_toast(toast % id)
	return {"ok": true}


## Read-only selected cooking plan. No reservation or global order mutation.
func preview_selected_meal_trip(building_id: String, actor_id: String, shared_bill := false) -> Dictionary:
	# Preflight only. This is not a production order and never reserves anything.
	var eligible := _can_name_shared_meal_batch(building_id, actor_id) if shared_bill else _can_start_inspected_meal(building_id)
	if building_id.is_empty() or actor_id.is_empty() or not eligible \
			or scheduler == null or work_settings == null:
		return {}
	var actor := _colonist_by_id(actor_id)
	if not is_instance_valid(actor) or bool(actor.get("incapacitated")) \
			or not bool(colony.call("is_alive", actor_id)) or _combat_orders.has(actor_id) \
			or work_priority_of(actor_id, WorkSettings.JOB_PRODUCTION) <= 0 \
			or not _building_visible(colony.call("get_building", building_id)):
		return {}
	var cargo: Dictionary = colony.call("cargo_of", actor_id)
	if not cargo.is_empty() and str(cargo.get("item_type_id", "")) != RecipeTypesScript.input_item(
			str(colony.call("production_recipe_of", building_id))):
		return {}
	# A finished, registered storage building is a colony source even in
	# fog. Ground and farm offers still enforce their own visible-cell rules.
	var berry_recipe := str(colony.call("production_recipe_of", building_id)) == RecipeTypesScript.RECIPE_BERRY_MEAL
	var candidates := _production_candidates([actor_id], building_id, not berry_recipe, berry_recipe)
	if candidates.size() != 1:
		return {}
	var candidate: Dictionary = candidates[0]
	var budget := {"calls": 0, "limit": WORK_MAX_PATH_ATTEMPTS}
	var probe := _probe_candidate(actor, candidate, budget, WORK_MAX_PATH_ATTEMPTS, false)
	var excluded: Array = [candidate.tile] if bool(candidate.get("named_farm_berries", false)) else []
	var remaining := WORK_MAX_PATH_ATTEMPTS - int(budget.calls)
	while not shared_bill and excluded.size() < 2 \
			and _may_probe_named_farm_berry_fallback(candidate, probe, cargo, remaining):
		var farm := _named_farm_berry_fetch_candidate(building_id, str(candidate.key), int(candidate.count), excluded)
		if farm.is_empty():
			break
		excluded.append(farm.tile)
		candidate = farm
		probe = _probe_candidate(actor, farm, budget, remaining, false)
		remaining = WORK_MAX_PATH_ATTEMPTS - int(budget.calls)
	if not probe.get("ok", false):
		return {}
	var actual: Dictionary = probe.get("selected_fetch", {})
	if actual.is_empty():
		actual = candidate
	return {"actor_id": actor_id, "building_id": building_id, "sample": actual,
		"work_kind": actual.work_kind,
		"ground_pickup": str(actual.get("ground_pickup", "")), "storage": str(actual.get("storage", "")),
		"tile": actual.tile, "plan": probe.plan}


func _may_probe_named_farm_berry_fallback(candidate: Dictionary, probe: Dictionary,
		cargo: Dictionary, remaining: int) -> bool:
	var route_status := str(probe.get("reason", "")).get_slice(":", 0)
	# _probe_candidate may keep the primary refusal after an unresolved
	# alternate-fetch probe. Its reason is not proof that both sources failed.
	return not probe.get("ok", false) and not bool(probe.get("exhausted", false)) \
		and remaining >= 2 and cargo.is_empty() \
		and candidate.get("work_kind") == "produce_fetch" \
		and candidate.get("item") == FoodConfigScript.FOOD_ITEM_ID \
		and int(candidate.get("count", 0)) == RecipeTypesScript.input_count(RecipeTypesScript.RECIPE_BERRY_MEAL) \
		and not candidate.has("alternate_fetch") \
		and route_status in [NavigationServiceScript.STATUS_NO_PATH, NavigationServiceScript.STATUS_TARGET_BLOCKED]


# Start an ordinary claimed trip for a finite shared bill, or a separate
# single meal for an idle stove. Neither changes the shared bill at assignment.
func _begin_selected_meal_trip(workshop: String, id: String, shared_bill := false,
		locked: Dictionary = {}) -> bool:
	var preview := preview_selected_meal_trip(workshop, id, shared_bill)
	if preview.is_empty():
		return false
	if not locked.is_empty():
		var live: Dictionary = preview.sample
		if locked.has("source"):
			if live.get("storage") != locked.source or live.get("tile") != locked.source_tile \
					or live.get("item") != locked.item or int(live.get("count", 0)) != int(locked.amount):
				return false
		elif live.get("work_kind") != "produce":
			return false
	var actor := _colonist_by_id(id)
	if _auto_assignments.has(id) or _manual_claims.has(id) \
			or bool(actor.get("has_move_target")) or bool(actor.get("has_work_target")) \
			or bool(colony.call("should_seek_food", id)):
		return false
	var sample: Dictionary = preview.sample.duplicate()
	sample["plan"] = preview.plan
	if not _assign_work(actor, id, sample):
		return false
	var source := str(preview.get("storage", ""))
	if not source.is_empty():
		_auto_assignments[id]["named_ingredient_source"] = source
	if bool(sample.get("named_farm_berries", false)):
		_auto_assignments[id]["named_farm_berries"] = true
	if shared_bill:
		# The ordinary path finishes one existing batch, then releases this
		# resident; a continuous order remains enabled as before.
		return true
	_personal_meal_ticket += 1
	_auto_assignments[id]["selected_meal"] = true
	_auto_assignments[id]["selected_meal_ticket"] = _personal_meal_ticket
	_auto_assignments[id]["selected_meal_progress"] = 0.0
	return true


func _selected_meal_at(workshop: String) -> String:
	if scheduler == null:
		return ""
	var id := str(scheduler.call("owner_of", "produce:%s" % workshop))
	var trip: Dictionary = _auto_assignments.get(id, {})
	if bool(trip.get("selected_meal", false)) and trip.get("key") == "produce:%s" % workshop:
		return id
	return ""


func _personal_meal_cancel_offer(workshop: String, tile: Vector2i) -> Dictionary:
	var id := selected_colonist_id()
	if id.is_empty() or selected_colonist_ids() != [id] or _load_failed or colony == null \
			or workshop.is_empty() or tile_state(tile) != ExplorationScript.VISIBLE \
			or str(building_at(tile).get("id", "")) != workshop \
			or not _building_visible(colony.call("get_building", workshop)) \
			or _selected_meal_at(workshop) != id:
		return {}
	var worker := _colonist_by_id(id)
	var trip: Dictionary = _auto_assignments.get(id, {})
	var ticket := int(trip.get("selected_meal_ticket", 0))
	if ticket <= 0 or not is_instance_valid(worker) or not bool(worker.get("has_work_target")) \
			or str(worker.get("work_building_id")) != workshop \
			or str(worker.get("work_kind")) not in ["produce", "produce_fetch"]:
		return {}
	return {"actor_id": id, "building_id": workshop, "ticket": ticket}


func _execute_cancel_personal_meal() -> Dictionary:
	var expected: Dictionary = _context_target.get("offered_cancel_personal_meal", {})
	var tile: Vector2i = _context_target.get("tile", Vector2i.ZERO)
	_context_target = {}
	var workshop := str(expected.get("building_id", ""))
	var live := _personal_meal_cancel_offer(workshop, tile)
	if expected.is_empty() or live != expected:
		return {"ok": false, "error": tr("Personal cooking target changed. Open the menu again.")}
	var actor := _colonist_by_id(str(live.actor_id))
	# No stock, cargo, production bill or retry counter writes. Stopping clears
	# walking; releasing drops this actor's exact transient cooking claim.
	actor.call("stop")
	_release_auto(actor)
	show_toast(tr("Canceled personal cooking for %s") % str(live.actor_id))
	return {"ok": true}


func _meal_or_shared_order_active(workshop: String, id: String) -> bool:
	var trip: Dictionary = _auto_assignments.get(id, {})
	if not WorkshopOrders.accepts(colony, scheduler, trip, id, workshop) or not colony.is_alive(id):
		return false
	if bool(trip.get("selected_meal", false)):
		return _selected_meal_at(workshop) == id and not id.is_empty() \
			and bool(colony.call("is_alive", id)) and _can_start_inspected_meal(workshop)
	return bool(colony.call("production_enabled", workshop))


## The next job still belongs to the same live shared order. Continuous
## cooking is offered only when this resident already holds enough of this
## recipe, so this button never commissions a replacement stock-fetch plan.
func _can_name_shared_meal_batch(building_id: String, actor_id: String = "") -> bool:
	if colony == null or scheduler == null or building_id.is_empty() \
			or not bool(colony.call("is_complete", building_id)) \
			or not production_order_enabled(building_id) or bool(colony.call("meal_reserve", building_id)) \
			or not str(scheduler.call("owner_of", "produce:%s" % building_id)).is_empty():
		return false
	var remaining := int(colony.call("production_remaining", building_id))
	var live_recipe := str(colony.call("production_recipe_of", building_id))
	if live_recipe != RecipeTypesScript.RECIPE_BERRY_MEAL:
		var record: Dictionary = colony.call("get_building", building_id)
		if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_COOKSTOVE \
				or not RecipeTypesScript.is_alternate_for(live_recipe, BuildingTypesScript.TYPE_WOOD_COOKSTOVE) \
				or RecipeTypesScript.input_of(live_recipe).size() != 1 or remaining <= 0 or actor_id.is_empty():
			return false
		var held: Dictionary = colony.call("cargo_of", actor_id)
		var count := RecipeTypesScript.input_count(live_recipe)
		return count > 0 and (held.is_empty() or (held.get("item_type_id", "") == RecipeTypesScript.input_item(live_recipe) \
			and int(held.get("count", 0)) >= count))
	if remaining > 0:
		return true
	if remaining != 0 or actor_id.is_empty() or _is_busy(actor_id):
		return false
	var cargo: Dictionary = colony.call("cargo_of", actor_id)
	var recipe: String = str(colony.call("production_recipe_of", building_id))
	var item := RecipeTypesScript.input_item(recipe)
	var needed := RecipeTypesScript.input_count(recipe)
	return needed > 0 and cargo.get("item_type_id", "") == item and int(cargo.get("count", 0)) >= needed

## Offer an explicit one-meal order only when no work was already credited.
## An untouched stove and a zero-progress stopped continuous order share the
## same ledger state; either can start a new order after an explicit click.
func _alternate_batch_available(id: String, tile: Vector2i, recipe: String) -> bool:
	return _managed_workshop(id, tile) and _selected_meal_at(id).is_empty() \
		and bool(colony.call("can_start_alternate_production", id, recipe))


func _can_start_inspected_meal(building_id: String) -> bool:
	return colony != null and bool(colony.call("is_complete", building_id)) \
			and str(colony.call("production_recipe_of", building_id)) == RecipeTypesScript.RECIPE_BERRY_MEAL \
			and not production_order_enabled(building_id) \
			and not bool(colony.call("meal_reserve", building_id)) \
			and int(colony.call("production_remaining", building_id)) == 0 \
			and float(colony.call("production_progress", building_id)) == 0.0


func _inspected_workshop(id: String) -> bool:
	return _inspect_target.get("kind") == "building" and _inspect_target.get("id") == id \
		and _managed_workshop(id, _inspect_target.tile)


func command_cook_one_inspected(building_id: String) -> bool:
	if not _inspected_workshop(building_id) or not _can_start_inspected_meal(building_id):
		return false
	return bool(command_set_production(building_id, true, 1).get("ok", false))


func _can_pause_inspected_production(id: String) -> bool:
	return colony != null and not id.is_empty() and is_building_complete(id) \
		and bool(colony.call("is_production_building", id)) and production_order_enabled(id) \
		and _selected_meal_at(id).is_empty()


func command_pause_inspected_production(id: String) -> bool:
	return _inspected_workshop(id) and _can_pause_inspected_production(id) \
		and bool(command_set_production(id, false).get("ok", false))


## Copy `enabled` for the HUD/context-menu code, without a second source of truth.
func production_order_enabled(building_id: String) -> bool:
	if colony == null:
		return false
	return bool(colony.call("production_enabled", building_id))


## A paused order must not leave a colonist silently working the bench. Only the
## workshop's own workers are stopped: the fetch leg is included, because its
## whole purpose is feeding this order, and the load it already carries is kept.
func _stop_production_work(workshop: String) -> void:
	_zoned_berry_after.erase(workshop)
	for colonist in _colonists:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var node: Object = colonist as Object
		var kind: String = str(node.get("work_kind"))
		if kind != "produce" and kind != "produce_fetch":
			continue
		if str(node.get("work_building_id")) != workshop:
			continue
		var colonist_id: String = str(node.get("stable_id"))
		node.call("stop")
		if _auto_assignments.has(colonist_id):
			_release_auto_by_id(colonist_id, _auto_key_of(node))
		_release_manual(colonist_id)
		_note(colonist_id, "the workshop order was paused")


## Per-workshop summary for the HUD and the verification drivers. Status is
## derived, never stored: "paused" is simply an order that is switched off.
## A local visual hint, not a claim about reachability or free stock.
func _visible_loose_recipe_input(center: Vector2i, item: String) -> int:
	var amount := 0
	for y in range(-2, 3):
		for x in range(-2, 3):
			var tile := center + Vector2i(x, y)
			if tile_state(tile) == ExplorationScript.VISIBLE:
				amount += maxi(0, ground_item_count(tile, item))
	return amount


func production_report(only_id: String = "") -> Array:
	var out: Array = []
	if colony == null or not colony.has_method("production_ids"):
		return out
	var residents: Array
	var demand: MaterialDemand
	var checked_residents := false
	for workshop_v in ([only_id] if only_id != "" else (colony.call("production_ids") as Array)):
		var workshop: String = str(workshop_v)
		if not bool(colony.call("is_production_building", workshop)):
			continue
		var record: Dictionary = colony.call("get_building", workshop)
		var type_id: String = str(record.get("type", ""))
		var recipe: String = str(colony.call("production_recipe_of", workshop))
		var input_item: String = RecipeTypesScript.input_item(recipe)
		var input_count: int = RecipeTypesScript.input_count(recipe)
		var enabled: bool = bool(colony.call("production_enabled", workshop))
		var complete: bool = bool(colony.call("is_complete", workshop))
		var worker: String = _building_actor_of(workshop, "produce")
		var fetching: String = _building_actor_of(workshop, "produce_fetch")
		var working: bool = false
		var carrier: String = _production_carrier_of(worker, input_item, input_count)
		if worker != "" and carrier == worker:
			var node: Object = _colonist_by_id(worker)
			working = node != null and bool(node.call("is_working"))
		var available: int = -1
		var status: String = "not finished"
		var input_wait_reason := ""
		if complete:
			if not enabled:
				status = "order off"
			elif input_item == "" or input_count <= 0:
				status = "no recipe"
			elif not _production_power_block(workshop, type_id).is_empty():
				status = "Workshop needs power"
			elif carrier != "":
				# `is_working()` is false while the carrier is still walking, so
				# this distinguishes "carrying to the bench" from "at the bench".
				status = "working" if working else "carrying input"
			elif fetching != "":
				status = "fetching input"
			elif worker != "":
				status = "waiting for worker"
			else:
				# Only the shortfall must be available in storage. Keep cargo
				# out of both warehouse counts and leave routes to dispatch.
				if not checked_residents:
					residents = _living_ids().filter(func(id: String): return _accepts_ordinary_automatic_work(id, false))
					demand = MaterialDemand.new(colony, _auto_assignments, _manual_blueprint_deliveries)
					checked_residents = true
				var supply := ProductionInput.choose_carrier(demand, work_settings, residents,
					input_item, input_count, _auto_assignments)
				if supply.missing > 0:
					available = _available_recipe_stock(input_item, input_count)
				status = "waiting for worker" if supply.missing == 0 or available >= supply.missing else "waiting for input"
				# Only a focused workshop report checks marked ground. The colony-wide
				# HUD projection keeps its existing warehouse-only loop and cost.
				if status == "waiting for input" and only_id == workshop and supply.carrier.is_empty():
					if _visible_marked_smelter_input_available(workshop, input_item, input_count):
						status = "waiting for worker"
					else:
						var fact := _focused_plank_input_fact(workshop, recipe, input_item, input_count)
						if fact == "ground_available":
							status = "waiting for worker"
						elif fact == "off_duty_carrier":
							input_wait_reason = fact
		var row := {
			"id": workshop,
			"type": type_id,
			"recipe": recipe,
			"remaining": colony.call("production_remaining", workshop),
			"enabled": enabled,
			"complete": complete,
			"status": status,
			"worker": worker,
			"working": working,
			"fetching": fetching,
			"carrier": carrier,
			"input_item": input_item,
			"input_count": input_count,
			"input_free": available,
			"input_stored": int(colony.call("storage_total_all", input_item)) if input_item != "" else 0,
			"output_item": RecipeTypesScript.output_item(recipe),
			"output_count": RecipeTypesScript.output_count(recipe),
			"progress": float(colony.call("production_progress", workshop)),
			"seconds": float(colony.call("production_seconds", workshop)),
			"fraction": float(colony.call("production_fraction", workshop)),
		}
		if not input_wait_reason.is_empty():
			row["input_wait_reason"] = input_wait_reason
		# A named single serving holds the existing claim but does not turn
		# on the public bill. Never use its transient progress as bill progress.
		if complete and type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE and not enabled:
			var resident := _selected_meal_at(workshop)
			if not resident.is_empty() and _managed_workshop(workshop, colony.building_origin(workshop)):
				var stage := ""
				if working and worker == resident:
					stage = "working"
				elif fetching == resident:
					stage = "fetching input"
				elif carrier == resident:
					stage = "carrying input"
				row["personal_meal"] = {
					"name": _production_resident_name(resident),
					"status": stage,
					"progress": float(_auto_assignments[resident].get("selected_meal_progress", 0.0)),
					"seconds": row["seconds"],
				}
		out.append(row)
	return out


## Uses the ordinary marked ore rule and claim check, but never offers work,
## makes a route, edits a claim, or treats ground ore as warehouse inventory.
func _visible_marked_smelter_input_available(workshop: String, item: String, count: int) -> bool:
	if scheduler == null or not _is_zoned_smelting_recipe(workshop, item, count):
		return false
	var key := "produce:%s" % workshop
	if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES or str(scheduler.call("owner_of", key)) != "":
		return false
	return not _smelter_stockpile_sources(colony.call("building_interact_tile", workshop), item, count, true).is_empty()


## Local input facts only: neither result is a route or dispatch verdict.
func _focused_plank_input_fact(workshop: String, recipe: String, item: String, count: int) -> String:
	if recipe != RecipeTypesScript.RECIPE_PLANK or scheduler == null:
		return ""
	var key := "produce:%s" % workshop
	if int(_failed_targets.get(key, 0)) >= MAX_TARGET_FAILURES or str(scheduler.call("owner_of", key)) != "":
		return ""
	var record: Dictionary = colony.call("get_building", workshop)
	if record.get("type", "") != BuildingTypesScript.TYPE_WOOD_WORKSHOP or not _building_visible(record) \
			or int(colony.call("production_remaining", workshop)) <= 0:
		return ""
	var finish_at: Vector2i = colony.call("building_interact_tile", workshop)
	if tile_state(finish_at) != ExplorationScript.VISIBLE:
		return ""
	if not _marked_plank_input_source(finish_at).is_empty() \
			or not _visible_loose_plank_source(workshop, finish_at).is_empty():
		return "ground_available"
	if not bool(colony.call("has_output_reserve", workshop)) and _paused_carrier_can_supply(item, count):
		return "off_duty_carrier"
	return ""


## Reuse the production cargo choice with only the temporary pause lifted.
func _paused_carrier_can_supply(item: String, count: int) -> bool:
	var candidates: Array[String] = []
	for id: String in _off_duty_workers:
		var actor := _colonist_by_id(id)
		if not _can_world_select(actor) or bool(actor.get("incapacitated")) \
				or tile_state(actor.call("world_tile")) != ExplorationScript.VISIBLE:
			continue
		if not _accepts_ordinary_automatic_work(id, false, true) or _is_busy(id) \
				or colony.should_seek_food(id) or _manual_claims.has(id):
			continue
		candidates.append(id)
	if candidates.is_empty():
		return false
	# MaterialDemand indexes the first resident list it sees. Do not reuse the
	# report's on-duty index for a different set of residents.
	var demand := MaterialDemand.new(colony, _auto_assignments, _manual_blueprint_deliveries)
	var supply := ProductionInput.choose_carrier(demand, work_settings, candidates, item, count, _auto_assignments)
	return supply.missing == 0 and not supply.carrier.is_empty()


## The colonist currently assigned to this work leg at a building, or "".
func _building_actor_of(building: String, kind: String) -> String:
	for colonist in _colonists:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var node: Object = colonist as Object
		if str(node.get("work_kind")) != kind:
			continue
		if str(node.get("work_building_id")) != building:
			continue
		return str(node.get("stable_id"))
	return ""


## The colonist assigned to the produce leg who is actually carrying this
## workshop's input. Cargo is a durable ledger, so it is the authority here;
## the work assignment tells us which workshop that load belongs to.
func _production_carrier_of(worker: String, input_item: String, input_count: int) -> String:
	if worker == "" or input_item == "" or input_count <= 0 or colony == null:
		return ""
	var cargo: Dictionary = colony.call("cargo_of", worker)
	if str(cargo.get("item_type_id", "")) != input_item:
		return ""
	if int(cargo.get("count", 0)) < input_count:
		return ""
	return worker


## This is stock availability, not a route verdict. Dispatch alone measures
## whether the workshop can reach these depots; the report never plans paths.
## Count free recipe stock up to one batch; shortages keep their exact count.
func _available_recipe_stock(input_item: String, input_count: int) -> int:
	if input_count <= 0:
		return 0
	var free := 0
	for storage: String in _storages_holding(input_item):
		free += _free_stock(storage, input_item)
		if free >= input_count:
			return input_count
	return free


## Deterministic second-leg choice: the first nearby walkable tile with a real
## path from the storage interaction cell. Falling back to the interaction cell
## itself is safe because the planner only ever puts the colonist on walkable
## ground. This is transient work state, never saved.
func _retrieve_drop_tile(from_tile: Vector2i, interact: Vector2i) -> Vector2i:
	for offset in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0),
			Vector2i(0, -2), Vector2i(1, 0), Vector2i(0, 1)]:
		var tile: Vector2i = interact + offset
		if not is_tile_walkable(tile):
			continue
		if bool((_plan_direct(from_tile, tile, MOVE_PATH_BUDGET) as Dictionary).get("ok", false)):
			return tile
	return interact


## First retrieval commit: storage -> cargo. The storage count is removed
## first because it is the authoritative source; a cargo refusal restores the
## exact count immediately. Fault injection exercises that rollback branch.
func _apply_retrieve_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var colonist_id: String = str(colonist.get("stable_id"))
	var building_id: String = str(colonist.get("work_building_id"))
	var item: String = str(colonist.get("work_tech"))
	var here: Vector2i = colonist.call("world_tile")
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not standing at the storage building")
		return
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty() or not bool(colony.call("is_complete", building_id)) \
			or not bool(colony.call("is_storage_building", building_id)):
		_fail_work_target(colonist, "storage is no longer usable")
		return
	if not (colony.call("cargo_of", colonist_id) as Dictionary).is_empty():
		_fail_work_target(colonist, "colonist is already carrying items")
		return
	var order: Dictionary = _retrieve_orders.get(colonist_id, {})
	var requested := clampi(int(order.get("count", RETRIEVE_UNITS)), RETRIEVE_UNITS, ItemTypesScript.CARRY_CAPACITY)
	var ration := bool(order.get("retain_ration", false))
	if bool(order.get("retain_ingot", false)) or ration:
		# Keep the original storage-to-cargo commit and rollback for both.
		var allowed := (item == FoodConfigScript.MEAL_ITEM_ID and requested == 1 \
				and _pantry_ration_source(building_id, record)) if ration else \
			(item in [ItemTypesScript.ID_IRON_INGOT, ItemTypesScript.ID_COPPER_INGOT] \
				and requested <= 2 and _ingot_cargo_source(record, building_id) \
				and _free_stock(building_id, item, colonist_id) >= requested)
		if not allowed:
			_fail_work_target(colonist, tr("Storage contents changed. Open the menu again."), false)
			return
		var purpose := "retrieve_ration" if ration else \
			("retrieve_copper" if item == ItemTypesScript.ID_COPPER_INGOT else "retrieve_iron")
		if _take_stock(colonist, building_id, item, requested, purpose, true):
			colonist.call("cancel_work")
			_release_manual(colonist_id)
			_retrieve_orders.erase(colonist_id)
		return
	var gate: Dictionary = colony.call("can_remove_storage", building_id, item, requested)
	if not bool(gate.get("ok", false)):
		_fail_work_target(colonist, "storage refused: " + str(gate.get("error", "")))
		return
	var amount: int = int(gate.get("available", 0))
	var removed: Dictionary = colony.call("remove_storage", building_id, item, amount)
	if not bool(removed.get("ok", false)) or int(removed.get("removed", 0)) != amount:
		_fail_work_target(colonist, "storage could not release the items")
		return
	var added: Dictionary = {"ok": false, "error": "injected cargo add failure"}
	if _inject_transfer_fault != "cargo_add":
		added = colony.call("add_cargo", colonist_id, item, amount)
	if not bool(added.get("ok", false)) or int(added.get("count", 0)) != amount:
		var restored: Dictionary = colony.call("add_storage", building_id, item, amount)
		if not bool(restored.get("ok", false)):
			_note(colonist_id, "cargo refused AND the storage could not be restored")
		_fail_work_target(colonist, "cargo refused: " + str(added.get("error", "")))
		return
	_sync_cargo_visuals()
	var drop_tile: Vector2i = order.get("tile", here)
	var drop_plan: Dictionary = _plan_direct(here, drop_tile, MOVE_PATH_BUDGET)
	if not bool(drop_plan.get("ok", false)):
		drop_tile = here
		drop_plan = _plan_direct(here, here, MOVE_PATH_BUDGET)
	if not bool(drop_plan.get("ok", false)) \
			or not bool(colonist.call("command_work_path", drop_plan.get("path", []),
					ExplorationScript.tile_center_world(drop_tile), drop_tile,
					"retrieve_drop", drop_tile, building_id, item,
					MOVE_PATH_BUDGET, "manual")):
		# No second leg can be planned: the items are still in cargo, so the
		# existing G drop path remains the safe fallback instead of a loss.
		var dropped: Dictionary = drop_cargo_for(colonist_id)
		_release_manual(colonist_id)
		_retrieve_orders.erase(colonist_id)
		if bool(dropped.get("ok", false)):
			colonist.call("cancel_work")
			_note(colonist_id, "retrieved %d %s (dropped at current tile)" % [amount, item])
		else:
			_fail_work_target(colonist, "retrieved items are still in cargo: " + str(dropped.get("error", "")))
		return
	_note(colonist_id, "carrying %d %s out of %s" % [amount, item, building_id])


## Second retrieval commit: cargo -> ground at the physical drop tile. The
## claim is released only after the drop succeeds, so an interrupted first leg
## leaves the items in the cargo ledger rather than in limbo.
func _apply_retrieve_drop_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var colonist_id: String = str(colonist.get("stable_id"))
	var here: Vector2i = colonist.call("world_tile")
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not standing at the drop tile")
		return
	var result: Dictionary = drop_cargo_for(colonist_id, tile, true)
	if not bool(result.get("ok", false)):
		_fail_work_target(colonist, "retrieval drop failed: " + str(result.get("error", "")))
		return
	colonist.call("cancel_work")
	_release_manual(colonist_id)
	_retrieve_orders.erase(colonist_id)
	_note(colonist_id, "placed %d %s on the ground" % [
		int(result.get("dropped", 0)), str(result.get("type_id", ""))])


## One finished pickup cycle: re-validate the tile and the ledger, transfer, then
## decide whether the order continues (more items + spare capacity) or ends.
func _apply_pickup_cycle(colonist: Node, tile: Vector2i) -> void:
	var colonist_id: String = str(colonist.get("stable_id"))
	var here: Vector2i = colonist.call("world_tile")
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not standing at the item stack")
		return
	var item: String = ""
	var max_pickup: int = ItemTypesScript.CARRY_CAPACITY
	var site_request := false
	var stockpile_request := false
	var food_store_request := false
	if str(colonist.get("work_source")) == "manual" and str(colonist.get("work_tech")) == ItemTypesScript.ID_IRON_INGOT:
		var iron_key := "pickup:%d,%d" % [tile.x, tile.y]
		if scheduler == null or str(_manual_claims.get(colonist_id, "")) != iron_key \
				or scheduler.owner_of(iron_key) != colonist_id:
			_fail_work_target(colonist, "pickup reservation changed", false)
			return
		var ingots := pickup_from_tile(colonist_id, tile, ItemTypesScript.CARRY_CAPACITY, ItemTypesScript.ID_IRON_INGOT)
		if bool(ingots.get("ok", false)):
			colonist.call("cancel_work")
		else:
			_fail_work_target(colonist, str(ingots.get("error", "cargo refused")), false)
		_release_manual(colonist_id)
		return
	if str(colonist.get("work_source")) == "manual" and _manual_ingredient_pickups.has(colonist_id):
		var offer: Dictionary = _manual_ingredient_pickups[colonist_id]
		var key := _ground_pickup_key(tile)
		var ingredient: String = offer.item
		var count: int = offer.count
		if offer.tile != tile or str(_manual_claims.get(colonist_id, "")) != key \
				or scheduler == null or scheduler.owner_of(key) != colonist_id \
				or not _cooking_pickup_valid(tile, colonist_id, ingredient, count, bool(offer.get("material", false))) \
				or _ground_meal_stacks(tile, ingredient) != offer.stacks:
			_fail_work_target(colonist, "pickup reservation changed", false)
		else:
			var taken := pickup_from_tile(colonist_id, tile, count, ingredient)
			if bool(taken.get("ok", false)):
				colonist.call("cancel_work")
			else:
				_fail_work_target(colonist, str(taken.get("error", "cargo refused")), false)
		_release_manual(colonist_id)
		return
	if str(colonist.get("work_source")) == "manual" and _manual_meal_pickups.has(colonist_id):
		var key := "pickup:%d,%d" % [tile.x, tile.y]
		if _manual_meal_pickups.get(colonist_id) != tile or str(_manual_claims.get(colonist_id, "")) != key \
				or scheduler.owner_of(key) != colonist_id:
			_fail_work_target(colonist, "pickup reservation changed", false)
			_release_manual(colonist_id)
			return
		var cooked := pickup_from_tile(colonist_id, tile, 1, FoodConfigScript.MEAL_ITEM_ID)
		if not bool(cooked.get("ok", false)):
			_fail_work_target(colonist, tr("Cooked meal is no longer available") if bool(cooked.get("source_missing", false))
				else str(cooked.get("error", "cargo refused")), false)
		else:
			colonist.call("cancel_work")
		_release_manual(colonist_id)
		return
	if str(colonist.get("work_source")) == "auto":
		var assignment: Dictionary = _auto_assignments.get(colonist_id, {})
		item = str(assignment.get("item", ""))
		if not ItemTypesScript.is_valid_id(item):
			_fail_work_target(colonist, "pickup reservation has no item type", false)
			return
		if _wood_batch_enabled and item == ItemTypesScript.ID_WOOD_LOG:
			if assignment.has("wood_batch_source"):
				_finish_wood_batch_pickup(colonist, tile, assignment)
				return
			if _wood_batch_taken_by_other(tile, colonist_id):
				_fail_work_target(colonist, "timber pile reserved for another worker", false)
				return
		# A blueprint needs only the remainder of its bill. The surplus can
		# block subsequent work if there is no compatible stockpile.
		var key: String = str(assignment.get("key", ""))
		stockpile_request = assignment.has("stockpile_destination")
		if stockpile_request:
			max_pickup = mini(max_pickup, _stockpile_room(assignment.stockpile_destination, item))
			if max_pickup <= 0 or not _stockpile_can_take_source(tile, item) \
					or (item != ItemTypesScript.ID_WOOD_LOG and scheduler.owner_of(_ground_pickup_key(tile)) != colonist_id):
				_fail_work_target(colonist, "stockpile no longer accepts this pickup", false)
				return
		if key.begins_with("haulstore:") and _stockpile_item_allowed(item) and _stockpile_holds_source(tile):
			_fail_work_target(colonist, "item is already stocked", false)
			return
		site_request = key.begins_with("haul:")
		if key.begins_with("haulstore:"):
			var storage := str(colonist.get("work_building_id"))
			if not _automatic_storage_allows(storage, item):
				_fail_work_target(colonist, "pantry intake changed", false)
				return
			# The entrance can change after dispatch. Recheck once, immediately
			# before removing a physical food item, without blacklisting the crate.
			if FoodConfigScript.restore_for(item) > 0.0:
				food_store_request = true
				# Read actual accepted units now, after any intervening deposit.
				# This also retains the existing policy for a reserved meal slot.
				max_pickup = mini(max_pickup, _automatic_storage_space(storage, item))
				if max_pickup <= 0:
					_fail_work_target(colonist, "pantry no longer has room for this food", false)
					return
				var destination: Vector2i = colony.call("building_interact_tile", storage)
				if not _plan_direct(here, destination, WORK_PATH_BUDGET).get("ok", false):
					_fail_work_target(colonist, "pantry entrance cannot be reached", false)
					return
		if site_request:
			if assignment.has("ground_pickup") and str(scheduler.call("owner_of", _ground_pickup_key(tile))) != colonist_id:
				_fail_work_target(colonist, "blueprint pickup reservation changed", false)
				return
			var site: String = str(colonist.get("work_building_id"))
			if (colony == null or key != "haul:%s:pickup:%s" % [site, item]
					or str(colony.call("building_state", site)) != ColonyStateScript.STATE_BLUEPRINT):
				_fail_work_target(colonist, "construction pickup no longer matches a blueprint", false)
				return
			var missing: Dictionary = colony.call("missing_materials", site)
			max_pickup = mini(max_pickup, int(missing.get(item, 0)))
			if max_pickup <= 0:
				_fail_work_target(colonist, "construction no longer needs this item", false)
				return
	var result: Dictionary = pickup_from_tile(colonist_id, tile, max_pickup, item)
	if not bool(result.get("ok", false)):
		# A picked-over tile is transient. Let the same order try another source.
		_fail_work_target(colonist, "pickup failed: " + str(result.get("error", "")),
			not bool(result.get("source_missing", false)))
		return
	# One pickup for the room we checked. Repeating this same work cycle
	# against the original free capacity could overfill our carried load.
	if stockpile_request or food_store_request:
		colonist.call("cancel_work")
		_release_auto(colonist)
		return
	if _wood_batch_enabled and item == ItemTypesScript.ID_WOOD_LOG and int(result.get("remaining", 0)) == 0 \
			and str(colonist.get("work_source")) == "auto" and _start_wood_batch_pickup(colonist, tile):
		return
	if site_request or int(result.get("remaining", 0)) <= 0:
		colonist.call("cancel_work")
		_release_manual(colonist_id)
		return
	var gate: Dictionary = colony.call("can_accept_cargo", colonist_id, str(result.get("type_id", "")), 1)
	if not bool(gate.get("ok", false)):
		colonist.call("cancel_work")
		_release_manual(colonist_id)
		_note(colonist_id, "carrying capacity full")


func _wood_batch_taken_by_other(tile: Vector2i, id: String) -> bool:
	var owner := str(scheduler.call("owner_of", _ground_pickup_key(tile)))
	return owner != "" and owner != id and _auto_assignments.get(owner, {}).get("wood_batch_source") == tile


func _start_wood_batch_pickup(actor: Node, first: Vector2i) -> bool:
	var item := ItemTypesScript.ID_WOOD_LOG
	var id := str(actor.get("stable_id"))
	var storage := str(actor.get("work_building_id"))
	var trip: Dictionary = _auto_assignments.get(id, {})
	if trip.get("key") != "haulstore:%s:pickup:%s" % [storage, item] or trip.has("wood_batch_source"):
		return false
	var cargo: Dictionary = colony.call("cargo_of", id)
	var held := int(cargo.get("count", 0))
	var room := mini(ItemTypesScript.CARRY_CAPACITY, _priority_wood_storage_space(storage)) - held
	if cargo.get("item_type_id") != item or held <= 0 or room <= 0:
		return false
	var goal: Vector2i = colony.call("building_interact_tile", storage)
	var here: Vector2i = actor.call("world_tile")
	# A single nearby candidate, deterministically ordered by walking estimate,
	# then by ground tile. An unusable candidate does not trigger another search.
	var excluded: Dictionary = {}
	for other_id: String in _auto_assignments:
		if other_id == id:
			continue
		var other := _colonist_by_id(other_id)
		if is_instance_valid(other) and str(other.get("work_kind")) == "pickup":
			excluded[other.get("work_tile")] = true
	var options: Array[Vector2i] = []
	const RADIUS := 3
	for y in range(-RADIUS, RADIUS + 1):
		for x in range(-RADIUS, RADIUS + 1):
			var next := here + Vector2i(x, y)
			if next == first or next == here or excluded.has(next) or _stockpile_holds_source(next) \
					or scheduler.call("owner_of", _ground_pickup_key(next)) != "":
				continue
			var count := _priority_wood_source_count(next)
			if count > 0 and count <= room:
				options.append(next)
	if options.is_empty():
		return false
	options.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := here.distance_squared_to(a)
		var db := here.distance_squared_to(b)
		return a < b if da == db else da < db)
	var source := options[0]
	var direct := _plan_direct(here, goal, WORK_PATH_BUDGET)
	var pickup := _plan_direct(here, source, WORK_PATH_BUDGET)
	var onward := _plan_direct(source, goal, WORK_PATH_BUDGET) if pickup.get("ok", false) else {}
	if not direct.get("ok", false) or not pickup.get("ok", false) or not onward.get("ok", false) \
			or float(pickup.cost) + float(onward.cost) > float(direct.cost) + 4.0:
		return false
	var key := _ground_pickup_key(source)
	if not bool(scheduler.call("claim", key, id)):
		return false
	if not bool(actor.call("command_work_path", pickup.path, ExplorationScript.tile_center_world(source),
			source, "pickup", source, storage, "", WORK_PATH_BUDGET, "auto")):
		scheduler.call("release", key, id)
		return false
	trip["wood_batch_source"] = source
	trip["wood_batch_count"] = _priority_wood_source_count(source)
	trip["wood_batch_cargo"] = cargo.get("cargo_id", "")
	return true


func _finish_wood_batch_pickup(actor: Node, tile: Vector2i, trip: Dictionary) -> void:
	var id := str(actor.get("stable_id"))
	var source: Vector2i = trip.wood_batch_source
	var storage := str(actor.get("work_building_id"))
	var key := _ground_pickup_key(source)
	var item := ItemTypesScript.ID_WOOD_LOG
	var cargo: Dictionary = colony.call("cargo_of", id)
	var held := int(cargo.get("count", 0))
	var count := int(trip.wood_batch_count)
	var here: Vector2i = actor.call("world_tile")
	var cargo_ok: bool = held > 0 and cargo.get("item_type_id") == item \
		and cargo.get("cargo_id") == trip.wood_batch_cargo
	var space := _priority_wood_storage_space(storage)
	var goal: Vector2i = colony.call("building_interact_tile", storage)
	var route := _plan_direct(here, goal, MOVE_PATH_BUDGET) if cargo_ok and space >= held else {}
	if tile == source and here == source and count > 0 and cargo_ok and space >= held + count \
			and held + count <= ItemTypesScript.CARRY_CAPACITY and scheduler.call("owner_of", key) == id \
			and not _stockpile_holds_source(tile) and _priority_wood_source_count(tile) == count \
			and route.get("ok", false):
		pickup_from_tile(id, tile, count, item)
	scheduler.call("release", key, id)
	trip.erase("wood_batch_source")
	trip.erase("wood_batch_count")
	trip.erase("wood_batch_cargo")
	if route.get("ok", false) and bool(actor.call("command_work_path", route.path,
			ExplorationScript.tile_center_world(goal), goal, "haul", goal, storage, "", MOVE_PATH_BUDGET, "auto")):
		return
	actor.call("cancel_work")
	_release_auto(actor)


## Carried amount for a build candidate filter. Kept tiny and explicit so the
## dispatch path never reaches into ColonyState's ledger shape.
func _carried_count(colonist_id: String) -> int:
	if colony == null:
		return 0
	return int(colony.call("carried_count", colonist_id))


## Commit one delivery at a blueprint.
##
## The order is "take from the colonist, then give to the site, and put it back if
## the site refused", never the reverse: if the ledger lost the items first and
## the delivery then failed, the logs would exist nowhere. A refused or partial
## delivery therefore always leaves exactly the unaccepted amount carried.
## One construction cycle. The seconds credited are the colonist's own work
## period on the shared simulation clock, exactly like research: construction
## cannot outrun the world it happens in.
##
## Order of refusals matters. Standing check first (a colonist whose path was
## re-planned must not build from a distance), then the site still exists, then
## the bill, then the clock. Progress is written by advance_construction() only;
## this function never touches it directly, so an interruption can only ever
## leave the site with the time it already earned.
func _recheck_blueprint_at_arrival(colonist: Node, building_id: String) -> bool:
	if bool(colony.call("recheck_blueprint_site", building_id)):
		return true
	colony.call("set_blueprint_auto_dispatch_paused", building_id, true)
	var reason := tr("Construction paused: the site is no longer suitable.")
	show_toast(reason)
	_fail_work_target(colonist, reason, false)
	return false


func _apply_construction_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var site: String = str(colonist.get("work_building_id"))
	if site == "":
		_fail_work_target(colonist, "build target lost its site")
		return
	var record: Dictionary = colony.call("get_building", site)
	if record.is_empty():
		_fail_work_target(colonist, "build site was removed")
		return
	var here: Vector2i = colonist.call("world_tile")
	# `tile` is the interaction cell the plan walked to, so "standing next to it"
	# is the same question the planner answered. Measuring "next to the footprint
	# origin" instead only agrees for a one-cell building: a bench is two cells
	# wide with its interaction cell outside the footprint, so its builders were
	# refused on arrival and the site sat at 0% forever.
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not standing at the build site")
		return
	if bool(colony.call("is_complete", site)):
		_fail_work_target(colonist, "build site is already finished")
		return
	if not bool(colony.call("is_supplied", site)):
		# Materials were removed from under the builder (a demolition elsewhere,
		# a hand-edited save). Stop instead of finishing out of thin air.
		_fail_work_target(colonist, "build site is missing materials")
		return
	if not _recheck_blueprint_at_arrival(colonist, site):
		return
	var seconds: float = float(colonist.get("work_period"))
	var result: Dictionary = colony.call("advance_construction", site, seconds)
	if not bool(result.get("ok", false)):
		_fail_work_target(colonist, "construction refused: " + str(result.get("error", "")))
		return
	# A real construction cycle is the event the "watch the builders" guide step
	# describes; it cannot be advanced by opening a panel or by waiting.
	_record_player_action("build")
	if bool(result.get("completed", false)):
		# The wall is now a wall. Drop the walkability caches so the next path
		# search already sees the tile as blocked, then let the colonist go.
		if walkability != null and walkability.has_method("invalidate"):
			walkability.call("invalidate")
		colonist.call("cancel_work")
		_release_auto(colonist, "construction finished")
		_release_manual(str(colonist.get("stable_id")))
		_note(str(colonist.get("stable_id")),
			"finished %s %s" % [str(record.get("type", "")), site])
		return
	# Keep the assignment: construction is many cycles on one target, unlike a
	# delivery. Nothing is released here, so the next pass need not re-plan it,
	# and no note is written: a per-cycle "building 15%" message is the same fact
	# the site panel already shows, and on the HUD it reads as a second, competing
	# percentage next to the colonist's own cycle progress.


func _apply_haul_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var colonist_id: String = str(colonist.get("stable_id"))
	var assignment: Dictionary = _auto_assignments.get(colonist_id, {})
	if str(colonist.get("work_source")) == "auto" and assignment.has("stockpile_destination"):
		var cargo: Dictionary = colony.call("cargo_of", colonist_id)
		var count := int(cargo.get("count", 0))
		var carried_item := str(cargo.get("item_type_id", ""))
		if colonist.call("world_tile") != tile or tile != assignment.stockpile_destination \
				or carried_item != str(assignment.get("item", "")) \
				or count <= 0 or _stockpile_room(tile, carried_item) < count:
			_fail_work_target(colonist, "stockpile no longer accepts the carried item", false)
			return
		var dropped := drop_cargo_for(colonist_id)
		if not dropped.get("ok", false):
			_fail_work_target(colonist, "stockpile drop refused", false)
			return
		colonist.call("cancel_work")
		var delivered_note := "wood delivered to stockpile" if carried_item == ItemTypesScript.ID_WOOD_LOG \
			else "berries delivered to stockpile"
		if carried_item == ItemTypesScript.ID_FOOD_RAW_MEAT:
			delivered_note = tr("Raw meat delivered to stockpile")
		elif carried_item != ItemTypesScript.ID_WOOD_LOG and carried_item != FoodConfigScript.FOOD_ITEM_ID:
			delivered_note = PlayerTextScript.item_name(carried_item)
		_release_auto(colonist, delivered_note)
		return
	var building_id: String = str(colonist.get("work_building_id"))
	if building_id == "":
		_fail_work_target(colonist, "haul target lost its site")
		return
	var cargo: Dictionary = colony.call("cargo_of", colonist_id)
	if cargo.is_empty():
		_fail_work_target(colonist, "nothing to deliver")
		return
	var item: String = str(cargo.get("item_type_id", ""))
	var carried: int = int(cargo.get("count", 0))
	var manual := str(colonist.get("work_source")) == "manual"
	if manual:
		var order: Dictionary = _manual_blueprint_deliveries.get(colonist_id, {})
		if fog != null:
			fog.refresh_visible()
		var live := _blueprint_hand_delivery(building_id, colonist_id)
		if str(order.get("building_id", "")) != building_id or live.is_empty() \
				or str(order.get("cargo_id", "")) != str(live.get("cargo_id", "")):
			_fail_work_target(colonist, tr("Materials or blueprint changed. Open the menu again."), false)
			return
		carried = mini(carried, int(order.get("count", 0)))
	var fixed: Dictionary = assignment.get("fixed_blueprint_logs", {})
	if not fixed.is_empty() and (str(fixed.actor_id) != colonist_id or str(fixed.building) != building_id \
			or str(colony.call("building_state", building_id)) != "blueprint" \
			or item != str(fixed.item) or carried != int(fixed.count) \
			or (fixed.has("ground_tile") and (str(fixed.get("cargo_id", "")) != str(cargo.get("cargo_id", "")) \
				or not _building_visible(colony.call("get_building", building_id)))) \
			or str(scheduler.call("owner_of", str(assignment.get("key", "")))) != colonist_id \
			or int((colony.call("missing_materials", building_id) as Dictionary).get(item, 0)) < carried):
		_fail_work_target(colonist, tr("Materials or blueprint changed. Open the menu again."), false)
		return
	# MVP-05-A: same hauling work kind, a different destination ledger. The
	# blueprint branch below stays byte-for-byte in control of construction.
	# Only a finished storage accepts goods. While the site is still a blueprint
	# its construction bill must keep flowing through the blueprint branch below,
	# or the storage could never be built in the first place.
	if bool(colony.call("is_storage_building", building_id)) \
			and bool(colony.call("is_complete", building_id)):
		_apply_storage_deposit_cycle(colonist, building_id, item, carried, colonist_id)
		return
	var site: Vector2i = colony.call("building_interact_tile", building_id)
	var here: Vector2i = colonist.call("world_tile")
	if here != site and not _is_adjacent_to(here, site):
		_fail_work_target(colonist, "not standing at the blueprint")
		return
	if bool(colony.call("is_complete", building_id)):
		_fail_work_target(colonist, "blueprint is already finished")
		return
	var missing: Dictionary = colony.call("missing_materials", building_id)
	if not missing.has(item):
		# Never destroy what the site no longer wants: the load stays carried and
		# the player can drop it somewhere useful.
		_fail_work_target(colonist, "site no longer needs %s" % item)
		return
	var take: int = mini(carried, int(missing[item]))
	if take <= 0:
		_fail_work_target(colonist, "nothing the site still needs")
		return
	if not _recheck_blueprint_at_arrival(colonist, building_id):
		return
	var removed: Dictionary = colony.call("remove_cargo", colonist_id, take)
	if not bool(removed.get("ok", false)):
		_fail_work_target(colonist, "cannot release the carried stack")
		return
	var delivered: Dictionary = colony.call("deliver_material", building_id, item, take)
	if not bool(delivered.get("ok", false)):
		# Put the load back: a refused delivery is a no-op, never a loss.
		var restored: Dictionary = colony.call("add_cargo", colonist_id, item, take)
		if not bool(restored.get("ok", false)):
			_note(colonist_id, "delivery refused AND the load could not be restored")
		_fail_work_target(colonist, "delivery refused: " + str(delivered.get("error", "")))
		return
	_sync_cargo_visuals()
	colonist.call("cancel_work")
	if manual:
		_release_manual(colonist_id)
	else:
		_release_auto(colonist, "materials delivered")
	_note(colonist_id, "delivered %d %s to %s" % [take, item, building_id])


## MVP-05-A inbound commit: cargo -> storage, with a commit-time capacity and
## validity re-check. The cargo ledger is touched first only after every gate
## passes; if storage then refuses, the exact amount is put back into cargo.
## A loser of a capacity race therefore keeps the load instead of losing it.
func _apply_storage_deposit_cycle(colonist: Node, building_id: String,
		item: String, carried: int, colonist_id: String) -> void:
	var site: Vector2i = colony.call("building_interact_tile", building_id)
	var here: Vector2i = colonist.call("world_tile")
	if here != site and not _is_adjacent_to(here, site):
		_fail_work_target(colonist, "not standing at the storage building")
		return
	if not bool(colony.call("is_complete", building_id)) \
			or not bool(colony.call("is_storage_building", building_id)):
		_fail_work_target(colonist, "storage is no longer usable")
		return
	if not bool(colony.call("wood_intake_allows", building_id, item)):
		_fail_work_target(colonist, tr("Wood intake changed. The load was kept."), false)
		return
	if str(colonist.get("work_source")) == "auto" and not _automatic_storage_allows(building_id, item):
		_fail_work_target(colonist, "pantry intake changed", false)
		return
	# Another worker can fill the destination after dispatch. Do not charge
	# a permanent failed target while the cargo is still intact. The scheduler
	# already excludes full destinations until storage_remaining becomes positive.
	if carried > 0 and item in (colony.call("storage_accepted_items", building_id) as Array) \
			and int(colony.call("storage_remaining", building_id)) <= 0:
		_fail_work_target(colonist, "no storage capacity left", false)
		return
	var gate: Dictionary = colony.call("can_accept_storage", building_id, item, carried)
	if not bool(gate.get("ok", false)):
		_fail_work_target(colonist, "storage refused: " + str(gate.get("error", "")))
		return
	var take: int = int(gate.get("accepted", 0))
	if str(colonist.get("work_source")) == "auto" and item == FoodConfigScript.FOOD_ITEM_ID \
			and take == int(colony.call("storage_remaining", building_id)):
		take = mini(take, _automatic_storage_space(building_id, item))
		if take <= 0:
			_fail_work_target(colonist, "pantry space kept for a cooked meal", false)
			return
	if take <= 0:
		_fail_work_target(colonist, "no storage capacity left")
		return
	var removed: Dictionary = {"ok": false, "error": "injected cargo remove failure"}
	if _inject_transfer_fault != "cargo_remove":
		removed = colony.call("remove_cargo", colonist_id, take)
	if not bool(removed.get("ok", false)):
		_fail_work_target(colonist, "cannot release the carried stack")
		return
	var stored: Dictionary = {"ok": false, "error": "injected storage add failure"}
	if _inject_transfer_fault != "storage_add":
		stored = colony.call("add_storage", building_id, item, take)
	if not bool(stored.get("ok", false)) or int(stored.get("accepted", 0)) != take:
		var restored: Dictionary = colony.call("add_cargo", colonist_id, item, take)
		if not bool(restored.get("ok", false)):
			_note(colonist_id, "storage refused AND the load could not be restored")
		_fail_work_target(colonist, "storage refused: " + str(stored.get("error", "")))
		return
	_sync_cargo_visuals()
	colonist.call("cancel_work")
	_release_auto(colonist, "items stored")
	_note(colonist_id, "stored %d %s in %s" % [take, item, building_id])


## The one place a work cycle writes new items onto the ground. It goes through
## the same ChunkData path mining and chopping use, so a produced stack is
## indistinguishable from a harvested one - which is what lets the existing
## hauling job carry planks back into storage without a second item model.
func _add_ground_items(world_tile: Vector2i, item_type_id: String, count: int) -> Dictionary:
	if _streamer == null or not _streamer.has_method("add_ground_items_at"):
		return {"ok": false, "reason": "no streamer"}
	return _streamer.call("add_ground_items_at", world_tile, item_type_id, count)


## Both construction and production must arrive at the reserved building.
## A replacement on the same tile cannot inherit a previous trip.
func _reserved_storage_at(trip: Dictionary, tile: Vector2i, worker: String) -> String:
	var storage := str(trip.get("storage", ""))
	if storage.is_empty() or int(trip.get("reserved", 0)) <= 0 \
			or scheduler.owner_of(str(trip.get("key", ""))) != worker \
			or not colony.is_storage_building(storage) or not colony.is_complete(storage) \
			or colony.building_interact_tile(storage) != tile:
		return ""
	return storage


func _apply_site_fetch_cycle(colonist: Node, tile: Vector2i) -> void:
	var worker: String = colonist.get("stable_id")
	var trip: Dictionary = _auto_assignments.get(worker, {})
	var site: String = colonist.get("work_building_id")
	var item: String = trip.get("item", "")
	var here: Vector2i = colonist.call("world_tile")
	if trip.get("fixed_blueprint_logs", {}).has("ground_tile"):
		_apply_named_blueprint_ground_logs(colonist, worker, site, tile, trip)
		return
	var storage := _reserved_storage_at(trip, tile, worker)
	if here != tile or storage == "" or colony.call("building_state", site) != "blueprint":
		_fail_work_target(colonist, "storage or build site changed", false)
		return
	var missing: Dictionary = colony.call("missing_materials", site)
	var fixed: Dictionary = trip.get("fixed_blueprint_logs", {})
	if not fixed.is_empty() and (str(fixed.actor_id) != worker or str(fixed.building) != site \
			or str(fixed.storage) != storage or item != str(fixed.item) \
			or (item == ItemTypesScript.ID_WOOD_PLANK
				and not _is_builtin_wood_storage(colony.call("get_building", storage) as Dictionary)) \
			or int(missing.get(item, 0)) < int(fixed.count) \
			or _free_stock(storage, item, worker) < int(fixed.count) \
			or int(trip.get("reserved", 0)) != int(fixed.count)):
		_fail_work_target(colonist, tr("Materials or blueprint changed. Open the menu again."), false)
		return
	var need: int = mini(int(trip.reserved), int(missing.get(item, 0)))
	need = mini(need, int(colony.call("storage_total", storage, item)))
	if need <= 0:
		_fail_work_target(colonist, "materials or bill changed", false)
		return
	var goal: Vector2i = colony.call("building_interact_tile", site)
	var plan := _plan_direct(here, goal, MOVE_PATH_BUDGET)
	if not plan.get("ok", false):
		_fail_work_target(colonist, "site no longer reachable", false)
		return
	if not _take_stock(colonist, storage, item, need, "haul"):
		return
	if not colonist.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
			goal, "haul", goal, site, "", MOVE_PATH_BUDGET, "auto"):
		# The durable cargo will be picked up by the normal delivery provider.
		_fail_work_target(colonist, "delivery interrupted", false)


func _apply_named_blueprint_ground_logs(actor: Node, id: String, site: String, tile: Vector2i, trip: Dictionary) -> void:
	var fixed: Dictionary = trip.get("fixed_blueprint_logs", {})
	var item := str(fixed.get("item", ""))
	var key := str(trip.get("key", ""))
	var ground := _ground_pickup_key(tile)
	var count := int(fixed.get("count", 0))
	var failed := tr("Materials or blueprint changed. Open the menu again.")
	if item not in [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK] \
			or scheduler == null or colony == null or _streamer == null or fog == null or count <= 0:
		_fail_work_target(actor, failed, false)
		return
	fog.refresh_visible()
	var record: Dictionary = colony.call("get_building", site)
	var missing: Dictionary = colony.call("missing_materials", site)
	if actor.call("world_tile") != tile or tile_state(tile) != ExplorationScript.VISIBLE \
			or fixed.get("ground_tile") != tile or str(fixed.get("actor_id", "")) != id \
			or str(fixed.get("building", "")) != site or str(record.get("state", "")) != "blueprint" \
			or not _building_visible(record) or int(missing.get(item, 0)) < count \
			or key != "haul:%s:pickup:%s" % [site, item] or scheduler.owner_of(key) != id \
			or scheduler.owner_of(ground) != id or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		_fail_work_target(actor, failed, false)
		return
	var captured: Dictionary = _streamer.call("capture_ground_items_at", tile, item)
	var goal: Vector2i = colony.call("building_interact_tile", site)
	if not bool(captured.get("ok", false)) or captured.get("stacks", []) != fixed.get("ground_stacks", []) \
			or ground_item_count(tile, item) < count or tile_state(goal) != ExplorationScript.VISIBLE:
		_fail_work_target(actor, failed, false)
		return
	var plan := _blueprint_log_visible_plan(tile, goal)
	if not bool(plan.get("ok", false)):
		_fail_work_target(actor, "site no longer reachable", false)
		return
	var picked := pickup_from_tile(id, tile, count, item)
	if not bool(picked.get("ok", false)) or int(picked.get("taken", 0)) != count:
		_fail_work_target(actor, failed, false)
		return
	fixed["cargo_id"] = str(colony.call("cargo_id_of", id))
	scheduler.call("release", ground, id)
	if not bool(actor.call("command_work_path", plan.path, ExplorationScript.tile_center_world(goal),
			goal, "haul", goal, site, "", MOVE_PATH_BUDGET, "auto")):
		_fail_work_target(actor, "delivery interrupted", false)


## Transfer the exact reserved stack from storage to durable cargo. Once the
## recipe input is complete, walk to the bench under the same claim. Partial
## cargo can safely re-enter dispatch: the next claim reserves only its deficit.
func _apply_production_fetch_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var colonist_id: String = str(colonist.get("stable_id"))
	var workshop: String = str(colonist.get("work_building_id"))
	var here: Vector2i = colonist.call("world_tile")
	var trip: Dictionary = _auto_assignments.get(colonist_id, {})
	if not _meal_or_shared_order_active(workshop, colonist_id):
		_fail_work_target(colonist, "the workshop order changed", false)
		return
	if bool(trip.get("stockpile_plank_source", false)) and trip.has("ground_pickup"):
		_apply_named_stockpile_plank_fetch(colonist, workshop, tile, here, trip)
		return
	if bool(trip.get("smelter_stockpile", false)) and trip.has("ground_pickup"):
		_apply_named_smelter_stockpile_fetch(colonist, workshop, tile, here, trip)
		return
	if trip.has("ground_pickup"):
		_apply_zoned_berry_fetch(colonist, workshop, tile, here, trip)
		return
	if here != tile and not _is_adjacent_to(here, tile):
		_fail_work_target(colonist, "not standing at the storage building")
		return
	var storage := _reserved_storage_at(trip, tile, colonist_id)
	if storage == "":
		_fail_work_target(colonist, "the storage building is no longer usable", false)
		return
	var named_iron: Dictionary = trip.get("named_iron", {})
	if not named_iron.is_empty():
		if storage != str(named_iron.get("source", "")) \
				or not _named_iron_input_valid(named_iron, colonist_id, workshop):
			_fail_work_target(colonist, tr("Iron ingot order or available ore changed. Open the menu again."), false)
			return
	var named_batch: Dictionary = trip.get("named_alternate_meal", {})
	var named_source := str(trip.get("named_ingredient_source", ""))
	if not named_source.is_empty() and storage != named_source:
		_fail_work_target(colonist, (tr("No reachable berries for personal cooking") if named_batch.is_empty()
			else tr("Personal cooking target changed. Open the menu again.")), false)
		return
	if not named_batch.is_empty():
		if fog != null:
			fog.call("refresh_visible")
		if not _named_ingredient_storage_visible(storage):
			_fail_work_target(colonist, tr("Personal cooking target changed. Open the menu again."), false)
			return
	if not bool(colony.call("is_production_building", workshop)) \
			or not bool(colony.call("is_complete", workshop)):
		_fail_work_target(colonist, "the workshop is no longer usable")
		return
	var block := _shared_production_reserve_block(workshop)
	if block != "":
		_fail_work_target(colonist, block, false)
		return
	var recipe: String = str(colony.call("production_recipe_of", workshop))
	var item: String = RecipeTypesScript.input_item(recipe)
	var need: int = RecipeTypesScript.input_count(recipe)
	if item == "" or need <= 0:
		_fail_work_target(colonist, "the workshop has no usable recipe")
		return
	var held: Dictionary = colony.call("cargo_of", colonist_id)
	var held_count: int = int(held.get("count", 0))
	var pickup := ProductionInput.confirmed_pickup(trip, workshop, storage, item, need, held_count)
	if pickup == 0:
		_fail_work_target(colonist, "production reservation or input changed", false)
		return
	if not named_batch.is_empty() and (not named_batch.has("source") \
			or storage != named_batch.source or tile != named_batch.source_tile \
			or item != named_batch.item or recipe != named_batch.recipe \
			or int(colony.call("production_remaining", workshop)) != int(named_batch.remaining) \
			or float(colony.call("production_progress", workshop)) != float(named_batch.progress) \
			or not held.is_empty() or pickup != int(named_batch.amount) or pickup != need \
			or str(scheduler.call("owner_of", "produce:" + workshop)) != colonist_id \
			or _free_stock(storage, item, colonist_id) < pickup):
		_fail_work_target(colonist, tr("Personal cooking target changed. Open the menu again."), false)
		return
	if not _take_stock(colonist, storage, item, pickup, "produce", true):
		return
	if not named_batch.is_empty():
		named_batch["cargo_id"] = str(colony.call("cargo_of", colonist_id).get("cargo_id", ""))
	if not named_iron.is_empty():
		var cargo: Dictionary = colony.call("cargo_of", colonist_id)
		named_iron["carried"] = int(cargo.get("count", 0))
		named_iron["cargo_id"] = str(cargo.get("cargo_id", ""))
	if held_count + pickup < need:
		colonist.call("cancel_work")
		_release_auto(colonist)
		return
	_continue_production_trip(colonist, workshop, here, need, item)


func _apply_named_smelter_stockpile_fetch(colonist: Node, workshop: String, tile: Vector2i,
		here: Vector2i, trip: Dictionary) -> void:
	var id := str(colonist.get("stable_id"))
	var key := _ground_pickup_key(tile)
	var fixed: Dictionary = trip.get("named_iron", {})
	var item := str(trip.get("item", ""))
	var count := int(trip.get("reserved", 0))
	var refused := tr("The stockpile or smelting order changed. Open the menu again.")
	if fog != null:
		fog.call("refresh_visible")
	if here != tile or trip.get("tile") != tile or trip.get("ground_pickup") != key \
			or scheduler.owner_of(key) != id or not _named_iron_input_valid(fixed, id, workshop) \
			or item != RecipeTypesScript.input_item(str(fixed.get("recipe", ""))) \
			or count <= 0 or count != RecipeTypesScript.input_count(str(fixed.get("recipe", ""))) \
			or not work_settings.stockpile_tiles.has(tile) or not _stockpile_ground(tile) \
			or _ground_meal_stacks(tile, item) != trip.get("ground_stacks", []) \
			or ground_item_count(tile, item) < count:
		_fail_work_target(colonist, refused, false)
		return
	var goal: Vector2i = colony.call("building_interact_tile", workshop)
	if not bool(_plan_direct(here, goal, MOVE_PATH_BUDGET).get("ok", false)):
		_fail_work_target(colonist, "site no longer reachable", false)
		return
	var taken := pickup_from_tile(id, tile, count, item)
	if not bool(taken.get("ok", false)) or int(taken.get("taken", 0)) != count:
		_fail_work_target(colonist, refused, false)
		return
	var cargo: Dictionary = colony.call("cargo_of", id)
	fixed["carried"] = int(cargo.get("count", 0))
	fixed["cargo_id"] = str(cargo.get("cargo_id", ""))
	scheduler.call("release", key, id)
	trip.erase("ground_pickup")
	trip.erase("reserved")
	_continue_production_trip(colonist, workshop, here, count, item)


func _apply_named_stockpile_plank_fetch(colonist: Node, workshop: String, tile: Vector2i,
		here: Vector2i, trip: Dictionary) -> void:
	var id := str(colonist.get("stable_id"))
	var key := _ground_pickup_key(tile)
	var item := ItemTypesScript.ID_WOOD_LOG
	var loose := bool(trip.get("loose_plank_source", false))
	var destination: Vector2i = colony.call("building_interact_tile", workshop)
	var valid_source: bool = _stockpile_ground(tile) and (work_settings.stockpile_tiles.has(tile) if not loose else (
		not work_settings.stockpile_tiles.has(tile)
		and _loose_log_on_workshop_path(destination, tile)
		and _loose_plank_order_available(workshop, destination)))
	if here != tile or trip.get("tile") != tile or trip.get("ground_pickup") != key \
			or int(trip.get("reserved", 0)) != 1 \
			or (int(trip.get("selected_plank_ticket", 0)) <= 0 and (not bool(trip.get("shared_stockpile_plank", false)) \
				or int(colony.call("production_remaining", workshop)) <= 0)) \
			or scheduler.owner_of(key) != id or scheduler.owner_of("produce:" + workshop) != id \
			or not is_building_complete(workshop) or not production_order_enabled(workshop) \
			or str(colony.call("production_recipe_of", workshop)) != RecipeTypesScript.RECIPE_PLANK \
			or not valid_source \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty():
		var reason := tr("Nearby workshop log is no longer available") if loose else "stockpile log pickup is no longer available"
		_fail_work_target(colonist, reason, false)
		return
	var result := pickup_from_tile(id, tile, 1, item)
	if not bool(result.get("ok", false)):
		_fail_work_target(colonist, "stockpile log pickup was refused", false)
		return
	scheduler.call("release", key, id)
	trip.erase("ground_pickup")
	trip.erase("reserved")
	_continue_production_trip(colonist, workshop, here, 1, item)


func _apply_zoned_berry_fetch(colonist: Node, workshop: String, tile: Vector2i,
		here: Vector2i, trip: Dictionary) -> void:
	var id := str(colonist.get("stable_id"))
	var key := _ground_pickup_key(tile)
	var count := int(trip.get("reserved", 0))
	var authored := str(trip.get("marked_input_recipe", ""))
	var item := str(trip.get("marked_input_item", FoodConfigScript.FOOD_ITEM_ID))
	var named_farm := bool(trip.get("named_farm_berries", false))
	if (named_farm or not authored.is_empty()) and fog != null:
		fog.call("refresh_visible")
	var source_allowed := _named_farm_berry_source_allowed(tile, id) if named_farm else _zoned_berry_source_allowed(tile)
	var recipe_ok: bool = _is_zoned_berry_recipe(workshop, item, count) if authored.is_empty() else (
		str(colony.call("production_recipe_of", workshop)) == authored
		and (_is_zoned_alternate_cooking_recipe(workshop, item, count) or _is_zoned_smelting_recipe(workshop, item, count))
		and not _stockpile_rejects_nonwood(tile, item) and str(scheduler.call("owner_of", key)) == id
		and not _ground_food_reserved_for_item(tile, item))
	if here != tile or trip.get("tile") != tile or trip.get("ground_pickup") != key \
			or trip.get("key") != "produce:%s" % workshop or scheduler.owner_of(key) != id \
			or not colony.call("is_complete", workshop) or not _meal_or_shared_order_active(workshop, id) \
			or not recipe_ok or _meal_reserve_block(workshop) != "" \
			or not (colony.call("cargo_of", id) as Dictionary).is_empty() \
			or not source_allowed or ground_item_count(tile, item) < count:
		_fail_work_target(colonist, "marked workshop ingredient is no longer available", false)
		return
	var result := pickup_from_tile(id, tile, count, item)
	if not result.get("ok", false) or int(result.get("taken", 0)) != count:
		_fail_work_target(colonist, "marked workshop input pickup was refused", false)
		return
	scheduler.call("release", key, id)
	if not named_farm and not bool(trip.get("selected_meal", false)):
		_zoned_berry_after.erase(workshop)
	trip.erase("ground_pickup")
	trip.erase("reserved")
	_continue_production_trip(colonist, workshop, here, count, item)


func _continue_production_trip(colonist: Node, workshop: String, here: Vector2i, need: int, item: String) -> void:
	var colonist_id := str(colonist.get("stable_id"))
	var interact: Vector2i = colony.call("building_interact_tile", workshop)
	var plan: Dictionary = _plan_direct(here, interact, MOVE_PATH_BUDGET)
	if not bool(plan.get("ok", false)):
		# This assignment already brought the input into cargo. The ordinary
		# dispatch interval and path budget govern the next carried-input
		# candidate; a closed route is not a permanently stale workshop.
		_fail_work_target(colonist,
			"carrying %d %s but the workshop cannot be reached" % [need, item], false)
		return
	if not bool(colonist.call("command_work_path", plan.get("path", []),
			ExplorationScript.tile_center_world(interact), interact, "produce",
			interact, workshop, "", MOVE_PATH_BUDGET, "auto")):
		_fail_work_target(colonist,
			"carrying %d %s but the workshop cannot be reached" % [need, item])
		return
	_note(colonist_id, "carrying %d %s to %s" % [need, item, workshop])


## Production and construction use the same exact, reversible transfer.
func _take_stock(colonist: Node, storage: String, item: String, need: int, purpose: String,
		merge_same_item: bool = false) -> bool:
	var colonist_id: String = colonist.get("stable_id")
	if _free_stock(storage, item, colonist_id) < need:
		_fail_work_target(colonist, tr("Storage contents changed. Open the menu again."), false)
		return false
	var result := StockWithdrawal.transfer(colony, colonist_id, storage, item, need,
		merge_same_item, _inject_transfer_fault == purpose + "_storage",
		_inject_transfer_fault == purpose + "_cargo")
	if not result.ok:
		if result.get("restore_failed", false):
			_note(colonist_id, "cargo refused AND the storage could not be restored")
		_fail_work_target(colonist, result.error, result.get("charge", false))
		return false
	_sync_cargo_visuals()
	if _auto_assignments.has(colonist_id):
		_auto_assignments[colonist_id]["reserved"] = 0
	return true


## Where a produced unit lands. The workshop's own interaction cell keeps the
## output next to the bench the player can see, and it is standable ground by
## construction (the interaction cell is never part of the footprint).
## Where a produced unit lands: the first walkable, unoccupied cell around the
## workshop that nobody is standing on, so the plank is a ground stack the player
## can see instead of an icon hidden under the worker. The interaction cell is
## only the fallback, because it is standable by construction.
func _production_output_tile(workshop: String, fallback: Vector2i,
		output_item: String = "", output_count: int = 0) -> Vector2i:
	var interact: Vector2i = fallback
	if colony != null and workshop != "":
		interact = colony.call("building_interact_tile", workshop)
	var group_material := output_item != "" and output_count > 0 \
		and FoodConfigScript.restore_for(output_item) <= 0.0
	var first_legal: Variant = null
	var empty_spot: Variant = null
	for tile: Vector2i in _production_output_cells(interact):
		if _stockpile_rejects_nonwood(tile, output_item) or not is_tile_walkable(tile):
			continue
		if not building_at(tile).is_empty():
			continue
		if _colonist_on_tile(tile) != null:
			continue
		if not group_material:
			return tile
		if first_legal == null:
			first_legal = tile
		# Ranking may not query unseen contents or redirect output into a
		# reserved pickup or a marked stockpile that cannot accept this load.
		if tile_state(tile) != ExplorationScript.VISIBLE or (scheduler != null \
				and str(scheduler.call("owner_of", _ground_pickup_key(tile))) != ""):
			continue
		if work_settings != null and work_settings.stockpile_tiles.has(tile) \
				and _stockpile_room(tile, output_item) < output_count:
			continue
		var ground := ground_items_at(tile)
		if not bool(ground.get("available", false)):
			continue
		var items: Array = ground.get("items", [])
		var same := true
		var units := 0
		for item: Dictionary in items:
			if str(item.get("item_type_id", "")) != output_item:
				same = false
				break
			units += int(item.get("count", 0))
		if same and units + output_count <= ItemTypesScript.MAX_STACK_COUNT:
			if not items.is_empty():
				return tile
			if empty_spot == null:
				empty_spot = tile
	if empty_spot is Vector2i:
		return empty_spot
	return first_legal if first_legal is Vector2i else interact

func _production_output_cells(interact: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = [interact]
	for offset: Vector2i in APPROACH_ORDER:
		result.append(interact + offset)
	return result


## True when a live colonist stands on `tile`. Used to keep a fresh ground stack
## out from under a colonist's sprite.
func _colonist_on_tile(tile: Vector2i, living_only: bool = false) -> Object:
	for colonist in _colonists:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var node: Object = colonist as Object
		# Dining reservations belong only to living residents. Other callers
		# still avoid all actor sprites when selecting an item landing position.
		if living_only and (colony == null or not bool(colony.call("is_alive", str(node.get("stable_id"))))):
			continue
		if Vector2i(node.call("world_tile")) == tile:
			return node
	return null


## Second production leg and the atomic commit. The order of the writes is the
## whole design: re-validate -> credit the work seconds -> take the input out of
## cargo -> write the real output -> reset the clock. If the output write fails
## the input goes straight back into cargo and the clock deliberately stays at
## the finish line, so the retry commits the SAME unit instead of losing the work
## it already earned. Nothing here is a general transaction: each step restores
## the exact previous value and gives up.
func _apply_production_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		_fail_work_target(colonist, "colony state unavailable")
		return
	var colonist_id: String = str(colonist.get("stable_id"))
	var workshop: String = str(colonist.get("work_building_id"))
	if workshop == "":
		_fail_work_target(colonist, "production target lost its workshop")
		return
	var here: Vector2i = colonist.call("world_tile")
	var interact: Vector2i = colony.call("building_interact_tile", workshop)
	if here != interact and not _is_adjacent_to(here, interact):
		_fail_work_target(colonist, "not standing at the workshop")
		return
	if not bool(colony.call("is_production_building", workshop)) \
			or not bool(colony.call("is_complete", workshop)):
		_fail_work_target(colonist, "the workshop is no longer usable")
		return
	if not _meal_or_shared_order_active(workshop, colonist_id):
		_fail_work_target(colonist, "the workshop order changed", false)
		return
	var block := _shared_production_reserve_block(workshop)
	if block != "":
		_fail_work_target(colonist, block, false)
		return
	var trip: Dictionary = _auto_assignments.get(colonist_id, {})
	var batch := ProductionExecution.new(colony, workshop, colonist_id, trip)
	if not batch.valid():
		_fail_work_target(colonist, batch.error, batch.charge)
		return
	var recipe := batch.recipe
	var cargo := batch.cargo
	var named: Dictionary = trip.get("named_alternate_meal", {})
	if not named.is_empty():
		if recipe != named.recipe or int(colony.call("production_remaining", workshop)) != int(named.remaining) \
				or cargo.get("cargo_id", "") != named.cargo_id \
				or (not bool(trip.get("named_alternate_started", false)) \
					and float(colony.call("production_progress", workshop)) != float(named.progress)):
			_fail_work_target(colonist, tr("Personal cooking target changed. Open the menu again."), false)
			return
		trip["named_alternate_started"] = true
	var named_iron: Dictionary = trip.get("named_iron", {})
	if not named_iron.is_empty():
		if not _named_iron_input_valid(named_iron, colonist_id, workshop):
			_fail_work_target(colonist, tr("Iron ingot order or available ore changed. Open the menu again."), false)
			return
	var authored: Dictionary = trip.get("named_authored_batch", {})
	if not authored.is_empty():
		if recipe != authored.recipe or int(colony.call("production_remaining", workshop)) != int(authored.remaining) \
				or cargo.get("cargo_id", "") != authored.cargo_id or int(cargo.get("count", 0)) != int(authored.carried) \
				or (not bool(trip.get("named_authored_started", false)) \
					and float(colony.call("production_progress", workshop)) != float(authored.progress)):
			_fail_work_target(colonist, tr("The batch or its carried materials changed. Open the menu again."), false)
			return
		trip["named_authored_started"] = true
	if not batch.advance(float(colonist.get("work_period"))):
		if not batch.error.is_empty():
			_fail_work_target(colonist, batch.error, batch.charge)
		return
	var output_item := batch.output_item
	var output_count := batch.output_count
	var out_tile := _production_output_tile(workshop, interact, output_item, output_count)
	if _stockpile_rejects_nonwood(out_tile, output_item):
		_fail_work_target(colonist, "the workshop output could not be placed: stockpile reserved for wood", false)
		return
	if not batch.commit(_streamer, out_tile, _inject_transfer_fault):
		_fail_work_target(colonist, batch.error, false)
		return
	_sync_cargo_visuals()
	if batch.final_batch:
		var record: Dictionary = colony.call("get_building", workshop)
		show_toast(tr("%s: order complete. Last batch placed %d × %s on the ground.") % [
			PlayerTextScript.building_name(str(record.get("type", ""))), output_count,
			PlayerTextScript.item_name(output_item)])
	colonist.call("cancel_work")
	_release_auto(colonist, "")
	_note(colonist_id, "produced %d %s at %s" % [output_count, output_item, workshop])


## Mirror ColonyState onto the colonist badges. Called after every transfer and
## after any load, so a restored save shows the carried stack immediately.
func _sync_cargo_visuals() -> void:
	if colony == null:
		return
	for colonist in _colonists:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var colonist_id: String = str((colonist as Object).get("stable_id"))
		var cargo: Dictionary = colony.call("cargo_of", colonist_id)
		if cargo.is_empty():
			(colonist as Object).call("set_cargo_visual", "", 0)
		else:
			var item: String = str(cargo.get("item_type_id", ""))
			var icon: Texture2D = _item_view.call("cargo_icon", item) if _item_view != null else null
			(colonist as Object).call("set_cargo_visual", item, int(cargo.get("count", 0)), icon)


## What a player should be told about one build site. The status is derived, not
## stored: a paused site is simply a site with progress and nobody working on it,
## so there is no "paused" flag to get out of sync with the progress itself.
func building_construction_status(building_id: String) -> String:
	if colony == null or str(colony.call("building_state", building_id)) == "":
		return "unknown"
	if bool(colony.call("is_complete", building_id)):
		return "complete"
	if not bool(colony.call("is_supplied", building_id)):
		if _building_actor_of(building_id, "haul") != "":
			return "materials in transit"
		if _building_actor_of(building_id, "haul_fetch") != "":
			return "fetching materials"
		return "waiting for materials"
	if _builder_of(building_id) != "":
		return "building"
	if float(colony.call("construction_fraction", building_id)) > 0.0:
		return "paused"
	return "ready to build"


## The colonist currently advancing this site, or "" when nobody is. Only a
## colonist that has actually arrived counts: walking there is not building.
func _builder_of(building_id: String) -> String:
	for colonist in _colonists:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var node: Object = colonist as Object
		if str(node.get("work_kind")) != "build":
			continue
		if str(node.get("work_building_id")) != building_id:
			continue
		if not bool(node.call("is_working")):
			continue
		return str(node.get("stable_id"))
	return ""


## Per-site construction summary for the HUD and the verification drivers.
func construction_report() -> Array:
	var out: Array = []
	if colony == null:
		return out
	var sites := blueprint_ids()
	if sites.is_empty():
		return out
	# Identity assignments persist after death. They are not available staff.
	var living := _living_ids()
	var no_haulers := not living.is_empty()
	var no_builders := not living.is_empty()
	for id: String in living:
		no_haulers = no_haulers and not work_settings.is_enabled(id, WorkSettings.JOB_HAULING)
		no_builders = no_builders and not work_settings.is_enabled(id, WorkSettings.JOB_CONSTRUCTION)
		if not no_haulers and not no_builders:
			break
	for site_v in sites:
		var site: String = str(site_v)
		var type_id: String = str((colony.call("get_building", site) as Dictionary).get("type", ""))
		var status := building_construction_status(site)
		var staffing := ""
		if status == "waiting for materials" and no_haulers:
			staffing = "hauling"
		elif status in ["ready to build", "paused"] and no_builders:
			staffing = "construction"
		out.append({
			"id": site,
			"type": type_id,
			"status": status,
			"unstaffed": staffing,
			"builder": _builder_of(site),
			"supplied": bool(colony.call("is_supplied", site)),
			"progress": float((colony.call("get_building", site) as Dictionary).get("progress", 0.0)),
			"required": BuildingTypesScript.build_seconds(type_id),
			"fraction": float(colony.call("construction_fraction", site)),
		})
	return out


## Per-colonist cargo summary for the HUD and the verification drivers.
func cargo_report() -> Array:
	var out: Array = []
	if colony == null:
		return out
	for colonist in _colonists:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var colonist_id: String = str((colonist as Object).get("stable_id"))
		var cargo: Dictionary = colony.call("cargo_of", colonist_id)
		out.append({
			"colonist_id": colonist_id,
			"cargo_id": str(cargo.get("cargo_id", "")),
			"item_type_id": str(cargo.get("item_type_id", "")),
			"count": int(cargo.get("count", 0)),
		})
	return out


## --- MVP-03-B build-material hauling: test-facing reads ----------------------

## Ground amount of one item on a tile; -1 when the chunk is not loaded, so
## "unavailable" and "empty" stay different answers.
func ground_item_count(world_tile: Vector2i, item_type_id: String) -> int:
	var info: Dictionary = ground_items_at(world_tile)
	if not bool(info.get("available", false)):
		return -1
	var total: int = 0
	for stack in (info.get("items", []) as Array):
		if str((stack as Dictionary).get("item_type_id", "")) == item_type_id:
			total += int((stack as Dictionary).get("count", 0))
	return total


## The live ColonyState. Exposed for verification drivers that need a pure-data
## call (deliver_material and friends) without going through a colonist.
func colony_object() -> Object:
	return colony


func work_priority_of(colonist_id: String, job: String) -> int:
	if work_settings == null:
		return 0
	return int(work_settings.call("job_priority", colonist_id, job))


## True when a blueprint has every item of its bill.
func is_building_supplied(building_id: String) -> bool:
	if colony == null:
		return false
	return bool(colony.call("is_supplied", building_id))


## One line per unfinished site for the HUD and the driver: what it still needs
## and how far the construction has come. Sorted by building id, never by hash.
func haul_report() -> Dictionary:
	var rows: Array = []
	var delivered_total: int = 0
	if colony != null:
		for building_id in building_ids():
			var id: String = str(building_id)
			if bool(colony.call("is_complete", id)):
				continue
			var bill: Dictionary = colony.call("build_materials", id)
			var have: Dictionary = colony.call("delivered_of", id)
			var need: Dictionary = colony.call("missing_materials", id)
			var delivered: int = 0
			for key in have.keys():
				delivered += int(have[key])
			delivered_total += delivered
			rows.append({
				"id": id,
				"type": str((colony.call("get_building", id) as Dictionary).get("type", "")),
				"bill": bill,
				"delivered": have,
				"missing": need,
				"supplied": need.is_empty(),
				"construction": float(colony.call("construction_fraction", id)),
			})
	return {"rows": rows, "delivered_total": delivered_total}


## MVP-05-A: read-only storage rows for HUD and tests. Capacity is the central
## prototype value from BuildingTypes; free is derived from the authoritative
## ledger, never from a runtime claim.
func storage_report(only_id: String = "") -> Array:
	var out: Array = []
	if colony == null or not colony.has_method("storage_ids"):
		return out
	for id_v in ([only_id] if only_id != "" else (colony.call("storage_ids") as Array)):
		var id: String = str(id_v)
		if not bool(colony.call("is_storage_building", id)):
			continue
		var stored: Dictionary = colony.call("storage_of", id)
		var total: int = 0
		for item_id in stored.keys():
			total += int(stored[item_id])
		out.append({
			"id": id,
			"type": str((colony.call("get_building", id) as Dictionary).get("type", "")),
			"items": stored,
			"stored": total,
			"capacity": int(colony.call("storage_capacity", id)),
			"free": maxi(0, int(colony.call("storage_remaining", id))),
			"complete": bool(colony.call("is_complete", id)),
		})
	return out


## Carried amount for one stable id. Accessor rather than a raw ledger read, so a
## caller cannot accidentally depend on the ledger's internal shape.
func carried_count_of(colonist_id: String) -> int:
	if colony == null:
		return 0
	return int(colony.call("carried_count", colonist_id))


func cargo_id_of_holder(colonist_id: String) -> String:
	if colony == null:
		return ""
	return str(colony.call("cargo_id_of", colonist_id))


## The colonist node behind a stable id, for verification drivers that need the
## display badge rather than the ledger.
func colonist_node(index: int) -> Node:
	if index < 0 or index >= _colonists.size():
		return null
	return _colonists[index] as Node


## Uproot a patch. No item is produced: unlike a harvest, uprooting destroys the
## plant without yielding its generic material.
func clear_plant(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("clear_plant"):
		return {"ok": false, "reason": "no streamer"}
	return _streamer.call("clear_plant", world_tile, simulation_time())


## Corrupt a square area and clear the plants in the same transaction.
func corrupt_tile(world_tile: Vector2i, radius: int = 0) -> Dictionary:
	if _streamer == null or not _streamer.has_method("corrupt_area"):
		return {"ok": false, "reason": "no streamer"}
	return _streamer.call("corrupt_area", world_tile, radius, simulation_time())


func ecology_report() -> Dictionary:
	var stats: Dictionary = {}
	if _streamer != null and _streamer.has_method("ecology_stats"):
		stats = _streamer.call("ecology_stats")
	stats["last_tick"] = _ecology_last_stats.duplicate()
	stats["world_time"] = simulation_time()
	stats["timing"] = "player" if not _load_failed else "blocked"
	return stats


func rendered_plant_kind(world_tile: Vector2i) -> String:
	if _plant_view == null or not _plant_view.has_method("rendered_plant_atlas"):
		return "unknown"
	var atlas: int = int(_plant_view.call("rendered_plant_atlas", world_tile))
	return str(_plant_view.call("plant_kind", atlas))


func plant_view_stats() -> Dictionary:
	if _plant_view == null or not _plant_view.has_method("ops_since_start"):
		return {}
	return _plant_view.call("ops_since_start")


## True when the plant overlay has received this chunk's live data (which happens
## one per-frame budget step after the chunk enters the active set). Tests wait on
## this before asserting what is painted.
## True when the fauna overlay has received this chunk's live data. Tests wait on
## this before asserting what is painted.
func fauna_view_has_chunk(chunk: Vector2i) -> bool:
	if _fauna_view == null or not _fauna_view.has_method("has_chunk"):
		return true
	return bool(_fauna_view.call("has_chunk", chunk))


func rendered_fauna_kind(world_tile: Vector2i) -> String:
	if _fauna_view == null or not _fauna_view.has_method("rendered_fauna_atlas"):
		return "unknown"
	var atlas: int = int(_fauna_view.call("rendered_fauna_atlas", world_tile))
	return str(_fauna_view.call("fauna_kind", atlas))


func fauna_view_stats() -> Dictionary:
	if _fauna_view == null or not _fauna_view.has_method("ops_since_start"):
		return {}
	return _fauna_view.call("ops_since_start")


## Test-only: the persisted fog memory the view is allowed to draw from.
func remembered_fauna(world_tile: Vector2i) -> Dictionary:
	return fog.state.call("get_remembered_fauna", world_tile)


func fog_state_at(world_tile: Vector2i) -> int:
	return int(fog.state.call("get_state", world_tile))


func plant_view_has_chunk(chunk: Vector2i) -> bool:
	if _plant_view == null or not _plant_view.has_method("has_chunk"):
		return true
	return bool(_plant_view.call("has_chunk", chunk))


## Test-only: count plants / mature plants / corrupted cells inside a world-tile
## rectangle, over ACTIVE chunks only. Bounded by the rectangle, so evidence can
## ask about a small area without scanning the world.
func debug_plant_counts(min_tile: Vector2i, max_tile: Vector2i) -> Dictionary:
	var plants: int = 0
	var mature: int = 0
	var corrupted: int = 0
	var unknown: int = 0
	for y in range(min_tile.y, max_tile.y + 1):
		for x in range(min_tile.x, max_tile.x + 1):
			var info: Dictionary = plant_info(Vector2i(x, y))
			if not bool(info.get("available", false)):
				unknown += 1
				continue
			if bool(info.get("corrupted", false)):
				corrupted += 1
			if int(info.get("species", 0)) != 0:
				plants += 1
			if bool(info.get("mature", false)):
				mature += 1
	return {
		"plants": plants,
		"mature": mature,
		"corrupted": corrupted,
		"unknown_chunks": unknown,
	}


## Test-only: repaint one plant cell after the driver wrote the chunk directly.
func debug_refresh_plant_tile(world_tile: Vector2i) -> void:
	if _streamer != null and _streamer.has_method("refresh_plant_tile"):
		_streamer.call("refresh_plant_tile", world_tile)


## Test-only injection used to build a fixture without depending on the baseline
## distribution. Gameplay never calls this; the real writes go through harvest,
## clear and corrupt.
func debug_set_plant(world_tile: Vector2i, species: int, biomass: float, roots: bool = true) -> bool:
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return false
	var local: Vector2i = ChunkCoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * ChunkCoordsScript.CHUNK_SIZE + local.x
	data.plant_type[idx] = species
	data.plant_biomass[idx] = biomass
	data.plant_flags[idx] = 1 if roots else 0
	data.plant_updated[idx] = simulation_time()
	data.set("modified", true)
	data.set("ecology_dirty", true)
	if _streamer != null and _streamer.has_method("refresh_plant_tile"):
		_streamer.call("refresh_plant_tile", world_tile)
	return true


## Test-only: advance the simulation clock in one deterministic step and run one
## ecology tick, exactly the way the real loop does it (same service, same rules).
## `all_chunks` runs the pass over every active chunk instead of the round-robin
## budget, so a check can observe one specific chunk immediately; the shipped
## loop keeps its two-chunks-per-tick bound.
func debug_advance_ecology(seconds: float, all_chunks: bool = true) -> Dictionary:
	if simulation_clock == null or _streamer == null or not _streamer.has_method("update_ecology"):
		return {"ok": false}
	if seconds > 0.0:
		simulation_clock.call("advance", seconds)
	_ecology_timer = 0.0
	if all_chunks and _streamer.has_method("update_ecology_all"):
		_ecology_last_stats = _streamer.call("update_ecology_all", simulation_time())
	else:
		_ecology_last_stats = _streamer.call("update_ecology", simulation_time())
	return {"ok": true, "world_time": simulation_time(), "stats": _ecology_last_stats.duplicate()}


## --- Issue #82 wild fauna debug/query API --------------------------------

## Live animal report for one world tile, read through the same path the view
## uses. `available=false` means the chunk is not active, which is different from
## "no animal here".
func fauna_info(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("fauna_tile"):
		return {"available": false}
	# `available` means "this world can answer for the cell right now". An
	# unloaded chunk cannot -- reporting it as an empty cell would tell the fog
	# layer that a hidden area is empty, which is exactly the leak the boundary
	# rule forbids.
	var probe: Dictionary = _streamer.call("fauna_tile", world_tile)
	if not bool(probe.get("available", false)):
		return {"available": false, "present": false, "tile": world_tile}
	var animal: Dictionary = probe.get("animal", {}) as Dictionary
	if animal.is_empty():
		return {"available": true, "present": false, "tile": world_tile}
	var out: Dictionary = animal.duplicate()
	out["available"] = true
	out["present"] = true
	out["tile"] = world_tile
	out["mature"] = FaunaEcologyScript.is_mature(animal)
	out["name"] = FaunaTypesScript.name_for(int(animal.get("species", 0)))
	return out


## Every animal this world currently holds inside resident chunks, ordered by
## stable id. Tests use it to check "a population exists / an id survived a
## reload"; gameplay never enumerates the whole herd.
func fauna_population() -> Array:
	var out: Array = []
	if _streamer == null or not _streamer.has_method("active_chunk_keys"):
		# Fall back to the streamer's own query, which is bounded by radius.
		return out
	for key_v in (_streamer.call("active_chunk_keys") as Array):
		var parts: PackedStringArray = str(key_v).split(",")
		if parts.size() != 2:
			continue
		var data: Object = chunk_data(Vector2i(int(parts[0]), int(parts[1])))
		if data == null:
			continue
		for animal_v in (data.get("fauna_animals") as Array):
			out.append((animal_v as Dictionary).duplicate())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("id", "")) < str(b.get("id", "")))
	return out


## One individual by stable id, across the resident chunks. Used by evidence to
## follow a specific animal after it moved; gameplay never enumerates by id.
func fauna_lookup(id: String) -> Dictionary:
	if _streamer == null or not _streamer.has_method("active_chunk_keys"):
		return {}
	for key_v in (_streamer.call("active_chunk_keys") as Array):
		var parts: PackedStringArray = str(key_v).split(",")
		if parts.size() != 2:
			continue
		var data: Object = chunk_data(Vector2i(int(parts[0]), int(parts[1])))
		if data == null:
			continue
		for animal_v in (data.get("fauna_animals") as Array):
			var animal: Dictionary = animal_v as Dictionary
			if str(animal.get("id", "")) == id:
				var out: Dictionary = animal.duplicate()
				out["mature"] = FaunaEcologyScript.is_mature(animal)
				return out
	return {}


func fauna_stats() -> Dictionary:
	var out: Dictionary = _fauna_last_stats.duplicate()
	if _streamer != null and _streamer.has_method("fauna_stats"):
		out = (_streamer.call("fauna_stats") as Dictionary).duplicate()
	out["controller_stats"] = _fauna_last_stats.duplicate()
	out["overlay_attached"] = _fauna_view != null
	out["paused"] = simulation_clock != null and bool(simulation_clock.call("is_paused"))
	return out


## Test-only: advance the clock one deterministic step and run one fauna pass.
## `all_chunks` runs every active chunk instead of the round-robin budget, exactly
## like debug_advance_ecology().
func debug_advance_fauna(seconds: float, all_chunks: bool = true) -> Dictionary:
	if simulation_clock == null or _streamer == null or not _streamer.has_method("update_fauna"):
		return {"ok": false}
	var remaining: float = maxf(0.0, seconds)
	var combined: Dictionary = {}
	var pass_count: int = 0
	# Test-only chronological driver; the production scheduler retains its own
	# frame/chunk budgets. Advance in the same ten-second ecological slices fauna
	# consumes, with plant/tree ecology first and fauna second at each exact time.
	# Never advance all plants to the final time before replaying earlier fauna.
	# world time. Advancing all plants to the final time first would create an
	# artificial future projection for earlier fauna slices and force history
	# views to reconstruct debug-only plant fixtures that are not world events.
	while pass_count == 0 or remaining > 0.0001:
		var requested_step: float = minf(FaunaEcologyScript.SLICE_SECONDS, remaining)
		if requested_step > 0.0:
			var advanced: float = float(simulation_clock.call("advance", requested_step))
			if advanced <= 0.0:
				break
			remaining = maxf(0.0, remaining - advanced)
		# The shared clock is authoritative; plant/tree ecology must observe this
		# exact time before fauna reads its food.
		if _streamer.has_method("update_ecology_all"):
			_ecology_timer = 0.0
			_ecology_last_stats = _streamer.call("update_ecology_all", simulation_time())
		_fauna_timer = 0.0
		var pass_stats: Dictionary
		if all_chunks and _streamer.has_method("update_fauna_all"):
			pass_stats = _streamer.call("update_fauna_all", simulation_time())
		else:
			pass_stats = _streamer.call("update_fauna", simulation_time())
		if combined.is_empty():
			combined = pass_stats.duplicate(true)
		else:
			for field in ["slices", "fed", "biomass_eaten", "born", "died",
					"moved", "paired", "aborted", "transfers", "capped"]:
				if pass_stats.has(field):
					combined[field] = combined.get(field, 0) + pass_stats[field]
			for field in ["chunks", "backlog", "active_chunks", "animals", "all_chunks"]:
				if pass_stats.has(field):
					combined[field] = pass_stats[field]
			combined["history_budget_deferred"] = int(pass_stats.get("history_budget_deferred", 0))
		pass_count += 1
		if requested_step <= 0.0:
			break
	combined["simulation_passes"] = pass_count
	_fauna_last_stats = combined
	return {"ok": true, "world_time": simulation_time(), "stats": _fauna_last_stats.duplicate()}


## Test-only: advance exactly one fauna owner chunk while keeping the shared
## plant/tree clock chronological. This uses the same production chunk tick but
## prevents unrelated neighbouring herds from creating inbound wait edges that
## hold an isolated breeding/starvation fixture.
func _debug_clear_fauna_wait_edges_for_key(chunk_key: String) -> void:
	var waiters: Dictionary = _streamer.get("_fauna_inbound_waiters") as Dictionary
	waiters.erase(chunk_key)
	for destination_key_v in waiters.keys().duplicate():
		var destination_key: String = str(destination_key_v)
		var links: Dictionary = waiters.get(destination_key, {}) as Dictionary
		links.erase(chunk_key)
		if links.is_empty():
			waiters.erase(destination_key)


func debug_advance_fauna_chunk(seconds: float, world_tile: Vector2i) -> Dictionary:
	if simulation_clock == null or _streamer == null:
		return {"ok": false}
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return {"ok": false}
	var key: String = ChunkCoordsScript.chunk_key(data.coord)
	_debug_clear_fauna_wait_edges_for_key(key)
	var remaining: float = maxf(0.0, seconds)
	var pass_count: int = 0
	var stats: Dictionary = _streamer.call("_empty_fauna_stats", 1)
	while pass_count == 0 or remaining > 0.0001:
		var requested_step: float = minf(FaunaEcologyScript.SLICE_SECONDS, remaining)
		if requested_step > 0.0:
			var advanced: float = float(simulation_clock.call("advance", requested_step))
			if advanced <= 0.0:
				break
			remaining = maxf(0.0, remaining - advanced)
		if _streamer.has_method("update_ecology_all"):
			_ecology_timer = 0.0
			_ecology_last_stats = _streamer.call("update_ecology_all", simulation_time())
		_fauna_timer = 0.0
		_debug_clear_fauna_wait_edges_for_key(key)
		var terrain_cache: Dictionary = _streamer.get("_fauna_terrain_cache") as Dictionary
		terrain_cache.clear()
		_streamer.call("_tick_fauna_chunk", data, simulation_time(), stats)
		pass_count += 1
		if requested_step <= 0.0:
			break

	# Historical plant views also catch up under a per-tick slice budget. The
	# isolated driver may call the same production chunk tick repeatedly at the
	# same world time to drain that bounded replay before asserting animal state.
	var settle_passes: int = 0
	var target_time: float = simulation_time()
	while float(data.get("fauna_next_update")) + FaunaEcologyScript.SLICE_SECONDS \
			<= target_time + 0.0001 and settle_passes < 64:
		var cursor_before: float = float(data.get("fauna_next_update"))
		var deferred_before: int = int(stats.get("history_budget_deferred", 0))
		_debug_clear_fauna_wait_edges_for_key(key)
		var terrain_cache: Dictionary = _streamer.get("_fauna_terrain_cache") as Dictionary
		terrain_cache.clear()
		_streamer.call("_tick_fauna_chunk", data, target_time, stats)
		settle_passes += 1
		var cursor_after: float = float(data.get("fauna_next_update"))
		var deferred_after: int = int(stats.get("history_budget_deferred", 0))
		if cursor_after <= cursor_before + 0.0001 and deferred_after <= deferred_before:
			break
	stats["simulation_passes"] = pass_count
	stats["history_settle_passes"] = settle_passes
	_fauna_last_stats = stats
	return {"ok": true, "world_time": simulation_time(), "stats": stats.duplicate(true)}


## Test-only: empty one chunk's fauna record without touching its plants, so a
## check can build an exact population. Gameplay never calls this; the real
## removal paths are starvation and predation (the latter is out of scope here).
func debug_clear_fauna(world_tile: Vector2i) -> bool:
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return false
	data.call("fauna_clear")
	data.set("ecology_dirty", true)
	if _streamer != null and _streamer.has_method("refresh_fauna_tile"):
		_streamer.call("refresh_fauna_tile", world_tile)
	return true


## Test-only: force the fauna cursor of a chunk. `-1` means "never simulated", any
## non-negative value means "this chunk has been simulated and this is where its
## clock stands" -- which is exactly the fact that must survive a reload.
func debug_set_fauna_cursor(world_tile: Vector2i, value: float) -> bool:
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return false
	data.set("fauna_next_update", value)
	data.set("ecology_dirty", true)
	return true


## Test-only: place an individual with a chosen identity in a live chunk. Gameplay
## never calls this; a check uses it to build an exact cross-chunk or breeding
## fixture without depending on the baseline distribution.
func debug_set_animal(world_tile: Vector2i, id: String, species: int, sex: int,
		age: float = 1000.0, hunger: float = 0.0, condition: float = 1.0) -> bool:
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return false
	if not FaunaEcologyScript.is_valid_id(id):
		return false
	if bool(data.call("fauna_has_id", id)):
		return false
	if int(data.call("fauna_count")) >= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK:
		return false
	data.call("fauna_append", {
		"id": id, "species": species, "sex": sex, "age": age,
		"pos": [world_tile.x, world_tile.y], "hunger": hunger,
		"condition": condition, "phase": FaunaTypesScript.PHASE_IDLE,
		"breed_started": 0.0, "partner": "", "cooldown_until": 0.0,
		"updated": simulation_time(),
	})
	data.set("ecology_dirty", true)
	if data.get("fauna_next_update") < 0.0:
		data.set("fauna_next_update", simulation_time())
	if _streamer != null and _streamer.has_method("refresh_fauna_tile"):
		_streamer.call("refresh_fauna_tile", world_tile)
	return true


## Test-only: remove one individual by stable id, both from its record and from a
## partner's record. Used to build "the population died out" fixtures; the real
## removal path in gameplay is starvation inside the ecological slice.
func debug_remove_animal(id: String) -> bool:
	for animal in fauna_population():
		if str(animal.get("id", "")) != id:
			continue
		var pos: Array = animal.get("pos", [])
		if pos.size() != 2:
			return false
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(tile))
		if data == null:
			return false
		var kept: Array[Dictionary] = []
		var partner_id: String = str(animal.get("partner", ""))
		for animal_v in (data.get("fauna_animals") as Array):
			var other: Dictionary = animal_v as Dictionary
			if str(other.get("id", "")) == id:
				continue
			if partner_id != "" and str(other.get("id", "")) == partner_id:
				other["phase"] = FaunaTypesScript.PHASE_IDLE
				other["breed_started"] = 0.0
				other["partner"] = ""
			kept.append(other)
		data.call("fauna_set", kept)
		data.set("ecology_dirty", true)
		if _streamer != null and _streamer.has_method("refresh_fauna_tile"):
			_streamer.call("refresh_fauna_tile", tile)
		return true
	return false


## Test-only: clear the biome's plant biomass inside a rectangle, so a check can
## observe starvation without waiting for a real depletion. This goes through the
## real plant channel -- there is no second food stock.
func debug_strip_plants(min_tile: Vector2i, max_tile: Vector2i) -> int:
	var cleared: int = 0
	for y in range(min_tile.y, max_tile.y + 1):
		for x in range(min_tile.x, max_tile.x + 1):
			var tile := Vector2i(x, y)
			var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(tile))
			if data == null:
				continue
			var local: Vector2i = ChunkCoordsScript.world_to_local_tile(tile)
			var idx: int = local.y * ChunkCoordsScript.CHUNK_SIZE + local.x
			if int(data.plant_type[idx]) == PlantTypesScript.NONE:
				continue
			data.plant_type[idx] = PlantTypesScript.NONE
			data.plant_biomass[idx] = 0.0
			data.plant_flags[idx] = 0
			data.plant_updated[idx] = simulation_time()
			data.set("ecology_dirty", true)
			cleared += 1
			if _streamer != null and _streamer.has_method("refresh_plant_tile"):
				_streamer.call("refresh_plant_tile", tile)
	return cleared


## Test-only: first cell inside the rectangle that holds an animal, optionally
## filtered by species/sex. Mirrors debug_find_tree().
func debug_find_animal(min_tile: Vector2i, max_tile: Vector2i, sex: int = -1) -> Dictionary:
	for y in range(min_tile.y, max_tile.y + 1):
		for x in range(min_tile.x, max_tile.x + 1):
			var tile := Vector2i(x, y)
			var info: Dictionary = fauna_info(tile)
			if not bool(info.get("available", false)) or not bool(info.get("present", false)):
				continue
			if sex >= 0 and int(info.get("sex", -1)) != sex:
				continue
			var out: Dictionary = info.duplicate()
			out["found"] = true
			out["tile"] = tile
			return out
	return {"found": false, "tile": Vector2i.ZERO}


## Test-only: first cell inside the rectangle whose plant is mature and not
## corrupted. Animals need a real food source to breed.
func debug_find_food(min_tile: Vector2i, max_tile: Vector2i) -> Dictionary:
	for y in range(min_tile.y, max_tile.y + 1):
		for x in range(min_tile.x, max_tile.x + 1):
			var tile := Vector2i(x, y)
			var info: Dictionary = plant_info(tile)
			if not bool(info.get("available", false)):
				continue
			if int(info.get("species", 0)) == 0 or bool(info.get("corrupted", false)):
				continue
			if float(info.get("biomass", 0.0)) < 1.0:
				continue
			var out: Dictionary = info.duplicate()
			out["found"] = true
			out["tile"] = tile
			return out
	return {"found": false, "tile": Vector2i.ZERO}


## --- Issue #82 wild fauna debug/query API end ----------------------------


## Test-only: the live ChunkData of a tile's chunk, or null when it is not active.
func debug_ecology_chunk(world_tile: Vector2i) -> Object:
	return chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))


## Test-only: what the fauna movement gate sees on one world tile (terrain,
## residency, room, plant). Used to explain a refused border crossing.
func debug_fauna_probe(world_tile: Vector2i) -> Dictionary:
	if _streamer == null or not _streamer.has_method("fauna_probe"):
		return {}
	return _streamer.call("fauna_probe", world_tile)



## Test-only: run the bounded ecological catch-up until nothing is owed at the
## current world time. Shipped gameplay never blocks on this; the helper exists so
## a check can observe "the world caught up from the origin" deterministically.
func debug_ecology_drain(seconds: float = 0.0, max_rounds: int = 4096) -> Dictionary:
	if _streamer == null or not _streamer.has_method("drain_ecology_at"):
		return {"ok": false}
	if seconds > 0.0 and simulation_clock != null:
		simulation_clock.call("advance", seconds)
	_ecology_timer = 0.0
	var result: Dictionary = _streamer.call("drain_ecology_at", simulation_time(), max_rounds)
	result["ok"] = true
	result["world_time"] = simulation_time()
	return result


## Test-only: drain the TREE catch-up until no chunk still owes a dispersal
## slice. Kept separate from debug_ecology_drain() because the two layers have
## independent budgets and backlogs: the plant layer being caught up says nothing
## about a tree replay that is still walking through its own history.
func debug_tree_drain(seconds: float = 0.0, max_rounds: int = 4096) -> Dictionary:
	if _streamer == null or not _streamer.has_method("drain_trees_at"):
		return {"ok": false}
	if seconds > 0.0 and simulation_clock != null:
		simulation_clock.call("advance", seconds)
	_ecology_timer = 0.0
	var result: Dictionary = _streamer.call("drain_trees_at", simulation_time(), max_rounds)
	result["ok"] = true
	result["world_time"] = simulation_time()
	return result


## Test-only: first cell inside the rectangle whose plant matches `wanted`.
## `wanted = "young"` finds a plant below its maturity threshold, which is how a
## dispersal seedling is identified without exposing the dispersal internals.
func debug_find_plant(min_tile: Vector2i, max_tile: Vector2i, wanted: String = "any") -> Dictionary:
	for y in range(min_tile.y, max_tile.y + 1):
		for x in range(min_tile.x, max_tile.x + 1):
			var info: Dictionary = plant_info(Vector2i(x, y))
			if not bool(info.get("available", false)):
				continue
			if int(info.get("species", 0)) == 0:
				continue
			var mature: bool = bool(info.get("mature", false))
			if wanted == "young" and mature:
				continue
			if wanted == "mature" and not mature:
				continue
			var out: Dictionary = info.duplicate()
			out["found"] = true
			out["tile"] = Vector2i(x, y)
			return out
	return {"found": false, "tile": Vector2i.ZERO}


## Test-only: first mature tree inside the rectangle. Uses the same read path
## gameplay uses, so a "found" result also proves the chunk is active.
func debug_find_tree(min_tile: Vector2i, max_tile: Vector2i) -> Dictionary:
	for y in range(min_tile.y, max_tile.y + 1):
		for x in range(min_tile.x, max_tile.x + 1):
			var tile := Vector2i(x, y)
			var info: Dictionary = tree_info(tile)
			if bool(info.get("available", false)) and bool(info.get("mature", false)) \
					and not bool(info.get("corrupted", false)):
				var out: Dictionary = info.duplicate()
				out["found"] = true
				out["tile"] = tile
				return out
	return {"found": false, "tile": Vector2i.ZERO}


## Test-only: place a tree with a chosen id/growth in a live chunk. Never used
## by gameplay; it lets a check build an exact cross-chunk/atomicity fixture.
func debug_set_tree(world_tile: Vector2i, tree_id: int, growth: int, roots: bool = true) -> bool:
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return false
	var local: Vector2i = ChunkCoordsScript.world_to_local_tile(world_tile)
	var idx: int = _cell_index_of(data, local)
	if tree_id == 0 or growth <= 0:
		data.tree_id[idx] = 0
		data.tree_growth[idx] = 0
		data.tree_roots[idx] = 0
		data.tree_updated[idx] = 0.0
	else:
		data.tree_id[idx] = tree_id
		data.tree_growth[idx] = growth
		data.tree_roots[idx] = 1 if roots else 0
		data.tree_updated[idx] = simulation_time()
	data.ecology_dirty = true
	_streamer.call("refresh_tree_tile", world_tile)
	return true


func _cell_index_of(data: Object, local: Vector2i) -> int:
	return local.y * ChunkCoordsScript.CHUNK_SIZE + local.x


## Test-only: raw streamer candidate list, before the fog gate.
func debug_active_tree_tiles() -> Array:
	if _streamer == null or not _streamer.has_method("active_tree_tiles"):
		return []
	return _streamer.call("active_tree_tiles", 4096)


## Test-only: mature trees that are currently visible, in sorted world order.
func tree_candidates_for_test() -> Array:
	var out: Array = []
	if _streamer == null or fog == null or not _streamer.has_method("active_tree_tiles"):
		return out
	for tile_v in _streamer.call("active_tree_tiles", 256):
		var tile: Vector2i = tile_v as Vector2i
		if int(fog.state.call("get_state", tile)) == ExplorationScript.VISIBLE:
			out.append(tile)
	return out


## Read-only view of the persisted plant memory channel (ExplorationState).
func plant_memory_stats() -> Dictionary:
	if fog == null:
		return {}
	var state: Object = fog.state
	return {
		"explored_cells": int(state.call("cell_count")),
		"remembered_plant_cells": int(state.call("remembered_plant_cells")) if state.has_method("remembered_plant_cells") else 0,
		"version": int(ExplorationScript.STATE_VERSION),
	}


## Test/UI view of path following. Does not expose terrain data beyond the
## path tiles; fog rendering remains the only place terrain is drawn.
func colonist_navigation_state(index: int) -> Dictionary:
	if index < 0 or index >= _colonists.size():
		return {}
	var c: Object = _colonists[index] as Object
	return {
		"has_move_target": bool(c.get("has_move_target")),
		"move_target": c.get("move_target"),
		"path_active": bool(c.get("path_active")),
		"path_index": int(c.get("path_index")),
		"path_length": (c.get("path_tiles") as Array).size(),
		# The colonist's own route: already walked or about to be walked, so this
		# is not a fog leak (it never exposes terrain the colony cannot see).
		"path_tiles": (c.get("path_tiles") as Array).duplicate(),
		"path_goal_tile": c.get("path_goal_tile"),
		"path_failure": str(c.get("path_failure")),
		"path_replans": int(c.get("path_replans")),
		"tile": c.call("world_tile"),
	}


## Test-only: plant a modified chunk into the live save session without
## loading it into the view. Proves navigation prefers persisted world changes
## over regenerated terrain.
func debug_stage_terrain(world_tile: Vector2i, terrain_id: int) -> bool:
	if _session == null or terrain_id < 0 or terrain_id > 255:
		return false
	var chunk: Vector2i = ChunkCoordsScript.world_to_chunk(world_tile)
	var key: String = ChunkCoordsScript.chunk_key(chunk)
	var data: Object = null
	if _session.has_method("has_modified_chunk") and bool(_session.call("has_modified_chunk", key)):
		data = _session.call("load_modified_chunk", key)
	if data == null:
		data = ChunkGeneratorScript.generate(chunk, ChunkCoordsScript.SEED)
	if data == null or not bool(data.call("set_tile", ChunkCoordsScript.world_to_local_tile(world_tile), terrain_id)):
		return false
	data.set("modified", true)
	var staged: bool = bool(_session.call("save_modified_chunk", data))
	if staged and walkability != null:
		walkability.call("invalidate")
	return staged


func last_navigation() -> Dictionary:
	return last_navigation_result.duplicate(true)


func colonist_work_state(index: int) -> Dictionary:
	if index < 0 or index >= _colonists.size():
		return {}
	var colonist = _colonists[index]
	return {
		"has_target": bool(colonist.get("has_work_target")),
		"working": bool(colonist.call("is_working")),
		"resting": bool(colonist.get("is_resting")),
		"tile": colonist.get("work_tile"),
		# `progress` stays as the historical 0..1 fraction for existing tests.
		# The seconds-based fields let the clock driver prove that an unfinished
		# cycle (0 < seconds < period) really is frozen by a pause.
		"progress": float(colonist.call("work_progress_fraction")),
		"progress_seconds": float(colonist.get("work_progress")),
		"period_seconds": float(colonist.get("work_period")),
		"work_kind": str(colonist.get("work_kind")),
		"has_move_target": bool(colonist.get("has_move_target")),
		"move_target": colonist.get("move_target"),
	}


## Read-only food state for the HUD/test drivers. No hidden fallback is created
## here: an unrecorded colonist reports the documented new-colonist default.
func health_state(colonist_id: String) -> Dictionary:
	var value: float = 100.0
	if colony != null and colony.has_method("health_value"):
		value = float(colony.call("health_value", colonist_id))
	var node: Object = _colonist_by_id(colonist_id)
	return {
		"id": colonist_id,
		"health": value,
		"alive": value > 0.0,
		"downed": bool(node.get("downed")) if node != null else false,
		"incapacitated": bool(node.get("incapacitated")) if node != null else value <= 0.0,
	}


func food_state(colonist_id: String) -> Dictionary:
	var value: float = FoodConfigScript.INITIAL_FOOD
	if colony != null and colony.has_method("food_value"):
		value = float(colony.call("food_value", colonist_id))
	var node: Object = _colonist_by_id(colonist_id)
	return {
		"id": colonist_id,
		"food": value,
		"seeking": value <= FoodConfigScript.SEEK_THRESHOLD,
		"work_kind": str(node.get("work_kind")) if node != null else "",
		"target": _food_targets.get(colonist_id, {}),
		"reason": str(_work_notes.get(colonist_id, "")),
	}


func food_report() -> Array:
	var out: Array = []
	for id in _stable_ids():
		out.append(food_state(str(id)))
	return out


func debug_set_food(colonist_id: String, value: float) -> bool:
	if colony == null or not colony.has_method("set_food_value"):
		return false
	colony.call("ensure_food_values", [colonist_id])
	return bool(colony.call("set_food_value", colonist_id, value))


## Read-only energy state for the HUD/test drivers. Like food_state(), an
## unrecorded colonist reports the documented new-colonist default instead of
## inventing a ledger entry.
func energy_state(colonist_id: String) -> Dictionary:
	var value: float = RestConfigScript.INITIAL_ENERGY
	if colony != null and colony.has_method("energy_value"):
		value = float(colony.call("energy_value", colonist_id))
	var node: Object = _colonist_by_id(colonist_id)
	return {
		"id": colonist_id,
		"energy": value,
		"resting": bool(node.get("is_resting")) if node != null else false,
		"in_bed": _bed_resting_ids().has(colonist_id) if colony != null else false,
		"needs_rest": value <= RestConfigScript.REST_START_THRESHOLD,
		"work_kind": str(node.get("work_kind")) if node != null else "",
		"reason": str(_work_notes.get(colonist_id, "")),
	}


func energy_report() -> Array:
	var out: Array = []
	for id in _stable_ids():
		out.append(energy_state(str(id)))
	return out


func debug_set_energy(colonist_id: String, value: float) -> bool:
	if colony == null or not colony.has_method("set_energy_value"):
		return false
	colony.call("ensure_energy_values", [colonist_id])
	return bool(colony.call("set_energy_value", colonist_id, value))


func set_colonist_work_period(index: int, seconds: float) -> void:
	if index < 0 or index >= _colonists.size():
		return
	(_colonists[index] as Object).call("set_work_period", seconds)


## Test-only injection used to prove that a hidden tile's remembered values are
## NOT refreshed from the live chunk. Gameplay never calls this.
func debug_set_surface_ore(world_tile: Vector2i, ore_id: int, remaining: int) -> bool:
	var data: Object = chunk_data(ChunkCoordsScript.world_to_chunk(world_tile))
	if data == null:
		return false
	var local: Vector2i = ChunkCoordsScript.world_to_local_tile(world_tile)
	if not bool(data.call("set_surface_ore", local, ore_id, remaining)):
		return false
	if _streamer != null and _streamer.has_method("refresh_ore_tile"):
		_streamer.call("refresh_ore_tile", world_tile)
	return true


## --- MVP-02C-A test helpers ------------------------------------------------

func colony_present() -> bool:
	return colony != null


## Test helper: how many buildings the view painted on its last redraw.
func drawn_building_count() -> int:
	if _building_view == null:
		return -1
	return int(_building_view.get("drawn_buildings"))


## Test helper: force one extra repaint without touching colony state, so a test can
## prove the draw counters describe the current frame instead of its history.
func queue_building_redraw() -> void:
	if _building_view != null:
		_building_view.call("redraw_all")


func building_draw_calls() -> int:
	if _building_view == null:
		return -1
	return int(_building_view.get("draw_calls"))


## Origins the building layer painted last, in draw order.
func drawn_building_origins() -> Array:
	if _building_view == null:
		return []
	return _building_view.get("drawn_origins")


## Test helper: how many of the painted buildings used a real sprite texture.
func drawn_building_sprites() -> int:
	if _building_view == null:
		return -1
	return int(_building_view.get("drawn_sprite_buildings"))


## Test helper: sprite paths the building layer used on its last redraw.
func drawn_building_texture_paths() -> Array:
	if _building_view == null:
		return []
	return _building_view.get("drawn_texture_paths")


## True when the scene actually contains a BuildingLayer node (Issue #33: it used
## to be missing from the production scene, so the controller got null).
func has_building_layer() -> bool:
	return _building_view != null


## True when the terrain layer paints the real preproduction atlas.
func terrain_uses_real_art() -> bool:
	if _view == null or not _view.has_method("uses_real_art"):
		return false
	return bool(_view.call("uses_real_art"))


## What the building layer treats as "same picture". Two different slots must never
## produce the same value unless they really would draw the same thing.
func building_view_signature() -> String:
	if _building_view == null or not _building_view.has_method("signature"):
		return ""
	return str(_building_view.call("signature"))


func building_ids() -> Array:
	return colony.call("building_ids") if colony != null else []


func building_count() -> int:
	return int(colony.call("building_count")) if colony != null else -1


func building_record(building_id: String) -> Dictionary:
	return colony.call("get_building", building_id) if colony != null else {}


func building_interact(building_id: String) -> Vector2i:
	if colony == null:
		return Vector2i.ZERO
	return colony.call("building_interact_tile", building_id)


func next_building_id() -> int:
	return int(colony.get("next_building_id")) if colony != null else -1


func colony_modified() -> bool:
	return bool(colony.get("modified")) if colony != null else false


func research_unlocked() -> Array:
	return colony.call("unlocked_ids") if colony != null else []


func research_seconds(tech_id: String) -> float:
	return float(colony.call("progress_of", tech_id)) if colony != null else -1.0


func research_available() -> Array:
	return colony.call("available_research") if colony != null else []


func colonist_work_kind(index: int) -> String:
	if index < 0 or index >= _colonists.size():
		return "?"
	return str((_colonists[index] as Object).get("work_kind"))


func colonist_research_target(index: int) -> Dictionary:
	if index < 0 or index >= _colonists.size():
		return {}
	var c: Object = _colonists[index]
	return {
		"kind": str(c.get("work_kind")),
		"building": str(c.get("work_building_id")),
		"tech": str(c.get("work_tech")),
		"tile": c.get("work_tile"),
		"has_target": bool(c.get("has_work_target")),
		"progress": float(c.call("work_progress_fraction")),
	}


## Test helper: replace the live colony state. Used only to prove that a
## rejected load leaves the previous in-memory state untouched.
func debug_adopt_colony(payload: Dictionary) -> bool:
	if colony == null:
		return false
	# Validate the payload on a throwaway ledger before touching the live one.
	# Handing it straight to the live object would half-adopt a payload this
	# scene must refuse (deserialize succeeds, the holder check then fails), and
	# the "previous state is untouched" assertion would be a lie.
	var probe: Object = ColonyStateScript.new()
	if not bool(probe.call("deserialize", payload)):
		return false
	if _prepare_colony_needs(probe) != "":
		return false
	if not bool(colony.call("deserialize", payload)):
		return false
	if _prepare_colony_needs(colony) != "":
		return false
	_apply_colony_actor_needs()
	return true


## Test helper: credit research without waiting for colonist cycles. The real
## path is still exercised by the cycle assertions; this only shortens the
## prerequisite chain so a test does not have to burn minutes of wall clock.
func debug_credit_research(tech_id: String, seconds: float) -> Dictionary:
	if colony == null:
		return {"ok": false, "completed": false, "error": "colony state unavailable"}
	return colony.call("add_research_seconds", tech_id, seconds)
