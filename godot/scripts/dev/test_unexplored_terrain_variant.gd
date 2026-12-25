extends SceneTree

const View = preload("res://scripts/world/chunk_view.gd")
const Grid = preload("res://scripts/world/chunk_coords.gd")
const Fog = preload("res://scripts/world/exploration_state.gd")
var checks: int = 0

class TerrainFixture extends RefCounted:
	var coord := Vector2i(-3, 2)
	var key := "-3,2"

	func get_tile(_local: Vector2i) -> int:
		return 2


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view := View.new()
	view.painted_ground = true
	root.add_child(view)
	var state := Fog.new()
	view.set_fog_state(state)
	var data := TerrainFixture.new()
	data.key = Grid.chunk_key(data.coord)
	var origin := Grid.chunk_to_world_origin(data.coord)
	var paint: Node = view.get("_paint")
	var first := origin
	for x in Grid.CHUNK_SIZE:
		first = origin + Vector2i(x, 1)
		if View.variant_for(first) != 0:
			break
	var neighbor := origin + Vector2i(0, 2)
	var fully_black := view.apply_chunk(data) == Grid.CHUNK_SIZE * Grid.CHUNK_SIZE
	for y in Grid.CHUNK_SIZE:
		for x in Grid.CHUNK_SIZE:
			fully_black = fully_black and view.get_cell_atlas_coords(origin + Vector2i(x, y)) == Vector2i(0, 6)
	_check(fully_black and (paint.get("_pages") as Dictionary).is_empty())
	# Streamed live terrain is 2; retain a different memory on purpose.
	state.mark_visible(first, 4)
	view.refresh_tiles([first])
	_check(View.variant_for(first) != 0
		and view.get_cell_atlas_coords(first) == Vector2i(View.variant_for(first), 2)
		and view.get_cell_atlas_coords(neighbor) == Vector2i(0, 6)
		and _paint_byte(paint, data.coord, first - origin) == 3)
	state.clear_visible()
	view.refresh_tiles([first])
	_check(view.get_cell_atlas_coords(first) == Vector2i(View.variant_for(first), 11)
		and _paint_byte(paint, data.coord, first - origin) == 12)
	view.erase_chunk(data)
	view.apply_chunk(data)
	_check(view.get_cell_atlas_coords(first) == Vector2i(View.variant_for(first), 11)
		and view.get_cell_atlas_coords(neighbor) == Vector2i(0, 6))
	view.set_fog_state(null)
	view.apply_chunk(data)
	_check(view.get_cell_atlas_coords(first) == Vector2i(View.variant_for(first), 2)
		and view.get_cell_atlas_coords(neighbor) == Vector2i(View.variant_for(neighbor), 2))
	await process_frame
	print("UF_UNEXPLORED_TERRAIN_VARIANT checks=%d/5" % checks)
	quit(0 if checks == 5 else 1)


func _paint_byte(paint: Node, coord: Vector2i, local: Vector2i) -> int:
	var pages: Dictionary = paint.get("_pages")
	if not pages.has(coord):
		return -1
	var img: Image = pages[coord].image
	return roundi(img.get_pixelv(local + Vector2i.ONE).r * 255.0)


func _check(ok: bool) -> void:
	if ok:
		checks += 1
