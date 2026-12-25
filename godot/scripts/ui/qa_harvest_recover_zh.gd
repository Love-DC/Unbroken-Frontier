extends SceneTree
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const Exploration := preload("res://scripts/world/exploration_state.gd")
var _failures: Array[String] = []
const WITNESS := "user://production-storehouse-witness.json"
func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failures.append(label)
		push_error(label)
	else:
		print("PASS: ", label)
	return ok

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _menu() -> bool:
	if not _check(change_scene_to_file(MENU) == OK, "real main menu scene loads"):
		return false
	await _frames(5)
	return _check(is_instance_valid(current_scene) and current_scene.find_child("ModsButton", true, false) != null, "MOD manager gate enabled")

func _click(id: String) -> bool:
	var item := current_scene.find_child(id, true, false) as BaseButton
	if not _check(is_instance_valid(item) and item.is_visible_in_tree(), "visible button: " + id):
		return false
	var pos := item.get_global_rect().get_center()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = pos
	ev.global_position = pos
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(1)
	ev = ev.duplicate() as InputEventMouseButton
	ev.pressed = false
	Input.parse_input_event(ev)
	await _frames(3)
	return true

func _mouse(point: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	Input.parse_input_event(motion)
	await _frames(2)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.button_index = button
		e.pressed = pressed
		Input.parse_input_event(e)
		await _frames(2)

func _key(code: Key, shift := false) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.shift_pressed = shift
		e.pressed = pressed
		Input.parse_input_event(e)
		await _frames(3)

const A := preload("res://scripts/dev/architect_input.gd")
func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * Exploration.tile_center_world(tile)
const CRATE:="wood_storage"
func shot(label:String)->void:
	await RenderingServer.frame_post_draw
	var path := ProjectSettings.globalize_path("user://" + label + ".png")
	var guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
	if guard.no_links(path) and not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		root.get_texture().get_image().save_png(path)

func _run() -> void:
	var guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
	var home: String = guard.exact_home("uf-harvest-feedback-")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	var saves := app.path_join("saves")
	if (home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"]
			or OS.get_environment("UF_HARVEST_QA_APP") != app or not guard.no_links(saves)
			or FileAccess.file_exists(saves) or DirAccess.dir_exists_absolute(saves)):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	if not await _menu() or not await _click("ColoniesButton") or not await _click("CreateColony"):quit(2);return
	for i in 900:
		if current_scene.has_method("session_slot"):break
		await process_frame
	if not _check(current_scene.has_method("session_slot") and current_scene.call("session_slot")=="colony_1","actual new colony ready"):quit(2);return
	var world:=current_scene
	var hud:=world.get_node("HUD")
	var c:Object=world.call("colony_object")
	if hud.call("guide_visible"): await _key(KEY_ENTER)
	var a:=world.get_node("Colonists").get_child(0) as Node2D
	_check((world.call("building_ids") as Array).is_empty(),"new colony starts without prefab storage")
	var speed:Rect2=hud.call("time_control_button_rect","3x")
	await _mouse(speed.get_center())
	_check(is_equal_approx(float(world.call("player_simulation_speed")),3.0),"actual player time control 3x")
	for t in [Vector2i(-3,3)]:
		world.call("debug_move_camera",Exploration.tile_center_world(t))
		await _frames(4)
		await _mouse(point(t),MOUSE_BUTTON_RIGHT)
		var until:=Time.get_ticks_msec()+9000
		while a.call("world_tile")!=t and Time.get_ticks_msec()<until: await process_frame
		if not _check(a.call("world_tile")==t,"real right click scouts "+str(t)):quit(2);return
	var site:=Vector2i(-4,3)
	world.call("debug_move_camera",Exploration.tile_center_world(site))
	await _frames(4)
	await _key(KEY_B)
	var index:=await A.find_row(world,CRATE,_key)
	if not _check(index>=0 and c.call("can_place",CRATE,site).get("ok",false),"player Architect has legal native crate"):quit(2);return
	await A.choose(world,index,_key)
	await _mouse(point(site))
	var stock:=str(world.call("architect_status").get("last_placed_id",""))
	await _key(KEY_B)
	if not _check(stock!="","actual left click queues crate"):quit(2);return
	var deadline:=Time.get_ticks_msec()+75000
	while (not world.call("is_building_complete",stock) or c.call("storage_total",stock,"wood.log")<1) and Time.get_ticks_msec()<deadline: await process_frame
	if not _check(world.call("is_building_complete",stock) and c.call("storage_total",stock,"wood.log")>=1,"normal built storage and unseeded surplus inventory"):quit(2);return
	world.call("debug_move_camera",Exploration.tile_center_world(site))
	await _frames(4)
	var inspection := ""
	var open_at := Time.get_ticks_msec()+6000
	while Time.get_ticks_msec()<open_at:
		if world.call("world_hit_at_screen",point(site)).get("id")==stock:
			await _mouse(point(site))
			inspection=hud.call("inspect_text")
			if world.call("inspect_target").get("id")==stock:break
		await process_frame
	print("[STOCK] ",inspection)
	_check(inspection.contains("库存") and inspection.contains("木材") and world.call("inspect_target").get("id")==stock,"real left-click crate shows its actual log inventory")
	await shot("natural-stock")
	var fog:Object=world.get("fog")
	var empty:=Vector2i(9999,9999)
	var edible:=empty
	for k in fog.state.visible_keys():
		var t:=Exploration.tile_from_key(k)
		var info:Dictionary=world.call("_forage_info",t,true)
		if info.get("species")==2 and (edible.x==9999 or t.distance_squared_to(site)<edible.distance_squared_to(site)):edible=t
		if info.is_empty() and empty.x==9999 and world.call("is_tile_walkable",t):empty=t
	if not _check(edible.x!=9999 and empty.x!=9999,"normal world has naturally visible berry target and visible empty alternative"):quit(2);return
	print("[TARGETS] empty=",empty," berry=",edible)
	var zero:Array=world.work_settings.berry_marks.keys()
	await _key(KEY_P)
	await _key(KEY_G)
	world.call("debug_move_camera",Exploration.tile_center_world(empty))
	await _frames(4)
	await _mouse(point(empty))
	var nope:String=world.call("toast_text")
	print("[REFUSAL] ",nope)
	_check(world.work_settings.berry_marks.keys()==zero,"real harvest input on empty terrain creates no order")
	_check(nope.contains("可见") and nope.contains("未标记") and nope.contains("植株"),"actual zero-result feedback explains the next actionable target")
	hud.call("refresh_now")
	var hint:=hud.find_child("HintLine",true,false) as Label
	var width:=hint.get_theme_font("font").get_string_size(hint.text,HORIZONTAL_ALIGNMENT_LEFT,-1,hint.get_theme_font_size("font_size")).x
	print("[HINT] ",hint.text," ",width,"/",hint.size.x)
	_check(hint.is_visible_in_tree() and hint.text==nope and width<=hint.size.x and root.get_visible_rect().encloses(hint.get_global_rect()),"actual small-screen HUD displays full rejection")
	await shot("harvest-refusal")
	await _key(KEY_P)
	await _key(KEY_G)
	world.call("debug_move_camera",Exploration.tile_center_world(edible))
	await _frames(4)
	await _mouse(point(edible))
	var yes:String=world.call("toast_text")
	print("[RECOVERY] ",yes)
	_check(world.work_settings.berry_marks.has(edible) and world.work_settings.berry_marks.size()==zero.size()+1,"same tool on real visible berry bush creates exactly one harvest order")
	_check(yes.contains("1") and yes!=nope,"positive action reports one mark and is not mislabelled refusal")
	await shot("harvest-recovered")
	await _key(KEY_P)
	await _key(KEY_G,true)
	await _mouse(point(edible))
	_check(not world.work_settings.berry_marks.has(edible) and str(world.call("toast_text")).contains("1"),"actual Shift+G erase still removes one mark")

	quit(0 if _failures.is_empty() else 1)
