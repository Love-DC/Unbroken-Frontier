extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("BLUEPRINT_ALTERNATE_PILE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BLUEPRINT_ALTERNATE_PILE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-blueprint-alternate-pile.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-blueprint-alternate-pile-") \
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

const WOOD := "wood.log"

func plan_wall(origin: Vector2i, offsets: Array[Vector2i]) -> Dictionary:
	if not bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if not bool(game.call("choose_building", Buildings.TYPE_WOOD_WALL).get("ok", false)):
		return {}
	for offset: Vector2i in offsets:
		var tile := origin + offset
		if not bool(game.call("blueprint_preview_at", tile).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if placed.get("ok", false):
			return {"id": str(placed.id), "tile": tile}
	return {}

func has_kind(rows: Array, site: String, kind: String) -> bool:
	for row: Dictionary in rows:
		if str(row.get("building", "")) == site and str(row.get("work_kind", "")) == kind:
			return true
	return false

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
	var a := str(ids[0])
	var b := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", b)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var site := plan_wall(here, [Vector2i(2, 1), Vector2i(3, -1), Vector2i(2, -2)])
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if site.is_empty():
		finish()
		return
	var id := str(site.id)
	var entry: Vector2i = colony.call("building_interact_tile", id)
	var nearest := Vector2i(32767, 32767)
	var offset_order := [Vector2i(2, 0), Vector2i(2, 1), Vector2i(1, 2), Vector2i(2, -1)]
	var ring := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN,
		Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1)]
	for offset: Vector2i in offset_order:
		var tile := entry + offset
		if tile.distance_squared_to(here) <= 4 or game.call("tile_state", tile) != World.VISIBLE \
				or not (game.call("building_at", tile) as Dictionary).is_empty():
			continue
		if bool(game.call("_add_ground_items", tile, WOOD, 2).get("ok", false)):
			nearest = tile
			break
	if nearest.x == 32767:
		finish()
		return
	for offset: Vector2i in ring:
		game.call("debug_block_tile", nearest + offset)
	var backup := Vector2i(32767, 32767)
	for d in [Vector2i(-3, 0), Vector2i(-3, -1), Vector2i(-3, 2), Vector2i(-2, 3)]:
		var tile: Vector2i = here + d
		var gap := (tile - entry).abs()
		if maxi(gap.x, gap.y) <= 2 or game.call("tile_state", tile) != World.VISIBLE \
				or not (game.call("building_at", tile) as Dictionary).is_empty() \
				or not bool(game.call("find_path", here, tile, 256).get("ok", false)):
			continue
		if bool(game.call("_add_ground_items", tile, WOOD, 2).get("ok", false)):
			backup = tile
			break
	if backup.x == 32767:
		finish()
		return
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", a))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [a], copy.id).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 1 if resident == b and job == Settings.JOB_HAULING else 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
	var candidate: Dictionary = {}
	for row: Dictionary in game.call("_haul_candidates", ids):
		if row.get("building") == id and row.get("work_kind") == "pickup":
			candidate = row
			break
	if not ck(not candidate.is_empty() and candidate.get("tile") == nearest
		and int(game.call("ground_item_count", nearest, WOOD)) == 2 and int(game.call("ground_item_count", backup, WOOD)) == 2,
		"normal candidate finds the physically nearest sealed pile without editing either stack"):
		finish()
		return
	var budget := {"calls": 12, "limit": 12}
	var refused: Dictionary = game.call("_probe_candidate", actor, candidate, budget, 0)
	ck(not refused.get("ok", false) and refused.get("reason") == "path call budget exhausted"
		and int(budget.calls) == 12 and (refused.get("selected_fetch", {}) as Dictionary).is_empty(),
		"exhausted budget cannot choose an alternative or blacklist the nearest source")
	budget = {"calls": 0, "limit": 12}
	var probed: Dictionary = game.call("_probe_candidate", actor, candidate, budget, 6)
	if not ck(probed.get("ok", false) and probed.get("selected_fetch", {}).get("tile") == backup
		and int(probed.get("calls", 99)) <= 6,
		"after conclusive refusal the one measured backup is visible, unclaimed and within the same budget"):
		finish()
		return
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	if not ck(actor.get("work_kind") == "pickup" and actor.get("work_tile") == backup
		and str(scheduler.call("owner_of", game.call("_ground_pickup_key", backup))) == b
		and int(game.call("ground_item_count", nearest, WOOD)) == 2,
		"actual normal dispatch reserves the alternate physical pickup for the available second resident"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1800:
		if int((colony.call("delivered_of", id) as Dictionary).get(WOOD, 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int((colony.call("delivered_of", id) as Dictionary).get(WOOD, 0)) == 2
		and int(game.call("ground_item_count", nearest, WOOD)) == 2
		and int(game.call("ground_item_count", backup, WOOD)) == 0 and int(colony.call("cargo_total", WOOD)) == 0,
		"the second resident actually delivers both backup logs and leaves both sealed logs alone")
	finish()
