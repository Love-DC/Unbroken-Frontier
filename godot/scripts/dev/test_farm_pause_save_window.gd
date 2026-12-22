extends SceneTree

## Issue #1023: a controlled two-process witness for real F5 save and formal
## Continue with paused farm harvest settings. Four marked farm plots cover no
## pause, sow-only, harvest-only and both pauses; one pantry holds berries.
## Run rendered at 900x600 with one fresh profile:
##   godot --path godot --script res://scripts/dev/test_farm_pause_save_window.gd -- --uf-farm-pause-save-write
##   godot --path godot --script res://scripts/dev/test_farm_pause_save_window.gd -- --uf-farm-pause-save-cold
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WITNESS := "user://farm-pause-save-witness.json"
const BERRY := "food.berry"
var game: Node
var hud: Node
var total := 0
var passed := 0
var expected_total := 10
var cold_phase := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String, detail: String = "") -> bool:
	total += 1
	if value:
		passed += 1
	print("FARM_PAUSE_SAVE %s %s%s" % ["PASS" if value else "FAIL", label,
		(" " + detail) if detail != "" else ""])
	return value


func finish() -> void:
	print("UF_FARM_PAUSE_SAVE phase=%s passed=%d total=%d expected=%d" % [
		"cold" if cold_phase else "write", passed, total, expected_total])
	quit(0 if passed == total and total == expected_total else 1)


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


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT) -> void:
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


func act(tile: Vector2i, action: String) -> bool:
	hud.call("close_context_menu")
	var i := row_index(await open_site(tile), action)
	if i < 0:
		return false
	await click_row(i)
	return true


func mask_of(settings: Object, tile: Vector2i) -> int:
	return int((settings.get("paused_farm_tiles") as Dictionary).get(tile, 0))


func pick_plots(here: Vector2i, other: Vector2i) -> Array[Vector2i]:
	var plots: Array[Vector2i] = []
	for radius in range(1, 7):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := here + Vector2i(x, y)
				if tile in [here, other] or tile in plots or bool(game.call("has_ground_items", tile)) \
						or not bool(game.call("_plantable_farm_tile", tile)) \
						or not bool((game.call("_plan_adjacent", here, tile, 4, 1024) as Dictionary).get("ok", false)):
					continue
				plots.append(tile)
				if plots.size() == 4:
					return plots
	return plots


func pick_pantry(here: Vector2i, other: Vector2i, plots: Array[Vector2i]) -> Dictionary:
	for radius in range(1, 7):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := here + Vector2i(x, y)
				if tile in [here, other] or tile in plots or bool(game.call("has_ground_items", tile)) \
						or not bool((game.call("building_at", tile) as Dictionary).is_empty()):
					continue
				var placed: Dictionary = game.call("place_building", "wood_food_bin", tile)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.get("id", "")), "tile": tile}
	return {}


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var write_phase := args == PackedStringArray(["--uf-farm-pause-save-write"])
	cold_phase = args == PackedStringArray(["--uf-farm-pause-save-cold"])
	if not (write_phase or cold_phase) or not Guard.exact_native_window("uf-farm-pause-save") \
			or DirAccess.dir_exists_absolute("user://saves") != cold_phase \
			or FileAccess.file_exists(WITNESS) != cold_phase:
		quit(2)
		return
	expected_total = 5 if cold_phase else 10
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if cold_phase:
		if not await click_node("NewGameButton", current_scene):
			finish()
			return
		await frames(8)
		if not await click_node("Load_colony_1", current_scene):
			finish()
			return
	else:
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
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(120)
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	if cold_phase:
		await cold_checks()
	else:
		await write_checks()
	finish()


func write_checks() -> void:
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		ck(false, "new colony has two residents")
		return
	var worker: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var other: Node2D = game.call("_colonist_by_id", str(ids[1]))
	var here: Vector2i = worker.call("world_tile")
	var other_tile: Vector2i = other.call("world_tile")
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), str(job), 0)
		var actor: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", actor)
		actor.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	var plots := pick_plots(here, other_tile)
	if not ck(plots.size() == 4, "four nearby plantable farm plots are available", str(plots)):
		return
	for tile in plots:
		if int(game.call("mark_farm_rect", tile, tile, false)) != 1 \
				or not bool(game.call("debug_set_plant", tile, Plant.BERRY_BUSH, 18.0)):
			ck(false, "fixture can mark and plant each controlled plot")
			return
	var pantry := pick_pantry(here, other_tile, plots)
	var pantry_id := str(pantry.get("id", ""))
	var pantry_tile: Vector2i = pantry.get("tile", Vector2i.ZERO)
	var stocked: bool = not pantry_id.is_empty() \
		and bool((colony.call("add_storage", pantry_id, BERRY, 3) as Dictionary).get("ok", false)) \
		and int(colony.call("storage_total", pantry_id, BERRY)) == 3
	if not ck(stocked, "controlled pantry starts with three stored berries", pantry_id):
		return
	var clear: Vector2i = plots[0]
	var sow_only: Vector2i = plots[1]
	var harvest_only: Vector2i = plots[2]
	var both: Vector2i = plots[3]
	if not ck(await act(sow_only, "farm_pause_tile") and mask_of(settings, sow_only) == 1,
			"real right-click menu pauses automatic sowing on the second plot"):
		return
	var slot := str(game.call("session_slot"))
	var save_path := "user://saves/%s/world.json" % slot
	await key(KEY_F5)
	await frames(12)
	if not ck(bool(game.call("last_save_ok")) and FileAccess.file_exists(save_path),
			"first F5 writes the initial checkpoint without harvest pauses", str(game.call("last_save_error"))):
		return
	var old_sha := FileAccess.get_sha256(save_path)
	if not ck(await act(harvest_only, "farm_pause_harvest_tile") and mask_of(settings, harvest_only) == 2,
			"real right-click menu pauses automatic harvest on the third plot"):
		return
	if not ck(await act(both, "farm_pause_tile") and await act(both, "farm_pause_harvest_tile") \
			and mask_of(settings, both) == 3,
			"two real right-click menu actions pause both sowing and harvest on the fourth plot"):
		return
	var exact_masks: bool = mask_of(settings, clear) == 0 and mask_of(settings, sow_only) == 1 \
		and mask_of(settings, harvest_only) == 2 and mask_of(settings, both) == 3 \
		and (settings.get("paused_farm_tiles") as Dictionary).size() == 3
	if not ck(exact_masks, "four plots cover no pause, sow-only, harvest-only and both pauses",
			str(settings.get("paused_farm_tiles"))):
		return
	hud.call("close_context_menu")
	await key(KEY_F5)
	await frames(12)
	var save_ok := bool(game.call("last_save_ok"))
	var save_error := str(game.call("last_save_error"))
	var new_sha := FileAccess.get_sha256(save_path)
	if not save_ok:
		print("FARM_PAUSE_SAVE second F5 refused; old checkpoint intact=", new_sha == old_sha,
			" old_sha=", old_sha, " error=", save_error)
	ck(save_ok and save_error == "", "second F5 saves harvest-only and both-pause plots", save_error)
	ck(save_ok and not new_sha.is_empty() and new_sha != old_sha,
			"verified new checkpoint replaces the prior save", str([old_sha, new_sha]))
	var plots_data: Array = []
	for tile in plots:
		var info: Dictionary = game.call("plant_info", tile)
		plots_data.append({"x": tile.x, "y": tile.y, "mask": mask_of(settings, tile),
			"species": int(info.get("species", 0)), "mature": bool(info.get("mature", false))})
	var witness := {
		"pid": OS.get_process_id(), "slot": slot, "old_sha": old_sha, "sha": new_sha,
		"pantry": pantry_id, "px": pantry_tile.x, "py": pantry_tile.y,
		"berries": int(colony.call("storage_total", pantry_id, BERRY)),
		"plots": plots_data,
	}
	var wrote := false
	if save_ok:
		var f := FileAccess.open(WITNESS, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(witness))
			f.close()
			wrote = FileAccess.file_exists(WITNESS)
	ck(save_ok and wrote, "private witness records the exact saved checkpoint for the cold process")


func cold_checks() -> void:
	var file := FileAccess.open(WITNESS, FileAccess.READ)
	var parsed: Variant = JSON.parse_string(file.get_as_text()) if file != null else null
	var witness: Dictionary = parsed if parsed is Dictionary else {}
	var loaded: Variant = game.get("session_autoload_result")
	var slot := str(witness.get("slot", ""))
	var save_path := "user://saves/%s/world.json" % slot
	var sha := FileAccess.get_sha256(save_path)
	var settings: Object = game.get("work_settings")
	var colony: Object = game.call("colony_object")
	var load_ok: bool = loaded is Dictionary and bool((loaded as Dictionary).get("ok", false))
	ck(not witness.is_empty() and int(witness.get("pid", 0)) != OS.get_process_id() \
			and str(game.call("session_slot")) == slot and load_ok,
			"independent process enters the recorded colony through formal Continue",
			"slot=%s loaded=%s" % [str(game.call("session_slot")), load_ok])
	ck(not sha.is_empty() and sha == str(witness.get("sha", "")),
			"cold Continue reads the exact written checkpoint without rewriting it", str([sha, witness.get("sha", "")]))
	var pantry := str(witness.get("pantry", ""))
	var pantry_tile := Vector2i(int(witness.get("px", 0)), int(witness.get("py", 0)))
	var pantry_ok: bool = not pantry.is_empty() and colony != null \
		and bool(game.call("is_building_complete", pantry)) \
		and colony.call("building_origin", pantry) == pantry_tile \
		and int(colony.call("storage_total", pantry, BERRY)) == int(witness.get("berries", -1)) \
		and int(witness.get("berries", 0)) == 3
	ck(pantry_ok, "original pantry, its tile and all three berries survive cold Continue", pantry)
	var rows: Variant = witness.get("plots", [])
	var marks_ok: bool = settings != null and rows is Array and (rows as Array).size() == 4 \
		and (settings.get("farm_marks") as Dictionary).size() == 4
	var states_ok := true
	if rows is Array:
		for row_v in rows:
			var row: Dictionary = row_v as Dictionary
			var tile := Vector2i(int(row.get("x", 0)), int(row.get("y", 0)))
			var mask := int(row.get("mask", 0))
			marks_ok = marks_ok and (settings.get("farm_marks") as Dictionary).has(tile)
			var info: Dictionary = game.call("plant_info", tile)
			marks_ok = marks_ok and bool(info.get("available", false)) \
				and int(info.get("species", 0)) == int(row.get("species", -1)) \
				and bool(info.get("mature", false)) == bool(row.get("mature", false))
			states_ok = states_ok and int((settings.get("paused_farm_tiles") as Dictionary).get(tile, 0)) == mask \
				and bool(settings.call("farm_pause_active", tile, Settings.FARM_PAUSE_SOW)) == ((mask & Settings.FARM_PAUSE_SOW) != 0) \
				and bool(settings.call("farm_pause_active", tile, Settings.FARM_PAUSE_HARVEST)) == ((mask & Settings.FARM_PAUSE_HARVEST) != 0)
	ck(marks_ok, "all four farm plots and their ripe crops survive cold Continue")
	ck(states_ok and (settings.get("paused_farm_tiles") as Dictionary).size() == 3,
			"no pause, sow-only, harvest-only and both-pause states match after cold Continue",
			str(settings.get("paused_farm_tiles")) if settings != null else "")
