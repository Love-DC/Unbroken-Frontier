extends TileMapLayer

## Buildings and blueprints cover foliage visually, without changing ecology.
## Real colonies send footprint deltas. Snapshot-only sources are also used
## by the scene previews and must be re-read even when their identity is stable.
const Types = preload("res://scripts/world/building_types.gd")

var _occupancy_source: Object
var _occupied_cells: Dictionary = {}


func set_occupancy_source(source: Object) -> void:
	if source == _occupancy_source:
		if source == null or source.has_signal("footprint_changed"):
			return
	else:
		if _occupancy_source != null and _occupancy_source.has_signal("footprint_changed"):
			_occupancy_source.disconnect("footprint_changed", _update_footprint)
		_occupancy_source = source
		if source != null and source.has_signal("footprint_changed"):
			source.connect("footprint_changed", _update_footprint)
	_reload_footprints()


func _reload_footprints() -> void:
	var next := {}
	var source := _occupancy_source
	if source != null and source.has_method("occupied_tiles"):
		for tile in source.occupied_tiles():
			next[tile] = true
	elif source != null and source.has_method("building_ids") and source.has_method("get_building"):
		for id in source.building_ids():
			var record: Dictionary = source.get_building(str(id))
			var type_id := str(record.get("type", ""))
			if not Types.is_placeable(type_id):
				continue
			var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
			for tile in Types.footprint_cells(type_id, origin):
				next[tile] = true
	var dirty := []
	for tile in _occupied_cells:
		if not next.has(tile):
			dirty.append(tile)
	for tile in next:
		if not _occupied_cells.has(tile):
			dirty.append(tile)
	_occupied_cells = next
	if not dirty.is_empty():
		refresh_tiles(dirty)


func _update_footprint(cells: Array, occupied: bool) -> void:
	if cells.is_empty():
		_reload_footprints()
		return
	for tile in cells:
		if occupied:
			_occupied_cells[tile] = true
		else:
			_occupied_cells.erase(tile)
	refresh_tiles(cells)


func refresh_tiles(_tiles: Array) -> int:
	return 0
