extends SceneTree

## Native civilian shelter order in a controlled newly built room.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("INDOOR_SHELTER_ORDER %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_INDOOR_SHELTER_ORDER passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-indoor-shelter-order.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-indoor-shelter-order-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plants := preload("res://scripts/world/plant_types.gd")


func open_resident(actor: Node2D) -> Array:
	hud.call("close_context_menu")
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func room_fixture(colony: Object, here: Vector2i) -> Dictionary:
	for axis: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		var room := here + axis * 3
		var entry := room - axis
		if game.call("tile_state", entry) != World.VISIBLE or game.call("tile_state", room) != World.VISIBLE:
			continue
		var placed: Array[String] = []
		var side := Vector2i(-axis.y, axis.x)
		var complete := true
		for offset: Vector2i in [side, -side, axis, -axis, Vector2i.ZERO]:
			var kind := Buildings.TYPE_WOOD_WALL
			if offset == -axis:
				kind = Buildings.TYPE_WOOD_DOOR
			elif offset == Vector2i.ZERO:
				kind = Buildings.TYPE_WOOD_ROOF
			var q: Dictionary = colony.call("place_building", kind, room + offset)
			if not bool(q.get("ok", false)):
				complete = false
				break
			placed.append(str(q.id))
		if complete and bool((colony.call("room_at", room) as Dictionary).get("sheltered", false)) \
				and bool(game.call("is_tile_walkable", room)):
			return {"inner": room, "entry": entry, "roof": placed.back()}
		for i in range(placed.size() - 1, -1, -1):
			colony.call("remove_building", placed[i])
	return {}


func mark_two_real_berry_jobs(here: Vector2i, fixture: Dictionary) -> int:
	var marked := 0
	for ring in range(2, 7):
		for y in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				if maxi(absi(x), absi(y)) != ring:
					continue
				var tile := here + Vector2i(x, y)
				if tile == fixture.inner or tile == fixture.entry \
						or game.call("tile_state", tile) != World.VISIBLE or not bool(game.call("is_tile_walkable", tile)):
					continue
				if not (game.call("building_at", tile) as Dictionary).is_empty() \
						or int((game.call("plant_info", tile) as Dictionary).get("species", 0)) > 0:
					continue
				if not bool(game.call("debug_set_plant", tile, Plants.BERRY_BUSH, 95.0, true)):
					continue
				marked += int(game.call("mark_berry_rect", tile, tile, false))
				if marked == 2:
					return marked
	return marked


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-indoor-shelter-order"]) \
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
	for _frame in 250:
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
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", str(ids[1]))
	var start: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		colony.call("set_energy_value", str(resident), 100.0)
		colony.call("set_food_value", str(resident), 100.0)
	var room := room_fixture(colony, start)
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if room.is_empty() or not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var index := row_index(await open_site(room.entry), "shelter_inside_door")
	if not ck(index >= 0, "actual doorway menu offers the uniquely roofed interior"):
		finish()
		return
	await click_row(index)
	game.call("set_simulation_paused", false)
	for _i in 180:
		if actor.call("world_tile") == room.inner and not bool(actor.get("has_move_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(actor.call("world_tile") == room.inner and not bool(actor.get("has_move_target")) \
			and str(actor.get("work_source")) == "civilian_shelter" and str(game.call("combat_mode", id)).is_empty(),
			"selected resident actually crosses the doorway without a combat order"):
		finish()
		return
	if mark_two_real_berry_jobs(start, room) != 2:
		finish()
		return
	for resident in ids:
		game.call("set_work_priority", str(resident), Settings.JOB_FORAGING, 1)
	game.call("_dispatch_pass")
	if not ck(not bool(actor.get("has_work_target")) and actor.call("world_tile") == room.inner \
			and bool(other.get("has_work_target")) and str(other.get("work_kind")) == "forage",
			"real dispatch gives normal work to the other resident and does not pull the sheltered resident outside"):
		finish()
		return
	index = row_index(await open_resident(actor), "release_shelter")
	if index < 0:
		finish()
		return
	await click_row(index)
	game.call("_dispatch_pass")
	if not ck(bool(actor.get("has_work_target")) and str(actor.get("work_kind")) == "forage",
			"explicit mouse release makes ordinary work available again"):
		finish()
		return
	actor.call("stop")
	game.call("_release_auto", actor)
	hud.call("close_context_menu")
	index = row_index(await open_site(room.entry), "shelter_inside_door")
	if index < 0:
		finish()
		return
	await click_row(index)
	if not bool(colony.call("remove_building", str(room.roof))):
		finish()
		return
	game.call("_dispatch_pass")
	if not ck(str(actor.get("work_source")) != "civilian_shelter" \
			and bool(actor.get("has_work_target")) and str(actor.get("work_kind")) == "forage",
			"removing the roof invalidates shelter and ordinary jobs can proceed"):
		finish()
		return
	finish()
