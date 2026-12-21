extends SceneTree

## Opt-in two real writer processes. Red means both crossed the check/rename
## gap and B overwrote A, not a failure of the sequential-protection fixture.
const Save := preload("res://scripts/world/world_save.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const SLOT := "colony_1"
const COORD := "user://uf-writer-race"
const MARKER := "UF_TWO_WRITER_SLOT outcome="


class BarrierSave extends Save:
	var lane := ""
	var checks := 0
	var timed_out := false

	func _disk_base_matches(expected: String) -> bool:
		var matches := super._disk_base_matches(expected)
		checks += 1
		if matches and checks == 2:
			if not _write_marker(COORD.path_join("checked_" + lane), "yes") \
					or not _wait_file(COORD.path_join("allow_" + lane), 30000):
				timed_out = true
				return false
		return matches

	static func _write_marker(path: String, value: String) -> bool:
		var file := FileAccess.open(path + ".part", FileAccess.WRITE)
		if file == null:
			return false
		file.store_string(value)
		file.flush()
		var ok := file.get_error() == OK
		file.close()
		return ok and DirAccess.rename_absolute(path + ".part", path) == OK

	static func _wait_file(path: String, timeout_ms: int) -> bool:
		var limit := Time.get_ticks_msec() + timeout_ms
		while Time.get_ticks_msec() < limit:
			if FileAccess.file_exists(path):
				return true
			OS.delay_msec(10)
		return false


func isolated_home() -> bool:
	# This probe intentionally starts with the exact Linux guard. A Windows
	# equivalent must be separately verified, not silently relaxed here.
	return OS.get_name() == "Linux" and DisplayServer.get_name() == "headless" \
		and not Guard.exact_home("uf-two-writer.").is_empty()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not isolated_home():
		quit(2)
		return
	if args == PackedStringArray(["--uf-two-writer"]):
		controller()
	elif args.size() == 3 and args[0] == "--uf-two-writer-child" and args[1] in ["a", "b"]:
		worker(args[1], args[2])
	else:
		quit(2)


func controller() -> void:
	if DirAccess.dir_exists_absolute("user://saves") or DirAccess.dir_exists_absolute(COORD) \
			or DirAccess.make_dir_absolute(COORD) != OK:
		finish("setup_failed", 2)
		return
	var owner := "%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var seed := Save.new(SLOT)
	if not BarrierSave._write_marker(COORD.path_join("owner"), owner) \
			or not seed.save_world(Vector2i.ZERO, 10.0, {}):
		finish("setup_failed", 2)
		return
	var pids: Array[int] = []
	for lane in ["a", "b"]:
		var pid := OS.create_process(OS.get_executable_path(), PackedStringArray([
			"--headless", "--audio-driver", "Dummy", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://scripts/world/test_stale_slot_two_writers.gd", "--",
			"--uf-two-writer-child", lane, owner]))
		if pid <= 0:
			stop_children(pids)
			finish("setup_failed", 2)
			return
		pids.append(pid)
	if not BarrierSave._wait_file(COORD.path_join("loaded_a"), 24000) \
			or not BarrierSave._wait_file(COORD.path_join("loaded_b"), 24000) \
			or not BarrierSave._write_marker(COORD.path_join("go"), "yes") \
			or not BarrierSave._wait_file(COORD.path_join("checked_a"), 18000):
		stop_children(pids)
		finish("first_writer_did_not_reach_check", 2)
		return
	# Both writers were released from the same read baseline. Grant A first
	# only after giving B a bounded opportunity to cross the last check.
	var both_checked := BarrierSave._wait_file(COORD.path_join("checked_b"), 5000)
	if not BarrierSave._write_marker(COORD.path_join("allow_a"), "yes") \
			or not BarrierSave._wait_file(COORD.path_join("result_a"), 15000) \
			or FileAccess.get_file_as_string(COORD.path_join("result_a")) != "committed":
		stop_children(pids)
		finish("first_writer_failed", 2)
		return
	var hash_a := FileAccess.get_sha256(seed.save_path())
	if hash_a.is_empty() or not BarrierSave._write_marker(COORD.path_join("allow_b"), "yes") \
			or not BarrierSave._wait_file(COORD.path_join("result_b"), 15000):
		stop_children(pids)
		finish("second_writer_did_not_finish", 2)
		return
	var b_outcome := FileAccess.get_file_as_string(COORD.path_join("result_b"))
	var loaded := Save.new(SLOT).load_world()
	var time := float(loaded.get("world_time", -1.0))
	var unchanged := FileAccess.get_sha256(seed.save_path()) == hash_a
	if both_checked and b_outcome == "committed" and loaded.get("ok", false) \
			and time == 30.0 and not unchanged:
		finish("interleaved_overwrite_reproduced", 1)
	elif b_outcome == "old_or_busy_rejected" and loaded.get("ok", false) \
			and time == 20.0 and unchanged:
		finish("interleaved_old_write_rejected", 0)
	else:
		finish("unexpected_result", 2)


func worker(lane: String, owner: String) -> void:
	if FileAccess.get_file_as_string(COORD.path_join("owner")) != owner or owner.is_empty():
		quit(2)
		return
	var session := BarrierSave.new(SLOT)
	session.lane = lane
	var loaded := session.load_world()
	if not loaded.get("ok", false) or float(loaded.get("world_time", -1.0)) != 10.0 \
			or not BarrierSave._write_marker(COORD.path_join("loaded_" + lane), "yes") \
			or not BarrierSave._wait_file(COORD.path_join("go"), 24000):
		quit(2)
		return
	# A reaches the hook first, so an eventual fail-fast lock may reject B
	# rather than A. B does not wait for A's actual commit to attempt saving.
	if lane == "b" and not BarrierSave._wait_file(COORD.path_join("checked_a"), 18000):
		quit(2)
		return
	var committed := session.save_world(Vector2i.ZERO, 20.0 if lane == "a" else 30.0, {})
	var outcome := "unexpected_failure"
	if committed:
		outcome = "committed"
	elif not session.timed_out and (session.last_save_error().contains("changed on disk") \
			or session.last_save_error().contains("already being saved")):
		outcome = "old_or_busy_rejected"
	if not BarrierSave._write_marker(COORD.path_join("result_" + lane), outcome):
		quit(2)
		return
	quit(0)


func stop_children(pids: Array[int]) -> void:
	for pid in pids:
		if OS.is_process_running(pid):
			OS.kill(pid)


func finish(outcome: String, status: int) -> void:
	print(MARKER + outcome)
	quit(status)
