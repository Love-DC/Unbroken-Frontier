extends SceneTree
const Fixture = preload("res://scenes/dev/production_test.tscn")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-research-feedback-") \
			or (actual.to_lower() != expected.to_lower() if win else actual != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(FeedbackDriver.new())
	root.add_child(scene)

class FeedbackDriver extends "res://scripts/dev/production_driver.gd":
	const DRILL := "deep_drilling"
	const SCANNER := "ground_penetrating_scanner"
	func _dispatch() -> void:
		var started := await _prepare_world("research_feedback_ci")
		var bench := _place_finished(BuildingTypesScript.TYPE_RESEARCH_BENCH, WORKSHOP_ORIGINS) if started else ""
		if bench.is_empty():
			get_tree().quit(1)
			return
		var world: Object = _controller
		var state: Object = world.call("colony_object")
		var tile: Vector2i = world.call("building_interact", bench)
		world.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(tile))
		TranslationServer.set_locale("en")
		world.call("show_toast", "")
		var first: Dictionary = world.call("command_selected_research", bench, DRILL)
		_check("normal_order_starts_silently", first.get("ok", false) and world.call("toast_text") == "" and not state.call("is_unlocked", DRILL))
		var done := await _wait_until(func() -> bool: return bool(state.call("is_unlocked", DRILL)), 1800)
		var one: String = world.call("toast_text")
		_check("drilling_announces_next_research_by_name", done and one.contains("Research complete: Deep Drilling")
			and one.contains("Ground-Penetrating Scanner") and one.contains("research bench"))
		_check("first_unlock_enables_scanner_research", state.call("can_research", SCANNER))
		TranslationServer.set_locale("zh_CN")
		var second: Dictionary = world.call("command_selected_research", bench, SCANNER)
		done = await _wait_until(func() -> bool: return bool(state.call("is_unlocked", SCANNER)), 2200)
		var two: String = world.call("toast_text")
		_check("scanner_announces_real_build_menu", second.get("ok", false) and done
			and two.contains("研究完成：探地扫描仪") and two.contains("建造菜单") and two.contains("地下扫描器"))
		_check("scanner_real_build_rule_unlocked", state.call("is_unlocked", SCANNER)
			and BuildingTypesScript.required_tech("underground_scanner") == SCANNER)
		world.call("show_toast", "")
		var duplicate: Dictionary = world.call("command_selected_research", bench, SCANNER)
		_check("completed_order_does_not_repeat_toast", not duplicate.get("ok", false) and world.call("toast_text") == "")
		var saved: Dictionary = world.call("player_save")
		var loaded: Dictionary = world.call("player_load")
		await _wait_frames(15)
		state = world.call("colony_object")
		_check("reload_preserves_unlocks_without_completion_toast", saved.get("ok", false) and loaded.get("ok", false)
			and state.call("is_unlocked", DRILL) and state.call("is_unlocked", SCANNER)
			and not str(world.call("toast_text")).contains("研究完成"))
		var total := (_report["checks"] as Dictionary).size()
		print("UF_RESEARCH_FEEDBACK passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 7 else 1)
