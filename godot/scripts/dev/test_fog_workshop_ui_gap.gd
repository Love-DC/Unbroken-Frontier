extends SceneTree
## Isolated B UI supplement, not an A/C rerun. Windows: fresh APPDATA and
## matching UF_CI_ISOLATED_PROFILE with basename uf-fog-workshop-ui-<unique>.
## Linux/headless: XDG_DATA_HOME=/tmp/uf-fog-workshop-ui.<unique>.
const Fixture = preload("res://scenes/dev/production_test.tscn")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	var safe := Guard.exact_native_window("uf-fog-workshop-ui")
	if OS.get_name() == "Linux" and DisplayServer.get_name() == "headless" \
			and "--isolated-headless" in OS.get_cmdline_user_args():
		safe = Guard.exact_home("uf-fog-workshop-ui.") != ""
		root.size = Vector2i(900, 600)
	if not safe or DirAccess.dir_exists_absolute("user://saves"):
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
	const Research = preload("res://scripts/world/research_tree.gd")
	const Disk = preload("res://scripts/world/world_save.gd")
	const TEST_SLOT := "fog_workshop_ui_only"
	var hud: Node

	func _dispatch() -> void:
		await exercise()
		var n := (_report.checks as Dictionary).size()
		print("UF_FOG_WORKSHOP_UI passed=%d total=%d" % [_passed_count(), n])
		get_tree().quit(0 if n == 13 and _all_checks_ok() else 1)

	func click(point: Vector2, which: int = MOUSE_BUTTON_LEFT) -> void:
		var motion := InputEventMouseMotion.new()
		motion.position = point
		get_viewport().push_input(motion, true)
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = point
			event.global_position = point
			event.button_index = which
			event.pressed = pressed
			get_viewport().push_input(event, true)
			await _wait_frames(1)

	func fog_point(id: String) -> Vector2:
		var tile := _origin_tile(id)
		_focus(tile)
		await _wait_frames(4)
		var viewport := get_viewport()
		var world := ExplorationScript.tile_center_world(tile)
		var zoom: float = _controller.call("camera_zoom")
		# Retain actual input; move the camera when the touch HUD covers the site.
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
				_controller.call("map_memory").call("clear_visible")
				return screen
		push_error("No unobstructed point for the fogged workshop test target")
		return viewport.get_canvas_transform() * world

	func open_rows(id: String) -> Array:
		await click(await fog_point(id), MOUSE_BUTTON_RIGHT)
		return hud.call("context_menu_actions")

	func row_index(rows: Array, action: String) -> int:
		for i in rows.size():
			if rows[i].get("id") == action:
				return i
		return -1

	func invoke(rows: Array, action: String) -> bool:
		var i := row_index(rows, action)
		if i < 0:
			return false
		var rect: Rect2 = hud.call("context_menu_row_rect", i)
		if not rect.has_area() or not get_viewport().get_visible_rect().has_point(rect.get_center()):
			return false
		await click(rect.get_center())
		await _wait_frames(2)
		return true

	func exercise() -> void:
		if not await _prepare_world(TEST_SLOT):
			return
		_controller.call("set_simulation_paused", true)
		hud = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var ledger: Object = _controller.call("colony_object")
		var stove := _place_finished(BuildingTypesScript.TYPE_WOOD_COOKSTOVE, WORKSHOP_ORIGINS)
		var plank := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, STORAGE_ORIGINS)
		_check("two completed independent fixtures", stove != "" and plank != "")
		if stove == "" or plank == "":
			return
		# Reveal each test site with a resident, then move both out of vision.
		var fog: Object = _controller.get("fog")
		for site in [stove, plank]:
			_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(_origin_tile(site) + Vector2i(1, 1)))
			fog.call("refresh_visible")
		for index in 2:
			_controller.call("debug_move_colonist_keep_work", index, ExplorationScript.tile_center_world(Vector2i(-12 + index, -12)))
		fog.call("refresh_visible")
		await click(await fog_point(stove))
		await _wait_frames(4)
		var inspect: Dictionary = _controller.call("inspect_target")
		var cook := hud.find_child("CookOneMeal", true, false) as Button
		var pause := hud.find_child("PauseInspectedProduction", true, false) as Button
		var card: String = hud.call("inspect_text")
		_check("real left-click opens fogged own inspection", inspect.get("id") == stove \
			and not inspect.get("visible", true) and inspect.has("production") and cook.is_visible_in_tree() \
			and card.contains("Production:") and not card.contains("Health"), card)
		if not cook.is_visible_in_tree():
			return
		await click(cook.get_global_rect().get_center())
		await _wait_frames(4)
		_check("fogged inspection button writes one ordinary batch", ledger.production_enabled(stove) \
			and ledger.production_remaining(stove) == 1 and pause.is_visible_in_tree())
		if not pause.is_visible_in_tree():
			return
		await click(pause.get_global_rect().get_center())
		await _wait_frames(4)
		_check("fogged pause retains the same batch", not ledger.production_enabled(stove) \
			and ledger.production_remaining(stove) == 1)
		var rows := await open_rows(stove)
		var alt_recipes: Array = RecipeTypesScript.alternatives_for(BuildingTypesScript.TYPE_WOOD_COOKSTOVE)
		_check("paused order prevents alternate overwrite", not alt_recipes.is_empty() \
			and not rows.any(func(r): return str(r.get("id", "")).begins_with("alternate_recipe")))
		if alt_recipes.is_empty():
			return
		var alt := str(alt_recipes[0])
		var discarded := await invoke(rows, "discard_paused_batch")
		_check("real menu discards only paused finite order", discarded and ledger.production_remaining(stove) == 0 \
			and not ledger.production_enabled(plank))
		rows = await open_rows(stove)
		var ordered := await invoke(rows, "alternate_recipe:" + alt)
		_check("legal alternate is usable after loss of sight", ordered and ledger.production_recipe_of(stove) == alt \
			and ledger.production_enabled(stove) and ledger.production_remaining(stove) == 1, alt)
		rows = await open_rows(plank)
		_check("locked technology hides plank reserve", row_index(rows, "plank_reserve_start") < 0 \
			and not ledger.is_unlocked(Research.TECH_STOCK_PLANNING))
		hud.call("close_context_menu")
		var unlock: Dictionary = _controller.call("debug_credit_research", Research.TECH_STOCK_PLANNING, Research.required_seconds(Research.TECH_STOCK_PLANNING))
		rows = await open_rows(plank)
		var started := await invoke(rows, "plank_reserve_start")
		_check("existing tech unlock permits reserve behind fog", started and ledger.has_output_reserve(plank) \
			and ledger.production_enabled(plank), str(unlock) + " " + str(rows))
		var before: int = ledger.plank_reserve_target(plank)
		rows = await open_rows(plank)
		var changed := await invoke(rows, "plank_reserve_change")
		var target: int = ledger.plank_reserve_target(plank)
		_check("reserve target change keeps order enabled", changed and target > 0 and target != before \
			and ledger.production_enabled(plank), "%d -> %d" % [before, target])
		rows = await open_rows(plank)
		var paused := await invoke(rows, "production_toggle")
		_check("paused reserve remains the same intent", paused and not ledger.production_enabled(plank) \
			and ledger.plank_reserve_target(plank) == target)
		var saved := bool(_controller.call("save_slot", TEST_SLOT))
		var read := Disk.new(TEST_SLOT).load_world()
		var restored: Object = read.get("colony_state", null)
		_check("disk order matches the displayed workshop intent", saved and read.get("ok", false) \
			and restored != null and restored.production_recipe_of(stove) == alt \
			and restored.production_remaining(stove) == 1 and restored.production_enabled(stove) \
			and not restored.production_enabled(plank) and restored.plank_reserve_target(plank) == target, str(read.get("error", "")))
		rows = await open_rows(plank)
		var resumed := await invoke(rows, "production_toggle")
		_check("resume preserves reserve instead of converting to a new order", resumed \
			and ledger.production_enabled(plank) and ledger.plank_reserve_target(plank) == target \
			and ledger.production_recipe_of(stove) == alt)
