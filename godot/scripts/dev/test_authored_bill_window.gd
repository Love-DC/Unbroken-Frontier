extends SceneTree

## Actual produced component and hand delivery to an authored blueprint.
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
	print("AUTHORED_BILL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_AUTHORED_BILL passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-authored-bill.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-authored-bill-") \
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
const MOD := "garden.cabinet_bill"
const PEG := "game.wood_peg"
const KIT := "game.joinery_kit"
const FEED := "garden.peg_cabinet"
const CABINET := "garden.kit_cabinet"
const JOIN := "garden.pack_kit"


func material_contract() -> bool:
	var m := {}
	for id: String in Mods.INSTALLED:
		m[id] = Catalog.read(id, true).get("data", {})
	m[MOD] = Catalog.read(MOD, false).get("data", {})
	if not Mods._resolve(m, {MOD: true}).ok or ItemTypes.is_valid_id(KIT):
		return false
	for bad: Dictionary in [{"game.missing_kit": 1}, {"food.berry": 1}, {KIT: 0},
			{KIT: 1.5}, {KIT: ItemTypes.CARRY_CAPACITY + 1}, {KIT: 1, PEG: 1}, {}]:
		var checked := m.duplicate(true)
		checked[MOD].buildings[1].materials = bad
		if Mods._resolve(checked, {MOD: true}).ok:
			return false
	var edible := m.duplicate(true)
	edible[MOD].items[1].nutrition = 20
	return not Mods._resolve(edible, {MOD: true}).ok and not ItemTypes.is_valid_id(KIT)


func find_kit(output: Vector2i) -> Dictionary:
	for y in range(-1, 2):
		for x in range(-1, 2):
			var tile := output + Vector2i(x, y)
			if int(game.call("ground_item_count", tile, KIT)) == 1:
				return {"tile": tile}
	return {}


func find_site(here: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var at := here + Vector2i(x, y)
				if game.call("_colonist_on_tile", at) != null:
					continue
				var preview: Dictionary = game.call("blueprint_preview_at", at)
				if bool(preview.get("valid", false)) \
						and bool(game.call("_plan_adjacent", here, at, 8, 4096).get("ok", false)):
					return {"tile": at}
	return {}


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not ck(material_contract(), "unknown, food, fractional, zero, oversized or multiple materials are rejected"):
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
	var aid := str(ids[0])
	var bid := str(ids[1])
	var a: Node2D = game.call("_colonist_by_id", aid)
	var b: Node2D = game.call("_colonist_by_id", bid)
	var here: Vector2i = a.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		game.call("set_work_priority", resident, "hauling", 0)
	var stock := nearest_building(colony, FEED, here, Vector2i.LEFT)
	var bench := nearest_building(colony, JOIN, here, Vector2i.RIGHT)
	if stock.is_empty() or bench.is_empty():
		finish()
		return
	var stock_id := str(stock.id)
	var bench_id := str(bench.id)
	var output: Vector2i = colony.call("building_interact_tile", bench_id)
	if int(colony.call("add_storage", stock_id, PEG, 1).get("accepted", 0)) != 1 \
			or not bool(colony.call("add_cargo", bid, ItemTypes.ID_WOOD_LOG, 1).get("ok", false)):
		finish()
		return
	var rows: Array = await open_site(bench.tile)
	var row := row_index(rows, "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 40000
	var kit := {}
	while Time.get_ticks_msec() < deadline:
		kit = find_kit(output)
		if not kit.is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(not kit.is_empty() and int(colony.call("storage_total", stock_id, PEG)) == 0,
			"the ordinary workshop consumes the peg and really produces one kit"):
		finish()
		return
	game.call("toggle_architect")
	if not bool(game.call("choose_building", CABINET).get("ok", false)):
		finish()
		return
	var plan := find_site(a.call("world_tile"))
	if plan.is_empty():
		finish()
		return
	var tile: Vector2i = plan.tile
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile))
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	var built: Dictionary = game.call("building_at", tile)
	var site := str(built.get("id", ""))
	if not ck(not site.is_empty() and built.get("state") == "blueprint" \
			and (colony.call("missing_materials", site) as Dictionary).get(KIT) == 1 \
			and Buildings.build_materials(Buildings.TYPE_WOOD_STORAGE).has(ItemTypes.ID_WOOD_LOG) \
			and Buildings.build_materials(FEED) == Buildings.build_materials(Buildings.TYPE_WOOD_STORAGE),
			"a native placement shows the custom one-kit blueprint; original and old variant bills stay wood"):
		finish()
		return
	var chose_b: bool = await choose_actor(b, bid)
	rows = await open_site(tile)
	if not ck(chose_b and row_index(rows, "deliver_blueprint") < 0 \
			and (colony.call("cargo_of", bid) as Dictionary).get("item_type_id") == ItemTypes.ID_WOOD_LOG \
			and int((colony.call("delivered_of", site) as Dictionary).get(KIT, 0)) == 0,
			"visible site refuses the other worker's wrong carried log without charging it"):
		finish()
		return
	if bool(hud.call("context_menu_open")):
		var dismiss := InputEventKey.new()
		dismiss.keycode = KEY_ESCAPE
		dismiss.pressed = true
		root.push_input(dismiss, true)
		await process_frame
		dismiss.pressed = false
		root.push_input(dismiss, true)
		await process_frame
	var chose_a: bool = await choose_actor(a, aid)
	rows = await open_site(kit.tile)
	row = row_index(rows, "pickup")
	if not chose_a or row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 19000
	while Time.get_ticks_msec() < deadline and (colony.call("cargo_of", aid) as Dictionary).get("item_type_id") != KIT:
		await process_frame
	game.call("set_simulation_paused", true)
	rows = await open_site(tile)
	row = row_index(rows, "deliver_blueprint")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 42000
	while Time.get_ticks_msec() < deadline and not bool(colony.call("is_complete", site)):
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(colony.call("is_complete", site)) and int((colony.call("delivered_of", site) as Dictionary).get(KIT, 0)) == 1 \
		and (colony.call("cargo_of", aid) as Dictionary).is_empty() \
		and (colony.call("cargo_of", bid) as Dictionary).get("item_type_id") == ItemTypes.ID_WOOD_LOG,
		"chosen resident delivers the physical kit and ordinary construction completes the authored cabinet")
	finish()
