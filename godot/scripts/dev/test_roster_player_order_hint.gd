extends SceneTree

## Production work-roster rows with two controlled worker reports, no scheduling.
const HUD := preload("res://scripts/ui/player_hud.gd")
const WORK := preload("res://scripts/world/work_settings.gd")
const BADGE := "玩家指派"

class RosterFixture extends RefCounted:
	var work_settings := WORK.new()
	var state: String = "manual moving to work"
	var focused: String = ""

	func focus_work_roster_resident(id: String) -> bool:
		focused = id
		return true

	func colonist_ids() -> Array[String]:
		return ["A", "B"]

	func work_profile_report() -> Array[Dictionary]:
		return []

	func work_profile_name(_id: String) -> String:
		return ""

	func work_report() -> Array[Dictionary]:
		return [{"id": "A", "job": "sow" if state != "idle" else "", "state": state},
			{"id": "B", "job": "sow", "state": "working"}]

func _initialize() -> void:
	run.call_deferred()

func row_text(hud: Object, index: int) -> String:
	var rows: Array = hud.call("_roster_lines")
	for row_v in rows:
		var row: Dictionary = row_v
		if str(row.get("tag", "")) == "colonist:%d" % index:
			return str(row.get("text", ""))
	return ""

func run() -> void:
	TranslationServer.set_locale("zh_CN")
	var hud := HUD.new()
	var controller := RosterFixture.new()
	hud.set("_controller", controller)
	# B is selected in the roster; A still owns the actual player order.
	hud.set("_roster_selection", ["B"])
	var checks: Array[bool] = []
	checks.append(row_text(hud, 0).contains(BADGE))
	var second := row_text(hud, 1)
	checks.append(not second.is_empty() and not second.contains(BADGE))
	controller.state = "manual working"
	checks.append(row_text(hud, 0).contains(BADGE))
	controller.state = "idle"
	var first := row_text(hud, 0)
	checks.append(not first.is_empty() and not first.contains(BADGE))
	checks.append(bool(hud.call("_focus_work_roster_row", 0)) and controller.focused == "A")
	checks.append(hud.get("_roster_selection") == ["B"])
	checks.append(not bool(hud.call("_focus_work_roster_row", 2)) and controller.focused == "A")
	hud.free()
	var passed: int = checks.count(true)
	print("UF_ROSTER_PLAYER_ORDER passed=%d total=%d" % [passed, checks.size()])
	quit(0 if passed == 7 else 1)
