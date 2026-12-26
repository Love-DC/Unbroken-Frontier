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
	print("UF_DIRECT_ORE_DEPOT passed=%d total=4" % passed)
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


func marked_count(origin: Vector2i, item: String) -> int:
	var units := 0
	for offset: Vector2i in OFFSETS:
		units += int(game.call("ground_item_count", origin + offset, item))
	return units


func remaining(origin: Vector2i) -> int:
	return int((colony.call("underground_target", origin) as Dictionary).get("remaining", 0))


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-direct-ore-depot-") \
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
			if at != here and valid(at) and fit(at):
				origin = at
				break
		if origin != here:
			break
	if origin == here:
		finish()
		return
	var drill_place: Dictionary = colony.call("place_building", Buildings.TYPE_DEEP_DRILLER, origin)
	var gen_place: Dictionary = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(-2, 0))
	var depot_place: Dictionary = colony.call("place_building", Buildings.TYPE_MINERAL_DEPOT, origin + Vector2i(2, 0))
	if not drill_place.get("ok", false) or not gen_place.get("ok", false) or not depot_place.get("ok", false):
		finish()
		return
	var drill := str(drill_place.id)
	var depot := str(depot_place.id)
	var underground: Object = colony.get("_underground")
	# Known nearby deposit fixture; no inference about discovery from this test.
	underground.call("_insert", {"id": "outcome-fixture", "scanner_id": "b998", "index": 0,
		"ore_id": 1, "cells": [{"x": origin.x, "y": origin.y, "remaining": 5}]})
	var ore: String = Items.ore_item_id(1)
	var interaction: Vector2i = colony.call("building_interact_tile", drill)
	game.call("teleport_colonist", 0, World.tile_center_world(interaction))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	var order: Dictionary = game.call("command_selected_industrial", drill)
	var priority_tile := origin + Vector2i.UP
	if not bool(order.get("ok", false)) or not bool(game.call("_industrial_powered", drill)) \
			or int(game.call("mark_stockpile_rect", priority_tile, priority_tile, false)) != 1:
		finish()
		return
	game.call("_apply_industrial_cycle", resident, interaction)
	if remaining(origin) == 4 and int(game.call("ground_item_count", priority_tile, ore)) == 1 \
			and int(colony.call("storage_total", depot, ore)) == 0:
		passed += 1
	game.call("mark_stockpile_rect", priority_tile, priority_tile, true)
	game.call("_apply_industrial_cycle", resident, interaction)
	game.call("_apply_industrial_cycle", resident, interaction)
	var smelter: String = ""
	for y in range(-3, 4):
		for x in range(-3, 4):
			if not smelter.is_empty() or maxi(absi(x), absi(y)) < 3:
				continue
			var try_tile := origin + Vector2i(x, y)
			if not bool(game.call("_stockpile_ground", try_tile)) or game.call("_colonist_on_tile", try_tile) != null:
				continue
			var placed: Dictionary = colony.call("place_building", Buildings.TYPE_IRON_SMELTER, try_tile)
			if bool(placed.get("ok", false)):
				smelter = str(placed.id)
	var bill: Dictionary = game.call("command_set_production", smelter, true, 1)
	var candidates: Array = game.call("_production_candidates", ids)
	var offered := false
	for offer: Dictionary in candidates:
		if str(offer.get("building", "")) == smelter and str(offer.get("storage", "")) == depot \
				and str(offer.get("item", "")) == ore and int(offer.get("count", 0)) == 2:
			offered = true
	if bool(bill.get("ok", false)) and offered and remaining(origin) == 2 \
			and int(colony.call("storage_total", depot, ore)) == 2 and marked_count(origin, ore) == 1:
		passed += 1
	var free := int(colony.call("storage_remaining", depot))
	var filler: Dictionary = colony.call("add_storage", depot, Items.ID_COPPER_ORE, free)
	if not bool(filler.get("ok", false)) or int(filler.get("accepted", 0)) != free:
		finish()
		return
	game.call("_apply_industrial_cycle", resident, interaction)
	if remaining(origin) == 1 and marked_count(origin, ore) == 2 \
			and int(colony.call("storage_total", depot, ore)) == 2:
		passed += 1
	for offset: Vector2i in OFFSETS:
		var tile := origin + offset
		if not bool(game.call("_stockpile_ground", tile)):
			continue
		var existing := int(game.call("ground_item_count", tile, ore))
		var fill: Dictionary = game.call("debug_add_ground_items", tile, ore, Items.MAX_STACK_COUNT - existing)
		if not bool(fill.get("ok", false)):
			finish()
			return
	var full_ground := marked_count(origin, ore)
	game.call("_apply_industrial_cycle", resident, interaction)
	if remaining(origin) == 1 and marked_count(origin, ore) == full_ground \
			and int(colony.call("storage_total", depot, ore)) == 2:
		passed += 1
	finish()


func fit(origin: Vector2i) -> bool:
	for pair: Array in [[Buildings.TYPE_MINERAL_DEPOT, origin + Vector2i(2, 0)],
			[Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(-2, 0)]]:
		var type_id := str(pair[0])
		var at: Vector2i = pair[1]
		if not bool((colony.call("can_place", type_id, at) as Dictionary).get("ok", false)):
			return false
		for tile: Vector2i in Buildings.footprint_cells(type_id, at):
			if not bool(game.call("_stockpile_ground", tile)) or game.call("_colonist_on_tile", tile) != null:
				return false
	return true
