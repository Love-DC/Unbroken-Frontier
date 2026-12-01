extends Node2D

## MVP-01 development scene controller.
## Wires ChunkView + ChunkStreamer + FogController + colonists + camera follow.
## No gameplay systems beyond selection/movement/fog (per spec).

const FogControllerScript = preload("res://scripts/world/fog_controller.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")

@export var vision_radius: int = 8
## RimWorld-style control: the camera is independent of the colonists by
## default. F performs a one-shot re-centre; nothing follows continuously
## unless a caller explicitly asks for it.
@export var enable_camera_follow: bool = false
@export var camera_pan_speed: float = 320.0
const CAMERA_ZOOM_MIN: float = 0.5
const CAMERA_ZOOM_MAX: float = 3.0
const CAMERA_ZOOM_STEP: float = 1.15

var fog: Object = null
var _view: Object = null
var _ore_view: Object = null
var _building_view: Node2D = null
var _streamer: Object = null
var _camera: Camera2D = null
var _colonists: Array = []
var _selected: Object = null
var _hud: Object = null
## Mutable camera state. Manual pan/zoom/drag always clears the follow flag.
var _camera_follow: bool = false
var _camera_dragging: bool = false
var _camera_drag_last: Vector2 = Vector2.ZERO

## Eight-neighbour approach order. Ties keep the first entry, so the chosen
## approach cell is deterministic for a given colonist position.
const APPROACH_ORDER: Array[Vector2i] = [
	Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
	Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1),
]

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
var colony: Object = null

## MVP-03: per-colonist job priorities keyed by stable colonist id. Same
## ownership rule as colony: the save session is swapped on slot changes, so the
## controller keeps the live object.
var work_settings: Object = null

## Auto-mining claims, world-tile key -> colonist index. A tile is never handed
## to two colonists; the claim is dropped as soon as the colonist stops working
## it (manual override, depletion, failure, disable, slot switch).
var _mining_claims: Dictionary = {}
## tile key -> retry-after timestamp in msec. A stale/failed target is skipped
## for a while instead of being re-picked every frame (no thrashing).
var _mining_retry: Dictionary = {}
const MINING_RETRY_MS: int = 5000
const AUTO_SCAN_INTERVAL_FRAMES: int = 10
var _auto_scan_frame: int = 0

## Fail-closed guard. When the requested save slot cannot be loaded, the world is
## NOT started: no chunks are generated, no session is bound and saving is
## refused. Otherwise the scene would build a freshly generated world in memory
## and the first save would overwrite the unreadable-but-still-precious file.
var _load_failed: bool = false
var _load_failed_error: String = ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-vision="):
			vision_radius = int(arg.substr(16))
		elif arg == "--uf-mvp-no-follow":
			enable_camera_follow = false

	_view = get_node_or_null("TileMapLayer")
	_ore_view = get_node_or_null("OreLayer")
	_building_view = get_node_or_null("BuildingLayer") as Node2D
	_streamer = get_node_or_null("ChunkStreamer")
	_camera = get_node_or_null("Camera2D") as Camera2D
	_hud = get_node_or_null("HUD")
	_camera_follow = enable_camera_follow

	var colonist_root: Node = get_node_or_null("Colonists")
	if colonist_root != null:
		for child in colonist_root.get_children():
			if child is Node2D and child.has_method("command_move"):
				_colonists.append(child)

	fog = FogControllerScript.new()
	fog.set_circle_radius(vision_radius)
	fog.configure(_view, _streamer)
	fog.set_colonists(_colonists)
	fog.set_resource_view(_ore_view)
	if _view != null and _view.has_method("set_fog_state"):
		_view.call("set_fog_state", fog.state)
	if _ore_view != null and _ore_view.has_method("set_fog_state"):
		_ore_view.call("set_fog_state", fog.state)
	if _streamer != null and _streamer.has_method("set_ore_view"):
		_streamer.call("set_ore_view", _ore_view)
	for colonist in _colonists:
		if colonist.has_signal("work_cycle_finished"):
			colonist.work_cycle_finished.connect(_on_work_cycle_finished)

	if not _colonists.is_empty():
		select_colonist(0)

	if _hud != null and _hud.has_method("bind"):
		_hud.call("bind", self)

	# Bind the save session before the streamer's first _process(), so the very
	# first chunk generation already sees the session's modified chunks. Doing
	# this later would let already-generated chunks ignore the disk data.
	_bind_initial_session()


## Slot-scoped session bootstrap. `--uf-save-slot=<slot>` selects the slot (the
## dev/test scenes default to "default"); `--uf-autoload-save` additionally
## reads the slot from disk at startup, which is the real game-start path.
func _bind_initial_session() -> void:
	var slot: String = "default"
	var autoload_save: bool = false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-save-slot="):
			slot = str(arg.substr(15))
		elif arg == "--uf-autoload-save":
			autoload_save = true
	_session = WorldSaveScript.new(slot)
	_session_slot = slot
	colony = ColonyStateScript.new()
	work_settings = WorkSettingsScript.new()
	if autoload_save:
		session_autoload_result = _session.call("load_world")
		if not bool(session_autoload_result.get("ok", false)):
			_enter_load_failure(str(session_autoload_result.get("error", "unknown error")))
			return
		# load_world() validates exploration before returning, but validation alone
		# does not restore the live FogController. Apply the persisted memory before
		# the streamer starts loading chunks; otherwise a real process restart starts
		# with only the newly visible area and silently loses the saved fog history.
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
		var saved_work: Variant = session_autoload_result.get("work_settings", null)
		if saved_work == null or not (saved_work is Object):
			_enter_load_failure("validated work settings were not returned by load_world")
			return
		work_settings = saved_work
		_adopt_work_settings()
	if _streamer != null and _streamer.has_method("set_disk_provider"):
		_streamer.call("set_disk_provider", _session)


## Refuse to run a world we could not read. Streaming is stopped so no
## procedurally generated terrain can stand in for the real save, and the session
## is dropped so nothing can stage or commit into that slot by accident.
func _enter_load_failure(error: String) -> void:
	_load_failed = true
	_load_failed_error = error
	_session = null
	_session_slot = ""
	# Drop the colony too: keeping the generated placeholder around would let a
	# later placement mutation look like real state that no file ever held.
	colony = null
	work_settings = null
	_clear_auto_work()
	if _streamer != null:
		if _streamer.has_method("set_disk_provider"):
			_streamer.call("set_disk_provider", null)
		_streamer.set_process(false)
	push_error("[ColonyExploration] world not started, save slot could not be loaded: " + error)


func load_failed() -> bool:
	return _load_failed


func load_failed_error() -> String:
	return _load_failed_error


## True while the controller refuses to write. Checked by save_slot().
func save_blocked() -> bool:
	return _load_failed


## Explicit recovery: the caller has looked at load_failed_error() and decided to
## abandon that save and start a different world. This is the only way out of the
## blocked state; nothing recovers implicitly.
func start_new_world(slot: String) -> bool:
	if slot == "":
		_last_switch_error = "start_new_world: empty slot"
		return false
	_session = WorldSaveScript.new(slot)
	_session_slot = slot
	_load_failed = false
	_load_failed_error = ""
	_last_switch_error = ""
	colony = ColonyStateScript.new()
	work_settings = WorkSettingsScript.new()
	_clear_auto_work()
	for colonist in _colonists:
		(colonist as Object).call("cancel_work")
	if _streamer != null:
		if _streamer.has_method("rebind_disk_provider"):
			_streamer.call("rebind_disk_provider", _session)
		elif _streamer.has_method("set_disk_provider"):
			_streamer.call("set_disk_provider", _session)
		_streamer.set_process(true)
	return true


func _process(delta: float) -> void:
	if fog != null:
		fog.call("refresh_visible")
	_run_auto_mining(delta)
	# Runs after target assignment so a chunk claimed this frame is pinned
	# before the streamer gets a chance to unload it in its own _process().
	_sync_simulation_chunks()
	# Cheap identity hand-off: the view redraws only when its signature changes,
	# so slot switches and loads need no extra plumbing.
	if _building_view != null and _building_view.has_method("set_colony"):
		_building_view.call("set_colony", colony)
	_handle_camera_keys(delta)
	if _camera_follow and _camera != null and _selected != null:
		_camera.global_position = (_selected as Node2D).global_position


## Keep the chunk a colonist stands in and the chunk it is working in loaded for
## as long as the order exists, so work never fails just because the camera
## looked elsewhere. At most two chunks per colonist: the world does not become
## resident, only the tiles that are actually being simulated right now.
func _sync_simulation_chunks() -> void:
	if _streamer == null or not _streamer.has_method("set_simulation_chunks"):
		return
	var desired: Array = []
	for colonist in _colonists:
		var c: Object = colonist
		if not bool(c.get("has_work_target")):
			continue
		desired.append(ChunkCoordsScript.world_to_chunk(c.get("work_tile") as Vector2i))
		desired.append(ChunkCoordsScript.world_to_chunk(c.call("world_tile") as Vector2i))
	_streamer.call("set_simulation_chunks", desired)


## Test/debug view of what the streamer is currently keeping alive.
func simulation_chunk_keys() -> Array:
	if _streamer == null or not _streamer.has_method("simulation_chunk_keys"):
		return []
	return _streamer.call("simulation_chunk_keys")


## WASD / arrows move the camera only. This never writes a colonist position or
## a movement command, so player navigation cannot accidentally control units.
func _handle_camera_keys(delta: float) -> void:
	if _camera == null:
		return
	var pan: Vector2 = Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		pan.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		pan.x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		pan.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		pan.y += 1.0
	if pan == Vector2.ZERO:
		return
	if pan.length() > 1.0:
		pan = pan.normalized()
	pan_camera(pan * camera_pan_speed * delta)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		# Prototype build/research hotkeys (see docs): B place bench, X demolish,
		# R research the next available node at the hovered bench. F re-centres
		# the camera on the selection; Tab toggles the work panel. No hotkey
		# changes a job priority -- that is done by clicking the panel.
		var kb: InputEventKey = event as InputEventKey
		if not kb.pressed or kb.echo:
			return
		var tile: Vector2i = hover_tile()
		match kb.keycode:
			KEY_B:
				place_building(BuildingTypesScript.TYPE_RESEARCH_BENCH, tile)
			KEY_X:
				var hovered: Dictionary = building_at(tile)
				if not hovered.is_empty():
					demolish_building(str(hovered.get("id", "")))
			KEY_R:
				var bench: Dictionary = building_at(tile)
				if not bench.is_empty():
					command_selected_research_next(str(bench.get("id", "")))
			KEY_F:
				focus_selected()
			KEY_TAB:
				if _hud != null and _hud.has_method("toggle_work_panel"):
					_hud.call("toggle_work_panel")
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_camera(CAMERA_ZOOM_STEP if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / CAMERA_ZOOM_STEP, mb.position)
			return
		if not mb.pressed:
			if mb.button_index == MOUSE_BUTTON_MIDDLE:
				_camera_dragging = false
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			select_colonist_nearest(_screen_to_world(mb.position))
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			command_selected_at(_screen_to_world(mb.position))
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_camera_dragging = true
			_camera_drag_last = mb.position
			disable_camera_follow()
		return
	if event is InputEventMouseMotion and _camera_dragging and _camera != null:
		# relative is in screen pixels; divide by zoom to get world units.
		pan_camera(-(event.relative / _camera.zoom))
		_camera_drag_last = event.position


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


## Shared by real right-click input and automated tests.
func command_selected_move(world_pos: Vector2) -> bool:
	if _selected == null:
		return false
	(_selected as Object).call("command_move", world_pos)
	return true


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
	var approach: Vector2i = mine_approach_tile(ore_tile, (_selected as Node2D).global_position)
	(_selected as Object).call("command_mine", ore_tile, ExplorationScript.tile_center_world(approach))
	return true


## Returns "mine", "move" or "none" so the test driver can assert the branch.
func command_selected_at(world_pos: Vector2) -> String:
	if _selected == null:
		return "none"
	var tile: Vector2i = ExplorationScript.world_pos_to_tile(world_pos)
	if is_mineable_ore(tile):
		return "mine" if command_selected_mine(tile) else "none"
	return "move" if command_selected_move(world_pos) else "none"


## --- MVP-03: autonomous surface mining -------------------------------------
##
## The loop reuses command_mine() and the existing cycle handler: it only adds
## target choice and claim bookkeeping. Two rules keep it honest:
##   1. A target may only come from remembered fog data -- never from a live
##      chunk read -- so an undiscovered tile is unreachable by construction.
##   2. A tile is claimed for exactly one colonist until that colonist stops
##      working it, so two workers cannot stand on the same vein.

func _clear_auto_work() -> void:
	_mining_claims.clear()
	_mining_retry.clear()
	for colonist in _colonists:
		var c: Object = colonist
		if bool(c.get("auto_mining")):
			c.call("stop")


func _release_claim(index: int) -> void:
	for key in _mining_claims.keys():
		if int(_mining_claims[key]) == index:
			_mining_claims.erase(key)


## Drop claims whose colonist changed order (manual command, research, load)
## so a stale claim can never block another worker.
func _prune_claims() -> void:
	for key in _mining_claims.keys():
		var index: int = int(_mining_claims[key])
		if index < 0 or index >= _colonists.size():
			_mining_claims.erase(key)
			continue
		var c: Object = _colonists[index]
		if not bool(c.get("auto_mining")) or not bool(c.get("has_work_target")):
			_mining_claims.erase(key)
			continue
		if (c.get("work_tile") as Vector2i) != ExplorationScript.tile_from_key(str(key)):
			_mining_claims.erase(key)


## Every colonist with a live mining order occupies its tile, auto or manual.
func _occupied_mining_tiles() -> Dictionary:
	var occupied: Dictionary = {}
	for i in _colonists.size():
		var c: Object = _colonists[i]
		if not bool(c.get("has_work_target")) or str(c.get("work_kind")) != Colonist.WORK_MINE:
			continue
		occupied[ExplorationScript.key(c.get("work_tile") as Vector2i)] = i
	return occupied


## Stable ids never depend on the scene child order. Explicit ids are authored
## in the scenes; older scenes fall back to the (still stable) node name.
func colonist_stable_id(index: int) -> String:
	if index < 0 or index >= _colonists.size():
		return ""
	var value: Variant = (_colonists[index] as Object).get("colonist_id")
	if value == null or str(value).is_empty():
		return (_colonists[index] as Node).name
	return str(value)


func work_colonist_ids() -> Array:
	var ids: Array = []
	for i in _colonists.size():
		ids.append(colonist_stable_id(i))
	return ids


func selected_colonist_id() -> String:
	return colonist_stable_id(get_selected_index())


func work_jobs() -> Array:
	return WorkSettingsScript.KNOWN_JOBS.duplicate()


func work_priority(colonist_id: String, job: String = WorkSettingsScript.JOB_MINING) -> int:
	if work_settings == null:
		return 0
	return int(work_settings.call("job_priority", colonist_id, job))


## The single write path used by the work panel and by tests.
func set_work_priority(colonist_id: String, job: String, value: int) -> bool:
	if work_settings == null:
		return false
	if not bool(work_settings.call("set_priority", colonist_id, job, value)):
		return false
	# Dropping a job to zero must stop any in-flight autonomous order and free
	# the claim, just like disabling the old toggle did.
	if job == WorkSettingsScript.JOB_MINING and value <= 0:
		for i in _colonists.size():
			if colonist_stable_id(i) != colonist_id:
				continue
			var c: Object = _colonists[i]
			if bool(c.get("auto_mining")):
				c.call("stop")
			_release_claim(i)
	return true


func set_work_priority_at(index: int, job: String, value: int) -> bool:
	if index < 0 or index >= _colonists.size():
		return false
	return set_work_priority(colonist_stable_id(index), job, value)


## v1 saves held scene indices; convert them once, at adoption time, using the
## live stable ids. Later saves are written with ids only.
func _adopt_work_settings() -> void:
	if not _migrate_work_settings(work_settings):
		push_error("[ColonyExploration] work settings could not be migrated: " + str(work_settings.get("last_error")))


## Convert an index-keyed (v1) payload to stable ids. A v1 object that is still
## pending serializes as an *empty* current-version payload, so any write path
## must migrate successfully first or it silently erases the player's settings.
func _migrate_work_settings(work: Object) -> bool:
	if work == null:
		return false
	if not work.has_method("migrate_legacy_indices"):
		return true
	if bool(work.call("migrate_legacy_indices", work_colonist_ids())):
		return true
	push_error("[ColonyExploration] work settings migration failed: " + str(work.get("last_error")))
	return false


## Backwards-compatible helpers for the existing regression drivers. The
## persisted representation is a mining priority, not an independent toggle.
func auto_mine_enabled(index: int) -> bool:
	return work_priority(colonist_stable_id(index)) > 0


func set_auto_mine(index: int, enabled: bool) -> bool:
	if index < 0 or index >= _colonists.size():
		return false
	return set_work_priority(colonist_stable_id(index), WorkSettingsScript.JOB_MINING, WorkSettingsScript.ENABLED_PRIORITY if enabled else 0)


func toggle_auto_mine(index: int) -> bool:
	return set_auto_mine(index, not auto_mine_enabled(index))


## Kept as a test/API convenience only. The player-facing control is the work
## panel; no M hotkey is bound any more.
func toggle_selected_auto_mine() -> bool:
	var index: int = get_selected_index()
	if index < 0:
		return false
	return toggle_auto_mine(index)


func work_panel_summary() -> Dictionary:
	var rows: Array = []
	for id in work_colonist_ids():
		var priority: int = work_priority(str(id), WorkSettingsScript.JOB_MINING)
		rows.append({
			"id": str(id),
			"mining": priority,
			# Only one job exists, so the panel exposes on/off. The raw priority
			# stays in the payload for the future multi-job scheduler.
			"mining_enabled": priority > 0,
		})
	return {"colonists": rows, "jobs": work_jobs()}


## Toggle one job on or off for a colonist. The panel uses this today; when a
## scheduler can compare several jobs the same payload carries 1..4 priorities.
func toggle_work_job(colonist_id: String, job: String = WorkSettingsScript.JOB_MINING) -> bool:
	if work_settings == null:
		return false
	var next_value: int = 0 if work_priority(colonist_id, job) > 0 else WorkSettingsScript.ENABLED_PRIORITY
	return set_work_priority(colonist_id, job, next_value)


func _run_auto_mining(_delta: float) -> void:
	if _load_failed or fog == null or _streamer == null or work_settings == null:
		return
	_prune_claims()
	_auto_scan_frame += 1
	for i in _colonists.size():
		var c: Object = _colonists[i]
		if not auto_mine_enabled(i):
			if bool(c.get("auto_mining")):
				c.call("stop")
			_release_claim(i)
			continue
		# A player order always wins. Research and manual mining/move are never
		# interrupted; the loop resumes only once the colonist is truly idle.
		if bool(c.get("has_work_target")) or bool(c.get("has_move_target")):
			continue
		if _auto_scan_frame % AUTO_SCAN_INTERVAL_FRAMES != 0:
			continue
		_assign_auto_target(i)


func _assign_auto_target(index: int) -> void:
	var c: Object = _colonists[index]
	var from_pos: Vector2 = (c as Node2D).global_position
	var now: int = Time.get_ticks_msec()
	var occupied: Dictionary = _occupied_mining_tiles()
	for key in _mining_claims.keys():
		occupied[str(key)] = int(_mining_claims[key])
	var best_key: String = ""
	var best_tile: Vector2i = Vector2i.ZERO
	var best_dist: float = INF
	for key_v in fog.state.call("explored_keys"):
		var k: String = str(key_v)
		if occupied.has(k) or (_mining_retry.has(k) and int(_mining_retry[k]) > now):
			continue
		var tile: Vector2i = ExplorationScript.tile_from_key(k)
		# Remembered ore only. Reading the live chunk here would let a worker
		# target a vein the fog has never revealed.
		var memory: Dictionary = fog.state.call("get_remembered_ore", tile)
		if int(memory.get("ore_id", 0)) == 0 or int(memory.get("ore_remaining", 0)) <= 0:
			continue
		# Mining requires an active chunk. Skipping inactive ones avoids walking
		# across the map for an order that could not be completed on arrival.
		if not bool(_streamer.call("has_active_chunk_at", tile)):
			continue
		var d: float = from_pos.distance_squared_to(ExplorationScript.tile_center_world(tile))
		if d < best_dist - 0.0001 or (absf(d - best_dist) <= 0.0001 and (best_key == "" or k < best_key)):
			best_dist = d
			best_tile = tile
			best_key = k
	if best_key == "":
		return  # no usable target: stay idle, never wander
	_mining_claims[best_key] = index
	var approach: Vector2i = mine_approach_tile(best_tile, from_pos)
	c.call("command_auto_mine", best_tile, ExplorationScript.tile_center_world(approach))


func _mark_mining_failure(tile: Vector2i) -> void:
	_mining_retry[ExplorationScript.key(tile)] = Time.get_ticks_msec() + MINING_RETRY_MS


## Test/debug introspection. Mirrors exactly what the claim table holds.
func mining_claim_owner(tile: Vector2i) -> int:
	var k: String = ExplorationScript.key(tile)
	return int(_mining_claims[k]) if _mining_claims.has(k) else -1


func mining_claim_count() -> int:
	return _mining_claims.size()


func auto_work_summary() -> Dictionary:
	var result: Dictionary = {}
	for i in _colonists.size():
		var c: Object = _colonists[i]
		var tile: Vector2i = c.get("work_tile")
		result[str(i)] = {
			"id": colonist_stable_id(i),
			"priority": work_priority(colonist_stable_id(i)),
			"enabled": auto_mine_enabled(i),
			"auto": bool(c.get("auto_mining")),
			"tile": [tile.x, tile.y],
			"has_target": bool(c.get("has_work_target")),
		}
	return result


## One completed work cycle from a colonist. The controller re-checks the target
## against the live state and then applies at most one state change, so a cycle
## can never be credited twice by frame backlog.
func _on_work_cycle_finished(colonist: Node, tile: Vector2i) -> void:
	if colonist == null or not is_instance_valid(colonist):
		return
	if str(colonist.get("work_kind")) == "research":
		_apply_research_cycle(colonist, tile)
		return
	_apply_mining_cycle(colonist, tile)


func _apply_mining_cycle(colonist: Node, tile: Vector2i) -> void:
	if _streamer == null or fog == null:
		colonist.call("cancel_work")
		return
	if int(fog.state.call("get_state", tile)) != ExplorationScript.VISIBLE:
		_mark_mining_failure(tile)
		colonist.call("cancel_work")
		return
	var result: Dictionary = _streamer.call("mine_surface_ore", tile)
	if not bool(result.get("ok", false)):
		_mark_mining_failure(tile)
		colonist.call("cancel_work")
		return
	fog.call("refresh_visible")
	if bool(result.get("depleted", false)):
		colonist.call("cancel_work")


## MVP-02C-A research cycle. The bench, the tech and the prerequisite chain are
## all re-read from the live colony state at commit time: another colonist may
## have finished the tech meanwhile, and a demolished bench must stop the work.
func _apply_research_cycle(colonist: Node, tile: Vector2i) -> void:
	if colony == null:
		colonist.call("cancel_work")
		return
	var building_id: String = str(colonist.get("work_building_id"))
	var tech_id: String = str(colonist.get("work_tech"))
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty():
		colonist.call("cancel_work")
		return
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_RESEARCH_BENCH:
		colonist.call("cancel_work")
		return
	if (colony.call("building_interact_tile", building_id) as Vector2i) != tile:
		colonist.call("cancel_work")
		return
	var work_period: float = float(colonist.get("work_period"))
	var result: Dictionary = colony.call("add_research_seconds", tech_id, work_period)
	if not bool(result.get("ok", false)):
		colonist.call("cancel_work")
		return
	if bool(result.get("completed", false)):
		# Nothing left to do on this node; the player picks the next one.
		colonist.call("cancel_work")


## --- MVP-02C-A: buildings and research -------------------------------------

## Instant, free placement (prototype rule). Returns the stable id on success so
## callers and tests never have to guess it.
func place_building(type_id: String, origin: Vector2i) -> Dictionary:
	if colony == null:
		return {"ok": false, "id": "", "error": "colony state unavailable"}
	return colony.call("place_building", type_id, origin)


## Demolition also clears any colonist working at that bench. Research progress
## and (later) discovered deposits are deliberately untouched.
func demolish_building(building_id: String) -> bool:
	if colony == null:
		return false
	var record: Dictionary = colony.call("get_building", building_id)
	if record.is_empty():
		return false
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	if not bool(colony.call("remove_building", building_id)):
		return false
	for colonist in _colonists:
		var c: Object = colonist
		if str(c.get("work_building_id")) == building_id:
			c.call("cancel_work")
		elif str(c.get("work_kind")) == "research" and (c.get("work_tile") as Vector2i) == interact:
			c.call("cancel_work")
	return true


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
	if not bool(colony.call("can_research", tech_id)):
		return {"ok": false, "tile": Vector2i.ZERO, "error": "research '%s' is not available" % tech_id}
	var interact: Vector2i = colony.call("building_interact_tile", building_id)
	(_selected as Object).call("command_research", interact, ExplorationScript.tile_center_world(interact), building_id, tech_id)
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


## Test-only: reverse the controller's colonist order without moving any node.
## Settings keyed by scene index would move to the wrong person; settings keyed
## by stable id must not.
func debug_reverse_colonist_order() -> void:
	_colonists.reverse()


func select_colonist(index: int) -> void:
	if index < 0 or index >= _colonists.size():
		return
	if _selected != null:
		(_selected as Object).call("set_selected", false)
	_selected = _colonists[index]
	(_selected as Object).call("set_selected", true)
	if _camera_follow and _camera != null:
		_camera.global_position = (_selected as Node2D).global_position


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
func _commit_session(session: Object, exploration: Dictionary, colony_data: Variant = null, work_data: Variant = null) -> bool:
	if session == null:
		return false
	var colony_to_write: Object = colony if colony_data == null else (colony_data as Object)
	var work_to_write: Object = work_settings if work_data == null else (work_data as Object)
	# WorldSave itself refuses to write a still-indexed v1 payload (it would
	# serialize as an empty object); callers migrate first, see
	# _switch_slot_and_save() step 2b.
	if _streamer != null and _streamer.has_method("stage_modified_chunks"):
		_streamer.call("stage_modified_chunks")
	var collected: Array = []
	if _streamer != null and _streamer.has_method("collect_modified_chunks"):
		collected = _streamer.call("collect_modified_chunks")
	if not collected.is_empty():
		session.call("stage_chunks", collected)
	return bool(session.call("save_world", _camera_chunk(), 0.0, {}, [], exploration, colony_to_write, work_to_write))


## Save into `slot` using that slot's own persistent session.
##
## Same slot  -> stage every modified chunk, then commit that session to disk.
## Other slot -> commit the current slot to its own file first, so no unsaved
##               edit is dropped, then build the target slot from the target
##               slot's own data only: an existing save is read from disk, a
##               missing one starts as a fresh world. Chunks modified in the
##               previous slot are never staged into the new session.
## Returns true only when the target slot's world.json was written and verified.
func save_slot(slot: String) -> bool:
	_last_switch_error = ""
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
## then commit it. Any failure before the provider switch leaves the original
## session and world untouched; a failure after it rolls the provider back.
func _switch_slot_and_save(slot: String) -> bool:
	var previous_session: Object = _session
	var previous_slot: String = _session_slot

	# 1) The current slot keeps its own edits: flush them to its own file first.
	if not _commit_session(previous_session, _serialize_fog()):
		_last_switch_error = "current slot '%s' could not be saved: %s" % [
			previous_slot, str(previous_session.call("last_save_error"))
		]
		return false

	# 2) Target session: read the target slot from disk when it exists, otherwise
	#    it is a fresh world with no chunks and no exploration.
	var target: Object = WorldSaveScript.new(slot)
	var target_exploration: Dictionary = {}
	var target_colony: Object = ColonyStateScript.new()
	var target_work: Object = WorkSettingsScript.new()
	if bool(target.call("has_save_file")):
		var loaded: Dictionary = target.call("load_world")
		if not bool(loaded.get("ok", false)):
			_last_switch_error = "target slot '%s' could not be loaded: %s" % [
				slot, str(loaded.get("error", ""))
			]
			return false
		var loaded_exploration: Variant = loaded.get("exploration", {})
		if loaded_exploration is Dictionary:
			target_exploration = loaded_exploration
		var loaded_colony: Variant = loaded.get("colony_state", null)
		if loaded_colony != null and loaded_colony is Object:
			target_colony = loaded_colony
		var loaded_work: Variant = loaded.get("work_settings", null)
		if loaded_work != null and loaded_work is Object:
			target_work = loaded_work

	# 2b) Migrate the target slot's work settings BEFORE the switch and before
	#     anything is written. A v1 payload keeps its indices in legacy_indices,
	#     so serializing it now would store an empty current-version object and
	#     wipe the very settings we just read. Failing here leaves the previous
	#     session, provider and world completely untouched.
	if not _migrate_work_settings(target_work):
		_last_switch_error = "target slot '%s' work settings could not be migrated: %s" % [
			slot, str(target_work.get("last_error"))
		]
		return false

	# 3) Switch the provider before touching the new session. Nothing from the
	#    previous slot is staged here: rebind either restores the target slot's
	#    own modified chunks or regenerates clean ones.
	if _streamer != null and _streamer.has_method("rebind_disk_provider"):
		_streamer.call("rebind_disk_provider", target)
	_session = target
	_session_slot = slot

	# 4) Commit the target slot with the target slot's own exploration and colony
	#    data: the previous slot's buildings must never follow the switch.
	if not _commit_session(target, target_exploration, target_colony, target_work):
		_last_switch_error = "target slot '%s' could not be saved: %s" % [
			slot, str(target.call("last_save_error"))
		]
		_session = previous_session
		_session_slot = previous_slot
		if _streamer != null and previous_session != null and _streamer.has_method("rebind_disk_provider"):
			_streamer.call("rebind_disk_provider", previous_session)
		return false

	# 5) The in-memory fog and colony now belong to the target slot.
	apply_exploration(target_exploration)
	colony = target_colony
	work_settings = target_work
	_adopt_work_settings()
	_clear_auto_work()
	return true


func last_switch_error() -> String:
	return _last_switch_error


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
	_session = fresh
	_session_slot = slot
	_load_failed = false
	_load_failed_error = ""
	if _streamer != null and _streamer.has_method("rebind_disk_provider"):
		_streamer.call("rebind_disk_provider", _session)
	var loaded_exploration: Variant = result.get("exploration", {})
	if not (loaded_exploration is Dictionary) or not apply_exploration(loaded_exploration as Dictionary):
		_enter_load_failure("validated exploration payload could not be applied after load_slot")
		result["ok"] = false
		result["error"] = _load_failed_error
		return result
	var loaded_colony: Variant = result.get("colony_state", null)
	if loaded_colony == null or not (loaded_colony is Object):
		_enter_load_failure("validated colony state was not returned by load_world")
		result["ok"] = false
		result["error"] = _load_failed_error
		return result
	colony = loaded_colony
	var loaded_work: Variant = result.get("work_settings", null)
	if loaded_work == null or not (loaded_work is Object):
		_enter_load_failure("validated work settings were not returned by load_slot")
		result["ok"] = false
		result["error"] = _load_failed_error
		return result
	work_settings = loaded_work
	_adopt_work_settings()
	_clear_auto_work()
	for colonist in _colonists:
		(colonist as Object).call("cancel_work")
	if _streamer != null:
		_streamer.set_process(true)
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
		fog.call("refresh_after_exploration_restore")
	return ok


## Test helper: move a colonist instantly (no pathfinding) to a world position.
func teleport_colonist(index: int, world_pos: Vector2) -> void:
	if index < 0 or index >= _colonists.size():
		return
	var colonist = _colonists[index]
	colonist.call("stop")
	(colonist as Node2D).global_position = world_pos
	if _camera != null and _selected == colonist:
		_camera.global_position = world_pos


## Test helper: query the fog state of a world tile.
func tile_state(world_tile: Vector2i) -> int:
	if fog == null:
		return -1
	return int(fog.state.call("get_state", world_tile))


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


func camera_position() -> Vector2:
	return _camera.global_position if _camera != null else Vector2.ZERO


func camera_zoom() -> float:
	return _camera.zoom.x if _camera != null else 1.0


func camera_follow_enabled() -> bool:
	return _camera_follow


func set_camera_follow(value: bool) -> void:
	_camera_follow = value
	if value and _camera != null and _selected != null:
		_camera.global_position = (_selected as Node2D).global_position


func disable_camera_follow() -> void:
	_camera_follow = false


## Manual camera motion. Shared by keyboard, middle-drag and tests so there is
## exactly one place that both moves the camera and ends auto-follow.
func pan_camera(world_delta: Vector2) -> void:
	if _camera == null:
		return
	_camera.global_position += world_delta
	disable_camera_follow()


## One-shot re-centre on the selection (the F key). It deliberately does NOT
## re-enable continuous follow.
func focus_selected() -> bool:
	if _camera == null or _selected == null:
		return false
	_camera.global_position = (_selected as Node2D).global_position
	return true


func _screen_to_world(screen_pos: Vector2) -> Vector2:
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return screen_pos
	return viewport.get_canvas_transform().affine_inverse() * screen_pos


## Test-only injection for mouse events. It calls the exact handler the engine
## uses for real mouse input; the driver can therefore exercise selection and
## right-click commands without depending on headless mouse-state quirks.
func debug_inject_input(event: InputEvent) -> void:
	_unhandled_input(event)


func _zoom_camera(factor: float, screen_pos: Vector2) -> void:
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
	_camera.global_position = world_under_cursor - (screen_pos - centre) / new_zoom
	disable_camera_follow()


## --- MVP-02B test helpers ---------------------------------------------------

func hover_tile() -> Vector2i:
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


func colonist_work_state(index: int) -> Dictionary:
	if index < 0 or index >= _colonists.size():
		return {}
	var colonist = _colonists[index]
	return {
		"has_target": bool(colonist.get("has_work_target")),
		"working": bool(colonist.call("is_working")),
		"tile": colonist.get("work_tile"),
		"progress": float(colonist.call("work_progress_fraction")),
	}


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


## Test-only read of the live chunk, bypassing the fog gate. Gameplay and HUD
## must use surface_ore_info(); this exists so a test can prove a vein really
## reached zero after depletion (a gated query correctly returns {} there).
func debug_live_ore(world_tile: Vector2i) -> Dictionary:
	if _streamer == null:
		return {}
	return _streamer.call("get_surface_ore_at", world_tile)


func debug_remembered_ore(world_tile: Vector2i) -> Dictionary:
	if fog == null:
		return {}
	return fog.state.call("get_remembered_ore", world_tile)


## Replace the whole exploration memory with an explicit cell list, then repaint.
## Lets a test state precisely which veins are discovered and which are still
## hidden, without waiting for movement to reveal them.
func debug_replace_exploration(cells: Array) -> bool:
	if fog == null:
		return false
	var payload: Dictionary = {"version": ExplorationScript.STATE_VERSION, "cells": cells}
	if not bool(fog.state.call("deserialize", payload)):
		return false
	fog.call("refresh_after_exploration_restore")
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
		_building_view.call("queue_redraw")


func building_draw_calls() -> int:
	if _building_view == null:
		return -1
	return int(_building_view.get("draw_calls"))


## Origins the building layer painted last, in draw order.
func drawn_building_origins() -> Array:
	if _building_view == null:
		return []
	return _building_view.get("drawn_origins")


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
	return bool(colony.call("deserialize", payload))


## Test helper: credit research without waiting for colonist cycles. The real
## path is still exercised by the cycle assertions; this only shortens the
## prerequisite chain so a test does not have to burn minutes of wall clock.
func debug_credit_research(tech_id: String, seconds: float) -> Dictionary:
	if colony == null:
		return {"ok": false, "completed": false, "error": "colony state unavailable"}
	return colony.call("add_research_seconds", tech_id, seconds)
