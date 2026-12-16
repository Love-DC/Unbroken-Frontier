extends SceneTree

## Controlled UI + scheduler fixture. No save files, claims or launcher state
## are needed. Run with --headless --path godot --script res://scripts/rules/test_crop_orders.gd
const Content := preload("res://scripts/rules/active_content.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Fog := preload("res://scripts/world/exploration_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const CROP := {"id": 7, "name": "Red flax", "color": "#ff6340", "weight": 0.25, "harvest": "crop.flax"}

var checks := 0
var failures := 0


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world: Node = load("res://scenes/game/colony_world.tscn").instantiate()
	# Direct instantiation has no current_scene for the pause menu to bind.
	world.get_node("PauseMenuController").free()
	world.autoload_save_if_exists = false
	world.new_game_jobs.clear()
	root.add_child(world)
	world.set_process(false)
	Content.swap({"plants": [CROP]})
	var streamer := world.get_node("ChunkStreamer")
	for frame in 500:
		await process_frame
		if world.chunk_active(Vector2i.ZERO) and streamer.pending_generation_count() == 0:
			break
	_check(world.chunk_active(Vector2i.ZERO), "test area loaded")
	if not failures:
		_test_orders(world)
	world.free()
	print("Crop orders: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func _test_orders(world: Node) -> void:
	# A known, visible patch with no edible alternative within sight.
	var home := Vector2i(14, 14)
	var plant := home + Vector2i.RIGHT
	var worker := world.get_node("Colonists/Colonist0")
	var id: String = worker.stable_id
	world.teleport_colonist(0, Fog.tile_center_world(home))
	world.teleport_colonist(1, Fog.tile_center_world(home + Vector2i.DOWN))
	var data: Object = world.chunk_data(Vector2i.ZERO)
	data.tiles.fill(Plants.TERRAIN_GRASS)
	data.plant_type.fill(Plants.NONE)
	world.debug_set_plant(plant, CROP.id, 15.75)
	world.debug_set_plant(home + Vector2i.UP, Plants.WILD, 16.0)
	world.fog.refresh_visible()
	world.set_work_priority(id, "foraging", 1)
	_check(world.mark_farm_rect(plant, plant, false) == 0, "berry growing zone ignores fibre")
	var hud := world.get_node("HUD")
	hud.toggle_roster()
	hud.press_roster_key(KEY_G, false)
	for corner in [home + Vector2i.UP, plant]:
		var event := InputEventMouseButton.new()
		event.position = world.get_canvas_transform() * Fog.tile_center_world(corner)
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = corner != plant
		world._unhandled_input(event)
	_check(world.work_settings.berry_marks.keys() == [plant], "drag marks crop but skips native wild plants")
	world.debug_set_food(id, 20.0)
	world._dispatch_food()
	_check(world.work_settings.emergency_foraging and not worker.has_work_target,
		"emergency picker ignores marked inedible crop")
	world.debug_set_food(id, 95.0)
	world._dispatch_pass()
	_check(worker.work_kind == "forage" and worker.work_tile == plant, "standing order dispatch")
	_check(Text.job_label(world.work_report()[0]).contains(CROP.name), "worker activity shows crop name")
	worker.simulate(1.1)
	_check(world.ground_item_count(plant, CROP.harvest) == 15 and world.plant_info(plant).biomass == 0.75,
		"worker creates requested stack and leaves fractional growth")
	_check(world.ground_item_count(plant, "food.berry") == 0, "no food generated")
