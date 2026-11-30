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
var _streamer: Object = null
var _camera: Camera2D = null
var _colonists: Array = []
var _selected: Object = null
var _hud: Object = null

## MVP-02A: one WorldSave instance per active save slot. The same instance is
## loaded from disk, injected into ChunkStreamer as disk provider and reused by
## every later save, so staged modified chunks are never thrown away.
var _session: Object = null
var _session_slot: String = ""
var session_autoload_result: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-vision="):
			vision_radius = int(arg.substr(16))
		elif arg == "--uf-mvp-no-follow":
			enable_camera_follow = false

	_view = get_node_or_null("TileMapLayer")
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
	if _view != null and _view.has_method("set_fog_state"):
		_view.call("set_fog_state", fog.state)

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
	if _streamer != null and _streamer.has_method("set_disk_provider"):
		_streamer.call("set_disk_provider", _session)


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
		command_selected_move(get_global_mouse_position())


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


## Save into `slot` using the slot's persistent session.
##
## Same slot  -> stage every modified chunk, then commit that session to disk.
## Other slot -> capture the modified chunks first, start the new slot's
##               session, rebind the streamer (so no slot A data can leak into
##               slot B), re-stage the captured chunks, then commit.
## Returns true only when world.json was written and verified on disk.
func save_slot(slot: String) -> bool:
	var cam_chunk: Vector2i = Vector2i.ZERO
	if _camera != null:
		var center_tile: Vector2i = ExplorationScript.world_pos_to_tile(_camera.global_position)
		cam_chunk = ChunkCoordsScript.world_to_chunk(center_tile)
	var expl: Dictionary = fog.state.call("serialize") if fog != null else {}

	var collected: Array = []
	if _streamer != null and _streamer.has_method("collect_modified_chunks"):
		collected = _streamer.call("collect_modified_chunks")

	if _session == null or _session_slot != slot:
		_session = WorldSaveScript.new(slot)
		_session_slot = slot
		# Stage the captured chunks into the new session *before* rebinding, so
		# rebind restores the edited versions instead of regenerating them.
		if not collected.is_empty():
			_session.call("stage_chunks", collected)
		if _streamer != null and _streamer.has_method("rebind_disk_provider"):
			_streamer.call("rebind_disk_provider", _session)

	if _streamer != null and _streamer.has_method("stage_modified_chunks"):
		_streamer.call("stage_modified_chunks")
	if not collected.is_empty() and _session != null:
		_session.call("stage_chunks", collected)

	var ok: bool = bool(_session.call("save_world", cam_chunk, 0.0, {}, [], expl))
	return ok


## Load `slot` from disk into a fresh session and adopt it.
## A failed load leaves the current session and chunk state untouched.
func load_slot(slot: String) -> Dictionary:
	var fresh: Object = WorldSaveScript.new(slot)
	var result: Dictionary = fresh.call("load_world")
	if not bool(result.get("ok", false)):
		return result
	_session = fresh
	_session_slot = slot
	if _streamer != null and _streamer.has_method("rebind_disk_provider"):
		_streamer.call("rebind_disk_provider", _session)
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
