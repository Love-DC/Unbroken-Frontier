extends SceneTree
## Opt-in rendered Linux X11 fixture; no released executable or user profile.
## profile=$(mktemp -d /tmp/uf-control-group.XXXXXX)
## mkdir -p "$profile/godot/app_userdata/Unbroken Frontier"
## XDG_DATA_HOME="$profile" godot --rendering-method gl_compatibility \
##   --resolution 900x600 --fixed-fps 60 --path godot \
##   --script res://scripts/dev/test_session_control_groups.gd
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	begin.call_deferred()

func begin() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-control-group.") == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(Probe.new())
	root.add_child(scene)

class Probe extends "res://scripts/dev/production_driver.gd":
	func key(code: Key, control := false, shift := false) -> void:
		for pressed in [true, false]:
			var e := InputEventKey.new()
			e.keycode = code
			e.physical_keycode = code
			e.ctrl_pressed = control
			e.shift_pressed = shift
			e.pressed = pressed
			get_viewport().push_input(e, true)
		await _wait_frames(1)

	func mouse(at: Vector2, which: MouseButton, shift := false) -> void:
		for pressed in [true, false]:
			var e := InputEventMouseButton.new()
			e.position = at
			e.global_position = at
			e.button_index = which
			e.shift_pressed = shift
			e.pressed = pressed
			get_viewport().push_input(e, true)
			await _wait_frames(1)

	func screen(at: Vector2) -> Vector2:
		return get_viewport().get_canvas_transform() * at

	func selected() -> Array:
		return _controller.call("selected_colonist_ids")

	func _dispatch() -> void:
		await exercise()
		var count := (_report["checks"] as Dictionary).size()
		print("UF_SESSION_CONTROL_GROUP pass=%d total=%d" % [_passed_count(), count])
		get_tree().quit(0 if count == 16 and _all_checks_ok() else 1)

	func exercise() -> void:
		_check("native test viewport", get_viewport().get_visible_rect().size == Vector2(900, 600))
		if not await _prepare_world("control_group_fixture"):
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var actor: Node = _controller.get_node("Colonists")
		var a: Node2D = actor.get_child(0)
		var b: Node2D = actor.get_child(1)
		var ids: Array = _controller.call("colonist_ids")
		_focus(Vector2i(4, 3))
		await _wait_frames(10)
		await mouse(screen(a.global_position), MOUSE_BUTTON_LEFT)
		await mouse(screen(b.global_position), MOUSE_BUTTON_LEFT, true)
		_check("real clicks select both", selected() == ids)
		var primary: String = _controller.call("selected_colonist_id")
		var before_camera: Vector2 = _controller.call("camera_position")
		await key(KEY_1, true)
		await mouse(screen(a.global_position), MOUSE_BUTTON_LEFT)
		_check("ordinary click reduces the selection", selected() == [ids[0]])
		await key(KEY_1, true, true)
		_check("recall restores both IDs and the original primary",
			selected() == ids and _controller.call("selected_colonist_id") == primary, str(selected()))
		_check("recall neither moves nor points the camera",
			not a.get("has_move_target") and not b.get("has_move_target")
			and _controller.call("camera_position") == before_camera)
		_controller.call("set_selected_work_priority", "mining", 0)
		_controller.call("set_selected_work_priority", "research", 0)
		await key(KEY_2)
		await key(KEY_3, false, true)
		_check("plain and Shift digits still change mining and research priorities",
			_controller.call("get_work_priority", primary, "mining") == 2
			and _controller.call("get_work_priority", primary, "research") == 3)
		await key(KEY_B)
		var architect: Object = _controller.get("architect")
		await key(KEY_2, true)
		_check("Architect consumes group shortcut without placing or recording",
			architect.call("menu_open") and not architect.call("placing"))
		await key(KEY_ESCAPE)
		await mouse(screen(a.global_position), MOUSE_BUTTON_LEFT)
		await key(KEY_2, true, true)
		_check("an empty group leaves the selection alone", selected() == [ids[0]])
		TranslationServer.set_locale("en")
		await key(KEY_F1)
		var help: String = hud.call("help_text")
		_check("existing F1 help exposes save and recall shortcuts",
			hud.call("help_visible") and help.contains("Ctrl+") and help.contains("Ctrl+Shift+") and help.contains("save control group"))
		await key(KEY_1, true, true)
		await key(KEY_F1)
		var after_help := selected()
		var input := LineEdit.new()
		get_viewport().add_child(input)
		input.grab_focus()
		await _wait_frames(1)
		await key(KEY_1, true, true)
		_check("focused text and help do not recall a group",
			not hud.call("help_visible") and after_help == [ids[0]] and selected() == [ids[0]]
			and get_viewport().gui_get_focus_owner() == input)
		input.queue_free()
		await _wait_frames(1)
		get_tree().paused = true
		await key(KEY_1, true, true)
		_check("paused menu state does not change selection", selected() == [ids[0]])
		get_tree().paused = false
		TranslationServer.set_locale("zh_CN")
		await key(KEY_F1)
		var chinese: String = hud.call("help_text")
		_check("Simplified Chinese help shows the same keys",
			chinese.contains("Ctrl+") and chinese.contains("Ctrl+Shift+") and chinese.contains("召回编组"),
			str(chinese.contains("召回编组")))
		await key(KEY_F1)
		TranslationServer.set_locale("en")
		await key(KEY_1, true, true)
		await mouse(screen(ExplorationScript.tile_center_world(Vector2i(4, 3))), MOUSE_BUTTON_RIGHT)
		_check("ordinary right click uses the recalled group after selection",
			a.get("has_move_target") and b.get("has_move_target")
			and a.get("path_goal_tile") != b.get("path_goal_tile"))
		var colony: Object = _controller.call("colony_object")
		colony.call("apply_damage", str(ids[1]), 100000.0)
		await key(KEY_1, true, true)
		_check("recall drops the dead ID", selected() == [ids[0]])
		_check("new world really starts in the same controller",
			bool(_controller.call("start_new_world", "other_control_group_fixture")))
		await _wait_frames(6)
		_controller.call("select_colonist", 1)
		await key(KEY_1, true, true)
		_check("slot reset cannot recall the previous world's IDs", selected() == [ids[1]])
