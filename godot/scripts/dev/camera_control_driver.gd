extends Node

## Issue #25 free-camera evidence driver.
##
## Everything below reaches the game the way a player does:
##   * key state through Input.parse_input_event() (the call a real key press
##     goes through, so Input.is_key_pressed() updates exactly as in play);
##   * mouse buttons, motion and wheel through Viewport.push_input() at viewport
##     pixel coordinates.
## The driver never calls pan_camera() or zoom_camera() to make a check pass. The
## only direct API use is set_camera_follow(), which requirement 7 explicitly
## asks the test to turn on so manual input can be shown to clear it, and the
## existing set_colonist_speed()/set_work_period() knobs that only shorten a walk
## and a work cycle.
##
## Run:  godot --path . res://scenes/dev/camera_control_test.tscn -- \
##           --uf-cam-out=D:/path/to/evidence --uf-cam-shots --uf-cam-head=<sha>

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

## Frames used for every hold-key measurement, so single-axis and diagonal runs
## cover the same number of frames and can be compared directly.
const PAN_FRAMES: int = 24
const TOL_POS: float = 0.75
const TOL_RATIO: float = 0.2

var _controller: Object = null
var _out_dir: String = "user://"
var _shots: bool = false
var _head: String = "unknown"
var _checks: Array = []
var _notes: Array = []
var _start_msec: int = 0
var _start_camera: Vector2 = Vector2.ZERO
var _last_hold_seconds: float = 0.0


func _ready() -> void:
	_controller = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-cam-out="):
			_out_dir = str(arg.trim_prefix("--uf-cam-out="))
		elif arg == "--uf-cam-shots":
			_shots = true
		elif arg.begins_with("--uf-cam-head="):
			_head = str(arg.trim_prefix("--uf-cam-head="))
	_start_msec = Time.get_ticks_msec()
	_run.call_deferred()


func _run() -> void:
	await _wait_frames(12)
	if _controller == null or _controller.get("_camera") == null:
		_check("controller exposes a Camera2D", false, "no camera found on the colony root")
		_write_report()
		get_tree().quit(2)
		return
	if bool(_controller.call("load_failed")):
		_check("world started", false, str(_controller.call("load_failed_error")))
		_write_report()
		get_tree().quit(2)
		return
	_check("world started", true, "slot=" + str(_controller.get("_session_slot")))
	await _shot("cam_01_initial")

	# --- 1. independent camera at the scene's initial transform --------------
	_start_camera = _controller.call("camera_position")
	var start_zoom: float = float(_controller.call("camera_zoom"))
	_say("initial camera pos=%s zoom=%.4f viewport=%s" % [
		str(_start_camera), start_zoom, str(get_viewport().get_visible_rect().size)])
	_check("camera keeps the scene's initial position (8,8)",
		_start_camera.distance_to(Vector2(8, 8)) <= TOL_POS, str(_start_camera))
	_check("camera does not follow by default",
		not bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s seed=%s" % [
			str(_controller.call("camera_follow_enabled")),
			str(_controller.get("enable_camera_follow"))])
	_check("camera starts at zoom 1.0", absf(start_zoom - 1.0) <= 0.001, "%.4f" % start_zoom)

	# --- 2. selecting never moves the camera --------------------------------
	var positions: Array = _controller.call("colonist_positions")
	var cam_before_select: Vector2 = _controller.call("camera_position")
	await _click(_screen_of(positions[0]), MOUSE_BUTTON_LEFT, "select colonist 0")
	_check("left click selects colonist 0", int(_controller.call("get_selected_index")) == 0,
		"selected=%d" % int(_controller.call("get_selected_index")))
	_check("selecting colonist 0 does not move the camera",
		_controller.call("camera_position").distance_to(cam_before_select) <= TOL_POS,
		"%s -> %s" % [str(cam_before_select), str(_controller.call("camera_position"))])

	await _click(_screen_of(positions[1]), MOUSE_BUTTON_LEFT, "select colonist 1")
	_check("left click switches the selection to colonist 1",
		int(_controller.call("get_selected_index")) == 1,
		"selected=%d" % int(_controller.call("get_selected_index")))
	_check("switching the selection does not move the camera",
		_controller.call("camera_position").distance_to(cam_before_select) <= TOL_POS,
		"%s -> %s" % [str(cam_before_select), str(_controller.call("camera_position"))])
	await _shot("cam_02_selected")

	# --- 3. a walking colonist does not drag the camera ---------------------
	await _click(_screen_of(_controller.call("colonist_positions")[0]), MOUSE_BUTTON_LEFT,
		"select colonist 0 again")
	var cam_before_walk: Vector2 = _controller.call("camera_position")
	var walk_from: Vector2 = _controller.call("colonist_positions")[0]
	var walk_target: Vector2 = walk_from + Vector2(96, 32)
	await _click(_screen_of(walk_target), MOUSE_BUTTON_RIGHT, "right click move")
	var nav: Dictionary = _controller.call("last_navigation")
	_check("right click still issues a move command", bool(nav.get("ok", false)),
		"ok=%s reason=%s" % [str(nav.get("ok")), str(nav.get("reason"))])
	await _wait_until_colonist_moves(0, walk_from, 240)
	# Let the walk finish so both the "actually moved" distance and the
	# "panning moves nobody" snapshot below describe a settled world.
	await _wait_until_colonist_idle(0, 240)
	var walk_to: Vector2 = _controller.call("colonist_positions")[0]
	_check("the colonist actually moved", walk_to.distance_to(walk_from) > 4.0,
		"%s -> %s" % [str(walk_from), str(walk_to)])
	_check("the camera did not move while the colonist walked",
		_controller.call("camera_position").distance_to(cam_before_walk) <= TOL_POS,
		"%s -> %s" % [str(cam_before_walk), str(_controller.call("camera_position"))])
	await _shot("cam_03_after_walk")

	# --- 4. WASD / arrows pan, diagonals normalized, nobody is ordered ------
	var before_pan_positions: Array = _controller.call("colonist_positions")
	var pan_speed: float = float(_controller.get("camera_pan_speed"))
	var right_delta: Vector2 = await _hold_keys([KEY_D], PAN_FRAMES)
	var right_seconds: float = _last_hold_seconds
	_check("D pans the camera right", right_delta.x > 8.0 and absf(right_delta.y) < 1.0,
		str(right_delta))
	_check("D pan distance matches camera_pan_speed * delta",
		_ratio_ok(right_delta.length(), pan_speed * right_seconds),
		"measured=%.2f expected=%.2f" % [right_delta.length(), pan_speed * right_seconds])

	var left_delta: Vector2 = await _hold_keys([KEY_LEFT], PAN_FRAMES)
	_check("left arrow pans the camera left", left_delta.x < -8.0 and absf(left_delta.y) < 1.0,
		str(left_delta))
	var up_delta: Vector2 = await _hold_keys([KEY_W], PAN_FRAMES)
	_check("W pans the camera up", up_delta.y < -8.0 and absf(up_delta.x) < 1.0, str(up_delta))
	var down_delta: Vector2 = await _hold_keys([KEY_DOWN], PAN_FRAMES)
	_check("down arrow pans the camera down", down_delta.y > 8.0 and absf(down_delta.x) < 1.0,
		str(down_delta))

	var axis_delta: Vector2 = await _hold_keys([KEY_D], PAN_FRAMES)
	var axis_seconds: float = _last_hold_seconds
	var diag_delta: Vector2 = await _hold_keys([KEY_W, KEY_D], PAN_FRAMES)
	var diag_seconds: float = _last_hold_seconds
	_say("axis D=%s (%.3fs) diagonal W+D=%s (%.3fs) ratio=%.3f" % [
		str(axis_delta), axis_seconds, str(diag_delta), diag_seconds,
		diag_delta.length() / maxf(axis_delta.length(), 0.001)])
	_check("diagonal runs both axes", diag_delta.x > 8.0 and diag_delta.y < -8.0, str(diag_delta))
	var seconds_ratio: float = diag_seconds / maxf(axis_seconds, 0.0001)
	_check("diagonal movement is normalized (not 1.41x a single axis)",
		_ratio_ok(diag_delta.length(), axis_delta.length() * seconds_ratio),
		"axis=%.2f diag=%.2f ratio=%.3f" % [axis_delta.length(), diag_delta.length(),
			diag_delta.length() / maxf(axis_delta.length(), 0.001)])

	# The camera's WASD path must use the remapped InputMap action, not a
	# parallel hard-coded key check. Preserve and restore the full original map.
	var original_move_right_events: Array = InputMap.action_get_events("move_right")
	InputMap.action_erase_events("move_right")
	var remap_right := InputEventKey.new()
	remap_right.keycode = KEY_L
	remap_right.physical_keycode = KEY_L
	InputMap.action_add_event("move_right", remap_right)
	var remapped_right_delta: Vector2 = await _hold_keys([KEY_L], PAN_FRAMES)
	_check("remapped move_right action pans the camera",
		remapped_right_delta.x > 8.0 and absf(remapped_right_delta.y) < 1.0,
		str(remapped_right_delta))
	InputMap.action_erase_events("move_right")
	for event_v in original_move_right_events:
		InputMap.action_add_event("move_right", event_v as InputEvent)

	await _shot("cam_04_panned")

	var after_pan_positions: Array = _controller.call("colonist_positions")
	_check("keyboard panning moves no colonist",
		_same_positions(before_pan_positions, after_pan_positions),
		"%s -> %s" % [str(before_pan_positions), str(after_pan_positions)])
	var idle: Dictionary = _colonists_idle()
	_check("keyboard panning issues no command", bool(idle["idle"]), str(idle["detail"]))

	# --- 5. middle-drag pans, release stops, no click leaks -----------------
	var cam_before_drag: Vector2 = _controller.call("camera_position")
	var sel_before_drag: int = int(_controller.call("get_selected_index"))
	var nav_before_drag: String = str(_controller.call("last_navigation"))
	var drag_from: Vector2 = Vector2(520, 300)
	var drag_to: Vector2 = drag_from + Vector2(164, 92)
	await _drag(drag_from, drag_to)
	var zoom_now: float = float(_controller.call("camera_zoom"))
	var drag_delta: Vector2 = _controller.call("camera_position") - cam_before_drag
	var expected_drag: Vector2 = -(drag_to - drag_from) / zoom_now
	_say("middle drag %s -> %s moved camera by %s (expected %s)" % [
		str(drag_from), str(drag_to), str(drag_delta), str(expected_drag)])
	_check("middle drag pans the camera by the dragged world distance",
		drag_delta.distance_to(expected_drag) <= 3.0,
		"measured=%s expected=%s" % [str(drag_delta), str(expected_drag)])
	_check("middle drag does not change the selection",
		int(_controller.call("get_selected_index")) == sel_before_drag,
		"%d -> %d" % [sel_before_drag, int(_controller.call("get_selected_index"))])
	_check("middle drag issues no command",
		str(_controller.call("last_navigation")) == nav_before_drag,
		"last_navigation unchanged")
	var cam_after_release: Vector2 = _controller.call("camera_position")
	_motion(Vector2(700, 420), Vector2(-120, -60))
	await _wait_frames(3)
	_check("the camera stops when the middle button is released",
		_controller.call("camera_position").distance_to(cam_after_release) <= 0.01,
		"%s -> %s" % [str(cam_after_release), str(_controller.call("camera_position"))])
	await _shot("cam_05_dragged")
	# drag back so later checks work from the initial view
	await _drag(drag_from, drag_from - (drag_to - drag_from))

	# --- 6. wheel zoom anchored at the cursor ------------------------------
	var cursor: Vector2 = Vector2(820, 300)
	var zoom_before: float = float(_controller.call("camera_zoom"))
	var world_before: Vector2 = _controller.call("screen_to_world", cursor)
	await _wheel(cursor, true)
	var zoom_in: float = float(_controller.call("camera_zoom"))
	var world_after: Vector2 = _controller.call("screen_to_world", cursor)
	_say("wheel up zoom %.4f -> %.4f, world under cursor %s -> %s" % [
		zoom_before, zoom_in, str(world_before), str(world_after)])
	_check("wheel up zooms in by one step", absf(zoom_in - zoom_before * 1.15) <= 0.01,
		"%.4f -> %.4f" % [zoom_before, zoom_in])
	_check("the world point under the cursor stays put when zooming in",
		world_after.distance_to(world_before) <= 0.05,
		"%s -> %s (delta %.5f)" % [str(world_before), str(world_after),
			world_after.distance_to(world_before)])
	var world_before_out: Vector2 = _controller.call("screen_to_world", cursor)
	await _wheel(cursor, false)
	var zoom_out: float = float(_controller.call("camera_zoom"))
	var world_after_out: Vector2 = _controller.call("screen_to_world", cursor)
	_check("wheel down zooms back out by one step", absf(zoom_out - zoom_before) <= 0.01,
		"%.4f -> %.4f" % [zoom_in, zoom_out])
	_check("the world point under the cursor stays put when zooming out",
		world_after_out.distance_to(world_before_out) <= 0.05,
		"%s -> %s" % [str(world_before_out), str(world_after_out)])
	_check("zooming does not change the selection",
		int(_controller.call("get_selected_index")) == sel_before_drag,
		"selected=%d" % int(_controller.call("get_selected_index")))
	_check("zooming issues no command",
		str(_controller.call("last_navigation")) == nav_before_drag,
		"last_navigation unchanged")
	await _shot("cam_06_zoomed")

	for i in 24:
		await _wheel(cursor, true)
	var zoom_max: float = float(_controller.call("camera_zoom"))
	_check("zoom clamps at CAMERA_ZOOM_MAX (3.0)", absf(zoom_max - 3.0) <= 0.0001,
		"%.5f" % zoom_max)
	await _shot("cam_07_zoom_max")
	for i in 40:
		await _wheel(cursor, false)
	var zoom_min: float = float(_controller.call("camera_zoom"))
	_check("zoom clamps at CAMERA_ZOOM_MIN (0.5)", absf(zoom_min - 0.5) <= 0.0001,
		"%.5f" % zoom_min)
	await _shot("cam_08_zoom_min")

	await _normalise_camera()
	_say("after normalisation camera=%s zoom=%.4f" % [
		str(_controller.call("camera_position")), float(_controller.call("camera_zoom"))])

	# --- 7. F is a one-shot focus, not a follow ---------------------------
	await _click(_screen_of(_controller.call("colonist_positions")[0]), MOUSE_BUTTON_LEFT,
		"select colonist 0 for F")
	var focus_target: Vector2 = _controller.call("colonist_positions")[0]
	_key_event(KEY_F, true)
	await _wait_frames(3)
	_key_event(KEY_F, false)
	await _wait_frames(2)
	var after_f: Vector2 = _controller.call("camera_position")
	_check("F centres the camera on the selected colonist",
		after_f.distance_to(focus_target) <= 1.0,
		"camera=%s colonist=%s" % [str(after_f), str(focus_target)])
	_check("F does not enable continuous follow",
		not bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s" % str(_controller.call("camera_follow_enabled")))
	await _shot("cam_09_focus")

	var walk_from_f: Vector2 = _controller.call("colonist_positions")[0]
	await _click(_screen_of(walk_from_f + Vector2(-80, 64)), MOUSE_BUTTON_RIGHT, "move after F")
	await _wait_until_colonist_moves(0, walk_from_f, 240)
	# Let the whole walk finish: the point of this check is that the camera stays
	# put for the entire trip, not just for the first few pixels.
	await _wait_until_colonist_idle(0, 240)
	var walk_after_f: Vector2 = _controller.call("colonist_positions")[0]
	_check("the colonist walks after F", walk_after_f.distance_to(walk_from_f) > 4.0,
		"%s -> %s" % [str(walk_from_f), str(walk_after_f)])
	_check("the camera stays where F left it after the colonist walks",
		_controller.call("camera_position").distance_to(after_f) <= TOL_POS,
		"%s -> %s" % [str(after_f), str(_controller.call("camera_position"))])

	# --- 7b. F clears a follow that is already running (review follow-up) --
	# Section 7 covers the default path (follow off). This one starts from an
	# explicitly enabled follow and walks the colonist while it is on, so the
	# camera is observably being carried by the colonist before F, and provably
	# is not afterwards.
	_controller.call("set_camera_follow", true)
	_check("follow can be enabled for the F-focus test",
		bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s" % str(_controller.call("camera_follow_enabled")))
	var follow_start: Vector2 = _controller.call("colonist_positions")[0]
	var cam_before_follow_walk: Vector2 = _controller.call("camera_position")
	_check("an enabled follow snaps the camera to the selection",
		cam_before_follow_walk.distance_to(follow_start) <= 1.0,
		"%s vs %s" % [str(cam_before_follow_walk), str(follow_start)])
	var followed_walk: bool = await _command_walk(0, [Vector2(80, -56), Vector2(72, 64),
		Vector2(-80, -64)])
	_check("the colonist accepts a move while follow is on", followed_walk,
		"last_navigation=%s" % str(_controller.call("last_navigation")))
	if followed_walk:
		await _wait_until_colonist_moves(0, follow_start, 240)
		await _wait_until_colonist_idle(0, 240)
	var followed_pos: Vector2 = _controller.call("colonist_positions")[0]
	var cam_while_following: Vector2 = _controller.call("camera_position")
	_say("follow walk %s -> %s, camera %s -> %s" % [str(follow_start), str(followed_pos),
		str(cam_before_follow_walk), str(cam_while_following)])
	_check("the camera tracked the colonist while follow was on",
		followed_pos.distance_to(follow_start) > 4.0
			and cam_while_following.distance_to(cam_before_follow_walk) > 4.0,
		"colonist moved %.2f, camera moved %.2f" % [followed_pos.distance_to(follow_start),
			cam_while_following.distance_to(cam_before_follow_walk)])

	var focus_spot: Vector2 = _controller.call("colonist_positions")[0]
	_key_event(KEY_F, true)
	await _wait_frames(3)
	_key_event(KEY_F, false)
	await _wait_frames(2)
	var after_f_follow: Vector2 = _controller.call("camera_position")
	_say("F while following: camera=%s colonist=%s follow=%s" % [
		str(after_f_follow), str(focus_spot),
		str(_controller.call("camera_follow_enabled"))])
	_check("F centres the camera on the colonist while follow is running",
		after_f_follow.distance_to(focus_spot) <= 1.0,
		"camera=%s colonist=%s" % [str(after_f_follow), str(focus_spot)])
	_check("F turns the running follow off",
		not bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s" % str(_controller.call("camera_follow_enabled")))
	await _shot("cam_09b_focus_clears_follow")

	var walk_from_focused: Vector2 = _controller.call("colonist_positions")[0]
	var moved_after_focus: bool = await _command_walk(0, [Vector2(-96, 72), Vector2(64, 88),
		Vector2(-72, -56)])
	_check("the colonist accepts a move after the F focus cleared follow", moved_after_focus,
		"last_navigation=%s" % str(_controller.call("last_navigation")))
	if moved_after_focus:
		await _wait_until_colonist_moves(0, walk_from_focused, 240)
		await _wait_until_colonist_idle(0, 240)
	var walk_after_focused: Vector2 = _controller.call("colonist_positions")[0]
	_say("after the F focus: colonist %s -> %s, camera %s -> %s" % [
		str(walk_from_focused), str(walk_after_focused), str(after_f_follow),
		str(_controller.call("camera_position"))])
	_check("the colonist walks away after the F focus",
		walk_after_focused.distance_to(walk_from_focused) > 4.0,
		"%s -> %s" % [str(walk_from_focused), str(walk_after_focused)])
	_check("the camera stays at the F focus spot after that walk",
		_controller.call("camera_position").distance_to(after_f_follow) <= TOL_POS,
		"%s -> %s" % [str(after_f_follow), str(_controller.call("camera_position"))])

	# --- 8. manual pan / zoom clear an explicitly enabled follow ----------
	_controller.call("set_camera_follow", true)
	_check("follow can be enabled explicitly", bool(_controller.call("camera_follow_enabled")), "")
	var follow_selected: Vector2 = _controller.call("colonist_positions")[
		int(_controller.call("get_selected_index"))]
	_check("explicit follow snaps to the selection",
		_controller.call("camera_position").distance_to(follow_selected) <= 1.0,
		"%s vs %s" % [str(_controller.call("camera_position")), str(follow_selected)])
	await _hold_keys([KEY_D], 6)
	_check("keyboard pan clears the follow state",
		not bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s" % str(_controller.call("camera_follow_enabled")))

	_controller.call("set_camera_follow", true)
	await _wheel(Vector2(700, 360), true)
	_check("zoom clears the follow state",
		not bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s" % str(_controller.call("camera_follow_enabled")))

	_controller.call("set_camera_follow", true)
	await _drag(Vector2(500, 320), Vector2(560, 350))
	_check("middle drag clears the follow state",
		not bool(_controller.call("camera_follow_enabled")),
		"camera_follow_enabled=%s" % str(_controller.call("camera_follow_enabled")))

	# --- 9. off-screen work still completes and releases its pins ---------
	await _off_screen_work_test()

	_write_report()
	get_tree().quit(0 if _failure_count() == 0 else 2)


## Requirement 9 + 10: pan more than one chunk away from a colonist that is
## mining, let the cycle finish, and check both the outcome and the simulation
## pins. All camera motion is real input again.
func _off_screen_work_test() -> void:
	await _normalise_camera()
	# Instant walking and short work cycles only shorten the run; no rule changes.
	_controller.call("set_colonist_speed", 0, 240.0)
	# Slow enough that the job is demonstrably still running after the pan, fast
	# enough that the whole evidence run stays short. 1.5 s per cycle, and the
	# ore picked below has at least two cycles left.
	for colonist in _controller.get_node("Colonists").get_children():
		if colonist.has_method("set_work_period"):
			colonist.call("set_work_period", 1.5)
	await _click(_screen_of(_controller.call("colonist_positions")[0]), MOUSE_BUTTON_LEFT,
		"select colonist 0 for off-screen work")

	var ore_tile: Vector2i = _order_nearest_mine()
	if ore_tile == Vector2i(-9999, -9999):
		_check("off-screen work: a reachable mineable ore tile exists", false,
			"no accepted mine order within 8 tiles of colonist 0")
		return
	var work_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(ore_tile)
	var colonist0: Node = _controller.get_node("Colonists").get_child(0)
	var started: bool = await _wait_until_working(colonist0, 600)
	_check("the colonist reached the ore and started working", started,
		"has_move_target=%s has_work_target=%s" % [str(colonist0.get("has_move_target")),
			str(colonist0.get("has_work_target"))])
	if not started:
		return
	var remaining_before: int = _ore_remaining(ore_tile)
	var pins_while_working: Array = _controller.call("pinned_chunk_keys")
	_say("pins while working=%s work_chunk=%s remaining=%d" % [
		str(pins_while_working), str(work_chunk), remaining_before])
	_check("the working chunk is pinned while the job runs",
		pins_while_working.has(ChunkCoordsScript.chunk_key(work_chunk)),
		"pins=%s work_chunk=%s" % [str(pins_while_working), str(work_chunk)])

	# ~1 s of D plus two 300 px drags: well over one 32-tile chunk (512 px).
	await _hold_keys([KEY_D], 60)
	await _drag(Vector2(420, 300), Vector2(120, 300))
	await _drag(Vector2(420, 300), Vector2(120, 300))
	var camera_pos: Vector2 = _controller.call("camera_position")
	var camera_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(
		ExplorationScript.world_pos_to_tile(camera_pos))
	_say("camera moved to %s (chunk %s), work chunk %s" % [
		str(camera_pos), str(camera_chunk), str(work_chunk)])
	_check("the camera is off the work chunk while the job runs", camera_chunk != work_chunk,
		"camera_chunk=%s work_chunk=%s" % [str(camera_chunk), str(work_chunk)])
	await _shot("cam_10_offscreen_work")
	_check("the job is still running while the camera is away",
		bool(colonist0.get("has_work_target")),
		"has_work_target=%s (the ore had %d cycles left)" % [
			str(colonist0.get("has_work_target")), remaining_before])

	var frames: int = 0
	while frames < 1200:
		await get_tree().process_frame
		frames += 1
		if not bool(colonist0.get("has_work_target")):
			break
	var remaining_after: int = int(_ore_remaining(ore_tile))
	_say("ore remaining %d -> %d after %d frames off-screen" % [
		remaining_before, remaining_after, frames])
	_check("the off-screen mining cycle still produced ore",
		remaining_after < remaining_before,
		"%d -> %d (frames=%d)" % [remaining_before, remaining_after, frames])
	_check("the off-screen job finished instead of hanging",
		not bool(colonist0.get("has_work_target")),
		"has_work_target=%s after %d frames" % [str(colonist0.get("has_work_target")), frames])

	await _wait_frames(8)
	var pins_after: Array = _controller.call("pinned_chunk_keys")
	_say("pins after the job finished=%s" % str(pins_after))
	_check("finished work releases its chunk pins", pins_after.is_empty(), str(pins_after))
	await _shot("cam_11_after_work")


## Scan the visible ring around colonist 0 and place the first mine order the
## controller accepts. Returns Vector2i(-9999,-9999) when nothing was accepted.
func _order_nearest_mine() -> Vector2i:
	var positions: Array = _controller.call("colonist_positions")
	var start: Vector2i = ExplorationScript.world_pos_to_tile(positions[0])
	var candidates: Array = []
	for dy in range(-8, 9):
		for dx in range(-8, 9):
			var tile: Vector2i = Vector2i(start.x + dx, start.y + dy)
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			if not bool(_controller.call("is_mineable_ore", tile)):
				continue
			candidates.append({"tile": tile, "remaining": _ore_remaining(tile),
				"order": abs(dx) + abs(dy), "x": tile.x, "y": tile.y})
	# Most cycles left first (so the job is still running after the pan), then
	# closest, then a fixed coordinate order so the pick is deterministic.
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["remaining"]) != int(b["remaining"]):
			return int(a["remaining"]) > int(b["remaining"])
		if int(a["order"]) != int(b["order"]):
			return int(a["order"]) < int(b["order"])
		if int(a["y"]) != int(b["y"]):
			return int(a["y"]) < int(b["y"])
		return int(a["x"]) < int(b["x"]))
	var tried: int = 0
	for candidate in candidates:
		tried += 1
		if bool(_controller.call("command_selected_mine", candidate["tile"] as Vector2i)):
			return candidate["tile"] as Vector2i
		if tried >= 6:
			break
	return Vector2i(-9999, -9999)


func _ore_remaining(tile: Vector2i) -> int:
	var info: Dictionary = _controller.call("surface_ore_info", tile)
	if info.is_empty():
		return 0
	return int(info.get("remaining", 0))


## --- camera housekeeping (still real input) -------------------------------

## Bring zoom back to ~1.0 with the wheel, then translate the camera back to
## where it started with a middle drag. Every step goes through the input path.
func _normalise_camera() -> void:
	var centre: Vector2 = get_viewport().get_visible_rect().size * 0.5
	var guard: int = 0
	while float(_controller.call("camera_zoom")) < 0.95 and guard < 40:
		await _wheel(centre, true)
		guard += 1
	guard = 0
	while float(_controller.call("camera_zoom")) > 1.05 and guard < 40:
		await _wheel(centre, false)
		guard += 1
	var drift: Vector2 = _controller.call("camera_position") - _start_camera
	if drift.length() <= 0.25:
		return
	var zoom: float = float(_controller.call("camera_zoom"))
	var end_point: Vector2 = centre + drift * zoom
	end_point = Vector2(clampf(end_point.x, 4.0, 1276.0), clampf(end_point.y, 4.0, 716.0))
	_say("normalise: drift=%s drag %s -> %s" % [str(drift), str(centre), str(end_point)])
	await _drag(centre, end_point)


## --- input helpers ---------------------------------------------------------

func _key_event(keycode: int, pressed: bool) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


## Hold one or more keys for a fixed number of frames and return the camera
## displacement, plus the frame time accumulated over the same frames so the
## expected distance can be computed from the clock the game itself used.
func _hold_keys(keys: Array, frames: int) -> Vector2:
	var before: Vector2 = _controller.call("camera_position")
	var elapsed: float = 0.0
	for key in keys:
		_key_event(int(key), true)
	for i in frames:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
	for key in keys:
		_key_event(int(key), false)
	await get_tree().process_frame
	_last_hold_seconds = elapsed
	return _controller.call("camera_position") - before


func _mouse_button(pos: Vector2, index: MouseButton, pressed: bool) -> void:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = index
	ev.pressed = pressed
	if pressed:
		ev.button_mask = _mask_of(index)
	get_viewport().push_input(ev, true)


func _mask_of(index: MouseButton) -> int:
	match index:
		MOUSE_BUTTON_LEFT:
			return MOUSE_BUTTON_MASK_LEFT
		MOUSE_BUTTON_RIGHT:
			return MOUSE_BUTTON_MASK_RIGHT
		MOUSE_BUTTON_MIDDLE:
			return MOUSE_BUTTON_MASK_MIDDLE
	return 0


func _motion(pos: Vector2, relative: Vector2, mask: int = MOUSE_BUTTON_MASK_MIDDLE) -> void:
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	ev.relative = relative
	ev.button_mask = mask
	get_viewport().push_input(ev, true)


func _wheel(pos: Vector2, up: bool) -> void:
	var index: MouseButton = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	_mouse_button(pos, index, true)
	_mouse_button(pos, index, false)
	await get_tree().process_frame


func _click(pos: Vector2, index: MouseButton, label: String = "") -> void:
	_mouse_button(pos, index, true)
	await get_tree().process_frame
	_mouse_button(pos, index, false)
	await get_tree().process_frame
	if label != "":
		_say("click %s at %s (button %d)" % [label, str(pos), int(index)])


func _drag(from: Vector2, to: Vector2, steps: int = 8) -> void:
	_mouse_button(from, MOUSE_BUTTON_MIDDLE, true)
	await get_tree().process_frame
	var previous: Vector2 = from
	for i in steps:
		var t: float = float(i + 1) / float(steps)
		var p: Vector2 = from.lerp(to, t)
		_motion(p, p - previous)
		previous = p
		await get_tree().process_frame
	_mouse_button(to, MOUSE_BUTTON_MIDDLE, false)
	await get_tree().process_frame


## --- helpers --------------------------------------------------------------

func _screen_of(world_pos: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform() * world_pos


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until_colonist_idle(index: int, max_frames: int) -> void:
	for i in max_frames:
		await get_tree().process_frame
		if not bool((_controller.get_node("Colonists").get_child(index) as Object).get("has_move_target")):
			return


## Right-click move via real input, retrying the offsets in order until the
## navigation service accepts one. Keeps the check about the camera rather than
## about whether one particular tile happens to be walkable.
func _command_walk(index: int, offsets: Array) -> bool:
	var from: Vector2 = _controller.call("colonist_positions")[index]
	for offset in offsets:
		await _click(_screen_of(from + (offset as Vector2)), MOUSE_BUTTON_RIGHT,
			"move by %s" % str(offset))
		var nav: Dictionary = _controller.call("last_navigation")
		if bool(nav.get("ok", false)):
			return true
		_say("move by %s refused: %s" % [str(offset), str(nav.get("reason"))])
	return false


func _wait_until_working(colonist: Node, max_frames: int) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(colonist.get("has_work_target")) and not bool(colonist.get("has_move_target")):
			return true
	return false


func _wait_until_colonist_moves(index: int, from_pos: Vector2, max_frames: int) -> void:
	for i in max_frames:
		await get_tree().process_frame
		if (_controller.call("colonist_positions")[index] as Vector2).distance_to(from_pos) > 4.0:
			return


func _same_positions(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if (a[i] as Vector2).distance_to(b[i] as Vector2) > 0.01:
			return false
	return true


func _colonists_idle() -> Dictionary:
	var detail: Array = []
	var idle: bool = true
	for child in _controller.get_node("Colonists").get_children():
		var c: Object = child
		var busy: bool = bool(c.get("has_move_target")) or bool(c.get("has_work_target"))
		if busy:
			idle = false
		detail.append("%s move=%s work=%s" % [str(c.get("stable_id")),
			str(c.get("has_move_target")), str(c.get("has_work_target"))])
	return {"idle": idle, "detail": ", ".join(detail)}


func _ratio_ok(measured: float, expected: float) -> bool:
	if expected <= 0.0:
		return false
	return absf(measured / expected - 1.0) <= TOL_RATIO


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks.append({"name": name, "ok": ok, "detail": detail})
	if not ok:
		_say("FAIL " + name + (" | " + detail if detail != "" else ""))


func _note(text: String) -> void:
	_notes.append(text)
	_say("NOTE " + text)


func _say(text: String) -> void:
	print("[CAMERA] " + text)


func _failure_count() -> int:
	var count: int = 0
	for entry in _checks:
		if not bool(entry["ok"]):
			count += 1
	return count


func _shot(name: String) -> void:
	if not _shots:
		return
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	if image == null:
		_note("screenshot %s could not be captured" % name)
		return
	var path: String = _out_dir.path_join(name + ".png")
	var err: int = image.save_png(path)
	_say("shot %s -> %s (err=%d, %dx%d)" % [name, path, err, image.get_width(), image.get_height()])


func _write_report() -> void:
	var failed: Array = []
	for entry in _checks:
		if not bool(entry["ok"]):
			failed.append(entry["name"])
	var report: Dictionary = {
		"head": _head,
		"engine": Engine.get_version_info().get("string", "unknown"),
		"os": OS.get_name(),
		"os_version": OS.get_version(),
		"viewport": str(get_viewport().get_visible_rect().size),
		"camera_pan_speed": float(_controller.get("camera_pan_speed")) if _controller != null and _controller.get("camera_pan_speed") != null else -1.0,
		"duration_ms": Time.get_ticks_msec() - _start_msec,
		"total": _checks.size(),
		"passed": _checks.size() - failed.size(),
		"failures": failed,
		"checks": _checks,
		"notes": _notes,
	}
	var path: String = _out_dir.path_join("camera_gui_report.json")
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "  "))
		file.close()
		_say("report -> " + path)
	else:
		_say("report could not be written to " + path)
	_say("SUMMARY passed=%d total=%d failures=%d" % [
		report["passed"], report["total"], failed.size()])
