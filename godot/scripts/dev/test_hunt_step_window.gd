extends SceneTree

## A real mouse hunt can hit a nearby moved animal or re-approach one step away.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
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
	print("HUNT_STEP %s gate=%d" % ["PASS" if ok else "FAIL", total])
	return ok


func finish() -> void:
	print("UF_HUNT_STEP passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-hunt-step.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-hunt-step-") \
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


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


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



func fixture(here: Vector2i, farther: bool, place := true) -> Dictionary:
	for dx: int in [-1, 1]:
		for dy: int in [-1, 1]:
			var start := here + Vector2i(dx, dy)
			var end := (here + Vector2i(2 * dx, dy)) if farther else (here + Vector2i(dx, 0))
			if Coords.world_to_chunk(start) != Coords.world_to_chunk(end):
				continue
			if not bool(game.call("is_tile_walkable", start)) or not bool(game.call("is_tile_walkable", end)) \
					or is_instance_valid(game.call("_colonist_on_tile", end)) \
					or int(game.call("tile_state", start)) != World.VISIBLE \
					or int(game.call("tile_state", end)) != World.VISIBLE \
					or bool((game.call("fauna_info", start) as Dictionary).get("present", false)) \
					or bool((game.call("fauna_info", end) as Dictionary).get("present", false)) \
					or int(game.call("ground_item_count", start, Items.ID_FOOD_RAW_MEAT)) != 0 \
					or int(game.call("ground_item_count", end, Items.ID_FOOD_RAW_MEAT)) != 0:
				continue
			var pick := Fauna.animal_id(1, start.x, start.y, 0, 7 if farther else 8)
			var data: Object = game.call("chunk_data", Coords.world_to_chunk(start))
			# Require the actual debug-set preconditions, not just a visual gap.
			if data == null or not Fauna.is_valid_id(pick) or bool(data.call("fauna_has_id", pick)) \
					or int(data.call("fauna_count")) >= Types.MAX_ANIMALS_PER_CHUNK:
				continue
			if not place:
				return {"tile": start, "end": end}
			if bool(game.call("debug_set_animal", start, pick, 1, Types.SEX_FEMALE, Types.mature_age(1) + 1.0)):
				return {"id": pick, "tile": start, "end": end}
	return {}


func make_ecology_step(prey: Dictionary) -> bool:
	var start: Vector2i = prey.tile
	var end: Vector2i = prey.end
	var data: Object = game.call("chunk_data", Coords.world_to_chunk(start))
	var streamer: Object = game.get("_streamer")
	for animal: Dictionary in data.get("fauna_animals"):
		if animal.get("id") != prey.id:
			continue
		var stats := {"moved": 0}
		var ctx := {"terrain_at": Callable(streamer, "_fauna_terrain_at"),
			"blocked": Callable(streamer, "_fauna_blocked")}
		if not Fauna._try_step(data, animal, end, float(game.call("simulation_time")), ctx, stats):
			return false
		streamer.call("refresh_fauna_tile", start)
		streamer.call("refresh_fauna_tile", end)
		return int(stats.moved) == 1 and (game.call("fauna_info", end) as Dictionary).get("id") == prey.id
	return false


func issue(prey: Dictionary, actor: Node2D, resident: String) -> bool:
	await mouse(await screen_site(prey.tile), MOUSE_BUTTON_RIGHT)
	var row := row_index(hud.call("context_menu_actions"), "hunt_wildlife")
	if row < 0:
		return false
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	return str(scheduler.call("owner_of", "hunt:" + str(prey.id))) == resident \
		and str(actor.get("work_kind")) == "hunt"


func witness_redirect(prey: Dictionary, actor: Node2D, resident: String) -> bool:
	var scheduler: Object = game.get("scheduler")
	var key := "hunt:" + str(prey.id)
	var limit := Time.get_ticks_msec() + 18000
	game.call("set_simulation_paused", false)
	while Time.get_ticks_msec() < limit and str(scheduler.call("owner_of", key)) == resident:
		if bool(actor.get_meta("manual_hunt_redirected", false)):
			game.call("set_simulation_paused", true)
			return actor.get("work_tile") == prey.end and str(actor.get("work_kind")) == "hunt" \
				and str(actor.get("work_source")) == "manual" and str(scheduler.call("owner_of", key)) == resident
		await process_frame
	game.call("set_simulation_paused", true)
	return false


func finish_order(prey: Dictionary, resident: String) -> bool:
	var scheduler: Object = game.get("scheduler")
	var key := "hunt:" + str(prey.id)
	game.call("set_simulation_paused", false)
	var limit := Time.get_ticks_msec() + 18000
	while Time.get_ticks_msec() < limit and str(scheduler.call("owner_of", key)) == resident:
		await process_frame
	game.call("set_simulation_paused", true)
	return str(scheduler.call("owner_of", key)).is_empty()


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(120)
	game.call("set_simulation_paused", true)
	game.set("_fauna_timer", -1000.0)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var resident := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", resident)
	var here: Vector2i = actor.call("world_tile")
	var stand: Vector2i = here
	var prey: Dictionary = {}
	var found := false
	for radius in range(0, 8):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var test := here + Vector2i(x, y)
				if int(game.call("tile_state", test)) == World.VISIBLE \
						and bool(game.call("is_tile_walkable", test)) \
						and (test == here or not is_instance_valid(game.call("_colonist_on_tile", test))) \
						and not fixture(test, false, false).is_empty() and not fixture(test, true, false).is_empty():
					prey = fixture(test, false)
					if not prey.is_empty():
						stand = test
						found = true
						break
			if found:
				break
		if found:
			break
	if not found:
		print("HUNT_STEP_SETUP terrain")
		finish()
		return
	actor.global_position = World.tile_center_world(stand)
	var fog: Object = game.get("fog")
	fog.call("refresh_visible")
	await screen_site(stand)
	await mouse(root.get_canvas_transform() * actor.global_position)
	if str(game.call("selected_colonist_id")) != resident:
		print("HUNT_STEP_SETUP selected")
		finish()
		return
	var ordered: bool = await issue(prey, actor, resident)
	if not ck(ordered and make_ecology_step(prey)):
		finish()
		return
	var finished: bool = await finish_order(prey, resident)
	if not ck(finished and int(game.call("ground_item_count", prey.end, Items.ID_FOOD_RAW_MEAT)) == 1 \
			and int(game.call("ground_item_count", prey.tile, Items.ID_FOOD_RAW_MEAT)) == 0 \
			and (game.call("fauna_lookup", prey.id) as Dictionary).is_empty()):
		finish()
		return
	var missed := fixture(actor.call("world_tile"), true)
	if missed.is_empty():
		print("HUNT_STEP_SETUP distant_fixture")
		finish()
		return
	var ordered_far: bool = await issue(missed, actor, resident)
	if not ordered_far or not make_ecology_step(missed):
		print("HUNT_STEP_SETUP distant_order")
		finish()
		return
	# With the actual animal still present, removing current visibility must
	# refuse the redirect. Restore real sight before running the actual order.
	var memory: Object = fog.get("state")
	memory.call("clear_visible")
	var scheduler: Object = game.get("scheduler")
	var still_present: bool = (game.call("fauna_info", missed.end) as Dictionary).get("id") == missed.id
	var hidden_refused: bool = int(game.call("tile_state", missed.end)) != World.VISIBLE \
		and not bool(game.call("_try_redirect_wild_hunt", actor, missed.id, actor.call("world_tile"), missed.tile))
	fog.call("refresh_visible")
	if not ck(still_present and hidden_refused and int(game.call("tile_state", missed.end)) == World.VISIBLE \
			and actor.get("work_tile") == missed.tile and str(scheduler.call("owner_of", "hunt:" + str(missed.id))) == resident):
		finish()
		return
	var redirected: bool = await witness_redirect(missed, actor, resident)
	var blocked_second: bool = redirected and not bool(game.call("_try_redirect_wild_hunt",
		actor, missed.id, actor.call("world_tile"), missed.tile))
	if not ck(redirected and blocked_second and int(game.call("ground_item_count", missed.end, Items.ID_FOOD_RAW_MEAT)) == 0 \
			and (game.call("fauna_info", missed.end) as Dictionary).get("id") == missed.id):
		finish()
		return
	finished = await finish_order(missed, resident)
	ck(finished and int(game.call("ground_item_count", missed.end, Items.ID_FOOD_RAW_MEAT)) == 1 \
		and int(game.call("ground_item_count", missed.tile, Items.ID_FOOD_RAW_MEAT)) == 0 \
		and (game.call("fauna_lookup", missed.id) as Dictionary).is_empty())
	finish()
