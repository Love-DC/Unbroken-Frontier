class_name PowerGrid
extends RefCounted

## MVP-02C-B deterministic, derived power topology.
##
## The graph is rebuilt from building footprints whenever queried. Nothing in
## this class is persisted: buildings and conduits are the source of truth.
## Connections are cardinal-only. Networks without explicit priority loads
## keep their original all-or-nothing rule. Priority is local to one component.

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
	var seen_building_ids: Dictionary = {}

	for raw_record in records:
		if not (raw_record is Dictionary):
			return _empty_result("building record is not an object")
		var record: Dictionary = raw_record as Dictionary

		# Validate identity before any lifecycle filtering. A blueprint still owns
		# a stable building id and must not let a duplicate id pass unnoticed.
		if typeof(record.get("id")) != TYPE_STRING or typeof(record.get("type")) != TYPE_STRING:
			return _empty_result("building id and type must be strings")
		var building_id: String = str(record.get("id", ""))
		var type_id: String = str(record.get("type", ""))
		if building_id == "" or seen_building_ids.has(building_id):
			return _empty_result("missing or duplicate building id '%s'" % building_id)
		seen_building_ids[building_id] = true
		if not BuildingTypesScript.is_known(type_id):
			return _empty_result("unknown building type '%s'" % type_id)
		if record.has("state"):
			if typeof(record["state"]) != TYPE_STRING:
				return _empty_result("building state must be a string for '%s'" % building_id)
			var state_id: String = record["state"]
			if state_id != "complete" and state_id != "blueprint":
				return _empty_result("unknown building state '%s' for '%s'" % [state_id, building_id])

		# Building coordinates are world-tile integers. Missing or coercible values
		# must fail closed rather than silently becoming tile (0, 0).
		if not record.has("x") or not record.has("y"):
			return _empty_result("missing building coordinates for '%s'" % building_id)
		if typeof(record["x"]) != TYPE_INT or typeof(record["y"]) != TYPE_INT:
			return _empty_result("building coordinates must be integers for '%s'" % building_id)

		# Validate optional metadata before using defaults. GDScript evaluates
		# Dictionary.get() defaults eagerly, so resolve each field explicitly.
		if record.has("power_supply") and typeof(record["power_supply"]) != TYPE_INT:
			return _empty_result("power supply must be an integer for '%s'" % building_id)
		if record.has("power_demand") and typeof(record["power_demand"]) != TYPE_INT:
			return _empty_result("power demand must be an integer for '%s'" % building_id)
		if record.has("conduit") and typeof(record["conduit"]) != TYPE_BOOL:
			return _empty_result("conduit flag must be boolean for '%s'" % building_id)
		var supply: int = int(record["power_supply"]) if record.has("power_supply") else BuildingTypesScript.power_supply(type_id)
		var demand: int = int(record["power_demand"]) if record.has("power_demand") else BuildingTypesScript.power_demand(type_id)
		var conduit: bool = bool(record["conduit"]) if record.has("conduit") else BuildingTypesScript.is_power_conduit(type_id)
		if supply < 0 or demand < 0:
			return _empty_result("negative power value on '%s'" % building_id)

		# Footprint overrides are an atomic pair; reject partial or non-integer
		# values before constructing a Vector2i.
		var has_footprint_width: bool = record.has("footprint_width")
		var has_footprint_height: bool = record.has("footprint_height")
		if has_footprint_width != has_footprint_height:
			return _empty_result("incomplete power footprint override for '%s'" % building_id)
		var footprint: Vector2i = BuildingTypesScript.footprint(type_id)
		if has_footprint_width:
			if typeof(record["footprint_width"]) != TYPE_INT or typeof(record["footprint_height"]) != TYPE_INT:
				return _empty_result("power footprint dimensions must be integers for '%s'" % building_id)
			footprint = Vector2i(int(record["footprint_width"]), int(record["footprint_height"]))
		if footprint.x <= 0 or footprint.y <= 0:
			return _empty_result("invalid power footprint for '%s'" % building_id)

		# Blueprints do not have a live electrical footprint. Their identity and
		# all supplied metadata were validated above before filtering.
		if record.get("state", "complete") == "blueprint":
			continue

		# An open isolator breaks this cell, not a separate path around it.
		if BuildingTypesScript.is_power_isolator(type_id) and record.get("power_disabled", false) == true:
			continue
		if not conduit and supply == 0 and demand == 0:
			continue

		var origin := Vector2i(int(record["x"]), int(record["y"]))
		for dy in footprint.y:
			for dx in footprint.x:
				var tile := Vector2i(origin.x + dx, origin.y + dy)
				var key: String = _cell_key(tile)
				if tile_owner.has(key):
					return _empty_result("power footprints overlap at (%d,%d)" % [tile.x, tile.y])
				tile_owner[key] = building_id
		# A stopped machine or generator is still physically wired; only
		# an opened isolator above cuts a conductive cell out of the circuit.
		var disabled: bool = record.get("power_disabled", false) == true
		var load_off := disabled and BuildingTypesScript.can_switch_industrial_power(type_id)
		var generator_off := disabled and BuildingTypesScript.can_switch_generator(type_id)
		metadata_by_id[building_id] = {
			"type": type_id,
			"supply": 0 if generator_off else supply,
			"demand": 0 if load_off else demand,
			"conduit": conduit,
			"switched_off": load_off or generator_off,
			"priority": not load_off and demand > 0 and record.get("power_priority", false) == true,
		}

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
		var priority_powered: Dictionary = {}
		var ordinary_powered := false
		if not enough:
			var remaining := component_supply
			var ordinary_demand := 0
			for raw_id in component_ids:
				var priority_id := str(raw_id)
				var data: Dictionary = metadata_by_id[priority_id]
				var demand := int(data.get("demand", 0))
				if demand <= 0:
					continue
				if not bool(data.get("priority", false)):
					ordinary_demand += demand
				elif demand <= remaining:
					# component_ids already uses stable ID order. Never split
					# a device's load and never borrow from another component.
					priority_powered[priority_id] = true
					remaining -= demand
			ordinary_powered = ordinary_demand <= remaining
		var component_index: int = components.size()
		for building_id in component_ids:
			var id: String = str(building_id)
			building_component[id] = component_index
			var meta: Dictionary = metadata_by_id[id]
			var load: int = int(meta.get("demand", 0))
			var supply: int = int(meta.get("supply", 0))
			var priority := bool(meta.get("priority", false))
			var live := load > 0 and (enough or priority_powered.has(id) or (not priority and ordinary_powered))
			power_by_building[id] = {
				"supply": supply,
				"demand": load,
				"conduit": bool(meta.get("conduit", false)),
				"connected": component_supply > 0,
				"powered": live,
				"priority": priority,
				"shed_by_priority": not priority and load > 0 and not live and not priority_powered.is_empty(),
				"component_supply": component_supply,
				"component_demand": component_demand,
			}
			if bool(meta.get("switched_off", false)):
				power_by_building[id]["switched_off"] = true
			if load > 0:
				powered[id] = live
				if live:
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
