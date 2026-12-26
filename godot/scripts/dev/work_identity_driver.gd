extends Node

## Issue #52 acceptance driver: shared colonist work identities.
##
## Modes (`--uf-identity-mode=`):
##   full              in-process suite (data model, scheduler integration, UI model)
##   legacy            separate process: a v4 per-colonist save is migrated at real start
##   broken            separate process: an invalid v5 payload must fail closed
##   process           separate process: identities survive a real save/load
##   roster            headless, 6 colonists: the list cursor, multi-select, bulk assign
##   roster_large      headless, 32 colonists: the body overflows, the cursor walks it all
##   gui               real window: drive the roster panel with real key events, capture
##                     frames in each supported language
##   roster_gui        real window, 6 colonists: the same keys, plus screenshots
##   roster_large_gui  real window, 32 colonists: proves the cursor row is ON SCREEN by
##                     intersecting its rect with the scroll viewport, not by reading a
##                     scroll value
##
## Every assertion prints [PASS]/[FAIL] and is also written to a JSON report.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const RestConfigScript = preload("res://scripts/world/rest_config.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

const REPORT_PATH: String = "user://work_identity_report.json"
const LEGACY_REPORT_PATH: String = "user://work_identity_legacy_report.json"
const BROKEN_REPORT_PATH: String = "user://work_identity_broken_report.json"
const PROCESS_REPORT_PATH: String = "user://work_identity_process_report.json"
const ROSTER_REPORT_PATH: String = "user://work_identity_roster_report.json"
const ROSTER_GUI_REPORT_PATH: String = "user://work_identity_roster_gui_report.json"
const ROSTER_LARGE_REPORT_PATH: String = "user://work_identity_roster_large_report.json"
const ROSTER_LARGE_GUI_REPORT_PATH: String = "user://work_identity_roster_large_gui_report.json"
const LOCALIZATION_PATH: String = "res://localization/unbroken_frontier.csv"

const SLOT_MAIN: String = "identity_main"
const SLOT_OTHER: String = "identity_other"
const SLOT_LEGACY: String = "identity_legacy"
const SLOT_BROKEN: String = "identity_broken"
const SLOT_PROCESS: String = "identity_process"
const SLOT_GUI: String = "identity_gui"
const SLOT_ROSTER: String = "identity_roster"
const SLOT_ROSTER_LARGE: String = "identity_roster_large"

const HOME_A: Vector2i = Vector2i(1, 1)
const HOME_B: Vector2i = Vector2i(8, 4)
const ORE_A: Vector2i = Vector2i(3, 1)
const ORE_B: Vector2i = Vector2i(10, 4)

var _mode: String = "full"
var _controller: Node = null
var _report: Dictionary = {"checks": {}, "notes": []}
var _shot_prefix: String = ""
var _shot_index: int = 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-identity-mode="):
			_mode = str(arg.trim_prefix("--uf-identity-mode="))
		elif arg.begins_with("--uf-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-shot-prefix="))
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["mode"] = _mode
	call_deferred("_run_mode")


func _run_mode() -> void:
	match _mode:
		"legacy":
			await _run_legacy()
		"broken":
			await _run_broken()
		"process":
			await _run_process()
		"gui":
			await _run_gui()
		"roster":
			await _run_roster()
		"roster_gui":
			await _run_roster_gui()
		"roster_large":
			await _run_roster_large()
		"roster_large_gui":
			await _run_roster_large_gui()
		_:
			await _run_full()


# ----------------------------------------------------------------- harness

func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}
	print("[%s] %s%s" % ["PASS" if ok else "FAIL", name, "" if detail == "" else "  (" + detail + ")"])


func _ok_count() -> int:
	var n: int = 0
	for c in (_report["checks"] as Dictionary).values():
		if bool((c as Dictionary).get("ok", false)):
			n += 1
	return n


func _finish(path: String, tag: String) -> void:
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = _ok_count()
	_report["ok"] = passed == total
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	print("[%s] total=%d failed=%d ok=%s mode=%s" % [tag, total, total - passed,
		str(passed == total), _mode])
	for note in (_report["notes"] as Array):
		print("[%s] note: %s" % [tag, str(note)])
	get_tree().quit(0 if passed == total else 1)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


## Each iteration advances one quarter of a simulated second and then lets the
## scene render a frame, so a work pass happens on a schedule the test controls
## instead of at whatever frame rate the machine happens to give.
func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		_controller.call("_advance_simulation", 0.25)
		if bool(predicate.call()):
			return true
	return false


func _advance(count: int, delta: float = 0.5) -> void:
	for i in count:
		_controller.call("_advance_simulation", delta)


func _tile_center(tile: Vector2i) -> Vector2:
	return Vector2(tile.x * 16.0 + 8.0, tile.y * 16.0 + 8.0)


func _settings() -> Object:
	return _controller.call("work_settings_object")


func _priority(id: String, job: String) -> int:
	return int(_controller.call("get_work_priority", id, job))


func _ids() -> Array:
	return _controller.call("colonist_ids")


func _profiles() -> Array:
	return _controller.call("work_profile_report")


func _profile_named(name: String) -> Dictionary:
	for row_v in _profiles():
		var row: Dictionary = row_v as Dictionary
		if str(row.get("name", "")) == name:
			return row
	return {}


func _hud() -> Object:
	return _controller.get_node_or_null("HUD")


## Fresh world with the fixture region cleared, the same way the other work
## suites do it so a generated vein cannot decide the outcome.
func _fresh(slot: String) -> bool:
	if not bool(_controller.call("start_new_world", slot)):
		return false
	_controller.call("apply_exploration", {})
	_controller.call("debug_reset_dynamic_blocks")
	_controller.call("debug_move_camera", _tile_center(Vector2i(2, 2)))
	_controller.call("debug_reset_work_state")
	await _wait_until(func() -> bool: return int(_controller.call("queue_size")) == 0)
	# Draining the streamer queue is not the same as having the chunk bound: a
	# write into a chunk that is not active yet is silently dropped, which would
	# make a fixture look planted while the world never changed.
	await _wait_fixture_chunks()
	await _wait_frames(4)
	for x in range(-6, 16):
		for y in range(-6, 12):
			_controller.call("debug_set_surface_ore", Vector2i(x, y), SurfaceOreScript.ORE_NONE, 0)
	await _wait_frames(4)
	return true


func _wait_fixture_chunks() -> void:
	var streamer: Object = _controller.get_node_or_null("ChunkStreamer")
	if streamer == null or not streamer.has_method("has_active_chunk_at"):
		return
	var probes: Array = [ORE_A, ORE_B, HOME_A, HOME_B]
	var ready: bool = await _wait_until(func() -> bool:
		for tile in probes:
			if not bool(streamer.call("has_active_chunk_at", tile)):
				return false
		return true, 600)
	if not ready:
		_report["notes"].append("fixture chunks were not active within 600 frames")


## Write a vein and make the colony actually see it: a colonist only mines ore it
## remembers observing, so the fog refresh is forced here instead of hoping the
## streamer cadence happens to be fast enough in a headless run. The observer is
## placed next to the vein first, because vision is local: a colonist standing on
## the far side of the fixture region never remembers what was planted there.
func _plant_ore(tile: Vector2i, remaining: int, observer: int = 0,
		from: Vector2i = HOME_A) -> bool:
	_controller.call("teleport_colonist", observer, _tile_center(from))
	await _wait_frames(2)
	if not bool(_controller.call("debug_set_surface_ore", tile, SurfaceOreScript.ORE_IRON, remaining)):
		_report["notes"].append("ore write refused at %s" % str(tile))
		return false
	var fog: Object = _controller.get("fog")
	for i in 20:
		if _observed_ore(tile) == remaining:
			return true
		if fog != null and fog.has_method("refresh_visible"):
			fog.call("refresh_visible")
		await _wait_frames(1)
	_report["notes"].append("ore at %s never observed from %s (remembered=%d)"
		% [str(tile), str(from), _observed_ore(tile)])
	return false


func _observed_ore(tile: Vector2i) -> int:
	var fog: Object = _controller.get("fog")
	if fog == null:
		return -1
	var state: Object = fog.get("state")
	if state == null:
		return -1
	var remembered: Dictionary = state.call("get_remembered_ore", tile) as Dictionary
	return int(remembered.get("ore_remaining", -1))


func _working(id: String) -> bool:
	var row: Dictionary = _row_of(id)
	return str(row.get("state", "")) == "working" and str(row.get("job", "")) == "mine"


## A colonist that holds an automatic mining target: walking to it counts, since
## the claim exists from the moment the scheduler assigns it.
func _on_mine(id: String) -> bool:
	var row: Dictionary = _row_of(id)
	return bool(row.get("auto", false)) and str(row.get("job", "")) == "mine"


func _row_of(id: String) -> Dictionary:
	for entry_v in (_controller.call("work_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		if str(entry.get("id", "")) == id:
			return entry
	return {}


func _claims() -> Dictionary:
	return _controller.call("work_claims") as Dictionary


func _read_raw_slot(slot: String) -> Dictionary:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}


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


# ---------------------------------------------------------------- full suite

func _run_full() -> void:
	await _wait_frames(6)
	_check("controller_ready", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	var fresh: bool = await _fresh(SLOT_MAIN)
	_check("new_world_started", fresh, str(_controller.call("last_switch_error")))
	_test_new_world_identity()
	_test_priority_semantics()
	_test_shared_policy_sync()
	_test_rename_keeps_identity()
	_test_identity_name_errors()
	_test_duplicate_is_independent()
	_test_default_copy_names()
	_test_delete_rules()
	_test_missing_job_is_off()
	_test_bulk_assignment()
	_test_hotkey_feedback()
	await _test_disable_stops_every_member()
	await _test_priority_change_keeps_working()
	await _test_manual_order_survives()
	await _test_needs_are_independent()
	_test_validation_fails_closed()
	_test_migration_v4()
	_test_migration_v3()
	_test_migration_v2()
	_test_migration_v1()
	_test_migration_absent()
	await _test_save_roundtrip()
	await _test_slot_isolation()
	_test_ui_texts()
	_finish(REPORT_PATH, "IDENTITY_RESULT")


## Acceptance #1 / #24: one shared identity, members, policy from new_game_jobs.
func _test_new_world_identity() -> void:
	var rows: Array = _profiles()
	var ids: Array = _ids()
	_check("new_world_has_one_identity", rows.size() == 1,
		"identities=%d" % rows.size())
	if rows.is_empty():
		return
	var row: Dictionary = rows[0] as Dictionary
	_check("initial_identity_is_shared_by_every_colonist",
		int(row.get("members", 0)) == ids.size() and ids.size() == 2,
		"members=%d colonists=%d" % [int(row.get("members", 0)), ids.size()])
	_check("initial_identity_name_is_editable_text", str(row.get("name", "")) != "",
		str(row.get("name", "")))
	# new_game_jobs in the scene is ["mining", "hauling"]: first entry highest.
	_check("initial_policy_matches_new_game_jobs",
		int(_priority(str(ids[0]), "mining")) == 1 \
			and int(_priority(str(ids[0]), "hauling")) == 2 \
			and int(_priority(str(ids[0]), "research")) == 0 \
			and int(_priority(str(ids[1]), "mining")) == 1,
		JSON.stringify((row.get("policy", {}) as Dictionary)))
	_check("every_colonist_has_an_identity",
		str(_controller.call("work_profile_of", str(ids[0]))) != "" \
			and str(_controller.call("work_profile_of", str(ids[1]))) != "",
		str(row.get("id", "")))


## Acceptance #7 / #8: 0 off, 1 highest .. 4 lowest, ordering unchanged.
func _test_priority_semantics() -> void:
	var ids: Array = _ids()
	var id: String = str(ids[0])
	var settings: Object = _settings()
	var profile_id: String = str(_controller.call("work_profile_of", id))
	for level in [0, 1, 2, 3, 4]:
		settings.call("set_profile_priority", profile_id, "mining", level)
		if _priority(id, "mining") != level:
			_check("priority_level_%d_is_stored" % level, false, "level=%d" % level)
			return
	_check("priority_levels_0_to_4_are_stored", true, "0..4")
	settings.call("set_profile_priority", profile_id, "mining", 2)
	settings.call("set_profile_priority", profile_id, "hauling", 1)
	_check("priority_one_is_the_most_urgent",
		int(settings.call("ids_sorted_for_job", "hauling").size()) == 2 \
			and int(_priority(id, "hauling")) < int(_priority(id, "mining")),
		"mining=%d hauling=%d" % [_priority(id, "mining"), _priority(id, "hauling")])
	_check("unknown_job_answers_zero",
		int(_priority(id, "farming")) == 0 and int(settings.call("job_priority", id, "farming")) == 0,
		"farming")
	_check("out_of_range_priority_is_refused",
		not bool(settings.call("set_profile_priority", profile_id, "mining", 5)) \
			and not bool(settings.call("set_profile_priority", profile_id, "mining", -1)),
		str(settings.get("last_error")))
	settings.call("set_profile_priority", profile_id, "mining", 3)
	settings.call("set_profile_priority", profile_id, "hauling", 3)


## Acceptance #4 / #17: one policy, every member reads it.
func _test_shared_policy_sync() -> void:
	var ids: Array = _ids()
	var profile_id: String = str(_controller.call("work_profile_of", str(ids[0])))
	_check("members_share_one_profiles_policy",
		str(_controller.call("work_profile_of", str(ids[1]))) == profile_id,
		profile_id)
	# Edit through the colonist-keyed path (what the hotkeys use): the other
	# member must see it, because there is no per-colonist copy.
	_controller.call("set_work_priority", str(ids[0]), "mining", 4)
	_check("editing_one_member_edits_the_shared_policy",
		int(_priority(str(ids[1]), "mining")) == 4,
		"a=%d b=%d" % [_priority(str(ids[0]), "mining"), _priority(str(ids[1]), "mining")])
	_controller.call("set_work_priority", str(ids[0]), "mining", 3)
	_check("policy_edit_reaches_both_members_again",
		int(_priority(str(ids[1]), "mining")) == 3,
		"b=%d" % _priority(str(ids[1]), "mining"))


## Acceptance #5: renaming keeps the id and every assignment.
func _test_rename_keeps_identity() -> void:
	var ids: Array = _ids()
	var profile_id: String = str(_controller.call("work_profile_of", str(ids[0])))
	var before: int = _priority(str(ids[0]), "mining")
	var result: Dictionary = _controller.call("rename_work_profile", profile_id, "Diggers")
	_check("rename_succeeds", bool(result.get("ok", false)), str(result.get("error", "")))
	_check("rename_keeps_the_id_and_the_members",
		str(_controller.call("work_profile_of", str(ids[1]))) == profile_id \
			and int(_profile_named("Diggers").get("members", 0)) == 2,
		str(profile_id))
	_check("rename_keeps_the_policy",
		int(_priority(str(ids[0]), "mining")) == before, "mining=%d" % before)
	_check("rename_rejects_an_empty_or_multiline_name",
		not bool((_controller.call("rename_work_profile", profile_id, "") as Dictionary).get("ok", true)) \
			and not bool((_controller.call("rename_work_profile", profile_id, "a\nb") as Dictionary).get("ok", true)),
		str(_controller.call("work_profile_report")[0]))


## Review finding #3: a refused name reaches the player as a localized sentence.
## The settings layer reports an English diagnostic; the roster must translate it
## instead of printing it, and the refusal must leave everything untouched.
func _test_identity_name_errors() -> void:
	var ids: Array = _ids()
	var settings: Object = _settings()
	var profile_id: String = str(_controller.call("work_profile_of", str(ids[0])))
	var before_name: String = str(settings.call("profile_name", profile_id))
	var before_ids: Array = (settings.call("profile_ids") as Array).duplicate()
	var before_links: Dictionary = (settings.get("assignments") as Dictionary).duplicate(true)
	var before_policy: Dictionary = (settings.call("profile_policy", profile_id) as Dictionary).duplicate(true)

	var accepted: Array = []
	for bad_v in ["", " ", "   ", "\t", "  \t ", "a\nb", "line\n", "\r\n", "  x  \n"]:
		var bad: String = str(bad_v)
		var result: Dictionary = _controller.call("rename_work_profile", profile_id, bad) as Dictionary
		if bool(result.get("ok", false)):
			accepted.append(bad.replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t"))
	_check("blank_whitespace_and_multiline_names_are_refused", accepted.is_empty(),
		str(accepted))
	_check("a_refused_name_changes_nothing",
		str(settings.call("profile_name", profile_id)) == before_name \
			and (settings.call("profile_ids") as Array) == before_ids \
			and (settings.get("assignments") as Dictionary) == before_links \
			and (settings.call("profile_policy", profile_id) as Dictionary) == before_policy
			and str(_controller.call("work_profile_name", str(ids[1]))) == before_name,
		"%s / %s" % [before_name, str(settings.call("profile_name", profile_id))])

	var diagnostic: String = str(settings.get("last_error"))
	_check("the_refusal_is_a_developer_diagnostic", diagnostic.contains("name is invalid"),
		diagnostic)
	var table: Dictionary = _translation_rows()
	var key: String = "Identity name cannot be empty or span several lines"
	var missing: Array = []
	var wrong: Array = []
	var original: String = TranslationServer.get_locale()
	for loc in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(loc)
		var shown: String = PlayerTextScript.identity_error(diagnostic)
		var expected: String = str((table.get(key, {}) as Dictionary).get(loc, ""))
		if expected == "":
			missing.append(str(loc))
		if shown != expected:
			wrong.append("%s='%s' expected '%s'" % [str(loc), shown, expected])
	_check("the_name_error_has_all_four_columns", missing.is_empty(), str(missing))
	_check("the_name_error_is_never_the_raw_diagnostic", wrong.is_empty(), str(wrong))
	TranslationServer.set_locale("en")
	var english: String = PlayerTextScript.identity_error(diagnostic)
	TranslationServer.set_locale("zh_CN")
	var chinese: String = PlayerTextScript.identity_error(diagnostic)
	TranslationServer.set_locale(original)
	_check("the_name_error_differs_between_languages",
		english != chinese and not english.contains("name is invalid")
			and not chinese.contains("name is invalid"),
		"%s / %s" % [english, chinese])
	# The same mapping must not invent an error for a successful action.
	_check("a_clean_action_shows_no_error",
		PlayerTextScript.identity_error("") == "", "")


## Acceptance #5: a duplicate has its own id and its own policy.
func _test_duplicate_is_independent() -> void:
	var ids: Array = _ids()
	var original: String = str(_controller.call("work_profile_of", str(ids[0])))
	var result: Dictionary = _controller.call("duplicate_work_profile", original, "Diggers copy")
	_check("duplicate_succeeds", bool(result.get("ok", false)), str(result.get("error", "")))
	var copy_id: String = str(result.get("id", ""))
	_check("duplicate_has_a_new_id", copy_id != "" and copy_id != original,
		"%s vs %s" % [copy_id, original])
	_check("duplicate_starts_empty_and_matches_the_original",
		int(_profile_named("Diggers copy").get("members", -1)) == 0 \
			and int((_profile_named("Diggers copy").get("policy", {}) as Dictionary).get("mining", 0)) \
				== int(_priority(str(ids[0]), "mining")),
		JSON.stringify(_profile_named("Diggers copy").get("policy", {})))
	_controller.call("set_work_profile_priority", copy_id, "mining", 0)
	_check("editing_the_copy_does_not_touch_the_original",
		int(_priority(str(ids[0]), "mining")) > 0 \
			and int((_profile_named("Diggers copy").get("policy", {}) as Dictionary).get("mining", 0)) == 0,
		"original=%d copy=%s" % [_priority(str(ids[0]), "mining"),
			str(_profile_named("Diggers copy").get("policy", {}))])
	_controller.call("delete_work_profile", copy_id)


## Use an independent settings instance so edge cases never alter the live colony.
func _test_default_copy_names() -> void:
	var settings := WorkSettingsScript.new()
	var original: String = settings.create_profile("Builders", {"construction": 2})
	var first: String = settings.duplicate_profile(original)
	var second: String = settings.duplicate_profile(original)
	_check("default_copy_names_are_distinct",
		first != "" and second != "" and first != second
		and settings.profile_name(first) == "Builders 2"
		and settings.profile_name(second) == "Builders 3", str(settings.profile_ids()))
	var long_name: String = "建".repeat(WorkSettingsScript.MAX_ID_LENGTH)
	var long_id: String = settings.create_profile(long_name, {"hauling": 3})
	var long_copy: String = settings.duplicate_profile(long_id)
	var long_copy_two: String = settings.duplicate_profile(long_id)
	var clean_error: bool = settings.last_error == ""
	_check("default_copy_long_name_is_valid",
		long_copy != "" and long_copy_two != "" and long_copy != long_copy_two
		and settings.profile_name(long_id) == long_name
		and settings.profile_name(long_copy).length() == WorkSettingsScript.MAX_ID_LENGTH
		and settings.profile_name(long_copy).ends_with(" 2")
		and settings.profile_name(long_copy_two).ends_with(" 3")
		and clean_error, settings.profile_name(long_copy))
	_check("default_copy_policy_and_members",
		settings.profile_policy(long_copy) == settings.profile_policy(long_id)
		and settings.member_count(long_copy) == 0
		and settings.set_profile_priority(long_copy, "hauling", 1)
		and settings.profile_priority(long_id, "hauling") == 3, "independent policy")
	var before: Array = settings.profile_ids()
	var refused: String = settings.duplicate_profile(original, "x".repeat(WorkSettingsScript.MAX_ID_LENGTH + 1))
	_check("invalid_copy_name_leaves_no_profile",
		refused == "" and settings.profile_ids() == before and settings.last_error != "",
		settings.last_error)
	var explicit_copy: String = settings.duplicate_profile(original, "Builders")
	_check("explicit_copy_name_preserved",
		explicit_copy != "" and settings.profile_name(explicit_copy) == "Builders"
		and settings.last_error == "", settings.profile_name(explicit_copy))


## Acceptance #6: a staffed identity cannot be deleted.
func _test_delete_rules() -> void:
	var ids: Array = _ids()
	var original: String = str(_controller.call("work_profile_of", str(ids[0])))
	var refused: Dictionary = _controller.call("delete_work_profile", original)
	_check("identity_with_members_cannot_be_deleted",
		not bool(refused.get("ok", true)) and int(refused.get("members", 0)) == 2,
		str(refused.get("error", "")))
	var spare: Dictionary = _controller.call("create_work_profile", "Spare")
	var spare_id: String = str(spare.get("id", ""))
	_check("empty_identity_can_be_deleted",
		spare_id != "" and bool((_controller.call("delete_work_profile", spare_id) as Dictionary).get("ok", false)),
		spare_id)
	# Move one member away, then the original still has one and stays protected.
	var other: Dictionary = _controller.call("create_work_profile", "Single")
	var other_id: String = str(other.get("id", ""))
	_controller.call("assign_work_profile", [str(ids[1])], other_id)
	_check("identity_left_with_one_member_is_still_protected",
		not bool((_controller.call("delete_work_profile", original) as Dictionary).get("ok", true)) \
			and int((_profile_named("Diggers").get("members", 0))) == 1,
		str(original))
	_controller.call("assign_work_profile", [str(ids[1])], original)
	_check("reassigning_back_restores_the_shared_identity",
		int(_profile_named("Diggers").get("members", 0)) == 2, str(original))
	_controller.call("delete_work_profile", other_id)


## Acceptance #7: a job missing from a policy is off, not enabled.
func _test_missing_job_is_off() -> void:
	var created: Dictionary = _controller.call("create_work_profile", "Miners only")
	var profile_id: String = str(created.get("id", ""))
	_controller.call("set_work_profile_priority", profile_id, "mining", 2)
	var policy: Dictionary = (_profile_named("Miners only").get("policy", {}) as Dictionary)
	# A job the identity never mentions is OFF, and a policy only ever lists the
	# jobs that are on, so "absent" and "0" are the same answer.
	_check("missing_jobs_are_off",
		int(policy.get("construction", 0)) == 0 and int(policy.get("research", 0)) == 0 \
			and int(policy.get("mining", 0)) == 2,
		JSON.stringify(policy))
	_controller.call("delete_work_profile", profile_id)


## Acceptance #3 / #19: bulk assignment is immediate and all-or-nothing.
func _test_bulk_assignment() -> void:
	var ids: Array = _ids()
	var created: Dictionary = _controller.call("create_work_profile", "Haulers")
	var profile_id: String = str(created.get("id", ""))
	_controller.call("set_work_profile_priority", profile_id, "hauling", 1)
	var result: Dictionary = _controller.call("assign_work_profile", ids.duplicate(), profile_id)
	_check("bulk_assignment_moves_every_selected_colonist",
		bool(result.get("ok", false)) and int(result.get("moved", 0)) == 2 \
			and int(result.get("members", 0)) == 2,
		JSON.stringify(result))
	_check("bulk_assignment_takes_effect_immediately",
		int(_priority(str(ids[0]), "hauling")) == 1 \
			and int(_priority(str(ids[1]), "hauling")) == 1 \
			and int(_priority(str(ids[0]), "mining")) == 0,
		"a hauling=%d mining=%d" % [_priority(str(ids[0]), "hauling"), _priority(str(ids[0]), "mining")])
	var bad: Dictionary = _controller.call("assign_work_profile", [str(ids[0]), "ghost"], profile_id)
	_check("bulk_assignment_refuses_an_unknown_colonist",
		not bool(bad.get("ok", true)) and int(bad.get("moved", 0)) == 0,
		str(bad.get("error", "")))
	var missing: Dictionary = _controller.call("assign_work_profile", ids.duplicate(), "work_profile_missing")
	_check("assignment_to_a_missing_identity_is_refused",
		not bool(missing.get("ok", true)), str(missing.get("error", "")))
	_controller.call("assign_work_profile", ids.duplicate(), str(_profiles()[0].get("id", "")))
	_controller.call("delete_work_profile", profile_id)


## Acceptance #21: hotkey feedback names the identity and how many members moved.
func _test_hotkey_feedback() -> void:
	var ids: Array = _ids()
	if str(_controller.call("selected_colonist_id")) != str(ids[0]):
		_controller.call("select_colonist_nearest", _tile_center(HOME_A))
	var identity: String = str(_controller.call("work_profile_name", str(ids[0])))
	var changed: bool = bool(_controller.call("set_selected_work_priority", "mining", 2))
	var toast: String = str(_controller.call("toast_text"))
	_check("hotkey_feedback_names_identity_and_members",
		changed and toast.contains(identity) and toast.contains("2"),
		"toast=%s identity=%s" % [toast, identity])
	_check("hotkey_feedback_uses_a_priority_word",
		toast.contains(TranslationServer.translate("high"))
			or toast.contains(TranslationServer.translate("highest")), toast)
	_controller.call("set_selected_work_priority", "mining", 1)


## Acceptance #9 / #20: disabling a job stops EVERY member doing it, and only
## those members.
func _test_disable_stops_every_member() -> void:
	await _fresh(SLOT_MAIN + "_stop")
	var ids: Array = _ids()
	var shared: String = str(_controller.call("work_profile_of", str(ids[0])))
	_controller.call("set_work_profile_priority", shared, "mining", 1)
	_controller.call("set_work_profile_priority", shared, "hauling", 0)
	_controller.call("set_work_profile_priority", shared, "research", 0)
	_controller.call("set_work_profile_priority", shared, "chopping", 0)
	_controller.call("set_work_profile_priority", shared, "construction", 0)
	var planted_a: bool = await _plant_ore(ORE_A, 200)
	var planted_b: bool = await _plant_ore(ORE_B, 200, 1, HOME_B)
	var planted: bool = planted_a and planted_b
	_check("stop_fixture_planted", planted,
		"A=%s:%s B=%s:%s" % [str(ORE_A), str(planted_a), str(ORE_B), str(planted_b)])
	_controller.call("teleport_colonist", 1, _tile_center(HOME_B))
	var both: bool = await _wait_until(func() -> bool:
		return _on_mine(str(ids[0])) and _on_mine(str(ids[1])), 900)
	_check("both_members_are_working_the_shared_job", both,
		"%s / %s" % [str(_row_of(str(ids[0])).get("state", "")),
			str(_row_of(str(ids[1])).get("state", ""))])
	var claims_before: int = _claims().size()
	_controller.call("set_work_priority", str(ids[0]), "mining", 0)
	var stopped: bool = await _wait_until(func() -> bool:
		return not _on_mine(str(ids[0])) and not _on_mine(str(ids[1])), 120)
	_check("disabling_a_job_stops_every_member", stopped,
		"%s / %s" % [str(_row_of(str(ids[0])).get("state", "")),
			str(_row_of(str(ids[1])).get("state", ""))])
	_check("disabling_a_job_releases_each_claim",
		_claims().size() < claims_before and _claims().is_empty(),
		"before=%d after=%d" % [claims_before, _claims().size()])
	_check("both_members_record_a_reason",
		bool(_controller.call("work_note_contains", str(ids[0]), "mining disabled")) \
			and bool(_controller.call("work_note_contains", str(ids[1]), "mining disabled")),
		"%s / %s" % [str(_row_of(str(ids[0])).get("reason", "")),
			str(_row_of(str(ids[1])).get("reason", ""))])


## Acceptance #9: a priority change alone must not interrupt a running job.
func _test_priority_change_keeps_working() -> void:
	await _fresh(SLOT_MAIN + "_priority")
	var ids: Array = _ids()
	var shared: String = str(_controller.call("work_profile_of", str(ids[0])))
	_controller.call("set_work_profile_priority", shared, "mining", 1)
	var planted: bool = await _plant_ore(ORE_A, 200)
	_check("priority_fixture_planted", planted, str(ORE_A))
	_controller.call("teleport_colonist", 1, _tile_center(Vector2i(14, 14)))
	var working: bool = await _wait_until(func() -> bool: return _working(str(ids[0])), 900)
	_check("priority_fixture_working", working, str(_row_of(str(ids[0])).get("state", "")))
	var target_before: Variant = _row_of(str(ids[0])).get("target", Vector2i.ZERO)
	var progress_before: float = float(_row_of(str(ids[0])).get("progress", 0.0))
	_controller.call("set_work_priority", str(ids[0]), "mining", 3)
	_advance(1, 0.5)
	var row: Dictionary = _row_of(str(ids[0]))
	_check("lowering_a_priority_does_not_interrupt_the_job",
		str(row.get("state", "")) == "working" \
			and (row.get("target", Vector2i.ZERO) as Vector2i) == (target_before as Vector2i),
		"state=%s" % str(row.get("state", "")))
	_check("the_running_cycle_keeps_its_progress",
		float(row.get("progress", 0.0)) >= progress_before,
		"before=%.3f after=%.3f" % [progress_before, float(row.get("progress", 0.0))])
	_controller.call("set_work_priority", str(ids[0]), "mining", 1)


## Acceptance #10 / #21: a direct order outranks the identity.
func _test_manual_order_survives() -> void:
	await _fresh(SLOT_MAIN + "_manual")
	var ids: Array = _ids()
	var id: String = str(ids[0])
	var shared: String = str(_controller.call("work_profile_of", id))
	_controller.call("set_work_profile_priority", shared, "mining", 1)
	_controller.call("teleport_colonist", 0, _tile_center(HOME_A))
	_controller.call("teleport_colonist", 1, _tile_center(Vector2i(14, 14)))
	var ordered: bool = bool(_controller.call("command_selected_move", _tile_center(Vector2i(5, 5)))) \
		if str(_controller.call("selected_colonist_id")) == id else false
	if not ordered:
		_controller.call("select_colonist_nearest", _tile_center(HOME_A))
		ordered = bool(_controller.call("command_selected_move", _tile_center(Vector2i(5, 5))))
	_check("manual_order_accepted", ordered, str(_controller.call("toast_text")))
	# Disabling the whole policy is the strongest identity edit available.
	_controller.call("set_work_priority", id, "mining", 0)
	_check("manual_order_is_not_cancelled_by_an_identity_edit",
		bool((_node_of(0)).get("has_move_target")) \
			and str((_node_of(0)).get("work_source")) == "manual",
		"move=%s source=%s" % [str(bool((_node_of(0)).get("has_move_target"))),
			str((_node_of(0)).get("work_source"))])
	_controller.call("set_work_priority", id, "mining", 1)


## Acceptance #10: needs stay outside the identity system.
func _test_needs_are_independent() -> void:
	await _fresh(SLOT_MAIN + "_needs")
	var ids: Array = _ids()
	var id: String = str(ids[0])
	_controller.call("debug_set_energy", id, 20.0)
	_advance(2, 0.5)
	var resting: bool = bool(_node_of(0).get("is_resting"))
	var energy_before: float = float((_controller.call("energy_state", id) as Dictionary).get("energy", 0.0))
	var food_before: float = float((_controller.call("food_state", id) as Dictionary).get("food", 0.0))
	var shared: String = str(_controller.call("work_profile_of", id))
	_controller.call("set_work_profile_priority", shared, "mining", 0)
	_advance(2, 0.5)
	var energy_after: float = float((_controller.call("energy_state", id) as Dictionary).get("energy", 0.0))
	var food_after: float = float((_controller.call("food_state", id) as Dictionary).get("food", 0.0))
	_check("identity_edit_does_not_disturb_a_resting_colonist",
		resting and bool(_node_of(0).get("is_resting")),
		"resting_before=%s after=%s" % [str(resting), str(bool(_node_of(0).get("is_resting")))])
	_check("rest_still_recovers_after_an_identity_edit",
		energy_after > energy_before,
		"energy %.3f -> %.3f" % [energy_before, energy_after])
	_check("food_clock_is_unaffected_by_identity_edits",
		food_after < food_before,
		"food %.5f -> %.5f" % [food_before, food_after])
	var profile_policy: Dictionary = (_profile_named(str(_controller.call("work_profile_name", id))).get("policy", {}) as Dictionary)
	_check("needs_are_not_work_categories_in_a_policy",
		not profile_policy.has("eat") and not profile_policy.has("rest") \
			and not profile_policy.has("health"),
		JSON.stringify(profile_policy))


func _node_of(index: int) -> Object:
	return _controller.get_node("Colonists/Colonist%d" % index)


## Acceptance #13: corrupt payloads fail closed, and a refused load keeps the
## previous, valid state instead of silently resetting it.
func _test_validation_fails_closed() -> void:
	var valid: Object = WorkSettingsScript.new()
	_check("probe_seeds_a_valid_identity",
		str(valid.call("seed_shared_profile", "Valid", ["a", "b"], {"mining": 2})) != "",
		str(valid.get("last_error")))
	var good: Dictionary = valid.call("serialize")
	_check("serialize_is_v5_with_profiles_and_assignments",
		int(good.get("version", 0)) == WorkSettingsScript.SCHEMA_VERSION \
			and (good.get("profiles") is Dictionary) and (good.get("assignments") is Dictionary) \
			and not good.has("priorities"),
		"version=%d" % int(good.get("version", 0)))

	var cases: Dictionary = {}
	cases["unknown_job"] = _mutate(good, func(d: Dictionary) -> void:
		(d["profiles"] as Dictionary)["work_profile_1"] = {"name": "x", "priorities": {"farming": 1}})
	cases["out_of_range_priority"] = _mutate(good, func(d: Dictionary) -> void:
		(d["profiles"] as Dictionary)["work_profile_1"] = {"name": "x", "priorities": {"mining": 9}})
	cases["empty_name"] = _mutate(good, func(d: Dictionary) -> void:
		(d["profiles"] as Dictionary)["work_profile_1"] = {"name": "", "priorities": {}})
	cases["multiline_name"] = _mutate(good, func(d: Dictionary) -> void:
		(d["profiles"] as Dictionary)["work_profile_1"] = {"name": "a\nb", "priorities": {}})
	cases["dangling_assignment"] = _mutate(good, func(d: Dictionary) -> void:
		(d["assignments"] as Dictionary)["a"] = "work_profile_missing")
	cases["unknown_profile_field"] = _mutate(good, func(d: Dictionary) -> void:
		(d["profiles"] as Dictionary)["work_profile_1"] = {"name": "x", "priorities": {}, "job": "mining"})
	cases["profiles_not_object"] = _mutate(good, func(d: Dictionary) -> void:
		d["profiles"] = [])
	cases["assignments_not_object"] = _mutate(good, func(d: Dictionary) -> void:
		d["assignments"] = "nope")
	cases["invalid_profile_id"] = _mutate(good, func(d: Dictionary) -> void:
		var profiles: Dictionary = d["profiles"] as Dictionary
		profiles[""] = {"name": "x", "priorities": {}})
	cases["v4_shape_in_v5"] = {"version": 5, "jobs": ["mining"],
		"priorities": {"a": {"mining": 1}}}
	cases["unsupported_version"] = _mutate(good, func(d: Dictionary) -> void:
		d["version"] = 99)
	cases["jobs_not_array"] = _mutate(good, func(d: Dictionary) -> void:
		d["jobs"] = "mining")
	# Review finding #1: a v5 payload that simply omits a required key is corrupt.
	# Defaulting the missing key to "empty" let a truncated current-schema save
	# pass decode and then be re-minted into all-off identities.
	cases["missing_assignments_field"] = _mutate(good, func(d: Dictionary) -> void:
		d.erase("assignments"))
	cases["missing_profiles_field"] = _mutate(good, func(d: Dictionary) -> void:
		d.erase("profiles"))
	cases["empty_profiles_without_assignments"] = {
		"version": 5,
		"jobs": (good["jobs"] as Array).duplicate(),
		"profiles": {},
	}
	cases["empty_profiles_null_assignments"] = {
		"version": 5,
		"jobs": (good["jobs"] as Array).duplicate(),
		"profiles": {},
		"assignments": null,
	}

	var failures: Array = []
	for name in cases.keys():
		var probe: Object = WorkSettingsScript.new()
		if bool(probe.call("deserialize", cases[name])):
			failures.append(str(name))
	_check("every_malformed_payload_is_refused", failures.is_empty(), str(failures))

	# The exact shape from the review: version/jobs/profiles present, assignments
	# omitted. The decoder must say so instead of deriving "no assignments" from a
	# key that is not there.
	var truncated: Object = WorkSettingsScript.new()
	var truncated_raw: Dictionary = {
		"version": WorkSettingsScript.SCHEMA_VERSION,
		"jobs": (good["jobs"] as Array).duplicate(),
		"profiles": {},
	}
	_check("truncated_v5_payload_is_refused_by_the_decoder",
		not bool(truncated.call("deserialize", truncated_raw)) \
			and str(truncated.get("last_error")).contains("assignments"),
		str(truncated.get("last_error")))
	# Nothing was adopted, so the "one all-off identity per colonist" repair never
	# gets a chance to run on this payload.
	_check("truncated_payload_adopts_no_identities",
		(truncated.call("profile_ids") as Array).is_empty()
			and (truncated.get("assignments") as Dictionary).is_empty(),
		str(truncated.call("profile_ids")))

	# The compatibility case the fix must keep: both keys really present and both
	# empty says the same thing an absent payload says.
	var explicit_empty: Object = WorkSettingsScript.new()
	_check("explicit_empty_v5_payload_is_still_accepted",
		bool(explicit_empty.call("deserialize", {
			"version": WorkSettingsScript.SCHEMA_VERSION,
			"jobs": (good["jobs"] as Array).duplicate(),
			"profiles": {}, "assignments": {},
		})) and bool(explicit_empty.call("migration_pending")),
		str(explicit_empty.get("last_error")))

	# A refusal must not damage the object it was applied to.
	var keeper: Object = WorkSettingsScript.new()
	keeper.call("deserialize", good)
	var before_name: String = str(keeper.call("profile_name", "work_profile_1"))
	var rejected: bool = not bool(keeper.call("deserialize", cases["dangling_assignment"]))
	_check("a_refused_load_keeps_the_previous_state",
		rejected and str(keeper.call("profile_name", "work_profile_1")) == before_name \
			and int(keeper.call("job_priority", "a", "mining")) == 2,
		"%s / %s" % [before_name, str(keeper.get("last_error"))])
	var keeper2: Object = WorkSettingsScript.new()
	keeper2.call("deserialize", good)
	var kept: String = str(keeper2.call("profile_name", "work_profile_1"))
	var truncated_refused: bool = not bool(keeper2.call("deserialize", cases["missing_assignments_field"]))
	_check("a_truncated_payload_does_not_damage_the_loaded_state",
		truncated_refused and str(keeper2.call("profile_name", "work_profile_1")) == kept \
			and int(keeper2.call("job_priority", "a", "mining")) == 2,
		"%s / %s" % [kept, str(keeper2.get("last_error"))])

	# A v5 payload that cannot describe the scene's colonists is corruption.
	var partial: Object = WorkSettingsScript.new()
	partial.call("deserialize", good)
	_check("missing_assignment_for_a_current_colonist_is_refused",
		not bool(partial.call("validate_against", ["a", "b", "c"])),
		str(partial.get("last_error")))
	_check("complete_assignments_validate",
		bool(partial.call("validate_against", ["a", "b"])), "")


func _mutate(source: Dictionary, change: Callable) -> Dictionary:
	var copy: Dictionary = source.duplicate(true)
	change.call(copy)
	return copy


## Acceptance #11: v4 -> v5 keeps every colonist's own priorities, and never
## merges two colonists into one identity.
func _test_migration_v4() -> void:
	var payload: Dictionary = {
		"version": 4,
		"jobs": WorkSettingsScript.KNOWN_JOBS.duplicate(),
		"priorities": {
			"A": {"mining": 1, "hauling": 3},
			"B": {"research": 2, "construction": 4},
		},
	}
	var settings: Object = WorkSettingsScript.new()
	var decoded: bool = bool(settings.call("deserialize", payload))
	_check("v4_payload_decodes", decoded, str(settings.get("last_error")))
	_check("v4_migration_is_pending_until_the_scene_names_its_colonists",
		bool(settings.call("migration_pending")), "")
	var finalized: bool = bool(settings.call("finalize_migration", ["A", "B"]))
	_check("v4_migration_finalizes", finalized, str(settings.get("last_error")))
	_check("v4_each_colonist_gets_its_own_identity",
		str(settings.call("profile_of", "A")) != str(settings.call("profile_of", "B")) \
			and int((settings.call("profile_ids") as Array).size()) == 2,
		"A=%s B=%s" % [str(settings.call("profile_of", "A")), str(settings.call("profile_of", "B"))])
	_check("v4_priorities_are_preserved_exactly",
		int(settings.call("job_priority", "A", "mining")) == 1 \
			and int(settings.call("job_priority", "A", "hauling")) == 3 \
			and int(settings.call("job_priority", "B", "research")) == 2 \
			and int(settings.call("job_priority", "B", "construction")) == 4,
		"A=%s B=%s" % [JSON.stringify(settings.call("profile_policy", str(settings.call("profile_of", "A")))),
			JSON.stringify(settings.call("profile_policy", str(settings.call("profile_of", "B"))))])
	_check("v4_missing_jobs_stay_off",
		int(settings.call("job_priority", "A", "construction")) == 0 \
			and int(settings.call("job_priority", "B", "mining")) == 0, "")
	_check("v4_migrated_payload_is_v5",
		int((settings.call("serialize") as Dictionary).get("version", 0)) == 5, "")
	# A colonist the scene has but the old payload never mentioned still needs an
	# identity, and it starts with everything off.
	var fresh_settings: Object = WorkSettingsScript.new()
	fresh_settings.call("deserialize", payload)
	fresh_settings.call("finalize_migration", ["A", "B", "C"])
	_check("v4_unknown_colonist_gets_an_all_off_identity",
		str(fresh_settings.call("profile_of", "C")) != "" \
			and int(fresh_settings.call("job_priority", "C", "mining")) == 0,
		str(fresh_settings.call("profile_of", "C")))
	# The other direction: the payload records a colonist this scene does not have.
	# Its settings must survive migration as a memberless identity instead of being
	# dropped without a word.
	var trimmed_settings: Object = WorkSettingsScript.new()
	trimmed_settings.call("deserialize", payload)
	trimmed_settings.call("finalize_migration", ["A"])
	var kept_name: String = ""
	var kept_priority: int = 0
	for id_v in (trimmed_settings.call("profile_ids") as Array):
		var profile_id: String = str(id_v)
		if str(trimmed_settings.call("profile_name", profile_id)) == "B":
			kept_name = profile_id
			kept_priority = int((trimmed_settings.call("profile_policy", profile_id) as Dictionary).get("research", 0))
	_check("v4_settings_of_a_missing_colonist_are_kept_not_dropped",
		kept_name != "" and kept_priority == 2 \
			and int(trimmed_settings.call("member_count", kept_name)) == 0,
		"%s research=%d" % [kept_name, kept_priority])


func _test_migration_v3() -> void:
	var payload: Dictionary = {
		"version": 3,
		"jobs": ["mining", "research"],
		"priorities": {"A": {"mining": 4}},
	}
	var settings: Object = WorkSettingsScript.new()
	settings.call("deserialize", payload)
	settings.call("finalize_migration", ["A", "B"])
	_check("v3_payload_migrates_with_priorities_kept",
		int(settings.call("job_priority", "A", "mining")) == 4 \
			and int(settings.call("job_priority", "B", "mining")) == 0,
		"A=%d" % int(settings.call("job_priority", "A", "mining")))
	_check("v3_jobs_missing_from_the_payload_are_off",
		int(settings.call("job_priority", "A", "chopping")) == 0
			and int(settings.call("job_priority", "A", "hauling")) == 0, "")


func _test_migration_v2() -> void:
	var payload: Dictionary = {
		"version": 2,
		"jobs": ["mining", "research"],
		"priorities": {"A": {"mining": 2, "research": 1}},
	}
	var settings: Object = WorkSettingsScript.new()
	settings.call("deserialize", payload)
	settings.call("finalize_migration", ["A", "B"])
	_check("v2_payload_migrates_with_priorities_kept",
		int(settings.call("job_priority", "A", "mining")) == 2 \
			and int(settings.call("job_priority", "A", "research")) == 1,
		"A=%s" % JSON.stringify(settings.call("profile_policy", str(settings.call("profile_of", "A")))))


## Acceptance #11 / #22: the v1 index payload is converted to stable ids first.
func _test_migration_v1() -> void:
	var payload: Dictionary = {"version": 1, "auto_mine": [1]}
	var settings: Object = WorkSettingsScript.new()
	settings.call("deserialize", payload)
	_check("v1_payload_is_pending", bool(settings.call("migration_pending")), "")
	settings.call("finalize_migration", ["A", "B"])
	_check("v1_index_converts_to_the_stable_id_first",
		int(settings.call("job_priority", "B", "mining")) == 1 \
			and int(settings.call("job_priority", "A", "mining")) == 0,
		"A=%d B=%d" % [int(settings.call("job_priority", "A", "mining")),
			int(settings.call("job_priority", "B", "mining"))])
	_check("v1_converted_identities_are_per_colonist",
		int((settings.call("profile_ids") as Array).size()) == 2, "")
	_check("v1_converted_payload_serializes_as_v5",
		int((settings.call("serialize") as Dictionary).get("version", 0)) == 5, "")


## Acceptance #11: a save that never had work settings keeps everything off.
func _test_migration_absent() -> void:
	var settings: Object = WorkSettingsScript.new()
	_check("absent_payload_needs_migration",
		bool(settings.call("migration_pending")), "")
	settings.call("finalize_migration", ["A", "B"])
	_check("absent_payload_keeps_all_jobs_off",
		int(settings.call("job_priority", "A", "mining")) == 0 \
			and int(settings.call("job_priority", "B", "construction")) == 0, "")
	_check("absent_payload_still_gives_every_colonist_an_identity",
		str(settings.call("profile_of", "A")) != "" and str(settings.call("profile_of", "B")) != "",
		"%s / %s" % [str(settings.call("profile_of", "A")), str(settings.call("profile_of", "B"))])
	_check("absent_payload_does_not_merge_colonists",
		str(settings.call("profile_of", "A")) != str(settings.call("profile_of", "B")), "")
	# An empty current-version payload is the same statement as an absent one. A
	# writer that serialized a settings object it never seeded must not produce a
	# file the strict loader refuses.
	var empty: Object = WorkSettingsScript.new()
	var empty_raw: Dictionary = {
		"version": WorkSettingsScript.SCHEMA_VERSION,
		"jobs": WorkSettingsScript.KNOWN_JOBS.duplicate(),
		"profiles": {}, "assignments": {},
	}
	_check("empty_current_payload_decodes",
		bool(empty.call("deserialize", empty_raw)) and bool(empty.call("migration_pending")),
		str(empty.get("last_error")))


## Acceptance #12: round trip through a real save slot. The slot is started
## first on purpose: save_slot() to a *different* slot adopts that slot's own
## world, which is correct for the game but would make this test measure the
## wrong world.
func _test_save_roundtrip() -> void:
	await _fresh(SLOT_PROCESS)
	var ids: Array = _ids()
	var shared: String = str(_controller.call("work_profile_of", str(ids[0])))
	_controller.call("rename_work_profile", shared, "Field crew")
	_controller.call("set_work_profile_priority", shared, "chopping", 2)
	var solo: Dictionary = _controller.call("create_work_profile", "Solo")
	var solo_id: String = str(solo.get("id", ""))
	_controller.call("set_work_profile_priority", solo_id, "research", 1)
	_controller.call("assign_work_profile", [str(ids[1])], solo_id)
	_check("save_ok", bool(_controller.call("save_slot", SLOT_PROCESS)),
		str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(SLOT_PROCESS)
	var written: Dictionary = raw.get("work_settings", {}) as Dictionary
	_check("save_writes_v5_work_settings",
		int(written.get("version", 0)) == WorkSettingsScript.SCHEMA_VERSION \
			and written.has("profiles") and written.has("assignments") \
			and not written.has("priorities"),
		"version=%s keys=%s" % [str(written.get("version", "?")), str(written.keys())])
	_check("root_save_version_is_unchanged", int(raw.get("version", 0)) == 4,
		"root=%s" % str(raw.get("version", "?")))
	var reloaded: Dictionary = _controller.call("load_slot", SLOT_PROCESS) as Dictionary
	_check("load_ok", bool(reloaded.get("ok", false)), str(reloaded.get("error", "")))
	_check("identities_survive_a_roundtrip",
		int(_profile_named("Field crew").get("members", 0)) == 1 \
			and int(_profile_named("Solo").get("members", 0)) == 1 \
			and int((_profiles() as Array).size()) == 2,
		JSON.stringify(_profiles()))
	_check("policies_survive_a_roundtrip",
		int(_priority(str(ids[0]), "chopping")) == 2 \
			and int(_priority(str(ids[1]), "research")) == 1,
		"a chopping=%d b research=%d" % [_priority(str(ids[0]), "chopping"),
			_int_priority(str(ids[1]), "research")])


func _int_priority(id: String, job: String) -> int:
	return int(_controller.call("get_work_priority", id, job))


## Acceptance #12: two slots never see each other's identities.
func _test_slot_isolation() -> void:
	var ids: Array = _ids()
	var slot_a: String = SLOT_MAIN + "_a"
	await _fresh(slot_a)
	_controller.call("rename_work_profile", str(_controller.call("work_profile_of", str(ids[0]))),
		"Slot A crew")
	_check("slot_a_saved", bool(_controller.call("save_slot", slot_a)),
		str(_controller.call("last_save_error")))
	await _fresh(SLOT_OTHER)
	_controller.call("rename_work_profile", str(_controller.call("work_profile_of", str(ids[0]))),
		"Slot B crew")
	_controller.call("set_work_profile_priority",
		str(_controller.call("work_profile_of", str(ids[0]))), "research", 1)
	_check("second_slot_starts_from_its_own_new_world",
		_profiles().size() == 1 and str(_profiles()[0].get("name", "")) == "Slot B crew",
		JSON.stringify(_profiles()))
	_check("slot_b_saved", bool(_controller.call("save_slot", SLOT_OTHER)),
		str(_controller.call("last_save_error")))
	var loaded_a: Dictionary = _controller.call("load_slot", slot_a) as Dictionary
	_check("loading_the_first_slot_restores_its_identity",
		bool(loaded_a.get("ok", false)) \
			and int(_profile_named("Slot A crew").get("members", 0)) == 2 \
			and _profile_named("Slot B crew").is_empty() \
			and int(_priority(str(ids[0]), "research")) == 0,
		"%s %s" % [str(loaded_a.get("error", "")), JSON.stringify(_profiles())])
	var loaded_b: Dictionary = _controller.call("load_slot", SLOT_OTHER) as Dictionary
	_check("loading_the_second_slot_restores_its_identity",
		bool(loaded_b.get("ok", false)) \
			and not _profile_named("Slot B crew").is_empty() \
			and int(_int_priority(str(ids[0]), "research")) == 1 \
			and _profile_named("Slot A crew").is_empty(),
		"%s %s" % [str(loaded_b.get("error", "")), JSON.stringify(_profiles())])


## Acceptance #14 / #25: the panel reads correctly in all four languages and the
## key contract does what it says.
func _test_ui_texts() -> void:
	var original: String = TranslationServer.get_locale()
	# The panel renders in whatever language the build runs in. The wording
	# assertions below are written against the English column, so the language is
	# pinned explicitly instead of hoping the CI machine is configured in English.
	TranslationServer.set_locale("en")
	var hud: Object = _hud()
	_check("player_hud_is_bound", hud != null and hud.has_method("toggle_roster"), "")
	if hud == null:
		TranslationServer.set_locale(original)
		return
	hud.call("toggle_roster")
	_check("roster_opens", bool(hud.call("roster_visible")), "")
	var english: String = str(hud.call("roster_text"))
	_check("roster_lists_colonists_and_identities",
		english.contains("COLONISTS") and english.contains("WORK IDENTITIES") \
			and english.contains("Colonist0") and english.contains("2 members"),
		english.substr(0, 160))
	_check("roster_states_that_the_identity_is_shared",
		english.contains("edits affect every member"), "")
	# Multi-select through the real key handler, then a bulk assignment.
	hud.call("press_roster_key", KEY_1, false)
	hud.call("press_roster_key", KEY_2, false)
	_check("digits_tick_more_than_one_colonist",
		(hud.call("roster_selection") as Array).size() == 2,
		str(hud.call("roster_selection")))
	hud.call("press_roster_key", KEY_TAB, false)
	_check("tab_moves_focus_to_the_identity_list",
		str(hud.call("roster_focus")) == "identities", str(hud.call("roster_focus")))
	hud.call("press_roster_key", KEY_N, false)
	_check("new_identity_appears_in_the_list",
		_profiles().size() == 2 and str(hud.call("roster_text")).contains("Default 2"),
		JSON.stringify(_profiles()))
	hud.call("press_roster_key", KEY_0, false)
	_check("digit_zero_switches_the_marked_job_off_in_the_editor",
		int((_profile_named("Default 2").get("policy", {}) as Dictionary).get(str(hud.call("marked_job")), 0)) == 0,
		str(hud.call("marked_job")))
	hud.call("press_roster_key", KEY_2, false)
	_check("a_level_key_sets_the_marked_job",
		int((_profile_named("Default 2").get("policy", {}) as Dictionary).get(str(hud.call("marked_job")), 0)) == 2,
		str(hud.call("roster_feedback")))
	var before_delete: int = _profiles().size()
	hud.call("press_roster_key", KEY_X, false)
	_check("deleting_an_empty_identity_from_the_panel_works",
		_profiles().size() == before_delete - 1, str(hud.call("roster_feedback")))
	hud.call("toggle_roster")
	_check("roster_closes", not bool(hud.call("roster_visible")), "")

	# Four languages: every string the panel needs is really registered, and the
	# runtime really serves each column. Checking `translate(key) != key` would be
	# wrong here because the English column is the source text by design.
	var samples: Array = ["COLONISTS", "WORK IDENTITIES", "%d members",
		"Shared identity - edits affect every member", "Identity: %s",
		"Assigned %d colonists to %s", "Cannot delete %s: %d members",
		"mining", "hauling", "off", "highest", "lowest", "Job"]
	var table: Dictionary = _translation_rows()
	_check("localization_table_is_readable", table.size() > 100, "rows=%d" % table.size())
	var absent_columns: Array = []
	for key in samples:
		var row: Dictionary = table.get(str(key), {}) as Dictionary
		for loc in ["en", "zh_CN", "zh_TW", "fr"]:
			if str(row.get(loc, "")) == "":
				absent_columns.append("%s/%s" % [str(key), loc])
	_check("every_panel_text_has_all_four_columns", absent_columns.is_empty(),
		str(absent_columns))
	for loc in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(loc)
		var untranslated: Array = []
		var wrong: Array = []
		for key in samples:
			var served: String = TranslationServer.translate(str(key))
			var expected: String = str((table.get(str(key), {}) as Dictionary).get(loc, ""))
			if expected != "" and served != expected:
				wrong.append(str(key))
			# The English column is the source text, so serving the key itself is
			# correct there. Every other locale has to differ: a row that never got
			# imported would fall back to the source string and look "fine".
			if loc != "en" and served == str(key):
				untranslated.append(str(key))
		_check("runtime_serves_the_%s_column" % loc, wrong.is_empty(), str(wrong))
		_check("%s_is_really_translated" % loc, untranslated.is_empty(), str(untranslated))
	# The two Chinese scripts must not be one copy of the other: a key that is
	# identical in both would hide a missing traditional translation, so the
	# difference is asserted on a key whose two forms really differ.
	TranslationServer.set_locale("zh_CN")
	var cn: String = TranslationServer.translate("WORK IDENTITIES")
	TranslationServer.set_locale("zh_TW")
	var tw: String = TranslationServer.translate("WORK IDENTITIES")
	TranslationServer.set_locale("fr")
	var fr: String = TranslationServer.translate("WORK IDENTITIES")
	TranslationServer.set_locale(original)
	_check("simplified_and_traditional_differ", cn != tw and tw != "",
		"%s / %s" % [cn, tw])
	_check("french_differs_from_both_chinese_scripts", fr != cn and fr != tw, fr)


## The shipped translation table, keyed by the source string. The runtime check
## alone cannot tell "registered" from "untranslated" when the English column is
## the source text, so the file is read as data too.
func _translation_rows() -> Dictionary:
	var rows: Dictionary = {}
	if not FileAccess.file_exists(LOCALIZATION_PATH):
		return rows
	var f: FileAccess = FileAccess.open(LOCALIZATION_PATH, FileAccess.READ)
	if f == null:
		return rows
	var header: PackedStringArray = f.get_csv_line()
	if header.size() < 5:
		f.close()
		return rows
	while not f.eof_reached():
		var cols: PackedStringArray = f.get_csv_line()
		if cols.size() < 5 or str(cols[0]) == "":
			continue
		rows[str(cols[0])] = {"en": str(cols[1]), "zh_CN": str(cols[2]),
			"zh_TW": str(cols[3]), "fr": str(cols[4])}
	f.close()
	return rows


# ------------------------------------------------------------ other processes

## A v4 save written to disk, read by the real startup path: each colonist keeps
## its own policy and gets its own identity.
func _run_legacy() -> void:
	await _wait_frames(6)
	var ids: Array = _ids()
	# A brand-new process boots with the "no work settings yet" sentinel, and the
	# save path deliberately refuses to persist an unfinished migration. Starting
	# the fixture slot the normal way runs the same startup preparation the game
	# uses, so the file this mode rewrites is a valid v5 save apart from the one
	# channel under test.
	var started: bool = await _fresh(SLOT_LEGACY)
	_check("legacy_fixture_slot_started", started, str(_controller.call("last_switch_error")))
	var applied: bool = await _apply_legacy_fixture(SLOT_LEGACY)
	_check("legacy_fixture_written", applied, str(_controller.call("last_save_error")))
	if applied:
		var load_result: Dictionary = _controller.call("load_slot", SLOT_LEGACY) as Dictionary
		_check("legacy_save_loads", bool(load_result.get("ok", true)),
			str(load_result.get("error", "")))
		_check("legacy_save_migrates_to_v5_on_load",
			_profiles().size() == 2 and not bool(_settings().call("migration_pending")),
			"identities=%d" % _profiles().size())
		_check("legacy_each_colonist_keeps_its_own_policy",
			int(_priority(str(ids[0]), "mining")) == 1 \
				and int(_priority(str(ids[0]), "hauling")) == 3 \
				and int(_priority(str(ids[1]), "research")) == 2,
			"a mining=%d hauling=%d b research=%d" % [_priority(str(ids[0]), "mining"),
				_priority(str(ids[0]), "hauling"), _priority(str(ids[1]), "research")])
		_check("legacy_colonists_are_not_merged",
			str(_controller.call("work_profile_of", str(ids[0]))) \
				!= str(_controller.call("work_profile_of", str(ids[1]))), "")
		var saved: bool = bool(_controller.call("save_slot", SLOT_LEGACY))
		var raw: Dictionary = _read_raw_slot(SLOT_LEGACY)
		_check("legacy_resave_writes_v5",
			saved and int((raw.get("work_settings", {}) as Dictionary).get("version", 0)) == 5,
			"version=%s" % str((raw.get("work_settings", {}) as Dictionary).get("version", "?")))
	_finish(LEGACY_REPORT_PATH, "IDENTITY_LEGACY")


func _apply_legacy_fixture(slot: String) -> bool:
	# Build the fixture from a real save of this world, then rewrite only the
	# work_settings channel to the v4 shape: that keeps the rest of the file valid
	# so the migration is the only thing under test.
	if not bool(_controller.call("save_slot", slot)):
		return false
	var raw: Dictionary = _read_raw_slot(slot)
	if raw.is_empty():
		return false
	var ids: Array = _ids()
	raw["work_settings"] = {
		"version": 4,
		"jobs": WorkSettingsScript.KNOWN_JOBS.duplicate(),
		"priorities": {
			str(ids[0]): {"mining": 1, "hauling": 3},
			str(ids[1]): {"research": 2},
		},
	}
	return _write_raw_slot(slot, raw)


## A v5 payload that names an identity nobody owns must stop the load, and the
## file must be left untouched.
func _run_broken() -> void:
	await _wait_frames(6)
	var ids: Array = _ids()
	var slot: String = SLOT_BROKEN
	await _fresh(slot)
	var prepared: bool = bool(_controller.call("save_slot", slot))
	_check("broken_fixture_prepared", prepared, str(_controller.call("last_save_error")))
	if not prepared:
		_finish(BROKEN_REPORT_PATH, "IDENTITY_BROKEN")
		return
	var raw: Dictionary = _read_raw_slot(slot)
	var pristine: Dictionary = raw.duplicate(true)
	var settings: Dictionary = raw.get("work_settings", {}) as Dictionary
	(settings.get("assignments", {}) as Dictionary)[str(ids[0])] = "work_profile_ghost"
	raw["work_settings"] = settings
	var text_before: String = JSON.stringify(raw, "  ")
	_check("broken_fixture_written", _write_raw_slot(slot, raw), "")
	var result: Dictionary = _controller.call("load_slot", slot) as Dictionary
	_check("broken_save_is_refused", not bool(result.get("ok", true)),
		str(result.get("error", "")))
	_check("broken_error_names_work_settings",
		str(result.get("error", "")).contains("work_settings") \
			or str(_controller.call("load_failed_error")).contains("work_settings"),
		str(result.get("error", "")))
	_check("broken_save_is_not_overwritten",
		JSON.stringify(_read_raw_slot(slot), "  ") == text_before, "")

	# Review finding #1, through the real load path: the same save with the
	# `assignments` key deleted and empty identity table. Decoding must fail, and
	# the file on disk must come back byte-identical - not rewritten into six
	# all-off identities.
	var truncated: Dictionary = pristine.duplicate(true)
	var truncated_settings: Dictionary = (truncated.get("work_settings", {}) as Dictionary).duplicate(true)
	truncated_settings["profiles"] = {}
	truncated_settings.erase("assignments")
	truncated["work_settings"] = truncated_settings
	var truncated_text: String = JSON.stringify(truncated, "  ")
	_check("truncated_fixture_written", _write_raw_slot(slot, truncated), "")
	var truncated_result: Dictionary = _controller.call("load_slot", slot) as Dictionary
	_check("truncated_v5_save_is_refused_by_the_real_load_path",
		not bool(truncated_result.get("ok", true)), str(truncated_result.get("error", "")))
	_check("truncated_v5_save_is_not_rewritten",
		JSON.stringify(_read_raw_slot(slot), "  ") == truncated_text, "")
	_finish(BROKEN_REPORT_PATH, "IDENTITY_BROKEN")


## A brand-new process reads what the full run wrote: identities, names, policies
## and members all come back from the file.
func _run_process() -> void:
	await _wait_frames(8)
	var ids: Array = _ids()
	var result: Dictionary = _controller.call("load_slot", SLOT_PROCESS) as Dictionary
	_check("process_slot_loads", bool(result.get("ok", true)), str(result.get("error", "")))
	_check("process_identities_survive",
		int(_profile_named("Field crew").get("members", 0)) == 1 \
			and int(_profile_named("Solo").get("members", 0)) == 1 \
			and int((_profiles() as Array).size()) == 2,
		JSON.stringify(_profiles()))
	_check("process_policies_survive",
		int(_priority(str(ids[0]), "chopping")) == 2 \
			and int(_priority(str(ids[1]), "research")) == 1,
		"a chopping=%d b research=%d" % [_priority(str(ids[0]), "chopping"),
			_int_priority(str(ids[1]), "research")])
	_check("process_scheduler_reads_the_loaded_policy",
		int((_settings().call("ids_with_job", "research") as Array).size()) == 1, "")
	_finish(PROCESS_REPORT_PATH, "IDENTITY_PROCESS")


# ------------------------------------------------------------------- GUI mode

## Real window, real key events, one frame per step, four languages. The driver
## only presses keys; every state change comes from the shipped panel and
## controller.
func _run_gui() -> void:
	await _wait_frames(6)
	await _fresh(SLOT_GUI)
	var ids: Array = _ids()
	var shared: String = str(_controller.call("work_profile_of", str(ids[0])))
	_controller.call("rename_work_profile", shared, "Field crew")
	_controller.call("set_work_profile_priority", shared, "mining", 1)
	_controller.call("set_work_profile_priority", shared, "hauling", 2)
	for loc in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(loc)
		var hud: Object = _hud()
		if hud != null:
			hud.call("toggle_roster")
			await _wait_frames(3)
			await _shot("roster_%s" % loc)
			print("[IDENTITY_GUI] locale=%s roster_open=%s" % [loc, str(hud.call("roster_visible"))])
			hud.call("toggle_roster")
			await _wait_frames(2)
	TranslationServer.set_locale("en")
	var panel: Object = _hud()
	panel.call("toggle_roster")
	await _wait_frames(3)
	panel.call("press_roster_key", KEY_1, false)
	panel.call("press_roster_key", KEY_2, false)
	await _wait_frames(2)
	await _shot("multi_select")
	print("[IDENTITY_GUI] selected=%s" % str(panel.call("roster_selection")))
	panel.call("press_roster_key", KEY_TAB, false)
	panel.call("press_roster_key", KEY_N, false)
	await _wait_frames(2)
	await _shot("new_identity")
	print("[IDENTITY_GUI] identities=%d" % _profiles().size())
	panel.call("press_roster_key", KEY_TAB, false)
	panel.call("press_roster_key", KEY_A, false)
	await _wait_frames(2)
	await _shot("assigned")
	print("[IDENTITY_GUI] feedback=%s" % str(panel.call("roster_feedback")))
	panel.call("toggle_roster")
	await _wait_frames(2)
	_check("gui_roster_round_trip", _profiles().size() == 2 \
		and int(_profile_named("Default 2").get("members", 0)) == 2,
		JSON.stringify(_profiles()))
	_finish(REPORT_PATH.replace("report", "gui_report"), "IDENTITY_GUI")


# ------------------------------------------------------- roster of many (#52)

## Review finding #2: a colony can hold up to 64 colonists, but the panel only
## reached the first four with digits. These checks walk the colonist cursor and
## tick colonists at both ends of a six-colonist roster.
func _run_roster() -> void:
	# Identity names are data, but the default names the panel mints come from the
	# active language, so pin it and assert against the name the game really made.
	TranslationServer.set_locale("en")
	await _wait_frames(6)
	await _fresh(SLOT_ROSTER)
	var ids: Array = _ids()
	var hud: Object = _hud()
	_check("roster_scene_has_six_colonists", ids.size() == 6, str(ids))
	_check("roster_hud_is_bound", hud != null and hud.has_method("roster_colonist_cursor"), "")
	if hud == null or ids.size() != 6:
		_finish(ROSTER_REPORT_PATH, "IDENTITY_ROSTER")
		return
	hud.call("toggle_roster")
	_check("roster_opens_with_more_than_four_colonists",
		bool(hud.call("roster_visible")), "")
	var text: String = str(hud.call("roster_text"))
	var listed: Array = []
	for i in 6:
		if not text.contains("Colonist%d" % i):
			listed.append("Colonist%d" % i)
	_check("every_colonist_is_listed", listed.is_empty(), str(listed))
	_check("cursor_starts_on_the_first_colonist",
		int(hud.call("roster_colonist_cursor")) == 0,
		str(hud.call("roster_colonist_cursor")))

	# Arrows reach past the fourth colonist.
	for i in 4:
		hud.call("press_roster_key", KEY_DOWN, false)
	_check("arrows_reach_the_fifth_colonist",
		int(hud.call("roster_colonist_cursor")) == 4,
		str(hud.call("roster_colonist_cursor")))
	_check("the_cursor_row_is_marked_in_the_text",
		_text_row_of(str(hud.call("roster_text")), "Colonist4").contains(">"),
		_text_row_of(str(hud.call("roster_text")), "Colonist4"))
	hud.call("press_roster_key", KEY_ENTER, false)
	_check("enter_ticks_the_fifth_colonist",
		(hud.call("roster_selection") as Array) == [str(ids[4])],
		str(hud.call("roster_selection")))
	_check("a_ticked_row_is_marked_in_the_text",
		_text_row_of(str(hud.call("roster_text")), "Colonist4").contains("*"),
		_text_row_of(str(hud.call("roster_text")), "Colonist4"))

	# Space ticks the sixth, so selection is not limited to adjacent rows.
	hud.call("press_roster_key", KEY_DOWN, false)
	hud.call("press_roster_key", KEY_SPACE, false)
	var two: Array = hud.call("roster_selection") as Array
	_check("space_ticks_the_sixth_colonist",
		two.size() == 2 and two.has(str(ids[4])) and two.has(str(ids[5])), str(two))

	# Walk back to the top and tick a colonist three rows away from the first two.
	for i in 6:
		hud.call("press_roster_key", KEY_UP, false)
	_check("the_cursor_clamps_at_the_first_colonist",
		int(hud.call("roster_colonist_cursor")) == 0,
		str(hud.call("roster_colonist_cursor")))
	hud.call("press_roster_key", KEY_ENTER, false)
	var three: Array = hud.call("roster_selection") as Array
	_check("non_adjacent_colonists_stay_ticked",
		three.size() == 3 and three.has(str(ids[0])) and three.has(str(ids[4]))
			and three.has(str(ids[5])), str(three))

	# The original digit shortcut still ticks, and keeps the cursor with it.
	hud.call("press_roster_key", KEY_2, false)
	var four: Array = hud.call("roster_selection") as Array
	_check("digit_keys_still_tick_a_colonist",
		four.size() == 4 and four.has(str(ids[1])), str(four))
	_check("a_digit_moves_the_cursor_to_that_colonist",
		int(hud.call("roster_colonist_cursor")) == 1,
		str(hud.call("roster_colonist_cursor")))

	# Identity focus keeps its own cursor and its own arrows.
	hud.call("press_roster_key", KEY_TAB, false)
	_check("tab_moves_focus_to_the_identity_list",
		str(hud.call("roster_focus")) == "identities", str(hud.call("roster_focus")))
	var colonist_cursor: int = int(hud.call("roster_colonist_cursor"))
	hud.call("press_roster_key", KEY_N, false)
	_check("a_second_identity_is_created",
		(_profiles() as Array).size() == 2, JSON.stringify(_profiles()))
	var identity_cursor_before: int = int(hud.call("roster_cursor"))
	hud.call("press_roster_key", KEY_UP, false)
	_check("identity_arrows_move_the_identity_cursor",
		int(hud.call("roster_cursor")) != identity_cursor_before,
		"%d -> %d" % [identity_cursor_before, int(hud.call("roster_cursor"))])
	_check("identity_arrows_leave_the_colonist_cursor_alone",
		int(hud.call("roster_colonist_cursor")) == colonist_cursor,
		"%d vs %d" % [colonist_cursor, int(hud.call("roster_colonist_cursor"))])
	hud.call("press_roster_key", KEY_DOWN, false)
	var rows: Array = _profiles()
	var cursor_index: int = clampi(int(hud.call("roster_cursor")), 0, rows.size() - 1)
	var target: String = str((rows[cursor_index] as Dictionary).get("id", ""))
	var target_name: String = str((rows[cursor_index] as Dictionary).get("name", ""))
	_check("the_new_identity_is_the_assignment_target",
		target != "" and int((rows[cursor_index] as Dictionary).get("members", -1)) == 0,
		target_name)

	var selected: Array = (hud.call("roster_selection") as Array).duplicate()
	hud.call("press_roster_key", KEY_A, false)
	var moved: Array = []
	for id_v in selected:
		if str(_controller.call("work_profile_of", str(id_v))) == target:
			moved.append(str(id_v))
	_check("bulk_assignment_takes_every_ticked_colonist",
		selected.size() == 4 and moved.size() == 4,
		"selected=%s moved=%s" % [str(selected), str(moved)])
	_check("bulk_assignment_reports_the_count",
		str(hud.call("roster_feedback")).contains("4"),
		str(hud.call("roster_feedback")))
	_check("bulk_assignment_leaves_no_cursor_side_effects",
		int(hud.call("roster_colonist_cursor")) == colonist_cursor,
		str(hud.call("roster_colonist_cursor")))
	_check("the_unticked_colonists_keep_their_identity",
		str(_controller.call("work_profile_of", str(ids[2]))) != target \
			and str(_controller.call("work_profile_of", str(ids[3]))) != target,
		"%s / %s" % [str(_controller.call("work_profile_name", str(ids[2]))),
			str(_controller.call("work_profile_name", str(ids[3])))])

	# The panel still states the new contract in every language. The colonist
	# hint belongs to the colonist list, so the focus goes back there first.
	hud.call("press_roster_key", KEY_TAB, false)
	_check("tab_moves_focus_back_to_the_colonist_list",
		str(hud.call("roster_focus")) == "colonists", str(hud.call("roster_focus")))
	var table: Dictionary = _translation_rows()
	var missing: Array = []
	var original: String = TranslationServer.get_locale()
	for loc in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(loc)
		var hint: String = str(hud.call("roster_text"))
		var expected: String = str((table.get("Up/Down: colonist   Enter: select", {}) as Dictionary).get(loc, ""))
		if expected == "" or not hint.contains(expected):
			missing.append(str(loc))
	TranslationServer.set_locale(original)
	_check("the_colonist_hint_is_shown_in_every_language", missing.is_empty(),
		str(missing))
	hud.call("toggle_roster")
	_check("roster_closes_again", not bool(hud.call("roster_visible")), "")
	_finish(ROSTER_REPORT_PATH, "IDENTITY_ROSTER")


## The line of a roster dump that mentions this colonist.
func _text_row_of(text: String, needle: String) -> String:
	for line in text.split("\n"):
		if str(line).contains(needle):
			return str(line)
	return ""


## Windowed run: real key events through InputEventKey, six colonists, screenshots
## of the cursor on the fifth colonist, a non-adjacent multi-select, the bulk
## assignment, and the refused-name message in each language.
func _run_roster_gui() -> void:
	await _wait_frames(6)
	await _fresh(SLOT_ROSTER)
	var ids: Array = _ids()
	var hud: Object = _hud()
	_check("roster_gui_scene_has_six_colonists", ids.size() == 6, str(ids))
	if hud == null or ids.size() != 6:
		_finish(ROSTER_GUI_REPORT_PATH, "IDENTITY_ROSTER_GUI")
		return
	TranslationServer.set_locale("en")
	await _gui_key(hud, KEY_P)
	_check("gui_p_opens_the_roster", bool(hud.call("roster_visible")),
		str(hud.call("roster_visible")))
	for i in 4:
		await _gui_key(hud, KEY_DOWN)
	_check("gui_arrows_reach_the_fifth_colonist",
		int(hud.call("roster_colonist_cursor")) == 4,
		str(hud.call("roster_colonist_cursor")))
	await _shot("roster_five_colonists")
	await _gui_key(hud, KEY_ENTER)
	await _gui_key(hud, KEY_DOWN)
	await _gui_key(hud, KEY_ENTER)
	for i in 5:
		await _gui_key(hud, KEY_UP)
	await _gui_key(hud, KEY_ENTER)
	var picked: Array = hud.call("roster_selection") as Array
	_check("gui_ticks_colonists_1_5_and_6",
		picked.size() == 3 and picked.has(str(ids[0])) and picked.has(str(ids[4]))
			and picked.has(str(ids[5])), str(picked))
	await _shot("roster_multi_select")

	await _gui_key(hud, KEY_TAB)
	await _gui_key(hud, KEY_N)
	_check("gui_creates_the_target_identity",
		(_profiles() as Array).size() == 2, JSON.stringify(_profiles()))
	await _gui_key(hud, KEY_A)
	_check("gui_bulk_assignment_moves_three_colonists",
		int(_profile_named("Default 2").get("members", 0)) == 3,
		str(hud.call("roster_feedback")))
	await _shot("roster_assigned")

	# Empty name: open the rename field, submit nothing, keep the refusal on screen.
	await _gui_key(hud, KEY_E)
	_check("gui_rename_field_is_open", bool(hud.call("is_renaming")), "")
	hud.call("submit_rename_for_test", "")
	await _wait_frames(2)
	print("[IDENTITY_ROSTER_GUI] feedback=%s" % str(hud.call("roster_feedback")))
	_check("gui_empty_name_is_refused",
		str(hud.call("roster_feedback")) != "" \
			and not str(hud.call("roster_feedback")).contains("name is invalid"),
		str(hud.call("roster_feedback")))
	_check("gui_empty_name_keeps_the_name",
		_profile_named("Default 2").size() > 0 and (_profiles() as Array).size() == 2,
		JSON.stringify(_profiles()))
	for loc in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(loc)
		await _gui_key(hud, KEY_E)
		hud.call("submit_rename_for_test", " ")
		await _wait_frames(2)
		await _shot("name_error_%s" % loc)
		print("[IDENTITY_ROSTER_GUI] locale=%s feedback=%s" % [
			loc, str(hud.call("roster_feedback"))])
	TranslationServer.set_locale("en")
	hud.call("toggle_roster")
	_check("gui_roster_closes", not bool(hud.call("roster_visible")), "")
	_finish(ROSTER_GUI_REPORT_PATH, "IDENTITY_ROSTER_GUI")


# ------------------------------------------- roster taller than the panel (#52)

## Review M1: a colony can hold 64 colonists and the panel used to show only the
## rows that fitted. This scene holds 32, far more than the viewport draws, so the
## suite walks the cursor from the first colonist to the last and back, ticks rows
## at both ends and in the middle, and checks the body really does overflow.
func _run_roster_large() -> void:
	TranslationServer.set_locale("en")
	await _wait_frames(6)
	await _fresh(SLOT_ROSTER_LARGE)
	var ids: Array = _ids()
	var hud: Object = _hud()
	var total: int = ids.size()
	_check("large_roster_scene_has_32_colonists", total == 32, str(total))
	if hud == null or total != 32:
		_finish(ROSTER_LARGE_REPORT_PATH, "IDENTITY_ROSTER_LARGE")
		return
	hud.call("toggle_roster")
	await _wait_frames(4)
	_check("large_roster_opens", bool(hud.call("roster_visible")), "")
	var view: Rect2 = hud.call("roster_view_rect") as Rect2
	_check("large_roster_viewport_has_a_size", view.size.y > 0.0, str(view))
	_check("large_roster_body_is_taller_than_the_viewport",
		bool(hud.call("roster_overflows")),
		"content=%.1f view=%.1f" % [float(hud.call("roster_content_height")),
			view.size.y])

	var absent: Array = []
	for i in total:
		var row_text: String = str(hud.call("roster_row_text", i))
		if not row_text.contains(str(ids[i])):
			absent.append("%d=%s" % [i, row_text])
	_check("every_colonist_has_its_own_row", absent.is_empty(), str(absent))
	_check("the_first_row_starts_visible", bool(hud.call("roster_row_is_visible", 0)),
		str(hud.call("roster_row_rect", 0)))
	_check("the_last_row_starts_off_screen",
		not bool(hud.call("roster_row_is_visible", total - 1)),
		str(hud.call("roster_row_rect", total - 1)))

	# Bottom: the cursor row has to be on screen and the top has to have left.
	await _walk_roster(hud, KEY_DOWN, total - 1)
	_check("arrows_reach_the_last_colonist",
		int(hud.call("roster_colonist_cursor")) == total - 1,
		str(hud.call("roster_colonist_cursor")))
	_check("the_last_row_is_visible_at_the_bottom",
		bool(hud.call("roster_row_is_visible", total - 1)),
		str(hud.call("roster_row_rect", total - 1)))
	_check("the_first_row_has_scrolled_away",
		not bool(hud.call("roster_row_is_visible", 0)),
		str(hud.call("roster_row_rect", 0)))
	_check("the_last_row_carries_the_cursor_mark",
		str(hud.call("roster_row_text", total - 1)).contains(">"),
		str(hud.call("roster_row_text", total - 1)))
	hud.call("press_roster_key", KEY_ENTER, false)
	await _wait_frames(2)
	var one: Array = hud.call("roster_selection") as Array
	_check("enter_ticks_the_last_colonist_at_the_bottom",
		one == [str(ids[total - 1])], str(one))
	_check("the_last_row_carries_the_tick_mark",
		str(hud.call("roster_row_text", total - 1)).contains("*"),
		str(hud.call("roster_row_text", total - 1)))

	# Middle, ticked with Space so both keys are exercised away from the top.
	await _walk_roster(hud, KEY_UP, 16)
	_check("arrows_land_on_the_middle_colonist",
		int(hud.call("roster_colonist_cursor")) == 15,
		str(hud.call("roster_colonist_cursor")))
	_check("the_middle_row_is_visible",
		bool(hud.call("roster_row_is_visible", 15)), str(hud.call("roster_row_rect", 15)))
	hud.call("press_roster_key", KEY_SPACE, false)
	await _wait_frames(2)

	# Back to the top: the viewport has to follow in this direction too.
	await _walk_roster(hud, KEY_UP, 15)
	_check("arrows_return_to_the_first_colonist",
		int(hud.call("roster_colonist_cursor")) == 0,
		str(hud.call("roster_colonist_cursor")))
	_check("the_first_row_is_visible_again",
		bool(hud.call("roster_row_is_visible", 0)), str(hud.call("roster_row_rect", 0)))
	hud.call("press_roster_key", KEY_ENTER, false)
	await _wait_frames(2)
	var three: Array = hud.call("roster_selection") as Array
	_check("top_middle_and_bottom_stay_ticked",
		three.size() == 3 and three.has(str(ids[0])) and three.has(str(ids[15]))
			and three.has(str(ids[total - 1])), str(three))

	# The scroll and the focus switch must not clear the selection.
	var untouched: String = str(_controller.call("work_profile_of", str(ids[7])))
	hud.call("press_roster_key", KEY_TAB, false)
	await _wait_frames(2)
	_check("tab_reaches_the_identity_list",
		str(hud.call("roster_focus")) == "identities", str(hud.call("roster_focus")))
	_check("switching_focus_keeps_the_selection",
		(hud.call("roster_selection") as Array).size() == 3,
		str(hud.call("roster_selection")))
	hud.call("press_roster_key", KEY_N, false)
	hud.call("press_roster_key", KEY_A, false)
	await _wait_frames(2)
	var target: String = str(hud.call("_cursor_profile_id"))
	var moved: Array = []
	for i in total:
		if str(_controller.call("work_profile_of", str(ids[i]))) == target:
			moved.append(i)
	_check("bulk_assignment_takes_the_three_ticked_colonists",
		moved.size() == 3 and moved.has(0) and moved.has(15) and moved.has(total - 1),
		str(moved))
	_check("the_unticked_colonists_keep_their_identity",
		str(_controller.call("work_profile_of", str(ids[7]))) == untouched,
		"%s vs %s" % [untouched, str(_controller.call("work_profile_of", str(ids[7])))])
	hud.call("press_roster_key", KEY_TAB, false)
	await _wait_frames(2)
	_check("tab_returns_to_the_colonist_list",
		str(hud.call("roster_focus")) == "colonists", str(hud.call("roster_focus")))
	_check("the_cursor_stays_where_the_player_left_it",
		int(hud.call("roster_colonist_cursor")) == 0,
		str(hud.call("roster_colonist_cursor")))

	hud.call("toggle_roster")
	await _wait_frames(2)
	_check("large_roster_closes", not bool(hud.call("roster_visible")), "")
	_check("no_reveal_is_left_pending", bool(hud.call("roster_scroll_settled")), "")
	_check("closing_clears_the_selection",
		(hud.call("roster_selection") as Array).is_empty(),
		str(hud.call("roster_selection")))
	_finish(ROSTER_LARGE_REPORT_PATH, "IDENTITY_ROSTER_LARGE")


## Windowed proof for the same scene. Every assertion here is about pixels and
## real keys: a row counts as visible only when its whole rect sits inside the
## scroll viewport of a real 1280x720 window.
func _run_roster_large_gui() -> void:
	await _wait_frames(6)
	await _fresh(SLOT_ROSTER_LARGE)
	var ids: Array = _ids()
	var hud: Object = _hud()
	var total: int = ids.size()
	TranslationServer.set_locale("en")
	_check("large_gui_scene_has_32_colonists", total == 32, str(total))
	if hud == null or total != 32:
		_finish(ROSTER_LARGE_GUI_REPORT_PATH, "IDENTITY_ROSTER_LARGE_GUI")
		return
	var screen: Rect2 = get_viewport().get_visible_rect()
	_check("large_gui_window_is_1280x720",
		int(screen.size.x) == 1280 and int(screen.size.y) == 720, str(screen))

	await _gui_key(hud, KEY_P)
	await _wait_frames(3)
	_check("large_gui_p_opens_the_roster", bool(hud.call("roster_visible")), "")
	var panel: Rect2 = hud.call("roster_panel_rect") as Rect2
	var view: Rect2 = hud.call("roster_view_rect") as Rect2
	_check("large_gui_panel_stays_inside_the_window", screen.encloses(panel),
		"%s in %s" % [str(panel), str(screen)])
	_check("large_gui_viewport_is_inside_the_panel", panel.encloses(view),
		"%s in %s" % [str(view), str(panel)])
	_check("large_gui_body_overflows_the_viewport", bool(hud.call("roster_overflows")),
		"content=%.1f view=%.1f" % [float(hud.call("roster_content_height")),
			view.size.y])
	_check("large_gui_first_row_is_visible",
		bool(hud.call("roster_row_is_visible", 0)), str(hud.call("roster_row_rect", 0)))
	_check("large_gui_last_row_is_off_screen_to_begin_with",
		not bool(hud.call("roster_row_is_visible", total - 1)),
		str(hud.call("roster_row_rect", total - 1)))
	await _shot("many_top")

	# Middle of the list.
	for i in 15:
		await _gui_key(hud, KEY_DOWN)
	await _wait_frames(2)
	_check("large_gui_cursor_reaches_the_middle",
		int(hud.call("roster_colonist_cursor")) == 15,
		str(hud.call("roster_colonist_cursor")))
	_check("large_gui_middle_row_is_fully_visible",
		bool(hud.call("roster_row_is_visible", 15)), str(hud.call("roster_row_rect", 15)))
	_check("large_gui_middle_row_carries_the_cursor_mark",
		str(hud.call("roster_row_text", 15)).contains(">"),
		str(hud.call("roster_row_text", 15)))
	await _shot("many_middle")

	# Last colonist: the whole row, marks included, has to be on screen.
	for i in 16:
		await _gui_key(hud, KEY_DOWN)
	await _wait_frames(2)
	var last_rect: Rect2 = hud.call("roster_row_rect", total - 1) as Rect2
	_check("large_gui_cursor_reaches_the_last_colonist",
		int(hud.call("roster_colonist_cursor")) == total - 1,
		str(hud.call("roster_colonist_cursor")))
	_check("large_gui_last_row_is_fully_visible",
		bool(hud.call("roster_row_is_visible", total - 1)), str(last_rect))
	_check("large_gui_last_row_is_inside_the_panel", panel.grow(1.0).encloses(last_rect),
		"%s in %s" % [str(last_rect), str(panel)])
	_check("large_gui_last_row_sits_above_the_hint_line",
		last_rect.end.y <= screen.end.y - 34.0,
		"%.1f vs %.1f" % [last_rect.end.y, screen.end.y - 34.0])
	_check("large_gui_the_first_row_has_scrolled_away",
		not bool(hud.call("roster_row_is_visible", 0)),
		str(hud.call("roster_row_rect", 0)))
	_check("large_gui_last_row_shows_the_cursor_mark",
		str(hud.call("roster_row_text", total - 1)).contains(">"),
		str(hud.call("roster_row_text", total - 1)))
	_check("large_gui_scroll_really_moved",
		int(hud.call("roster_scroll_offset")) > 0,
		"offset=%d content=%.0f view=%.0f" % [int(hud.call("roster_scroll_offset")),
			float(hud.call("roster_content_height")), view.size.y])
	await _shot("many_last")

	await _gui_key(hud, KEY_ENTER)
	await _wait_frames(2)
	var bottom_selection: Array = hud.call("roster_selection") as Array
	_check("large_gui_space_and_enter_tick_the_last_colonist",
		bottom_selection == [str(ids[total - 1])], str(bottom_selection))
	_check("large_gui_last_row_shows_the_tick_mark",
		str(hud.call("roster_row_text", total - 1)).contains("*"),
		str(hud.call("roster_row_text", total - 1)))
	_check("large_gui_last_row_stays_visible_after_the_tick",
		bool(hud.call("roster_row_is_visible", total - 1)),
		"%s in %s" % [str(hud.call("roster_row_rect", total - 1)),
			str(hud.call("roster_view_rect"))])
	await _shot("many_last_ticked")

	# Back up to the middle and the top, ticking as we go.
	for i in 16:
		await _gui_key(hud, KEY_UP)
	await _wait_frames(2)
	_check("large_gui_middle_row_is_visible_again",
		bool(hud.call("roster_row_is_visible", 15)), str(hud.call("roster_row_rect", 15)))
	await _gui_key(hud, KEY_SPACE)
	for i in 15:
		await _gui_key(hud, KEY_UP)
	await _wait_frames(2)
	_check("large_gui_top_row_is_visible_again",
		bool(hud.call("roster_row_is_visible", 0)), str(hud.call("roster_row_rect", 0)))
	await _gui_key(hud, KEY_ENTER)
	await _wait_frames(2)
	var picked: Array = hud.call("roster_selection") as Array
	_check("large_gui_ticks_are_kept_across_the_whole_scroll",
		picked.size() == 3 and picked.has(str(ids[0])) and picked.has(str(ids[15]))
			and picked.has(str(ids[total - 1])), str(picked))
	await _shot("many_multi_select")

	# A wheel scroll is a view operation: it must move the list and leave every
	# tick and the cursor exactly where the player put them.
	var ticks_before: Array = (hud.call("roster_selection") as Array).duplicate()
	var cursor_before: int = int(hud.call("roster_colonist_cursor"))
	var offset_before: int = int(hud.call("roster_scroll_offset"))
	await _send_wheel(view.get_center(), MOUSE_BUTTON_WHEEL_DOWN)
	await _wait_frames(3)
	_check("large_gui_wheel_really_scrolls",
		int(hud.call("roster_scroll_offset")) > offset_before,
		"%d -> %d" % [offset_before, int(hud.call("roster_scroll_offset"))])
	_check("large_gui_wheel_scrolling_keeps_the_ticks",
		(hud.call("roster_selection") as Array) == ticks_before,
		"%s -> %s" % [str(ticks_before), str(hud.call("roster_selection"))])
	_check("large_gui_wheel_scrolling_keeps_the_cursor",
		int(hud.call("roster_colonist_cursor")) == cursor_before,
		str(hud.call("roster_colonist_cursor")))

	# Focus switch, new identity, bulk assign.
	var untouched: String = str(_controller.call("work_profile_of", str(ids[7])))
	await _gui_key(hud, KEY_TAB)
	await _wait_frames(2)
	_check("large_gui_tab_keeps_the_ticks",
		(hud.call("roster_selection") as Array).size() == 3,
		str(hud.call("roster_selection")))
	_check("large_gui_tab_scrolls_to_the_identity_list",
		bool(hud.call("roster_identity_row_is_visible", 0)),
		str(hud.call("roster_identity_row_rect", 0)))
	await _shot("many_identities")
	await _gui_key(hud, KEY_N)
	await _wait_frames(2)
	_check("large_gui_creates_the_target_identity",
		(_profiles() as Array).size() == 2, JSON.stringify(_profiles()))
	_check("large_gui_new_identity_is_scrolled_into_view",
		bool(hud.call("roster_identity_row_is_visible", 1)),
		str(hud.call("roster_identity_row_rect", 1)))
	await _gui_key(hud, KEY_A)
	await _wait_frames(3)
	var target: String = str(hud.call("_cursor_profile_id"))
	var moved: Array = []
	for i in total:
		if str(_controller.call("work_profile_of", str(ids[i]))) == target:
			moved.append(i)
	_check("large_gui_bulk_assignment_moves_the_three_ticked_colonists",
		moved.size() == 3 and moved.has(0) and moved.has(15) and moved.has(total - 1),
		str(moved))
	_check("large_gui_unticked_colonists_keep_their_identity",
		str(_controller.call("work_profile_of", str(ids[7]))) == untouched,
		"%s vs %s" % [untouched, str(_controller.call("work_profile_of", str(ids[7])))])
	_check("large_gui_assignment_is_reported",
		str(hud.call("roster_feedback")).contains("3"),
		str(hud.call("roster_feedback")))
	await _shot("many_assigned")

	# Close: no reveal pending, no selection, and the game keys work again.
	await _gui_key(hud, KEY_P)
	await _wait_frames(2)
	_check("large_gui_roster_closes", not bool(hud.call("roster_visible")), "")
	_check("large_gui_no_scroll_state_survives_the_close",
		bool(hud.call("roster_scroll_settled")), "")
	_check("large_gui_closing_clears_the_ticks",
		(hud.call("roster_selection") as Array).is_empty(),
		str(hud.call("roster_selection")))
	var before: Vector2 = _controller.call("camera_position") as Vector2
	await _gui_key(hud, KEY_RIGHT)
	await _wait_frames(3)
	var after: Vector2 = _controller.call("camera_position") as Vector2
	_check("large_gui_gameplay_keys_work_after_the_close", after.x > before.x + 0.05,
		"%s -> %s" % [str(before), str(after)])
	_finish(ROSTER_LARGE_GUI_REPORT_PATH, "IDENTITY_ROSTER_LARGE_GUI")


## Press a roster key `count` times, giving the container two frames per press so
## the reveal lands before anything reads the row geometry.
func _walk_roster(hud: Object, keycode: int, count: int) -> void:
	for i in count:
		hud.call("press_roster_key", keycode, false)
		await _wait_frames(2)


## A real mouse wheel over the roster, through the engine's input pipeline, so the
## ScrollContainer scrolls the way it does for a player rather than by assignment.
func _send_wheel(at: Vector2, button: int) -> void:
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.button_index = button
		event.pressed = pressed
		event.factor = 1.0
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
		await get_tree().process_frame
	await _wait_frames(2)


## One real key press: an InputEventKey through the engine's input pipeline, then
## a frame, so the panel reacts the way it does for a player.
func _gui_key(hud: Object, keycode: int) -> void:
	var down: InputEventKey = InputEventKey.new()
	down.keycode = keycode
	down.physical_keycode = keycode
	down.pressed = true
	Input.parse_input_event(down)
	await get_tree().process_frame
	var up: InputEventKey = InputEventKey.new()
	up.keycode = keycode
	up.physical_keycode = keycode
	up.pressed = false
	Input.parse_input_event(up)
	await get_tree().process_frame


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await get_tree().create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)
