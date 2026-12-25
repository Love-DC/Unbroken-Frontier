class_name UndergroundLedger
extends RefCounted

## Authoritative discovered-only state. Exhausted cells remain occupied forever.
const Geology = preload("res://scripts/world/underground_geology.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ScanOreKinds = preload("res://scripts/world/surface_ore.gd")
const MAX_INDEX: int = 1000000
const DRILL_RADIUS: int = 6

var _deposits: Dictionary = {}
var _next: Dictionary = {}
var _occupied: Dictionary = {}

func count() -> int:
	return _deposits.size()

func next_index(scanner_id: String) -> int:
	return int(_next.get(scanner_id, 0))

func deposits() -> Array:
	var ids: Array = _deposits.keys()
	ids.sort()
	var rows: Array = []
	for id in ids:
		rows.append((_deposits[id] as Dictionary).duplicate(true))
	return rows

func discover(seed: int, scanner_id: String, origin: Vector2i, bounds: Object = null,
		ore_filter: int = ScanOreKinds.ORE_NONE) -> Dictionary:
	var index: int = next_index(scanner_id)
	if not _valid_scanner_id(scanner_id) or index >= MAX_INDEX \
			or ore_filter not in [ScanOreKinds.ORE_NONE, ScanOreKinds.ORE_IRON, ScanOreKinds.ORE_COPPER]:
		return {}
	for attempt in range(Geology.MAX_ATTEMPTS):
		var row: Dictionary = Geology.candidate(seed, scanner_id, index, origin, attempt)
		if row.is_empty():
			continue
		# The same attempts, radius, deposit identities and geology apply
		# regardless of preference. Rejected alternatives are not discoveries.
		if ore_filter != ScanOreKinds.ORE_NONE and int(row["ore_id"]) != ore_filter:
			continue
		var collision: bool = false
		for cell in row["cells"]:
			var tile := Vector2i(int(cell["x"]), int(cell["y"]))
			if _occupied.has(tile) or (bounds != null and not bounds.call("contains_tile", tile)):
				collision = true
				break
		if collision:
			continue
		_insert(row)
		return row.duplicate(true)
	return {}

func _insert(row: Dictionary) -> void:
	var id: String = str(row["id"])
	_deposits[id] = row
	for cell in row["cells"]:
		_occupied[Vector2i(int(cell["x"]), int(cell["y"]))] = id
	var scanner: String = str(row["scanner_id"])
	_next[scanner] = maxi(next_index(scanner), int(row["index"]) + 1)

## Exact per-cell observation of already discovered ore, including spent cells.
## This uses the recorded spatial index and never generates undiscovered geology.
func discovered_cell_at(tile: Vector2i) -> Dictionary:
	if not _occupied.has(tile):
		return {}
	var row: Dictionary = _deposits[_occupied[tile]]
	for cell: Dictionary in row["cells"]:
		if int(cell["x"]) == tile.x and int(cell["y"]) == tile.y:
			return {"ore_id": int(row["ore_id"]), "remaining": int(cell["remaining"])}
	return {}


## Only discovered cells can be selected. Stable y/x tie-breaking.
func nearest(origin: Vector2i, radius: int = DRILL_RADIUS) -> Dictionary:
	var best: Dictionary = {}
	var best_distance: int = radius * radius + 1
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var distance: int = x * x + y * y
			if distance >= best_distance:
				continue
			var tile: Vector2i = origin + Vector2i(x, y)
			if not _occupied.has(tile):
				continue
			var id: String = str(_occupied[tile])
			var row: Dictionary = _deposits[id]
			for cell in row["cells"]:
				if int(cell["x"]) == tile.x and int(cell["y"]) == tile.y and int(cell["remaining"]) > 0:
					best = {"id": id, "tile": tile, "ore_id": int(row["ore_id"]), "remaining": int(cell["remaining"])}
					best_distance = distance
					break
	return best

## Called synchronously on the main thread after device/operator/power checks.
## The output callback must either write exactly one item and return true, or
## return false without changing ground state. No await or re-entrant ledger calls.
func extract_one(origin: Vector2i, write_output: Callable) -> Dictionary:
	var target: Dictionary = nearest(origin)
	if target.is_empty() or not write_output.is_valid():
		return {}
	var tile: Vector2i = target["tile"]
	var row: Dictionary = _deposits[target["id"]]
	var item_id: String = ItemTypesScript.ore_item_id(int(row["ore_id"]))
	for cell in row["cells"]:
		if int(cell["x"]) != tile.x or int(cell["y"]) != tile.y:
			continue
		if int(cell["remaining"]) <= 0:
			return {}
		if not bool(write_output.call(item_id, 1)):
			return {}
		cell["remaining"] = int(cell["remaining"]) - 1
		target["remaining"] = cell["remaining"]
		target["item_id"] = item_id
		return target
	return {}

func serialize() -> Dictionary:
	return {"deposits": deposits(), "next": _next.duplicate()}

## Decode to a separate ledger first; a bad save never changes live discoveries.
func deserialize(payload: Variant) -> bool:
	if not (payload is Dictionary) or not (payload.get("deposits") is Array) or not (payload.get("next") is Dictionary):
		return false
	var decoded := UndergroundLedger.new()
	var sequences: Dictionary = {}
	for raw in payload["deposits"]:
		if not (raw is Dictionary):
			return false
		var row: Dictionary = raw.duplicate(true)
		var id: Variant = row.get("id")
		var scanner: Variant = row.get("scanner_id")
		var index: Variant = row.get("index")
		var seed: Variant = row.get("seed")
		var ore: Variant = row.get("ore_id")
		if not (id is String) or not (scanner is String) or not _valid_scanner_id(scanner):
			return false
		if not _integer(index, 0, MAX_INDEX - 1) or not _integer(seed, -2147483648, 2147483647):
			return false
		if not _integer(row.get("version"), Geology.VERSION, Geology.VERSION) or not _integer(ore, 1, 2):
			return false
		if id != Geology.deposit_id(int(seed), scanner, int(index)) or decoded._deposits.has(id):
			return false
		if not (row.get("cells") is Array) or row["cells"].size() != 4:
			return false
		# JSON numbers arrive as floats. Restore the integer representation
		# only after validating integrality and range, never truncate bad saves.
		for field in ["index", "seed", "version", "ore_id"]:
			row[field] = int(row[field])
		var cells_seen: Dictionary = {}
		for cell in row["cells"]:
			if not (cell is Dictionary):
				return false
			if not _integer(cell.get("x"), Geology.COORD_MIN, Geology.COORD_MAX) or not _integer(cell.get("y"), Geology.COORD_MIN, Geology.COORD_MAX):
				return false
			if not _integer(cell.get("initial"), Geology.CELL_RESERVE, Geology.CELL_RESERVE) or not _integer(cell.get("remaining"), 0, Geology.CELL_RESERVE):
				return false
			for field in ["x", "y", "initial", "remaining"]:
				cell[field] = int(cell[field])
			var tile := Vector2i(int(cell["x"]), int(cell["y"]))
			if cells_seen.has(tile) or decoded._occupied.has(tile):
				return false
			cells_seen[tile] = true
		if not sequences.has(scanner):
			sequences[scanner] = {}
		var indices: Dictionary = sequences[scanner]
		if indices.has(int(index)):
			return false
		indices[int(index)] = true
		decoded._insert(row)
	var next: Dictionary = payload["next"]
	if next.size() != decoded._next.size():
		return false
	for scanner in decoded._next:
		var n: int = decoded.next_index(scanner)
		if not _integer(next.get(scanner), n, n) or (sequences[scanner] as Dictionary).size() != n:
			return false
	_deposits = decoded._deposits
	_next = decoded._next
	_occupied = decoded._occupied
	return true

static func _valid_scanner_id(value: String) -> bool:
	if not value.begins_with("building:"):
		return false
	var suffix: String = value.trim_prefix("building:")
	return suffix.is_valid_int() and int(suffix) > 0 and str(int(suffix)) == suffix

static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	if not (value is int or value is float):
		return false
	var n: float = float(value)
	return is_finite(n) and n == floor(n) and n >= minimum and n <= maximum
