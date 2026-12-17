extends SceneTree
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Fixture := preload("res://scenes/dev/production_test.tscn")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var guard_ok := Guard.exact_native_window("uf-mine-claim") and not DirAccess.dir_exists_absolute("user://saves")
	print("UF_MINE_DIAG guard=%d" % int(guard_ok))
	if not guard_ok:
		quit(2)
		return
	TranslationServer.set_locale("en")
	var world := Fixture.instantiate()
	var old := world.get_node("ProductionDriver")
	world.remove_child(old)
	old.free()
	world.add_child(Probe.new())
	root.add_child(world)

class Probe extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await exercise()
		var total: int = (_report["checks"] as Dictionary).size()
		print("UF_MINE_DIAG assertions=%d" % int(total == 12 and _all_checks_ok()))
		print("UF_MINE_CLAIM_FEEDBACK passes=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() else 1)
	func point(at: Vector2) -> Vector2:
		return get_viewport().get_canvas_transform() * at
	func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT) -> void:
		for down in [true,false]:
			var e := InputEventMouseButton.new()
			e.position = at
			e.global_position = at
			e.button_index = which
			e.pressed = down
			get_viewport().push_input(e, true)
			await _wait_frames(1)
	func pick_button(node: Node) -> Button:
		if node is Button and str(node.name) == "Action_mine":
			return node
		for child in node.get_children():
			var result := pick_button(child)
			if result != null:
				return result
		return null
	func exercise() -> void:
		if not await _prepare_world("mine_claim_fixture"):
			print("UF_MINE_DIAG fixture=0")
			_check("new world", false)
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var actors: Node = _controller.get_node("Colonists")
		var a: Node2D = actors.get_child(0)
		var b: Node2D = actors.get_child(1)
		await _wait_frames(100)
		var ores: Array[Vector2i] = []
		for candidate in [Vector2i(4, 4), Vector2i(4, 3), Vector2i(5, 4), Vector2i(3, 4), Vector2i(5, 2), Vector2i(4, 2), Vector2i(3, 3)]:
			if _controller.call("debug_set_surface_ore", candidate, 1, 12):
				ores.append(candidate)
		print("UF_MINE_DIAG fixture=%d" % int(ores.size() >= 3))
		_check("three controlled ore targets", ores.size() >= 3, str(ores))
		if ores.size() < 3:
			return
		var ore := ores[0]
		var other := ores[1]
		var third := ores[2]
		_controller.get("fog").call("refresh_visible")
		_focus(ore)
		await _wait_frames(8)
		var menu: Node = hud.get_node("ContextMenu")
		var a_id := str(a.get("stable_id"))
		await click(point(a.global_position))
		var clicked := await mine_at(menu, ore)
		var claimed := clicked and holds(a, ore)
		print("UF_MINE_DIAG click=%d" % int(clicked))
		print("UF_MINE_DIAG claim=%d" % int(claimed))
		_check("first real Mine click establishes a manual claim",
			claimed, str(_controller.call("work_claims")))
		await click(point(b.global_position))
		await open_ore(ore)
		var note := read_notes(menu)
		_check("visible competing order is explained and not offered",
			pick_button(menu) == null and note.contains("Another colonist is already doing that"),
			"menu: %s" % note)
		hud.call("close_context_menu")
		_check("second colonist can order another reachable ore",
			await mine_at(menu, other) and holds(b, other) and holds(a, ore),
			str(_controller.call("work_claims")))
		await open_ore(third)
		var stale := pick_button(menu)
		_check("stale menu originally offered Mine", stale != null)
		if stale != null:
			_controller.call("select_colonist", 0)
			_check("another job claims this ore while the menu stays open",
				_controller.call("command_selected_mine", third) and holds(a, third))
			_controller.call("select_colonist", 1)
			await click(stale.get_global_rect().get_center())
			_check("actual stale button reports contention without disturbing either job",
				str(_controller.call("toast_text")) == "Another colonist is already doing that"
					and holds(a, third) and holds(b, other),
				"toast: %s; claims: %s" % [_controller.call("toast_text"), _controller.call("work_claims")])
		await open_ore(ore)
		var previous_actor := pick_button(menu)
		_check("free target offered to original actor", previous_actor != null)
		if previous_actor != null:
			_controller.call("select_colonist", 0)
			await click(previous_actor.get_global_rect().get_center())
			_check("actual stale button never orders a newly selected actor",
				holds(a, third) and holds(b, other) and not (_controller.call("work_claims") as Dictionary).has(mine_key(ore)),
				str(_controller.call("work_claims")))
		# A controlled automatic assignment uses the real scheduler and actor path.
		var plan: Dictionary = _controller.call("_plan_adjacent", a.call("world_tile"), ore, 6, 2000)
		_controller.call("_release_manual", a_id)
		var assigned: bool = _controller.call("_assign_work", a, a_id, {
			"key": mine_key(ore), "job": "mining", "plan": plan, "tile": ore})
		_check("automatic order is a real existing assignment",
			assigned and holds(a, ore) and a.get("work_source") == "auto", str(plan))
		_controller.call("select_colonist", 1)
		_check("explicit Mine still takes over automatic claim",
			await mine_at(menu, ore) and holds(b, ore) and b.get("work_source") == "manual"
				and a.get("work_kind") != "mine", str(_controller.call("work_claims")))
		_check("takeover released only second actor's replaced manual order",
			not (_controller.call("work_claims") as Dictionary).has(mine_key(other)))

	func open_ore(tile: Vector2i) -> void:
		await click(point(ExplorationScript.tile_center_world(tile)), MOUSE_BUTTON_RIGHT)

	func mine_at(menu: Node, tile: Vector2i) -> bool:
		await open_ore(tile)
		var button := pick_button(menu)
		if button == null or not button.is_visible_in_tree():
			return false
		await click(button.get_global_rect().get_center())
		return true

	func mine_key(tile: Vector2i) -> String:
		return "mine:%d,%d" % [tile.x, tile.y]

	func holds(actor: Node2D, tile: Vector2i) -> bool:
		var claims: Dictionary = _controller.call("work_claims")
		return claims.get(mine_key(tile)) == str(actor.get("stable_id")) and actor.get("work_kind") == "mine"

	func read_notes(node: Node) -> String:
		if node is Label and node.is_visible_in_tree():
			return node.text + "\n"
		var result := ""
		for child in node.get_children():
			result += read_notes(child)
		return result
