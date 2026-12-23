extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const MARKER_TYPE := "basic_generator"
const MARKER_META := "user://touch-return-qa-witness.json"
var game: Node
var hud: Node
var passed := 0
var total := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for i in n:
		await process_frame

func check(ok: bool, label: String) -> bool:
	total += 1
	passed += int(ok)
	print("UF_TOUCH_SAVE ", "PASS " if ok else "FAIL ", label)
	return ok

func finish(expected: int) -> void:
	print("UF_TOUCH_SAVE ",passed,"/",total," viewport=",root.size)
	quit(0 if passed == total and total == expected else 1)

func tap(at: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = at
		event.pressed = down
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await frames(2)
	await frames(5)

func button(parent: Node, id: String) -> Button:
	return parent.find_child(id,true,false) as Button if is_instance_valid(parent) else null

func press(parent: Node, id: String) -> bool:
	var b := button(parent,id)
	if not is_instance_valid(b) or not b.is_visible_in_tree() or b.disabled:
		print("UF_TOUCH_SAVE no visible enabled ", id)
		return false
	var bounds := b.get_global_rect()
	if not root.get_visible_rect().encloses(bounds):
		print("UF_TOUCH_SAVE offscreen ", id, " ", bounds)
		return false
	await tap(bounds.get_center())
	return true

func world_loaded() -> bool:
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			game = current_scene
			hud = game.get_node("HUD")
			await frames(20)
			return not game.call("load_failed")
		await process_frame
	return false

func pause_menu() -> Control:
	var controller := game.get_node_or_null("PauseMenuController")
	return controller.get("pause_menu") as Control if controller != null else null

func blueprint_site() -> Variant:
	var resident := game.get_node("Colonists").get_child(0)
	var here: Vector2i = resident.call("world_tile")
	var authority: Object = game.call("colony_object")
	for dy in range(-5,6):
		for dx in range(-5,6):
			var tile := here + Vector2i(dx,dy)
			var visible := true
			for cell in Buildings.footprint_cells(MARKER_TYPE,tile):
				visible = visible and int(game.call("tile_state",cell)) == World.VISIBLE
			if visible and bool((authority.call("can_place",MARKER_TYPE,tile) as Dictionary).get("ok",false)):
				return tile
	return null

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var reopen := "--read" in args
	if Guard.exact_home("uf-touch-save.") == "" or (not reopen and (DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists(MARKER_META))):
		quit(2)
		return
	root.size = Vector2i(844,390) if "--844" in args else Vector2i(740,416)
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(32)
	if reopen:
		await read_game()
	else:
		await write_game()

func write_game() -> void:
	if not check(await press(current_scene,"ColoniesButton") and await press(current_scene,"CreateColony") and await world_loaded(),"open official fresh colony entirely by touch"):
		finish(12)
		return
	if not check(not hud.call("guide_visible") or (await press(hud,"GuideStartButton") and not hud.call("guide_visible")),"dismiss first guide using its real button"):
		finish(12)
		return
	var popup := pause_menu()
	var controls := hud.get_node("TimeControls/Buttons")
	var usable := true
	var last_right := 0.0
	for input_button: Control in controls.get_children():
		var bounds := input_button.get_global_rect()
		usable = usable and root.get_visible_rect().encloses(bounds) and bounds.position.x >= last_right
		print("UF_TOUCH_SAVE bounds ",input_button.name," ",bounds)
		last_right = bounds.end.x
	if not check(usable and controls.get_child_count() >= 4, "existing speed controls and Menu fit without overlap"):
		finish(12)
		return
	if not check(await press(hud,"PauseButton") and game.call("is_simulation_paused") and not paused and not popup.is_visible_in_tree(),"ordinary Pause button stops simulation only, no menu"):
		finish(12)
		return
	if not check(await press(hud,"GameMenuButton") and popup.is_visible_in_tree() and paused,"visible Game Menu opens existing pause dialog"):
		finish(12)
		return
	if not check(await press(popup,"CloseButton") and not popup.is_visible_in_tree() and not paused and game.call("is_simulation_paused"),"Resume closes modal and keeps pre-existing simulation pause"):
		finish(12)
		return
	if not check(await press(hud,"BuildButton") and await press(hud,"Category_function") and await press(hud,"Building_basic_generator") and game.call("architect_status").get("type_id") == MARKER_TYPE,"select blueprint by touch"):
		finish(12)
		return
	var tile: Variant = blueprint_site()
	if not check(tile is Vector2i,"fixture finds valid visible placement"):
		finish(12)
		return
	var desired := Vector2(root.size) * Vector2(0.70,0.65)
	var target := World.tile_center_world(tile)
	game.call("debug_move_camera", target - root.get_canvas_transform().basis_xform_inv(desired - Vector2(root.size)/2))
	await frames(5)
	await tap(root.get_canvas_transform() * target)
	var building: Dictionary = game.call("building_at",tile)
	if not check(building.get("type") == MARKER_TYPE and building.get("state") == "blueprint","touch places actual generator blueprint marker"):
		finish(12)
		return
	var exited_architect := false
	if is_instance_valid(button(hud,"ArchitectBack")):
		exited_architect = await press(hud,"ArchitectBack") and await press(hud,"ArchitectClose")
	else:
		exited_architect = await press(hud,"BuildButton")
	if not check(exited_architect and game.call("architect_status").get("state") == "closed","return from architect without keyboard"):
		finish(12)
		return
	var slot: String = game.call("session_slot")
	var witness := FileAccess.open(MARKER_META,FileAccess.WRITE)
	witness.store_string(JSON.stringify({"slot":slot,"x":tile.x,"y":tile.y,"id":(game.call("blueprint_ids") as Array).front()}))
	witness.close()
	if not check(await press(hud,"GameMenuButton") and await press(pause_menu(),"SaveReturnButton"),"tap existing Save and return to main menu button"):
		finish(12)
		return
	for i in 360:
		if is_instance_valid(button(current_scene,"NewGameButton")):
			break
		await process_frame
	var continue_button := button(current_scene,"NewGameButton")
	if not check(continue_button != null and "继续殖民地" in continue_button.text and not paused,"saved session returns to visible Continue"):
		finish(12)
		return
	# End only the disposable QA process, after the player-visible save and
	# return. The small-screen main menu's Exit button is an unrelated issue.
	finish(12)

func read_game() -> void:
	var witness := JSON.parse_string(FileAccess.get_file_as_string(MARKER_META)) as Dictionary
	if not check(not witness.is_empty(),"separate process reads only fixture marker coordinates"):
		finish(5)
		return
	var continue_button := button(current_scene,"NewGameButton")
	if not check(continue_button != null and "继续殖民地" in continue_button.text and await press(current_scene,"NewGameButton"),"tap visible Continue after cold restart"):
		finish(5)
		return
	# Numbered colonies are always explicitly chosen in their existing picker.
	if is_instance_valid(button(current_scene,"Load_"+str(witness.slot))):
		if not await press(current_scene,"Load_"+str(witness.slot)):
			finish(5)
			return
	if not check(await world_loaded() and game.call("session_slot") == witness.slot,"continued same colony slot without hotkeys"):
		finish(5)
		return
	var tile := Vector2i(int(witness.x),int(witness.y))
	var building: Dictionary = game.call("building_at",tile)
	check(building.get("type") == MARKER_TYPE and building.get("state") == "blueprint","actual blueprint persisted in the cold process")
	check((game.call("blueprint_ids") as Array) == [witness.id],"saved blueprint identity exists exactly once")
	if passed != total or "--exit" not in OS.get_cmdline_user_args():
		finish(5)
		return
	if not check(not hud.call("guide_visible") or (await press(hud,"GuideStartButton") and not hud.call("guide_visible")),"guide does not block the actual game menu"):
		finish(9)
		return
	if not check(await press(hud,"GameMenuButton") and paused,"touch opens the existing menu again after load"):
		finish(9)
		return
	if not check(await press(pause_menu(),"ExitButton"),"in-game Exit Game button fits and opens confirmation"):
		finish(9)
		return
	var confirm := pause_menu().find_child("ExitConfirmation",true,false)
	var ok := button(confirm,"ConfirmButton")
	if not check(is_instance_valid(ok) and ok.is_visible_in_tree() and root.get_visible_rect().encloses(ok.get_global_rect()),"touchable confirmation offers actual quit"):
		finish(9)
		return
	print("UF_TOUCH_SAVE ",passed,"/",total," viewport=",root.size," actual_exit_confirmation")
	await press(confirm,"ConfirmButton")
	await create_timer(0.5).timeout
	quit(1)
