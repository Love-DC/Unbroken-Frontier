extends SceneTree
## Run with a fresh isolated XDG_DATA_HOME (Linux) or APPDATA (Windows)
## whose basename starts with uf-group-focus.; set UF_GROUP_FOCUS_QA_USER_DIR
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

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await frames(2)

func click(at: Vector2) -> void:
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
		root.push_input(event, true)
		await frames(2)


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("GROUP_CAMERA_FOCUS %s %s" % ["PASS" if ok else "FAIL", label])


func run() -> void:
	var home := OS.get_environment("APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME").replace("\\", "/").simplify_path().trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if not home.get_file().begins_with("uf-group-focus.") or not app.begins_with(home + "/") \
			or OS.get_environment("UF_GROUP_FOCUS_QA_USER_DIR").replace("\\", "/").trim_suffix("/") != app \
			or DirAccess.dir_exists_absolute("user://saves") \
			or (OS.get_name() == "Windows" and (DisplayServer.get_name() != "Windows"
				or DisplayServer.window_get_size() != Vector2i(900, 600))):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file(WORLD) != OK:
		quit(2)
		return
	await frames(30)
	var world := current_scene
	var hud := world.get_node("HUD")
	hud.call("dismiss_guide")
	world.call("set_simulation_paused", true)
	TranslationServer.set_locale("zh_CN")
	var ids: Array = world.call("colonist_ids")
	if ids.size() != 2:
		quit(2)
		return
	var first_id := str(ids[0])
	var second_id := str(ids[1])
	var first: Node2D = world.call("_colonist_by_id", first_id)
	var second: Node2D = world.call("_colonist_by_id", second_id)
	var both: Array[String] = [first_id, second_id]
	# Controlled separation removes chance that a camera centered on the primary
	# could accidentally appear to center the group.
	second.global_position = first.global_position + Vector2(96.0, -32.0)
	var midpoint := (first.global_position + second.global_position) * 0.5
	world.call("debug_move_camera", first.global_position + Vector2(-48.0, 64.0))
	world.call("debug_set_camera_zoom", 1.25)
	var zoom := float(world.call("camera_zoom"))
	var start: Vector2 = world.call("camera_position")
	world.call("_set_world_selection", both, first_id)
	await frames(8)
	check((world.call("camera_position") as Vector2).is_equal_approx(start)
		and (world.call("selected_colonist_ids") as Array) == both,
		"selecting the group does not move the camera")
	world.call("set_camera_follow", true)
	await key(KEY_F)
	check((world.call("camera_position") as Vector2).is_equal_approx(midpoint)
		and not bool(world.call("camera_follow_enabled")) and bool(world.call("is_simulation_paused"))
		and is_equal_approx(float(world.call("camera_zoom")), zoom)
		and (world.call("selected_colonist_ids") as Array) == both,
		"actual F key centers the two residents once and preserves selection, zoom and paused state")
	world.call("pan_camera", Vector2(48.0, 32.0))
	var away: Vector2 = world.call("camera_position")
	await frames(20)
	check((world.call("camera_position") as Vector2).is_equal_approx(away) and not away.is_equal_approx(midpoint),
		"the group does not pull the camera back after a later pan")
	await key(KEY_M)
	var focus := hud.get("_map_focus") as Button
	if focus == null:
		quit(2)
		return
	var bounds := focus.get_global_rect()
	var map_command := bool(hud.call("world_map_open")) and focus.is_visible_in_tree() and not focus.disabled \
		and focus.text == "聚焦所选编组" and root.get_visible_rect().encloses(bounds)
	await click(bounds.get_center())
	check(map_command and not bool(hud.call("world_map_open"))
		and (world.call("camera_position") as Vector2).is_equal_approx(midpoint)
		and (world.call("selected_colonist_ids") as Array) == both and bool(world.call("is_simulation_paused")),
		"actual localized map group control is visible, centers the group and dismisses only the map")
	world.call("select_colonist", 1)
	await key(KEY_F)
	check((world.call("camera_position") as Vector2).is_equal_approx(second.global_position)
		and (world.call("selected_colonist_ids") as Array) == [second_id],
		"the same F key still centers only the single selected resident")
	print("UF_GROUP_CAMERA_FOCUS passed=%d total=%d" % [checks - failures, checks])
	quit(0 if failures == 0 and checks == 5 else 1)
