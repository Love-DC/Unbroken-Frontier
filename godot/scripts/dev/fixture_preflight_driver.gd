extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## Preflight persistent fixtures before any consumer scene starts. The producer
## id is included in every failure so a missing save is attributed to the suite
## that should have created it, not only to the consumer that later loads it.
func _ready() -> void:
	var producer: String = "unknown"
	var slots: PackedStringArray = []
	for arg in OS.get_cmdline_user_args():
		var value: String = str(arg)
		if value.begins_with("--uf-fixture-producer="):
			producer = value.trim_prefix("--uf-fixture-producer=")
		elif value.begins_with("--uf-fixture-slots="):
			slots = value.trim_prefix("--uf-fixture-slots=").split(",")
	var passed: int = 0
	var failed: int = 0
	for slot_v in slots:
		var slot: String = str(slot_v).strip_edges()
		if slot == "":
			continue
		var path: String = "user://saves/%s/world.json" % slot
		var exists: bool = FileAccess.file_exists(path)
		var valid: bool = false
		var bytes: int = 0
		if exists:
			bytes = FileAccess.get_file_as_bytes(path).size()
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			valid = bytes > 0 and parsed is Dictionary \
				and str((parsed as Dictionary).get("format", "")) == "uf_world"
		if valid:
			passed += 1
			print("[PASS] fixture slot=%s bytes=%d" % [slot, bytes])
		else:
			failed += 1
			print("[FAIL] fixture slot=%s producer=%s path=%s exists=%s bytes=%d valid_world=%s" % [
				slot, producer, path, str(exists), bytes, str(valid),
			])
	var total: int = passed + failed
	var ok: bool = total > 0 and failed == 0
	print("[UF_FIXTURE_RESULT] producer=%s total=%d passed=%d failed=%d ok=%s" % [
		producer, total, passed, failed, str(ok),
	])
	var exit_code: int = RegressionResultScript.finish(total, passed, failed, ok)
	get_tree().quit(exit_code)
