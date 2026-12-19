extends SceneTree

## Controlled building/stock start with real research, production, hauling, and cold load.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Terrain := preload("res://scripts/world/chunk_generator.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const S := preload("res://scripts/world/colony_state.gd")
const O := Vector2i(18,18)
const BENCH := O + Vector2i(-4,0)
const SHOP := O + Vector2i(3,0)
const BACKUP := O + Vector2i(3,4)
const STORE := O + Vector2i(0,3)
const USE := O + Vector2i(1,-3)
const PLANK := Items.ID_WOOD_PLANK
const LOG := Items.ID_WOOD_LOG
const WORLD_PATH := "res://scenes/game/colony_world.tscn"
const SLOT := "default"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0
var expected := 6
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
	print("PLANK_RESERVE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PLANK_RESERVE_STAGE %d" % stage)
	print("UF_PLANK_RESERVE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-plank-reserve.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-plank-reserve-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not exact_window():
		quit(2)
		return
	var cold := "--continue-reserve" in OS.get_cmdline_user_args()
	if cold:
		expected = 2
		if not Launch.stage_continue(root, SLOT).ok:
			finish()
			return
	else:
		if DirAccess.dir_exists_absolute("user://saves") or not Launch.stage_new(root, {}, true).ok:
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
	if cold:
		await continue_lane()
	else:
		await new_lane()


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


func new_lane() -> void:
	var population: Array = game.call("_living_ids")
	if population.size()!=2:
		finish()
		return
	var chunk: Object = game.call("chunk_data",Vector2i.ZERO)
	for x in range(12,28):
		for y in range(12,28):
			var at := Vector2i(x,y)
			chunk.call("set_tile",at,Terrain.TERRAIN_GRASS)
			game.call("debug_set_tree",at,0,0)
			game.call("debug_set_surface_ore",at,0,0)
	stop_work(population)
	game.call("teleport_colonist",0,World.tile_center_world(O))
	game.call("teleport_colonist",1,World.tile_center_world(O+Vector2i(0,5)))
	game.get("fog").call("refresh_visible")
	var bench := fixture(Buildings.TYPE_RESEARCH_BENCH,BENCH)
	var shop := fixture(Buildings.TYPE_WOOD_WORKSHOP,SHOP)
	var backup := fixture(Buildings.TYPE_WOOD_WORKSHOP,BACKUP)
	var store_id := fixture(Buildings.TYPE_WOOD_STORAGE,STORE)
	if [bench,shop,backup,store_id].has("") or int(colony.call("add_storage",store_id,LOG,9).get("accepted",0))!=9:
		finish()
		return
	var id := str(population[0])
	var worker: Node2D = game.call("_colonist_by_id",id)
	var legacy := S.new()
	var raw: Dictionary = colony.call("serialize")
	var ready: Array = colony.call("available_research")
	var all: Array = colony.call("available_research",true)
	var rows := await open_site(SHOP)
	if not ck(not raw.research.progress.has(Research.TECH_STOCK_PLANNING) and legacy.deserialize(raw) \
		and Research.required_seconds(Research.TECH_DEEP_DRILLING)==3.0 \
		and Research.required_seconds(Research.TECH_SCANNER)==4.0 and ready==[Research.TECH_DEEP_DRILLING] \
		and all.has(Research.TECH_STOCK_PLANNING) and row_index(rows,"plank_reserve_start")<0 \
		and row_index(rows,"production_4")>=0 and not bool(colony.call("production_enabled",shop)),
		"legacy sparse save loads, old research/orders stay unchanged and reserve stays off before research"):
		finish()
		return
	await key(KEY_ESCAPE)
	stage=1
	if not await choose_actor(worker,id) or not await action(BENCH,"research_optional"):
		finish()
		return
	var ordered: bool = str(worker.get("work_tech"))==Research.TECH_STOCK_PLANNING and str(worker.get("work_kind"))=="research"
	game.call("set_simulation_paused",false)
	for _i in 1300:
		if bool(colony.call("is_unlocked",Research.TECH_STOCK_PLANNING)):
			break
		await process_frame
	game.call("set_simulation_paused",true)
	if not ck(ordered and bool(colony.call("is_unlocked",Research.TECH_STOCK_PLANNING)) \
		and is_equal_approx(float(colony.call("progress_of",Research.TECH_STOCK_PLANNING)),6.0) \
		and not bool(colony.call("is_unlocked",Research.TECH_DEEP_DRILLING)) \
		and not bool(colony.call("production_enabled",shop)),
		"selected worker walks to the bench and completes only the optional 6-second project without starting production"):
		finish()
		return
	stage=2
	if not await action(SHOP,"production_4") or not await action(SHOP,"production_toggle"):
		finish()
		return
	rows = await open_site(SHOP)
	var preserved: bool = row_index(rows,"plank_reserve_start")<0 and int(colony.call("production_remaining",shop))==4
	await key(KEY_ESCAPE)
	if not await action(SHOP,"discard_paused_batch") or not await action(SHOP,"plank_reserve_start"):
		finish()
		return
	rows = await open_site(BACKUP)
	var exclusive: bool = row_index(rows,"plank_reserve_start")<0 and row_index(rows,"production_4")>=0
	await key(KEY_ESCAPE)
	if not ck(preserved and exclusive and bool(colony.call("has_output_reserve",shop)) \
		and not bool(colony.call("has_output_reserve",backup)) and int(colony.call("storage_total",store_id,LOG))==9,
		"only the explicit reserve starts, without replacing a finite bill or allowing a second owner"):
		finish()
		return
	stage=3
	game.call("set_work_priority",id,Settings.JOB_PRODUCTION,4)
	game.call("set_work_priority",id,Settings.JOB_HAULING,4)
	game.call("set_simulation_paused",false)
	for _i in 3200:
		if int(colony.call("storage_total",store_id,PLANK))==4:
			break
		await process_frame
	await frames(210)
	game.call("set_simulation_paused",true)
	if not ck(total_planks(shop)==4 and int(colony.call("storage_total",store_id,PLANK))==4 \
		and int(colony.call("storage_total",store_id,LOG))==5 and bool(colony.call("production_enabled",shop)),
		"four physically produced planks reach storage; keeping the order enabled does not start a fifth"):
		finish()
		return
	stage=4
	# Seed three delivered units in a controlled partially paid ordinary blueprint;
	# its only remaining unit must be removed from the actual reserve by a worker.
	var baseline: Dictionary = colony.call("place_blueprint",Buildings.TYPE_WOOD_STOREHOUSE,USE)
	var site := str(baseline.get("id",""))
	if not bool(baseline.get("ok",false)) or int(colony.call("deliver_material",site,PLANK,3).get("accepted",0))!=3:
		finish()
		return
	game.call("set_work_priority",id,Settings.JOB_CONSTRUCTION,4)
	game.call("set_simulation_paused",false)
	for _i in 2400:
		if bool(game.call("is_building_complete",site)) and total_planks(shop)==4 \
			and int(colony.call("storage_total",store_id,LOG))==4:
			break
		await process_frame
	await frames(210)
	game.call("set_simulation_paused",true)
	if not ck(bool(game.call("is_building_complete",site)) and int(colony.call("delivered_of",site).get(PLANK,0))==4 \
		and total_planks(shop)==4 and int(colony.call("storage_total",store_id,LOG))==4,
		"ordinary building work physically uses the missing one plank, and the reserve makes exactly one replacement"):
		finish()
		return
	stage=5
	var paused := await action(SHOP,"production_toggle")
	await key(KEY_F5)
	await frames(12)
	ck(paused and not bool(colony.call("production_enabled",shop)) and bool(colony.call("has_output_reserve",shop)) \
		and bool(game.call("last_save_ok")),"ordinary pause retains the setting and F5 writes the real save")
	stage=6
	finish()


func continue_lane() -> void:
	var shop := id_at(SHOP)
	var store_id := id_at(STORE)
	var scope: Dictionary = colony.call("get_building",shop)
	stage=6
	if not ck(not shop.is_empty() and not store_id.is_empty() and bool(colony.call("is_unlocked",Research.TECH_STOCK_PLANNING)) \
		and scope.get("output_reserve",{}) == {"item":PLANK,"target":4} \
		and not bool(colony.call("production_enabled",shop)) and total_planks(shop)==4,
		"fresh process loads the actual paused reserve, selected item and four physical units"):
		finish()
		return
	stage=7
	var stopped := await action(SHOP,"plank_reserve_stop")
	var rows := await open_site(SHOP)
	ck(stopped and not bool(colony.call("has_output_reserve",shop)) and not bool(colony.call("production_enabled",shop)) \
		and row_index(rows,"production_4")>=0 and int(colony.call("storage_total",store_id,LOG))==4 and total_planks(shop)==4,
		"explicit removal preserves inventory and the ordinary finite bill remains available")
	stage=8
	finish()
