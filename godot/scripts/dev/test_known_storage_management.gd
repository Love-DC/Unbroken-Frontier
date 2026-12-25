extends SceneTree
## Controlled fog regression for registered containers.
## Linux: XDG_DATA_HOME=/tmp/uf-known-storage.<unique> godot --headless \
##   --path godot --fixed-fps 30 --script \
##   res://scripts/dev/test_known_storage_management.gd -- --isolated-headless
## Native: isolated APPDATA and matching UF_CI_ISOLATED_PROFILE uf-known-storage-<unique>.
const Fixture = preload("res://scenes/dev/production_test.tscn")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	var safe := Guard.exact_native_window("uf-known-storage")
	if OS.get_name() == "Linux" and DisplayServer.get_name() == "headless" \
			and "--isolated-headless" in OS.get_cmdline_user_args():
		safe = Guard.exact_home("uf-known-storage.") != ""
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
	const TEST_SLOT := "known_storage"
	const LOG := ItemTypesScript.ID_WOOD_LOG
	var hud: Node
	var ledger: Object
	var origins: Array[Vector2i] = []

	func _dispatch() -> void:
		await exercise()
		var n := (_report.checks as Dictionary).size()
		print("UF_KNOWN_STORAGE passed=%d total=%d" % [_passed_count(), n])
		get_tree().quit(0 if n == 8 and _all_checks_ok() else 1)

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

	func exercise() -> void:
		if not await _prepare_world(TEST_SLOT):
			return
		_controller.call("set_simulation_paused", true)
		hud = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		ledger = _controller.call("colony_object")
		for index in 2:
			var resident: Node = _controller.call("_colonist_by_id", _colonist_id(index))
			origins.append(resident.call("world_tile"))
		var tile := Vector2i.ZERO
		var id := ""
		for y in range(-4, 5):
			for x in range(-4, 5):
				var candidate := origins[0] + Vector2i(x, y)
				if candidate in origins or _controller.call("tile_state", candidate) != ExplorationScript.VISIBLE:
					continue
				if not bool((ledger.call("can_place", "wood_storage", candidate) as Dictionary).get("ok", false)):
					continue
				id = str((_controller.call("place_building", "wood_storage", candidate) as Dictionary).get("id", ""))
				if not id.is_empty():
					tile = candidate
					break
			if not id.is_empty():
				break
		_check("visible owned container fixture exists", not id.is_empty() and ledger.call("is_complete", id))
		if id.is_empty():
			return
		ledger.call("add_storage", id, LOG, 2)
		var visible_rows := await open_rows(tile)
		_check("ordinary sight context retains filter", index_of(visible_rows, "wood_intake_planks") >= 0)
		hud.call("close_context_menu")
		await set_sight(true)
		_check("fixture genuinely explored but out of sight", _controller.call("tile_state", tile) == ExplorationScript.EXPLORED)
		var rows := await open_rows(tile)
		_check("fog menu is policy-only", rows.size() == 2 and index_of(rows, "wood_intake_planks") >= 0 \
			and index_of(rows, "retrieve") < 0)
		var changed := await choose(rows, "wood_intake_planks")
		_check("fog menu applies existing filter; stock stays", changed and ledger.call("wood_intake_mode", id) == "planks" \
			and ledger.call("storage_total", id, LOG) == 2)
		hud.call("close_context_menu")
		await click_tile(tile, MOUSE_BUTTON_LEFT)
		var view: Dictionary = _controller.call("inspect_target")
		_check("inspection reads owned stock without live building or neighborhood stats",
			view.get("id") == id and view.get("managed_storage", false)
			and (view.get("storage", {}) as Dictionary).get("items", {}).get(LOG) == 2 and not view.has("hp"))
		var payload: Dictionary = _controller.call("context_actions_for_inspection", id)
		_check("inspection opens policy-only menu", index_of(payload.get("actions", []), "wood_intake_logs") >= 0)
		var wrong: Dictionary = _controller.call("context_actions_for_target", {"kind": "building", "id": id,
			"tile": tile + Vector2i(0, 8), "visible": false})
		_check("identical ID at wrong cell is rejected", (wrong.get("actions", []) as Array).is_empty())
