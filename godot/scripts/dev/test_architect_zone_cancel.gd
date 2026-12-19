extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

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

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_ARCHITECT_ZONE_CANCEL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_ARCHITECT_ZONE_CANCEL passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-architect-zone-cancel.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-architect-zone-cancel-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func wait_button(name: String) -> Button:
	var last := Rect2()
	var stable := 0
	for frame in range(160):
		var item := hud.find_child(name, true, false) as Button
		if item != null and item.is_visible_in_tree() and not item.disabled:
			var rect := item.get_global_rect()
			stable = stable + 1 if rect == last else 0
			last = rect
			if stable >= 2 and rect.has_area() and root.get_visible_rect().has_point(rect.get_center()):
				return item
		await process_frame
	return null


func reveal_wall_row() -> bool:
	var panel := hud.find_child("ArchitectPanel", true, false)
	var scroll := panel.get_node_or_null("Menu/Scroll") as ScrollContainer if panel != null else null
	if scroll == null or not scroll.is_visible_in_tree():
		return false
	for step in range(14):
		await frames(3)
		var item := hud.find_child("Building_wood_wall", true, false) as Button
		var clip := scroll.get_global_rect().intersection(root.get_visible_rect())
		if item == null or not item.is_visible_in_tree() or item.disabled or not clip.has_area():
			return false
		var center := item.get_global_rect().get_center()
		if clip.grow(-4.0).has_point(center):
			return true
		var at := clip.get_center()
		var direction := MOUSE_BUTTON_WHEEL_DOWN if center.y >= clip.end.y - 4.0 else MOUSE_BUTTON_WHEEL_UP
		var previous := scroll.scroll_vertical
		await motion(at, at)
		for pressed: bool in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = at
			event.global_position = at
			event.button_index = direction
			event.factor = 1.0
			event.pressed = pressed
			root.push_input(event, true)
			await process_frame
		await frames(3)
		if scroll.scroll_vertical == previous:
			return false
	return false


func click_tool(name: String) -> bool:
	var item := await wait_button(name)
	if item == null:
		return false
	var seen := [false, false]
	var observe := func(event: InputEvent):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			seen[0 if event.pressed else 1] = true
	item.gui_input.connect(observe)
	await click(item.get_global_rect().get_center())
	if is_instance_valid(item):
		item.gui_input.disconnect(observe)
	return bool(seen[0]) and bool(seen[1])


func original_ledger_ok(stock: Dictionary, stock_tile: Vector2i, draft: String) -> bool:
	return stock.size() == 1 and stock.has(stock_tile) and game.call("blueprint_ids") == [draft]


func zone_menu_open() -> bool:
	var status: Dictionary = game.call("architect_status")
	return status.get("category") == "zones" and status.get("state") == "menu"


func blocking_menu_hidden() -> bool:
	var controller := game.get_node("PauseMenuController")
	var menu := controller.get("pause_menu") as CanvasItem
	return menu != null and not menu.visible and not paused and not bool(hud.call("context_menu_open"))


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var settings: Object = game.call("work_settings_object")
	var stock: Dictionary = settings.get("stockpile_tiles")
	var stock_tile := here
	var draft := ""
	for d: Vector2i in [Vector2i(2, 1), Vector2i(-2, 2), Vector2i(-2, -2), Vector2i(2, -2), Vector2i(0, 3), Vector2i(0, -3)]:
		var tile := here + d
		if game.call("tile_state", tile) != World.VISIBLE:
			continue
		if draft.is_empty():
			var made: Dictionary = colony.call("place_blueprint", "wood_wall", tile)
			if bool(made.get("ok", false)):
				draft = str(made.get("id", ""))
				continue
		if stock_tile == here and int(game.call("mark_stockpile_rect", tile, tile, false)) == 1:
			stock_tile = tile
		if not draft.is_empty() and stock_tile != here:
			break
	if draft.is_empty() or stock_tile == here:
		finish()
		return
	var overlay: Node = game.get("_berry_overlay")
	await key(KEY_B)
	if not await click_tool("Category_zones"):
		finish()
		return
	var opened := await click_tool("MarkStockpile")
	if not check(opened and bool(overlay.get("active")) and bool(overlay.get("returns_to_architect"))
			and (game.call("architect_status") as Dictionary).get("state") == "closed"
			and original_ledger_ok(stock, stock_tile, draft),
			"players enter a temporary stockpile tool from the real Zones button"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not check(zone_menu_open() and not bool(overlay.get("active"))
			and blocking_menu_hidden() and bool(game.call("is_simulation_paused"))
			and original_ledger_ok(stock, stock_tile, draft),
			"one Escape returns to Zones without opening Pause or changing marks, blueprints or clock"):
		finish()
		return
	opened = await click_tool("ClearStockpile")
	if not check(opened and bool(overlay.get("active")) and bool(overlay.get("erase"))
			and original_ledger_ok(stock, stock_tile, draft),
			"the returned menu accepts an immediate switch to the real stockpile eraser"):
		finish()
		return
	await click(root.get_visible_rect().get_center() + Vector2(230, 20), MOUSE_BUTTON_RIGHT)
	if not check(zone_menu_open() and not bool(overlay.get("active")) and blocking_menu_hidden()
			and original_ledger_ok(stock, stock_tile, draft),
			"right-click returns the eraser to Zones without opening world context or erasing a mark"):
		finish()
		return
	var category_hit := await click_tool("Category_structure")
	await frames(4)
	var category_status: Dictionary = game.call("architect_status")
	var category_ready: bool = category_hit and category_status.get("state") == "menu" \
		and category_status.get("category") == "structure"
	var revealed := false
	var wall_hit := false
	if category_ready:
		revealed = await reveal_wall_row()
		if revealed:
			wall_hit = await click_tool("Building_wood_wall")
	var status: Dictionary = game.call("architect_status")
	var preview_ready: bool = status.get("state") == "placing" and status.get("type_id") == "wood_wall"
	var clear := blocking_menu_hidden()
	var ledger := original_ledger_ok(stock, stock_tile, draft)
	print("UF_ARCHITECT_SCROLL_STEPS bits=%d%d%d%d%d%d" % [
		int(category_ready), int(revealed), int(wall_hit), int(preview_ready), int(clear), int(ledger)])
	check(category_ready and revealed and wall_hit and preview_ready and clear and ledger,
		"the restored Architect can open a normal wall preview without placing an extra blueprint")
	finish()
