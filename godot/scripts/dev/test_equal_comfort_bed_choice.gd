extends "res://scripts/dev/test_sheltered_bed_recovery.gd"

const BED := "wood_bed"
const FLOOR := "wood_floor"
const ROOF := "wood_roof"


func _room_possible(at: Vector2i, door: Vector2i) -> bool:
	if not (colony.call("can_place", BED, at) as Dictionary).get("ok", false):
		return false
	for tile in ring(at):
		var type_id := "wood_door" if tile == door else "wood_wall"
		if not (colony.call("can_place", type_id, tile) as Dictionary).get("ok", false):
			return false
	return true


func _room(at: Vector2i, door: Vector2i, floored: bool) -> String:
	var id := place(BED, at)
	if id.is_empty():
		return ""
	for tile in ring(at):
		if place("wood_door" if tile == door else "wood_wall", tile).is_empty():
			return ""
	for tile in [at, at + Vector2i.DOWN]:
		if place(ROOF, tile).is_empty() or (floored and place(FLOOR, tile).is_empty()):
			return ""
	return id


func _planned_cost(start: Vector2i, end: Vector2i) -> Dictionary:
	return game.call("_plan_direct", start, end, 512)


func _find_pair(center: Vector2i) -> Dictionary:
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var mid := center + Vector2i(dx, dy)
			var left := mid + Vector2i(-4, 0)
			var right := mid + Vector2i(4, 0)
			if not _room_possible(left, left + Vector2i.RIGHT) or not _room_possible(right, right + Vector2i.LEFT):
				continue
			var a := _planned_cost(mid, left)
			var b := _planned_cost(mid, right)
			if a.get("ok", false) and b.get("ok", false) and is_equal_approx(float(a.cost), float(b.cost)) \
					and (a.path as Array).size() == 4 and (b.path as Array).size() == 4:
				return {"mid": mid, "left": left, "right": right}
	return {}


func _chooses(actor: Node2D, from: Vector2i, wanted: Vector2i) -> bool:
	actor.call("stop_rest")
	actor.call("stop")
	game.call("teleport_colonist", 0, World.tile_center_world(from))
	return bool(game.call("_try_walk_to_bed", actor)) and actor.get("path_goal_tile") == wanted


func verify() -> bool:
	if change_scene_to_file(MENU) != OK:
		return false
	await frames(20)
	if not press("ColoniesButton"):
		return false
	await frames(8)
	if not press("CreateColony"):
		return false
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or game.call("load_failed"):
		return false
	game.call("set_simulation_paused", true)
	await frames(40)
	colony = game.call("colony_object")
	var crew := game.get_node("Colonists")
	var actor := crew.get_child(0) as Node2D
	var other := crew.get_child(1) as Node2D
	var id := str(actor.get("stable_id"))
	var other_id := str(other.get("stable_id"))
	var center: Vector2i = actor.call("world_tile")
	var spot := _find_pair(center)
	if spot.is_empty():
		return false
	var mid: Vector2i = spot.mid
	var left: Vector2i = spot.left
	var right: Vector2i = spot.right
	var lower := _room(left, left + Vector2i.RIGHT, false)
	var higher := _room(right, right + Vector2i.LEFT, true)
	var plan_left := _planned_cost(mid, left)
	var plan_right := _planned_cost(mid, right)
	if not check(not lower.is_empty() and not higher.is_empty()
			and plan_left.get("ok", false) and plan_right.get("ok", false)
			and is_equal_approx(float(plan_left.cost), float(plan_right.cost))
			and int(colony.call("bed_room_comfort", higher)) > int(colony.call("bed_room_comfort", lower)),
			"two real enclosed beds with equal path cost and different comfort"):
		return false
	game.call("debug_set_energy", id, 20.0)
	game.call("debug_set_food", id, 90.0)
	if not _chooses(actor, mid, right):
		return false
	game.call("set_simulation_paused", false)
	for i in 480:
		if actor.call("world_tile") == right and bool(actor.get("is_resting")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(actor.call("world_tile") == right and bool(actor.get("is_resting")),
			"the actor walks to and rests in the equal-cost fully floored room"):
		return false
	if not check(_chooses(actor, mid + Vector2i.LEFT, left), "comfort does not override a nearer room"):
		return false
	if not check(colony.call("set_bed_preference", lower, id, true)
			and _chooses(actor, mid, left), "the resident's explicitly preferred bed still wins"):
		return false
	return check(colony.call("set_bed_preference", lower, id, false)
		and colony.call("set_bed_preference", higher, other_id, true)
		and _chooses(actor, mid, left), "another resident's assigned bed is excluded")


func run() -> void:
	var isolated := Guard.exact_native_window("uf-equal-comfort-bed") if OS.get_name() == "Windows" \
		else Guard.exact_home("uf-equal-comfort-bed-") != ""
	if (OS.get_cmdline_user_args() != PackedStringArray(["--uf-equal-comfort-bed"])
			or not isolated or DirAccess.dir_exists_absolute("user://saves")):
		quit(2)
		return
	var ok := await verify()
	print("UF_EQUAL_COMFORT_BED passed=%d/5" % checks)
	quit(0 if ok and checks == 5 else 1)
