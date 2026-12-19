extends SceneTree

const Seed := preload("res://scripts/world/chunk_coords.gd").SEED
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Bounds := preload("res://scripts/world/world_chunk_bounds.gd")
const Data := preload("res://scripts/world/chunk_data.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Plant := preload("res://scripts/world/plant_history_view.gd")
const TreeViewScript := preload("res://scripts/world/tree_history_view.gd")
const Stream := preload("res://scripts/world/chunk_streamer.gd")
const PlantEcology := preload("res://scripts/world/plant_ecology.gd")
const TreeEcology := preload("res://scripts/world/tree_ecology.gd")
const PlantTypes := preload("res://scripts/world/plant_types.gd")

var checks := 0
var failures := 0


class ArchiveProbe extends "res://scripts/world/chunk_data.gd":
	var archive_reads := 0

	func plant_history_events_in_time_order() -> Array[Dictionary]:
		archive_reads += 1
		return super()


class ProviderProbe extends RefCounted:
	var lookups: Array[String] = []
	var reads: Array[String] = []
	var page: Object

	func has_modified_chunk(key: String) -> bool:
		lookups.append(key)
		return page.key == key

	func load_modified_chunk(key: String) -> Object:
		reads.append(key)
		return page if page.key == key else null


func _initialize() -> void:
	run.call_deferred()


func expect(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func recipient(coord: Vector2i, y: int) -> Object:
	var target := Data.new(coord)
	target.set_tile(Vector2i(0, y), Generator.TERRAIN_FOREST)
	return target


## This finds a real generated external donor that germinates the single
## eligible inside forest cell; no donor species or maturity is injected.
func find_pair(trees: bool) -> Dictionary:
	for x in range(-1, -9, -1):
		for cy in range(-1, -5, -1):
			var coord := Vector2i(x, cy)
			var view: Object = TreeViewScript.new(Seed, false) if trees else Plant.new(Seed, false)
			var provider := Callable(view, "cell_at")
			var origin := Coords.chunk_to_world_origin(coord)
			for y in range(4, 28):
				var source_seen := false
				for dy in range(-1, 2):
					var donor: Dictionary = view.cell_at(origin + Vector2i(-1, y + dy), 20.0)
					source_seen = source_seen or (bool(donor.get("mature", false)) if trees
						else int(donor.get("species", 0)) != 0 and float(donor.get("biomass", 0.0)) >= PlantTypes.mature_biomass(int(donor.get("species", 0))))
				if not source_seen:
					continue
				for k in range(32):
					var target := recipient(coord, y)
					var time := 20.0 * float(k + 1)
					if trees:
						if TreeEcology.run_establishment_slice(target, k, time, Seed, provider).established != 1:
							continue
					else:
						if not PlantEcology.try_establish(target, Vector2i(0, y), k, time, Seed, provider).ok:
							continue
					return {"coord": coord, "y": y, "k": k, "time": time, "target": target}
	return {}


func run() -> void:
	var signatures: Array[String] = []
	for trees in [false, true]:
		var pair := find_pair(trees)
		expect(not pair.is_empty(), "found real generated outside " + ("tree" if trees else "plant") + " donor")
		if pair.is_empty():
			continue
		var coord: Vector2i = pair.coord
		var y: int = pair.y
		var time: float = pair.time
		var outside := Coords.chunk_to_world_origin(coord) + Vector2i(-1, y)
		var outside_coord := Coords.world_to_chunk(outside)
		var unbounded: Object = TreeViewScript.new(Seed, false) if trees else Plant.new(Seed, false)
		unbounded.add_chunk(recipient(coord, y))
		var legacy: Dictionary = unbounded.cell_at(outside, time)
		var sig := JSON.stringify([legacy, pair.target.serialize(), unbounded.snapshot(coord).serialize()]).sha256_text()
		signatures.append(sig)
		print("INFINITE_PROOF tree=", trees, " coord=", coord, " y=", y, " slice=", pair.k, " sha=", sig)
		if "--infinite-proof" in OS.get_cmdline_user_args():
			continue
		var finite: Bounds.Finite = Bounds.finite(coord, coord + Vector2i.ONE).bounds
		# Dynamic script constructor also lets the infinite-only mode run
		# against the exact old source for bytewise proof.
		var factory: Script = TreeViewScript if trees else Plant
		var view: Object = factory.new(Seed, false, finite)
		var target := recipient(coord, y)
		var outside_cell: Dictionary = view.cell_at(outside, time)
		expect(outside_cell.get("available") == false and outside_cell.get("reason") == "world_boundary"
			and view.get("_baseline_cache").is_empty(), "outside query is explicit and allocates no baseline")
		var source: Callable = Callable(view, "cell_at")
		if trees:
			source = Callable(view, "_dispersal_cell_at")
			var result := TreeEcology.run_establishment_slice(target, pair.k, time, Seed, source)
			expect(result.established == 0 and result.unresolved == 0 and result.candidates == 0,
				"known boundary supplies neither seed nor temporal uncertainty")
		else:
			var result := PlantEcology.try_establish(target, Vector2i(0, y), pair.k, time, Seed, source)
			expect(not result.ok and result.reason == "no mature source in range",
				"out-of-world plant cannot reseed an inside forest tile")
		view.add_chunk(target)
		view.begin_tick(1)
		view.advance_to(20.0, 1)
		expect(view.clock() == 20.0 and view.snapshot(coord) != null and view.get("_baseline_cache").is_empty(),
			"live replay advances at negative edge without exterior generation")
		var old_page := ArchiveProbe.new(outside_coord)
		view.add_chunk(old_page)
		expect(view.snapshot(outside_coord) == null and old_page.archive_reads == 0,
			"exterior shadow registration skipped before archive reads")
		var probe := ProviderProbe.new()
		probe.page = Generator.generate(outside_coord, Seed, {}, false)
		var stream := Stream.new()
		stream.rebind_disk_provider(probe, false, finite)
		var method := "_prepare_tree_history" if trees else "_prepare_ecology_history"
		var integrated: Object = stream.call(method, target) if trees else stream.call(method, target, 0.0)
		expect(integrated.cell_at(outside, time).get("reason") == "world_boundary" and probe.reads.is_empty()
			and not probe.lookups.has(Coords.chunk_key(outside_coord)), "streamer constructs finite live history without looking up exterior page")
		stream.rebind_disk_provider(probe, false)
		var reopened: Object = stream.call(method, target) if trees else stream.call(method, target, 0.0)
		expect(reopened.snapshot(outside_coord) != null and probe.reads.has(Coords.chunk_key(outside_coord)),
			"return to infinite recreates history and reads same external page")
		stream.free()
	print("Finite history: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
