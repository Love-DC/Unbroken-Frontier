extends SceneTree

const Clock := preload("res://scripts/world/simulation_clock.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Types := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	_run.call_deferred()


func _finish() -> void:
	print("UF_POWERED_LAMP passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func _capture() -> Image:
	for _frame in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _position(tile: Vector2i) -> Vector2i:
	return Vector2i(root.get_canvas_transform() * World.tile_center_world(tile))


func _brightness(pixel: Color) -> float:
	return pixel.r + pixel.g + pixel.b


func _run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-powered-lamp-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(900, 600)
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		_finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _frame in 100:
		await process_frame
	var hud := game.get_node("HUD")
	hud.call("dismiss_guide")
	hud.set_process(false)
	game.call("debug_set_camera_zoom", 3.0)
	var colony: Object = game.call("colony_object")
	var actor: Node = game.call("_colonist_by_id", str((game.call("_living_ids") as Array)[0]))
	var here: Vector2i = actor.call("world_tile")
	var spot: Vector2i = here
	var study: Dictionary = colony.call("can_place", Types.TYPE_COPPER_WORK_LAMP, here)
	colony.call("add_research_seconds", "deep_drilling", 10000.0)
	colony.call("add_research_seconds", "ground_penetrating_scanner", 10000.0)
	for y in range(-4, 5):
		for x in range(-4, 5):
			var tile := here + Vector2i(x, y)
			if maxi(absi(x), absi(y)) < 2 or int(game.call("tile_state", tile + Vector2i.RIGHT)) != World.VISIBLE \
					or not bool(game.call("is_tile_walkable", tile + Vector2i.RIGHT)) \
					or not bool((colony.call("can_place", Types.TYPE_COPPER_WORK_LAMP, tile) as Dictionary).get("ok", false)) \
					or not bool((colony.call("can_place", Types.TYPE_BASIC_GENERATOR, tile + Vector2i(-2, 0)) as Dictionary).get("ok", false)):
				continue
			spot = tile
			break
		if spot != here:
			break
	if spot == here:
		_finish()
		return
	var gen: Dictionary = colony.call("place_building", Types.TYPE_BASIC_GENERATOR, spot + Vector2i(-2, 0))
	var plan: Dictionary = colony.call("place_blueprint", Types.TYPE_COPPER_WORK_LAMP, spot)
	if not gen.get("ok", false) or not plan.get("ok", false):
		_finish()
		return
	var lamp := str(plan.id)
	var generator := str(gen.id)
	var plank: Dictionary = colony.call("deliver_material", lamp, Items.ID_WOOD_PLANK, 1)
	var copper: Dictionary = colony.call("deliver_material", lamp, Items.ID_COPPER_INGOT, 1)
	var built: Dictionary = colony.call("advance_construction", lamp, 10.0)
	if not bool(study.get("ok", false)) and str(study.get("error", "")).contains("ground_penetrating_scanner") \
			and int(plank.get("accepted", 0)) == 1 and int(copper.get("accepted", 0)) == 1 \
			and bool(built.get("completed", false)) and bool(game.call("_industrial_powered", lamp)):
		passed += 1
	var observer := spot + Vector2i.RIGHT
	var hidden := spot + Vector2i.UP
	var fog: Object = game.get("fog")
	for index in range(int(game.call("get_colonist_count"))):
		game.call("teleport_colonist", index, World.tile_center_world(observer))
	fog.call("set_circle_radius", 1)
	fog.call("refresh_visible")
	game.call("debug_move_camera", World.tile_center_world(spot))
	game.set_process(false)
	var clock: Object = game.get("simulation_clock")
	var cycle: float = Clock.SECONDS_PER_COLONY_DAY
	clock.call("restore_time", cycle * 0.62)
	colony.call("set_industrial_power_disabled", generator, true)
	var night_off := await _capture()
	var on_pos := _position(spot)
	var hidden_pos := _position(hidden)
	colony.call("set_industrial_power_disabled", generator, false)
	var night_on := await _capture()
	if night_off.get_size() != night_on.get_size() or not Rect2i(Vector2i.ZERO, night_on.get_size()).has_point(on_pos) \
			or not Rect2i(Vector2i.ZERO, night_on.get_size()).has_point(hidden_pos):
		_finish()
		return
	var dark := night_off.get_pixelv(on_pos)
	var bright := night_on.get_pixelv(on_pos)
	var initial_mask_ok: bool = int(game.call("tile_state", spot)) == World.VISIBLE and int(game.call("tile_state", hidden)) != World.VISIBLE \
		and _brightness(bright) - _brightness(dark) > 0.05 \
		and night_on.get_pixelv(hidden_pos) == night_off.get_pixelv(hidden_pos)
	# Let the real fog refresh observe that neighbor, then pan. The cached
	# commands must follow the world rather than holding a previous mask.
	fog.call("set_circle_radius", 2)
	fog.call("refresh_visible")
	game.call("debug_move_camera", World.tile_center_world(spot + Vector2i(2, 1)))
	var panned_on := await _capture()
	var shown_pos := _position(hidden)
	colony.call("set_industrial_power_disabled", generator, true)
	var panned_off := await _capture()
	if initial_mask_ok and shown_pos != hidden_pos and int(game.call("tile_state", hidden)) == World.VISIBLE \
			and Rect2i(Vector2i.ZERO, panned_on.get_size()).has_point(shown_pos) \
			and _brightness(panned_on.get_pixelv(shown_pos)) - _brightness(panned_off.get_pixelv(shown_pos)) > 0.025:
		passed += 1
	fog.call("set_circle_radius", 1)
	fog.call("refresh_visible")
	game.call("debug_move_camera", World.tile_center_world(spot))
	colony.call("set_industrial_power_disabled", generator, false)
	clock.call("restore_time", cycle * 0.12)
	var noon_on := await _capture()
	colony.call("set_industrial_power_disabled", generator, true)
	var noon_off := await _capture()
	if noon_on.get_pixelv(on_pos) == noon_off.get_pixelv(on_pos):
		passed += 1
	clock.call("restore_time", cycle * 0.62)
	colony.call("set_industrial_power_disabled", generator, false)
	await _capture()
	var removed := bool(colony.call("remove_building", lamp))
	var removed_image := await _capture()
	# Lamp art disappears on demolition; compare off/on power after removal,
	# not against the old unpowered sprite.
	colony.call("set_industrial_power_disabled", generator, true)
	var removed_off := await _capture()
	if removed and removed_image.get_pixelv(on_pos) == removed_off.get_pixelv(on_pos) \
			and removed_image.get_pixelv(hidden_pos) == night_off.get_pixelv(hidden_pos):
		passed += 1
	_finish()
