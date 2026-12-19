extends SceneTree

## Native Simplified Chinese HUD; visible seed stack changes physically without changing quantity.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("SEED_SOURCE_CARD %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SEED_SOURCE_CARD passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 3 else 1)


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


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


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


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-seed-source-card.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-seed-source-card-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plant := preload("res://scripts/world/plant_types.gd")
const SEED := "food.berry"
const ACTION := "fetch_seed_and_sow"
const CARD_REASON := "种子堆已变化，请重新打开农格菜单。"


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var source := here
	for shift in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3), Vector2i(2, 2)]:
		var p: Vector2i = here + shift
		if int(game.call("tile_state", p)) == World.VISIBLE and bool(game.call("is_tile_walkable", p)) \
				and not bool(game.call("has_ground_items", p)) \
				and bool(game.call("_plan_adjacent", here, p, 4, 1024).get("ok", false)):
			source = p
			break
	var plot := here
	for shift in [Vector2i(2, -1), Vector2i(-2, 1), Vector2i(-1, 2), Vector2i(1, -2), Vector2i(2, 2)]:
		var p: Vector2i = here + shift
		if p != source and bool(game.call("_plantable_farm_tile", p)) \
				and bool(game.call("_plan_adjacent", source, p, 4, 1024).get("ok", false)):
			plot = p
			break
	if source == here or plot == here or int(game.call("mark_farm_rect", plot, plot, false)) != 1 \
			or not bool(game.call("_add_ground_items", source, SEED, 1).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_sowing_paused", true)
	if not await choose_actor(actor, id):
		finish()
		return
	var rows := await open_site(plot)
	var row := row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var source_key: String = game.call("_ground_pickup_key", source)
	var plot_key: String = game.call("_sow_key", plot)
	var streamer: Object = game.get("_streamer")
	var initial: Dictionary = streamer.call("capture_ground_items_at", source, SEED)
	if not ck(str(scheduler.call("owner_of", source_key)) == id and str(scheduler.call("owner_of", plot_key)) == id
		and str(actor.get("work_kind")) == "sow_fetch" and int(game.call("ground_item_count", source, SEED)) == 1,
		"actual Chinese-window command acquires both live claims before touching the physical berry"):
		finish()
		return
	var removed: Dictionary = streamer.call("remove_ground_items_at", source, SEED, 1)
	var replaced: Dictionary = game.call("_add_ground_items", source, SEED, 1)
	var post: Dictionary = streamer.call("capture_ground_items_at", source, SEED)
	if not removed.get("ok", false) or not replaced.get("ok", false):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1000:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	hud.call("refresh_now")
	var card := hud.find_child("ColonistCard", true, false) as Label
	var live := false
	for data: Dictionary in game.call("work_report"):
		if str(data.get("id", "")) == id:
			live = str(data.get("reason", "")) == "named_seed_source_changed"
			break
	if not ck(initial.get("stacks") != post.get("stacks") and live and card != null and card.is_visible_in_tree()
		and card.text.contains(CARD_REASON) and not card.text.contains("Seed order unavailable")
		and not card.text.contains("named_seed_source_changed") and not card.text.contains("%d,%d" % [source.x, source.y]),
		"the actual rendered selected resident card presents the precise simplified Chinese recovery guidance without IDs or coordinates"):
		finish()
		return
	ck(not bool(actor.get("has_work_target")) and str(scheduler.call("owner_of", source_key)).is_empty()
		and str(scheduler.call("owner_of", plot_key)).is_empty() and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and int(game.call("ground_item_count", source, SEED)) == 1
		and int(game.call("plant_cell_anywhere", plot).get("species", -1)) == Plant.NONE,
		"the replacement berry remains on the ground, the plot is not sown and both reservations clear")
	finish()
