extends SceneTree
## Run with Godot 4.7.2: --headless --path godot --script res://scripts/world/test_progress_units.gd

const Units = preload("res://scripts/world/progress_units.gd")
const THRESHOLDS := [0.025, 0.1, 0.5, 1.0, 1.5, 2.0, 4.0, 6.0, 10.0, 50.0, 100.0, 150.0, 3600.0, 14400.0, 1e6]
const TOP := 999_999
const FULL := 1_000_000
const EPS := 0.000001

var _total := 0
var _failed := 0


func _initialize() -> void:
	_check(Units.PPM_SCALE == FULL and Units.FULL_PPM == FULL and
		Units.NOT_FULL_MAX_PPM == TOP and Units.PROGRESS_EPSILON == EPS, "frozen constants")
	_test_encoding_and_boundary()
	_test_canonical_roundtrip()
	_test_legacy()
	_test_validation()
	_test_independence()
	print("[PROGRESS_UNITS_RESULT] total=%d failed=%d ok=%s" %
		[_total, _failed, str(_failed == 0)])
	quit(0 if _failed == 0 else 1)


func _test_encoding_and_boundary() -> void:
	_check(Units.encode_ppm(0.0, 4.0, false) == 0, "zero progress")
	_check(Units.encode_ppm(-0.2, 4.0, false) == 0, "negative progress clamps")
	_check(Units.encode_ppm(0.5, 4.0, false) == 125_000, "middle progress")
	_check(Units.encode_ppm(4.0 - 2.0 * EPS, 4.0, false) == TOP, "work just below finish")
	_check(Units.encode_ppm(4.0, 4.0, false) == TOP, "exact threshold not finished")
	_check(Units.encode_ppm(8.0, 4.0, false) == TOP, "above threshold not finished")
	_check(Units.encode_ppm(8.0, 4.0, true) == FULL, "actual finish")
	_check(Units.encode_ppm(4.0, 0.0, false) == 0, "zero threshold")
	_check(Units.encode_ppm(4.0, -1.0, false) == 0, "negative threshold")
	_check(Units.encode_ppm(0.0, 0.0, true) == FULL, "instant finish")
	_check(Units.seconds_from_ppm(FULL, 0.0) == 0.0, "instant complete decodes to zero")
	_check(Units.seconds_from_ppm(1, 0.0) == 0.0, "zero threshold decodes to zero")
	_check(Units.seconds_from_ppm(1, -1.0) == 0.0, "negative threshold decodes to zero")
	_check(Units.seconds_from_ppm(-1, 4.0) == 0.0, "negative ppm decodes to zero")
	for threshold: float in [EPS, 1.5e-6, 2.0 * EPS]:
		for ppm in [0, 1, 500_000, TOP]:
			_check(Units.seconds_from_ppm(ppm, threshold) == 0.0,
				"non-finished illegal threshold %s / %d" % [threshold, ppm])
	_check(absf(Units.seconds_from_ppm(TOP, 0.025) - 0.024998) < 1e-15,
		"0.025-second clamp probe")
	_check(Units.encode_ppm(Units.seconds_from_ppm(TOP, 0.025), 0.025, false) == 999_920,
		"0.025-second canonical ppm")
	_check(absf(Units.seconds_from_ppm(999_998, 0.1) - 0.099998) < 1e-15,
		"0.1-second clamp probe")
	_check(Units.encode_ppm(Units.seconds_from_ppm(999_998, 0.1), 0.1, false) == 999_980,
		"0.1-second canonical ppm")
	_check(Units.encode_ppm(Units.seconds_from_ppm(999_980, 0.1), 0.1, false) == 999_980,
		"0.1-second canonical ppm stays fixed")
	_check(Units.encode_ppm(Units.seconds_from_ppm(129_650, 4.0), 4.0, false) == 129_650,
		"4-second old floor drift probe")


func _test_canonical_roundtrip() -> void:
	for threshold: float in THRESHOLDS:
		var cap_seconds := maxf(0.0, threshold - 2.0 * EPS)
		var canonical_top := Units.encode_ppm(Units.seconds_from_ppm(TOP, threshold), threshold, false)
		var formula_top := clampi(floori((1.0 - 2.0 * EPS / threshold) * FULL + 1e-6), 0, TOP)
		_check(canonical_top == formula_top, "canonical top %s" % threshold)
		_check((canonical_top == TOP) == (threshold >= 2.0), "canonical top band %s" % threshold)
		_check(Units.encode_ppm(Units.seconds_from_ppm(canonical_top, threshold), threshold, false)
			== canonical_top, "canonical top stays fixed %s" % threshold)
		_check(Units.seconds_from_ppm(FULL, threshold) == threshold and
			Units.encode_ppm(threshold, threshold, true) == FULL, "full ppm %s" % threshold)
		for ppm in range(0, FULL, 997):
			_check_sample(ppm, threshold, canonical_top)
		# Cover every clipped value and the immediate neighborhood below it.
		for ppm in range(maxi(0, canonical_top - 8), FULL):
			_check_sample(ppm, threshold, canonical_top)
		var probe := minf(threshold * 0.5, cap_seconds)
		var encoded := Units.encode_ppm(probe, threshold, false)
		_check(encoded == Units.encode_ppm(probe, threshold, false), "repeatability %s" % threshold)
	_check(Units.encode_ppm(Units.seconds_from_ppm(TOP, 1.0), 1.0, false) == 999_998,
		"one-second canonical ppm")
	# r=1e6 makes one ppm one second. Probe both sides of the encoding bias.
	_check(Units.encode_ppm(10.0 - 0.5 * EPS, 1e6, false) == 10, "small upward rounding")
	_check(Units.encode_ppm(10.0 - 1.5 * EPS, 1e6, false) == 9, "rounding cannot cross > epsilon")


func _check_sample(ppm: int, threshold: float, canonical_top: int) -> void:
	var decoded := Units.seconds_from_ppm(ppm, threshold)
	var raw := float(ppm) / FULL * threshold
	var encoded := Units.encode_ppm(decoded, threshold, false)
	var canonical := encoded == mini(ppm, canonical_top)
	var safe := decoded + EPS < threshold and decoded >= 0.0
	var bounded := raw >= decoded and raw - decoded <= 2.0 * EPS
	_check(canonical and safe and bounded, "ppm %d at %s" % [ppm, threshold])


func _test_legacy() -> void:
	_check(Units.legacy_ppm_from_seconds(0.0, 0.0, true) == FULL, "legacy instant finish")
	_check(Units.legacy_ppm_from_seconds(8.0, 4.0, true) == FULL, "legacy finished above threshold")
	_check(Units.legacy_ppm_from_seconds(8.0, 0.0, false) == 0, "legacy zero threshold")
	_check(Units.legacy_ppm_from_seconds(8.0, -1.0, false) == 0, "legacy negative threshold")
	_check(Units.legacy_ppm_from_seconds(-1.0, 4.0, false) == 0, "legacy clamps negative")
	_check(Units.legacy_ppm_from_seconds(2.0, 4.0, false) == 500_000, "legacy intermediate")
	_check(Units.legacy_ppm_from_seconds(4.0, 4.0, false) == TOP, "legacy default exact threshold")
	_check(Units.legacy_ppm_from_seconds(8.0, 4.0, false) == TOP, "legacy default above threshold")
	_check(Units.legacy_ppm_from_seconds(4.0, 4.0, false, FULL) == FULL, "legacy explicit full cap")
	_check(Units.legacy_ppm_from_seconds(8.0, 4.0, false, FULL) == FULL, "legacy full cap above threshold")
	_check(Units.legacy_ppm_from_seconds(10.0 - 0.5 * EPS, 1e6, false) == 9,
		"legacy retains unadjusted floor")


func _test_validation() -> void:
	for value: Variant in [0, 1, TOP, FULL, 0.0, 1.0, 999999.0, 1000000.0]:
		_check(Units.is_valid_ppm(value), "valid ppm %s (%s)" % [value, typeof(value)])
	for value: Variant in [-1, -0.5, FULL + 1, 1000000.5, 0.25, "1000000", null,
		true, false, INF, -INF, NAN]:
		_check(not Units.is_valid_ppm(value), "invalid ppm %s (%s)" % [value, typeof(value)])
	var parsed: Variant = JSON.parse_string(JSON.stringify([0, TOP, FULL, 1000000.5, "1000000"]))
	_check(parsed is Array and Units.is_valid_ppm(parsed[0]) and Units.is_valid_ppm(parsed[1])
		and Units.is_valid_ppm(parsed[2]) and not Units.is_valid_ppm(parsed[3])
		and not Units.is_valid_ppm(parsed[4]), "JSON integers and corruption")


func _test_independence() -> void:
	var source := FileAccess.get_file_as_string("res://scripts/world/progress_units.gd")
	_check(source.begins_with("extends RefCounted\n"), "module base")
	for token in ["static var", "preload(", "load(", "FileAccess", "get_node"]:
		_check(not source.contains(token), "module excludes %s" % token)


func _check(condition: bool, label: String) -> void:
	_total += 1
	if not condition:
		_failed += 1
		print("[PROGRESS_UNITS_FAIL] %s" % label)
