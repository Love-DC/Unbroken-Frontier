extends SceneTree
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Save := preload("res://scripts/world/world_save.gd")
const TEST_SLOT := "meal_reserve_ci"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	var cold := OS.get_cmdline_user_args() == PackedStringArray(["--meal-reserve-cold"])
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-meal-reserve-") \
			or (actual.to_lower() != expected.to_lower() if win else actual != expected) \
			or (not cold and DirAccess.dir_exists_absolute("user://saves")) \
			or (cold and not Save.new(TEST_SLOT).has_save_file()):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	var driver := ReserveDriver.new()
	driver.cold = cold
	fixture.add_child(driver)
	root.add_child(fixture)

class ReserveDriver extends "res://scripts/dev/production_driver.gd":
	const RS_SLOT := "meal_reserve_ci"
	const BERRY := "food.berry"
	const MEAL := "food.meal"
	const Types := preload("res://scripts/world/plant_types.gd")
	const BAD := Vector2i(30000, 30000)
	var cold := false

	func _dispatch() -> void:
		if cold:
			await verify()
		else:
			await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_MEAL_RESERVE phase=%s passed=%d total=%d" % ["cold" if cold else "play", _passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == (4 if cold else 24) else 1)

	func shrub_near(origin: Vector2i) -> Vector2i:
		for r in range(1, 28):
			for y in range(-r, r + 1):
				for x in range(-r, r + 1):
					if maxi(absi(x), absi(y)) != r:
						continue
					var tile := origin + Vector2i(x, y)
					if not bool(_controller.call("is_tile_walkable", tile)):
						continue
					var info: Dictionary = _controller.call("plant_info", tile)
					if info.get("available", false) and int(info.get("species", 0)) == Types.BERRY_BUSH \
							and not info.get("corrupted", true) and info.get("mature", false):
						return tile
		return BAD

	func local_stock(center: Vector2i) -> int:
		var found := 0
		for y in range(-1, 2):
			for x in range(-1, 2):
				found += maxi(0, int(_controller.call("ground_item_count", center + Vector2i(x, y), MEAL)))
		return found

	func meal_tile(center: Vector2i) -> Vector2i:
		for y in range(-1, 2):
			for x in range(-1, 2):
				var tile := center + Vector2i(x, y)
				if int(_controller.call("ground_item_count", tile, MEAL)) > 0:
					return tile
		return BAD

	func menu_at(id: String) -> Dictionary:
		var tile := _origin_tile(id)
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(tile + Vector2i(0, 3)))
		(_controller.get("fog") as Object).call("refresh_visible")
		_focus(tile)
		await _wait_frames(4)
		var screen: Vector2 = _controller.get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		return _controller.call("context_actions_at_screen", screen)

	func inspect_stove(id: String) -> Dictionary:
		var tile := _origin_tile(id)
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(tile + Vector2i(0, 3)))
		(_controller.get("fog") as Object).call("refresh_visible")
		_focus(tile)
		await _wait_frames(4)
		var screen: Vector2 = _controller.get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		_controller.call("inspect_at_screen", screen)
		return _controller.call("inspect_target")
	
	func exercise() -> void:
		if not await _prepare_world(RS_SLOT):
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_split_profiles")
		var near: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		var berry := shrub_near(near)
		_check("naturally generated ripe wild berries", berry != BAD)
		if berry == BAD:
			return
		for i in 2:
			_controller.call("debug_move_colonist_keep_work", i,
				ExplorationScript.tile_center_world(berry + Vector2i(1 + i, 1)))
		(_controller.get("fog") as Object).call("refresh_visible")
		var bin := _place_finished("wood_food_bin", [berry + Vector2i(3, 0), berry + Vector2i(2, 2), berry + Vector2i(4, 1)])
		var stove := _place_finished("wood_cookstove", [berry + Vector2i(-2, 2), berry + Vector2i(0, 3), berry + Vector2i(-1, -2)])
		_check("real pantry and lone completed cookstove", bin != "" and stove != "")
		if bin.is_empty() or stove.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		var center: Vector2i = colony.call("building_interact_tile", stove)
		var menu := await menu_at(stove)
		var offered := _has_action(menu, "production_reserve_two")
		var started: Dictionary = _controller.call("execute_context_action", "production_reserve_two") if offered \
			else _controller.call("command_set_production", stove, true, 0)
		_check("real menu either enables reserve or legacy continuous baseline", started.get("ok", false))
		if not started.get("ok", false):
			return
		if offered:
			_controller.call("command_set_production", stove, false)
			var pre := await inspect_stove(stove)
			var denied: bool = not bool(_controller.call("command_cook_one_inspected", stove))
			_check("paused zero-progress reserve is not shown as idle or replaced by stale cook-one",
				str(pre.get("id", "")) == stove and not bool(pre.get("can_cook_one", false)) and denied
				and colony.call("meal_reserve", stove) and not colony.call("production_enabled", stove)
				and colony.call("production_remaining", stove) == 0 and colony.call("production_progress", stove) == 0.0)
			if not denied:
				return
			_controller.call("command_set_production", stove, true)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 3)
		_controller.call("set_simulation_paused", false)
		await _wait_frames(45)
		_check("zero raw food leaves enabled order waiting", local_stock(center) == 0 and colony.call("storage_total", bin, BERRY) == 0)
		_controller.call("set_simulation_paused", true)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
		_set_priority(CARRIER, WorkSettingsScript.JOB_FORAGING, 3)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 2)
		_controller.call("mark_berry_rect", berry, berry, false)
		_controller.call("set_simulation_paused", false)
		var supply := await _wait_until(func() -> bool: return int(colony.call("storage_total", bin, BERRY)) >= 5, 1400)
		_check("one worker brings naturally harvested raw berries into pantry", supply)
		if not supply:
			return
		_controller.call("set_simulation_paused", true)
		_set_priority(CARRIER, WorkSettingsScript.JOB_FORAGING, 0)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 3)
		var stocked_before := int(colony.call("storage_total", bin, BERRY))
		_controller.call("set_simulation_paused", false)
		var two := await _wait_until(func() -> bool: return local_stock(center) >= 2, 1600)
		_check("sole worker cooks two real meals without a hauler", two and local_stock(center) == 2)
		if not two:
			return
		await _wait_frames(260)
		_check("two stove-side meals prevent third fetch or production", local_stock(center) == 2
			and int(colony.call("storage_total", bin, BERRY)) == stocked_before - 2)
		_check("positive reserve is selected, not continuous", offered)
		if not offered:
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("command_set_production", stove, false)
		_controller.call("set_simulation_paused", false)
		var meal := meal_tile(center)
		_controller.call("select_colonist", 0)
		var pickup: Dictionary = _controller.call("command_selected_pickup", meal)
		var held := await _wait_until(func() -> bool: return colony.call("cargo_of", CARRIER).get("item_type_id", "") == MEAL, 1100)
		_check("player actually lifts a produced meal", pickup.get("ok", false) and held)
		if not held:
			return
		var withdrawn: int = colony.call("cargo_of", CARRIER).get("count", 0)
		var away := BAD
		var worker: Node = _controller.get_node("Colonists").get_child(0)
		var from: Vector2i = worker.call("world_tile")
		for delta: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3)]:
			var tile := center + delta
			if _controller.call("is_tile_walkable", tile) and _controller.call("find_path", from, tile, 4096).get("ok", false):
				away = tile
				break
		if away == BAD:
			return
		var walked: bool = _controller.call("command_selected_move", ExplorationScript.tile_center_world(away))
		var arrived := await _wait_until(func() -> bool: return worker.call("world_tile") == away, 1100)
		var dropped: Dictionary = _controller.call("command_selected_drop")
		_check("ordinary player movement and drop withdraw meal outside output footprint", walked and arrived
			and dropped.get("ok", false) and int(_controller.call("ground_item_count", away, MEAL)) == withdrawn)
		if not (walked and arrived and dropped.get("ok", false)):
			return
		var remaining := local_stock(center)
		_check("paused order excludes exactly the meals taken away", withdrawn > 0 and remaining == 2 - withdrawn)
		await _wait_frames(90)
		_check("paused reserve does not replenish", local_stock(center) == remaining)
		_controller.call("command_set_production", stove, true)
		var prefetched := await _wait_until(func() -> bool:
			return worker.get("work_kind") == "produce" and colony.call("cargo_of", CARRIER).get("item_type_id", "") == BERRY, 1100)
		_check("cook has already acquired real raw input before the race", prefetched)
		if not prefetched:
			return
		var raw_in_hand: int = colony.call("cargo_of", CARRIER).get("count", 0)
		var raw_in_bin: int = colony.call("storage_total", bin, BERRY)
		var helper := _colonist_id(1)
		# Control only the helper's location to make timing deterministic. This
		# uses the genuine pickup order for the meal(s) the player just moved.
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(away))
		(_controller.get("fog") as Object).call("refresh_visible")
		_controller.call("select_colonist", 1)
		var recovered: Dictionary = _controller.call("command_selected_pickup", away)
		var full := await _wait_until(func() -> bool:
			return colony.call("cargo_of", helper).get("item_type_id", "") == MEAL, 600)
		_check("player re-pickup tops up reserve while cook still carries berries", recovered.get("ok", false) and full
			and int(colony.call("cargo_of", helper).get("count", 0)) == withdrawn
			and local_stock(center) == remaining and raw_in_hand > 0
			and int(colony.call("cargo_of", CARRIER).get("count", 0)) == raw_in_hand)
		if not full:
			return
		var released := await _wait_until(func() -> bool: return _controller.call("debug_claim_owner", "produce:" + stove) == "", 650)
		await _wait_frames(100)
		var reasons: Array = _controller.call("work_note_history", CARRIER)
		var waits := reasons.filter(func(note: Dictionary) -> bool: return note.get("text", "") == "Two meals already counted")
		_check("commit stops once without consuming or refetching input or creating an extra meal", released and waits.size() == 1
			and _controller.call("debug_claim_owner", "produce:" + stove) == ""
			and colony.call("cargo_of", CARRIER).get("item_type_id", "") == BERRY
			and int(colony.call("cargo_of", CARRIER).get("count", 0)) == raw_in_hand
			and int(colony.call("storage_total", bin, BERRY)) == raw_in_bin
			and local_stock(center) == remaining)
		var outside_drop: Dictionary = _controller.call("command_selected_drop")
		_check("uncover the deficit again using only the real drop command", outside_drop.get("ok", false)
			and int(_controller.call("ground_item_count", away, MEAL)) == withdrawn)
		var again := await _wait_until(func() -> bool: return local_stock(center) == 2, 1600)
		_check("resumed reserve replenishes exactly the deficit", again and int(colony.call("storage_total", bin, BERRY)) == stocked_before - 2 - withdrawn)
		await _wait_frames(170)
		_check("reserve remains at target instead of restarting", local_stock(center) == 2)
		_controller.call("set_simulation_paused", true)
		_check("actual save writes active reserve mode", _controller.call("player_save").get("ok", false))
		var state: Dictionary = colony.call("serialize")
		for row: Dictionary in state.buildings:
			if row.get("id") == stove:
				row["meal_reserve"] = "true"
		_check("malformed reserve flag rejected before adoption", not ColonyStateScript.new().deserialize(state))
		var extra := _place_finished("wood_cookstove", [center + Vector2i(5, 0), center + Vector2i(0, 5), center + Vector2i(-5, 0)])
		_check("second stove suspends only the reserve policy", not extra.is_empty()
			and str(_controller.call("_meal_reserve_block", stove)).contains("one finished stove")
			and str(_controller.call("_meal_reserve_block", extra)).is_empty())
		if extra.is_empty():
			return
		var second_center: Vector2i = colony.call("building_interact_tile", extra)
		var normal := await inspect_stove(extra)
		var batch := bool(_controller.call("command_cook_one_inspected", extra))
		_check("ordinary idle stove keeps its real inspection shortcut", normal.get("can_cook_one", false)
			and batch and colony.call("production_remaining", extra) == 1)
		_controller.call("set_simulation_paused", false)
		var extra_done := await _wait_until(func() -> bool: return local_stock(second_center) == 1 and not bool(colony.call("production_enabled", extra)), 1500)
		_check("second stove still completes its ordinary one-meal order", batch and extra_done)

	func verify() -> void:
		var loaded: Dictionary = _controller.call("load_slot", RS_SLOT)
		_check("same slot loads in separate process", loaded.get("ok", false))
		if not loaded.get("ok", false):
			return
		var colony: Object = _controller.call("colony_object")
		var buildings: Array = colony.call("buildings_of_type", "wood_cookstove")
		if buildings.size() != 1:
			return
		var stove := str(buildings[0])
		var center: Vector2i = colony.call("building_interact_tile", stove)
		_check("enabled reserve mode persists", colony.call("meal_reserve", stove) and colony.call("production_enabled", stove))
		var ready := await _wait_until(func() -> bool: return local_stock(center) == 2, 250)
		_check("cold-load real stove output counted at target", ready)
		await _wait_frames(170)
		_check("cold continue does not duplicate production", local_stock(center) == 2)
