extends SceneTree
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Save := preload("res://scripts/world/world_save.gd")
const SLOT := "mvp05b_production"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	var cold := OS.get_cmdline_user_args() == PackedStringArray(["--delivery-cold"])
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-build-delivery-") \
			or (actual.to_lower() != expected.to_lower() if win else actual != expected) \
			or (not cold and DirAccess.dir_exists_absolute("user://saves")) \
			or (cold and not Save.new(SLOT).has_save_file()):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	var driver := DeliveryDriver.new()
	driver.cold = cold
	fixture.add_child(driver)
	root.add_child(fixture)

class DeliveryDriver extends "res://scripts/dev/production_driver.gd":
	const LOG := "wood.log"
	const ACTION := "deliver_blueprint"
	const NONE := Vector2i(30000, 30000)
	var cold := false

	func _dispatch() -> void:
		if cold:
			await verify()
		else:
			await exercise()
		var checks: Dictionary = _report["checks"]
		for key in checks:
			if not checks[key].get("ok", false):
				print("FAIL ", key)
		print("UF_BUILD_DELIVERY phase=%s passed=%d total=%d" % ["cold" if cold else "play", _passed_count(), checks.size()])
		get_tree().quit(0 if _all_checks_ok() and checks.size() == (2 if cold else 11) else 1)

	func log_near(origin: Vector2i) -> Vector2i:
		for y in range(-9, 10):
			for x in range(-9, 10):
				var at := origin + Vector2i(x, y)
				if _controller.call("monster_is_visible", at) and int(_controller.call("ground_item_count", at, LOG)) >= 3:
					return at
		return NONE

	func find_site(colony: Object, near: Vector2i, type_id: String, skip := NONE) -> String:
		for y in range(-4, 5):
			for x in range(-5, 6):
				var tile := near + Vector2i(x, y)
				if tile.distance_to(near) < 3.0 or not _controller.call("is_tile_walkable", tile) \
						or not _controller.call("monster_is_visible", tile) or tile.distance_to(skip) < 3.0:
					continue
				var result: Dictionary = colony.call("place_blueprint", type_id, tile)
				if result.get("ok", false):
					return str(result.id)
		return ""

	func at_menu(id: String) -> Dictionary:
		var tile := _origin_tile(id)
		_focus(tile)
		await _wait_frames(4)
		var screen: Vector2 = _controller.get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		return _controller.call("context_actions_at_screen", screen)

	func delivered(id: String) -> int:
		return int((_controller.call("building_delivered_materials", id) as Dictionary).get(LOG, 0))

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
					if not info.get("mature", false) or info.get("corrupted", true):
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
		var picked: bool = took.get("ok", false) and await _wait_until(func() -> bool: return int(colony.call("carried_count", CARRIER)) >= 3)
		_check("selected actor physically picks up natural wood", picked)
		if not picked:
			return
		near = actor.call("world_tile")
		var door := find_site(colony, near, "wood_door")
		var wall := find_site(colony, near, "wood_wall", _origin_tile(door))
		_check("two visible unfinished legal blueprints with automatic haul disabled", door != "" and wall != "" \
			and _controller.call("work_priority_of", CARRIER, WorkSettingsScript.JOB_HAULING) == 0)
		if door.is_empty() or wall.is_empty():
			return
		var before: int = colony.call("carried_count", CARRIER)
		var required: int = int((_controller.call("building_missing_materials", door) as Dictionary).get(LOG, 0))
		var menu := await at_menu(door)
		var offered := _has_action(menu, ACTION)
		_check("visible blueprint menu offers direct hand delivery", offered and required > 0 and before > required)
		if not offered:
			return
		# Change through the real world-selection gesture while the old delivery
		# action is offered. Primary remains the original, loaded carrier.
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(near + Vector2i(2, 2)))
		(_controller.get("fog") as Object).call("refresh_visible")
		var peer: Node2D = _controller.get_node("Colonists").get_child(1)
		var canvas: Transform2D = _controller.get_viewport().get_canvas_transform()
		var a: Vector2 = canvas * (actor as Node2D).global_position
		var b: Vector2 = canvas * peer.global_position
		var top := a.min(b) - Vector2(12, 12)
		var end := a.max(b) + Vector2(12, 12)
		_controller.call("_begin_world_selection_gesture", top, false)
		_controller.call("_draw_world_selection_gesture", end)
		_controller.call("_finish_world_selection_gesture", end)
		var refused_group: Dictionary = _controller.call("execute_context_action", ACTION)
		var group_menu := await at_menu(door)
		_check("a two-person marquee keeps primary but hides and refuses hand delivery without disturbing normal blueprint menu", \
			(_controller.call("selected_colonist_ids") as Array).size() == 2 and _controller.call("selected_colonist_id") == CARRIER \
			and not refused_group.get("ok", false) and not _has_action(group_menu, ACTION) and _has_action(group_menu, "demolish") \
			and delivered(door) == 0 and int(colony.call("carried_count", CARRIER)) == before and str(peer.get("work_kind")) != "haul")
		_controller.call("select_colonist", 0)
		await at_menu(door)
		_controller.call("select_colonist", 1)
		var stale: Dictionary = _controller.call("execute_context_action", ACTION)
		_check("stale choice after actor switch delivers nothing", not stale.get("ok", false) and delivered(door) == 0 and int(colony.call("carried_count", CARRIER)) == before)
		_controller.call("select_colonist", 0)
		menu = await at_menu(door)
		var ordered: Dictionary = _controller.call("execute_context_action", ACTION)
		_check("order starts physical travel rather than handing over remotely", ordered.get("ok", false) and delivered(door) == 0 and int(colony.call("carried_count", CARRIER)) == before)
		if not ordered.get("ok", false):
			return
		var arrived := await _wait_until(func() -> bool: return delivered(door) == required)
		_check("arrives at chosen door, only that blueprint gets exact bill, excess stays carried", arrived and delivered(wall) == 0 \
			and int(colony.call("carried_count", CARRIER)) == before - required)
		var cancel_test := false
		if int(colony.call("carried_count", CARRIER)) > 0:
			var spare := find_site(colony, actor.call("world_tile"), "wood_wall", _origin_tile(wall))
			if spare != "":
				await at_menu(spare)
				var spare_order: Dictionary = _controller.call("execute_context_action", ACTION)
				var remaining: int = colony.call("carried_count", CARRIER)
				cancel_test = spare_order.get("ok", false) and _controller.call("demolish_building", spare)
				await _wait_frames(80)
				cancel_test = cancel_test and colony.call("carried_count", CARRIER) == remaining and delivered(wall) == 0 and actor.get("work_kind") != "haul"
		_check("canceling destination during manual travel leaves the physical stack untouched", cancel_test)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 3)
		var ordinary := await _wait_until(func() -> bool: return delivered(wall) > 0, 700)
		_check("raising automatic hauling priority supplies the other wall normally", ordinary)
		_check("actual delivery and automatic haul save in the isolated slot", ordinary and _controller.call("player_save").get("ok", false))

	func verify() -> void:
		var restored := bool(_controller.call("load_slot", SLOT).get("ok", false))
		await _wait_frames(12)
		var door_filled := false
		var wall_supplied := false
		for site: String in _controller.call("blueprint_ids"):
			var type := str((_controller.call("building_record", site) as Dictionary).get("type", ""))
			door_filled = door_filled or (type == "wood_door" and _controller.call("is_building_supplied", site))
			wall_supplied = wall_supplied or (type == "wood_wall" and delivered(site) > 0)
		_check("cold world keeps actual hand-delivered door materials", restored and door_filled)
		_check("cold world keeps ordinary wall delivery", restored and wall_supplied)
