extends SceneTree

## godot --headless --path godot --script res://scripts/world/test_world_rebind_views.gd
const World = preload("res://scripts/world/chunk_streamer.gd")
const View = preload("res://scripts/world/chunk_view.gd")
const Ore = preload("res://scripts/world/ore_view.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Grid = preload("res://scripts/world/chunk_coords.gd")
const STAY := Vector2i(12, 12)
const LEAVE := Vector2i(-2, 12)

var checks := 0
var failures := 0


class Slot:
	extends RefCounted
	var chunks := {}
	var outgoing_view: Object
	var staged_before_reset := true
	var stages := 0
	var refuse_stage := false

	func save_modified_chunk(data: Object) -> bool:
		stages += 1
		if refuse_stage:
			return false
		if outgoing_view != null and outgoing_view.rendered_atlas(STAY) != 2:
			staged_before_reset = false
		chunks[data.key] = data
		return true

	func has_modified_chunk(key: String) -> bool:
		return chunks.has(key)

	func load_modified_chunk(key: String) -> Object:
		return chunks[key]


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _drain(world: Object) -> void:
	world._tile_ops_last_frame = 0
	world._applied_this_frame = 0
	world._drain_one_op()


func _chunk(tile: Vector2i, terrain: int) -> Object:
	var data := Data.new(Grid.world_to_chunk(tile))
	data.tiles.fill(terrain)
	data.set_surface_ore(Grid.world_to_local_tile(tile), 1, 3)
	data.modified = true
	return data


func _init() -> void:
	_run()
	_test_discard_does_not_write_old_slot()
	print("World rebind views: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 and checks == 20 else 1)


func _run() -> void:
	var world := World.new()
	var view := View.new()
	view.painted_ground = true
	view._ready()
	var ore := Ore.new()
	ore._build_tileset()
	var memory := Memory.new()
	var blank := memory.serialize()
	view.set_fog_state(memory)
	ore.set_fog_state(memory)
	world.set_view(view)
	world.set_ore_view(ore)
	var first := _chunk(STAY, 2)
	var leaving := _chunk(LEAVE, 3)
	memory.mark_visible(STAY, 2)
	memory.mark_visible(LEAVE, 3)
	var observed := memory.serialize()
	for data in [first, leaving]:
		world._queue_apply(data.key, data.coord, data)
		_drain(world)
	view._paint._flush()
	var old_sprite: Sprite2D = view._paint._pages[leaving.coord].sprite
	check(view.rendered_atlas(STAY) == 2 and view.rendered_atlas(LEAVE) == 3, "Initial terrain")
	check(ore.rendered_ore_atlas(STAY) == 1 and ore.rendered_ore_atlas(LEAVE) == 1, "Initial ore")
	var previous := Slot.new()
	previous.outgoing_view = view
	world.set_disk_provider(previous)
	check(view.rendered_atlas(STAY) == 2 and old_sprite.visible, "Initial provider is not a switch")

	world._queue_erase(leaving.key)
	check(not world.has_active_chunk_at(LEAVE) and view.rendered_atlas(LEAVE) == 3,
			"Ordinary erase keeps its rendering until drained")
	# Leave one deferred page update queued across the switch.
	view._paint.write(STAY, 4)
	var target := Slot.new()
	var next := _chunk(STAY, 4)
	next.modified = false
	target.chunks[next.key] = next
	var staged := world.stage_modified_chunks()
	var report := world.rebind_disk_provider(target)
	check(staged.staged == 2 and previous.stages == 2 and previous.staged_before_reset,
			"Old dirty chunks handed off before clearing visuals")
	check(report.dropped_ops == 1 and report.restored_from_session == 1, "Dropped pending erase")
	check(memory.serialize() == observed, "Session reset does not rewrite fog memory")
	check(view.rendered_atlas(STAY) == -1 and view.rendered_atlas(LEAVE) == -1,
			"No outgoing terrain before first target repaint")
	check(ore.rendered_ore_atlas(STAY) == -1 and ore.rendered_ore_atlas(LEAVE) == -1,
			"No outgoing ore before first target repaint")
	check(view._active_data.is_empty() and ore._active_data.is_empty() and ore._drawn.is_empty(),
			"No references to previous chunks in either layer")
	view._paint._flush()
	check(not old_sprite.visible and view._paint._pages.is_empty() and view._paint._dirty.is_empty(),
			"Pending flush cannot resurrect old painted pages")
	check(memory.deserialize(blank), "New unexplored world")
	_drain(world)
	check(world._ops.is_empty() and view.rendered_atlas(STAY) == View.UNEXPLORED_ROW,
			"Target repainted under target fog")
	check(view.rendered_atlas(LEAVE) == -1 and ore.rendered_ore_atlas(LEAVE) == -1,
			"Discarded erase leaves no ghost after all queued paints drain")
	memory.mark_visible(STAY, 4)
	view.refresh_tiles([STAY])
	check(view.rendered_atlas(STAY) == 4, "Only target data supplies new reveals")

	# A failed target save returns to the previous provider through this same API.
	world.rebind_disk_provider(previous)
	memory.mark_visible(STAY, 2)
	_drain(world)
	check(view.rendered_atlas(STAY) == 2 and ore.rendered_ore_atlas(STAY) == 1,
			"Rebinding previous provider restores its visuals")
	world._queue_erase(first.key)
	_drain(world)
	check(view.rendered_atlas(STAY) == -1 and ore.rendered_ore_atlas(STAY) == -1,
			"Normal in-session erase still works")
	check(world.get_tile_ops_stats().budget_exceeded == 0, "Queued repaints respect the budget")
	view.free()
	ore.free()
	world.free()

func _test_discard_does_not_write_old_slot() -> void:
	var world := World.new()
	var previous := Slot.new()
	previous.refuse_stage = true
	world.set_disk_provider(previous)
	var dirty := _chunk(STAY, 2)
	world._queue_apply(dirty.key, dirty.coord, dirty)
	_drain(world)
	var target := Slot.new()
	var next := _chunk(STAY, 4)
	next.modified = false
	target.chunks[next.key] = next
	world.rebind_disk_provider(target)
	check(previous.stages == 0 and previous.chunks.is_empty(),
		"Adoption without prior explicit persistence must not call the old provider")
	check(world.get_active_chunk(next.coord) == next,
		"Adoption restores only the target provider page")
	world.free()
