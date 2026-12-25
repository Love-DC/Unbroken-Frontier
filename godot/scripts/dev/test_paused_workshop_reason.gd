extends SceneTree
## Use an empty, isolated Linux Godot profile (uf-paused-workshop.*).
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Scene := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if DisplayServer.get_name() != "headless" or Guard.exact_home("uf-paused-workshop.") == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(900, 600)
	var world := Scene.instantiate()
	var original := world.get_node("ProductionDriver")
	world.remove_child(original)
	original.free()
	world.add_child(Probe.new())
	root.add_child(world)

class Probe extends "res://scripts/dev/production_driver.gd":
	const RAW := "the workshop order was paused"

	func _dispatch() -> void:
		await exercise()
		var count := (_report.checks as Dictionary).size()
		print("UF_PAUSED_WORKSHOP_HUD passed=%d total=%d" % [_passed_count(), count])
		get_tree().quit(0 if count == 9 and _all_checks_ok() else 1)

	func exercise() -> void:
		TranslationServer.set_locale("en")
		if not await _prepare_world("paused_workshop_reason"):
			return
		_controller.call("set_simulation_paused", true)
		var a := _colonist_id(0)
		var b := _colonist_id(1)
		var maker: Node = _controller.get_node("Colonists/Colonist0")
		var other: Node = _controller.get_node("Colonists/Colonist1")
		var ledger: Object = _controller.call("colony_object")
		var site := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
		if site.is_empty():
			return
		_set_priority(a, WorkSettingsScript.JOB_PRODUCTION, 1)
		var loaded: Dictionary = ledger.call("add_cargo", a, ItemTypesScript.ID_WOOD_LOG, 1)
		var saved_cargo: Dictionary = (ledger.call("cargo_of", a) as Dictionary).duplicate(true)
		var order: Dictionary = _controller.call("command_set_production", site, true, 1)
		_check("actual order and carried wood prepared", loaded.get("ok", false) and order.get("ok", false))

		_controller.call("select_colonist", 1)
		var at: Vector2i = other.call("world_tile")
		var moved: bool = _controller.call("command_selected_move", ExplorationScript.tile_center_world(_seed_tile_near(at)))
		_check("unrelated resident has actual manual move", moved and other.get("work_source") == "manual")
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		_controller.call("set_simulation_paused", true)
		_check("maker owns actual active wood production",
			_controller.call("debug_claim_owner", "produce:" + site) == a and maker.get("work_kind") == "produce")
		var stopped: Dictionary = _controller.call("command_set_production", site, false)
		var maker_row: Dictionary = _witness_row(a)
		_check("real order pause yields authoritative reason and keeps cargo",
			stopped.get("ok", false) and maker_row.get("reason", "") == RAW
			and ledger.call("cargo_of", a) == saved_cargo and not bool(maker.get("has_work_target")))
		var hud := _controller.get_node("HUD")
		var card := hud.find_child("ColonistCard", true, false) as Label
		if card == null:
			return
		_controller.call("select_colonist", 0)
		var messages := {
			"en": ["the workshop order is paused", RAW],
			"zh_CN": ["工作坊订单已暂停"],
			"zh_TW": ["工作坊訂單已暫停"],
			"fr": ["l'ordre de l'atelier est suspendu"],
		}
		for locale: String in messages:
			TranslationServer.set_locale(locale)
			hud.call("refresh_now")
			var hit := false
			for expected: String in messages[locale]:
				hit = hit or card.text.contains(expected)
			_check("actual resident HUD " + locale,
				card.is_visible_in_tree() and hit and (locale == "en" or not card.text.contains(RAW)), card.text)
		TranslationServer.set_locale("zh_CN")
		_controller.call("select_colonist", 1)
		hud.call("refresh_now")
		_check("unrelated manual resident keeps order and never shows the pause",
			other.get("work_source") == "manual" and bool(other.get("has_move_target"))
			and _witness_row(b).get("reason", "") != RAW
			and not card.text.contains(RAW) and not card.text.contains("工作坊订单已暂停"), card.text)

	func _witness_row(id: String) -> Dictionary:
		for row: Dictionary in _controller.call("work_report"):
			if row.get("id", "") == id:
				return row
		return {}
