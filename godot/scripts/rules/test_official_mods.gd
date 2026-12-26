extends SceneTree

## godot --headless --path godot --script res://scripts/rules/test_official_mods.gd
const Mods := preload("res://scripts/rules/official_mods.gd")
const FOG := "uf.fog_of_war"
const C := "uf.corruption"
const F := Mods.FINITE_WORLD

var checks := 0
var failures := 0


func _initialize() -> void:
	var legacy := Mods.resolve()
	_check(legacy.ok and legacy.enabled == {FOG: true, C: true, F: false}, "legacy default")
	_check(legacy.ok and legacy.versions == {FOG: 1, C: 1, F: 1}, "installed version")
	var disabled := Mods.resolve({FOG: false})
	_check(disabled.ok and disabled.enabled == {FOG: false, C: true, F: false}, "explicit opt-out")
	if disabled.ok:
		var saved: Dictionary = JSON.parse_string(JSON.stringify(disabled.enabled))
		_check(Mods.resolve(saved) == disabled, "disabled survives JSON round trip")
		disabled.enabled[FOG] = true
		disabled.versions[FOG] = 99
		_check(Mods.resolve({FOG: false}).enabled == {FOG: false, C: true, F: false}, "independent selections")
		_check(Mods.resolve() == legacy, "no state carried between worlds")
	_check(Mods.resolve({FOG: true}) == legacy, "explicit opt-in")
	_check_independent_choices(legacy)
	_reject(Mods.resolve({"unknown": true}), "unknown ID")
	_reject(Mods.resolve({FOG: "false"}), "string is not a boolean")
	_reject(Mods.resolve({FOG: 0}), "number is not a boolean")

	var corruption: Dictionary = Mods.Catalog.read(C, true).data
	var finite: Dictionary = Mods.Catalog.read(F, true).data
	_check(Mods.resolve({F: true}).enabled[F], "finite explicitly selectable")
	_reject(Mods._resolve({FOG: Mods.Catalog.read(FOG, true).data, C: corruption, F: finite.merged({"default_enabled": true}, true)}, {}), "finite cannot become default")
	var manifest := {
		"schema": 1, "id": FOG, "version": 1, "provider": "visibility", "default_enabled": false,
	}
	_check(Mods._resolve({FOG: manifest, C: corruption, F: finite}, {}).enabled == {FOG: false, C: true, F: false}, "uses manifest default")
	_reject(Mods._resolve({}, {}), "missing manifest")
	for patch in [
		{"id": "another"}, {"provider": "terrain"}, {"schema": 2}, {"version": 1.5},
		{"version": "1"}, {"default_enabled": 1}, {"script": "not-allowed.gd"},
	]:
		_reject(Mods._resolve({FOG: manifest.merged(patch, true), C: corruption, F: finite}, {}), str(patch))
	print("Official mods: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func _check_independent_choices(legacy: Dictionary) -> void:
	for fog: bool in [false, true]:
		for corruption: bool in [false, true]:
			for finite: bool in [false, true]:
				var selected := {FOG: fog, C: corruption, F: finite}
				var plan := Mods.resolve(selected)
				var label := "fog=%s corruption=%s finite=%s" % [fog, corruption, finite]
				_check(plan.get("ok") == true and plan.get("enabled") == selected, label)
				if plan.get("ok") == true:
					var restored: Dictionary = JSON.parse_string(JSON.stringify(plan.enabled))
					_check(Mods.resolve(restored) == plan, "JSON selection round trip: " + label)
	_check(Mods.resolve() == legacy, "matrix leaves legacy defaults unchanged")


func _reject(result: Dictionary, label: String) -> void:
	_check(not result.ok and not result.error.is_empty() and not result.has("enabled"), label)


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)
