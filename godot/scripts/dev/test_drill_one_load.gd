extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const OFFSETS := [Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(-1, 1),
	Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, 2), Vector2i(1, 2)]
var passed := 0
const ONE := "industrial_drill_once"
var game: Node
var colony: Object


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_DRILL_ONE_LOAD passed=%d total=5" % passed)
	quit(0 if passed == 5 else 1)


func valid(site: Vector2i) -> bool:
	if not bool((colony.call("can_place", Buildings.TYPE_DEEP_DRILLER, site) as Dictionary).get("ok", false)):
		return false
	for offset: Vector2i in OFFSETS:
		var tile := site + offset
		if not bool(game.call("_stockpile_ground", tile)) or bool(game.call("has_ground_items", tile)) \
				or game.call("_colonist_on_tile", tile) != null:
			return false
	return true


func marked_count(origin: Vector2i, item: String) -> int:
	var units := 0
	for offset: Vector2i in OFFSETS:
		units += int(game.call("ground_item_count", origin + offset, item))
	return units


func remaining(origin: Vector2i) -> int:
	return int((colony.call("underground_target", origin) as Dictionary).get("remaining", 0))


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-drill-one-load-") \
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
	var actor_id := str(ids[0])
	var interaction: Vector2i = colony.call("building_interact_tile", drill)
	game.call("teleport_colonist", 0, World.tile_center_world(interaction))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	game.call("debug_move_camera", World.tile_center_world(origin))
	for _frame in 14:
		await process_frame
	var menu: Dictionary = game.call("context_actions_at_screen",
		root.get_canvas_transform() * World.tile_center_world(origin))
	var has_action := false
	for action: Dictionary in menu.get("actions", []):
		if action.id == ONE:
			has_action = true
	var order: Dictionary = game.call("execute_context_action", ONE)
	if not has_action or not order.get("ok", false):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var key := "industrial:" + drill
	var ore: String = Items.ore_item_id(1)
	game.call("_apply_industrial_cycle", resident, interaction)
	if str(scheduler.call("owner_of", key)) == actor_id and remaining(origin) == 5 and marked_count(origin, ore) == 0:
		passed += 1
	var generator: Dictionary = {}
	for offset: Vector2i in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2)]:
		generator = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, origin + offset)
		if generator.get("ok", false):
			break
	if not generator.get("ok", false) or not bool(game.call("_industrial_powered", drill)):
		finish()
		return
	var full: Array[Vector2i] = []
	for offset: Vector2i in OFFSETS:
		var cell := origin + offset
		var fill: Dictionary = game.call("debug_add_ground_items", cell, ore, Items.MAX_STACK_COUNT)
		if fill.get("ok", false):
			full.append(cell)
	var stocked := marked_count(origin, ore)
	game.call("_apply_industrial_cycle", resident, interaction)
	if remaining(origin) == 5 and marked_count(origin, ore) == stocked and str(scheduler.call("owner_of", key)) == actor_id:
		passed += 1
	for cell in full:
		game.call("debug_remove_ground_items", cell, ore, Items.MAX_STACK_COUNT)
	game.call("_apply_industrial_cycle", resident, interaction)
	if remaining(origin) == 4 and marked_count(origin, ore) == 1 and str(scheduler.call("owner_of", key)).is_empty():
		passed += 1
	var continuous: Dictionary = game.call("command_selected_industrial", drill)
	if continuous.get("ok", false):
		game.call("_apply_industrial_cycle", resident, interaction)
		if remaining(origin) == 3 and marked_count(origin, ore) == 2 and str(scheduler.call("owner_of", key)) == actor_id:
			passed += 1
		game.call("_apply_industrial_cycle", resident, interaction)
		if remaining(origin) == 2 and marked_count(origin, ore) == 3 and str(scheduler.call("owner_of", key)) == actor_id:
			passed += 1
	finish()
