extends SceneTree

## Native resident rename modal with real stable identity and named dispatch check.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("RESIDENT_RENAME %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RESIDENT_RENAME passed=%d total=%d" % [passed, total])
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


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-resident-rename.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-resident-rename-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Roster := preload("res://scripts/world/population_roster.gd")
const NEW_NAME := "阿岚"


func native_key(window: Window, code: Key, text_code: int = 0, control: bool = false) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.unicode = text_code
		event.ctrl_pressed = control
		event.pressed = pressed
		window.push_input(event, true)
		await process_frame


func enter_name(window: Window, content: String) -> void:
	await native_key(window, KEY_A, 0, true)
	for i in content.length():
		await native_key(window, KEY_NONE, content.unicode_at(i))


func open_rename(resident: Node2D) -> ConfirmationDialog:
	hud.call("close_context_menu")
	game.call("debug_move_camera", resident.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * resident.global_position, MOUSE_BUTTON_RIGHT)
	var row := row_index(hud.call("context_menu_actions"), "rename_resident")
	if row < 0:
		return null
	await click_row(row)
	await frames(12)
	return game.get_node_or_null("ResidentRenameDialog") as ConfirmationDialog


func named_chop_uses_name(actor: Node2D, name: String) -> bool:
	var here: Vector2i = actor.call("world_tile")
	for tile_value in game.call("debug_active_tree_tiles"):
		var tile: Vector2i = tile_value
		if tile.distance_squared_to(here) > 64:
			continue
		var offer: Dictionary = game.call("_tree_chop_offer", tile)
		if offer.has("error"):
			continue
		game.call("debug_move_camera", World.tile_center_world(tile))
		await frames(8)
		await mouse(point(tile), MOUSE_BUTTON_RIGHT)
		for row: Dictionary in hud.call("context_menu_actions"):
			if row.get("id") == "chop_tree" and str(row.get("label", "")).contains(name):
				hud.call("close_context_menu")
				return true
		hud.call("close_context_menu")
	return false


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-resident-rename"]) \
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
	for frame in 250:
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
	var other_id := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var colony: Object = game.call("colony_object")
	var old: Dictionary = colony.call("population_member", id)
	var other_before: Dictionary = colony.call("population_member", other_id)
	var role: String = game.call("work_profile_of", id)
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var here: Vector2i = actor.call("world_tile")
	var queued := false
	var planned := Vector2i.ZERO
	for offset in [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]:
		var tile: Vector2i = here + offset
		if bool(game.call("command_selected_move", World.tile_center_world(tile))):
			planned = tile
			queued = true
			break
	if not queued:
		finish()
		return
	var dialog := await open_rename(actor)
	var name_edit: LineEdit = (dialog.find_child("ResidentNameEdit", true, false) as LineEdit) if is_instance_valid(dialog) else null
	if not ck(name_edit != null and dialog.visible and name_edit.text == str(old.name) \
			and str(game.call("selected_colonist_id")) == id,
			"real right click opens the focused resident name dialog with that specific current name"):
		finish()
		return
	await enter_name(dialog, "  ")
	await native_key(dialog, KEY_ENTER)
	await frames(8)
	var error := dialog.find_child("ResidentNameError", true, false) as Label
	if not ck(is_instance_valid(dialog) and dialog.visible and error != null and not error.text.is_empty() \
			and colony.call("population_member", id) == old,
			"a submitted blank name stays in the dialog and never replaces the existing identity"):
		finish()
		return
	await enter_name(dialog, "不保存")
	await native_key(dialog, KEY_ESCAPE)
	await frames(12)
	if not ck(game.get_node_or_null("ResidentRenameDialog") == null and colony.call("population_member", id) == old \
			and colony.call("population_member", other_id) == other_before,
			"Escape is a real cancellation and alters neither resident"):
		finish()
		return
	dialog = await open_rename(actor)
	if not is_instance_valid(dialog):
		finish()
		return
	await enter_name(dialog, "  " + NEW_NAME + "  ")
	await native_key(dialog, KEY_ENTER)
	await frames(20)
	var renamed: Dictionary = colony.call("population_member", id)
	if not ck(renamed.get("name") == NEW_NAME and renamed.get("id") == id \
			and renamed.get("origin") == old.get("origin") and renamed.get("joined_at") == old.get("joined_at") \
			and str(game.call("work_profile_of", id)) == role and bool(actor.get("has_move_target")) \
			and actor.get("path_goal_tile") == planned and colony.call("population_member", other_id) == other_before,
			"Chinese keyboard input persists only the trimmed display name and preserves job identity and existing movement"):
		finish()
		return
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	await frames(24)
	var world_record: Dictionary = colony.call("serialize")
	var roster := Roster.new()
	var names_round_trip := roster.deserialize(world_record.get("population", [])) \
		and roster.member(id).get("name") == NEW_NAME and roster.member(other_id) == other_before
	var inspected := str(hud.call("inspect_text")).contains(NEW_NAME)
	var named_job := await named_chop_uses_name(actor, NEW_NAME)
	ck(names_round_trip and inspected and named_job,
		"record decode, actual inspection and real named tree action show the changed name")
	finish()
