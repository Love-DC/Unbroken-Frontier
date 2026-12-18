extends SceneTree
## Run with a fresh isolated XDG_DATA_HOME (Linux) or APPDATA (Windows)
## whose basename starts with uf-strip-shift.; set UF_STRIP_SHIFT_QA_USER_DIR
## to the expected absolute user:// directory in that profile.
const Launch := preload("res://scripts/rules/world_launch.gd")
const WORLD := "res://scenes/game/colony_world.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func pointer_click(at: Vector2, shift_down := false, is_double := false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion, true)
	await frames(2)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		event.shift_pressed = shift_down and down
		event.double_click = is_double and down
		root.push_input(event, true)
		await frames(3)


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("STRIP_SHIFT_SELECTION %s %s" % ["PASS" if ok else "FAIL", label])


func run() -> void:
	var home := OS.get_environment("APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME").replace("\\", "/").simplify_path().trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if not home.get_file().begins_with("uf-strip-shift.") or not app.begins_with(home + "/") \
			or OS.get_environment("UF_STRIP_SHIFT_QA_USER_DIR").replace("\\", "/").trim_suffix("/") != app \
			or DirAccess.dir_exists_absolute("user://saves") \
			or (OS.get_name() == "Windows" and (DisplayServer.get_name() != "Windows"
				or DisplayServer.window_get_size() != Vector2i(900, 600))):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file(WORLD) != OK:
		quit(2)
		return
	await frames(40)
	var world := current_scene
	var hud := world.get_node("HUD")
	hud.call("dismiss_guide")
	world.call("set_simulation_paused", true)
	TranslationServer.set_locale("zh_CN")
	hud.call("refresh_now")
	var ids: Array = world.call("colonist_ids")
	if ids.size() != 2:
		quit(2)
		return
	var first_id := str(ids[0])
	var second_id := str(ids[1])
	var buttons: Dictionary = hud.get("_colonist_strip_buttons")
	var first := buttons.get(first_id) as Button
	var second := buttons.get(second_id) as Button
	if first == null or second == null:
		quit(2)
		return
	var first_at := first.get_global_rect().get_center()
	var second_at := second.get_global_rect().get_center()
	await pointer_click(first_at)
	check(first.is_visible_in_tree() and second.is_visible_in_tree()
		and root.get_visible_rect().has_point(first_at) and root.get_visible_rect().has_point(second_at)
		and (world.call("selected_colonist_ids") as Array) == [first_id] and first.button_pressed
		and not second.button_pressed and second.tooltip_text.contains("按住 Shift 点击"),
		"visible localized portraits and plain click select/highlight only one")
	await pointer_click(second_at, true)
	check((world.call("selected_colonist_ids") as Array) == [first_id, second_id]
		and first.button_pressed and second.button_pressed and bool(world.call("is_simulation_paused")),
		"Shift on press adds a resident even if Shift is released before mouse-up; both are highlighted")
	var before: Vector2 = world.call("camera_position")
	await pointer_click(second_at, true, true)
	check((world.call("selected_colonist_ids") as Array) == [first_id] and first.button_pressed
		and not second.button_pressed and (world.call("camera_position") as Vector2).is_equal_approx(before),
		"Shift-clicking a selected member removes only that member without grabbing camera focus")
	await pointer_click(second_at, true)
	await pointer_click(second_at)
	check((world.call("selected_colonist_ids") as Array) == [second_id]
		and not first.button_pressed and second.button_pressed,
		"a later unmodified click returns to one resident and clears the other portrait highlight")
	var second_actor: Node2D = world.call("_colonist_by_id", second_id)
	world.call("debug_move_camera", second_actor.global_position + Vector2(80.0, 32.0))
	await pointer_click(second_at, false, true)
	check((world.call("camera_position") as Vector2).is_equal_approx(second_actor.global_position)
		and (world.call("selected_colonist_ids") as Array) == [second_id]
		and second.button_pressed and not first.button_pressed,
		"ordinary double-click still focuses the sole resident and preserves the highlight")
	print("UF_STRIP_SHIFT_SELECTION passed=%d total=%d" % [checks - failures, checks])
	quit(0 if failures == 0 and checks == 5 else 1)
