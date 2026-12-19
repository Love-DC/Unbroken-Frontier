extends SceneTree

## Controlled room; the added wall is purchased through Architect and built by residents.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Terrain := preload("res://scripts/world/chunk_generator.gd")
const Frontier := preload("res://scripts/world/frontier_threats.gd")
const O := Vector2i(18,18)
const AT := O + Vector2i.RIGHT
const REF := O + Vector2i.LEFT
const DOOR := O + Vector2i(0,2)
const STORE := O + Vector2i(4,2)
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("IRON_WALL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_IRON_WALL_STAGE %d" % stage)
	print("UF_IRON_WALL passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 8 else 1)


func click_node(name: String, tree: Node) -> bool:
	# The presentation HUD refreshes on its own timer, independently of when
	# the Architect controller opens. Never click until the actual button
	# both exists and is the target of a real viewport hover at its center.
	for _frame in 40:
		var target := tree.find_child(name, true, false) as Button
		if target == null or not target.is_visible_in_tree() or target.disabled:
			await process_frame
			continue
		var pos := target.get_global_rect().get_center()
		if not root.get_visible_rect().has_point(pos):
			await process_frame
			continue
		var motion := InputEventMouseMotion.new()
		motion.position = pos
		motion.global_position = pos
		root.push_input(motion, true)
		await process_frame
		if not is_instance_valid(target) or not target.is_visible_in_tree() or target.disabled:
			continue
		var hovered := root.gui_get_hovered_control()
		if target.get_global_rect().get_center() != pos or hovered == null \
				or (hovered != target and not target.is_ancestor_of(hovered)):
			continue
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
	return false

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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-iron-wall.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-iron-wall-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func place_fixture(type_id: String, tile: Vector2i) -> String:
	var placed: Dictionary = game.call("place_building", type_id, tile)
	return str(placed.get("id","")) if bool(placed.get("ok",false)) else ""


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root,{}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
		if bool(game.call("chunk_active",Vector2i.ZERO)):
			break
		await process_frame
	var chunk: Object = game.call("chunk_data",Vector2i.ZERO)
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if chunk == null or colony == null or ids.size() != 2:
		finish()
		return
	for x in range(12,28):
		for y in range(12,28):
			var tile := Vector2i(x,y)
			chunk.call("set_tile",tile,Terrain.TERRAIN_GRASS)
			game.call("debug_set_tree",tile,0,0)
			game.call("debug_set_surface_ore",tile,0,0)
	for id: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority",id,job,0)
		var resident: Node2D = game.call("_colonist_by_id",id)
		game.call("_release_auto",resident)
		resident.call("stop")
		game.call("debug_set_food",id,90.0)
	game.call("teleport_colonist",0,World.tile_center_world(O + Vector2i(3,0)))
	game.call("teleport_colonist",1,World.tile_center_world(O + Vector2i(3,4)))
	game.get("fog").call("refresh_visible")
	var reference := place_fixture(Buildings.TYPE_WOOD_WALL,REF)
	var original := place_fixture(Buildings.TYPE_WOOD_WALL,AT)
	var door := place_fixture(Buildings.TYPE_WOOD_DOOR,DOOR)
	var north := place_fixture(Buildings.TYPE_WOOD_WALL,O + Vector2i.UP)
	var west_south := place_fixture(Buildings.TYPE_WOOD_WALL,O + Vector2i(-1,1))
	var east_south := place_fixture(Buildings.TYPE_WOOD_WALL,O + Vector2i(1,1))
	var bed := place_fixture(Buildings.TYPE_WOOD_BED,O)
	var roof_a := place_fixture(Buildings.TYPE_WOOD_ROOF,O)
	var roof_b := place_fixture(Buildings.TYPE_WOOD_ROOF,O + Vector2i.DOWN)
	var store_id := place_fixture(Buildings.TYPE_REINFORCED_STOREHOUSE,STORE)
	if [reference,original,door,north,west_south,east_south,bed,roof_a,roof_b,store_id].has(""):
		finish()
		return
	if not ck(bool(colony.call("bed_is_sheltered",bed)) and bool(colony.call("remove_building",original,true)) \
		and not bool(colony.call("bed_is_sheltered",bed)) and bool(game.call("is_tile_walkable",AT)) \
		and bool(game.call("is_tile_walkable",DOOR)),
		"the real pre-existing room loses shelter at one open face; the original door remains passable"):
		finish()
		return
	stage = 1
	var logs := Items.ID_WOOD_LOG
	var iron := Items.ID_IRON_INGOT
	if int(colony.call("add_storage",store_id,logs,2).get("accepted",0)) != 2 \
		or int(colony.call("add_storage",store_id,iron,1).get("accepted",0)) != 1:
		finish()
		return
	await key(KEY_B)
	if not await click_node("Building_" + Buildings.TYPE_REINFORCED_WALL,hud):
		finish()
		return
	game.call("debug_move_camera",World.tile_center_world(AT))
	await frames(8)
	await mouse(point(AT))
	var placed: Dictionary = game.call("building_at",AT)
	var wall := str(placed.get("id",""))
	for _n in 2:
		if bool(game.call("architect_status").get("active",false)):
			await key(KEY_ESCAPE)
	if not ck(not wall.is_empty() and placed.get("state","") == "blueprint" \
		and int(colony.call("missing_materials",wall).get(logs,0)) == 2 and int(colony.call("missing_materials",wall).get(iron,0)) == 1 \
		and not bool(colony.call("bed_is_sheltered",bed)) and bool(game.call("is_tile_walkable",AT)),
		"normal mouse Architect lays the exact paid blueprint without sealing or blocking before work"):
		finish()
		return
	stage = 2
	var worker_id := str(ids[0])
	game.call("set_work_priority",worker_id,Settings.JOB_HAULING,4)
	game.call("set_work_priority",worker_id,Settings.JOB_CONSTRUCTION,4)
	game.call("set_simulation_paused",false)
	for _i in 2000:
		if bool(game.call("is_building_complete",wall)):
			break
		await process_frame
	game.call("set_simulation_paused",true)
	if not ck(bool(game.call("is_building_complete",wall)) and int(colony.call("storage_total",store_id,logs)) == 0 \
		and int(colony.call("storage_total",store_id,iron)) == 0 and int(colony.call("delivered_of",wall).get(logs,0)) == 2 \
		and int(colony.call("delivered_of",wall).get(iron,0)) == 1 and bool(colony.call("bed_is_sheltered",bed)) \
		and not bool(game.call("is_tile_walkable",AT)) and bool(game.call("is_tile_walkable",DOOR)),
		"workers move the two physical materials, then the finished wall blocks movement and shelters the actual bed"):
		finish()
		return
	stage = 3
	var amount := Frontier.MONSTER_DAMAGE
	if not ck(int(colony.call("building_health",wall)) == 180 and int(colony.call("building_health",reference)) == 120 \
		and int(colony.call("building_health",door)) == 80, "registered wall durability does not change the ordinary wall or door"):
		finish()
		return
	# Deliver the same damage amount through the exact runtime hit entry used by frontier threats.
	# No dummy HP edits and no claim of a natural combat encounter.
	game.call("apply_structure_damage",wall,amount)
	game.call("apply_structure_damage",reference,amount)
	stage = 4
	if not ck(int(colony.call("building_health",wall)) == 180 - amount \
		and int(colony.call("building_health",reference)) == 120 - amount \
		and bool(colony.call("bed_is_sheltered",bed)) and not bool(game.call("is_tile_walkable",AT)),
		"identical frontier damage preserves the real durability difference and the wall's function"):
		finish()
		return
	var walker_id := str(ids[1])
	var worker: Node2D = game.call("_colonist_by_id",walker_id)
	var start: Vector2i = worker.call("world_tile")
	var before: Dictionary = game.call("find_path",start,AT,2400)
	for _i in 30:
		if not bool(colony.call("has_building",wall)):
			break
		game.call("apply_structure_damage",wall,amount)
	var after: Dictionary = game.call("find_path",start,AT,2400)
	stage = 5
	print("UF_IRON_WALL_TAIL destroyed=%d path_before=%d path_after=%d open_tile=%d shelter_cleared=%d door_open=%d reference_held=%d" % [
		int(not bool(colony.call("has_building",wall))),int(bool(before.get("ok",false))),int(bool(after.get("ok",false))),
		int(bool(game.call("is_tile_walkable",AT))),int(not bool(colony.call("bed_is_sheltered",bed))),
		int(bool(game.call("is_tile_walkable",DOOR))),int(int(colony.call("building_health",reference)) == 120 - amount)])
	if not ck(not bool(before.get("ok",false)) and not bool(colony.call("has_building",wall)) and bool(after.get("ok",false)) \
		and bool(game.call("is_tile_walkable",AT)) and not bool(colony.call("bed_is_sheltered",bed)) \
		and bool(game.call("is_tile_walkable",DOOR)) and int(colony.call("building_health",reference)) == 120 - amount,
		"real destruction clears the blocked cell and cached shelter; the route opens and the door and wood wall stay unchanged"):
		finish()
		return
	stage = 6
	var chose := await choose_actor(worker,walker_id)
	var outside := O + Vector2i(4,0)
	var at_outside := false
	if chose and bool(game.call("is_tile_walkable",outside)) and int(game.call("tile_state",outside)) == World.VISIBLE:
		if worker.call("world_tile") != outside:
			await open_site(outside)
			game.call("set_simulation_paused",false)
			for _i in 650:
				if worker.call("world_tile") == outside:
					break
				await process_frame
			game.call("set_simulation_paused",true)
		at_outside = worker.call("world_tile") == outside and worker.call("world_tile") != AT
	var started := false
	if at_outside:
		await open_site(AT)
		started = bool(worker.get("has_move_target"))
		game.call("set_simulation_paused",false)
		for _i in 650:
			if worker.call("world_tile") == AT:
				break
			await process_frame
		game.call("set_simulation_paused",true)
	print("UF_IRON_WALL_TAIL selected=%d issued=%d distinct_start=%d reached=%d" % [
		int(chose),int(started),int(at_outside),int(worker.call("world_tile") == AT)])
	if not ck(started and at_outside and worker.call("world_tile") == AT,
			"the same selected resident moves from an observed distinct exterior cell through the opened route"):
		finish()
		return
	stage = 7
	# Empty room with only reinforced boundaries isolates the regular roof
	# shortcut from existing roofs, wooden walls, doors and clicked furniture.
	var pocket := O + Vector2i(4,-3)
	var pocket_ready := true
	for offset: Vector2i in [Vector2i.UP,Vector2i.DOWN,Vector2i.LEFT,Vector2i.RIGHT]:
		pocket_ready = not place_fixture(Buildings.TYPE_REINFORCED_WALL,pocket+offset).is_empty() and pocket_ready
	var enclosed: bool = bool(colony.call("room_at",pocket).get("enclosed",false))
	var legal: bool = bool(colony.call("can_place",Buildings.TYPE_WOOD_ROOF,pocket).get("ok",false))
	var visible: bool = int(game.call("tile_state",pocket)) == World.VISIBLE
	var can_plan: bool = pocket_ready and enclosed and legal and visible
	var rows: Array = []
	if can_plan:
		rows = await open_site(pocket)
	var roof_row := row_index(rows,"plan_roof_tile")
	if roof_row >= 0:
		await click_row(roof_row)
	var roof: Dictionary = colony.call("roof_at_tile",pocket)
	print("UF_IRON_WALL_TAIL walls=%d enclosed=%d legal=%d visible=%d action=%d roof=%d" % [
		int(pocket_ready),int(enclosed),int(legal),int(visible),int(roof_row >= 0),
		int(roof.get("state","") == "blueprint" and roof.get("type","") == Buildings.TYPE_WOOD_ROOF)])
	ck(can_plan and roof_row >= 0 and roof.get("state","") == "blueprint" \
		and roof.get("type","") == Buildings.TYPE_WOOD_ROOF,
		"right-click on an empty visible room bounded only by reinforced walls creates the ordinary roof plan")
	stage = 8
	finish()
