extends SceneTree

## Real MOD load, real mouse hunt, real drop and ordinary eating; controlled adult target.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Extension := preload("res://scripts/rules/fauna_extension.gd")
const MOD := "garden.orchard_grazer"
const ITEM := "game.orchard_harvest"
const PACK := "user://mods/garden.orchard_grazer.json"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for frame in n:
		await process_frame


func ck(ok: bool) -> bool:
	total += 1
	passed += int(ok)
	print("FAUNA_FOOD %s gate=%d" % ["PASS" if ok else "FAIL", total])
	return ok


func finish() -> void:
	print("UF_FAUNA_FOOD passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-fauna-food.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-fauna-food-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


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


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world



func setup_target(here: Vector2i) -> Dictionary:
	for distance in range(3, 7):
		for y in range(-distance, distance + 1):
			for x in range(-distance, distance + 1):
				if maxi(absi(x), absi(y)) != distance:
					continue
				var tile := here + Vector2i(x, y)
				if not bool(game.call("is_tile_walkable", tile)) or int(game.call("tile_state", tile)) != World.VISIBLE \
						or bool((game.call("fauna_info", tile) as Dictionary).get("present", false)) \
						or is_instance_valid(game.call("_colonist_on_tile", tile)):
					continue
				var route: Dictionary = game.call("_plan_adjacent", here, tile, 4, 2000)
				if not bool(route.get("ok", false)):
					continue
				var id := Fauna.animal_id(3, tile.x, tile.y, 0, 1)
				if bool(game.call("debug_set_animal", tile, id, 3, Types.SEX_FEMALE, Types.mature_age(3) + 1.0)):
					return {"id": id, "tile": tile}
	return {}


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves") or not FileAccess.file_exists(PACK):
		quit(2)
		return
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PACK))
	var invalid := manifest.duplicate(true)
	invalid.animals[0].drop.item = Items.ID_FOOD_RAW_MEAT
	var invalid_digest := JSON.stringify(invalid, "", true, true).sha256_text()
	var rejected := Extension.propose([MOD], {MOD: invalid}, {"ok": true, "enabled": {MOD: true},
		"versions": {MOD: 1}, "digests": {MOD: invalid_digest}})
	var resolved := Mods.resolve({MOD: true})
	if not ck(not rejected.ok and resolved.ok and resolved.content.item_definitions[ITEM].profile.restore == 18.0
		and not resolved.content.item_definitions.has("game.ridge_harvest") and not Items.is_valid_id(ITEM)):
		finish()
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(120)
	game.call("set_simulation_paused", true)
	game.set("_fauna_timer", -1000.0) # Hold only ecology movement for the controlled target.
	hud.call("dismiss_guide")
	if not ck(not bool(game.call("load_failed")) and Items.is_valid_id(ITEM) and Items.display_key(ITEM) == "Orchard cut"
		and Food.restore_for(ITEM) == 18.0 and Food.restore_for("game.ridge_harvest") == 0.0
		and Food.restore_for(Items.ID_FOOD_RAW_MEAT) == 0.0 and Types.hunt_drop(1).item == Items.ID_FOOD_RAW_MEAT
		and Types.hunt_drop(4).item == "game.ridge_harvest" and Types.hunt_drop(5).is_empty()):
		finish()
		return
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var resident := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", resident)
	for id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(id), job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", str(id))
		game.call("_release_auto", pawn)
		pawn.call("stop")
		game.call("debug_set_food", str(id), 90.0)
	await screen_site(actor.call("world_tile"))
	await mouse(root.get_canvas_transform() * actor.global_position)
	var prey := setup_target(actor.call("world_tile"))
	if not ck(str(game.call("selected_colonist_id")) == resident and not prey.is_empty()):
		finish()
		return
	var tile: Vector2i = prey.tile
	var animal := str(prey.id)
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	var row := row_index(hud.call("context_menu_actions"), "hunt_wildlife")
	if row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", "hunt:" + animal)) == resident
			and str(actor.get("work_kind")) == "hunt"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var worked := false
	for frame in 1200:
		worked = worked or (bool(actor.call("is_working")) and str(actor.get("work_kind")) == "hunt")
		if int(game.call("ground_item_count", tile, ITEM)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(worked and (game.call("fauna_lookup", animal) as Dictionary).is_empty()
		and int(game.call("ground_item_count", tile, ITEM)) == 2
		and int(game.call("ground_item_count", tile, Items.ID_FOOD_RAW_MEAT)) == 0):
		finish()
		return
	var colony: Object = game.call("colony_object")
	game.call("debug_set_food", resident, 20.0)
	game.call("set_simulation_paused", false)
	for frame in 1200:
		if int(game.call("ground_item_count", tile, ITEM)) == 1 and float(colony.call("food_value", resident)) > 34.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(game.call("ground_item_count", tile, ITEM)) == 1 and float(colony.call("food_value", resident)) > 34.0)
	finish()
