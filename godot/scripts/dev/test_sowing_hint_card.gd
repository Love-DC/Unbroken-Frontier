extends SceneTree

## Isolated card rendering; no world/save, planting command, or resource mutation.
const HUD := preload("res://scripts/ui/player_hud.gd")
const Food := preload("res://scripts/world/food_config.gd")
const HINT_ZH := "播种：右键合适地块（消耗 1 个浆果）"

class CardFixture extends RefCounted:
	var ids: Array[String] = ["A"]
	var cargo: Array[Dictionary] = []

	func selected_colonist_id() -> String:
		return ids[0] if not ids.is_empty() else ""

	func selected_colonist_ids() -> Array[String]:
		return ids.duplicate()

	func work_report() -> Array[Dictionary]:
		return [{"id": "A"}, {"id": "B"}]

	func cargo_report() -> Array[Dictionary]:
		return cargo

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	TranslationServer.set_locale("zh_CN")
	var card := HUD.new()
	var view := CardFixture.new()
	card.set("_controller", view)
	var checks: Array[bool] = []

	view.cargo.assign([{"colonist_id": "A", "item_type_id": Food.FOOD_ITEM_ID, "count": 1}])
	checks.append(str(card.call("_colonist_text")).contains(HINT_ZH))
	view.ids.assign(["A", "B"])
	checks.append(not str(card.call("_colonist_text")).contains(HINT_ZH))
	view.ids.assign(["B"])
	checks.append(not str(card.call("_colonist_text")).contains(HINT_ZH))
	view.cargo.assign([{"colonist_id": "B", "item_type_id": "material.wood", "count": 1}])
	checks.append(not str(card.call("_colonist_text")).contains(HINT_ZH))

	card.free()
	var passed: int = checks.count(true)
	print("UF_SOWING_HINT_CARD passed=%d total=%d" % [passed, checks.size()])
	quit(0 if passed == 4 else 1)
