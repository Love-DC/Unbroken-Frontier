extends SceneTree
## Exact Linux headless smoke for the player-facing registered-container totals.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	if OS.get_name() != "Linux" or DisplayServer.get_name() != "headless" \
			or Guard.exact_home("uf-stored-container-overview.") == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("en")
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(Probe.new())
	root.add_child(scene)

class Probe extends "res://scripts/dev/production_driver.gd":
	const LOG := ItemTypesScript.ID_WOOD_LOG
	const DisplayText := preload("res://scripts/ui/player_text.gd")
	const TOTAL_PREFIX := "Other items stored in registered containers: "

	func _dispatch() -> void:
		await exercise()
		var total := (_report.checks as Dictionary).size()
		print("UF_STORED_CONTAINER_OVERVIEW passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if total == 6 and _all_checks_ok() else 1)

	func exercise() -> void:
		if not await _prepare_world("stored_container_overview"):
			return
		_controller.call("set_simulation_paused", true)
		var ledger: Object = _controller.call("colony_object")
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var overview := hud.find_child("SitesPanel", true, false) as Label
		if overview == null:
			return
		hud.call("refresh_now")
		_check("nothing without finished storage", not overview.text.contains(TOTAL_PREFIX)
			and not overview.text.contains("Food in storage:"))
		var resident: Node = _controller.call("_colonist_by_id", _colonist_id(0))
		var center: Vector2i = resident.call("world_tile")
		var ids: Array[String] = []
		var blueprint := ""
		for y in range(-4, 5):
			for x in range(-4, 5):
				var tile := center + Vector2i(x, y)
				if not bool(ledger.call("can_place", "wood_storage", tile).get("ok", false)):
					continue
				if ids.size() < 2:
					var row: Dictionary = _controller.call("place_building", "wood_storage", tile)
					if row.get("ok", false) and ledger.call("is_complete", row.id):
						ids.append(str(row.id))
				elif blueprint.is_empty():
					var row: Dictionary = ledger.call("place_blueprint", "wood_storage", tile)
					if row.get("ok", false):
						blueprint = str(row.id)
			if not blueprint.is_empty():
				break
		_check("two finished containers and one unfinished blueprint", ids.size() == 2
			and not blueprint.is_empty() and not ledger.call("is_complete", blueprint))
		if ids.size() != 2 or blueprint.is_empty():
			return
		ledger.call("add_storage", ids[0], LOG, 2)
		ledger.call("add_storage", ids[1], LOG, 3)
		var ground: Dictionary = {}
		# Ground storage requires a resident chunk, not just a walkable cell.
		# Retry around the resident as neighboring chunks finish loading.
		for attempt in 90:
			for delta: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
				ground = _controller.call("debug_add_ground_items", center + delta, LOG, 4)
				if ground.get("ok", false):
					break
			if ground.get("ok", false):
				break
			await _wait_frames(1)
		var resident_id := _colonist_id(0)
		var previous: int = int(ledger.call("cargo_of", resident_id).get("count", 0))
		if previous > 0:
			ledger.call("remove_cargo", resident_id, previous)
		var held: Dictionary = ledger.call("add_cargo", resident_id, LOG, 1)
		_check("all distinct sources exist", ledger.call("storage_total", ids[0], LOG) == 2
			and ledger.call("storage_total", ids[1], LOG) == 3 and ground.get("ok", false)
			and held.get("ok", false) and int(ledger.call("cargo_of", resident_id).get("count", 0)) == 1,
			"ground=%s cargo=%s" % [str(ground), str(held)])
		hud.call("refresh_now")
		var item := DisplayText.item_name(LOG)
		_check("one exact aggregate line excludes ground, cargo, and unfinished structures",
			overview.text.split("\n").count(TOTAL_PREFIX + "5 " + item) == 1)
		_check("each container keeps its own non-aggregated stock line",
			overview.text.split("\n").has("2 " + item) and overview.text.split("\n").has("3 " + item))
		_check("kitchen food and true empty food amounts remain visible",
			overview.text.contains("Food in storage: 0 meals   0 berries"))
