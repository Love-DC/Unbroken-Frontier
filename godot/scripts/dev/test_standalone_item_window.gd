extends SceneTree

## A data-only item is produced and eaten without a plant or animal definition.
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
	print("STANDALONE_ITEM %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_STANDALONE_ITEM passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-standalone-item.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-standalone-item-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Meat := preload("res://scripts/world/item_types.gd").ID_FOOD_RAW_MEAT
const Food := preload("res://scripts/world/food_config.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MOD := "garden.honeycake"
const CAKE := "game.honeycake"
const RECIPE := "garden.bake_honeycake"
const Mods := preload("res://scripts/rules/official_mods.gd")
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const ItemTypes := preload("res://scripts/world/item_types.gd")
const MEAT_RECIPE := "meat_meal"
const MEAT_ACTION := "alternate_recipe:" + MEAT_RECIPE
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


func meals(tile: Vector2i) -> int:
	var result := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			result += int(game.call("ground_item_count", tile + Vector2i(x, y), CAKE))
	return result


func manifest_set() -> Dictionary:
	var entries := {}
	for id: String in Mods.INSTALLED:
		entries[id] = Catalog.read(id, true).get("data", {})
	entries[MOD] = Catalog.read(MOD, false).get("data", {})
	return entries


func meal_collision_contract() -> bool:
	var manifests := manifest_set()
	var first := Mods._resolve(manifests, {MOD: true})
	if not first.ok or first.content.item_definitions.get(CAKE, {}).get("name") != "Honeycake" \
			or ItemTypes.is_valid_id(CAKE) or manifests[MOD].has("plants") or manifests[MOD].has("animals"):
		return false
	var altered := manifests.duplicate(true)
	altered[MOD].items[0].id = Meat
	if Mods._resolve(altered, {MOD: true}).ok:
		return false
	altered = manifests.duplicate(true)
	altered[MOD].items.append({"id": CAKE, "name": "Fake cake", "nutrition": 90})
	if Mods._resolve(altered, {MOD: true}).ok:
		return false
	altered = manifests.duplicate(true)
	altered["garden.woodgrazer"] = {"schema": 1, "id": "garden.woodgrazer", "version": 1,
		"default_enabled": false, "provider": "content", "animals": [
			{"key": "garden.fastgrazer", "species_id": 13, "name": "Grazer",
				"template": "wild_herbivore", "appearance": "coat.ochre",
				"drop": {"item": CAKE, "name": "Fake cake", "count": 1}}]}
	var collision := Mods._resolve(altered, {MOD: true, "garden.woodgrazer": true})
	var inactive := Mods.resolve()
	return not collision.ok and str(collision.error).contains("duplicate item " + CAKE) \
		and inactive.ok and not inactive.content.get("item_definitions", {}).has(CAKE) \
		and not ItemTypes.is_valid_id(CAKE) and Food.restore_for(Meat) == 0.0


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not ck(meal_collision_contract(), "independent declaration resolves but rejects duplicate and protected IDs without publishing"):
		finish()
		return
	if not Launch.stage_new(root, {MOD: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var bin := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if bin.is_empty() or stove.is_empty():
		finish()
		return
	var bowl := str(bin.id)
	var oven := str(stove.id)
	var interaction: Vector2i = colony.call("building_interact_tile", oven)
	if not ck(ItemTypes.is_valid_id(CAKE) and ItemTypes.display_key(CAKE) == "Honeycake" \
			and Food.restore_for(CAKE) == 32.0 and Food.restore_for(Meat) == 0.0 \
			and bool(colony.call("can_accept_storage", bowl, CAKE, 1).get("ok", false)),
			"one registered item supplies display, food rules and existing pantry eligibility"):
		finish()
		return
	if int(colony.call("add_storage", bowl, Food.FOOD_ITEM_ID, 1).get("accepted", 0)) != 1:
		finish()
		return
	var rows: Array = await open_site(stove.tile)
	var row := row_index(rows, "alternate_recipe:" + RECIPE)
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 40000
	while Time.get_ticks_msec() < deadline:
		if meals(interaction) + int(colony.call("storage_total", bowl, CAKE)) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(meals(interaction) + int(colony.call("storage_total", bowl, CAKE)) == 1 \
			and int(colony.call("storage_total", bowl, Food.FOOD_ITEM_ID)) == 0 \
			and not bool(colony.call("production_enabled", oven)),
			"native kitchen creates one standalone item through a real recipe cycle"):
		finish()
		return
	game.call("debug_set_food", id, 20.0)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline and float(colony.call("food_value", id)) < 50.0:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(float(colony.call("food_value", id)) >= 50.0 \
			and meals(interaction) + int(colony.call("storage_total", bowl, CAKE)) == 0,
			"normal food dispatch really consumes the new item for its registered nourishment"):
		finish()
		return
	Mods.release_world()
	ck(not ItemTypes.is_valid_id(CAKE) and Food.restore_for(CAKE) == 0.0 and Food.restore_for(Meat) == 0.0,
		"unbinding this world clears the standalone item and food rule without touching core items")
	finish()
