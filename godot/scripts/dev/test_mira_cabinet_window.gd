extends SceneTree

## Native paired manifest opt-in and delivery to a real author blueprint.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("MIRA_CABINET %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_MIRA_CABINET passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-mira-cabinet.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-mira-cabinet-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")


const Catalog := preload("res://scripts/rules/module_catalog.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const ItemTypes := preload("res://scripts/world/item_types.gd")
const Menu := "res://scenes/menus/main_menu/main_menu.tscn"
const ITEM_MOD := "studio.mira_qa_token"
const CABINET_MOD := "studio.mira_qa_cabinet"
const TOKEN := "game.mira_qa_clay_token"
const CABINET := "studio.mira_token_cabinet"
const ITEM_FILE := "user://mods/" + ITEM_MOD + ".json"
const CABINET_FILE := "user://mods/" + CABINET_MOD + ".json"
const ITEM_SHA := "cb3c378f44a0b39c349a16d51123d1d66ffdaaed26a08a774bdcc1ac6e9d9808"


func cabinet_expected() -> String:
	# Must be externally pinned from an actual MIRA receipt by the run.
	var value := OS.get_environment("UF_QA_CABINET_MANIFEST_RAW_SHA")
	if value != "e7caa0171b5657ab2a3857023254ec246625e35bcdf6d71723590bdc09f81182":
		return ""
	if value.length() != 64:
		return ""
	for ch: String in value:
		if not ch in "0123456789abcdef":
			return ""
	return value


func activate(target: BaseButton) -> bool:
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	target.grab_focus()
	await frames(2)
	if not target.has_focus():
		return false
	await key_press(KEY_ENTER)
	return true


func key_press(key: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func activate_named(name: String, host: Node) -> bool:
	return await activate(host.find_child(name, true, false) as BaseButton)


func enable_box(panel: Control, id: String) -> bool:
	var toggle := panel.find_child("Mod_" + id.replace(".", "--"), true, false) as CheckBox
	if toggle == null or toggle.button_pressed:
		return false
	var toggled: bool = await activate(toggle)
	return toggled and toggle.button_pressed


func locate_author_button() -> Button:
	var list: Control = hud.get("_architect_choices") as Control
	for child: Node in list.get_children():
		if child is Button and str(child.get_meta("building_id", "")) == CABINET:
			return child
	return null


func legal_site(here: Vector2i) -> Dictionary:
	for r in range(2, 6):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r:
					continue
				var at := here + Vector2i(x, y)
				if game.call("_colonist_on_tile", at) != null:
					continue
				var preview: Dictionary = game.call("blueprint_preview_at", at)
				if bool(preview.get("valid", false)) \
						and bool(game.call("_plan_adjacent", here, at, 8, 4096).get("ok", false)):
					return {"tile": at}
	return {}


func run() -> void:
	var expected := cabinet_expected()
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves") or expected.is_empty() \
			or not FileAccess.file_exists(CABINET_FILE) or not FileAccess.file_exists(ITEM_FILE) \
			or FileAccess.get_sha256(CABINET_FILE) != expected or FileAccess.get_sha256(ITEM_FILE) != ITEM_SHA:
		quit(2)
		return
	var default_plan := Mods.resolve()
	var incomplete := Mods.resolve({CABINET_MOD: true})
	if not ck(default_plan.ok and not default_plan.enabled.get(CABINET_MOD, false) \
			and not default_plan.enabled.get(ITEM_MOD, false) and Catalog.available().has(CABINET_MOD) \
			and Catalog.available().has(ITEM_MOD) and not ItemTypes.is_valid_id(TOKEN) \
			and not incomplete.ok and str(incomplete.error).contains("requires " + ITEM_MOD + " v1"),
			"both exact originals are discoverable but off; the cabinet alone does not silently enable its exact dependency"):
		finish()
		return
	if change_scene_to_file(Menu) != OK:
		finish()
		return
	await scene_changed
	await frames(25)
	TranslationServer.set_locale("en")
	var menu := current_scene
	var opened: bool = await activate_named("ModsButton", menu)
	var panel := menu.find_child("ModManager", true, false) as Control
	if not opened or panel == null or not panel.visible:
		finish()
		return
	var item_chosen: bool = await enable_box(panel, ITEM_MOD)
	var cabinet_chosen: bool = await enable_box(panel, CABINET_MOD)
	if not item_chosen or not cabinet_chosen:
		finish()
		return
	var applied: bool = await activate_named("Apply", panel)
	var rules: Dictionary = menu.get("_enabled")
	if not applied or panel.visible or rules.get(ITEM_MOD) != true or rules.get(CABINET_MOD) != true:
		finish()
		return
	var colonies_open: bool = await activate_named("ColoniesButton", menu)
	if not colonies_open:
		finish()
		return
	var created: bool = await activate_named("CreateColony", menu)
	if not created:
		finish()
		return
	for _i in 300:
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
	var aid := str(ids[0])
	var bid := str(ids[1])
	var a: Node2D = game.call("_colonist_by_id", aid)
	var b: Node2D = game.call("_colonist_by_id", bid)
	var here: Vector2i = a.call("world_tile")
	var colony: Object = game.call("colony_object")
	# Supply one already-existing registered component for the isolated build
	# witness. Creation of the component from its file has separate evidence.
	if not bool(colony.call("add_cargo", aid, TOKEN, 1).get("ok", false)) \
			or not bool(colony.call("add_cargo", bid, ItemTypes.ID_WOOD_LOG, 1).get("ok", false)):
		finish()
		return
	await key_press(KEY_B)
	var category := hud.find_child("Category_function", true, false) as Button
	if category == null or not category.is_visible_in_tree():
		finish()
		return
	await mouse(category.get_global_rect().get_center())
	await frames(3)
	var choice := locate_author_button()
	if not ck(choice != null and choice.is_visible_in_tree() and choice.text.contains("Token cabinet") \
			and choice.text.contains("1 Clay token") and not bool(game.call("load_failed")) \
			and ItemTypes.display_key(TOKEN) == "Clay token" \
			and Buildings.build_materials(Buildings.TYPE_WOOD_STORAGE).has(ItemTypes.ID_WOOD_LOG),
			"actual normal opt-in exposes the new cabinet and its one-token bill in the real Architect list"):
		finish()
		return
	var scroller := choice.get_parent().get_parent() as ScrollContainer
	if scroller != null:
		scroller.ensure_control_visible(choice)
		await frames(3)
		choice = locate_author_button()
	if choice == null:
		finish()
		return
	await mouse(choice.get_global_rect().get_center())
	var picked := str(game.call("architect_status").get("type_id", "")) == CABINET
	var plan := legal_site(here)
	if not picked or plan.is_empty():
		finish()
		return
	var tile: Vector2i = plan.tile
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile))
	if bool(game.call("architect_status").get("active", false)):
		await key_press(KEY_ESCAPE)
	var record: Dictionary = game.call("building_at", tile)
	var site := str(record.get("id", ""))
	var chose_b: bool = await choose_actor(b, bid)
	var rows: Array = await open_site(tile)
	if not ck(not site.is_empty() and record.get("type") == CABINET and record.get("state") == "blueprint" \
			and (colony.call("missing_materials", site) as Dictionary).get(TOKEN) == 1 \
			and chose_b and row_index(rows, "deliver_blueprint") < 0 \
			and (colony.call("cargo_of", bid) as Dictionary).get("item_type_id") == ItemTypes.ID_WOOD_LOG,
			"actual native blueprinted bill is one component, not raw wood, and wrong wood isn't charged"):
		finish()
		return
	if bool(hud.call("context_menu_open")):
		await key_press(KEY_ESCAPE)
	var chose_a: bool = await choose_actor(a, aid)
	rows = await open_site(tile)
	var row := row_index(rows, "deliver_blueprint")
	if not chose_a or row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 42000
	while Time.get_ticks_msec() < deadline and not bool(colony.call("is_complete", site)):
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(colony.call("is_complete", site)) and int((colony.call("delivered_of", site) as Dictionary).get(TOKEN, 0)) == 1 \
		and (colony.call("cargo_of", aid) as Dictionary).is_empty() \
		and (colony.call("cargo_of", bid) as Dictionary).get("item_type_id") == ItemTypes.ID_WOOD_LOG \
		and FileAccess.get_sha256(CABINET_FILE) == expected and FileAccess.get_sha256(ITEM_FILE) == ITEM_SHA,
		"the real worker delivers the existing token, cabinet construction completes and both untouched originals survive")
	finish()
