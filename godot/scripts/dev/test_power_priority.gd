extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const State := preload("res://scripts/world/colony_state.gd")
const Grid := preload("res://scripts/world/power_grid.gd")
const Geology := preload("res://scripts/world/underground_geology.gd")
const Chunks := preload("res://scripts/world/chunk_coords.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const OFFSETS := [Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(-1, 1),
	Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, 2), Vector2i(1, 2)]
var passed := 0
var game: Node
var colony: Object


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_POWER_PRIORITY passed=%d total=5" % passed)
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-power-priority-") \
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
	game.call("debug_credit_research", "deep_drilling", 3.0)
	game.call("debug_credit_research", "ground_penetrating_scanner", 4.0)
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
	var drill_row: Dictionary = colony.call("place_building", Buildings.TYPE_DEEP_DRILLER, origin)
	var gen_row: Dictionary = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(-2, 0))
	var scan_row: Dictionary = colony.call("place_building", Buildings.TYPE_UNDERGROUND_SCANNER, origin + Vector2i(-4, 0))
	var isolated_row: Dictionary = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(6, 0))
	if not drill_row.get("ok", false) or not gen_row.get("ok", false) or not scan_row.get("ok", false) \
			or not isolated_row.get("ok", false):
		finish()
		return
	var drill := str(drill_row.id)
	var scanner := str(scan_row.id)
	var generator := str(gen_row.id)
	var isolated := str(isolated_row.id)
	var underground: Object = colony.get("_underground")
	# Proven existing ore supply, not a scanner-discovery assertion.
	var seam: Array = []
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		var cell := origin + offset
		seam.append({"x": cell.x, "y": cell.y, "initial": Geology.CELL_RESERVE,
			"remaining": 5 if offset == Vector2i.ZERO else 0})
	underground.call("_insert", {"id": Geology.deposit_id(Chunks.SEED, scanner, 0), "scanner_id": scanner,
		"seed": Chunks.SEED, "version": Geology.VERSION, "index": 0, "ore_id": 1, "cells": seam})
	var at: Vector2i = colony.call("building_interact_tile", drill)
	var ore: String = Items.ore_item_id(1)
	game.call("teleport_colonist", 0, World.tile_center_world(at))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	var order: Dictionary = game.call("command_selected_industrial", drill)
	if not bool(order.get("ok", false)):
		finish()
		return
	var overloaded := Grid.evaluate_colony(colony)
	game.call("_apply_industrial_cycle", resident, at)
	if not powered(drill) and not powered(scanner) and remaining(origin) == 5 and marked_count(origin, ore) == 0 \
			and int(overloaded.building_component[generator]) != int(overloaded.building_component[isolated]):
		passed += 1
	if not await _menu_priority(origin, true):
		finish()
		return
	game.call("_apply_industrial_cycle", resident, at)
	if powered(drill) and not powered(scanner) and remaining(origin) == 4 and marked_count(origin, ore) == 1:
		passed += 1
	# Two priorities share one deterministic pass. The earlier device, and
	# then a pin that is actually off, cannot consume more than supply.
	if bool(colony.call("set_power_priority", scanner, true)):
		var stable := powered(drill) and not powered(scanner)
		colony.call("set_industrial_power_disabled", drill, true)
		if stable and not powered(drill) and powered(scanner):
			passed += 1
	colony.call("set_industrial_power_disabled", drill, false)
	if not await _menu_priority(origin, false):
		finish()
		return
	game.call("_apply_industrial_cycle", resident, at)
	var restored := State.new()
	if not powered(drill) and powered(scanner) and remaining(origin) == 4 and marked_count(origin, ore) == 1 \
			and restored.deserialize(colony.call("serialize")):
		var saved := Grid.evaluate_colony(restored)
		if not Grid.building_is_powered(saved, drill) and Grid.building_is_powered(saved, scanner):
			passed += 1
	var extra: Dictionary = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(2, 0))
	game.call("_apply_industrial_cycle", resident, at)
	if bool(extra.get("ok", false)) and powered(drill) and powered(scanner) \
			and remaining(origin) == 3 and marked_count(origin, ore) == 2:
		passed += 1
	finish()


func powered(id: String) -> bool:
	return bool(game.call("_industrial_powered", id))


func _menu_priority(tile: Vector2i, enabled: bool) -> bool:
	game.call("debug_move_camera", World.tile_center_world(tile))
	for _i in 14:
		await process_frame
	var payload: Dictionary = game.call("context_actions_at_screen",
		root.get_canvas_transform() * World.tile_center_world(tile))
	var action_id := "power_priority_high" if enabled else "power_priority_normal"
	for action: Dictionary in payload.get("actions", []):
		if str(action.get("id", "")) == action_id:
			var result: Dictionary = game.call("execute_context_action", action_id)
			return bool(result.get("ok", false))
	return false


func fit(origin: Vector2i) -> bool:
	for pair: Array in [[Buildings.TYPE_UNDERGROUND_SCANNER, origin + Vector2i(-4, 0)],
			[Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(-2, 0)],
			[Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(2, 0)],
			[Buildings.TYPE_BASIC_GENERATOR, origin + Vector2i(6, 0)]]:
		var id := str(pair[0])
		var at: Vector2i = pair[1]
		if not bool((colony.call("can_place", id, at) as Dictionary).get("ok", false)):
			return false
		for cell: Vector2i in Buildings.footprint_cells(id, at):
			if game.call("_colonist_on_tile", cell) != null:
				return false
	return true
