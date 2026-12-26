extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const OFFSETS := [Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(-1, 1),
	Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, 2), Vector2i(1, 2)]
var passed := 0
var game: Node
var colony: Object


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_DRILL_DISCHARGE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func valid(site: Vector2i) -> bool:
	if not bool((colony.call("can_place", Buildings.TYPE_DEEP_DRILLER, site) as Dictionary).get("ok", false)):
		return false
	for offset: Vector2i in OFFSETS:
		var tile := site + offset
		if not bool(game.call("_stockpile_ground", tile)) or bool(game.call("has_ground_items", tile)) \
				or game.call("_colonist_on_tile", tile) != null:
			return false
	return true


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-drill-discharge-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _frame in 100:
		await process_frame
	colony = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	game.call("debug_credit_research", Research.TECH_DEEP_DRILLING, Research.required_seconds(Research.TECH_DEEP_DRILLING))
	var resident: Node = game.call("_colonist_by_id", str(ids[0]))
	var here: Vector2i = resident.call("world_tile")
	var origin := here
	for y in range(-4, 5):
		for x in range(-4, 5):
			var at := here + Vector2i(x, y)
			if at != here and valid(at):
				origin = at
				break
		if origin != here:
			break
	if origin == here:
		finish()
		return
	var placed: Dictionary = colony.call("place_building", Buildings.TYPE_DEEP_DRILLER, origin)
	if not placed.get("ok", false):
		finish()
		return
	var drill := str(placed.id)
	var local_ledger: Object = colony.get("_underground")
	# Controlled already discovered ore, not a geological-generation probe.
	local_ledger.call("_insert", {"id": "outcome-fixture", "scanner_id": "b998", "index": 0,
		"ore_id": 1, "cells": [{"x": origin.x, "y": origin.y, "remaining": 5}]})
	var ore: String = Items.ore_item_id(1)
	var normal := origin + Vector2i(0, -1)
	var marked := origin + Vector2i(1, 2)
	var output := func(item: String, count: int) -> bool:
		return bool(game.call("_write_drill_output", item, count, drill))
	var first: Dictionary = colony.call("extract_underground", drill, output)
	if not first.is_empty() and int(first.remaining) == 4 and int(game.call("ground_item_count", normal, ore)) == 1:
		passed += 1
	if int(game.call("mark_stockpile_rect", marked, marked, false)) != 1:
		finish()
		return
	var steered: Dictionary = colony.call("extract_underground", drill, output)
	if not steered.is_empty() and int(steered.remaining) == 3 \
			and int(game.call("ground_item_count", marked, ore)) == 1 and int(game.call("ground_item_count", normal, ore)) == 1:
		passed += 1
	var scheduler: Object = game.get("scheduler")
	var claim := str(game.call("_ground_pickup_key", marked))
	if not bool(scheduler.call("claim", claim, str(ids[0]))):
		finish()
		return
	var reserved: Dictionary = colony.call("extract_underground", drill, output)
	if not reserved.is_empty() and int(reserved.remaining) == 2 \
			and int(game.call("ground_item_count", marked, ore)) == 1 and int(game.call("ground_item_count", normal, ore)) == 2 \
			and str(scheduler.call("owner_of", claim)) == str(ids[0]):
		passed += 1
	for offset: Vector2i in OFFSETS:
		var tile := origin + offset
		var existing := int(game.call("ground_item_count", tile, ore))
		var fill: Dictionary = game.call("debug_add_ground_items", tile, ore, Items.MAX_STACK_COUNT - existing)
		if not bool(fill.get("ok", false)):
			finish()
			return
	var blocked: Dictionary = colony.call("extract_underground", drill, output)
	if blocked.is_empty() and int((colony.call("underground_target", origin) as Dictionary).get("remaining", -1)) == 2:
		passed += 1
	finish()
