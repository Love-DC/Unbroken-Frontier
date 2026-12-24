extends SceneTree

const View := preload("res://scripts/world/fauna_view.gd")
const Terrain := preload("res://scripts/world/chunk_generator.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const TILE := Vector2i(5, 5)

class FogFixture extends RefCounted:
	var visibility := 2
	func get_state(tile: Vector2i) -> int:
		return visibility if tile == TILE else 0
	func get_remembered_fauna(tile: Vector2i) -> Dictionary:
		if tile == TILE:
			return {"known": true, "species": Types.HERBIVORE, "mature": true, "male": false}
		return {}

var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("FAUNA_IDLE ", "PASS " if ok else "FAIL ", label)

func _run() -> void:
	var view := View.new()
	root.add_child(view)
	var source := view.tile_set.get_source(0) as TileSetAtlasSource
	var tile_count := source.get_tiles_count()
	var image := source.texture.get_image()
	var live := 0
	var remembered := 0
	var layout_ok := true
	var remembered_ok := true
	for i in tile_count:
		var pair := source.get_tile_id(i)
		var kind := pair.x % View.ATLAS_COLUMNS
		if kind in [View.KIND_YOUNG, View.KIND_FEMALE, View.KIND_MALE]:
			live += 1
			layout_ok = layout_ok and source.get_tile_animation_frames_count(pair) == 2
			if source.get_tile_animation_frames_count(pair) == 2:
				layout_ok = layout_ok and source.get_tile_texture_region(pair, 0).position.y == 0 \
					and source.get_tile_texture_region(pair, 1).position.y == View.TILE \
					and source.get_tile_texture_region(pair, 0).position.x == source.get_tile_texture_region(pair, 1).position.x \
					and image != null and image.get_region(source.get_tile_texture_region(pair, 0)).get_data() \
						!= image.get_region(source.get_tile_texture_region(pair, 1)).get_data()
		elif kind >= View.DIM_OFFSET + View.KIND_YOUNG:
			remembered += 1
			remembered_ok = remembered_ok and source.get_tile_animation_frames_count(pair) == 1
	check(live >= 3 and layout_ok, "all live kinds have distinct animation poses in their own atlas column")
	check(remembered == live and remembered_ok, "every fog-memory kind stays single-frame")

	var chunk := Terrain.generate(Vector2i.ZERO)
	chunk.fauna_animals.assign([{"id": "atlas-idle-fixture", "pos": [TILE.x,TILE.y], "species": Types.HERBIVORE,
		"age": Types.mature_age(Types.HERBIVORE), "sex": Types.SEX_FEMALE}])
	var initial: Array = chunk.fauna_animals.duplicate(true)
	var fog := FogFixture.new()
	view.set_fog_state(fog)
	view.apply_chunk(chunk)
	check(view.fauna_kind(view.rendered_fauna_atlas(TILE)) == "female", "visible cell uses live atlas")
	var ops := view.ops_since_start()
	for i in range(5):
		view.refresh_tile(TILE)
		await process_frame
	check(view.ops_since_start() == ops, "idle does not repaint tiles")
	fog.visibility = 1
	view.refresh_tile(TILE)
	check(view.fauna_kind(view.rendered_fauna_atlas(TILE)) == "dim_female", "losing visibility switches to static memory")
	fog.visibility = 0
	view.refresh_tile(TILE)
	check(view.rendered_fauna_atlas(TILE) == -1, "unexplored cell reveals nothing")
	fog.visibility = 2
	view.refresh_tile(TILE)
	check(view.fauna_kind(view.rendered_fauna_atlas(TILE)) == "female", "reveal restores live view")
	check(chunk.fauna_animals == initial, "view did not change simulation records")
	view.reset_view()
	check(view.rendered_fauna_atlas(TILE) == -1, "reset removes previous world projection")
	print("FAUNA_IDLE_RESULT ", checks - failures, "/", checks)
	quit(int(failures > 0))
