extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## Issue #16 / SDD-01 acceptance driver: autonomous mining and research.
##
## Modes (--uf-work-mode=):
##   full    defaults, both job sources, priority, path cost ranking (including a
##           partial order when the path budget runs out), tie-break, contention,
##           release, manual override, disable, fog memory, A* detours,
##           dynamic re-plan, off-screen work, pause, save/load/slot isolation,
##           legacy v2/v3 payloads, invalid payload
##   verify  separate process: --uf-autoload-save restores work settings
##   broken  separate process: an invalid work_settings file must fail closed
##   dup     separate scene: duplicate colonist ids must disable dispatch
##
## Every assertion prints [PASS]/[FAIL] and lands in a JSON report next to the
## run logs.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")

const REPORT_PATH: String = "user://autonomous_work_report.json"
const VERIFY_REPORT_PATH: String = "user://autonomous_work_verify_report.json"
const BROKEN_REPORT_PATH: String = "user://autonomous_work_broken_report.json"
const DUP_REPORT_PATH: String = "user://autonomous_work_dup_report.json"
const SHOT_REPORT_PATH: String = "user://autonomous_work_shot_report.json"

const SLOT_MAIN: String = "work_main"
const SLOT_PATH: String = "work_path"
const SLOT_OFFSCREEN: String = "work_offscreen"
const SLOT_A: String = "work_a"
const SLOT_B: String = "work_b"
const SLOT_LEGACY: String = "work_legacy"
const SLOT_V1: String = "work_v1"
const SLOT_BAD: String = "work_bad"

const WORKER_A: String = "worker-a"
const WORKER_B: String = "worker-b"

const HOME_A: Vector2i = Vector2i(1, 1)
const HOME_B: Vector2i = Vector2i(8, 4)
## Far enough that a 8-tile vision radius cannot see HOME_A's ore (9 tiles away),
## but still connected by ordinary ground so the walk itself is legal.
const OBSERVE_FAR: Vector2i = Vector2i(12, 1)
const ORE: Vector2i = Vector2i(3, 1)
const ORE_BEHIND_WALL: Vector2i = Vector2i(7, 1)
const BENCH: Vector2i = Vector2i(9, 1)
const WALL_CELLS: Array[Vector2i] = [Vector2i(4, 0), Vector2i(4, 1), Vector2i(4, 2)]
const HIDDEN_ORE: Vector2i = Vector2i(20, 20)
const CAMERA_FAR: Vector2i = Vector2i(400, 400)

const TECH: String = "deep_drilling"

## Issue #18 cost-ranking fixtures. COST_NEAR_ORE is closer to the probe position
## than COST_FAR_ORE while its key is larger, so cost order and key order are
## guaranteed to disagree.
const COST_FAR_ORE: Vector2i = Vector2i(2, 1)
const COST_NEAR_ORE: Vector2i = Vector2i(8, 3)
## Symmetric around x = 6 with the colonist at (6, 4): equal real cost, so only
## the stable key can decide.
const TIE_ORE_LEFT: Vector2i = Vector2i(4, 2)
const TIE_ORE_RIGHT: Vector2i = Vector2i(8, 2)
## One vein whose closest approach cell is blocked in the probe-cost check.
const PROBE_ORE: Vector2i = Vector2i(3, 3)
## Six veins for the pass-wide path-call cap.
const BUDGET_ORES: Array[Vector2i] = [
	Vector2i(2, 2), Vector2i(5, 0), Vector2i(7, 4),
	Vector2i(11, 2), Vector2i(12, 5), Vector2i(0, 4),
]

## 5j: the octile-nearest interaction cell of DETOUR_ORE is reachable only after
## walking around DETOUR_WALL, while a cell that octile ranks *later* is two steps
## closer. A first-success search picks the detour; comparing real costs picks the
## cheaper cell. The wood wall is placed at x = 1 and blocks
## x = 1..2 for y = 3..5 — the cells at x = 3 stay open, which is what keeps the
## nearest (unreachable-cheap) cell reachable but expensive.
const DETOUR_ORE: Vector2i = Vector2i(4, 5)
const DETOUR_FROM: Vector2i = Vector2i(0, 5)
const DETOUR_CHEAP_CELL: Vector2i = Vector2i(3, 6)
const DETOUR_WALL: Array[Vector2i] = [
	Vector2i(1, 3), Vector2i(1, 4), Vector2i(1, 5),
]

## 5k: more veins than one colonist's WORK_MAX_PATH_ATTEMPTS can measure. The six
## known-good fixtures come first in key order, the four extra ones sort last, so
## "at least one candidate measured, then the budget runs out" is guaranteed
## without depending on which of them happen to be reachable.
const EXHAUST_ORES: Array[Vector2i] = [
	Vector2i(2, 2), Vector2i(5, 0), Vector2i(7, 4),
	Vector2i(11, 2), Vector2i(12, 5), Vector2i(0, 4),
	Vector2i(8, 0), Vector2i(9, 3), Vector2i(9, 6), Vector2i(8, 7),
]

var _report: Dictionary = {"checks": {}, "notes": [], "ok": false, "engine": "", "os": "", "mode": ""}
var _controller: Object = null
var _mode: String = "full"
var _shot_prefix: String = ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-work-mode="):
			_mode = str(arg.trim_prefix("--uf-work-mode="))
		elif arg.begins_with("--uf-work-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-work-shot-prefix="))
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	_report["mode"] = _mode
	call_deferred("_run_mode")


func _run_mode() -> void:
	match _mode:
		"research_alternate":
			await _run_research_alternate()
		"verify":
			await _run_verify()
		"broken":
			await _run_broken()
		"dup":
			await _run_duplicate()
		"shot":
			await _run_shot()
		_:
			await _run_full()


## --- harness ---------------------------------------------------------------

func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _note(text: String) -> void:
	(_report["notes"] as Array).append(text)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 300) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _ok_count() -> int:
	var n: int = 0
	for c in (_report["checks"] as Dictionary).values():
		if bool((c as Dictionary).get("ok", false)):
			n += 1
	return n


## Graphical evidence capture. Headless runs never call this (the prefix is
## empty), because a headless viewport has no usable back buffer.
func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


func _finish(path: String, tag: String) -> void:
	_report["ok"] = _ok_count() == (_report["checks"] as Dictionary).size()
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	var summary: String = ""
	for k in (_report["checks"] as Dictionary).keys():
		var c: Dictionary = _report["checks"][k]
		summary += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[%s_CHECKS]\n%s" % [tag, summary])
	print("[WORK_RESULT] ok=%s passed=%d/%d mode=%s" % [
		str(_report["ok"]), _ok_count(), (_report["checks"] as Dictionary).size(), _mode])
	print("[WORK_REPORT] " + path)
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = _ok_count()
	var failed: int = total - passed
	var exit_code: int = RegressionResultScript.finish(total, passed, failed, bool(_report["ok"]))
	get_tree().quit(exit_code)


## --- controller helpers ----------------------------------------------------

func _fresh(slot: String) -> bool:
	if not bool(_controller.call("start_new_world", slot)):
		return false
	# start_new_world resets chunks, colony, clock and work policy; exploration
	# memory is cleared separately so a new fixture cannot inherit old ore.
	_controller.call("apply_exploration", {})
	_controller.call("debug_reset_dynamic_blocks")
	_controller.call("debug_move_camera", _tile_center(Vector2i(0, 0)))
	_controller.call("debug_reset_work_state")
	# Issue #52: a new world now starts with one shared identity, while this suite
	# is about two workers with different priorities. Give each colonist its own
	# identity so the per-worker setup below keeps meaning what it says.
	_controller.call("debug_split_profiles")
	# Let the streamer finish re-applying the chunks it queued on rebind before
	# touching fixtures: a queued apply that lands later would replace the chunk
	# object under the fixture.
	await _wait_until(func() -> bool: return int(_controller.call("queue_size")) == 0, 600)
	# Draining the queue is not the same as having the chunk bound: a rendered
	# run can still be a frame behind, and a write into a chunk that is not
	# active is silently dropped. Wait for every chunk a fixture touches.
	await _wait_fixture_chunks()
	await _wait_frames(4)
	# The generated world ships its own surface veins near spawn. They are real
	# gameplay, but a fixture test must not depend on which of them the key order
	# happens to prefer, so the whole fixture region is cleared first. Tiles whose
	# chunk is not active simply ignore the write.
	_clear_region_ore(-8, 13, -8, 13)
	await _wait_frames(4)
	return true


## Block until the chunks that own the fixture tiles are active. Bounded, and it
## records a note on timeout so a slow environment shows up as a documented
## limitation instead of an unexplained failing assertion.
func _wait_fixture_chunks() -> void:
	var streamer: Object = _controller.get_node("ChunkStreamer")
	var probes: Array[Vector2i] = [ORE, ORE_BEHIND_WALL, BENCH, HOME_A, HOME_B, Vector2i(-3, 2)]
	var ready: bool = await _wait_until(func() -> bool:
		for tile in probes:
			if not bool(streamer.call("has_active_chunk_at", tile)):
				return false
		return true, 600)
	if not ready:
		_note("fixture chunks were not active within 600 frames")


## Remove surface ore from every tile of the fixture region (world tiles
## [x0,x1) x [y0,y1)) and let the fog refresh drop the remembered copies.
func _clear_region_ore(x0: int, x1: int, y0: int, y1: int) -> int:
	var cleared: int = 0
	for y in range(y0, y1):
		for x in range(x0, x1):
			if bool(_controller.call("debug_set_surface_ore", Vector2i(x, y), 0, 0)):
				cleared += 1
	return cleared


func _ids() -> Array:
	var ids: Array = []
	for row_v in _controller.call("work_report"):
		ids.append(str((row_v as Dictionary).get("id", "")))
	return ids


func _row(id: String) -> Dictionary:
	for row_v in _controller.call("work_report"):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == id:
			return row
	return {}


func _claim(key: String) -> String:
	return str(_controller.call("debug_claim_owner", key))


func _claims() -> Dictionary:
	return _controller.call("work_claims") as Dictionary


func _claims_count() -> int:
	return int((_controller.call("work_dispatch_stats") as Dictionary).get("claims", -1))


func _stats() -> Dictionary:
	return _controller.call("work_dispatch_stats") as Dictionary


func _single_claim_key() -> String:
	var claims: Dictionary = _claims()
	if claims.size() != 1:
		return ""
	return str((claims as Dictionary).keys()[0])


func _mine_key(tile: Vector2i) -> String:
	return "mine:%d,%d" % [tile.x, tile.y]


func _dispatch() -> int:
	return int(_controller.call("debug_dispatch_now"))


func _mining(id: String) -> int:
	return int(_controller.call("get_work_priority", id, "mining"))


func _research(id: String) -> int:
	return int(_controller.call("get_work_priority", id, "research"))


func _set_priority(id: String, job: String, value: int) -> bool:
	return bool(_controller.call("set_work_priority", id, job, value))


func _note_for(id: String, text: String) -> bool:
	return bool(_controller.call("work_note_contains", id, text))


func _tile_center(t: Vector2i) -> Vector2:
	return ExplorationScript.tile_center_world(t)


func _pos(index: int) -> Vector2:
	return (_controller.call("colonist_positions")[index] as Vector2)


func _nav(index: int) -> Dictionary:
	return _controller.call("colonist_navigation_state", index) as Dictionary


func _remaining(t: Vector2i) -> int:
	var data: Object = _controller.call("chunk_data", ChunkCoordsScript.world_to_chunk(t))
	if data == null:
		return -1
	return int((data as Object).call("get_surface_ore_remaining", ChunkCoordsScript.world_to_local_tile(t)))


func _ground(t: Vector2i) -> int:
	var data: Object = _controller.call("chunk_data", ChunkCoordsScript.world_to_chunk(t))
	if data == null:
		return -1
	return int((data as Object).call("get_ground_ore_count", ChunkCoordsScript.world_to_local_tile(t)))


## Plant ore and let the colony observe it: only a visible tile refreshes the
## resource memory, exactly like normal play.
## Write ore into the live chunk and wait until the *memory* agrees. The fog
## refresh is normally driven by the streamer, whose cadence differs between a
## headless run and a rendered one; forcing it here keeps the fixture
## deterministic instead of hoping three frames are enough.
func _plant_ore_observed(tile: Vector2i, remaining: int, observer_index: int = 0, observe_from: Vector2i = HOME_A) -> bool:
	_controller.call("teleport_colonist", observer_index, _tile_center(observe_from))
	await _wait_frames(2)
	var ok: bool = bool(_controller.call("debug_set_surface_ore", tile, SurfaceOreScript.ORE_IRON, remaining))
	if not ok:
		return false
	var fog: Object = _controller.get("fog")
	for i in 20:
		if int(_observed_ore(tile).get("ore_remaining", 0)) == remaining:
			return true
		if fog != null and fog.has_method("refresh_visible"):
			fog.call("refresh_visible")
		await _wait_frames(1)
	return int(_observed_ore(tile).get("ore_remaining", 0)) == remaining


func _observed_ore(tile: Vector2i) -> Dictionary:
	var fog: Object = _controller.get("fog")
	if fog == null:
		return {}
	return fog.state.call("get_remembered_ore", tile)


## Committed research seconds for one tech; -1.0 when the summary is unusable so
## a silent failure cannot look like "no progress".
func _research_seconds(tech: String) -> float:
	var summary: Dictionary = _controller.call("research_summary")
	var progress: Dictionary = summary.get("progress", {})
	if not progress.has(tech):
		return -1.0
	return float((progress[tech] as Dictionary).get("seconds", -1.0))


func _path_tiles(index: int) -> Array:
	return (_nav(index).get("path_tiles", []) as Array)


func _path_all_walkable(index: int) -> bool:
	var tiles: Array = _path_tiles(index)
	if tiles.is_empty():
		return false
	for tile_v in tiles:
		var info: Dictionary = _controller.call("tile_walkability", tile_v)
		if not bool(info.get("available", false)) or not bool(info.get("walkable", false)):
			return false
	return true


# Restore the intended 2×3 geometry with actual non-interactable walls.
func _build_cost_test_wall(rows: Array[Vector2i]) -> bool:
	var ready := true
	for origin in rows:
		for x in range(2):
			var tile := origin + Vector2i(x, 0)
			var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_WOOD_WALL, tile)
			var nav: Dictionary = _controller.call("tile_walkability", tile)
			if not (bool(placed.get("ok", false)) and bool(nav.get("available", false)) and not bool(nav.get("walkable", true))):
				ready = false
				_note("wall fixture failed at %s: placement=%s navigation=%s" % [str(tile), str(placed), str(nav)])
	return ready


func _path_hits_blocked(index: int) -> bool:
	var tiles: Array = _path_tiles(index)
	for origin in WALL_CELLS:
		if tiles.has(origin) or tiles.has(origin + Vector2i(1, 0)):
			return true
	return false


## --- raw save helpers ------------------------------------------------------

func _read_raw_slot(slot: String) -> Dictionary:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func _read_raw_text(slot: String) -> String:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return ""
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text: String = f.get_as_text()
	f.close()
	return text


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	var dir: String = "user://saves/%s" % slot
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


## Reads a saved payload's policy through the same decoder the game uses, so an
## assertion about "what did we write" does not hard-code the payload shape.
## Issue #52 moved the policy from per-colonist rows to shared identities; this
## helper asked the raw `priorities` dict directly and would have needed a rewrite
## for every schema change.
func _raw_priority(raw: Dictionary, id: String, job: String) -> int:
	var probe: Object = WorkSettingsScript.new()
	if not bool(probe.call("deserialize", raw.get("work_settings", {}))):
		return -1
	return int(probe.call("job_priority", id, job))


## --- full mode -------------------------------------------------------------

func _run_full() -> void:
	await _wait_frames(25)

	var ids: Array = _ids()
	var duplicates: Array = _controller.call("duplicate_stable_ids") as Array
	_check("stable_ids_distinct", ids.size() == 2 and duplicates.is_empty() and ids[0] == WORKER_A and ids[1] == WORKER_B,
		"ids=%s duplicates=%s" % [str(ids), str(duplicates)])

	await _check_defaults_off()
	await _check_auto_mining()
	await _check_auto_research()
	await _check_priority_order()
	await _check_path_cost_ranking()
	await _check_path_cost_budget()
	await _check_single_claim()
	await _check_stale_memory()
	await _check_fog_memory_only()
	await _check_manual_overrides()
	await _check_pause()
	await _check_pathfinding()
	await _check_dynamic_block()
	await _check_path_failure_stops_work()
	await _check_no_remote_commit()
	await _check_research_path_failure()
	await _check_manual_path_failure_reason()
	await _check_manual_exclusivity()
	await _check_manual_preempt()
	await _check_offscreen_work()
	await _check_save_load()

	_finish(REPORT_PATH, "WORK_FULL")


## 1. Both job sources default to off, and nothing is claimed or advanced.
func _check_defaults_off() -> void:
	await _fresh(SLOT_MAIN)
	var planted: bool = await _plant_ore_observed(ORE, 3)
	var immediate: int = _remaining(ORE)
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	await _wait_frames(2)
	var claimed: int = _dispatch()
	await _wait_frames(20)
	var row_a: Dictionary = _row(WORKER_A)
	var row_b: Dictionary = _row(WORKER_B)
	var mined: int = _remaining(ORE)
	_check("defaults_both_jobs_off",
		claimed == 0 and int(row_a.get("mining", -1)) == 0 and int(row_a.get("research", -1)) == 0
		and int(row_b.get("mining", -1)) == 0 and int(row_b.get("research", -1)) == 0,
		"claims=%d A=M%d/R%d B=M%d/R%d" % [claimed, int(row_a.get("mining", -1)), int(row_a.get("research", -1)),
			int(row_b.get("mining", -1)), int(row_b.get("research", -1))])
	_check("defaults_nothing_happens",
		planted and immediate == 3 and mined == 3 and str(row_a.get("state", "")) == "idle"
		and str(row_b.get("state", "")) == "idle" and _claims_count() == 0,
		"planted=%s immediate=%d ore=%d stateA=%s stateB=%s" % [str(planted), immediate, mined,
			str(row_a.get("state", "")), str(row_b.get("state", ""))])


## 2. Enabling mining claims the remembered ore, walks there with A* and
##    produces; disabling stops the job and frees the reservation.
func _check_auto_mining() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 3)
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	_check("mining_enable_accepted", _set_priority(WORKER_A, "mining", 1) and _mining(WORKER_A) == 1)
	var claimed: int = _dispatch()
	var row: Dictionary = _row(WORKER_A)
	var nav: Dictionary = _nav(0)
	_check("auto_mine_claimed",
		claimed == 1 and _claim("mine:3,1") == WORKER_A and bool(row.get("auto", false))
		and str(row.get("job", "")) == "mine",
		"claims=%d owner=%s job=%s" % [claimed, _claim("mine:3,1"), str(row.get("job", ""))])
	_check("auto_mine_uses_path_and_vision",
		bool(nav.get("path_active", false)) and int(nav.get("path_length", 0)) >= 1
		and int(row.get("mining", 0)) == 1,
		"path_active=%s len=%d target=%s" % [str(nav.get("path_active")), int(nav.get("path_length", 0)), str(nav.get("path_goal_tile"))])
	var produced: bool = await _wait_until(func() -> bool: return _remaining(ORE) == 2, 400)
	_check("auto_mine_produced", produced and _ground(ORE) >= 1,
		"ore=%d ground=%d" % [_remaining(ORE), _ground(ORE)])
	_check("auto_mine_keeps_claim_while_working", _claim("mine:3,1") == WORKER_A,
		_claim("mine:3,1"))
	# Turning the job off must stop the running cycle and release the claim.
	_check("mining_disable_accepted", _set_priority(WORKER_A, "mining", 0))
	await _wait_frames(2)
	var after: Dictionary = _row(WORKER_A)
	_check("disable_stops_running_job",
		not bool(after.get("auto", false)) and _claim("mine:3,1") == ""
		and str(after.get("state", "")) != "working" and _note_for(WORKER_A, "mining disabled"),
		"state=%s owner='%s' notes=%s" % [str(after.get("state", "")), _claim("mine:3,1"),
			str(_controller.call("work_note_history", WORKER_A))])
	_dispatch()
	_check("disable_blocks_new_claim", _claims_count() == 0, str(_claims()))


## 3. Research: claim available_research at a bench, submit progress through the
##    existing ColonyState path, release when the node completes.
func _check_auto_research() -> void:
	await _fresh(SLOT_MAIN)
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(9, 3)))
	await _wait_frames(2)
	_check("research_fixture_ready", bool(placed.get("ok", false)), str(placed))
	_set_priority(WORKER_A, "research", 1)
	var claimed: int = _dispatch()
	var row: Dictionary = _row(WORKER_A)
	_check("auto_research_claimed",
		claimed == 1 and _claim("research:%s" % TECH) == WORKER_A
		and str(row.get("job", "")) == "research" and str(row.get("tech", "")) == TECH,
		"claims=%d owner=%s tech=%s" % [claimed, _claim("research:%s" % TECH), str(row.get("tech", ""))])
	_check("auto_research_uses_path",
		bool(_nav(0).get("path_active", false)) and int(_nav(0).get("path_length", 0)) >= 1,
		"path_active=%s len=%d" % [str(_nav(0).get("path_active")), int(_nav(0).get("path_length", 0))])
	# One real work cycle must complete the node: credit all but a sliver first so
	# the test does not burn seconds of wall clock, then let the colonist submit.
	_controller.call("debug_credit_research", TECH, ResearchTreeScript.required_seconds(TECH) - 0.05)
	_controller.call("set_colonist_work_period", 0, 0.1)
	var unlocked: bool = await _wait_until(func() -> bool:
		var seconds: float = float(_controller.call("research_seconds", TECH))
		var done: Array = _controller.call("research_unlocked") as Array
		return seconds > 0.0 and done.has(TECH), 600)
	await _wait_frames(3)
	_check("auto_research_completed",
		unlocked and bool((_controller.call("research_unlocked") as Array).has(TECH))
		and _claim("research:%s" % TECH) == "" and _note_for(WORKER_A, "research complete"),
		"unlocked=%s owner='%s' notes=%s" % [str(unlocked), _claim("research:%s" % TECH),
			str(_controller.call("work_note_history", WORKER_A))])
	_set_priority(WORKER_A, "research", 0)
	_controller.call("debug_reset_work_state")


## 4. Priority 1..4 actually decides which source is picked.
func _check_priority_order() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 3)
	_controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(9, 3)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 3)
	_set_priority(WORKER_A, "research", 1)
	_dispatch()
	var preferred: String = _claim("research:%s" % TECH)
	_check("priority_lower_number_wins", preferred == WORKER_A and _claim("mine:3,1") == "",
		"research_owner=%s mining_owner=%s" % [preferred, _claim("mine:3,1")])
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "research", 0)
	_set_priority(WORKER_A, "mining", 3)
	_dispatch()
	_check("priority_falls_back_to_mining", _claim("mine:3,1") == WORKER_A,
		"mining_owner=%s" % _claim("mine:3,1"))
	_controller.call("debug_reset_work_state")


## 5. Issue #18: within one priority level the candidate with the lower *real*
##    path cost wins. Mining and research are compared in the same pass, cost
##    never overrides priority, an exact cost tie still falls back to the stable
##    target key, and a mining target's approach cell is chosen by measured cost
##    (5j) rather than by being the first reachable one.
func _check_path_cost_ranking() -> void:
	# 5a: two remembered veins. The nearer one deliberately has the larger key,
	# so key order and cost order disagree.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(COST_FAR_ORE, 3)
	await _plant_ore_observed(COST_NEAR_ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(10, 3)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var near_cost: float = float(_row(WORKER_A).get("cost", -1.0))
	_check("cost_beats_key_when_nearer",
		_claim(_mine_key(COST_NEAR_ORE)) == WORKER_A and _claim(_mine_key(COST_FAR_ORE)) == ""
		and near_cost >= 0.0 and near_cost < 4.0,
		"near_owner=%s far_owner=%s cost=%.2f" % [_claim(_mine_key(COST_NEAR_ORE)),
			_claim(_mine_key(COST_FAR_ORE)), near_cost])
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "mining", 0)

	# 5b: equal priority, one far vein and a bench a couple of tiles away. The
	# cheaper research target wins, in the same ranking, so the two sources are
	# not ordered by any job-local rule.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(COST_FAR_ORE, 3)
	_controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(9, 4)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 2)
	_set_priority(WORKER_A, "research", 2)
	_dispatch()
	_check("cost_orders_mining_and_research",
		_claim("research:%s" % TECH) == WORKER_A and _claim(_mine_key(COST_FAR_ORE)) == "",
		"research_owner=%s mining_owner=%s cost=%.2f" % [_claim("research:%s" % TECH),
			_claim(_mine_key(COST_FAR_ORE)), float(_row(WORKER_A).get("cost", -1.0))])
	_controller.call("debug_reset_work_state")

	# 5c: the mirror image. A vein next to the colonist is cheaper than the same
	# bench, so the same equal priority now picks mining.
	await _plant_ore_observed(COST_NEAR_ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(COST_NEAR_ORE + Vector2i(1, 1)))
	await _wait_frames(2)
	_dispatch()
	_check("cost_prefers_cheaper_source_either_way",
		_claim(_mine_key(COST_NEAR_ORE)) == WORKER_A and _claim("research:%s" % TECH) == "",
		"mining_owner=%s research_owner=%s cost=%.2f" % [_claim(_mine_key(COST_NEAR_ORE)),
			_claim("research:%s" % TECH), float(_row(WORKER_A).get("cost", -1.0))])
	_controller.call("debug_reset_work_state")
	_controller.call("debug_reset_dynamic_blocks")

	# 5d: the cheapest target must still lose to a higher priority.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(COST_NEAR_ORE, 3)
	_controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	_controller.call("teleport_colonist", 0, _tile_center(COST_NEAR_ORE + Vector2i(1, 1)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 2)
	_set_priority(WORKER_A, "research", 1)
	_dispatch()
	_check("priority_beats_cheaper_target",
		_claim("research:%s" % TECH) == WORKER_A and _claim(_mine_key(COST_NEAR_ORE)) == "",
		"research_owner=%s mining_owner=%s" % [_claim("research:%s" % TECH),
			_claim(_mine_key(COST_NEAR_ORE))])

	# 5e: two veins at the same real cost: the stable key decides, and repeating
	# the dispatch picks the same target.
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "research", 0)
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(TIE_ORE_LEFT, 3)
	await _plant_ore_observed(TIE_ORE_RIGHT, 3)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(6, 4)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 2)
	_dispatch()
	var first_tie: String = _single_claim_key()
	_controller.call("debug_reset_work_state")
	_dispatch()
	var second_tie: String = _single_claim_key()
	_check("cost_tie_falls_back_to_stable_key",
		first_tie == _mine_key(TIE_ORE_LEFT) and second_tie == first_tie,
		"first=%s second=%s" % [first_tie, second_tie])
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "mining", 0)

	# 5j: one vein, one wall between the colonist and it. The octile-nearest
	# interaction cell (3,5) is reachable, but only by walking around the wall
	# (cost 5.00); the cell that octile ranks later (3,6) sits on the cheap side
	# (cost 4.00). Comparing measured costs must take (3,6) — a first-success
	# search stops at (3,5) because it is the first cell it probes.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(DETOUR_ORE, 3, 0, DETOUR_FROM)
	var detour_wall_ready := _build_cost_test_wall(DETOUR_WALL)
	_controller.call("teleport_colonist", 0, _tile_center(DETOUR_FROM))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var detour_row: Dictionary = _row(WORKER_A)
	var detour_goal: Vector2i = _nav(0).get("path_goal_tile", Vector2i.ZERO)
	var detour_cost: float = float(detour_row.get("cost", -1.0))
	var detour_calls: int = int(_stats().get("path_calls", -1))
	_check("approach_cell_prefers_cheaper_path",
		detour_wall_ready and detour_goal == DETOUR_CHEAP_CELL and _claim(_mine_key(DETOUR_ORE)) == WORKER_A
		and detour_cost > 2.0 and detour_cost < 4.5,
		"goal=%s want=%s owner=%s cost=%.2f (the first octile cell costs 5.00)" % [
			str(detour_goal), str(DETOUR_CHEAP_CELL), _claim(_mine_key(DETOUR_ORE)), detour_cost])
	_check("approach_probe_compares_costs", detour_calls >= 2,
		"calls=%d (a first-success search would stop at 1)" % detour_calls)
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "mining", 0)


## 5f-5k: the ranking is bounded by *A\* calls*, not by candidate count, a mining
##        candidate's interaction probes are charged individually, and when the
##        budget runs out the partial order is reported instead of being hidden.
func _check_path_cost_budget() -> void:
	# 5f: one vein, one blocked approach cell. The blocked cell is probed first
	# and fails, so the search has to keep probing — and because every probed cell
	# is its own find_path() call, the candidate costs more than one call while it
	# still produces exactly one cost sample.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(PROBE_ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("debug_block_tile", PROBE_ORE + Vector2i(-1, -1))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var probe_stats: Dictionary = _stats()
	var probe_calls: int = int(probe_stats.get("path_calls", -1))
	var probe_samples: int = int(probe_stats.get("cost_samples", -1))
	_check("approach_probes_are_charged",
		probe_samples == 1 and probe_calls > probe_samples
		and probe_calls <= 4 and _claim(_mine_key(PROBE_ORE)) == WORKER_A,
		"calls=%d samples=%d owner=%s" % [probe_calls, probe_samples, _claim(_mine_key(PROBE_ORE))])
	_controller.call("debug_reset_dynamic_blocks")
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "mining", 0)

	# 5g: six remembered veins and two colonists. Six candidates x up to four
	# approach probes would be far more than the cap, and the pass must still
	# stay inside it.
	await _fresh(SLOT_MAIN)
	for tile in BUDGET_ORES:
		await _plant_ore_observed(tile, 3)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(0, 0)))
	_controller.call("teleport_colonist", 1, _tile_center(Vector2i(9, 4)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_set_priority(WORKER_B, "mining", 1)
	_dispatch()
	var budget_stats: Dictionary = _stats()
	var calls: int = int(budget_stats.get("path_calls", -1))
	var samples: int = int(budget_stats.get("cost_samples", -1))
	var cap: int = int(budget_stats.get("path_budget", -1))
	_check("dispatch_path_calls_bounded",
		cap > 0 and calls <= cap and samples <= cap and samples >= 1 and calls >= samples,
		"calls=%d samples=%d cap=%d claims=%d" % [calls, samples, cap, _claims_count()])
	_controller.call("debug_reset_work_state")

	# 5h: a target another colonist already reserved must not be measured at all.
	# One vein, both colonists mining: the first pass spends one call, the second
	# finds the only candidate taken and spends none.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(PROBE_ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_set_priority(WORKER_B, "mining", 1)
	_dispatch()
	var first_pass_calls: int = int(_stats().get("path_calls", -1))
	_dispatch()
	var second_pass_calls: int = int(_stats().get("path_calls", -1))
	_check("claimed_targets_cost_no_path_calls",
		first_pass_calls == 1 and second_pass_calls == 0 and _claims_count() == 1,
		"first_calls=%d second_calls=%d claims=%d" % [first_pass_calls, second_pass_calls, _claims_count()])
	_controller.call("debug_reset_work_state")

	# 5i: every approach cell blocked. Nothing is claimed, the four probes are
	# still charged, and the HUD keeps the navigation reason instead of silently
	# going idle.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(PROBE_ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	for offset in [
		Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, -1),
		Vector2i(0, 1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1),
	]:
		_controller.call("debug_block_tile", PROBE_ORE + (offset as Vector2i))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var blocked_calls: int = int(_stats().get("path_calls", -1))
	_check("unreachable_candidate_keeps_reason",
		_claims_count() == 0 and blocked_calls == 4
		and _note_for(WORKER_A, "unreachable") and _note_for(WORKER_A, "target_blocked"),
		"claims=%d calls=%d notes=%s" % [_claims_count(), blocked_calls,
			str(_controller.call("work_note_history", WORKER_A))])
	_controller.call("debug_reset_dynamic_blocks")
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "mining", 0)
	_set_priority(WORKER_B, "mining", 0)

	# 5k: ten veins, one colonist. WORK_MAX_PATH_ATTEMPTS cannot cover them all,
	# so the order is partial by construction. One candidate is measured *and*
	# assigned before the budget ends, and that assignment must not erase the
	# "ranking incomplete" diagnostic.
	await _fresh(SLOT_MAIN)
	var planted: int = 0
	for tile in EXHAUST_ORES:
		if await _plant_ore_observed(tile, 3, 0, tile + Vector2i(-1, 0)):
			planted += 1
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(0, 0)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var exhaust_stats: Dictionary = _stats()
	var partial_samples: int = int(exhaust_stats.get("cost_samples", -1))
	var unmeasured: int = int(exhaust_stats.get("unmeasured", -1))
	var incomplete: int = int(exhaust_stats.get("ranking_incomplete", -1))
	var partial_row: Dictionary = _row(WORKER_A)
	var partial_text: String = str(partial_row.get("ranking", ""))
	_check("ranking_incomplete_after_partial_measure",
		planted == EXHAUST_ORES.size() and partial_samples >= 1 and partial_samples < planted
		and unmeasured >= 1 and incomplete == 1,
		"planted=%d samples=%d unmeasured=%d incomplete=%d note='%s'" % [planted, partial_samples,
			unmeasured, incomplete, partial_text])
	_check("assigned_keeps_ranking_incomplete",
		_claims_count() == 1 and str(partial_row.get("state", "idle")) != "idle"
		and partial_text == "ranking incomplete: path call budget exhausted",
		"claims=%d state=%s cost=%.2f ranking='%s'" % [_claims_count(),
			str(partial_row.get("state", "idle")), float(partial_row.get("cost", -1.0)),
			partial_text])
	_check("partial_ranking_stats_explicit",
		partial_text == "ranking incomplete: path call budget exhausted"
		and str(exhaust_stats.get("ranking_reason", "")) == partial_text
		and int(exhaust_stats.get("path_calls", -1)) <= int(exhaust_stats.get("path_budget", -1)),
		"reason='%s' calls=%d cap=%d" % [str(exhaust_stats.get("ranking_reason", "")),
			int(exhaust_stats.get("path_calls", -1)), int(exhaust_stats.get("path_budget", -1))])
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "mining", 0)


## 6. Two colonists, one ore tile: exactly one reservation, one worker.
func _check_single_claim() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 3)
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	_set_priority(WORKER_A, "mining", 1)
	_set_priority(WORKER_B, "mining", 1)
	var claimed: int = _dispatch()
	var claims: Dictionary = _claims()
	var owner: String = _claim("mine:3,1")
	var other: Dictionary = _row(WORKER_B if owner == WORKER_A else WORKER_A)
	_check("single_claim_single_worker",
		claimed == 1 and claims.size() == 1 and (owner == WORKER_A or owner == WORKER_B)
		and not bool(other.get("auto", false)),
		"claims=%d owner=%s other_auto=%s" % [claimed, owner, str(other.get("auto", false))])
	_dispatch()
	_check("no_duplicate_claim_on_retry", _claims_count() == 1, str(_claims()))
	_controller.call("debug_reset_work_state")


## 7. A remembered vein that no longer exists must stop the job, free the
##    reservation and not be retried forever.
func _check_stale_memory() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 2)
	# Walk out of vision, then change the live tile without looking at it: memory
	# keeps the old value on purpose, so the scheduler still offers the target.
	# The vein is cleared with ORE_NONE rather than "same species, 0 left":
	# SurfaceOre.validate_vein rejects that shape, so that call would be a no-op
	# and the colonist would really mine the vein instead of finding it gone.
	_controller.call("teleport_colonist", 0, _tile_center(OBSERVE_FAR))
	await _wait_frames(2)
	var cleared: bool = bool(_controller.call("debug_set_surface_ore", ORE, SurfaceOreScript.ORE_NONE, 0))
	var memory_before: Dictionary = _observed_ore(ORE)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var claimed_from_memory: bool = _claim("mine:3,1") == WORKER_A
	var released: bool = await _wait_until(func() -> bool: return _claim("mine:3,1") == "", 400)
	_check("stale_memory_claims_then_releases",
		cleared and int(memory_before.get("ore_remaining", 0)) == 2 and claimed_from_memory
		and released and _note_for(WORKER_A, "no longer minable"),
		"cleared=%s memory=%d claimed=%s released=%s notes=%s" % [str(cleared),
			int(memory_before.get("ore_remaining", 0)), str(claimed_from_memory), str(released),
			str(_controller.call("work_note_history", WORKER_A))])
	var retried: bool = await _wait_until(func() -> bool: return _claim("mine:3,1") == WORKER_A, 120)
	_check("stale_target_not_retried", not retried and int(_controller.call("debug_failures_for", "mine:3,1")) >= 1,
		"retried=%s failures=%d" % [str(retried), int(_controller.call("debug_failures_for", "mine:3,1"))])
	_controller.call("debug_reset_work_state")


## 8. Unseen ore must never become a target: the scheduler reads memory only.
func _check_fog_memory_only() -> void:
	await _fresh(SLOT_MAIN)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	var planted: bool = bool(_controller.call("debug_set_surface_ore", HIDDEN_ORE, SurfaceOreScript.ORE_IRON, 5))
	var memory: Dictionary = _observed_ore(HIDDEN_ORE)
	_set_priority(WORKER_A, "mining", 1)
	var claimed: int = _dispatch()
	_check("fog_ore_not_scheduled",
		planted and int(memory.get("ore_id", 0)) == 0 and claimed == 0 and _claim("mine:20,20") == "",
		"planted=%s memory_ore=%d claims=%d" % [str(planted), int(memory.get("ore_id", 0)), claimed])
	_check("live_ore_not_read_behind_fog", _remaining(HIDDEN_ORE) == 5,
		"live_remaining=%d" % _remaining(HIDDEN_ORE))
	_controller.call("debug_reset_work_state")


## 9. A player command always wins and frees the automatic reservation.
func _check_manual_overrides() -> void:
	# 9a: manual move overrides automatic mining.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 4)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var auto_before: bool = _claim("mine:3,1") == WORKER_A
	_controller.call("select_colonist", 0)
	var moved: bool = bool(_controller.call("command_selected_move", _tile_center(Vector2i(1, 6))))
	await _wait_frames(2)
	var row: Dictionary = _row(WORKER_A)
	_check("manual_move_overrides_auto",
		auto_before and moved and _claim("mine:3,1") == "" and not bool(row.get("auto", false))
		and str(row.get("state", "")).contains("manual"),
		"auto_before=%s moved=%s owner='%s' state=%s" % [str(auto_before), str(moved),
			_claim("mine:3,1"), str(row.get("state", ""))])

	# 9b: manual mining overrides automatic research.
	await _fresh(SLOT_MAIN)
	_controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(9, 3)))
	await _wait_frames(2)
	await _plant_ore_observed(ORE, 4, 0, Vector2i(9, 3))
	_set_priority(WORKER_A, "research", 1)
	_dispatch()
	var research_before: bool = _claim("research:%s" % TECH) == WORKER_A
	_controller.call("select_colonist", 0)
	var mined: bool = bool(_controller.call("command_selected_mine", ORE))
	await _wait_frames(2)
	_check("manual_mining_overrides_auto",
		research_before and mined and _claim("research:%s" % TECH) == ""
		and str(_row(WORKER_A).get("job", "")) == "mine"
		and _note_for(WORKER_A, "manual mining"),
		"research_before=%s mined=%s job=%s" % [str(research_before), str(mined),
			str(_row(WORKER_A).get("job", ""))])

	# 9c: manual research overrides automatic mining.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 4)
	_controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var mining_before: bool = _claim("mine:3,1") == WORKER_A
	_controller.call("select_colonist", 0)
	var bench_id: String = str((_controller.call("building_ids") as Array)[0])
	var ordered: Dictionary = _controller.call("command_selected_research", bench_id, TECH)
	await _wait_frames(2)
	_check("manual_research_overrides_auto",
		mining_before and bool(ordered.get("ok", false)) and _claim("mine:3,1") == ""
		and str(_row(WORKER_A).get("job", "")) == "research"
		and _note_for(WORKER_A, "manual research"),
		"mining_before=%s ordered=%s job=%s" % [str(mining_before), str(ordered),
			str(_row(WORKER_A).get("job", ""))])
	_controller.call("debug_reset_work_state")


## 10. A paused world neither dispatches nor advances the assignment interval.
func _check_pause() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 4)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("set_simulation_paused", true)
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	var paused_claims: int = _dispatch()
	var pos_before: Vector2 = _pos(0)
	await _wait_frames(40)
	_check("pause_no_dispatch",
		paused_claims == 0 and _claims_count() == 0 and _pos(0).distance_to(pos_before) < 0.001,
		"claims=%d moved=%.4f" % [paused_claims, _pos(0).distance_to(pos_before)])
	_check("pause_no_progress", float(_row(WORKER_A).get("progress", -1.0)) == 0.0
		and str(_row(WORKER_A).get("state", "")) == "idle",
		"progress=%f state=%s" % [float(_row(WORKER_A).get("progress", -1.0)), str(_row(WORKER_A).get("state", ""))])
	_controller.call("set_simulation_paused", false)
	var resumed: bool = await _wait_until(func() -> bool: return _claim("mine:3,1") == WORKER_A, 120)
	_check("pause_resume_dispatches", resumed, "owner=%s" % _claim("mine:3,1"))
	_controller.call("debug_reset_work_state")


## 11. Both job sources walk a real A* path around a wall of buildings.
func _check_pathfinding() -> void:
	await _fresh(SLOT_PATH)
	# Target bench first so it owns the lowest stable id and becomes the provider.
	var bench: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	var wall_ready := _build_cost_test_wall(WALL_CELLS)
	# Observe the ore from the far side of the wall, then walk back around.
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(7, 3)))
	await _wait_frames(2)
	_controller.call("debug_set_surface_ore", ORE_BEHIND_WALL, SurfaceOreScript.ORE_IRON, 4)
	await _wait_frames(3)
	var memory: Dictionary = _observed_ore(ORE_BEHIND_WALL)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	_check("wall_fixture_ready", wall_ready and bool(bench.get("ok", false)) and int(memory.get("ore_id", 0)) > 0,
		"bench=%s memory_ore=%d" % [str(bench), int(memory.get("ore_id", 0))])

	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var mine_path: int = int(_nav(0).get("path_length", 0))
	_check("mine_path_around_wall",
		_claim("mine:7,1") == WORKER_A and mine_path >= 6 and _path_all_walkable(0) and not _path_hits_blocked(0),
		"owner=%s len=%d walkable=%s hits_wall=%s tiles=%s" % [_claim("mine:7,1"), mine_path,
			str(_path_all_walkable(0)), str(_path_hits_blocked(0)), str(_path_tiles(0))])
	_controller.call("debug_reset_work_state")

	# Mining is switched off for the research leg, otherwise the equal priority
	# tie-break would (correctly) keep choosing the ore and this check would only
	# re-test the tie-break.
	_set_priority(WORKER_A, "mining", 0)
	_set_priority(WORKER_A, "research", 1)
	_dispatch()
	var research_path: int = int(_nav(0).get("path_length", 0))
	_check("research_path_around_wall",
		_claim("research:%s" % TECH) == WORKER_A and research_path >= 6
		and _path_all_walkable(0) and not _path_hits_blocked(0),
		"owner=%s len=%d walkable=%s tiles=%s" % [_claim("research:%s" % TECH), research_path,
			str(_path_all_walkable(0)), str(_path_tiles(0))])
	_controller.call("debug_reset_work_state")
	_set_priority(WORKER_A, "research", 0)


## 12. A tile that becomes blocked mid-walk forces a re-plan or a safe stop.
func _check_dynamic_block() -> void:
	await _fresh(SLOT_PATH)
	await _plant_ore_observed(ORE, 4)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	await _wait_frames(1)
	var nav: Dictionary = _nav(0)
	var next_tile: Vector2i = nav.get("path_goal_tile", ORE)
	var tiles: Array = _path_tiles(0)
	if tiles.size() > 1:
		next_tile = tiles[1] as Vector2i
	var blocked: bool = bool(_controller.call("debug_block_tile", next_tile))
	# Observe this attempt before the next ordinary pass can legally retry it.
	await _wait_until(func() -> bool:
		var state := _nav(0)
		return state.path_replans > 0 or not state.path_failure.is_empty(), 20)
	var after: Dictionary = _nav(0)
	var replanned: bool = int(after.get("path_replans", 0)) > 0
	var stopped: bool = str(after.get("path_failure", "")) != "" and not bool(after.get("path_active", true))
	var safe: bool = (replanned and _path_all_walkable(0)) or stopped
	_check("dynamic_block_replans_or_stops", blocked and safe,
		"blocked=%s replans=%d failure='%s' active=%s walkable=%s" % [str(blocked),
			int(after.get("path_replans", 0)), str(after.get("path_failure", "")),
			str(after.get("path_active", true)), str(_path_all_walkable(0))])
	_controller.call("debug_unblock_tile", next_tile)
	_controller.call("debug_reset_work_state")


## 14. A path that cannot be re-planned must end the work target: the colonist
##     stops, the reservation is released, the navigation reason survives for
##     the HUD, and no ore is taken from a tile it never reached.
func _check_path_failure_stops_work() -> void:
	await _fresh(SLOT_PATH)
	await _plant_ore_observed(ORE, 4)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("set_colonist_work_period", 0, 0.2)
	_set_priority(WORKER_A, "mining", 1)
	var claimed: int = _dispatch()
	await _wait_frames(1)
	var tiles: Array = _path_tiles(0)
	var mine_owner: bool = _claim("mine:3,1") == WORKER_A
	var ore_before: int = _remaining(ORE)
	var ground_before: int = _ground(ORE)
	# The second path entry is the interaction cell itself, so blocking it makes
	# the re-plan fail with target_blocked instead of detouring around the wall.
	var next_tile: Vector2i = ORE
	if tiles.size() > 1:
		next_tile = tiles[1] as Vector2i
	var blocked: bool = bool(_controller.call("debug_block_tile", next_tile))
	var released: bool = await _wait_until(func() -> bool:
		return _claim("mine:3,1") == "" and not bool(_row(WORKER_A).get("auto", false)), 180)
	var state_after_abort: String = str(_row(WORKER_A).get("state", ""))
	var reason_had_nav: bool = _note_for(WORKER_A, "work stopped") \
		and _note_for(WORKER_A, "target_blocked")
	# Freeze the job: a later pass may legitimately retry a temporarily blocked
	# target, but this fixture must assert the aborted attempt only.
	_set_priority(WORKER_A, "mining", 0)
	await _wait_frames(60)
	_check("path_failure_stops_work",
		claimed == 1 and mine_owner and blocked and released and state_after_abort != "working"
		and str(_row(WORKER_A).get("state", "")) != "working",
		"claimed=%d mine_owner=%s blocked=%s released=%s state=%s" % [claimed, str(mine_owner),
			str(blocked), str(released), state_after_abort])
	_check("path_failure_keeps_reason", reason_had_nav,
		"notes=%s" % str(_controller.call("work_note_history", WORKER_A)))
	_check("path_failure_no_remote_ore",
		_remaining(ORE) == ore_before and _ground(ORE) == ground_before,
		"ore=%d->%d ground=%d->%d" % [ore_before, _remaining(ORE), ground_before, _ground(ORE)])
	_controller.call("debug_unblock_tile", next_tile)
	_controller.call("debug_reset_work_state")


## 14b. The commit itself re-checks where the colonist stands. Moving it away
##      mid-cycle must not harvest the ore it left behind, even though the work
##      target is still held (there is no path left to re-plan).
func _check_no_remote_commit() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 4)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("set_colonist_work_period", 0, 0.2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	var working: bool = await _wait_until(func() -> bool:
		return str(_row(WORKER_A).get("state", "")) == "working", 300)
	var ore_before: int = _remaining(ORE)
	# Deliberately *not* teleport_colonist(): that helper stops the command, and
	# the point here is that the held target survives the move.
	_controller.call("debug_move_colonist_keep_work", 0, _tile_center(OBSERVE_FAR))
	await _wait_frames(40)
	var row: Dictionary = _row(WORKER_A)
	_check("remote_commit_refused",
		working and _remaining(ORE) == ore_before and _note_for(WORKER_A, "not adjacent")
		and int(_controller.call("debug_failures_for", "mine:3,1")) >= 1,
		"working=%s ore=%d->%d failures=%d state=%s notes=%s" % [str(working), ore_before,
			_remaining(ORE), int(_controller.call("debug_failures_for", "mine:3,1")),
			str(row.get("state", "")), str(_controller.call("work_note_history", WORKER_A))])
	_controller.call("debug_reset_work_state")


## 15. The same rule for research: a colonist that cannot reach the bench stops
##     instead of submitting seconds from wherever it was left standing.
func _check_research_path_failure() -> void:
	await _fresh(SLOT_PATH)
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	var bench_id: String = str(placed.get("id", ""))
	var interact: Vector2i = _controller.get("colony").call("building_interact_tile", bench_id)
	# Starting one tile away makes the blocked interaction cell *be* the goal of
	# the re-plan, so the failure is deterministic instead of a detour.
	_controller.call("teleport_colonist", 0, _tile_center(interact + Vector2i(-1, 0)))
	_controller.call("set_colonist_work_period", 0, 0.2)
	_set_priority(WORKER_A, "research", 1)
	var claimed: int = _dispatch()
	await _wait_frames(1)
	var key: String = "research:%s" % TECH
	var tech_owner: bool = _claim(key) == WORKER_A
	var seconds_before: float = _research_seconds(TECH)
	var blocked: bool = bool(_controller.call("debug_block_tile", interact))
	var released: bool = await _wait_until(func() -> bool:
		return _claim(key) == "" and not bool(_row(WORKER_A).get("auto", false)), 180)
	_set_priority(WORKER_A, "research", 0)
	await _wait_frames(60)
	var seconds_after: float = _research_seconds(TECH)
	_check("research_path_failure_stops_work",
		bool(placed.get("ok", false)) and claimed == 1 and tech_owner and blocked and released,
		"bench=%s claimed=%d tech_owner=%s blocked=%s released=%s" % [str(placed.get("ok", false)),
			claimed, str(tech_owner), str(blocked), str(released)])
	_check("research_path_failure_no_progress",
		is_equal_approx(seconds_after, seconds_before) and _note_for(WORKER_A, "work stopped"),
		"seconds=%.3f->%.3f notes=%s" % [seconds_before, seconds_after,
			str(_controller.call("work_note_history", WORKER_A))])
	_controller.call("debug_unblock_tile", interact)
	_controller.call("debug_reset_work_state")


## 15b. A manual order that cannot be re-planned must explain itself in exactly
##      the words an automatic one does. The player ordered this job, so the
##      navigation reason is the only thing that tells them why it stopped; a
##      generic "work target ended" (or nothing at all) hides the cause.
func _check_manual_path_failure_reason() -> void:
	# 15b-1: manual mining.
	await _fresh(SLOT_PATH)
	await _plant_ore_observed(ORE, 4)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("set_colonist_work_period", 0, 0.2)
	# Automatic work stays off for this fixture: the check is about the manual
	# order's own reservation, not about who wins the next dispatch pass.
	_set_priority(WORKER_A, "mining", 0)
	_set_priority(WORKER_A, "research", 0)
	_controller.call("select_colonist", 0)
	var ordered: bool = bool(_controller.call("command_selected_mine", ORE))
	await _wait_frames(1)
	var tiles: Array = _path_tiles(0)
	# The second path entry is the interaction cell itself, so blocking it makes
	# the re-plan fail with `target_blocked` instead of detouring around a wall.
	var next_tile: Vector2i = ORE
	if tiles.size() > 1:
		next_tile = tiles[1] as Vector2i
	var manual_owner: bool = _claim("mine:3,1") == WORKER_A
	var ore_before: int = _remaining(ORE)
	var ground_before: int = _ground(ORE)
	var blocked: bool = bool(_controller.call("debug_block_tile", next_tile))
	var released: bool = await _wait_until(func() -> bool:
		return _claim("mine:3,1") == "" and not bool(_row(WORKER_A).get("manual", false)), 180)
	await _wait_frames(30)
	var row: Dictionary = _row(WORKER_A)
	_check("manual_path_failure_stops_work",
		ordered and manual_owner and blocked and released and str(row.get("state", "")) != "working",
		"ordered=%s owner=%s blocked=%s released=%s state=%s" % [str(ordered), str(manual_owner),
			str(blocked), str(released), str(row.get("state", ""))])
	_check("manual_path_failure_keeps_reason",
		_note_for(WORKER_A, "work stopped") and _note_for(WORKER_A, "target_blocked"),
		"notes=%s" % str(_controller.call("work_note_history", WORKER_A)))
	_check("manual_path_failure_no_ore",
		_remaining(ORE) == ore_before and _ground(ORE) == ground_before,
		"ore=%d->%d ground=%d->%d" % [ore_before, _remaining(ORE), ground_before, _ground(ORE)])
	_controller.call("debug_unblock_tile", next_tile)
	_controller.call("debug_reset_work_state")

	# 15b-2: the same rule for a manual research order.
	await _fresh(SLOT_PATH)
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	var bench_id: String = str(placed.get("id", ""))
	var interact: Vector2i = _controller.get("colony").call("building_interact_tile", bench_id)
	_controller.call("teleport_colonist", 0, _tile_center(interact + Vector2i(-1, 0)))
	_controller.call("set_colonist_work_period", 0, 0.2)
	_set_priority(WORKER_A, "mining", 0)
	_set_priority(WORKER_A, "research", 0)
	_controller.call("select_colonist", 0)
	var research_order: Dictionary = _controller.call("command_selected_research", bench_id, TECH)
	var key: String = "research:%s" % TECH
	await _wait_frames(1)
	var research_owner: bool = _claim(key) == WORKER_A
	var seconds_before: float = _research_seconds(TECH)
	var blocked_interact: bool = bool(_controller.call("debug_block_tile", interact))
	var released_research: bool = await _wait_until(func() -> bool:
		return _claim(key) == "" and not bool(_row(WORKER_A).get("manual", false)), 180)
	await _wait_frames(30)
	_check("manual_research_path_failure_stops_work",
		bool(research_order.get("ok", false)) and research_owner and blocked_interact and released_research,
		"ok=%s owner=%s blocked=%s released=%s" % [str(research_order.get("ok", false)),
			str(research_owner), str(blocked_interact), str(released_research)])
	_check("manual_research_path_failure_keeps_reason",
		_note_for(WORKER_A, "work stopped") and _note_for(WORKER_A, "target_blocked"),
		"notes=%s" % str(_controller.call("work_note_history", WORKER_A)))
	_check("manual_research_path_failure_no_progress",
		is_equal_approx(_research_seconds(TECH), seconds_before),
		"seconds=%.3f->%.3f" % [seconds_before, _research_seconds(TECH)])
	_controller.call("debug_unblock_tile", interact)
	_controller.call("debug_reset_work_state")


## 16. A manual order reserves its target in the same table as automatic work,
##     so a second colonist cannot be dispatched onto it; ending the order frees
##     the target again.
func _check_manual_exclusivity() -> void:
	# 16a: manual mining blocks automatic mining of the same tile.
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	_controller.call("select_colonist", 0)
	var ordered: bool = bool(_controller.call("command_selected_mine", ORE))
	var manual_a: bool = bool(_row(WORKER_A).get("manual", false))
	_set_priority(WORKER_B, "mining", 1)
	_dispatch()
	var claims_after: int = _claims_count()
	_check("manual_mining_reserves_target",
		ordered and manual_a and _claim("mine:3,1") == WORKER_A and claims_after == 1
		and not bool(_row(WORKER_B).get("auto", false)),
		"ordered=%s manualA=%s owner=%s claims=%d autoB=%s" % [str(ordered), str(manual_a),
			_claim("mine:3,1"), claims_after, str(_row(WORKER_B).get("auto", false))])

	# 16b: a second manual order on the same tile is refused, not shared.
	_controller.call("select_colonist", 1)
	var second_order: bool = bool(_controller.call("command_selected_mine", ORE))
	_check("manual_mining_no_double_claim",
		not second_order and _claim("mine:3,1") == WORKER_A
		and not bool(_row(WORKER_B).get("manual", false)),
		"second=%s owner=%s manualB=%s" % [str(second_order), _claim("mine:3,1"),
			str(_row(WORKER_B).get("manual", false))])

	# 16c: cancelling the manual order frees the tile for the scheduler.
	_controller.call("select_colonist", 0)
	_controller.call("command_selected_move", _tile_center(Vector2i(1, 5)))
	await _wait_frames(2)
	var freed: bool = not bool(_row(WORKER_A).get("manual", false)) \
		and int((_controller.call("work_dispatch_stats") as Dictionary).get("manual_claims", -1)) == 0
	_dispatch()
	_check("manual_target_released_for_auto",
		freed and _claim("mine:3,1") == WORKER_B,
		"freed=%s owner=%s" % [str(freed), _claim("mine:3,1")])
	_controller.call("debug_reset_work_state")

	# 16d: manual research reserves the tech.
	await _fresh(SLOT_MAIN)
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	var bench_id: String = str(placed.get("id", ""))
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(9, 3)))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	await _wait_frames(2)
	_controller.call("select_colonist", 0)
	var research_order: Dictionary = _controller.call("command_selected_research", bench_id, TECH)
	var key: String = "research:%s" % TECH
	_set_priority(WORKER_B, "research", 1)
	_dispatch()
	var claims_after_research: int = _claims_count()
	_check("manual_research_reserves_target",
		bool(research_order.get("ok", false)) and _claim(key) == WORKER_A
		and claims_after_research == 1 and not bool(_row(WORKER_B).get("auto", false)),
		"ok=%s owner=%s claims=%d" % [str(research_order.get("ok", false)), _claim(key),
			claims_after_research])

	# 16e: ending the manual research frees the tech again.
	_controller.call("command_selected_move", _tile_center(Vector2i(9, 4)))
	await _wait_frames(2)
	var tech_freed: bool = not bool(_row(WORKER_A).get("manual", false))
	_dispatch()
	_check("manual_research_released_for_auto",
		tech_freed and _claim(key) == WORKER_B,
		"freed=%s owner=%s" % [str(tech_freed), _claim(key)])
	_controller.call("debug_reset_work_state")


## 17. A player order takes the target away from another colonist's automatic
##     work: that colonist is stopped and its reservation is released.
func _check_manual_preempt() -> void:
	await _fresh(SLOT_MAIN)
	await _plant_ore_observed(ORE, 4)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	_set_priority(WORKER_B, "mining", 1)
	var claimed: int = _dispatch()
	var auto_before: bool = _claim("mine:3,1") == WORKER_B and bool(_row(WORKER_B).get("auto", false))
	_controller.call("select_colonist", 0)
	var ordered: bool = bool(_controller.call("command_selected_mine", ORE))
	await _wait_frames(3)
	var row_b: Dictionary = _row(WORKER_B)
	_check("manual_preempts_auto",
		claimed == 1 and auto_before and ordered and _claim("mine:3,1") == WORKER_A
		and not bool(row_b.get("auto", false)) and str(row_b.get("state", "")) == "idle"
		and _note_for(WORKER_B, "manual order from"),
		"claimed=%d auto_before=%s ordered=%s owner=%s stateB=%s" % [claimed, str(auto_before),
			str(ordered), _claim("mine:3,1"), str(row_b.get("state", ""))])
	_controller.call("debug_reset_work_state")


## 13. Work continues while the camera is elsewhere, and releases its pins.
func _check_offscreen_work() -> void:
	await _fresh(SLOT_OFFSCREEN)
	await _plant_ore_observed(ORE, 6)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("set_colonist_work_period", 0, 0.2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	await _wait_frames(3)
	var started: int = _remaining(ORE)
	_controller.call("debug_move_camera", _tile_center(CAMERA_FAR))
	await _wait_frames(1)
	var pins_after_jump: String = str(_controller.call("pinned_chunk_keys"))
	await _wait_frames(40)
	var stats: Dictionary = _controller.call("get_streamer_stats")
	var pinned: int = int(stats.get("pinned_chunks", -1))
	var worker_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(HOME_A)
	var still_active: bool = bool(_controller.call("chunk_active", worker_chunk))
	var worked: bool = await _wait_until(func() -> bool:
		var now: int = _remaining(ORE)
		return now >= 0 and now < started, 600)
	_check("offscreen_work_completes",
		worked and pinned >= 1 and still_active
		and bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(ORE))),
		"ore=%d->%d pinned=%d keys=%s after_jump=%s worker_chunk_active=%s" % [started, _remaining(ORE), pinned,
			str(_controller.call("pinned_chunk_keys")), pins_after_jump, str(still_active)])
	_set_priority(WORKER_A, "mining", 0)
	# The residents still need their standing chunk. Only the job ends here.
	await _wait_frames(2)
	_check("offscreen_job_released", _claim("mine:3,1").is_empty()
		and not bool(_row(WORKER_A).get("auto", false))
		and _controller.call("chunk_active", worker_chunk), str(_row(WORKER_A)))
	for i in _controller.call("get_colonist_count"):
		_controller.call("teleport_colonist", i, _tile_center(CAMERA_FAR + Vector2i(i, 0)))
	var destination := ChunkCoordsScript.world_to_chunk(CAMERA_FAR)
	var moved := await _wait_until(func() -> bool:
		return not bool(_controller.call("chunk_active", worker_chunk)) and bool(
			_controller.call("chunk_active", destination)), 600)
	var pins: Array = _controller.call("pinned_chunk_keys")
	_check("pin_released_after_work", moved and pins == [ChunkCoordsScript.chunk_key(destination)],
		"pins=%s old=%s destination=%s" % [str(pins), str(_controller.call("chunk_active", worker_chunk)),
			str(_controller.call("chunk_active", destination))])
	_controller.call("debug_reset_work_state")


## 14. Save / load / slot isolation / legacy payloads / invalid payload.
func _check_save_load() -> void:
	await _fresh(SLOT_A)
	_set_priority(WORKER_A, "mining", 1)
	_set_priority(WORKER_B, "research", 2)
	var saved_a: bool = bool(_controller.call("save_slot", SLOT_A))
	var raw_a: Dictionary = _read_raw_slot(SLOT_A)
	_check("save_writes_work_settings",
		saved_a and int((raw_a.get("work_settings", {}) as Dictionary).get("version", -1)) \
			== WorkSettingsScript.SCHEMA_VERSION
		and _raw_priority(raw_a, WORKER_A, "mining") == 1
		and _raw_priority(raw_a, WORKER_B, "research") == 2
		and _raw_priority(raw_a, WORKER_B, "mining") == 0,
		"version=%s A/M=%d B/R=%d" % [str((raw_a.get("work_settings", {}) as Dictionary).get("version", -1)),
			_raw_priority(raw_a, WORKER_A, "mining"), _raw_priority(raw_a, WORKER_B, "research")])

	await _fresh(SLOT_B)
	_check("new_slot_starts_off", _mining(WORKER_A) == 0 and _research(WORKER_B) == 0,
		"A/M=%d B/R=%d" % [_mining(WORKER_A), _research(WORKER_B)])
	_set_priority(WORKER_B, "mining", 3)
	_controller.call("save_slot", SLOT_B)
	await _fresh(SLOT_OFFSCREEN)  # a third slot, so loading A is a real switch
	var loaded_a: Dictionary = _controller.call("load_slot", SLOT_A)
	_check("slot_isolation",
		bool(loaded_a.get("ok", false)) and _mining(WORKER_A) == 1 and _research(WORKER_B) == 2
		and _mining(WORKER_B) == 0,
		"A/M=%d B/R=%d B/M=%d" % [_mining(WORKER_A), _research(WORKER_B), _mining(WORKER_B)])
	var raw_b: Dictionary = _read_raw_slot(SLOT_B)
	_check("other_slot_keeps_its_own_settings",
		_raw_priority(raw_b, WORKER_B, "mining") == 3 and _raw_priority(raw_b, WORKER_A, "mining") == 0,
		"B/M=%d A/M=%d" % [_raw_priority(raw_b, WORKER_B, "mining"), _raw_priority(raw_b, WORKER_A, "mining")])

	# An older save without the field: both jobs off, and it still loads.
	var legacy: Dictionary = raw_a.duplicate(true)
	legacy.erase("work_settings")
	_write_raw_slot(SLOT_LEGACY, legacy)
	var loaded_legacy: Dictionary = _controller.call("load_slot", SLOT_LEGACY)
	_check("legacy_v3_defaults_off",
		bool(loaded_legacy.get("ok", false)) and _mining(WORKER_A) == 0 and _research(WORKER_B) == 0
		and bool(loaded_legacy.get("work_settings_absent", false)),
		"ok=%s A/M=%d B/R=%d absent=%s" % [str(loaded_legacy.get("ok", false)), _mining(WORKER_A),
			_research(WORKER_B), str(loaded_legacy.get("work_settings_absent", false))])

	# PR #9 version 1 payload: scene indices, migrated on load, saved as version 3.
	var v1: Dictionary = raw_a.duplicate(true)
	v1["work_settings"] = {"version": 1, "auto_mine": [1]}
	_write_raw_slot(SLOT_V1, v1)
	var loaded_v1: Dictionary = _controller.call("load_slot", SLOT_V1)
	var migrated_on_load: bool = bool(loaded_v1.get("ok", false)) and _mining(WORKER_B) == 1 and _mining(WORKER_A) == 0
	_controller.call("save_slot", SLOT_V1)
	var raw_v1_after: Dictionary = _read_raw_slot(SLOT_V1)
	var settings_after: Dictionary = raw_v1_after.get("work_settings", {}) as Dictionary
	_check("legacy_v1_migrated",
		migrated_on_load and int(settings_after.get("version", -1)) == WorkSettingsScript.SCHEMA_VERSION
		and _raw_priority(raw_v1_after, WORKER_B, "mining") == 1
		and not settings_after.has("auto_mine"),
		"loaded=%s version=%s B/M=%d legacy_field=%s" % [str(migrated_on_load),
			str(settings_after.get("version", -1)), _raw_priority(raw_v1_after, WORKER_B, "mining"),
			str(settings_after.has("auto_mine"))])

	# Invalid payload: fail closed, and the file on disk must stay byte-identical.
	var bad: Dictionary = raw_a.duplicate(true)
	# A well-formed current payload whose only flaw is an out-of-range priority:
	# the point of the case is the range check, not the version number.
	bad["work_settings"] = {"version": WorkSettingsScript.SCHEMA_VERSION,
		"jobs": ["mining", "research"], "priorities": {WORKER_A: {"mining": 9}}}
	_write_raw_slot(SLOT_BAD, bad)
	var before_text: String = _read_raw_text(SLOT_BAD)
	var loaded_bad: Dictionary = _controller.call("load_slot", SLOT_BAD)
	var after_text: String = _read_raw_text(SLOT_BAD)
	_check("invalid_settings_fail_closed",
		not bool(loaded_bad.get("ok", false)) and str(loaded_bad.get("error", "")).contains("work_settings")
		and before_text == after_text and before_text != "",
		"ok=%s error=%s unchanged=%s" % [str(loaded_bad.get("ok", false)),
			str(loaded_bad.get("error", "")), str(before_text == after_text)])
	var recovered: Dictionary = _controller.call("load_slot", SLOT_A)
	_check("recover_after_rejected_load", bool(recovered.get("ok", false)) and _mining(WORKER_A) == 1,
		"ok=%s A/M=%d" % [str(recovered.get("ok", false)), _mining(WORKER_A)])


## --- verify mode -----------------------------------------------------------

## Cold start in a separate process: the slot is auto-loaded like a real start.
## Settings must come back, and no stale reservation may be resurrected.
func _run_verify() -> void:
	await _wait_frames(45)
	_check("cold_start_load_ok", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("cold_start_slot_bound", str(_controller.call("session_slot")) == SLOT_A,
		str(_controller.call("session_slot")))
	_check("cold_start_restores_settings",
		_mining(WORKER_A) == 1 and _research(WORKER_B) == 2 and _mining(WORKER_B) == 0,
		"A/M=%d B/R=%d B/M=%d" % [_mining(WORKER_A), _research(WORKER_B), _mining(WORKER_B)])
	_check("cold_start_no_stale_claims",
		_claims_count() == 0 and int((_controller.call("work_dispatch_stats") as Dictionary).get("assignments", -1)) == 0,
		"claims=%d assignments=%d" % [_claims_count(),
			int((_controller.call("work_dispatch_stats") as Dictionary).get("assignments", -1))])
	var row_a: Dictionary = _row(WORKER_A)
	var row_b: Dictionary = _row(WORKER_B)
	_check("cold_start_report_matches_settings",
		int(row_a.get("mining", -1)) == 1 and int(row_b.get("research", -1)) == 2,
		"A/M=%s B/R=%s" % [str(row_a.get("mining", -1)), str(row_b.get("research", -1))])
	_finish(VERIFY_REPORT_PATH, "WORK_VERIFY")


## --- broken mode -----------------------------------------------------------

## A file whose work_settings cannot be decoded must refuse to start and must
## never be overwritten by the fail-closed save path.
func _run_broken() -> void:
	await _wait_frames(45)
	var before_text: String = _read_raw_text(SLOT_BAD)
	_check("broken_load_failed", bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("broken_error_names_work_settings",
		str(_controller.call("load_failed_error")).contains("work_settings"),
		str(_controller.call("load_failed_error")))
	_check("broken_save_blocked", bool(_controller.call("save_blocked")))
	var saved: bool = bool(_controller.call("save_slot", SLOT_BAD))
	var after_text: String = _read_raw_text(SLOT_BAD)
	_check("broken_file_untouched", not saved and before_text == after_text and before_text != "",
		"saved=%s unchanged=%s" % [str(saved), str(before_text == after_text)])
	_finish(BROKEN_REPORT_PATH, "WORK_BROKEN")


## --- screenshot mode -------------------------------------------------------

## Graphical-only evidence run: puts both job sources into a readable state and
## saves viewport captures so the HUD row (id, priorities, state, target,
## progress, reason) can be checked by eye. Headless runs skip the captures.
func _run_shot() -> void:
	if _shot_prefix == "":
		_check("shot_prefix_given", false, "run with --uf-work-shot-prefix")
		_finish(SHOT_REPORT_PATH, "WORK_SHOT")
		return
	await _fresh(SLOT_MAIN)
	# The bench goes in first: placing a building must not be able to invalidate
	# the ore memory this shot is meant to show.
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
	await _plant_ore_observed(ORE, 3)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	_set_priority(WORKER_A, "mining", 1)
	_set_priority(WORKER_B, "research", 2)
	_dispatch()
	await _wait_frames(30)
	var memory: Dictionary = _observed_ore(ORE)
	var row_a: Dictionary = _row(WORKER_A)
	_check("shot_dispatch_state",
		_claim("mine:3,1") == WORKER_A and _claim("research:" + TECH) == WORKER_B,
		"claims=%s memory_ore=%d bench=%s A=%s/%s" % [str(_claims()),
			int(memory.get("ore_remaining", 0)), str(placed.get("ok", false)),
			str(row_a.get("state", "")), str(row_a.get("reason", ""))])
	await _shot("dispatch")
	# Let one mining cycle land so the HUD shows a non-zero progress value.
	var progressed: bool = await _wait_until(func() -> bool:
		return _claim("mine:3,1") == WORKER_A and float(_row(WORKER_A).get("progress", 0.0)) > 0.0, 400)
	_check("shot_progress_visible", progressed,
		"state=%s progress=%.3f" % [str(_row(WORKER_A).get("state", "")),
			float(_row(WORKER_A).get("progress", 0.0))])
	await _shot("working")
	# A stopped job must be visible as such: priority 0 plus a reason string.
	_controller.call("select_colonist", 0)
	_controller.call("set_selected_work_priority", "mining", 0)
	await _wait_frames(20)
	await _shot("mining_off")
	# Issue #18: a partial ranking has to be readable while the colonist is
	# already working on the candidate that *was* measured, not only in JSON.
	await _fresh(SLOT_MAIN)
	for tile in EXHAUST_ORES:
		await _plant_ore_observed(tile, 3, 0, tile + Vector2i(-1, 0))
	_controller.call("teleport_colonist", 0, _tile_center(Vector2i(0, 0)))
	await _wait_frames(2)
	_set_priority(WORKER_A, "mining", 1)
	_dispatch()
	await _wait_frames(10)
	var partial: Dictionary = _row(WORKER_A)
	var ranking_text: String = str(partial.get("ranking", ""))
	_check("shot_ranking_incomplete_visible",
		ranking_text.contains("ranking incomplete") and str(partial.get("state", "idle")) != "idle",
		"ranking='%s' state=%s" % [ranking_text, str(partial.get("state", "idle"))])
	await _shot("ranking_incomplete")
	_finish(SHOT_REPORT_PATH, "WORK_SHOT")


## --- duplicate id mode -----------------------------------------------------
## Two colonists sharing one id: dispatch must refuse instead of merging them.
func _run_duplicate() -> void:
	await _wait_frames(25)
	var duplicates: Array = _controller.call("duplicate_stable_ids") as Array
	_set_priority("dup-worker", "mining", 1)
	var claimed: int = _dispatch()
	await _wait_frames(10)
	var notes: String = str(_controller.call("debug_work_note", "dup-worker"))
	_check("duplicate_ids_detected", duplicates == ["dup-worker"], str(duplicates))
	_check("duplicate_ids_block_dispatch",
		claimed == 0 and _claims_count() == 0 and notes.contains("duplicate"),
		"claims=%d notes=%s" % [claimed, notes])
	_finish(DUP_REPORT_PATH, "WORK_DUP")

func _run_research_alternate() -> void:
	var guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
	const REPORT := "user://autonomous_work_research_alternate_report.json"
	var home: String = guard.exact_home("uf-research-alternate-")
	var report_path := ProjectSettings.globalize_path(REPORT)
	var saves := ProjectSettings.globalize_path("user://saves")
	if (home.is_empty() or not guard.no_links(report_path) or not guard.no_links(saves)
			or FileAccess.file_exists(report_path) or DirAccess.dir_exists_absolute(report_path)
			or FileAccess.file_exists(saves) or DirAccess.dir_exists_absolute(saves)):
		printerr("Research alternate QA requires a fresh isolated XDG profile.")
		# The fixture scene already booted a streamer; let workers drain before quitting.
		await _wait_until(func() -> bool: return int(_controller.call("queue_size")) == 0, 600)
		await _wait_frames(25)
		get_tree().quit(2)
		return
	await _wait_frames(25)
	for blocked: bool in [false, true]:
		var tag := "blocked" if blocked else "clear"
		if not await _fresh("work_research_" + tag):
			_check("research_" + tag + "_world", false)
			continue
		var first: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH)
		var second: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(4, 1))
		var first_id := str(first.get("id", ""))
		var second_id := str(second.get("id", ""))
		var colony: Object = _controller.get("colony")
		var prepared := bool(first.get("ok", false)) and bool(second.get("ok", false)) and bool(colony.call("is_complete", first_id)) and bool(colony.call("is_complete", second_id))
		_check("research_" + tag + "_two_finished_benches", prepared, "%s %s" % [first, second])
		if not prepared:
			continue
		var first_tile: Vector2i = colony.call("building_interact_tile", first_id)
		var second_tile: Vector2i = colony.call("building_interact_tile", second_id)
		var start := Vector2i(4, 3)
		_controller.call("teleport_colonist", 0, _tile_center(start))
		var block_applied := not blocked or bool(_controller.call("debug_block_tile", first_tile))
		await _wait_frames(2)
		var first_path: Dictionary = _controller.call("find_path", start, first_tile, 1024)
		var second_path: Dictionary = _controller.call("find_path", start, second_tile, 1024)
		var paths_ready := block_applied and bool(first_path.get("ok", false)) != blocked and bool(second_path.get("ok", false))
		_check("research_" + tag + "_actual_routes", paths_ready, "%s / %s" % [first_path, second_path])
		if not paths_ready:
			continue
		var worker: Object = _controller.call("_colonist_by_id", WORKER_A)
		if blocked:
			var candidates: Array = _controller.call("_research_candidates")
			var limited := {"limit": 1, "calls": 0}
			var refused: Dictionary = _controller.call("_probe_candidate", worker, candidates[0], limited, 1) if not candidates.is_empty() else {}
			_check("research_blocked_respects_one_remaining_path_call", not bool(refused.get("ok", false)) and int(refused.get("calls", -1)) == 1 and int(limited.calls) == 1 and str(refused.get("reason", "")) == "path call budget exhausted", str(refused))
		var tech_key := "research:%s" % TECH
		var expect_bench := second_id if blocked else first_id
		var expect_tile := second_tile if blocked else first_tile
		_set_priority(WORKER_A, "research", 1)
		_controller.call("set_colonist_work_period", 0, 0.1)
		var seconds := _research_seconds(TECH)
		var claims := _dispatch()
		var row := _row(WORKER_A)
		var stats := _stats()
		_check("research_" + tag + "_correct_bench", claims == 1 and _claim(tech_key) == WORKER_A and str(row.get("building", "")) == expect_bench and row.get("target") == expect_tile and str(row.get("tech", "")) == TECH, str(row))
		var calls := int(stats.get("path_calls", -1))
		_check("research_" + tag + "_charged_calls", calls == (2 if blocked else 1) and calls <= int(stats.get("max_path_attempts", 0)) and calls <= int(stats.get("path_budget", 0)), str(stats))
		_set_priority(WORKER_B, "research", 1)
		_dispatch()
		_check("research_" + tag + "_shared_tech_claim", _single_claim_key() == tech_key and _claim(tech_key) == WORKER_A and not bool(_row(WORKER_B).get("auto", false)), str(_claims()))
		_set_priority(WORKER_B, "research", 0)
		var progressed := await _wait_until(func() -> bool:
			return _research_seconds(TECH) > seconds and str(_row(WORKER_A).get("building", "")) == expect_bench and worker.call("world_tile") == expect_tile, 600)
		_check("research_" + tag + "_real_progress_at_expected_bench", progressed, "seconds %.3f -> %.3f; %s" % [seconds, _research_seconds(TECH), _row(WORKER_A)])
		_set_priority(WORKER_A, "research", 0)
	_finish(REPORT, "WORK_RESEARCH_ALTERNATE")
