extends SceneTree

## Official new colony, natural visible bush, cancel before arriving through real menus.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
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
	print("MANUAL_BERRY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CANCEL_PERSONAL_BERRY passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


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


func count(tile: Vector2i, item: String) -> int:
	return int(game.call("ground_item_count", tile, item))


func find_source(actor: Object, other: Object) -> Vector2i:
	var fog: Object = game.get("fog")
	var here: Vector2i = actor.call("world_tile")
	for key_v in fog.state.visible_keys():
		var tile := World.tile_from_key(key_v)
		var info: Dictionary = game.call("_forage_info", tile)
		if not bool(info.get("mature", false)) or float(info.get("biomass", 0.0)) < 1.0:
			continue
		var plan: Dictionary = game.call("_plan_adjacent", other.call("world_tile"), tile, 4, 2000)
		if bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)) \
				and bool(plan.get("ok", false)) and (plan.get("path", []) as Array).size() >= 3:
			return tile
	return Vector2i(32767, 32767)



func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT) -> void:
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
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_bush(tile: Vector2i) -> Array:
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cancel-personal-berry.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-cancel-personal-berry-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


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
	if not ck(await click_node("CreateColony", current_scene), "formal menu starts a fresh colony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() < 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var actor := game.call("_colonist_by_id", id) as Node2D
	var other := game.call("_colonist_by_id", other_id) as Node2D
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	var scheduler: Object = game.get("scheduler")
	var target := find_source(actor, other)
	if not ck(target.x != 32767 and await choose_actor(other, other_id), "visible reachable natural ripe bush and visible second resident"):
		finish()
		return
	var key := str(game.call("_berry_key", target))
	var initial := count(target, Food.FOOD_ITEM_ID)
	var biom_initial: float = float((game.call("plant_info", target) as Dictionary).get("biomass", -1.0))
	var cargo: Dictionary = (colony.call("cargo_of", other_id) as Dictionary).duplicate(true)
	var rows := await open_bush(target)
	var shared := row_index(rows, "mark_berry_harvest")
	var action := row_index(rows, "priority_berry_harvest")
	if shared < 0 or action < 0:
		finish()
		return
	await click_row(shared)
	var old_marks: Dictionary = (settings.get("berry_marks") as Dictionary).duplicate(true)
	var old_farms: Dictionary = (settings.get("farm_marks") as Dictionary).duplicate(true)
	var old_work: Array = [settings.call("profile_of", other_id), game.call("get_work_priority", other_id, "foraging")]
	var primed := old_marks.has(target) and str(scheduler.call("owner_of", key)).is_empty()
	rows = await open_bush(target)
	action = row_index(rows, "priority_berry_harvest")
	if action < 0:
		finish()
		return
	await click_row(action)
	var away: Vector2i = other.call("world_tile")
	var reachable_goal: Vector2i = other.get("path_goal_tile")
	if not ck(primed and str(other.get("work_kind")) == "forage" and str(other.get("work_source")) == "manual" \
		and bool(other.get("has_move_target")) and str(scheduler.call("owner_of", key)) == other_id \
		and away != reachable_goal and count(target, Food.FOOD_ITEM_ID) == initial,
		"real named harvest approaches a natural ripe bush already on the shared work board"):
		finish()
		return
	var crop_mode := OS.get_cmdline_user_args().has("--uf-cancel-harvest-at-crop")
	var cancel_action := "cancel_personal_berry_harvest"
	if crop_mode:
		rows = await open_bush(target)
		cancel_action = "cancel_personal_berry_harvest_at_crop"
	else:
		rows = await open_resident(other)
	var cancel_row := row_index(rows, cancel_action)
	if not ck(cancel_row >= 0 and str(rows[cancel_row].get("label", "")) == "取消这次采收",
		"the visible target offers the exact selected resident’s one-off cancellation"):
		finish()
		return
	await click_row(cancel_row)
	var now_marked: bool = settings.get("berry_marks") == old_marks and settings.get("farm_marks") == old_farms
	var new_work: Array = [settings.call("profile_of", other_id), game.call("get_work_priority", other_id, "foraging")]
	var authoritatively_canceled: bool = not bool(other.get("has_work_target")) and not bool(other.get("has_move_target")) \
		and str(scheduler.call("owner_of", key)).is_empty() \
		and not (game.get("_manual_claims") as Dictionary).has(other_id)
	var stock_unchanged: bool = (colony.call("cargo_of", other_id) as Dictionary) == cargo \
		and count(target, Food.FOOD_ITEM_ID) == initial \
		and is_equal_approx(float((game.call("plant_info", target) as Dictionary).get("biomass", -1.0)), biom_initial)
	ck(authoritatively_canceled and now_marked and stock_unchanged and old_work == new_work \
		and other.call("world_tile") == away and str(game.call("selected_colonist_id")) == other_id,
		"cancel releases only that claim before arrival without changing the shared mark, item or resident")
	print("UF_CANCEL_PERSONAL_BERRY_WITNESS native=%d mark=%d items=%d" % [
		int(authoritatively_canceled), int(now_marked), int(stock_unchanged)])
	finish()


func open_resident(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")
