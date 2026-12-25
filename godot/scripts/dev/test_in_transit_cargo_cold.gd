extends SceneTree

## Controlled production fixture; second invocation uses direct load_slot, not the main menu.
## Linux example from the repository root (Godot 4.7.2, project already imported):
##   export XDG_DATA_HOME=$(mktemp -d /tmp/uf-meal-reserve-cargocold.XXXXXXXX)
##   godot --headless --path godot --script res://scripts/dev/test_in_transit_cargo_cold.gd
##   godot --headless --path godot --script res://scripts/dev/test_in_transit_cargo_cold.gd -- --meal-reserve-cold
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
		get_tree().quit(0 if _all_checks_ok() and total == (4 if cold else 7) else 1)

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
		var carrying := await _wait_until(func() -> bool: return int(colony.call("cargo_of", CARRIER).get("count", 0)) > 0 \
			and colony.call("cargo_of", CARRIER).get("item_type_id") == BERRY, 1800)
		_check("genuine harvested berry cargo in transit", carrying)
		if not carrying:
			return
		_controller.call("set_simulation_paused", true)
		var witness := FileAccess.open("user://in-transit-witness.json", FileAccess.WRITE)
		if witness == null:
			return
		witness.store_string(JSON.stringify({"actor": CARRIER, "stove": stove, "bin": bin, "cargo": colony.call("cargo_of", CARRIER),
			"bin_count": colony.call("storage_total", bin, BERRY), "output": local_stock(center)}))
		witness.close()
		_check("in-transit save succeeds", _controller.call("player_save").get("ok", false))

	func verify() -> void:
		var witness = JSON.parse_string(FileAccess.get_file_as_string("user://in-transit-witness.json"))
		var loaded: Dictionary = _controller.call("load_slot", RS_SLOT)
		_check("same slot loads in separate process", loaded.get("ok", false))
		if not loaded.get("ok", false) or not witness is Dictionary:
			return
		_controller.call("set_simulation_paused", true)
		var colony: Object = _controller.call("colony_object")
		var cargo: Dictionary = colony.call("cargo_of", str(witness.actor))
		_check("cargo identity and quantity survive load", cargo.get("cargo_id") == witness.cargo.cargo_id
			and cargo.get("item_type_id") == witness.cargo.item_type_id and int(cargo.get("count", -1)) == int(witness.cargo.count))
		_check("warehouse has not recreated withdrawn berries", int(colony.call("storage_total", str(witness.bin), BERRY)) == int(witness.bin_count))
		var stove := str(witness.stove)
		var center: Vector2i = colony.call("building_interact_tile", stove)
		_check("remaining reserve order restores without creating output", colony.call("meal_reserve", stove)
			and colony.call("production_enabled", stove) and local_stock(center) == int(witness.output))
