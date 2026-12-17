extends SceneTree
const Fixture := preload("res://scenes/dev/production_test.tscn")
const SLOT := "mvp05b_production"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-order-stock-") \
			or (actual.to_lower() != expected.to_lower() if win else actual != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	var driver := CompletionDriver.new()
	fixture.add_child(driver)
	root.add_child(fixture)

class CompletionDriver extends "res://scripts/dev/production_driver.gd":
	const LOG := "wood.log"
	const PLANK := "wood.plank"
	const COMPLETE_TEXT := "%s: order complete. Last batch placed %d × %s on the ground."
	const NONE := Vector2i(30000, 30000)

	func _dispatch() -> void:
		await exercise()
		var checks: Dictionary = _report["checks"]
		for key in checks:
			if not checks[key].get("ok", false):
				print("FAIL ", key)
		print("UF_ORDER_TO_STOCK passed=%d total=%d" % [_passed_count(), checks.size()])
		get_tree().quit(0 if _all_checks_ok() and checks.size() == 11 else 1)

	func log_near(origin: Vector2i) -> Vector2i:
		for y in range(-9, 10):
			for x in range(-9, 10):
				var at := origin + Vector2i(x, y)
				if _controller.call("monster_is_visible", at) and int(_controller.call("ground_item_count", at, LOG)) >= 4:
					return at
		return NONE

	func workshop_near(near: Vector2i) -> String:
		for y in range(-5, 6):
			for x in range(-5, 6):
				var at := near + Vector2i(x, y)
				if at.distance_to(near) <= 2.0 or not _controller.call("monster_is_visible", at) \
						or not _controller.call("monster_is_visible", at + Vector2i(1, 0)):
					continue
				var result: Dictionary = _controller.call("place_building", "wood_workshop", at)
				if result.get("ok", false):
					return str(result.id)
		return ""

	func at_menu(id: String) -> Dictionary:
		var tile := _origin_tile(id)
		_focus(tile)
		await _wait_frames(4)
		var screen: Vector2 = _controller.get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		return _controller.call("context_actions_at_screen", screen)

	func exercise() -> void:
		if not await _prepare_world(SLOT):
			return
		_controller.call("debug_split_profiles")
		var colony: Object = _controller.call("colony_object")
		var actor: Node = _controller.get_node("Colonists").get_child(0)
		var near: Vector2i = actor.call("world_tile")
		var tree := NONE
		var spot := NONE
		for radius in range(4, 25):
			for y in range(-radius, radius + 1):
				for x in range(-radius, radius + 1):
					if maxi(absi(x), absi(y)) != radius:
						continue
					var at := near + Vector2i(x, y)
					var info: Dictionary = _controller.call("tree_info", at)
					if not info.get("mature", false) or info.get("corrupted", true) or int(info.get("growth", 0)) < 80:
						continue
					for step in [Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 0), Vector2i(-2, 0)]:
						if _controller.call("is_tile_walkable", at + step):
							spot = at + step
							tree = at
							break
					if tree != NONE:
						break
				if tree != NONE:
					break
			if tree != NONE:
				break
		if tree != NONE:
			_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(spot))
			near = spot
			(_controller.get("fog") as Object).call("refresh_visible")
		_controller.call("set_simulation_paused", false)
		_set_priority(CARRIER, WorkSettingsScript.JOB_CHOPPING, 3)
		var felled := await _wait_until(func() -> bool: return log_near(near) != NONE, 850)
		_set_priority(CARRIER, WorkSettingsScript.JOB_CHOPPING, 0)
		_check("player prioritizes chopping and real trees produce natural logs", felled)
		if not felled:
			return
		var stack := log_near(near)
		var took: Dictionary = _controller.call("command_selected_pickup", stack)
		var picked: bool = took.get("ok", false) and await _wait_until(func() -> bool: return int(colony.call("carried_count", CARRIER)) >= 4)
		_check("selected actor physically picks up natural wood", picked)
		if not picked:
			return

		TranslationServer.set_locale("en")
		var complete := COMPLETE_TEXT % [Text.building_name("wood_workshop"), 1, Text.item_name(PLANK)]
		near = actor.call("world_tile")
		var abandoned := workshop_near(near)
		await at_menu(abandoned)
		var queued: Dictionary = _controller.call("execute_context_action", "production_1")
		_check("placing a one-plank order does not claim completion", abandoned != "" and queued.get("ok", false) \
			and _ground_total(PLANK) == 0 and not str(_controller.call("toast_text")).contains("order complete"))
		await at_menu(abandoned)
		var canceled: Dictionary = _controller.call("execute_context_action", "demolish")
		_check("demolishing a pending workshop never announces completion", canceled.get("ok", false) \
			and _ground_total(PLANK) == 0 and not str(_controller.call("toast_text")).contains("order complete"))
		var workshop := workshop_near(near)
		await at_menu(workshop)
		var order: Dictionary = _controller.call("execute_context_action", "production_4")
		if not order.get("ok", false):
			return
		_check("player chooses a real finite four plank order", colony.call("production_remaining", workshop) == 4)
		await at_menu(workshop)
		var pause: Dictionary = _controller.call("execute_context_action", "production_toggle")
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 3)
		await _wait_frames(16)
		_check("pausing a pending order creates nothing and no completion", pause.get("ok", false) \
			and not colony.call("production_enabled", workshop) and _ground_total(PLANK) == 0 \
			and not str(_controller.call("toast_text")).contains("order complete"))
		await at_menu(workshop)
		var resume: Dictionary = _controller.call("execute_context_action", "production_toggle")
		var partial := false
		var false_positive := false
		var final_toast := ""
		for frame in 2200:
			await get_tree().process_frame
			var left: int = colony.call("production_remaining", workshop)
			var toast := str(_controller.call("toast_text"))
			if left > 0 and left < 4:
				partial = true
				false_positive = false_positive or toast.contains("order complete")
			if left == 0:
				final_toast = toast
				break
		_check("real intermediate cycles produce no repetitive toast", resume.get("ok", false) and partial and not false_positive)
		_check("four planks physically land with hauling disabled", _ground_total(PLANK) == 4 \
			and not colony.call("production_enabled", workshop) and colony.call("production_remaining", workshop) == 0 \
			and int(colony.call("storage_total_all", PLANK)) == 0)
		_check("final toast names exact last batch on ground rather than claiming storage", final_toast == complete)
		var hud := _controller.get_node_or_null("HUD")
		_check("existing HUD consumes the same one-time completion text", hud != null and str(hud.call("_toast_or_hint")) == complete)
		var store := ""
		for y in range(-6, 7):
			for x in range(-6, 7):
				var at := near + Vector2i(x, y)
				if at.distance_to(near) <= 3.0 or not _controller.call("monster_is_visible", at) \
						or not _controller.call("monster_is_visible", at + Vector2i(1, 0)):
					continue
				var valid: Dictionary = _controller.call("place_building", "wood_storehouse", at)
				if valid.get("ok", false):
					store = str(valid.id)
					break
			if not store.is_empty():
				break
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 3)
		var later := await _wait_until(func() -> bool: return not store.is_empty() and int(colony.call("storage_total", store, PLANK)) > 0, 2000)
		_check("the same ground planks enter the wood storehouse only after real hauling resumes", later and int(colony.call("storage_total", store, PLANK)) + _ground_total(PLANK) == 4 \
			and _controller.call("selected_colonist_id") == CARRIER)
