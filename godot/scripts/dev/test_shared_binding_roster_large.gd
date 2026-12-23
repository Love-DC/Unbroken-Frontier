extends SceneTree
## A real-keyboard/viewport check on the 32-resident authored roster at 900×600.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MANY := preload("res://scenes/dev/work_identity_roster_many_test.tscn")
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(count: int) -> void:
	for _i in count:
		await process_frame


func key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event, true)
		await process_frame


func activate(button: Button) -> void:
	var at := button.get_global_rect().get_center()
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	root.push_input(move, true)
	await process_frame
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		root.push_input(event, true)
		await process_frame
	await frames(3)


func expect(ok: bool, label: String) -> void:
	total += 1
	passed += int(ok)
	print("UF_BINDING_LARGE %s %s" % ["PASS" if ok else "FAIL", label])


func run() -> void:
	root.size = Vector2i(900, 600)
	if DisplayServer.get_name() != "headless" or Guard.exact_home("uf-large-binding.") == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	var world := MANY.instantiate()
	world.get_node("WorkIdentityDriver").free()
	root.add_child(world)
	await frames(8)
	var fresh: bool = world.call("start_new_world", "binding_roster")
	var ids: Array = world.call("colonist_ids")
	expect(fresh and ids.size() == 32, "fresh 32-resident colony")
	if not fresh or ids.size() != 32:
		quit(1)
		return
	var hud := world.get_node("HUD")
	hud.call("dismiss_guide")
	world.call("set_simulation_paused", true)
	await frames(15)
	await key(KEY_P)
	await frames(4)
	var switch := hud.find_child("WorkViewSwitch", true, false) as Button
	var grid := hud.find_child("SharedWorkGrid", true, false) as Control
	if switch == null or grid == null:
		expect(false, "shared work view switch available")
		quit(1)
		return
	var initial_work: Array = world.call("work_profile_report")
	await activate(switch)
	var visible_count := 0
	for i in ids.size():
		visible_count += int(hud.call("roster_row_is_visible", i))
	expect(not grid.is_visible_in_tree() and visible_count >= 4,
		"binding hides the grid and initially shows %d complete resident rows" % visible_count)
	for _i in 15:
		await key(KEY_DOWN)
	await frames(4)
	expect(bool(hud.call("roster_row_is_visible", 15)), "middle resident scrolls completely into view")
	for _i in 16:
		await key(KEY_DOWN)
	await frames(4)
	expect(bool(hud.call("roster_row_is_visible", 31)), "last resident scrolls completely into view")
	await key(KEY_ENTER)
	expect(hud.call("roster_selection") == [ids[31]], "only the last resident is selected")
	await activate(switch)
	expect(grid.is_visible_in_tree() and world.call("work_profile_report") == initial_work,
		"switching back preserves all assignments and priorities")
	await activate(switch)
	expect(not grid.is_visible_in_tree() and hud.call("roster_selection") == [ids[31]],
		"switching preserves selection without assigning")
	print("UF_BINDING_LARGE %d/%d" % [passed, total])
	quit(0 if passed == total else 1)
