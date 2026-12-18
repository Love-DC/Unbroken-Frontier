extends SceneTree

## Controlled readout-only acceptance at 900×600, using a new disposable uf-named-stove-display-* profile.
## Example: godot --path godot --resolution 900x600 --script res://scripts/dev/test_named_stove_display_only.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if DisplayServer.get_name() == "headless" or not home.is_absolute_path() \
			or home != home.simplify_path() or not home.get_file().begins_with("uf-named-stove-display-") \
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
		print("UF_NAMED_STOVE_DISPLAY passed=%d total=%d" % [_passed_count(), (_report["checks"] as Dictionary).size()])
		get_tree().quit(0 if _all_checks_ok() and (_report["checks"] as Dictionary).size() == 1 else 1)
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
		if not await _prepare_world("named_stove_controlled_display"):
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		TranslationServer.set_locale("zh_CN")
		var near: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		var candidates: Array[Vector2i] = []
		for y in range(-7,8):
			for x in range(-7,8):
				if absi(x) + absi(y) > 4:
					candidates.append(near + Vector2i(x,y))
		var stove := _place_finished("wood_cookstove", candidates)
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
		var visible_idle: bool = str(idle_target.get("id", "")) == stove and button != null and button.is_visible_in_tree() \
			and get_viewport().get_visible_rect().size == Vector2(900, 600)
		if not visible_idle:
			return
		var named := str((_controller.call("colonist_ids") as Array)[0])
		var reservation := "produce:" + stove
		var scheduler: Object = _controller.get("scheduler")
		var transient: Dictionary = _controller.get("_auto_assignments")
		var before: Array = (colony.call("production_report_as_array") as Array).duplicate(true)
		var claimed := bool(scheduler.call("claim", reservation, named))
		if claimed:
			transient[named] = {"key": reservation, "selected_meal": true}
		hud.call("refresh_now")
		var active_text := str(hud.call("inspect_text"))
		var active: bool = claimed and not button.is_visible_in_tree() \
			and active_text.contains(tr("%s has a personal cooking order here") % named) \
			and not active_text.contains(tr("Right click to change the production order"))
		if claimed:
			transient.erase(named)
			scheduler.call("release", reservation, named)
		hud.call("refresh_now")
		_check("named stove display updates only during active reservation",
			active and button.is_visible_in_tree()
			and not str(hud.call("inspect_text")).contains(tr("%s has a personal cooking order here") % named)
			and colony.call("production_report_as_array") == before)
