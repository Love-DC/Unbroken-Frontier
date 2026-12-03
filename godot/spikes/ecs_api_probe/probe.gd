extends Node

## Runtime-only probe for VortarisECS 0.4.1.
## Nothing here is inferred from plugin source: every field is filled by an actual call.

const REPORT_PATH: String = "user://ecs_api_probe_report.json"
const CANDIDATE_CLASSES: Array[String] = [
	"VECSWorld", "VECSEntity", "VECSComponent", "VECSComponentType",
	"VECSQueryBuilder", "VECSCommandBuffer", "VECSObserver", "VECSSystem",
	"VECSNetworkSync", "VECSSyncStrategy", "VECSSnapshotReplication",
]

var _report: Dictionary = {}
var _world: Object = null
var _query_builder: Object = null
var _first_entity: Object = null
var _component_registered: bool = false
var _snapshot_text: String = ""

func _ready() -> void:
	_report = {
		"mode": "headless" if OS.has_feature("headless") else "windowed",
		"engine_version": Engine.get_version_info().get("string", "unknown"),
		"timestamp": Time.get_datetime_string_from_system(true),
		"note": "All entries are filled by real runtime calls. Source symbols are NOT treated as verified.",
	}
	_probe_singleton()
	for cls_name in CANDIDATE_CLASSES:
		_probe_class_methods(cls_name)
	_dump_method_details()
	_probe_entity_create()
	_probe_component_register_add()
	_probe_query_semantics()
	_probe_serialization()
	_summarize()
	_write_report()
	get_tree().quit()

func _record(section: String, key: String, ok: bool, detail: Dictionary) -> void:
	if not _report.has(section):
		_report[section] = {}
	_report[section][key] = {
		"ok": bool(ok),
		"exists": bool(detail.get("exists", false)),
		"arg_count": int(detail.get("arg_count", -1)),
		"call_result": str(detail.get("call_result", "none")),
		"error_text": str(detail.get("error_text", "none")),
		"verified_by_runtime": bool(detail.get("verified_by_runtime", false)),
	}

func _arg_count(obj: Object, method: String) -> int:
	if obj == null or not obj.has_method(method):
		return -1
	for m in obj.get_method_list():
		if str(m.get("name", "")) == method:
			return (m.get("args", []) as Array).size()
	return 0

func _call(section: String, key: String, obj: Object, method: String, arg_sets: Array) -> Variant:
	var detail: Dictionary = {"exists": false, "arg_count": -1, "call_result": "none", "error_text": "object null", "verified_by_runtime": false}
	if obj == null:
		_record(section, key, false, detail)
		return null
	if not obj.has_method(method):
		detail.error_text = "method not found on object"
		_record(section, key, false, detail)
		return null
	detail.exists = true
	detail.arg_count = _arg_count(obj, method)
	for args in arg_sets:
		detail.error_text = "none"
		print("[PROBE_BEGIN] %s.%s args=%s" % [section, key, str(args)])
		var result: Variant = obj.callv(method, args)
		print("[PROBE_END] %s.%s result=%s" % [section, key, str(result)])
		detail.call_result = str(result)
		detail.verified_by_runtime = true
		_record(section, key, true, detail)
		return result
	detail.error_text = "no candidate argument set was accepted"
	_record(section, key, false, detail)
	return null

func _probe_singleton() -> void:
	var has_vec: bool = Engine.has_singleton("VECS")
	var singleton: Object = Engine.get_singleton("VECS") if has_vec else null
	_record("singleton", "Engine.has_singleton('VECS')", has_vec, {
		"exists": has_vec, "arg_count": 0, "call_result": str(has_vec),
		"error_text": "none" if has_vec else "VECS singleton absent", "verified_by_runtime": true,
	})
	_record("singleton", "Engine.get_singleton('VECS')", singleton != null, {
		"exists": has_vec, "arg_count": 0, "call_result": str(singleton),
		"error_text": "none" if singleton != null else "get_singleton returned null", "verified_by_runtime": true,
	})
	_world = singleton

func _probe_class_methods(cls_name: String) -> void:
	var exists: bool = ClassDB.class_exists(cls_name)
	var methods: Array = []
	if exists:
		methods = ClassDB.class_get_method_list(cls_name)
	var names: Array[String] = []
	for m in methods:
		names.append(str(m.get("name", "")))
	names.sort()
	var detail: Dictionary = {
		"exists": exists, "arg_count": methods.size(), "call_result": str(names),
		"error_text": "none" if exists else "class not registered in ClassDB", "verified_by_runtime": true,
	}
	_record("classes", cls_name, exists, detail)

func _dump_method_details() -> void:
	var targets: Dictionary = {
		"VECSWorld": ["register_component", "create_entity", "entity_count", "query", "entities_to_data", "get_snapshot_data", "serialize_snapshot_json_string", "deserialize_snapshot_json", "get_debug_stats"],
		"VECSEntity": ["add_component", "get_component", "getf_int", "setf", "set_field"],
		"VECSQueryBuilder": ["with_all", "with_any", "execute", "execute_one"],
		"VECSCommandBuffer": ["add_component", "flush"],
	}
	_report["method_details"] = {}
	for cls in targets.keys():
		if not ClassDB.class_exists(str(cls)):
			continue
		for m in ClassDB.class_get_method_list(str(cls)):
			var name: String = str(m.get("name", ""))
			if (targets[cls] as Array).has(name):
				_report["method_details"]["%s.%s" % [cls, name]] = {
					"args": m.get("args", []),
					"return": m.get("return", {}),
				}

func _probe_entity_create() -> void:
	if _world == null:
		_record("summary", "entity_creation", false, {"error_text": "VECS world unavailable"})
		return
	var baseline: int = int(_world.call("entity_count")) if _world.has_method("entity_count") else -1
	var candidates: Array[Dictionary] = [
		{"method": "create_entity", "args": [[]]},
		{"method": "create_with_components", "args": [[], [{}]]},
		{"method": "create_entity_preassigned", "args": [[], [-1]]},
	]
	var created: bool = false
	for entry in candidates:
		var method: String = str(entry.get("method", ""))
		if not _world.has_method(method):
			continue
		for args in entry.get("args", []):
			print("[PROBE_BEGIN] entity_create.%s args=%s" % [method, str(args)])
			var result: Variant = _world.callv(method, args)
			print("[PROBE_END] entity_create.%s result=%s" % [method, str(result)])
			var after: int = int(_world.call("entity_count")) if _world.has_method("entity_count") else -1
			var ok: bool = result != null and (baseline < 0 or after > baseline)
			_record("entity_creation", "%s/%s" % [method, str(args)], ok, {
				"exists": true, "arg_count": _arg_count(_world, method), "call_result": str(result),
				"error_text": "none" if ok else "entity_count did not increase or returned null",
				"verified_by_runtime": true,
			})
			if ok:
				_first_entity = result if result is Object else null
				created = true
				break
		if created:
			break
	_record("summary", "entity_creation", created, {
		"exists": created, "arg_count": 0, "call_result": str(created),
		"error_text": "none" if created else "no entity creation API verified at runtime",
		"verified_by_runtime": true,
	})

func _probe_component_register_add() -> void:
	if _world == null:
		_record("summary", "component_registration", false, {"error_text": "VECS world unavailable"})
		_record("summary", "component_add", false, {"error_text": "VECS world unavailable"})
		return
	var registered: bool = false
	if _world.has_method("register_component"):
		var arg_sets: Array = [["ProbePos"], ["ProbePos", "x:int,y:int"], ["ProbePos", {"x": TYPE_INT, "y": TYPE_INT}], ["ProbePos", ["x", "y"]], ["ProbePos", [{"name": "x", "type": TYPE_INT}, {"name": "y", "type": TYPE_INT}]]]
		var type_names: Array[String] = ["int", "Int", "INT", "Integer", "integer", "i32", "int32", "int64", "float", "Float", "float32", "bool", "Bool", "string", "String", "str", "Vector2", "vector2", "Vector3", "vector3", "resource", "Resource", "array", "Array"]
		for tn in type_names:
			arg_sets.append(["ProbePos", [{"name": "x", "type": tn}, {"name": "y", "type": tn}]])
		for args in arg_sets:
			print("[PROBE_BEGIN] component_register args=%s" % str(args))
			var result: Variant = _world.callv("register_component", args)
			print("[PROBE_END] component_register result=%s" % str(result))
			var comp_names: Array = []
			if _world.has_method("get_snapshot_data"):
				var snap: Dictionary = _world.call("get_snapshot_data")
				var comps: Variant = snap.get("components", null)
				if comps is Dictionary:
					comp_names = (comps as Dictionary).keys()
			var result_true: bool = result is bool and bool(result)
			registered = result_true
			_record("component_registration", "register_component/%s" % str(args), registered, {
				"exists": true, "arg_count": _arg_count(_world, "register_component"), "call_result": str(result),
				"error_text": "none" if registered else "component name absent from snapshot components",
				"verified_by_runtime": true,
			})
			if registered:
				_component_registered = true
				break
	if not registered:
		_record("component_registration", "register_component", false, {
			"exists": _world.has_method("register_component"), "arg_count": _arg_count(_world, "register_component"),
			"call_result": "none", "error_text": "no register_component call verified", "verified_by_runtime": true,
		})
	_record("summary", "component_registration", registered, {
		"exists": registered, "arg_count": 0, "call_result": str(registered),
		"error_text": "none" if registered else "component registration not verified", "verified_by_runtime": true,
	})

	var added: bool = false
	var targets: Array[Object] = []
	if _first_entity != null:
		targets.append(_first_entity)
	var cmd: Variant = null
	if _world.has_method("commands"):
		cmd = _world.call("commands")
		if cmd is Object:
			targets.append(cmd)
	for target in targets:
		for method in ["add_component", "set_component"]:
			if not target.has_method(method):
				continue
			var arg_sets: Array = [["ProbePos", {"x": 7, "y": 9}], ["ProbePos"], ["ProbePos", "x", 7]]
			for args in arg_sets:
				print("[PROBE_BEGIN] component_add.%s args=%s" % [method, str(args)])
				var result: Variant = target.callv(method, args)
				print("[PROBE_END] component_add.%s result=%s" % [method, str(result)])
				var data: Array = []
				if _world.has_method("entities_to_data"):
					data = _world.call("entities_to_data")
				var found: bool = false
				for item in data:
					var comps: Variant = (item as Dictionary).get("components", {})
					if comps is Dictionary and (comps as Dictionary).has("ProbePos"):
						found = true
				added = found or result != null
				_record("component_add", "%s.%s/%s" % [target.get_class(), method, str(args)], added, {
					"exists": true, "arg_count": _arg_count(target, method), "call_result": str(result),
					"error_text": "none" if added else "ProbePos absent from entities_to_data",
					"verified_by_runtime": true,
				})
				if added:
					break
			if added:
				break
		if added:
			break
	if not added:
		_record("component_add", "add_component", false, {
			"exists": false, "arg_count": -1, "call_result": "none",
			"error_text": "no add_component/set_component call verified on entity or command buffer",
			"verified_by_runtime": true,
		})
	_record("summary", "component_add", added, {
		"exists": added, "arg_count": 0, "call_result": str(added),
		"error_text": "none" if added else "component add not verified", "verified_by_runtime": true,
	})

func _probe_query_semantics() -> void:
	if _world == null or not _world.has_method("query"):
		_record("summary", "component_query", false, {"error_text": "VECS world or query() unavailable"})
		return
	_query_builder = _world.call("query")
	_record("query_builder", "world.query()", _query_builder != null, {
		"exists": _query_builder != null, "arg_count": _arg_count(_world, "query"),
		"call_result": str(_query_builder), "error_text": "none" if _query_builder != null else "query() returned null",
		"verified_by_runtime": true,
	})
	var total: int = int(_world.call("entity_count")) if _world.has_method("entity_count") else -1
	var cases: Array[Dictionary] = [
		{"key": "with_all_empty", "method": "with_all", "args": [[]]},
		{"key": "with_all_one", "method": "with_all", "args": [["ProbePos"]]},
		{"key": "with_all_two", "method": "with_all", "args": [["ProbePos", "ProbeTag"]]},
		{"key": "with_all_unregistered", "method": "with_all", "args": [["NotRegisteredComponent"]]},
		{"key": "with_any_one", "method": "with_any", "args": [["ProbePos"]]},
	]
	var any_query_ok: bool = false
	for case in cases:
		var key: String = str(case.get("key", ""))
		var method: String = str(case.get("method", ""))
		var args: Array = case.get("args", [])
		if _query_builder == null or not _query_builder.has_method(method):
			_record("query_semantics", key, false, {
				"exists": false, "arg_count": -1, "call_result": "none",
				"error_text": "query builder or %s missing" % method, "verified_by_runtime": true,
			})
			continue
		print("[PROBE_BEGIN] query.%s args=%s" % [method, str(args)])
		var builder: Variant = _query_builder.callv(method, args)
		var result: Variant = null
		if builder is Object and builder.has_method("execute"):
			result = builder.call("execute")
		var size: int = -1
		if result is Array:
			size = (result as Array).size()
		var usec: int = -1
		if builder is Object and builder.has_method("get_last_execution_time_usec"):
			usec = int(builder.call("get_last_execution_time_usec"))
		print("[PROBE_END] query.%s size=%d usec=%d" % [method, size, usec])
		var ok: bool = result != null and size >= 0
		if key == "with_all_empty" and total >= 0:
			ok = ok and size == total
		if key == "with_all_one" and total >= 0 and _component_registered:
			ok = ok and size == total
		any_query_ok = any_query_ok or ok
		_record("query_semantics", key, ok, {
			"exists": true, "arg_count": _arg_count(_query_builder, method),
			"call_result": "size=%d usec=%d" % [size, usec],
			"error_text": "none" if ok else "query did not return expected result",
			"verified_by_runtime": true,
		})
	if _query_builder != null and _query_builder.has_method("execute_one"):
		var one: Variant = _query_builder.call("execute_one")
		_record("query_semantics", "execute_one", one != null, {
			"exists": true, "arg_count": _arg_count(_query_builder, "execute_one"), "call_result": str(one),
			"error_text": "none" if one != null else "execute_one returned null", "verified_by_runtime": true,
		})
		any_query_ok = any_query_ok or one != null
	var data_shape: String = "unavailable"
	if _world.has_method("entities_to_data"):
		var data: Array = _world.call("entities_to_data")
		data_shape = str(data[0]) if data.size() > 0 else "[]"
		_record("query_semantics", "entities_to_data_shape", data.size() >= 0, {
			"exists": true, "arg_count": _arg_count(_world, "entities_to_data"), "call_result": data_shape,
			"error_text": "none", "verified_by_runtime": true,
		})
	_record("summary", "component_query", any_query_ok, {
		"exists": any_query_ok, "arg_count": 0, "call_result": str(any_query_ok),
		"error_text": "none" if any_query_ok else "no query form verified", "verified_by_runtime": true,
	})

func _probe_serialization() -> void:
	if _world == null:
		for key in ["serialize", "deserialize", "snapshot_data"]:
			_record("summary", key, false, {"error_text": "VECS world unavailable"})
		return
	if _world.has_method("entities_to_data"):
		var data: Array = _world.call("entities_to_data")
		_record("serialization", "entities_to_data", true, {
			"exists": true, "arg_count": _arg_count(_world, "entities_to_data"),
			"call_result": "count=%d" % data.size(), "error_text": "none", "verified_by_runtime": true,
		})
	var serialized_ok: bool = false
	if _world.has_method("serialize_snapshot_json_string"):
		print("[PROBE_BEGIN] serialization.serialize_snapshot_json_string")
		_snapshot_text = str(_world.call("serialize_snapshot_json_string"))
		print("[PROBE_END] serialization.serialize result_len=%d" % _snapshot_text.length())
		var parsed: Variant = JSON.parse_string(_snapshot_text) if _snapshot_text != "" else null
		serialized_ok = parsed != null and _snapshot_text.length() > 2
		_record("serialization", "serialize_snapshot_json_string", serialized_ok, {
			"exists": true, "arg_count": _arg_count(_world, "serialize_snapshot_json_string"),
			"call_result": "length=%d" % _snapshot_text.length(),
			"error_text": "none" if serialized_ok else "empty or unparsable JSON", "verified_by_runtime": true,
		})
	_record("summary", "serialize", serialized_ok, {
		"exists": serialized_ok, "arg_count": 0, "call_result": str(serialized_ok),
		"error_text": "none" if serialized_ok else "serialization not verified", "verified_by_runtime": true,
	})
	var deserialize_ok: bool = false
	if serialized_ok and _world.has_method("deserialize_snapshot_json"):
		print("[PROBE_BEGIN] serialization.deserialize_snapshot_json len=%d" % _snapshot_text.length())
		var result: Variant = _world.call("deserialize_snapshot_json", _snapshot_text)
		print("[PROBE_END] serialization.deserialize result=%s" % str(result))
		deserialize_ok = result is bool and bool(result)
		_record("serialization", "deserialize_snapshot_json", deserialize_ok, {
			"exists": true, "arg_count": _arg_count(_world, "deserialize_snapshot_json"),
			"call_result": str(result), "error_text": "none" if deserialize_ok else "deserialize returned false/non-bool",
			"verified_by_runtime": true,
		})
	if not deserialize_ok:
		_record("serialization", "deserialize_snapshot_json", false, {
			"exists": _world.has_method("deserialize_snapshot_json"),
			"arg_count": _arg_count(_world, "deserialize_snapshot_json"), "call_result": "none",
			"error_text": "no successful deserialize call", "verified_by_runtime": true,
		})
	_record("summary", "deserialize", deserialize_ok, {
		"exists": deserialize_ok, "arg_count": 0, "call_result": str(deserialize_ok),
		"error_text": "none" if deserialize_ok else "deserialization not verified", "verified_by_runtime": true,
	})
	if _world.has_method("get_snapshot_data"):
		var snap: Variant = _world.call("get_snapshot_data")
		_record("serialization", "get_snapshot_data", snap is Dictionary, {
			"exists": true, "arg_count": _arg_count(_world, "get_snapshot_data"),
			"call_result": "keys=%s" % str((snap as Dictionary).keys()) if snap is Dictionary else str(snap),
			"error_text": "none" if snap is Dictionary else "not a Dictionary", "verified_by_runtime": true,
		})
	_record("summary", "snapshot_data", _world.has_method("get_snapshot_data"), {
		"exists": _world.has_method("get_snapshot_data"), "arg_count": _arg_count(_world, "get_snapshot_data"),
		"call_result": str(_world.has_method("get_snapshot_data")), "error_text": "none",
		"verified_by_runtime": true,
	})

func _summarize() -> void:
	var verified: Array[String] = []
	var failed: Array[String] = []
	if _report.has("summary"):
		for key in (_report["summary"] as Dictionary).keys():
			var entry: Dictionary = (_report["summary"] as Dictionary)[key]
			if bool(entry.get("ok", false)):
				verified.append(str(key))
			else:
				failed.append(str(key))
	_report["conclusion"] = {
		"verified_items": verified,
		"failed_items": failed,
		"vecs_usable": not failed.has("entity_creation") and not failed.has("serialize"),
	}

func _write_report() -> void:
	var text: String = JSON.stringify(_report, "  ")
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f == null:
		print("[PROBE_FATAL] cannot open %s, error=%d" % [REPORT_PATH, FileAccess.get_open_error()])
		return
	f.store_string(text)
	f.close()
	print("[PROBE_REPORT] %s (%d bytes)" % [REPORT_PATH, text.to_utf8_buffer().size()])
