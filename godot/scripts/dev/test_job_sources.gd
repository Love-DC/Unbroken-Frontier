extends SceneTree

## Fixed source-query workload. Run in an isolated profile with
## --headless --script res://scripts/dev/test_job_sources.gd.
## Append -- --compare for the common workload on both revisions.
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Items = preload("res://scripts/world/item_types.gd")
const BERRY := Items.ID_FOOD_BERRY
const LOG := Items.ID_WOOD_LOG
const RUNS := 31
var failed := 0


class Bench extends "res://scripts/world/colony_state.gd":
	func building_interact_tile(_building_id: String) -> Vector2i:
		return Vector2i.ZERO


class Dispatch extends "res://scripts/dev/colony_exploration.gd":
	func _plantable_farm_tile(_tile: Vector2i) -> bool:
		return true

	func _stockpile_ground(tile: Vector2i) -> bool:
		return fog.state.is_visible(tile)

	# Keep the kitchen supply out of the destination set. Exercise the
	# ordinary hauling candidate builder with one available log destination.
	func _stockpile_intake(tile: Vector2i) -> Dictionary:
		return super._stockpile_intake(tile) if tile == Vector2i.ZERO else {}


func check(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
		printerr("FAIL ", label)


func offers(game: Dispatch) -> Array:
	var jobs := game._farm_candidates([])
	jobs.append_array(game._haul_candidates([]))
	var cook := game._zoned_berry_fetch_candidate("kitchen", "produce:kitchen", 1)
	if not cook.is_empty():
		jobs.append(cook)
	return jobs


func _initialize() -> void:
	var game := Dispatch.new()
	var stream := Stream.new()
	game._streamer = stream
	game.colony = Bench.new()
	game.work_settings = preload("res://scripts/world/work_settings.gd").new()
	game.scheduler = preload("res://scripts/world/work_scheduler.gd").new()
	game.fog = preload("res://scripts/world/fog_controller.gd").new()
	for x in range(-3, 4):
		for y in range(-3, 4):
			var data := Data.new(Vector2i(x, y))
			var records: Array[Dictionary] = []
			for i in 128:
				records.append({"cell_index": i + 32, "count": 1, "item_type_id": Items.ID_WOOD_PLANK,
					"stack_id": "fixture-%d-%d-%d" % [x, y, i]})
			data.item_stacks = records
			stream._active[data.key] = data
	var local: Data = stream._active["0,0"]
	var seed := Vector2i(1, 0)
	var zone := Vector2i(2, 0)
	var logs := Vector2i(3, 0)
	game.work_settings.farm_marks[Vector2i(5, 0)] = true
	game.work_settings.stockpile_tiles[zone] = true
	game.work_settings.stockpile_tiles[Vector2i.ZERO] = true
	game.work_settings.set_stockpile_wood_only(Vector2i.ZERO, true)
	game.work_settings.refresh_stockpile_tile_order()
	game.fog.state.mark_visible(Vector2i.ZERO, 1)
	for tile in [seed, zone, logs]:
		game.fog.state.mark_visible(tile, 1)
		check(local.add_ground_items(tile, LOG if tile == logs else BERRY, 2).ok, "stock")
	var original := offers(game)
	check(original.size() == 3 and original[0].tile == seed and original[1].tile == logs
		and original[2].tile == zone, "farm, haul and cook")
	var stable := []
	var dirty := []
	for i in RUNS:
		var start := Time.get_ticks_usec()
		var same := offers(game)
		stable.append(Time.get_ticks_usec() - start)
		check(same == original, "same offers")
		local.remove_ground_items(zone, BERRY, 2)
		start = Time.get_ticks_usec()
		var changed := offers(game)
		dirty.append(Time.get_ticks_usec() - start)
		check(changed == original.slice(0, 2), "empty kitchen input")
		local.add_ground_items(zone, BERRY, 2)
		check(offers(game) == original, "restock")
	stable.sort()
	dirty.sort()
	print("JOB_SOURCES median_us stable=%d one_changed=%d ordered=%d" % [
		stable[RUNS >> 1], dirty[RUNS >> 1], hash(original)])
	if "--compare" in OS.get_cmdline_user_args():
		finish(game, stream)
		return
	game.scheduler.claim(game._ground_pickup_key(zone), "other")
	check(offers(game) == original.slice(0, 2), "claimed cooking input")
	game.scheduler.release_all_for("other")
	check(offers(game) == original, "released cooking input")
	game.scheduler.claim(game._ground_pickup_key(seed), "other")
	check(game._farm_candidates([])[0].tile == zone, "skip a seed claimed by another pickup")
	game.scheduler.release_all_for("other")
	game._zoned_berry_after["kitchen"] = zone
	check(offers(game) == original, "wrap production cursor")
	game.work_settings.farm_marks.erase(Vector2i(5, 0))
	var new_plot := Vector2i(-5, 0)
	game.work_settings.farm_marks[new_plot] = true
	check(game._farm_candidates([])[0].key == game._sow_key(new_plot), "same-size edit")
	game.scheduler.claim(game._sow_key(new_plot), "other")
	check(game._farm_candidates([]).is_empty(), "claimed plot")
	game.scheduler.release_all_for("other")
	game.fog.state.clear_visible()
	check(offers(game).is_empty(), "hidden sources")
	check(stream.find_ground_stack(BERRY, Vector2i.ZERO, 3, [seed]).tile == zone, "exclusions")
	var rollback := local.capture_item_group(seed, BERRY)
	local.remove_ground_items(seed, BERRY, 2)
	check(stream.find_ground_stack(BERRY, Vector2i.ZERO).tile == zone, "next source")
	check(local.restore_item_group(seed, BERRY, rollback).ok, "rollback")
	check(stream.find_ground_stack(BERRY, Vector2i.ZERO).tile == seed, "restored source")
	var loaded := Data.new()
	loaded.add_ground_items(seed, LOG, 1)
	var replaced := Data.new()
	replaced.add_ground_items(zone, BERRY, 1)
	check(loaded.call("ground_stack_indices", LOG).size() == 1, "prime index")
	check(loaded.deserialize(replaced.serialize(), true, false) and loaded.call("ground_stack_indices", LOG).is_empty()
		and loaded.call("ground_stack_indices", BERRY).size() == 1, "same-size reload")
	loaded.add_ground_items(zone, BERRY, Items.MAX_STACK_COUNT)
	check(loaded.call("ground_stack_indices", BERRY).size() == 2, "overflow")
	loaded.remove_ground_items(zone, BERRY, 2)
	check(loaded.call("ground_stack_indices", BERRY).size() == 1, "repack")
	stream._active.erase(local.key)
	check(stream.find_ground_stack(BERRY, Vector2i.ZERO).is_empty(), "unloaded")
	finish(game, stream)


func finish(game: Dispatch, stream: Stream) -> void:
	game._frontier_view.free()
	game._underground_view.free()
	game.free()
	stream.free()
	print("JOB_SOURCES failures=", failed)
	quit(0 if failed == 0 else 1)
