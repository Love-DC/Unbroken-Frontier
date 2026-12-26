extends SceneTree

## Combined colony-state test: research -> power -> discover -> extract ->
## save/reload alongside health, work supplies and starvation.
const Clock = preload("res://scripts/world/simulation_clock.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Health = preload("res://scripts/world/health_config.gd")
const Power = preload("res://scripts/world/power_grid.gd")
const STARVATION_SECONDS: float = 3600.0
var failures: int = 0
var checks: int = 0
var output: int = 0

func _initialize() -> void:
	var colony := Colony.new()
	colony.ensure_health_values(["A", "B"])
	colony.ensure_food_values(["A", "B"])
	colony.ensure_energy_values(["A", "B"])
	colony.set_food_value("A", 0.0)
	colony.advance_survival_health("A", STARVATION_SECONDS, false)
	colony.apply_damage("B", 100.0)
	colony.add_research_seconds("deep_drilling", 1000.0)
	colony.add_research_seconds("ground_penetrating_scanner", 1000.0)
	var gen: Dictionary = colony.place_building("basic_generator", Vector2i(0, 0))
	var scan: Dictionary = colony.place_building("underground_scanner", Vector2i(2, 0))
	_check("place powered scanner", gen.get("ok", false) and scan.get("ok", false))
	if not scan.get("ok", false):
		_finish()
		return
	var scanner: String = scan["id"]
	_check("scanner has electricity", Power.building_is_powered(Power.evaluate_colony(colony), scanner))
	var first: Dictionary = colony.discover_underground(scanner)
	var second: Dictionary = colony.discover_underground(scanner)
	_check("consecutive discoveries", not first.is_empty() and not second.is_empty() and colony.deposit_count() == 2)
	if first.is_empty():
		_finish()
		return
	var cell: Dictionary = first["cells"][0]
	var at := Vector2i(int(cell["x"]), int(cell["y"]))
	var drill: Dictionary = {}
	for offset in [Vector2i.ZERO, Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		drill = colony.place_building("deep_driller", at + offset)
		if drill.get("ok", false):
			break
	_check("place drill by deposit", drill.get("ok", false))
	if drill.get("ok", false):
		var id: String = drill["id"]
		var before: Dictionary = colony.serialize()
		_check("rejected output preserves reserve", colony.extract_underground(id, _blocked).is_empty() and colony.serialize() == before)
		var mined: Dictionary = colony.extract_underground(id, _output)
		_check("one unit extracted", not mined.is_empty() and output == 1)
	var restored := Colony.new()
	_check("combined JSON roundtrip", restored.deserialize(JSON.parse_string(JSON.stringify(colony.serialize()))))
	var expected_health: float = maxf(Health.MIN_HEALTH, Health.INITIAL_HEALTH - (
		STARVATION_SECONDS / Clock.SECONDS_PER_COLONY_DAY * Health.STARVATION_DAMAGE_PER_COLONY_DAY))
	_check("health and death persist", is_equal_approx(restored.health_value("A"), expected_health) and not restored.is_alive("B"))
	_check("discovered deposits persist", restored.deposit_count() == 2)
	var third: Dictionary = restored.discover_underground(scanner)
	_check("scanner resumes sequence", not third.is_empty() and int(third.get("index", -1)) == 2)
	_finish()

func _blocked(_item: String, _count: int) -> bool:
	return false

func _output(item: String, count: int) -> bool:
	if item not in ["ore.iron", "ore.copper"] or count != 1:
		return false
	output += count
	return true

func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("[INTEGRATION_CHECK] %s=%s" % [label, str(ok)])

func _finish() -> void:
	print("[INTEGRATION_NEGATIVE_CONTROL] checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
