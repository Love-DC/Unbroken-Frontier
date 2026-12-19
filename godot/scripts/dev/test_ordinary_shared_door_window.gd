extends SceneTree

## Native mouse direction input and a controlled walkable one-tile doorway.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const WorldSave := preload("res://scripts/world/world_save.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const FaunaTypes := preload("res://scripts/world/fauna_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_ORDINARY_SHARED_DOOR %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ORDINARY_SHARED_DOOR passed=%d total=%d" % [passed, total])
	var expected: int = 5 if passage_mode() else 4
	quit(0 if total == expected and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-ordinary-shared-door.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-ordinary-shared-door-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func _setup(stage: int) -> void:
	print("UF_ORDINARY_SHARED_DOOR_SETUP stage=%d" % stage)
	finish()



func at(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func bare(tile: Vector2i) -> bool:
	var hit: Dictionary = game.call("world_hit_at_screen", at(tile))
	var ctx: Dictionary = game.call("context_actions_for_target", hit)
	return str(hit.get("kind", "")) == "tile" and bool(hit.get("visible", false)) \
		and bool(hit.get("walkable", false)) and (ctx.get("actions", []) as Array).is_empty()


func aim(tile: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(3)


func portrait(id: String, shift := false) -> bool:
	hud.call("refresh_now")
	await frames(5)
	var rect: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not rect.has_area():
		return false
	await click(rect.get_center(), MOUSE_BUTTON_LEFT, shift)
	return true


func pending(id: String) -> Array:
	var queues: Dictionary = game.get("_walk_waypoints")
	return (queues.get(id, []) as Array).duplicate()


func leg(actor: Node) -> Array:
	return [actor.get("has_move_target"), actor.get("path_goal_tile"), actor.get("move_order_serial"),
		actor.get("has_work_target"), actor.get("work_source")]


func move_on_map(tile: Vector2i) -> bool:
	await aim(tile)
	if not bare(tile):
		return false
	await click(at(tile), MOUSE_BUTTON_RIGHT)
	return true


func corridor_walls(mid: Vector2i, dir: Vector2i) -> Array[Vector2i]:
	var side := Vector2i(-dir.y, dir.x)
	var walls: Array[Vector2i] = [mid - dir * 3, mid + dir * 3]
	for d in range(-3, 4):
		walls.append(mid + dir * d + side)
		walls.append(mid + dir * d - side)
	return walls


func find_corridor(colony: Object, home: Vector2i) -> Dictionary:
	for y in range(-3, 4):
		for x in range(-3, 4):
			var center := home + Vector2i(x, y)
			for dir_value in [Vector2i.RIGHT, Vector2i.DOWN]:
				var dir: Vector2i = dir_value
				if not bare(center - dir) or not bare(center + dir):
					continue
				var usable := bool((colony.call("can_place", "wood_door", center) as Dictionary).get("ok", false))
				for d in range(-2, 3):
					if not bool(game.call("is_tile_walkable", center + dir * d)):
						usable = false
				var walls := corridor_walls(center, dir)
				for tile in walls:
					if not bool((colony.call("can_place", "wood_wall", tile) as Dictionary).get("ok", false)):
						usable = false
				if usable:
					return {"center": center, "dir": dir, "walls": walls}
	return {}



func passage_mode() -> bool:
	return OS.get_cmdline_user_args() == PackedStringArray(["--uf-wildlife-door-passage"])


func _usable_passage_site(tile: Vector2i, colony: Object) -> bool:
	return int(game.call("tile_state", tile)) == World.VISIBLE \
		and bool(game.call("is_tile_walkable", tile)) \
		and not is_instance_valid(game.call("_colonist_on_tile", tile)) \
		and bool((colony.call("can_place", "wood_door", tile) as Dictionary).get("ok", false))


func _passage_fixture(here: Vector2i, colony: Object) -> Dictionary:
	var companion: Variant = null
	for y: int in range(-4, 5):
		for x: int in range(-4, 5):
			var gate: Vector2i = here + Vector2i(x, y)
			if not _usable_passage_site(gate, colony):
				continue
			for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var origin: Vector2i = gate + offset
				if Coords.world_to_chunk(origin) != Coords.world_to_chunk(gate) \
						or int(game.call("tile_state", origin)) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", origin)) \
						or is_instance_valid(game.call("_colonist_on_tile", origin)) \
						or not (game.call("building_at", origin) as Dictionary).is_empty() \
						or bool((game.call("fauna_info", origin) as Dictionary).get("present", false)) \
						or bool((game.call("fauna_info", gate) as Dictionary).get("present", false)):
					continue
				if companion != null and companion != origin and companion != gate:
					return {"tile": gate, "origin": origin, "companion": companion}
			if companion == null:
				companion = gate
	return {}


func _try_passage_step(data: Object, animal: Dictionary, destination: Vector2i) -> bool:
	var streamer: Object = game.get("_streamer")
	var ctx: Dictionary = {"terrain_at": Callable(streamer, "_fauna_terrain_at"),
		"blocked": Callable(streamer, "_fauna_blocked")}
	return Fauna._try_step(data, animal, destination, float(game.call("simulation_time")), ctx, {"moved": 0})


func _toggle_passage_at(tile: Vector2i, expected_label: String) -> bool:
	await aim(tile)
	await click(at(tile), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	for row: int in range(rows.size()):
		if str(rows[row].get("id", "")) != "wildlife_door_passage":
			continue
		if str(rows[row].get("label", "")) != expected_label:
			return false
		var rect: Rect2 = hud.call("context_menu_row_rect", row)
		if not rect.has_area():
			return false
		await click(rect.get_center())
		return true
	return false


func _saved_wildlife_passage(gate: Vector2i, other: Vector2i, id: String, other_id: String,
		expect_open: bool) -> bool:
	await key(KEY_F5)
	await frames(5)
	var session: Object = WorldSave.new(str(game.call("session_slot")))
	var payload: Dictionary = session.call("load_world")
	var decoded: Object = payload.get("colony_state")
	if not bool(payload.get("ok", false)) or decoded == null:
		return false
	var gate_record: Dictionary = decoded.call("get_building", id)
	var other_record: Dictionary = decoded.call("get_building", other_id)
	return not gate_record.is_empty() and not other_record.is_empty() \
		and bool(gate_record.get("wildlife_door_open", false)) == expect_open \
		and gate_record.has("wildlife_door_open") == expect_open \
		and not other_record.has("wildlife_door_open") \
		and bool(decoded.call("blocks_wildlife_movement_at", gate)) != expect_open \
		and bool(decoded.call("blocks_wildlife_movement_at", other)) \
		and not bool(decoded.call("blocks_movement_at", gate))


func run_wildlife_passage(here: Vector2i, colony: Object) -> void:
	var fixture: Dictionary = _passage_fixture(here, colony)
	if fixture.is_empty():
		_setup(31)
		return
	var gate: Vector2i = fixture.tile
	var other: Vector2i = fixture.companion
	var origin: Vector2i = fixture.origin
	var primary: Dictionary = colony.call("place_building", "wood_door", gate)
	var companion: Dictionary = colony.call("place_building", "wood_door", other)
	var animal_id: String = Fauna.animal_id(FaunaTypes.HERBIVORE, origin.x, origin.y, 0, 23)
	var created: bool = bool(game.call("debug_set_animal", origin, animal_id,
		FaunaTypes.HERBIVORE, FaunaTypes.SEX_FEMALE, 1000.0))
	var data: Object = game.call("chunk_data", Coords.world_to_chunk(origin))
	var animal: Dictionary = {}
	if created and data != null:
		for row: Dictionary in data.get("fauna_animals"):
			if str(row.get("id", "")) == animal_id:
				animal = row
				break
	if not check(bool(primary.get("ok", false)) and bool(companion.get("ok", false)) and not animal.is_empty() \
			and bool(game.call("is_tile_walkable", gate)) and bool(game.call("is_tile_walkable", other)) \
			and bool(game.call("fauna_tile_blocked", other)) and not _try_passage_step(data, animal, gate),
			"both complete doors default to wildlife blocked while residents can pass"):
		finish()
		return
	var opened: bool = await _toggle_passage_at(gate, "允许野生动物通过此门")
	if not check(opened and not bool(game.call("fauna_tile_blocked", gate)) \
			and bool(game.call("fauna_tile_blocked", other)) and _try_passage_step(data, animal, gate) \
			and animal.get("pos") == [gate.x, gate.y], "the clicked door alone admits the real animal"):
		finish()
		return
	var read_open: bool = await _saved_wildlife_passage(gate, other, primary.id, companion.id, true)
	if not check(read_open, "disk reload preserves only the opened door's setting"):
		finish()
		return
	var closed: bool = await _toggle_passage_at(gate, "禁止野生动物通过此门")
	if not check(closed and bool(game.call("fauna_tile_blocked", gate)) \
			and _try_passage_step(data, animal, origin) and not _try_passage_step(data, animal, gate) \
			and animal.get("pos") == [origin.x, origin.y] and bool(game.call("is_tile_walkable", gate)),
			"closing allows the animal to leave but prevents reentry"):
		finish()
		return
	var read_closed: bool = await _saved_wildlife_passage(gate, other, primary.id, companion.id, false)
	check(read_closed, "closed-to-wildlife is saved in the sparse default representation")
	finish()


func run() -> void:
	if (not passage_mode() and OS.get_cmdline_user_args() != PackedStringArray(["--uf-ordinary-shared-door"])) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		_setup(0)
		return
	if change_scene_to_file(MENU) != OK:
		_setup(1)
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_setup(1)
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_setup(1)
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_setup(1)
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	game.call("set_simulation_paused", true)
	await frames(85)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() != 2:
		_setup(2)
		return
	var a := actors.get_child(0)
	var b := actors.get_child(1)
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	var here: Vector2i = a.call("world_tile")
	await aim(here)
	var c: Object = game.call("colony_object")
	if passage_mode():
		await run_wildlife_passage(here, c)
		return
	var corridor := find_corridor(c, here)
	if corridor.is_empty():
		_setup(3)
		return
	var door: Vector2i = corridor.center
	var dir: Vector2i = corridor.dir
	var started_a := door - dir * 2
	var started_b := door + dir * 2
	var goal_a := door + dir
	var goal_b := door - dir
	game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(started_a))
	game.call("debug_move_colonist_keep_work", 1, World.tile_center_world(started_b))
	for tile in (corridor.walls as Array):
		if not bool((c.call("place_building", "wood_wall", tile) as Dictionary).get("ok", false)):
			_setup(4)
			return
	if not bool((c.call("place_building", "wood_door", door) as Dictionary).get("ok", false)):
		_setup(5)
		return
	for goal in [goal_a, goal_b]:
		# Keep the existing room-roof shortcut from turning this empty ground
		# click into a context menu. Finished roofs are not movement blockers.
		if not bool((c.call("place_building", "wood_roof", goal) as Dictionary).get("ok", false)):
			_setup(6)
			return
	await frames(8)
	game.get("fog").call("refresh_visible")
	var route_a: Dictionary = game.call("find_path", started_a, goal_a, 4096)
	var route_b: Dictionary = game.call("find_path", started_b, goal_b, 4096)
	var closed_sides := true
	for tile in (corridor.walls as Array):
		closed_sides = closed_sides and not bool(game.call("is_tile_walkable", tile))
	if not check(closed_sides and bool(game.call("is_tile_walkable", door))
			and bool(route_a.get("ok", false)) and bool(route_b.get("ok", false))
			and (route_a.path as Array).has(door) and (route_b.path as Array).has(door),
			"actual bounded corridor has one walkable door on both opposite routes"):
		_setup(7)
		return
	await aim(goal_a)
	var bare_a := bare(goal_a)
	await aim(goal_b)
	if not check(bare_a and bare(goal_b), "both roofed endpoints are visible action free ordinary ground"):
		_setup(8)
		return
	if not await portrait(id_a) or not await move_on_map(goal_a):
		_setup(9)
		return
	if not await portrait(id_b) or not await move_on_map(goal_b):
		_setup(10)
		return
	if not check(a.get("path_goal_tile") == goal_a and b.get("path_goal_tile") == goal_b
			and bool(a.get("has_move_target")) and bool(b.get("has_move_target"))
			and (a.get("path_tiles") as Array).has(door) and (b.get("path_tiles") as Array).has(door),
			"both genuine mouse commands accept distinct endpoints through the same door"):
		_setup(11)
		return
	game.call("set_simulation_paused", false)
	var crossed_a := false
	var crossed_b := false
	var arrived_a := false
	var arrived_b := false
	for _frame in 300:
		await process_frame
		var at_a: Vector2i = a.call("world_tile")
		var at_b: Vector2i = b.call("world_tile")
		crossed_a = crossed_a or at_a == door
		crossed_b = crossed_b or at_b == door
		arrived_a = arrived_a or (at_a == goal_a and not bool(a.get("has_move_target")))
		arrived_b = arrived_b or (at_b == goal_b and not bool(b.get("has_move_target")))
		if arrived_a and arrived_b:
			break
	game.call("set_simulation_paused", true)
	print("UF_ORDINARY_SHARED_DOOR_PROGRESS cross_a=%d cross_b=%d arrival_a=%d arrival_b=%d" % [
		int(crossed_a), int(crossed_b), int(arrived_a), int(arrived_b)])
	check(crossed_a and crossed_b and arrived_a and arrived_b,
			"two genuine opposite walkers both cross the same one tile door and reach separate goals")
	finish()
