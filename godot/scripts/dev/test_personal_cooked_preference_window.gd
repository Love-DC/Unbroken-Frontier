extends SceneTree

## Native resident menu with a controlled, isolated existing-food choice.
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
	print("PERSONAL_COOKED_PREFERENCE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PERSONAL_COOKED_PREFERENCE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-personal-cooked-preference.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-personal-cooked-preference-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Food := preload("res://scripts/world/food_config.gd")

func open_resident(actor: Node2D) -> Array:
	hud.call("close_context_menu")
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func carried_berry_count(colony: Object, resident: String) -> int:
	var cargo: Dictionary = colony.call("cargo_of", resident)
	return int(cargo.get("count", 0)) if cargo.get("item_type_id", "") == Food.FOOD_ITEM_ID else 0


func await_condition(predicate: Callable) -> bool:
	game.call("set_simulation_paused", false)
	var found := false
	for _frame in 900:
		if bool(predicate.call()):
			found = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return found


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-personal-cooked-preference"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var second_id := str(ids[1])
	var first: Node2D = game.call("_colonist_by_id", first_id)
	var second: Node2D = game.call("_colonist_by_id", second_id)
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var work: Object = game.get("work_settings")
	for resident in ids:
		var id := str(resident)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		var actor: Node2D = game.call("_colonist_by_id", id)
		game.call("_release_auto", actor)
		actor.call("stop")
		if not bool(colony.call("add_cargo", id, Food.FOOD_ITEM_ID, 2).get("ok", false)):
			finish()
			return
		colony.call("set_food_value", id, 70.0)
	var here: Vector2i = first.call("world_tile")
	var other_tile: Vector2i = second.call("world_tile")
	var meal := Vector2i(999, 999)
	for offset in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		var tile: Vector2i = here + offset
		if tile == other_tile or bool(game.call("has_ground_items", tile)) \
				or int(game.call("tile_state", tile)) != World.VISIBLE \
				or not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
			continue
		if bool(game.call("debug_add_ground_items", tile, Food.MEAL_ITEM_ID, 1).get("ok", false)):
			meal = tile
			break
	if meal == Vector2i(999, 999):
		finish()
		return
	var card: Rect2 = hud.call("colonist_strip_button_rect", first_id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var rows := await open_resident(first)
	var row := row_index(rows, "cooked_meal_preference")
	if row < 0:
		finish()
		return
	var own_food_offered := row_index(rows, "eat_own_food") >= 0
	await click_row(row)
	rows = await open_resident(first)
	if not ck((work.get("cooked_meal_preferences") as Dictionary).keys() == [first_id] \
			and own_food_offered and row_index(rows, "eat_own_food") >= 0,
			"real click changes only the named resident and explicit carried-food action stays available"):
		finish()
		return
	await key(KEY_ESCAPE)
	var hunger := Food.SEEK_THRESHOLD - 2.0
	colony.call("set_food_value", first_id, hunger)
	colony.call("set_food_value", second_id, hunger)
	game.call("_dispatch_food")
	var tickets: Dictionary = game.get("_food_targets")
	var a: Dictionary = tickets.get(first_id, {})
	var b: Dictionary = tickets.get(second_id, {})
	if not ck(a.get("food_item") == Food.MEAL_ITEM_ID and a.get("tile") == meal \
			and b.get("food_item") == Food.FOOD_ITEM_ID and bool(b.get("carried", false)),
			"first resident seeks available cooked meal, second keeps ordinary carried-berry decision"):
		finish()
		return
	var fed := await await_condition(func():
		return float(colony.call("food_value", first_id)) > hunger + 15.0 \
			and float(colony.call("food_value", second_id)) > hunger + 15.0)
	if not ck(fed and carried_berry_count(colony, first_id) == 2 and carried_berry_count(colony, second_id) == 1 \
			and int(game.call("ground_item_count", meal, Food.MEAL_ITEM_ID)) == 0,
			"real cooked meal and one real berry are eaten by the two separate residents"):
		finish()
		return
	colony.call("set_food_value", first_id, hunger)
	game.call("_dispatch_food")
	var fallback := await await_condition(func(): return carried_berry_count(colony, first_id) == 1)
	if not ck(fallback and float(colony.call("food_value", first_id)) > hunger + 15.0,
			"when the cooked meal is gone the opted-in resident actually eats an ordinary carried berry"):
		finish()
		return
	if not bool(game.call("debug_add_ground_items", meal, Food.MEAL_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	colony.call("set_food_value", first_id, 0.0)
	game.call("_dispatch_food")
	var starvation_targets: Dictionary = game.get("_food_targets")
	var starvation: Dictionary = starvation_targets.get(first_id, {})
	if not ck(bool(starvation.get("carried", false)) and starvation.get("food_item") == Food.FOOD_ITEM_ID \
			and int(game.call("ground_item_count", meal, Food.MEAL_ITEM_ID)) == 1,
			"at an empty food bar ordinary immediate survival overrides the preference"):
		finish()
		return
	var record: Dictionary = work.call("serialize")
	var restored := Settings.new()
	var new_ok: bool = restored.deserialize(record) and restored.cooked_meal_preferences.keys() == [first_id]
	var prior: Dictionary = record.duplicate(true)
	prior.erase("prefer_cooked_meals")
	var old := Settings.new()
	var old_ok: bool = old.deserialize(prior) and old.cooked_meal_preferences.is_empty()
	rows = await open_resident(first)
	row = row_index(rows, "cooked_meal_preference")
	if row < 0:
		finish()
		return
	await click_row(row)
	var still_dispatched: Dictionary = game.get("_food_targets")
	ck(new_ok and old_ok and (work.get("cooked_meal_preferences") as Dictionary).is_empty() \
		and still_dispatched.get(first_id, {}) == starvation,
		"save loading keeps the per-ID option with a default for old saves; restoring ordinary selection does not cancel current eating")
	finish()
