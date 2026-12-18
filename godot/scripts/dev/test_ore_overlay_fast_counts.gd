extends SceneTree

const View := preload("res://scripts/world/ore_view.gd")
const Fog := preload("res://scripts/world/exploration_state.gd")
const Ore := preload("res://scripts/world/surface_ore.gd")

class OreChunk:
	extends RefCounted
	var coord := Vector2i(-1, 0)
	var key := "-1,0"
	var id_reads := 0
	var count_reads := 0

	func get_surface_ore_id(tile: Vector2i) -> int:
		id_reads += 1
		return 1 if tile.x == 1 or tile.x == 3 else 0

	func get_ground_ore_id(tile: Vector2i) -> int:
		id_reads += 1
		return 1 if tile.x == 2 or tile.x == 3 else 0

	func get_surface_ore_remaining(_tile: Vector2i) -> int:
		count_reads += 1
		return 7

	func get_ground_ore_count(_tile: Vector2i) -> int:
		count_reads += 1
		return 4

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		quit(2)
		return
	var view := View.new()
	root.add_child(view)
	var fog := Fog.new()
	view.set_fog_state(fog)
	var chunk := OreChunk.new()
	var tiles: Array[Vector2i] = [Vector2i(-32, 0), Vector2i(-31, 0), Vector2i(-30, 0), Vector2i(-29, 0)]
	for tile: Vector2i in tiles:
		fog.mark_visible(tile, 0)
	view.apply_chunk(chunk)
	var live := view.rendered_ore_atlas(tiles[0]) == -1 and view.rendered_ore_atlas(tiles[1]) == View.KIND_IRON_VEIN and view.rendered_ore_atlas(tiles[2]) == View.KIND_IRON_PILE and view.rendered_ore_atlas(tiles[3]) == View.KIND_IRON_BOTH
	var live_counts := chunk.count_reads
	var live_ids := chunk.id_reads
	var ore_memory := {"ore_id": Ore.ORE_COPPER, "ore_remaining": 9}
	fog.mark_visible(tiles[1], 0, ore_memory)
	fog.clear_visible()
	view.refresh_tiles(tiles)
	var remembered := view.rendered_ore_atlas(tiles[1]) == View.KIND_COPPER_VEIN + View.DIM_OFFSET and view.rendered_ore_atlas(tiles[3]) == -1
	var mem_reads := chunk.count_reads + chunk.id_reads - live_counts - live_ids
	print("UF_ORE_OVERLAY_COUNTS live=%d ids=%d counts=%d remembered=%d mem_reads=%d" % [int(live), live_ids, live_counts, int(remembered), mem_reads])
	quit(0 if live and remembered and live_ids == 8 and live_counts == 4 and mem_reads == 0 else 1)
