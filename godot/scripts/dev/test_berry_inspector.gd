extends SceneTree
## Godot 4.7.2: isolated XDG_DATA_HOME/APPDATA named uf-berry-inspect-*.
## --headless --fixed-fps 60 --path godot --script res://scripts/dev/test_berry_inspector.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-berry-inspect-") \
			or (actual.to_lower() != expected.to_lower() if win else actual != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	fixture.add_child(InspectorDriver.new())
	root.add_child(fixture)

class InspectorDriver extends "res://scripts/dev/production_driver.gd":
	const Types := preload("res://scripts/world/plant_types.gd")
	const BAD := Vector2i(32767, 32767)
	const GROWING := "Berries: still growing"
	const RIPE := "Berries: ready to harvest"

	func _dispatch() -> void:
		await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_BERRY_INSPECTOR passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 9 else 1)

	func move_view(tile: Vector2i, hidden: bool = false) -> void:
		# Only fixture positions change. Real natural ecology never receives data overrides.
		var offset := Vector2i(20, 20) if hidden else Vector2i(1, 0)
		for i in range(2):
			_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(tile + offset + Vector2i(i, 0)))
		(_controller.get("fog") as Object).call("refresh_visible")
		_focus(tile)
		await _wait_frames(10)

	func click_inspect(tile: Vector2i) -> Dictionary:
		await move_view(tile)
		var screen: Vector2 = _controller.get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		return _controller.call("inspect_at_screen", screen)

	func find_plant(origin: Vector2i, species: int, mature: bool) -> Vector2i:
		for y in range(-24, 25):
			for x in range(-24, 25):
				var tile := origin + Vector2i(x,y)
				var info: Dictionary = _controller.call("plant_info", tile)
				if info.get("available", false) and info.get("species") == species \
						and not info.get("corrupted", false) and info.get("mature") == mature:
					return tile
		return BAD

	func exercise() -> void:
		if not await _prepare_world("berry_inspector_isolated"):
			return
		var start: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		_controller.call("set_player_simulation_speed", 3.0)
		var wild := find_plant(start, Types.WILD, true)
		_check("mature ordinary vegetation naturally available", wild != BAD)
		if wild == BAD:
			return
		TranslationServer.set_locale("en")
		var wild_hit := await click_inspect(wild)
		var wild_target: Dictionary = _controller.call("inspect_target")
		var wild_text := Text.inspection_lines(wild_target)
		_check("ordinary plants keep existing text", wild_hit.get("kind") == "plant"
			and wild_text.contains("Plant life") and not wild_target.has("berry_mature"))
		var seedling := BAD
		for i in range(14):
			await _wait_frames(180)
			seedling = find_plant(start, Types.BERRY_BUSH, false)
			if seedling != BAD:
				break
		_check("natural dispersal produced a real unripe berry", seedling != BAD)
		if seedling == BAD:
			return
		var hit := await click_inspect(seedling)
		var growing: Dictionary = _controller.call("inspect_target")
		var growing_text := Text.inspection_lines(growing)
		_check("real inspection opens on the growing berry", hit.get("kind") == "plant"
			and hit.get("visible") and growing.get("berry_mature") == false and growing_text.contains(GROWING))
		_check("berry status replaces the generic line", growing_text.count("\n") == wild_text.count("\n"))
		var matured := await _wait_until(func() -> bool: return _controller.call("plant_info", seedling).get("mature", false), 1000)
		_check("same plant ripens using live ecology", matured)
		var fresh: Dictionary = _controller.call("inspect_target")
		_check("same open inspector refreshes without clicking again", fresh.get("tile") == seedling
			and fresh.get("berry_mature") == true and Text.inspection_lines(fresh).contains(RIPE))
		TranslationServer.set_locale("zh_CN")
		_check("localized ready state", Text.inspection_lines(fresh).contains("浆果灌木：可采收"))
		await move_view(seedling, true)
		var hidden: Dictionary = _controller.call("inspect_target")
		_check("fog hides live readiness and clears the projection", hidden.get("tile") == seedling
			and hidden.get("visible") == false and not hidden.has("berry_mature")
			and not Text.inspection_lines(hidden).contains("浆果灌木"))
