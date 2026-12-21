class_name TreeEcology
extends RefCounted

## Issue #34-A tree rules. Pure functions of (ChunkData, absolute world tile,
## world seed, world time): no global RNG, no per-tree Node, no load order.
##
## The module deliberately mirrors the shape of PlantEcology (generation,
## catch-up growth, prepare/commit work, corruption repair, sparse save record)
## but writes only its own four channels. Existing plant/ecology tests therefore
## keep their exact signatures and counts.
##
## Dispersal runs on fixed time slices and every chunk persists the world time of
## the NEXT slice it still owes (`tree_next_slice`). A chunk that was unloaded
## while the world kept running therefore replays the slices it missed instead
## of sampling the current moment once: the state at world time T is defined as
## "baseline at 0, then every slice from 0 to T", independent of when the area
## happened to be loaded or how many frames the camera spent elsewhere.

const TypesScript = preload("res://scripts/world/tree_types.gd")
const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")

const CHUNK_SIZE: int = 32
const CELL_COUNT: int = CHUNK_SIZE * CHUNK_SIZE
## Tolerance for "the cursor has reached this boundary". World time is a float
## and slices are 20 s apart, so a millisecond is far below one slice.
const TIME_EPSILON: float = 0.001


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

static func distribution_noise(seed: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed + TypesScript.SEED_TREE_DISTRIBUTION
	noise.frequency = TypesScript.TREE_FREQUENCY
	return noise


## Called only for uncorrupted forest. Zero means a clearing. Both the
## generated chunk and an isolated neighbour query use the same integer roll.
static func baseline_growth(wx: int, wy: int, seed: int, noise: FastNoiseLite) -> int:
	var patch: float = noise.get_noise_2d(float(wx), float(wy))
	if patch < -0.15:
		return 0
	var density: float = TypesScript.TREE_DENSITY * (0.6 + 0.4 * (patch * 0.5 + 0.5))
	if TypesScript.roll(seed, wx, wy, TypesScript.TREE_SALT_DENSITY) >= density:
		return 0
	var variation: float = TypesScript.roll(seed, wx, wy, TypesScript.TREE_SALT_GROWTH)
	return int(round(lerpf(float(TypesScript.GROWTH_MATURE), float(TypesScript.GROWTH_MAX), variation)))


## Called by ChunkGenerator.generate() after the plant layer. Forest terrain is
## the only host; corrupted ground is skipped in the same pass, so a tree can
## never be generated on it regardless of generation order or reload timing.
##
## The baseline is the state at t=0, so the dispersal cursor stays at -1:
## "never simulated" means the first catch-up replays every slice from the
## origin, not from whatever moment the area is first visited.
static func fill_chunk(data: Object, seed: int) -> void:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var noise := distribution_noise(seed)
	# Reset the entire channel, including non-forest tiles on reused data.
	data.tree_id.fill(TypesScript.TREE_NONE)
	data.tree_growth.fill(0)
	data.tree_roots.fill(0)
	data.tree_updated.fill(0.0)
	var terrain: PackedByteArray = data.tiles
	var corruption: PackedByteArray = data.corruption
	var idx := terrain.find(TypesScript.TERRAIN_FOREST)
	while idx >= 0:
		if corruption[idx] == 0:
			var wx := origin.x + idx % CHUNK_SIZE
			var wy := origin.y + int(idx / CHUNK_SIZE)
			var growth := baseline_growth(wx, wy, seed, noise)
			if growth > 0:
				data.tree_id[idx] = TypesScript.stable_id(seed, wx, wy)
				data.tree_growth[idx] = growth
				data.tree_roots[idx] = TypesScript.FLAG_ROOTS
		idx = terrain.find(TypesScript.TERRAIN_FOREST, idx + 1)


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


## Stable signature of the tree layer, including its dispersal cursor. Identical
## for the same forest generated in any order, on any thread, after any number
## of unload/reload cycles -- and after a save round-trip, which is why the
## cursor is part of the hash: a chunk that silently forgot its clock would
## replay (or skip) history on the next load.
##
## `tree_updated` is part of the hash as well. Two states can carry the same
## ids, the same growth bytes and the same cursor while starting their next
## growth interval at different moments; the next slice would then divide the
## elapsed time differently and the forests would diverge. Without this channel
## such a divergence is invisible to the signature.
##
## Only *effective* clocks are hashed: the clock of a living tree that has not
## reached GROWTH_MAX. A saturated tree never grows again, so its clock cannot
## decide anything -- and including it would make a fast-forward (one `grow_to`
## at the jump target) hash differently from a slice-by-slice replay that
## stopped updating the clock once the cell capped. That is a byte difference
## with no ecological meaning, and the signature exists to talk about ecology.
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
	# HashingContext.update() only takes PackedByteArray; the growth clock is a
	# float channel, so its raw bytes go in explicitly.
	var clocks := PackedFloat32Array()
	clocks.resize(CELL_COUNT)
	for idx in CELL_COUNT:
		if int(data.tree_id[idx]) != TypesScript.TREE_NONE \
				and int(data.tree_growth[idx]) < TypesScript.GROWTH_MAX:
			clocks[idx] = float(data.tree_updated[idx])
	ctx.update(clocks.to_byte_array())
	ctx.update(("%.3f" % float(data.tree_next_slice)).to_utf8_buffer())
	return ctx.finish().hex_encode()


## --- growth ----------------------------------------------------------------

## Bring every living tree in the chunk up to `now`.
##
## Growth is closed-form (integer growth units per elapsed simulated second), so
## a chunk that was not ticked for a while does not need every intermediate
## frame. Paused frames never reach this function: the caller only ticks on a
## positive simulation delta. Corruption is hostile ground and is repaired in the
## same pass.
static func grow_to(data: Object, now: float) -> Dictionary:
	var grown: int = 0
	var cleared: int = 0
	var stage_changes: int = 0
	if not is_finite(now) or now < 0.0:
		return {"grown": 0, "cleared": 0, "stage_changes": 0}
	var ids: PackedInt64Array = data.tree_id
	if ids.count(TypesScript.TREE_NONE) == CELL_COUNT:
		return {"grown": 0, "cleared": 0, "stage_changes": 0}
	for idx in CELL_COUNT:
		var id: int = ids[idx]
		if id == TypesScript.TREE_NONE:
			continue
		if int(data.corruption[idx]) != 0:
			# Invariant repair: corruption clears the tree in the same
			# transaction, so reaching this branch means a hand-edited state.
			if clear_tree(data, idx):
				cleared += 1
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
		var next_growth: int = mini(TypesScript.GROWTH_MAX, growth + increment)
		if TypesScript.visual_stage(growth) != TypesScript.visual_stage(next_growth):
			stage_changes += 1
		data.tree_growth[idx] = next_growth
		data.tree_updated[idx] = now
		grown += 1
	if grown > 0 or cleared > 0:
		data.ecology_dirty = true
	return {"grown": grown, "cleared": cleared, "stage_changes": stage_changes}


static func _has_immature(data: Object) -> bool:
	for idx in CELL_COUNT:
		if int(data.tree_id[idx]) == TypesScript.TREE_NONE:
			continue
		if int(data.corruption[idx]) != 0:
			continue
		if int(data.tree_growth[idx]) < TypesScript.GROWTH_MATURE:
			return true
	return false


## Earliest moment at which an existing tree can become a seed source. Used to
## fast-forward over slices in which nothing can possibly change -- a saturated
## forest would otherwise cost one full scan per slice for every second the area
## was unloaded. INF means "never".
static func _earliest_maturity(data: Object) -> float:
	var best: float = INF
	var ids: PackedInt64Array = data.tree_id
	var corruption: PackedByteArray = data.corruption
	var stages: PackedByteArray = data.tree_growth
	for idx in CELL_COUNT:
		if ids[idx] == TypesScript.TREE_NONE:
			continue
		if corruption[idx] != 0:
			continue
		var growth: int = stages[idx]
		if growth >= TypesScript.GROWTH_MATURE:
			continue
		var missing: float = float(TypesScript.GROWTH_MATURE - growth)
		var at: float = float(data.tree_updated[idx]) \
			+ missing / TypesScript.GROWTH_PER_SECOND
		if at < best:
			best = at
	return best


## Earliest moment at which a tree OUTSIDE this chunk can mature and start
## seeding it.
##
## `_earliest_maturity()` only sees the chunk's own trees, which was enough
## while every source had to be inside the chunk. Dispersal is now world-space,
## so a neighbour is a legal source, and jumping over a slice in which a
## neighbour becomes mature would silently drop every establishment roll of the
## affected slices -- the "future maturity event skipped by fast-forward"
## defect. Whatever the target time is, it must be no later than the first
## pending outside maturity.
##
## Only the one-tile frame around the chunk is examined: SEED_SOURCE_RADIUS is
## one tile, so no source for a cell inside this chunk can sit further out.
## Interior cells are skipped because their whole neighbourhood is inside the
## chunk and `_earliest_maturity()` already covered those trees.
##
## A neighbour the provider cannot observe (`available == false`) may mature at
## any moment, so the answer is "cannot skip at all", reported as the current
## slice time.
static func _earliest_outside_maturity(data: Object, provider: Callable,
		slice_time: float) -> float:
	if not provider.is_valid():
		return INF
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var best: float = INF
	const R := TypesScript.SEED_SOURCE_RADIUS
	var seen: Dictionary = {}
	var terrain: PackedByteArray = data.tiles
	var next := terrain.find(TypesScript.TERRAIN_FOREST)
	while next >= 0:
		var idx := next
		next = terrain.find(TypesScript.TERRAIN_FOREST, idx + 1)
		var lx: int = idx % CHUNK_SIZE
		var ly: int = int(idx / CHUNK_SIZE)
		if lx >= R and lx < CHUNK_SIZE - R and ly >= R and ly < CHUNK_SIZE - R:
			continue
		if int(data.tree_id[idx]) != TypesScript.TREE_NONE or int(data.corruption[idx]) != 0:
			continue
		for dy in range(-TypesScript.SEED_SOURCE_RADIUS, TypesScript.SEED_SOURCE_RADIUS + 1):
			for dx in range(-TypesScript.SEED_SOURCE_RADIUS, TypesScript.SEED_SOURCE_RADIUS + 1):
				if dx == 0 and dy == 0:
					continue
				var nx: int = lx + dx
				var ny: int = ly + dy
				if nx >= 0 and ny >= 0 and nx < CHUNK_SIZE and ny < CHUNK_SIZE:
					continue
				var tile: Vector2i = Vector2i(origin.x + nx, origin.y + ny)
				if seen.has(tile):
					continue
				seen[tile] = true
				var cell_v: Variant = provider.call(tile, slice_time)
				if not (cell_v is Dictionary):
					return slice_time
				var cell: Dictionary = cell_v as Dictionary
				if not bool(cell.get("available", true)):
					return slice_time
				if bool(cell.get("corrupted", false)):
					continue
				if int(cell.get("tree_id", TypesScript.TREE_NONE)) == TypesScript.TREE_NONE:
					continue
				var growth: int = int(cell.get("growth", 0))
				if growth >= TypesScript.GROWTH_MATURE:
					# Already mature. If it could seed this chunk it would have
					# produced a candidate, and no candidate exists in this
					# branch, so it cannot change the future by itself.
					continue
				var missing: float = float(TypesScript.GROWTH_MATURE - growth)
				var at: float = slice_time + missing / TypesScript.GROWTH_PER_SECOND
				if at < best:
					best = at
	return best


## --- seed dispersal --------------------------------------------------------

## One ecological slice, identified by its index alone.
##
## Everything about this call is deterministic: the salt comes from the slice
## index, the seed came from the chunk's own state, and the source snapshot is
## taken BEFORE any cell is written, so a seedling established here can never
## seed its neighbours in the same slice (it may seed them from the next slice
## on, exactly like a continuously simulated forest).
##
## Sources are resolved in absolute world space. A neighbour chunk supplies the
## cells just outside this chunk through `provider(world_tile, slice_time)`, so a
## mature tree at (31,y) seeds the forest cell at (32,y) and vice versa. The
## provider must answer for the requested time; if it reports the neighbour as
## unavailable, the cell is counted as `unresolved` and left alone rather than
## being treated as empty ground.
static func run_establishment_slice(data: Object, slice_index: int, slice_time: float,
		seed: int, provider: Callable = Callable()) -> Dictionary:
	var established: int = 0
	var candidates: int = 0
	var unresolved: int = 0
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var salt: int = TypesScript.establishment_salt_for_slice(slice_index)

	# Only forest tiles can receive a seed. Reading the packed channels
	# once avoids per-tile Object property lookups across all nine shadows.
	var terrain: PackedByteArray = data.tiles
	if not terrain.has(TypesScript.TERRAIN_FOREST):
		return {"established": 0, "candidates": 0, "unresolved": 0,
			"slice_index": slice_index, "slice_time": slice_time}
	var ids: PackedInt64Array = data.tree_id
	var corruption: PackedByteArray = data.corruption
	var growth: PackedByteArray = data.tree_growth
	var sources := PackedByteArray()
	sources.resize(CELL_COUNT)
	for idx in CELL_COUNT:
		if ids[idx] != TypesScript.TREE_NONE and corruption[idx] == 0 and growth[idx] >= TypesScript.GROWTH_MATURE:
			sources[idx] = 1

	# Forest is sparse. PackedByteArray.find skips non-forest runs in native
	# code while preserving the original row order of candidate tiles.
	var next := terrain.find(TypesScript.TERRAIN_FOREST)
	while next >= 0:
		var idx := next
		next = terrain.find(TypesScript.TERRAIN_FOREST, idx + 1)
		if ids[idx] != TypesScript.TREE_NONE or corruption[idx] != 0:
			continue
		var lx: int = idx % CHUNK_SIZE
		var ly: int = int(idx / CHUNK_SIZE)
		var has_source: bool = false
		var has_unknown: bool = false
		# Interior radius-one cells never invoke the historical provider.
		if TypesScript.SEED_SOURCE_RADIUS == 1 and lx > 0 and ly > 0 and lx < CHUNK_SIZE - 1 and ly < CHUNK_SIZE - 1:
			var above := idx - CHUNK_SIZE
			var below := idx + CHUNK_SIZE
			has_source = (sources[above - 1] | sources[above] | sources[above + 1]
				| sources[idx - 1] | sources[idx + 1]
				| sources[below - 1] | sources[below] | sources[below + 1]) != 0
		else:
			for dy in range(-TypesScript.SEED_SOURCE_RADIUS, TypesScript.SEED_SOURCE_RADIUS + 1):
				for dx in range(-TypesScript.SEED_SOURCE_RADIUS, TypesScript.SEED_SOURCE_RADIUS + 1):
					if dx == 0 and dy == 0:
						continue
					var nx: int = lx + dx
					var ny: int = ly + dy
					if nx >= 0 and ny >= 0 and nx < CHUNK_SIZE and ny < CHUNK_SIZE:
						if sources[ny * CHUNK_SIZE + nx] != 0:
							has_source = true
							break
						continue
					# Outside this chunk: world-space source, resolved by the
					# streamer at THIS slice's simulated time.
					if not provider.is_valid():
						continue
					var outside: Variant = provider.call(
						Vector2i(origin.x + nx, origin.y + ny), slice_time)
					if not (outside is Dictionary):
						has_unknown = true
						continue
					var cell: Dictionary = outside as Dictionary
					if not bool(cell.get("available", true)):
						has_unknown = true
						continue
					if bool(cell.get("corrupted", false)):
						continue
					if int(cell.get("tree_id", TypesScript.TREE_NONE)) != TypesScript.TREE_NONE \
							and int(cell.get("growth", 0)) >= TypesScript.GROWTH_MATURE:
						has_source = true
						break
				if has_source:
					break
		if not has_source:
			if has_unknown:
				unresolved += 1
			continue
		candidates += 1
		# The roll belongs to the SLICE, never to the moment of the catch-up:
		# replaying slice k later (after a reload) must produce the same draw.
		if TypesScript.roll(seed, origin.x + lx, origin.y + ly, salt) \
				>= TypesScript.ESTABLISHMENT_CHANCE:
			continue
		data.tree_id[idx] = TypesScript.seedling_id(seed, origin.x + lx,
			origin.y + ly, slice_time)
		data.tree_growth[idx] = TypesScript.GROWTH_SEEDLING
		data.tree_roots[idx] = TypesScript.FLAG_ROOTS
		data.tree_updated[idx] = slice_time
		established += 1

	if established > 0:
		data.ecology_dirty = true
	return {
		"established": established,
		"candidates": candidates,
		"unresolved": unresolved,
		"slice_index": slice_index,
		"slice_time": slice_time,
	}


## Advance exactly one slice from the chunk's cursor. The history view uses this
## to replay its shadow chunks in lockstep with the real target; gameplay uses
## catch_up(), which loops over the same rule.
static func advance_one_slice(data: Object, slice_index: int, slice_time: float,
		seed: int, provider: Callable = Callable()) -> Dictionary:
	var growth: Dictionary = grow_to(data, slice_time)
	var step: Dictionary = run_establishment_slice(data, slice_index, slice_time, seed, provider)
	step["grown"] = int(growth.get("grown", 0))
	step["stage_changes"] = int(growth.get("stage_changes", 0))
	step["cleared"] = int(growth.get("cleared", 0))
	data.tree_next_slice = slice_time
	data.ecology_dirty = true
	return step


## --- catch-up --------------------------------------------------------------

## Bring the chunk's tree layer up to `now`, replaying every dispersal slice it
## still owes.
##
## The cursor is part of the chunk state and is persisted with it, so a chunk
## unloaded at t=40 and reloaded at t=400 processes slices 2..20 exactly as a
## chunk that stayed loaded the whole time. `max_slices` bounds one call for the
## shipped per-frame loop (0 = unbounded, used by tests and by the drain helper);
## the remainder is reported as `backlog` so a caller can see what is still owed
## instead of silently truncating history.
##
## A slice in which no cell can change (no empty forest cell next to a mature
## tree, no immature tree) is skipped as a block: the state is a fixed point and
## the per-slice rolls cannot matter. That keeps a long offline gap cheap without
## changing a single outcome.
static func catch_up(data: Object, now: float, seed: int = CoordsScript.SEED,
		provider: Callable = Callable(), max_slices: int = 0) -> Dictionary:
	var result: Dictionary = {
		"grown": 0,
		"stage_changes": 0,
		"established": 0,
		"cleared": 0,
		"slices": 0,
		"backlog": 0,
		"initialized": false,
		"unresolved": 0,
		"cursor": 0.0,
		"changed": false,
	}
	if not is_finite(now) or now < 0.0:
		return result

	var cursor: float = float(data.tree_next_slice)
	if cursor < 0.0:
		# Ecological origin: the baseline is the state at t=0, so the first
		# catch-up replays the whole history of the area. Starting at `now`
		# would make the same world time produce different forests depending
		# on when the player first walked there.
		cursor = 0.0
		data.tree_next_slice = 0.0
		data.ecology_dirty = true
		result["initialized"] = true

	var initial_growth: Dictionary = grow_to(data, cursor)
	var grown_total: int = int(initial_growth.get("grown", 0))
	var stage_changes: int = int(initial_growth.get("stage_changes", 0))
	var established_total: int = 0
	var cleared_total: int = int(initial_growth.get("cleared", 0))
	var unresolved_total: int = 0
	var slices: int = 0
	var changed: bool = bool(result["initialized"])

	while cursor + TypesScript.ESTABLISHMENT_INTERVAL <= now + TIME_EPSILON:
		if max_slices > 0 and slices >= max_slices:
			break
		var slice_time: float = cursor + TypesScript.ESTABLISHMENT_INTERVAL
		var slice_index: int = int(round(slice_time / TypesScript.ESTABLISHMENT_INTERVAL)) - 1
		# Grow to the slice's own time first: a tree that matured in an earlier
		# slice must already be mature when this slice looks for seed sources.
		var growth: Dictionary = grow_to(data, slice_time)
		grown_total += int(growth.get("grown", 0))
		stage_changes += int(growth.get("stage_changes", 0))
		cleared_total += int(growth.get("cleared", 0))
		var step: Dictionary = run_establishment_slice(data, slice_index, slice_time, seed, provider)
		established_total += int(step.get("established", 0))
		unresolved_total += int(step.get("unresolved", 0))
		cursor = slice_time
		data.tree_next_slice = cursor
		data.ecology_dirty = true
		slices += 1
		changed = true

		if int(step.get("candidates", 0)) > 0:
			continue
		# Nothing can be colonised in this slice. Skip the dead slices in one
		# step; the next possible change is the earliest maturity of a living
		# tree -- including a tree across the border, which is a legal source
		# since dispersal became world-space.
		var next_event: float = _earliest_maturity(data)
		var outside: float = _earliest_outside_maturity(data, provider, cursor)
		if outside < next_event:
			next_event = outside
		var jump: float = -1.0
		if next_event == INF:
			jump = TypesScript.slice_boundary(now)
		elif next_event > cursor + TIME_EPSILON:
			jump = TypesScript.slice_boundary(minf(now, next_event))
		if jump > cursor + TIME_EPSILON:
			cursor = jump
			data.tree_next_slice = cursor
			data.ecology_dirty = true
			var jumped: Dictionary = grow_to(data, cursor)
			grown_total += int(jumped.get("grown", 0))
			stage_changes += int(jumped.get("stage_changes", 0))
			cleared_total += int(jumped.get("cleared", 0))
			changed = true
			if max_slices > 0:
				# A bounded caller advances its neighbour view one slice per
				# target slice. Jumping and then processing the next slice in the
				# same call would leave that view a slice behind and force it to
				# answer from an older state, so stop here: the next tick catches
				# the view up before the next slice runs.
				break

	if cursor + TypesScript.ESTABLISHMENT_INTERVAL <= now + TIME_EPSILON:
		# Still behind: leave the chunk at its cursor. Growing to `now` here
		# would let a later historical slice see trees that are older than its
		# own slice time and break replay determinism.
		result["backlog"] = int(floor((now - cursor) / TypesScript.ESTABLISHMENT_INTERVAL + TIME_EPSILON))
	else:
		var settled: Dictionary = grow_to(data, now)
		grown_total += int(settled.get("grown", 0))
		stage_changes += int(settled.get("stage_changes", 0))
		cleared_total += int(settled.get("cleared", 0))
		if int(settled.get("grown", 0)) > 0 or int(settled.get("cleared", 0)) > 0:
			changed = true

	result["grown"] = grown_total
	result["stage_changes"] = stage_changes
	result["established"] = established_total
	result["cleared"] = cleared_total
	result["unresolved"] = unresolved_total
	result["slices"] = slices
	result["cursor"] = float(data.tree_next_slice)
	result["changed"] = changed
	return result


## --- legacy migration ------------------------------------------------------

## Legacy migration helper. The deterministic generator is only a TEMPLATE:
## the migrated chunk's own saved corruption and saved terrain decide which
## template cells are allowed to become trees. Cells that were corrupted at
## save time, or that are no longer forest, are left completely empty.
##
## The migrated chunk restarts its dispersal cursor at the ecological origin:
## its tree layer is the t=0 baseline, and the replay from 0 to the save's world
## time derives exactly the history the area would have had if it had always
## been simulated.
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
	data.tree_next_slice = 0.0
	data.ecology_dirty = true
	return adopted


## Explicit rule for a version 1 tree payload, which recorded trees but no
## dispersal cursor. The saved world time is the moment the recorded trees were
## observed, so the replay restarts exactly there: history before the save has
## already happened and must not be re-derived, and the time between the save and
## this load is replayed slice by slice. Without a usable save time the fallback
## is the newest individual clock in the payload, aligned down to a slice.
static func legacy_cursor(trees: Array, saved_world_time: float) -> float:
	if is_finite(saved_world_time) and saved_world_time >= 0.0:
		return TypesScript.slice_boundary(saved_world_time)
	var newest: float = 0.0
	for item in trees:
		if not (item is Array) or (item as Array).size() != 5:
			continue
		var raw: Variant = (item as Array)[4]
		if raw is int or raw is float:
			newest = maxf(newest, float(raw))
	return TypesScript.slice_boundary(newest)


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
	# only seed dispersal from a living neighbour can create a new tree here,
	# and only from a LATER slice than the one the chop happened in.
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
		(ecology as Dictionary).erase("tree_cursor")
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
