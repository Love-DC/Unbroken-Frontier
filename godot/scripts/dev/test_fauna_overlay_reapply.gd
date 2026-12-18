extends SceneTree

const View := preload("res://scripts/world/fauna_view.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Fog := preload("res://scripts/world/exploration_state.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		quit(2)
		return
	var view := View.new()
	root.add_child(view)
	var fog := Fog.new()
	view.set_fog_state(fog)
	var left := Chunk.new(Vector2i(-1, 0))
	var right := Chunk.new(Vector2i.ZERO)
	var a := Vector2i(-1, 0)
	var b := Vector2i(0, 0)
	var memory := Fog.encode_fauna(1, true, true)
	fog.mark_visible(a, 0, null, -1, memory)
	fog.mark_visible(b, 0, null, -1, memory)
	fog.clear_visible()
	view.apply_chunk(left)
	view.apply_chunk(right)
	var initial := view.rendered_fauna_atlas(a) >= View.DIM_OFFSET and view.rendered_fauna_atlas(a) == view.rendered_fauna_atlas(b)
	var writes := view.erase_chunk(left)
	var adjacent := view.rendered_fauna_atlas(a) == -1 and view.rendered_fauna_atlas(b) >= View.DIM_OFFSET
	view.apply_chunk(left)
	var restored := view.rendered_fauna_atlas(a) >= View.DIM_OFFSET and view.rendered_fauna_atlas(a) == view.rendered_fauna_atlas(b)
	fog.mark_visible(a, 0)
	view.refresh_all()
	var refreshed := view.rendered_fauna_atlas(a) == -1 and view.rendered_fauna_atlas(b) >= View.DIM_OFFSET
	print("UF_FAUNA_OVERLAY_REAPPLY initial=%d writes=%d adjacent=%d restored=%d refreshed=%d" % [int(initial), writes, int(adjacent), int(restored), int(refreshed)])
	quit(0 if initial and writes == 1 and adjacent and restored and refreshed else 1)
