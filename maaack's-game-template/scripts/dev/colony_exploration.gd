extends Node2D

## MVP-01 development scene controller.
## Wires ChunkView + ChunkStreamer + FogController + colonists + camera follow.
## No gameplay systems beyond selection/movement/fog (per spec).

const FogControllerScript = preload("res://scripts/world/fog_controller.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")

@export var vision_radius: int = 8
@export var enable_camera_follow: bool = true

var fog: Object = null
var _view: Object = null
var _ore_view: Object = null
var _streamer: Object = null
var _camera: Camera2D = null
var _colonists: Array = []
var _selected: Object = null
var _hud: Object = null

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
	_streamer = get_node_or_null("ChunkStreamer")
	_camera = get_node_or_null("Camera2D") as Camera2D
	_hud = get_node_or_null("HUD")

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
	if _streamer != null:
		if _streamer.has_method("rebind_disk_provider"):
			_streamer.call("rebind_disk_provider", _session)
		elif _streamer.has_method("set_disk_provider"):
			_streamer.call("set_disk_provider", _session)
		_streamer.set_process(true)
	return true


func _process(_delta: float) -> void:
	if fog != null:
		fog.call("refresh_visible")
	if enable_camera_follow and _camera != null and _selected != null:
		_camera.global_position = (_selected as Node2D).global_position


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb: InputEventMouseButton = event as InputEventMouseButton
	if not mb.pressed:
		return
	if mb.button_index == MOUSE_BUTTON_LEFT:
		select_colonist_nearest(get_global_mouse_position())
	elif mb.button_index == MOUSE_BUTTON_RIGHT:
		command_selected_at(get_global_mouse_position())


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


## One completed work cycle from a colonist. The controller re-checks that the
## tile is still visible (so the read is legal), lets the streamer apply the
## single-unit change (which marks the chunk modified), refreshes the fog memory
## immediately, and clears the command when the vein is exhausted.
func _on_work_cycle_finished(colonist: Node, tile: Vector2i) -> void:
	if colonist == null or not is_instance_valid(colonist):
		return
	if _streamer == null or fog == null:
		colonist.call("cancel_work")
		return
	if int(fog.state.call("get_state", tile)) != ExplorationScript.VISIBLE:
		colonist.call("cancel_work")
		return
	var result: Dictionary = _streamer.call("mine_surface_ore", tile)
	if not bool(result.get("ok", false)):
		colonist.call("cancel_work")
		return
	fog.call("refresh_visible")
	if bool(result.get("depleted", false)):
		colonist.call("cancel_work")


func get_selected_index() -> int:
	return _colonists.find(_selected)


func select_colonist(index: int) -> void:
	if index < 0 or index >= _colonists.size():
		return
	if _selected != null:
		(_selected as Object).call("set_selected", false)
	_selected = _colonists[index]
	(_selected as Object).call("set_selected", true)
	if enable_camera_follow and _camera != null:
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
## pass a specific slot's fog data instead of the live one.
func _commit_session(session: Object, exploration: Dictionary) -> bool:
	if session == null:
		return false
	if _streamer != null and _streamer.has_method("stage_modified_chunks"):
		_streamer.call("stage_modified_chunks")
	var collected: Array = []
	if _streamer != null and _streamer.has_method("collect_modified_chunks"):
		collected = _streamer.call("collect_modified_chunks")
	if not collected.is_empty():
		session.call("stage_chunks", collected)
	return bool(session.call("save_world", _camera_chunk(), 0.0, {}, [], exploration))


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

	# 3) Switch the provider before touching the new session. Nothing from the
	#    previous slot is staged here: rebind either restores the target slot's
	#    own modified chunks or regenerates clean ones.
	if _streamer != null and _streamer.has_method("rebind_disk_provider"):
		_streamer.call("rebind_disk_provider", target)
	_session = target
	_session_slot = slot

	# 4) Commit the target slot with the target slot's own exploration data.
	if not _commit_session(target, target_exploration):
		_last_switch_error = "target slot '%s' could not be saved: %s" % [
			slot, str(target.call("last_save_error"))
		]
		_session = previous_session
		_session_slot = previous_slot
		if _streamer != null and previous_session != null and _streamer.has_method("rebind_disk_provider"):
			_streamer.call("rebind_disk_provider", previous_session)
		return false

	# 5) The in-memory fog now belongs to the target slot, not the previous one.
	apply_exploration(target_exploration)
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
