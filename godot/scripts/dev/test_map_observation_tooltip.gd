extends SceneTree

const Map := preload("res://scripts/ui/world_map_canvas.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")

class ReadModel extends RefCounted:
	var detail_reads := 0
	var mode := Memory.UNEXPLORED
	var count := 3
	var ore := 1
	var contaminated := true
	func get_state(_tile: Vector2i) -> int:
		return mode
	func get_remembered_plant(_tile: Vector2i) -> Dictionary:
		detail_reads += 1
		return {"corrupted": contaminated}
	func get_remembered_ore(_tile: Vector2i) -> Dictionary:
		detail_reads += 1
		return {"ore_id": ore, "ore_remaining": count}

var checks := 0
var failures := 0

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)

func _initialize() -> void:
	TranslationServer.set_locale("en")
	var control := Map.new()
	control.size = Vector2(320, 240)
	var model := ReadModel.new()
	control.bind_memory(model, Vector2i(-22, 7))
	var hover := control.map_rect().get_center()
	expect(control.get_tooltip(Vector2.ZERO).is_empty() and model.detail_reads == 0, "letterbox has no tooltip or reads")
	expect(control.get_tooltip(hover) == "Map: unexplored" and model.detail_reads == 0,
		"unknown must not query underlying ore or corruption even when hinted by read model")
	model.mode = Memory.VISIBLE
	var live := control.get_tooltip(hover)
	expect(live == "Map: currently visible\nCorrupted land\nIron vein",
		"two facts may share same cell and raw reserve is omitted")
	model.mode = Memory.EXPLORED
	expect(control.get_tooltip(hover) == "Map: last seen (not current)\nCorrupted land\nIron vein",
		"historical observations are marked no longer current")
	model.count = 0
	expect(control.get_tooltip(hover) == "Map: last seen (not current)\nCorrupted land",
		"depleted last-recorded ore does not present a mineable resource")
	model.contaminated = false
	model.ore = 2
	model.count = 1
	expect(control.get_tooltip(hover) == "Map: last seen (not current)\nCopper vein", "same observation contract for copper")
	TranslationServer.set_locale("zh_CN")
	expect("最后所见" in control.get_tooltip(hover) and "铜矿脉" in control.get_tooltip(hover), "zh_CN actual localized status and type")
	control.free()
	print("MAP-OBSERVATION-TOOLTIP %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
