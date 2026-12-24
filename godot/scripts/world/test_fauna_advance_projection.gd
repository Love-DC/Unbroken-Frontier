extends SceneTree

const View := preload("res://scripts/world/fauna_view.gd")
const Terrain := preload("res://scripts/world/chunk_generator.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const A := Vector2i(5, 5)
const B := Vector2i(6, 5)
const C := Vector2i(7, 5)

class FogFixture extends RefCounted:
	var visible := {A: true, B: true}
	var remembered := {}
	func get_state(tile: Vector2i) -> int:
		return 2 if visible.has(tile) else (1 if remembered.has(tile) else 0)
	func get_remembered_fauna(tile: Vector2i) -> Dictionary:
		return remembered.get(tile, {})

var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func expect(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print("FAUNA_PROJECTION ", "PASS " if ok else "FAIL ", label)

func row(id: String, tile: Vector2i, male: bool, adult: bool = true) -> Dictionary:
	return {"id": id, "pos": [tile.x,tile.y], "species": Types.HERBIVORE,
		"sex": Types.SEX_MALE if male else Types.SEX_FEMALE,
		"age": Types.mature_age(Types.HERBIVORE) if adult else 0.0}

func kind(view: TileMapLayer, tile: Vector2i) -> String:
	return view.fauna_kind(view.rendered_fauna_atlas(tile))

func run() -> void:
	var view := View.new()
	root.add_child(view)
	var chunk := Terrain.generate(Vector2i.ZERO)
	var fog := FogFixture.new()
	view.set_fog_state(fog)
	view.apply_chunk(chunk)
	var empty: Dictionary[Vector2i, bool] = {}
	chunk.fauna_animals.assign([row("1", A, true), row("2", A, false)])
	view.refresh_advanced_herd(chunk, empty)
	expect(kind(view,A) == "male", "first cohort draws immediately; lowest stable ID wins overlap")

	var before := view.visible_herd_tiles(chunk)
	chunk.fauna_animals.assign([row("1", B, true), row("2", A, false)])
	view.refresh_advanced_herd(chunk, before)
	expect(kind(view,A) == "female" and kind(view,B) == "male", "move reveals other individual on source and draws destination")

	var ops := view.ops_since_start()
	before = view.visible_herd_tiles(chunk)
	chunk.fauna_animals.assign([row("3", B, true), row("2", A, false)])
	view.refresh_advanced_herd(chunk, before)
	expect(view.ops_since_start() == ops, "visually identical replacement does not rewrite atlas")

	before = view.visible_herd_tiles(chunk)
	chunk.fauna_animals.assign([row("3", B, true, false)])
	view.refresh_advanced_herd(chunk, before)
	expect(kind(view,A) == "none" and kind(view,B) == "young", "clear vacated or dead cell and draw young replacement")
	before = view.visible_herd_tiles(chunk)
	chunk.fauna_animals.assign([row("3", B, true)])
	view.refresh_advanced_herd(chunk, before)
	expect(kind(view,B) == "male", "maturation updates stationary tile")

	fog.visible.erase(B)
	fog.remembered[B] = {"known": true, "species": Types.HERBIVORE, "mature": true, "male": true}
	view.refresh_tiles([B])
	before = view.visible_herd_tiles(chunk)
	chunk.fauna_animals.assign([row("3", C, true)])
	view.refresh_advanced_herd(chunk, before)
	expect(kind(view,B) == "dim_male" and kind(view,C) == "none", "movement behind fog leaves memory and reveals no destination")
	fog.visible[C] = true
	view.refresh_tiles([C])
	expect(kind(view,C) == "male", "newly revealed tile reads current position")
	view.reset_view()
	view.refresh_advanced_herd(chunk, empty)
	expect(view.painted_cells() == 0, "late old-world advance cannot paint after reset")
	print("FAUNA_PROJECTION_RESULT ", checks-failures, "/", checks)
	quit(int(failures > 0))
