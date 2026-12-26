extends SceneTree

## Controlled scan fixture; right click and confirm through the real Architect.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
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
	print("DRILL_DEPOSIT_PREVIEW %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_DRILL_DEPOSIT_PREVIEW passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-drill-deposit-preview.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-drill-deposit-preview-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const State := preload("res://scripts/world/colony_state.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const ACTION := "plan_drill_at_deposit"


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


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	if ids.is_empty():
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	game.call("debug_credit_research", Research.TECH_DEEP_DRILLING, Research.required_seconds(Research.TECH_DEEP_DRILLING))
	game.call("debug_credit_research", Research.TECH_SCANNER, Research.required_seconds(Research.TECH_SCANNER))
	var scanner := nearest_building(colony, Buildings.TYPE_UNDERGROUND_SCANNER, here, Vector2i.LEFT)
	if scanner.is_empty():
		finish()
		return
	var scanner_id := str(scanner.id)
	var absent_rows := await open_site(here + Vector2i(3, 0))
	if not ck(row_index(absent_rows, ACTION) < 0, "no drill shortcut on unknown terrain"):
		finish()
		return
	await key(KEY_ESCAPE)
	actor.call("stop")
	var found := false
	var tile := Vector2i.ZERO
	for _scan in range(6):
		var revealed: Dictionary = colony.call("discover_underground", scanner_id)
		for cell: Dictionary in (revealed.get("cells", []) as Array):
			var candidate := Vector2i(int(cell.x), int(cell.y))
			if not bool((colony.call("can_place", Buildings.TYPE_DEEP_DRILLER, candidate) as Dictionary).get("ok", false)):
				continue
			game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(candidate + Vector2i(0, 3)))
			game.call("debug_move_camera", World.tile_center_world(candidate))
			await frames(14)
			game.get("fog").call("refresh_visible")
			if not (game.call("_deep_drill_deposit_offer", candidate) as Dictionary).is_empty():
				tile = candidate
				found = true
				break
		if found:
			break
	if not found:
		finish()
		return
	var ore: Dictionary = colony.call("discovered_underground_at", tile)
	# The real deposit stays in the ledger while testing a research gate. This
	# signal change is isolated to the paused witness and restored before play.
	var unlocked: Dictionary = colony.get("_unlocked")
	var deep_flag: Variant = unlocked.get("deep_drilling")
	unlocked.erase("deep_drilling")
	var locked_rows := await open_site(tile)
	unlocked["deep_drilling"] = deep_flag
	await key(KEY_ESCAPE)
	if not ck(row_index(locked_rows, ACTION) < 0,
		"same real visible deposit offers no shortcut while its tech is locked"):
		finish()
		return
	var home_positions: Array[Vector2] = []
	var hidden_at := tile + Vector2i(32, 16)
	for index in ids.size():
		var resident: Node2D = game.call("_colonist_by_id", str(ids[index]))
		home_positions.append(resident.global_position)
		game.call("debug_move_colonist_keep_work", index, World.tile_center_world(hidden_at + Vector2i(index, 0)))
	game.get("fog").call("refresh_visible")
	var now_hidden := int(game.call("tile_state", tile)) != World.VISIBLE
	var hidden_rows := await open_site(tile)
	for index in home_positions.size():
		game.call("debug_move_colonist_keep_work", index, home_positions[index])
	game.get("fog").call("refresh_visible")
	await key(KEY_ESCAPE)
	if not ck(now_hidden and row_index(hidden_rows, ACTION) < 0,
		"same known deposit in fog does not expose placement"):
		finish()
		return
	var before := int(game.call("building_count"))
	var rows := await open_site(tile)
	var row := row_index(rows, ACTION)
	if not ck(row >= 0 and int(ore.get("remaining", 0)) > 0 and int(game.call("building_count")) == before,
		"real scan discovery exposes an explicit preview action without creating a building"):
		finish()
		return
	await click_row(row)
	await frames(3)
	var status: Dictionary = game.call("architect_status")
	var preview: Dictionary = game.call("preview_report")
	if not ck(status.get("state", "") == "placing" and status.get("type_id", "") == Buildings.TYPE_DEEP_DRILLER
		and preview.get("origin") == tile and bool(preview.get("valid", false))
		and int(game.call("building_count")) == before and (colony.call("discovered_underground_at", tile) as Dictionary) == ore,
		"native menu opens normal valid preview at this exact tile, with no automatic build or mining"):
		finish()
		return
	await mouse(point(tile))
	var built: Dictionary = game.call("building_at", tile)
	ck(str(built.get("type", "")) == Buildings.TYPE_DEEP_DRILLER
		and int(game.call("building_count")) == before + 1
		and (colony.call("discovered_underground_at", tile) as Dictionary) == ore
		and not bool(game.call("_industrial_powered", str(built.get("id", "")))),
		"separate real confirmation uses ordinary placement with unchanged ore and no automatic power")
	finish()
