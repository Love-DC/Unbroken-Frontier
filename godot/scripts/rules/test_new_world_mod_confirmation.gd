extends SceneTree

## Start with an isolated uf-new-mod-confirm-* profile, then:
## godot --headless --path godot --script res://scripts/rules/test_new_world_mod_confirmation.gd
const Launch := preload("res://scripts/rules/world_launch.gd")
const Save := preload("res://scripts/world/world_save.gd")
const MOD := "fixture.confirmation"
const FILE := "user://mods/" + MOD + ".json"
const CHOICE := {MOD: true}

var _total: int = 0
var _passed: int = 0


func _initialize() -> void:
	var profile_env := "APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME"
	var profile := OS.get_environment(profile_env).replace("\\", "/").simplify_path().trim_suffix("/")
	var user := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if not profile.is_absolute_path() or not profile.get_file().begins_with("uf-new-mod-confirm-") \
			or not user.to_lower().begins_with(profile.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves") or DirAccess.dir_exists_absolute("user://mods"):
		quit(2)
		return
	_run()
	print("UF_NEW_MOD_CONFIRMATION passed=%d total=%d" % [_passed, _total])
	quit(0 if _passed == 12 and _total == 12 else 1)


func _run() -> void:
	if not _check(DirAccess.make_dir_recursive_absolute("user://mods") == OK and _manifest(0.75),
			"create original in isolated profile"):
		return
	if not _check(Launch.stage_new(root, CHOICE, true).ok, "confirm original content"):
		return
	if not _check(_manifest(0.5), "replace the same id and version after confirmation"):
		return
	var refused := Launch.take(root)
	if not _check(not refused.ok and refused.error == "modules"
			and not Save.new("default").has_save_file() and Launch.take(root).is_empty(),
			"replacement is refused at handoff, consumes request, and writes no world"):
		return
	if not _check(_manifest(0.75) and Launch.stage_new(root, CHOICE).ok,
			"restore original and confirm again"):
		return
	var accepted := Launch.take(root)
	if not _check(accepted.ok and accepted.snapshot.enabled.get(MOD) == true
			and accepted.snapshot.versions.get(MOD) == 1 and accepted.snapshot.digests.has(MOD),
			"original handoff carries the canonical enabled choices, versions and digest"):
		return
	var session := Save.new(accepted.slot)
	if not _check(_manifest(0.5) and not session.configure_new_world_mods(accepted.enabled, accepted.snapshot).ok
			and not session.has_save_file(), "replacement also refused at final bind; no world written"):
		return
	if not _check(_manifest(0.75), "restore confirmation bytes"):
		return
	var bound := session.configure_new_world_mods(accepted.enabled, accepted.snapshot)
	_check(bound.ok and session.get_bound_rules().payload == accepted.snapshot
		and session.get_bound_rules().content.work_time_factor == 0.75 and not session.has_save_file(),
		"original content binds successfully into the same unused session without writing a world")
	if not _check(session.save_world(Vector2i.ZERO, 12.5, {}) and session.has_save_file(),
			"valid confirmation permits a real world commit"):
		return
	var live := Save.new(accepted.slot).load_world()
	if not _check(live.ok and float(live.get("world_time", -1.0)) == 12.5
			and live.official_mod_rules.payload == accepted.snapshot,
			"real cold load preserves the exact confirmed snapshot"):
		return
	var heap := _commit_default_world()
	_check(heap.ok and not heap.official_mod_rules.payload.enabled.has(MOD)
		and float(heap.get("world_time", -1.0)) == 3.0,
		"ordinary default new world still commits and reopens without opting in to the fixture MOD")


func _commit_default_world() -> Dictionary:
	if not Launch.stage_new(root, {}).ok:
		return {"ok": false}
	var default_launch := Launch.take(root)
	if not default_launch.ok or default_launch.snapshot.enabled.has(MOD):
		return {"ok": false}
	var session := Save.new(default_launch.slot)
	if not session.configure_new_world_mods(default_launch.enabled, default_launch.snapshot).ok \
			or not session.save_world(Vector2i.ZERO, 3.0, {}):
		return {"ok": false}
	return Save.new(default_launch.slot).load_world()


func _manifest(factor: float) -> bool:
	var file := FileAccess.open(FILE, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"schema": 1, "id": MOD, "version": 1, "provider": "content",
		"default_enabled": false, "work_time_factor": factor}))
	file.close()
	return true


func _check(ok: bool, label: String) -> bool:
	_total += 1
	_passed += int(ok)
	print("MOD_CONFIRM_PASS " if ok else "MOD_CONFIRM_FAIL ", label)
	return ok
