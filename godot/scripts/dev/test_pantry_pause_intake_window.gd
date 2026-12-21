extends SceneTree

## Controlled food-storage fixture; menu actions use actual mouse input.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const ColonyState := preload("res://scripts/world/colony_state.gd")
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
	print("PANTRY_PAUSE_INTAKE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PANTRY_PAUSE_INTAKE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-pantry-pause-intake.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-pantry-pause-intake-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func build_fixture(origin: Vector2i, colony: Object, offsets: Array, type_id: String) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", type_id)
	if not bool(chosen.get("ok", false)):
		return {}
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if not bool(placed.get("ok", false)):
			continue
		var site := str(placed.get("id", ""))
		var ledger: Dictionary = game.call("building_bill", site)
		for item in ledger:
			colony.call("deliver_material", site, item, int(ledger[item]))
		colony.call("advance_construction", site, 1000.0)
		if not bool(game.call("is_building_complete", site)):
			return {}
		return {"site": site, "tile": tile}
	return {}

const MEAL := "food.meal"
const BERRY := "food.berry"
const FOCUSED_BERRY := "--uf-focused-carried-berry"
const FOCUSED_FEEDBACK := "--uf-focused-carried-berry-feedback"

func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var feedback := FOCUSED_FEEDBACK in OS.get_cmdline_user_args()
	if feedback:
		TranslationServer.set_locale("zh_CN")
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
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var target := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(4, -1), Vector2i(-3, 0)], Buildings.TYPE_WOOD_FOOD_BIN)
	var alternate := build_fixture(here, colony, [Vector2i(-3, 2), Vector2i(-3, -1), Vector2i(0, 4)], Buildings.TYPE_WOOD_FOOD_BIN)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if target.is_empty() or alternate.is_empty():
		finish()
		return
	var pantry := str(target.site)
	var other := str(alternate.site)
	var focused := feedback or FOCUSED_BERRY in OS.get_cmdline_user_args()
	var held_item := BERRY if focused else MEAL
	if not bool(colony.call("add_storage", pantry, MEAL, 2).get("ok", false)) \
			or not bool(colony.call("add_storage", other, MEAL, 1).get("ok", false)) \
			or not bool(colony.call("add_cargo", id, held_item, 1).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
	if not await choose_actor(actor, id):
		finish()
		return
	if focused:
		await prove_carried_berry(colony, actor, id, target, other, feedback)
		return
	var rows: Array = await open_site(target.tile)
	var row := row_index(rows, "store_carried_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	var carried: Dictionary = colony.call("cargo_of", id)
	if not ck(actor.get("work_building_id") == pantry and actor.get("work_source") == "manual"
		and int(carried.get("count", 0)) == 1 and int(colony.call("storage_total", pantry, MEAL)) == 2,
		"actual mouse queues a held meal for delivery"):
		finish()
		return
	rows = await open_site(target.tile)
	row = row_index(rows, "pantry_pause_intake")
	if row < 0:
		finish()
		return
	await click_row(row)
	var cold := ColonyState.new()
	if not ck(bool(colony.call("pantry_intake_paused", pantry))
		and not bool(game.call("_automatic_storage_allows", pantry, MEAL))
		and bool(game.call("_automatic_storage_allows", other, MEAL))
		and cold.deserialize(colony.call("serialize")) and cold.pantry_intake_paused(pantry)
		and not cold.pantry_intake_paused(other) and int(cold.storage_total(pantry, MEAL)) == 2,
		"pause affects only this pantry, persisted policy and food ledger"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(not bool(actor.get("has_work_target")) and colony.call("cargo_of", id) == carried
		and int(colony.call("storage_total", pantry, MEAL)) == 2,
		"already-assigned deposit rechecks the pause and the exact meal stays with its carrier"):
		finish()
		return
	if not bool(colony.call("set_food_value", id, 50.0)):
		finish()
		return
	rows = await open_site(target.tile)
	row = row_index(rows, "eat_from_pantry")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(colony.call("storage_total", pantry, MEAL)) == 1 and float(colony.call("food_value", id)) > 50.0
		and colony.call("cargo_of", id) == carried and bool(colony.call("pantry_intake_paused", pantry)),
		"resident really eats existing pantry food without opening intake or spending their own held meal"):
		finish()
		return
	rows = await open_site(target.tile)
	row = row_index(rows, "pantry_resume_intake")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(target.tile)
	row = row_index(rows, "store_carried_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if int(colony.call("storage_total", pantry, MEAL)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(not bool(colony.call("pantry_intake_paused", pantry)) and int(colony.call("storage_total", pantry, MEAL)) == 2
		and int(colony.call("storage_total", other, MEAL)) == 1 and (colony.call("cargo_of", id) as Dictionary).is_empty(),
		"resume allows the original held meal to arrive, and untouched pantry retains its own stock")
	finish()

func prove_carried_berry(colony: Object, actor: Node2D, id: String, target: Dictionary, other: String,
		feedback: bool) -> void:
	var pantry := str(target.site)
	var tile: Vector2i = target.tile
	var entry: Vector2i = colony.call("building_interact_tile", pantry)
	var carry: Dictionary = colony.call("cargo_of", id)
	var rows: Array = await open_site(tile)
	var hit: Dictionary = game.call("context_target")
	var row := row_index(rows, "store_carried_food")
	if not ck(bool(hud.call("context_menu_open")) and hit.get("kind") == "building"
			and hit.get("id") == pantry and hit.get("tile") == tile and bool(hit.get("visible", false))
			and str(game.call("selected_colonist_id")) == id, "exact original pantry opens under the real pointer"):
		quit(1)
		return
	if not ck(row >= 0 and carry.get("item_type_id") == BERRY and int(carry.get("count", 0)) == 1,
			"the exact pantry menu offers the carried berry deposit"):
		quit(1)
		return
	await click_row(row)
	if not ck(actor.get("work_building_id") == pantry and actor.get("work_source") == "manual"
			and actor.call("world_tile") != entry and colony.call("cargo_of", id) == carry
			and int(colony.call("storage_total", pantry, BERRY)) == 0,
			"actual mouse starts a walk and does not immediately credit stock"):
		quit(1)
		return
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if int(colony.call("storage_total", pantry, BERRY)) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(actor.call("world_tile") == entry and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and int(colony.call("storage_total", pantry, BERRY)) == 1 and int(colony.call("storage_total", pantry, MEAL)) == 2
		and int(colony.call("storage_total", other, BERRY)) == 0 and int(colony.call("storage_total", other, MEAL)) == 1,
		"arrival deposits exactly one berry only into the clicked pantry")
	if feedback:
		if passed == 4:
			await prove_full_pantry_feedback(colony, id, pantry, tile)
		print("UF_FOCUSED_CARRIED_BERRY_FEEDBACK passed=%d total=%d" % [passed, total])
		quit(0 if passed == 5 and total == 5 else 1)
		return
	print("UF_FOCUSED_CARRIED_BERRY passed=%d total=%d" % [passed, total])
	quit(0 if passed == 4 and total == 4 else 1)


func prove_full_pantry_feedback(colony: Object, id: String, pantry: String, tile: Vector2i) -> void:
	# Fill the controlled fixture via the ledger; check feedback and dispatch only through real input.
	var free := int(colony.call("storage_remaining", pantry))
	if free <= 0 or not bool(colony.call("add_storage", pantry, MEAL, free).get("ok", false)) \
			or int(colony.call("storage_remaining", pantry)) != 0 \
			or not bool(colony.call("add_cargo", id, BERRY, 1).get("ok", false)):
		ck(false, "controlled original food bin is full and resident carries a berry")
		return
	var old_stock := int(colony.call("storage_total", pantry))
	var held: Dictionary = colony.call("cargo_of", id)
	var rows: Array = await open_site(tile)
	var hit: Dictionary = game.call("context_target")
	var panel := hud.find_child("ContextMenu", true, false)
	var rendered := false
	const FULL_ZH := "食物仓已满。请腾出空间或选择其他食物仓。"
	if panel != null:
		for child in panel.get_node("Rows").get_children():
			if child is Label and child.text == FULL_ZH and child.is_visible_in_tree():
				rendered = root.get_visible_rect().encloses(child.get_global_rect())
				break
	ck(bool(hud.call("context_menu_open")) and hit.get("id") == pantry and hit.get("tile") == tile
		and bool(hit.get("visible", false)) and str(game.call("selected_colonist_id")) == id
		and rendered and row_index(rows, "store_carried_food") < 0
		and (colony.call("cargo_of", id) as Dictionary) == held
		and int(colony.call("storage_total", pantry)) == old_stock,
		"real pantry menu renders full warning in Chinese without offering deposit or changing the ledger")
