extends SceneTree

## Opt in to the unchanged public data handed off by MIRA, then use its actual recipe.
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
	print("MIRA_HANDOFF %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_MIRA_HANDOFF passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-mira-handoff.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-mira-handoff-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}


const Catalog := preload("res://scripts/rules/module_catalog.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const ItemTypes := preload("res://scripts/world/item_types.gd")
const Menu := "res://scenes/menus/main_menu/main_menu.tscn"
const MOD := "studio.mira_qa_token"
const TOKEN := "game.mira_qa_clay_token"
const RECIPE := "studio.mira_qa_make_token"
const PACKAGE := "user://mods/" + MOD + ".json"
const EXPECTED_RAW_SHA := "cb3c378f44a0b39c349a16d51123d1d66ffdaaed26a08a774bdcc1ac6e9d9808"


func expected_hash() -> String:
	# The caller pins this to the externally generated and attested MIRA
	# receipt; never derive the expectation from the local input itself.
	var value := OS.get_environment("UF_QA_PUBLIC_MANIFEST_RAW_SHA")
	return value if value == EXPECTED_RAW_SHA else ""


func activate(target: BaseButton) -> bool:
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	# Match the shipped keyboard path and its follow_focus scroll behavior,
	# rather than clicking a Control's potentially clipped rect.
	target.grab_focus()
	await frames(2)
	if not target.has_focus():
		return false
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.physical_keycode = KEY_ENTER
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func activate_named(name: String, host: Node) -> bool:
	return await activate(host.find_child(name, true, false) as BaseButton)


func output_count(at: Vector2i) -> int:
	var n := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			n += int(game.call("ground_item_count", at + Vector2i(x, y), TOKEN))
	return n


func run() -> void:
	var expected := expected_hash()
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves") or expected.is_empty() \
			or not FileAccess.file_exists(PACKAGE) or FileAccess.get_sha256(PACKAGE) != expected:
		quit(2)
		return
	var default_plan := Mods.resolve()
	if not ck(default_plan.ok and not default_plan.enabled.get(MOD, false) \
			and not ItemTypes.is_valid_id(TOKEN) and Catalog.available().has(MOD),
			"the exact original data is discoverable but not automatically active"):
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
		print("MIRA_PHASE open=0")
		finish()
		return
	print("MIRA_PHASE open=1")
	var toggle := panel.find_child("Mod_" + MOD.replace(".", "--"), true, false) as CheckBox
	if toggle == null or toggle.button_pressed or not toggle.is_visible_in_tree():
		print("MIRA_PHASE row=0")
		finish()
		return
	print("MIRA_PHASE row=1")
	var clicked: bool = await activate(toggle)
	if not clicked or not toggle.button_pressed:
		print("MIRA_PHASE select=0")
		finish()
		return
	print("MIRA_PHASE select=1")
	var applied: bool = await activate_named("Apply", panel)
	var selected_rules: Dictionary = menu.get("_enabled")
	if not applied or panel.visible or selected_rules.get(MOD) != true:
		print("MIRA_PHASE apply=0")
		finish()
		return
	print("MIRA_PHASE apply=1")
	var colonies: bool = await activate_named("ColoniesButton", menu)
	if not colonies:
		print("MIRA_PHASE colonies=0")
		finish()
		return
	print("MIRA_PHASE colonies=1")
	var new_colony: bool = await activate_named("CreateColony", menu)
	if not new_colony:
		print("MIRA_PHASE create=0")
		finish()
		return
	print("MIRA_PHASE create=1")
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		print("MIRA_PHASE transition=0")
		finish()
		return
	print("MIRA_PHASE transition=1")
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	if not ck(not bool(game.call("load_failed")) and ItemTypes.is_valid_id(TOKEN) \
			and ItemTypes.display_key(TOKEN) == "Clay token" \
			and Buildings.production_recipe(RECIPE) == RECIPE \
			and FileAccess.get_sha256(PACKAGE) == expected,
			"explicit normal new-colony opt-in activates the exact original manifest's name and recipe"):
		finish()
		return
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var actor: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	# Controlled starting log and finished existing-template facilities;
	# output is never inserted, and the player runs the shipped recipe UI.
	var wood := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	var bench := nearest_building(colony, RECIPE, here, Vector2i.RIGHT)
	if wood.is_empty() or bench.is_empty():
		finish()
		return
	var depot := str(wood.id)
	var workshop := str(bench.id)
	var out: Vector2i = colony.call("building_interact_tile", workshop)
	if int(colony.call("add_storage", depot, ItemTypes.ID_WOOD_LOG, 1).get("accepted", 0)) != 1:
		finish()
		return
	var rows: Array = await open_site(bench.tile)
	var row := row_index(rows, "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(colony.call("production_recipe_of", workshop)) == RECIPE \
			and bool(colony.call("production_enabled", workshop)) \
			and int(colony.call("production_remaining", workshop)) == 1,
			"the ordinary mouse exposes and starts the manifest's actual one-batch recipe"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 45000
	while Time.get_ticks_msec() < deadline and output_count(out) != 1:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(output_count(out) == 1 and int(colony.call("storage_total", depot, ItemTypes.ID_WOOD_LOG)) == 0 \
		and not bool(colony.call("production_enabled", workshop)) \
		and FileAccess.get_sha256(PACKAGE) == expected,
		"actual recipe consumes the physical log and leaves one registered token without editing manifest bytes")
	finish()
