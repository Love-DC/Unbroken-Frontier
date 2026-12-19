extends SceneTree

## Godot 4.7.2 rendered 900×600, disposable /tmp/uf-targeted-scanner-* XDG profile.
const Scene := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const SLOT := "uf_targeted_scanner"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if not Guard.exact_native_window("uf-targeted-scanner") or Saves.new(SLOT).has_save_file():
		printerr("Use a rendered 900x600 window and a fresh isolated uf-targeted-scanner-* profile.")
		quit(2)
		return
	var controller := Scene.instantiate()
	var driver := controller.get_node("ProductionDriver")
	controller.remove_child(driver)
	driver.free()
	controller.add_child(TargetedDriver.new())
	root.add_child(controller)


class TargetedDriver extends "res://scripts/dev/production_driver.gd":
	const Ledger := preload("res://scripts/world/underground_ledger.gd")
	const WorldCoords := preload("res://scripts/world/chunk_coords.gd")
	const OreKinds := preload("res://scripts/world/surface_ore.gd")

	func _dispatch() -> void:
		await _verify_once()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_TARGETED_SCANNER passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if total == 5 and _all_checks_ok() else 1)

	func _verify_once() -> void:
		if not await _prepare_world(SLOT):
			return
		_controller.call("debug_credit_research", "deep_drilling", 3.0)
		_controller.call("debug_credit_research", "ground_penetrating_scanner", 4.0)
		var scanner := _place_finished("underground_scanner", WORKSHOP_ORIGINS)
		if scanner.is_empty():
			return
		var origin := _origin_tile(scanner)
		var colony: Object = _controller.call("colony_object")
		var hud := _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var shadow := Ledger.new()
		var found: Dictionary = shadow.discover(WorldCoords.SEED, scanner, origin)
		if found.is_empty():
			return
		var ore_id := int(found.ore_id)
		var ore_item := "ore.iron" if ore_id == OreKinds.ORE_IRON else "ore.copper"
		var colonist_id := str(_controller.call("selected_colonist_id"))
		var unit: Node = _controller.call("_colonist_by_id", colonist_id)
		var scheduler: Object = _controller.get("scheduler")
		var claim := "industrial:" + scanner
		_controller.call("set_simulation_paused", true)
		await _open(origin)
		var row := _row(hud, "industrial_scan_once:" + ore_item)
		_check("targeted_menu_does_not_discover", row >= 0 and int(colony.call("deposit_count")) == 0
			and _row(hud, "industrial_operate") >= 0)
		if row < 0:
			return
		await _click_at((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		_check("only_selected_operator_has_order", str(scheduler.call("owner_of", claim)) == colonist_id
			and str(unit.get("work_tech")) == ore_item and int(colony.call("deposit_count")) == 0)
		_controller.call("set_simulation_paused", false)
		var arrived := await _wait_until(func() -> bool:
			return bool(unit.call("is_working")) and not bool(unit.get("has_move_target")), 500)
		await _wait_frames(35)
		_controller.call("set_simulation_paused", true)
		_check("without_power_no_discovery", arrived and int(colony.call("deposit_count")) == 0
			and str(scheduler.call("owner_of", claim)) == colonist_id)
		var generator := _place_generator(origin)
		if generator.is_empty() or not bool(_controller.call("_industrial_powered", scanner)):
			return
		_controller.call("set_simulation_paused", false)
		var finished := await _wait_until(func() -> bool:
			return int(colony.call("deposit_count")) == 1 and str(scheduler.call("owner_of", claim)).is_empty(), 700)
		_controller.call("set_simulation_paused", true)
		var first_rows: Array = colony.call("underground_deposits")
		_check("powered_once_yields_only_targeted_type", finished and first_rows.size() == 1
			and int(first_rows[0].get("ore_id", 0)) == ore_id and not bool(unit.get("has_work_target")))
		await _open(origin)
		row = _row(hud, "industrial_operate")
		if row < 0:
			return
		await _click_at((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		_controller.call("set_simulation_paused", false)
		var normal := await _wait_until(func() -> bool: return int(colony.call("deposit_count")) >= 2, 700)
		_controller.call("set_simulation_paused", true)
		var after_rows: Array = colony.call("underground_deposits")
		_check("normal_scanning_remains_continuous_and_keeps_prior_ore", normal and not first_rows.is_empty()
			and after_rows.has(first_rows[0]) and str(scheduler.call("owner_of", claim)) == colonist_id)

	func _open(tile: Vector2i) -> void:
		_focus(tile)
		await _wait_frames(5)
		await _click_world_tile(tile, MOUSE_BUTTON_RIGHT)

	func _place_generator(origin: Vector2i) -> String:
		var cells: Array[Vector2i] = []
		for delta: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2),
			Vector2i(2, 1), Vector2i(2, -1), Vector2i(-2, 1), Vector2i(-2, -1)]:
			cells.append(origin + delta)
		return _place_finished("basic_generator", cells)

	func _row(hud: Node, action: String) -> int:
		var actions: Array = hud.call("context_menu_actions")
		for i in actions.size():
			if str(actions[i].get("id", "")) == action:
				return i
		return -1
