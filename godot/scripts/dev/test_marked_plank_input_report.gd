extends SceneTree

## Controlled QA; real resident context menu and dispatch, fixture buildings and
## input stacks. Requires a dedicated empty Godot Linux headless user profile.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const ProductionScene := preload("res://scenes/dev/production_test.tscn")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	if DisplayServer.get_name() != "headless" or Guard.exact_home("uf-marked-plank.") == "" \
			or OS.get_cmdline_user_args() != PackedStringArray(["--uf-marked-plank-source"]) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var world := ProductionScene.instantiate()
	var original := world.get_node("ProductionDriver")
	world.remove_child(original)
	original.free()
	var fixture := FixtureDriver.new()
	fixture.name = "ProductionDriver"
	world.add_child(fixture)
	root.add_child(world)
	current_scene = world


class FixtureDriver extends "res://scripts/dev/production_driver.gd":
	const SLOT_ID: String = "qa_1022_marked_wood"

	func focused(wb: String) -> Dictionary:
		var rows: Array = _controller.call("production_report",wb)
		return rows[0] if rows.size()==1 else {}

	func _dispatch() -> void:
		get_window().size=Vector2i(900,600)
		TranslationServer.set_locale("zh_CN")
		_check("new",await _prepare_world(SLOT_ID))
		_controller.call("set_simulation_paused",true)
		var wb: String=_place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP,WORKSHOP_ORIGINS)
		_check("workshop",not wb.is_empty())
		if wb.is_empty():
			get_tree().quit(2)
			return
		var c: Object = _controller.call("colony_object")
		var a: String=_colonist_id(0)
		var b: String=_colonist_id(1)
		_check("initial_supply_empty",_totals().total==0 and _plank_total()==0 and a!=b,str(_totals()))
		_set_priority(a,WorkSettingsScript.JOB_PRODUCTION,1)
		_set_priority(b,WorkSettingsScript.JOB_PRODUCTION,1)
		_check("cargo_seeded",bool(c.call("add_cargo",a,ItemTypesScript.ID_WOOD_LOG,1).get("ok",false)))
		var cargo: Dictionary=c.call("cargo_of",a)
		_check("bill_set",bool(_controller.call("command_set_production",wb,true,1).get("ok",false)))
		_check("before_duty",focused(wb).get("status","")=="waiting for worker",str(focused(wb)))
		var actor: Node2D = _controller.get_node("Colonists/Colonist0")
		var resident_tile: Vector2i=actor.call("world_tile")
		_controller.call("select_colonist",0)
		_focus(resident_tile)
		await _wait_frames(8)
		var aim := Vector2(590,355)
		var center: Vector2 = _controller.call("camera_position")
		var zoom: float = _controller.call("camera_zoom")
		var previous: Vector2 = get_viewport().get_canvas_transform() * actor.global_position
		_controller.call("debug_move_camera",center+(previous-aim)/zoom)
		await _wait_frames(8)
		var hitpoint: Vector2 = get_viewport().get_canvas_transform() * actor.global_position
		_check("hit_selected_resident",_controller.call("world_hit_at_screen",hitpoint).get("id","")==a)
		var hud: CanvasLayer=_controller.get_node("HUD")
		if bool(hud.get("_guide_open")):
			hud.call("dismiss_guide")
		await _wait_frames(3)
		await mouse_right(hitpoint)
		await _wait_frames(3)
		var actions: Array=hud.call("context_menu_actions")
		_check("real_mouse_rmb",not actions.is_empty())
		var toggle: int=-1
		for i in actions.size():
			if actions[i].get("id","")=="toggle_automatic_duty":
				toggle=i
				break
		_check("resident_context_duty_row",toggle>=0,str(actions.map(func(x):return x.get("id",""))))
		if toggle<0:
			get_tree().quit(2)
			return
		var hitbox: Rect2=hud.call("context_menu_row_rect",toggle)
		await _click_at(hitbox.get_center())
		_check("off_duty_real_click",bool(_controller.call("_automatic_duty_offer",a).get("off_duty",false)),str(_controller.call("_automatic_duty_offer",a)))
		var off: Dictionary=focused(wb)
		_check("no_eligible_source_still_waits_for_input",off.get("status","")=="waiting for input",str(off))
		var finish: Vector2i=c.call("building_interact_tile",wb)
		var source:=Vector2i(9999,9999)
		for offset in [Vector2i.RIGHT,Vector2i.LEFT,Vector2i.DOWN,Vector2i.UP,Vector2i.ZERO]:
			var t: Vector2i=finish+offset
			if _controller.call("mark_stockpile_rect",t,t,false)==1:
				source=t
				break
		_check("marked_tile",source.x!=9999,str(source))
		if source.x==9999:
			get_tree().quit(2)
			return
		_check("empty_marked_tile_still_waits_for_input",focused(wb).get("status","")=="waiting for input")
		_check("marked_tile_log",bool((await _seed(source,1)).get("ok",false)))
		var sched: Object=_controller.get("scheduler")
		var source_key: String=_controller.call("_ground_pickup_key",source)
		_check("fixture_other_worker_claim",bool(sched.call("claim",source_key,a)))
		var claims_claimed: Dictionary=sched.call("claims_snapshot")
		_check("claimed_marked_source_still_waits_for_input",focused(wb).get("status","")=="waiting for input")
		_check("inspection_does_not_release_other_claim",sched.call("claims_snapshot")==claims_claimed)
		_check("fixture_release_source",bool(sched.call("release",source_key,a)))
		var loose:=Vector2i(9999,9999)
		for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
			var t: Vector2i=finish+offset
			if t != source and _controller.call("_stockpile_ground",t):
				loose=t
				break
		_check("loose_tile_exists",loose.x!=9999,str(loose))
		_check("loose_priority_fixture",bool((await _seed(loose,1)).get("ok",false)))
		var preferred: Dictionary=_controller.call("_stockpile_plank_candidate",wb,b,true)
		_check("marked_takes_priority_over_loose",preferred.get("tile")==source and not preferred.get("loose_plank_source",false),str(preferred))
		_check("fixture_claim_marked_for_fallback",bool(sched.call("claim",source_key,a)))
		var fallback: Dictionary=_controller.call("_stockpile_plank_candidate",wb,b,true)
		_check("loose_fallback_unchanged",fallback.get("tile")==loose and fallback.get("loose_plank_source",false),str(fallback))
		_check("fixture_release_marked_for_dispatch",bool(sched.call("release",source_key,a)))
		_check("fixture_clear_loose",bool(_controller.call("debug_remove_ground_items",loose,ItemTypesScript.ID_WOOD_LOG,1).get("ok",false)))
		var claims_free: Dictionary=sched.call("claims_snapshot")
		var input_totals: Dictionary=_totals()
		var marked: Dictionary=focused(wb)
		var cand: Dictionary=_controller.call("_stockpile_plank_candidate",wb,b,true)
		var global_report: Array=_controller.call("production_report")
		_check("marked_log_visible_in_focused_report",marked.get("status","")=="waiting for worker",str(marked))
		_check("global_projection_unchanged",global_report.size()==1 and global_report[0].get("status","")=="waiting for input",str(global_report))
		_check("marked_log_not_counted_as_warehouse",marked.get("input_free",-100)==0 and marked.get("input_stored",-100)==0)
		for _repeat in range(3):
			_check("repeat_inspection_%d" % _repeat,focused(wb)==marked)
		_check("inspection_read_only",sched.call("claims_snapshot")==claims_free and c.call("cargo_of",a)==cargo and _totals()==input_totals and _plank_total()==0)

		_check("candidate_is_exact_marked_source",cand.get("tile") == source and cand.get("stockpile_plank_source") and not cand.get("loose_plank_source"),str(cand))
		_controller.call("set_simulation_paused",false)
		_controller.call("debug_dispatch_now")
		var other: Node2D=_controller.get_node("Colonists/Colonist1")
		_check("real_dispatch_b",str(_controller.call("debug_claim_owner","produce:"+wb))==b and str(other.get("work_kind"))=="produce_fetch",str(_controller.get("_auto_assignments")))
		_check("claim_points_to_marked_wood",str(_controller.call("debug_claim_owner",str(cand.get("ground_pickup"))))==b)
		_check("actual_output_once",await _wait_until(func()->bool: return _plank_total()==1,3600))
		_check("marked_log_consumed_only",_controller.call("ground_item_count",source,ItemTypesScript.ID_WOOD_LOG)==0 and c.call("cargo_of",a)==cargo and _totals().total==1,str(_totals()))
		_check("finished_one_batch",int(c.call("production_remaining",wb))==0 and _plank_total()==1)
		print("UF1022_RESULT ",_passed_count(),"/",(_report.checks as Dictionary).size())
		get_tree().quit(0 if _all_checks_ok() else 1)

	func mouse_right(point: Vector2) -> void:
		var motion:=InputEventMouseMotion.new()
		motion.position=point; motion.global_position=point
		get_viewport().push_input(motion,true)
		await get_tree().process_frame
		for down in [true,false]:
			var ev:=InputEventMouseButton.new()
			ev.position=point;ev.global_position=point
			ev.button_index=MOUSE_BUTTON_RIGHT;ev.pressed=down
			ev.button_mask=MOUSE_BUTTON_MASK_RIGHT if down else 0
			get_viewport().push_input(ev,true)
			await get_tree().process_frame
