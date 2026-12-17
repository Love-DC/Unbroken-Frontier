extends SceneTree

## Run: godot --headless --path godot --script res://scripts/dev/test_doorless_bedroom_inspector.gd
const Colony := preload("res://scripts/world/colony_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const BED := Vector2i.ZERO
const WALLS := [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(1, 1), Vector2i(0, 2)]
const EN := "Floor: 0/2; no door. Build one."
const ZH := "地板：0/2；没有门，房外进不来，请建门。"
var _checks := 0
var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	TranslationServer.set_locale("en")
	var sealed := _fixture("wood_wall")
	var room: Dictionary = sealed.room_at(BED)
	_check(room.get("enclosed") == true and room.get("beds") == 1 and room.get("doors") == 0, "sealed completed bedroom")
	_check(_describe(room).contains(EN), "visible bedroom explains why and what to build")
	_check(_describe(room, true, "Colonist0").contains(EN)
		and _describe(room, true, "Colonist0").contains("Resting here: Colonist0"), "sleeper inside is not treated as locked out")
	_check(not _describe(room, false).contains(EN), "fog does not expose the room")
	var open: Dictionary = _fixture("").room_at(BED)
	_check(open.get("enclosed") == false and not _describe(open).contains(EN), "open air")
	var unfinished: Dictionary = _fixture("wood_wall", true).room_at(BED)
	_check(unfinished.get("enclosed") == false and not _describe(unfinished).contains(EN), "unfinished wall cannot close room")
	var with_door: Dictionary = _fixture("wood_door").room_at(BED)
	_check(with_door.get("enclosed") == true and with_door.get("doors") == 1
		and _describe(with_door).contains("Floored: 0/2; doors: 1")
		and not _describe(with_door).contains(EN), "completed door restores the ordinary floor and door line")
	_check(_describe(room).count("\n") == _describe(with_door).count("\n"), "action replaces an existing line")
	var no_bed: Dictionary = _fixture("wood_wall", false, true).room_at(BED)
	_check(no_bed.get("enclosed") == true and no_bed.get("beds") == 0
		and not _describe(no_bed).contains(EN), "unfinished bed does not count")
	TranslationServer.set_locale("zh_CN")
	_check(_describe(room).contains(ZH), "localized action")
	print("UF_DOORLESS_BEDROOM_INSPECTOR passed=%d total=%d" % [_checks - _failures, _checks])
	quit(int(_failures != 0))

func _fixture(last_boundary: String, last_blueprint := false, bed_blueprint := false) -> Colony:
	var colony := Colony.new()
	var bed: Dictionary = colony.place_blueprint("wood_bed", BED) if bed_blueprint else colony.place_building("wood_bed", BED)
	_check(bool(bed.get("ok")), "bed placed")
	for i in WALLS.size() - 1:
		_check(bool(colony.place_building("wood_wall", WALLS[i]).get("ok")), "completed wall %d" % i)
	if not last_boundary.is_empty():
		var last: Dictionary = colony.place_blueprint(last_boundary, WALLS[-1]) if last_blueprint else colony.place_building(last_boundary, WALLS[-1])
		_check(bool(last.get("ok")), "last boundary placed")
	return colony

func _describe(room: Dictionary, visible := true, sleeper := "") -> String:
	return Text.inspection_lines({"kind": "building", "tile": BED, "visible": visible,
		"type": "wood_bed", "state": "complete", "room": room, "bed_sleeper": sleeper})

func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		push_error(label)
