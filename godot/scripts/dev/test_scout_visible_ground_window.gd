extends "res://scripts/dev/test_player_first_day.gd"

## Isolated follow-up only: do not reuse this as completion of the first day.
var scout_stage := 0


func _cook(world: Node, _slot: String) -> void:
	var hud := world.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	await HousingTail.frames(self, 5)
	if not await _button_from(hud, "Speed3Button") or not is_equal_approx(float(world.call("player_simulation_speed")), 3.0):
		return
	if not await _first_work_assignments(world) or not await _select_first_worker(world):
		return
	var id := str(world.call("selected_colonist_id"))
	var actor: Node2D = world.call("_colonist_by_id", id)
	if actor == null:
		return
	var here: Vector2i = actor.call("world_tile")
	var old_target := Vector2i(-3, 3)
	var historical := await HousingTail.aim(self, world, Memory.tile_center_world(old_target))
	var old_hit: Dictionary = world.call("world_hit_at_screen", historical)
	var old_state := 0
	if old_hit.get("tile") != old_target:
		old_state = 1 # Hit resolves to another tile/actor.
	elif not bool(old_hit.get("visible", false)):
		old_state = 2 # Fog does not permit a normal world order.
	elif old_hit.get("kind") != "tile":
		old_state = 3 # A resource/building/actor owns this click.
	elif not bool(old_hit.get("walkable", false)):
		old_state = 4 # Visible terrain is physically blocked.
	else:
		var original_actions: Array = world.call("context_actions_at_screen", historical).get("actions", [])
		if not original_actions.is_empty():
			old_state = 5 # The UI exposes a context action, not direct movement.
		elif not bool(world.call("_plan_direct", here, old_target, 4096).get("ok", false)):
			old_state = 6 # Valid visible surface, but no path.
		else:
			old_state = 7
	var original_hover := InputEventMouseMotion.new()
	original_hover.position = historical
	original_hover.global_position = historical
	root.push_input(original_hover, true)
	await process_frame
	var old_control := root.gui_get_hovered_control()
	var old_gui_stop := old_control != null and old_control.is_visible_in_tree() and old_control.mouse_filter == Control.MOUSE_FILTER_STOP
	print("UF_SCOUT_OLD surface=%d gui=%d" % [old_state, int(old_gui_stop)])
	var reached := false
	var point := Vector2.ZERO
	var target := here
	# No order yet. Restrict the actual click to a currently visible open
	# ground cell lying closer to the original Westerly direction.
	for delta: Vector2i in [Vector2i(-3, 3), Vector2i(-2, 2), Vector2i(-3, 1), Vector2i(-1, 3), Vector2i(-1, 1), Vector2i(0, 2), Vector2i(-2, 0)]:
		var at := here + delta
		var projected := await HousingTail.aim(self, world, Memory.tile_center_world(at))
		var hit: Dictionary = world.call("world_hit_at_screen", projected)
		var modal: Dictionary = world.call("context_actions_at_screen", projected)
		if hit.get("tile") != at or hit.get("kind") != "tile" or not bool(hit.get("visible", false)) \
				or not bool(hit.get("walkable", false)) or not (modal.get("actions", []) as Array).is_empty() \
				or not bool(world.call("_plan_direct", here, at, 4096).get("ok", false)):
			continue
		point = projected
		target = at
		reached = true
		break
	if not reached:
		scout_stage = 1
		return
	var hover := InputEventMouseMotion.new()
	hover.position = point
	hover.global_position = point
	root.push_input(hover, true)
	await process_frame
	var control := root.gui_get_hovered_control()
	var eaten_by_gui := control != null and control.is_visible_in_tree() and control.mouse_filter == Control.MOUSE_FILTER_STOP
	var serial := int(actor.get("move_order_serial"))
	await _click(point, MOUSE_BUTTON_RIGHT)
	var accepted := int(actor.get("move_order_serial")) != serial and actor.get("path_goal_tile") == target
	print("UF_SCOUT_CLICK modal=%d gui=%d accepted=%d" % [int(hud.call("context_menu_open")), int(eaten_by_gui), int(accepted)])
	if not accepted:
		scout_stage = 2 if eaten_by_gui else 3
		return
	scout_stage = 4
	if await _wait(func(): return actor.call("world_tile") == target, 10):
		scout_stage = 5


func _finish() -> void:
	print("UF_SCOUT_LOCAL stage=%d failed=%d" % [scout_stage, failures])
	quit(0 if scout_stage == 5 and failures == 0 else 1)
