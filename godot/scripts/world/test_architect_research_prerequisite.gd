extends SceneTree
## godot --headless --path godot --script res://scripts/world/test_architect_research_prerequisite.gd

const Mode = preload("res://scripts/world/architect_mode.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Research = preload("res://scripts/world/research_tree.gd")
const Types = preload("res://scripts/world/building_types.gd")

var _passed := 0
var _total := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(label: String, passed: bool) -> void:
	_total += 1
	_passed += int(passed)
	if not passed:
		printerr("[ARCH_RESEARCH_FAIL] ", label)


func _run() -> void:
	# The project registers its translations on startup. These literal labels
	# intentionally check the player's text rather than echoing the helper.
	_check_language("en", "Deep Driller", "Deep Drilling", "Ground-Penetrating Scanner")
	_check_language("zh_CN", "深层钻机", "深层钻探", "探地扫描仪")
	print("[ARCH_RESEARCH_RESULT] ", _passed, "/", _total)
	quit(0 if _passed == _total else 1)


func _check_language(locale: String, driller_name: String, drilling_name: String, scanner_tech_name: String) -> void:
	TranslationServer.set_locale(locale)
	var colony := Colony.new()
	var architect := Mode.new()
	architect.set_colony(colony)
	var tile := Vector2i(5, 6)

	_check(locale + " unknown type rejected", not architect.choose_type("unknown_growth_fixture").ok)
	_check(locale + " unknown research grants nothing", not colony.add_research_seconds("unknown_growth_fixture", 8.0).ok and colony.unlocked_ids().is_empty())
	_check(locale + " scanner research cannot skip drilling", not colony.add_research_seconds(Research.TECH_SCANNER, Research.required_seconds(Research.TECH_SCANNER)).ok)
	_check(locale + " known type selectable", architect.choose_type(Types.TYPE_DEEP_DRILLER).ok)
	var no_hover := architect.preview()
	_check(locale + " names prerequisite before hover", not no_hover.valid and drilling_name in no_hover.error)
	architect.set_origin(tile)
	var blocked := architect.preview()
	_check(locale + " blocked placement names both", not blocked.valid and driller_name in blocked.error and drilling_name in blocked.error)
	_check(locale + " localized reason reaches HUD status", drilling_name in architect.status_text() and not "deep_drilling" in architect.status_text())
	var refused := architect.commit()
	_check(locale + " locked commit unchanged", not refused.ok and refused.error == blocked.error and colony.building_count() == 0)
	_check(locale + " old research gate still authoritative", not colony.can_place(Types.TYPE_DEEP_DRILLER, tile).ok)
	colony.add_research_seconds(Research.TECH_DEEP_DRILLING, Research.required_seconds(Research.TECH_DEEP_DRILLING))
	_check(locale + " placement after research", architect.preview().valid and architect.commit().ok and colony.building_count() == 1)
	var overlap := colony.can_place(Types.TYPE_DEEP_DRILLER, tile)
	_check(locale + " unrelated blocker unchanged", not overlap.ok and architect.preview().error == overlap.error)

	_check(locale + " scanner selectable", architect.choose_type(Types.TYPE_UNDERGROUND_SCANNER).ok)
	var scan := architect.preview()
	_check(locale + " scanner research is a separate prerequisite", not scan.valid and scanner_tech_name in scan.error and not drilling_name in scan.error)
	colony.add_research_seconds(Research.TECH_SCANNER, Research.required_seconds(Research.TECH_SCANNER))
	architect.set_origin(Vector2i(13, 10))
	_check(locale + " scanner unlocked only after own research", architect.preview().valid and architect.commit().ok and colony.building_count() == 2)
