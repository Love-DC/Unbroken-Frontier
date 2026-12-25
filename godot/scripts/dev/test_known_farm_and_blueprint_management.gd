extends SceneTree
## Controlled v0.1 Batch 02 UI regression. No world rule override.
## Linux: XDG_DATA_HOME=/tmp/uf-known-management.<unique> godot --headless \
##   --path godot --fixed-fps 30 --script \
##   res://scripts/dev/test_known_farm_and_blueprint_management.gd -- --isolated-headless
## Native: isolated APPDATA and matching UF_CI_ISOLATED_PROFILE uf-known-management-<unique>.
const Fixture = preload("res://scenes/dev/production_test.tscn")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	var safe := Guard.exact_native_window("uf-known-management")
	if OS.get_name() == "Linux" and DisplayServer.get_name() == "headless" \
			and "--isolated-headless" in OS.get_cmdline_user_args():
		safe = Guard.exact_home("uf-known-management.") != ""
		root.size = Vector2i(900, 600)
	if not safe or DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("en")
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(Probe.new())
	root.add_child(scene)


class Probe extends "res://scripts/dev/production_driver.gd":
	const TEST_SLOT := "known_management"
	const WALL := "wood_wall"
	const LOG := ItemTypesScript.ID_WOOD_LOG
	const DISPATCH := "toggle_blueprint_auto_dispatch"
	const SOW := "farm_pause_tile"
	const HARVEST := "farm_pause_harvest_tile"
	var hud: Node
	var ledger: Object
	var settings: Object
	var origins: Array[Vector2i] = []

	func _dispatch() -> void:
		await exercise()
		var n := (_report.checks as Dictionary).size()
		print("UF_KNOWN_MANAGEMENT passed=%d total=%d" % [_passed_count(), n])
		get_tree().quit(0 if n == 24 and _all_checks_ok() else 1)

	func set_sight(hidden: bool) -> void:
		for index in origins.size():
			var tile := Vector2i(-12 + index, -12) if hidden else origins[index]
			_controller.call("debug_move_colonist_keep_work", index, ExplorationScript.tile_center_world(tile))
		_controller.get("fog").call("refresh_visible")
		if hidden:
			_controller.call("map_memory").call("clear_visible")
		await _wait_frames(3)

	func world_screen_point(tile: Vector2i) -> Vector2:
		_focus(tile)
		await _wait_frames(4)
		var viewport := get_viewport()
		var world := ExplorationScript.tile_center_world(tile)
		var zoom: float = _controller.call("camera_zoom")
		for fraction: Vector2 in [Vector2(0.5, 0.5), Vector2(0.60, 0.68), Vector2(0.69, 0.46),
				Vector2(0.68, 0.55), Vector2(0.50, 0.72), Vector2(0.26, 0.40)]:
			var desired := viewport.get_visible_rect().size * fraction
			var current: Vector2 = _controller.call("camera_position")
			_controller.call("debug_move_camera", current + ((viewport.get_canvas_transform() * world) - desired) / zoom)
			await _wait_frames(5)
			var screen := viewport.get_canvas_transform() * world
			var motion := InputEventMouseMotion.new()
			motion.position = screen
			motion.global_position = screen
			viewport.push_input(motion, true)
			await _wait_frames(1)
			if viewport.gui_get_hovered_control() == null:
				return screen
		return Vector2.INF

	func click_tile(tile: Vector2i, button: int) -> void:
		var pos := await world_screen_point(tile)
		if pos == Vector2.INF:
			return
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = pos
			event.global_position = pos
			event.button_index = button
			event.pressed = pressed
			get_viewport().push_input(event, true)
			await _wait_frames(1)

	func open_rows(tile: Vector2i) -> Array:
		hud.call("close_context_menu")
		await click_tile(tile, MOUSE_BUTTON_RIGHT)
		if not bool(hud.call("context_menu_open")):
			return []
		return hud.call("context_menu_actions")

	func index_of(rows: Array, action: String) -> int:
		for i in rows.size():
			if rows[i].get("id") == action:
				return i
		return -1

	func tap(pos: Vector2) -> void:
		if pos == Vector2.INF:
			return
		for pressed in [true, false]:
			var event := InputEventScreenTouch.new()
			event.index = 0
			event.position = pos
			event.pressed = pressed
			event.window_id = get_viewport().get_window_id()
			Input.parse_input_event(event)
			Input.flush_buffered_events()
			await _wait_frames(2)
		await _wait_frames(4)

	func tap_button(name: String) -> bool:
		var button := hud.find_child(name, true, false) as Button
		if not is_instance_valid(button) or not button.is_visible_in_tree() or button.disabled:
			return false
		var rect := button.get_global_rect()
		if not get_viewport().get_visible_rect().encloses(rect):
			return false
		await tap(rect.get_center())
		return true

	func choose(rows: Array, action: String) -> bool:
		var i := index_of(rows, action)
		if i < 0:
			return false
		# Use the visible menu's own row activation entry, not a direct domain write.
		hud.call("choose_context_action", i)
		await _wait_frames(2)
		return true

	func plant_paused(tile: Vector2i) -> bool:
		return bool(settings.call("farm_pause_active", tile, WorkSettingsScript.FARM_PAUSE_SOW))

	func harvest_paused(tile: Vector2i) -> bool:
		return bool(settings.call("farm_pause_active", tile, WorkSettingsScript.FARM_PAUSE_HARVEST))

	func blueprint(tile: Vector2i) -> String:
		return str((ledger.call("place_blueprint", WALL, tile) as Dictionary).get("id", ""))

	func narrow_view(payload: Dictionary) -> bool:
		for key in ["items", "counts", "mature", "plant", "growth", "remaining", "hp",
				"max_hp", "gather_amount", "construction", "delivered"]:
			if payload.has(key):
				return false
		return not bool(payload.get("visible", false))

	func exercise() -> void:
		if not await _prepare_world(TEST_SLOT):
			return
		_controller.call("set_simulation_paused", true)
		hud = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		ledger = _controller.call("colony_object")
		settings = _controller.get("work_settings")
		for index in 2:
			var resident: Node = _controller.call("_colonist_by_id", _colonist_id(index))
			origins.append(resident.call("world_tile"))
		var here := origins[0]
		var plots: Array[Vector2i] = []
		var sites: Array[Vector2i] = []
		for y in range(-4, 5):
			for x in range(-4, 5):
				var tile := here + Vector2i(x, y)
				if tile in origins or _controller.call("tile_state", tile) != ExplorationScript.VISIBLE:
					continue
				if bool(_controller.call("_plantable_farm_tile", tile)) and not bool(_controller.call("has_ground_items", tile)):
					plots.append(tile)
				if bool((ledger.call("can_place", WALL, tile) as Dictionary).get("ok", false)):
					sites.append(tile)
		if plots.size() < 2:
			_check("fixture has eligible visible plots", false)
			return
		var farm := plots[0]
		var unmarked := plots[1]
		var site_ids: Array[String] = []
		var site_tiles: Array[Vector2i] = []
		for tile in sites:
			if tile in [farm, unmarked]:
				continue
			var id := blueprint(tile)
			if not id.is_empty():
				site_ids.append(id)
				site_tiles.append(tile)
			if site_ids.size() == 3:
				break
		var marked := int(_controller.call("mark_farm_rect", farm, farm, false)) == 1
		_check("fixture: registered field and three distinct visible blueprints", marked and site_ids.size() == 3)
		if not marked or site_ids.size() != 3:
			return
		var visible_rows := await open_rows(farm)
		var visible_build := await open_rows(site_tiles[0])
		_check("visible positive control: real field and blueprint menu rows",
			index_of(visible_rows, SOW) >= 0 and index_of(visible_rows, HARVEST) >= 0
			and index_of(visible_build, DISPATCH) >= 0)

		hud.call("close_context_menu")
		await set_sight(true)
		_check("field, unmarked plot and blueprint truly explored but out of sight",
			_controller.call("tile_state", farm) == ExplorationScript.EXPLORED
			and _controller.call("tile_state", unmarked) == ExplorationScript.EXPLORED
			and _controller.call("tile_state", site_tiles[0]) == ExplorationScript.EXPLORED)
		var hidden_farm_rows := await open_rows(farm)
		var sow_action := await choose(hidden_farm_rows, SOW)
		hidden_farm_rows = await open_rows(farm)
		var harvest_action := await choose(hidden_farm_rows, HARVEST)
		_check("fogged registered farm menu commits both existing pause flags",
			sow_action and harvest_action and plant_paused(farm) and harvest_paused(farm))
		hidden_farm_rows = await open_rows(farm)
		var resumed := await choose(hidden_farm_rows, SOW)
		_check("fogged farm can resume sowing without changing harvest flag",
			resumed and not plant_paused(farm) and harvest_paused(farm))
		var absent := await open_rows(unmarked)
		_check("explored unmarked square never offers farm management",
			index_of(absent, SOW) < 0 and index_of(absent, HARVEST) < 0
			and not settings.get("farm_marks").has(unmarked))

		var old_rows := await open_rows(farm)
		var dropped: Dictionary = _controller.call("debug_add_ground_items", farm, LOG, 7)
		var new_rows := await open_rows(farm)
		hud.call("close_context_menu")
		await click_tile(farm, MOUSE_BUTTON_LEFT)
		var farm_view: Dictionary = _controller.call("inspect_target")
		_check("field management and inspection do not disclose a real hidden ground stack",
			dropped.get("ok", false) and _controller.call("ground_item_count", farm, LOG) == 7
			and old_rows == new_rows and narrow_view(farm_view))

		var rows := await open_rows(site_tiles[0])
		var paused := await choose(rows, DISPATCH)
		hud.call("close_context_menu")
		await click_tile(site_tiles[0], MOUSE_BUTTON_LEFT)
		var plan_view: Dictionary = _controller.call("inspect_target")
		_check("fogged existing blueprint pauses via its own registered ID, without live scene fields",
			paused and ledger.call("blueprint_auto_dispatch_paused", site_ids[0])
			and plan_view.get("id") == site_ids[0] and narrow_view(plan_view))
		rows = await open_rows(site_tiles[0])
		var resumed_blueprint := await choose(rows, DISPATCH)
		_check("fogged blueprint resumes without changing the other blueprint",
			resumed_blueprint and not ledger.call("blueprint_auto_dispatch_paused", site_ids[0])
			and not ledger.call("blueprint_auto_dispatch_paused", site_ids[1]))

		hud.call("close_context_menu")
		await tap(await world_screen_point(farm))
		var touch_farm: Dictionary = _controller.call("inspect_target")
		var farm_touch_open := await tap_button("InspectActions")
		var farm_touch_rows: Array = hud.call("context_menu_actions")
		var farm_touch_action := await tap_button("Action_farm_pause_harvest_tile")
		_check("touch uses the existing inspection action button to resume one's fogged farm",
			touch_farm.get("tile") == farm and touch_farm.get("managed_farm", false) and narrow_view(touch_farm)
			and farm_touch_open and index_of(farm_touch_rows, HARVEST) >= 0 and farm_touch_action
			and not harvest_paused(farm))
		hud.call("close_context_menu")
		await tap(await world_screen_point(site_tiles[0]))
		var touch_blueprint: Dictionary = _controller.call("inspect_target")
		var build_touch_open := await tap_button("InspectActions")
		var build_touch_rows: Array = hud.call("context_menu_actions")
		var build_touch_action := await tap_button("Action_toggle_blueprint_auto_dispatch")
		_check("touch uses the existing inspection action button to pause one's fogged blueprint",
			touch_blueprint.get("id") == site_ids[0] and touch_blueprint.get("managed_blueprint", false)
			and narrow_view(touch_blueprint) and build_touch_open and build_touch_rows.size() == 2
			and index_of(build_touch_rows, "demolish") >= 0
			and index_of(build_touch_rows, DISPATCH) >= 0 and build_touch_action
			and ledger.call("blueprint_auto_dispatch_paused", site_ids[0]))

		# Negative submit-time controls begin with a real, visible menu so the
		# assertions cannot pass because an already-blind menu never had the row.
		hud.call("close_context_menu")
		await set_sight(false)
		rows = await open_rows(farm)
		var removed := int(_controller.call("mark_farm_rect", farm, farm, true)) == 1
		await set_sight(true)
		var old_sow := await choose(rows, SOW)
		_check("stale farm menu cannot write after the designation is removed",
			removed and old_sow and not settings.get("farm_marks").has(farm)
			and not plant_paused(farm) and not harvest_paused(farm))
		await set_sight(false)
		_controller.call("debug_remove_ground_items", farm, LOG, 7)
		var original := int(_controller.call("mark_farm_rect", farm, farm, false)) == 1
		rows = await open_rows(farm)
		var re_marked := int(_controller.call("mark_farm_rect", farm, farm, true)) == 1 \
			and int(_controller.call("mark_farm_rect", farm, farm, false)) == 1
		await set_sight(true)
		var replaced_sow := await choose(rows, SOW)
		_check("same-cell re-designation also invalidates the old field action",
			original and re_marked and replaced_sow and not plant_paused(farm))
		await set_sight(false)
		rows = await open_rows(site_tiles[0])
		var before := bool(ledger.call("blueprint_auto_dispatch_paused", site_ids[0]))
		await set_sight(true)
		var continued := await choose(rows, DISPATCH)
		_check("a matching blueprint action remains valid when visibility changes while the menu is open",
			continued and bool(ledger.call("blueprint_auto_dispatch_paused", site_ids[0])) != before)
		await set_sight(false)
		rows = await open_rows(site_tiles[1])
		var removed_site := bool(ledger.call("remove_building", site_ids[1]))
		var replacement := blueprint(site_tiles[1])
		await set_sight(true)
		var old_dispatch := await choose(rows, DISPATCH)
		_check("stale blueprint menu cannot pause a same-coordinate replacement",
			removed_site and old_dispatch and not replacement.is_empty()
			and replacement != site_ids[1] and not ledger.call("blueprint_auto_dispatch_paused", replacement))
		await set_sight(false)
		var final_site := site_ids[2]
		var bill: Dictionary = ledger.call("build_materials", final_site)
		var needed := int(bill.get(LOG, 0))
		var delivery: Dictionary = ledger.call("deliver_material", final_site, LOG, needed)
		rows = await open_rows(site_tiles[2])
		var completion: Dictionary = ledger.call("advance_construction", final_site, 60.0)
		await set_sight(true)
		var activated := await choose(rows, DISPATCH)
		_check("old pause row rejects a blueprint that completed while the menu was open",
			delivery.get("accepted", 0) == needed and needed > 0 and completion.get("completed", false)
			and activated and ledger.call("is_complete", final_site)
			and not ledger.call("blueprint_auto_dispatch_paused", final_site))

		rows = await open_rows(site_tiles[1])
		var canceled := await choose(rows, "demolish")
		_check("fogged unsupplied blueprint can be canceled", canceled and not ledger.call("has_building", replacement))
		await set_sight(false)
		replacement = blueprint(site_tiles[1])
		await set_sight(true)
		rows = await open_rows(site_tiles[1])
		var delivered_after_offer: Dictionary = ledger.call("deliver_material", replacement, LOG, 1)
		var stale_cancel := await choose(rows, "demolish")
		_check("fog cancel rejects a stale row after material delivery, preserving the ledger",
			delivered_after_offer.get("accepted", 0) == 1 and stale_cancel and ledger.call("has_building", replacement)
			and int((ledger.call("delivered_of", replacement) as Dictionary).get(LOG, 0)) == 1)

		rows = await open_rows(site_tiles[1])
		var ground_before := int(_controller.call("ground_item_count", site_tiles[1], LOG))
		_controller.set("_inject_transfer_fault", "cancel_blueprint_ground")
		var failed := await choose(rows, "demolish")
		_controller.set("_inject_transfer_fault", "")
		_check("supplied fog cancellation rolls back the exact anchor on fault", failed
			and ledger.call("has_building", replacement)
			and int(_controller.call("ground_item_count", site_tiles[1], LOG)) == ground_before)
		rows = await open_rows(site_tiles[1])
		var refunded := await choose(rows, "demolish")
		_check("supplied fog cancellation returns goods once at the construction anchor",
			refunded and not ledger.call("has_building", replacement)
			and int(_controller.call("ground_item_count", site_tiles[1], LOG)) == ground_before + 1)
		var streamer: Object = _controller.get("_streamer")
		var remote := Vector2i(96, 96)
		var was_unloaded := not bool(streamer.call("has_active_chunk_at", remote))
		var remote_baseline: Array[int] = []
		var remote_written := bool(streamer.call("edit_ground_cell", remote,
			func(data: Object, local: Vector2i) -> bool:
				remote_baseline.append(int(data.call("get_ground_item_count", local, LOG)))
				return bool(data.call("add_ground_items", local, LOG, 1).get("ok", false)), true))
		_check("exact-cell write succeeds without activating the nonresident chunk",
			was_unloaded and remote_written and not streamer.call("has_active_chunk_at", remote))
		var saved := bool(_controller.call("save_slot", TEST_SLOT))
		var loaded: Dictionary = _controller.call("load_slot", TEST_SLOT)
		await _wait_frames(60)
		ledger = _controller.call("colony_object")
		_check("reloaded cancellation keeps the returned quantity and removed blueprint",
			saved and loaded.get("ok", false) and not ledger.call("has_building", replacement)
			and int(_controller.call("ground_item_count", site_tiles[1], LOG)) == ground_before + 1)

		streamer = _controller.get("_streamer")
		var remote_reloaded: Array[int] = []
		streamer.call("edit_ground_cell", remote,
			func(data: Object, local: Vector2i) -> bool:
				remote_reloaded.append(int(data.call("get_ground_item_count", local, LOG)))
				return false, true)
		_check("cold slot read persists the nonresident ground write without duplication",
			saved and loaded.get("ok", false) and remote_baseline.size() == 1 and remote_reloaded.size() == 1
			and remote_reloaded[0] == remote_baseline[0] + 1)

		# Exercise the same context command after genuinely unloading a supplied
		# blueprint's chunk. Keeping the camera off-site prevents a repaint.
		await set_sight(false)
		var anchor: Vector2i = site_tiles[1]
		var offscreen_site := blueprint(anchor)
		var offscreen_delivery: Dictionary = ledger.call("deliver_material", offscreen_site, LOG, 1)
		var anchor_count := int(_controller.call("ground_item_count", anchor, LOG))
		var coords := preload("res://scripts/world/chunk_coords.gd")
		var chunk: Vector2i = coords.world_to_chunk(anchor)
		var away := anchor + Vector2i(224, 0)
		for index in origins.size():
			_controller.call("debug_move_colonist_keep_work", index,
				ExplorationScript.tile_center_world(away + Vector2i(index, 0)))
		_focus(away)
		_controller.get("fog").call("refresh_visible")
		for _frame in 600:
			if not streamer.call("has_active_chunk_at", anchor) and streamer.call("is_chunk_cached", chunk):
				break
			await _wait_frames(1)
		var unloaded := not bool(streamer.call("has_active_chunk_at", anchor)) \
			and bool(streamer.call("is_chunk_cached", chunk))
		var known: bool = _controller.call("tile_state", anchor) == ExplorationScript.EXPLORED
		var menu: Dictionary = _controller.call("_offer_context_actions",
			{"kind": "building", "id": offscreen_site, "tile": anchor, "visible": false, "managed_blueprint": true})
		var canceled_offscreen: Dictionary = _controller.call("execute_context_action", "demolish")
		var offscreen_count: Array[int] = []
		streamer.call("edit_ground_cell", anchor,
			func(data: Object, local: Vector2i) -> bool:
				offscreen_count.append(int(data.call("get_ground_item_count", local, LOG)))
				return false, true)
		_check("supplied blueprint cancels through context after actual chunk eviction from the active set",
			unloaded and known and anchor_count >= 0 and offscreen_delivery.get("accepted", 0) == 1
			and index_of(menu.get("actions", []), "demolish") >= 0 and canceled_offscreen.get("ok", false)
			and not ledger.call("has_building", offscreen_site) and not streamer.call("has_active_chunk_at", anchor)
			and offscreen_count == [anchor_count + 1])
