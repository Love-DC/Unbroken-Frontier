extends SceneTree

## Rendered 900×600 check with a new uf-wood-take-* XDG_DATA_HOME/APPDATA:
## --path godot --resolution 900x600 --script res://scripts/dev/test_wood_store_retrieval_choice.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if DisplayServer.get_name() == "headless" or not home.is_absolute_path() or home != home.simplify_path() \
			or not home.get_file().begins_with("uf-wood-take-") \
			or (app.to_lower() != expected.to_lower() if win else app != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	var f := Fixture.instantiate()
	var old := f.get_node("ProductionDriver")
	f.remove_child(old)
	old.free()
	f.add_child(Probe.new())
	root.add_child(f)

class Probe extends "res://scripts/dev/production_driver.gd":
	const LOG := "wood.log"
	const PLANK := "wood.plank"
	var hud: Node

	func _dispatch() -> void:
		await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_WOOD_TAKE_CHOICE passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 11 else 1)

	func click(pos: Vector2, button: int) -> void:
		for pressed in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = button
			ev.position = pos
			ev.global_position = pos
			ev.pressed = pressed
			get_viewport().push_input(ev, true)
			await _wait_frames(1)

	func open_menu(tile: Vector2i) -> void:
		_focus(tile)
		await _wait_frames(4)
		await click(get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile), MOUSE_BUTTON_RIGHT)
		await _wait_frames(4)

	func index_for(id: String) -> int:
		var rows: Array = hud.call("context_menu_actions")
		for i in rows.size():
			if rows[i].get("id") == id:
				return i
		return -1

	func choose(i: int) -> void:
		if i < 0:
			return
		var rect: Rect2 = hud.call("context_menu_row_rect", i)
		await click(rect.get_center(), MOUSE_BUTTON_LEFT)

	func dropped_one(colony: Object, id: String, item: String, ground: Vector2i) -> bool:
		return colony.call("storage_total", id, item) == 0 \
			and (colony.call("cargo_of", _colonist_id(0)) as Dictionary).is_empty() \
			and _controller.call("ground_item_count", ground, item) == 1

	func exercise() -> void:
		if not await _prepare_world("wood_take_choice_isolated"):
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("set_player_simulation_speed", 3.0)
		hud = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var origins: Array[Vector2i] = []
		var near: Vector2i = _controller.get_node("Colonists").get_child(0).call("world_tile")
		for y in range(-6, 7):
			for x in range(-6, 7):
				if absi(x) + absi(y) > 3:
					origins.append(near + Vector2i(x,y))
		var id := _place_finished("wood_storage", origins)
		_check("finished basic wood storage", not id.is_empty())
		if id.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		for item in [LOG, PLANK]:
			if int(colony.call("add_storage", id, item, 1).get("accepted", 0)) != 1:
				return
		var tile: Vector2i = colony.call("building_origin", id)
		for i in range(2):
			_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(tile + Vector2i(2 + i, 1)))
		_controller.get("fog").call("refresh_visible")
		await open_menu(tile)
		var regular := index_for("retrieve")
		var alternate := index_for("retrieve_plank")
		var rows: Array = hud.call("context_menu_actions")
		_check("dual stock offers both real labeled choices", regular >= 0 and alternate >= 0
			and rows[regular].get("label", "").contains("木材") and rows[alternate].get("label", "").contains("木板"))
		if alternate < 0:
			return
		var frame: Rect2 = get_viewport().get_visible_rect()
		_check("compact 900×600 menu and distinct rows fit", frame.size == Vector2(900, 600)
			and frame.encloses(hud.call("context_menu_rect"))
			and not (hud.call("context_menu_row_rect", regular) as Rect2).intersects(hud.call("context_menu_row_rect", alternate)))
		colony.call("remove_storage", id, PLANK, 1)
		await choose(alternate)
		_check("stale plank click refuses instead of taking the log",
			colony.call("storage_total", id, LOG) == 1 and colony.call("storage_total", id, PLANK) == 0
			and str(_controller.get_node("Colonists").get_child(0).get("work_kind")) != "retrieve")
		colony.call("add_storage", id, PLANK, 1)
		await open_menu(tile)
		await choose(index_for("retrieve_plank"))
		_check("explicit plank order initially preserves both stock entries", colony.call("storage_total", id, LOG) == 1
			and colony.call("storage_total", id, PLANK) == 1
			and str(_controller.get_node("Colonists").get_child(0).get("work_tech")) == PLANK)
		var dropped_tile: Vector2i = (_controller.get("_retrieve_drops") as Dictionary).get(_colonist_id(0), tile)
		_controller.call("set_simulation_paused", false)
		var dropped := await _wait_until(dropped_one.bind(colony, id, PLANK, dropped_tile), 650)
		_controller.call("set_simulation_paused", true)
		_check("existing worker cycle retrieves and drops plank without touching log", dropped
			and colony.call("storage_total", id, LOG) == 1)
		await open_menu(tile)
		regular = index_for("retrieve")
		_check("only logs retains old single action", regular >= 0 and index_for("retrieve_plank") < 0)
		await choose(regular)
		var old_drop_tile: Vector2i = (_controller.get("_retrieve_drops") as Dictionary).get(_colonist_id(0), tile)
		_controller.call("set_simulation_paused", false)
		var old_drop := await _wait_until(dropped_one.bind(colony, id, LOG, old_drop_tile), 650)
		_controller.call("set_simulation_paused", true)
		_check("unchanged single-stock action still moves one log", old_drop)
		var large := _place_finished("wood_storehouse", origins)
		var large_ready := not large.is_empty()
		if large_ready:
			for item in [LOG, PLANK]:
				large_ready = large_ready and int(colony.call("add_storage", large, item, 1).get("accepted", 0)) == 1
			var large_tile: Vector2i = colony.call("building_origin", large)
			for i in range(2):
				_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(large_tile + Vector2i(2 + i, 1)))
			_controller.get("fog").call("refresh_visible")
			await open_menu(large_tile)
		_check("large plank-built storehouse is also an eligible two-item wood storage",
			large_ready and index_for("retrieve") >= 0 and index_for("retrieve_plank") >= 0)
		if not large_ready:
			return
		var large_tile: Vector2i = colony.call("building_origin", large)
		# The menu is already open; a live carried item blocks the old choice.
		colony.call("add_cargo", _colonist_id(0), LOG, 1)
		await choose(index_for("retrieve_plank"))
		var carry: Dictionary = colony.call("cargo_of", _colonist_id(0))
		_check("stale plank choice refuses when the worker now holds something",
			carry.get("item_type_id") == LOG and carry.get("count") == 1
			and colony.call("storage_total", large, PLANK) == 1
			and str(_controller.get_node("Colonists").get_child(0).get("work_kind")) != "retrieve")
		colony.call("remove_cargo", _colonist_id(0), 1)
		await open_menu(large_tile)
		var fog_index := index_for("retrieve_plank")
		for i in range(2):
			_controller.call("debug_move_colonist_keep_work", i, ExplorationScript.tile_center_world(large_tile + Vector2i(25 + i, 25)))
		_controller.get("fog").call("refresh_visible")
		await choose(fog_index)
		_check("stale plank choice refuses when the storage leaves vision", fog_index >= 0
			and colony.call("storage_total", large, PLANK) == 1 and colony.call("storage_total", large, LOG) == 1
			and str(_controller.get_node("Colonists").get_child(0).get("work_kind")) != "retrieve")
