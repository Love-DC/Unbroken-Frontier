extends SceneTree

## godot --headless --path godot --script res://scripts/rules/test_official_mod_save.gd
const SaveMods := preload("res://scripts/rules/official_mod_save.gd")
const FOG := "uf.fog_of_war"
const C := "uf.corruption"
const LEGACY := {"version": 1, "enabled": {FOG: true}, "versions": {FOG: 1}}
const ON := {"version": 3, "enabled": {FOG: true, C: true}, "versions": {FOG: 1, C: 1}}
const OFF := {"version": 3, "enabled": {FOG: false, C: true}, "versions": {C: 1}}

var checks := 0
var failures := 0


func _initialize() -> void:
	var preferences := {FOG: false}
	var first := SaveMods.for_new_world(preferences)
	preferences[FOG] = true
	var second := SaveMods.for_new_world(preferences)
	_check(first.ok and first.payload == OFF, "off is explicit without a version pin")
	_check(second.ok and second.payload == ON, "on pins the module version")
	_check(SaveMods.for_new_world().ok, "new game accepts manifest defaults")
	if first.ok and second.ok:
		first.enabled[FOG] = true
		second.enabled[FOG] = false
		_check(first.payload == OFF and second.payload == ON, "runtime maps do not alias snapshots")
		var slot_a := _round_trip(first.payload)
		var slot_b := _round_trip(second.payload)
		_check(slot_a.ok and slot_a.enabled == {FOG: false, C: true}, "slot A reloads disabled")
		_check(slot_b.ok and slot_b.enabled == {FOG: true, C: true}, "slot B reloads enabled")
		_check(_round_trip(first.payload) == slot_a, "returning to slot A ignores slot B")
		if slot_a.ok:
			slot_a.payload.enabled[FOG] = true
			_check(slot_a.enabled == {FOG: false, C: true}, "changing output snapshot does not alter runtime")

	for version in [1, 2, 3, 4]:
		var old := {"version": version, "world_time": 12.5}
		var restored := SaveMods.from_world(old)
		_check(restored.ok and restored.payload == ON and not old.has(SaveMods.FIELD),
			"legacy v%d stays on without rewriting input" % version)
	_reject(SaveMods.from_world({}), "missing root version")
	_reject(SaveMods.from_world({"version": SaveMods.MOD_WORLD_VERSION}), "v5 needs a snapshot")
	_reject(SaveMods.from_world({"version": 4, "official_mods": ON}), "v4 cannot declare a snapshot")
	for version in [null, "4", 3.5, false, 0, 6, NAN, INF]:
		_reject(SaveMods.from_world({"version": version}), "invalid root version %s" % [version])
	for selection in [null, [], false, {FOG: "false"}, {"unknown": false}]:
		_reject(SaveMods.for_new_world(selection), "bad new-world choice %s" % [selection])
	for invalid in [null, false, [], {}, {"version": 1, "enabled": {FOG: false}}]:
		_reject(_restore(invalid), "invalid snapshot %s" % [invalid])
	for patch in [
		{"extra": true}, {"version": 2}, {"version": 1.5}, {"version": "1"}, {"version": true},
		{"enabled": null}, {"enabled": {}}, {"enabled": {FOG: 1, C: true}}, {"enabled": {FOG: "false", C: true}},
		{"enabled": {FOG: true, C: true, "unknown": false}}, {"versions": []}, {"versions": {}},
		{"versions": {FOG: 2, C: 1}}, {"versions": {FOG: "1", C: 1}}, {"versions": {FOG: 1.5, C: 1}},
		{"versions": {FOG: true, C: 1}}, {"versions": {FOG: 1, C: 1, "unknown": 1}},
	]:
		_reject(_restore(ON.merged(patch, true)), "invalid mod snapshot %s" % [patch])
	_reject(_restore(OFF.merged({"versions": {FOG: 1, C: 1}}, true)), "disabled mod must not be pinned")
	_reject(_restore(OFF.merged({"enabled": {}}, true)), "absence is not explicit off")
	var legacy := _restore(LEGACY)
	_check(legacy.ok and legacy.payload == ON, "v5 legacy v1 snapshot retains both historical rules")
	var corruption_off := SaveMods.for_new_world({C: false})
	_check(corruption_off.ok and corruption_off.payload == {"version": 3, "enabled": {FOG: true, C: false}, "versions": {FOG: 1}}, "explicit corruption OFF independently preserves fog")
	_check(_round_trip(corruption_off.payload).enabled == {FOG: true, C: false}, "explicit corruption OFF stays off")
	var input := ON.duplicate(true)
	var output := _restore(input)
	if output.ok:
		output.payload.versions[FOG] = 9
	_check(output.ok and input == ON, "reload does not alias the parsed input")
	print("Official mod saves: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func _restore(snapshot: Variant) -> Dictionary:
	return SaveMods.from_world({"version": SaveMods.MOD_WORLD_VERSION, "official_mods": snapshot})


func _round_trip(snapshot: Dictionary) -> Dictionary:
	var root_data := {"version": SaveMods.MOD_WORLD_VERSION, "official_mods": snapshot}
	return SaveMods.from_world(JSON.parse_string(JSON.stringify(root_data, "  ")))


func _reject(result: Dictionary, label: String) -> void:
	_check(not result.ok and not result.error.is_empty() and not result.has("enabled")
		and not result.has("payload"), label)


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)
