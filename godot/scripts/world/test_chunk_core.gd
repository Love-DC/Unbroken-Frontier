extends SceneTree

const REPORT_PATH: String = "user://chunk_core_report.json"
const COORDS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, -1), Vector2i(17, -23)]

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")

var _report: Dictionary = {"seed": CoordsScript.SEED, "checks": {}, "ok": false}

func _initialize() -> void:
	_check_coord_math()
	_check_determinism()
	_check_boundaries()
	var all_ok: bool = true
	for key in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[key]):
			all_ok = false
	_report["ok"] = all_ok
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	print("[CHUNK_CORE_RESULT] ok=%s checks=%s" % [str(all_ok), str(_report["checks"])])
	print("[CHUNK_CORE_REPORT] " + REPORT_PATH)
	quit()

func _check(name: String, ok: bool) -> void:
	(_report["checks"] as Dictionary)[name] = ok
	print("[CHUNK_CHECK] %s=%s" % [name, str(ok)])

func _check_coord_math() -> void:
	_check("chunk_key_negative", CoordsScript.chunk_key(Vector2i(-1, -1)) == "-1,-1")
	_check("world_to_chunk_negative", CoordsScript.world_to_chunk(Vector2i(-33, -17)) == Vector2i(-2, -1))
	_check("world_to_chunk_zero", CoordsScript.world_to_chunk(Vector2i(31, 31)) == Vector2i(0, 0))
	_check("world_to_local_negative", CoordsScript.world_to_local_tile(Vector2i(-1, -1)) == Vector2i(31, 31))
	_check("chunk_origin", CoordsScript.chunk_to_world_origin(Vector2i(-1, -1)) == Vector2i(-32, -32))

func _check_determinism() -> void:
	var first_hash: String = ""
	for i in COORDS.size():
		var c: Vector2i = COORDS[i]
		var a: Object = GeneratorScript.generate(c, CoordsScript.SEED)
		var b: Object = GeneratorScript.generate(c, CoordsScript.SEED)
		var ok: bool = a.hash_tiles() == b.hash_tiles()
		if i == 0:
			first_hash = a.hash_tiles()
		_check("a2_hash_%d_%d" % [c.x, c.y], ok)
	for i in 1000:
		var c := Vector2i((i % 37) - 18, int(i / 37) - 13)
		GeneratorScript.generate(c, CoordsScript.SEED)
	var after: Object = GeneratorScript.generate(COORDS[0], CoordsScript.SEED)
	_check("a2_hash_after_1000", after.hash_tiles() == first_hash)

func _check_boundaries() -> void:
	var mismatch: int = 0
	for c in COORDS:
		var data: Object = GeneratorScript.generate(c, CoordsScript.SEED)
		var origin: Vector2i = CoordsScript.chunk_to_world_origin(c)
		var size: int = CoordsScript.CHUNK_SIZE
		for lx in size:
			var wx_top: int = origin.x + lx
			var top_ref: int = GeneratorScript.tile_id_at_world(wx_top, origin.y, CoordsScript.SEED)
			var bottom_ref: int = GeneratorScript.tile_id_at_world(wx_top, origin.y + size - 1, CoordsScript.SEED)
			if data.get_tile(Vector2i(lx, 0)) != top_ref:
				mismatch += 1
			if data.get_tile(Vector2i(lx, size - 1)) != bottom_ref:
				mismatch += 1
		for ly in size:
			var wy_left: int = origin.y + ly
			var left_ref: int = GeneratorScript.tile_id_at_world(origin.x, wy_left, CoordsScript.SEED)
			var right_ref: int = GeneratorScript.tile_id_at_world(origin.x + size - 1, wy_left, CoordsScript.SEED)
			if data.get_tile(Vector2i(0, ly)) != left_ref:
				mismatch += 1
			if data.get_tile(Vector2i(size - 1, ly)) != right_ref:
				mismatch += 1
	_check("a3_edge_mismatch_zero", mismatch == 0)
	(_report as Dictionary)["edge_mismatch"] = mismatch
