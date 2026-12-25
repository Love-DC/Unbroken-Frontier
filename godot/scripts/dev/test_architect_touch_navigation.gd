extends SceneTree

## Input.parse_input_event exercises the engine's touch-to-mouse path, unlike
## calling button signals or injecting only mouse events into the viewport.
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

func tap(at: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventScreenTouch.new()
		e.index = 0
		e.position = at
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await frames(2)
	await frames(3)

func press(parent: Node, name_: String) -> bool:
	var b := parent.find_child(name_, true, false) as Button
	if not is_instance_valid(b) or not b.is_visible_in_tree() or b.disabled:
		return false
	var scroller := b.get_parent().get_parent() as ScrollContainer
	var center := b.get_global_rect().get_center()
	if not root.get_visible_rect().has_point(center) or (scroller and not scroller.get_global_rect().has_point(center)):
		print("offscreen ",name_," ",center," ",scroller.get_global_rect() if scroller else Rect2())
		return false
	await tap(center)
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	passed += int(ok)
	print("UF_TOUCH ", "PASS " if ok else "FAIL ", label)
	return ok

func status() -> Dictionary:
	return game.call("architect_status")

func legal_tile(type: String) -> Variant:
	var resident := game.get_node("Colonists").get_child(0)
	var here: Vector2i = resident.call("world_tile")
	var owner: Object = game.call("colony_object")
	for dy in range(-5,6):
		for dx in range(-5,6):
			var tile := here + Vector2i(dx,dy)
			var visible := true
			for cell in Buildings.footprint_cells(type,tile):
				visible = visible and int(game.call("tile_state",cell)) == World.VISIBLE
			if visible and bool((owner.call("can_place",type,tile) as Dictionary).get("ok",false)):
				return tile
	return null

func count_sites() -> int:
	return (game.call("blueprint_ids") as Array).size()

func finish() -> void:
	print("UF_TOUCH result=", passed, "/", total, " viewport=", root.get_visible_rect().size)
	quit(0 if passed == total and total == 15 else 1)

func run() -> void:
	if Guard.exact_home("uf-touch-nav.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var size := Vector2i(844,390) if "--phone" in args else Vector2i(900,600)
	root.size = size
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn")
	await frames(30)
	if not check(root.get_visible_rect().size.is_equal_approx(Vector2(size)) and await press(current_scene,"ColoniesButton"),"sized viewport and tap Colonies"):
		finish()
		return
	await frames(8)
	if not check(await press(current_scene,"CreateColony"),"tap create new colony"):
		finish()
		return
	for _i in 300:
		await process_frame
		if current_scene != null and current_scene.has_method("session_slot"):
			break
	game = current_scene
	if not check(game != null and game.has_method("session_slot"),"entered formal world"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(55)
	var before := count_sites()
	if not check(await press(hud,"BuildButton") and status().get("state") == "menu","tap Build opens architect"):
		finish()
		return
	if not check(await press(hud,"Category_structure") and await press(hud,"Building_copper_isolator") and status().get("type_id") == "copper_isolator","tap category then circuit isolator"):
		finish()
		return
	if not check(await press(hud,"ArchitectBack") and status().get("state") == "menu" and count_sites() == before,"back exits preview without placing"):
		finish()
		return
	if not check(await press(hud,"ArchitectClose") and status().get("state") == "closed" and count_sites() == before,"close menu without placement or world command"):
		finish()
		return
	if not check(await press(hud,"BuildButton") and await press(hud,"Category_function") and await press(hud,"Building_basic_generator") and status().get("type_id") == "basic_generator","reopen and pick different building"):
		finish()
		return
	var tile: Variant = legal_tile("basic_generator")
	if not check(tile is Vector2i,"find legal visible generator site"):
		finish()
		return
	# Move the camera only for fixture positioning, so the tile is physically
	# to the right of the HUD rather than beneath the placement panel.
	var desired := Vector2(size.x * 0.70, size.y * 0.69)
	var camera_point := World.tile_center_world(tile) - root.get_canvas_transform().basis_xform_inv(desired - Vector2(size)/2)
	game.call("debug_move_camera", camera_point)
	await frames(5)
	var at := root.get_canvas_transform() * World.tile_center_world(tile)
	await tap(at)
	var building: Dictionary = game.call("building_at",tile)
	print("UF_TOUCH world tap ",at," tile=",tile," expected=basic_generator actual=",building.get("type","none"), " count=",count_sites()," from=",before)
	check(building.get("type") == "basic_generator" and count_sites() == before+1,"one touch commits exactly one requested blueprint")
	await tap(at)
	check(count_sites() == before+1,"repeated touch on occupied tile does not duplicate blueprint")
	check(await press(hud,"ArchitectBack") and await press(hud,"ArchitectClose") and status().get("state") == "closed" and count_sites() == before+1,"back then close retains placed generator")
	await key(KEY_B)
	check(status().get("state") == "menu","desktop B opens the same menu")
	await key(KEY_ENTER)
	check(status().get("state") == "placing","desktop Enter still selects")
	var mouse := InputEventMouseButton.new()
	mouse.position = at
	mouse.global_position = at
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = true
	root.push_input(mouse,true)
	mouse = mouse.duplicate() as InputEventMouseButton
	mouse.pressed = false
	root.push_input(mouse,true)
	var returned: bool = status().get("state") == "menu"
	await key(KEY_ESCAPE)
	check(returned and status().get("state") == "closed" and count_sites() == before+1,"desktop right-click then Esc back out without placing")
	finish()

func key(code: Key) -> void:
	for down in [true,false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e,true)
		await frames(2)
