extends SceneTree

const REPORT_TEMPLATE: String = "user://ecs_facade_report_%s.json"

func _initialize() -> void:
	var backend: String = "native"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--backend="):
			backend = str(arg.substr(10))
	var report: Dictionary = {"backend": backend, "checks": {}, "ok": false}
	var ecs_script: Script = load("res://scripts/ecs/ecs_world.gd")
	var world: Object = ecs_script.new(backend)
	report["actual_backend"] = world.backend_name()
	_report(report, "backend_selected", world.backend_name() == backend)

	var ids: Array[int] = []
	for i in 4:
		var id: int = world.create_entity()
		ids.append(id)
		var ok_pos: bool = world.set_component(id, "UFPos", "value", Vector2i(i, -i))
		var ok_flag: bool = world.set_component(id, "UFFlag", "on", i % 2 == 0)
		var ok_chunk: bool = world.set_component(id, "UFChunk", "coord", Vector2i(i * 2, i * 3))
		var ok_tint: bool = world.set_component(id, "UFTint", "color", Color(0.1 * i, 0.2, 0.3, 1.0))
		_report(report, "entity_%d_create" % i, id >= 0)
		_report(report, "entity_%d_components" % i, ok_pos and ok_flag and ok_chunk and ok_tint)
		_report(report, "entity_%d_get" % i, JSON.stringify(world.get_component(id, "UFPos", "value")) == JSON.stringify(Vector2i(i, -i)))

	_report(report, "query_all", world.query_all_component("UFPos").size() == 4)
	var snap1: Dictionary = world.snapshot()
	_report(report, "snapshot_shape", snap1.has("entities") and (snap1["entities"] as Array).size() == 4)

	var world2: Object = ecs_script.new(backend)
	var restored: bool = world2.restore(snap1)
	_report(report, "restore", restored)
	var snap2: Dictionary = world2.snapshot()
	var diff_ok: bool = world.normalize_snapshot(snap1) == world2.normalize_snapshot(snap2)
	_report(report, "roundtrip_diff_zero", diff_ok)
	report["stats_1"] = world.stats()
	report["stats_2"] = world2.stats()
	report["snapshot_1"] = snap1
	report["snapshot_2"] = snap2

	var all_ok: bool = true
	for key in report["checks"].keys():
		if not bool(report["checks"][key]):
			all_ok = false
	report["ok"] = all_ok
	var path: String = REPORT_TEMPLATE % backend
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
	print("[FACADE_RESULT] backend=%s ok=%s checks=%s" % [backend, str(all_ok), str(report["checks"])])
	print("[FACADE_REPORT] " + path)
	quit()

func _report(report: Dictionary, key: String, ok: bool) -> void:
	report["checks"][key] = ok
	print("[FACADE_CHECK] %s=%s" % [key, str(ok)])
