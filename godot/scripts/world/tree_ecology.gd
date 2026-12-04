class_name TreeEcology
extends RefCounted

## Issue #34-A tree rules. Pure functions of (ChunkData, absolute world tile,
## world seed, world time): no global RNG, no per-tree Node, no load order.
##
## The module deliberately mirrors the shape of PlantEcology (generation,
## catch-up growth, prepare/commit work, corruption repair, sparse save record)
## but writes only its own four channels. Existing plant/ecology tests therefore
## keep their exact signatures and counts.

const TypesScript = preload("res://scripts/world/tree_types.gd")
const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")

const CHUNK_SIZE: int = 32
const CELL_COUNT: int = CHUNK_SIZE * CHUNK_SIZE


static func cell_index(local: Vector2i) -> int:
	if local.x < 0 or local.y < 0 or local.x >= CHUNK_SIZE or local.y >= CHUNK_SIZE:
		return -1
	return local.y * CHUNK_SIZE + local.x


static func clear_tree(data: Object, idx: int) -> bool:
	if idx < 0 or idx >= CELL_COUNT or int(data.tree_id[idx]) == TypesScript.TREE_NONE:
		return false
	data.tree_id[idx] = TypesScript.TREE_NONE
	data.tree_growth[idx] = 0
	data.tree_roots[idx] = 0
	data.tree_updated[idx] = 0.0
	return true


## --- deterministic baseline ------------------------------------------------

## Called by ChunkGenerator.generate() after the plant layer. Forest terrain is
## the only host; corrupted ground is skipped in the same pass, so a tree can
## never be generated on it regardless of generation order or reload timing.
static func fill_chunk(data: Object, seed: int) -> void:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var noise := FastNoiseLite.new()
	noise.seed = seed + TypesScript.SEED_TREE_DISTRIBUTION
	noise.frequency = TypesScript.TREE_FREQUENCY
	for ly in CHUNK_SIZE:
		for lx in CHUNK_SIZE:
			var idx: int = ly * CHUNK_SIZE + lx
			clear_tree(data, idx)
			if int(data.corruption[idx]) != 0:
				continue
			if int(data.tiles[idx]) != TypesScript.TERRAIN_FOREST:
				continue
			var wx: int = origin.x + lx
			var wy: int = origin.y + ly
			var patch: float = noise.get_noise_2d(float(wx), float(wy))
			if patch < -0.15:
				# Broad clearings keep forests patchy instead of salt-and-pepper.
				continue
			var density: float = TypesScript.TREE_DENSITY * (0.6 + 0.4 * (patch * 0.5 + 0.5))
			if TypesScript.roll(seed, wx, wy, TypesScript.TREE_SALT_DENSITY) >= density:
				continue
			data.tree_id[idx] = TypesScript.stable_id(seed, wx, wy)
			var variation: float = TypesScript.roll(seed, wx, wy, TypesScript.TREE_SALT_GROWTH)
			data.tree_growth[idx] = int(round(lerpf(float(TypesScript.GROWTH_MATURE),
				float(TypesScript.GROWTH_MAX), variation)))
			data.tree_roots[idx] = TypesScript.FLAG_ROOTS
			data.tree_updated[idx] = 0.0


## --- queries ---------------------------------------------------------------

static func tree_id_at(data: Object, idx: int) -> int:
	if idx < 0 or idx >= CELL_COUNT:
		return TypesScript.TREE_NONE
	return int(data.tree_id[idx])


static func growth_at(data: Object, idx: int) -> int:
	if idx < 0 or idx >= CELL_COUNT:
		return 0
	return int(data.tree_growth[idx])


static func is_mature(data: Object, idx: int) -> bool:
	return tree_id_at(data, idx) != TypesScript.TREE_NONE \
		and growth_at(data, idx) >= TypesScript.GROWTH_MATURE


static func count_trees(data: Object) -> int:
	var n: int = 0
	for idx in CELL_COUNT:
		if int(data.tree_id[idx]) != TypesScript.TREE_NONE:
			n += 1
	return n


## Stable signature of the tree layer. Identical for the same forest generated
## in any order, on any thread, after any number of unload/reload cycles.
static func signature(data: Object) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	# HashingContext.update() takes bytes, not PackedInt64Array. The decimal
	# string form is stable across platforms and keeps the id channel in the
	# signature (without it a newly established tree and a cleared cell could
	# hash the same as long as their growth bytes happened to match).
	ctx.update(str(data.tree_id).to_utf8_buffer())
	ctx.update(data.tree_growth)
	ctx.update(data.tree_roots)
	return ctx.finish().hex_encode()


## --- growth and seed establishment ----------------------------------------

## A living tree grows towards maturity; an EMPTY cell may only be colonised
## from a live mature tree in its immediate same-chunk neighbourhood. There is
## no stump state left after chopping, so a felled tree can never be "refreshed"
## by this function. Both operations are pure functions of the chunk's own
## channels plus world time and the world seed: no camera, load order or wall
## clock can change the outcome.
static func catch_up(data: Object, now: float, seed: int = CoordsScript.SEED) -> Dictionary:
	var grown: int = 0
	var established: int = 0
	var changed: bool = false
	if not is_finite(now) or now < 0.0:
		return {"grown": 0, "established": 0, "changed": false}

	# Snapshot the seed sources BEFORE any write in this pass. A seedling made
	# now must not immediately seed its neighbours in the same tick.
	var sources := PackedByteArray()
	sources.resize(CELL_COUNT)
	for idx in CELL_COUNT:
		if int(data.corruption[idx]) != 0:
			continue
		if int(data.tree_id[idx]) != TypesScript.TREE_NONE \
				and int(data.tree_growth[idx]) >= TypesScript.GROWTH_MATURE:
			sources[idx] = 1

	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var salt: int = TypesScript.establishment_salt(now)
	for idx in CELL_COUNT:
		var id: int = int(data.tree_id[idx])
		if id != TypesScript.TREE_NONE:
			# Corruption is hostile ground: the tree and every trace of its
			# roots/growth clock are removed in the same pass.
			if int(data.corruption[idx]) != 0:
				if clear_tree(data, idx):
					changed = true
				continue
			var growth: int = int(data.tree_growth[idx])
			if growth >= TypesScript.GROWTH_MAX:
				continue
			var elapsed: float = now - float(data.tree_updated[idx])
			if elapsed <= 0.0:
				continue
			var increment: int = int(floor(elapsed * TypesScript.GROWTH_PER_SECOND))
			if increment <= 0:
				continue
			data.tree_growth[idx] = mini(TypesScript.GROWTH_MAX, growth + increment)
			data.tree_updated[idx] = now
			grown += 1
			changed = true
			continue

		# Empty ground. No source, no forest or corrupted ground => nothing.
		if int(data.corruption[idx]) != 0:
			continue
		if int(data.tiles[idx]) != TypesScript.TERRAIN_FOREST:
			continue
		var lx: int = idx % CHUNK_SIZE
		var ly: int = int(idx / CHUNK_SIZE)
		var has_source: bool = false
		for dy in range(-TypesScript.SEED_SOURCE_RADIUS, TypesScript.SEED_SOURCE_RADIUS + 1):
			for dx in range(-TypesScript.SEED_SOURCE_RADIUS, TypesScript.SEED_SOURCE_RADIUS + 1):
				if dx == 0 and dy == 0:
					continue
				var nx: int = lx + dx
				var ny: int = ly + dy
				if nx < 0 or ny < 0 or nx >= CHUNK_SIZE or ny >= CHUNK_SIZE:
					continue
				if sources[ny * CHUNK_SIZE + nx] != 0:
					has_source = true
					break
			if has_source:
				break
		if not has_source:
			continue
		var wx: int = origin.x + lx
		var wy: int = origin.y + ly
		if TypesScript.roll(seed, wx, wy, salt) >= TypesScript.ESTABLISHMENT_CHANCE:
			continue
		data.tree_id[idx] = TypesScript.seedling_id(seed, wx, wy, now)
		data.tree_growth[idx] = TypesScript.GROWTH_SEEDLING
		data.tree_roots[idx] = TypesScript.FLAG_ROOTS
		data.tree_updated[idx] = now
		established += 1
		changed = true

	if changed:
		data.ecology_dirty = true
	return {"grown": grown, "established": established, "changed": changed}


## Legacy migration helper. The deterministic generator is only a TEMPLATE:
## the migrated chunk's own saved corruption and saved terrain decide which
## template cells are allowed to become trees. Cells that were corrupted at
## save time, or that are no longer forest, are left completely empty.
static func adopt_baseline(data: Object, baseline: Object) -> int:
	var adopted: int = 0
	for idx in CELL_COUNT:
		var clean: bool = int(data.corruption[idx]) == 0
		var forest: bool = int(data.tiles[idx]) == TypesScript.TERRAIN_FOREST
		var seeded: bool = int(baseline.tree_id[idx]) != TypesScript.TREE_NONE
		if clean and forest and seeded:
			data.tree_id[idx] = int(baseline.tree_id[idx])
			data.tree_growth[idx] = int(baseline.tree_growth[idx])
			data.tree_roots[idx] = int(baseline.tree_roots[idx])
			data.tree_updated[idx] = float(baseline.tree_updated[idx])
			adopted += 1
		else:
			clear_tree(data, idx)
	data.ecology_dirty = true
	return adopted


## --- atomic chopping -------------------------------------------------------

## Pure plan. No member is touched: the caller validates and commits the wood
## stack first, then calls commit_chop(). A rejected item write leaves the tree
## (including its growth clock) exactly as it was.
static func prepare_chop(data: Object, local: Vector2i) -> Dictionary:
	var idx: int = cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "out of range"}
	if int(data.corruption[idx]) != 0:
		return {"ok": false, "reason": "corrupted"}
	var id: int = int(data.tree_id[idx])
	if id == TypesScript.TREE_NONE:
		return {"ok": false, "reason": "no tree"}
	var growth: int = int(data.tree_growth[idx])
	if growth < TypesScript.GROWTH_MATURE:
		return {"ok": false, "reason": "tree is not mature"}
	var wood: int = ItemTypesScript.wood_output(float(growth))
	if wood < 1:
		return {"ok": false, "reason": "no wood output"}
	return {
		"ok": true,
		"idx": idx,
		"tree_id": id,
		"growth": growth,
		"wood": wood,
		"item_type_id": ItemTypesScript.ID_WOOD_LOG,
	}


## Apply a plan previously returned by prepare_chop(). No validation repeats
## here on purpose: only the commit path may call it.
static func commit_chop(data: Object, plan: Dictionary, now: float) -> Dictionary:
	var idx: int = int(plan.get("idx", -1))
	if idx < 0 or idx >= CELL_COUNT:
		return {"ok": false, "reason": "invalid chop plan"}
	var id: int = int(plan.get("tree_id", 0))
	# The whole individual is removed. No tree_id, no roots, no growth clock:
	# only seed dispersal from a living neighbour can create a new tree here.
	clear_tree(data, idx)
	data.modified = true
	data.ecology_dirty = true
	return {
		"ok": true,
		"idx": idx,
		"tree_id": id,
		"tree_id_after": TypesScript.TREE_NONE,
		"wood": int(plan.get("wood", 0)),
		"growth_before": int(plan.get("growth", 0)),
		"growth_after": 0,
		"felled": true,
		"removed": true,
		"item_type_id": str(plan.get("item_type_id", "")),
	}


## `item_commit` is Callable(local, wood_count) -> Dictionary. The gameplay
## caller binds ChunkData.add_ground_items with ItemTypes.ID_WOOD_LOG. A missing
## or rejecting commit means the chop never happens: wood is the whole point.
static func chop(data: Object, local: Vector2i, now: float, item_commit: Callable) -> Dictionary:
	if not item_commit.is_valid():
		return {"ok": false, "reason": "no wood output commit"}
	var plan: Dictionary = prepare_chop(data, local)
	if not bool(plan.get("ok", false)):
		return plan
	var written: Dictionary = item_commit.call(local, int(plan["wood"]))
	if not bool(written.get("ok", false)):
		return {"ok": false, "reason": "wood output rejected: %s" % str(written.get("reason", ""))}
	var result: Dictionary = commit_chop(data, plan, now)
	result["stack_ids"] = written.get("added", [])
	return result


## Corruption and trees are mutually exclusive. Called by the same transaction
## that marks the cell corrupted, so no tree can survive or regrow there.
static func clear_for_corruption(data: Object, idx: int) -> bool:
	return clear_tree(data, idx)


## --- sparse record ---------------------------------------------------------

## Legacy-migration helper: turn a record produced by the current serializer into
## the shape a pre-tree build actually wrote. The tree channel did not exist
## then, so a genuine old file has neither `tree_version` nor `trees`; the root
## marker is absent too. Migration fixtures use this instead of hand-editing the
## payload, so what they claim to be old really looks old.
static func strip_tree_channel(record: Dictionary) -> Dictionary:
	var copy: Dictionary = record.duplicate(true)
	var ecology: Variant = copy.get("ecology")
	if ecology is Dictionary:
		(ecology as Dictionary).erase("tree_version")
		(ecology as Dictionary).erase("trees")
	return copy

static func serialize_trees(data: Object) -> Array:
	var out: Array = []
	for i in CELL_COUNT:
		if int(data.tree_id[i]) == TypesScript.TREE_NONE:
			continue
		out.append([i, int(data.tree_id[i]), int(data.tree_growth[i]),
			int(data.tree_roots[i]), float(data.tree_updated[i])])
	return out


## Strict decode into temporaries. A rejected record leaves every tree channel
## untouched. A current-version payload MUST carry a `trees` array; a missing
## one is never interpreted as "no trees" (that would silently erase a player's
## forest). Pre-tree saves never reach this function: WorldSave rebuilds their
## baseline from the generator against the saved corruption/terrain channels.
static func deserialize_trees(data: Object, raw: Variant,
		corrupt_flags: PackedByteArray = PackedByteArray()) -> bool:
	if not (raw is Array):
		return false
	var ids := PackedInt64Array()
	var growth := PackedByteArray()
	var roots := PackedByteArray()
	var updated := PackedFloat32Array()
	ids.resize(CELL_COUNT)
	growth.resize(CELL_COUNT)
	roots.resize(CELL_COUNT)
	updated.resize(CELL_COUNT)

	var seen: Dictionary = {}
	for item in (raw as Array):
		if not (item is Array):
			return false
		var entry: Array = item as Array
		if entry.size() != 5:
			return false
		var idx_v: Variant = data.call("_integral", entry[0])
		var id_v: Variant = data.call("_integral", entry[1])
		var growth_v: Variant = data.call("_integral", entry[2])
		var roots_v: Variant = data.call("_integral", entry[3])
		if idx_v == null or id_v == null or growth_v == null or roots_v == null:
			return false
		var idx: int = int(idx_v)
		var id: int = int(id_v)
		var g: int = int(growth_v)
		var r: int = int(roots_v)
		if idx < 0 or idx >= CELL_COUNT or seen.has(idx):
			return false
		if not TypesScript.is_valid_id(id):
			return false
		if g < 0 or g > TypesScript.GROWTH_MAX or r < 0 or r > 255:
			return false
		if not (entry[4] is int or entry[4] is float):
			return false
		var at: float = float(entry[4])
		if not is_finite(at) or at < 0.0:
			return false
		var corrupted: bool = false
		if corrupt_flags.size() == CELL_COUNT:
			corrupted = int(corrupt_flags[idx]) != 0
		else:
			corrupted = int(data.corruption[idx]) != 0
		if corrupted:
			return false
		seen[idx] = true
		ids[idx] = id
		growth[idx] = g
		roots[idx] = r
		updated[idx] = at

	data.tree_id = ids
	data.tree_growth = growth
	data.tree_roots = roots
	data.tree_updated = updated
	return true
