extends SceneTree

const HudLayer := preload("res://scripts/ui/player_hud.gd")

class WitnessController:
	extends RefCounted
	var reports: int = 0
	var time_reads: int = 0
	var selection: String = "A"

	func selected_colonist_id() -> String:
		return selection

	func work_report() -> Array:
		reports += 1
		return [{"id": selection, "index": 0, "state": "idle"}]

	func is_simulation_paused() -> bool:
		time_reads += 1
		return false

	func player_simulation_speed() -> float:
		return 1.0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_name() != "Windows":
		quit(2)
		return
	var hud := HudLayer.new()
	root.add_child(hud)
	var controller := WitnessController.new()
	hud.set("_controller", controller)
	hud.call("_refresh_management_controls")
	var first: int = controller.reports
	var strip: Control = hud.get("_colonist_strip_panel") as Control
	var initially_visible: bool = strip.visible
	hud.set("_help_open", true)
	hud.call("_refresh_management_controls")
	hud.set("_help_open", false)
	hud.set("_roster_open", true)
	hud.call("_refresh_management_controls")
	var hidden: int = controller.reports - first
	var actually_hidden: bool = not strip.visible
	controller.selection = "B"
	hud.set("_roster_open", false)
	hud.call("_refresh_management_controls")
	var reopened: int = controller.reports - first - hidden
	var buttons: Dictionary = hud.get("_colonist_strip_buttons")
	var gets_selection: bool = strip.visible and buttons.has("B") and not buttons.has("A") and controller.selection == "B"
	var times: int = controller.time_reads
	print("UF_HIDDEN_STRIP first=%d hidden=%d reopened=%d time_reads=%d visibility=%d selected=%d" % [first, hidden, reopened, times, int(initially_visible and actually_hidden), int(gets_selection)])
	hud.set("_controller", null)
	quit(0 if first == 1 and hidden == 0 and reopened == 1 and times == 4 and initially_visible and actually_hidden and gets_selection else 1)
