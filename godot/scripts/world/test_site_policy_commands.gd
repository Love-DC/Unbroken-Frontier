extends SceneTree

const Commands := preload("res://scripts/world/site_policy_commands.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Types := preload("res://scripts/world/building_types.gd")

var ledger := Ledger.new()
var checks := 0
var failures := 0
var visible := true
var current := ""


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func power(action: Dictionary, target: Dictionary) -> bool:
	return Commands.power(action.id, action, target, ledger,
		func(_tile): return ledger.building_at_tile(ledger.building_origin(current)), func(_record): return visible)


func storage(action: Dictionary, target: Dictionary) -> bool:
	return Commands.storage(action.id, action, target, ledger,
		func(id, _tile): return visible and id == current)


func _initialize() -> void:
	for tech in ["deep_drilling", "ground_penetrating_scanner"]:
		check(ledger.add_research_seconds(tech, 10000.0).ok, tech)
	var switch_id: String = ledger.place_building(Types.TYPE_COPPER_ISOLATOR, Vector2i.ZERO).id
	var generator: String = ledger.place_building(Types.TYPE_BASIC_GENERATOR, Vector2i(8, 0)).id
	var scanner: String = ledger.place_building(Types.TYPE_UNDERGROUND_SCANNER, Vector2i(16, 0)).id
	var store: String = ledger.place_building(Types.TYPE_WOOD_STORAGE, Vector2i(24, 0)).id
	var pantry: String = ledger.place_building(Types.TYPE_WOOD_FOOD_BIN, Vector2i(32, 0)).id
	var close := {"id": "circuit_close", "building_id": switch_id}
	var target := {"offered_isolator": close.duplicate(), "tile": Vector2i.ZERO}
	current = generator
	check(not power(close, target), "replaced building")
	current = switch_id
	visible = false
	check(not power(close, target), "hidden switch")
	visible = true
	check(power(close, target), "close circuit")
	check(not power(close, target), "stale close")
	var priority := {"id": "power_priority_high", "building_id": scanner, "enabled": true}
	current = scanner
	check(not power(priority, target), "missing priority offer")
	target.offered_power_priority = priority.duplicate()
	check(power(priority, target), "priority")
	check(not power(priority, target), "stale priority")
	var off := {"id": "industrial_power_off", "building_id": generator}
	target.offered_industrial_power_building = generator
	check(power(off, target) and not power(off, target), "generator once")

	current = store
	var wood := {"id": "wood_intake_logs", "intake": "logs", "building_id": store}
	target.offered_wood_intake = {"wood_intake_logs": wood.duplicate()}
	visible = false
	check(not storage(wood, target), "no access")
	visible = true
	check(storage(wood, target) and ledger.wood_intake_mode(store) == "logs", "storage policy")
	current = pantry
	target.offered_pantry = pantry
	var pause := {"id": "pantry_pause_intake", "building_id": pantry}
	check(storage(pause, target) and not storage(pause, target), "pause once")
	pause.id = "pantry_resume_intake"
	check(storage(pause, target), "resume")
	pause.id = "pantry_meals_only"
	check(storage(pause, target) and ledger.pantry_meals_only(pantry), "meals only")
	print("SITE POLICIES %d/%d" % [checks - failures, checks])
	quit(int(failures > 0))
