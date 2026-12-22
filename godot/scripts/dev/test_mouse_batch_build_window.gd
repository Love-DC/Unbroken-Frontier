extends SceneTree

## One-shot mouse batch placement through the native Windows scene input route.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const FLOOR := "wood_floor"
const NONE := Vector2i(-9999, -9999)
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_MOUSE_BATCH_BUILD %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_MOUSE_BATCH_BUILD passed=%d total=%d" % [passed, total])
	quit(0 if total == 8 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-mouse-batch-build.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-mouse-batch-build-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func at(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func place_focus(tile: Vector2i) -> void:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(4)
	var aim := Vector2(590, 355)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (at(tile) - aim) / zoom)
	await frames(5)


func rectangle(measure: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in 2:
		for x in 3:
			out.append(measure + Vector2i(x, y))
	return out


func find_cells(center: Vector2i, colony: Object, exclude: Array[Vector2i]) -> Vector2i:
	for dy in range(-5, 5):
		for dx in range(-5, 5):
			var start := center + Vector2i(dx, dy)
			var okay := true
			var cells := rectangle(start)
			for cell in cells:
				if exclude.has(cell) or int(game.call("tile_state", cell)) != World.VISIBLE:
					okay = false
					break
			if okay and (colony.call("preview_buildable_floor_tiles", cells) as Array).size() == 6:
				return start
	return NONE


func control(name: String) -> Button:
	return hud.find_child(name, true, false) as Button


func choose_type(type_id: String) -> bool:
	var category: Button = control("Category_" + Buildings.category(type_id))
	if category == null or not category.is_visible_in_tree():
		return false
	await click(category.get_global_rect().get_center())
	var pick: Button = control("Building_" + type_id)
	if pick == null or not pick.is_visible_in_tree():
		return false
	var scroller: ScrollContainer = hud.get_node("ArchitectPanel/Menu/Scroll")
	scroller.ensure_control_visible(pick)
	await frames(4)
	if not scroller.get_global_rect().has_point(pick.get_global_rect().get_center()):
		return false
	await click(pick.get_global_rect().get_center())
	var status: Dictionary = game.call("architect_status")
	return status.get("state", "") == "placing" and status.get("type_id", "") == type_id


# Unlike Viewport.push_input alone, this feeds Godot's real held-button
# singleton used by the preview watchdog. This is not physical mouse hardware.
func drag_button(point: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed or which == MOUSE_BUTTON_RIGHT else 0
	if which == MOUSE_BUTTON_RIGHT and pressed:
		event.button_mask |= MOUSE_BUTTON_MASK_RIGHT
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await process_frame


func start_drag(first: Vector2i, last: Vector2i, shift := false) -> void:
	var p0: Vector2 = at(first)
	var p1: Vector2 = at(last)
	await motion(p0, p0)
	await drag_button(p0, MOUSE_BUTTON_LEFT, true, shift)
	await motion(p1, p0, true)
	await frames(5)


func count_floors(colony: Object, cells: Array[Vector2i]) -> int:
	var total_floors := 0
	for tile in cells:
		total_floors += int(not (colony.call("floor_at_tile", tile) as Dictionary).is_empty())
	return total_floors


func hint_text() -> String:
	hud.call("_refresh")
	return (hud.find_child("PlacementHint", true, false) as Label).text

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-mouse-batch-build"]) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	game.call("set_simulation_paused", true)
	await frames(90)
	var colony: Object = game.call("colony_object")
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var empty: Array[Vector2i] = []
	var first := find_cells(here, colony, empty)
	var second := find_cells(here, colony, rectangle(first))
	if first == NONE or second == NONE or colony == null:
		finish()
		return
	var build: Button = control("BuildButton")
	if build == null or not build.is_visible_in_tree():
		finish()
		return
	await click(build.get_global_rect().get_center())
	if not check(await choose_type(FLOOR), "normal Build mouse UI selected the existing wood floor"):
		finish()
		return
	await place_focus(first)
	var batch: Button = control("MouseBatchPlacement")
	if batch == null or not batch.is_visible_in_tree() or batch.disabled:
		finish()
		return
	var before: int = int(game.call("building_count"))
	await click(batch.get_global_rect().get_center())
	var status: Dictionary = game.call("architect_status")
	if not check(bool(status.get("mouse_batch_armed", false)) and int(game.call("building_count")) == before \
			and batch.text == "批量已就绪，拖动放置" \
			and hint_text().contains("在地图上拖画一次") and not hint_text().contains("[左键：放置") \
			and not hint_text().contains("此处可放置 - 左键确认"),
			"visible mouse control arms a batch but does not place anything"):
		finish()
		return
	var first_end := first + Vector2i(2, 1)
	await start_drag(first, first_end)
	var preview: Dictionary = game.call("preview_report")
	var redraw: Dictionary = game.call("architect_status")
	if not check(bool(redraw.get("batch_dragging", false)) and bool(preview.get("drawn", false)) \
			and int(preview.get("cells", 0)) == 6 and bool(preview.get("valid", false)) \
			and int(game.call("building_count")) == before \
			and hint_text().contains("松开左键") and not hint_text().contains("在地图上拖画一次"),
			"unmodified mouse drag previews the full 3 by 2 rectangle before committing"):
		finish()
		return
	await drag_button(at(first_end), MOUSE_BUTTON_LEFT, false)
	var first_ok := count_floors(colony, rectangle(first)) == 6
	if not check(first_ok and int(game.call("building_count")) == before + 6 \
			and not bool((game.call("architect_status") as Dictionary).get("mouse_batch_armed", true)),
			"mouse release commits six real floor entries and clears the one-shot mode"):
		finish()
		return
	await place_focus(second)
	await click(batch.get_global_rect().get_center())
	var end2 := second + Vector2i(2, 1)
	await start_drag(second, end2)
	var was_dragging: bool = bool((game.call("architect_status") as Dictionary).get("batch_dragging", false))
	await drag_button(at(end2), MOUSE_BUTTON_RIGHT, true)
	await drag_button(at(end2), MOUSE_BUTTON_RIGHT, false)
	await drag_button(at(end2), MOUSE_BUTTON_LEFT, false)
	var canceled: bool = was_dragging and count_floors(colony, rectangle(second)) == 0 \
		and int(game.call("building_count")) == before + 6 \
		and not bool((game.call("architect_status") as Dictionary).get("mouse_batch_armed", true))
	await motion(at(second), at(second))
	await frames(2)
	canceled = canceled and hint_text().contains("此处可放置 - 左键确认")
	await click(at(second))
	if not check(canceled and count_floors(colony, rectangle(second)) == 1 \
			and int(game.call("building_count")) == before + 7,
			"right click cancels the uncommitted batch and the next plain click creates only one floor"):
		finish()
		return
	var old_start := second + Vector2i(1, 1)
	var old_end := second + Vector2i(2, 1)
	await start_drag(old_start, old_end, true)
	preview = game.call("preview_report")
	var legacy: bool = int(preview.get("cells", 0)) == 2 and int(game.call("building_count")) == before + 7
	await drag_button(at(old_end), MOUSE_BUTTON_LEFT, false, true)
	if not check(legacy and count_floors(colony, rectangle(second)) == 3,
			"existing Shift drag still commits the same two cells"):
		finish()
		return
	await frames(8)
	hud.call("_refresh")
	# Use the center the player first saw, not a new coordinate after the hint wraps.
	var before_hover := batch.get_global_rect()
	var intended_center := before_hover.get_center()
	await motion(intended_center, at(old_end))
	var stayed_put := batch.get_global_rect().position.is_equal_approx(before_hover.position)
	await button(intended_center, MOUSE_BUTTON_LEFT, true)
	await button(intended_center, MOUSE_BUTTON_LEFT, false)
	await motion(at(old_end), at(old_end))
	await frames(2)
	status = game.call("architect_status")
	var blocked_text := hint_text()
	if not check(stayed_put and bool(status.get("mouse_batch_armed", false)) and blocked_text.contains("此处不可放置") \
			and blocked_text.contains("在地图上拖画一次"), "armed occupied tile retains refusal plus batch guidance"):
		finish()
		return
	var count_before_switch := int(game.call("building_count"))
	game.call("choose_building", "wood_storage")
	status = game.call("architect_status")
	var switched: String = hud.call("_architect_text")
	check(not bool(status.get("mouse_batch_armed", true)) and not bool(status.get("batch_dragging", true)) \
		and not bool(status.get("supports_batch", true)) and not switched.contains("在地图上拖画一次") \
		and int(game.call("building_count")) == count_before_switch, "type change resets batch without placing")
	finish()
