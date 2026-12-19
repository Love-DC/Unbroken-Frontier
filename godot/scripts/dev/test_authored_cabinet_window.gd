extends SceneTree

## Actual output, ordinary cabinet hauling and next recipe for an author-defined nonfood item.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("AUTHORED_CABINET %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	var mode := "--manual-deposit" in OS.get_cmdline_user_args()
	var label := "UF_AUTHORED_MANUAL_CABINET" if mode else "UF_AUTHORED_CABINET"
	print("%s passed=%d total=%d" % [label, passed, total])
	quit(0 if passed == total and total == 4 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-authored-cabinet.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-authored-cabinet-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}


const Mods := preload("res://scripts/rules/official_mods.gd")
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const ItemTypes := preload("res://scripts/world/item_types.gd")
const MOD := "garden.joinery"
const PEG := "game.wood_peg"
const KIT := "game.joinery_kit"
const CABINET := "garden.peg_cabinet"
const CUT := "garden.cut_peg"
const JOIN := "garden.pack_kit"


func plans_are_atomic() -> bool:
	var manifests := {}
	for id: String in Mods.INSTALLED:
		manifests[id] = Catalog.read(id, true).get("data", {})
	manifests[MOD] = Catalog.read(MOD, false).get("data", {})
	var accepted := Mods._resolve(manifests, {MOD: true})
	if not accepted.ok or ItemTypes.is_valid_id(PEG):
		return false
	for wrong: String in ["game.unregistered", "food.berry"]:
		var changed := manifests.duplicate(true)
		changed[MOD].buildings[0].accepts = [wrong]
		if Mods._resolve(changed, {MOD: true}).ok:
			return false
	var edible := manifests.duplicate(true)
	edible[MOD].items[0].nutrition = 8
	if Mods._resolve(edible, {MOD: true}).ok:
		return false
	var repeated := manifests.duplicate(true)
	repeated[MOD].buildings[0].accepts = [PEG, PEG]
	if Mods._resolve(repeated, {MOD: true}).ok:
		return false
	var three := manifests.duplicate(true)
	three[MOD].buildings[0].accepts = ["wood.log", "wood.plank", PEG]
	if Mods._resolve(three, {MOD: true}).ok:
		return false
	var original := manifests.duplicate(true)
	original[MOD].buildings[0].accepts = ["wood.log", "wood.plank"]
	return Mods._resolve(original, {MOD: true}).ok and not ItemTypes.is_valid_id(PEG)


func at_output(tile: Vector2i, item: String) -> int:
	var n := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			n += int(game.call("ground_item_count", tile + Vector2i(x, y), item))
	return n


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if "--manual-deposit" not in OS.get_cmdline_user_args() \
			and not ck(plans_are_atomic(), "registered cabinet is valid; unknown, food, duplicate and a third item are refused with no leaks"):
		finish()
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var a: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var here: Vector2i = a.call("world_tile")
	var colony: Object = game.call("colony_object")
	if "--manual-deposit" in OS.get_cmdline_user_args():
		await run_manual(colony, a, str(ids[0]), here)
		finish()
		return
	var van := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	var make := nearest_building(colony, CUT, here, Vector2i.RIGHT)
	var box := nearest_building(colony, CABINET, here, Vector2i.DOWN)
	var use := nearest_building(colony, JOIN, here, Vector2i.UP)
	if van.is_empty() or make.is_empty() or box.is_empty() or use.is_empty():
		finish()
		return
	var raw := str(van.id)
	var maker := str(make.id)
	var receiver := str(box.id)
	var next_bench := str(use.id)
	var produce: Vector2i = colony.call("building_interact_tile", maker)
	var finish_at: Vector2i = colony.call("building_interact_tile", next_bench)
	if not ck(Buildings.storage_accepted_items(CABINET) == [PEG] \
			and (colony.call("storage_accepted_items", raw) as Array) == ["wood.log", "wood.plank"] \
			and not Buildings.storage_accepted_items(Buildings.TYPE_WOOD_FOOD_BIN).has(PEG) \
			and not bool(game.call("_stockpile_item_allowed", PEG)),
			"only the explicit new cabinet accepts pegs; vanilla wood cupboard, pantry and ground policy do not"):
		finish()
		return
	if int(colony.call("add_storage", raw, ItemTypes.ID_WOOD_LOG, 1).get("accepted", 0)) != 1:
		finish()
		return
	var rows: Array = await open_site(make.tile)
	var row := row_index(rows, "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 43000
	var seen := false
	while Time.get_ticks_msec() < deadline:
		seen = seen or at_output(produce, PEG) == 1
		if int(colony.call("storage_total", receiver, PEG)) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(seen and int(colony.call("storage_total", receiver, PEG)) == 1 \
			and int(colony.call("storage_total", raw, PEG)) == 0 \
			and int(colony.call("storage_total", raw, ItemTypes.ID_WOOD_LOG)) == 0,
			"real cut recipe creates one physical peg and existing hauling stores it in the authored cabinet"):
		finish()
		return
	rows = await open_site(use.tile)
	row = row_index(rows, "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 40000
	var pulled := false
	while Time.get_ticks_msec() < deadline:
		for id: String in ids:
			var bag: Dictionary = colony.call("cargo_of", id)
			pulled = pulled or (bag.get("item_type_id") == PEG and int(bag.get("count", 0)) == 1 \
				and int(colony.call("storage_total", receiver, PEG)) == 0)
		if at_output(finish_at, KIT) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(pulled and at_output(finish_at, KIT) == 1 and int(colony.call("storage_total", receiver, PEG)) == 0,
		"real second workshop fetches that peg from the author cabinet and creates one kit")
	finish()


## Controlled cargo and cupboard placement; all dispatch and production transfers are game actions.
func run_manual(colony: Object, actor: Node2D, id: String, here: Vector2i) -> void:
	var cabinet := nearest_building(colony, CABINET, here, Vector2i.DOWN)
	var vanilla := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	if cabinet.is_empty() or vanilla.is_empty() or not await choose_actor(actor, id):
		return
	var store := str(cabinet.id)
	var capacity := Buildings.storage_capacity(CABINET)
	var cargo: Dictionary = colony.call("add_cargo", id, PEG, 3)
	if not bool(cargo.get("ok", false)) or capacity < 4:
		return
	if int(colony.call("add_storage", store, PEG, capacity - 1).get("accepted", 0)) != capacity - 1:
		return
	var rows := await open_site(vanilla.tile)
	if not ck(bool(hud.call("context_menu_open")) and row_index(rows, "store_carried_authored") < 0
			and row_index(rows, "store_carried_wood") < 0,
			"an incompatible native warehouse does not offer manual peg deposit"):
		return
	hud.call("close_context_menu")
	rows = await open_site(cabinet.tile)
	var row := row_index(rows, "store_carried_authored")
	if row < 0 or not str(rows[row].get("label", "")).contains("1 ×"):
		return
	if int(colony.call("add_storage", store, PEG, 1).get("accepted", 0)) != 1:
		return
	await click_row(row)
	if not ck(int(colony.call("carried_count", id)) == 3 and int(colony.call("storage_total", store, PEG)) == capacity
			and str(actor.get("work_kind")) != "store_carried_food",
			"a cupboard filled after the menu opened refuses the stale click and keeps the exact cargo"):
		return
	if int(colony.call("remove_storage", store, PEG, 2).get("removed", 0)) != 2:
		return
	rows = await open_site(cabinet.tile)
	row = row_index(rows, "store_carried_authored")
	if row < 0 or not str(rows[row].get("label", "")).contains("2 ×"):
		return
	await click_row(row)
	if str(actor.get("work_kind")) != "store_carried_food":
		return
	if int(colony.call("add_storage", store, PEG, 2).get("accepted", 0)) != 2:
		return
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 22000
	while str(actor.get("work_kind")) == "store_carried_food" and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(str(actor.get("work_kind")) != "store_carried_food"
			and int(colony.call("storage_total", store, PEG)) == capacity
			and int(colony.call("carried_count", id)) == 3
			and (colony.call("cargo_of", id) as Dictionary).get("cargo_id") == cargo.get("cargo_id"),
			"another delivery fills the cupboard during travel and the original carrier keeps all three pegs"):
		return
	if int(colony.call("remove_storage", store, PEG, 2).get("removed", 0)) != 2:
		return
	rows = await open_site(cabinet.tile)
	row = row_index(rows, "store_carried_authored")
	if row < 0 or not str(rows[row].get("label", "")).contains("2 ×"):
		return
	await click_row(row)
	if str(actor.get("work_kind")) != "store_carried_food":
		return
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 22000
	while int(colony.call("storage_total", store, PEG)) != capacity and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	var left: Dictionary = colony.call("cargo_of", id)
	ck(int(colony.call("storage_total", store, PEG)) == capacity
		and left.get("cargo_id") == cargo.get("cargo_id") and left.get("item_type_id") == PEG
		and int(left.get("count", 0)) == 1,
		"selected actor physically stores only two fitting pegs and keeps the same remaining stack")
