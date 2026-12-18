extends SceneTree

## Controlled pair of stocked pantries and one real obstructed entrance; no simulated seed transfer.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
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
	print("FARM_SEED_FALLBACK %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FARM_SEED_FALLBACK passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-farm-seed-fallback.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-farm-seed-fallback-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func build_fixture(origin: Vector2i, colony: Object, offsets: Array, type_id: String) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", type_id)
	if not bool(chosen.get("ok", false)):
		return {}
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if not bool(placed.get("ok", false)):
			continue
		var site := str(placed.get("id", ""))
		var ledger: Dictionary = game.call("building_bill", site)
		for item in ledger:
			colony.call("deliver_material", site, item, int(ledger[item]))
		colony.call("advance_construction", site, 1000.0)
		if not bool(game.call("is_building_complete", site)):
			return {}
		return {"site": site, "tile": tile}
	return {}

func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	await frames(125)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var other_id := str(ids[1])
	var first: Node2D = game.call("_colonist_by_id", first_id)
	var from: Vector2i = first.call("world_tile")
	var colony: Object = game.call("colony_object")
	var original := build_fixture(from, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)],
		Buildings.TYPE_WOOD_FOOD_BIN)
	var replacement := build_fixture(from, colony, [Vector2i(2, 3), Vector2i(-2, 3), Vector2i(-3, 0), Vector2i(0, -4)],
		Buildings.TYPE_WOOD_FOOD_BIN)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if original.is_empty() or replacement.is_empty():
		finish()
		return
	var primary := str(original.site)
	var secondary := str(replacement.site)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", other_id))
	if not bool(copy.get("ok", false)) or not bool((game.call("assign_work_profile", [other_id], copy.id) as Dictionary).get("ok", false)):
		finish()
		return
	for id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 1 if id == first_id and job == Settings.JOB_FORAGING else 0)
	for actor in [first, other]:
		game.call("_release_auto", actor)
		actor.call("stop")
	colony.call("add_storage", primary, Food.FOOD_ITEM_ID, 1)
	colony.call("add_storage", secondary, Food.FOOD_ITEM_ID, 1)
	var primary_entry: Vector2i = colony.call("building_interact_tile", primary)
	var second_entry: Vector2i = colony.call("building_interact_tile", secondary)
	var plot := Vector2i(999, 999)
	game.call("debug_block_tile", primary_entry)
	for y in range(-3, 4):
		for x in range(-3, 4):
			var tile := from + Vector2i(x, y)
			if tile == primary_entry or tile == second_entry or tile.distance_squared_to(second_entry) > 16 \
					or not bool(game.call("_plantable_farm_tile", tile)):
				continue
			# Confirm the existing dispatch planner, from the physical pickup square.
			var onward: Dictionary = game.call("_plan_adjacent", second_entry, tile, 4, 1024)
			if bool(onward.get("ok", false)) and onward.get("goal") != primary_entry:
				plot = tile
				break
		if plot != Vector2i(999, 999):
			break
	game.call("debug_unblock_tile", primary_entry)
	var marked := int(game.call("mark_farm_rect", plot, plot, false)) == 1
	var candidates: Array = game.call("_farm_candidates", [first_id])
	if not ck(marked and candidates.size() == 1 and str(candidates[0].get("building")) == primary
		and bool((game.call("find_path", from, primary_entry, 256) as Dictionary).get("ok", false)),
		"both pantries are stocked and the originally preferred entrance is initially reachable"):
		finish()
		return
	game.call("debug_block_tile", primary_entry)
	if not ck(not bool((game.call("find_path", from, primary_entry, 256) as Dictionary).get("ok", false))
		and bool((game.call("find_path", from, second_entry, 256) as Dictionary).get("ok", false)),
		"live navigation refuses the blocked primary entrance while the replacement remains reachable"):
		finish()
		return
	game.call("_dispatch_pass")
	if not ck(str(first.get("work_kind")) == "sow_fetch" and str(first.get("work_building_id")) == secondary \
		and first.get("work_tile") == second_entry,
		"existing automatic dispatch assigns the named worker to the alternate pantry"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var pickup_seen := false
	var sow_seen := false
	var planted := false
	var visible_with_seed := false
	var hungry_with_seed := false
	var resting_with_seed := false
	var candidate_with_seed := false
	var claim := str(game.call("_sow_key", plot))
	var scheduler: Object = game.get("scheduler")
	for elapsed in range(1100):
		var cargo: Dictionary = colony.call("cargo_of", first_id)
		var seed_held := int(cargo.get("count", 0)) == 1 and str(cargo.get("item_type_id", "")) == Food.FOOD_ITEM_ID
		pickup_seen = pickup_seen or (seed_held and int(colony.call("storage_total", secondary, Food.FOOD_ITEM_ID)) == 0)
		sow_seen = sow_seen or (seed_held and str(first.get("work_source")) == "auto" and str(first.get("work_kind")) == "sow" \
			and first.get("work_tile") == plot and str(scheduler.call("owner_of", claim)) == first_id)
		if seed_held:
			visible_with_seed = visible_with_seed or int(game.call("tile_state", plot)) == World.VISIBLE
			hungry_with_seed = hungry_with_seed or bool(colony.call("should_seek_food", first_id))
			resting_with_seed = resting_with_seed or bool(first.get("is_resting"))
			if not candidate_with_seed and not bool(first.get("has_work_target")):
				for candidate: Dictionary in game.call("_farm_candidates", [first_id]):
					candidate_with_seed = candidate_with_seed or (candidate.get("work_kind") == "sow" and candidate.get("tile") == plot)
		var cell: Dictionary = game.call("plant_cell_anywhere", plot)
		planted = int(cell.get("species", -1)) == Plant.BERRY_BUSH
		if planted:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(pickup_seen and int(colony.call("storage_total", primary, Food.FOOD_ITEM_ID)) == 1,
		"alternate pantry really commits exactly one seed into the named worker's cargo")
	print("UF_FARM_SEED_ONWARD visible=%d candidate=%d hungry=%d resting=%d claim=%d crop=%d" % \
		[int(visible_with_seed), int(candidate_with_seed), int(hungry_with_seed), int(resting_with_seed), int(sow_seen), int(planted)])
	ck(sow_seen, "the same worker receives the second automatic leg and claims the exact plot with the seed")
	ck(planted and int(colony.call("storage_total", primary, Food.FOOD_ITEM_ID)) == 1
		and int(colony.call("storage_total", secondary, Food.FOOD_ITEM_ID)) == 0
		and (colony.call("cargo_of", first_id) as Dictionary).is_empty()
		and str(scheduler.call("owner_of", claim)).is_empty(),
		"actual berry bush remains after the second leg consumes its exact seed and releases the claim")
	finish()
