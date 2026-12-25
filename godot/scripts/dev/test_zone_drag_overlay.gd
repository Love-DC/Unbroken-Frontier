extends SceneTree

const World := preload("res://scripts/world/exploration_state.gd")
const Grid := preload("res://scripts/world/chunk_coords.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-zone-drag-overlay"
var game: Node
var hud: Node
var total := 0
var passed := 0
var redraw_base := 0
var redraw_outline := 0
var max_pointer_base := 0
var max_pointer_outline := 0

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

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, _label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_ZONE_DRAG_GATE gate=%d passed=%d" % [total, int(ok)])
	return ok


func choose_tool(name: String) -> bool:
	await key(KEY_B)
	var category: Button
	for i in 45:
		category = hud.find_child("Category_zones", true, false) as Button
		if category != null and category.is_visible_in_tree():
			break
		await process_frame
	if category == null or not category.is_visible_in_tree():
		return false
	await click(category.get_global_rect().get_center())
	var tool: Button
	for i in 45:
		tool = hud.find_child(name, true, false) as Button
		if tool != null and tool.is_visible_in_tree():
			break
		await process_frame
	if tool == null or not tool.is_visible_in_tree():
		return false
	await click(tool.get_global_rect().get_center())
	var panel := hud.find_child("ArchitectPanel", true, false) as Control
	for i in 45:
		if panel != null and not panel.is_visible_in_tree():
			return true
		await process_frame
	return false

func _refuse(code: String) -> void:
	print("UF_ZONE_DRAG denied=", code)
	finish()


func finish() -> void:
	print("UF_ZONE_DRAG_COUNTS permanent=%d transient=%d" % [max_pointer_base, max_pointer_outline])
	print("UF_ZONE_DRAG_PARITY passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func native_press(at: Vector2, held: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = at
	ev.global_position = at
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = held
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	if held:
		Input.parse_input_event(ev)
		Input.flush_buffered_events()
	root.push_input(ev, true)
	if not held:
		Input.parse_input_event(ev)
		Input.flush_buffered_events()
	await frames(3)


func _usable_row(home: Vector2i) -> Array[Vector2i]:
	for dy in range(-4, 5):
		for dx in range(-5, 2):
			var row: Array[Vector2i] = []
			for i in range(5):
				var tile := home + Vector2i(dx + i, dy)
				var px := point(World.tile_center_world(tile))
				if not Rect2(300, 110, 475, 275).has_point(px) or not bool(game.call("_stockpile_ground", tile)):
					break
				row.append(tile)
			if row.size() == 5:
				return row
	return []


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-zone-drag-overlay-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		_refuse("profile")
		return
	if change_scene_to_file(MENU) != OK:
		_refuse("menu")
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_refuse("menu")
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_refuse("new_colony")
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_refuse("world")
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(115)
	hud.call("dismiss_guide")
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var home_tile: Vector2i = actor.call("world_tile")
	game.call("debug_move_camera", World.tile_center_world(home_tile) - Vector2(90, 40))
	await frames(10)
	var row := _usable_row(home_tile)
	if row.size() != 5:
		_refuse("ground")
		return
	var overlay: Node2D = game.get("_berry_overlay")
	var drag: Node2D = overlay.get("_drag_outline")
	var settings: Object = game.get("work_settings")
	if drag == null or drag.get_parent() != overlay:
		_refuse("layer")
		return
	overlay.draw.connect(func(): redraw_base += 1)
	drag.draw.connect(func(): redraw_outline += 1)
	var existing: int = game.call("mark_stockpile_rect", row[4], row[4], false)
	await frames(7)
	if not check(existing == 1 and settings.stockpile_tiles.has(row[4]) and redraw_base > 0
			and drag.z_as_relative and drag.z_index == 0 and overlay.z_index == 100, "layer"):
		finish()
		return
	if not await choose_tool("MarkStockpile"):
		_refuse("mark_tool")
		return
	await frames(4)
	var p0 := point(World.tile_center_world(row[0]))
	await motion(p0, p0)
	await native_press(p0, true)
	var before_base := redraw_base
	var before_outline := redraw_outline
	var prev := p0
	for i in range(1, 4):
		var at := point(World.tile_center_world(row[i]))
		await motion(at, prev, true)
		await frames(4)
		prev = at
	max_pointer_base = redraw_base - before_base
	max_pointer_outline = redraw_outline - before_outline
	var real_rect: Rect2 = drag.get("outline")
	var wanted := Rect2(Vector2(row[0]) * float(Grid.TILE_SIZE), Vector2(4 * Grid.TILE_SIZE, Grid.TILE_SIZE))
	check(max_pointer_base == 0 and max_pointer_outline == 3 and real_rect == wanted
		and drag.get("tint") == Color("63b4ff") and settings.stockpile_tiles.size() == 1, "preview")
	var old_base := redraw_base
	await native_press(prev, false)
	await frames(6)
	var accepted: bool = settings.stockpile_tiles.size() == 5
	for tile: Vector2i in row:
		accepted = accepted and settings.stockpile_tiles.has(tile)
	check(accepted and redraw_base > old_base and not (drag.get("outline") as Rect2).has_area(), "committed")
	if not await choose_tool("ClearStockpile"):
		_refuse("erase_tool")
		return
	await motion(p0, prev)
	await native_press(p0, true)
	await motion(prev, p0, true)
	await frames(4)
	check((drag.get("outline") as Rect2).has_area() and drag.get("tint") == Color("ffb684"), "erase preview")
	var prev_base := redraw_base
	await click(prev, MOUSE_BUTTON_RIGHT)
	await native_press(prev, false)
	await frames(6)
	check(not bool(overlay.get("dragging")) and not (drag.get("outline") as Rect2).has_area()
		and settings.stockpile_tiles.size() == 5 and redraw_base == prev_base, "cancelled")
	var cleared: int = game.call("mark_stockpile_rect", row[4], row[4], true)
	await frames(6)
	check(cleared == 1 and settings.stockpile_tiles.size() == 4 and redraw_base > prev_base, "redrawn after legitimate mutation")
	finish()
