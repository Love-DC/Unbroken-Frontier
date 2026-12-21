extends SceneTree

## Controlled Windows gameplay: existing furnace, physical stocks, no new facility.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
var game: Node
var hud: Node
var total := 0
var passed := 0
var chain_phase := ""
const Save := preload("res://scripts/world/world_save.gd")
const CHAIN := "user://uf-copper-storage-chain.json"


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("COPPER_FURNACE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	if not chain_phase.is_empty():
		var expected := 3 if chain_phase == "cold" else 6
		print("UF_COPPER_STORAGE_CHAIN phase=%s passed=%d total=%d" % [chain_phase, passed, total])
		quit(0 if total == expected and passed == expected else 1)
		return
	print("UF_COPPER_FURNACE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-copper-furnace.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-copper-furnace-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const State := preload("res://scripts/world/colony_state.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const ACTION := "alternate_recipe:" + Recipes.RECIPE_COPPER_INGOT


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


func stage(n: int) -> void:
	print("UF_COPPER_FURNACE_STAGE ", n)


func ground(center: Vector2i, item: String) -> int:
	var amount := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			amount += int(game.call("ground_item_count", center + Vector2i(x,y), item))
	return amount


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--uf-copper-storage-chain-cold"]):
		chain_phase = "cold"
		if not exact_window():
			quit(2)
			return
		await chain_cold()
		return
	if args == PackedStringArray(["--uf-copper-storage-chain-new"]):
		chain_phase = "new"
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	var depot := nearest_building(colony, Buildings.TYPE_MINERAL_DEPOT, here, Vector2i.LEFT)
	var furnace := nearest_building(colony, Buildings.TYPE_IRON_SMELTER, here, Vector2i.RIGHT)
	if depot.is_empty() or furnace.is_empty():
		finish()
		return
	var depot_id := str(depot.id)
	var furnace_id := str(furnace.id)
	var furnace_tile: Vector2i = furnace.tile
	var interact: Vector2i = colony.call("building_interact_tile", furnace_id)
	if chain_phase == "new":
		await chain_new(actor, id, colony, depot, furnace, interact)
		return
	var copper: Dictionary = colony.call("add_storage", depot_id, Items.ID_COPPER_ORE, 2)
	var iron: Dictionary = colony.call("add_storage", depot_id, Items.ID_IRON_ORE, 2)
	var legacy := State.new()
	if not ck(int(copper.get("accepted", 0)) == 2 and int(iron.get("accepted", 0)) == 2
		and legacy.deserialize(colony.call("serialize")) and legacy.production_recipe_of(furnace_id) == Recipes.RECIPE_IRON_INGOT
		and ground(interact, Items.ID_COPPER_INGOT) == 0 and await choose_actor(actor, id),
		"ordinary furnace still defaults to iron; initial stock is exclusively ore"):
		finish()
		return
	stage(1)
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 4)
	var rows := await open_site(furnace_tile)
	var row := row_index(rows, "production_4")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(furnace_tile)
	row = row_index(rows, "production_toggle")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(furnace_tile)
	if not ck(row_index(rows, ACTION) < 0 and int(colony.call("production_remaining", furnace_id)) == 4
		and not bool(colony.call("production_enabled", furnace_id)) and str(colony.call("production_recipe_of", furnace_id)) == Recipes.RECIPE_IRON_INGOT,
		"copper cannot replace the original paused four-iron bill"):
		finish()
		return
	stage(2)
	row = row_index(rows, "discard_paused_batch")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(furnace_tile)
	row = row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(furnace_tile)
	row = row_index(rows, "production_toggle")
	if row < 0:
		finish()
		return
	await click_row(row)
	var saved := State.new()
	if not ck(saved.deserialize(colony.call("serialize")) and saved.production_recipe_of(furnace_id) == Recipes.RECIPE_COPPER_INGOT
		and saved.production_remaining(furnace_id) == 1 and not saved.production_enabled(furnace_id)
		and saved.storage_total(depot_id, Items.ID_COPPER_ORE) == 2 and saved.storage_total(depot_id, Items.ID_IRON_ORE) == 2,
		"paused alternate uses existing save schema without touching either original ore"):
		finish()
		return
	stage(3)
	rows = await open_site(furnace_tile)
	row = row_index(rows, "production_toggle")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(await produce(actor, id, colony, depot_id, furnace_id, interact, Items.ID_COPPER_ORE, Items.ID_COPPER_INGOT)
		and int(colony.call("storage_total", depot_id, Items.ID_IRON_ORE)) == 2,
		"real copper ore travels in the resident's cargo and exits as exactly one copper ingot, default iron returns"):
		finish()
		return
	stage(4)
	game.call("set_work_priority", id, Settings.JOB_HAULING, 4)
	game.call("set_simulation_paused", false)
	var seen_copper_cargo := false
	for _frame in 1600:
		var cargo: Dictionary = colony.call("cargo_of", id)
		if str(cargo.get("item_type_id", "")) == Items.ID_COPPER_INGOT and int(cargo.get("count", 0)) == 1:
			seen_copper_cargo = true
		if int(colony.call("storage_total", depot_id, Items.ID_COPPER_INGOT)) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(seen_copper_cargo and int(colony.call("storage_total", depot_id, Items.ID_COPPER_INGOT)) == 1
		and ground(interact, Items.ID_COPPER_INGOT) == 0,
		"normal hauling moves the exact produced copper from the ground into the existing mineral depot"):
		finish()
		return
	stage(5)
	game.call("set_work_priority", id, Settings.JOB_HAULING, 0)
	rows = await open_site(furnace_tile)
	row = row_index(rows, "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	ck(await produce(actor, id, colony, depot_id, furnace_id, interact, Items.ID_IRON_ORE, Items.ID_IRON_INGOT)
		and int(colony.call("storage_total", depot_id, Items.ID_COPPER_INGOT)) == 1,
		"ordinary one-iron bill still consumes its own ore and produces one iron ingot after copper")
	stage(6)
	finish()


func produce(actor: Node2D, id: String, colony: Object, depot_id: String, furnace_id: String,
		interact: Vector2i, ore: String, result: String) -> bool:
	game.call("set_simulation_paused", false)
	var carried := false
	for _frame in 2400:
		var bag: Dictionary = colony.call("cargo_of", id)
		if str(actor.get("work_kind")) == "produce" and str(bag.get("item_type_id", "")) == ore and int(bag.get("count", 0)) == 2:
			carried = true
		if ground(interact, result) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return carried and ground(interact, result) == 1 and int(colony.call("storage_total", depot_id, ore)) == 0 \
		and not bool(colony.call("production_enabled", furnace_id)) and int(colony.call("production_remaining", furnace_id)) == 0 \
		and str(colony.call("production_recipe_of", furnace_id)) == Recipes.RECIPE_IRON_INGOT


func chain_store(colony: Object, id: String, depot: Dictionary, item: String, count: int) -> bool:
	var storage_id := str(depot.id)
	var held: Dictionary = colony.call("cargo_of", id)
	var before: int = colony.call("storage_total", storage_id, item)
	if str(held.get("item_type_id", "")) != item or int(held.get("count", 0)) != count:
		return false
	var rows := await open_site(depot.tile)
	var row := row_index(rows, "store_carried_ore")
	if row < 0:
		return false
	await click_row(row)
	var actor: Node = game.call("_colonist_by_id", id)
	if str(actor.get("work_source")) != "manual" or str(actor.get("work_building_id")) != storage_id \
			or int(colony.call("storage_total", storage_id, item)) != before:
		return false
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if int(colony.call("storage_total", storage_id, item)) == before + count:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return int(colony.call("storage_total", storage_id, item)) == before + count \
		and (colony.call("cargo_of", id) as Dictionary).is_empty()


func chain_new(actor: Node2D, id: String, colony: Object, depot: Dictionary, furnace: Dictionary, interact: Vector2i) -> void:
	var dep := str(depot.id)
	var kiln := str(furnace.id)
	var ore := Items.ID_COPPER_ORE
	var ingot := Items.ID_COPPER_INGOT
	var copper: Dictionary = colony.call("add_cargo", id, ore, 2)
	var unrelated: Dictionary = colony.call("add_storage", dep, Items.ID_IRON_ORE, 2)
	if not ck(bool(copper.get("ok", false)) and int(unrelated.get("accepted", 0)) == 2
			and int(colony.call("storage_total", dep, ore)) == 0 and ground(interact, ingot) == 0
			and await choose_actor(actor, id), "controlled cargo and sentinel stock, selected one real resident"):
		finish()
		return
	if not ck(await chain_store(colony, id, depot, ore, 2), "real right-click deposits the same two ore at original depot"):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 4)
	var rows := await open_site(furnace.tile)
	var row := row_index(rows, ACTION)
	if row >= 0:
		await click_row(row)
	if not ck(row >= 0 and str(colony.call("production_recipe_of", kiln)) == Recipes.RECIPE_COPPER_INGOT,
			"mouse enables the real single copper furnace recipe"):
		finish()
		return
	if not ck(await produce(actor, id, colony, dep, kiln, interact, ore, ingot)
			and int(colony.call("storage_total", dep, Items.ID_IRON_ORE)) == 2,
			"the original depot loses exactly two ore; furnace produces exactly one ingot and keeps unrelated ore"):
		finish()
		return
	var output_tile := Vector2i(32767, 32767)
	for y in range(-1, 2):
		for x in range(-1, 2):
			var tile := interact + Vector2i(x, y)
			if int(game.call("ground_item_count", tile, ingot)) == 1:
				output_tile = tile
	if output_tile.x == 32767:
		finish()
		return
	rows = await open_site(output_tile)
	row = row_index(rows, "pickup")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for frame in 1000:
		var carried: Dictionary = colony.call("cargo_of", id)
		if str(carried.get("item_type_id", "")) == ingot:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(await chain_store(colony, id, depot, ingot, 1) and ground(interact, ingot) == 0,
			"actual pickup and right-click return the sole ingot to its original depot"):
		finish()
		return
	var slot: String = game.call("session_slot")
	var session := Save.new(slot)
	var save_path: String = session.save_path()
	var before := FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	for held in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_F5
		event.physical_keycode = KEY_F5
		event.pressed = held
		root.push_input(event, true)
		await process_frame
	var sha := ""
	for _i in range(100):
		sha = FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
		if not sha.is_empty() and sha != before:
			break
		await process_frame
	var witness: FileAccess = FileAccess.open(CHAIN, FileAccess.WRITE) if slot == "colony_1" and not sha.is_empty() and sha != before else null
	if not ck(witness != null, "real F5 produces a fresh durable original-slot witness"):
		finish()
		return
	witness.store_string(JSON.stringify({"slot": slot, "sha": sha, "depot": dep, "furnace": kiln}))
	witness.close()
	finish()


func chain_menu_button(name: String) -> bool:
	for frame in 150:
		var b := current_scene.find_child(name, true, false) as Button if current_scene != null else null
		if b != null and b.is_visible_in_tree() and not b.disabled:
			await mouse(b.get_global_rect().get_center())
			return true
		await process_frame
	return false


func chain_cold() -> void:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(CHAIN)) if FileAccess.file_exists(CHAIN) else null
	if not (raw is Dictionary) or str(raw.get("slot", "")) != "colony_1":
		finish()
		return
	var session := Save.new("colony_1")
	var save_path: String = session.save_path()
	var sha := str(raw.get("sha", ""))
	if not ck(sha.length() == 64 and sha.is_valid_hex_number(false)
			and not str(raw.get("depot", "")).is_empty() and not str(raw.get("furnace", "")).is_empty()
			and FileAccess.file_exists(save_path) and FileAccess.get_sha256(save_path) == sha,
			"accept only the original stored-product save"):
		finish()
		return
	if change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn") != OK:
		finish()
		return
	if not await chain_menu_button("ColoniesButton") or not await chain_menu_button("Load_colony_1"):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if not ck(game != null and game.has_method("session_slot") and str(game.call("session_slot")) == "colony_1"
			and not bool(game.call("load_failed")), "independent process continues exact original slot through real menu"):
		finish()
		return
	game.call("set_simulation_paused", true)
	var c: Object = game.call("colony_object")
	var dep := str(raw.depot)
	var kiln := str(raw.furnace)
	ck(bool(c.call("is_complete", dep)) and bool(c.call("is_complete", kiln))
		and int(c.call("storage_total", dep, Items.ID_COPPER_ORE)) == 0
		and int(c.call("storage_total", dep, Items.ID_COPPER_INGOT)) == 1
		and int(c.call("storage_total", dep, Items.ID_IRON_ORE)) == 2
		and int(c.call("production_remaining", kiln)) == 0 and not bool(c.call("production_enabled", kiln))
		and FileAccess.get_sha256(save_path) == sha, "cold Continue restores same original stock and furnace without rewriting checkpoint")
	finish()
