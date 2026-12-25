extends SceneTree

const Extension := preload("res://scripts/rules/fauna_extension.gd")
const Content := preload("res://scripts/rules/active_content.gd")
const Ecology := preload("res://scripts/world/fauna_ecology.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Chunks := preload("res://scripts/world/chunk_generator.gd")

const PACK := "test.maturity"
const FAST := 2
const SLOW := 3
const DEFAULT_SPECIES := 4

var passed: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	passed += 1 if ok else 0
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])


func _species(id: int, age: int = -1) -> Dictionary:
	var name: String = ["early", "late", "template"][id - FAST]
	var row: Dictionary = {"key": "test." + name, "name": name, "species_id": id,
		"template": "wild_herbivore", "appearance": "coat.teal"}
	if age >= 0:
		row["mature_age_seconds"] = age
	return row


func _propose(rows: Array) -> Dictionary:
	var manifest: Dictionary = {"schema": 1, "id": PACK, "version": 1,
		"provider": "content", "default_enabled": false, "animals": rows}
	var copies: Dictionary = {PACK: manifest}
	var pins: Dictionary = {"ok": true, "enabled": {PACK: true}, "versions": {PACK: 1},
		"digests": {PACK: JSON.stringify(manifest, "", true, true).sha256_text()}}
	return Extension.propose([PACK], copies, pins)


func _run() -> void:
	var fast: Dictionary = _species(FAST, 60)
	var slow: Dictionary = _species(SLOW, 120)
	var baseline: Dictionary = _species(DEFAULT_SPECIES)
	var proposal: Dictionary = _propose([fast, slow, baseline])
	_check(bool(proposal.get("ok", false)), "maturity_accepts_bounded_species_data")
	var rejected: bool = true
	for bad: Variant in [-1, 0, 59, 601, 90.5, "90", true]:
		var invalid: Dictionary = fast.duplicate(true)
		invalid["mature_age_seconds"] = bad
		rejected = rejected and str(_propose([invalid]).get("error", "")).begins_with("mature_age_seconds")
	_check(rejected, "maturity_rejects_invalid_numbers")
	var previous: Dictionary = Content.swap({"fauna": proposal.get("rows", [])})
	_check(Types.mature_age(Types.HERBIVORE) == 90.0 and
		Types.mature_age(DEFAULT_SPECIES) == Types.mature_age(Types.HERBIVORE),
		"maturity_preserves_native_and_template_defaults")
	_check(_run_slice(), "maturity_same_clock_only_faster_species_can_pair")
	Content.swap(previous)
	print("UF_FAUNA_MATURITY passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func _run_slice() -> bool:
	var data: Object = Chunks.generate(Vector2i.ZERO, 13)
	data.call("fauna_clear")
	data.set("fauna_next_update", 0.0)
	var fast_female := Vector2i(10, 10)
	var slow_female := Vector2i(20, 20)
	_add(data, FAST, fast_female, Types.SEX_FEMALE)
	_add(data, FAST, fast_female + Vector2i.RIGHT, Types.SEX_MALE)
	_add(data, SLOW, slow_female, Types.SEX_FEMALE)
	_add(data, SLOW, slow_female + Vector2i.RIGHT, Types.SEX_MALE)
	if Ecology.is_mature(Ecology.animal_at(data, fast_female)) or Ecology.is_mature(Ecology.animal_at(data, slow_female)):
		return false
	var stats: Dictionary = Ecology.advance(data, Ecology.SLICE_SECONDS, 13, {
		"plant_at": _food, "graze_at": _graze,
	}, 1)
	var early: Dictionary = Ecology.animal_at(data, fast_female)
	var late: Dictionary = Ecology.animal_at(data, slow_female)
	if not (int(stats.get("slices", 0)) == 1 and Ecology.count(data) == 4 and int(stats.get("paired", 0)) == 0
		and float(early.get("age", 0.0)) == 59.0 + Ecology.SLICE_SECONDS and early.get("age") == late.get("age")
		and Ecology.is_mature(early) and not Ecology.is_mature(late)):
		return false
	# The first early animal to be updated cannot pair with its still-young
	# partner; the second cannot select an animal already updated this slice.
	# They are both eligible at the start of the next slice.
	stats = Ecology.advance(data, Ecology.SLICE_SECONDS * 2.0, 13, {
		"plant_at": _food, "graze_at": _graze,
	}, 1)
	early = Ecology.animal_at(data, fast_female)
	late = Ecology.animal_at(data, slow_female)
	var early_mate: Dictionary = Ecology.animal_at(data, fast_female + Vector2i.RIGHT)
	return int(stats.get("slices", 0)) == 1 and Ecology.count(data) == 4 and int(stats.get("paired", 0)) == 1 and (
		float(early.get("age", 0.0)) == 59.0 + Ecology.SLICE_SECONDS * 2.0 and early.get("age") == late.get("age")
		and Ecology.is_mature(early) and not Ecology.is_mature(late)
		and int(early.get("phase", -1)) == Types.PHASE_BREEDING and int(late.get("phase", -1)) == Types.PHASE_IDLE
		and str(early.get("partner", "")) == str(early_mate.get("id", "?"))
		and str(early_mate.get("partner", "")) == str(early.get("id", "?"))
	)


func _add(data: Object, species: int, tile: Vector2i, sex: int) -> void:
	data.call("fauna_append", {
		"id": Ecology.animal_id(species, tile.x, tile.y, 0, 1), "species": species,
		"sex": sex, "age": 59.0, "pos": [tile.x, tile.y], "hunger": 0.0,
		"condition": 1.0, "phase": Types.PHASE_IDLE, "breed_started": 0.0,
		"partner": "", "cooldown_until": 0.0, "updated": 0.0,
	})


func _food(_tile: Vector2i) -> Dictionary:
	return {"species": Plants.WILD, "biomass": 20.0, "corrupted": false}


func _graze(_tile: Vector2i, _amount: float, _time: float) -> bool:
	return true
