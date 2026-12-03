class_name SurfaceOre
extends RefCounted

## MVP-02B surface ore: pure, absolute-coordinate deterministic generation plus
## the shared resource IDs / ranges used by ChunkData and ExplorationState.
##
## Ore is an overlay. It never touches ChunkData.tiles (terrain IDs) and never
## reuses the terrain atlas indices. Generation depends only on the world seed,
## the absolute world tile and the surface-resource generator version, so chunk
## load order, thread scheduling and neighbouring chunks cannot change it.
##
## No global RNG is used: every cell is one pure function of its own coordinate.

const ORE_NONE: int = 0
const ORE_IRON: int = 1
const ORE_COPPER: int = 2

const MAX_REMAINING: int = 255
## Default initial amount for one generated ore cell (product default).
const CELL_REMAINING: int = 3

## Version of the *surface resource* algorithm. Kept separate from the terrain
## generator version on purpose: adding ore must not invalidate terrain.
const GENERATOR_VERSION: int = 1

## Noise seed offsets: different from the terrain seed and from each other.
const ORE_SEED_IRON: int = 91001
const ORE_SEED_COPPER: int = 92717
## Low frequency = broad geological bands, not per-tile salt and pepper.
const ORE_FREQUENCY: float = 0.055
const IRON_THRESHOLD: float = 0.58
const COPPER_THRESHOLD: float = 0.62

## Initial region (product default, adjustable in one place).
const INITIAL_CENTER := Vector2i(0, 0)
const INITIAL_RADIUS: int = 16

## Deterministic anchor candidates for the guaranteed starter ore. They are
## tried in order; the first one that is not ocean is used. No randomness.
const IRON_ANCHORS: Array[Vector2i] = [
	Vector2i(2, 3), Vector2i(4, 2), Vector2i(1, 5), Vector2i(6, 4),
	Vector2i(-2, 6), Vector2i(8, 1), Vector2i(3, 9), Vector2i(11, 6),
]
const COPPER_ANCHORS: Array[Vector2i] = [
	Vector2i(-3, 2), Vector2i(-5, 4), Vector2i(-2, 5), Vector2i(-6, 1),
	Vector2i(-4, 8), Vector2i(-9, 3), Vector2i(-7, 11), Vector2i(-12, 5),
]


static func is_valid_id(id: int) -> bool:
	return id >= ORE_NONE and id <= ORE_COPPER


static func is_valid_amount(amount: int) -> bool:
	return amount >= 0 and amount <= MAX_REMAINING


static func name_for(id: int) -> String:
	match id:
		ORE_IRON:
			return "iron"
		ORE_COPPER:
			return "copper"
	return "none"


static func _new_noise(seed_value: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = ORE_FREQUENCY
	return noise


## One cell from the two band noises. Iron wins only when it is both above its
## own threshold and at least as strong as copper, so the result is a total
## order that cannot depend on evaluation order.
static func ore_from_noise_values(iron_value: float, copper_value: float) -> int:
	if iron_value > IRON_THRESHOLD and iron_value >= copper_value:
		return ORE_IRON
	if copper_value > COPPER_THRESHOLD:
		return ORE_COPPER
	return ORE_NONE


## Fills the four resource channels of `data` from absolute coordinates.
## `guarantees` maps world tile -> ore id for the starter-region anchors and is
## computed by ChunkGenerator (which owns terrain sampling).
static func fill_chunk(data: Object, seed: int, guarantees: Dictionary) -> void:
	if data == null:
		return
	var size: int = 32
	var origin: Vector2i = data.coord * size
	var iron := _new_noise(seed + ORE_SEED_IRON)
	var copper := _new_noise(seed + ORE_SEED_COPPER)
	# Packed arrays are copy-on-write: write into locals, then assign once.
	var ore_ids: PackedByteArray = data.surface_ore_ids
	var remaining: PackedByteArray = data.surface_ore_remaining
	for ly in size:
		for lx in size:
			var idx: int = ly * size + lx
			if int(data.tiles[idx]) == 0: # ocean never holds surface ore
				continue
			var wx: int = origin.x + lx
			var wy: int = origin.y + ly
			var world_tile := Vector2i(wx, wy)
			var ore_id: int = ORE_NONE
			if guarantees.has(world_tile):
				ore_id = int(guarantees[world_tile])
			else:
				ore_id = ore_from_noise_values(
					iron.get_noise_2d(float(wx), float(wy)),
					copper.get_noise_2d(float(wx), float(wy))
				)
			if ore_id == ORE_NONE:
				continue
			ore_ids[idx] = ore_id
			remaining[idx] = CELL_REMAINING
	data.surface_ore_ids = ore_ids
	data.surface_ore_remaining = remaining


## Single-cell reference used by tests and by the UI/tooltip path. Mirrors the
## chunk loop exactly: ocean yields nothing, guarantee anchors override noise.
static func ore_at_world(wx: int, wy: int, terrain_id: int, seed: int, guarantees: Dictionary) -> Dictionary:
	if terrain_id == 0:
		return {"id": ORE_NONE, "remaining": 0}
	var world_tile := Vector2i(wx, wy)
	if guarantees.has(world_tile):
		var forced: int = int(guarantees[world_tile])
		return {"id": forced, "remaining": CELL_REMAINING}
	var iron := _new_noise(seed + ORE_SEED_IRON)
	var copper := _new_noise(seed + ORE_SEED_COPPER)
	var ore_id: int = ore_from_noise_values(
		iron.get_noise_2d(float(wx), float(wy)),
		copper.get_noise_2d(float(wx), float(wy))
	)
	return {"id": ore_id, "remaining": CELL_REMAINING if ore_id != ORE_NONE else 0}


## --- shared validation ------------------------------------------------------
##
## Used by ChunkData (persisted chunk channels) and ExplorationState (five-field
## memory). Keeping one implementation means the two stores cannot drift on
## what a legal ore cell is.

## Returns "" when (ore_id, remaining) is legal, otherwise a diagnostic.
static func validate_vein(ore_id: int, remaining: int) -> String:
	if not is_valid_id(ore_id):
		return "surface ore id out of range: %d" % ore_id
	if not is_valid_amount(remaining):
		return "surface ore remaining out of range: %d" % remaining
	if ore_id == ORE_NONE and remaining != 0:
		return "empty surface ore cell has remaining=%d" % remaining
	if ore_id != ORE_NONE and remaining == 0:
		return "surface ore id=%d has zero remaining" % ore_id
	return ""


static func validate_ground(ground_id: int, count: int) -> String:
	if not is_valid_id(ground_id):
		return "ground ore id out of range: %d" % ground_id
	if not is_valid_amount(count):
		return "ground ore count out of range: %d" % count
	if ground_id == ORE_NONE and count != 0:
		return "empty ground pile has count=%d" % count
	if ground_id != ORE_NONE and count == 0:
		return "ground pile id=%d has zero count" % ground_id
	return ""


## Cross-channel invariant for one cell: a pile next to a live vein must be the
## same species (only mining that cell produces ore there), and no cell mixes
## two species in this milestone.
static func validate_cell(ore_id: int, remaining: int, ground_id: int, count: int) -> String:
	var vein_error: String = validate_vein(ore_id, remaining)
	if vein_error != "":
		return vein_error
	var ground_error: String = validate_ground(ground_id, count)
	if ground_error != "":
		return ground_error
	if ore_id != ORE_NONE and ground_id != ORE_NONE and ore_id != ground_id:
		return "mixed ore species in one cell: vein=%d pile=%d" % [ore_id, ground_id]
	return ""
