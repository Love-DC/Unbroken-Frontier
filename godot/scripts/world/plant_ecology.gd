class_name PlantEcology
extends RefCounted

## Plant rules for Issue #21: deterministic baseline distribution, root-driven
## regrowth, seed dispersal from mature plants, harvest / uproot, and the
## "corrupted ground has no plants" rule.
##
## Everything in this file is a pure function of (chunk data, absolute world
## coordinate, world seed, simulation time). No global RNG, no camera state, no
## load order. That is what makes the plant layer reproducible across chunk
## unload/reload, worker-thread generation order and process restarts.
##
## The functions take a ChunkData-shaped Object instead of the class so the
## generator, the streamer, the save loader and the test driver can all use them
## without importing each other (and without a preload cycle).

const TypesScript = preload("res://scripts/world/plant_types.gd")
const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
## Issue #34-A: corruption clears trees in the same transaction as plants.
## TreeEcology does not import PlantEcology, so there is no preload cycle.
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")

const CHUNK_SIZE: int = 32
const CELL_COUNT: int = CHUNK_SIZE * CHUNK_SIZE

## Persisted schema of the per-chunk ecology payload. A save that carries this
## version must decode as a whole; an absent one means "written before the plant
## layer existed" and the baseline is rebuilt deterministically.
const SCHEMA_VERSION: int = 1
## Temporal mutation operation ids persisted in ChunkData ecology payloads.
## They are changes to the single plant ledger, not independent biomass stores.
const HISTORY_GRAZE: int = 1
const HISTORY_HARVEST: int = 2
const HISTORY_CLEAR: int = 3
const HISTORY_CORRUPTION: int = 4
const HISTORY_SOW_BERRY: int = 5
## Version of the *distribution* algorithm. Kept apart from the schema so a
## tuning change cannot be mistaken for a format change -- but a mismatch is
## still refused instead of silently reshaping an existing world.
##
## 2: the first version shipped three species (grass/shrub/tree); Issue #21 asks
## for a single generic wild vegetation type, so the baseline distribution now
## uses one species id and a different terrain suitability table. A save written
## with version 1 therefore cannot be reinterpreted -- its cell ids no longer
## name the same thing.
const GENERATOR_VERSION: int = 2

## Noise seed offsets: distinct from the terrain, iron and copper seeds.
const SEED_PLANT_DISTRIBUTION: int = 77001
const SEED_CORRUPTION: int = 77317
const PLANT_FREQUENCY: float = 0.085
const CORRUPTION_FREQUENCY: float = 0.0075

## The starting land is the player's geographic advantage (core rules), so
## corruption only becomes visible outside it and ramps up with distance. This is
## a *prototype* corruption field: SDD-06 owns the real corruption system and
## will replace the source, not the plant rule that reads it.
const CLEAN_RADIUS: float = 120.0
const CORRUPTION_RAMP_DISTANCE: float = 600.0
const CORRUPTION_THRESHOLD_NEAR: float = 0.93
const CORRUPTION_THRESHOLD_FAR: float = 0.30

## Seed dispersal runs on fixed ecological slices, never per frame: a slice index
## is `floor(time / SPREAD_INTERVAL)`, so the result is reproducible from
## (state, slice index) alone. A chunk processes a bounded number of slices per
## ecology tick, and a backlog is reported instead of being silently dropped.
const SPREAD_INTERVAL: float = 20.0
const TIME_EPSILON: float = 0.0001
const MAX_SPREAD_SLICES_PER_TICK: int = 2
const SPREAD_SAMPLE_CELLS: int = 24
const MAX_SPREADS_PER_SLICE: int = 2
## Stride through the 1024 cells. 29 is odd, so the walk visits distinct cells
## before repeating and does not favour one row.
const SPREAD_STRIDE: int = 29
const SEED_RADIUS: int = 3
static var _seed_rings: Array[PackedInt32Array] = _build_seed_rings()


## --- deterministic hashing ------------------------------------------------

## 32-bit integer mix. Integer-only so the result cannot drift with float
## precision, platform, or Godot version.
static func _mix(value: int) -> int:
	var h: int = value & 0xFFFFFFFF
	h = (h ^ (h >> 16)) & 0xFFFFFFFF
	h = (h * 0x7FEB352D) & 0xFFFFFFFF
	h = (h ^ (h >> 15)) & 0xFFFFFFFF
	h = (h * 0x846CA68B) & 0xFFFFFFFF
	h = (h ^ (h >> 16)) & 0xFFFFFFFF
	return h


static func hash4(a: int, b: int, c: int, d: int) -> int:
	var h: int = _mix(a)
	h = _mix(h ^ b)
	h = _mix(h ^ c)
	return _mix(h ^ d)


## 0.0 <= roll < 1.0 from four integers (seed, x, y, salt).
static func roll(seed: int, x: int, y: int, salt: int) -> float:
	return float(hash4(seed, x, y, salt)) / 4294967296.0


static func _new_noise(seed: int, frequency: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.frequency = frequency
	return noise


## --- corruption field -----------------------------------------------------

## Corrupted at this absolute cell? Pure function of the coordinate, the seed and
## the world centre: no chunk, no camera, no load order.
static func corruption_at(wx: int, wy: int, seed: int, noise: FastNoiseLite = null) -> bool:
	var n: FastNoiseLite = noise if noise != null else _new_noise(seed + SEED_CORRUPTION, CORRUPTION_FREQUENCY)
	var distance: float = Vector2(float(wx), float(wy)).distance_to(Vector2.ZERO)
	var ramp: float = clampf((distance - CLEAN_RADIUS) / CORRUPTION_RAMP_DISTANCE, 0.0, 1.0)
	var threshold: float = lerpf(CORRUPTION_THRESHOLD_NEAR, CORRUPTION_THRESHOLD_FAR, ramp)
	return n.get_noise_2d(float(wx), float(wy)) > threshold


## --- baseline distribution ------------------------------------------------

## Fill the corruption and plant channels of a freshly generated chunk.
##
## Called from ChunkGenerator.generate(), which runs on worker threads, so it
## must stay pure: it allocates its own noise instances and writes only into the
## chunk it was handed. Disabling natural corruption affects only generation;
## the coordinate field stays available to independent frontier spawn rules.
static func fill_chunk(data: Object, seed: int, definitions: Dictionary = {},
		generate_corruption: bool = true) -> void:
	if definitions.is_empty():
		definitions = TypesScript.table()
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var plant_noise: FastNoiseLite = _new_noise(seed + SEED_PLANT_DISTRIBUTION, PLANT_FREQUENCY)
	var corrupt_noise: FastNoiseLite = null
	if generate_corruption:
		corrupt_noise = _new_noise(seed + SEED_CORRUPTION, CORRUPTION_FREQUENCY)
	for ly in CHUNK_SIZE:
		for lx in CHUNK_SIZE:
			var wx: int = origin.x + lx
			var wy: int = origin.y + ly
			var idx: int = ly * CHUNK_SIZE + lx
			if generate_corruption and corruption_at(wx, wy, seed, corrupt_noise):
				# Corrupted ground is vegetation-free by rule, not by density.
				data.corruption[idx] = 1
				continue
			var terrain: int = int(data.tiles[idx])
			var species: int = baseline_species_at(wx, wy, terrain, seed, plant_noise, definitions)
			if species == TypesScript.NONE:
				continue
			var maximum: float = definitions[species].max_biomass
			# Natural variation, but never below the maturity threshold: the
			# baseline world is established vegetation, not a field of seedlings.
			data.plant_type[idx] = species
			data.plant_biomass[idx] = baseline_biomass(wx, wy, seed, maximum)
			data.plant_flags[idx] = TypesScript.FLAG_ROOTS
			# 0.0 is the ecological baseline; the first tick catches the patch up
			# to the current world time, which is a no-op for a full patch.
			data.plant_updated[idx] = 0.0


static func baseline_biomass(wx: int, wy: int, seed: int, maximum: float) -> float:
	return maximum * (0.8 + 0.2 * roll(seed, wx, wy, 3))


## Which species the baseline distribution puts on this cell (NONE for bare
## ground). Patchy, not salt-and-pepper: a low-frequency noise field decides
## where vegetation exists at all, and a per-cell hash decides what grows there.
static func baseline_species_at(wx: int, wy: int, terrain: int, seed: int,
		noise: FastNoiseLite = null, definitions: Dictionary = {}) -> int:
	var density: float = TypesScript.density_for(terrain)
	if density <= 0.0:
		return TypesScript.NONE
	var n: FastNoiseLite = noise if noise != null else _new_noise(seed + SEED_PLANT_DISTRIBUTION, PLANT_FREQUENCY)
	var patch: float = n.get_noise_2d(float(wx), float(wy))
	if patch < -0.35:
		# Broad bare clearings inside otherwise suitable terrain.
		return TypesScript.NONE
	var local_density: float = density * (0.6 + 0.4 * (patch * 0.5 + 0.5))
	if roll(seed, wx, wy, 1) >= local_density:
		return TypesScript.NONE
	return TypesScript.pick_species(terrain, roll(seed, wx, wy, 2), definitions)


## --- queries --------------------------------------------------------------

static func is_mature(data: Object, idx: int) -> bool:
	var species: int = int(data.plant_type[idx])
	if species == TypesScript.NONE:
		return false
	return float(data.plant_biomass[idx]) >= TypesScript.mature_biomass(species)


static func cell_index(local: Vector2i) -> int:
	if local.x < 0 or local.y < 0 or local.x >= CHUNK_SIZE or local.y >= CHUNK_SIZE:
		return -1
	return local.y * CHUNK_SIZE + local.x


static func _wipe(data: Object, idx: int) -> void:
	data.plant_type[idx] = TypesScript.NONE
	data.plant_biomass[idx] = 0.0
	data.plant_flags[idx] = 0
	data.plant_updated[idx] = 0.0


## Store a chronological world mutation on the owning ChunkData. The journal
## records operations; PlantHistoryView replays them over the deterministic
## baseline so there is still only one plant biomass ledger.
static func _record_history_event(
		data: Object, now: float, idx: int, kind: int, amount: float = 0.0) -> void:
	if data == null or not data.has_method("record_plant_history_event"):
		return
	data.call("record_plant_history_event", now, idx, kind, amount)


## Apply one already-validated journal operation to a historical projection.
## This deliberately does not write another event.
static func catch_up_cell(data: Object, idx: int, now: float) -> bool:
	if data == null or idx < 0 or idx >= CELL_COUNT or not is_finite(now) or now < 0.0:
		return false
	if int(data.corruption[idx]) != 0:
		if int(data.plant_type[idx]) != TypesScript.NONE:
			_wipe(data, idx)
			data.ecology_dirty = true
		return true
	var species: int = int(data.plant_type[idx])
	if species == TypesScript.NONE or (int(data.plant_flags[idx]) & TypesScript.FLAG_ROOTS) == 0:
		return true
	var last: float = float(data.plant_updated[idx])
	var elapsed: float = now - last
	if elapsed <= 0.0:
		return true
	var before: float = float(data.plant_biomass[idx])
	var after: float = minf(TypesScript.max_biomass(species),
		before + TypesScript.regrow_rate(species) * elapsed)
	data.plant_biomass[idx] = after
	data.plant_updated[idx] = now
	if after > before:
		data.ecology_dirty = true
	return true


static func apply_history_event(data: Object, event: Dictionary) -> bool:
	if data == null:
		return false
	var idx: int = int(event.get("cell", -1))
	if idx < 0 or idx >= CELL_COUNT:
		return false
	var time: float = float(event.get("time", -1.0))
	var kind: int = int(event.get("kind", 0))
	var amount: float = float(event.get("amount", 0.0))
	if not is_finite(time) or time < 0.0:
		return false
	match kind:
		HISTORY_GRAZE, HISTORY_HARVEST:
			if int(data.corruption[idx]) != 0 or int(data.plant_type[idx]) == TypesScript.NONE:
				return false
			if not is_finite(amount) or amount <= 0.0:
				return false
			data.plant_biomass[idx] = maxf(0.0, float(data.plant_biomass[idx]) - amount)
			data.plant_flags[idx] = int(data.plant_flags[idx]) | TypesScript.FLAG_ROOTS
			data.plant_updated[idx] = maxf(float(data.plant_updated[idx]), time)
		HISTORY_SOW_BERRY:
			if int(data.corruption[idx]) != 0 or TypesScript.suitability(TypesScript.BERRY_BUSH, int(data.tiles[idx])) <= 0.0:
				return false
			data.plant_type[idx] = TypesScript.BERRY_BUSH
			data.plant_biomass[idx] = TypesScript.seedling_biomass(TypesScript.BERRY_BUSH)
			data.plant_flags[idx] = TypesScript.FLAG_ROOTS
			data.plant_updated[idx] = time
		HISTORY_CLEAR:
			_wipe(data, idx)
		HISTORY_CORRUPTION:
			_wipe(data, idx)
			data.corruption[idx] = 1
		_:
			return false
	data.ecology_dirty = true
	return true


## --- growth ---------------------------------------------------------------

## Bring every patch in the chunk up to `now`.
##
## Growth is closed-form, so an area that was simulated, left alone for a while
## and observed again does not need every intermediate frame: biomass is a
## function of the elapsed simulated time, capped at the species maximum. Paused
## frames never reach this function because the caller only ticks on a positive
## simulation delta.
static func catch_up(data: Object, now: float) -> Dictionary:
	var grown: int = 0
	var matured: Array = []
	if not is_finite(now) or now < 0.0:
		return {"grown": 0, "matured": [], "changed": false}
	# No callbacks during growth. Resolve channel storage and the current
	# species table once per chunk, including during neighbour replay.
	var types: PackedByteArray = data.plant_type
	var corruption: PackedByteArray = data.corruption
	var flags: PackedByteArray = data.plant_flags
	var definitions := TypesScript.table()
	# Index by the byte stored in plant_type. Keep the original double
	# precision through the maturity test, even for fractional mod settings.
	var maxima := PackedFloat64Array()
	var rates := PackedFloat64Array()
	var thresholds := PackedFloat64Array()
	maxima.resize(256)
	rates.resize(256)
	thresholds.resize(256)
	for id: int in definitions:
		var definition: Dictionary = definitions[id]
		maxima[id] = definition.max_biomass
		rates[id] = definition.regrow_rate
		thresholds[id] = definition.mature_biomass
	var amounts: PackedFloat32Array = data.plant_biomass
	var updated: PackedFloat32Array = data.plant_updated
	var repaired := false
	for idx in CELL_COUNT:
		var species: int = types[idx]
		if species == TypesScript.NONE:
			continue
		if corruption[idx] != 0:
			# Invariant repair: corruption always clears the cell in the same
			# transaction, so reaching this branch means a hand-edited state.
			types[idx] = TypesScript.NONE
			flags[idx] = 0
			amounts[idx] = 0.0
			updated[idx] = 0.0
			repaired = true
			continue
		if (flags[idx] & TypesScript.FLAG_ROOTS) == 0:
			# No roots: the patch cannot recover, whatever the elapsed time.
			continue
		var maximum: float = maxima[species]
		var biomass: float = amounts[idx]
		if biomass >= maximum:
			continue
		var last: float = updated[idx]
		var elapsed: float = now - last
		if elapsed <= 0.0:
			continue
		var threshold: float = thresholds[species]
		var next_biomass: float = minf(maximum, biomass + rates[species] * elapsed)
		if next_biomass - biomass < 0.001:
			continue
		amounts[idx] = next_biomass
		updated[idx] = now
		grown += 1
		if biomass < threshold and next_biomass >= threshold:
			matured.append(idx)
	if repaired:
		data.plant_type = types
		data.plant_flags = flags
	if grown > 0 or repaired:
		data.plant_biomass = amounts
		data.plant_updated = updated
		data.ecology_dirty = true
	return {"grown": grown, "matured": matured, "changed": grown > 0}


## Advance a chunk's dispersal clock to `now`, running at most
## MAX_SPREAD_SLICES_PER_TICK slices. Returns the cells that gained a plant and
## how many slices are still owed, so a backlog is visible rather than hidden.
##
## A chunk that has never been simulated starts at the ecological origin
## (`next_slice = 0`), NOT at the current moment: the world state at time T is
## defined as "the deterministic baseline at 0, then every slice from 0 to T".
## Starting at T would silently skip the whole history of an area the player has
## only just reached, and the same world time would then produce different
## ecology depending on when the area happened to be visited. The catch-up stays
## bounded -- this call runs at most two slices and reports the remaining
## backlog; the caller keeps calling until it drains.
##
## `provider` resolves a plant cell that lives in a *neighbouring* chunk. Seed
## dispersal is defined in world space, so a plant one tile outside the chunk is
## a legitimate source; without a provider only in-chunk sources are considered.
## A time-aware provider `(world_tile, at_time)` is used for historical slices:
## it must resolve the neighbour at that slice's simulated time, never at the
## replay's wall-clock time. Single-argument providers remain accepted for live
## ticks, but cannot participate in historical replay deterministically.
static func advance_spread(data: Object, now: float, seed: int, provider: Callable = Callable()) -> Dictionary:
	var created: Array = []
	var matured: Array = []
	var grown: int = 0
	if not is_finite(now) or now < 0.0:
		return {"created": [], "slices": 0, "backlog": 0, "initialized": false,
			"grown": 0, "matured": []}
	var initialized: bool = false
	var next_time: float = float(data.plant_next_slice)
	if next_time < 0.0:
		# First observation starts at the ecological origin, not at the time
		# the player happened to load this chunk. Keep the initial plant
		# timestamps intact so catch-up replays the same growth and spread as
		# a chunk that was active from the beginning.
		next_time = 0.0
		data.plant_next_slice = 0.0
		data.ecology_dirty = true
		initialized = true
	# Grow the patch to the cursor first. A seed source that matured in an
	# earlier slice must already be mature when a later slice checks it.
	var step: Dictionary = catch_up(data, next_time)
	grown += int(step.get("grown", 0))
	matured.append_array(step.get("matured", []) as Array)
	var slices: int = 0
	while next_time + SPREAD_INTERVAL <= now and slices < MAX_SPREAD_SLICES_PER_TICK:
		var slice_index: int = int(floor(next_time / SPREAD_INTERVAL))
		# Slice k is processed at t=(k+1)*SPREAD_INTERVAL: its simulated time is
		# the cursor AFTER the slice, not the wall-clock moment of this catch-up
		# call. A seedling replayed for slice 0 must be stamped t=20 even when
		# the first visit happens at t=200.
		var slice_time: float = next_time + SPREAD_INTERVAL
		# Bring the whole patch to that time first, so seedlings from earlier
		# slices have already grown (and may have matured) when this slice checks
		# them as seed sources -- exactly what a continuous simulation sees.
		step = catch_up(data, slice_time)
		grown += int(step.get("grown", 0))
		matured.append_array(step.get("matured", []) as Array)
		created.append_array(run_spread_slice(data, slice_index, slice_time, seed, provider))
		next_time = slice_time
		data.plant_next_slice = next_time
		data.ecology_dirty = true
		slices += 1
	var backlog: int = 0
	if next_time + SPREAD_INTERVAL <= now:
		backlog = int(floor((now - next_time) / SPREAD_INTERVAL))
		# Still in the past: leave the patch at the cursor, never at `now`.
		# Growing to `now` here would make later historical slices see plants
		# that are older than their own slice time and break determinism.
	else:
		# Fully caught up: settle the patch (including the newest seedlings) to
		# the requested world time before returning.
		step = catch_up(data, now)
		grown += int(step.get("grown", 0))
		matured.append_array(step.get("matured", []) as Array)
	return {"created": created, "slices": slices, "backlog": backlog, "initialized": initialized,
		"grown": grown, "matured": matured}


## One ecological slice. The sample window is bounded and deterministic: a hash
## of (seed, chunk, slice) picks the starting cell, then a fixed stride walks
## distinct cells. Nothing here iterates the whole chunk, so one slice costs the
## same in a dense forest as in an empty desert.
static func run_spread_slice(data: Object, slice_index: int, slice_time: float, seed: int, provider: Callable = Callable()) -> Array:
	var created: Array = []
	var start: int = hash4(seed, data.coord.x, data.coord.y, slice_index) % CELL_COUNT
	for i in SPREAD_SAMPLE_CELLS:
		if created.size() >= MAX_SPREADS_PER_SLICE:
			break
		var idx: int = (start + i * SPREAD_STRIDE) % CELL_COUNT
		var local := Vector2i(idx % CHUNK_SIZE, int(idx / CHUNK_SIZE))
		var result: Dictionary = try_establish(data, local, slice_index, slice_time, seed, provider)
		if bool(result.get("ok", false)):
			created.append(idx)
	return created


## The single germination rule, shared by the dispersal loop and by the tests.
##
## Conditions, in order: the target is inside the chunk, not corrupted, empty of
## plants; a mature plant of a species that suits the target terrain is within
## that species' seed range (inside the chunk or, through `provider`, in a
## neighbouring one); and the deterministic slice roll passes. A rejected
## attempt changes nothing.
static func try_establish(data: Object, target: Vector2i, slice_index: int, established_at: float, seed: int, provider: Callable = Callable()) -> Dictionary:
	var idx: int = cell_index(target)
	if idx < 0:
		return {"ok": false, "reason": "out of range"}
	if int(data.corruption[idx]) != 0:
		return {"ok": false, "reason": "corrupted"}
	if int(data.plant_type[idx]) != TypesScript.NONE:
		return {"ok": false, "reason": "occupied"}
	var terrain: int = int(data.tiles[idx])
	if not TypesScript.terrain_supports_plants(terrain):
		return {"ok": false, "reason": "unsuitable terrain"}
	var source: Dictionary = _nearest_mature_source(data, target, terrain, provider, established_at)
	if source.is_empty():
		return {"ok": false, "reason": "no mature source in range"}
	var species: int = int(source["species"])
	var chance: float = TypesScript.seed_chance(species) * TypesScript.suitability(species, terrain)
	var germination: float = roll(seed, int(source["idx"]) * 4096 + idx, slice_index, 11)
	if germination >= chance:
		return {"ok": false, "reason": "no germination"}
	data.plant_type[idx] = species
	data.plant_biomass[idx] = TypesScript.seedling_biomass(species)
	data.plant_flags[idx] = TypesScript.FLAG_ROOTS
	data.plant_updated[idx] = established_at
	# Same reasoning as catch_up(): a seedling is ambient ecology, not a player
	# edit. It is persisted through the sparse ecology record.
	data.ecology_dirty = true
	return {
		"ok": true,
		"reason": "",
		"species": species,
		"source_idx": int(source["idx"]),
		"distance": int(source["distance"]),
	}


## Row-major order within a Chebyshev ring is ascending local cell ID.
## These offsets are independent of the current world's species table.
static func _build_seed_rings() -> Array[PackedInt32Array]:
	var rings: Array[PackedInt32Array] = []
	for radius in range(1, SEED_RADIUS + 1):
		var offsets := PackedInt32Array()
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) == radius:
					offsets.append(dy * CHUNK_SIZE + dx)
		rings.append(offsets)
	return rings


## With no external reads, the first valid cell wins both tie breaks.
static func _local_mature_source(data: Object, center: int, terrain: int) -> Dictionary:
	var types: PackedByteArray = data.plant_type
	var amounts: PackedFloat32Array = data.plant_biomass
	var corruption: PackedByteArray = data.corruption
	var definitions := TypesScript.table()
	var distance := 0
	for offsets in _seed_rings:
		distance += 1
		for offset in offsets:
			var idx: int = center + offset
			var species: int = types[idx]
			if species == TypesScript.NONE or corruption[idx] != 0:
				continue
			var definition: Dictionary = definitions.get(species, {})
			if distance > int(definition.get("seed_range", 0)):
				continue
			if amounts[idx] < float(definition.mature_biomass):
				continue
			if float(definition.suitability.get(terrain, 0.0)) > 0.0:
				return {"idx": idx, "species": species, "distance": distance}
	return {}


## Nearest mature plant that can seed this terrain, inside its own seed range.
## Ties break on a stable source id, so two identical worlds always pick the
## same source (no random jitter).
##
## A source may sit in a neighbouring chunk: the ecological neighbourhood is a
## world-space square, not a chunk-shaped one, so a cell one tile from the border
## must not lose the sources on the other side. Those cells are resolved through
## `provider`, which is deterministic. A historical provider takes
## `(world_tile, at_time)` so the neighbour is observed at the same simulated
## time as this slice; a current-state provider taking only `(world_tile)` is
## still accepted for live ticks and existing callers. Either way the outcome
## must not depend on load order.
static func _nearest_mature_source(data: Object, target: Vector2i, terrain: int, provider: Callable = Callable(), at_time: float = -1.0) -> Dictionary:
	if target.x >= SEED_RADIUS and target.y >= SEED_RADIUS \
			and target.x < CHUNK_SIZE - SEED_RADIUS and target.y < CHUNK_SIZE - SEED_RADIUS:
		return _local_mature_source(data, target.y * CHUNK_SIZE + target.x, terrain)
	var timed := provider.is_valid() and provider.get_argument_count() >= 2
	var best_distance := SEED_RADIUS + 1
	var best_id := -1
	var best_species := TypesScript.NONE
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for dy in range(-SEED_RADIUS, SEED_RADIUS + 1):
		for dx in range(-SEED_RADIUS, SEED_RADIUS + 1):
			if dx == 0 and dy == 0:
				continue
			var source_tile := Vector2i(target.x + dx, target.y + dy)
			var source_idx: int = cell_index(source_tile)
			var distance: int = maxi(absi(dx), absi(dy))
			# Only local reads are pure. Even a losing external candidate
			# must advance its historical neighbour in the original order.
			if source_idx >= 0 and (distance > best_distance or (distance == best_distance and source_idx >= best_id)):
				continue
			var species: int = TypesScript.NONE
			var biomass: float = 0.0
			var corrupted: bool = false
			var stable_id: int = source_idx
			if source_idx >= 0:
				species = int(data.plant_type[source_idx])
				if species == TypesScript.NONE:
					continue
				biomass = float(data.plant_biomass[source_idx])
				corrupted = int(data.corruption[source_idx]) != 0
			elif provider.is_valid():
				var external_tile: Vector2i = Vector2i(origin.x + source_tile.x, origin.y + source_tile.y)
				var external: Variant
				if timed:
					# Historical replay: never let the provider silently fall
					# back to the neighbour's current/future state.
					external = provider.call(external_tile, maxf(0.0, at_time))
				else:
					external = provider.call(external_tile)
				if distance > best_distance or not (external is Dictionary):
					continue
				var snapshot: Dictionary = external as Dictionary
				species = int(snapshot.get("species", TypesScript.NONE))
				biomass = float(snapshot.get("biomass", 0.0))
				corrupted = bool(snapshot.get("corrupted", false))
			else:
				continue
			if species == TypesScript.NONE:
				continue
			if corrupted:
				continue
			var definition := TypesScript.config(species)
			var suitability: Dictionary = definition.get("suitability", {})
			if float(suitability.get(terrain, 0.0)) <= 0.0:
				continue
			if distance > int(definition.get("seed_range", 0)):
				continue
			if biomass < float(definition.get("mature_biomass", 0.0)):
				continue
			# Hash only viable external sources, after the ordered history read.
			if source_idx < 0:
				stable_id = int(hash4(source_tile.x, source_tile.y, data.coord.x, data.coord.y) & 0x7FFFFFFF)
			if distance < best_distance or (distance == best_distance and stable_id < best_id):
				best_id = stable_id
				best_distance = distance
				best_species = species
	if best_id < 0:
		return {}
	return {"idx": best_id, "species": best_species, "distance": best_distance}


## --- harvest / uproot / corruption ---------------------------------------

## Cut biomass but keep the roots: the patch stays and regrows from `now`.
## Pure plan for one harvest. No member is touched: the caller can validate the
## output stack first and only then call commit_harvest(), which makes the
## biomass cut and the item output a single all-or-nothing work cycle.
## A planted seed uses the same biological and historical channels as a wild seed.
static func can_sow_berry(data: Object, local: Vector2i) -> bool:
	var idx: int = cell_index(local)
	return idx >= 0 and int(data.corruption[idx]) == 0 \
		and int(data.plant_type[idx]) == TypesScript.NONE \
		and TypesScript.suitability(TypesScript.BERRY_BUSH, int(data.tiles[idx])) > 0.0 \
		and not bool(data.call("has_tree", local)) \
		and int(data.call("get_surface_ore_remaining", local)) == 0


static func sow_berry(data: Object, local: Vector2i, now: float) -> Dictionary:
	if not is_finite(now) or now < 0.0 or not can_sow_berry(data, local):
		return {"ok": false, "reason": "Unsuitable planting ground"}
	var idx: int = cell_index(local)
	var logged: Dictionary = data.call("record_plant_history_event", now, idx, HISTORY_SOW_BERRY)
	if not bool(logged.get("ok", false)):
		return logged
	apply_history_event(data, logged["event"])
	data.modified = true
	return {"ok": true}


static func prepare_harvest(data: Object, local: Vector2i, amount: float, now: float) -> Dictionary:
	var idx: int = cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "out of range"}
	if not is_finite(amount) or amount <= 0.0:
		return {"ok": false, "reason": "amount must be positive"}
	if int(data.corruption[idx]) != 0:
		return {"ok": false, "reason": "corrupted"}
	var species: int = int(data.plant_type[idx])
	if species == TypesScript.NONE:
		return {"ok": false, "reason": "no plant"}
	if not TypesScript.is_harvestable(species):
		return {"ok": false, "reason": "not harvestable"}
	var biomass: float = float(data.plant_biomass[idx])
	if biomass <= 0.0:
		return {"ok": false, "reason": "no biomass"}
	var taken: float = minf(amount, biomass)
	# MVP-04A: the species, not the caller, decides which real item is produced.
	# WILD keeps plant.material; BERRY_BUSH produces food.berry. Both use the
	# same integer/remainder rule, and the biomass cut is still committed only
	# after the output stack write succeeds.
	return {
		"ok": true,
		"idx": idx,
		"species": species,
		"taken": taken,
		"biomass": biomass,
		"now": now,
		"item_type_id": ItemTypesScript.harvest_item_id(species),
		"item_count": ItemTypesScript.harvest_output(species, taken),
	}


## Apply a plan previously returned by prepare_harvest(). No validation repeats
## here on purpose: the only caller is the commit path, so a failed output write
## cannot leave the plant half-harvested.
static func commit_harvest(data: Object, plan: Dictionary) -> Dictionary:
	var idx: int = int(plan.get("idx", -1))
	if idx < 0 or idx >= CELL_COUNT:
		return {"ok": false, "reason": "invalid harvest plan"}
	var taken: float = float(plan.get("taken", 0.0))
	var biomass: float = float(plan.get("biomass", 0.0))
	var species: int = int(plan.get("species", 0))
	data.plant_biomass[idx] = biomass - taken
	# Roots survive the harvest, so the recovery clock restarts from this moment.
	data.plant_flags[idx] = int(data.plant_flags[idx]) | TypesScript.FLAG_ROOTS
	data.plant_updated[idx] = float(plan.get("now", 0.0))
	data.modified = true
	data.ecology_dirty = true
	_record_history_event(data, float(plan.get("now", 0.0)), idx, HISTORY_HARVEST, taken)
	return {
		"ok": true,
		"species": species,
		"taken": taken,
		"biomass": biomass - taken,
		"max_biomass": TypesScript.max_biomass(species),
		"roots": true,
		"item_type_id": str(plan.get("item_type_id", "")),
		"item_count": int(plan.get("item_count", 0)),
	}


## `item_commit` is an optional Callable(local, item_count[, item_type_id]) ->
## Dictionary returning {"ok": bool}. A three-argument callback receives the
## species-derived item id and is what the gameplay path uses; the original
## two-argument form is still accepted so older ecology tests and callers that
## deliberately hard-code plant.material keep working. A bare 4-argument call
## keeps the "cut only, no item" behaviour for ecology unit tests.
static func harvest(data: Object, local: Vector2i, amount: float, now: float, item_commit: Callable = Callable()) -> Dictionary:
	var plan: Dictionary = prepare_harvest(data, local, amount, now)
	if not bool(plan.get("ok", false)):
		return plan
	var item_count: int = int(plan.get("item_count", 0))
	var item_id: String = str(plan.get("item_type_id", ""))
	var committed: bool = false
	var written: Dictionary = {}
	if item_count > 0 and item_commit.is_valid():
		if item_commit.get_argument_count() >= 3:
			written = item_commit.call(local, item_count, item_id)
		else:
			written = item_commit.call(local, item_count)
		if not bool(written.get("ok", false)):
			return {"ok": false, "reason": "item output rejected: %s" % str(written.get("reason", ""))}
		committed = true
	var result: Dictionary = commit_harvest(data, plan)
	result["items_committed"] = committed
	result["stack_ids"] = written.get("added", []) if committed else []
	return result


## Uproot a patch: biomass, roots and the local ability to recover all go away.
## Unlike a harvest, this destroys the plant without any item output.
static func clear_patch(data: Object, local: Vector2i, now: float = -1.0) -> Dictionary:
	var idx: int = cell_index(local)
	if idx < 0:
		return {"ok": false, "reason": "out of range"}
	var species: int = int(data.plant_type[idx])
	if species == TypesScript.NONE:
		return {"ok": false, "reason": "no plant"}
	if not TypesScript.is_clearable(species):
		return {"ok": false, "reason": "not clearable"}
	var lost: float = float(data.plant_biomass[idx])
	_wipe(data, idx)
	data.modified = true
	data.ecology_dirty = true
	if is_finite(now) and now >= 0.0:
		_record_history_event(data, now, idx, HISTORY_CLEAR)
	return {"ok": true, "species": species, "biomass_lost": lost}


## Apply corruption over a square radius, clearing plants in the SAME call.
## One atomic state change, because a world where the corruption marker exists
## but the plants are still there would contradict the rule the player sees.
static func apply_corruption(data: Object, center: Vector2i, radius: int, now: float = -1.0) -> Dictionary:
	var cleared: int = 0
	var trees_cleared: int = 0
	var cells: int = 0
	var biomass_lost: float = 0.0
	var r: int = maxi(0, radius)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var idx: int = cell_index(Vector2i(center.x + dx, center.y + dy))
			if idx < 0:
				continue
			cells += 1
			if int(data.plant_type[idx]) != TypesScript.NONE:
				biomass_lost += float(data.plant_biomass[idx])
				_wipe(data, idx)
				cleared += 1
			var was_corrupted: bool = int(data.corruption[idx]) != 0
			data.corruption[idx] = 1
			if not was_corrupted and is_finite(now) and now >= 0.0:
				_record_history_event(data, now, idx, HISTORY_CORRUPTION)
			# Same rule as plants: a corrupted cell can hold no tree, and a
			# cleared tree leaves no roots to recover after the event.
			if data.get("tree_id") != null and TreeEcologyScript.clear_for_corruption(data, idx):
				trees_cleared += 1
	data.modified = true
	data.ecology_dirty = true
	return {
		"ok": true,
		"cells": cells,
		"plants_cleared": cleared,
		"trees_cleared": trees_cleared,
		"biomass_lost": biomass_lost,
		"dropped": 0,
	}


## --- serialization helpers ------------------------------------------------

## Sparse ecology summary used by the save verifier and the tests.
static func count_plants(data: Object) -> int:
	var n: int = 0
	for idx in CELL_COUNT:
		if int(data.plant_type[idx]) != TypesScript.NONE:
			n += 1
	return n


static func count_corrupted(data: Object) -> int:
	var n: int = 0
	for idx in CELL_COUNT:
		if int(data.corruption[idx]) != 0:
			n += 1
	return n


## Stable signature of a chunk's ecology, used by determinism tests. Two chunks
## generated in different orders (or on different threads) must hash the same.
static func signature(data: Object) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data.plant_type)
	ctx.update(data.plant_biomass.to_byte_array())
	ctx.update(data.plant_flags)
	ctx.update(data.corruption)
	return ctx.finish().hex_encode()


## Recording, snapshot decoding and archive read-back must accept the same events.
static func is_history_kind(kind: int) -> bool:
	return kind in [HISTORY_GRAZE, HISTORY_HARVEST, HISTORY_CLEAR, HISTORY_CORRUPTION, HISTORY_SOW_BERRY]
