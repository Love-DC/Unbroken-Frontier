extends SceneTree

## Actual public creator manifest, one seeded mature crop cell, real player pointer.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const CROP := 9
const ITEM := "crop.tidebamboo"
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
	print("NAMED_CROP_HARVEST %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_CROP_HARVEST passed=%d total=%d" % [passed, total])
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


func open_bush(tile: Vector2i) -> Array:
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-crop-harvest.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-crop-harvest-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func install_public_bamboo() -> bool:
	var source := ProjectSettings.globalize_path("res://").path_join("../docs/creators/delta/delta.bamboo.json").simplify_path()
	var text := FileAccess.get_file_as_string(source)
	if text.is_empty() or DirAccess.make_dir_recursive_absolute("user://mods") != OK:
		return false
	var manifest := FileAccess.open("user://mods/delta.bamboo.json", FileAccess.WRITE)
	if manifest == null:
		return false
	manifest.store_string(text)
	manifest.close()
	return true


func seed_cell(streamer: Object, tile: Vector2i, biomass: float) -> bool:
	var ctx: Dictionary = streamer.call("_active_chunk_context", tile)
	if ctx.is_empty():
		return false
	var data: Object = ctx["data"]
	var local: Vector2i = ctx["local"]
	var index := local.y * Coords.CHUNK_SIZE + local.x
	var species: PackedByteArray = data.get("plant_type")
	var amounts: PackedFloat32Array = data.get("plant_biomass")
	var flags: PackedByteArray = data.get("plant_flags")
	species[index] = CROP
	amounts[index] = biomass
	flags[index] = Plant.FLAG_ROOTS
	data.set("plant_type", species)
	data.set("plant_biomass", amounts)
	data.set("plant_flags", flags)
	streamer.call("refresh_plant_tile", tile)
	return true


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not install_public_bamboo() or change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	# A manifest installs disabled; the player-facing manager must actually apply it.
	if not await click_node("ModsButton", current_scene):
		finish()
		return
	await frames(8)
	var module := current_scene.find_child("Mod_delta--bamboo", true, false) as CheckBox
	if module == null or module.disabled:
		finish()
		return
	if not module.button_pressed:
		if not await click_node("Mod_delta--bamboo", current_scene) or not module.button_pressed:
			finish()
			return
	if not await click_node("Apply", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var other_id := str(ids[1])
	var first: Node2D = game.call("_colonist_by_id", first_id)
	var second: Node2D = game.call("_colonist_by_id", other_id)
	var from: Vector2i = first.call("world_tile")
	var fog: Object = game.get("fog")
	var target := Vector2i(32767, 32767)
	for offset in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2),
		Vector2i(2, 1), Vector2i(-2, -1), Vector2i(3, 0), Vector2i(0, 3)]:
		var tile: Vector2i = from + Vector2i(offset)
		var info: Dictionary = game.call("plant_info", tile)
		if fog.state.is_visible(tile) and bool(game.call("is_tile_walkable", tile)) \
				and info.get("available", false) and not info.get("corrupted", true) \
				and tile != second.call("world_tile") and not bool(game.call("has_ground_items", tile)) \
				and not bool(game.call("_painted_tree_at", tile)) and not bool(game.call("_painted_vein_at", tile)):
			if bool((game.call("_plan_adjacent", from, tile, 4, 2000) as Dictionary).get("ok", false)):
				target = tile
				break
	var streamer: Object = game.get_node("ChunkStreamer")
	if not ck(target.x != 32767 and str(Plant.config(CROP).get("harvest", "")) == ITEM
		and seed_cell(streamer, target, 28.0) and await choose_actor(first, first_id),
		"real public bamboo registered with its item id; controlled mature crop seeded"):
		finish()
		return
	var claim := str(game.call("_berry_key", target))
	var scheduler: Object = game.get("scheduler")
	var rows: Array = await open_bush(target)
	var row: int = row_index(rows, "priority_crop_harvest")
	if row < 0 or not seed_cell(streamer, target, 1.0):
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", claim)).is_empty()
		and int(game.call("ground_item_count", target, ITEM)) == 0,
		"stale mature-crop menu cannot harvest after the plant is no longer mature"):
		finish()
		return
	seed_cell(streamer, target, 28.0)
	rows = await open_bush(target)
	row = row_index(rows, "priority_crop_harvest")
	if row < 0:
		finish()
		return
	game.call("select_colonist", 1)
	var changed := str(game.call("selected_colonist_id")) == other_id
	await click_row(row)
	if not ck(changed and str(scheduler.call("owner_of", claim)).is_empty(),
		"stale menu does not silently assign another colonist"):
		finish()
		return
	if not await choose_actor(first, first_id):
		finish()
		return
	rows = await open_bush(target)
	row = row_index(rows, "priority_crop_harvest")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", claim)) == first_id and first.get("work_source") == "manual"
		and first.get("work_tile") == target and second.get("work_tile") != target,
		"only the exact selected resident gets this creator crop"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in range(660):
		if int(game.call("ground_item_count", target, ITEM)) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var harvested: Dictionary = game.call("plant_info", target)
	ck(int(game.call("ground_item_count", target, ITEM)) >= 28 and float(harvested.get("biomass", 28.0)) < 28.0
		and str(scheduler.call("owner_of", claim)).is_empty(), "existing crop harvest commits the real creator item")
	finish()
