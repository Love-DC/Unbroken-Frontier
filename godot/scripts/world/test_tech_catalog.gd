extends SceneTree

const Catalog = preload("res://scripts/world/tech_catalog.gd")
const Legacy = preload("res://scripts/world/research_tree.gd")
const Buildings = preload("res://scripts/world/building_types.gd")
const DATA := "res://data/tech/builtin_techs.json"
const SOURCE := "res://scripts/world/tech_catalog.gd"
const DRILL := "deep_drilling"
const SCANNER := "ground_penetrating_scanner"
const STOCK := "stock_planning"
const EMPTY := {"buildings": [], "recipes": [], "capabilities": []}

var total: int
var failed: int


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var source := FileAccess.get_file_as_string(DATA)
	var parsed := Catalog.parse(source)
	_check(parsed.ok, "parse builtin: " + parsed.error)
	if not parsed.ok:
		_finish()
		return
	var techs: Dictionary = parsed.techs
	var ids := [DRILL, SCANNER, STOCK]
	_check(parsed.order == ids and techs.keys() == ids, "sorted normalized keys")
	_check(Catalog.all_ids(techs) == Legacy.all_ids() and Legacy.all_ids() == ids, "legacy technology membership")
	var snapshot: Dictionary = {}
	for id in ids:
		_check(Catalog.display_name(techs, id) == Legacy.display_name(id), id + " name parity")
		_check(Catalog.required_seconds(techs, id) == Legacy.required_seconds(id), id + " seconds parity")
		_check(Catalog.prereqs(techs, id) == Legacy.prereqs(id), id + " prerequisites parity")
		_check(Catalog.is_manual_only(techs, id) == Legacy.is_manual_only(id), id + " manual parity")
		_check(Catalog.reward_label(techs, id) == Legacy.reward_label(id), id + " reward parity")
		_check(techs[id].facility == "research_bench", id + " builtin facility")
		_check(Catalog.unlocks_of(techs, id).buildings == Buildings.types_unlocked_by(id), id + " building parity")
		for building_id in Buildings.types_unlocked_by(id):
			snapshot[building_id] = Buildings.required_tech(building_id)
	_check(snapshot.size() == 6 and not snapshot.has("research_bench"), "legacy six technology-gated buildings")
	_check(Catalog.unlocks_of(techs, STOCK).capabilities == ["plank_reserve"], "stock planning capability")
	_query_cases(techs, snapshot)
	_registry_cases(techs, snapshot)
	_validation_cases(source)
	_order_and_copy_cases(source, techs, parsed)
	_finish()


func _query_cases(techs: Dictionary, snapshot: Dictionary) -> void:
	var all_buildings := snapshot.keys()
	all_buildings.sort()
	_check(Catalog.unlocked_content(techs, {}) == EMPTY, "nothing unlocked")
	_check(Catalog.unlocked_content(techs, {DRILL: true}) == Catalog.unlocks_of(techs, DRILL), "single drill unlock")
	_check(Catalog.unlocked_content(techs, {SCANNER: true}) == Catalog.unlocks_of(techs, SCANNER), "single scanner unlock")
	_check(Catalog.unlocked_content(techs, {DRILL: true, SCANNER: true, STOCK: true}) ==
		{"buildings": all_buildings, "recipes": [], "capabilities": ["plank_reserve"]}, "all unlocks sorted")
	_check(Catalog.unlocked_content(techs, {"unknown_tech": true, SCANNER: 1, STOCK: false}) == EMPTY,
		"ignore unknown and non-true")
	for building_id in snapshot:
		_check(Catalog.technologies_unlocking(techs, "buildings", building_id) == [snapshot[building_id]],
			building_id + " reverse lookup")
	_check(Catalog.technologies_unlocking(techs, "capabilities", "plank_reserve") == [STOCK], "reverse capability")
	_check(Catalog.technologies_unlocking(techs, "buildings", "unknown_id").is_empty(), "unknown target")
	_check(Catalog.technologies_unlocking(techs, "unknown_kind", "plank_reserve").is_empty(), "unknown kind")
	_check(Catalog.prereqs_met(techs, DRILL, {}) and Catalog.prereqs_met(techs, SCANNER, {DRILL: true}),
		"valid prerequisites")
	_check(not Catalog.prereqs_met(techs, SCANNER, {}) and not Catalog.prereqs_met(techs, SCANNER, {STOCK: true}),
		"missing prerequisites")
	_check(Catalog.prereqs_met(techs, SCANNER, {DRILL: false}) == Legacy.prereqs_met(SCANNER, {DRILL: false}),
		"prerequisite set key parity")
	var unknown := "unknown_tech"
	_check(not Catalog.is_known(techs, unknown), "unknown is_known")
	_check(Catalog.prereqs(techs, unknown).is_empty(), "unknown prereqs")
	_check(Catalog.required_seconds(techs, unknown) == 0.0, "unknown seconds")
	_check(Catalog.display_name(techs, unknown) == unknown, "unknown display name")
	_check(Catalog.description(techs, unknown).is_empty(), "unknown description")
	_check(not Catalog.is_manual_only(techs, unknown), "unknown manual")
	_check(Catalog.reward_label(techs, unknown).is_empty(), "unknown reward")
	_check(not Catalog.prereqs_met(techs, unknown, {}), "unknown prereqs_met")
	_check(Catalog.unlocks_of(techs, unknown) == EMPTY, "unknown unlocks")
	var shared := techs.duplicate(true)
	shared[STOCK].unlocks.buildings = ["deep_driller"]
	_check(Catalog.unlocked_content(shared, {STOCK: true, DRILL: true}).buildings == ["deep_driller", "reinforced_door"],
		"unlocked content de-duplicates")
	_check(Catalog.technologies_unlocking(shared, "buildings", "deep_driller") == [DRILL, STOCK], "reverse sorting")
	_bad_registry(Catalog.validate_unlock_registry(shared, snapshot, {"plank_reserve": STOCK}),
		"reject multiple owners")


func _registry_cases(techs: Dictionary, snapshot: Dictionary) -> void:
	var abilities := {"plank_reserve": STOCK}
	_check(Catalog.validate_unlock_registry(techs, snapshot, abilities) == {"ok": true, "error": ""},
		"registry parity, research bench intentionally absent")
	var missing := snapshot.duplicate()
	missing.erase("deep_driller")
	_bad_registry(Catalog.validate_unlock_registry(techs, missing, abilities), "missing registry entry")
	var extra := snapshot.duplicate()
	extra["research_bench"] = DRILL
	_bad_registry(Catalog.validate_unlock_registry(techs, extra, abilities), "extra registry entry")
	for id in [SCANNER, "unknown_tech", "", 1]:
		var changed := snapshot.duplicate()
		changed["deep_driller"] = id
		_bad_registry(Catalog.validate_unlock_registry(techs, changed, abilities), "bad building mapping " + str(id))
	_bad_registry(Catalog.validate_unlock_registry(techs, snapshot, {}), "missing ability")
	_bad_registry(Catalog.validate_unlock_registry(techs, snapshot, {"plank_reserve": DRILL}), "wrong ability owner")
	_bad_registry(Catalog.validate_unlock_registry(techs, snapshot, abilities, {"unexpected_recipe": STOCK}), "extra recipe")


func _validation_cases(source: String) -> void:
	var fixture: Dictionary = JSON.parse_string(source)
	_bad("{", "invalid JSON")
	_bad("[]", "non-object root")
	_bad('{"schema_version":1}', "missing techs")
	_bad('{"schema_version":1,"techs":[],"unknown":0}', "unknown root field")
	_bad('{"schema_version":1,"other":[]}', "wrong root field")
	_bad('{"schema_version":1,"techs":{}}', "non-array techs")
	_bad('{"schema_version":1,"techs":[true]}', "non-object row")
	for value in ["1", 1.5, 2, true]:
		var copy := fixture.duplicate(true)
		copy.schema_version = value
		_bad(JSON.stringify(copy), "invalid schema " + str(value))
	for version_json in ["1", "1.0"]:
		_check(Catalog.parse('{"schema_version":' + version_json + ',"techs":[]}').ok, "schema accepts " + version_json)
	var rows: Array = [
		["unexpected", 1], ["id", "Bad-id"], ["id", "a".repeat(49)], ["id", STOCK],
		["name", "Stock Planning"], ["name", " trailing "], ["name", "x\ny"], ["name", "x".repeat(49)],
		["name", ""], ["description", "x".repeat(281)], ["category", "a".repeat(25)],
		["category", "Bad"], ["reward", "x".repeat(121)], ["manual_only", 1],
		["prereqs", ["unknown_tech"]], ["prereqs", [DRILL]], ["prereqs", [STOCK, STOCK]],
		["prereqs", [1]], ["prereqs", "stock_planning"],
		["work_seconds", "100"], ["work_seconds", 0.000002], ["work_seconds", 0.0],
		["work_seconds", -1], ["work_seconds", 1000000.1],
		["facility", ""], ["facility", "_research_bench"], ["materials", {"wood": 1}], ["materials", []],
		["unlocks", {"buildings": [], "recipes": []}],
		["unlocks", {"buildings": [], "recipes": [], "capabilities": [], "other": []}],
		["unlocks", {"buildings": [], "recipes": [], "wrong_kind": []}],
		["unlocks", {"buildings": ["deep_driller", "deep_driller"], "recipes": [], "capabilities": []}],
		["unlocks", {"buildings": [1], "recipes": [], "capabilities": []}],
		["unlocks", {"buildings": [], "recipes": ["test_recipe"], "capabilities": []}],
		["unlocks", {"buildings": [], "recipes": [], "capabilities": ["other_ability"]}],
		["unlocks", {"buildings": [], "recipes": [], "capabilities": ["plank_reserve"]}],
	]
	for row in rows:
		var copy := fixture.duplicate(true)
		copy.techs[0][row[0]] = row[1]
		_bad(JSON.stringify(copy), "invalid row %s = %s" % row)
	_bad(source.replace("100.0", "1e999"), "non-finite work seconds")
	for key in ["id", "name", "prereqs", "work_seconds", "facility", "unlocks"]:
		var copy := fixture.duplicate(true)
		copy.techs[0].erase(key)
		_bad(JSON.stringify(copy), "missing " + key)
	var loop := fixture.duplicate(true)
	loop.techs[0].prereqs = [SCANNER]
	_bad(JSON.stringify(loop), "cycle")
	var valid := fixture.duplicate(true)
	for key in ["description", "category", "materials", "manual_only", "reward"]:
		valid.techs[0].erase(key)
	valid.techs[0].facility = "future_station"
	valid.techs[0].work_seconds = 1000000.0
	var normalized := Catalog.parse(JSON.stringify(valid))
	_check(normalized.ok, "schema accepts optional omissions and boundary maximum")
	if normalized.ok:
		var row: Dictionary = normalized.techs[DRILL]
		_check(row.category == "general" and row.description == "" and row.reward == "" and
			row.materials.is_empty() and not row.manual_only, "normalized omitted defaults")


func _order_and_copy_cases(source: String, techs: Dictionary, parsed: Dictionary) -> void:
	var saved := techs.duplicate(true)
	var ids := Catalog.all_ids(techs)
	ids.clear()
	var prerequisites := Catalog.prereqs(techs, SCANNER)
	prerequisites.clear()
	var unlocks := Catalog.unlocks_of(techs, SCANNER)
	unlocks.buildings.clear()
	unlocks.capabilities.append("dummy")
	var unlocked := Catalog.unlocked_content(techs, {DRILL: true})
	unlocked.buildings.append("dummy")
	var reversing := Catalog.technologies_unlocking(techs, "capabilities", "plank_reserve")
	reversing.clear()
	parsed.order.clear()
	_check(saved == techs and Catalog.all_ids(techs).size() == 3, "returned arrays and dictionaries isolated")
	var other := Catalog.parse(source)
	other.techs[SCANNER].prereqs.clear()
	_check(saved == techs, "parse calls return distinct objects")
	_check(Catalog.parse(source) == Catalog.parse(source), "repeat parse stable")
	var shuffled: Dictionary = JSON.parse_string(source)
	shuffled.techs[2].prereqs = [STOCK, DRILL]
	var ordered := Catalog.parse(JSON.stringify(shuffled))
	shuffled.techs[2].prereqs.reverse()
	for row in shuffled.techs:
		row.unlocks.buildings.reverse()
	shuffled.techs.reverse()
	_check(ordered.ok and ordered == Catalog.parse(JSON.stringify(shuffled)), "shuffled nodes, IDs and unlock arrays")
	var implementation := FileAccess.get_file_as_string(SOURCE)
	_check(not implementation.is_empty(), "source available for purity scan")
	for banned in ["static var", "preload", "load(", "FileAccess", "get_node"]:
		_check(not implementation.contains(banned), "catalog pure: no " + banned)


func _bad(text: String, label: String) -> void:
	var result := Catalog.parse(text)
	_check(not result.ok and not result.error.is_empty() and result.techs.is_empty() and result.order.is_empty(), label)


func _bad_registry(result: Dictionary, label: String) -> void:
	_check(not result.ok and not result.error.is_empty(), label)


func _check(condition: bool, label: String) -> void:
	total += 1
	if not condition:
		failed += 1
		print("[TECH_CATALOG_FAIL] " + label)


func _finish() -> void:
	print("[TECH_CATALOG_RESULT] total=%d failed=%d ok=%s" % [total, failed, str(failed == 0)])
	quit(0 if failed == 0 else 1)
