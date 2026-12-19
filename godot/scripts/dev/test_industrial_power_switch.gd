extends SceneTree
const Pos = preload("res://scripts/world/exploration_state.gd")
const Terrain = preload("res://scripts/world/chunk_generator.gd")
const Text = preload("res://scripts/ui/player_text.gd")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const SLOT := "power_switch"
var checks:=0
var failures:=0
func _initialize() -> void:
	run.call_deferred()
func ck(ok: bool, label: String) -> bool:
	checks+=1
	failures+=0 if ok else 1
	print(("PASS " if ok else "FAIL ")+label)
	return ok
func finish() -> void:
	print("UF_POWER_SWITCH_RESULT checks=%d failures=%d" % [checks,failures])
	quit(1 if failures else 0)
func frames(n: int) -> void:
	for _i in n: await process_frame
func opts(w: Node, p: Vector2i) -> Dictionary:
	w.debug_move_camera(Pos.tile_center_world(p))
	await frames(8)
	return w.context_actions_at_screen(root.get_canvas_transform() * Pos.tile_center_world(p))
func has_action(d: Dictionary, id: String) -> bool:
	for a: Dictionary in d.get("actions",[]):
		if a.id==id: return true
	return false
func isolated_profile() -> bool:
	if OS.get_name() == "Windows":
		var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
		var temp := OS.get_environment("RUNNER_TEMP").replace("\\", "/").trim_suffix("/")
		var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
		return home.is_absolute_path() and temp.is_absolute_path() and home == home.simplify_path() \
			and home.get_base_dir().to_lower() == temp.to_lower() and home.get_file().begins_with("uf-power-switch-") \
			and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()
	return OS.get_name() == "Linux" and not Guard.exact_home("uf-power-switch-").is_empty()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var reload := args == PackedStringArray(["--verify"])
	var save := "user://saves/" + SLOT + "/world.json"
	if not isolated_profile() or FileAccess.file_exists(save)!=reload:
		quit(2)
		return
	change_scene_to_file("res://scenes/game/colony_world.tscn")
	await frames(15)
	var w:=current_scene
	w.set_process(false)
	TranslationServer.set_locale("en")
	if reload:
		var loaded: Dictionary=w.load_slot(SLOT)
		if ck(bool(loaded.get("ok",false)),"fresh process formally loads the saved slot"):
			var at: Object=w.colony_object()
			var scan: Dictionary=at.get_building("building:3")
			ck(bool(scan.get("power_disabled",false)) and not w._industrial_powered("building:3")
				and w._industrial_powered("building:4") and w._power_for_building("building:4").component_demand==8,
				"cold Continue retains switched-off scanner and powered drill")
		finish()
		return
	w.start_new_world(SLOT)
	var end:=Time.get_ticks_msec()+45000
	while not w.chunk_active(Vector2i.ZERO) and Time.get_ticks_msec()<end: await process_frame
	if not ck(w.chunk_active(Vector2i.ZERO),"generated chunk resident"):
		finish()
		return
	var c: Object=w.colony_object()
	var data: Object=w.chunk_data(Vector2i.ZERO)
	for x in range(7,20):
		for y in range(7,20):
			var at:=Vector2i(x,y)
			data.set_tile(at,Terrain.TERRAIN_GRASS)
			w.debug_set_tree(at,0,0)
			w.debug_set_surface_ore(at,0,0)
	for tech in ["deep_drilling","ground_penetrating_scanner"]: c.add_research_seconds(tech,10000.0)
	var gen: Dictionary=w.place_building("basic_generator",Vector2i(12,12))
	var wire: Dictionary=w.place_building("power_conduit",Vector2i(12,11))
	var scan: Dictionary=w.place_building("underground_scanner",Vector2i(12,9))
	var drill: Dictionary=w.place_building("deep_driller",Vector2i(14,12))
	if not ck(gen.ok and wire.ok and scan.ok and drill.ok,"actual industrial placements"):
		finish()
		return
	var s:=str(scan.id)
	var d:=str(drill.id)
	var p:=Vector2i(12,9)
	var original: Dictionary=c.serialize()
	var copy: Object=c.get_script().new()
	ck(copy.deserialize(JSON.parse_string(JSON.stringify(original))) and copy.serialize()==original
		and not c.get_building(s).has("power_disabled"),"field-absent old state remains canonical ON")
	ck(w._power_for_building(s).component_demand==14 and not w._industrial_powered(s)
		and not w._industrial_powered(d),"all ON overloads both loads")
	w.teleport_colonist(0,Pos.tile_center_world(Vector2i(13,12)))
	w.fog.refresh_visible()
	w.select_colonist(0)
	var menu:=await opts(w,p)
	ck(has_action(menu,"industrial_power_off") and w.execute_context_action("industrial_power_off").ok,
		"normal scanner menu powers off the existing load")
	var off: Dictionary=w._power_for_building(s)
	ck(bool(off.get("switched_off",false)) and not w._industrial_powered(s) and w._industrial_powered(d)
		and w._power_for_building(d).component_demand==8 and bool(off.connected),
		"OFF removes load but not physical connectivity, other device receives power")
	ck(Text.power_line(off)=="Device power switched off",
		"inspector explicitly distinguishes deliberate OFF from disconnected")
	ck(not w.command_selected_industrial(s).ok and not has_action(await opts(w,p),"industrial_operate"),
		"cannot issue a new operate command to a switched-off device")
	ck(w.execute_context_action("industrial_power_on").ok and w._power_for_building(d).component_demand==14
		and not w._industrial_powered(d),"switching ON immediately restores 14 overload")
	ck(w.demolish_building(str(wire.id)) and w._industrial_powered(d) and not w._industrial_powered(s)
		and w._power_for_building(d).component_demand==8,
		"physically split network behaves exactly as before")
	var resumed: Dictionary=w.place_building("power_conduit",Vector2i(12,11))
	ck(resumed.ok and c.set_industrial_power_disabled(d,true) and w._industrial_powered(s)
		and not w._industrial_powered(d) and w._power_for_building(s).component_demand==6,
		"selectively disabling the other consumer keeps scanner powered")
	ck(not c.set_industrial_power_disabled(str(resumed.id),true) and not c.set_industrial_power_disabled("building:999",true),
		"ordinary wire and missing ids refuse switching")
	var gen_pos := Vector2i(12,12)
	var src := str(gen.id)
	var gen_menu := await opts(w, gen_pos)
	ck(has_action(gen_menu,"industrial_power_off") and not has_action(gen_menu,"industrial_operate")
		and w.execute_context_action("industrial_power_off").ok and not w._industrial_powered(s)
		and w._power_for_building(src).component_supply==0,"stop the actual visible generator and deprive scanner of power")
	var cold_generator: Dictionary=c.serialize()
	ck(copy.deserialize(JSON.parse_string(JSON.stringify(cold_generator))) and copy.serialize()==cold_generator
		and bool(copy.get_building(src).power_disabled),"stopped generator uses the existing optional save flag")
	var reserve: Dictionary=w.place_building("basic_generator",Vector2i(16,12))
	ck(bool(reserve.ok) and w._industrial_powered(s) and w._power_for_building(s).component_supply==12,
		"second source powers scanner through the stopped generator footprint")
	if reserve.ok:
		ck(w.demolish_building(str(reserve.id)) and not w._industrial_powered(s),
			"no excess source remains when reserve is removed")
	ck(has_action(await opts(w, gen_pos),"industrial_power_on")
		and w.execute_context_action("industrial_power_on").ok and w._industrial_powered(s),
		"restart the original generator and restore device power")
	# An operator assigned before a deliberate OFF may resume the same task
	# later, but cannot accrue discovery while the load is switched off.
	var at: Vector2i=c.building_interact_tile(s)
	w.teleport_colonist(0,Pos.tile_center_world(at))
	w.fog.refresh_visible()
	w.select_colonist(0)
	var op: Dictionary=w.command_selected_industrial(s)
	var worker: Node=w.colonist_node(0)
	var n: int=c.deposit_count()
	if ck(bool(op.ok),"powered scanner accepts an ordinary operator"):
		w._apply_industrial_cycle(worker,at)
		ck(c.deposit_count()==n+1,"powered assigned scanner really discovers")
		c.set_industrial_power_disabled(s,true)
		w._apply_industrial_cycle(worker,at)
		ck(c.deposit_count()==n+1 and not w._industrial_powered(s),"OFF stops a previously assigned scanner from discovering")
		c.set_industrial_power_disabled(s,false)
		w._apply_industrial_cycle(worker,at)
		ck(c.deposit_count()==n+2,"restoring power resumes the existing operator without another order")
	c.set_industrial_power_disabled(d,false)
	c.set_industrial_power_disabled(s,true)
	var payload: Dictionary=c.serialize()
	ck(copy.deserialize(JSON.parse_string(JSON.stringify(payload))) and copy.serialize()==payload
		and bool(copy.get_building(s).power_disabled),"optional OFF round-trips while preserving old payload fields")
	var malformed: Dictionary=payload.duplicate(true)
	malformed.buildings[2]["power_disabled"]="false"
	ck(not copy.deserialize(malformed) and copy.serialize()==payload,"reject malformed flag before adoption")
	malformed=payload.duplicate(true)
	for record: Dictionary in malformed.buildings:
		if str(record.type) == "power_conduit":
			record["power_disabled"]=true
	ck(not copy.deserialize(malformed) and copy.serialize()==payload,"reject switch on an ordinary wire before adoption")
	ck(w.save_slot(SLOT) and FileAccess.file_exists(save),
		"world save committed for independent process")
	finish()
