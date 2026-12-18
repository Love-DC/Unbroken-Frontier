extends SceneTree

const View := preload("res://scripts/world/item_view.gd")
const Fog := preload("res://scripts/world/exploration_state.gd")

class Stacks:
	extends RefCounted
	var rows: Array = []
	var seen_limit := 0

	func active_ground_stacks(limit: int, accept: Callable) -> Array:
		seen_limit = limit
		var out: Array = []
		for row: Dictionary in rows:
			if accept.call(row.tile, row.item_type_id):
				out.append(row)
				if out.size() == limit:
					break
		return out

func _initialize() -> void:
	run.call_deferred()

func row(tile: Vector2i, id: String, count: int) -> Dictionary:
	return {"tile": tile, "item_type_id": id, "count": count}

func run() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		quit(2)
		return
	var view := View.new()
	root.add_child(view)
	var source := Stacks.new()
	var state := Fog.new()
	var a := Vector2i(4, -1)
	var b := Vector2i(-1, 0)
	state.mark_visible(a, 0)
	state.mark_visible(b, 0)
	var first := row(a, "wood.log", 2)
	var extra := row(a, "wood.log", 3)
	var middle := row(a, "wood.plank", 1)
	var last := row(b, "food.berry", 4)
	var hidden := row(Vector2i(0, 0), "wood.log", 999)
	var ore := row(a, "ore.iron", 999)
	view.set_streamer(source)
	view.set_fog_state(state)
	source.rows = [ore, first, extra, middle, last, hidden]
	var regular: Array = view.call("_visible_stacks")
	var exact := [row(a, "wood.log", 5), middle, last]
	source.rows = [last, middle, hidden, first, ore, extra]
	var original := source.rows.duplicate(true)
	var injected: Array = view.call("_visible_stacks")
	var valid := regular == exact and injected == exact and source.rows == original and first.count == 2 and source.seen_limit == 2048
	print("UF_ITEM_VIEW_ORDER stable=%d injected=%d groups=%d cap=%d" % [int(regular == exact), int(injected == exact), regular.size(), source.seen_limit])
	quit(0 if valid else 1)
