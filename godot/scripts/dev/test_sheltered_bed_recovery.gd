extends SceneTree

## Controlled private proof on the actual colony controller and two live
## actors. Starts a disposable colony via the real menu, then holds all
## factors except shelter equal. Placement and time are test-controlled.
const Clock := preload("res://scripts/world/simulation_clock.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Rest := preload("res://scripts/world/rest_config.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const BAD := Vector2i(32767, 32767)
const SAMPLE_TIME: float = Clock.SECONDS_PER_COLONY_HOUR
var game: Node
var colony: Object
var checks: int = 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func press(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if button == null or button.disabled:
		return false
	button.pressed.emit()
	return true

func check(ok: bool, stage: String) -> bool:
	if ok:
		checks += 1
	print("UF_BEDROOM_RECOVERY %s %s" % ["PASS" if ok else "FAIL", stage])
	return ok

func ring(tile: Vector2i) -> Array[Vector2i]:
	return [tile + Vector2i.LEFT, tile + Vector2i.UP, tile + Vector2i.RIGHT,
		tile + Vector2i(-1, 1), tile + Vector2i(1, 1), tile + Vector2i(0, 2)]

func place(kind: String, pos: Vector2i) -> String:
	var hit: Dictionary = colony.call("place_building", kind, pos)
	return str(hit.get("id", "")) if hit.get("ok", false) else ""

func find_bed(base: Vector2i, outside: Vector2i = BAD) -> Vector2i:
	for r in range(1, 9):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r:
					continue
				var tile := base + Vector2i(x, y)
				if outside != BAD and tile.distance_to(outside) < 4.0:
					continue
				if not bool(colony.call("can_place", "wood_bed", tile).get("ok", false)):
					continue
				var legal := true
				var sides := ring(tile)
				if outside == BAD:
					for i in sides.size():
						legal = legal and bool(colony.call("can_place",
							"wood_door" if i == 0 else "wood_wall", sides[i]).get("ok", false))
				if legal:
					return tile
	return BAD

func energy_gains(a: String, b: String) -> Vector2:
	game.call("debug_set_energy", a, 40.0)
	game.call("debug_set_energy", b, 40.0)
	game.call("_tick_energy", SAMPLE_TIME)
	return Vector2(float(colony.call("energy_value", a)) - 40.0,
		float(colony.call("energy_value", b)) - 40.0)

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
	if not check(game != null and game.has_method("session_slot"), "real menu created a disposable colony"):
		return false
	game.call("set_simulation_paused", true)
	await frames(40)
	colony = game.call("colony_object")
	var crew := game.get_node("Colonists")
	var left := crew.get_child(0) as Node2D
	var right := crew.get_child(1) as Node2D
	var a := str(left.get("stable_id"))
	var b := str(right.get("stable_id"))
	var home := find_bed(left.call("world_tile"))
	if home == BAD:
		return false
	var sheltered := place("wood_bed", home)
	var walls: Array[String] = []
	var sides := ring(home)
	for i in sides.size():
		walls.append(place("wood_door" if i == 0 else "wood_wall", sides[i]))
	var outside := find_bed(home, home)
	if outside == BAD:
		return false
	var outdoor := place("wood_bed", outside)
	if not check(not sheltered.is_empty() and not outdoor.is_empty() and not walls.has(""),
			"completed beds, completed doorway and walls"):
		return false
	game.call("teleport_colonist", 0, World.tile_center_world(home))
	game.call("teleport_colonist", 1, World.tile_center_world(outside))
	left.call("start_rest")
	right.call("start_rest")
	var baseline := Rest.RESTORE_PER_SIMULATED_SECOND * SAMPLE_TIME * Rest.BED_RESTORE_MULTIPLIER
	var ordinary := Vector2(baseline, baseline)
	if not check(bool(game.call("energy_state", a).get("in_bed", false))
			and bool(game.call("energy_state", b).get("in_bed", false))
			and energy_gains(a, b).is_equal_approx(ordinary), "real occupied beds agree before the roof"):
		return false
	if not check(not place("wood_roof", home).is_empty() and energy_gains(a, b).is_equal_approx(ordinary),
			"partial roof leaves both sleepers on ordinary bed recovery"):
		return false
	var roof := place("wood_roof", home + Vector2i.DOWN)
	if not check(not roof.is_empty()
			and energy_gains(a, b).is_equal_approx(Vector2(baseline * Rest.SHELTERED_BED_RESTORE_MULTIPLIER, baseline)),
			"fully roofed enclosure boosts only its actual occupant"):
		return false
	if not check(game.call("save_slot", game.call("session_slot")), "current controlled colony saves without an added schema"):
		return false
	if not check(bool(colony.call("remove_building", walls[1]))
			and energy_gains(a, b).is_equal_approx(ordinary), "opening the wall drops the former bedroom back to baseline"):
		return false
	if not check(not place("wood_wall", sides[1]).is_empty()
			and energy_gains(a, b).is_equal_approx(Vector2(baseline * Rest.SHELTERED_BED_RESTORE_MULTIPLIER, baseline)),
			"closing the same wall restores the cached bedroom benefit"):
		return false
	game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(home + Vector2i.DOWN))
	return check(energy_gains(a, b).is_equal_approx(
		Vector2(Rest.RESTORE_PER_SIMULATED_SECOND * SAMPLE_TIME, baseline)),
		"a sleeper not on the actual bed origin receives only ordinary ground recovery")

func run() -> void:
	var isolated := Guard.exact_native_window("uf-bedroom-recovery") if OS.get_name() == "Windows" \
		else Guard.exact_home("uf-bedroom-recovery.") != ""
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-bedroom-recovery"]) \
			or not isolated \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var ok := await verify()
	print("UF_BEDROOM_RECOVERY checks=%d" % checks)
	quit(0 if ok and checks == 9 else 1)
