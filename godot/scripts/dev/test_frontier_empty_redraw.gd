extends SceneTree

const FrontierView := preload("res://scripts/world/frontier_threat_view.gd")
const ColonyData := preload("res://scripts/world/colony_state.gd")
const ThreatData := preload("res://scripts/world/frontier_threats.gd")

class WitnessController:
	extends RefCounted
	var colony: Object
	var draws: int = 0

	func colony_object() -> Object:
		return colony

	func tile_state(_tile: Vector2i) -> int:
		return 2

	func mark_draw() -> void:
		draws += 1

func _initialize() -> void:
	run.call_deferred()

func drawn_frame() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func run() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		quit(2)
		return
	var colony := ColonyData.new()
	var control := WitnessController.new()
	control.colony = colony
	var view := FrontierView.new()
	view.controller = control
	view.draw.connect(control.mark_draw)
	root.add_child(view)
	await drawn_frame()
	var count: int = control.draws
	for i in 3:
		view.refresh_threats(colony.has_living_monsters())
		await drawn_frame()
	var idle_draws: int = control.draws - count
	var monster: Dictionary = {"id": "corrupt:0,0", "rx": 0, "ry": 0, "x": 1, "y": 1, "hp": 48}
	var introduced: bool = colony.introduce_monster(monster)
	count = control.draws
	for i in 3:
		view.refresh_threats(colony.has_living_monsters())
		await drawn_frame()
	var live_draws: int = control.draws - count
	var rejected: Dictionary = colony.damage_monster("corrupt:0,0", 48, func(_tile: Vector2i, _radius: int) -> bool: return false)
	var failed_preserves: bool = rejected.is_empty() and colony.has_living_monsters()
	var lethal: Dictionary = colony.damage_monster("corrupt:0,0", 48, func(_tile: Vector2i, _radius: int) -> bool: return true)
	count = control.draws
	for i in 3:
		view.refresh_threats(colony.has_living_monsters())
		await drawn_frame()
	var clear_draws: int = control.draws - count
	var restored := ThreatData.new()
	var living_load: bool = restored.deserialize({"monsters": [monster], "damage": {}}, {}) and restored.has_living()
	var dead: Dictionary = monster.duplicate()
	dead["hp"] = 0
	var dead_load: bool = restored.deserialize({"monsters": [dead], "damage": {}}, {}) and not restored.has_living()
	print("UF_FRONTIER_EMPTY_REDRAW idle=%d living=%d clear=%d rejected=%d restore=%d" % [idle_draws, live_draws, clear_draws, int(failed_preserves), int(living_load and dead_load)])
	quit(0 if introduced and lethal.get("dead", false) and idle_draws == 0 and live_draws == 3 and clear_draws == 1 and failed_preserves and living_load and dead_load else 1)
