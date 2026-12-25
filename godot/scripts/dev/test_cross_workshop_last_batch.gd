extends SceneTree
## With imports ready, run in a fresh /tmp/uf-cross-workshop.* HOME/XDG_DATA_HOME
## using Godot --headless --path godot --fixed-fps 60 --script <this resource>.
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	if Guard.exact_home("uf-cross-workshop.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(Probe.new())
	root.add_child(scene)

class Probe extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await exercise()
		var total := (_report.checks as Dictionary).size()
		print("UF_CROSS_WORKSHOP passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if total == 9 and _all_checks_ok() else 1)

	func owner(site: String) -> String:
		return _controller.call("debug_claim_owner", "produce:" + site)

	func exercise() -> void:
		if not await _prepare_world("uf_cross_workshop"):
			return
		var workshop_type := BuildingTypesScript.TYPE_WOOD_WORKSHOP
		var first := _place_finished(workshop_type, WORKSHOP_ORIGINS)
		var second := _place_finished(workshop_type, WORKSHOP_ORIGINS)
		var storage := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		var a := _colonist_id(0)
		var b := _colonist_id(1)
		_check("two distinct workshops and two distinct residents", not first.is_empty() and not second.is_empty() and first != second and not storage.is_empty() and not a.is_empty() and not b.is_empty() and a != b)
		if first.is_empty() or second.is_empty() or first == second or storage.is_empty() or a.is_empty() or b.is_empty() or a == b:
			return
		var colony: Object = _controller.call("colony_object")
		var log_item := ItemTypesScript.ID_WOOD_LOG
		var plate_before := _plank_total()
		var raw_before := int(_totals(log_item).total)
		colony.call("add_storage", storage, log_item, 1)
		_set_priority(a, WorkSettingsScript.JOB_PRODUCTION, 1)
		_set_priority(b, WorkSettingsScript.JOB_PRODUCTION, 1)
		var first_order: Dictionary = _controller.call("command_set_production", first, true, 1)
		var second_order: Dictionary = _controller.call("command_set_production", second, true, 1)
		_check("both ordinary finite orders enabled and one batch seeded", first_order.ok and second_order.ok and int(_totals(log_item).total) == raw_before + 1 and colony.call("storage_total", storage, log_item) == 1)
		_controller.call("debug_dispatch_now")
		var winner := first if not owner(first).is_empty() else second
		var waiting := second if winner == first else first
		var first_actor := owner(winner)
		_check("only one workshop claims before pickup", first_actor in [a, b] and owner(waiting).is_empty() and colony.call("storage_total", storage, log_item) == 1 and colony.call("cargo_total", log_item) == 0)
		if first_actor not in [a, b]:
			return
		# Pause the winning order through the normal player command, before a movement frame.
		var cancellation: Dictionary = _controller.call("command_set_production", winner, false)
		_check("player pause releases claim without moving the material", cancellation.ok and owner(winner).is_empty() and colony.call("storage_total", storage, log_item) == 1)
		var next_actor := b if first_actor == a else a
		_controller.call("select_colonist", 0 if first_actor == a else 1)
		var previous: Node = _controller.call("_colonist_by_id", first_actor)
		var redirected := _issue_detour(_detour_tiles(previous.call("world_tile")), 0)
		_controller.call("debug_dispatch_now")
		_check("other actor can now claim the other workshop", redirected and owner(waiting) == next_actor and owner(winner).is_empty(), "redirect=%s next=%s claim=%s jobs=%s" % [redirected, next_actor, owner(waiting), _controller.call("work_report")])
		var saw_cargo := false
		var peak_cargo := 0
		for frame in 2400:
			await get_tree().process_frame
			var carried: int = colony.call("cargo_total", log_item)
			peak_cargo = maxi(peak_cargo, carried)
			if carried == 1 and colony.call("storage_total", storage, log_item) == 0:
				saw_cargo = saw_cargo or colony.call("cargo_of", next_actor).get("item_type_id", "") == log_item
			if _plank_total() == plate_before + 1 and not colony.call("production_enabled", waiting):
				break
		_check("one witnessed withdrawal into the other actor's real cargo", saw_cargo and peak_cargo == 1)
		_check("only the second finite order settles", _plank_total() == plate_before + 1 and not colony.call("production_enabled", waiting) and colony.call("production_remaining", waiting) == 0 and colony.call("production_remaining", winner) == 1)
		_check("one physical input consumed with no carried or stored remainder", int(_totals(log_item).total) == raw_before and colony.call("storage_total", storage, log_item) == 0 and colony.call("cargo_total", log_item) == 0)
		_controller.call("command_set_production", winner, true)
		for frame in 8:
			_controller.call("debug_dispatch_now")
			await get_tree().process_frame
		_check("resume with empty input cannot reserve or settle again", _plank_total() == plate_before + 1 and owner(winner).is_empty() and colony.call("production_remaining", winner) == 1)
