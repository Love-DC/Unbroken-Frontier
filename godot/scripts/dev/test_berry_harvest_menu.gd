extends SceneTree
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Save := preload("res://scripts/world/world_save.gd")
const TEST_SLOT := "berry_menu_mark_ci"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	var cold := OS.get_cmdline_user_args() == PackedStringArray(["--berry-menu-cold"])
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-berry-menu-") \
			or (actual.to_lower() != expected.to_lower() if win else actual != expected) \
			or (not cold and DirAccess.dir_exists_absolute("user://saves")) \
			or (cold and not Save.new(TEST_SLOT).has_save_file()):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	var driver := BerryDriver.new()
	driver.cold = cold
	fixture.add_child(driver)
	root.add_child(fixture)

class BerryDriver extends "res://scripts/dev/production_driver.gd":
	const SLOT_MARK := "berry_menu_mark_ci"
	const BERRY := "food.berry"
	const Types := preload("res://scripts/world/plant_types.gd")
	const MARK := "mark_berry_harvest"
	const BAD := Vector2i(30000, 30000)
	var cold := false

	func _dispatch() -> void:
		if cold:
			await verify()
		else:
			await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_BERRY_MENU phase=%s passed=%d total=%d" % ["cold" if cold else "play", _passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == (3 if cold else 13) else 1)

	func shrub_near(origin: Vector2i, ripe: bool, skip: Vector2i = BAD) -> Vector2i:
		for r in range(1, 28):
			for y in range(-r, r + 1):
				for x in range(-r, r + 1):
					if maxi(absi(x), absi(y)) != r:
						continue
					var tile := origin + Vector2i(x, y)
					if tile == skip or not bool(_controller.call("is_tile_walkable", tile)):
						continue
					var info: Dictionary = _controller.call("plant_info", tile)
					if info.get("available", false) and int(info.get("species", 0)) == Types.BERRY_BUSH \
							and not info.get("corrupted", true) and bool(info.get("mature", false)) == ripe:
						return tile
		return BAD

	func expose(tile: Vector2i) -> void:
		# Fixture positions only: the existing natural plant/biomass isn't touched.
		_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(tile + Vector2i(1, 0)))
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(tile + Vector2i(2, 1)))
		(_controller.get("fog") as Object).call("refresh_visible")
		_focus(tile)
		await _wait_frames(6)

	func at(tile: Vector2i) -> Dictionary:
		_focus(tile)
		await _wait_frames(3)
		var screen: Vector2 = _controller.get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		return _controller.call("context_actions_at_screen", screen)

	func exercise() -> void:
		if not await _prepare_world(SLOT_MARK):
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_split_profiles")
		var near: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		var ripe := shrub_near(near, true)
		var other := shrub_near(near, true, ripe)
		_check("two naturally generated ripe shrubs", ripe != BAD and other != BAD)
		if ripe == BAD or other == BAD:
			return
		await expose(ripe)
		var entry := await at(ripe)
		var target: Dictionary = entry.get("target", {})
		var options_ok: bool = str(target.get("kind", "")) == "plant" and target.get("visible", false) and _has_action(entry, MARK)
		_check("real visible ripe menu offers marking plus Move", options_ok and _has_action(entry, "move_to_tile"))
		if not options_ok:
			return
		var settings: Object = _controller.get("work_settings")
		var before: float = _controller.call("plant_info", ripe).get("biomass", 0.0)
		var accepted: Dictionary = _controller.call("execute_context_action", MARK)
		_check("marks through same persistent queue without touching harvest stock", accepted.get("ok", false)
			and settings.berry_marks.has(ripe) and _controller.call("ground_item_count", ripe, BERRY) == 0)
		entry = await at(ripe)
		_check("repeat does not create a second action or mark", not _has_action(entry, MARK) and settings.berry_marks.size() == 1)
		await expose(other)
		entry = await at(other)
		var offered := _has_action(entry, MARK)
		for i in 2:
			_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(other + Vector2i(20, 20)))
		(_controller.get("fog") as Object).call("refresh_visible")
		var denied: Dictionary = _controller.call("execute_context_action", MARK)
		_check("stale menu after fog closes cannot mark", offered and not denied.get("ok", false) and not settings.berry_marks.has(other))
		await expose(ripe)
		var bin := _place_finished("wood_food_bin", [ripe + Vector2i(4, 1), ripe + Vector2i(3, 0), ripe + Vector2i(2, 2)])
		_check("real pantry nearby", not bin.is_empty())
		if bin.is_empty():
			return
		_controller.call("set_simulation_paused", false)
		await _wait_frames(75)
		var colony: Object = _controller.call("colony_object")
		_check("mark waits with no ordinary forager",
			float(_controller.call("plant_info", ripe).get("biomass", 0.0)) >= before - 0.001
			and _controller.call("ground_item_count", ripe, BERRY) == 0
			and colony.call("storage_total", bin, BERRY) == 0)
		_controller.call("set_simulation_paused", true)
		_set_priority(CARRIER, WorkSettingsScript.JOB_FORAGING, 3)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 2)
		await _wait_frames(30)
		_check("game pause does not run the waiting mark", colony.call("storage_total", bin, BERRY) == 0)
		_controller.call("set_simulation_paused", false)
		var delivered := await _wait_until(func() -> bool: return int(colony.call("storage_total", bin, BERRY)) > 0, 1100)
		_check("single available worker truly harvests and hauls on resume", delivered
			and float(_controller.call("plant_info", ripe).get("biomass", before)) < before)
		_controller.call("set_simulation_paused", true)
		_check("existing clear still removes the first mark", _controller.call("mark_berry_rect", ripe, ripe, true) == 1)
		entry = await at(ripe)
		_check("depleted shrub is not offered after actual harvest", not bool(_controller.call("plant_info", ripe).get("mature", false))
			and not _has_action(entry, MARK))
		await expose(other)
		_check("existing G designation backend still marks another shrub", _controller.call("mark_berry_rect", other, other, false) == 1)
		_check("same slot saves pending mark and stocked berries", _controller.call("player_save").get("ok", false))

	func verify() -> void:
		var result: Dictionary = _controller.call("load_slot", SLOT_MARK)
		_check("cold reads same slot", result.get("ok", false))
		if not result.get("ok", false):
			return
		var settings: Object = _controller.get("work_settings")
		var colony: Object = _controller.call("colony_object")
		_check("original existing marks format preserved the one pending mark", settings.berry_marks.size() == 1)
		_check("naturally harvested pantry berries still stored", int(colony.call("storage_total_all", BERRY)) > 0)
