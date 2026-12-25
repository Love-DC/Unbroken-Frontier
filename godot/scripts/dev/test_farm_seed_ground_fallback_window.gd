extends SceneTree

## Both stocked pantries become unreachable; production must fetch and sow a real loose berry.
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
	print("FARM_SEED_GROUND_FALLBACK %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FARM_SEED_GROUND_FALLBACK passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-farm-seed-ground-fallback.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-farm-seed-ground-fallback-") \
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
	var args := OS.get_cmdline_user_args()
	var direct := args == PackedStringArray(["--uf-farm-seed-direct"])
	if (not direct and args != PackedStringArray(["--uf-farm-seed-ground-fallback"])) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	var invalid := Vector2i(999, 999)
	var source := invalid
	var plot := invalid
	game.call("debug_block_tile", primary_entry)
	game.call("debug_block_tile", second_entry)
	for offset in [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]:
		var pile: Vector2i = from + offset
		if pile in [primary_entry, second_entry, other.call("world_tile")] \
				or int(game.call("tile_state", pile)) != World.VISIBLE \
				or not bool(game.call("is_tile_walkable", pile)) or bool(game.call("has_ground_items", pile)):
			continue
		var approach: Dictionary = game.call("_plan_adjacent", from, pile, 4, 1024)
		if not bool(approach.get("ok", false)):
			continue
		for y in range(-3, 4):
			for x in range(-3, 4):
				var candidate := from + Vector2i(x, y)
				if candidate in [from, pile, primary_entry, second_entry] \
						or candidate.distance_squared_to(pile) > 9 \
						or not bool(game.call("_plantable_farm_tile", candidate)):
					continue
				var onward: Dictionary = game.call("_plan_adjacent", approach.goal, candidate, 4, 1024)
				if bool(onward.get("ok", false)):
					source = pile
					plot = candidate
					break
			if source != invalid:
				break
		if source != invalid:
			break
	if source == invalid or int(game.call("mark_farm_rect", plot, plot, false)) != 1 \
			or not bool(game.call("_add_ground_items", source, Food.FOOD_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	var candidates: Array = game.call("_farm_candidates", [first_id])
	var first_pr: Dictionary = game.call("find_path", from, primary_entry, 256)
	var other_pr: Dictionary = game.call("find_path", from, second_entry, 256)
	if not ck(candidates.size() == 1 and candidates[0].get("building") == primary \
			and not bool(first_pr.get("ok", false)) and not bool(other_pr.get("ok", false)),
			"two real stocked pantry destinations cannot be reached"):
		finish()
		return
	var seed_candidate: Dictionary = candidates[0]
	game.call("debug_unblock_tile", second_entry)
	var normal: Dictionary = game.call("_probe_candidate", first, seed_candidate, {"calls": 0, "limit": 10}, 10)
	game.call("debug_block_tile", second_entry)
	if not ck(bool(normal.get("ok", false)) and normal.get("selected_fetch", {}).get("building") == secondary \
			and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 1,
			"still use the existing reachable alternate pantry before the loose berry"):
		finish()
		return
	var short: Dictionary = game.call("_probe_candidate", first, seed_candidate, {"calls": 0, "limit": 1}, 1)
	if not ck(not bool(short.get("ok", false)) and int(short.get("calls", 0)) <= 1 \
			and short.get("selected_fetch", {}).is_empty(),
			"insufficient dispatch budget neither fetches nor substitutes a seed"):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var ground_key: String = game.call("_ground_pickup_key", source)
	if not bool(scheduler.call("claim", ground_key, other_id)):
		finish()
		return
	var reserved: Dictionary = game.call("_probe_candidate", first, seed_candidate, {"calls": 0, "limit": 10}, 10)
	if not ck(not bool(reserved.get("ok", false)) and str(scheduler.call("owner_of", ground_key)) == other_id \
			and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 1,
			"cannot use a loose berry already reserved for another resident"):
		finish()
		return
	scheduler.call("release", ground_key, other_id)
	# Exercise the same physical pickup with no pantry candidate at all.
	var expected_stock := 0 if direct else 1
	if direct:
		for pantry in [primary, secondary]:
			if not colony.call("remove_storage", pantry, Food.FOOD_ITEM_ID, 1).get("ok", false):
				finish()
				return
		var loose: Array = game.call("_farm_candidates", [first_id])
		if loose.size() != 1 or loose[0].get("tile") != source or loose[0].has("building"):
			finish()
			return
	game.call("_dispatch_pass")
	if not ck(str(first.get("work_kind")) == "sow_fetch" and str(first.get("work_building_id")).is_empty() \
			and first.get("work_tile") == source and str(scheduler.call("owner_of", ground_key)) == first_id \
			and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 1,
			"automatic dispatch reserves and walks to the real ground berry without moving it"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var pickup_seen := false
	var sow_seen := false
	var planted := false
	var claim: String = game.call("_sow_key", plot)
	for elapsed in range(1100):
		var cargo: Dictionary = colony.call("cargo_of", first_id)
		var held: bool = int(cargo.get("count", 0)) == 1 and str(cargo.get("item_type_id", "")) == Food.FOOD_ITEM_ID
		pickup_seen = pickup_seen or (held and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 0)
		sow_seen = sow_seen or (held and str(first.get("work_source")) == "auto" and str(first.get("work_kind")) == "sow" \
			and first.get("work_tile") == plot and str(scheduler.call("owner_of", claim)) == first_id)
		var cell: Dictionary = game.call("plant_cell_anywhere", plot)
		planted = int(cell.get("species", -1)) == Plant.BERRY_BUSH
		if planted:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(pickup_seen and sow_seen and planted and (colony.call("cargo_of", first_id) as Dictionary).is_empty() \
			and int(colony.call("storage_total", primary, Food.FOOD_ITEM_ID)) == expected_stock \
			and int(colony.call("storage_total", secondary, Food.FOOD_ITEM_ID)) == expected_stock \
			and str(scheduler.call("owner_of", claim)).is_empty() and str(scheduler.call("owner_of", ground_key)).is_empty(),
			"one real ground berry becomes one farm bush without consuming pantry stock")
	finish()
