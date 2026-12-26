extends SceneTree

## Read-only age observations and actual native mouse orders. No modified fauna,
## effective time multiplier, actor teleport, fresh inventory or work settings.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Fauna := preload("res://scripts/world/fauna_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const END_WORLD := 86.0
var game: Node
var hud: Node
var young_max := 0
var adult_max := 0
var adult_first := 0
var offer_first := 0
var attempted := 0
var issued := 0
var worked := 0
var landed := 0
var moved_prey := 0
var scout_dir := 0
var scout_reached := 0
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for i in n:
		await process_frame


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true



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


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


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



func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-natural-wildlife.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-natural-wildlife-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func fail() -> void:
	print("UF_NATURAL_WILDLIFE refused_stage=%d" % stage)
	quit(1)


func world_now() -> float:
	return float(game.call("simulation_time"))


func observed_hunt(origin: Vector2i) -> Dictionary:
	var fog: Object = game.get("fog")
	var adults: Array = []
	var young := 0
	for key in fog.state.visible_keys():
		var tile := World.tile_from_key(key)
		var detail: Dictionary = game.call("fauna_info", tile)
		if not bool(detail.get("present", false)) or int(detail.get("species", 0)) != Fauna.HERBIVORE:
			continue
		if bool(detail.get("mature", false)):
			adults.append({"tile": tile, "animal": str(detail.id),
				"distance": origin.distance_squared_to(tile)})
		else:
			young += 1
	young_max = maxi(young_max, young)
	adult_max = maxi(adult_max, adults.size())
	if not adults.is_empty() and adult_first == 0:
		adult_first = roundi(world_now() * 1000.0)
	adults.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
	for i in mini(adults.size(), 8):
		var prey: Dictionary = adults[i]
		var offer: Dictionary = game.call("_wild_hunt_offer", prey.tile)
		if not offer.is_empty() and offer.get("animal", "") == prey.animal:
			if offer_first == 0:
				offer_first = roundi(world_now() * 1000.0)
			return prey
	return {}


func try_scout(origin: Vector2i) -> Vector2i:
	var directions := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
	for d in directions.size():
		for step in [5, 4, 3]:
			var at: Vector2i = origin + directions[d] * step
			if int(game.call("tile_state", at)) != World.VISIBLE:
				continue
			var plan: Dictionary = game.call("_plan_direct", origin, at, 2000)
			if not bool(plan.get("ok", false)):
				continue
			var spot := await screen_site(at)
			var target: Dictionary = game.call("world_hit_at_screen", spot)
			if target.get("tile") != at or target.get("kind") != "tile" or not bool(target.get("walkable", false)):
				continue
			var actions: Dictionary = game.call("context_actions_at_screen", spot)
			if not (actions.get("actions", []) as Array).is_empty():
				continue
			await mouse(spot, MOUSE_BUTTON_RIGHT)
			scout_dir = d + 1
			return at
	return origin


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		fail()
		return
	await frames(22)
	stage = 1
	if not await click_node("ColoniesButton", current_scene):
		fail()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		fail()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("colony_object"):
			break
		await process_frame
	game = current_scene
	stage = 2
	if not is_instance_valid(game) or not game.has_method("fauna_info") \
			or bool(game.call("load_failed")) or float(game.get("simulation_scale")) != 1.0:
		fail()
		return
	hud = game.get_node("HUD")
	await frames(70)
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var ids: Array = game.call("colonist_ids")
	if ids.is_empty():
		fail()
		return
	var resident := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", resident)
	var origin: Vector2i = actor.call("world_tile")
	await screen_site(origin)
	await mouse(root.get_canvas_transform() * actor.global_position)
	stage = 3
	if str(game.call("selected_colonist_id")) != resident:
		fail()
		return
	observed_hunt(origin)
	var button: Rect2 = hud.call("time_control_button_rect", "3x")
	if not button.has_area():
		fail()
		return
	await mouse(button.get_center())
	if float(game.call("player_simulation_speed")) != 3.0:
		fail()
		return
	var start_ms := Time.get_ticks_msec()
	var scout_at := origin
	var tried_scout := false
	var scheduler: Object = game.get("scheduler")
	while world_now() < END_WORLD and Time.get_ticks_msec() - start_ms < 65000:
		var here: Vector2i = actor.call("world_tile")
		if scout_dir != 0 and here == scout_at:
			scout_reached = 1
		var prey := observed_hunt(here)
		if not prey.is_empty() and attempted < 2:
			attempted += 1
			var tile: Vector2i = prey.tile
			var animal := str(prey.animal)
			var raw_before := int(game.call("ground_item_count", tile, Items.ID_FOOD_RAW_MEAT))
			await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
			var row := row_index(hud.call("context_menu_actions"), "hunt_wildlife")
			if row >= 0:
				await click_row(row)
				if str(scheduler.call("owner_of", "hunt:" + animal)) == resident:
					issued += 1
					var limit := minf(END_WORLD, world_now() + 12.0)
					while world_now() < limit and Time.get_ticks_msec() - start_ms < 65000:
						if bool(actor.call("is_working")) and str(actor.get("work_kind")) == "hunt":
							worked = 1
						var live: Dictionary = game.call("fauna_lookup", animal)
						if live.is_empty() and int(game.call("ground_item_count", tile, Items.ID_FOOD_RAW_MEAT)) == raw_before + 1:
							landed = 1
							break
						var live_pos: Array = live.get("pos", [])
						if live_pos.size() == 2 and Vector2i(int(live_pos[0]), int(live_pos[1])) != tile:
							moved_prey = 1
						if str(scheduler.call("owner_of", "hunt:" + animal)).is_empty():
							break
						await process_frame
			hud.call("close_context_menu")
			if landed:
				break
		if not tried_scout and world_now() >= 20.0 and offer_first == 0:
			tried_scout = true
			scout_at = await try_scout(here)
		await frames(8)
	if young_max + adult_max <= 0:
		stage = 4
		fail()
		return
	print("UF_NATURAL_WILDLIFE end_world_ms=%d young_max=%d adult_max=%d adult_first_ms=%d offer_first_ms=%d attempts=%d issued=%d worked=%d moved=%d landed=%d scout=%d reached=%d" % [
		roundi(world_now() * 1000.0), young_max, adult_max, adult_first, offer_first,
		attempted, issued, worked, moved_prey, landed, scout_dir, scout_reached,
	])
	quit(0)
