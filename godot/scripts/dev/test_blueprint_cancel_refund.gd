extends SceneTree

## Controlled real controller, menus, item stacks, and save. No real profile.
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var windows := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if windows else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if windows else "godot") + "/app_userdata/Unbroken Frontier")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-cancel-bp-") \
			or (app.to_lower() != expected.to_lower() if windows else app != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(CancelDriver.new())
	root.add_child(scene)

class CancelDriver extends "res://scripts/dev/production_driver.gd":
	const CANCEL_SLOT := "blueprint_cancel_ci"
	const WOOD := "wood.log"

	func _dispatch() -> void:
		await _check_cancel()
		await _wait_frames(60)
		var total := (_report["checks"] as Dictionary).size()
		print("UF_BLUEPRINT_CANCEL passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 17 else 1)

	func _cancel_from_context(id: String) -> Dictionary:
		var tile := _origin_tile(id)
		_focus(tile)
		await _wait_frames(2)
		var payload: Dictionary = _controller.call("context_actions_at_screen", _world_to_screen(tile))
		if not _has_action(payload, "demolish"):
			return {"ok": false, "error": "no demolish action"}
		return _controller.call("execute_context_action", "demolish")

	func _check_cancel() -> void:
		var started := await _prepare_world(CANCEL_SLOT)
		_check("fresh_controlled_colony", started)
		if not started:
			return
		_controller.call("set_simulation_paused", true)
		var colony: Object = _controller.call("colony_object")
		var row := _place_blueprint(BuildingTypesScript.TYPE_WOOD_WORKSHOP)
		var empty := str(row.get("id", ""))
		var empty_tile := _origin_tile(empty)
		var nearby := ExplorationScript.tile_center_world(empty_tile + Vector2i(0, 2))
		_controller.call("debug_move_colonist_keep_work", 1, nearby)
		(_controller.get("fog") as Object).call("refresh_visible")
		await _wait_until(func() -> bool: return int(_controller.call("ground_item_count", empty_tile, WOOD)) >= 0, 300)
		var before := int(_controller.call("ground_item_count", empty_tile, WOOD))
		var answer: Dictionary = await _cancel_from_context(empty)
		_check("empty_context_cancel_returns_no_material", empty != "" and answer.get("ok", false)
			and before >= 0 and not colony.call("has_building", empty) and int(_controller.call("ground_item_count", empty_tile, WOOD)) == before)
		if colony.call("has_building", empty):
			return
		row = _place_blueprint(BuildingTypesScript.TYPE_WOOD_WORKSHOP)
		var id := str(row.get("id", ""))
		var tile := _origin_tile(id)
		_check("partly_materialed_blueprint", id != "" and bool(colony.call("deliver_material", id, WOOD, 2).get("ok", false))
			and not colony.call("is_supplied", id))
		if id.is_empty():
			return
		await _wait_until(func() -> bool: return int(_controller.call("ground_item_count", tile, WOOD)) >= 0, 300)
		before = int(_controller.call("ground_item_count", tile, WOOD))
		var cargo: Dictionary = colony.call("add_cargo", CARRIER, WOOD, 1)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		_controller.call("set_simulation_paused", true)
		var key := "haul:%s:deliver:%s" % [id, CARRIER]
		_check("real_in_flight_delivery_and_reservation", cargo.get("ok", false)
			and str(_controller.call("debug_claim_owner", key)) == CARRIER and _site_job(id, "haul") == CARRIER)
		for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			_controller.call("debug_block_tile", tile + offset)
		answer = await _cancel_from_context(id)
		_check("no_walkable_ground_keeps_site_and_in_flight_work", not answer.get("ok", false)
			and answer.get("error") == "Cannot return delivered materials onto nearby ground"
			and colony.call("has_building", id) and colony.call("delivered_of", id).get(WOOD, 0) == 2
			and str(_controller.call("debug_claim_owner", key)) == CARRIER)
		_controller.call("debug_reset_dynamic_blocks")
		_controller.call("debug_inject_transfer_fault", "cancel_blueprint_ground")
		answer = await _cancel_from_context(id)
		_controller.call("debug_clear_transfer_fault")
		_check("failed_ground_write_keeps_materials_and_reservation", not answer.get("ok", false)
			and colony.call("has_building", id) and colony.call("delivered_of", id).get(WOOD, 0) == 2
			and int(_controller.call("ground_item_count", tile, WOOD)) == before
			and str(_controller.call("debug_claim_owner", key)) == CARRIER)
		answer = await _cancel_from_context(id)
		_check("context_cancel_returns_exact_delivered_amount", before >= 0 and answer.get("ok", false) and not colony.call("has_building", id)
			and int(_controller.call("ground_item_count", tile, WOOD)) == before + 2)
		_check("canceled_site_clears_claim_and_worker_but_not_cargo", str(_controller.call("debug_claim_owner", key)) == ""
			and _site_job(id, "haul").is_empty() and colony.call("cargo_of", CARRIER).get("count", 0) == 1)
		_check("repeat_cancellation_never_duplicates", not _controller.call("demolish_building", id)
			and int(_controller.call("ground_item_count", tile, WOOD)) == before + 2)
		var complete := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
		var finished_tile := _origin_tile(complete)
		var finished_before := int(_controller.call("ground_item_count", finished_tile, WOOD))
		_check("finished_demolition_still_does_not_refund", complete != "" and _controller.call("demolish_building", complete)
			and int(_controller.call("ground_item_count", finished_tile, WOOD)) == finished_before)
		var saved: Dictionary = _controller.call("player_save")
		_check("save_persists_cancel_and_spilled_material", saved.get("ok", false))
		var loaded: Dictionary = _controller.call("load_slot", CANCEL_SLOT)
		_check("same_slot_loads_after_cancellation", loaded.get("ok", false))
		var ready := await _wait_until(func() -> bool: return not _controller.call("actor_location_restore_pending"), 600)
		colony = _controller.call("colony_object")
		_check("save_reload_neither_resurrects_site_nor_duplicates_ground", ready and not colony.call("has_building", id)
			and int(_controller.call("ground_item_count", tile, WOOD)) == before + 2
			and colony.call("cargo_of", CARRIER).get("count", 0) == 1)
