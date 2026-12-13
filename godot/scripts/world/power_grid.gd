class_name PowerGrid
extends RefCounted

## MVP-02C-B deterministic, derived power topology.
##
## The graph is rebuilt from building footprints whenever queried. Nothing in
## this class is persisted: buildings and conduits are the source of truth.
## Connections are cardinal-only. Every consumer on a connected component is
## powered only when that component's total generation covers its total demand.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

const DIRECTIONS: Array[Vector2i] = [
	Vector2i(1, 0),
	Vector2i(-1, 0),
	Vector2i(0, 1),
	Vector2i(0, -1),
]


static func evaluate_colony(colony: Object) -> Dictionary:
	if colony == null:
		return _empty_result("colony state unavailable")
	var records: Array = []
	for raw_id in colony.call("building_ids"):
		var building_id: String = str(raw_id)
		var record: Dictionary = colony.call("get_building", building_id)
		if not record.is_empty():
			records.append(record)
	return evaluate_records(records)


## Pure-data entry point. Production passes ColonyState building records. Optional
## power/footprint overrides let tests exercise exact component layouts without
## coupling the evaluator to world nodes or rendering state.
static func evaluate_records(records: Array) -> Dictionary:
	var tile_owner: Dictionary = {}
	var metadata_by_id: Dictionary = {}
	var cells_by_id: Dictionary = {}
	var ids: Array[String] = []

	for raw_record in records:
		if not (raw_record is Dictionary):
			return _empty_result("building record is not an object")
		var record: Dictionary = raw_record as Dictionary
		var building_id: String = str(record.get("id", ""))
		var type_id: String = str(record.get("type", ""))
		if building_id == "" or metadata_by_id.has(building_id):
			return _empty_result("missing or duplicate building id '%s'" % building_id)
		if not BuildingTypesScript.is_known(type_id):
			return _empty_result("unknown building type '%s'" % type_id)
		# Blueprints occupy space, but their incomplete generator, conduit or load
		# must not affect the live grid until the building is finished.
		if record.has("state") and str(record.get("state", "")) != "complete":
			continue

		var supply: int = int(record.get("power_supply", BuildingTypesScript.power_supply(type_id)))
		var demand: int = int(record.get("power_demand", BuildingTypesScript.power_demand(type_id)))
		var conduit: bool = bool(record.get("conduit", BuildingTypesScript.is_power_conduit(type_id)))
		if supply < 0 or demand < 0:
			return _empty_result("negative power value on '%s'" % building_id)
		if not conduit and supply == 0 and demand == 0:
			continue

		var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
		var footprint := BuildingTypesScript.footprint(type_id)
		if record.has("footprint_width") and record.has("footprint_height"):
			footprint = Vector2i(int(record.get("footprint_width")), int(record.get("footprint_height")))
		if footprint.x <= 0 or footprint.y <= 0:
			return _empty_result("invalid power footprint for '%s'" % building_id)

		var cells: Array[Vector2i] = []
		for dy in footprint.y:
			for dx in footprint.x:
				var tile := Vector2i(origin.x + dx, origin.y + dy)
				var key: String = _cell_key(tile)
				if tile_owner.has(key):
					return _empty_result("power footprints overlap at (%d,%d)" % [tile.x, tile.y])
				tile_owner[key] = building_id
				cells.append(tile)
		cells_by_id[building_id] = cells
		metadata_by_id[building_id] = {
			"type": type_id,
			"supply": supply,
			"demand": demand,
			"conduit": conduit,
		}
		ids.append(building_id)

	ids.sort()
	var visited: Dictionary = {}
	var building_component: Dictionary = {}
	var powered: Dictionary = {}
	var power_by_building: Dictionary = {}
	var components: Array = []
	var total_supply: int = 0
	var total_demand: int = 0
	var powered_count: int = 0
	var unpowered_count: int = 0

	var tile_keys: Array = tile_owner.keys()
	tile_keys.sort()
	for raw_key in tile_keys:
		var start_key: String = str(raw_key)
		if visited.has(start_key):
			continue
		var start_tile: Vector2i = _parse_cell_key(start_key)
		var queue: Array[Vector2i] = [start_tile]
		var cursor: int = 0
		var members: Dictionary = {}

		while cursor < queue.size():
			var tile: Vector2i = queue[cursor]
			cursor += 1
			var key: String = _cell_key(tile)
			if visited.has(key):
				continue
			if not tile_owner.has(key):
				continue
			visited[key] = true
			var owner_id: String = str(tile_owner[key])
			members[owner_id] = true
			for direction in DIRECTIONS:
				var neighbour: Vector2i = tile + direction
				var neighbour_key: String = _cell_key(neighbour)
				if tile_owner.has(neighbour_key) and not visited.has(neighbour_key):
					queue.append(neighbour)

		var component_ids: Array = members.keys()
		component_ids.sort()
		var component_supply: int = 0
		var component_demand: int = 0
		for building_id in component_ids:
			var meta: Dictionary = metadata_by_id[str(building_id)]
			component_supply += int(meta.get("supply", 0))
			component_demand += int(meta.get("demand", 0))
		var enough: bool = component_supply >= component_demand
		var component_index: int = components.size()
		for building_id in component_ids:
			var id: String = str(building_id)
			building_component[id] = component_index
			var meta: Dictionary = metadata_by_id[id]
			var load: int = int(meta.get("demand", 0))
			var supply: int = int(meta.get("supply", 0))
			power_by_building[id] = {
				"supply": supply,
				"demand": load,
				"conduit": bool(meta.get("conduit", false)),
				"connected": component_supply > 0,
				"powered": load > 0 and enough,
				"component_supply": component_supply,
				"component_demand": component_demand,
			}
			if load > 0:
				powered[id] = enough
				if enough:
					powered_count += 1
				else:
					unpowered_count += 1
		components.append({
			"index": component_index,
			"building_ids": component_ids,
			"supply": component_supply,
			"demand": component_demand,
			"powered": enough,
		})
		total_supply += component_supply
		total_demand += component_demand

	var result := {
		"ok": true,
		"error": "",
		"components": components,
		"component_count": components.size(),
		"building_component": building_component,
		"powered": powered,
		"power_by_building": power_by_building,
		"total_supply": total_supply,
		"total_demand": total_demand,
		"powered_devices": powered_count,
		"unpowered_devices": unpowered_count,
	}
	return result


static func building_is_powered(summary: Dictionary, building_id: String) -> bool:
	if not bool(summary.get("ok", false)):
		return false
	return bool((summary.get("powered", {}) as Dictionary).get(building_id, false))


static func _empty_result(error: String) -> Dictionary:
	return {
		"ok": false,
		"error": error,
		"components": [],
		"component_count": 0,
		"building_component": {},
		"powered": {},
		"power_by_building": {},
		"total_supply": 0,
		"total_demand": 0,
		"powered_devices": 0,
		"unpowered_devices": 0,
	}


static func _cell_key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


static func _parse_cell_key(key: String) -> Vector2i:
	var parts: PackedStringArray = key.split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))
