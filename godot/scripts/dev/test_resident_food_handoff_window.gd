extends SceneTree

## Controlled neighboring-food handoff through the actual resident context menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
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
	print("RESIDENT_FOOD_HANDOFF %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RESIDENT_FOOD_HANDOFF passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-resident-food-handoff.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-resident-food-handoff-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Food := preload("res://scripts/world/food_config.gd")

func open_resident(resident: Node2D) -> Array:
	hud.call("close_context_menu")
	game.call("debug_move_camera", resident.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * resident.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func select_card(id: String) -> bool:
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		return false
	await mouse(card.get_center())
	return str(game.call("selected_colonist_id")) == id


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-resident-food-handoff"]) \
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
	var sender_id := str(ids[0])
	var recipient_id := str(ids[1])
	var sender: Node2D = game.call("_colonist_by_id", sender_id)
	var recipient: Node2D = game.call("_colonist_by_id", recipient_id)
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var actor: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", actor)
		actor.call("stop")
		colony.call("set_food_value", str(resident), 65.0)
	if not bool(colony.call("add_cargo", sender_id, Food.MEAL_ITEM_ID, 2).get("ok", false)) \
			or not await select_card(sender_id):
		finish()
		return
	var home: Vector2i = sender.call("world_tile")
	var direction := Vector2i.ZERO
	for offset in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		if bool(game.call("is_tile_walkable", home + offset)) and bool(game.call("is_tile_walkable", home + offset * 2)) \
				and int(game.call("tile_state", home + offset * 2)) == World.VISIBLE:
			direction = offset
			break
	if direction == Vector2i.ZERO:
		finish()
		return
	game.call("debug_move_colonist_keep_work", 1, World.tile_center_world(home + direction * 2))
	var self_menu := await open_resident(sender)
	var distant := await open_resident(recipient)
	if not ck(row_index(self_menu, "give_food") < 0 and row_index(distant, "give_food") < 0,
			"neither giving to oneself nor giving to someone two physical squares away is possible"):
		finish()
		return
	game.call("debug_move_colonist_keep_work", 1, World.tile_center_world(home + direction))
	if not bool(colony.call("add_cargo", recipient_id, Food.FOOD_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	var wrong := await open_resident(recipient)
	colony.call("remove_cargo", recipient_id, 1)
	if not bool(colony.call("add_cargo", recipient_id, Food.MEAL_ITEM_ID, Items.CARRY_CAPACITY).get("ok", false)):
		finish()
		return
	var full := await open_resident(recipient)
	if not ck(row_index(wrong, "give_food") < 0 and row_index(full, "give_food") < 0 \
			and int(colony.call("carried_count", sender_id)) == 2,
			"an incompatible or full receiver never offers a handoff; donor keeps both meals"):
		finish()
		return
	colony.call("remove_cargo", recipient_id, Items.CARRY_CAPACITY - 1)
	var total_meals: int = colony.call("cargo_total", Food.MEAL_ITEM_ID)
	var a_id: String = colony.call("cargo_id_of", sender_id)
	var b_id: String = colony.call("cargo_id_of", recipient_id)
	var row := row_index(await open_resident(recipient), "give_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(int(colony.call("carried_count", sender_id)) == 1 and int(colony.call("carried_count", recipient_id)) == 2 \
			and int(colony.call("cargo_total", Food.MEAL_ITEM_ID)) == total_meals \
			and str(colony.call("cargo_id_of", sender_id)) == a_id and str(colony.call("cargo_id_of", recipient_id)) == b_id \
			and float(colony.call("food_value", recipient_id)) == 65.0 \
			and not bool(sender.get("has_work_target")) and not bool(recipient.get("has_work_target")),
			"real click transfers exactly one meal, preserves both identities, and neither eats nor assigns work"):
		finish()
		return
	row = row_index(await open_resident(recipient), "give_food")
	if row < 0 or not bool(colony.call("remove_cargo", sender_id, 1).get("ok", false)) \
			or not bool(colony.call("add_cargo", sender_id, Food.MEAL_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	var replacement: String = colony.call("cargo_id_of", sender_id)
	await click_row(row)
	if not ck(replacement != a_id and str(colony.call("cargo_id_of", sender_id)) == replacement \
			and int(colony.call("carried_count", sender_id)) == 1 and int(colony.call("carried_count", recipient_id)) == 2,
			"stale menu cannot give a same-type replacement stack with a different real identity"):
		finish()
		return
	if not await select_card(recipient_id):
		finish()
		return
	row = row_index(await open_resident(recipient), "eat_own_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for _frame in 900:
		if int(colony.call("carried_count", recipient_id)) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(colony.call("carried_count", recipient_id)) == 1 and int(colony.call("carried_count", sender_id)) == 1 \
		and float(colony.call("food_value", recipient_id)) > 80.0,
		"the receiver can then separately choose to eat from their own real cargo")
	finish()
