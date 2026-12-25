extends SceneTree

const Mode = preload("res://scripts/world/architect_mode.gd")
const Buildings = preload("res://scripts/world/building_types.gd")

class PlacementSpy extends RefCounted:
	var queried: Array = []
	var placed: Array = []

	func can_place(_type: String, origin: Vector2i) -> Dictionary:
		queried.append(origin)
		return {"ok": true}

	func preview_buildable_wall_tiles(tiles: Array) -> Array:
		queried.append_array(tiles)
		return tiles

	func place_blueprint(_type: String, origin: Vector2i) -> Dictionary:
		placed.append(origin)
		return {"ok": true, "id": str(origin)}


func _initialize() -> void:
	var colony := PlacementSpy.new()
	var mode := Mode.new()
	mode.set_colony(colony)
	mode.set_tile_exploration(func(tile: Vector2i) -> bool: return tile == Vector2i(1, 0))
	mode.choose_type(Buildings.TYPE_WOOD_WALL)
	mode.set_origin(Vector2i.ZERO)
	var unknown_preview := mode.preview()
	var unknown_commit := mode.commit()
	var single_ok: bool = (not unknown_preview.valid and not unknown_commit.ok
		and unknown_preview.error == unknown_commit.error and colony.queried.is_empty()
		and colony.placed.is_empty())

	mode.begin_drag(Vector2i.ZERO)
	mode.set_origin(Vector2i(2, 0))
	var batch := mode.preview()
	var batch_preview_ok: bool = batch.allowed_cells == [Vector2i(1, 0)] and colony.queried == [Vector2i(1, 0)]
	var batch_commit := mode.finish_drag(Vector2i(2, 0))
	var batch_commit_ok: bool = (int(batch_commit.placed) == 1 and int(batch_commit.skipped) == 2
		and colony.placed == [Vector2i(1, 0)]
		and colony.queried == [Vector2i(1, 0), Vector2i(1, 0)])
	var checks := [single_ok, batch_preview_ok, batch_commit_ok]
	print("Blueprint exploration checks: %s/3" % checks.count(true))
	quit(0 if checks.count(true) == 3 else 1)
