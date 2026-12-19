extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Research := preload("res://scripts/world/research_tree.gd")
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
	print("UF_BENCH_RESEARCH_GOAL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_BENCH_RESEARCH_GOAL passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-bench-research-goal.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-bench-research-goal-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	hud.call("close_context_menu")
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world), MOUSE_BUTTON_RIGHT)

func create_site(here: Vector2i, kind: String, complete: bool) -> Dictionary:
	var colony: Object = game.call("colony_object")
	for x in range(-4, 5):
		for y in range(-4, 5):
			var tile := here + Vector2i(x, y)
			if absi(x) + absi(y) < 2 or absi(x) + absi(y) > 5 \
					or game.call("tile_state", tile) != World.VISIBLE:
				continue
			var result: Dictionary = game.call("place_building", kind, tile) if complete \
					else colony.call("place_blueprint", kind, tile)
			if bool(result.get("ok", false)):
				return {"tile": tile, "id": str(result.id)}
	return {}


func rendered_research() -> PackedStringArray:
	var lines := PackedStringArray()
	var rows := hud.get("_context_rows") as Control
	if rows == null:
		return lines
	var box: Rect2 = hud.call("context_menu_rect")
	for row in rows.get_children():
		if row is Label and row.is_visible_in_tree() and box.encloses(row.get_global_rect()) \
				and (row.text.begins_with("Next research:") or row.text.begins_with("下一项研究：")):
			lines.append(row.text)
	return lines


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var origin: Vector2i = actor.call("world_tile")
	var bench := create_site(origin, "research_bench", true)
	var blueprint := create_site(origin, "research_bench", false)
	if bench.is_empty() or blueprint.is_empty():
		finish()
		return
	var colony: Object = game.call("colony_object")
	var drill := Research.TECH_DEEP_DRILLING
	var scan := Research.TECH_SCANNER
	var drill_seconds := Research.required_seconds(drill)
	var scan_seconds := Research.required_seconds(scan)
	TranslationServer.set_locale("en")
	await open_tile(bench.tile)
	await frames(6)
	check(rendered_research() == PackedStringArray(["Next research: Deep Drilling (0%). Unlocks: Deep Driller"])
		and is_zero_approx(float(colony.call("progress_of", drill))),
		"finished bench shows first technology and registry reward without granting progress")
	var quarter_drill: Dictionary = colony.call("add_research_seconds", drill, drill_seconds * 0.25)
	TranslationServer.set_locale("zh_CN")
	await open_tile(bench.tile)
	await frames(6)
	check(bool(quarter_drill.ok) and rendered_research() == PackedStringArray(["下一项研究：深层钻探（25%）。解锁：深层钻机"]),
		"first technology shows the real partial progress after the menu is reopened")
	await open_tile(blueprint.tile)
	await frames(6)
	check(rendered_research().is_empty() and not bool(game.call("is_building_complete", blueprint.id)),
		"an unfinished bench does not show this preview")
	var finish_drill: Dictionary = colony.call("add_research_seconds", drill, drill_seconds * 0.75)
	await open_tile(bench.tile)
	await frames(6)
	check(bool(finish_drill.completed) and rendered_research() == PackedStringArray(["下一项研究：探地扫描仪（0%）。解锁：地下扫描器"]),
		"completing deep drilling reveals the actual next technology and its reward")
	var finish_scan: Dictionary = colony.call("add_research_seconds", scan, scan_seconds)
	await open_tile(bench.tile)
	await frames(6)
	check(bool(finish_scan.completed) and rendered_research().is_empty(), "when all research is done there is no phantom next target")
	finish()
