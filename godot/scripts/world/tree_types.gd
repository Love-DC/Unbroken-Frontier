class_name TreeTypes
extends RefCounted

## Issue #34-A: central constants for the first real wood loop.
##
## Trees are NOT a new plant species. The Issue #21 plant layer keeps its single
## WILD species and its own channels untouched; trees live in four small parallel
## channels on ChunkData. That keeps the existing ecology regression signatures
## byte-for-byte stable while still reusing the same design rules: deterministic
## per-cell generation, root-driven recovery, and corrupted ground is empty.
##
## Identity is a stable integer derived from (world seed, absolute world tile).
## It is never a Node id, an array index or a load counter, so a chunk can be
## unloaded, reloaded, saved and restarted without changing which tree it is.

## Version of the sparse tree record inside the ecology payload. Absent in a
## pre-Issue-34 save; such a save regenerates the deterministic baseline.
const SCHEMA_VERSION: int = 1

const TERRAIN_FOREST: int = 3

const TREE_NONE: int = 0
const TREE_FOREST: int = 1

## Growth is one byte per cell. 0 means a cut stump; ROOT_FLAG keeps it able to
## recover. GROWTH_MATURE is the first stage that can be felled for a full yield.
const GROWTH_MAX: int = 100
const GROWTH_MATURE: int = 70
const FLAG_ROOTS: int = 1
const REGROW_PER_SECOND: float = 0.6

## Separated from the terrain, plant, ore and corruption seeds on purpose.
const SEED_TREE_DISTRIBUTION: int = 78011
const TREE_FREQUENCY: float = 0.055
const TREE_DENSITY: float = 0.28
const TREE_SALT_ID: int = 31
const TREE_SALT_GROWTH: int = 37
const TREE_SALT_DENSITY: int = 41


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


static func stable_key(wx: int, wy: int) -> String:
	return "tree:%d,%d" % [wx, wy]


static func is_valid_id(id: int) -> bool:
	return id > 0 and id <= 0x7FFFFFFF
