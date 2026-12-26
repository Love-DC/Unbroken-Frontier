extends SceneTree

## Synthetic events use the real modal and input routing. Capture the final
## command instead of touching a player save, camera, or building.
class World extends "res://scripts/dev/colony_exploration.gd":
	var commands: Array = []
	var architect_owns_key := false

	func hover_tile() -> Vector2i:
		return Vector2i(7, 8)

	func _handle_architect_key(_event: InputEventKey) -> bool:
		return architect_owns_key

	func _demolish_at_cursor(tile: Vector2i, roof_only: bool) -> void:
		commands.append(["demolish", tile, roof_only])

	func _right_click_at_screen(pos: Vector2, shift: bool = false) -> void:
		commands.append(["context", pos, shift])

	func _begin_world_selection_gesture(pos: Vector2, additive: bool, double_click: bool = false) -> void:
		commands.append(["select", pos, additive, double_click])

	func zoom_camera(factor: float, pos: Vector2) -> void:
		commands.append(["zoom", pos, factor])

	func disable_camera_follow() -> void:
		commands.append(["unfollow"])

	func pan_camera(delta: Vector2) -> void:
		commands.append(["pan", delta])


var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	var world := World.new()
	world._berry_overlay = preload("res://scripts/ui/berry_orders.gd").new()
	world.add_child(world._berry_overlay)
	var key := InputEventKey.new()
	key.keycode = KEY_X
	key.pressed = true
	world._unhandled_input(key)
	check(world.commands.pop_back() == ["demolish", Vector2i(7, 8), false], "demolish hovered site")
	key.shift_pressed = true
	world._unhandled_input(key)
	check(world.commands.pop_back() == ["demolish", Vector2i(7, 8), true], "shift targets roof")
	world.architect_owns_key = true
	world._unhandled_input(key)
	world.architect_owns_key = false
	key.echo = true
	world._unhandled_input(key)
	key.echo = false
	key.pressed = false
	world._unhandled_input(key)
	check(world.commands.is_empty(), "architect, repeat and release cannot demolish")

	var click := InputEventMouseButton.new()
	click.position = Vector2(25, 63)
	click.pressed = true
	click.shift_pressed = true
	click.button_index = MOUSE_BUTTON_RIGHT
	world._unhandled_input(click)
	check(world.commands.pop_back() == ["context", click.position, true], "shift and event pixel")
	click.button_index = MOUSE_BUTTON_LEFT
	click.double_click = true
	world._unhandled_input(click)
	check(world.commands.pop_back() == ["select", click.position, true, true], "additive double click")
	click.ctrl_pressed = true
	world._unhandled_input(click)
	check(world.commands.pop_back() == ["select", click.position, true, false], "control suppresses double")
	click.button_index = MOUSE_BUTTON_WHEEL_UP
	click.factor = 0.5
	world._unhandled_input(click)
	var zoom: Array = world.commands.pop_back()
	check(zoom[0] == "zoom" and zoom[1] == click.position and is_equal_approx(zoom[2], sqrt(World.CAMERA_ZOOM_STEP)),
		"fractional wheel")
	click.button_index = MOUSE_BUTTON_MIDDLE
	world._unhandled_input(click)
	check(world.commands.pop_back() == ["unfollow"] and world._camera_dragging, "start drag")
	world._camera = Camera2D.new()
	world.add_child(world._camera)
	world._camera.zoom = Vector2(2, 2)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(20, 12)
	motion.position = click.position + motion.relative
	world._unhandled_input(motion)
	check(world.commands.pop_back() == ["pan", Vector2(-10, -6)], "zoom adjusted drag")
	click.pressed = false
	world._unhandled_input(click)
	world._unhandled_input(motion)
	check(not world._camera_dragging and world.commands.is_empty(), "release stops panning")
	world.free()
	print("WORLD INPUT %d/%d" % [checks - failures, checks])
	quit(int(failures > 0))
