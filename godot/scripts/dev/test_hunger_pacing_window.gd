extends SceneTree

## Native Windows menu → clean default colony → short wall-clock measurement.
## The contrast changes only the diagnostic food-delta multiplier.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Tiles := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const MODES := {"default-1x": [1.0, 1.0], "default-3x": [1.0, 3.0],
	"contrast-1x": [8.0, 1.0], "contrast-3x": [8.0, 3.0],
	"first-meal-candidate-1x": [24.0, 1.0]}
const SAMPLE_MS := 8000
var game: Node
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-hunger-pacing.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-hunger-pacing-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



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




## The hypothesis starts after an actual order via the existing GUI. Camera
## placement only makes the natural target clickable; it never moves actors.
func order_first_log_job(hud: Node, resident: String) -> bool:
	var actors := game.get_node("Colonists")
	var actor: Node2D
	for node in actors.get_children():
		if str(node.get("stable_id")) == resident:
			actor = node as Node2D
			break
	if actor == null:
		return false
	var card: Rect2 = hud.call("colonist_strip_button_rect", resident)
	if not card.has_area():
		return false
	await mouse(card.get_center())
	var selected: Array = game.call("selected_colonist_ids")
	if selected.size() != 1 or str(selected[0]) != resident:
		return false
	var here: Vector2i = actor.call("world_tile")
	var trees: Array = game.call("debug_active_tree_tiles")
	for tile_value in trees:
		var tile: Vector2i = tile_value
		if here.distance_squared_to(tile) > 81 or (game.call("_single_timber_priority_offer", tile) as Dictionary).is_empty():
			continue
		var path: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
		if not bool(path.get("ok", false)):
			continue
		var world := Tiles.tile_center_world(tile)
		game.call("debug_move_camera", world)
		for i in 5:
			await process_frame
		var view := root.get_visible_rect()
		var pos := root.get_canvas_transform() * world
		var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
		var center: Vector2 = game.call("camera_position")
		var zoom: float = game.call("camera_zoom")
		game.call("debug_move_camera", center + (pos - aim) / zoom)
		for i in 5:
			await process_frame
		pos = root.get_canvas_transform() * world
		var hit: Dictionary = game.call("world_hit_at_screen", pos)
		if hit.get("kind") != "tree" or hit.get("tile") != tile:
			continue
		await mouse(pos, MOUSE_BUTTON_RIGHT)
		var actions: Array = hud.call("context_menu_actions")
		for i in actions.size():
			if str(actions[i].get("id", "")) != "chop_tree":
				continue
			var row: Rect2 = hud.call("context_menu_row_rect", i)
			if not row.has_area():
				return false
			await mouse(row.get_center())
			return str(actor.get("work_source")) == "manual" \
				and str(actor.get("work_kind")) == "chop" and actor.get("work_tile") == tile
		return false
	return false


func refuse() -> void:
	print("UF_HUNGER_PACING denied_stage=%d" % stage)
	quit(1)


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if not OS.is_debug_build() or not exact_window() or DirAccess.dir_exists_absolute("user://saves") \
			or args.size() != 1 or not MODES.has(args[0]):
		quit(2)
		return
	var mode := str(args[0])
	var settings: Array = MODES[mode]
	if change_scene_to_file(MENU) != OK:
		refuse()
		return
	for i in 25:
		await process_frame
	stage = 1
	if not await click_node("ColoniesButton", current_scene):
		refuse()
		return
	for i in 8:
		await process_frame
	if not await click_node("CreateColony", current_scene):
		refuse()
		return
	stage = 2
	for i in 240:
		if current_scene != null and current_scene.has_method("colony_object"):
			break
		await process_frame
	game = current_scene
	if not is_instance_valid(game) or not game.has_method("food_state") or bool(game.call("load_failed")):
		refuse()
		return
	for i in 60:
		await process_frame
	var colony: Object = game.call("colony_object")
	var hud: Node = game.get_node("HUD")
	var ids: Array = game.call("colonist_ids")
	# Production start deliberately has no fixtures, priorities or item injection.
	stage = 3
	if colony == null or ids.size() != 2 or float(game.get("simulation_scale")) != 1.0 \
			or float(game.get("_hunger_pacing_probe_scale")) != 1.0 \
			or not (game.call("building_ids") as Array).is_empty():
		refuse()
		return
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	for i in 8:
		await process_frame
	if settings[1] == 3.0:
		var button: Rect2 = hud.call("time_control_button_rect", "3x")
		if not button.has_area():
			refuse()
			return
		await mouse(button.get_center())
	if float(game.call("player_simulation_speed")) != float(settings[1]):
		refuse()
		return
	var stored := 0
	var carried := 0
	for item: String in Food.pantry_order():
		stored += int(colony.call("storage_total_all", item))
		carried += int(colony.call("cargo_total", item))
	var stream: Object = game.get("_streamer")
	var visible_loose: Array = stream.call("active_ground_stacks", 64, Callable(game, "_accept_food_stack"))
	var loose := 0
	for entry: Dictionary in visible_loose:
		loose += int(entry.get("count", 0))
	var visible_ripe := 0
	var fog: Object = game.get("fog")
	for key in fog.state.visible_keys():
		var tile := Tiles.tile_from_key(key)
		var info: Dictionary = game.call("_forage_info", tile)
		if bool(info.get("mature", false)) and float(info.get("biomass", 0.0)) >= 1.0:
			visible_ripe += 1
	if mode == "first-meal-candidate-1x":
		stage = 6
		if not await order_first_log_job(hud, str(ids[0])):
			refuse()
			return
		print("UF_HUNGER_PACING candidate_named_work=1")
	stage = 4
	# Nothing is written to this isolated slot. No existing save can inherit it.
	game.set("_hunger_pacing_probe_scale", settings[0])
	var sample_start := Time.get_ticks_msec()
	var sim_start := float(game.call("simulation_time"))
	var before_a := float(colony.call("food_value", str(ids[0])))
	var before_b := float(colony.call("food_value", str(ids[1])))
	while Time.get_ticks_msec() - sample_start < SAMPLE_MS:
		await process_frame
	var elapsed := float(Time.get_ticks_msec() - sample_start) / 1000.0
	var sim_elapsed := float(game.call("simulation_time")) - sim_start
	var fa := float(colony.call("food_value", str(ids[0])))
	var fb := float(colony.call("food_value", str(ids[1])))
	var delta_a := before_a - fa
	var delta_b := before_b - fb
	stage = 5
	if elapsed < 8.0 or sim_elapsed < 1.0 or delta_a <= 0.0 or absf(delta_a - delta_b) > 0.00001 \
			or before_a < 95.0 or before_b < 95.0 or fa <= Food.SEEK_THRESHOLD:
		refuse()
		return
	var per_sim_hour := delta_a * 3600.0 / sim_elapsed
	if absf(per_sim_hour - 12.5 * float(settings[0])) > 0.05:
		refuse()
		return
	var projected := (Food.INITIAL_FOOD - Food.SEEK_THRESHOLD) / (per_sim_hour / 3600.0 * float(settings[1]))
	print("UF_HUNGER_PACING mode=%s wall_ms=%d sim_ms=%d drain_hour_x100=%d projected_nominal_s=%d stored=%d carried=%d loose=%d visible_ripe=%d" % [
		mode, roundi(elapsed * 1000.0), roundi(sim_elapsed * 1000.0), roundi(per_sim_hour * 100.0),
		roundi(projected), stored, carried, loose, visible_ripe,
	])
	if mode == "first-meal-candidate-1x":
		var projected_wall := (before_a - Food.SEEK_THRESHOLD) / (delta_a / elapsed)
		print("UF_HUNGER_PACING candidate_sample_wall_ms=%d wall_projection_s=%d projection_in_target=%d observed_threshold=0" % [
			roundi(elapsed * 1000.0), roundi(projected_wall), int(projected_wall >= 600.0 and projected_wall <= 1200.0)])
	quit(0)
