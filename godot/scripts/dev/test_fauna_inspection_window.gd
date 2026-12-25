extends SceneTree

## Left-click painted fauna, then refresh the same inspection after visibility loss.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const ThreatRules := preload("res://scripts/world/frontier_threats.gd")
const MOD := "garden.orchard_grazer"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for frame in n:
		await process_frame


func ck(ok: bool) -> bool:
	total += 1
	passed += int(ok)
	print("FAUNA_INSPECTION %s gate=%d" % ["PASS" if ok else "FAIL", total])
	return ok


func finish() -> void:
	print("UF_FAUNA_INSPECTION passed=%d total=%d" % [passed, total])
	var expected: int = 5 if OS.get_cmdline_user_args() == PackedStringArray(["--uf-wildlife-danger-only"]) \
		else (4 if OS.get_cmdline_user_args() == PackedStringArray(["--uf-fauna-observation-only"]) else 4)
	quit(0 if passed == expected and total == expected else 1)


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-fauna-inspection.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-fauna-inspection-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world



func place_fixture(here: Vector2i, species: int, mature: bool, hunger: float) -> Dictionary:
	for distance in range(3, 7):
		for y in range(-distance, distance + 1):
			for x in range(-distance, distance + 1):
				if maxi(absi(x), absi(y)) != distance:
					continue
				var tile := here + Vector2i(x, y)
				if not bool(game.call("is_tile_walkable", tile)) or int(game.call("tile_state", tile)) != World.VISIBLE \
						or bool((game.call("fauna_info", tile) as Dictionary).get("present", false)) \
						or not (game.call("building_at", tile) as Dictionary).is_empty() \
						or is_instance_valid(game.call("_colonist_on_tile", tile)):
					continue
				var id := Fauna.animal_id(species, tile.x, tile.y, 0, 1)
				var age := Types.mature_age(species) + 1.0 if mature else 5.0
				if bool(game.call("debug_set_animal", tile, id, species, Types.SEX_FEMALE, age, hunger)):
					return {"tile": tile, "id": id}
	return {}


func put_in_breeding_cycle(tile: Vector2i, id: String) -> bool:
	var data: Object = game.call("chunk_data", Coords.world_to_chunk(tile))
	if data == null:
		return false
	for row: Dictionary in data.get("fauna_animals"):
		if str(row.get("id", "")) == id:
			# Paused inspection fixture, not a test of pair formation or birth.
			row["phase"] = Types.PHASE_BREEDING
			return true
	return false


func painted(tile: Vector2i, kind: String) -> bool:
	for _step in 400:
		if str(game.call("rendered_fauna_kind", tile)) == kind:
			return true
		await process_frame
	return false


func observe_row() -> int:
	var rows: Array = hud.call("context_menu_actions")
	for i: int in range(rows.size()):
		if str(rows[i].get("id", "")) == "wildlife_observation":
			return i
	return -1


func _move_juvenile_once(tile: Vector2i, id: String) -> Variant:
	var data: Object = game.call("chunk_data", Coords.world_to_chunk(tile))
	var streamer: Object = game.get("_streamer")
	if data == null or streamer == null:
		return null
	for record: Dictionary in data.get("fauna_animals"):
		if str(record.get("id", "")) != id:
			continue
		for step: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var dest: Vector2i = tile + step
			if Coords.world_to_chunk(dest) != data.coord \
					or int(game.call("tile_state", dest)) != World.VISIBLE \
					or not (game.call("building_at", dest) as Dictionary).is_empty() \
					or is_instance_valid(game.call("_colonist_on_tile", dest)):
				continue
			var ctx: Dictionary = {"terrain_at": Callable(streamer, "_fauna_terrain_at"),
				"blocked": Callable(streamer, "_fauna_blocked")}
			if Fauna._try_step(data, record, dest, float(game.call("simulation_time")), ctx, {"moved": 0}):
				streamer.call("refresh_fauna_tile", tile)
				streamer.call("refresh_fauna_tile", dest)
				return dest
	return null


func drag_camera_once() -> void:
	var rect: Rect2 = root.get_visible_rect()
	var origin: Vector2 = rect.get_center() + Vector2(rect.size.x * 0.16, 0)
	var goal: Vector2 = origin + Vector2(36, 0)
	var press := InputEventMouseButton.new()
	press.position = origin
	press.global_position = origin
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	press.pressed = true
	root.push_input(press, true)
	await process_frame
	var move := InputEventMouseMotion.new()
	move.position = goal
	move.global_position = goal
	move.relative = goal - origin
	move.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(move, true)
	await process_frame
	var release := InputEventMouseButton.new()
	release.position = goal
	release.global_position = goal
	release.button_index = MOUSE_BUTTON_MIDDLE
	release.pressed = false
	root.push_input(release, true)
	await process_frame


func run_observation_only(resident: String, here: Vector2i) -> void:
	var young: Dictionary = place_fixture(here, 3, false, 20.0)
	if young.is_empty() or not await painted(young.tile, "species_3_young"):
		finish()
		return
	await mouse(await screen_site(young.tile), MOUSE_BUTTON_RIGHT)
	var row: int = observe_row()
	if row < 0:
		finish()
		return
	await mouse((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	var start_camera: Vector2 = game.call("camera_position")
	if not ck(str(game.get("_observed_wildlife_id")) == str(young.id) \
			and start_camera.is_equal_approx(World.tile_center_world(young.tile)) \
			and str(game.call("selected_colonist_id")) == resident):
		finish()
		return
	var dest_value: Variant = _move_juvenile_once(young.tile, young.id)
	if dest_value == null:
		finish()
		return
	var dest: Vector2i = dest_value
	if not await painted(dest, "species_3_young"):
		finish()
		return
	# Keep the manually advanced fixture from taking a second step while the
	# existing tick notifies the observation logic at the current clock time.
	var owner: Object = game.call("chunk_data", Coords.world_to_chunk(dest))
	owner.set("fauna_next_update", float(game.call("simulation_time")) + Fauna.SLICE_SECONDS)
	game.call("_tick_fauna", 0.25)
	await frames(2)
	var next_camera: Vector2 = game.call("camera_position")
	if not ck(str(game.get("_observed_wildlife_id")) == str(young.id) \
			and (game.get("_observed_wildlife_tile") as Vector2i) == dest \
			and next_camera.is_equal_approx(World.tile_center_world(dest)) \
			and str(game.call("selected_colonist_id")) == resident):
		finish()
		return
	var fog: Object = game.get("fog")
	var memory: Object = fog.get("state")
	memory.call("clear_visible")
	game.call("_refresh_wildlife_observation")
	var end_camera: Vector2 = game.call("camera_position")
	if not ck(str(game.get("_observed_wildlife_id")).is_empty() \
			and int(game.call("tile_state", dest)) != World.VISIBLE \
			and (game.call("fauna_info", dest) as Dictionary).get("id") == young.id \
			and end_camera.is_equal_approx(next_camera) \
			and str(game.call("selected_colonist_id")) == resident):
		finish()
		return
	fog.call("refresh_visible")
	if not await painted(dest, "species_3_young"):
		finish()
		return
	await mouse(await screen_site(dest), MOUSE_BUTTON_RIGHT)
	row = observe_row()
	if row < 0:
		finish()
		return
	await mouse((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	var reacquired: bool = str(game.get("_observed_wildlife_id")) == str(young.id)
	await drag_camera_once()
	var dragged_camera: Vector2 = game.call("camera_position")
	ck(reacquired and str(game.get("_observed_wildlife_id")).is_empty() \
		and not dragged_camera.is_equal_approx(end_camera) \
		and str(game.call("selected_colonist_id")) == resident)
	finish()


func _drive_fixture(here: Vector2i, colony: Object) -> Dictionary:
	for y: int in range(-3, 4):
		for x: int in range(-3, 4):
			var stand: Vector2i = here + Vector2i(x, y)
			var animal: Vector2i = stand + Vector2i.RIGHT
			var gate: Vector2i = animal + Vector2i.RIGHT
			var north: Vector2i = animal + Vector2i.UP
			var south: Vector2i = animal + Vector2i.DOWN
			if Coords.world_to_chunk(animal) != Coords.world_to_chunk(gate):
				continue
			var fits: bool = true
			for tile: Vector2i in [stand, animal, gate, north, south]:
				if int(game.call("tile_state", tile)) != World.VISIBLE or not bool(game.call("is_tile_walkable", tile)) \
						or not (game.call("building_at", tile) as Dictionary).is_empty() \
						or (tile != here and is_instance_valid(game.call("_colonist_on_tile", tile))) \
						or bool((game.call("fauna_info", tile) as Dictionary).get("present", false)):
					fits = false
					break
			if fits and gate != here and north != here and south != here \
					and bool((colony.call("can_place", "wood_door", gate) as Dictionary).get("ok", false)) \
					and bool((colony.call("can_place", "wood_wall", north) as Dictionary).get("ok", false)) \
					and bool((colony.call("can_place", "wood_wall", south) as Dictionary).get("ok", false)):
				return {"stand": stand, "animal": animal, "gate": gate, "north": north, "south": south}
	return {}


func _click_drive(tile: Vector2i) -> bool:
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	for row: int in range(rows.size()):
		if str(rows[row].get("id", "")) != "drive_wildlife":
			continue
		var rect: Rect2 = hud.call("context_menu_row_rect", row)
		if not rect.has_area():
			return false
		await mouse(rect.get_center())
		return true
	return false


func run_drive_only(ids: Array, actor: Node2D, here: Vector2i) -> void:
	if ids.size() < 2:
		finish()
		return
	var resident: String = str(ids[0])
	var other_id: String = str(ids[1])
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var colony: Object = game.call("colony_object")
	var layout: Dictionary = _drive_fixture(here, colony)
	if layout.is_empty():
		finish()
		return
	var gate: Vector2i = layout.gate
	var tile: Vector2i = layout.animal
	var door: Dictionary = colony.call("place_building", "wood_door", gate)
	var upper: Dictionary = colony.call("place_building", "wood_wall", layout.north)
	var lower: Dictionary = colony.call("place_building", "wood_wall", layout.south)
	var id: String = Fauna.animal_id(Types.HERBIVORE, tile.x, tile.y, 0, 25)
	if not bool(door.get("ok", false)) or not bool(upper.get("ok", false)) or not bool(lower.get("ok", false)) \
			or not bool(game.call("debug_set_animal", tile, id, Types.HERBIVORE, Types.SEX_FEMALE, 5.0)):
		finish()
		return
	actor.call("stop")
	actor.global_position = World.tile_center_world(layout.stand)
	game.get("fog").call("refresh_visible")
	# Preserve a genuine other resident's command throughout the test. The
	# fixture clock stays still so this unrelated route cannot finish on its own.
	var other_selection: Array[String] = [other_id]
	game.call("_set_world_selection", other_selection, other_id)
	var other_here: Vector2i = other.call("world_tile")
	var ordered: bool = false
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var goal: Vector2i = other_here + offset
		if goal != gate and goal != tile and goal != layout.stand \
				and bool(game.call("command_selected_move", World.tile_center_world(goal))):
			ordered = true
			break
	if not ordered:
		finish()
		return
	var order: Array = [other.get("move_order_serial"), other.get("path_goal_tile")]
	await mouse(await screen_site(layout.stand))
	if str(game.call("selected_colonist_id")) != resident or not await painted(tile, "young"):
		finish()
		return
	game.set("simulation_scale", 0.0)
	var paused_click: bool = await _click_drive(tile)
	if not ck(paused_click and str(game.call("toast_text")).contains("Resume before driving away wildlife.") \
			and (game.call("fauna_info", tile) as Dictionary).get("id") == id):
		finish()
		return
	game.call("set_simulation_paused", false)
	var blocked_click: bool = await _click_drive(tile)
	if not ck(blocked_click and str(game.call("toast_text")).contains("No safe space to drive this animal away.") \
			and (game.call("fauna_info", tile) as Dictionary).get("id") == id):
		finish()
		return
	# Make the existing exit legal in the fixture, without rerunning the
	# independently verified door-management UI or saving workflow.
	if not bool(colony.call("set_wildlife_door_open", str(door.id), true)):
		finish()
		return
	var moved: bool = await _click_drive(tile)
	var result: Dictionary = game.call("fauna_info", gate)
	ck(moved and not bool((game.call("fauna_info", tile) as Dictionary).get("present", false)) \
		and str(result.get("id", "")) == id and not bool(result.get("_dead", false)) \
		and int(game.call("ground_item_count", tile, Items.ID_FOOD_RAW_MEAT)) == 0 \
		and int(game.call("ground_item_count", gate, Items.ID_FOOD_RAW_MEAT)) == 0 \
		and str(game.call("selected_colonist_id")) == resident and not bool(actor.get("has_work_target")) \
		and bool(other.get("has_move_target")) and [other.get("move_order_serial"), other.get("path_goal_tile")] == order)
	finish()


func _danger_fixture(here: Vector2i, colony: Object) -> Dictionary:
	for y: int in range(-4, 5):
		for x: int in range(-5, 2):
			var start: Vector2i = here + Vector2i(x, y)
			var enemy_step: Vector2i = start + Vector2i.RIGHT
			var prey: Vector2i = enemy_step + Vector2i.DOWN
			var retreat: Vector2i = prey + Vector2i.DOWN
			var stand: Vector2i = start + Vector2i.RIGHT * 5
			if Coords.world_to_chunk(prey) != Coords.world_to_chunk(retreat):
				continue
			var needed: Array[Vector2i] = [start, enemy_step, prey, retreat,
				prey + Vector2i.LEFT, prey + Vector2i.RIGHT, enemy_step + Vector2i.UP]
			for distance: int in range(2, 6):
				needed.append(start + Vector2i.RIGHT * distance)
			var valid: bool = true
			for at: Vector2i in needed:
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", at)) \
						or not (game.call("building_at", at) as Dictionary).is_empty() \
						or bool((game.call("fauna_info", at) as Dictionary).get("present", false)):
					valid = false
					break
			if valid and bool((colony.call("can_place", "wood_wall", prey + Vector2i.LEFT) as Dictionary).get("ok", false)) \
					and bool((colony.call("can_place", "wood_wall", prey + Vector2i.RIGHT) as Dictionary).get("ok", false)) \
					and bool((colony.call("can_place", "wood_wall", retreat) as Dictionary).get("ok", false)):
				return {"start": start, "enemy": enemy_step, "prey": prey, "stand": stand, "retreat": retreat}
	return {}


func _enemy_tile(colony: Object, enemy_id: String) -> Vector2i:
	var record: Dictionary = colony.call("monster_record", enemy_id)
	return Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))


func _run_danger_case(mode: String, layout: Dictionary, colony: Object, enemy_id: String,
		wild_id: String, resident: String) -> bool:
	# Setup positions only. The move under assertion is made by the actual
	# pursuit runtime below, not by this fixture's reset or an evade call.
	colony.call("move_monster", enemy_id, layout.start)
	game.call("debug_remove_animal", wild_id)
	var origin: Vector2i = layout.start if mode == "old" else layout.prey
	if not bool(game.call("debug_set_animal", origin, wild_id, Types.HERBIVORE,
			Types.SEX_FEMALE, 5.0, 36.0, 0.66)) or not await painted(origin, "young"):
		return false
	var barriers: Array[String] = []
	if mode == "blocked":
		for tile: Vector2i in [origin + Vector2i.LEFT, origin + Vector2i.RIGHT, layout.retreat]:
			var wall: Dictionary = colony.call("place_building", "wood_wall", tile)
			if bool(wall.get("ok", false)):
				barriers.append(str(wall.id))
		if barriers.size() != 3:
			return false
	var scheduler: Object = game.get("scheduler")
	var claim: String = "hunt:" + wild_id
	if mode == "claimed" and not bool(scheduler.call("claim", claim, resident)):
		return false
	var fog: Object = game.get("fog")
	var memory: Object = fog.get("state")
	if mode == "hidden":
		# Keep the animal and its open exit visible, but not the enemy step.
		memory.call("clear_visible")
		memory.call("mark_visible", origin, Types.TERRAIN_GRASS)
		memory.call("mark_visible", layout.retreat, Types.TERRAIN_GRASS)
	var visible_contact: bool = int(game.call("tile_state", origin)) == World.VISIBLE
	var visible_threat: bool = int(game.call("tile_state", layout.enemy)) == World.VISIBLE
	var runtime: Object = game.get("_frontier_runtime")
	var ticked: bool = bool(runtime.call("tick", game, ThreatRules.TICK_SECONDS))
	var escaped: Dictionary = game.call("fauna_lookup", wild_id)
	var expected: Vector2i = layout.retreat if mode == "open" else origin
	var correct_claim: bool = mode != "claimed" or str(scheduler.call("owner_of", claim)) == resident
	var ok: bool = ticked and _enemy_tile(colony, enemy_id) == layout.enemy and visible_contact \
		and visible_threat == (mode != "hidden") and str(escaped.get("id", "")) == wild_id \
		and escaped.get("pos", []) == [expected.x, expected.y] and correct_claim \
		and is_equal_approx(float(escaped.get("hunger", -1.0)), 36.0) \
		and is_equal_approx(float(escaped.get("age", -1.0)), 5.0) \
		and is_equal_approx(float(escaped.get("condition", -1.0)), 0.66)
	if mode == "claimed":
		scheduler.call("release", claim, resident)
	for wall_id in barriers:
		colony.call("remove_building", wall_id)
	if mode == "hidden":
		fog.call("refresh_visible")
	return ok


func run_danger_only(ids: Array, here: Vector2i) -> void:
	var colony: Object = game.call("colony_object")
	var layout: Dictionary = _danger_fixture(here, colony)
	if layout.is_empty():
		finish()
		return
	for i: int in range(ids.size()):
		game.call("debug_move_colonist_keep_work", i, World.tile_center_world(layout.stand))
	game.get("fog").call("refresh_visible")
	await frames(7)
	var start: Vector2i = layout.start
	var region: Vector2i = ThreatRules.region_of(start)
	var enemy_id: String = ThreatRules.region_id(region)
	var seeded: Dictionary = {"id": enemy_id, "rx": region.x, "ry": region.y,
		"x": start.x, "y": start.y, "hp": ThreatRules.MONSTER_HP}
	if not bool(colony.call("introduce_monster", seeded)):
		finish()
		return
	var prey: Vector2i = layout.prey
	var id: String = Fauna.animal_id(Types.HERBIVORE, prey.x, prey.y, 0, 31)
	for mode: String in ["open", "blocked", "hidden", "old", "claimed"]:
		var ok: bool = await _run_danger_case(mode, layout, colony, enemy_id, id, str(ids[0]))
		if not ck(ok):
			finish()
			return
	finish()


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(120)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var resident := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", resident)
	var here: Vector2i = actor.call("world_tile")
	if OS.get_cmdline_user_args() == PackedStringArray(["--uf-drive-wildlife-only"]):
		await run_drive_only(ids, actor, here)
		return
	if OS.get_cmdline_user_args() == PackedStringArray(["--uf-wildlife-danger-only"]):
		await run_danger_only(ids, here)
		return
	await screen_site(here)
	await mouse(root.get_canvas_transform() * actor.global_position)
	if OS.get_cmdline_user_args() == PackedStringArray(["--uf-fauna-observation-only"]):
		await run_observation_only(resident, here)
		return
	var severe_hunger := Types.starve_hunger(3)
	var young := place_fixture(here, 3, false, severe_hunger)
	var adult := place_fixture(here, 5, true, 5.0)
	if young.is_empty() or adult.is_empty() or not put_in_breeding_cycle(adult.tile, adult.id):
		finish()
		return
	var saw_young: bool = await painted(young.tile, "species_3_young")
	var saw_adult: bool = await painted(adult.tile, "species_5_female")
	if not saw_young or not saw_adult:
		finish()
		return
	await mouse(await screen_site(young.tile))
	var panel := str(hud.call("inspect_text"))
	if not ck(panel.contains("Animal: Orchard grazer (Juvenile: too young to hunt)") \
			and panel.contains("Animal hunger: %d/100 (severe)" % floori(severe_hunger)) \
			and not panel.contains("Breeding cycle active") and not panel.contains("Hunt yield:") \
			and str(game.call("selected_colonist_id")) == resident):
		finish()
		return
	await mouse(await screen_site(adult.tile))
	panel = str(hud.call("inspect_text"))
	if not ck(panel.contains("Animal: Field observer (Adult: observation only)") \
			and panel.contains("Animal hunger: 5/100") and not panel.contains("(severe)") \
			and panel.contains("Breeding cycle active") and not panel.contains("Hunt yield:") \
			and str(game.call("selected_colonist_id")) == resident):
		finish()
		return
	var game_animal := place_fixture(here, 3, true, 5.0)
	if game_animal.is_empty() or not await painted(game_animal.tile, "species_3_female"):
		finish()
		return
	await mouse(await screen_site(game_animal.tile))
	panel = str(hud.call("inspect_text"))
	var hunt_drop := Types.hunt_drop(3)
	if not ck(not hunt_drop.is_empty() and panel.contains("Hunt yield:") \
			and panel.contains(" × %d" % int(hunt_drop.get("count", 0)))):
		finish()
		return
	await mouse(await screen_site(adult.tile))
	# Retain the physically present animal and the selected tile. Model the
	# visibility transition only; the real HUD rebuilds its own open card.
	var fog: Object = game.get("fog")
	var memory: Object = fog.get("state")
	memory.call("clear_visible")
	hud.call("refresh_now")
	panel = str(hud.call("inspect_text"))
	var hidden := int(game.call("tile_state", adult.tile)) == World.EXPLORED
	ck(hidden and not panel.contains("Field observer") and not panel.contains("observation only") \
		and not panel.contains("Animal hunger:") and not panel.contains("Breeding cycle active") \
		and bool((game.call("fauna_info", adult.tile) as Dictionary).get("present", false)) \
		and str(game.call("selected_colonist_id")) == resident)
	finish()
