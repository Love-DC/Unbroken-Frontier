extends SceneTree

## Headless projection contract. Real ledger, no scene, pathfinding or save slot.
const Report := preload("res://scripts/world/production_report.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
const Items := preload("res://scripts/world/item_types.gd")

var checks := 0
var failures := 0
var scans := 0
var inspections := 0
var fact := "ground_available"
var worker := ""
var working := false
var blocked := false


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	var ledger := Ledger.new()
	var bench: String = ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i.ZERO).id
	var other: String = ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i(0, 8)).id
	var stove: String = ledger.place_building(Buildings.TYPE_WOOD_COOKSTOVE, Vector2i(0, 16)).id
	ledger.set_production_enabled(bench, true, 1)
	ledger.set_production_enabled(other, true, 1)
	ledger.set_production_enabled(stove, false)
	var orders := {"cook": {"selected_meal_progress": 1.25}}
	var report := Report.new(ledger, Jobs.new(), orders, {})
	report.actor_of = func(_site, kind): return worker if kind == "produce" else ""
	report.worker_active = func(_id): return working
	report.power_block = func(_site, _type): return "offline" if blocked else ""
	report.eligible_residents = func():
		scans += 1
		return []
	report.available_stock = func(_item, _count): return 0
	report.focused_input = func(_site, _recipe, _item, _count):
		inspections += 1
		return fact
	report.personal_meal = func(_site): return {"id": "cook", "name": "Lee"}

	var before := ledger.production_report_as_array().duplicate(true)
	var rows := report.build()
	check(rows.size() == 3 and scans == 1 and inspections == 0, "one pass, no ground scan")
	check(rows[0].status == "waiting for input" and rows[1].status == "waiting for input", "global shortage")
	check(report.build("missing").is_empty(), "unknown workshop")
	var focused: Dictionary = report.build(bench)[0]
	check(focused.status == "waiting for worker" and focused.input_stored == 0, "ground is not stock")
	fact = "off_duty_carrier"
	focused = report.build(bench)[0]
	check(focused.status == "waiting for input" and focused.input_wait_reason == fact, "paused carrier")
	check(inspections == 2 and scans == 3, "rebuild on each call")
	var meal: Dictionary = report.build(stove)[0]
	check(meal.status == "order off" and meal.progress == 0.0 and meal.personal_meal.progress == 1.25,
		"personal meal separate from public order")
	check(before == ledger.production_report_as_array() and orders.cook.selected_meal_progress == 1.25,
		"reports leave ledger and orders unchanged")

	worker = "worker"
	ledger.add_cargo(worker, Items.ID_WOOD_LOG, 1)
	check(report.build(bench)[0].status == "carrying input", "walking")
	working = true
	check(report.build(bench)[0].status == "working", "at bench")
	blocked = true
	check(report.build(bench)[0].status == "Workshop needs power", "power takes precedence")
	check(inspections == 2 and scans == 3 and ledger.cargo_total() == 1, "no idle scans or cargo changes")
	print("REPORT %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
