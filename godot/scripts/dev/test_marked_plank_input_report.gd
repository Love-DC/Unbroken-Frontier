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

	func paused_reason(wb: String) -> bool:
		return focused(wb).get("input_wait_reason", "") == "off_duty_carrier"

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
		var off: Dictionary = focused(wb)
		_check("no_eligible_source_still_waits_for_input", off.get("status", "") == "waiting for input", str(off))
		_check("paused_cargo_note", paused_reason(wb), str(off))
		var counts := _totals()
		var path_calls: int = _controller.get("_last_pass_path_calls")
		var sched0: Object = _controller.get("scheduler")
		var owners0: Dictionary = sched0.call("claims_snapshot")
		_check("pause_fact_repeat", focused(wb) == off and focused(wb) == off)
		_check("pause_fact_no_mutation", counts == _totals() and c.call("cargo_of", a) == cargo \
			and _controller.get("_last_pass_path_calls") == path_calls and sched0.call("claims_snapshot") == owners0)

		_focus(_origin_tile(wb))
		await _wait_frames(8)
		_controller.call("inspect_at_screen", _world_to_screen(_origin_tile(wb)))
		var target: Dictionary = _controller.call("inspect_target")
		var phrases: Dictionary = {
			"en": "A resident not taking new automatic jobs is carrying the required material.",
			"zh_CN": "所需原料在暂不接新自动工作的居民手上。",
			"zh_TW": "所需原料在暫不接新自動工作的居民手上。",
			"fr": "Un habitant qui n’accepte pas de nouvelles tâches automatiques porte le matériau requis.",
		}
		for locale: String in phrases:
			TranslationServer.set_locale(locale)
			var inspected: String = Text.inspection_lines(target)
			_check("localized_inspection_" + locale, inspected.contains(phrases[locale]), inspected)
		TranslationServer.set_locale("zh_CN")
		_check("inspection_keeps_input_counts", Text.inspection_lines(target).contains("库存 0，每批需 1"))

		_set_priority(a, WorkSettingsScript.JOB_PRODUCTION, 0)
		_check("priority_zero_is_not_pause_reason", not paused_reason(wb))
		_set_priority(a, WorkSettingsScript.JOB_PRODUCTION, 1)
		var home: Vector2 = actor.global_position
		actor.global_position = Vector2(16000, 16000)
		_check("hidden_carrier_not_exposed", not paused_reason(wb))
		actor.global_position = home
		var combat: Dictionary = _controller.get("_combat_orders")
		combat[a] = {"mode": "hold", "anchor": resident_tile}
		_check("stationed_resident_not_eligible", not paused_reason(wb))
		combat.erase(a)
		actor.set("has_move_target", true)
		_check("moving_resident_not_eligible", not paused_reason(wb))
		actor.set("has_move_target", false)
		actor.set("incapacitated", true)
		_check("incapacitated_resident_not_eligible", not paused_reason(wb))
		actor.set("incapacitated", false)

		var fog_state: Object = _controller.get("fog").state
		var visible: Dictionary = fog_state.get("_visible")
		var workshop_key := ExplorationScript.key(_origin_tile(wb))
		var workshop_was_visible: bool = visible.erase(workshop_key)
		_check("hidden_workshop_not_exposed", workshop_was_visible and not paused_reason(wb))
		visible[workshop_key] = true
		_check("stop_order_hides_note", bool(_controller.call("command_set_production", wb, false).get("ok")) \
			and focused(wb).get("status") == "order off" and not paused_reason(wb))
		_check("continuous_order_omits_note", bool(_controller.call("command_set_production", wb, true, 0).get("ok")) \
			and int(focused(wb).get("remaining", -1)) == 0 and not paused_reason(wb))
		_check("resize_finite_order", bool(_controller.call("command_set_production", wb, true, 4).get("ok")) \
			and int(focused(wb).get("remaining", 0)) == 4 and paused_reason(wb))
		_controller.call("command_set_production", wb, true, 1)

		var storage := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		_check("warehouse_fixture", not storage.is_empty())
		_check("warehouse_alternative_suppresses_note", bool(c.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1).get("ok")) \
			and focused(wb).get("status") == "waiting for worker" and not paused_reason(wb))
		_check("fixture_remove_warehouse_log", bool(c.call("remove_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1).get("ok")))
		var wh_key := "produce:" + wb
		_check("claimed_bench_not_diagnosed", bool(sched0.call("claim", wh_key, b)) and not paused_reason(wb))
		sched0.call("release", wh_key, b)
		var blueprint := _place_blueprint(BuildingTypesScript.TYPE_WOOD_WORKSHOP)
		_check("unfinished_bench_not_diagnosed", blueprint.get("ok", false) and not paused_reason(str(blueprint.get("id", ""))))

		_check("fixture_remove_only_carried_log", bool(c.call("remove_cargo", a, 1).get("ok")))
		_check("truly_no_stock_has_no_reason", _totals().total == 0 and not paused_reason(wb))
		_check("fixture_restore_only_carried_log", bool(c.call("add_cargo", a, ItemTypesScript.ID_WOOD_LOG, 1).get("ok")))
		cargo = c.call("cargo_of", a)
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
		_check("reserved_ground_not_an_alternative", paused_reason(wb))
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
		var named_marked: Dictionary = _controller.call("_stockpile_plank_candidate", wb, b, false)
		_check("named_marked_never_uses_loose_when_marked_free", named_marked.get("tile") == source and not named_marked.get("loose_plank_source", false), str(named_marked))
		_check("fixture_claim_marked_for_fallback",bool(sched.call("claim",source_key,a)))
		_check("loose_alternative_suppresses_note", focused(wb).get("status") == "waiting for worker" and not paused_reason(wb))
		var fallback: Dictionary=_controller.call("_stockpile_plank_candidate",wb,b,true)
		_check("loose_fallback_unchanged",fallback.get("tile")==loose and fallback.get("loose_plank_source",false),str(fallback))
		var named_no_marked: Dictionary = _controller.call("_stockpile_plank_candidate", wb, b, false)
		_check("named_marked_never_falls_through_to_loose", named_no_marked.is_empty(), str(named_no_marked))
		_check("focused_report_shows_shared_supply_not_named_permission", focused(wb).get("status") == "waiting for worker" and fallback.get("tile")==loose)
		_check("fixture_release_marked_for_dispatch",bool(sched.call("release",source_key,a)))
		_check("fixture_clear_loose",bool(_controller.call("debug_remove_ground_items",loose,ItemTypesScript.ID_WOOD_LOG,1).get("ok",false)))
		var claims_free: Dictionary=sched.call("claims_snapshot")
		var input_totals: Dictionary=_totals()
		var marked: Dictionary=focused(wb)
		var cand: Dictionary=_controller.call("_stockpile_plank_candidate",wb,b,true)
		var global_report: Array=(_controller.call("production_report") as Array).filter(func(row: Dictionary) -> bool: return row.get("id") == wb)
		_check("marked_log_visible_in_focused_report",marked.get("status","")=="waiting for worker",str(marked))
		_check("marked_alternative_suppresses_note", not paused_reason(wb))
		_check("global_pause_note_never_present", global_report.size() == 1 \
			and not global_report[0].has("input_wait_reason"))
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
		_check("source_removed_during_fetch", bool(_controller.call("debug_remove_ground_items", source, ItemTypesScript.ID_WOOD_LOG, 1).get("ok",false)))
		_check("empty_fetch_releases_both_claims", await _wait_until(func()->bool:
			return str(_controller.call("debug_claim_owner","produce:"+wb)).is_empty() and str(_controller.call("debug_claim_owner",str(cand.get("ground_pickup")))).is_empty(), 3600))
		_controller.call("set_simulation_paused",true)
		_check("missing_input_preserves_bill_and_other_cargo", int(c.call("production_remaining",wb))==1 and _plank_total()==0 and c.call("cargo_of",a)==cargo and _totals().total==1)
		_check("report_does_not_keep_stale_source", focused(wb).get("status","")=="waiting for input", str(focused(wb)))
		_check("replacement_log", bool((await _seed(source,1)).get("ok", false)))
		_check("report_not_stuck_after_replacement", focused(wb).get("status","")=="waiting for worker", str(focused(wb)))
		_controller.call("set_simulation_paused",false)
		_controller.call("debug_dispatch_now")
		_check("actual_output_once",await _wait_until(func()->bool: return _plank_total()==1,3600))
		_check("marked_log_consumed_only",_controller.call("ground_item_count",source,ItemTypesScript.ID_WOOD_LOG)==0 and c.call("cargo_of",a)==cargo and _totals().total==1,str(_totals()))
		_check("finished_one_batch",int(c.call("production_remaining",wb))==0 and _plank_total()==1)
		_controller.call("set_simulation_paused", true)
		_check("second_bill", bool(_controller.call("command_set_production", wb, true, 1).get("ok")))
		_check("note_returns_when_alternate_used", paused_reason(wb))
		_controller.call("select_colonist", 0)
		_focus(resident_tile)
		await _wait_frames(6)
		var here: Vector2 = get_viewport().get_canvas_transform() * actor.global_position
		center = _controller.call("camera_position")
		_controller.call("debug_move_camera", center + (here - aim) / zoom)
		await _wait_frames(5)
		await mouse_right(get_viewport().get_canvas_transform() * actor.global_position)
		await _wait_frames(3)
		actions = hud.call("context_menu_actions")
		toggle = -1
		for i in actions.size():
			if actions[i].get("id", "") == "toggle_automatic_duty":
				toggle = i
				break
		_check("resume_from_same_mouse_menu", toggle >= 0)
		if toggle >= 0:
			hitbox = hud.call("context_menu_row_rect", toggle)
			await _click_at(hitbox.get_center())
		_check("resume_clears_reason_without_new_source", not paused_reason(wb) and focused(wb).get("status") == "waiting for worker" \
			and c.call("cargo_of", a) == cargo)
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		_check("resumed_carrier_gets_order", _controller.call("debug_claim_owner", "produce:" + wb) == a \
			and actor.get("work_kind") == "produce")
		_check("resume_produces_one_batch", await _wait_until(func() -> bool: return _plank_total() == 2, 3600))
		_check("resumed_related_cargo_consumed_once", int(c.call("production_remaining", wb)) == 0 \
			and (c.call("cargo_of", a) as Dictionary).is_empty() and _totals().total == 0)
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
