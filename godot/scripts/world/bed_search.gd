extends RefCounted

## The bed bonus can only go to one living resident at a time.
const BuildingTypesScript := preload("res://scripts/world/building_types.gd")
const RestConfigScript := preload("res://scripts/world/rest_config.gd")
const ExplorationScript := preload("res://scripts/world/exploration_state.gd")
const WorkRoutes := preload("res://scripts/world/work_routes.gd")


static func completed_id(colony: Object, tile: Vector2i) -> String:
	var record: Dictionary = colony.call("building_at_tile", tile)
	if str(record.get("type", "")) == BuildingTypesScript.TYPE_WOOD_BED \
			and str(record.get("state", "")) == "complete" \
			and Vector2i(int(record.get("x", 0)), int(record.get("y", 0))) == tile:
		return str(record.get("id", ""))
	return ""


static func recovering(colony: Object, residents: Array, previous: Dictionary) -> Dictionary:
	var occupied: Dictionary = {}
	if colony == null:
		return occupied
	for actor in residents:
		if not bool(actor.get("is_resting")):
			continue
		var id: String = str(actor.get("stable_id"))
		if not bool(colony.call("is_alive", id)):
			continue
		var bed := completed_id(colony, actor.call("world_tile"))
		# Same-tick arrivals retain the old deterministic tie-break. Someone
		# already recovering in this bed keeps it while live and still resting.
		if not bed.is_empty() and (not occupied.has(bed) or previous.get(bed) == id):
			occupied[bed] = id
	return occupied


static func try_walk(colony: Object, actor: Object, occupied: Dictionary, skip_tile: Variant,
		routes: WorkRoutes, budget: int) -> bool:
	var here: Vector2i = actor.call("world_tile")
	var actor_id := str(actor.get("stable_id"))
	var candidates: Array[Vector2i] = []
	var preferred: Array[Vector2i] = []
	for bed_id in colony.call("buildings_of_type", BuildingTypesScript.TYPE_WOOD_BED):
		if not bool(colony.call("is_complete", str(bed_id))):
			continue
		var owner := str(colony.call("bed_preference_owner", str(bed_id)))
		if not owner.is_empty() and owner != actor_id:
			continue
		var tile: Vector2i = colony.call("building_origin", str(bed_id))
		if tile != skip_tile and not occupied.has(tile) and here.distance_to(tile) <= RestConfigScript.BED_SEARCH_RADIUS:
			if owner == actor_id:
				preferred.append(tile)
			else:
				candidates.append(tile)
	var attempts: int = 0
	if not preferred.is_empty():
		var own := preferred[0]
		if own == here:
			return false
		attempts += 1
		var own_plan := routes.direct(here, own, budget)
		if bool(own_plan.get("ok", false)) and not (own_plan.get("path", []) as Array).is_empty() \
				and bool(actor.call("command_path", own_plan.path, ExplorationScript.tile_center_world(own), own, budget)):
			actor.set("work_source", "rest_travel")
			return true
	return _try_nearby(colony, actor, here, candidates, attempts, routes, budget)


static func _try_nearby(colony: Object, actor: Object, here: Vector2i, candidates: Array[Vector2i],
		attempts: int, routes: WorkRoutes, budget: int) -> bool:
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return here.distance_squared_to(a) < here.distance_squared_to(b))
	var first: Dictionary = {}
	var sheltered: Dictionary = {}
	var inaccessible_room_cells: Dictionary = {}
	for tile in candidates:
		if inaccessible_room_cells.has(tile):
			continue
		if tile == here:
			return false
		if attempts >= RestConfigScript.BED_PATH_ATTEMPTS:
			break
		if not first.is_empty():
			var first_tile: Vector2i = first.tile
			if here.distance_squared_to(tile) != here.distance_squared_to(first_tile):
				break
			if not bool(colony.call("room_at", tile).get("sheltered", false)):
				continue
		attempts += 1
		var plan: Dictionary = routes.direct(here, tile, budget)
		if not bool(plan.get("ok", false)) or (plan.get("path", []) as Array).is_empty():
			# A real failure alone says nothing about other beds. Only reuse it
			# within this search when completed walls enclose a room with no door
			# and this actor is outside. Distinct rooms still get their own probe.
			if first.is_empty() and attempts < RestConfigScript.BED_PATH_ATTEMPTS:
				var room: Dictionary = colony.call("room_at", tile, true)
				var members: Array = room.get("closed_cells", [])
				if not members.has(here):
					for cell: Vector2i in members:
						inaccessible_room_cells[cell] = true
			continue
		if first.is_empty():
			first = {"tile": tile, "plan": plan}
			if bool(colony.call("room_at", tile).get("sheltered", false)):
				break
		elif is_equal_approx(float(plan.cost), float(first.plan.cost)):
			sheltered = {"tile": tile, "plan": plan}
			break
	for candidate: Dictionary in [sheltered, first]:
		if candidate.is_empty():
			continue
		var tile: Vector2i = candidate.tile
		if bool(actor.call("command_path", candidate.plan.path,
				ExplorationScript.tile_center_world(tile), tile, budget)):
			actor.set("work_source", "rest_travel")
			return true
	return false
