extends SceneTree

## Actual build menu and viewport inputs; no simulated frame between choosing and clicking.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
var game: Node
var hud: Node
var passed := 0
var total := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.pressed = down
		e.keycode = code
		e.physical_keycode = code
		root.push_input(e, true)

func click(pos: Vector2) -> void:
	var m := InputEventMouseMotion.new()
	m.position = pos
	m.global_position = pos
	root.push_input(m, true)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = pos
		e.global_position = pos
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		root.push_input(e, true)

func item(parent: Node, name_: String) -> Button:
	return parent.find_child(name_, true, false) as Button

func press(parent: Node, name_: String) -> bool:
	var b := item(parent, name_)
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	click(b.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	passed += int(ok)
	print("UF_KEY_BUILD ", "PASS " if ok else "FAIL ", label)
	return ok

func status() -> Dictionary:
	return game.call("architect_status")

func aim(type: String) -> Variant:
	var colonist := game.get_node("Colonists").get_child(0)
	var here: Vector2i = colonist.call("world_tile")
	var owner: Object = game.call("colony_object")
	for dy in range(-5, 6):
		for dx in range(-5, 6):
			var tile := here + Vector2i(dx,dy)
			var visible := true
			for cell in Buildings.footprint_cells(type, tile):
				visible = visible and int(game.call("tile_state", cell)) == World.VISIBLE
			if visible and (owner.call("can_place", type, tile) as Dictionary).get("ok", false):
				game.call("debug_move_camera", World.tile_center_world(tile))
				await frames(4)
				return tile
	return null

func finish() -> void:
	print("UF_KEY_BUILD result=", passed, "/", total)
	quit(0 if passed == total and total == 10 else 1)

func run() -> void:
	root.size = Vector2i(900, 600)
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-build-key"]) \
			or (Guard.exact_home("uf-build-key.") == "" and not Guard.exact_native_window("uf-build-key")) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn")
	await frames(25)
	if not press(current_scene, "ColoniesButton"):
		finish()
		return
	await frames(10)
	if not press(current_scene, "CreateColony"):
		finish()
		return
	for _i in 300:
		await process_frame
		if current_scene != null and current_scene.has_method("session_slot"):
			break
	game = current_scene
	if not check(game != null and game.has_method("session_slot"), "official fresh colony"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(75)
	var tile: Variant = await aim("wood_food_bin")
	if not check(tile is Vector2i, "legal food bin site on visible map"):
		finish()
		return
	press(hud, "BuildButton")
	await frames(18)
	press(hud, "Category_function")
	await frames(18)
	var selected := false
	for _i in (status().get("rows", []) as Array).size():
		if (status()["selected"] as Dictionary).get("type_id") == "wood_food_bin":
			selected = true
			break
		key(KEY_DOWN)
	if not check(selected, "keyboard points at Food Bin"):
		finish()
		return
	var panel := hud.get_node("ArchitectPanel/Menu") as Control
	var pos := root.get_canvas_transform() * World.tile_center_world(tile)
	var m := InputEventMouseMotion.new()
	m.position = pos
	m.global_position = pos
	root.push_input(m, true)
	var hover := root.gui_get_hovered_control()
	if not check(hover != null and panel.is_ancestor_of(hover), "map target was covered by real menu"):
		print("hover=",hover," pos=",pos," rect=",panel.get_global_rect())
		finish()
		return
	var before: int = (game.call("blueprint_ids") as Array).size()
	key(KEY_ENTER)
	check(status().get("type_id") == "wood_food_bin" and not panel.is_visible_in_tree(), "Enter hides menu before next input")
	click(pos)
	var b: Dictionary = game.call("building_at", tile)
	check(b.get("type") == "wood_food_bin" and b.get("state") == "blueprint" and (game.call("blueprint_ids") as Array).size() == before + 1, "immediate former-menu click places exactly the food bin")
	key(KEY_ESCAPE)
	await frames(18)
	check(status().get("state") == "menu" and panel.is_visible_in_tree(), "cancel placement reopens menu")
	press(hud, "Category_zones")
	await frames(18)
	key(KEY_9)
	check(status().get("state") == "menu" and panel.is_visible_in_tree(), "absent ninth zone row does not dismiss menu")
	press(hud, "Category_structure")
	await frames(18)
	var rows: Array = status().get("rows", [])
	var type: String = rows[0].get("type_id")
	key(KEY_1)
	check(status().get("type_id") == type and not panel.is_visible_in_tree(), "valid digit selects first building and hides menu immediately")
	key(KEY_ESCAPE)
	await frames(18)
	var row := item(hud, "Building_" + type)
	check(row != null and press(hud, "Building_" + type) and status().get("type_id") == type and not panel.is_visible_in_tree(), "mouse selection remains a normal actionable menu row")
	finish()
