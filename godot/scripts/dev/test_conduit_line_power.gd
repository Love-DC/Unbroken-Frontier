extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
const Architect := preload("res://scripts/world/architect_mode.gd")
const Power := preload("res://scripts/world/power_grid.gd")
const Types := preload("res://scripts/world/building_types.gd")
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var colony := Colony.new()
	var architect := Architect.new()
	architect.set_colony(colony)
	colony.add_research_seconds("deep_drilling", 10000.0)
	var generator := colony.place_building(Types.TYPE_BASIC_GENERATOR, Vector2i.ZERO)
	var drill := colony.place_building(Types.TYPE_DEEP_DRILLER, Vector2i(7, 0))
	if generator.ok and drill.ok:
		var device := str(drill.id)
		var gap := Vector2i(4, 0)
		var hidden := {gap: true}
		architect.set_tile_visibility(func(tile: Vector2i) -> bool: return not hidden.has(tile))
		architect.choose_type(Types.TYPE_POWER_CONDUIT)
		var start := Vector2i(2, 0)
		var end := Vector2i(6, 0)
		if architect.begin_drag(start):
			architect.set_origin(end)
			var before := architect.preview()
			if before.cells.size() == 5 and before.allowed_cells.size() == 4 and not before.allowed_cells.has(gap) \
					and not Power.building_is_powered(Power.evaluate_colony(colony), device):
				passed += 1
			var split := architect.finish_drag(end)
			if split.placed == 4 and split.skipped == 1 \
					and not Power.building_is_powered(Power.evaluate_colony(colony), device):
				passed += 1
			hidden.clear()
			architect.begin_drag(start)
			var filled := architect.finish_drag(end)
			if filled.placed == 1 and filled.skipped == 4 \
					and Power.building_is_powered(Power.evaluate_colony(colony), device):
				passed += 1
			var size_before := colony.building_ids().size()
			architect.begin_drag(start)
			architect.set_origin(Vector2i(9999, 1))
			if architect.drag_cells().size() == Architect.MAX_WALL_LINE:
				architect.cancel_drag()
				architect.begin_drag(start)
				var replay := architect.finish_drag(end)
				if replay.placed == 0 and replay.skipped == 5 and colony.building_ids().size() == size_before:
					passed += 1
	print("UF_CONDUIT_LINE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)
