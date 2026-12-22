extends SceneTree

## Godot 4.7.2, true 900×600 window. Use a new uf-cook-reserved-* profile.
## --path godot --resolution 900x600 --script res://scripts/dev/test_cook_pickup_reservation.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if DisplayServer.get_name() == "headless" or not home.is_absolute_path() or home != home.simplify_path() \
			or not home.get_file().begins_with("uf-cook-reserved-") \
			or (app.to_lower() != expected.to_lower() if win else app != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	fixture.add_child(Probe.new())
	root.add_child(fixture)

class Probe extends "res://scripts/dev/production_driver.gd":
	const BERRY := "food.berry"

	func _dispatch() -> void:
		await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_COOK_RESERVED passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 20 else 1)

	func row(stove: String) -> Dictionary:
		var rows: Array = _controller.call("production_report", stove)
		return rows[0] if not rows.is_empty() else {}

	func exercise() -> void:
		if not await _prepare_world("cook_reservation_isolated"):
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var near: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		var origins: Array[Vector2i] = []
		for y in range(-5, 6):
			for x in range(-5, 6):
				if absi(x) + absi(y) > 3:
					origins.append(near + Vector2i(x, y))
		var a := _place_finished("wood_cookstove", origins)
		var b := _place_finished("wood_cookstove", origins)
		var bin := _place_finished("wood_food_bin", origins)
		_check("two real finished stoves and one pantry", not a.is_empty() and not b.is_empty() and not bin.is_empty())
		if a.is_empty() or b.is_empty() or bin.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		_controller.call("command_set_production", a, true, 1)
		_controller.call("command_set_production", b, true, 1)
		var count: int = row(a).get("input_count", 0)
		_check("empty pantry keeps ordinary lack-of-stock line", count > 0 and row(a).get("status") == "waiting for input"
			and Text.waiting_input_text(row(a)).contains("库存 0"))
		_check("single physical batch entered the pantry", colony.call("add_storage", bin, BERRY, count).get("accepted") == count)
		_check("zero and negative ingredient requests have no allocatable stock",
			_controller.call("_available_recipe_stock", BERRY, 0) == 0
			and _controller.call("_available_recipe_stock", BERRY, -1) == 0)
		_check("supplied without reservations still waits for worker", row(a).get("status") == "waiting for worker"
			and row(b).get("status") == "waiting for worker")
		var tile_bin: Vector2i = colony.call("building_origin", bin)
		_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(tile_bin + Vector2i(2, 2)))
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(tile_bin + Vector2i(3, 2)))
		_controller.call("_sync_navigation_bindings")
		_controller.call("select_colonist", 1)
		var first: Dictionary = _controller.call("command_retrieve_from_storage", bin, count, BERRY)
		_check("manual fetch holds the batch without taking it", first.ok and row(a).input_free == 0
			and row(a).input_stored == count and row(b).status == "waiting for input")
		_controller.call("select_colonist", 0)
		var second: Dictionary = _controller.call("command_retrieve_from_storage", bin, 1, BERRY)
		_check("second resident cannot book the same batch", not second.ok)
		if second.ok:
			cancel_fetch(0)
		_controller.call("select_colonist", 1)
		var repeat: Dictionary = _controller.call("command_retrieve_from_storage", bin, count, BERRY)
		_check("same resident can replace their order without double counting", repeat.ok
			and _controller.call("_free_stock", bin, BERRY, _colonist_id(1)) == count
			and _controller.call("_free_stock", bin, BERRY) == 0)
		cancel_fetch(1)
		_check("manual cancellation releases the physical batch", row(a).input_free == count
			and colony.call("storage_total", bin, BERRY) == count)
		# A failed cargo commit must restore stock and immediately free the claim.
		var actor: Node2D = _controller.get_node("Colonists").get_child(1)
		var before := actor.global_position
		var ordered: Dictionary = _controller.call("command_retrieve_from_storage", bin, 1, BERRY)
		var entry: Vector2i = colony.call("building_interact_tile", bin)
		actor.global_position = ExplorationScript.tile_center_world(entry)
		_controller.call("debug_inject_transfer_fault", "cargo_add")
		_controller.call("_apply_retrieve_cycle", actor, entry)
		_controller.call("debug_clear_transfer_fault")
		actor.global_position = before
		_check("failed handoff releases the claim and restores stock", ordered.ok
			and colony.call("cargo_of", _colonist_id(1)).is_empty() and row(a).input_free == count
			and not _controller.get("_retrieve_orders").has(_colonist_id(1)))
		# One more unit permits two independent trips. Losing a unit in transit
		# must never permit the first arrival to consume the other claim.
		colony.call("add_storage", bin, BERRY, 1)
		var one: Dictionary = _controller.call("command_retrieve_from_storage", bin, count, BERRY)
		_controller.call("select_colonist", 0)
		var two: Dictionary = _controller.call("command_retrieve_from_storage", bin, 1, BERRY)
		_check("independent quantities can share a pantry", one.ok and two.ok
			and row(a).input_free == 0 and row(a).input_stored == count + 1)
		colony.call("remove_storage", bin, BERRY, 1)
		actor.global_position = ExplorationScript.tile_center_world(entry)
		_controller.call("_apply_retrieve_cycle", actor, entry)
		actor.global_position = before
		_check("shortage at arrival cannot consume a competing claim",
			not _controller.get("_retrieve_orders").has(_colonist_id(1))
			and _controller.get("_retrieve_orders").has(_colonist_id(0))
			and colony.call("cargo_of", _colonist_id(1)).is_empty()
			and colony.call("storage_total", bin, BERRY) == count)
		cancel_fetch(0)
		_controller.call("select_colonist", 1)
		var claimed: Dictionary = _controller.call("command_retrieve_from_storage", bin, count, BERRY)
		_set_priority(_colonist_id(0), WorkSettingsScript.JOB_PRODUCTION, 4)
		_controller.call("_dispatch_pass")
		_check("dispatch skips the reserved batch", claimed.ok and row(a).status == "waiting for input"
			and row(b).status == "waiting for input" and colony.call("storage_total", bin, BERRY) == count)
		cancel_fetch(1)
		_controller.call("_dispatch_pass")
		var assigned := a if row(a).get("status") == "fetching input" else b
		var other := b if assigned == a else a
		var waiting := row(other)
		_check("actual scheduler assigned a pickup while berries remain physically in pantry",
			row(assigned).get("status") == "fetching input" and waiting.get("status") == "waiting for input"
			and waiting.get("input_stored") == count and colony.call("storage_total", bin, BERRY) == count)
		var tile: Vector2i = colony.call("building_origin", other)
		_controller.get("fog").call("refresh_visible")
		_focus(tile)
		await _wait_frames(7)
		var pos: Vector2 = get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		_controller.call("inspect_at_screen", pos)
		await _wait_frames(5)
		var text: String = hud.call("inspect_text")
		var production_line := ""
		for line in text.split("\n"):
			if line.contains("等待") and line.contains("浆果"):
				production_line = line
				break
		var panel: Control = hud.get_node("InspectPanel")
		var body: Label = panel.find_child("Body", true, false) as Label
		var rect := panel.get_global_rect()
		_check("inspect projects the real stove waiting on reserved stock",
			_controller.call("inspect_target").get("id") == other and not production_line.is_empty())
		_check("actual localized status gives physical and unreserved quantities on one line",
			production_line.contains("仓有 %d，可用 0" % count) and waiting.get("input_free") == 0, production_line)
		_check("real 900x600 panel and label fit", get_viewport().get_visible_rect().size == Vector2(900, 600)
			and get_viewport().get_visible_rect().encloses(rect) and rect.encloses(body.get_global_rect())
			and not rect.intersects(hud.call("colonist_card_rect")) and body.size.x >= body.get_minimum_size().x)
		_controller.call("command_set_production", assigned, false)
		hud.call("refresh_now")
		_check("actual pause releases reservation without taking berries",
			row(other).get("status") == "waiting for worker" and colony.call("storage_total", bin, BERRY) == count
			and not str(hud.call("inspect_text")).contains("可用 0"))
		_controller.call("_dispatch_pass")
		_check("other stove takes the existing pickup using the same stock",
			row(other).get("status") == "fetching input" and colony.call("storage_total", bin, BERRY) == count)
		_controller.call("select_colonist", 1)
		var conflict: Dictionary = _controller.call("command_retrieve_from_storage", bin, 1, BERRY)
		_check("manual retrieval respects the other cook's live claim", not conflict.ok
			and row(other).status == "fetching input" and colony.call("storage_total", bin, BERRY) == count)

	func cancel_fetch(index: int) -> void:
		_controller.get_node("Colonists").get_child(index).call("stop")
		_controller.call("_release_finished_manual_claims")
