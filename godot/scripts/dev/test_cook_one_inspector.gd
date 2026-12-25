extends SceneTree

## Rendered acceptance at 900×600, using a new disposable uf-stove-shortcut-* profile.
## Example: godot --path godot --resolution 900x600 --script res://scripts/dev/test_cook_one_inspector.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if DisplayServer.get_name() == "headless" or not home.is_absolute_path() \
			or home != home.simplify_path() or not home.get_file().begins_with("uf-stove-shortcut-") \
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
	func _dispatch() -> void:
		await exercise()
		print("STOVE323 result %d/%d" % [_passed_count(), (_report["checks"] as Dictionary).size()])
		get_tree().quit(0 if _all_checks_ok() and (_report["checks"] as Dictionary).size() == 14 else 1)
	func click(pos: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
		for held in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = button
			ev.position = pos
			ev.global_position = pos
			ev.pressed = held
			get_viewport().push_input(ev, true)
			await _wait_frames(1)
	func aim(tile: Vector2i) -> Vector2:
		for i in 2:
			_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(tile + Vector2i(2+i,1)))
		_controller.get("fog").call("refresh_visible")
		_focus(tile)
		await _wait_frames(8)
		return get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
	func exercise() -> void:
		if not await _prepare_world("stove323_independent"):
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		TranslationServer.set_locale("zh_CN")
		_check("900x600 rendered viewport", get_viewport().get_visible_rect().size == Vector2(900,600))
		var near: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		var candidates: Array[Vector2i] = []
		for y in range(-7,8):
			for x in range(-7,8):
				if absi(x) + absi(y) > 4:
					candidates.append(near + Vector2i(x,y))
		var stove := _place_finished("wood_cookstove", candidates)
		_check("real fixture stove completed", not stove.is_empty())
		if stove.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		var tile: Vector2i = colony.call("building_origin", stove)
		var point := await aim(tile)
		await click(point)
		await _wait_frames(10)
		var panel: PanelContainer = hud.get_node("InspectPanel")
		var button: Button = panel.find_child("CookOneMeal", true, false) as Button
		var idle_target: Dictionary = _controller.call("inspect_target")
		_check("real left-click selects idle stove and localized button", idle_target.get("id") == stove
			and button != null and button.is_visible_in_tree() and button.text == "做 1 份餐食"
			and str(hud.call("inspect_text")).length() > 15)
		if button == null or not button.is_visible_in_tree():
			print("DEBUG stove target=", idle_target, " HUD ",hud.call("inspect_text"))
			return
		var br := button.get_global_rect()
		var pr := panel.get_global_rect()
		var world_under: Dictionary = _controller.call("world_hit_at_screen", br.get_center())
		_check("button laid out on screen over unrelated world", get_viewport().get_visible_rect().encloses(br)
			and pr.encloses(br) and world_under.get("id", "") != stove)
		# Use the actual Godot viewport mouse press/release. Calling the signal
		# would fail to detect _input vs GUI click ownership or world leakage.
		await click(br.get_center())
		await _wait_frames(5)
		_check("native button routes one batch and does not inspect world underneath",
			_controller.call("production_order_enabled", stove) and colony.call("production_remaining", stove) == 1
			and _controller.call("inspect_target").get("id") == stove and not button.is_visible_in_tree())
		await click(point, MOUSE_BUTTON_RIGHT)
		await _wait_frames(4)
		var rows: Array = hud.call("context_menu_actions")
		_check("right-click stove still offers actual production context",
			hud.call("context_menu_open") and rows.any(func(r): return str(r.get("id", "")).contains("production")))
		hud.call("close_context_menu")
		_controller.call("command_set_production", stove, false)
		hud.call("refresh_now")
		_check("paused one-meal order stays hidden", not button.is_visible_in_tree()
			and not _controller.call("command_cook_one_inspected", stove)
			and colony.call("production_remaining", stove) == 1)
		_controller.call("command_set_production", stove, true)
		var required: float = colony.call("production_seconds", stove)
		# Controlled ledger completion exercises order lifecycle, not stock or hauling.
		colony.call("advance_production", stove, required)
		var completed: bool = colony.call("complete_production", stove)
		hud.call("refresh_now")
		_check("completed finite order restores the button", completed and button.is_visible_in_tree()
			and not _controller.call("production_order_enabled", stove)
			and colony.call("production_remaining", stove) == 0 and colony.call("production_progress", stove) == 0.0)
		# Only stage the owned transient read model. Personal cooking execution
		# was tested separately: this coverage is limited to the inspect panel.
		var named := str((_controller.call("colonist_ids") as Array)[0])
		var reservation := "produce:" + stove
		var scheduler: Object = _controller.get("scheduler")
		var transient: Dictionary = _controller.get("_auto_assignments")
		var claimed := bool(scheduler.call("claim", reservation, named))
		if claimed:
			transient[named] = {"key": reservation, "selected_meal": true}
		hud.call("refresh_now")
		var active_text := str(hud.call("inspect_text"))
		var active := claimed and not button.is_visible_in_tree() \
			and active_text.contains(tr("%s has a personal cooking order here") % named) \
			and not active_text.contains(tr("Right click to change the production order"))
		if claimed:
			transient.erase(named)
			scheduler.call("release", reservation, named)
		hud.call("refresh_now")
		_check("personal cooking readout names resident and hides stale shortcut only while active",
			active and button.is_visible_in_tree()
			and not str(hud.call("inspect_text")).contains(tr("%s has a personal cooking order here") % named)
			and not _controller.call("production_order_enabled", stove))
		_controller.call("command_set_production", stove, true, 4)
		hud.call("refresh_now")
		_check("active four-meal order unchanged", not button.is_visible_in_tree()
			and not _controller.call("command_cook_one_inspected", stove)
			and colony.call("production_remaining", stove) == 4)
		_controller.call("command_set_production", stove, false)
		hud.call("refresh_now")
		_check("paused four-meal order unchanged", not button.is_visible_in_tree()
			and not _controller.call("command_cook_one_inspected", stove)
			and colony.call("production_remaining", stove) == 4)
		_controller.call("command_set_production", stove, true, 0)
		hud.call("refresh_now")
		_check("active continuous order unchanged", not button.is_visible_in_tree()
			and not _controller.call("command_cook_one_inspected", stove)
			and colony.call("production_remaining", stove) == 0)
		_controller.call("command_set_production", stove, false)
		hud.call("refresh_now")
		_check("zero-progress continuous stop is the documented ambiguous state",
			button.is_visible_in_tree() and colony.call("production_progress", stove) == 0.0)
		_controller.call("command_set_production", stove, true, 0)
		colony.call("advance_production", stove, 1.0)
		_controller.call("command_set_production", stove, false)
		hud.call("refresh_now")
		await _wait_frames(6)
		var before: Array = colony.call("production_report_as_array")
		var progress: float = colony.call("production_progress", stove)
		var risk := progress > 0.0 and button.is_visible_in_tree()
		var stale_accepted := false
		if risk:
			await click(button.get_global_rect().get_center())
		else:
			stale_accepted = bool(_controller.call("command_cook_one_inspected", stove))
		print("STOVE323 paused_continuous progress=",progress," visible_shortcut=",risk,
			" resulting_enabled=",_controller.call("production_order_enabled", stove)," remaining=",colony.call("production_remaining", stove))
		_check("paused continuous with progress refuses stale or visible clicks and preserves record",
			progress == 1.0 and not risk and not stale_accepted and colony.call("production_report_as_array") == before)

