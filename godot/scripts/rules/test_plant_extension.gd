extends SceneTree

## godot --headless --path godot --script res://scripts/rules/test_plant_extension.gd
const Content := preload("res://scripts/rules/active_content.gd")
const Plants := preload("res://scripts/rules/plant_extension.gd")
const Types := preload("res://scripts/world/plant_types.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const View := preload("res://scripts/world/plant_view.gd")
const Exploration := preload("res://scripts/world/exploration_state.gd")
const Data := preload("res://scripts/world/chunk_data.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Job := preload("res://scripts/world/chunk_job.gd")
const Streamer := preload("res://scripts/world/chunk_streamer.gd")
const FLAX := {"id": 15, "name": "Red flax", "color": "#d44d31", "weight": 0.25,
	"max_biomass": 32, "regrow_rate": 0.4}
const REED := {"id": 3, "name": "Reed", "color": "#e3c747", "weight": 0.1}

var checks := 0
var failures := 0


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var entries: Array = JSON.parse_string(JSON.stringify([FLAX, REED]))
	_check(Plants.validate(entries).is_empty(), "JSON numbers and optional tuning")
	_check(not Plants.validate([FLAX, entries[0]]).is_empty(), "conflicting integer and float ids")
	for patch in [{"id": 2}, {"id": 17}, {"id": 3.5}, {"id": "3"}, {"name": " "},
			{"color": "#f0f"}, {"color": "#xxxxxx"}, {"weight": 0}, {"weight": NAN},
			{"max_biomass": 101}, {"regrow_rate": INF}, {"script": "extra.gd"}]:
		_check(not Plants.validate([REED.merged(patch, true)]).is_empty(), str(patch))

	var view := View.new()
	view.painted_plants = true
	root.add_child(view)
	var base: Object = Generator.generate(Vector2i.ZERO)
	Content.swap({"plants": entries})
	_check(Types.name_for(15) == "Red flax" and Types.color_for(15) == Color.html("#d44d31"),
		"visible name and tint")
	_check(not Types.is_valid(4) and Types.max_biomass(3) == 24.0, "sparse ids and default tuning")
	var chunk: Object = Generator.generate(Vector2i.ZERO)
	var index: int = chunk.plant_type.find(15)
	_check(index >= 0 and chunk.plant_type.has(3) and chunk.plant_type.has(Types.BERRY_BUSH)
		and chunk.plant_type.has(Types.WILD), "real generator keeps both built-ins and both new species")
	var job := Job.new()
	var stream := Streamer.new()
	_check(stream.debug_ecology_origin(Vector2i.ZERO).plant_type == chunk.plant_type,
		"historical baseline uses the active species")
	Content.swap({"plants": [REED, FLAX]})
	_check(Generator.generate(Vector2i.ZERO).plant_type == chunk.plant_type, "stable across module order")
	if index >= 0:
		_harvest_and_restore(view, chunk, index)
	Content.swap({})
	stream.rebind_disk_provider(null)
	_check(stream.debug_ecology_origin(Vector2i.ZERO).plant_type == base.plant_type,
		"slot switch invalidates the historical species cache")
	stream.free()
	job.run(Vector2i.ZERO, Coords.SEED, 1)
	_check(job.results[1].plant_type == chunk.plant_type, "pending job keeps its original world")
	_check(Generator.generate(Vector2i.ZERO).plant_type == base.plant_type, "base restored")
	view.free()
	print("Plant extensions: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func _harvest_and_restore(view: Object, chunk: Object, index: int) -> void:
	@warning_ignore("integer_division")
	var tile := Vector2i(index % Coords.CHUNK_SIZE, index / Coords.CHUNK_SIZE)
	var fog := Exploration.new()
	fog.mark_visible(tile, chunk.get_tile(tile), null, Exploration.encode_plant(15, true, false))
	view.set_fog_state(fog)
	view.apply_chunk(chunk)
	_check(view.plant_kind(view.rendered_plant_atlas(tile)) == "plant_15_mature", "live atlas")
	fog.clear_visible()
	var commit := func(at: Vector2i, count: int, item: String) -> Dictionary:
		return chunk.add_ground_items(at, item, count)
	var cut := Ecology.harvest(chunk, tile, 100.0, 1.0, commit)
	_check(cut.ok and cut.items_committed and cut.item_count > 0
		and chunk.get_ground_item_count(tile, "plant.material") == cut.item_count, "harvested ground stack")
	view.refresh_tile(tile)
	_check(view.plant_kind(view.rendered_plant_atlas(tile)) == "dim_plant_15_mature", "memory stays mature")
	var memory: Dictionary = JSON.parse_string(JSON.stringify(fog.serialize()))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(chunk.serialize()))
	var restored := Data.new()
	_check(restored.deserialize(saved) and restored.get_plant_type(tile) == 15, "sparse id save round trip")
	_check(Ecology.catch_up_cell(restored, index, 11.0)
		and is_equal_approx(restored.get_plant_biomass(tile), 4.0), "custom regrowth after reload")
	_check(Exploration.new().deserialize(memory), "memory round trip")
	Content.swap({})
	_check(not Data.new().deserialize(saved), "reject unloaded species in chunk")
	_check(not Exploration.new().deserialize(memory), "reject unloaded species in memory")
