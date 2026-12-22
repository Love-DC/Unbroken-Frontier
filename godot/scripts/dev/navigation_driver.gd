extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## SDD-09 acceptance driver: bounded grid navigation + direct move integration.
##
## --uf-nav-mode=full  run all unit and integration checks
## optional --uf-nav-shot-prefix=<dir>/shot_  writes one graphical screenshot

const WalkabilityScript = preload("res://scripts/world/walkability.gd")
const NavigationScript = preload("res://scripts/world/navigation_service.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")

const REPORT_PATH: String = "user://navigation_report.json"
const HOME_TILE: Vector2i = Vector2i(1, 1)
const OCEAN_TARGET: Vector2i = Vector2i(49, 1)

class FakeTerrain extends RefCounted:
	var walls: Dictionary = {}
	var unavailable: Dictionary = {}

	func terrain_id_at(tile: Vector2i) -> int:
		var key: String = "%d,%d" % [tile.x, tile.y]
		if unavailable.has(key):
			return -1
		return 0 if walls.has(key) else 2


class FakeColony extends RefCounted:
	var blocked: Dictionary = {}

	func building_at_tile(tile: Vector2i) -> Dictionary:
		var key: String = "%d,%d" % [tile.x, tile.y]
		return {"id": "fake"} if blocked.has(key) else {}


## Minimal stand-in for a staged/modified chunk: one tile id per local tile,
## defaulting to walkable terrain. Replacing the object (not mutating it) mimics
## a fresh read from a save slot, which is what a stale cache would hide.
class FakeChunk extends RefCounted:
	## Terrain ids are inlined so the inner class does not depend on the outer
	## script's preloaded constants (0 = ocean, 2 = grass).
	const OCEAN_ID: int = 0
	const GRASS_ID: int = 2

	var key: String = ""
	var tiles: Dictionary = {}

	func _init(chunk_key: String, ocean_locals: Array = []) -> void:
		key = chunk_key
		for local_v in ocean_locals:
			var local: Vector2i = local_v as Vector2i
			tiles["%d,%d" % [local.x, local.y]] = OCEAN_ID

	func get_tile(local: Vector2i) -> int:
		return int(tiles.get("%d,%d" % [local.x, local.y], GRASS_ID))


## Provider with no active chunks: navigation must still see the modified chunks
## it advertises, and never keep them across an unrelated query.
class FakeStreamer extends RefCounted:
	var staged: Array = []

	func get_active_chunk(_chunk: Vector2i) -> Object:
		return null

	func collect_modified_chunks() -> Array:
		return staged


var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "os": "", "mode": ""}
var _controller: Object = null
var _walk: Object = null
var _nav: Object = null
var _fake_terrain: FakeTerrain = null
var _fake_colony: FakeColony = null
var _shot_prefix: String = ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-nav-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-nav-shot-prefix="))
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	_report["mode"] = "full"
	call_deferred("_dispatch")


func _dispatch() -> void:
	await _run_full()


func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 300) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


func _path_tiles(result: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for item in result.get("path", []):
		if item is Vector2i:
			out.append(item as Vector2i)
	return out


func _path_has_tile(result: Dictionary, tile: Vector2i) -> bool:
	return _path_tiles(result).has(tile)


func _finish() -> void:
	_report["ok"] = _all_ok()
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	var summary: String = ""
	for k in (_report["checks"] as Dictionary).keys():
		var c: Dictionary = _report["checks"][k]
		summary += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[NAV_CHECKS]\n" + summary)
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = _ok_count()
	var failed: int = total - passed
	print("[NAV_RESULT] ok=%s passed=%d/%d" % [str(_report["ok"]), passed, total])
	var exit_code: int = RegressionResultScript.finish(total, passed, failed, bool(_report["ok"]))
	get_tree().quit(exit_code)


func _all_ok() -> bool:
	return _ok_count() == (_report["checks"] as Dictionary).size()


func _ok_count() -> int:
	var n: int = 0
	for c in (_report["checks"] as Dictionary).values():
		if bool((c as Dictionary).get("ok", false)):
			n += 1
	return n


func _setup_unit_navigation() -> void:
	_fake_terrain = FakeTerrain.new()
	_fake_colony = FakeColony.new()
	_walk = WalkabilityScript.new()
	_nav = NavigationScript.new()
	_walk.configure(null, null, _fake_colony, ChunkCoordsScript.SEED)
	_walk.set_terrain_provider(_fake_terrain)
	_nav.configure(_walk, 4096)


func _run_full() -> void:
	await _wait_frames(10)
	_setup_unit_navigation()

	# 1) Open grid: straight, deterministic, cost 5 for five horizontal steps.
	var open_result: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(5, 0), 128)
	var open_path: Array[Vector2i] = _path_tiles(open_result)
	_check("reuse_open_path", _nav.path_is_clear(open_path, Vector2i.ZERO, Vector2i(5, 0))
		and _nav.path_is_clear([Vector2i.ZERO], Vector2i.ZERO, Vector2i.ZERO))
	_check("reuse_requires_same_endpoints",
		not _nav.path_is_clear(open_path, Vector2i.RIGHT, Vector2i(5, 0))
		and not _nav.path_is_clear(open_path, Vector2i.ZERO, Vector2i(4, 0)))
	_check("reuse_requires_contiguous_steps",
		not _nav.path_is_clear([Vector2i.ZERO, Vector2i(5, 0)], Vector2i.ZERO, Vector2i(5, 0)))
	var diagonal_path := [Vector2i.ZERO, Vector2i.ONE]
	for side in [Vector2i.RIGHT, Vector2i.DOWN]:
		_fake_terrain.walls[_key(side)] = true
		_check("reuse_rejects_blocked_side_" + _key(side),
			not _nav.path_is_clear(diagonal_path, Vector2i.ZERO, Vector2i.ONE) and not _walk.query_is_open())
		_fake_terrain.walls.clear()
	_fake_terrain.unavailable[_key(Vector2i(3, 0))] = true
	_check("reuse_rejects_missing_data",
		not _nav.path_is_clear(open_path, Vector2i.ZERO, Vector2i(5, 0)) and not _walk.query_is_open())
	_fake_terrain.unavailable.clear()
	var corridor := func(tile: Vector2i) -> bool: return tile.y == 0 and tile.x >= 0 and tile.x <= 5
	var allowed_route: Dictionary = _nav.call("find_path", Vector2i.ZERO, Vector2i(5, 0), 128, corridor)
	var hidden_endpoint: Dictionary = _nav.call("find_path", Vector2i.ZERO, Vector2i(5, 1), 128, corridor)
	_check("filtered_route_stays_within_known_corridor",
		bool(allowed_route.get("ok", false)) and _path_tiles(allowed_route) == open_path
		and not bool(hidden_endpoint.get("ok", false)), "allowed corridor and hidden destination")
	var diagonal_only := func(tile: Vector2i) -> bool: return tile == Vector2i.ZERO or tile == Vector2i.ONE
	var diagonal: Dictionary = _nav.call("find_path", Vector2i.ZERO, Vector2i.ONE, 128, diagonal_only)
	_check("filtered_diagonal_requires_known_sides", diagonal.get("status") == NavigationScript.STATUS_NO_PATH,
		"the destination is known but both diagonal sides are excluded")
	_check("open_grid_reaches_goal", bool(open_result.get("ok", false))
		and open_path.size() == 6 and open_path[0] == Vector2i(0, 0)
		and open_path[open_path.size() - 1] == Vector2i(5, 0),
		"status=%s path=%d cost=%.3f" % [str(open_result.get("status", "")), open_path.size(), float(open_result.get("cost", -1.0))])
	_check("horizontal_cost_is_one", absf(float(open_result.get("cost", -1.0)) - 5.0) < 0.0001,
		"cost=%.6f" % float(open_result.get("cost", -1.0)))

	# 2) Ocean detour: a vertical water wall with one gap must be routed around.
	for y in range(-6, 7):
		if y != 6:
			_fake_terrain.walls[_key(Vector2i(2, y))] = true
	var water_result: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(4, 0), 512)
	var water_path: Array[Vector2i] = _path_tiles(water_result)
	var crosses_water: bool = false
	for tile in water_path:
		if int(_fake_terrain.terrain_id_at(tile)) == GeneratorScript.TERRAIN_OCEAN:
			crosses_water = true
	_check("ocean_detour_reaches_goal", bool(water_result.get("ok", false))
		and water_path.has(Vector2i(4, 0)) and not crosses_water and water_path.size() > 5,
		"status=%s len=%d" % [str(water_result.get("status", "")), water_path.size()])
	_check("detour_not_straight", water_path.size() > 5,
		"len=%d" % water_path.size())

	# 3) Building footprint blocks the same way as terrain.
	_fake_terrain.walls.clear()
	_fake_colony.blocked[_key(Vector2i(2, 0))] = true
	var building_result: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(4, 0), 512)
	_check("building_detour_avoids_footprint", bool(building_result.get("ok", false))
		and not _path_has_tile(building_result, Vector2i(2, 0)),
		"status=%s path=%s" % [str(building_result.get("status", "")), str(_path_tiles(building_result))])
	_fake_colony.blocked.clear()

	# 4) No corner cutting: both orthogonal cells beside a diagonal are blocked.
	_fake_terrain.walls[_key(Vector2i(1, 0))] = true
	_fake_terrain.walls[_key(Vector2i(0, 1))] = true
	var corner_result: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(3, 3), 512)
	var corner_path: Array[Vector2i] = _path_tiles(corner_result)
	var cut: bool = false
	for i in range(maxi(0, corner_path.size() - 1)):
		var a: Vector2i = corner_path[i]
		var b: Vector2i = corner_path[i + 1]
		if absi(a.x - b.x) == 1 and absi(a.y - b.y) == 1:
			var side_a: int = int(_fake_terrain.terrain_id_at(Vector2i(b.x, a.y)))
			var side_b: int = int(_fake_terrain.terrain_id_at(Vector2i(a.x, b.y)))
			if side_a == GeneratorScript.TERRAIN_OCEAN or side_b == GeneratorScript.TERRAIN_OCEAN:
				cut = true
	_check("no_diagonal_corner_cut", bool(corner_result.get("ok", false)) and not cut,
		"status=%s cut=%s path=%s" % [str(corner_result.get("status", "")), str(cut), str(corner_path)])
	_fake_terrain.walls.clear()

	# 5) Unreachable target is distinct from budget exhaustion.
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		_fake_terrain.walls[_key(Vector2i(0, 0) + d)] = true
	var unreachable: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(6, 6), 512)
	_check("unreachable_returns_no_path", str(unreachable.get("status", "")) == NavigationScript.STATUS_NO_PATH,
		"status=%s reason=%s" % [str(unreachable.get("status", "")), str(unreachable.get("reason", ""))])
	_fake_terrain.walls.clear()

	# 6) Small budget must not be reported as "no path".
	var budget_result: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(200, 200), 5)
	_check("budget_exhaustion_is_distinct", str(budget_result.get("status", "")) == NavigationScript.STATUS_BUDGET_EXHAUSTED,
		"status=%s expanded=%d" % [str(budget_result.get("status", "")), int(budget_result.get("expanded", -1))])

	# 7/8) Chunk boundaries and negative coordinates.
	var cross_result: Dictionary = _nav.call("find_path", Vector2i(30, 0), Vector2i(34, 0), 256)
	var cross_tiles: Array[Vector2i] = _path_tiles(cross_result)
	var cross_ok: bool = bool(cross_result.get("ok", false)) and not cross_tiles.is_empty()
	if cross_ok:
		var ca: Vector2i = ChunkCoordsScript.world_to_chunk(cross_tiles[0])
		var cb: Vector2i = ChunkCoordsScript.world_to_chunk(cross_tiles[cross_tiles.size() - 1])
		cross_ok = ca != cb
	_check("crosses_32_tile_chunk_boundary", cross_ok,
		"status=%s path=%s" % [str(cross_result.get("status", "")), str(cross_tiles)])
	var neg_result: Dictionary = _nav.call("find_path", Vector2i(-32, -32), Vector2i(-28, -28), 256)
	var neg_tiles: Array[Vector2i] = _path_tiles(neg_result)
	var neg_ok: bool = bool(neg_result.get("ok", false)) and not neg_tiles.is_empty()
	if neg_ok:
		neg_ok = neg_tiles[0].x < 0 and neg_tiles[neg_tiles.size() - 1].x < 0
	_check("negative_coordinates_path", neg_ok,
		"status=%s path=%s" % [str(neg_result.get("status", "")), str(neg_tiles)])

	# 9) Determinism includes cost and expansion count, not only the path.
	var repeat_a: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(6, 4), 512)
	var repeat_b: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(6, 4), 512)
	_check("repeat_path_is_identical",
		JSON.stringify(_path_tiles(repeat_a)) == JSON.stringify(_path_tiles(repeat_b))
		and absf(float(repeat_a.get("cost", -1.0)) - float(repeat_b.get("cost", -2.0))) < 0.000001
		and int(repeat_a.get("expanded", -1)) == int(repeat_b.get("expanded", -2)),
		"expanded=%d/%d cost=%.4f/%.4f" % [int(repeat_a.get("expanded", -1)), int(repeat_b.get("expanded", -2)),
			float(repeat_a.get("cost", -1.0)), float(repeat_b.get("cost", -2.0))])

	# 10) Unknown data in the only corridor is a separate failure, never
	# "walkable" and never "no path" (the tile might become usable later).
	_fake_terrain.walls[_key(Vector2i(0, 1))] = true
	_fake_terrain.walls[_key(Vector2i(0, -1))] = true
	_fake_terrain.walls[_key(Vector2i(1, 1))] = true
	_fake_terrain.walls[_key(Vector2i(1, -1))] = true
	_fake_terrain.walls[_key(Vector2i(2, 1))] = true
	_fake_terrain.walls[_key(Vector2i(2, -1))] = true
	_fake_terrain.unavailable[_key(Vector2i(1, 0))] = true
	var unknown_result: Dictionary = _nav.call("find_path", Vector2i(0, 0), Vector2i(2, 0), 64)
	_check("unknown_data_has_distinct_status", str(unknown_result.get("status", "")) == NavigationScript.STATUS_DATA_UNAVAILABLE,
		"status=%s reason=%s" % [str(unknown_result.get("status", "")), str(unknown_result.get("reason", ""))])
	_fake_terrain.unavailable.clear()
	_fake_terrain.walls.clear()

	# ---- PR #15 review regressions ---------------------------------------
	_review_unit_checks()

	# ---- real controller integration -------------------------------------
	await _integration_checks()
	_finish()


## PR #15 review fixes: dynamic blocking must round-trip through one key format,
## and a start == goal search must close its Walkability query so later
## standalone checks rebuild their cache instead of serving a stale snapshot.
func _review_unit_checks() -> void:
	var dyn_tile: Vector2i = Vector2i(-3, 4)
	var dyn_before: Dictionary = _walk.call("check", dyn_tile)
	_walk.call("set_dynamic_blocked", dyn_tile, true)
	var dyn_blocked: Dictionary = _walk.call("check", dyn_tile)
	_walk.call("set_dynamic_blocked", dyn_tile, true)
	var dyn_repeat: Dictionary = _walk.call("check", dyn_tile)
	_walk.call("set_dynamic_blocked", dyn_tile, false)
	var dyn_cleared: Dictionary = _walk.call("check", dyn_tile)
	_check("dynamic_block_round_trip",
		bool(dyn_before.get("walkable", false))
		and not bool(dyn_blocked.get("walkable", true))
		and bool(dyn_blocked.get("available", false))
		and str(dyn_blocked.get("reason", "")) == WalkabilityScript.REASON_DYNAMIC
		and not bool(dyn_repeat.get("walkable", true))
		and bool(dyn_cleared.get("walkable", false))
		and str(dyn_cleared.get("reason", "")) == WalkabilityScript.REASON_WALKABLE,
		"before=%s/%s blocked=%s/%s repeat=%s cleared=%s/%s" % [
			str(dyn_before.get("walkable", false)), str(dyn_before.get("reason", "")),
			str(dyn_blocked.get("walkable", true)), str(dyn_blocked.get("reason", "")),
			str(dyn_repeat.get("walkable", true)),
			str(dyn_cleared.get("walkable", false)), str(dyn_cleared.get("reason", ""))])

	var second_tile: Vector2i = Vector2i(-3, 5)
	_walk.call("set_dynamic_blocked", dyn_tile, true)
	_walk.call("set_dynamic_blocked", second_tile, true)
	var count_before_clear: int = int(_walk.call("dynamic_block_count"))
	_walk.call("clear_dynamic_blocks")
	var clear_a: Dictionary = _walk.call("check", dyn_tile)
	var clear_b: Dictionary = _walk.call("check", second_tile)
	_check("dynamic_block_clear_all", count_before_clear == 2
		and int(_walk.call("dynamic_block_count")) == 0
		and bool(clear_a.get("walkable", false)) and bool(clear_b.get("walkable", false)),
		"count=%d->%d a=%s b=%s" % [count_before_clear, int(_walk.call("dynamic_block_count")),
			str(clear_a.get("reason", "")), str(clear_b.get("reason", ""))])

	# start == goal returns only the start tile ...
	var chunk: Vector2i = Vector2i(6, 6)
	var chunk_key: String = ChunkCoordsScript.chunk_key(chunk)
	var probe: Vector2i = ChunkCoordsScript.chunk_to_world_origin(chunk)
	var staged_streamer: FakeStreamer = FakeStreamer.new()
	staged_streamer.staged = [FakeChunk.new(chunk_key)]
	var life_walk: Object = WalkabilityScript.new()
	life_walk.call("configure", staged_streamer, null, null, ChunkCoordsScript.SEED)
	var life_nav: Object = NavigationScript.new()
	life_nav.call("configure", life_walk, 256)
	var same: Dictionary = life_nav.call("find_path", probe, probe, 64)
	var same_path: Array[Vector2i] = _path_tiles(same)
	_check("start_equals_goal_returns_start_only",
		bool(same.get("ok", false)) and same_path.size() == 1 and same_path[0] == probe,
		"status=%s path=%s" % [str(same.get("status", "")), str(same_path)])

	# ... and closes the query it opened.
	var open_after: bool = bool(life_walk.call("query_is_open"))
	_check("start_equals_goal_closes_query", not open_after,
		"query_open=%s stats=%s" % [str(open_after), str(life_walk.call("query_stats"))])

	# A fresh staged chunk object (same chunk key, now ocean) must be visible to
	# the next standalone check. A leaked query keeps the old object cached.
	staged_streamer.staged = [FakeChunk.new(chunk_key, [Vector2i.ZERO])]
	var stale: Dictionary = life_walk.call("check", probe)
	var stats: Dictionary = life_walk.call("query_stats")
	_check("start_equals_goal_no_stale_staged_terrain",
		str(stale.get("reason", "")) == WalkabilityScript.REASON_OCEAN
		and not bool(stats.get("open", true))
		and int(stats.get("modified", -1)) == 0
		and int(stats.get("base", -1)) == 0,
		"reason=%s stats=%s" % [str(stale.get("reason", "")), str(stats)])


func _integration_checks() -> void:
	var colonist_tile: Vector2i = (_controller.call("colonist_navigation_state", 0) as Dictionary).get("tile", HOME_TILE)
	_controller.call("set_colonist_speed", 0, 480.0)
	_controller.call("select_colonist", 0)

	# Ocean target is refused before any movement.
	var before_blocked: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var accepted_ocean: bool = bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(OCEAN_TARGET)))
	var after_blocked: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var blocked_result: Dictionary = _controller.call("last_navigation")
	_check("blocked_goal_refused_without_teleport", not accepted_ocean
		and before_blocked.distance_to(after_blocked) < 0.001
		and str(blocked_result.get("status", "")) == NavigationScript.STATUS_TARGET_BLOCKED,
		"accepted=%s status=%s pos=%s" % [str(accepted_ocean), str(blocked_result.get("status", "")), str(after_blocked)])

	# Modified data in the save session beats deterministic regeneration,
	# without activating the chunk.
	var staged_tile: Vector2i = Vector2i(100, 100)
	for x in range(100, 120):
		for y in range(100, 120):
			var candidate: Vector2i = Vector2i(x, y)
			var c: Dictionary = _controller.call("tile_walkability", candidate)
			if bool(c.get("walkable", false)) and not bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(candidate))):
				staged_tile = candidate
				break
	var staged_ok: bool = bool(_controller.call("debug_stage_terrain", staged_tile, GeneratorScript.TERRAIN_OCEAN))
	var staged_check: Dictionary = _controller.call("tile_walkability", staged_tile)
	_check("modified_chunk_overrides_generated_terrain", staged_ok
		and str(staged_check.get("reason", "")) == "ocean"
		and not bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(staged_tile))),
		"tile=%s reason=%s active=%s" % [str(staged_tile), str(staged_check.get("reason", "")),
			str(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(staged_tile)))])

	# Fog must not be revealed by running a query into a far tile.
	var fog_before: int = int(_controller.call("tile_state", staged_tile))
	var far_result: Dictionary = _controller.call("find_path", colonist_tile, staged_tile, 2048)
	var fog_after: int = int(_controller.call("tile_state", staged_tile))
	var keys: Array = far_result.keys()
	keys.sort()
	_check("navigation_does_not_reveal_fog", fog_before == fog_after
		and fog_before == ExplorationScript.UNEXPLORED
		and not keys.has("terrain") and not keys.has("ore") and not keys.has("resources"),
		"before=%d after=%d status=%s keys=%s" % [fog_before, fog_after, str(far_result.get("status", "")), str(keys)])

	# Direct move: pause freezes both position and path index, resume continues.
	var move_target: Vector2 = _find_walkable_target(colonist_tile)
	var command_ok: bool = bool(_controller.call("command_selected_move", move_target))
	var started: bool = await _wait_until(func():
		var st: Dictionary = _controller.call("colonist_navigation_state", 0)
		return bool(st.get("path_active", false)) and int(st.get("path_index", 0)) > 0, 180)
	_check("direct_move_uses_navigation_path", command_ok and started,
		"accepted=%s target=%s state=%s" % [str(command_ok), str(move_target), str(_controller.call("colonist_navigation_state", 0))])
	_controller.call("set_simulation_paused", true)
	var pause_state: Dictionary = _controller.call("colonist_navigation_state", 0)
	var pause_pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	await _wait_frames(20)
	var still_state: Dictionary = _controller.call("colonist_navigation_state", 0)
	var still_pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("pause_freezes_path_and_position",
		still_pos.distance_to(pause_pos) < 0.0001
		and int(still_state.get("path_index", -1)) == int(pause_state.get("path_index", -2))
		and bool(still_state.get("path_active", false)),
		"pos=%s->%s index=%d->%d" % [str(pause_pos), str(still_pos),
			int(pause_state.get("path_index", -1)), int(still_state.get("path_index", -1))])
	_controller.call("set_simulation_paused", false)
	var arrived: bool = await _wait_until(func():
		var p: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
		return p.distance_to(move_target) < 2.0, 400)
	_check("resume_continues_path", arrived,
		"pos=%s target=%s" % [str(_controller.call("colonist_positions")[0]), str(move_target)])

	# Building placed on the active path forces replan; colonist never enters it.
	var dynamic: Dictionary = _find_dynamic_corridor()
	if not bool(dynamic.get("ok", false)):
		_check("building_change_revalidates_old_path", false, str(dynamic.get("error", "no corridor")))
	else:
		var origin: Vector2i = dynamic["origin"]
		var target_tile: Vector2i = dynamic["target"]
		# Issue the command first, then place the building BEFORE any frame runs.
		# The colonist therefore holds an old path through the future footprint,
		# which is exactly the stale-path case SDD-09 requires us to revalidate.
		_controller.call("select_colonist", 0)
		var nav_ok: bool = bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(target_tile)))
		var placed: Dictionary = _controller.call("place_building", "research_bench", origin)
		_check("dynamic_corridor_fixture", nav_ok and bool(placed.get("ok", false)), str(placed))
		if bool(placed.get("ok", false)):
			var entered_blocked: bool = false
			for i in 220:
				await get_tree().process_frame
				var st: Dictionary = _controller.call("colonist_navigation_state", 0)
				var here: Vector2i = st.get("tile", Vector2i.ZERO)
				if here == origin or here == origin + Vector2i(1, 0):
					entered_blocked = true
				if int(st.get("path_replans", 0)) > 0 or str(st.get("path_failure", "")) != "":
					break
			var final_state: Dictionary = _controller.call("colonist_navigation_state", 0)
			_check("building_change_revalidates_old_path", nav_ok
				and (int(final_state.get("path_replans", 0)) > 0 or str(final_state.get("path_failure", "")) != "")
				and not entered_blocked,
				"replans=%d failure=%s entered=%s state=%s" % [int(final_state.get("path_replans", 0)),
					str(final_state.get("path_failure", "")), str(entered_blocked), str(final_state)])
			_controller.call("demolish_building", str(placed.get("id", "")))
			var after_demolish: Dictionary = _controller.call("tile_walkability", origin)
			_check("demolish_restores_walkability", bool(after_demolish.get("walkable", false)),
				"reason=%s" % str(after_demolish.get("reason", "")))

	# A diagonal edge whose side cell becomes blocked while the colonist is still
	# following the old path. A* was correct when it planned; execution must
	# re-check the corner and re-plan instead of cutting through.
	_diagonal_edge_checks()

	if _shot_prefix != "":
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var err: int = img.save_png("%s01_navigation.png" % _shot_prefix)
		_check("shot_navigation", err == OK, "%s01_navigation.png" % _shot_prefix)


func _find_walkable_target(from_tile: Vector2i) -> Vector2:
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	for d in dirs:
		var candidate: Vector2i = from_tile + (d as Vector2i) * 8
		var check: Dictionary = _controller.call("tile_walkability", candidate)
		if bool(check.get("walkable", false)):
			return ExplorationScript.tile_center_world(candidate)
	return ExplorationScript.tile_center_world(from_tile + Vector2i(8, 0))


func _find_dynamic_corridor() -> Dictionary:
	var start: Vector2i = (_controller.call("colonist_navigation_state", 0) as Dictionary).get("tile", HOME_TILE)
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	for d_v in dirs:
		var d: Vector2i = d_v as Vector2i
		var origin: Vector2i = start + d * 2
		var cells: Array[Vector2i] = [origin, origin + Vector2i(1, 0), origin + d * 2]
		var all_ok: bool = true
		for cell in cells:
			if not bool((_controller.call("tile_walkability", cell) as Dictionary).get("walkable", false)):
				all_ok = false
		var occupancy: Dictionary = _controller.call("building_at", origin)
		if not occupancy.is_empty():
			all_ok = false
		if all_ok:
			return {"ok": true, "origin": origin, "target": origin + d * 2}
	return {"ok": false, "error": "no four-tile walkable cardinal corridor near %s" % str(start)}


## Find a 3-tile pure diagonal corridor (origin -> mid -> goal) where A* really
## picks the diagonal, plus one side cell that can be blocked later.
func _find_diagonal_corridor() -> Dictionary:
	var centre: Vector2i = (_controller.call("colonist_navigation_state", 0) as Dictionary).get("tile", HOME_TILE)
	var dirs: Array[Vector2i] = [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	for radius in range(1, 16):
		for dir_v in dirs:
			var d: Vector2i = dir_v as Vector2i
			var origin: Vector2i = centre + d * radius
			var mid: Vector2i = origin + d
			var goal: Vector2i = origin + d * 2
			var side_a: Vector2i = Vector2i(mid.x, origin.y)
			var side_b: Vector2i = Vector2i(origin.x, mid.y)
			var cells: Array[Vector2i] = [origin, mid, goal, side_a, side_b]
			var all_ok: bool = true
			for cell in cells:
				var probe: Dictionary = _controller.call("tile_walkability", cell)
				if not bool(probe.get("available", false)) or not bool(probe.get("walkable", false)):
					all_ok = false
			if not all_ok:
				continue
			var result: Dictionary = _controller.call("find_path", origin, goal, 512)
			var tiles: Array[Vector2i] = _path_tiles(result)
			if tiles.size() == 3 and tiles[0] == origin and tiles[1] == mid and tiles[2] == goal:
				return {"ok": true, "origin": origin, "mid": mid, "goal": goal,
					"side": side_a, "side_b": side_b}
	return {"ok": false, "error": "no clean 3-tile diagonal corridor near %s" % str(centre)}


## Deterministic path-following scenario: pause the world, issue the move, block
## one side cell of the planned diagonal edge, then step the real `_advance_path`
## one frame at a time.
func _diagonal_edge_checks() -> void:
	var diag: Dictionary = _find_diagonal_corridor()
	var names: Array[String] = ["diag_side_block_replans", "diag_side_block_no_corner_cut",
		"diag_side_block_reaches_goal", "diag_side_block_fails_closed", "diag_side_block_restored"]
	if not bool(diag.get("ok", false)):
		for n in names:
			_check(n, false, str(diag.get("error", "no diagonal corridor")))
		return

	var origin: Vector2i = diag["origin"]
	var mid: Vector2i = diag["mid"]
	var goal: Vector2i = diag["goal"]
	var side: Vector2i = diag["side"]
	var walk: Object = _controller.call("walkability_service")
	var mid_center: Vector2 = ExplorationScript.tile_center_world(mid)
	var goal_center: Vector2 = ExplorationScript.tile_center_world(goal)

	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(origin))
	_controller.call("select_colonist", 0)
	_controller.call("set_simulation_paused", true)
	var accepted: bool = bool(_controller.call("command_selected_move", goal_center))
	var planned: Dictionary = _controller.call("colonist_navigation_state", 0)
	walk.call("set_dynamic_blocked", side, true)
	var side_state: Dictionary = _controller.call("tile_walkability", side)

	_controller.call("debug_step_colonists", 0.02)
	var after_one: Dictionary = _controller.call("colonist_navigation_state", 0)
	var first_target: Vector2 = after_one.get("move_target", Vector2.ZERO)
	_check("diag_side_block_replans",
		accepted and bool(planned.get("path_active", false))
		and int(planned.get("path_replans", 0)) == 0
		and int(after_one.get("path_replans", 0)) >= 1
		and first_target.distance_to(mid_center) > 0.5,
		"accepted=%s planned_len=%d replans=%d target=%s side=%s/%s" % [
			str(accepted), int(planned.get("path_length", -1)), int(after_one.get("path_replans", 0)),
			str(first_target), str(side_state.get("walkable", true)), str(side_state.get("reason", ""))])

	var prev_tile: Vector2i = origin
	var cut_old_edge: bool = false
	var visited: Array[String] = [str(origin)]
	var arrived: bool = false
	for step in 900:
		_controller.call("debug_step_colonists", 0.02)
		var st: Dictionary = _controller.call("colonist_navigation_state", 0)
		var here: Vector2i = st.get("tile", prev_tile)
		if here != prev_tile:
			if prev_tile == origin and here == mid:
				cut_old_edge = true
			prev_tile = here
			visited.append(str(here))
		if not bool(st.get("has_move_target", false)):
			arrived = true
			break
	var final_pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("diag_side_block_no_corner_cut", not cut_old_edge,
		"cut=%s visited=%s" % [str(cut_old_edge), str(visited)])
	_check("diag_side_block_reaches_goal", arrived and final_pos.distance_to(goal_center) < 2.0,
		"arrived=%s pos=%s goal=%s" % [str(arrived), str(final_pos), str(goal_center)])

	walk.call("set_dynamic_blocked", side, false)
	var restored: Dictionary = _controller.call("tile_walkability", side)
	_check("diag_side_block_restored",
		bool(restored.get("walkable", false))
		and str(restored.get("reason", "")) == WalkabilityScript.REASON_WALKABLE,
		"walkable=%s reason=%s" % [str(restored.get("walkable", false)), str(restored.get("reason", ""))])

	# Goal blocked after the order was issued: the replan must fail closed with no
	# movement, no teleport and a readable reason.
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(origin))
	var accepted_again: bool = bool(_controller.call("command_selected_move", goal_center))
	walk.call("set_dynamic_blocked", side, true)
	walk.call("set_dynamic_blocked", goal, true)
	var pos_before: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_controller.call("debug_step_colonists", 0.02)
	var stopped: Dictionary = _controller.call("colonist_navigation_state", 0)
	var pos_after: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("diag_side_block_fails_closed",
		accepted_again and not bool(stopped.get("has_move_target", true))
		and pos_before.distance_to(pos_after) < 0.0001
		and str(stopped.get("path_failure", "")).begins_with("target_blocked"),
		"accepted=%s failure=%s moved=%.4f" % [str(accepted_again),
			str(stopped.get("path_failure", "")), pos_before.distance_to(pos_after)])

	walk.call("set_dynamic_blocked", goal, false)
	walk.call("set_dynamic_blocked", side, false)
	_controller.call("set_simulation_paused", false)
