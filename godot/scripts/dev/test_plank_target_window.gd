extends SceneTree

## Legacy-shape four-plank save, explicit native increase, real production and separate Continue.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Terrain := preload("res://scripts/world/chunk_generator.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const O := Vector2i(18,18)
const SHOP := O + Vector2i(3,0)
const BACKUP := O + Vector2i(3,4)
const STORE := O + Vector2i(0,3)
const PLANK := Items.ID_WOOD_PLANK
const LOG := Items.ID_WOOD_LOG
const WORLD_PATH := "res://scenes/game/colony_world.tscn"
const SLOT := "default"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0
var expected := 2
var colony: Object


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("PLANK_TARGET %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PLANK_TARGET_STAGE %d" % stage)
	print("UF_PLANK_TARGET passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == expected else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-plank-target.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-plank-target-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not exact_window():
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var change := "--change-target" in args
	var verify := "--verify-target" in args
	if change or verify:
		expected = 4 if change else 2
		if not Launch.stage_continue(root,SLOT).ok:
			finish()
			return
	else:
		if DirAccess.dir_exists_absolute("user://saves") or not Launch.stage_new(root,{},true).ok:
			finish()
			return
	if change_scene_to_file(WORLD_PATH) != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused",true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	for _i in 500:
		if bool(game.call("chunk_active",Vector2i.ZERO)) and not bool(game.call("actor_location_restore_pending")):
			break
		await process_frame
	colony = game.call("colony_object")
	if colony == null or not bool(game.call("chunk_active",Vector2i.ZERO)):
		finish()
		return
	if change:
		await change_lane()
	elif verify:
		await verify_lane()
	else:
		await seed_lane()


func id_at(tile: Vector2i) -> String:
	var record: Dictionary = game.call("building_at",tile)
	return str(record.get("id",""))


func fixture(type_id: String, tile: Vector2i) -> String:
	var row: Dictionary = game.call("place_building",type_id,tile)
	return str(row.get("id","")) if bool(row.get("ok",false)) else ""


func action(tile: Vector2i, action_id: String) -> bool:
	var rows := await open_site(tile)
	var row := row_index(rows,action_id)
	if row < 0:
		await key(KEY_ESCAPE)
		return false
	await click_row(row)
	return true


func total_planks(workshop: String) -> int:
	var count: int = colony.call("storage_total_all",PLANK)
	var residents: Array = game.call("_living_ids")
	for id: String in residents:
		var cargo: Dictionary = colony.call("cargo_of",id)
		if cargo.get("item_type_id","") == PLANK:
			count += int(cargo.get("count",0))
	var middle: Vector2i = colony.call("building_interact_tile",workshop)
	for y in range(-1,2):
		for x in range(-1,2):
			var n := int(game.call("ground_item_count",middle+Vector2i(x,y),PLANK))
			if n < 0:
				return -1
			count += n
	return count


func stop_work(residents: Array) -> void:
	for id: String in residents:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority",id,job,0)
		var worker: Node2D = game.call("_colonist_by_id",id)
		game.call("_release_auto",worker)
		worker.call("stop")
		game.call("debug_set_food",id,90.0)


func seed_lane() -> void:
	var ids: Array = game.call("_living_ids")
	if ids.size()!=2:
		finish()
		return
	var chunk: Object = game.call("chunk_data",Vector2i.ZERO)
	for x in range(12,28):
		for y in range(12,28):
			var tile := Vector2i(x,y)
			chunk.call("set_tile",tile,Terrain.TERRAIN_GRASS)
			game.call("debug_set_tree",tile,0,0)
			game.call("debug_set_surface_ore",tile,0,0)
	stop_work(ids)
	game.call("teleport_colonist",0,World.tile_center_world(O))
	game.call("teleport_colonist",1,World.tile_center_world(O+Vector2i(0,5)))
	game.get("fog").call("refresh_visible")
	var shop := fixture(Buildings.TYPE_WOOD_WORKSHOP,SHOP)
	var backup := fixture(Buildings.TYPE_WOOD_WORKSHOP,BACKUP)
	var store_id := fixture(Buildings.TYPE_WOOD_STORAGE,STORE)
	if [shop,backup,store_id].has(""):
		finish()
		return
	# The fixture writes the same unchanged save shape as the old four-only
	# behavior. Research itself is precondition data, not retested here.
	var credited: Dictionary = game.call("debug_credit_research",Research.TECH_STOCK_PLANNING,6.0)
	var logs: Dictionary = colony.call("add_storage",store_id,LOG,8)
	var boards: Dictionary = colony.call("add_storage",store_id,PLANK,4)
	var enabled: bool = bool(colony.call("set_plank_reserve",shop))
	var record: Dictionary = colony.call("get_building",shop)
	if not ck(bool(credited.get("completed",false)) and int(logs.get("accepted",0))==8 and int(boards.get("accepted",0))==4 \
		and enabled and record.get("output_reserve",{}) == {"item":PLANK,"target":4} \
		and not bool(colony.call("has_output_reserve",backup)),
		"old-shape explicit four-plank reserve is saved with four physical units and no second owner"):
		finish()
		return
	stage=1
	await key(KEY_F5)
	await frames(12)
	ck(bool(game.call("last_save_ok")) and FileAccess.file_exists("user://saves/default/world.json"),
		"actual F5 writes the old-shape slot for a fresh process")
	stage=2
	finish()


func change_lane() -> void:
	var shop := id_at(SHOP)
	var backup := id_at(BACKUP)
	var store_id := id_at(STORE)
	stage=2
	if not ck(not shop.is_empty() and not backup.is_empty() and not store_id.is_empty() \
		and int(colony.call("plank_reserve_target",shop))==4 and total_planks(shop)==4 \
		and int(colony.call("storage_total",store_id,LOG))==8 and bool(colony.call("production_enabled",shop)),
		"real fresh Continue recognizes unchanged four-target save without creating stock"):
		finish()
		return
	stage=3
	var clicked := await action(SHOP,"plank_reserve_change")
	var offered_elsewhere := await open_site(BACKUP)
	var exclusive := row_index(offered_elsewhere,"plank_reserve_start")==-1 and row_index(offered_elsewhere,"plank_reserve_change")==-1 \
		and row_index(offered_elsewhere,"production_4")>=0
	await key(KEY_ESCAPE)
	if not ck(clicked and int(colony.call("plank_reserve_target",shop))==8 and exclusive \
		and not bool(colony.call("has_output_reserve",backup)) and total_planks(shop)==4 \
		and int(colony.call("storage_total",store_id,LOG))==8,"one explicit native control sets eight without moving inventory or enabling another workshop"):
		finish()
		return
	stage=4
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var actor := str(ids[0])
	game.call("set_work_priority",actor,Settings.JOB_PRODUCTION,4)
	game.call("set_work_priority",actor,Settings.JOB_HAULING,4)
	game.call("set_simulation_paused",false)
	for _i in 3300:
		if int(colony.call("storage_total_all",PLANK))==8:
			break
		await process_frame
	await frames(210)
	game.call("set_simulation_paused",true)
	if not ck(total_planks(shop)==8 and int(colony.call("storage_total_all",PLANK))==8 \
		and int(colony.call("storage_total",store_id,LOG))==4 \
		and not bool(colony.call("production_enabled",backup)),
		"real production and hauling add four planks, then stop without consuming a fifth log"):
		finish()
		return
	stage=5
	var paused := await action(SHOP,"production_toggle")
	await key(KEY_F5)
	await frames(12)
	ck(paused and bool(game.call("last_save_ok")) and not bool(colony.call("production_enabled",shop)) \
		and int(colony.call("plank_reserve_target",shop))==8,"ordinary pause and F5 store the actual eight target")
	stage=6
	finish()


func verify_lane() -> void:
	var shop := id_at(SHOP)
	var store_id := id_at(STORE)
	stage=6
	if not ck(not shop.is_empty() and not store_id.is_empty() and int(colony.call("plank_reserve_target",shop))==8 \
		and total_planks(shop)==8 and not bool(colony.call("production_enabled",shop)),
		"second fresh Continue keeps the actual eight target, eight units, and paused intent"):
		finish()
		return
	stage=7
	var lowered := await action(SHOP,"plank_reserve_change")
	await frames(30)
	ck(lowered and int(colony.call("plank_reserve_target",shop))==4 \
		and total_planks(shop)==8 and int(colony.call("storage_total",store_id,LOG))==4 \
		and not bool(colony.call("production_enabled",shop)),
		"lowering the target does not discard any items or unpause the order")
	stage=8
	finish()
