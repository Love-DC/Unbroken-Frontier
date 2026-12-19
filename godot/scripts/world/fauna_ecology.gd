class_name FaunaEcology
extends RefCounted

## Wild herbivore rules for Issue #82.
##
## Everything in this file is a pure function of (chunk fauna state, absolute
## world coordinate, world seed, simulation time) plus a terrain lookup callback
## for the one step an animal takes. There is no global RNG, no Node, no camera
## state and no load order: that is what makes the population reproducible across
## chunk unload/reload, worker-thread generation order and process restarts.
##
## The state lives on the ChunkData-shaped object the caller hands in
## (`fauna_animals` + `fauna_next_update`), exactly like the plant layer: one
## authoritative sparse channel, no second inventory, no per-individual AI Node.
##
## Time is stepped in fixed ecological slices. A slice is deterministic from
## (state, slice index, seed), so two worlds with the same state and the same
## world time produce the same result -- regardless of which chunk was loaded
## first. A long unobserved gap is replayed in bounded slices and its remaining
## work is kept as a persisted backlog, so grazing, breeding and death are the
## same deterministic events they would have been in an observed chunk.

const TypesScript = preload("res://scripts/world/fauna_types.gd")
const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")

const CHUNK_SIZE: int = 32
const CELL_COUNT: int = CHUNK_SIZE * CHUNK_SIZE

## Persisted schema of one chunk's fauna payload. A save that carries the root
## fauna marker must decode every record as a whole; an older save has no marker
## and gets one deterministic baseline instead.
const SCHEMA_VERSION: int = 1
## Version of the *distribution/behaviour* algorithm. It is persisted next to the
## schema so a tuning change cannot be mistaken for a format change, and a
## mismatch is refused instead of silently reshaping an existing population.
const GENERATOR_VERSION: int = 1

## A slice is the smallest unit of animal time. Ten seconds is short enough that
## grazing and a one-tile step look continuous in play, and long enough that the
## per-tick budget covers the whole active area instead of needing a per-frame AI.
const SLICE_SECONDS: float = 10.0
## A transferred animal occupies its destination immediately, but resumes AI on the next slice.
const TRANSFER_ARRIVAL_OFFSET: float = 0.001
## Per-chunk slices one tick may run. Two slices per tick is the shipped bound;
## the tests use the same number, so "bounded" is measured, not asserted.
const MAX_SLICES_PER_TICK: int = 2
## Kept as a documented constant for older callers and evidence: a gap larger
## than this is no longer collapsed into a closed-form jump. The same bounded
## slice replay is used for every gap, with the remaining work kept as backlog.
const MAX_FINE_WINDOW: float = 30.0

## Noise seed offset for the baseline distribution, distinct from terrain/ore/
## plant seeds.
const SEED_FAUNA: int = 78101

## ID layout: `f:<species>:<birth_wx>:<birth_wy>:<birth_ms>:<ordinal>`.
## The birth tile and the birth instant are part of the identity, so a reload
## cannot renumber an individual and two animals born in different places at the
## same moment cannot share an id. The ordinal disambiguates two births on the
## same tile in the same millisecond.
const ID_NAMESPACE: String = "f"
const ID_FIELDS: int = 6
const ORDINAL_LIMIT: int = 1000000

## The birth instant is a millisecond count taken from world seconds, so it grows
## for as long as the colony exists: a sandbox save passes the old
## 1,000,000,000 ms ceiling (about 11.6 days of world time) without anyone doing
## anything unusual. A generator must never be able to produce an id its own
## parser rejects, so the field is bounded by what it actually is -- a 64-bit
## signed integer -- and nothing else. `INT64_MAX_MS` documents that bound; it is
## not a tuning knob.
const INT64_MAX_MS: int = 9223372036854775807

## Fixed payload row width. Row arrays keep the sparse record small, the same way
## the plant payload does, and every field is validated on the way back in.
const RECORD_FIELDS: int = 13


## --- deterministic hashing ------------------------------------------------

static func hash4(a: int, b: int, c: int, d: int) -> int:
	return PlantEcologyScript.hash4(a, b, c, d)


## 0.0 <= roll < 1.0 from four integers (seed, x, y, salt). Shared with the plant
## layer so both distributions use one well-defined integer hash.
static func roll(seed: int, x: int, y: int, salt: int) -> float:
	return PlantEcologyScript.roll(seed, x, y, salt)


static func animal_id(species: int, birth_wx: int, birth_wy: int, birth_ms: int, ordinal: int) -> String:
	return "%s:%d:%d:%d:%d:%d" % [ID_NAMESPACE, species, birth_wx, birth_wy, birth_ms, ordinal]


## Strict id parse. Returns {"ok": false, "reason": ...} for anything that is not
## exactly the documented shape, because an id that is merely "looks close" would
## be a second species of identity.
static func parse_id(value: Variant) -> Dictionary:
	if not (value is String):
		return {"ok": false, "reason": "id is not a string"}
	var text: String = str(value)
	var parts: PackedStringArray = text.split(":")
	if parts.size() != ID_FIELDS:
		return {"ok": false, "reason": "id has %d fields" % parts.size()}
	if parts[0] != ID_NAMESPACE:
		return {"ok": false, "reason": "unknown id namespace"}
	for i in range(1, ID_FIELDS):
		if not parts[i].is_valid_int():
			return {"ok": false, "reason": "id field %d is not an integer" % i}
	var species: int = int(parts[1])
	if not TypesScript.is_valid(species):
		return {"ok": false, "reason": "id species out of range"}
	# Length guard before the conversion: `String.is_valid_int()` accepts literals
	# that do not fit, and converting them makes the engine log an error and
	# silently wrap or clamp. Nineteen digits is the widest int64 decimal.
	if parts[4].length() > 19:
		return {"ok": false, "reason": "id birth time does not fit in 64 bits"}
	var wx: int = int(parts[2])
	var wy: int = int(parts[3])
	var birth_ms: int = int(parts[4])
	var ordinal: int = int(parts[5])
	if wx < -2147483648 or wx > 2147483647 or wy < -2147483648 or wy > 2147483647:
		return {"ok": false, "reason": "id birth tile outside int32"}
	# A birth instant is a non-negative 64-bit millisecond count and nothing more:
	# there is no lifetime cap, because an id the generator can produce must always
	# be an id this parser accepts. The canonical round-trip catches what the range
	# check cannot -- a literal that wraps to INT64_MIN is caught by the sign test,
	# but one that clamps to INT64_MAX would otherwise pass as a legal far-future
	# birth. `animal_id()` writes with %d, so a second spelling of the same number
	# would be a second way to name one individual.
	if birth_ms < 0 or birth_ms > INT64_MAX_MS:
		return {"ok": false, "reason": "id birth time out of range"}
	if str(birth_ms) != parts[4]:
		return {"ok": false, "reason": "id birth time is not a canonical int64"}
	if ordinal < 1 or ordinal > ORDINAL_LIMIT:
		return {"ok": false, "reason": "id ordinal out of range"}
	return {
		"ok": true, "reason": "", "species": species,
		"birth_wx": wx, "birth_wy": wy, "birth_ms": birth_ms, "ordinal": ordinal,
	}


static func is_valid_id(value: Variant) -> bool:
	return bool(parse_id(value).get("ok", false))


## Stable integer derived from the parsed id parts only -- never from
## `String.hash()`, whose value is an engine implementation detail.
static func id_hash(animal: Dictionary) -> int:
	var parsed: Dictionary = parse_id(animal.get("id", ""))
	if not bool(parsed.get("ok", false)):
		return 0
	return hash4(
		int(parsed["birth_ms"]) ^ (int(parsed["ordinal"]) * 2654435761),
		int(parsed["birth_wx"]), int(parsed["birth_wy"]), int(parsed["species"]))


## --- baseline distribution -------------------------------------------------

## Fill a never-simulated chunk with its deterministic baseline population.
##
## Pure function of (seed, absolute coordinate): the same world always gets the
## same individuals with the same ids and sexes, no matter which chunk was
## generated first. These are the t=0 founders, not a ready-made adult herd:
## their age and any descendants are derived by replaying ecology slices from
## the world origin, the same way PlantEcology/TreeEcology derive a late-seen
## area from their own t=0 baseline.
##
## Bounded by MAX_ANIMALS_PER_CHUNK: the cell walk stops once the cap is reached,
## so a future tuning pass cannot turn one slice into an unbounded loop.
static func baseline_animals(data: Object, seed: int, at_time: float = 0.0,
		baseline_data: Object = null) -> int:
	var source: Object = data if baseline_data == null else baseline_data
	if data == null or source == null or source.coord != data.coord \
			or not is_finite(at_time) or at_time < 0.0 \
			or not (data.get("fauna_animals") is Array):
		return 0
	var source_tiles: PackedByteArray = source.get("tiles") as PackedByteArray
	var source_corruption: PackedByteArray = source.get("corruption") as PackedByteArray
	if source_tiles.size() != CHUNK_SIZE * CHUNK_SIZE \
			or source_corruption.size() != CHUNK_SIZE * CHUNK_SIZE:
		return 0
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var spawned := _baseline_species(data, source_tiles, source_corruption, origin, seed, at_time,
			TypesScript.HERBIVORE, 0, TypesScript.MAX_ANIMALS_PER_CHUNK)
	for species in TypesScript.extension_species_ids():
		# The same bounded spawn path is used for a community species, and
		# built-in placement and cap are never re-prioritised by the fixture.
		if spawned < TypesScript.MAX_ANIMALS_PER_CHUNK:
			spawned += _baseline_species(data, source_tiles, source_corruption, origin, seed, at_time,
					species, species * 16, 1)
	return spawned


static func _baseline_species(data: Object, source_tiles: PackedByteArray,
		source_corruption: PackedByteArray, origin: Vector2i, seed: int, at_time: float,
		species: int, salt_offset: int, budget: int) -> int:
	var spawned := 0
	for ly in CHUNK_SIZE:
		for lx in CHUNK_SIZE:
			if spawned >= budget:
				return spawned
			var idx: int = ly * CHUNK_SIZE + lx
			if int(source_corruption[idx]) != 0:
				continue
			var terrain: int = int(source_tiles[idx])
			if not TypesScript.terrain_habitable(species, terrain):
				continue
			# Patchy, not salt and pepper: the same low-frequency decision the
			# plant layer uses, with its own salt, so wildlife sits in the
			# vegetation rather than on every suitable cell.
			var density: float = TypesScript.density(species) \
				* TypesScript.suitability(species, terrain)
			if roll(seed, origin.x + lx, origin.y + ly, SEED_FAUNA + salt_offset + 1) >= density:
				continue
			if species != TypesScript.HERBIVORE and not animal_at(data, origin + Vector2i(lx, ly)).is_empty():
				continue
			var sex: int = TypesScript.SEX_MALE if roll(seed, origin.x + lx, origin.y + ly, SEED_FAUNA + salt_offset + 2) >= 0.5 else TypesScript.SEX_FEMALE
			# Seed-derived juvenile age; maturity is earned through simulated slices.
			var age: float = TypesScript.mature_age(species) \
				* roll(seed, origin.x + lx, origin.y + ly, SEED_FAUNA + salt_offset + 3)
			data.call("fauna_append", {
				"id": animal_id(species, origin.x + lx, origin.y + ly, 0, 1),
				"species": species,
				"sex": sex,
				"age": age,
				"pos": [origin.x + lx, origin.y + ly],
				"hunger": 0.0,
				"condition": 1.0,
				"phase": TypesScript.PHASE_IDLE,
				"breed_started": 0.0,
				"partner": "",
				"cooldown_until": 0.0,
				"updated": at_time,
			})
			spawned += 1
	return spawned


## --- queries ---------------------------------------------------------------

## The stored clock of one chunk, read through Object.get (one argument) and
## normalised to a float. -1 means "never simulated here".
static func _cursor_of(data: Object) -> float:
	var value: Variant = data.get("fauna_next_update")
	if value == null:
		return -1.0
	if not (value is int or value is float):
		return -1.0
	return float(value)


static func count(data: Object) -> int:
	if data == null or not (data.get("fauna_animals") is Array):
		return 0
	return (data.get("fauna_animals") as Array).size()

## Population present by a historical slice; later arrivals do not consume its cap.
static func _count_at(data: Object, slice_time: float) -> int:
	var total: int = 0
	if data == null or not (data.get("fauna_animals") is Array):
		return total
	for animal_v in (data.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		if bool(animal.get("_dead", false)) or bool(animal.get("_leaving", false)):
			continue
		# A just-landed individual is not simulated again on its arrival
		# slice, but it already occupies population capacity in that slice.
		# Only arrivals from a later slice are excluded.
		if float(animal.get("updated", 0.0)) > slice_time + TRANSFER_ARRIVAL_OFFSET + 0.0001:
			continue
		total += 1
	return total


## True when this record has ever been simulated. The cursor is the fact: a
## negative clock means "nobody has observed this chunk yet", which is exactly
## when the deterministic baseline is owed.
static func is_simulated(data: Object) -> bool:
	return data != null and _cursor_of(data) >= 0.0


## First observation of a chunk: give it its deterministic t=0 baseline and set
## the cursor to the ecological origin, NOT to `now`. The history owed between t=0
## and the current world time is replayed in bounded slices by advance(); a late
## arrival must not conjure a fully grown herd. `now` is kept in the signature
## because both callers observe the world at that moment, but it is deliberately
## not the cursor: the cursor names simulated time, not discovery time.
##
## This lives here, not inside `advance()`, because two callers need the same
## rule. `advance()` calls it on its own first observation, and a cross-chunk
## transfer calls it before landing: an individual that arrives before the chunk
## has ever ticked must not silently suppress the base population -- the record
## would then read "simulated with one animal" forever, which is indistinguishable
## from a chunk whose wildlife really died out.
##
## A record that already holds individuals but has no clock (only reachable from
## an older payload that was written that way) keeps them: they are the
## population, and adding a baseline on top would breach the per-chunk bound.
static func ensure_initialized(data: Object, now: float, seed: int,
		baseline_data: Object = null) -> int:
	if data == null or is_simulated(data) or not is_finite(now) or now < 0.0:
		return 0
	var added: int = 0
	if count(data) == 0:
		added = baseline_animals(data, seed, 0.0, baseline_data)
	data.set("fauna_next_update", 0.0)
	data.set("ecology_dirty", true)
	return added


static func cell_index(local: Vector2i) -> int:
	if local.x < 0 or local.y < 0 or local.x >= CHUNK_SIZE or local.y >= CHUNK_SIZE:
		return -1
	return local.y * CHUNK_SIZE + local.x


## The individual standing on one local cell, or {} when the cell is free.
## Several animals may share a tile only if a transfer put them there; the view
## picks the first by stable id so the drawing is deterministic too.
static func animal_at(data: Object, world_tile: Vector2i) -> Dictionary:
	if data == null or not (data.get("fauna_animals") is Array):
		return {}
	var best: Dictionary = {}
	var best_id: String = ""
	for animal_v in (data.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		var pos: Array = animal.get("pos", [])
		if pos.size() != 2:
			continue
		# Positions are absolute world tiles (identity is world-space), so this
		# lookup takes a world tile -- never a chunk-local index.
		if int(pos[0]) != world_tile.x or int(pos[1]) != world_tile.y:
			continue
		var id: String = str(animal.get("id", ""))
		if best.is_empty() or id < best_id:
			best = animal
			best_id = id
	return best


## Harvest exactly the live individual chosen by the command. This is one
## synchronous chunk transaction, not a debug removal or a natural death.
static func harvest_wild_game(data: Object, world_tile: Vector2i, expected_id: String) -> Dictionary:
	if data == null or not is_valid_id(expected_id):
		return {"ok": false}
	var animal := animal_at(data, world_tile)
	if animal.is_empty() or str(animal.get("id", "")) != expected_id \
			or not is_mature(animal) or bool(animal.get("_dead", false)) \
			or bool(animal.get("_leaving", false)):
		return {"ok": false}
	var drop := TypesScript.hunt_drop(int(animal.get("species", 0)))
	if drop.is_empty():
		return {"ok": false}
	var coord: Vector2i = data.get("coord")
	var local: Vector2i = world_tile - coord * CoordsScript.CHUNK_SIZE
	var added: Dictionary = data.call("add_ground_items", local, str(drop.item), int(drop.count))
	if not bool(added.get("ok", false)):
		return added
	# Ground insertion above is validated and cannot be partially applied.
	# Reap immediately, also clearing any breeding relationship to this ID.
	animal["_dead"] = true
	_reap(data, _cursor_of(data))
	data.set("ecology_dirty", true)
	added["item_type_id"] = drop.item
	added["count"] = drop.count
	return added


static func is_mature(animal: Dictionary) -> bool:
	var species: int = int(animal.get("species", 0))
	return float(animal.get("age", 0.0)) >= TypesScript.mature_age(species)


## Stable signature of a chunk's population, used by determinism tests.
static func signature(data: Object) -> String:
	var rows: Array = []
	for animal_v in (data.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		var pos: Array = animal.get("pos", [0, 0])
		rows.append("%s|%d|%d|%.4f|%.4f|%d|%.4f|%d|%.4f" % [
			str(animal.get("id", "")), int(animal.get("sex", 0)),
			int(pos[0]), float(animal.get("condition", 0.0)),
			float(animal.get("hunger", 0.0)), int(animal.get("phase", 0)),
			float(animal.get("cooldown_until", 0.0)), int(animal.get("age", 0)),
			float(animal.get("breed_started", 0.0)),
		])
	rows.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	# HashingContext refuses a zero-length update. An empty herd is a legal and
	# meaningful state ("simulated, nothing alive"), so it gets its own stable
	# digest instead of a "Condition len == 0" engine error on every call.
	if rows.is_empty():
		ctx.update("<empty>".to_utf8_buffer())
	else:
		ctx.update("\n".join(rows).to_utf8_buffer())
	return ctx.finish().hex_encode()


## --- serialization ---------------------------------------------------------

static func serialize(data: Object) -> Dictionary:
	var rows: Array = []
	var animals: Array = (data.get("fauna_animals") as Array)
	var ordered: Array = animals.duplicate()
	ordered.sort_custom(_animal_sort)
	for animal_v in ordered:
		var animal: Dictionary = animal_v as Dictionary
		var pos: Array = animal.get("pos", [0, 0])
		rows.append([
			str(animal.get("id", "")), int(animal.get("species", 0)),
			int(animal.get("sex", 0)), float(animal.get("age", 0.0)),
			int(pos[0]), int(pos[1]), float(animal.get("hunger", 0.0)),
			float(animal.get("condition", 0.0)), int(animal.get("phase", 0)),
			float(animal.get("breed_started", 0.0)), str(animal.get("partner", "")),
			float(animal.get("cooldown_until", 0.0)), float(animal.get("updated", 0.0)),
		])
	var coord: Vector2i = data.get("coord")
	return {
		"version": SCHEMA_VERSION,
		"generator_version": GENERATOR_VERSION,
		# The owning chunk repeats its own coordinate inside the payload. The
		# decoder uses it to prove every individual really sits on the chunk it
		# is stored on; a record whose block disagrees with the record's
		# coordinate is a split-ownership bug, not a save to salvage.
		"origin": [coord.x, coord.y],
		"next_update": _cursor_of(data),
		"animals": rows,
	}


## Legacy-migration helper: turn a record produced by the current serializer into
## the shape a pre-fauna build actually wrote. Those files carry no fauna block
## at all and no root marker either, so migration fixtures must strip it instead
## of hand-editing the payload.
static func strip_fauna_channel(record: Dictionary) -> Dictionary:
	var copy: Dictionary = record.duplicate(true)
	var ecology: Variant = copy.get("ecology")
	if ecology is Dictionary:
		(ecology as Dictionary).erase("fauna")
	return copy


## Strict decode of one chunk's fauna payload. Everything is validated into
## temporaries first, so a rejected payload never leaves the chunk half-written.
##
## The rules that make the record trustworthy: one identity per individual, every
## position inside the owning chunk (a record that claims a neighbour's tile is a
## split-ownership bug, not a save to salvage), a legal sex/phase/partner
## triangle, bounded hunger/condition/age, and a population inside the bound.
##
## Returns the decoded state as `{"animals": Array[Dictionary], "next_update":
## float}`, or null when the payload is not a legal fauna block. Callers stage it
## and only then write it, so a rejected payload never leaves a half-written
## chunk behind.
static func decode(record: Variant, origin: Vector2i, saved_world_time: float = -1.0) -> Variant:
	if not (record is Dictionary):
		return null
	var payload: Dictionary = record as Dictionary
	var version: Variant = payload.get("version", null)
	if not (version is int or version is float):
		return null
	if int(version) != SCHEMA_VERSION:
		return null
	var raw_generator: Variant = payload.get("generator_version", GENERATOR_VERSION)
	if not (raw_generator is int or raw_generator is float):
		return null
	if int(raw_generator) != GENERATOR_VERSION:
		return null
	var raw_origin: Variant = payload.get("origin", null)
	if not (raw_origin is Array):
		return null
	var origin_pair: Array = raw_origin as Array
	if origin_pair.size() != 2:
		return null
	var ox_v: Variant = _integral(origin_pair[0])
	var oy_v: Variant = _integral(origin_pair[1])
	if ox_v == null or oy_v == null:
		return null
	if int(ox_v) != origin.x or int(oy_v) != origin.y:
		return null
	# `origin` is the owning *chunk* coordinate (the same pair the record and the
	# save key carry), while every stored position is a world tile. The recorded
	# coordinate is therefore expanded here, once, into the tile rectangle the
	# positions must fall inside -- comparing tiles against the chunk index would
	# reject every legal payload with negative or large coordinates.
	var block_origin: Vector2i = CoordsScript.chunk_to_world_origin(Vector2i(int(ox_v), int(oy_v)))
	var raw_next: Variant = payload.get("next_update", -1.0)
	if not (raw_next is int or raw_next is float):
		return null
	var next_update: float = float(raw_next)
	if not is_finite(next_update) or next_update < -1.0:
		return null
	# A persisted ecology cursor cannot claim simulation beyond the world's
	# saved clock. Otherwise a corrupt/future cursor silently freezes this
	# chunk until world time catches up.
	if next_update >= 0.0 and is_finite(saved_world_time) and saved_world_time >= 0.0 \
			and next_update > saved_world_time + 0.0001:
		return null
	var raw: Variant = payload.get("animals", null)
	if not (raw is Array):
		return null
	var entries: Array = raw as Array
	if entries.size() > TypesScript.MAX_ANIMALS_PER_RECORD:
		return null

	var decoded: Array[Dictionary] = []
	var seen: Dictionary = {}
	for item in entries:
		if not (item is Array):
			return null
		var row: Array = item as Array
		if row.size() != RECORD_FIELDS:
			return null
		var parsed: Dictionary = parse_id(row[0])
		if not bool(parsed.get("ok", false)):
			return null
		var id: String = str(row[0])
		if seen.has(id):
			return null
		seen[id] = true
		var species_v: Variant = _integral(row[1])
		var sex_v: Variant = _integral(row[2])
		var phase_v: Variant = _integral(row[8])
		var x_v: Variant = _integral(row[4])
		var y_v: Variant = _integral(row[5])
		if species_v == null or sex_v == null or phase_v == null or x_v == null or y_v == null:
			return null
		var species: int = int(species_v)
		if species != int(parsed["species"]):
			# The id names the species; a record that disagrees with its own
			# identity would make the population un-auditable.
			return null
		var sex: int = int(sex_v)
		if sex != TypesScript.SEX_FEMALE and sex != TypesScript.SEX_MALE:
			return null
		var phase: int = int(phase_v)
		if phase < 0 or phase > TypesScript.MAX_PHASE:
			return null
		var wx: int = int(x_v)
		var wy: int = int(y_v)
		if wx < block_origin.x or wx >= block_origin.x + CHUNK_SIZE \
				or wy < block_origin.y or wy >= block_origin.y + CHUNK_SIZE:
			return null
		if not _is_number(row[3]) or not _is_number(row[6]) or not _is_number(row[7]) \
				or not _is_number(row[9]) or not _is_number(row[11]) or not _is_number(row[12]):
			return null
		var age: float = float(row[3])
		var hunger: float = float(row[6])
		var condition: float = float(row[7])
		var breed_started: float = float(row[9])
		var cooldown_until: float = float(row[11])
		var updated: float = float(row[12])
		if age < 0.0 or age > TypesScript.AGE_LIMIT:
			return null
		if hunger < 0.0 or hunger > TypesScript.HUNGER_LIMIT:
			return null
		if condition < 0.0 or condition > TypesScript.CONDITION_LIMIT:
			return null
		if breed_started < 0.0 or cooldown_until < 0.0 or updated < 0.0:
			return null
		if not (row[10] is String):
			return null
		var partner: String = str(row[10])
		if phase == TypesScript.PHASE_IDLE:
			if partner != "" or breed_started != 0.0:
				return null
		else:
			var partner_parsed: Dictionary = parse_id(partner)
			if not bool(partner_parsed.get("ok", false)):
				return null
			if partner == id:
				return null
		decoded.append({
			"id": id, "species": species, "sex": sex, "age": age,
			"pos": [wx, wy], "hunger": hunger, "condition": condition,
			"phase": phase, "breed_started": breed_started, "partner": partner,
			"cooldown_until": cooldown_until, "updated": updated,
		})

	# Mutual pairing: a breeding record must name a partner that names it back.
	for animal in decoded:
		if int(animal["phase"]) != TypesScript.PHASE_BREEDING:
			continue
		var partner_entry: Dictionary = {}
		for other in decoded:
			if str(other["id"]) == str(animal["partner"]):
				partner_entry = other
				break
		if partner_entry.is_empty():
			return null
		if int(partner_entry["phase"]) != TypesScript.PHASE_BREEDING:
			return null
		if str(partner_entry["partner"]) != str(animal["id"]):
			return null
		if int(partner_entry["sex"]) == int(animal["sex"]):
			return null
	if not decoded.is_empty() and next_update < 0.0:
		# "never simulated" is legal only for an empty chunk; a payload that
		# carries individuals must also carry the cursor that produced them.
		return null

	return {"animals": decoded, "next_update": next_update}


## Decode-then-apply. The staged result is only written after the whole block
## validated, so a corrupt payload cannot leave this chunk with the animals of a
## half-read record.
static func deserialize(data: Object, record: Variant, origin: Vector2i) -> bool:
	var staged: Variant = decode(record, origin)
	if not (staged is Dictionary):
		return false
	var result: Dictionary = staged as Dictionary
	data.set("fauna_animals", result.get("animals", []))
	data.set("fauna_next_update", float(result.get("next_update", -1.0)))
	return true


static func _is_number(value: Variant) -> bool:
	var t: int = typeof(value)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		return is_finite(float(value))
	return false


## JSON has one number type, so integer fields come back as floats. Accept an int
## or an exactly integral float, and refuse anything else instead of truncating.
static func _integral(value: Variant) -> Variant:
	var t: int = typeof(value)
	if t == TYPE_INT:
		return value
	if t == TYPE_FLOAT:
		var f: float = float(value)
		if is_finite(f) and f == floor(f):
			return int(f)
	return null


## --- update ---------------------------------------------------------------

## Advance one chunk's fauna to `now`, at most `max_slices` chronological
## slices. Any remaining backlog stays on the persisted cursor for later ticks.
##
## `ctx` carries the terrain lookup for the step that may cross a chunk border:
##   {"seed": int, "terrain_at": Callable(world_tile)->int,
##    "blocked": Callable(world_tile)->bool}
static func advance(data: Object, now: float, seed: int, ctx: Dictionary, max_slices: int = MAX_SLICES_PER_TICK) -> Dictionary:
	var stats: Dictionary = {
		"slices": 0, "initialized": 0, "backlog": 0, "coarse_slices": 0,
		"fed": 0, "biomass_eaten": 0.0, "born": 0, "died": 0, "moved": 0,
		"paired": 0, "aborted": 0, "transfers": [], "capped": 0,
	}
	if data == null or not is_finite(now) or now < 0.0:
		return stats
	var cursor: float = _cursor_of(data)
	if cursor < 0.0:
		# First observation seeds the deterministic t=0 cohort. Every later
		# action is replayed in bounded chronological slices, even after long unloads.
		ensure_initialized(data, now, seed, ctx.get("baseline_data", null) as Object)
		stats["initialized"] = 1
		return stats

	var guard: int = 0
	while cursor + SLICE_SECONDS <= now + 0.0001 \
			and int(stats["slices"]) < max_slices:
		var slice_time: float = cursor + SLICE_SECONDS
		_step_slice(data, int(floor(cursor / SLICE_SECONDS)), slice_time, seed, ctx, stats)
		cursor = slice_time
		data.set("fauna_next_update", cursor)
		data.set("ecology_dirty", true)
		stats["slices"] = int(stats["slices"]) + 1
		guard += 1
		if guard > 4096:
			break

	# Any gap left is a real backlog, not a license to invent a closed-form
	# history. It stays in the persisted cursor and is replayed in later ticks;
	# grazing, pairing and births therefore survive a long unload just as they
	# would have in an observed chunk.
	if cursor + SLICE_SECONDS <= now + 0.0001:
		stats["backlog"] = int(floor((now - cursor) / SLICE_SECONDS))
	return stats


## Diagnostic-only collector, absent in every normal game.
static var _private_fauna_scope_probe: Object = null


static func _scope_start() -> int:
	return Time.get_ticks_usec() if _private_fauna_scope_probe != null else -1


static func _scope_done(name: String, started: int, units: int = 0) -> void:
	if started >= 0:
		_private_fauna_scope_probe.call("capture", name, Time.get_ticks_usec() - started, units)


## One deterministic ecological slice.
static func _step_slice(data: Object, slice_index: int, slice_time: float, seed: int, ctx: Dictionary, stats: Dictionary) -> void:
	var animals: Array = data.get("fauna_animals")
	if animals.is_empty():
		return
	var sort_start := _scope_start()
	animals.sort_custom(_animal_sort)
	_scope_done("maint", sort_start, animals.size())
	var initial: int = animals.size()
	# Only the individuals that existed when the slice started act. A newborn is
	# appended below and takes its first action next slice, which is what a
	# continuous simulation would do too.
	for i in initial:
		var animal: Dictionary = animals[i]
		if bool(animal.get("_dead", false)) or bool(animal.get("_leaving", false)):
			# Ownership transfer is committed after advance() returns. Once an
			# individual has left, later slices in this same bounded call must not
			# move or enqueue that same identity again.
			continue
		# A transferred individual carries the world-time of its arrival in
		# updated. The destination may still be replaying older baseline slices;
		# it must not advance, move, graze, pair or die before it actually arrived.
		if float(animal.get("updated", 0.0)) >= slice_time - 0.0001:
			continue
		var species: int = int(animal.get("species", 0))
		animal["age"] = float(animal.get("age", 0.0)) + SLICE_SECONDS
		animal["updated"] = slice_time
		if int(animal.get("phase", 0)) == TypesScript.PHASE_BREEDING:
			_step_breeding(data, animal, slice_time, seed, ctx, stats)
		else:
			_step_idle(data, animal, slice_index, slice_time, seed, ctx, stats)
		var condition: float = float(animal.get("condition", 1.0))
		if condition <= 0.0:
			animal["_dead"] = true
			# A departing animal that dies on this slice must not also be appended
			# to its destination after this source record reaps it.
			if bool(animal.get("_leaving", false)):
				(stats.get("transfers", []) as Array).erase(animal)
			stats["died"] = int(stats["died"]) + 1
	var reap_start := _scope_start()
	_reap(data, slice_time)
	_scope_done("maint", reap_start)
	if not animals.is_empty():
		data.set("ecology_dirty", true)


## Grazing / wandering, then body condition, then a pairing attempt.
static func _step_idle(data: Object, animal: Dictionary, slice_index: int, slice_time: float, seed: int, ctx: Dictionary, stats: Dictionary) -> void:
	var species: int = int(animal.get("species", 0))
	animal["hunger"] = minf(TypesScript.HUNGER_LIMIT, float(animal.get("hunger", 0.0)) + TypesScript.hunger_per_slice(species))
	var pos: Vector2i = _pos_of(animal)
	var food: Dictionary = _find_food(data, pos, species, ctx, slice_time)
	if not food.is_empty():
		var target: Vector2i = food["world"] as Vector2i
		if _chebyshev(pos, target) <= 1:
			if not _can_bite_through_edge(ctx, pos, target):
				# The nearest food is across a barrier. Keep moving normally
				# rather than retrying an impossible bite on this same tile.
				_wander(data, animal, slice_index, slice_time, seed, ctx, stats)
			elif _graze(data, target, species, slice_time, ctx):
				animal["hunger"] = maxf(0.0, float(animal.get("hunger", 0.0)) - TypesScript.bite_relief(species))
				stats["fed"] = int(stats["fed"]) + 1
				stats["biomass_eaten"] = float(stats["biomass_eaten"]) + TypesScript.bite_biomass(species)
		else:
			_move_toward(data, animal, target, slice_time, ctx, stats)
	else:
		# No food in range: still move, so the population is visibly alive and
		# the fog/position tests have something real to observe.
		_wander(data, animal, slice_index, slice_time, seed, ctx, stats)
	if bool(animal.get("_leaving", false)):
		# The individual now belongs to the neighbouring chunk. Apply this
		# departure slice's condition change here; the destination deliberately
		# skips this slice and starts the individual on the next one.
		# Pairing still happens in the destination so a partner cannot be left
		# behind in the source chunk.
		_update_condition(animal, species, slice_time)
		return
	_update_condition(animal, species, slice_time)
	if not bool(animal.get("_dead", false)):
		_try_pair(data, animal, slice_time, ctx, stats)


## A breeding individual stays at the birth site, keeps eating if it can, and
## either completes the cycle or aborts it. Food shortage is the documented
## reason a cycle must not silently complete.
static func _step_breeding(data: Object, animal: Dictionary, slice_time: float, seed: int, ctx: Dictionary, stats: Dictionary) -> void:
	var species: int = int(animal.get("species", 0))
	animal["hunger"] = minf(TypesScript.HUNGER_LIMIT, float(animal.get("hunger", 0.0)) + TypesScript.hunger_per_slice(species))
	var pos: Vector2i = _pos_of(animal)
	var food: Dictionary = _find_food(data, pos, species, ctx, slice_time)
	if not food.is_empty():
		var target: Vector2i = food["world"]
		if _chebyshev(pos, target) <= 1 and _can_bite_through_edge(ctx, pos, target) \
				and _graze(data, target, species, slice_time, ctx):
			animal["hunger"] = maxf(0.0, float(animal.get("hunger", 0.0)) - TypesScript.bite_relief(species))
			stats["fed"] = int(stats["fed"]) + 1
			stats["biomass_eaten"] = float(stats["biomass_eaten"]) + TypesScript.bite_biomass(species)
	_update_condition(animal, species, slice_time)
	if bool(animal.get("_dead", false)):
		return
	if float(animal.get("hunger", 0.0)) > TypesScript.hunger_breed_max(species):
		_end_cycle(data, animal, slice_time, stats, "hunger")
		return
	var started: float = float(animal.get("breed_started", 0.0))
	if slice_time - started < TypesScript.gestation(species) - 0.0001:
		return
	# Cycle complete: it must still be legal right now, not only when it began.
	if _local_food(data, pos, species, ctx, slice_time) < TypesScript.birth_food_min(species):
		_end_cycle(data, animal, slice_time, stats, "food")
		return
	var birth_cell: Vector2i = _birth_cell(
		data, pos, slice_index_of(slice_time), slice_time, seed, animal, ctx)
	if birth_cell == Vector2i(-1000000, -1000000):
		_end_cycle(data, animal, slice_time, stats, "site")
		return
	_birth(data, animal, birth_cell, slice_time, seed, stats)


static func slice_index_of(world_time: float) -> int:
	return int(floor(maxf(0.0, world_time) / SLICE_SECONDS))


## Apply the hunger/condition rule in one place. Starving animals lose condition
## and stop being able to breed (checked by callers through the same threshold).
static func _update_condition(animal: Dictionary, species: int, _slice_time: float) -> void:
	var hunger: float = float(animal.get("hunger", 0.0))
	var condition: float = float(animal.get("condition", 1.0))
	if hunger >= TypesScript.starve_hunger(species):
		animal["condition"] = maxf(0.0, condition - TypesScript.condition_loss_per_slice(species))
		return
	if hunger <= TypesScript.condition_gain_hunger_max(species):
		animal["condition"] = minf(TypesScript.CONDITION_LIMIT, condition + TypesScript.condition_gain_per_slice(species))


## Pair with the nearest eligible partner of the opposite sex in the same chunk.
## Deterministic: distance first, stable id second, and both individuals are
## marked so a later iteration of the same slice cannot pair them again.
static func _try_pair(data: Object, animal: Dictionary, slice_time: float, ctx: Dictionary,
		stats: Dictionary) -> void:
	var t := _scope_start()
	_try_pair_measured(data, animal, slice_time, ctx, stats)
	_scope_done("pair", t)


static func _try_pair_measured(data: Object, animal: Dictionary, slice_time: float, ctx: Dictionary,
		stats: Dictionary) -> void:
	var species: int = int(animal.get("species", 0))
	if _count_at(data, slice_time) >= TypesScript.MAX_ANIMALS_PER_CHUNK:
		# At the local population bound no new cycle may start. This is the only
		# population cap there is: no timer trims a herd, and no timer refills one.
		return
	if not is_mature(animal):
		return
	if float(animal.get("cooldown_until", 0.0)) > slice_time:
		return
	if float(animal.get("hunger", 0.0)) > TypesScript.hunger_breed_max(species):
		return
	if float(animal.get("condition", 0.0)) < TypesScript.condition_breed_min(species):
		return
	var pos: Vector2i = _pos_of(animal)
	if _local_food(data, pos, species, ctx, slice_time) < TypesScript.birth_food_min(species):
		return
	var best: Dictionary = {}
	var best_distance: int = 0
	var best_id: String = ""
	var animals: Array = data.get("fauna_animals")
	for other_v in animals:
		var other: Dictionary = other_v as Dictionary
		if other == animal:
			continue
		if bool(other.get("_dead", false)):
			continue
		# Future arrivals are not members of this historical slice yet.
		if float(other.get("updated", 0.0)) >= slice_time - 0.0001:
			continue
		if int(other.get("species", 0)) != species:
			continue
		if int(other.get("sex", 0)) == int(animal.get("sex", 0)):
			continue
		if int(other.get("phase", 0)) != TypesScript.PHASE_IDLE:
			continue
		if not is_mature(other):
			continue
		if float(other.get("cooldown_until", 0.0)) > slice_time:
			continue
		if float(other.get("hunger", 0.0)) > TypesScript.hunger_breed_max(species):
			continue
		if float(other.get("condition", 0.0)) < TypesScript.condition_breed_min(species):
			continue
		var distance: int = _chebyshev(pos, _pos_of(other))
		if distance > TypesScript.pair_range(species):
			continue
		var other_id: String = str(other.get("id", ""))
		if best.is_empty() or distance < best_distance or (distance == best_distance and other_id < best_id):
			best = other
			best_distance = distance
			best_id = other_id
	if best.is_empty():
		return
	animal["phase"] = TypesScript.PHASE_BREEDING
	animal["breed_started"] = slice_time
	animal["partner"] = best_id
	best["phase"] = TypesScript.PHASE_BREEDING
	best["breed_started"] = slice_time
	best["partner"] = str(animal.get("id", ""))
	stats["paired"] = int(stats["paired"]) + 1


## End a breeding cycle on both sides: no offspring, both rest before the next
## attempt. `reason` is for the stats/notes only.
static func _end_cycle(data: Object, animal: Dictionary, slice_time: float, stats: Dictionary, reason: String) -> void:
	var species: int = int(animal.get("species", 0))
	var partner_id: String = str(animal.get("partner", ""))
	animal["phase"] = TypesScript.PHASE_IDLE
	animal["breed_started"] = 0.0
	animal["partner"] = ""
	animal["cooldown_until"] = slice_time + TypesScript.cooldown(species)
	for other_v in (data.get("fauna_animals") as Array):
		var other: Dictionary = other_v as Dictionary
		if str(other.get("id", "")) != partner_id:
			continue
		other["phase"] = TypesScript.PHASE_IDLE
		other["breed_started"] = 0.0
		other["partner"] = ""
		other["cooldown_until"] = slice_time + TypesScript.cooldown(species)
		break
	stats["aborted"] = int(stats["aborted"]) + 1
	stats["abort_reason"] = reason


## Create the offspring with its own stable id, then put both parents on cooldown.
static func _birth(data: Object, mother: Dictionary, cell: Vector2i, slice_time: float, seed: int, stats: Dictionary) -> void:
	if _count_at(data, slice_time) >= TypesScript.MAX_ANIMALS_PER_CHUNK:
		# The record has a hard bound and the strict decoder enforces it. A cycle
		# that completes while the herd is already full aborts here instead of
		# producing a save the loader would refuse.
		_end_cycle(data, mother, slice_time, stats, "cap")
		stats["capped"] = int(stats["capped"]) + 1
		return
	var species: int = int(mother.get("species", 0))
	var birth_ms: int = int(round(slice_time * 1000.0))
	var ordinal: int = 1
	var prefix: String = "%s:%d:%d:%d:%d:" % [ID_NAMESPACE, species, cell.x, cell.y, birth_ms]
	var taken: Dictionary = {}
	for animal_v in (data.get("fauna_animals") as Array):
		var id: String = str((animal_v as Dictionary).get("id", ""))
		taken[id] = true
	while taken.has(prefix + str(ordinal)):
		ordinal += 1
	var child_id: String = prefix + str(ordinal)
	var child: Dictionary = {
		"id": child_id,
		"species": species,
		"sex": TypesScript.SEX_MALE if roll(seed, cell.x, cell.y, birth_ms) >= 0.5 else TypesScript.SEX_FEMALE,
		"age": 0.0,
		"pos": [cell.x, cell.y],
		"hunger": 0.0,
		"condition": TypesScript.CONDITION_LIMIT,
		"phase": TypesScript.PHASE_IDLE,
		"breed_started": 0.0,
		"partner": "",
		"cooldown_until": 0.0,
		"updated": slice_time,
	}
	data.call("fauna_append", child)
	_end_cycle(data, mother, slice_time, stats, "born")
	stats["born"] = int(stats["born"]) + 1


## --- movement -------------------------------------------------------------

static func _move_toward(data: Object, animal: Dictionary, target: Vector2i, slice_time: float, ctx: Dictionary, stats: Dictionary) -> void:
	var t := _scope_start()
	_move_toward_measured(data, animal, target, slice_time, ctx, stats)
	_scope_done("move", t)


static func _move_toward_measured(data: Object, animal: Dictionary, target: Vector2i, slice_time: float, ctx: Dictionary, stats: Dictionary) -> void:
	var pos: Vector2i = _pos_of(animal)
	var dx: int = _sign(target.x - pos.x)
	var dy: int = _sign(target.y - pos.y)
	var order: Array = []
	if absi(target.x - pos.x) >= absi(target.y - pos.y):
		order = [[dx, dy], [dx, 0], [0, dy]]
	else:
		order = [[dx, dy], [0, dy], [dx, 0]]
	for step_v in order:
		var step: Array = step_v as Array
		if int(step[0]) == 0 and int(step[1]) == 0:
			continue
		if _try_step(data, animal, pos + Vector2i(int(step[0]), int(step[1])), slice_time, ctx, stats):
			return


## A hash-derived direction, so an animal with no food still moves. No RNG state:
## the choice is a pure function of (seed, id, slice index).
static func _wander(data: Object, animal: Dictionary, slice_index: int, slice_time: float, seed: int, ctx: Dictionary, stats: Dictionary) -> void:
	var t := _scope_start()
	_wander_measured(data, animal, slice_index, slice_time, seed, ctx, stats)
	_scope_done("wander", t)


static func _wander_measured(data: Object, animal: Dictionary, slice_index: int, slice_time: float, seed: int, ctx: Dictionary, stats: Dictionary) -> void:
	var pos: Vector2i = _pos_of(animal)
	var pick: int = hash4(seed, id_hash(animal), slice_index, 7) % 8
	var offsets: Array = [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1]]
	for attempt in 3:
		var index: int = (pick + attempt * 3) % 8
		var offset: Array = offsets[index] as Array
		if _try_step(data, animal, pos + Vector2i(int(offset[0]), int(offset[1])), slice_time, ctx, stats):
			return


## A diagonal is open only if both orthogonal side tiles are walkable.
## Biting and stepping share this rule so an animal cannot eat through a
## finished door or wall whose gap it could not step across.
static func _movement_edge_open(ctx: Dictionary, origin: Vector2i, destination: Vector2i) -> bool:
	if not _walkable(ctx, destination):
		return false
	var step_delta: Vector2i = destination - origin
	if step_delta.x != 0 and step_delta.y != 0:
		return _walkable(ctx, origin + Vector2i(step_delta.x, 0)) \
			and _walkable(ctx, origin + Vector2i(0, step_delta.y))
	return true


static func _can_bite_through_edge(ctx: Dictionary, origin: Vector2i, food: Vector2i) -> bool:
	return origin == food or _movement_edge_open(ctx, origin, food)


## One step, if the destination is legal. Stepping outside the chunk transfers
## ownership: the individual is removed here and handed to the caller, which
## appends it to the destination record in the same call -- one identity, no copy.
static func _try_step(data: Object, animal: Dictionary, destination: Vector2i, slice_time: float, ctx: Dictionary, stats: Dictionary) -> bool:
	var from: Vector2i = _pos_of(animal)
	if from == destination or not _movement_edge_open(ctx, from, destination):
		return false
	if _occupied(data, destination, str(animal.get("id", "")), slice_time):
		return false
	var chunk: Vector2i = CoordsScript.world_to_chunk(destination)
	if chunk == data.coord:
		animal["pos"] = [destination.x, destination.y]
		stats["moved"] = int(stats["moved"]) + 1
		return true
	# Crossing a border needs a destination the world can actually receive the
	# individual into: the caller proves there is room, so the move is atomic
	# (one identity, one record) instead of being a copy or a silent deletion.
	var timed_enter: Variant = ctx.get("can_enter_at_time", null)
	var can_enter: bool
	if timed_enter is Callable and (timed_enter as Callable).is_valid():
		can_enter = bool((timed_enter as Callable).call(destination, slice_time, data.coord))
	else:
		var enter: Variant = ctx.get("can_enter", null)
		if not (enter is Callable) or not (enter as Callable).is_valid():
			return false
		can_enter = bool((enter as Callable).call(destination))
	if not can_enter:
		return false
	# Leaving the chunk: remove from the owner and report the transfer. The
	# previous position is kept on the animal so a caller that could not land it
	# can restore it exactly instead of dropping an individual.
	animal["_from"] = [from.x, from.y]
	animal["pos"] = [destination.x, destination.y]
	animal["_leaving"] = true
	stats["transfers"].append(animal)
	stats["moved"] = int(stats["moved"]) + 1
	return true


static func _walkable(ctx: Dictionary, tile: Vector2i) -> bool:
	var terrain_call: Variant = ctx.get("terrain_at", null)
	if not (terrain_call is Callable) or not (terrain_call as Callable).is_valid():
		return false
	var terrain: int = int((terrain_call as Callable).call(tile))
	if terrain < 0 or terrain == TypesScript.TERRAIN_OCEAN:
		return false
	var blocked_call: Variant = ctx.get("blocked", null)
	if blocked_call is Callable and (blocked_call as Callable).is_valid():
		if bool((blocked_call as Callable).call(tile)):
			return false
	return true


static func _occupied(data: Object, tile: Vector2i, except_id: String, slice_time: float = INF) -> bool:
	for animal_v in (data.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		if bool(animal.get("_dead", false)):
			continue
		# A migrant is not simulated again on its arrival slice, but its cell is
		# occupied from that slice onward. Only arrivals from a later slice are
		# ignored by this historical occupancy query.
		if float(animal.get("updated", 0.0)) > slice_time + TRANSFER_ARRIVAL_OFFSET + 0.0001:
			continue
		if str(animal.get("id", "")) == except_id:
			continue
		if _pos_of(animal) == tile:
			return true
	return false


static func _pos_of(animal: Dictionary) -> Vector2i:
	var pos: Array = animal.get("pos", [0, 0])
	return Vector2i(int(pos[0]), int(pos[1]))


static func _chebyshev(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


static func _sign(value: int) -> int:
	if value > 0:
		return 1
	if value < 0:
		return -1
	return 0


## --- food -----------------------------------------------------------------

## Nearest plant with at least one bite of biomass, inside the activity radius.
## Deterministic: Chebyshev distance first, local cell index second. The result
## is reported in world coordinates, because that is what `_graze()` and the
## movement step consume -- the plant layer has no local/absolute ambiguity.
## One plant cell as the animal sees it: type, biomass, corruption. The chunk
## that owns the cell is the only writer; this is a read. A border is not a wall,
## so the search window is world-space and may cover a neighbour -- `plant_at`
## supplies those cells from their own record (or their deterministic baseline).
static func _plant_at(data: Object, ctx: Dictionary, tile: Vector2i,
		slice_time: float = -1.0) -> Dictionary:
	var timed_call: Variant = ctx.get("plant_at_at_time", null)
	if timed_call is Callable and (timed_call as Callable).is_valid() and slice_time >= 0.0:
		var timed_info: Variant = (timed_call as Callable).call(tile, slice_time)
		if timed_info is Dictionary:
			return timed_info as Dictionary
		return {}
	var call_v: Variant = ctx.get("plant_at", null)
	if call_v is Callable and (call_v as Callable).is_valid():
		var info: Variant = (call_v as Callable).call(tile)
		if info is Dictionary:
			return info as Dictionary
		return {}
	# Standalone callers (unit-level checks with a bare ChunkData) fall back to
	# the owning chunk's own arrays.
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var idx: int = cell_index(Vector2i(tile.x - origin.x, tile.y - origin.y))
	if idx < 0:
		return {}
	return {
		"species": int(data.plant_type[idx]),
		"biomass": float(data.plant_biomass[idx]),
		"corrupted": int(data.corruption[idx]) != 0,
	}


## Nearest plant with at least one bite of biomass, inside the activity radius.
## Deterministic: Chebyshev distance first, stable world coordinate second -- so
## the same world state always feeds the same cell, no matter which chunk happens
## to be resident or in which order the scan visited it.
static func _find_food(data: Object, pos: Vector2i, species: int, ctx: Dictionary,
		slice_time: float = -1.0) -> Dictionary:
	var t := _scope_start()
	var result: Dictionary = _find_food_measured(data, pos, species, ctx, slice_time)
	if t >= 0:
		var sides: int = TypesScript.activity_radius(species) * 2 + 1
		_scope_done("seek", t, sides * sides)
	return result


static func _find_food_measured(data: Object, pos: Vector2i, species: int, ctx: Dictionary,
		slice_time: float = -1.0) -> Dictionary:
	var radius: int = TypesScript.activity_radius(species)
	var bite: float = TypesScript.bite_biomass(species)
	# The live streamer owns its scan context and its callback does not receive
	# or rewrite that context. Resolve the callable only for this synchronous
	# scan; do not hold a cell result or a history view between any reads.
	var direct: Callable = Callable()
	if bool(ctx.get("_fixed_timed_food_scan", false)) and slice_time >= 0.0:
		var timed: Variant = ctx.get("plant_at_at_time", null)
		if timed is Callable and (timed as Callable).is_valid():
			direct = timed as Callable
			var prepare: Variant = ctx.get("_prepare_fixed_timed_food_scan", null)
			if prepare is Callable and (prepare as Callable).is_valid():
				var scoped: Variant = (prepare as Callable).call()
				if scoped is Callable and (scoped as Callable).is_valid():
					direct = scoped as Callable
	var use_direct: bool = direct.is_valid()
	var best: Dictionary = {}
	var best_distance: int = 0
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var tile := Vector2i(pos.x + dx, pos.y + dy)
			var info: Dictionary
			if use_direct:
				var observed: Variant = direct.call(tile, slice_time)
				info = observed as Dictionary if observed is Dictionary else {}
			else:
				info = _plant_at(data, ctx, tile, slice_time)
			if info.is_empty():
				continue
			if bool(info.get("corrupted", false)):
				continue
			if int(info.get("species", PlantTypesScript.NONE)) == PlantTypesScript.NONE:
				continue
			if float(info.get("biomass", 0.0)) < bite:
				continue
			var distance: int = maxi(absi(dx), absi(dy))
			if best.is_empty() or distance < best_distance or (distance == best_distance and _world_before(tile, best["world"] as Vector2i)):
				best = {"world": tile, "distance": distance}
				best_distance = distance
	return best


## (y, x) world order: the tie-break the design document names ("stable world
## coordinate"), and the reason a scan order cannot leak into the result.
static func _world_before(a: Vector2i, b: Vector2i) -> bool:
	if a.y != b.y:
		return a.y < b.y
	return a.x < b.x


## Total biomass available around a cell, used as the "local food is sufficient"
## gate for breeding. Bounded by the radius square, not by the chunk.
static func _local_food(data: Object, pos: Vector2i, species: int, ctx: Dictionary,
		slice_time: float = -1.0) -> float:
	var t := _scope_start()
	var result: float = _local_food_measured(data, pos, species, ctx, slice_time)
	if t >= 0:
		var sides: int = TypesScript.birth_food_radius(species) * 2 + 1
		_scope_done("local", t, sides * sides)
	return result


static func _local_food_measured(data: Object, pos: Vector2i, species: int, ctx: Dictionary,
		slice_time: float = -1.0) -> float:
	var radius: int = TypesScript.birth_food_radius(species)
	var bite: float = TypesScript.bite_biomass(species)
	var total: float = 0.0
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var info: Dictionary = _plant_at(data, ctx, Vector2i(pos.x + dx, pos.y + dy), slice_time)
			if info.is_empty() or bool(info.get("corrupted", false)):
				continue
			var biomass: float = float(info.get("biomass", 0.0))
			if biomass < bite:
				continue
			total += biomass
	return total


## The one path that lets an animal consume the plant layer's real biomass.
## It refuses a cell with no plant, corrupted ground, or less than one bite, so a
## repeated attempt cannot over-consume or produce negative biomass.
static func _graze(data: Object, world_tile: Vector2i, species: int, slice_time: float,
		ctx: Dictionary) -> bool:
	var t := _scope_start()
	var result: bool = _graze_measured(data, world_tile, species, slice_time, ctx)
	_scope_done("bite", t, int(result))
	return result


static func _graze_measured(data: Object, world_tile: Vector2i, species: int, slice_time: float,
		ctx: Dictionary) -> bool:
	# Every bite, including one inside the animal's owner chunk, goes through the
	# plant owner's temporal commit path. There must not be one direct live-array
	# writer for same-chunk food and another callback writer across chunk borders.
	var call_v: Variant = ctx.get("graze_at", null)
	var bite: float = TypesScript.bite_biomass(species)
	if call_v is Callable and (call_v as Callable).is_valid():
		return bool((call_v as Callable).call(world_tile, bite, slice_time))
	# Standalone unit fixtures may not provide a streamer callback. Retain a
	# deterministic local fallback, but still append the same temporal event.
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var idx: int = cell_index(Vector2i(world_tile.x - origin.x, world_tile.y - origin.y))
	if idx < 0 or int(data.corruption[idx]) != 0 \
			or int(data.plant_type[idx]) == PlantTypesScript.NONE:
		return false
	var biomass: float = float(data.plant_biomass[idx])
	if biomass < bite:
		return false
	data.plant_biomass[idx] = maxf(0.0, biomass - bite)
	data.plant_updated[idx] = maxf(float(data.plant_updated[idx]), slice_time)
	data.set("ecology_dirty", true)
	if data.has_method("record_plant_history_event"):
		data.call("record_plant_history_event", slice_time, idx, PlantEcologyScript.HISTORY_GRAZE, bite)
	return true


## A legal birth site: inside the owner chunk, uncorrupted, habitable, free of
## another individual, and near the mother. The scan order is fixed, so the same
## state always yields the same cell.
static func _birth_cell(data: Object, mother_pos: Vector2i, slice_index: int,
		slice_time: float, seed: int, mother: Dictionary, ctx: Dictionary) -> Vector2i:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var local: Vector2i = Vector2i(mother_pos.x - origin.x, mother_pos.y - origin.y)
	var radius: int = TypesScript.birth_radius(TypesScript.HERBIVORE)
	var candidates: Array = []
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var idx: int = cell_index(Vector2i(local.x + dx, local.y + dy))
			if idx < 0:
				continue
			var distance: int = maxi(absi(dx), absi(dy))
			candidates.append([distance, dy, dx, idx])
	candidates.sort()
	var start: int = hash4(seed, id_hash(mother), slice_index, 9) % maxi(1, candidates.size())
	for i in candidates.size():
		var entry: Array = candidates[(start + i) % candidates.size()] as Array
		var idx: int = int(entry[3])
		var cell := Vector2i(local.x + int(entry[2]), local.y + int(entry[1]))
		var terrain: int = int(data.tiles[idx])
		if not TypesScript.terrain_habitable(TypesScript.HERBIVORE, terrain):
			continue
		var world_tile: Vector2i = Vector2i(origin.x + cell.x, origin.y + cell.y)
		var plant_state: Dictionary = _plant_at(data, ctx, world_tile, slice_time)
		if plant_state.is_empty() or bool(plant_state.get("corrupted", false)):
			continue
		if _occupied(data, world_tile, str(mother.get("id", "")), slice_time):
			continue
		return Vector2i(origin.x + cell.x, origin.y + cell.y)
	return Vector2i(-1000000, -1000000)


## --- reaping / repair -----------------------------------------------------

## Drop dead and departing individuals, and repair pairs whose partner is gone.
## Both are invariants of the record, not a convenience: the strict decoder
## refuses a breeding individual whose partner is missing.
static func _reap(data: Object, slice_time: float) -> void:
	var animals: Array = data.get("fauna_animals")
	var kept: Array[Dictionary] = []
	for animal_v in animals:
		var animal: Dictionary = animal_v as Dictionary
		if bool(animal.get("_dead", false)):
			continue
		if bool(animal.get("_leaving", false)):
			continue
		animal.erase("_dead")
		animal.erase("_leaving")
		animal.erase("_from")
		kept.append(animal)
	data.set("fauna_animals", kept)
	var present: Dictionary = {}
	for animal in kept:
		present[str(animal.get("id", ""))] = true
	for animal in kept:
		# Do not repair a migrant's source-chunk breeding relationship while
		# replaying destination slices that predate its arrival.
		# Only a migrant whose arrival is still in the future is deferred.
		# Native animals processed in this slice still receive pair repair.
		if float(animal.get("updated", 0.0)) > slice_time + 0.0001:
			continue
		if int(animal.get("phase", 0)) != TypesScript.PHASE_BREEDING:
			continue
		if present.has(str(animal.get("partner", ""))):
			continue
		animal["phase"] = TypesScript.PHASE_IDLE
		animal["breed_started"] = 0.0
		animal["partner"] = ""
		animal["cooldown_until"] = maxf(float(animal.get("cooldown_until", 0.0)), slice_time)
	if count(data) > TypesScript.MAX_ANIMALS_PER_CHUNK:
		# Transfers in must never push a record past the decoder's bound.
		data.set("ecology_dirty", true)


## --- ordering helpers ------------------------------------------------------

static func _animal_sort(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("id", "")) < str(b.get("id", ""))
