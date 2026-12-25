extends SceneTree

## Isolated codec regression. Register wider fixture IDs directly: the public
## MOD manifest still deliberately rejects them until chunk/atlas support lands.
const Exploration := preload("res://scripts/world/exploration_state.gd")
const Content := preload("res://scripts/rules/active_content.gd")
const Plants := preload("res://scripts/world/plant_types.gd")

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error(label)


func _fixture(id: int, label: String) -> Dictionary:
	return {"id": id, "name": label, "color": "#d44d31", "weight": 0.1}


func _payload(version: int, plant: int, fauna: int = 0) -> Dictionary:
	var record := [-2, 7, 2, 0, 0, 0, 0, plant]
	if version >= 4:
		record.append(fauna)
	return JSON.parse_string(JSON.stringify({"version": version, "cells": [record]}))


func _run() -> void:
	var lineage_a := {"plants": [_fixture(15, "Flax"), _fixture(16, "Reed"), _fixture(255, "Root")]}
	var previous := Content.swap(lineage_a)
	var tile := Vector2i(-2, 7)
	var fog := Exploration.new()
	# Raw persisted legacy values, independent of the encoder under test.
	_check(fog.deserialize(_payload(3, 31)), "v3 loads mature ID 15")
	_check(fog.get_state(tile) == Exploration.EXPLORED, "loaded observation remains hidden")
	_check(fog.get_remembered_plant(tile).species == 15, "v3 identity")
	_check(fog.get_remembered_plant(tile).mature, "v3 maturity")
	_check(not fog.get_remembered_fauna(tile).known, "v3 never invents an animal")
	_check(fog.deserialize(_payload(4, 32, 49)), "v4 corrupted tile and mature male animal load")
	_check(fog.get_remembered_plant(tile).corrupted, "v4 corruption stays distinct")
	_check(int(fog.serialize().version) == 4, "legacy-only save keeps v4 for downgrade compatibility")
	_check(int(Exploration.new().serialize().version) == 4, "empty memory does not opt into v5")
	_check(fog.get_remembered_fauna(tile).species == 1 and fog.get_remembered_fauna(tile).mature
		and fog.get_remembered_fauna(tile).male, "v4 fauna bits survive")
	_check(Exploration.encode_plant(15, true, false) == 31, "legacy encoding unchanged")
	_check(Exploration.encode_plant(2, true, false) == 18, "built-in encoding unchanged")

	var reed := Exploration.encode_plant(16, true, false)
	var root := Exploration.encode_plant(255, false, false)
	_check(reed != 0 and reed != 16 and reed != 32 and reed != root, "wide codes do not alias flags")
	_check(not fog.deserialize(_payload(4, reed)), "wide code under v4 is refused")
	_check(fog.get_remembered_plant(tile).corrupted, "failed load preserves old observation")
	var old_tile := Vector2i(4, -1)
	var corrupt_tile := Vector2i(9, -2)
	fog.mark_visible(old_tile, 2, null, 31)
	fog.mark_visible(corrupt_tile, 2, null, 32)
	fog.mark_visible(tile, 2, null, reed, 49)
	fog.clear_visible()
	var saved: Dictionary = JSON.parse_string(JSON.stringify(fog.serialize()))
	_check(int(saved.version) == 5, "wide observation writes v5")
	var restored := Exploration.new()
	_check(restored.deserialize(saved), "v5 survives JSON and a new state")
	_check(restored.get_remembered_plant(tile).species == 16
		and restored.get_remembered_plant(tile).mature, "v5 restores ID and maturity")
	_check(restored.get_remembered_fauna(tile).male, "v5 retains fauna")
	_check(restored.get_remembered_plant(old_tile).species == 15
		and restored.get_remembered_plant(old_tile).mature, "v5 can mix legacy and wide IDs")
	_check(restored.get_remembered_plant(corrupt_tile).corrupted
		and restored.get_remembered_plant(corrupt_tile).species == 0, "v5 distinguishes corruption in a mixed page")
	_check(restored.deserialize(_payload(5, root)), "highest uint8 ID loads")
	_check(restored.get_remembered_plant(tile).species == 255
		and not restored.get_remembered_plant(tile).mature, "255 does not alias a legacy plant")
	for invalid: int in [16, 48, reed | 1, reed | 32, reed | 128, (15 << 8) | 64, (256 << 8) | 64]:
		_check(not restored.deserialize(_payload(5, invalid)), "refuse malformed code %d" % invalid)
	_check(restored.get_remembered_plant(tile).species == 255, "bad values are not applied")
	_check(Exploration.encode_plant(256, true, false) == -1, "unsupported live ID cannot alias")
	restored.mark_visible(tile, 2, null, Exploration.encode_plant(256, true, false))
	_check(restored.get_remembered_plant(tile).species == 255, "unavailable live identity keeps memory")

	# Different slot has only its own definitions. No fallback to another species.
	Content.swap({"plants": [_fixture(15, "Other crop")]})
	var slot_b := Exploration.new()
	_check(slot_b.deserialize(_payload(4, 31)) and Plants.name_for(15) == "Other crop",
		"legacy ID is resolved in the current slot's definition table")
	_check(not slot_b.deserialize(saved), "other slot cannot load unregistered 16")
	_check(slot_b.get_remembered_plant(tile).species == 15, "rejected cross-slot read keeps slot B")
	Content.swap(lineage_a)
	_check(restored.deserialize(saved) and Plants.name_for(16) == "Reed",
		"re-enter original content scope and restore the matching identity")
	Content.swap(previous)
	print("Plant memory compatibility: %d/%d passed" % [_checks - _failures, _checks])
	quit(1 if _failures else 0)
