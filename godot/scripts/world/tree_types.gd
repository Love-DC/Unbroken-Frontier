class_name TreeTypes
extends RefCounted

## Issue #34-A: central constants for the first real wood loop.
##
## Trees are NOT a new plant species. The Issue #21 plant layer keeps its single
## WILD species and its own channels untouched; trees live in four small parallel
## channels on ChunkData. That keeps the existing ecology regression signatures
## byte-for-byte stable while still reusing the same design rules: deterministic
## per-cell generation, seed-driven establishment, and corrupted ground is empty.
##
## Identity is a stable integer derived from (world seed, absolute world tile).
## It is never a Node id, an array index or a load counter, so a chunk can be
## unloaded, reloaded, saved and restarted without changing which tree it is.

## Version of the sparse tree record inside the ecology payload.
##
## 1: `trees` only. Dispersal was evaluated once per catch-up at the caller's
##    world time, so the chunk had no persistent slice cursor; a chunk that was
##    unloaded while the world ran skipped every slice in between.
## 2: adds `tree_cursor`, the world time of the next unprocessed dispersal
##    slice. The cursor is what makes a reload replay the slices it missed
##    instead of jumping to the current moment. A version 2 payload without a
##    cursor is a broken file, never "a chunk with no history".
##
## Absent in a pre-Issue-34 save; such a save rebuilds the deterministic
## baseline against that save's own corruption and terrain channels.
const SCHEMA_VERSION: int = 2
## Last format that carried trees without a dispersal cursor. Accepted only
## through the explicit v1 migration rule in ChunkData.deserialize_ecology().
const LEGACY_SCHEMA_VERSION: int = 1

const TERRAIN_FOREST: int = 3

const TREE_NONE: int = 0
const TREE_FOREST: int = 1

## Growth is one byte per cell. `TREE_NONE` is genuinely empty ground: chopping
## removes the individual (id, growth, roots and clock together). A new tree is
## established only from a live mature seed source, starts as a seedling and
## grows from there -- a felled tree never resurrects from its own old cell.
const GROWTH_MAX: int = 100
const GROWTH_MATURE: int = 70
const GROWTH_SEEDLING: int = 5
# Display-only stages. The mature boundary is still the existing ecology rule.
const VISUAL_YOUNG_START: int = 25
const VISUAL_MATURE: int = 1
const VISUAL_STUMP: int = 2
const VISUAL_SEEDLING: int = 3
const VISUAL_YOUNG: int = 4


static func visual_stage(growth: int) -> int:
	if growth <= 0:
		return VISUAL_STUMP
	if growth < VISUAL_YOUNG_START:
		return VISUAL_SEEDLING
	if growth < GROWTH_MATURE:
		return VISUAL_YOUNG
	return VISUAL_MATURE

const FLAG_ROOTS: int = 1
## Growth of a *living* tree only. There is deliberately no stump regrow rate.
const GROWTH_PER_SECOND: float = 0.6

## Deterministic establishment runs on fixed ecological slices, never per frame
## and never per load. Slice k covers (k*INTERVAL, (k+1)*INTERVAL] and is
## identified by its index alone, so the outcome is reproducible from
## (state, slice index). The time slice is the only clock dispersal uses: the
## wall-clock moment of a catch-up never enters the hash.
##
## The seed neighbourhood is a world-space square, not a chunk-shaped one: a
## mature tree one tile across a chunk border seeds the edge of its neighbour.
## That is why the query takes absolute world tiles.
const ESTABLISHMENT_INTERVAL: float = 20.0
const ESTABLISHMENT_CHANCE: float = 0.55
const SEED_SOURCE_RADIUS: int = 1

## Separated from the terrain, plant, ore and corruption seeds on purpose.
const SEED_TREE_DISTRIBUTION: int = 78011
const TREE_FREQUENCY: float = 0.055
const TREE_DENSITY: float = 0.28
const TREE_SALT_ID: int = 31
const TREE_SALT_GROWTH: int = 37
const TREE_SALT_DENSITY: int = 41
const TREE_SALT_ESTABLISH: int = 43
const TREE_SALT_SEEDLING_ID: int = 47


## Same 32-bit integer mix as PlantEcology. Duplicated (instead of preloading
## PlantEcology) so PlantEcology may call TreeEcology from apply_corruption()
## without creating a preload cycle. Both modules must stay byte-compatible.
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


static func roll(seed: int, x: int, y: int, salt: int) -> float:
	return float(hash4(seed, x, y, salt)) / 4294967296.0


## Non-zero positive int32. The remapping of 0 is deterministic and keeps 0
## reserved for "no tree" in the packed channel.
static func stable_id(seed: int, wx: int, wy: int) -> int:
	var id: int = hash4(seed, wx, wy, TREE_SALT_ID) & 0x7FFFFFFF
	return 1 if id == 0 else id


## A tree established from seed dispersal is a DIFFERENT individual from the
## baseline tree that once occupied the same cell. Folding the establishment
## slice into the hash gives it a stable identity that is reproducible from
## (seed, absolute tile, world time) yet cannot be mistaken for the felled id.
static func seedling_id(seed: int, wx: int, wy: int, at: float) -> int:
	var slice: int = int(floor(maxf(0.0, at) / ESTABLISHMENT_INTERVAL)) & 0x7FFFFFFF
	var baseline: int = stable_id(seed, wx, wy)
	var salt: int = TREE_SALT_SEEDLING_ID
	var id: int = baseline
	for i in 8:
		id = hash4(seed ^ (slice + i), wx, wy, salt + i) & 0x7FFFFFFF
		if id != 0 and id != baseline:
			return id
	return 2 if baseline == 1 else 1


## Slice index of an absolute world time. Slice k is processed at
## t = (k+1)*ESTABLISHMENT_INTERVAL, so the cursor always sits on a boundary.
static func slice_index_at(at: float) -> int:
	return int(floor(maxf(0.0, at) / ESTABLISHMENT_INTERVAL)) & 0x7FFFFFFF


## Largest slice boundary <= `at`. The dispersal cursor is always one of these,
## which is what makes "cursor + INTERVAL" the next slice time.
static func slice_boundary(at: float) -> float:
	return floor(maxf(0.0, at) / ESTABLISHMENT_INTERVAL) * ESTABLISHMENT_INTERVAL


static func establishment_salt_for_slice(slice_index: int) -> int:
	return TREE_SALT_ESTABLISH + (maxi(0, slice_index) % 1000003)


## Salt of the slice that ENDS at `at`. Kept for callers that only know a time;
## the replay loop passes the slice index directly to avoid a float round-trip.
static func establishment_salt(at: float) -> int:
	return establishment_salt_for_slice(slice_index_at(at))


static func stable_key(wx: int, wy: int) -> String:
	return "tree:%d,%d" % [wx, wy]


static func is_valid_id(id: int) -> bool:
	return id > 0 and id <= 0x7FFFFFFF
