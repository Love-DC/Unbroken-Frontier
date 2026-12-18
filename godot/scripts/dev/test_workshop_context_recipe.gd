extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_WORKSHOP_CONTEXT_RECIPE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_WORKSHOP_CONTEXT_RECIPE passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-workshop-context-recipe.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-workshop-context-recipe-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	hud.call("close_context_menu")
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world), MOUSE_BUTTON_RIGHT)

func create_site(here: Vector2i, kind: String, complete: bool) -> Dictionary:
	var colony: Object = game.call("colony_object")
	for x in range(-4, 5):
		for y in range(-4, 5):
			var tile := here + Vector2i(x, y)
			if absi(x) + absi(y) < 2 or absi(x) + absi(y) > 5 \
					or game.call("tile_state", tile) != World.VISIBLE:
				continue
			var result: Dictionary = game.call("place_building", kind, tile) if complete \
					else colony.call("place_blueprint", kind, tile)
			if bool(result.get("ok", false)):
				return {"tile": tile, "id": str(result.id)}
	return {}


func rendered_recipe() -> PackedStringArray:
	var lines := PackedStringArray()
	var rows := hud.get("_context_rows") as Control
	if rows == null:
		return lines
	var box: Rect2 = hud.call("context_menu_rect")
	for row in rows.get_children():
		if row is Label and row.is_visible_in_tree() and box.encloses(row.get_global_rect()) \
				and (row.text.begins_with("Recipe:") or row.text.begins_with("配方：")):
			lines.append(row.text)
	return lines


func expected_line(recipe: String, zh: bool) -> PackedStringArray:
	var fmt := "配方：%d %s → %d %s" if zh else "Recipe: %d %s -> %d %s"
	return PackedStringArray([fmt % [Recipes.input_count(recipe), Text.item_name(Recipes.input_item(recipe)),
		Recipes.output_count(recipe), Text.item_name(Recipes.output_item(recipe))]])


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var origin: Vector2i = actor.call("world_tile")
	var wood := create_site(origin, "wood_workshop", true)
	var stove := create_site(origin, "wood_cookstove", true)
	var blueprint := create_site(origin, "wood_workshop", false)
	if wood.is_empty() or stove.is_empty() or blueprint.is_empty():
		finish()
		return
	TranslationServer.set_locale("en")
	await open_tile(wood.tile)
	await frames(6)
	check(rendered_recipe() == expected_line(Recipes.RECIPE_PLANK, false), "workshop displays exact per-cycle wood and plank amounts")
	TranslationServer.set_locale("zh_CN")
	await open_tile(stove.tile)
	await frames(6)
	check(rendered_recipe() == expected_line(Recipes.RECIPE_BERRY_MEAL, true), "stove shows localized actual berry and meal amounts")
	check(not bool(game.call("production_order_enabled", wood.id)) and not bool(game.call("production_order_enabled", stove.id)),
		"viewing costs does not enable either production order")
	await open_tile(blueprint.tile)
	await frames(6)
	check(rendered_recipe().is_empty() and not bool(game.call("is_building_complete", blueprint.id))
		and not (hud.call("context_menu_actions") as Array).any(func(row: Dictionary) -> bool: return row.id == "production_1"),
		"unfinished workshop does not expose an order or a recipe offer")
	finish()
