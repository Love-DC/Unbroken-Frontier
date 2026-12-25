extends RefCounted

const Rules = preload("res://scripts/world/frontier_threats.gd")
const Types = preload("res://scripts/world/building_types.gd")
const CARDINAL: Array[Vector2i] = [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]
var _colony: Object = null
var _candidates: Dictionary = {}
var _elapsed: float = 0.0
var _announced: Dictionary = {}

func tick(controller: Object, delta: float) -> bool:
	var colony: Object = controller.call("colony_object")
	if colony != _colony:
		_colony = colony
		_candidates.clear()
		_announced.clear()
		_elapsed = 0.0
	if colony == null or delta <= 0.0:
		return false
	_elapsed += delta
	if _elapsed < Rules.TICK_SECONDS:
		return false
	_elapsed = 0.0
	var actors: Array = []
	for worker in controller.get("_colonists"):
		if worker == null or not is_instance_valid(worker):
			continue
		var actor_id: String = str(worker.get("stable_id"))
		if colony.call("is_alive", actor_id):
			actors.append({"id": actor_id, "tile": worker.call("world_tile"), "node": worker})
	var assets: Array = []
	for id_v in colony.call("building_ids"):
		var id: String = str(id_v)
		var record: Dictionary = colony.call("get_building", id)
		var origin := Vector2i(int(record["x"]), int(record["y"]))
		if Rules.exposed(origin):
			assets.append({"id": id, "tile": origin, "type": str(record["type"])})
	# Only occupied regions and their immediate neighbours can introduce threats.
	# Cache deterministic empty regions, but retry occupied spawn cells later.
	var anchors: Array = []
	for actor in actors:
		anchors.append(actor["tile"])
	for asset in assets:
		anchors.append(asset["tile"])
	for anchor_v in anchors:
		var anchor: Vector2i = anchor_v
		if Vector2(anchor).length() < Rules.SHELTER_RADIUS - Rules.SENSE_RADIUS:
			continue
		var region: Vector2i = Rules.region_of(anchor)
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var region_v := region + Vector2i(dx, dy)
				if colony.call("monster_region_known", region_v):
					continue
				if not _candidates.has(region_v):
					_candidates[region_v] = Rules.candidate(region_v)
				var candidate: Dictionary = _candidates[region_v]
				if candidate.is_empty():
					continue
				var at := Vector2i(int(candidate["x"]), int(candidate["y"]))
				if _distance(at, anchor) > Rules.SENSE_RADIUS:
					continue
				if not bool(controller.call("is_tile_walkable", at)) or _occupied(at, actors, colony) \
						or not _finished_door_at(colony, at).is_empty():
					continue
				colony.call("introduce_monster", candidate)
	for row in colony.call("living_monsters"):
		var at := Vector2i(int(row["x"]), int(row["y"]))
		var id: String = str(row["id"])
		if not _announced.has(id) and controller.call("monster_is_visible", at):
			_announced[id] = true
			controller.call("show_toast", tr("Corruption monster spotted"))
		var home_region := Vector2i(int(row["rx"]), int(row["ry"]))
		if not _candidates.has(home_region):
			_candidates[home_region] = Rules.candidate(home_region)
		var home: Dictionary = _candidates[home_region]
		var home_tile := Vector2i(int(home.get("x", at.x)), int(home.get("y", at.y)))
		var targets: Array = []
		for asset in assets:
			if not colony.call("has_building", asset["id"]):
				continue
			for cell in Types.footprint_cells(asset["type"], asset["tile"]):
				var distance: int = _distance(at, cell)
				if distance <= Rules.SENSE_RADIUS and _distance(home_tile, cell) <= Rules.SENSE_RADIUS * 2:
					targets.append({"id": asset["id"], "tile": cell, "distance": distance, "building": true, "priority": 1})
		for actor in actors:
			if not colony.call("is_alive", actor["id"]):
				continue
			var distance: int = _distance(at, actor["tile"])
			if distance > 1 and distance <= 4:
				controller.call("try_civilian_evade", str(actor["id"]), at)
			if distance <= Rules.SENSE_RADIUS and _distance(home_tile, actor["tile"]) <= Rules.SENSE_RADIUS * 2:
				var attacker: bool = str(actor["node"].get("work_kind")) == "attack" and str(actor["node"].get("work_tech")) == id
				var priority: int = 0 if (attacker and distance <= 4) or distance <= 1 else 2
				targets.append({"id": actor["id"], "tile": actor["tile"], "distance": distance, "building": false, "node": actor["node"], "priority": priority})
		targets.sort_custom(_target_before)
		var tried: int = 0
		for target in targets:
			if tried >= 4:
				break
			tried += 1
			var tile: Vector2i = target["tile"]
			if int(target["distance"]) <= 1:
				if target["building"]:
					controller.call("apply_structure_damage", str(target["id"]), Rules.MONSTER_DAMAGE)
				else:
					controller.call("apply_colonist_damage", str(target["id"]), float(Rules.MONSTER_DAMAGE))
					# Adjacent civilians defend themselves; explicit attack orders
					# already have their own work cycle, so don't double strike.
					if colony.call("is_alive", target["id"]) and controller.call("combat_mode", str(target["id"])) not in ["attack", "hold"] and str(target["node"].get("work_kind")) != "attack":
						controller.call("strike_monster", id)
				break
			var step: Dictionary = _next_step(controller, colony, actors, at, tile)
			if step.get("ok", false):
				_apply_monster_step(controller, colony, id, at, step)
				break
		# Return towards the original region once there are no local targets.
		if targets.is_empty() and at != home_tile:
			# Unlike a pursuit target, the spawn tile is the destination itself.
			# If it is blocked, wait beside it instead of circling between neighbours.
			var offsets: Array[Vector2i] = CARDINAL
			if controller.call("is_tile_walkable", home_tile) and not _occupied(home_tile, actors, colony) \
					and _finished_door_at(colony, home_tile).is_empty():
				offsets = [Vector2i.ZERO]
			elif _distance(at, home_tile) <= 1:
				continue
			var step: Dictionary = _next_step(controller, colony, actors, at, home_tile, offsets)
			if step.get("ok", false):
				_apply_monster_step(controller, colony, id, at, step)
	return true

func _apply_monster_step(controller: Object, colony: Object, id: String, from: Vector2i, step: Dictionary) -> void:
	var to: Vector2i = step["tile"]
	var crossed := _door_on_step(colony, from, to)
	if not crossed.is_empty():
		var door_tile: Vector2i = crossed.tile
		if _distance(from, door_tile) == 1:
			controller.call("apply_structure_damage", str(crossed.id), Rules.MONSTER_DAMAGE)
		return
	_move_monster_step(controller, colony, id, from, to)


func _finished_door_at(colony: Object, tile: Vector2i) -> String:
	var record: Dictionary = colony.call("building_at_tile", tile)
	if str(record.get("state", "")) == "complete" and Types.is_door(str(record.get("type", ""))):
		return str(record.get("id", ""))
	return ""


func _door_on_step(colony: Object, from: Vector2i, to: Vector2i) -> Dictionary:
	var delta := to - from
	# The resident path already rejects cutting corners at walls. Doors are
	# passable for residents, so check their orthogonal edges here as well.
	if delta.x != 0 and delta.y != 0:
		for tile: Vector2i in [from + Vector2i(delta.x, 0), from + Vector2i(0, delta.y)]:
			var side := _finished_door_at(colony, tile)
			if not side.is_empty():
				return {"id": side, "tile": tile}
	var door := _finished_door_at(colony, to)
	return {} if door.is_empty() else {"id": door, "tile": to}


func _move_monster_step(controller: Object, colony: Object, id: String, from: Vector2i, to: Vector2i) -> void:
	if bool(colony.call("move_monster", id, to)) and controller.has_method("on_frontier_threat_step"):
		controller.call("on_frontier_threat_step", from, to)


func _next_step(controller: Object, colony: Object, actors: Array, from: Vector2i, target: Vector2i,
		offsets: Array[Vector2i] = CARDINAL) -> Dictionary:
	var best: Array = []
	for offset in offsets:
		var goal: Vector2i = target + offset
		if not controller.call("is_tile_walkable", goal):
			continue
		var plan: Dictionary = controller.call("find_path", from, goal, 1024)
		if not plan.get("ok", false):
			continue
		var path: Array = plan.get("path", [])
		if path.size() < 2:
			continue
		if _occupied(path[1], actors, colony):
			continue
		if best.is_empty() or path.size() < best.size():
			best = path
	if best.is_empty():
		return {}
	var next: Vector2i = best[1]
	var crossed := _door_on_step(colony, from, next)
	if not crossed.is_empty() and _distance(from, crossed.tile) > 1:
		# A diagonal entry into the door cannot hit it from a corner. Approach
		# through one clear supporting cell of this same planned edge instead.
		var delta := next - from
		for side: Vector2i in [from + Vector2i(delta.x, 0), from + Vector2i(0, delta.y)]:
			if controller.call("is_tile_walkable", side) and not _occupied(side, actors, colony):
				return {"ok": true, "tile": side}
		return {}
	return {"ok": true, "tile": next}

func _occupied(tile: Vector2i, actors: Array, colony: Object) -> bool:
	for actor in actors:
		if actor["tile"] == tile:
			return true
	for row in colony.call("living_monsters"):
		if int(row["x"]) == tile.x and int(row["y"]) == tile.y:
			return true
	return false

func _distance(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)

func _target_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["priority"]) != int(b["priority"]):
		return int(a["priority"]) < int(b["priority"])
	if int(a["distance"]) != int(b["distance"]):
		return int(a["distance"]) < int(b["distance"])
	if str(a["id"]) != str(b["id"]):
		return str(a["id"]) < str(b["id"])
	var at: Vector2i = a["tile"]
	var bt: Vector2i = b["tile"]
	return at.y < bt.y or (at.y == bt.y and at.x < bt.x)
